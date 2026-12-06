#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise PAC evaluation and run-loop delivery through both guest runtimes."""

from pathlib import Path
import subprocess
import sys

from check_nsxpc_mach_service import build


def main():
    mine, workspace, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    work = workspace / "probes/cf-proxy-pac"
    work.mkdir(parents=True, exist_ok=True)
    runtime = workspace / "runtime"
    for arch, clang in (("x86_64", x86_clang), ("arm64", arm_clang)):
        guest = runtime if arch == "x86_64" else runtime / "arm64"
        image = build(clang, linker, guest, arch, work, "cf_proxy_pac.m",
                      ("CoreFoundation", "CFNetwork"))
        script = work / f"{arch}.pac"
        try:
            subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime, image, script],
                           timeout=15, check=True)
        finally:
            script.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
