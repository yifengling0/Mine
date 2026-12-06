#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise the guest SysV IPC bridge through regular libSystem imports."""
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    with TemporaryDirectory(prefix="mine-sysvipc-") as temp:
        scratch = Path(temp)
        images = {
            arch: build(clang, linker, prefix, arch, scratch, "sysvipc_roundtrip.c")
            for arch, clang, prefix in (("x86_64", x86_clang, runtime),
                                        ("arm64", arm_clang, runtime / "arm64"))
        }
        for owner, worker in (("arm64", "arm64"), ("x86_64", "x86_64"), ("arm64", "x86_64")):
            with TemporaryDirectory(dir=scratch) as namespace:
                key = Path(namespace) / "key"
                key.touch()
                for arch, role in ((owner, "create"), (worker, "worker"), (owner, "observe")):
                    cmd = [mine, "run", "--arch", arch, "--runtime", runtime, images[arch], role, key]
                    result = subprocess.run(cmd, env=dict(os.environ, TMPDIR=namespace),
                                            capture_output=True, text=True, timeout=10)
                    if result.returncode:
                        raise RuntimeError(f"{arch} {role}: exit {result.returncode}\n{result.stdout}{result.stderr}")
                print(f"{owner}/{worker}: {result.stdout.strip()}")


if __name__ == "__main__":
    main()
