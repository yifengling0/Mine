#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check the static Mach-O load and symbol closure for a Mine guest runtime."""

import argparse
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from functools import cache
import hashlib
from io import BytesIO
import json
import os
from pathlib import Path
import plistlib
import re
import struct
import subprocess
from zipfile import ZipFile

from audit_ohos_host_abi import inspect_ohos_host


def checked_output(*command):
    result = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if result.returncode:
        raise ValueError(result.stderr.strip() or result.stdout.strip() or str(command))
    return result.stdout


class Audit:
    def __init__(self, mine, runtime, arch, objdump, nm, stubs=(), package=None, harmony_repo=None):
        self.mine, self.runtime, self.arch = mine, runtime, arch
        self.objdump, self.nm = objdump, nm
        self.host_images = defaultdict(set)
        self.package = package
        for stub in stubs:
            definition = stub.read_text(encoding="utf-8")
            name = re.search(r"install-name:\s*['\"]?([^'\s\"]+)", definition)
            if not name:
                raise ValueError(f"Host stub has no install name: {stub}")
            exports = self.host_images[name[1]]
            for symbols in re.findall(r"symbols:\s*\[([^\]]*)\]", definition):
                exports.update(symbol.strip() for symbol in symbols.split(",") if symbol.strip())
        self.harmony_host = (inspect_ohos_host(harmony_repo, set().union(*self.host_images.values()))
                             if harmony_repo else None)

    @cache
    def present(self, path):
        if not self.package or not path.is_relative_to(self.runtime):
            return path.is_file()
        entry = f"runtime/{self.arch}/{path.relative_to(self.runtime).as_posix()}"
        if entry not in self.package.NameToInfo:
            return False
        if not path.is_file() or path.read_bytes() != self.package.read(entry):
            raise ValueError(f"Build and packaged runtime differ at {entry}")
        return True

    @cache
    def inspect(self, image):
        return json.loads(checked_output(self.mine, "inspect", "--arch", self.arch, image))

    @cache
    def nested_bundle_framework(self, name, main, runpaths):
        suffix = Path(name[7:])
        if not suffix.parts or suffix.is_absolute() or ".." in suffix.parts:
            return None
        framework = Path(suffix.parts[0])
        if framework.suffix != ".framework" or framework.stem != suffix.name:
            return None
        bundle = next((directory for directory in reversed(main.parents) if directory.suffix == ".app"), None)
        if bundle is None:
            return None

        def entries(directory):
            try:
                return list(directory.iterdir())
            except OSError:
                return ()

        pending = []
        seen = set()

        def append(directory):
            try:
                directory = directory.resolve(strict=True)
            except (OSError, RuntimeError):
                return
            if (directory.name == "Frameworks" and directory.is_relative_to(bundle) and
                    directory.is_dir() and directory not in seen):
                pending.append(directory)
                seen.add(directory)

        for directory in runpaths:
            append(directory)
        append(bundle / "Contents/Frameworks")
        match = None
        for directory in pending:
            try:
                candidate = (directory / suffix).resolve(strict=True)
            except (OSError, RuntimeError):
                candidate = None
            if (candidate is not None and candidate != match and candidate.is_relative_to(directory)
                    and self.present(candidate)):
                try:
                    info = self.inspect(candidate)
                except ValueError:
                    info = {}
                if info.get("filetype") == 6 and info.get("install_name") == name:
                    if match is not None:
                        return None
                    match = candidate
            for child in entries(directory):
                if child.suffix != ".framework":
                    continue
                append(child / "Frameworks")
                for version in entries(child / "Versions"):
                    append(version / "Frameworks")
        return match

    @cache
    def exports(self, image, include_resolvers=False):
        info = self.inspect(image)
        if not info["fixups"]["export_trie"]:
            return set(checked_output(self.nm, "--arch=" + self.arch, "-gUj", image).splitlines())
        try:
            lines = checked_output(self.objdump, "--macho", "--arch=" + self.arch, "--exports-trie", image).splitlines()
        except ValueError:
            if self.empty_export_trie(image, info):
                return set()
            raise
        return {match[1] for line in lines if (include_resolvers or "resolver=" not in line) and
                (match := re.match(r"^(?:0x[0-9a-fA-F]+|\[re-export\])\s+(\S+)", line))}

    @staticmethod
    def empty_export_trie(image, info):
        # An empty root has zero terminal bytes and zero children. Some linkers
        # pad it to eight bytes, which llvm-objdump can reject.
        positions = {0x22: 40, 0x80000022: 40, 0x80000033: 8}
        base = info["slice_offset"]
        with image.open("rb") as stream:
            for command in info["load_commands"]:
                field = positions.get(command["command"])
                if field is None or field + 8 > command["size"]:
                    continue
                stream.seek(base + command["offset"] + field)
                record = stream.read(8)
                if len(record) != 8:
                    return False
                offset, size = struct.unpack("<II", record)
                if not size:
                    continue
                if not 2 <= size <= 8:
                    return False
                stream.seek(base + offset)
                return stream.read(size) == bytes(size)
        return False

    def audit(self, main, framework=None):
        graph = {}
        missing_libraries = set()
        missing_symbols = set()
        unresolved_weak = set()
        flat_fallbacks = set()
        missing_apis = defaultdict(set)
        harmony_host_gaps = defaultdict(set)

        def expand_token(path, image):
            for token, directory in (("@loader_path", image.parent), ("@executable_path", main.parent)):
                if path == token or path.startswith(token + "/"):
                    return directory / path[len(token):].lstrip("/")
            return None

        def swift_image(leaf):
            if leaf.startswith("libswift") and leaf.endswith(".dylib"):
                candidate = self.runtime / "usr/lib/swift" / leaf
                if self.present(candidate):
                    return candidate.resolve()
            return None

        def locate(name, parent, runpaths):
            if name in self.host_images:
                return name
            if name.startswith("@rpath/"):
                suffix = name[7:]
                if image := swift_image(suffix):
                    return image
                search = tuple(dict.fromkeys((*runpaths, *main_runpaths)))
                for directory in search:
                    if self.present(candidate := directory / suffix):
                        return candidate.resolve()
                return self.nested_bundle_framework(name, main, search)
            if name.startswith("@"):
                candidate = expand_token(name, parent)
            elif name.startswith(("/System/Library/", "/usr/lib/")):
                candidate = self.runtime / name.lstrip("/")
            else:
                candidate = parent.parent / name
            if candidate is None:
                return None
            return swift_image(candidate.name) or (candidate.resolve() if self.present(candidate) else None)

        def own_runpaths(image):
            for path in self.inspect(image)["rpaths"]:
                if directory := expand_token(path, image):
                    yield directory
                elif path.startswith("/"):
                    yield Path(path)

        main_runpaths = tuple(own_runpaths(main))

        def visit(image, inherited=()):
            if image is None or image in self.host_images or image in graph:
                return
            edges = graph[image] = []
            runpaths = (*own_runpaths(image), *inherited)
            for item in self.inspect(image)["dependencies"]:
                name = item["name"]
                target = locate(name, image, runpaths)
                if target and target not in self.host_images:
                    try:
                        self.inspect(target)
                    except ValueError:
                        target = None
                edges.append((target, item["reexport"]))
                if target is None:
                    entry = (str(image), name)
                    (unresolved_weak if item["weak"] else missing_libraries).add(entry)
                visit(target, runpaths)

        def exported(image, symbol, seen):
            if image is None or image in seen:
                return False
            if image in self.host_images:
                return symbol in self.host_images[image]
            seen.add(image)
            return symbol in self.exports(image) or any(
                exported(dep, symbol, seen) for dep, reexport in graph[image] if reexport
            )

        visit(main)
        if framework is not None:
            visit(framework, main_runpaths)
        for image, edges in graph.items():
            info = self.inspect(image)
            imports = {}
            for kind in ("chained", "legacy"):
                if error := info.get(f"{kind}_import_error"):
                    raise ValueError(f"{image}: {error}")
                for item in info.get(f"{kind}_imports", []):
                    key = (item["ordinal"], item["name"])
                    imports[key] = imports.get(key, True) and item["weak"]
            for item in info["imports"]:
                ordinal = {255: -1, 254: -2}.get(item["ordinal"], item["ordinal"])
                imports.setdefault((ordinal, item["name"]), item["weak"])
            for (ordinal, symbol), weak in imports.items():
                entry = (str(image), symbol)
                if 0 < ordinal <= len(edges):
                    target = edges[ordinal - 1][0]
                    if self.harmony_host is not None and target in self.host_images:
                        registration = self.harmony_host.get(symbol, "unrecognized")
                        if registration != "registered":
                            harmony_host_gaps[registration].add(entry)
                    if exported(target, symbol, set()):
                        continue
                    # Loader::resolve uses all visible images as a fallback for
                    # two-level imports whose defining image is elsewhere.
                    if any(exported(candidate, symbol, set()) for candidate in graph):
                        flat_fallbacks.add(entry)
                        continue
                    found = False
                elif ordinal in (0, -1):
                    found = exported(image if ordinal == 0 else main, symbol, set())
                elif ordinal in (-2, -3):
                    found = any(exported(candidate, symbol, set()) for candidate in graph)
                else:
                    raise ValueError(f"{image}: invalid ordinal {ordinal} for {symbol}")
                if not found:
                    (unresolved_weak if weak else missing_symbols).add(entry)
                    if not weak:
                        library = info["dependencies"][ordinal - 1]["name"] if 0 < ordinal <= len(edges) else "(flat or self)"
                        missing_apis[library].add(symbol)
        report = {
            "images": len(graph),
            "missing_libraries": sorted(missing_libraries),
            "missing_symbols": sorted(missing_symbols),
            "unresolved_weak": sorted(unresolved_weak),
            "flat_fallbacks": sorted(flat_fallbacks),
            "missing_apis": {key: sorted(value) for key, value in sorted(missing_apis.items())},
            "scope": "Static Mach-O symbol table, dyld bind streams, and chained-fixup imports for the image closure, "
                     "including Mine's flat-namespace fallback.",
        }
        if self.harmony_host is not None:
            report["harmony_host_gaps"] = {state: sorted(entries)
                                           for state, entries in sorted(harmony_host_gaps.items())}
        return report


def is_macho_filetype(path, filetype):
    with path.open("rb") as stream:
        header = stream.read(16)
        if len(header) < 16:
            return False
        if header[:4] == b"\xcf\xfa\xed\xfe":
            return struct.unpack_from("<I", header, 12)[0] == filetype
        stride = {b"\xca\xfe\xba\xbe": 20, b"\xca\xfe\xba\xbf": 32}.get(header[:4])
        count, = struct.unpack_from(">I", header, 4)
        if not stride or not 0 < count <= 128:
            return False
        stream.seek(8)
        table = stream.read(count * stride)
        if len(table) != count * stride:
            return False
        length = os.fstat(stream.fileno()).st_size
        offset_format = ">I" if stride == 20 else ">Q"
        for entry in range(0, len(table), stride):
            offset, = struct.unpack_from(offset_format, table, entry + 8)
            if not 8 + len(table) <= offset <= length - 16:
                continue
            stream.seek(offset)
            header = stream.read(16)
            if len(header) == 16 and header[:4] == b"\xcf\xfa\xed\xfe" and struct.unpack_from("<I", header, 12)[0] == filetype:
                return True
    return False


def framework_executables(framework):
    framework = framework.resolve()
    versions = sorted(p for p in (framework / "Versions").glob("*") if p.is_dir() and not p.is_symlink())
    for directory in [framework, *versions]:
        name = framework.stem
        info = directory / "Resources/Info.plist"
        if info.is_file():
            try:
                metadata = plistlib.loads(info.read_bytes())
                if isinstance(metadata, dict):
                    name = metadata.get("CFBundleExecutable", name)
            except (OSError, ValueError, plistlib.InvalidFileException):
                name = framework.stem
        if not isinstance(name, str) or not name or name in (".", "..") or Path(name).name != name:
            continue
        candidate = (directory / name).resolve()
        if candidate.is_relative_to(framework) and candidate.is_file() and is_macho_filetype(candidate, 6):
            yield candidate
            if directory == framework:
                return  # A valid top-level binary selects the current version.


def entry_points(image, embedded, bare=False, frameworks=False):
    yield image
    if not embedded or not image.is_dir():
        return
    # Each helper has its own @executable_path and dyld closure. Walk the
    # physical tree so framework aliases do not duplicate nested processes.
    bundles, executables = [image], []
    for directory, children, files in os.walk(image):
        children.sort()
        bundle = Path(directory)
        if bundle != image and bundle.suffix in (".app", ".xpc", ".appex"):
            bundles.append(bundle)
            yield bundle
        if frameworks and bundle.suffix == ".framework":
            yield from framework_executables(bundle)
        if bare:
            for name in sorted(files):
                path = bundle / name
                if not path.is_symlink() and path.is_file() and is_macho_filetype(path, 2):
                    executables.append(path)
    if bare:
        declared = set()
        for bundle in bundles:
            try:
                declared.add(bundle_executable(bundle).resolve())
            except (OSError, ValueError, plistlib.InvalidFileException):
                continue  # The ordinary bundle audit reports this separately.
        yield from (path for path in executables if path.resolve() not in declared)


def bundle_executable(bundle):
    with (bundle / "Contents/Info.plist").open("rb") as stream:
        name = plistlib.load(stream).get("CFBundleExecutable")
    if not isinstance(name, str) or not name or name in (".", "..") or Path(name).name != name:
        raise ValueError("Invalid CFBundleExecutable")
    return bundle / "Contents/MacOS" / name


def summarize_host_fallbacks(reports, runtime):
    fallbacks = defaultdict(lambda: defaultdict(lambda: {"inputs": set(), "entries": set(), "importers": set()}))
    for entry, report in reports.items():
        for state, imports in report.get("harmony_host_gaps", {}).items():
            for importer, symbol in imports:
                image = Path(importer)
                if image.is_relative_to(runtime):
                    importer = "/" + image.relative_to(runtime).as_posix()
                row = fallbacks[state][symbol]
                row["inputs"].add(report["input"])
                row["entries"].add(entry)
                row["importers"].add(importer)
    return {
        state: {symbol: {key: sorted(values) for key, values in scope.items()}
                for symbol, scope in sorted(symbols.items())}
        for state, symbols in sorted(fallbacks.items())
    }


def compare_matrices(baseline, current):
    before, after = baseline["inputs"], current["inputs"]
    common = before.keys() & after.keys()
    readable = {entry for entry in common if "error" not in before[entry] and "error" not in after[entry]}

    def gaps(matrix):
        return {(library, symbol, entry) for library, symbols in matrix["gaps"].items()
                for symbol, entries in symbols.items() for entry in entries if entry in readable}

    previous, latest = gaps(baseline), gaps(current)
    comparison = {
        "comparable_entries": len(readable),
        "resolved": sorted(previous - latest),
        "new_gaps": sorted(latest - previous),
        "newly_readable": sorted(entry for entry in common if "error" in before[entry] and "error" not in after[entry]),
        "new_errors": sorted(entry for entry in common if "error" not in before[entry] and "error" in after[entry]),
        "new_entries": sorted(after.keys() - before.keys()),
        "omitted_entries": sorted(before.keys() - after.keys()),
    }
    if "harmony_host_fallbacks" in baseline and "harmony_host_fallbacks" in current:
        def host_fallbacks(matrix):
            return {(state, symbol, entry) for state, symbols in matrix["harmony_host_fallbacks"].items()
                    for symbol, scope in symbols.items() for entry in scope["entries"] if entry in readable}

        previous_host, latest_host = host_fallbacks(baseline), host_fallbacks(current)
        comparison["harmony_host_fallbacks"] = {
            "removed": sorted(previous_host - latest_host),
            "added": sorted(latest_host - previous_host),
        }
    return comparison


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mine", type=Path, required=True)
    parser.add_argument("--runtime", type=Path, required=True)
    parser.add_argument("--hap", type=Path, help="limit runtime libraries to byte-identical entries in this release HAP")
    parser.add_argument("--matrix", type=Path, help="also write counts per input and shared gaps by install name and API")
    parser.add_argument("--baseline-matrix", type=Path,
                        help="compare with an earlier matrix and reuse its exact entry points when no images are given")
    parser.add_argument("--arch", choices=("arm64", "x86_64"), default="arm64")
    parser.add_argument("--host-stub", action="append", type=Path, default=[],
                        help="same-build host import declarations, repeat for separate host images")
    parser.add_argument("--harmony-repo", type=Path,
                        help="check ARM64 host declarations against this Mine checkout's Harmony resolver")
    parser.add_argument("--entry-only", action="store_true", help="skip embedded app, XPC and app-extension bundles")
    parser.add_argument("--include-bare-executables", action="store_true",
                        help="audit Mach-O executables shipped outside bundle entry declarations")
    parser.add_argument("--include-bundled-frameworks", action="store_true",
                        help="audit bundled frameworks in the context of their enclosing executable")
    parser.add_argument("--jobs", type=int, default=1, help="number of entry closures to inspect concurrently")
    parser.add_argument("--llvm-objdump", default="llvm-objdump")
    parser.add_argument("--llvm-nm", default="llvm-nm")
    parser.add_argument("images", type=Path, nargs="*", help=".app bundles, Mach-O executables and helper binaries")
    args = parser.parse_args()
    if args.entry_only and (args.include_bare_executables or args.include_bundled_frameworks):
        parser.error("bare executable and bundled framework discovery require embedded entry discovery")
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    if args.baseline_matrix and not args.matrix:
        parser.error("--baseline-matrix requires --matrix")
    baseline = None
    owners = {}
    if args.baseline_matrix:
        baseline = json.loads(args.baseline_matrix.read_text(encoding="utf-8"))
        if baseline.get("architecture", args.arch) != args.arch:
            parser.error("--baseline-matrix architecture differs from --arch")
        if not args.images:
            inputs = baseline.get("inputs")
            if not isinstance(inputs, dict) or any(
                not entry or not isinstance(row, dict) or not isinstance(row.get("input"), str) or not row["input"]
                for entry, row in inputs.items()
            ):
                parser.error("--baseline-matrix has invalid entry points or sample paths")
            if args.entry_only or args.include_bare_executables or args.include_bundled_frameworks:
                args.images = list(dict.fromkeys(Path(row["input"]) for row in inputs.values()))
            else:
                owners = {Path(entry): Path(row["input"]) for entry, row in inputs.items()}
    if not args.images and not owners:
        parser.error("supply image paths or a --baseline-matrix containing entry points")
    if args.harmony_repo and (args.arch != "arm64" or not args.host_stub):
        parser.error("--harmony-repo requires ARM64 and --host-stub")
    package = None
    if args.hap:
        with ZipFile(args.hap) as hap:
            package = ZipFile(BytesIO(hap.read("resources/rawfile/mine-arm64-runtime.zip")))
    audit = Audit(args.mine.resolve(), args.runtime.resolve(), args.arch, args.llvm_objdump,
                  args.llvm_nm, args.host_stub, package, args.harmony_repo)
    for image in sorted(args.images, key=lambda path: len(path.parts)):
        for entry in entry_points(image, not args.entry_only, args.include_bare_executables, args.include_bundled_frameworks):
            owners.setdefault(entry, image)
    def inspect_entry(entry):
        try:
            executable = bundle_executable(entry) if entry.is_dir() else entry
            owner = owners[entry]
            framework = None
            if owner.is_dir() and not entry.is_dir():
                bundle = next((p for p in entry.parents if p.suffix in (".app", ".xpc", ".appex")), None)
                if bundle and any(p.suffix == ".framework" for p in entry.relative_to(bundle).parents) and is_macho_filetype(entry, 6):
                    executable = bundle_executable(bundle)
                    framework = entry.resolve()
            report = audit.audit(executable.resolve(), framework)
        except (OSError, ValueError, plistlib.InvalidFileException) as error:
            report = {"error": str(error)}
        return str(entry), {**report, "input": str(owners[entry])}

    if args.jobs == 1:
        reports = dict(map(inspect_entry, owners))
    else:
        with ThreadPoolExecutor(max_workers=args.jobs) as pool:
            reports = dict(pool.map(inspect_entry, owners))
    if package:
        package.close()
    if args.matrix:
        counts = {}
        gaps = defaultdict(lambda: defaultdict(set))
        for image, row in reports.items():
            if "error" in row:
                counts[image] = {"input": row["input"], "error": row["error"]}
                continue
            counts[image] = {"input": row["input"], "images": row["images"], "missing_libraries": len(row["missing_libraries"]),
                             "missing_symbol_imports": len(row["missing_symbols"])}
            if "harmony_host_gaps" in row:
                counts[image]["harmony_host_gaps"] = {
                    key: len(entries) for key, entries in row["harmony_host_gaps"].items()
                }
            for _, library in row["missing_libraries"]:
                gaps[library]["(missing library)"].add(image)
            for library, symbols in row["missing_apis"].items():
                for symbol in symbols:
                    gaps[library][symbol].add(image)
        matrix = {"architecture": args.arch, "inputs": counts, "gaps": {library: {s: sorted(apps) for s, apps in sorted(symbols.items())}
                                             for library, symbols in sorted(gaps.items())}}
        matrix["families"] = []
        for library, symbols in gaps.items():
            entries = set().union(*symbols.values())
            products = sorted({reports[entry]["input"] for entry in entries})
            matrix["families"].append({"library": library, "inputs": products, "entries": len(entries),
                                       "missing_symbols": len(symbols.keys() - {"(missing library)"})})
        matrix["families"].sort(key=lambda row: (-len(row["inputs"]), -row["entries"], row["library"]))
        if args.harmony_repo:
            matrix["harmony_host_fallbacks"] = summarize_host_fallbacks(reports, audit.runtime)
        if baseline is not None:
            matrix["comparison"] = compare_matrices(baseline, matrix)
        if args.hap:
            with args.hap.open("rb") as stream:
                digest = hashlib.sha256()
                for chunk in iter(lambda: stream.read(1 << 20), b""):
                    digest.update(chunk)
            matrix["hap_sha256"] = digest.hexdigest()
        args.matrix.write_text(json.dumps(matrix, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(reports, indent=2))
    return int(any(row.get("error") or row["missing_libraries"] or row["missing_symbols"]
                   for row in reports.values()))


if __name__ == "__main__":
    raise SystemExit(main())
