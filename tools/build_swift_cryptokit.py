#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the real licensed SHA256 CryptoKit provider on normal Foundation/System."""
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ['root', 'build', 'guest-build', 'swift-build', 'foundation-build', 'runtime', 'linker']:
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--arch', choices=['x86_64', 'arm64'], default='x86_64')
    parser.add_argument('--host-swift', type=Path, default=None)
    args = parser.parse_args()
    root, build, guest, swift, foundation, runtime = (
        getattr(args, name).resolve() for name in
        ['root', 'build', 'guest_build', 'swift_build', 'foundation_build', 'runtime'])
    arch = args.arch
    minos = '11.0' if arch == 'arm64' else '10.15'
    host_swift = args.host_swift.resolve() if args.host_swift else swift
    build.mkdir(parents=True, exist_ok=True)
    lock_path = root / 'third_party/swift-cryptokit.lock.json'
    lock = json.loads(lock_path.read_text())
    for item in lock['sources'] + lock['licenses'] + lock['bridge_inputs']:
        if digest(root / item['path']) != item['sha256']:
            raise RuntimeError('reviewed CryptoKit source/license changed: ' + item['path'])
    core_record_path = swift / 'build-record.json'
    core_record = json.loads(core_record_path.read_text())
    frontend = host_swift / 'host/swift-6.0.3-RELEASE-ubuntu22.04/usr/bin/swift-frontend'
    core = runtime / 'usr/lib/swift/libswiftCore.dylib'
    if digest(frontend) != core_record['host_frontend_sha256'] or digest(core) != core_record['output_sha256']:
        raise RuntimeError('CryptoKit compiler/Core must match the completed normal source Swift build')
    foundation_record_path = foundation / 'final-record.json'
    foundation_record = json.loads(foundation_record_path.read_text())
    expected = {Path(item['path']).name: item['sha256'] for item in foundation_record['outputs']}
    products = [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                swift / 'resource/macosx/Foundation.swiftmodule', runtime / 'usr/lib/swift/libswiftFoundation.dylib']
    for product in products:
        if digest(product) != expected[product.name]:
            raise RuntimeError('CryptoKit requires matching normal Swift Foundation: ' + str(product))
    system = runtime / 'usr/lib/libSystem.B.dylib'
    manifest_path = guest / ('arm64-objects/build-manifest.json' if arch == 'arm64' else 'build-manifest.json')
    manifest = json.loads(manifest_path.read_text())
    if arch == 'x86_64':
        expected_system = [item['sha256'] for item in manifest['outputs']
                           if item['path'] == 'runtime/usr/lib/libSystem.B.dylib']
        if expected_system != [digest(system)]:
            raise RuntimeError('CryptoKit requires completed same-build System digest bridge')
    record = {'scope': lock['scope'], 'architecture': arch, 'lock_sha256': digest(lock_path),
              'swift_core_record_sha256': digest(core_record_path),
              'foundation_record_sha256': digest(foundation_record_path),
              'guest_manifest_sha256': digest(manifest_path), 'System_sha256': digest(system),
              'commands': []}
    resource = swift / 'resource'
    view = build / 'resource-view'
    if view.exists():
        shutil.rmtree(view)
    (view / 'macosx').mkdir(parents=True)
    for name in ['module.modulemap', 'shims', 'macosx/Swift.swiftmodule', 'macosx/layouts-' + arch + '.yaml',
                 'macosx/Combine.swiftmodule', 'macosx/CoreGraphics.swiftmodule',
                 'macosx/Foundation.swiftmodule', 'macosx/ObjectiveC.swiftmodule', 'macosx/_Concurrency.swiftmodule']:
        src = resource / name
        if src.exists():
            (view / name).symlink_to(src, target_is_directory=src.is_dir())
    sdk = build / 'sdk-view'
    if sdk.exists():
        shutil.rmtree(sdk)
    shutil.copytree(root / 'sdk/include', sdk)
    objc_dir = guest / ('arm64-objects/objc-headers/objc' if arch == 'arm64' else 'objc-headers/objc')
    shutil.copytree(objc_dir, sdk / 'objc', dirs_exist_ok=True)
    record['modulemap_sha256'] = digest(sdk / 'module.modulemap')
    obj = build / 'CryptoKit.o'
    module = resource / 'macosx/CryptoKit.swiftmodule'
    sources = [root / item['path'] for item in lock['sources']]

    def run(name, command):
        command = list(map(str, command))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (name + '.stdout')).write_text(result.stdout)
        (build / (name + '.stderr')).write_text(result.stderr)
        record['commands'].append({'command': command, 'exit': result.returncode})
        (build / 'commands.json').write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(name + ' failed; see ' + str(build / (name + '.stderr')))

    host = frontend.parents[1]
    run('compile', [frontend, '-emit-object', '-emit-module', '-emit-module-path', module, '-o', obj,
        '-target', f'{arch}-apple-macosx{minos}', '-enable-objc-interop', '-module-name', 'CryptoKit',
        '-enable-library-evolution', '-parse-as-library', '-O', '-D', 'CRYPTO_IN_SWIFTPM_FORCE_BUILD_API',
        '-resource-dir', view, '-I', view / 'macosx', '-I', sdk,
        '-module-cache-path', build / 'clang-cache', '-runtime-compatibility-version', 'none',
        '-disable-all-autolinking', '-disable-autolinking-runtime-compatibility-dynamic-replacements',
        '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-concurrency-module-import',
        '-disable-implicit-string-processing-module-import', '-disable-objc-attr-requires-foundation-module',
        '-Xcc', '-nostdinc', '-Xcc', '-I' + str(sdk), '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include',
        *sources])
    bundle = runtime / 'System/Library/Frameworks/CryptoKit.framework'
    image = bundle / 'Versions/A/CryptoKit'
    image.parent.mkdir(parents=True, exist_ok=True)
    extra_link = [guest / 'arm64-objects/libArmHost.tbd'] if arch == 'arm64' else []
    fixup_flag = '-fixup_chains' if arch == 'arm64' else '-no_fixup_chains'
    run('link', [args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', minos, SDK_VERSION,
        fixup_flag, '-no_implicit_dylibs', '-syslibroot', runtime, '-L', guest / ('arm64-objects' if arch == 'arm64' else 'guest-objects'),
        '-dylib', '-install_name', '/System/Library/Frameworks/CryptoKit.framework/Versions/A/CryptoKit',
        '-compatibility_version', '1.0', '-current_version', '1.0', obj, products[0], core,
        runtime / 'usr/lib/libobjc.A.dylib', system, *extra_link, '-o', image])
    resources = image.parent / 'Resources'
    resources.mkdir(exist_ok=True)
    info = resources / 'Info.plist'
    info.write_bytes(plistlib.dumps({'CFBundleExecutable': 'CryptoKit', 'CFBundlePackageType': 'FMWK',
        'CFBundleIdentifier': 'org.mine.CryptoKit', 'CFBundleVersion': '1', 'CFBundleShortVersionString': '1.0',
        'LSMinimumSystemVersion': '10.15'}))
    for path, target in [(bundle / 'Versions/Current', 'A'), (bundle / 'CryptoKit', 'Versions/Current/CryptoKit'),
                         (bundle / 'Resources', 'Versions/Current/Resources')]:
        if path.is_symlink():
            path.unlink()
        if path.exists():
            raise RuntimeError('refusing to replace framework path: ' + str(path))
        path.symlink_to(target)
    record['outputs'] = [{'path': str(p), 'sha256': digest(p)} for p in [image, module, obj, info]]
    (build / 'build-record.json').write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps({'source_built': True, 'profile': 'SHA256 CryptoKit', 'record': str(build / 'build-record.json')}))


if __name__ == '__main__':
    main()
