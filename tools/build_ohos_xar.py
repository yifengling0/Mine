#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Stage the locked XAR engine and its private dependencies for the Harmony host."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess

from fetch_sources import portable_runtime
from prepare_libxml2 import prepare_libxml2

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("ndk", "openssl", "build", "install"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--jobs", type=int, default=2)
    args = parser.parse_args()
    build = args.build.resolve()
    openssl = args.openssl.resolve()
    ndk = args.ndk.resolve()
    resources = list((ndk / "llvm/lib/clang").glob("*/lib/aarch64-linux-ohos/libclang_rt.builtins.a"))
    if len(resources) != 1 or not (openssl / "lib/libcrypto.a").is_file():
        parser.error("an ARM64 Harmony NDK and a Harmony OpenSSL install are required")
    compiler = shutil.which("clang")
    if not compiler:
        parser.error("Clang is required on the build host")

    lock = json.loads((ROOT / "third_party/sources.lock.json").read_text())
    components = {item["name"]: item for item in lock["components"]}

    def source(name, required):
        item = components[name]
        path = ROOT / ".cache/sources" / item["source_directory"]
        return path if (path / required).is_file() else portable_runtime(name)

    def run(command, **options):
        subprocess.run(command, check=True, **options)

    for directory in ("bin", "lib", "objects", "xar", "xz"):
        (build / directory).mkdir(parents=True, exist_ok=True)
    clang = build / "bin/ohos-clang"
    compiler_flags = [compiler, "--target=aarch64-linux-ohos", f"--sysroot={ndk / 'sysroot'}",
                      "-resource-dir", resources[0].parents[2], "-fPIC"]
    clang.write_text(f"#!/bin/sh\nexec {shlex.join(map(str, compiler_flags))} \"$@\"\n")
    clang.chmod(0o755)

    def compile_library(name, source_path, recipe, flags):
        def compile_object(file):
            output = build / "objects" / f"{name}-{Path(file).stem}.o"
            run([clang, "-std=gnu17", "-O2", *flags, "-c", source_path / file, "-o", output])
            return output

        with ThreadPoolExecutor(max_workers=args.jobs) as pool:
            objects = list(pool.map(compile_object, recipe["sources"]))
        output = build / "lib" / f"lib{name}.a"
        run(["llvm-ar", "rcs", output, *objects])
        return output

    xml = components["libxml2"]
    xml_source = source("libxml2", "parser.c")
    xml_recipe = json.loads((ROOT / xml["recipe"]).read_text())
    xml_config = prepare_libxml2(ROOT, build, xml_source, xml, xml_recipe)
    xml_flags = ["-I", xml_config, "-I", xml_source / "include"]
    xml_library = compile_library("xml2", xml_source, xml_recipe, xml_flags)
    bz_source = source("bzip2", "bzlib.c")
    bz_recipe = json.loads((ROOT / components["bzip2"]["recipe"]).read_text())
    bz_library = compile_library("bz2", bz_source, bz_recipe, [])

    xml_config_tool = build / "bin/xml2-config"
    xml_config_tool.write_text(
        '#!/bin/sh\ncase "$1" in\n'
        f"  --cflags) printf '%s\\n' {shlex.quote(shlex.join(map(str, xml_flags)))} ;;\n"
        f"  --libs) printf '%s\\n' {shlex.quote(f'-L{build / "lib"} -lxml2 -lz')} ;;\n"
        f"  --version) printf '%s\\n' {xml['version']} ;;\nesac\n")
    xml_config_tool.chmod(0o755)

    xar_source = source("xar", "xar/configure") / "xar"
    xar_build = build / "xar"
    lzma_source = source("liblzma", "configure")
    lzma_build = build / "xz"
    lzma_install = lzma_build / "install"
    host = subprocess.check_output(["cc", "-dumpmachine"], text=True).strip()
    env = {
        **os.environ, "CC": str(clang), "AR": "llvm-ar", "RANLIB": "llvm-ranlib",
        "CFLAGS": "-O2",
        "LDFLAGS": shlex.join(["-nostartfiles", "-Wl,-e,main", "-unwindlib=none",
                               f"-L{build / 'lib'}", f"-L{openssl / 'lib'}"]),
    }
    run(["sh", lzma_source / "configure", "--host=aarch64-linux-gnu", f"--build={host}",
         f"--prefix={lzma_install}", "--disable-shared", "--enable-static", "--disable-nls",
         "--disable-xz", "--disable-xzdec", "--disable-lzmadec", "--disable-lzmainfo",
         "--disable-scripts", "--disable-doc"], cwd=lzma_build, env=env)
    run(["make", "-C", "src/liblzma", f"-j{args.jobs}", "install"], cwd=lzma_build, env=env)
    lzma_library = lzma_install / "lib/liblzma.a"
    env["CPPFLAGS"] = shlex.join([f"-I{openssl / 'include'}", f"-I{bz_source}",
                                  f"-I{lzma_install / 'include'}"])
    run(["sh", xar_source / "configure", "--host=aarch64-linux-gnu", f"--build={host}",
         "--disable-shared", "--enable-static", f"--with-xml2-config={xml_config_tool}",
         f"--with-lzma={lzma_install}"],
        cwd=xar_build, env=env)
    run(["make", "-B", f"-j{args.jobs}", "lib_static"], cwd=xar_build, env=env)

    libraries = [xar_build / "lib/libxar.a", xml_library, bz_library, lzma_library]
    imports = subprocess.check_output(["llvm-nm", "--undefined-only", libraries[0]], text=True)
    if " lzma_code" not in imports or " BZ2_bzCompress" not in imports:
        raise RuntimeError("XAR archive must include both LZMA and bzip2 support")
    run([clang, "-shared", "-nostartfiles", "-unwindlib=none", "-Wl,--no-undefined,--whole-archive",
         *libraries, "-Wl,--no-whole-archive", openssl / "lib/libcrypto.a", "-lz", "-lm", "-ldl",
         "-o", build / "lib/xar-link-check.so"])
    for directory in ("include", "lib"):
        (args.install / directory).mkdir(parents=True, exist_ok=True)
    for library in libraries:
        shutil.copyfile(library, args.install / "lib" / library.name)
    shutil.copyfile(xar_build / "include/xar.h", args.install / "include/xar.h")


if __name__ == "__main__":
    main()
