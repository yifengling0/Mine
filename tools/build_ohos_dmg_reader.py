#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the pinned ARM64 7-Zip reader with Linux Clang and a HarmonyOS NDK."""

import argparse
import hashlib
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tarfile

VERSION = "26.06"
ARCHIVE = "7z2606-src.tar.xz"
SHA256 = "a4e374c8f864f51df48c2cfd0e1413ec3b2ea030deae852d6a655402ebb61ac4"


def unpack(archive, directory):
    if (directory / "CPP/7zip/Bundles/Format7zF/makefile.gcc").is_file():
        return
    directory.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive) as source:
        source.extractall(directory, filter="data")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ndk", type=Path, required=True, help="HarmonyOS SDK native directory")
    parser.add_argument("--archive", type=Path, required=True, help=f"Official {ARCHIVE}")
    parser.add_argument("--build", type=Path, default=Path("build"))
    parser.add_argument("--project", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--jobs", type=int, default=min(8, os.cpu_count() or 1))
    args = parser.parse_args()
    with args.archive.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != SHA256:
            parser.error(f"Unexpected SHA-256 for {ARCHIVE}")
    build = args.build.resolve() / "ohos-dmg-reader"
    source = build / f"7zip-{VERSION}"
    unpack(args.archive, source)

    llvm = args.ndk.resolve() / "llvm"
    triple = "aarch64-linux-ohos"
    builtins, = sorted((llvm / "lib/clang").glob(f"*/lib/{triple}/libclang_rt.builtins.a"))
    resource = build / "clang-resource"
    resource_lib = resource / "lib" / triple
    resource_lib.mkdir(parents=True, exist_ok=True)
    shutil.copy2(builtins, resource_lib)
    clang_include = Path(subprocess.check_output(["clang", "-print-resource-dir"], text=True).strip()) / "include"
    include = resource / "include"
    if include.is_symlink():
        include.unlink()
    include.symlink_to(clang_include, target_is_directory=True)
    flags = shlex.join([f"--target={triple}", f"--sysroot={llvm.parent / 'sysroot'}",
                        "-resource-dir", str(resource), "-ffixed-x18"])
    format_bundle = source / "CPP/7zip/Bundles/Format7zF"
    subprocess.run(["make", "-C", str(format_bundle), "-f", "makefile.gcc",
                    "-j", str(args.jobs), "USE_CLANG=1", "O=_ohos", "PROG=libmine_7zip",
                    "CC=clang", "CXX=clang++", "CFLAGS_WARN_WALL=-Wall -Wextra",
                    f"MY_ARCH={flags}",
                    "CXX_INCLUDE_FLAGS=-isystem " + shlex.quote(str(llvm / "include/c++/v1")),
                    "LDFLAGS=-shared -nostartfiles -Wl,-soname,libmine_7zip.so -Wl,--no-undefined",
                    "LIB2=-L" + shlex.quote(str(llvm / "lib" / triple)) + " -lpthread -ldl"],
                   check=True)
    cache = args.project / ".cache"
    unpack(args.archive, cache / "sources" / source.name)
    cached_archive = cache / "downloads" / ARCHIVE
    cached_archive.parent.mkdir(parents=True, exist_ok=True)
    if args.archive.resolve() != cached_archive.resolve():
        shutil.copy2(args.archive, cached_archive)
    output = cache / "7zip-ohos/lib/libmine_7zip.so"
    output.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(format_bundle / "_ohos" / output.name, output)
    print(output)


if __name__ == "__main__":
    main()
