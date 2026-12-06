#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build ordinary Swift Mach-O clients of both runtimes and verify the linked overlays."""
import argparse
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[2]


def run(arguments, timeout=30):
    result = subprocess.run([str(arg) for arg in arguments], capture_output=True, text=True, timeout=timeout)
    if result.returncode:
        raise RuntimeError(f'{arguments[0]} exited with {result.returncode}:\n{result.stdout}{result.stderr[-6000:]}')
    return result


def set_fixture_rotation(clip):
    data = bytearray(clip.read_bytes())
    # The synthetic fixture writes its video track first with a version-zero
    # track header. Apply a 90-degree display matrix and preserve its frame size.
    header = data.index(b'tkhd') + 4
    if data[header] != 0 or struct.unpack_from('>II', data, header + 76) != (160 << 16, 90 << 16):
        raise RuntimeError('Unexpected video track header in synthetic media fixture')
    struct.pack_into('>9i', data, header + 40, 0, 1 << 16, 0, -1 << 16, 0, 0, 90 << 16, 0, 1 << 30)
    clip.write_bytes(data)


def check_arch(args, arch, scratch, clip, packed):
    arm = arch == 'arm64'
    runtime = args.build / ('runtime/arm64' if arm else 'runtime')
    swift = args.build / ('swift-arm64' if arm else 'swift-runtime')
    av_build = args.build / ('swift-arm64-avfoundation' if arm else 'swift-avfoundation')
    sdk = av_build / 'sdk-view'
    syslib = runtime / 'usr/lib'
    swiftlib = syslib / 'swift'
    frameworks = runtime / 'System/Library/Frameworks'
    resource = swift / 'resource'
    record = json.loads((swift / 'build-record.json').read_text())
    host = Path(record.get('host_toolchain_directory', swift / 'host/swift-6.0.3-RELEASE-ubuntu22.04/usr'))
    target = f'{arch}-apple-macosx15.0'
    clang = args.clang_arm if arm else args.clang_x86
    c_headers = Path(run([clang, '-print-resource-dir']).stdout.strip()) / 'include'

    def compile_client(source, extra=()):
        obj = scratch / (source.stem + '.o')
        run([host / 'bin/swift-frontend', '-emit-object', '-o', obj, '-target', target,
             '-module-name', 'Mine' + source.stem + 'Probe',
             '-enable-objc-interop', '-O', '-resource-dir', resource, '-I', resource / 'macosx',
             '-I', sdk, '-module-cache-path', scratch / 'clang-cache',
             '-runtime-compatibility-version', 'none', '-disable-all-autolinking',
             '-disable-implicit-concurrency-module-import', '-disable-implicit-string-processing-module-import',
             '-disable-objc-attr-requires-foundation-module', '-Xcc', '-nostdinc', '-Xcc', '-fblocks',
             '-Xcc', '-I' + str(sdk), '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include',
             *extra, source])
        return obj

    def launch(obj, overlays, native, *parameters):
        program = scratch / obj.stem
        dependencies = [swiftlib / f'libswift{name}.dylib' for name in
                        ['Core', 'ObjectiveC', *overlays]]
        normal_frameworks = [
            frameworks / f'{name}.framework/Versions/{"C" if name == "Foundation" else "A"}/{name}'
            for name in {'Foundation': None, **dict.fromkeys(native)}
        ]
        guest_objects = args.build / ('arm64-objects' if arm else 'guest-objects')
        run([args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', '15.0', '15.6',
             '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime,
             '-L', guest_objects, obj, *normal_frameworks, *dependencies,
             syslib / 'libobjc.A.dylib', syslib / 'libSystem.B.dylib', '-o', program])
        return run([args.mine, 'run', '--arch', arch, '--runtime', args.build / 'runtime',
                    program, *parameters])

    sources = ROOT / 'tests/abi/swift-media-overlays'
    # Use the existing C/Swift struct and arithmetic oracle. Its C helper must
    # be linked alongside the Swift executable rather than imported at runtime.
    oracle = ROOT / 'tests/abi/swift-coremedia'
    helper = scratch / 'CMProbe.o'
    run([clang, '-target', target, '-nostdinc', '-isystem', sdk, '-isystem', c_headers,
         '-fblocks', '-Wno-nullability-completeness', '-c', oracle / 'CMProbe.m', '-o', helper])
    cm = compile_client(oracle / 'CoreMedia.swift', ('-I', oracle))
    # Merge the two test objects as linker inputs via the same normal link.
    coremedia = scratch / 'CoreMedia'
    run([args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', '15.0', '15.6',
         '-no_fixup_chains', '-syslibroot', runtime, cm, helper,
         frameworks / 'CoreMedia.framework/Versions/A/CoreMedia',
         swiftlib / 'libswiftCoreMedia.dylib', swiftlib / 'libswiftCore.dylib',
         syslib / 'libSystem.B.dylib', '-o', coremedia])
    time_probe = run([args.mine, 'run', '--arch', arch, '--runtime', args.build / 'runtime', coremedia])
    if 'real CoreMedia checks 52' not in time_probe.stdout:
        raise RuntimeError(time_probe.stdout)

    transient = scratch / 'removed.mp4'
    shutil.copyfile(clip, transient)
    media_probe = launch(compile_client(sources / 'Asset.swift', ('-parse-as-library',)),
                         ('AVFoundation', 'CoreMedia', 'Foundation', '_Concurrency'),
                         ('AVFoundation', 'CoreMedia'), clip, transient)
    if 'batch loaded duration and two real media tracks' not in media_probe.stdout:
        raise RuntimeError(media_probe.stdout)

    services = launch(compile_client(sources / 'Services.swift'),
                      ('AppleArchive', 'System', 'os', 'OSLog', 'Foundation'), ('OSLog',), packed)
    if ('overlay value=37 secret=<private>' not in services.stderr or '97123' in services.stderr
            or services.stderr.count('signpost=verify') != 2):
        raise RuntimeError(services.stderr)
    print(f'{arch}: CoreMedia C/Swift ABI, asynchronous media properties, file decompression and OSLog queries passed')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('mine', 'build', 'linker', 'clang-x86', 'clang-arm'):
        parser.add_argument('--' + name, required=True, type=lambda path: Path(path).absolute())
    args = parser.parse_args()
    ffmpeg = shutil.which('ffmpeg')
    if not ffmpeg:
        print('Swift media overlay test requires ffmpeg for its synthetic clip')
        return 77
    with tempfile.TemporaryDirectory(prefix='mine-swift-media-') as temp:
        scratch = Path(temp)
        clip = scratch / 'known.mp4'
        run([ffmpeg, '-v', 'error', '-f', 'lavfi', '-i', 'color=size=160x90:rate=10',
             '-f', 'lavfi', '-i', 'sine=sample_rate=48000:frequency=1000',
             '-t', '1.2', '-c:v', 'mpeg4', '-c:a', 'aac', '-threads', '1', clip])
        set_fixture_rotation(clip)
        payload = b'mine-archive\n' * 1024
        encoded = zlib.compress(payload)
        packed = scratch / 'archive.pbzz'
        packed.write_bytes(b'pbzz' + struct.pack('>QQQ', len(payload), len(payload), len(encoded)) + encoded)
        for arch in ('x86_64', 'arm64'):
            arch_scratch = scratch / arch
            arch_scratch.mkdir()
            check_arch(args, arch, arch_scratch, clip, packed)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
