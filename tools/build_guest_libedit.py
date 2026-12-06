#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build Apple's open-source libedit over the Mach-O guest stdio and curses."""

import argparse
from pathlib import Path
import subprocess

from fetch_sources import portable_runtime
from guest_versions import SDK_VERSION


def adapt(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"unexpected libedit source: {old}")
    return text.replace(old, new)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("root", "build", "runtime", "curses-include", "clang", "linker"):
        parser.add_argument("--" + arg, type=Path, required=True)
    args = parser.parse_args()
    source = portable_runtime("apple-libedit")
    build = args.build
    build.mkdir(parents=True, exist_ok=True)
    config = (source / "config.h").read_text()
    # Use libedit's bundled vis/unvis implementation when building against Mine.
    (build / "config.h").write_text(adapt(config, "#define HAVE_VIS 1", "#define HAVE_VIS 0"))
    tty = (source / "src/tty.c").read_text()
    (build / "tty.c").write_text(adapt(tty,
        "if (ioctl(el->el_outfd, TIOCGPGRP, &pgrp) < 0) {",
        "pgrp = tcgetpgrp(el->el_outfd);\n\tif (pgrp < 0) {"))
    compat = build / "mine-libedit.h"
    compat.write_text("#include <wchar.h>\nwchar_t *wcsdup(const wchar_t *);\n")

    resource = Path(subprocess.check_output([args.clang, "-print-resource-dir"], text=True).strip())
    compile_flags = [
        args.clang, "-target", "arm64-apple-macosx11.0", "-std=gnu17", "-O2",
        "-ffreestanding", "-fno-builtin", "-fno-stack-protector", "-fno-vectorize",
        "-fno-slp-vectorize", "-nostdinc", "-isystem", resource / "include",
        "-I", build, "-I", source, "-I", source / "src", "-I", source / "local",
        "-I", args.root / "sdk/include", "-I", args.curses_include,
        "-include", compat, "-DHAVE_CONFIG_H", "-D_DARWIN_C_SOURCE",
        "-DCTRL(c)=((c)&037)", "-Dffs=__builtin_ffs", "-Wno-nullability-completeness",
    ]
    sources = (
        "chared chartype common el eln emacs filecomplete hist history keymacro map "
        "parse prompt read readline refresh search sig terminal tokenizer unvis vi vis wcsdup"
    ).split()
    local_sources = ["fcns", "help", "historyn", "tokenizern"]
    units = [*(source / "src" / (name + ".c") for name in sources),
             *(source / "local" / (name + ".c") for name in local_sources), build / "tty.c"]
    objects = []
    for unit in units:
        output = build / unit.with_suffix(".o").name
        subprocess.run([*compile_flags, "-c", unit, "-o", output], check=True)
        objects.append(output)

    libraries = args.runtime / "usr/lib"
    name = "libedit.3.dylib"
    staging = build / name
    subprocess.run([
        args.linker, "-dylib", "-arch", "arm64", "-platform_version", "macos", "11.0", SDK_VERSION,
        "-Z", "-syslibroot", args.runtime, "-fixup_chains", "-install_name", "/usr/lib/" + name,
        "-compatibility_version", "2", "-current_version", "3",
        "-exported_symbols_list", args.root / "third_party/libedit/exports.list", *objects,
        libraries / "libncurses.5.4.dylib", libraries / "libSystem.B.dylib", "-o", staging,
    ], check=True)
    staging.replace(libraries / name)
    for alias in ("libedit.dylib", "libedit.2.dylib", "libedit.3.0.dylib"):
        path = libraries / alias
        if not path.is_symlink() or path.readlink() != Path(name):
            path.unlink(missing_ok=True)
            path.symlink_to(name)


if __name__ == "__main__":
    main()
