#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Validate host memory calls over separate adjacent ARM64 guest mappings."""

import subprocess
import sys
from pathlib import Path


def main():
    mine, build, clang, linker = map(Path, sys.argv[1:])
    runtime = build / "runtime"
    arm64 = runtime / "arm64"
    root = Path(__file__).resolve().parents[2]
    work = build / "probes/arm64-vm-span"
    work.mkdir(parents=True, exist_ok=True)
    obj = work / "vm_span.o"
    image = work / "vm_span"
    resource = subprocess.check_output([clang, "-print-resource-dir"], text=True).strip()
    subprocess.run([clang, "-target", "arm64-apple-macos11.0", "-nostdinc",
                    "-I", root / "sdk/include", "-isystem", Path(resource) / "include",
                    "-O1", "-fno-builtin", "-c", root / "tests/loader/guest/arm64/vm_span.c",
                    "-o", obj], check=True)
    subprocess.run([linker, "-Z", "-arch", "arm64", "-platform_version", "macos", "11.0", "26.1",
                    "-no_fixup_chains", "-syslibroot", arm64, obj,
                    arm64 / "usr/lib/libSystem.B.dylib", "-o", image], check=True)

    for mode in (None, "readonly", "gap"):
        result = subprocess.run([mine, "run", "--arch", "arm64", "--runtime", runtime, image,
                                 *([mode] if mode else [])], text=True, capture_output=True, timeout=12)
        if mode is None:
            if result.returncode or "ARM64 contiguous VM span passed" not in result.stdout:
                raise RuntimeError(result.stdout + result.stderr)
        elif (result.returncode != 125 or "span before denied access" not in result.stdout
              or "ARM64 access at" not in result.stderr):
            raise RuntimeError(f"{mode} returned {result.returncode}: {result.stdout}{result.stderr}")
    print("ARM64 adjacent VM ranges, protection changes, and unmapped gaps passed")


if __name__ == "__main__":
    main()
