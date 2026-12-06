#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Run the public JavaScriptCore C API against the host engine on both guest ABIs."""

from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    with TemporaryDirectory(prefix="mine-javascriptcore-") as scratch:
        for arch, clang in (("x86_64", x86_clang), ("arm64", arm_clang)):
            for source in ("javascriptcore_values.c", "javascriptcore_virtual_machine.m"):
                image = build(clang, linker, runtime if arch == "x86_64" else runtime / "arm64",
                              arch, Path(scratch), source, ("CoreFoundation", "JavaScriptCore"))
                result = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime, image],
                                        capture_output=True, text=True, timeout=15)
                if result.returncode:
                    raise RuntimeError(f"{arch} {source}: exit {result.returncode}\n{result.stdout}{result.stderr}")
                print(f"{arch}: {result.stdout.strip()}")


if __name__ == "__main__":
    main()
