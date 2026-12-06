#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Run the Darwin termios, curses, panel, and libedit APIs through a host PTY."""

from pathlib import Path
import shlex
import shutil
import subprocess
import sys


def main():
    mine, build, clang, linker = map(Path, sys.argv[1:])
    script = shutil.which("script")
    if not script:
        return 77
    root = Path(__file__).resolve().parents[2]
    runtime = build / "runtime/arm64"
    obj = build / "ncurses-guest-arm64/terminal-controls.o"
    image = obj.with_suffix("")
    resource = Path(subprocess.check_output([clang, "-print-resource-dir"], text=True).strip())
    subprocess.run([clang, "-target", "arm64-apple-macos11.0", "-ffreestanding", "-fno-builtin",
                    "-nostdinc", "-isystem", resource / "include", "-I", root / "sdk/include",
                    "-DMINE_TEST_CURSES", "-c", Path(__file__).with_name("guest") / "terminal_controls.c",
                    "-o", obj], check=True)
    subprocess.run([linker, "-arch", "arm64", "-platform_version", "macos", "11.0", "26.1",
                    "-fixup_chains", "-Z", "-syslibroot", runtime, obj,
                    runtime / "usr/lib/libncurses.5.4.dylib", runtime / "usr/lib/libpanel.5.4.dylib",
                    runtime / "usr/lib/libedit.3.dylib", runtime / "usr/lib/libSystem.B.dylib",
                    "-o", image], check=True)
    command = shlex.join(map(str, [mine, "run", "--arch", "arm64", "--runtime", runtime.parent, image]))
    result = subprocess.run([script, "--quiet", "--return", "-c", command, "/dev/null"],
                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            timeout=20, check=False)
    if result.returncode or b"Mine terminal ABI60" not in result.stdout:
        sys.stderr.buffer.write(result.stdout)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
