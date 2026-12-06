#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Rank Objective-C selector references for review, without running guest code."""

import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
import gzip
import hashlib
import json
from pathlib import Path
import plistlib
import re
import struct
import subprocess
from audit_nib_connections import nib_resources


CPU = {"arm64": 0x0100000C, "x86_64": 0x01000007}
CLASS_METHOD = re.compile(r" ([-+])\[([^ (]+)(?:\([^)]*\))? ([^\s\]]+)\]$")
REFERENCE = re.compile(r"^[0-9a-f]+\s+\S+:__objc_methname:(\S+)$")
REFERENCE_ADDRESS = re.compile(r"^([0-9a-f]+)\s")
SELECTOR_REBASE = re.compile(r"^\S+\s+__objc_selrefs\s+(0x[0-9a-f]+)\s+0x[0-9a-f]+\s+rebase\s+(0x[0-9a-f]+)\s*$", re.I)
METHOD_LITERAL = re.compile(r"^([0-9a-f]+)\s+(\S+)$")


def architectures(path):
    with path.open("rb") as image:
        header = image.read(8)
        if len(header) != 8:
            return set()
        if header[:4] == b"\xcf\xfa\xed\xfe":
            return {struct.unpack_from("<I", header, 4)[0]}
        fat_formats = {b"\xca\xfe\xba\xbe": 20, b"\xca\xfe\xba\xbf": 32}
        size = fat_formats.get(header[:4])
        count = struct.unpack_from(">I", header, 4)[0]
        if not size or not 0 < count <= 128:
            return set()
        table = image.read(count * size)
        if len(table) != count * size:
            return set()
        return {struct.unpack_from(">I", table, offset)[0] for offset in range(0, len(table), size)}


def image_paths(roots, arch):
    seen = set()
    for root in roots:
        paths = sorted(root.rglob("*")) if root.is_dir() else [root]
        for path in paths:
            if path.is_symlink() or not path.is_file() or path in seen:
                continue
            if CPU[arch] in architectures(path):
                seen.add(path)
                yield path


def tool_output(tool, *args):
    return subprocess.run(
        [tool, *map(str, args)], check=True, text=True, encoding="utf-8",
        errors="replace", stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    ).stdout.splitlines()


def defined_methods(path, arch, nm):
    lines = tool_output(nm, "--arch=" + arch, "--defined-only", path)
    return {match.groups() for line in lines if (match := CLASS_METHOD.search(line))}


def sdk_classes(metadata, arch):
    classes = {}
    frameworks = {}
    for path in metadata:
        raw = path.read_bytes()
        content = "\n".join(line for line in raw.decode("utf-8").splitlines()
                            if not line.lstrip().startswith("//"))
        doc = json.loads(content)
        if doc["arch"] != arch:
            raise ValueError(f"{path}: SDK metadata architecture differs from {arch}")
        framework = doc["framework"]
        declared = doc["definitions"]["classes"]
        if framework in frameworks:
            raise ValueError(f"{path}: duplicate SDK metadata for {framework}")
        frameworks[framework] = (declared, {
            "file": path.name,
            "sha256": hashlib.sha256(raw).hexdigest(),
            "sdk": doc["sdk"],
        })
        for name, record in declared.items():
            if name not in classes or record.get("super"):
                classes[name] = record
    return classes, frameworks


def has_method(classes, implementations, owner, kind, selector, local_implementations=()):
    seen = set()
    while owner and owner not in seen:
        method = kind, owner, selector
        if method in implementations or method in local_implementations:
            return True
        seen.add(owner)
        owner = classes.get(owner, {}).get("super")
    return False


def framework_surface(frameworks, classes, implementations):
    report = {}
    for framework, (declared, metadata) in sorted(frameworks.items()):
        by_class = {}
        for owner, record in sorted(declared.items()):
            methods = sorted({("+" if m["class_method"] else "-", m["selector"])
                              for m in record.get("methods", [])})
            missing = [kind + selector for kind, selector in methods
                       if not has_method(classes, implementations, owner, kind, selector)]
            by_class[owner] = {"declared": len(methods), "named_match": len(methods) - len(missing),
                               "requires_review": missing}
        report[framework] = {
            "sdk_metadata": metadata,
            "class_records": len(declared),
            "unique_class_method_pairs": sum(c["declared"] for c in by_class.values()),
            "requires_review_count": sum(len(c["requires_review"]) for c in by_class.values()),
            "classes": by_class,
        }
    return report


def sdk_report(metadata, classes, implementations, application_methods, sources, arch, nm, pool):
    def class_imports(source):
        path, refs, _ = source
        lines = tool_output(nm, "--arch=" + arch, "--undefined-only", "--just-symbol-name", path)
        owners = {line.removeprefix("_OBJC_CLASS_$_") for line in lines if line.startswith("_OBJC_CLASS_$_")}
        return path, refs, owners.intersection(classes)
    gaps = defaultdict(set)
    for image, refs, owners in pool.map(class_imports, sources):
        for owner in owners:
            for method in classes[owner]["methods"]:
                kind = "+" if method["class_method"] else "-"
                selector = method["selector"]
                if selector in refs and not has_method(classes, implementations, owner, kind, selector,
                                                       application_methods[image]):
                    gaps[f"{kind}[{owner} {selector}]"].add(str(image))
    return {"sdk_metadata": [path.name for path in metadata], "candidate_count": len(gaps),
            "scope": "An image imports the SDK class and references the selector. The call receiver is unverified. "
                     "Named implementations in the runtime or the referring image are matched by class, "
                     "category and SDK ancestors.",
            "candidates": {key: sorted(value) for key, value in sorted(gaps.items())}}


def reference_report(path, implementations, application_methods, sources, arch, nm, pool, limit):
    with gzip.open(path, "rt", encoding="utf-8") as database:
        reference = json.load(database)
    classes = reference["classes"]

    def imported_candidates(source):
        image, selectors, _ = source
        undefined = tool_output(nm, "--arch=" + arch, "--undefined-only", "--just-symbol-name", image)
        owners = {symbol.removeprefix("_OBJC_CLASS_$_") for symbol in undefined
                  if symbol.startswith("_OBJC_CLASS_$_")}
        wanted = {kind + name for name in selectors for kind in ("-", "+")}
        matches = set()
        for owner in owners.intersection(classes):
            checked, parent = set(), owner
            while parent and parent not in checked:
                checked.add(parent)
                record = classes.get(parent, {})
                for method in wanted.intersection(record.get("methods", ())):
                    kind, selector = method[0], method[1:]
                    if not has_method(classes, implementations, owner, kind, selector, application_methods[image]):
                        matches.add((kind, owner, selector))
                parent = record.get("super")
        return image, matches

    gaps = defaultdict(list)
    for image, candidates in pool.map(imported_candidates, sources):
        for key in candidates:
            gaps[key].append(str(image))
    ranked = sorted(gaps.items(), key=lambda pair: (-len(pair[1]), pair[0]))[:limit]
    callback_protocols = defaultdict(set)
    for owner, record in reference.get("protocols", {}).items():
        if owner.endswith(("Delegate", "DataSource")):
            for method in record.get("methods", ()):
                callback_protocols[method[1:]].add(owner)
    callback_hits = Counter()
    for _, selectors, _ in sources:
        for name in selectors.keys() & callback_protocols.keys():
            callback_hits[name] += selectors[name]
    return {"product_version": reference["product_version"], "build": reference["build"],
            "candidate_count": len(gaps), "metadata": path.name,
            "scope": "The image imports a class and references a selector from that class or its ancestors. "
                     "Named implementations in the runtime and the referring image are excluded. "
                     "The receiver, dynamic forwarding and method behavior require verification.",
            "candidates": [
                {"method": f"{kind}[{owner} {selector}]", "images": images}
                for (kind, owner, selector), images in ranked
            ],
            "delegate_and_data_source_references": [
                {"selector": name, "references": hits, "protocols": sorted(callback_protocols[name])}
                for name, hits in sorted(callback_hits.items(), key=lambda item: (-item[1], item[0]))[:limit]
            ],
            "delegate_and_data_source_scope": "Named protocol matches are callback candidates. "
                                             "A match does not establish the receiver or event delivery."}


def references(path, arch, objdump):
    lines = tool_output(objdump, "--macho", "--arch=" + arch, "--section=__objc_selrefs", path)
    names = Counter()
    unresolved = set()
    for line in lines:
        match = REFERENCE.match(line)
        if match:
            names[match[1]] += 1
        elif address := REFERENCE_ADDRESS.match(line):
            unresolved.add(int(address[1], 16))
    if unresolved:
        # llvm-objdump's section printer can expose an encoded chained pointer
        # as a raw number. Its dyld printer also resolves the target VM address.
        literals = {}
        for line in tool_output(objdump, "--macho", "--arch=" + arch, "--section=__objc_methname", path):
            if match := METHOD_LITERAL.match(line):
                literals[int(match[1], 16)] = match[2]
        if literals:
            for line in tool_output(objdump, "--macho", "--arch=" + arch, "--dyld-info", path):
                if match := SELECTOR_REBASE.match(line):
                    location, target = (int(group, 16) for group in match.groups())
                    if location in unresolved and target in literals:
                        names[literals[target]] += 1
                        unresolved.remove(location)
    return path, names, len(unresolved)


def storyboard_resources(inputs):
    """Record scene and startup resource references that don't appear in imports."""
    reports = {}
    bundle_info = {}
    for root in inputs:
        if not root.is_dir():
            continue
        for directory in sorted(root.rglob("*.storyboardc")):
            if not directory.is_dir() or directory in reports:
                continue
            report = {}
            reports[directory] = report
            bundle = next((path for path in directory.parents
                           if path.suffix in (".app", ".appex", ".bundle", ".xpc")), None)
            if bundle:
                if bundle not in bundle_info:
                    try:
                        info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
                        bundle_info[bundle] = info.get("NSMainStoryboardFile") if isinstance(info, dict) else None
                    except (OSError, ValueError, plistlib.InvalidFileException):
                        bundle_info[bundle] = None
                report["bundle"] = str(bundle)
                report["is_main_storyboard"] = bundle_info[bundle] == directory.stem
            try:
                info = plistlib.loads((directory / "Info.plist").read_bytes())
                scenes = info.get("NSViewControllerIdentifiersToNibNames") if isinstance(info, dict) else None
                if not isinstance(scenes, dict):
                    raise ValueError("Invalid storyboard scene map")
                if any(not isinstance(name, str) or not name or Path(name).name != name or name in (".", "..")
                       for name in scenes.values()):
                    raise ValueError("Invalid storyboard nib name")
            except (OSError, ValueError, plistlib.InvalidFileException) as error:
                report["error"] = str(error)
                continue
            initial = info.get("NSStoryboardDesignatedEntryPointIdentifier")
            report.update({"version": info.get("NSStoryboardVersion"), "initial_scene": initial,
                           "initial_scene_mapped": initial is None or (isinstance(initial, str) and initial in scenes),
                           "main_menu": info.get("NSStoryboardMainMenu"), "scenes": scenes,
                           "missing_nibs": sorted(name for name in set(scenes.values())
                                                  if not (directory / (name + ".nib")).exists())})
    return {str(path): report for path, report in sorted(reports.items())}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", type=Path, required=True,
                        help="architecture-specific Mine runtime directory")
    parser.add_argument("--arch", choices=CPU, default="arm64")
    parser.add_argument("--llvm-nm", default="llvm-nm")
    parser.add_argument("--llvm-objdump", default="llvm-objdump")
    parser.add_argument("--limit", type=int, default=100,
                        help="maximum entries per ranked list (0 returns every candidate)")
    parser.add_argument("--sdk-metadata", action="append", type=Path, default=[],
                        help="optional objective.metadata raw framework .fwinfo file (repeat per framework)")
    parser.add_argument("--framework-surface", action="store_true",
                        help="include a per-class inventory of all methods in the supplied SDK metadata")
    parser.add_argument("--reference-metadata", type=Path,
                        help="rank class/selector candidates using audit_reference_objc.py output")
    parser.add_argument("--storyboards", action="store_true",
                        help="also inventory compiled storyboard manifests and their referenced scene nibs")
    parser.add_argument("--nib-connections", action="store_true",
                        help="also inventory nib bindings, actions, outlets and named image references")
    parser.add_argument("inputs", type=Path, nargs="*",
                        help="Mach-O files or directories containing applications and their private frameworks")
    args = parser.parse_args()
    if args.limit < 0:
        parser.error("--limit must be nonnegative")
    limit = args.limit or None
    if args.framework_surface and not args.sdk_metadata:
        parser.error("--framework-surface requires --sdk-metadata")
    if not args.inputs and not args.framework_surface:
        parser.error("supply application inputs or --framework-surface")
    for path in [args.runtime, *args.sdk_metadata, *args.inputs,
                 *([args.reference_metadata] if args.reference_metadata else [])]:
        if not path.exists():
            parser.error(f"missing input: {path}")
    roots = [args.runtime / "System/Library/Frameworks", args.runtime / "System/Library/PrivateFrameworks",
             args.runtime / "usr/lib"]
    runtime = list(image_paths(roots, args.arch))
    input_roots = [path.resolve() for path in args.inputs]
    inputs = list(image_paths(input_roots, args.arch))
    if not runtime or (args.inputs and not inputs):
        parser.error(f"no {args.arch} Mach-O images in runtime or application inputs")
    classes, frameworks = sdk_classes(args.sdk_metadata, args.arch)
    with ThreadPoolExecutor(max_workers=8) as pool:
        implementations = set().union(*pool.map(lambda path: defined_methods(path, args.arch, args.llvm_nm), runtime))
        runtime_methods = {selector for _, _, selector in implementations}
        application_methods = dict(zip(inputs,
            pool.map(lambda path: defined_methods(path, args.arch, args.llvm_nm), inputs)))
        sources = list(pool.map(lambda path: references(path, args.arch, args.llvm_objdump), inputs))
        sdk = (sdk_report(args.sdk_metadata, classes, implementations, application_methods, sources, args.arch, args.llvm_nm, pool)
               if args.sdk_metadata and inputs else None)
        reference = (reference_report(args.reference_metadata, implementations, application_methods, sources, args.arch,
                                      args.llvm_nm, pool, limit)
                     if args.reference_metadata and inputs else None)
    surface = (framework_surface(frameworks, classes, implementations) if args.framework_surface else None)
    counts = Counter()
    locations = defaultdict(list)
    owners = {}
    product_methods = defaultdict(set)
    input_roots.sort(key=lambda root: -len(root.parts))
    for image, definitions in application_methods.items():
        owner = next(root for root in input_roots if image.is_relative_to(root))
        owners[image] = owner
        product_methods[owner].update(method for _, _, method in definitions)
    for image, names, _ in sources:
        for name, count in names.items():
            if name not in runtime_methods and name not in product_methods[owners[image]]:
                counts[name] += count
                locations[name].append(str(image))
    print(json.dumps({
        "architecture": args.arch,
        **({"storyboard_resources": storyboard_resources(args.inputs)} if args.storyboards else {}),
        **({"nib_resources": nib_resources(args.inputs)} if args.nib_connections else {}),
        **({"sdk_class_candidates": sdk} if sdk is not None else {}),
        **({"reference_class_candidates": reference} if reference is not None else {}),
        **({"framework_surface": surface,
            "framework_surface_scope": "Named SDK class methods only. Dynamic dispatch, ABI, API availability, "
                                       "protocols, C and Swift interfaces, and behavior require separate validation."}
           if surface is not None else {}),
        "runtime_images": len(runtime),
        "input_images": len(inputs),
        "runtime_method_names": len(runtime_methods),
        "references": sum(sum(names.values()) for _, names, _ in sources),
        "undecoded_by_image": {str(path): count for path, _, count in sources if count},
        "unmatched_names": len(counts),
        "candidates": [{"selector": name, "references": count, "images": locations[name]}
                       for name, count in sorted(counts.items(), key=lambda item: (-item[1], item[0]))[:limit]],
        "scope": ("Name-only comparison with defined Objective-C method symbols. "
                  "Stripped method symbols, forwarding, dynamic dispatch and receiver types require runtime evidence."),
    }, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
