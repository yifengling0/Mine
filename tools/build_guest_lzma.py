#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the locked XZ Utils liblzma as a Mach-O guest dylib."""

import argparse
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess

from fetch_sources import portable_runtime
from guest_versions import ARM64_DEPLOYMENT_TARGET, SDK_VERSION, X86_DEPLOYMENT_TARGET


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("root", "build", "runtime", "clang", "linker", "archiver"):
        parser.add_argument(f"--{name}", type=lambda value: Path(value).absolute(), required=True)
    parser.add_argument("--arch", choices=("arm64", "x86_64"), required=True)
    args = parser.parse_args()
    components = json.loads((args.root / "third_party/sources.lock.json").read_text())["components"]
    component = next(item for item in components if item["name"] == "liblzma")
    source = args.root / ".cache/sources" / component["source_directory"]
    if not (source / "configure").is_file():
        source = portable_runtime("liblzma")

    args.build.mkdir(exist_ok=True, parents=True)
    libraries = args.runtime / "usr/lib"
    arm = args.arch == "arm64"
    minimum = ARM64_DEPLOYMENT_TARGET if arm else X86_DEPLOYMENT_TARGET
    target = f"{args.arch}-apple-macosx{minimum}"
    host = "aarch64" if arm else "x86_64"
    build_host = subprocess.check_output(["cc", "-dumpmachine"], text=True).strip()
    resources = subprocess.check_output([args.clang, "-print-resource-dir"], text=True).strip()
    config = [
        f"--host={host}-apple-darwin", f"--build={build_host}",
        "--disable-shared", "--enable-static", "--enable-threads=posix", "--disable-assembler",
        "--disable-symbol-versions", "--disable-xz", "--disable-xzdec", "--disable-lzmadec",
        "--disable-lzmainfo", "--disable-scripts", "--disable-doc", "--disable-nls", "--disable-sandbox",
    ]
    settings = {
        "CC": str(args.clang),
        "AR": str(args.archiver),
        "RANLIB": shutil.which("llvm-ranlib") or f"{shlex.quote(str(args.archiver))} s",
        "CPPFLAGS": "-D_DARWIN_C_SOURCE",
        "CFLAGS": shlex.join([
            "-target", target, "-O2", "-ffreestanding", "-fno-stack-protector",
            "-fno-vectorize", "-fno-slp-vectorize", "-nostdinc", "-isystem", f"{resources}/include",
            "-I", str(args.root / "sdk/include"),
        ]),
        "LDFLAGS": shlex.join([
            "-target", target, f"-fuse-ld={args.linker}", f"-L{libraries}",
            f"-Wl,-syslibroot,{args.runtime}", f"-Wl,-Z,-platform_version,macos,{minimum},{SDK_VERSION}",
        ]),
    }
    stamp = args.build / "mine-config.json"
    fingerprint = json.dumps([component["sha256"], config, settings])
    makefile = args.build / "src/liblzma/Makefile"
    if not makefile.is_file() or not stamp.is_file() or stamp.read_text() != fingerprint:
        env = os.environ | settings
        subprocess.run(["sh", source / "configure", *config], cwd=args.build, env=env, check=True)
        subprocess.run(["make", "-C", "src/liblzma", "clean"], cwd=args.build, check=True)
        stamp.write_text(fingerprint)

    jobs = os.environ.get("CMAKE_BUILD_PARALLEL_LEVEL") or "4"
    subprocess.run(["make", "-s", "-C", "src/liblzma", f"-j{jobs}"], cwd=args.build, check=True)
    archive = args.build / "src/liblzma/.libs/liblzma.a"
    name = "liblzma.5.dylib"
    pending = args.build / name
    subprocess.run([
        args.linker, "-dylib", "-arch", args.arch, "-platform_version", "macos", minimum, SDK_VERSION,
        "-Z", "-syslibroot", args.runtime, "-install_name", f"/usr/lib/{name}",
        "-compatibility_version", "6.0", "-current_version", "6.4", "-force_load", archive,
        libraries / "libSystem.B.dylib", "-o", pending,
    ], check=True)
    pending.replace(libraries / name)
    alias = libraries / "liblzma.dylib"
    temporary_alias = alias.with_suffix(".dylib.tmp")
    temporary_alias.unlink(missing_ok=True)
    temporary_alias.symlink_to(name)
    temporary_alias.replace(alias)


if __name__ == "__main__":
    main()
