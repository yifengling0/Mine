#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the Netlib BLAS and LAPACK Mach-O libraries used by vecLib callers."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import tarfile

from fetch_sources import CACHE, download


INSTALL = "/System/Library/Frameworks/Accelerate.framework/Versions/A/Frameworks/vecLib.framework/Versions/A"


def sources(name, directory, url, checksum):
    archive = download({"name": name, "archive": name, "url": url, "sha256": checksum})
    result = CACHE / "sources" / directory
    if not (result / ".mine-verified-source").exists():
        with tarfile.open(archive) as package:
            package.extractall(result.parent, filter="data")
        (result / ".mine-verified-source").touch()
    return result


def compile_veclib(root, runtime, build, clang, linker):
    clapack = sources(
        "clapack-3.2.1-cmake.tgz", "clapack-3.2.1-CMAKE",
        "https://www.netlib.org/clapack/clapack-3.2.1-CMAKE.tgz",
        "0b3f782bc24845d85f36bafbff0f2f1384dc72df730fda4e7924ec1a70baca5a",
    )
    cblas = sources(
        "netlib-cblas.tgz", "CBLAS", "https://www.netlib.org/blas/blast-forum/cblas.tgz",
        "0f6354fd67fabd909baf57ced2ef84e962db58fae126e4f41b21dd4fec60a2a3",
    )
    build.mkdir(parents=True, exist_ok=True)
    # The CLAPACK tarball dates from when long was 32-bit. Darwin's legacy
    # vecLib routines still pass 32-bit INTEGER and LOGICAL on both LP64 ABIs.
    header = build / "f2c.h"
    original = (clapack / "INCLUDE/f2c.h").read_text()
    adjusted = re.sub(r"\blong int (integer|uinteger|logical|flag|ftnlen|ftnint);", r"int \1;", original)
    if not header.exists() or header.read_text() != adjusted:
        header.write_text(adjusted)

    resources = Path(subprocess.check_output([clang, "-print-resource-dir"], text=True).strip())
    flags = [
        "-target", "arm64-apple-macos11", "-std=gnu17", "-O2",
        "-ffreestanding", "-fno-stack-protector", "-fno-builtin", "-w", "-nostdinc",
        "-isystem", resources / "include", "-I", root / "sdk/include",
        "-I", cblas / "include", "-I", clapack / "INCLUDE", "-DADD_", "-DNO_BLAS_WRAP",
    ]

    def compile_one(source):
        output = build / (source.stem + ".o")
        if not output.exists() or output.stat().st_mtime_ns < max(
            source.stat().st_mtime_ns, header.stat().st_mtime_ns, Path(__file__).stat().st_mtime_ns
        ):
            includes = [] if source.is_relative_to(cblas) else [
                "-include", "stdlib.h", "-include", "stdio.h", "-include", header,
            ]
            subprocess.run([clang, *flags, *includes, "-c", source, "-o", output], check=True)
        return output

    def listed(directory, groups):
        manifest = (directory / "CMakeLists.txt").read_text()
        for group in groups:
            match = re.search(rf"\bset\({group}\s+(.*?)\)", manifest, re.S)
            if not match:
                raise ValueError(f"missing CLAPACK source group {group}")
            for filename in re.findall(r"[./\w]+\.c\b", match.group(1)):
                yield (directory / filename).resolve()

    blas_sources = sorted((clapack / "BLAS/SRC").glob("*.c"))
    blas_sources += [cblas / "src" / name for name in (
        "cblas_sgemm.c", "cblas_dgemm.c", "cblas_cgemm.c", "cblas_zgemm.c",
        "cblas_globals.c", "cblas_xerbla.c",
    )]
    lapack_sources = list(dict.fromkeys(source for source in listed(
        clapack / "SRC", ("SLASRC", "DLASRC", "CLASRC", "ZLASRC", "SCLAUX", "DZLAUX", "ALLAUX"),
    ) if source.name not in ("slamch.c", "dlamch.c")))
    lapack_sources.append(root / "src/frameworks/Accelerate/VecLibMachine.c")
    blas_sources += list(listed(clapack / "F2CLIBS/libf2c", (
        "POW", "CX", "DCX", "REAL", "DBL", "INT", "HALF", "CMP", "CHAR",
    )))
    blas_sources += [clapack / "F2CLIBS/libf2c" / name for name in ("cabs.c", "exit_.c")]
    blas_sources.append(root / "src/frameworks/Accelerate/VecLibSupport.c")
    with ThreadPoolExecutor(max_workers=8) as workers:
        blas = list(workers.map(compile_one, blas_sources))
        lapack = list(workers.map(compile_one, lapack_sources))

    system = runtime / "usr/lib/libSystem.B.dylib"
    math = runtime / "usr/lib/system/libsystem_m.dylib"
    inputs = [system, math]
    directory = runtime / INSTALL.lstrip("/")
    directory.mkdir(parents=True, exist_ok=True)

    def link(name, objects, dependencies):
        output = directory / name
        staging = build / name
        subprocess.run([
            linker, "-dylib", "-arch", "arm64", "-platform_version", "macos", "11.0", "11.0",
            "-Z", "-syslibroot", runtime,
            "-compatibility_version", "1.0", "-current_version", "1.0",
            "-install_name", f"{INSTALL}/{name}", *objects, *dependencies, *inputs, "-o", staging,
        ], check=True)
        staging.replace(output)
        return output

    blas_image = link("libBLAS.dylib", blas, [])
    link("libLAPACK.dylib", lapack, [blas_image])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("root", "runtime", "build", "clang", "linker"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    args = parser.parse_args()
    compile_veclib(args.root, args.runtime, args.build, args.clang, args.linker)


if __name__ == "__main__":
    main()
