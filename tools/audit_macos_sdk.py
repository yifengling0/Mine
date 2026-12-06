#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Inventory a macOS SDK and compare its link interfaces with a Mine runtime."""

import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
import hashlib
import gzip
import json
from pathlib import Path
import plistlib
import re
import subprocess

from audit_guest_closure import Audit
from audit_objc_selectors import architectures, CPU, defined_methods, image_paths
from read_dyld_cache_exports import read_cache


SYMBOL_PREFIX = {"objc_class": ("_OBJC_CLASS_$_", "_OBJC_METACLASS_$_"),
                 "objc_eh_type": ("_OBJC_EHTYPE_$_",), "objc_ivar": ("_OBJC_IVAR_$_",)}
OBJC_METHOD = re.compile(r"c:objc\((cs|pl)\)(.+)\((im|cm)\)(.+)")
OBJC_CLASS = re.compile(r"c:objc\(cs\)(.+)")


def run(command):
    return subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace")


def applies(record, target):
    return "targets" not in record or target in record["targets"]


def read_stub(path, tool, arch, target):
    # Normalize Apple's tagged YAML stubs through LLVM, then filter platform.
    result = run([tool, "-extract", f"--arch={arch}", "--filetype=tbd-v5", path])
    if result.returncode:
        error = result.stderr.strip() or f"llvm-readtapi failed with status {result.returncode}"
        if f"doesn't have architecture '{arch}'" in error:
            return [], None
        return [], error.splitlines()[-1]
    data = json.loads(result.stdout)
    interfaces = []
    for library in [data["main_library"], *data.get("libraries", [])]:
        if target not in {item["target"] for item in library["target_info"]}:
            continue
        names = [item["name"] for item in library["install_names"] if applies(item, target)]
        symbols = set()
        for group in library.get("exported_symbols", []) + library.get("reexported_symbols", []):
            if not applies(group, target):
                continue
            for kind, entries in group["data"].items():
                for name in entries:
                    if not name.startswith("$ld$"):
                        symbols.update(prefix + name for prefix in SYMBOL_PREFIX.get(kind, ("",)))
        reexports = {name for item in library.get("reexported_libraries", [])
                     if applies(item, target) for name in item["names"]}
        interfaces.extend((name, symbols, reexports) for name in names)
    return interfaces, None


def inventory_exports(sdk, audit, tapi, arch, pool, reference_names=()):
    roots = [sdk / "System/Library/Frameworks", sdk / "usr/lib"]
    # Nested subframework stubs can also appear inside their parent's TBD.
    paths = sorted({path.resolve() for root in roots for path in root.rglob("*.tbd")})
    target = f"{arch}-macos"
    records = defaultdict(lambda: (set(), set()))
    errors = {}
    for path, (interfaces, error) in zip(paths, pool.map(
            lambda path: read_stub(path, tapi, arch, target), paths)):
        if error:
            errors[str(path.relative_to(sdk))] = error.replace(str(sdk) + "/", "")
        for name, symbols, reexports in interfaces:
            records[name][0].update(symbols)
            records[name][1].update(reexports)
    installed = {}
    for name in sorted(set(records) | set(reference_names)):
        path = audit.runtime / name.lstrip("/")
        if path.is_file():
            installed[name] = path.resolve()
    unique_images = sorted(set(installed.values()))

    def runtime_exports(path):
        if CPU[arch] not in architectures(path):
            return (set(), [], "runtime image has no matching architecture")
        try:
            reexports = [item["name"] for item in audit.inspect(path)["dependencies"] if item["reexport"]]
            return (audit.exports(path), reexports, None)
        except ValueError as error:
            return (set(), [], str(error))

    exports = dict(zip(unique_images, pool.map(runtime_exports, unique_images)))
    reexport_names = {name for _, names, _ in exports.values() for name in names}
    extra_images = set()
    while reexport_names:
        for name in reexport_names:
            if not name.startswith("/") or name in installed:
                continue
            path = audit.runtime / name.lstrip("/")
            if path.is_file():
                installed[name] = path.resolve()
                if installed[name] not in exports:
                    extra_images.add(installed[name])
        discovered = dict(zip(sorted(extra_images), pool.map(runtime_exports, sorted(extra_images))))
        exports.update(discovered)
        reexport_names = {name for _, names, _ in discovered.values() for name in names}
        extra_images.clear()

    rows = {}
    for name, (symbols, reexports) in sorted(records.items()):
        path = installed.get(name)
        present, routes, error = exports[path] if path else (set(), [], None)
        missing = symbols - present
        inherited = set()
        pending, visited = list(routes), {path}
        while pending and missing:
            destination = installed.get(pending.pop())
            if destination is None or destination in visited:
                continue
            visited.add(destination)
            offered, more_routes, _ = exports[destination]
            matched = missing & offered
            inherited.update(matched)
            missing.difference_update(matched)
            pending.extend(more_routes)
        rows[name] = {
            "status": "unreadable" if error else "present" if path else "missing_image",
            "sdk_exports": len(symbols),
            "sdk_reexports": sorted(reexports),
            "direct_matches": len(symbols & present),
            "reachable_through_mine_reexports": sorted(inherited),
            "missing_exports_after_mine_reexports": sorted(missing),
            **({"error": error} if error else {}),
        }
    runtime = {name: exports[path][:2] for name, path in installed.items() if not exports[path][2]}
    return {"sdk_stubs": len(paths), "stub_errors": errors, "libraries": rows}, unique_images, records, runtime


def extract_headers(framework, headers, sdk, clang, arch, version, work):
    umbrella = headers / f"{framework}.h"
    inputs = sorted(headers.glob("*.h"), key=lambda path: (path != umbrella, path.name))
    if not inputs:
        return framework, {"error": "No public .h inputs in the framework"}
    output = work / f"{framework}.symbols.json"
    result = run([clang, "-extract-api", "-x", "objective-c-header", "-target",
                  f"{arch}-apple-macos{version}", "-isysroot", sdk, "-fblocks", "-Wno-everything",
                  f"--product-name={framework}", *inputs, "-o", output])
    if result.returncode:
        return framework, {"error": result.stderr.replace(str(sdk) + "/", "")[-3000:]}
    graph = json.loads(output.read_text(encoding="utf-8"))
    return framework, {"headers": len(inputs), "graph": graph}


def header_inventory(sdk, framework_names, images, clang, nm, arch, version, work, pool):
    root = sdk / "System/Library/Frameworks"
    candidates = {path.stem: path / "Headers" for path in root.glob("*.framework") if (path / "Headers").is_dir()}
    names = sorted(candidates) if framework_names == ["*"] else sorted(set(framework_names))
    extracted = dict(pool.map(lambda name: extract_headers(
        name, candidates.get(name, root / f"{name}.framework" / "Headers"),
        sdk, clang, arch, version, work), names))
    versions = {}
    methods = set().union(*pool.map(lambda path: defined_methods(path, arch, nm),
                                    (path for path in images if CPU[arch] in architectures(path))))
    parents = {}
    for row in extracted.values():
        for link in row.get("graph", {}).get("relationships", []):
            if link["kind"] != "inheritsFrom":
                continue
            source, target = (OBJC_CLASS.fullmatch(link[key]) for key in ("source", "target"))
            if source and target:
                parents[source[1]] = target[1]

    def implemented(owner, kind, selector):
        visited = set()
        while owner and owner not in visited:
            if (kind, owner, selector) in methods:
                return True
            visited.add(owner)
            owner = parents.get(owner)
        return False

    for framework, row in extracted.items():
        if "error" in row:
            versions[framework] = row
            continue
        graph = row["graph"]
        counts = Counter(symbol["kind"]["identifier"] for symbol in graph["symbols"])
        missing = []
        checked = 0
        for symbol in graph["symbols"]:
            match = OBJC_METHOD.fullmatch(symbol["identifier"]["precise"])
            if not match or match[1] != "cs":
                continue
            checked += 1
            sign = "+" if match[3] == "cm" else "-"
            if not implemented(match[2], sign, match[4]):
                missing.append(f"{sign}[{match[2]} {match[4]}]")
        versions[framework] = {"headers": row["headers"], "declarations_by_kind": dict(sorted(counts.items())),
                               "class_methods_checked": checked, "missing_named_methods": sorted(set(missing)),
                               "symbol_graph": f"{framework}.symbols.json"}
    return versions


def export_providers(name, wanted, interfaces):
    remaining = set(wanted)
    providers = {}
    visited, pending = set(), [name]
    while pending and remaining:
        route = pending.pop(0)
        if route in visited or route not in interfaces:
            continue
        visited.add(route)
        symbols, reexports = interfaces[route]
        matches = remaining.intersection(symbols)
        providers.update((symbol, route) for symbol in matches)
        remaining.difference_update(matches)
        pending.extend(sorted(reexports))
    return providers


def sample_gaps(matrix, matrix_sha256, sdk_exports, reference=None):
    reference_exports = ({name: (row["exports"], row["reexports"])
                          for name, row in reference["libraries"].items()} if reference else {})
    queue = []
    for summary in matrix["families"]:
        name = summary["library"]
        wanted = matrix["gaps"][name].keys() - {"(missing library)"}
        sdk_providers = export_providers(name, wanted, sdk_exports)
        remaining = wanted - sdk_providers.keys()
        row = {**summary, "in_sdk_install_names": name in sdk_exports,
               "missing_sdk_direct_exports_used_by_samples": sorted(
                   symbol for symbol, route in sdk_providers.items() if route == name),
               "missing_sdk_reexports_used_by_samples": dict(sorted(
                   (symbol, route) for symbol, route in sdk_providers.items() if route != name)),
               "other_imports_to_review": sorted(remaining)}
        if reference is not None:
            reference_providers = export_providers(name, wanted, reference_exports)
            row["in_reference_install_names"] = name in reference_exports
            row["reference_export_providers"] = dict(sorted(reference_providers.items()))
            row["reference_exports_not_listed_by_sdk"] = dict(sorted(
                (symbol, route) for symbol, route in reference_providers.items() if symbol in remaining))
            row["imports_without_reference_evidence"] = sorted(remaining - reference_providers.keys())
        queue.append(row)
    return {"matrix_sha256": matrix_sha256,
            "scope": "Sample imports are compared with the SDK install name and its transitive re-exports. "
                     "Unmatched names may be private, version-specific, or absent from this SDK.",
            "framework_queue": queue}


def reference_inventory(roots, audit, sdk_exports, pool):
    def inspect(path):
        try:
            info = audit.inspect(path)
            if info["filetype"] != 6 or not info["install_name"]:  # MH_DYLIB
                return None, None
            return (info["install_name"], audit.exports(path, include_resolvers=True),
                    [item["name"] for item in info["dependencies"] if item["reexport"]]), None
        except ValueError as error:
            return None, str(error)

    images = list(image_paths(roots, audit.arch))
    interfaces, errors = {}, {}
    for path, (result, error) in zip(images, pool.map(inspect, images)):
        if error:
            errors[str(path)] = error
        if result is None:
            continue
        name, symbols, reexports = result
        row = {"exports": sorted(symbols), "reexports": sorted(set(reexports)),
               "outside_sdk_direct_exports": sorted(symbols - sdk_exports.get(name, (set(),))[0]),
               "file": str(path)}
        if name in interfaces:
            existing = interfaces[name]
            if existing["exports"] != row["exports"] or existing["reexports"] != row["reexports"]:
                errors[str(path)] = f"Conflicting images for install name {name}; also at {existing['file']}"
            continue
        interfaces[name] = row
    return {"roots": [str(path) for path in roots], "images_read": len(images),
            "parse_errors": errors, "libraries": dict(sorted(interfaces.items()))}


def reference_coverage(name, exports, runtime_exports):
    available = export_providers(name, exports, runtime_exports) if name in runtime_exports else {}
    return {
        "mine_direct_matches": sum(route == name for route in available.values()),
        "mine_reexport_matches": sum(route != name for route in available.values()),
        "mine_missing_exports": len(exports) - len(available),
        "mine_has_image": name in runtime_exports,
    }


def cache_inventory(path, cache_data, sdk_exports, runtime_exports):
    images, errors, count, cache = cache_data
    interfaces = {}
    for name, (exports, reexports, cache_name) in sorted(images.items()):
        interfaces[name] = {
            "exports": sorted(exports), "reexports": reexports,
            "outside_sdk_direct_exports": sorted(exports - sdk_exports.get(name, (set(),))[0]),
            **reference_coverage(name, exports, runtime_exports),
            "file": cache_name,
        }
    return {"dyld_cache": {"path": str(path), **cache}, "images_read": count,
            "parse_errors": errors, "libraries": interfaces}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("sdk", "runtime", "mine", "output", "work-dir"):
        parser.add_argument(f"--{key}", type=Path, required=True)
    parser.add_argument("--arch", choices=CPU, default="arm64")
    parser.add_argument("--llvm-readtapi", default="llvm-readtapi")
    parser.add_argument("--llvm-nm", default="llvm-nm")
    parser.add_argument("--llvm-objdump", default="llvm-objdump")
    parser.add_argument("--clang", default="clang")
    parser.add_argument("--headers", action="append", default=[],
                        help="extract public header symbol graphs for a framework, or '*' for all top-level frameworks")
    parser.add_argument("--application-matrix", type=Path,
                        help="annotate the existing Mach-O sample gap matrix using this SDK's exports and re-exports")
    reference_sources = parser.add_mutually_exclusive_group()
    reference_sources.add_argument("--reference-images", action="append", type=Path, default=[],
                                   help="inventory Mach-O exports from an extracted reference system directory or dylib")
    reference_sources.add_argument("--reference-cache", type=Path,
                                   help="read export data from a macOS dyld cache and its sibling subcaches")
    reference_sources.add_argument("--reference-inventory", type=Path,
                                   help="reuse an existing JSON or JSON.gz reference export inventory")
    parser.add_argument("--reference-system-version", type=Path,
                        help="record the ProductVersion and ProductBuildVersion from SystemVersion.plist")
    args = parser.parse_args()
    if args.reference_system_version and not (args.reference_images or args.reference_cache):
        parser.error("--reference-system-version requires --reference-images or --reference-cache")
    if args.reference_inventory and not args.application_matrix:
        parser.error("--reference-inventory requires --application-matrix")
    application_matrix = None
    if args.application_matrix:
        matrix_bytes = args.application_matrix.read_bytes()
        application_matrix = json.loads(matrix_bytes)
        if application_matrix.get("architecture", args.arch) != args.arch:
            parser.error("--application-matrix architecture differs from --arch")
        matrix_sha256 = hashlib.sha256(matrix_bytes).hexdigest()
    saved_reference = None
    if args.reference_inventory:
        reference_path = args.reference_inventory.resolve(strict=True)
        if args.output.resolve() == reference_path:
            parser.error("--output must differ from --reference-inventory")
        opener = gzip.open if reference_path.suffix == ".gz" else open
        with opener(reference_path, "rt", encoding="utf-8") as stream:
            saved = json.load(stream)
        saved_reference = saved.get("reference_images")
        if not saved_reference or not saved_reference.get("libraries"):
            parser.error("--reference-inventory does not contain reference exports")
        if saved.get("sdk", {}).get("architecture") != args.arch:
            parser.error("--reference-inventory architecture differs from --arch")
    sdk = args.sdk.resolve()
    manifest = sdk / "SDKSettings.json"
    settings = json.loads(manifest.read_text(encoding="utf-8"))
    version = settings["Version"]
    sdk_digest = hashlib.sha256(manifest.read_bytes()).hexdigest()
    audit = Audit(args.mine.resolve(), args.runtime.resolve(), args.arch,
                  args.llvm_objdump, args.llvm_nm)
    args.work_dir.mkdir(exist_ok=True, parents=True)
    cache_path = args.reference_cache.resolve(strict=True) if args.reference_cache else None
    cache_data = read_cache(cache_path, args.arch) if cache_path else None
    reference_names = cache_data[0] if cache_data else ()
    if saved_reference:
        reference_names = saved_reference["libraries"]
    with ThreadPoolExecutor(max_workers=8) as pool:
        exports, images, sdk_exports, runtime_exports = inventory_exports(
            sdk, audit, args.llvm_readtapi, args.arch, pool, reference_names)
        headers = header_inventory(sdk, args.headers, images, args.clang, args.llvm_nm, args.arch,
                                   version, args.work_dir, pool) if args.headers else {}
    swift_targets = (args.arch, "arm64e") if args.arch == "arm64" else (args.arch,)
    swift = defaultdict(set)
    for path in sdk.rglob("*.swiftinterface"):
        if path.name not in {f"{target}-apple-macos.swiftinterface" for target in swift_targets}:
            continue
        primary = path.relative_to(sdk)
        if "Versions" not in primary.parts:
            swift[path.parent.stem].add(str(primary))
    swift = {module: sorted(paths) for module, paths in sorted(swift.items())}
    report = {
        "sdk": {"name": settings["CanonicalName"], "version": version,
                "settings_sha256": sdk_digest, "architecture": args.arch},
        "scope": {"exports": "Symbol comparison by install name and absolute Mine re-export edges. "
                             "Relative paths and flat namespace fallback are evaluated by the application closure audit.",
                  "headers": "Clang symbol graphs provide public signatures and availability. Named class method matches do not validate behavior.",
                  "swift": "Public textual Swift interfaces, including arm64e declaration references for an arm64 audit. "
                           "Architecture-specific ABI, metadata and behavior require separate verification."},
        "exports": exports, "headers": headers, "swift_interfaces": swift,
    }
    if args.reference_images:
        roots = [path.resolve(strict=True) for path in args.reference_images]
        with ThreadPoolExecutor(max_workers=8) as pool:
            report["reference_images"] = reference_inventory(roots, audit, sdk_exports, pool)
    if args.reference_cache:
        report["reference_images"] = cache_inventory(cache_path, cache_data, sdk_exports, runtime_exports)
    if args.reference_system_version:
        version_bytes = args.reference_system_version.read_bytes()
        version_data = plistlib.loads(version_bytes)
        report["reference_images"]["system"] = {
            "version": version_data["ProductVersion"],
            "build": version_data["ProductBuildVersion"],
            "system_version_sha256": hashlib.sha256(version_bytes).hexdigest(),
        }
    if saved_reference:
        digest = hashlib.sha256()
        with reference_path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1 << 20), b""):
                digest.update(chunk)
        report["reference_inventory"] = {
            "path": str(reference_path), "sha256": digest.hexdigest(), "system": saved_reference.get("system"),
            "source_sdk": saved["sdk"],
            "install_names": len(saved_reference["libraries"]),
            "runtime_coverage": {
                name: reference_coverage(name, row["exports"], runtime_exports)
                for name, row in saved_reference["libraries"].items()
            },
        }
    if application_matrix is not None:
        report["samples"] = sample_gaps(
            application_matrix, matrix_sha256, sdk_exports, saved_reference or report.get("reference_images"))
    args.output.parent.mkdir(exist_ok=True, parents=True)
    if args.output.suffix == ".gz":
        with gzip.open(args.output, "wt", encoding="utf-8", compresslevel=5) as out:
            json.dump(report, out, ensure_ascii=False, separators=(",", ":"))
            out.write("\n")
    else:
        args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"{len(exports['libraries'])} Mach-O install names, {len(headers)} header frameworks, "
          f"{len(swift)} Swift modules")


if __name__ == "__main__":
    main()
