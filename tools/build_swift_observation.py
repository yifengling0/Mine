#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the locked official Observation module over Mine's source Swift runtime."""
import argparse
import json
from pathlib import Path
import subprocess

from build_swift_runtime import (sha256, swift_guest_paths, swift_runtime_cpp_flags,
                                 swift_source_paths, swift_target_info)
from guest_versions import SDK_VERSION


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('root', 'build', 'guest-build', 'swift-build', 'concurrency-build',
                 'runtime', 'clang', 'linker', 'resource-dir', 'libcxx-source', 'libcxxabi-source'):
        parser.add_argument('--' + name, type=Path, required=True)
    args = parser.parse_args()
    root, build, guest, swift, runtime = (
        getattr(args, name).resolve() for name in ('root', 'build', 'guest_build', 'swift_build', 'runtime'))
    build.mkdir(parents=True, exist_ok=True)
    lockpath = root / 'third_party/swift-observation.lock.json'
    lock = json.loads(lockpath.read_text())
    core_record_path = swift / 'build-record.json'
    source, host, core_record = swift_source_paths(swift)
    arch, _ = swift_target_info(core_record['target'])
    deployment = '15.0'
    target = f'{arch}-apple-macosx{deployment}'
    paths = swift_guest_paths(guest, arch)
    frontend = host / 'bin/swift-frontend'
    native_clang = host / 'bin/clang' if arch == 'arm64' else args.clang
    native_resource = host / 'lib/clang/17' if arch == 'arm64' else args.resource_dir
    resource = swift / 'resource'
    lib = runtime / 'usr/lib'
    core = lib / 'swift/libswiftCore.dylib'

    def checked(path, expected):
        if sha256(path) != expected:
            raise RuntimeError('Observation input differs from locked build: ' + str(path))

    checked(frontend, core_record['host_frontend_sha256'])
    checked(core, core_record['output_sha256'])
    for relative, digest in lock['files'].items():
        checked(source / relative, digest)
    backport = lock['observations_backport']
    backport_path = root / backport['path']
    checked(backport_path, backport['sha256'])
    concurrency_record_path = args.concurrency_build / 'build-record.json'
    concurrency_record = json.loads(concurrency_record_path.read_text())
    for item in concurrency_record['outputs']:
        checked(Path(item['path']), item['sha256'])
    record = {
        'module': 'Observation',
        'architecture': arch,
        'scope': lock['scope'],
        'source_lock_sha256': sha256(lockpath),
        'swift_core_record_sha256': sha256(core_record_path),
        'concurrency_record_sha256': sha256(concurrency_record_path),
        'host_frontend_sha256': sha256(frontend),
        'source_files': lock['files'],
        'observations_backport': backport,
        'commands': [],
    }

    def run(name, command):
        command = list(map(str, command))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (name + '.stdout')).write_text(result.stdout)
        (build / (name + '.stderr')).write_text(result.stderr)
        record['commands'].append({'name': name, 'command': command, 'exit': result.returncode})
        (build / 'commands.json').write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(name + ' failed. See ' + str(build / (name + '.stderr')))

    observation = source / 'stdlib/public/Observation/Sources/Observation'
    obj = build / 'Observation.o'
    module = resource / 'macosx/Observation.swiftmodule'
    flags = [
        frontend, '-target', target, '-enable-objc-interop', '-parse-as-library',
        '-enable-library-evolution', '-O', '-resource-dir', resource, '-I', resource / 'macosx',
        '-I', root / 'sdk/include', '-module-cache-path', build / 'clang-cache',
        '-runtime-compatibility-version', 'none', '-disable-all-autolinking',
        '-disable-autolinking-runtime-compatibility-dynamic-replacements',
        '-disable-autolinking-runtime-compatibility-concurrency',
        '-disable-implicit-string-processing-module-import', '-disable-objc-attr-requires-foundation-module',
        '-enable-experimental-feature', 'Macros', '-enable-experimental-feature', 'ExtensionMacros',
        '-plugin-path', host / 'lib/swift/host/plugins', '-Xcc', '-nostdinc',
        '-Xcc', '-I' + str(root / 'sdk/include'), '-Xcc', '-I' + str(paths['objc']),
        '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include',
    ]
    for line in (source / 'utils/availability-macros.def').read_text().splitlines():
        if line.strip() and not line.startswith('#'):
            flags.extend(['-define-availability', line])
    flags.extend(['-define-availability',
                  'SwiftStdlib 6.2:macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0'])
    inputs = [*(observation / name for name in lock['swift_sources']), backport_path]
    run('Observation-source', [*flags, '-emit-object', '-emit-module', '-emit-module-path', module,
                              '-module-name', 'Observation', '-module-link-name', 'swiftObservation',
                              *inputs, '-o', obj])
    cpp = swift_runtime_cpp_flags(native_clang, target, source, swift / 'include',
                                  guest, root, args.libcxx_source, args.libcxxabi_source, native_resource)
    cpp = [flag for flag in cpp if flag not in
           ('-DswiftCore_EXPORTS', '-DSWIFT_TARGET_LIBRARY_NAME=swiftRuntime')]
    cpp.extend(['-DswiftObservation_EXPORTS', '-DSWIFT_TARGET_LIBRARY_NAME=swiftObservation'])
    objects = [obj]
    for name in lock['native_sources']:
        output = build / (name + '.o')
        run(name, [*cpp, '-c', observation / name, '-o', output])
        objects.append(output)
    dependencies = [core, lib / 'swift/libswift_Concurrency.dylib', lib / 'libobjc.A.dylib',
                    lib / 'libSystem.B.dylib', lib / 'libc++.1.dylib', lib / 'libc++abi.dylib',
                    lib / 'system/libdispatch.dylib', lib / 'system/libsystem_blocks.dylib']
    record['dependencies'] = {str(path): sha256(path) for path in dependencies}
    destination = lib / 'swift/libswiftObservation.dylib'
    run('Observation-link', [
        args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', deployment, SDK_VERSION,
        '-no_fixup_chains', '-no_implicit_dylibs', '-dylib',
        '-install_name', '/usr/lib/swift/libswiftObservation.dylib',
        '-current_version', '6.0.3', '-compatibility_version', '1.0',
        '-syslibroot', runtime, '-L', paths['host_stub'].parent, '-L', lib, '-L', lib / 'system',
        '-F', runtime / 'System/Library/Frameworks', *objects, *dependencies, '-o', destination,
    ])
    record['outputs'] = [{'path': str(path), 'sha256': sha256(path)}
                         for path in (destination, module, *objects)]
    (build / 'build-record.json').write_text(json.dumps(record, indent=2) + '\n')
    print('Observation built from locked official Swift source', flush=True)


if __name__ == '__main__':
    main()
