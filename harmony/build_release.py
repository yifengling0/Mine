#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Assemble a HarmonyOS release APP or test HAP with the ARM64 runtime and notices."""

import argparse
import hashlib
import os
from pathlib import Path, PurePosixPath
import shutil
import subprocess
import time
from contextlib import ExitStack
from copy import copy
from zipfile import ZIP_DEFLATED, ZipFile


def move_resource(source, destination):
    for attempt in range(12):
        try:
            return source.rename(destination)
        except PermissionError as error:
            if getattr(error, "winerror", None) not in (5, 32, 33) or attempt == 11:
                raise
            time.sleep(0.5)


def stage_runtime(source, destination):
    with ZipFile(source) as archive, ZipFile(destination, "w", ZIP_DEFLATED) as release:
        names = [entry for entry in archive.infolist()
                 if entry.filename.startswith(("runtime/arm64/System/", "runtime/arm64/usr/"))
                 or entry.filename in {"mine-runtime-probe", "ohos-runtime-objc", "ohos-runtime-cxx",
                                       "ohos-runtime-foundation", "ohos-runtime-services",
                                       "ohos-window-probe", "ohos-appkit-probe"}]
        if not any(entry.filename == "runtime/arm64/usr/lib/libSystem.B.dylib" for entry in names):
            raise ValueError("The archive must contain the Mine ARM64 runtime")
        versions = {}
        for entry in names:
            path = PurePosixPath(entry.filename)
            if (path.parent.parent.name == "Versions" and path.parent.name != "Current"
                    and path.parent.parent.parent.name == path.name + ".framework"):
                versions.setdefault(path.parent.parent.parent / path.name, []).append(entry)
        for entry in names:
            choices = versions.get(PurePosixPath(entry.filename), [])
            if len(choices) == 1:
                # A ZIP stores the unversioned framework symlink as a copy.
                # Source that copy from the versioned binary even after an incremental update.
                data = archive.read(choices[0])
            else:
                data = archive.read(entry)
                if choices and not any(archive.read(choice) == data for choice in choices):
                    raise ValueError(f"Ambiguous runtime framework alias: {entry.filename}")
            release.writestr(copy(entry), data)


def stage_notices(source, mobilegl, destination):
    with ZipFile(destination, "w", ZIP_DEFLATED) as release:
        for name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
            release.write(source / name, name)
        for license_file in sorted((source / "third_party/licenses").glob("*.txt")):
            release.write(license_file, f"licenses/{license_file.name}")
        for name in ("third_party/hsl-sysvipc/sysvipc.c", "third_party/recipes/hsl-sysvipc.json",
                     "third_party/patches/hsl-sysvipc-darwin.patch", "src/runtime/sysvipc/darwin.c",
                     "tools/build_sysvipc.py", "sdk/include/sys/ipc.h", "sdk/include/sys/sem.h",
                     "sdk/include/sys/shm.h"):
            release.write(source / name, f"hsl-sysvipc-source/{name}")
        for name in ("LICENSE", "COPYING", "COPYING.LESSER"):
            release.write(mobilegl / name, f"MobileGL/{name}")
        cache = source / ".cache"
        sevenzip = cache / "sources/7zip-26.06"
        if (sevenzip / "CPP/7zip/Archive/IArchive.h").is_file() and (
                cache / "7zip-ohos/lib/libmine_7zip.so").is_file():
            archive = cache / "downloads/7z2606-src.tar.xz"
            with archive.open("rb") as source_archive:
                digest = hashlib.file_digest(source_archive, "sha256").hexdigest()
            if digest != "a4e374c8f864f51df48c2cfd0e1413ec3b2ea030deae852d6a655402ebb61ac4":
                raise ValueError("Unexpected 7-Zip source archive SHA-256")
            for name in ("License.txt", "copying.txt", "unRarLicense.txt"):
                release.write(sevenzip / "DOC" / name, f"7-Zip/{name}")
            release.write(archive, f"7-Zip/{archive.name}")
            recipe = source / "tools/build_ohos_dmg_reader.py"
            release.write(recipe, f"7-Zip/{recipe.name}")


def assemble(args):
    project = Path(__file__).resolve().parent
    source = project.parent
    raw = project / "entry/src/main/resources/rawfile"
    libraries = project / "entry/libs/arm64-v8a"
    mobilegl = libraries / "libMobileGL.so"
    node_dir = args.deveco / "tools/node"
    node = node_dir / ("node.exe" if os.name == "nt" else "node")
    hvigor = args.deveco / "tools/hvigor/bin/hvigorw.js"
    if mobilegl.exists():
        raise FileExistsError(mobilegl)
    backup = project / ".mine-release-rawfile-backup"
    if backup.exists():
        raise FileExistsError(backup)

    if args.output.suffix == ".app":
        target = ["assembleApp", "--mode", "project", "-p", "product=default"]
        package = project / "build/outputs/default"
    else:
        target = ["assembleHap", "--mode", "module", "-p", "module=entry@default"]
        package = project / "entry/build/default/outputs/default"
    before = {item: item.stat().st_mtime_ns for item in package.glob(f"*{args.output.suffix}")}

    staging = project / ".mine-release-stage"
    staging.mkdir(exist_ok=True)
    with ExitStack() as restore:
        resources = ["mine-arm64-runtime.zip", "mine-arm64-runtime.sha256", "mine-third-party-notices.zip", "mine-us.xkb"]
        payload = staging / "mine-arm64-runtime.zip"
        stage_runtime(args.runtime, payload)
        with payload.open("rb") as packaged_runtime:
            digest = hashlib.file_digest(packaged_runtime, "sha256").hexdigest()
        (staging / "mine-arm64-runtime.sha256").write_text(digest, encoding="ascii")
        for name in ("mine-native-probe", "libMineProbe.dylib", "libMineDynamic.dylib"):
            fixture = args.runtime.parent / name
            if fixture.is_file():
                shutil.copyfile(fixture, staging / name)
                resources.append(name)
        stage_notices(source, args.mobilegl_source, staging / "mine-third-party-notices.zip")
        shutil.copyfile(raw / "mine-us.xkb", staging / "mine-us.xkb")
        backup.mkdir()
        restore.callback(backup.rmdir)
        # DevEco can keep the rawfile directory open on Windows. Move its
        # entries individually and record each successful move for rollback.
        for original in sorted(raw.rglob("*")):
            saved = backup / original.relative_to(raw)
            if original.is_dir() and not original.is_symlink():
                saved.mkdir()
                restore.callback(saved.rmdir)
                continue
            move_resource(original, saved)
            restore.callback(move_resource, saved, original)
        for name in resources:
            staged = raw / name
            move_resource(staging / name, staged)
            restore.callback(staged.unlink)
        try:
            libraries.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(args.mobilegl_library, mobilegl)
            subprocess.run([node, hvigor, *target,
                            "-p", "buildMode=release", "--no-daemon"], cwd=project,
                           env=dict(os.environ, NODE_HOME=str(node_dir)), check=True)
            candidates = [item for item in package.glob(f"*{args.output.suffix}")
                          if item.stat().st_mtime_ns != before.get(item)]
            if not candidates:
                raise FileNotFoundError(f"Hvigor did not emit a new {args.output.suffix} package")
            result = max(candidates, key=lambda item: (item.name.endswith("-signed.hap"), item.stat().st_mtime_ns))
            args.output.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(result, args.output)
        finally:
            mobilegl.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--deveco", type=Path, required=True)
    parser.add_argument("--runtime", type=Path, required=True, help="Mine ARM64 runtime ZIP")
    parser.add_argument("--mobilegl-source", type=Path, required=True)
    parser.add_argument("--mobilegl-library", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.output.suffix not in (".app", ".hap"):
        parser.error("--output must name an .app or .hap file")
    assemble(args)


if __name__ == "__main__":
    main()
