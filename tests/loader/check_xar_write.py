#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Write and reopen a XAR with archive properties on both guest ABIs."""
from pathlib import Path
import subprocess
import sys


def main():
    mine, build, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    root = Path(__file__).resolve().parents[2]
    workspace = build / "probes/xar-write"
    workspace.mkdir(parents=True, exist_ok=True)
    for arch, clang in (("x86_64", x86_clang), ("arm64", arm_clang)):
        runtime = build / "runtime"
        guest = runtime if arch == "x86_64" else runtime / "arm64"
        image = workspace / arch
        obj = image.with_suffix(".o")
        resource_dir = subprocess.check_output([clang, "-print-resource-dir"], text=True).strip()
        subprocess.run([clang, "-target", f"{arch}-apple-macos11.0", "-nostdinc", "-isystem",
                        Path(resource_dir) / "include", "-I", root / "sdk/include", "-c",
                        Path(__file__).with_name("guest") / "xar_write.c", "-o", obj], check=True)
        subprocess.run([linker, "-arch", arch, "-platform_version", "macos", "11.0", "26.1",
                        "-no_fixup_chains", "-Z", "-syslibroot", guest, obj,
                        guest / "usr/lib/libxar.1.dylib", guest / "usr/lib/libSystem.B.dylib",
                        "-o", image], check=True)
        archive, source, output = (workspace / f"{arch}-{name}" for name in
                                   ("archive.xar", "source", "output"))
        source.write_text("XAR data from a file\n", encoding="utf-8")
        try:
            for codec in ("gzip", "bzip2", "lzma"):
                subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime, image,
                                archive, source, output, codec], timeout=20, check=True)
                archive.unlink()
        finally:
            for path in (archive, source, output):
                path.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
