#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compile and run the same Swift language feature client for both Mach-O architectures."""
import argparse
import datetime
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile

SOURCE = Path(__file__).resolve().parents[1] / 'abi/swift-language-overlays.swift'


def run(command):
    result = subprocess.run(command, capture_output=True, text=True, timeout=30)
    if result.returncode:
        raise RuntimeError(f'{command[0]} exited with {result.returncode}:\n{result.stdout}{result.stderr[-6000:]}')
    return result.stdout


def check(args, arch, scratch):
    arm = arch == 'arm64'
    swift = args.build / ('swift-arm64' if arm else 'swift-runtime')
    foundation_build = args.build / ('swift-arm64-foundation' if arm else 'swift-foundation')
    runtime = args.build / ('runtime/arm64' if arm else 'runtime')
    dispatch_record = args.build / ('swift-arm64-dispatch' if arm else 'swift-dispatch') / 'Dispatch-record.json'
    has_scheduler = dispatch_record.is_file() and 'combine' in json.loads(dispatch_record.read_text())
    resource = swift / 'resource'
    sdk = dispatch_record.parent / 'Dispatch-sdk' if has_scheduler else foundation_build / 'final-sdk'
    host = Path(json.loads((swift / 'build-record.json').read_text())['host_toolchain_directory'])
    obj = scratch / f'{arch}.o'
    program = scratch / arch
    run([host / 'bin/swift-frontend', '-emit-object', '-o', obj,
         '-target', f'{arch}-apple-macosx26.0', '-module-name', 'MineSwiftLanguageProbe',
         '-enable-objc-interop', '-O', '-enable-experimental-feature', 'Macros',
         '-enable-experimental-feature', 'ExtensionMacros', '-plugin-path', host / 'lib/swift/host/plugins',
         '-resource-dir', resource, '-I', resource / 'macosx', '-I', sdk,
         '-module-cache-path', scratch / f'{arch}-clang-cache',
         '-runtime-compatibility-version', 'none',
         *(['-D', 'MINE_DISPATCH_SCHEDULER'] if has_scheduler else []),
         '-Xcc', '-nostdinc', '-Xcc', '-I' + str(sdk),
         '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include', SOURCE])
    lib = runtime / 'usr/lib'
    swift_lib = lib / 'swift'
    foundation = runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation'
    run([args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', '26.0', '26.1',
         '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime, obj,
         '-L', swift_lib, '-L', lib, '-F', foundation.parents[3],
         swift_lib / 'libswiftCore.dylib', swift_lib / 'libswiftObjectiveC.dylib',
         *[swift_lib / f'libswift_DarwinFoundation{index}.dylib' for index in range(1, 4)],
         swift_lib / 'libswift_Concurrency.dylib', lib / 'libobjc.A.dylib',
         *([swift_lib / 'libswiftDispatch.dylib', lib / 'system/libdispatch.dylib'] if has_scheduler else []),
         lib / 'libSystem.B.dylib', foundation, '-framework', 'Combine', '-o', program])
    fixture = scratch / f'{arch}.bundle' / 'Contents'
    locale_strings = {
        'de': ('"welcome" = "Willkommen"; "status %lld %@" = "%2$@: %1$lld / 100%%"; '
               '"broken" = "%@";'),
        'en': '"welcome" = "Welcome";',
    }
    for language, table in locale_strings.items():
        directory = fixture / 'Resources' / f'{language}.lproj'
        directory.mkdir(parents=True)
        (directory / 'Localizable.strings').write_text(table, encoding='utf-8')
    (fixture / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleDevelopmentRegion': 'en'}))
    record = {
        'name': '文件 café', 'data': bytes([0, 1, 255]), 'date': datetime.datetime(1970, 1, 1, 0, 0, 42),
        'count': 2**64 - 1, 'ratio': 3.25, 'enabled': True, 'items': ['first', '$null', 'last'],
    }
    for label, fmt in (('binary', plistlib.FMT_BINARY), ('xml', plistlib.FMT_XML)):
        (fixture.parent / f'reference-{label}.plist').write_bytes(plistlib.dumps(record, fmt=fmt))
    alias = fixture / 'Alias'
    alias_chain = fixture / 'Alias chain'
    alias_loop = fixture / 'Alias loop'
    finder_info = b'alisMACS\x80' + b'\0' * 23
    for source, target in ((alias, fixture / 'Info.plist'), (alias_chain, alias), (alias_loop, alias_loop)):
        source.write_bytes(os.fsencode(target))
        os.setxattr(source, 'user.com.apple.FinderInfo', finder_info)
    result = run([args.mine, 'run', '--arch', arch, '--runtime', args.build / 'runtime', program, fixture.parent])
    if 'Swift Observation and RegexBuilder runtime passed' not in result:
        raise RuntimeError(f'{arch} did not complete its feature checks: {result}')
    print(f'{arch}: observation, asynchronous sequences, error bridging, typed regex, localization and plist coding passed')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('mine', 'build', 'linker'):
        parser.add_argument('--' + name, required=True, type=lambda path: Path(path).absolute())
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='mine-swift-language-') as directory:
        for arch in ('x86_64', 'arm64'):
            check(args, arch, Path(directory))


if __name__ == '__main__':
    main()
