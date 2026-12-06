#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise the VideoToolbox frame silo on both guest architectures."""

from pathlib import Path
import subprocess
import sys

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86_clang, arm_clang, linker, scratch = map(Path, sys.argv[1:])
    scratch.mkdir(parents=True, exist_ok=True)
    for arch, clang in (("x86_64", x86_clang), ("arm64", arm_clang)):
        image = build(clang, linker, runtime if arch == "x86_64" else runtime / arch,
                      arch, scratch, "vt_frame_silo.m", ("VideoToolbox", "CoreMedia", "CoreFoundation"))
        file = scratch / f"{arch}-frames.bin"
        file.unlink(missing_ok=True)
        try:
            subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime, image, file],
                           check=True, timeout=20)
        finally:
            file.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
