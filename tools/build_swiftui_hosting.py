#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the source-based SwiftUI closure using normal Mine guest and Swift inputs."""
from guest_versions import ARM64_DEPLOYMENT_TARGET, SDK_VERSION, X86_DEPLOYMENT_TARGET
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import tarfile

from build_guest import build_cached_object, guest_compiler_identity
from build_swift_runtime import (sha256, swift_runtime_cpp_flags, swift_source_paths,
                                 swift_guest_paths, swift_target_info)


def checked(path, expected):
    if sha256(path) != expected:
        raise RuntimeError(f'input differs from source lock: {path}')


def swift_sources(cmake, name):
    source_list = re.search(r'set\(' + name + r'\s+(.*?)\n\)', cmake, re.S)
    if not source_list:
        raise RuntimeError(f'upstream source list missing: {name}')
    return source_list[1].split()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('component', choices=['concurrency', 'hosting'])
    for name in ['root', 'build', 'guest-build', 'swift-build', 'runtime', 'clang', 'linker',
                 'resource-dir', 'libcxx-source', 'libcxxabi-source']:
        parser.add_argument('--' + name, type=Path, required=True)
    for name in ['compute-archive', 'mbedtls-source', 'zlib-source']:
        parser.add_argument('--' + name, type=Path)
    parser.add_argument('--swift-uti', action='store_true')
    parser.add_argument('--swift-transferable', action='store_true')
    args = parser.parse_args()
    root, build, guest, swift, runtime = (
        getattr(args, key).absolute() for key in ['root', 'build', 'guest_build', 'swift_build', 'runtime'])
    build.mkdir(parents=True, exist_ok=True)
    lock = root / 'third_party/swiftui-hosting.lock.json'
    profile = json.loads(lock.read_text())
    swift_lock = json.loads((root / 'third_party/swift-runtime.lock.json').read_text())
    artifacts = {entry['name']: entry for entry in swift_lock['artifacts']}
    source, host, core_build = swift_source_paths(swift)
    arch, _ = swift_target_info(core_build['target'])
    headers = swift_guest_paths(guest, arch)
    runtime_clang = host / 'bin/clang' if arch == 'arm64' else args.clang
    runtime_resource = host / 'lib/clang/17' if arch == 'arm64' else args.resource_dir
    frontend = host / 'bin/swift-frontend'
    swift_clang = host / 'lib/clang/17/include'
    lib = runtime / 'usr/lib'
    swift_lib = lib / 'swift'
    frameworks = runtime / 'System/Library/Frameworks'
    resource = swift / 'resource'
    modules = resource / 'macosx'
    sdk = root / 'sdk/include'
    foundation_build = 'swift-arm64-foundation' if arch == 'arm64' else 'swift-foundation'
    swift_sdk = guest / foundation_build / 'final-sdk' if args.component == 'hosting' else sdk
    core = swift_lib / 'libswiftCore.dylib'
    core_record = swift / 'build-record.json'
    core_hash = json.loads(core_record.read_text())['output_sha256']
    checked(core, core_hash)
    checked(frontend, artifacts['swift-host-toolchain']['frontend_sha256'])
    objc = lib / 'libobjc.A.dylib'
    system = lib / 'libSystem.B.dylib'
    dispatch = lib / 'system/libdispatch.dylib'
    blocks = lib / 'system/libsystem_blocks.dylib'
    cxx = [lib / 'libc++.1.dylib', lib / 'libc++abi.dylib']
    generated = swift / 'include'
    target = arch + '-apple-macosx15.0'
    deployment = ARM64_DEPLOYMENT_TARGET if arch == 'arm64' else X86_DEPLOYMENT_TARGET
    record = {'component': args.component, 'architecture': arch, 'source_lock_sha256': sha256(lock),
              'swift_core_sha256': core_hash, 'swift_core_record_sha256': sha256(core_record),
              'commands': [], 'outputs': []}

    compile_hashes = {}
    compiler_identities = {}

    def run(name, command, *, cwd=None):
        command = list(map(str, command))
        reused = False
        if cwd is None and '-c' in command and len(command) >= 2 and command[-2] == '-o':
            compiler = command[0]
            if compiler not in compiler_identities:
                compiler_identities[compiler] = guest_compiler_identity(compiler, compile_hashes)
            cached = build_cached_object(command, Path(command[-1]), compile_hashes,
                                         compiler_identities[compiler], [])
            reused = cached is None
            diagnostic = '' if reused else cached.stdout.decode('utf-8', errors='replace')
            result = subprocess.CompletedProcess(command, 0 if reused else cached.returncode, '', diagnostic)
        else:
            result = subprocess.run(command, cwd=cwd, capture_output=True, text=True)
        (build / f'{name}.stderr').write_text(result.stderr)
        (build / f'{name}.stdout').write_text(result.stdout)
        record['commands'].append({'name': name, 'command': command, 'exit': result.returncode,
                                   **({'reused': True} if reused else {})})
        (build / 'commands.json').write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(f'{name} failed ({result.returncode}); see {build / (name + ".stderr")}')

    def include_flags(paths, *, clang_importer=False):
        if clang_importer:
            return [flag for path in paths for flag in ('-Xcc', '-I' + str(path))]
        return [flag for path in paths for flag in ('-I', path)]

    def link(name, path, objects, deps, *, minos='15.0', versions=()):
        path.parent.mkdir(parents=True, exist_ok=True)
        run(name, [args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', minos, SDK_VERSION,
                   '-no_fixup_chains', '-no_implicit_dylibs', '-dylib',
                   '-install_name', '/' + str(path.relative_to(runtime)), *versions,
                   '-syslibroot', runtime, '-L', headers['host_stub'].parent, '-L', lib,
                   '-L', lib / 'system', '-F', frameworks, *objects, *deps, '-o', path])
        record['outputs'].append({'path': str(path), 'sha256': sha256(path)})

    def swift_object(name, inputs, flags, *, module=True):
        output = build / (name + '.o')
        interface = modules / (name + '.swiftmodule')
        outputs = ['-emit-module', '-emit-module-path', interface] if module else []
        run(name + '-source', [frontend, '-target', target, '-enable-objc-interop', '-parse-as-library',
                               '-enable-library-evolution', '-O', '-resource-dir', resource,
                               '-I', modules, '-I', swift_sdk, '-module-cache-path', build / 'clang-cache',
                               '-runtime-compatibility-version', 'none',
                               '-disable-autolinking-runtime-compatibility-dynamic-replacements',
                               '-disable-autolinking-runtime-compatibility-concurrency',
                               '-disable-implicit-string-processing-module-import',
                               '-Xcc', '-nostdinc', *include_flags([swift_sdk, headers['objc']], clang_importer=True),
                               '-Xcc', '-isystem', '-Xcc', swift_clang,
                               *flags, '-emit-object', *outputs, '-module-name', name, *inputs, '-o', output])
        if module:
            record['outputs'].append({'path': str(interface), 'sha256': sha256(interface)})
        return output

    if args.component == 'concurrency':
        concurrency = source / 'stdlib/public/Concurrency'
        cmake = (concurrency / 'CMakeLists.txt').read_text()
        swift_inputs = [concurrency / name for name in swift_sources(cmake, 'SWIFT_RUNTIME_CONCURRENCY_SWIFT_SOURCES')]
        native_inputs = [concurrency / name for name in swift_sources(cmake, 'SWIFT_RUNTIME_CONCURRENCY_C_SOURCES')]
        native_inputs += [source / 'lib/Threading' / name for name in ['C11.cpp', 'Linux.cpp', 'Pthreads.cpp', 'Win32.cpp']]
        config = profile['concurrency']
        if len(native_inputs) != config['C_source_count'] or len(swift_inputs) != config['Swift_source_count']:
            raise RuntimeError('locked Swift concurrency source enumeration changed')
        patch = root / config['actor_patch']
        checked(patch, config['actor_patch_sha256'])
        # Keep the normal SwiftCore inputs immutable. Only the Actor platform branch differs.
        actor = build / 'stdlib/public/Concurrency/Actor.cpp'
        actor.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(concurrency / actor.name, actor)
        run('Actor-platform-patch', ['patch', '-p1', '--batch', '--forward', '-i', patch], cwd=build)
        platform = root / 'src/runtime/swift'
        cpp = swift_runtime_cpp_flags(runtime_clang, target, source, generated, guest, root,
                                      args.libcxx_source, args.libcxxabi_source, runtime_resource)
        cpp = [flag for flag in cpp if flag not in ['-DswiftCore_EXPORTS', '-DSWIFT_TARGET_LIBRARY_NAME=swiftRuntime']]
        cpp[1:1] = ['-I', platform / 'include']
        cpp += ['-I', concurrency, '-include', platform / 'ConcurrencyPlatform.h',
                '-DMINE_SWIFT_NO_THREAD_QOS=1', '-DMINE_SWIFT_NO_VOUCHERS=1',
                '-Dswift_Concurrency_EXPORTS', '-DSWIFT_TARGET_LIBRARY_NAME=swift_Concurrency',
                '-DSWIFT_CONCURRENCY_USES_DISPATCH=1', '-D__STDC_WANT_LIB_EXT1__=1', '-fswift-async-fp=always']
        objects = []
        for path in native_inputs:
            flags = cpp if path.suffix != '.c' else [v for v in cpp if v not in
                    ['-std=c++17', '-fno-rtti', '-fno-exceptions', '-nostdinc++']]
            output = build / (path.name + '.o')
            run(path.name, [*flags, '-c', actor if path.name == actor.name else path, '-o', output])
            objects.append(output)
        bridge = config['dispatch_executor']
        checked(root / bridge['path'], bridge['sha256'])
        executor_object = build / 'DispatchExecutor.o'
        run('DispatchExecutor', [*cpp, '-I', concurrency, '-c', root / bridge['path'], '-o', executor_object])
        objects.append(executor_object)
        flags = ['-swift-version', '5', '-parse-stdlib', '-library-level', 'api',
                 '-disable-implicit-concurrency-module-import', '-require-explicit-availability=ignore',
                 '-disable-objc-attr-requires-foundation-module', '-D', 'SWIFT_CONCURRENCY_USES_DISPATCH',
                 '-I', concurrency / 'InternalShims', '-plugin-path', host / 'lib/swift/host/plugins']
        for feature in ['IsolatedAny', 'NoncopyableGenerics2', 'SuppressedAssociatedTypes', 'Macros',
                        'FreestandingMacros', 'Extern', 'BitwiseCopyable', 'DebugDescriptionMacro']:
            flags += ['-enable-experimental-feature', feature]
        for line in (source / 'utils/availability-macros.def').read_text().splitlines():
            if line.strip() and not line.startswith('#'):
                flags += ['-define-availability', line]
        objects.append(swift_object('_Concurrency', swift_inputs, flags))
        link('Concurrency-link', swift_lib / 'libswift_Concurrency.dylib', objects,
             [core, objc, system, *cxx, dispatch, blocks],
             versions=['-current_version', '6.0.3', '-compatibility_version', '1.0'])
    else:
        graph = profile['graph_dependency']
        for entry in [*profile['compiled_sources'], *profile['licenses'], *graph['source_files']]:
            checked(root / entry['path'], entry['sha256'])
        for entry in graph['Mbed_TLS_sha1_inputs']:
            checked(args.mbedtls_source / entry['path'], entry['sha256'])
        checked(args.compute_archive, graph['compute']['archive_sha256'])
        extracted = build / 'inputs'
        if extracted.exists():
            shutil.rmtree(extracted)
        extracted.mkdir()
        with tarfile.open(args.compute_archive) as archive:
            archive.extractall(extracted, filter='data')
        compute = extracted / ('Compute-' + graph['compute']['commit'])
        checked(compute / 'LICENSE', graph['compute']['license_sha256'])
        patch = root / graph['Compute_platform_patch']
        checked(patch, graph['Compute_platform_patch_sha256'])
        run('Compute-platform-patch', ['patch', '-p1', '--batch', '--forward', '-i', patch], cwd=compute)

        hosting = root / 'src/frameworks/SwiftUI'
        support = hosting / 'GraphSupport'
        cxx_source = compute / 'Sources/ComputeCxx'
        public = build / 'sdk/include'
        installed_compute = public / 'ComputeCxx'
        shutil.copytree(cxx_source / 'include/ComputeCxx', installed_compute, dirs_exist_ok=True)
        shutil.copy2(support / 'ComputeCxx.modulemap', installed_compute / 'module.modulemap')
        cpp = [runtime_clang, '-target', arch + '-apple-macos' + deployment, '-std=c++20',
               '-Wno-elaborated-enum-base', '-fblocks', '-nostdinc', '-nostdinc++', '-O1', '-g',
               '-fno-stack-protector', '-fno-asynchronous-unwind-tables', *(['-mcx16'] if arch == 'x86_64' else []),
               *include_flags([support / 'include', generated, source / 'include', source / 'stdlib/include',
                              source / 'stdlib/public/SwiftShims', source / 'stdlib/include/llvm/Support',
                              headers['cxx'], args.libcxx_source / 'include',
                              args.libcxxabi_source / 'include', headers['objc'], sdk,
                              cxx_source, cxx_source / 'include', cxx_source / 'internalInclude',
                              compute / 'Sources/Platform/include', compute / 'Sources/Utilities/include',
                              args.mbedtls_source / 'include', args.zlib_source, support]),
               '-isystem', runtime_resource / 'include', '-include', 'CoreFoundation/CFBase.h',
               '-include', 'assert.h', '-include', support / 'ComputeSDKSupport.h',
               '-DCOMPILED_WITH_SWIFT', '-DPURE_BRIDGING_MODE', '-DMBEDTLS_CONFIG_FILE="MbedComputeConfig.h"']
        native_inputs = sorted(path for group in ['Platform', 'Utilities', 'ComputeCxx']
                              for path in (compute / 'Sources' / group).rglob('*')
                              if path.suffix in ['.c', '.cpp', '.m', '.mm']
                              and path != compute / graph['Compute_excluded_source'])
        if len(native_inputs) != graph['Compute_C_source_count']:
            raise RuntimeError('locked Compute source enumeration changed')
        inputs = [*native_inputs, support / 'ComputeLogging.c', support / 'ComputeUUID.c',
                  support / 'ComputeZlib.m', args.mbedtls_source / 'library/sha1.c',
                  args.mbedtls_source / 'library/platform_util.c']
        objects = []
        for path in inputs:
            name = str(path.relative_to(compute / 'Sources')).replace('/', '-') if path in native_inputs else path.name
            if path == compute / 'Sources/Platform/image.cpp':
                path = support / 'ComputePlatformImage.cpp'
            flags = [flag for flag in cpp if path.suffix not in ['.c', '.m']
                     or flag not in ['-std=c++20', '-nostdinc++']]
            if path.suffix in ['.m', '.mm']:
                flags += ['-fno-objc-arc']
            output = build / (name + '.o')
            run(name, [*flags, '-c', path, '-o', output])
            objects.append(output)
        compute_flags = ['-I', public, '-disable-implicit-concurrency-module-import',
                         '-Xcc', '-DCOMPILED_WITH_SWIFT', '-Xcc', '-DPURE_BRIDGING_MODE',
                         '-D', 'MINE_COMPUTE_CORE_ONLY']
        swift_inputs = [compute / 'Sources/Compute' / path for path in graph['Compute_Swift_sources']]
        objects.append(swift_object('Compute', swift_inputs, compute_flags))
        objects.append(swift_object('ComputeCxxSwiftSupport',
                       [compute / 'Sources/ComputeCxxSwiftSupport/ComputeCxxSwiftSupport.swift'],
                       compute_flags, module=False))
        compute_lib = swift_lib / 'libCompute.dylib'
        foundation = ['-framework', 'Foundation', '-framework', 'CoreFoundation']
        link('Compute-link', compute_lib, objects,
             [core, objc, system, *cxx, lib / 'libz.1.dylib', dispatch, blocks, *foundation])

        shims = support / 'OpenAttributeGraphShims'
        obj = swift_object('OpenAttributeGraphShims', [shims / 'OAGShims.swift', shims / 'Compute.swift'],
                           [*compute_flags, '-D', 'OPENATTRIBUTEGRAPH_COMPUTE'])
        oag_lib = swift_lib / 'libOpenAttributeGraphShims.dylib'
        link('OAG-shims-link', oag_lib, [obj], [compute_lib, core, objc, system, *foundation])

        c = [runtime_clang, '-target', arch + '-apple-macos' + deployment, '-nostdinc',
             *include_flags([sdk, headers['objc'], headers['dispatch']]),
             '-isystem', runtime_resource / 'include', '-O1', '-ffreestanding', '-fno-builtin', '-fblocks']
        spi_objects = []
        for name in ['TLS', 'MovableLock']:
            output = build / (name + '.o')
            run(name, [*c, '-std=c2x', '-c', support / f'OpenSwiftUI_SPI/Util/{name}.c', '-o', output])
            spi_objects.append(output)
        spi_lib = swift_lib / 'libOpenSwiftUI_SPI.dylib'
        link('OpenSwiftUI-SPI-link', spi_lib, spi_objects, [system, dispatch], minos=deployment)

        platform = build / 'Hosting.o'
        run('Hosting', [*c, '-fno-stack-protector', '-fno-asynchronous-unwind-tables', '-g',
                        '-fobjc-exceptions', '-fexceptions', '-funwind-tables', '-fobjc-weak',
                        '-fno-objc-arc', '-c', hosting / 'Hosting.m', '-o', platform])
        flags = ['-swift-version', '5', '-enable-upcoming-feature', 'InternalImportsByDefault',
                 '-I', public, '-Xcc', '-DCOMPILED_WITH_SWIFT', '-Xcc', '-DPURE_BRIDGING_MODE',
                 '-package-name', 'MineSwiftUI', '-experimental-spi-only-imports',
                 '-enable-experimental-feature', 'Extern', '-enable-upcoming-feature', 'BareSlashRegexLiterals',
                 '-enable-upcoming-feature', 'InferSendableFromCaptures']
        for value in profile['availability_macros']:
            flags += ['-enable-experimental-feature', value]
        for year in range(2021, 2025):
            flags += ['-D', f'OPENSWIFTUI_SUPPORT_{year}_API']
        flags += ['-D', 'OPENSWIFTUI_RELEASE_2024']
        if args.swift_uti:
            flags += ['-D', 'MINE_HAS_SWIFT_UTI']
        if args.swift_transferable:
            flags += ['-D', 'MINE_HAS_SWIFT_TRANSFERABLE']
        obj = swift_object('SwiftUI', [root / entry['path'] for entry in profile['compiled_sources']], flags)
        bundle = frameworks / 'SwiftUI.framework'
        image = bundle / 'Versions/A/SwiftUI'
        link('SwiftUI-framework-link', image, [obj, platform],
             [oag_lib, compute_lib, spi_lib, core, swift_lib / 'libswift_Concurrency.dylib',
              swift_lib / 'libswiftObjectiveC.dylib', objc, system, *foundation,
              '-framework', 'CoreGraphics', '-framework', 'AppKit', '-framework', 'Metal', '-framework', 'Combine',
              '-framework', 'CoreData',
              # Core Data's Swift overlay conformance/extension symbols live in
              # libswiftCoreData on arm64 (the framework image is regenerated from
              # ObjC sources alone), so link the overlay explicitly.
              *([swift_lib / 'libswiftCoreData.dylib'] if arch == "arm64" and (swift_lib / 'libswiftCoreData.dylib').is_file() else []),
              *([swift_lib / 'libswiftUniformTypeIdentifiers.dylib'] if args.swift_uti else []),
              *(['-framework', 'CoreTransferable'] if args.swift_transferable else []),
              '-reexport_framework', 'DeveloperToolsSupport',
              # SwiftUI also ships this ObservableObject key-path accessor under a legacy spelling.
              '-alias',
              '_$s7Combine16ObservableObjectP7SwiftUIE17environmentStoress15WritableKeyPathCyAD17EnvironmentValuesVxSgGvgZ',
              '_$s7Combine16ObservableObjectP7SwiftUIE16environmentStores15WritableKeyPathCyAD17EnvironmentValuesVxSgGvgZ'])
        for path, target in [(bundle / 'Versions/Current', 'A'), (bundle / 'SwiftUI', 'Versions/Current/SwiftUI')]:
            path.unlink(missing_ok=True)
            path.symlink_to(target)

    (build / 'build-record.json').write_text(json.dumps(record, indent=2) + '\n')
    print(f'{args.component}: built {len(record["outputs"])} source products', flush=True)


if __name__ == '__main__':
    main()
