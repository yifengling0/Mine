#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise SwiftUI labeled content in an offscreen AppKit hosting view."""

import argparse
import json
from pathlib import Path
import subprocess


def check(mine, build, linker, arch, file_dialog_directory):
    arm = arch == "arm64"
    work = build / ("swift-arm64-ui" if arm else "swift-ui")
    runtime = build / ("runtime/arm64" if arm else "runtime")
    commands = json.loads((work / "commands.json").read_text())["commands"]
    compile_command = next(c["command"] for c in commands if c["name"] == "SwiftUI-source")
    flags = compile_command[:compile_command.index("-emit-object")]
    swift_runtime = build / ("swift-arm64" if arm else "swift-runtime")
    flags += ["-I", swift_runtime / "resource/macosx"]
    obj = work / "LabeledContentProbe.o"
    source = Path(__file__).resolve().parents[1] / "abi/swift-labeled-content.swift"
    subprocess.run([*flags, "-emit-object", "-module-name", "LabeledContentProbe",
                    "-o", obj, source], check=True, timeout=30)

    libraries = runtime / "usr/lib"
    frameworks = runtime / "System/Library/Frameworks"
    program = work / "LabeledContentProbe"
    extra_libraries = ([libraries / "swift/libswiftUniformTypeIdentifiers.dylib"]
                       if "MINE_HAS_SWIFT_UTI" in flags else [])
    if file_dialog_directory is not None and not extra_libraries:
        raise RuntimeError(f"{arch} SwiftUI was built without UniformTypeIdentifiers")
    subprocess.run([
        linker, "-Z", "-arch", arch, "-platform_version", "macos", "15.0", "26.1",
        "-no_fixup_chains", "-syslibroot", runtime, "-L", libraries / "swift", "-F", frameworks,
        obj, "-framework", "SwiftUI", "-framework", "AppKit", "-framework", "Foundation",
        "-framework", "Accessibility", "-framework", "CoreGraphics",
        libraries / "libSystem.B.dylib", libraries / "libobjc.A.dylib",
        libraries / "swift/libswiftCore.dylib", libraries / "swift/libswift_Concurrency.dylib",
        libraries / "swift/libswiftObjectiveC.dylib",
        *extra_libraries, "-o", program,
    ], check=True, timeout=30)

    command = [mine, "run", "--arch", arch, "--runtime", build / "runtime", program]
    if file_dialog_directory is not None:
        command.append(file_dialog_directory)
    subprocess.run(command, check=True, timeout=25)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("mine", "build", "linker"):
        parser.add_argument("--" + name, required=True, type=lambda path: Path(path).absolute())
    parser.add_argument("--file-dialog-directory", type=lambda path: Path(path).absolute(),
                        help="run file-panel checks inside an empty directory with a Wayland compositor")
    args = parser.parse_args()
    directory = args.file_dialog_directory
    if directory is not None and (not directory.is_dir() or any(directory.iterdir())):
        parser.error("--file-dialog-directory must point to an empty directory")
    for arch in ("x86_64", "arm64"):
        check(args.mine, args.build, args.linker, arch, directory)


if __name__ == "__main__":
    main()
