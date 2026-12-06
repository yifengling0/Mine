#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise TextKit document and layout APIs through both guest ABIs."""

from pathlib import Path
import subprocess
import sys

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86_clang, arm_clang, linker, scratch = map(Path, sys.argv[1:])
    scratch.mkdir(parents=True, exist_ok=True)
    for arch, clang, root in (("x86_64", x86_clang, runtime), ("arm64", arm_clang, runtime / "arm64")):
        image = build(clang, linker, root, arch, scratch, "text_content_layout.m",
                      ("AppKit", "CoreGraphics", "CoreFoundation"))
        subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime, image],
                       check=True, timeout=20)


if __name__ == "__main__":
    main()
