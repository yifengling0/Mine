#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the genuine Swift Network path monitor over the completed source graph."""
import argparse
import hashlib
import json
import plistlib
import shutil
import subprocess
from pathlib import Path

from guest_versions import SDK_VERSION


def digest(path):
    with Path(path).open('rb') as file:
        return hashlib.file_digest(file, 'sha256').hexdigest()


def expected_products(record):
    return {Path(item['path']).name: item['sha256'] for item in record['outputs']}


def require_products(record, products):
    expected = expected_products(record)
    for product in products:
        if digest(product) != expected.get(product.name):
            raise RuntimeError('Network requires a matching normal source product: ' + str(product))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ['root', 'build', 'guest-build', 'swift-build', 'foundation-build', 'dispatch-build',
                 'runtime', 'linker', 'clang']:
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--arch', choices=['x86_64', 'arm64'], default='x86_64')
    parser.add_argument('--host-swift', type=Path, default=None)
    args = parser.parse_args()
    root, build, guest, swift, foundation, dispatch, runtime = (
        getattr(args, name).resolve() for name in
        ['root', 'build', 'guest_build', 'swift_build', 'foundation_build', 'dispatch_build', 'runtime'])
    arch = args.arch
    minos = '11.0' if arch == 'arm64' else '10.15'
    host_swift = args.host_swift.resolve() if args.host_swift else swift
    build.mkdir(parents=True, exist_ok=True)
    lock_path = root / 'third_party/swift-network.lock.json'
    lock = json.loads(lock_path.read_text())
    for item in lock['sources'] + lock['licenses']:
        if digest(root / item['path']) != item['sha256']:
            raise RuntimeError('reviewed Network source/license changed: ' + item['path'])
    core_record_path = swift / 'build-record.json'
    core_record = json.loads(core_record_path.read_text())
    frontend = host_swift / 'host/swift-6.0.3-RELEASE-ubuntu22.04/usr/bin/swift-frontend'
    lib = runtime / 'usr/lib'
    core = lib / 'swift/libswiftCore.dylib'
    if digest(frontend) != core_record['host_frontend_sha256'] or digest(core) != core_record['output_sha256']:
        raise RuntimeError('Network requires the completed normal Swift compiler/Core pair')
    foundation_record_path = foundation / 'final-record.json'
    foundation_image = runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation'
    resource = swift / 'resource'
    require_products(json.loads(foundation_record_path.read_text()),
                     [foundation_image, resource / 'macosx/Foundation.swiftmodule', lib / 'swift/libswiftFoundation.dylib'])
    dispatch_record_path = dispatch / 'Dispatch-record.json'
    dispatch_record = json.loads(dispatch_record_path.read_text())
    swift_dispatch = lib / 'swift/libswiftDispatch.dylib'
    c_dispatch = lib / 'system/libdispatch.dylib'
    require_products(dispatch_record, [swift_dispatch, resource / 'macosx/Dispatch.swiftmodule'])
    dispatch_source = guest / ('arm64-objects/dispatch-source-objc' if arch == 'arm64' else 'dispatch-source')
    if arch == 'x86_64':
        if (digest(c_dispatch) != dispatch_record['C_dispatch']['sha256'] or
                digest(dispatch_source / 'os/object.h') != dispatch_record['C_dispatch']['class_header_sha256']):
            raise RuntimeError('Network requires matching real C dispatch and ObjC class header')
    manifest_path = guest / ('arm64-objects/build-manifest.json' if arch == 'arm64' else 'build-manifest.json')
    manifest = json.loads(manifest_path.read_text())
    system = lib / 'libSystem.B.dylib'
    if arch == 'x86_64':
        if [item['sha256'] for item in manifest['outputs'] if item['path'] == 'runtime/usr/lib/libSystem.B.dylib'] != [digest(system)]:
            raise RuntimeError('Network requires the completed same-build System network bridge')
    record = {'scope': lock['scope'], 'architecture': arch, 'lock_sha256': digest(lock_path), 'commands': [],
              'swift_core_record_sha256': digest(core_record_path),
              'foundation_record_sha256': digest(foundation_record_path),
              'dispatch_record_sha256': digest(dispatch_record_path),
              'guest_manifest_sha256': digest(manifest_path),
              'System_sha256': digest(system), 'C_dispatch_sha256': digest(c_dispatch)}
    view = build / 'resource-view'
    if view.exists():
        shutil.rmtree(view)
    (view / 'macosx').mkdir(parents=True)
    imports = ['module.modulemap', 'shims', 'macosx/Swift.swiftmodule', 'macosx/layouts-' + arch + '.yaml',
               'macosx/Combine.swiftmodule', 'macosx/CoreGraphics.swiftmodule', 'macosx/Foundation.swiftmodule',
               'macosx/ObjectiveC.swiftmodule', 'macosx/Dispatch.swiftmodule']
    if (resource / 'macosx/_Concurrency.swiftmodule').exists():
        imports.append('macosx/_Concurrency.swiftmodule')
    for name in imports:
        src = resource / name
        if src.exists():
            (view / name).symlink_to(src, target_is_directory=src.is_dir())
    sdk = build / 'sdk-view'
    if sdk.exists():
        shutil.rmtree(sdk)
    shutil.copytree(root / 'sdk/include', sdk)
    objc_dir = guest / ('arm64-objects/objc-headers/objc' if arch == 'arm64' else 'objc-headers/objc')
    shutil.copytree(objc_dir, sdk / 'objc', dirs_exist_ok=True)
    for p in (dispatch_source / 'dispatch').rglob('*.h'):
        destination = sdk / 'dispatch' / p.relative_to(dispatch_source / 'dispatch')
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(p, destination)
    for name in ['object.h', 'generic_base.h', 'generic_unix_base.h']:
        shutil.copyfile(dispatch_source / 'os' / name, sdk / 'os' / name)
    record['modulemap_sha256'] = digest(sdk / 'module.modulemap')

    def run(name, command):
        command = list(map(str, command))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (name + '.stdout')).write_text(result.stdout)
        (build / (name + '.stderr')).write_text(result.stderr)
        record['commands'].append({'command': command, 'exit': result.returncode})
        (build / 'commands.json').write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(name + ' failed; see ' + str(build / (name + '.stderr')))

    module = resource / 'macosx/Network.swiftmodule'
    swift_obj = build / 'Network.o'
    monitor_obj = build / 'PathMonitor.o'
    path_obj = build / 'NWPath.o'
    host = frontend.parents[1]
    clang_resources = subprocess.check_output([str(args.clang), '-print-resource-dir'], text=True).strip()
    objc_flags = [args.clang, '-target', f'{arch}-apple-macosx{minos}', '-nostdinc', '-I', sdk,
        '-isystem', Path(clang_resources) / 'include', '-ffreestanding', '-fno-builtin',
        '-fno-stack-protector', '-O1', '-fblocks', f'-fobjc-runtime=macosx-{minos}', '-Wno-nullability-completeness']
    run('monitor-compile', [*objc_flags, '-c', root / 'src/frameworks/Network/PathMonitor.m', '-o', monitor_obj])
    run('path-compile', [*objc_flags, '-c', root / 'src/frameworks/Network/NWPath.m', '-o', path_obj])
    run('swift-compile', [frontend, '-emit-object', '-emit-module', '-emit-module-path', module, '-o', swift_obj,
        '-target', f'{arch}-apple-macosx{minos}', '-enable-objc-interop', '-module-name', 'Network',
        '-enable-library-evolution', '-parse-as-library', '-O', '-resource-dir', view,
        '-I', view / 'macosx', '-I', sdk, '-module-cache-path', build / 'clang-cache',
        '-runtime-compatibility-version', 'none', '-disable-all-autolinking',
        '-disable-autolinking-runtime-compatibility-dynamic-replacements',
        '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-concurrency-module-import',
        '-disable-implicit-string-processing-module-import', '-disable-objc-attr-requires-foundation-module',
        '-Xcc', '-fblocks', '-Xcc', '-nostdinc', '-Xcc', '-DSWIFT_SDK_OVERLAY_DISPATCH_EPOCH=2',
        '-Xcc', '-I' + str(sdk), '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include',
        root / 'src/frameworks/Network/Swift/NWPath.swift'])
    bundle = runtime / 'System/Library/Frameworks/Network.framework'
    image = bundle / 'Versions/A/Network'
    image.parent.mkdir(parents=True, exist_ok=True)
    extra_link = [guest / 'arm64-objects/libArmHost.tbd'] if arch == 'arm64' else []
    fixup_flag = '-fixup_chains' if arch == 'arm64' else '-no_fixup_chains'
    run('link', [args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', minos, SDK_VERSION,
        fixup_flag, '-no_implicit_dylibs', '-syslibroot', runtime, '-L', guest / ('arm64-objects' if arch == 'arm64' else 'guest-objects'),
        '-dylib', '-install_name', '/System/Library/Frameworks/Network.framework/Versions/A/Network',
        '-compatibility_version', '1.0', '-current_version', '1.0', swift_obj, monitor_obj, path_obj, foundation_image,
        core, swift_dispatch, lib / 'libobjc.A.dylib', system, c_dispatch, lib / 'system/libsystem_blocks.dylib',
        *extra_link, '-o', image])
    c_library = lib / 'libnetwork.dylib'
    run('link-c-library', [args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', minos, SDK_VERSION,
        fixup_flag, '-dylib', '-install_name', '/usr/lib/libnetwork.dylib',
        '-reexport_library', image, '-o', c_library])
    resources = image.parent / 'Resources'
    resources.mkdir(exist_ok=True)
    info = resources / 'Info.plist'
    info.write_bytes(plistlib.dumps({'CFBundleExecutable': 'Network', 'CFBundlePackageType': 'FMWK',
        'CFBundleIdentifier': 'org.mine.Network', 'CFBundleVersion': '1', 'CFBundleShortVersionString': '1.0',
        'LSMinimumSystemVersion': '10.15'}))
    for path, target in [(bundle / 'Versions/Current', 'A'), (bundle / 'Network', 'Versions/Current/Network'),
                         (bundle / 'Resources', 'Versions/Current/Resources')]:
        if path.is_symlink():
            path.unlink()
        if path.exists():
            raise RuntimeError('refusing to replace framework path: ' + str(path))
        path.symlink_to(target)
    record['outputs'] = [{'path': str(p), 'sha256': digest(p)}
                         for p in [image, c_library, module, swift_obj, monitor_obj, path_obj, info]]
    (build / 'build-record.json').write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps({'source_built': True, 'profile': 'Network path monitor', 'record': str(build / 'build-record.json')}))


if __name__ == '__main__':
    main()
