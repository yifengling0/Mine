#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build licensed Swift Foundation/CoreGraphics into the normal source frameworks.

ObjC Foundation and C CoreGraphics are staged by the guest build for the
link-time bootstrap sysroot, never installed. Runtime dependency cycles remain
ordinary Mach-O loads; the CMake build graph is acyclic.
"""
from guest_versions import ARM64_DEPLOYMENT_TARGET, SDK_VERSION, X86_DEPLOYMENT_TARGET
import argparse
import hashlib
import json
import shutil
import subprocess
import tarfile
from pathlib import Path

from fetch_sources import apply_patches, download
from build_swift_runtime import swift_source_paths, swift_guest_paths

FOUNDATION = '/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation'
COREGRAPHICS = '/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics'
COMBINE = '/System/Library/Frameworks/Combine.framework/Versions/A/Combine'


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def attributed_sources(root, build, lock, record):
    profile = lock['attributed_string']
    collection_license = profile['collections_license']
    if digest(root / collection_license['path']) != collection_license['sha256']:
        raise RuntimeError('Swift Collections license differs from lock')
    # Re-extract only build inputs from the verified archives so a stale local
    # checkout cannot silently change Swift runtime code.
    inputs = build / 'attributed-inputs'
    if inputs.exists():
        shutil.rmtree(inputs)
    inputs.mkdir()
    foundation_files = set(profile['foundation_files'])
    collections_dirs = {f'Sources/{name}/' for name in profile['collections_directories']}

    def extract(item, wanted):
        archive = download(item)
        directory = item['source_directory']
        with tarfile.open(archive) as package:
            members = [m for m in package.getmembers() if m.isfile()
                       and m.name.startswith(directory + '/') and wanted(m.name[len(directory) + 1:])]
            package.extractall(inputs, members=members, filter='data')
        return inputs / directory, archive

    foundation, foundation_archive = extract(profile['foundation_archive'], foundation_files.__contains__)
    collections, collections_archive = extract(profile['collections_archive'],
        lambda name: name.endswith('.swift') and any(name.startswith(path) for path in collections_dirs))
    apply_patches(foundation, profile['patches'])
    sources = [foundation / name for name in profile['foundation_files']]
    collection_sources = sorted(collections.rglob('*.swift'))
    if not all(p.is_file() for p in sources) or not collection_sources:
        raise RuntimeError('locked attributed string build inputs are incomplete')
    record['attributed_string'] = {'scope': profile['scope'], 'archives': [str(foundation_archive), str(collections_archive)],
        'foundation_sources': [str(p.relative_to(foundation)) for p in sources],
        'collections_sources': [str(p.relative_to(collections)) for p in collection_sources]}
    return sources, collection_sources


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['bootstrap', 'coregraphics', 'final'])
    for name in ['root', 'build', 'guest-build', 'swift-build', 'runtime', 'linker']:
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--with-combine', action='store_true')
    parser.add_argument('--with-concurrency', action='store_true')
    parser.add_argument('--arch', choices=['x86_64', 'arm64'], default='x86_64')
    args = parser.parse_args()
    deployment = ARM64_DEPLOYMENT_TARGET if args.arch == 'arm64' else X86_DEPLOYMENT_TARGET
    root, build, guest, swift, runtime = (getattr(args, x).resolve() for x in ['root', 'build', 'guest_build', 'swift_build', 'runtime'])
    build.mkdir(parents=True, exist_ok=True)
    bootstrap = build / 'bootstrap-runtime'
    native = swift_guest_paths(guest, args.arch)['native']
    staging = native / 'guest-bootstrap'
    manifest_path = native / 'build-manifest.json'
    manifest = json.loads(manifest_path.read_text())

    def recipe(install_name):
        matches = [c for c in manifest['commands'] if '-install_name' in c and c[c.index('-install_name') + 1] == install_name]
        if len(matches) != 1:
            raise RuntimeError('expected exactly one normal link recipe: ' + install_name)
        command = matches[0]
        objects = [Path(x) for x in command if x.endswith('.o')]
        if not objects or any(not p.is_relative_to(guest) or not p.is_file() for p in objects):
            raise RuntimeError('framework must use normal same-build objects: ' + install_name)
        return command, objects

    original, objects = recipe(COREGRAPHICS if args.phase == 'coregraphics' else FOUNDATION)
    record = {'phase': args.phase, 'architecture': args.arch, 'guest_manifest': str(manifest_path), 'guest_manifest_sha256': digest(manifest_path),
              'objc_objects': [{'path': str(p), 'sha256': digest(p)} for p in objects], 'commands': []}

    def run(command, name):
        command = list(map(str, command))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (name + '.stdout')).write_text(result.stdout)
        (build / (name + '.stderr')).write_text(result.stderr)
        record['commands'].append({'command': command, 'exit': result.returncode})
        (build / (args.phase + '-commands.json')).write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(f'{name} failed ({result.returncode}); see {build / (name + ".stderr")}')

    def compile_swift(command, name, inputs, outputs, compiler_sha256):
        # ObjC implementation changes still relink the framework, but do not
        # require recompiling unchanged Swift sources and imported declarations.
        files = set()
        for item in inputs:
            path = Path(item)
            if path.is_dir():
                files.update(p for p in path.rglob('*') if p.is_file())
            else:
                files.add(path)
        signature = {
            'command': list(map(str, command)), 'compiler_sha256': compiler_sha256,
            'inputs': {str(path): digest(path) for path in sorted(files)},
        }
        cache = build / (name + '-compile.json')
        previous = json.loads(cache.read_text()) if cache.is_file() else {}
        hashes = {str(path): digest(path) for path in outputs if path.is_file()}
        reused = (previous.get('input') == signature and len(hashes) == len(outputs)
                  and previous.get('outputs') == hashes)
        if reused:
            record['commands'].append({'command': signature['command'], 'exit': 0, 'reused': True})
            print('Reused ' + name + ' with unchanged sources and imported declarations.', flush=True)
        else:
            run(command, name)
            hashes = {str(path): digest(path) for path in outputs}
            temporary = cache.with_suffix('.tmp')
            temporary.write_text(json.dumps({'input': signature, 'outputs': hashes}, indent=2) + '\n')
            temporary.replace(cache)
        record['swift_compile'] = {'record': str(cache), 'reused': reused}

    if args.phase == 'bootstrap':
        if bootstrap.exists():
            shutil.rmtree(bootstrap)
        excluded = {runtime / name.lstrip('/') for name in [FOUNDATION, COREGRAPHICS]}

        def mirror(source, dest):
            dest.mkdir(parents=True, exist_ok=True)
            for p in source.iterdir():
                to = dest / p.name
                if p in excluded or p == runtime / 'usr/lib/swift':
                    continue
                if p.is_symlink():
                    to.symlink_to(p.readlink(), target_is_directory=p.is_dir())
                elif p.is_dir():
                    mirror(p, to)
                else:
                    to.symlink_to(p)
        mirror(runtime, bootstrap)
        record['bootstrap_frameworks'] = []
        for install_name in [FOUNDATION, COREGRAPHICS]:
            _, inputs = recipe(install_name)
            relative = install_name.lstrip('/')
            staged_image = staging / relative
            destination = bootstrap / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.symlink_to(staged_image)
            bundle = destination.parents[2]
            for path, target in [(bundle / 'Versions/Current', destination.parent.name),
                                 (bundle / destination.name, 'Versions/Current/' + destination.name)]:
                if not path.is_symlink():
                    path.symlink_to(target)
            record['bootstrap_frameworks'].append({'install_name': install_name, 'output': str(destination),
                'sha256': digest(destination), 'objects': [{'path': str(p), 'sha256': digest(p)} for p in inputs]})
        record['scope'] = 'same-build ObjC Foundation / C CoreGraphics link-time bootstrap; never installed'
    else:
        lock_name = 'swift-coregraphics' if args.phase == 'coregraphics' else 'swift-foundation'
        lock_path = root / 'third_party' / (lock_name + '.lock.json')
        lock = json.loads(lock_path.read_text())
        for item in lock['licenses'] + lock['vendored_inputs']:
            if digest(root / item['path']) != item['sha256']:
                raise RuntimeError('source/license differs from reviewed lock: ' + item['path'])
        sources = [root / item['path'] for item in lock['vendored_inputs']]
        _, host, core_record = swift_source_paths(swift)
        frontend = host / 'bin/swift-frontend'
        if digest(frontend) != core_record['host_frontend_sha256']:
            raise RuntimeError('compiler differs from source SwiftCore build')
        resource = swift / 'resource'
        # Never consume an earlier Foundation/CG module during incremental bootstrap.
        view = build / ('cg-resource' if args.phase == 'coregraphics' else 'foundation-resource')
        if view.exists():
            shutil.rmtree(view)
        (view / 'macosx').mkdir(parents=True)
        core_resources = ['module.modulemap', 'shims', 'macosx/Swift.swiftmodule']
        if args.arch == 'x86_64': core_resources.append('macosx/layouts-x86_64.yaml')
        for relative in core_resources:
            (view / relative).symlink_to(resource / relative, target_is_directory=(resource / relative).is_dir())
        if args.phase == 'final':
            overlays = ['CoreGraphics', 'ObjectiveC', 'Darwin', '_errno', '_StringProcessing', '_RegexParser']
            if args.with_combine:
                overlays.append('Combine')
            if args.with_concurrency:
                overlays.append('_Concurrency')
            for name in overlays:
                (view / 'macosx' / (name + '.swiftmodule')).symlink_to(resource / 'macosx' / (name + '.swiftmodule'))
        # Match the public installed SDK ownership of generated objc4 headers.
        # BOOL/NSZone must have the same native overlay types in provider SIL
        # and ordinary -O clients deserializing that SIL.
        sdk = build / (args.phase + '-sdk')
        if sdk.exists():
            shutil.rmtree(sdk)
        shutil.copytree(root / 'sdk/include', sdk)
        shutil.copytree(native / 'objc-headers/objc', sdk / 'objc', dirs_exist_ok=True)
        module_name = 'CoreGraphics' if args.phase == 'coregraphics' else 'Foundation'
        module = resource / 'macosx' / (module_name + '.swiftmodule')
        obj = build / (module_name + '.o')
        command = [frontend, '-emit-object', '-emit-module', '-emit-module-path', module, '-o', obj,
                   '-target', args.arch + '-apple-macosx' + deployment, '-enable-objc-interop', '-import-underlying-module',
                   '-module-name', module_name, '-package-name', 'SwiftCoreGraphics' if args.phase == 'coregraphics' else 'SwiftFoundation', '-enable-library-evolution',
                   '-parse-as-library', '-O', '-resource-dir', view, '-I', view / 'macosx', '-I', sdk,
                   '-module-cache-path', build / (module_name + '-clang-cache'), '-runtime-compatibility-version', 'none',
                   '-disable-autolinking-runtime-compatibility-dynamic-replacements',
                   '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-concurrency-module-import',
                   '-disable-implicit-string-processing-module-import', '-Xcc', '-nostdinc',
                   '-Xcc', '-I' + str(sdk), '-Xcc', '-I' + str(native / 'objc-headers'),
                   '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include']
        if args.phase == 'final':
            attributed, collection_sources = attributed_sources(root, build, lock, record)
            collection_module = build / '_FoundationCollections.swiftmodule'
            collection_obj = build / '_FoundationCollections.o'
            collections_command = command.copy()
            collections_command.remove('-import-underlying-module')
            for option, value in [('-emit-module-path', collection_module), ('-o', collection_obj),
                                  ('-module-name', '_FoundationCollections'), ('-package-name', 'SwiftCollections')]:
                collections_command[collections_command.index(option) + 1] = value
            collections_command += ['-disable-availability-checking', '-D', 'COLLECTIONS_SINGLE_MODULE'] + collection_sources
            collections_record = build / '_FoundationCollections.json'
            collections_input = {'argv': list(map(str, collections_command)),
                'source_sha256': lock['attributed_string']['collections_archive']['sha256'],
                'compiler_sha256': core_record['host_frontend_sha256'],
                'swift_module_sha256': digest(resource / 'macosx/Swift.swiftmodule')}
            existing = json.loads(collections_record.read_text()) if collections_record.is_file() else {}
            collection_outputs = [collection_module, collection_obj]
            def collection_hashes():
                return {p.name: digest(p) for p in collection_outputs if p.is_file()}
            if (existing.get('input') != collections_input or
                len(existing.get('outputs', {})) != len(collection_outputs) or
                existing['outputs'] != collection_hashes()):
                run(collections_command, 'swift-FoundationCollections')
                collections_record.write_text(json.dumps({'input': collections_input,
                    'outputs': collection_hashes()}, indent=2) + '\n')
            record['attributed_string']['collections_build'] = str(collections_record)
            (view / 'macosx' / collection_module.name).symlink_to(collection_module)
            # Swift Collections' private Rope shipped later than AttributedString.
            # Both are linked into this library. The public API keeps its own availability.
            command += ['-enable-experimental-feature',
                        'AvailabilityMacro=FoundationPreview 0.1:macOS 13.3, iOS 16.4, tvOS 16.4, watchOS 9.4',
                        '-enable-experimental-feature',
                        'AvailabilityMacro=FoundationPreview 0.4:macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0',
                        '-disable-availability-checking',
                        '-D', 'FOUNDATION_FRAMEWORK', '-D', 'MINE_FOUNDATION_FRAMEWORK', '-D', 'NO_FORMATTERS']
            sources += attributed
        compile_swift(command + sources, 'swift-' + module_name,
                      [*sources, sdk, view, resource / 'shims', host / 'lib/clang/17/include'],
                      [module, obj], core_record['host_frontend_sha256'])
        core = runtime / 'usr/lib/swift/libswiftCore.dylib'
        install_name = COREGRAPHICS if args.phase == 'coregraphics' else FOUNDATION
        destination = runtime / install_name.lstrip('/')
        destination.parent.mkdir(parents=True, exist_ok=True)
        bundle = destination.parents[2]
        for path, target in [(bundle / 'Versions/Current', destination.parent.name),
                             (bundle / destination.name, 'Versions/Current/' + destination.name)]:
            if not path.is_symlink():
                path.symlink_to(target)
        command = [x.replace(str(staging), str(bootstrap)).replace(str(runtime), str(bootstrap)) for x in original]
        command[command.index('-o') + 1] = str(destination.with_name(destination.name + '.tmp'))
        extra = [str(obj), str(core)]
        if args.phase == 'final':
            swift_libraries = runtime / 'usr/lib/swift'
            extra += ['-syslibroot', str(runtime), '-L', str(swift_libraries),
                      str(collection_obj), str(swift_libraries / 'libswiftObjectiveC.dylib'),
                      str(swift_libraries / 'libswiftDarwin.dylib'),
                      str(swift_libraries / 'libswift_StringProcessing.dylib'),
                      str(runtime / 'System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation'),
                      '-reexport_library', str(runtime / COREGRAPHICS.lstrip('/')),
                      '-alias',
                      '_$s10Foundation12URLQueryItemV4name5valueACSSh_SSSghtcfC',
                      '_$s10Foundation12URLQueryItemV4name5valueACSS_SSSgtcfC']
            if args.with_combine:
                extra.append(str(runtime / COMBINE.lstrip('/')))
            if args.with_concurrency:
                extra.append(str(swift_libraries / 'libswift_Concurrency.dylib'))
        command[command.index('-o'):command.index('-o')] = extra
        run(command, 'final-' + module_name + '-link')
        Path(command[command.index('-o') + 1]).replace(destination)
        outputs = [destination, module, obj]
        if args.phase == 'final':
            installed_collection_module = resource / 'macosx' / collection_module.name
            shutil.copy2(collection_module, installed_collection_module)
            outputs.extend([installed_collection_module, collection_obj])
        alias_install_name = f'/usr/lib/swift/libswift{module_name}.dylib'
        alias = runtime / alias_install_name.lstrip('/')
        force_src = build / f'swift{module_name}-force-load.s'
        force_obj = build / f'swift{module_name}-force-load.o'
        # Mach-O Swift force-load names already include their leading underscores.
        force_symbol = f'__swift_FORCE_LOAD_$_swift{module_name}'
        force_src.write_text(f'.section __DATA,__data\n.globl {force_symbol}\n'
                             f'.p2align 3\n{force_symbol}:\n.quad 1\n')
        clang = host / 'bin/clang' if args.arch == 'arm64' else args.linker.parent / 'clang'
        run([clang, '-target', f'{args.arch}-apple-macos{deployment}', '-c', force_src, '-o', force_obj],
            'compatibility-force-load')
        alias_temp = alias.with_name(alias.name + '.tmp')
        run([args.linker, '-Z', '-arch', args.arch, '-platform_version', 'macos', deployment, SDK_VERSION,
             '-no_fixup_chains', '-syslibroot', runtime, '-L', swift_guest_paths(guest, args.arch)['host_stub'].parent,
             '-L', runtime / 'usr/lib', '-L', runtime / 'usr/lib/system', '-F', runtime / 'System/Library/Frameworks',
             '-dylib', '-install_name', alias_install_name,
             '-reexport_library', destination, force_obj, '-o', alias_temp], 'compatibility-reexport-link')
        alias_temp.replace(alias)
        outputs.append(alias)
        record.update({'source_lock_sha256': digest(lock_path),
                       'swift_core_record_sha256': digest(swift / 'build-record.json'),
                       'compiler_resource_view': str(view),
                       'outputs': [{'path': str(p), 'sha256': digest(p)} for p in outputs],
                       'guest_manifest_note': 'Framework entries describe C/ObjC bootstrap; final hashes are in phase records',
                       'scope': lock['scope']})
    (build / (args.phase + '-record.json')).write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps({'phase': args.phase, 'source_built': True, 'record': str(build / (args.phase + '-record.json'))}), flush=True)


if __name__ == '__main__':
    main()
