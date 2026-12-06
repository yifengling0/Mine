#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build Apple's open-source curses and panel libraries as Mach-O guests."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess

from fetch_sources import portable_runtime


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("root", "build", "runtime", "clang", "linker", "archiver"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    args = parser.parse_args()
    components = json.loads((args.root / "third_party/sources.lock.json").read_text())["components"]
    component = next(item for item in components if item["name"] == "apple-ncurses")
    source = args.root / ".cache/sources" / component["source_directory"] / "ncurses"
    if not (source / "configure").is_file():
        source = portable_runtime("apple-ncurses") / "ncurses"

    build = args.build.resolve()
    runtime = args.runtime.resolve()
    build.mkdir(parents=True, exist_ok=True)
    resource_dir = Path(subprocess.check_output([args.clang, "-print-resource-dir"], text=True).strip())
    flags = [
        "-target", "arm64-apple-macosx11.0", "-std=gnu17", "-O2",
        "-ffreestanding", "-fno-stack-protector", "-fno-builtin", "-fno-vectorize",
        "-fno-slp-vectorize", "-nostdinc", "-isystem", str(resource_dir / "include"),
        "-I", str(args.root / "sdk/include"), "-Wno-incompatible-pointer-types",
        "-Wno-int-conversion",
    ]
    availability = build / "mine-availability.h"
    availability.write_text("".join(f"#define __{platform}_AVAILABLE(...)\n"
                                    for platform in ("OSX", "IOS", "TVOS", "WATCHOS")))
    host = subprocess.check_output(["cc", "-dumpmachine"], text=True).strip()
    config = [
        "--host=aarch64-apple-darwin", f"--build={host}", "--with-build-cc=cc",
        f"--with-build-cflags=-std=gnu17 -include {shlex.quote(str(availability))}",
        "--without-progs", "--without-tests", "--without-manpages", "--without-cxx",
        "--without-cxx-binding", "--without-ada", "--without-debug", "--with-normal",
        "--without-shared", "--enable-widec", "--enable-termcap", "--enable-ext-colors",
        "--disable-db-install", "--disable-stripping", "--with-abi-version=5.4",
        "--with-bool=unsigned char", "--with-default-terminfo-dir=/usr/share/terminfo",
        "--with-fallbacks=dumb,linux,screen,screen-256color,vt100,xterm,xterm-256color",
    ]
    env = {
        **os.environ, "CC": str(args.clang), "AR": str(args.archiver),
        "RANLIB": shutil.which("llvm-ranlib") or f"{shlex.quote(str(args.archiver))} s",
        "CFLAGS": shlex.join(flags),
        "CPPFLAGS": shlex.join(["-D_DARWIN_C_SOURCE", "-include", str(availability)]),
        "LDFLAGS": shlex.join([
            f"-fuse-ld={args.linker}", f"-L{runtime / 'usr/lib'}",
            "-Wl,-platform_version,macos,11.0,26.1",
            f"-Wl,-syslibroot,{runtime}", "-Wl,-Z",
        ]),
    }
    inputs = hashlib.sha256(Path(__file__).read_bytes())
    for path in sorted((args.root / "sdk/include").rglob("*.h")):
        inputs.update(str(path.relative_to(args.root)).encode())
        inputs.update(path.read_bytes())
    fingerprint = json.dumps([component["sha256"], config, env["CC"], env["AR"],
                              env["CFLAGS"], env["CPPFLAGS"], env["LDFLAGS"], inputs.hexdigest()])
    stamp = build / "mine-config.json"

    def run(command, **kwargs):
        subprocess.run(command, cwd=build, check=True, **kwargs)

    if not (build / "Makefile").is_file() or not stamp.is_file() or stamp.read_text() != fingerprint:
        run(["sh", source / "configure", *config], env=env)
        run(["make", "-C", "ncurses", "clean"])
        run(["make", "-C", "panel", "clean"])
        stamp.write_text(fingerprint)

    run(["make", "-C", "include"])
    # Apple's generic configure leaves the Xcode declaration placeholder in
    # its generated header. nc_abi.c supplies the actual ABI entry points.
    header = build / "include/curses.h"
    contents = header.read_text()
    if "@@ABIDECLS@@" in contents:
        header.write_text(contents.replace("@@ABIDECLS@@", ""))
    jobs = os.environ.get("CMAKE_BUILD_PARALLEL_LEVEL") or "2"
    run(["make", "-C", "ncurses", f"-j{jobs}", "../lib/libncursesw.a"])
    run(["make", "-C", "panel", f"-j{jobs}", "../lib/libpanelw.a"])

    wrapper = build / "objects/nc_abi.o"
    run([args.clang, *flags, "-DHAVE_CONFIG_H", "-D_DARWIN_C_SOURCE",
         "-D_XOPEN_SOURCE_EXTENDED", "-DNDEBUG", "-include", availability,
         "-I", build / "include", "-I", source / "include", "-I", source / "ncurses",
         "-c", source / "ncurses/base/nc_abi.c", "-o", wrapper])
    libraries = runtime / "usr/lib"

    def link(name, archive, *dependencies):
        staging = build / name
        run([args.linker, "-dylib", "-arch", "arm64", "-platform_version", "macos", "11.0", "26.1",
             "-Z", "-syslibroot", runtime, "-fixup_chains",
             "-install_name", f"/usr/lib/{name}", "-compatibility_version", "5.4",
             "-current_version", "5.4", "-force_load", build / "lib" / archive, *dependencies,
             libraries / "libSystem.B.dylib", "-o", staging])
        staging.replace(libraries / name)

    curses = "libncurses.5.4.dylib"
    panel = "libpanel.5.4.dylib"
    link(curses, "libncursesw.a", wrapper)
    link(panel, "libpanelw.a", libraries / curses)
    aliases = dict.fromkeys(
        ("libcurses.dylib", "libtermcap.dylib", "libncurses.dylib", "libncurses.5.dylib"), curses)
    aliases["libpanel.dylib"] = panel
    for name, target in aliases.items():
        alias = libraries / name
        if not alias.is_symlink() or alias.readlink() != Path(target):
            alias.unlink(missing_ok=True)
            alias.symlink_to(target)


if __name__ == "__main__":
    main()
