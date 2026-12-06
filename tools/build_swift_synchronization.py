#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build Swift's Synchronization module from the same locked source as SwiftCore."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

from build_swift_runtime import sha256, swift_guest_paths, swift_source_paths, swift_target_info
from guest_versions import SDK_VERSION


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("root", "build", "guest-build", "swift-build", "runtime"):
        parser.add_argument("--" + name, type=lambda value: Path(value).resolve(), required=True)
    parser.add_argument("--linker", type=lambda value: Path(value).absolute(), required=True)
    args = parser.parse_args()
    source, host, core_record = swift_source_paths(args.swift_build)
    arch, _ = swift_target_info(core_record["target"])
    deployment = "15.0"
    target = f"{arch}-apple-macosx{deployment}"
    frontend = host / "bin/swift-frontend"
    resource = args.swift_build / "resource"
    libraries = args.runtime / "usr/lib"
    core = libraries / "swift/libswiftCore.dylib"
    darwin = libraries / "swift/libswiftDarwin.dylib"
    system = libraries / "libSystem.B.dylib"
    if (sha256(frontend) != core_record["host_frontend_sha256"] or
            sha256(core) != core_record["output_sha256"]):
        raise RuntimeError("Synchronization requires the same-build Swift compiler and Core library")
    args.build.mkdir(parents=True, exist_ok=True)

    upstream = source / "stdlib/public/Synchronization"
    atomics = upstream / "Atomics"
    inputs = sorted(atomics.glob("*.swift"))
    inputs.extend(upstream / path for path in ("Cell.swift", "Mutex/DarwinImpl.swift", "Mutex/Mutex.swift"))
    templates = sorted(atomics.glob("*.swift.gyb"))
    gyb = source / "utils/gyb.py"
    availability = source / "utils/availability-macros.def"
    record = {
        "module": "Synchronization",
        "target": target,
        "swift_core_record_sha256": sha256(args.swift_build / "build-record.json"),
        "inputs": {str(path.relative_to(source)): sha256(path)
                   for path in (*inputs, *templates, availability, gyb, source / "utils/SwiftAtomics.py")},
        "libraries": {str(path): sha256(path) for path in (core, darwin, system)},
        "commands": [],
    }

    def run(command):
        command = list(map(str, command))
        record["commands"].append(command)
        subprocess.run(command, check=True)

    generated = []
    for template in templates:
        output = args.build / template.stem
        run([sys.executable, gyb, template, "-o", output, "--line-directive", ""])
        generated.append(output)

    object_file = args.build / "Synchronization.o"
    module = resource / "macosx/Synchronization.swiftmodule"
    paths = swift_guest_paths(args.guest_build, arch)
    sdk = args.root / "sdk/include"
    definitions = [argument for line in availability.read_text().splitlines()
                   if line.strip() and not line.startswith("#") for argument in ("-define-availability", line)]
    run([frontend, "-emit-object", "-emit-module", "-emit-module-path", module, "-o", object_file,
         "-target", target, "-module-name", "Synchronization", "-module-link-name", "swiftSynchronization",
         "-parse-as-library", "-O", "-whole-module-optimization", "-enable-library-evolution",
         "-enable-builtin-module", "-enable-experimental-feature", "RawLayout",
         "-enable-experimental-feature", "StaticExclusiveOnly", "-enable-experimental-feature", "Extern",
         "-resource-dir", resource, "-I", resource / "macosx", "-I", sdk,
         "-module-cache-path", args.build / "clang-cache", "-runtime-compatibility-version", "none",
         "-disable-all-autolinking", "-disable-autolinking-runtime-compatibility-dynamic-replacements",
         "-disable-autolinking-runtime-compatibility-concurrency", "-disable-implicit-concurrency-module-import",
         "-disable-implicit-string-processing-module-import",
         "-Xcc", "-nostdinc", "-Xcc", "-I" + str(sdk), "-Xcc", "-I" + str(paths["objc"]),
         "-Xcc", "-isystem", "-Xcc", host / "lib/clang/17/include",
         *definitions, *inputs, *generated])

    destination = libraries / "swift/libswiftSynchronization.dylib"
    run([args.linker, "-Z", "-arch", arch, "-platform_version", "macos", deployment, SDK_VERSION,
         "-dylib", "-install_name", "/usr/lib/swift/libswiftSynchronization.dylib",
         "-current_version", "6.0.3", "-compatibility_version", "1.0",
         "-syslibroot", args.runtime, "-no_fixup_chains", "-no_implicit_dylibs",
         "-L", paths["host_stub"].parent, object_file, core, darwin, system, "-o", destination])
    record["outputs"] = [{"path": str(path), "sha256": sha256(path)} for path in (destination, module)]
    (args.build / "build-record.json").write_text(json.dumps(record, indent=2) + "\n")
    print(f"{arch}: Synchronization built from locked official Swift source")


if __name__ == "__main__":
    main()
