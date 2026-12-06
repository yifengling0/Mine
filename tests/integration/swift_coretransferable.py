#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise the source-built framework through precompiled Swift ABI names."""
import argparse
import json
from pathlib import Path
import subprocess


def check(mine, build, linker, objcopy, arch):
    arm = arch == "arm64"
    work = build / ("swift-arm64-coretransferable" if arm else "swift-coretransferable")
    runtime = build / ("runtime/arm64" if arm else "runtime")
    resource = build / ("swift-arm64" if arm else "swift-runtime") / "resource"
    source = Path(__file__).resolve().parents[1] / "abi/swift-coretransferable/Transfer.swift"
    record = json.loads((work / "CoreTransferable-record.json").read_text())
    commands = record["commands"]
    obj = work / "TransferProbe.o"
    image = work / "TransferProbe"
    compile_args = commands[0]["command"]
    output = compile_args.index("-o")
    compile_args = [compile_args[0], "-emit-object", *compile_args[output:]]
    compile_args[compile_args.index("-o") + 1] = str(obj)
    compile_args[compile_args.index("-target") + 1] = arch + "-apple-macosx15.2"
    compile_args[compile_args.index("-module-name") + 1] = "MineTransferProbe"
    compile_args[compile_args.index("-resource-dir") + 1] = str(resource)
    compile_args[compile_args.index("-I") + 1] = str(resource / "macosx")
    compile_args.remove("-enable-library-evolution")
    compile_args[-1] = str(source)
    subprocess.run(compile_args, check=True, timeout=30)

    link_args = commands[-1]["command"]
    alias = link_args.index("-alias")
    original, alternate = link_args[alias + 1:alias + 3]
    subprocess.run([objcopy, f"--redefine-sym={original}={alternate}", obj], check=True, timeout=10)
    objects = link_args.index(str(work / "CoreTransferable.o"))
    framework = runtime / "System/Library/Frameworks/CoreTransferable.framework/Versions/A/CoreTransferable"
    executable_link = link_args[:link_args.index("-dylib")]
    executable_link[0] = str(linker)
    executable_link[executable_link.index("-platform_version") + 2] = "15.2"
    subprocess.run([*executable_link, obj, framework, *link_args[objects + 1:-2], "-o", image],
                   check=True, timeout=30)
    result = subprocess.run([mine, "run", "--arch", arch, "--runtime", build / "runtime", image],
                            capture_output=True, text=True, timeout=25)
    if result.returncode or "item-provider transfers passed" not in result.stdout:
        raise RuntimeError(f"{arch}: exit {result.returncode}\n{result.stdout}{result.stderr}")
    print(f"{arch}: {result.stdout.strip()}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mine", type=Path, required=True)
    parser.add_argument("--build", type=Path, required=True)
    parser.add_argument("--linker", type=Path, required=True)
    parser.add_argument("--objcopy", default="llvm-objcopy")
    args = parser.parse_args()
    for arch in ("arm64", "x86_64"):
        check(args.mine.resolve(), args.build.resolve(), args.linker.absolute(), args.objcopy, arch)


if __name__ == "__main__":
    main()
