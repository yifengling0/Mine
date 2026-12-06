#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the source-only ARM64 Mach-O native loader fixture for the HAP."""

import argparse
from contextlib import contextmanager
import json
import os
from pathlib import Path
import plistlib
import subprocess
import shutil
import zipfile


@contextmanager
def probe_objects(output):
    build = output.resolve() / ".probe-objects"
    build.mkdir()
    try:
        yield build
    finally:
        shutil.rmtree(build)


def package_application(bundle, output, arguments=()):
    bundle = bundle.resolve(strict=True)
    with (bundle / "Contents/Info.plist").open("rb") as info:
        metadata = plistlib.load(info)
    executable = metadata["CFBundleExecutable"]
    if bundle.suffix != ".app" or "/" in executable or "\\" in executable or not executable:
        raise ValueError("The bundle must contain a local CFBundleExecutable name")
    entry = bundle / "Contents/MacOS" / executable
    if not entry.is_file():
        raise FileNotFoundError(entry)
    output_entry = Path("Applications") / bundle.name
    package = output / "mine-application.zip"
    candidate = package.with_suffix(".tmp")
    with zipfile.ZipFile(candidate, "w", zipfile.ZIP_DEFLATED, compresslevel=1) as archive:
        for directory, directories, files in os.walk(bundle, followlinks=True):
            directory = Path(directory)
            # Framework aliases must resolve inside the bundle and must not
            # re-enter an ancestor of the current directory.
            ancestors = {item.resolve() for item in [directory, *directory.parents]}
            directories[:] = [name for name in directories
                              if (directory / name).resolve().is_relative_to(bundle)
                              and (directory / name).resolve() not in ancestors]
            for name in files:
                file = directory / name
                if file.is_file() and file.resolve().is_relative_to(bundle):
                    archive.write(file, (output_entry / file.relative_to(bundle)).as_posix())
    candidate.replace(package)
    manifest = {
        "title": metadata.get("CFBundleDisplayName") or metadata.get("CFBundleName") or bundle.stem,
        "executable": (output_entry / entry.relative_to(bundle)).as_posix(),
    }
    if arguments:
        manifest["arguments"] = list(arguments)
    (output / "mine-application.json").write_text(json.dumps(manifest), encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--clang", default="clang")
    parser.add_argument("--linker", default="ld64.lld")
    parser.add_argument("--output", type=Path, help="directory for staged resources")
    parser.add_argument("--runtime", type=Path, help="Phase A build/runtime/arm64 to include in the HAP")
    parser.add_argument("--host-stub", type=Path, help="Phase A libArmHost.tbd for linking the runtime probe")
    parser.add_argument("--geekbench-resources", type=Path, help="Local Geekbench 7.app/Contents/Resources for device validation")
    parser.add_argument("--application", type=Path, help="Local .app bundle for device validation")
    parser.add_argument("--application-argument", action="append", default=[],
                        help="Argument passed to the bundled application (repeatable)")
    args = parser.parse_args()
    if bool(args.runtime) != bool(args.host_stub):
        parser.error("--runtime and --host-stub must be provided together")
    if args.geekbench_resources and not args.runtime:
        parser.error("--geekbench-resources requires --runtime")
    if args.application and not args.runtime:
        parser.error("--application requires --runtime")
    if args.application_argument and not args.application:
        parser.error("--application-argument requires --application")
    if len(args.application_argument) > 32 or any(
        len(argument.encode("utf-8")) > 1024 or "\0" in argument for argument in args.application_argument
    ):
        parser.error("provide up to 32 arguments of at most 1024 UTF-8 bytes each")
    project = Path(__file__).resolve().parent
    source = project.parent / "tests/loader/guest"
    output = args.output or project / "entry/src/main/resources/rawfile"
    output.mkdir(parents=True, exist_ok=True)
    with probe_objects(output) as build:
        names = ["ohos_native_probe", "ohos_native_probe_library", "ohos_native_probe_plugin"]
        if args.runtime:
            names.append("ohos_runtime_probe")
            names.append("ohos_window_probe")
        for name in names:
            subprocess.run([args.clang, "-target", "arm64-apple-macos11", "-O2", "-ffreestanding",
                            "-fno-stack-protector", "-I", project.parent / "sdk/include",
                            "-c", source / f"{name}.c",
                            "-o", build / f"{name}.o"], check=True)
        host = build / "libArmHost.tbd"
        host.write_text(
            """--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos ]
install-name: '/usr/lib/mine/libArmHost.dylib'
exports:
  - targets: [ arm64-macos ]
    symbols: [ _mine_host_arm64_getpid, __tlv_bootstrap, _mine_host_arm64_thread_create,
               _mine_host_arm64_thread_join, _mine_host_arm64_main_thread,
               _mine_host_arm64_error, _mine_host_arm64_close, _mine_host_arm64_calloc,
               _mine_host_arm64_realloc, _mine_host_arm64_malloc_size, _mine_host_arm64_free,
               _mine_host_arm64_clock, _mine_host_arm64_mutex, _mine_host_arm64_openat,
               _mine_host_arm64_stat_at, _mine_host_arm64_unlinkat, _mine_host_arm64_write,
               _mine_host_arm64_execute_header, _mine_host_arm64_image_header,
               _mine_host_arm64_image_count, _mine_host_arm64_image_containing,
               _mine_host_arm64_unwind_sections, _mine_host_arm64_dlopen, _mine_host_arm64_dlsym,
               _mine_host_arm64_dlerror, _mine_host_arm64_dlclose, _mine_host_arm64_atexit,
               _mine_host_arm64_register_add_image, _mine_host_arm64_register_remove_image,
               _mine_host_arm64_vm_allocate, _mine_host_arm64_vm_deallocate,
               _mine_host_arm64_task_get_special_port, _mine_host_arm64_mach_port_allocate,
               _mine_host_arm64_mach_port_insert_right, _mine_host_arm64_mach_port_destroy,
               _mine_host_arm64_mach_msg ]
...
""", encoding="utf-8")
        link = [args.linker, "-arch", "arm64", "-platform_version", "macos", "12.0", "12.0", "-fixup_chains"]
        library = build / "libMineProbe.dylib"
        subprocess.run([*link, "-dylib", "-install_name", "@rpath/libMineProbe.dylib", "-o", library,
                        build / "ohos_native_probe_library.o", host], check=True)
        plugin = build / "libMineDynamic.dylib"
        subprocess.run([*link, "-dylib", "-install_name", "@rpath/libMineDynamic.dylib", "-o", plugin,
                        build / "ohos_native_probe_plugin.o", host], check=True)
        program = build / "mine-native-probe"
        subprocess.run([*link, "-e", "_main", "-rpath", "@loader_path", "-o", program,
                        build / "ohos_native_probe.o", library, host], check=True)
        for file in (library, plugin, program):
            candidate = output / (file.name + ".tmp")
            candidate.write_bytes(file.read_bytes())
            candidate.replace(output / file.name)
        if args.runtime:
            runtime = args.runtime.resolve(strict=True)
            objc_headers = args.host_stub.parent / "objc-headers"
            runtime_program = build / "mine-runtime-probe"
            subprocess.run([*link, "-e", "_main", "-o", runtime_program, "-syslibroot", runtime,
                            build / "ohos_runtime_probe.o", "-lSystem", args.host_stub], check=True)
            runtime_probes = [runtime_program]
            window_program = build / "ohos-window-probe"
            subprocess.run([*link, "-e", "_main", "-o", window_program, "-syslibroot", runtime,
                            build / "ohos_window_probe.o", "-lSystem", args.host_stub], check=True)
            runtime_probes.append(window_program)
            for name, options, libraries in (
                ("ohos_runtime_objc.m", ["-fobjc-runtime=macosx-12.0"], ["-lobjc"]),
                ("ohos_runtime_cxx.cpp", ["-fexceptions", "-fno-rtti"], ["-lc++abi", "-lunwind"]),
                ("ohos_runtime_foundation.m", ["-fobjc-runtime=macosx-12.0"], ["-framework", "Foundation", "-lobjc"]),
                ("ohos_runtime_services.m", ["-fobjc-runtime=macosx-12.0", "-fblocks"],
                 ["-framework", "Accelerate", "-framework", "IOKit", "-framework", "Foundation",
                  "-framework", "CoreFoundation", "-lobjc"]),
                ("ohos_appkit_probe.m", ["-fobjc-runtime=macosx-12.0"],
                 ["-framework", "AppKit", "-framework", "CoreGraphics", "-framework", "Foundation", "-lobjc"]),
            ):
                obj = build / (name + ".o")
                binary = build / Path(name).stem.replace("_", "-")
                subprocess.run([args.clang, "-target", "arm64-apple-macos12", "-O2", "-ffreestanding",
                                "-fno-stack-protector", "-I", project.parent / "sdk/include",
                                "-I", objc_headers,
                                *options, "-c", source / name, "-o", obj], check=True)
                subprocess.run([*link, "-e", "_main", "-o", binary, "-syslibroot", runtime,
                                "-F", runtime / "System/Library/Frameworks",
                                "-L", runtime / "usr/lib/system", obj, *libraries, "-lSystem",
                                args.host_stub], check=True)
                runtime_probes.append(binary)
            package = output / "mine-arm64-runtime.zip"
            candidate = package.with_suffix(".tmp")
            with zipfile.ZipFile(candidate, "w", zipfile.ZIP_DEFLATED, compresslevel=3) as archive:
                for executable in runtime_probes:
                    archive.write(executable, executable.name)
                for file in sorted(runtime.rglob("*")):
                    if file.is_file():
                        archive.write(file, "runtime/arm64/" + file.relative_to(runtime).as_posix())
            candidate.replace(package)
        if args.application:
            package_application(args.application, output, args.application_argument)
        if args.geekbench_resources:
            package = output / "mine-geekbench7.zip"
            candidate = package.with_suffix(".tmp")
            with zipfile.ZipFile(candidate, "w", zipfile.ZIP_DEFLATED, compresslevel=1) as archive:
                for name in ("geekbench_aarch64", "geekbench.plxr", "geekbench-workload.plxr"):
                    archive.write(args.geekbench_resources / name, name)
            candidate.replace(package)


if __name__ == "__main__":
    main()
