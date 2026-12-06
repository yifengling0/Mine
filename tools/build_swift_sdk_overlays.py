#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build licensed Swift SDK overlays from normal source and compiler inputs."""
from guest_versions import SDK_VERSION, X86_DEPLOYMENT_TARGET
import argparse
import hashlib
import json
import shutil
import subprocess
import sys
from pathlib import Path
from build_swift_runtime import swift_source_paths, swift_guest_paths, swift_target_info


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('module', choices=['Accessibility', 'Accelerate', 'AppKit', 'Darwin', 'ObjectiveC', 'NaturalLanguage', 'UniformTypeIdentifiers', 'os', 'OSLog', 'SceneKit', '_errno', 'CoreFoundation', 'Dispatch', 'CloudKit', 'CoreML', 'CoreData', 'CoreTransferable'])
    for name in ['root', 'build', 'guest-build', 'swift-build', 'runtime', 'linker']:
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--foundation-build', type=Path)
    parser.add_argument('--clang', type=Path)
    parser.add_argument('--dispatch-concurrency', action='store_true')
    parser.add_argument('--dispatch-combine', action='store_true')
    args = parser.parse_args()
    root, build, guest, swift, runtime = (
        getattr(args, key).resolve() for key in
        ['root', 'build', 'guest_build', 'swift_build', 'runtime'])
    build.mkdir(parents=True, exist_ok=True)
    dispatch = args.module == 'Dispatch'
    if args.dispatch_combine and not dispatch:
        parser.error('--dispatch-combine requires Dispatch')
    uti = args.module == 'UniformTypeIdentifiers'
    darwin = args.module == 'Darwin'
    errno_overlay = args.module == '_errno'
    corefoundation = args.module == 'CoreFoundation'
    accelerate = args.module == 'Accelerate'
    legacy_os = args.module == 'os'
    oslog_store = args.module == 'OSLog'
    scenekit = args.module == 'SceneKit'
    cloudkit = args.module == 'CloudKit'
    coreml = args.module == 'CoreML'
    coredata = args.module == 'CoreData'
    appkit = args.module == 'AppKit'
    transferable = args.module == 'CoreTransferable'
    accessibility = args.module == 'Accessibility'
    standalone_framework = transferable or accessibility
    needs_foundation = args.module == 'NaturalLanguage' or uti or legacy_os or oslog_store or scenekit or cloudkit or coreml or coredata or appkit or standalone_framework
    foundation = args.foundation_build.resolve() if args.foundation_build else None
    if needs_foundation and foundation is None:
        parser.error('--foundation-build is required for Foundation-dependent overlays')
    if (legacy_os or oslog_store or dispatch or cloudkit or coreml or coredata or appkit) and args.clang is None:
        parser.error('--clang is required for this overlay')
    lock_name = {
        'Accelerate': 'swift-accelerate', 'Darwin': 'swift-darwin', 'UniformTypeIdentifiers': 'swift-uniformtypeidentifiers', 'os': 'swift-os',
        'Dispatch': 'swift-dispatch', 'OSLog': 'swift-oslog', 'SceneKit': 'swift-scenekit', '_errno': 'swift-errno', 'CoreFoundation': 'swift-corefoundation',
        'CloudKit': 'swift-cloudkit',
        'CoreML': 'swift-coreml',
        'CoreData': 'swift-coredata',
        'AppKit': 'swift-appkit',
        'CoreTransferable': 'swift-coretransferable',
        'Accessibility': 'swift-accessibility',
    }.get(args.module, 'swift-sdk-overlays')
    lock_path = root / 'third_party' / (lock_name + '.lock.json')
    lock = json.loads(lock_path.read_text())
    entry = lock['overlays'][args.module]
    sources = [entry['source'], *entry.get('additional_sources', [])]
    if args.dispatch_combine:
        sources.append(lock['combine_scheduler'])
    for item in lock['licenses'] + lock['shared_inputs'] + sources:
        if digest(root / item['path']) != item['sha256']:
            raise RuntimeError('source/license differs from reviewed lock: ' + item['path'])
    source_files = [root / item['path'] for item in sources]

    core_record_path = swift / 'build-record.json'
    upstream_source, host, core_record = swift_source_paths(swift)
    for name in entry.get('upstream_sources', []):
        path = upstream_source / name
        if digest(path) != lock['upstream']['sources'][name]:
            raise RuntimeError('upstream source differs from reviewed lock: ' + name)
        source_files.append(path)
    arch, _ = swift_target_info(core_record['target'])
    headers = swift_guest_paths(guest, arch)
    runtime_clang = host / 'bin/clang' if arch == 'arm64' else args.clang
    frontend = host / 'bin/swift-frontend'
    core = runtime / 'usr/lib/swift/libswiftCore.dylib'
    if digest(frontend) != core_record['host_frontend_sha256'] or digest(core) != core_record['output_sha256']:
        raise RuntimeError('compiler/Core differs from the normal source Swift build')
    manifest_path = headers['native'] / 'build-manifest.json'
    manifest = None if scenekit or (arch == 'arm64' and args.module == 'ObjectiveC') else json.loads(manifest_path.read_text())
    record = {'module': args.module, 'architecture': arch, 'scope': lock['scope'], 'source_lock_sha256': digest(lock_path),
              'swift_core_record_sha256': digest(core_record_path),
              'guest_manifest_sha256': None if manifest is None else digest(manifest_path), 'commands': []}

    def require_outputs(path):
        value = json.loads(path.read_text())
        for item in value['outputs']:
            if digest(item['path']) != item['sha256']:
                raise RuntimeError('dependency no longer matches its completed source build: ' + item['path'])
        return {'path': str(path), 'sha256': digest(path), 'outputs': value['outputs']}

    libraries = [core, runtime / 'usr/lib/libSystem.B.dylib']
    if not (darwin or accelerate or errno_overlay):
        libraries.insert(1, runtime / 'usr/lib/libobjc.A.dylib')
    if appkit:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        record['coregraphics'] = require_outputs(foundation / 'coregraphics-record.json')
        record['objectivec'] = require_outputs(guest / ('swift-arm64-objectivec' if arch == 'arm64' else 'swift-sdk-overlays') / 'ObjectiveC-record.json')
        frameworks = runtime / 'System/Library/Frameworks'
        libraries += [frameworks / 'Foundation.framework/Versions/C/Foundation',
                      frameworks / 'CoreGraphics.framework/Versions/A/CoreGraphics',
                      runtime / 'usr/lib/swift/libswiftObjectiveC.dylib']
    if transferable:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        record['uti'] = require_outputs(guest / ('swift-arm64-uniformtypeidentifiers' if arch == 'arm64' else 'swift-sdk-overlays') / 'UniformTypeIdentifiers-record.json')
        libraries += [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                      runtime / 'System/Library/Frameworks/Combine.framework/Versions/A/Combine',
                      runtime / 'usr/lib/swift/libswiftObjectiveC.dylib',
                      runtime / 'usr/lib/swift/libswiftUniformTypeIdentifiers.dylib',
                      runtime / 'usr/lib/swift/libswift_Concurrency.dylib']
    if accessibility:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        record['appkit'] = require_outputs(guest / ('swift-arm64-appkit' if arch == 'arm64' else 'swift-appkit') / 'AppKit-record.json')
        libraries += [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                      runtime / 'System/Library/Frameworks/AppKit.framework/Versions/C/AppKit']
    if dispatch:
        record['objectivec'] = require_outputs(guest / ('swift-arm64-objectivec' if arch == 'arm64' else 'swift-sdk-overlays') / 'ObjectiveC-record.json')
        c_dispatch = runtime / 'usr/lib/system/libdispatch.dylib'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and
                   c[c.index('-install_name') + 1] == '/usr/lib/system/libdispatch.dylib' and
                   c[c.index('-o') + 1] == str(c_dispatch)]
        if len(recipes) != 1:
            raise RuntimeError('Dispatch requires the normal final ObjC libdispatch recipe')
        c_objects = [Path(x) for x in recipes[0] if x.endswith('.o')]
        if not c_objects or any(not p.is_relative_to(guest) or not p.is_file() for p in c_objects):
            raise RuntimeError('Dispatch requires normal same-build ObjC dispatch objects')
        header = headers['dispatch'] / 'os/object.h'
        if digest(header) != lock['C_dispatch']['generated_object_header_sha256']:
            raise RuntimeError('Dispatch requires the reviewed actual ObjC class visibility header')
        record['C_dispatch'] = {'path': str(c_dispatch), 'sha256': digest(c_dispatch),
                                'class_header_sha256': digest(header),
                                'objects': [{'path': str(p), 'sha256': digest(p)} for p in c_objects]}
        libraries = [c_dispatch, runtime / 'usr/lib/system/libsystem_blocks.dylib',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib'] + libraries
    if dispatch and args.dispatch_concurrency:
        record['concurrency'] = require_outputs(guest / ('swift-arm64-concurrency' if arch == 'arm64' else 'swift-concurrency') / 'build-record.json')
        libraries.append(runtime / 'usr/lib/swift/libswift_Concurrency.dylib')
    if args.dispatch_combine:
        combine = guest / ('swift-arm64-combine' if arch == 'arm64' else 'swift-combine')
        record['combine'] = require_outputs(combine / 'Combine-record.json')
        libraries.append(runtime / 'System/Library/Frameworks/Combine.framework/Versions/A/Combine')
    if darwin:
        record['errno'] = require_outputs(build.parent / ('swift-arm64-errno' if arch == 'arm64' else 'swift-errno') / '_errno-record.json')
        errno_image = runtime / 'usr/lib/swift/libswift_errno.dylib'
        # A true re-export keeps the historical Darwin image ABI available,
        # with only one shared implementation of the thread-local accessors.
        libraries += ['-reexport_library', errno_image]
    if corefoundation:
        install_name = '/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and
                   c[c.index('-install_name') + 1] == install_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal Guest CoreFoundation link recipe')
        image = runtime / install_name.lstrip('/')
        record['C_CoreFoundation'] = {'path': str(image), 'sha256': digest(image),
                                      'recipe': recipes[0]}
        libraries.insert(1, image)
        graphics = runtime / 'System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics'
        record['CoreGraphics_reexport'] = {'path': str(graphics), 'sha256': digest(graphics),
                                           'reason': 'Original two-level SwiftCF ordinals also bind real CGFloat metadata.'}
        libraries += ['-u', '_$s12CoreGraphics7CGFloatVMn', '-reexport_library', graphics]
    if scenekit:
        foundation_record = foundation / 'final-record.json'
        expected = {Path(item['path']).name: item['sha256']
                    for item in json.loads(foundation_record.read_text())['outputs']}
        products = [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                    swift / 'resource/macosx/Foundation.swiftmodule', runtime / 'usr/lib/swift/libswiftFoundation.dylib']
        for product in products:
            if digest(product) != expected[product.name]:
                raise RuntimeError('SceneKit requires matching normal Swift Foundation product: ' + str(product))
        record['foundation'] = {'path': str(foundation_record), 'sha256': digest(foundation_record),
                                'outputs': [{'path': str(p), 'sha256': digest(p)} for p in products]}
        image = runtime / 'System/Library/Frameworks/SceneKit.framework/Versions/A/SceneKit'
        header = root / 'sdk/include/SceneKit/SceneKit.h'
        record['SceneKit_C_provider'] = {'path': str(image), 'sha256': digest(image),
                                        'header_sha256': digest(header)}
        libraries = [image, runtime / 'System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics',
                     runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation'] + libraries
    if accelerate:
        install_name = '/System/Library/Frameworks/Accelerate.framework/Versions/A/Accelerate'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and
                   c[c.index('-install_name') + 1] == install_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal Guest Accelerate framework link recipe')
        objects = [Path(p) for p in recipes[0] if p.endswith('.o')]
        if not objects or any(not p.is_relative_to(guest) or not p.is_file() for p in objects):
            raise RuntimeError('Accelerate requires normal same-build C framework objects')
        image = runtime / install_name.lstrip('/')
        record['C_Accelerate_objects'] = [{'path': str(p), 'sha256': digest(p)} for p in objects]
        record['C_Accelerate_sha256'] = digest(image)
        libraries.insert(1, image)
    if args.module == 'NaturalLanguage':
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        record['objectivec'] = require_outputs(build / 'ObjectiveC-record.json')
        install_name = '/System/Library/Frameworks/NaturalLanguage.framework/Versions/A/NaturalLanguage'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and
                   c[c.index('-install_name') + 1] == install_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal Guest NaturalLanguage framework link recipe')
        objects = [Path(p) for p in recipes[0] if p.endswith('.o')]
        if not objects or any(not p.is_relative_to(guest) or not p.is_file() for p in objects):
            raise RuntimeError('C tokenizer must use normal same-build Guest objects')
        record['C_tokenizer_objects'] = [{'path': str(p), 'sha256': digest(p)} for p in objects]
        libraries = [runtime / install_name.lstrip('/'),
                     runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib'] + libraries

    if legacy_os:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        record['objectivec'] = require_outputs(guest / ('swift-arm64-objectivec' if arch == 'arm64' else 'swift-sdk-overlays') / 'ObjectiveC-record.json')
        libraries = [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib', '-reexport_library',
                     runtime / 'usr/lib/system/libsystem_trace.dylib'] + libraries

    if oslog_store:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        image = runtime / 'System/Library/Frameworks/OSLog.framework/Versions/A/OSLog'
        record['OSLog_framework'] = {'path': str(image), 'sha256': digest(image)}
        libraries = ['-reexport_library', image,
                     runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib', *libraries]

    if cloudkit:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        libraries = [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib', *libraries]

    if coreml:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        record['concurrency'] = require_outputs(guest / ('swift-arm64-concurrency' if arch == 'arm64' else 'swift-concurrency') / 'build-record.json')
        libraries = [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib',
                     runtime / 'usr/lib/swift/libswift_Concurrency.dylib', *libraries]

    if coredata:
        record['foundation'] = require_outputs(foundation / 'final-record.json')
        combine_record = guest / 'swift-combine/Combine-record.json'
        if not combine_record.is_file():
            combine_record = guest / 'swift-combine-subset/Combine-subset-record.json'
        record['combine'] = require_outputs(combine_record)
        record['concurrency'] = require_outputs(guest / ('swift-arm64-concurrency' if arch == 'arm64' else 'swift-concurrency') / 'build-record.json')
        libraries = [runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation',
                     runtime / 'System/Library/Frameworks/Combine.framework/Versions/A/Combine',
                     runtime / 'usr/lib/swift/libswiftObjectiveC.dylib',
                     runtime / 'usr/lib/swift/libswift_Concurrency.dylib', *libraries]

    if uti:
        foundation_record = foundation / 'final-record.json'
        foundation_image = runtime / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation'
        foundation_module = swift / 'resource/macosx/Foundation.swiftmodule'
        overlay_image = runtime / 'usr/lib/swift/libswiftFoundation.dylib'
        expected = {Path(item['path']).name: item['sha256']
                    for item in json.loads(foundation_record.read_text())['outputs']}
        for leaf in [foundation_image, foundation_module, overlay_image]:
            if digest(leaf) != expected[leaf.name]:
                raise RuntimeError('UTType requires matching source-built Swift Foundation: ' + str(leaf))
        record['foundation_record_sha256'] = digest(foundation_record)
        uti_name = '/System/Library/Frameworks/UniformTypeIdentifiers.framework/Versions/A/UniformTypeIdentifiers'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and
                   c[c.index('-install_name') + 1] == uti_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal Guest UniformTypeIdentifiers framework link recipe')
        image = runtime / uti_name.lstrip('/')
        record['guest_uti_sha256'] = digest(image)
        libraries = [image, foundation_image, runtime / 'usr/lib/swift/libswiftObjectiveC.dylib'] + libraries

    def run(command, name):
        command = list(map(str, command))
        result = subprocess.run(command, capture_output=True, text=True)
        (build / (name + '.stdout')).write_text(result.stdout)
        (build / (name + '.stderr')).write_text(result.stderr)
        record['commands'].append({'command': command, 'exit': result.returncode})
        (build / (args.module + '-commands.json')).write_text(json.dumps(record, indent=2) + '\n')
        if result.returncode:
            raise RuntimeError(f'{name} failed ({result.returncode}); see {build / (name + ".stderr")}')

    if darwin:
        platform = upstream_source / 'stdlib/public/Platform/Platform.swift'
        posix_errors = upstream_source / 'stdlib/public/Platform/POSIXError.swift'
        math_constants = upstream_source / 'stdlib/public/Platform/Math.swift'
        math_template = upstream_source / 'stdlib/public/Platform/tgmath.swift.gyb'
        for path in (platform, posix_errors, math_constants, math_template):
            relpath = path.relative_to(upstream_source).as_posix()
            if digest(path) != lock['upstream']['sources'][relpath]:
                raise RuntimeError('upstream source differs from reviewed lock: ' + relpath)
        upstream = platform.read_text()
        stdio = upstream.split('public var stdin : UnsafeMutablePointer<FILE> {', 1)[1].split('#elseif os(OpenBSD)', 1)[0]
        process = upstream.split('@available(*, unavailable, message: "Please use threads or posix_spawn*()")', 1)[1]
        process = process.split('#endif', 1)[0]
        signals = upstream.split('public var SIG_DFL: sig_t?', 1)[1].split('#elseif os(OpenBSD)', 1)[0]
        time = upstream.split('@available(SwiftStdlib 5.7, *)\nextension timespec', 1)[1]
        time = time.split('\n#endif\n\n//===', 1)[0]
        generated_platform = build / 'DarwinPlatform.swift'
        generated_platform.write_text(
            upstream.split('import SwiftShims', 1)[0]
            + 'public var stdin : UnsafeMutablePointer<FILE> {' + stdio
            + '@available(*, unavailable, message: "Please use threads or posix_spawn*()")' + process
            + 'public var SIG_DFL: sig_t?' + signals
            + '@available(macOS 13.0, *)\nextension timespec'
            + time.replace('@available(SwiftStdlib 5.7, *)', '@available(macOS 13.0, *)') + '\n')
        generated_math = build / 'DarwinTGMath.swift'
        generated_constants = build / 'DarwinMathConstants.swift'
        generated_constants.write_text(math_constants.read_text().removeprefix('@_exported import _math\n'))
        generated_errors = build / 'DarwinPOSIXError.swift'
        errors = posix_errors.read_text()
        darwin_errors, remaining_errors = errors.split('#elseif os(Linux) || os(Android)', 1)
        darwin_errors = darwin_errors.replace(
            '  case ETIME           = 101\n',
            '''  case ETIME           = 101
  case _EOPNOTSUPP_UNIX2003 = 102
  public static var EOPNOTSUPP: POSIXErrorCode { return ._EOPNOTSUPP_UNIX2003 }
''').replace(
            '  public static var ELAST: POSIXErrorCode { return EQFULL }',
            '  case ENOTCAPABLE = 107\n  public static var ELAST: POSIXErrorCode { return .ENOTCAPABLE }')
        generated_errors.write_text(darwin_errors + '#elseif os(Linux) || os(Android)' + remaining_errors)
        run([sys.executable, upstream_source / 'utils/gyb', '--line-directive=', '-o', generated_math,
             math_template], 'darwin-math-source')
        source_files += [generated_platform, generated_constants, generated_errors, generated_math]

    resource = swift / 'resource'
    view = build / (args.module + '-resource')
    if view.exists():
        shutil.rmtree(view)
    (view / 'macosx').mkdir(parents=True)
    names = ['module.modulemap', 'shims', 'macosx/Swift.swiftmodule']
    if arch == 'x86_64': names.append('macosx/layouts-x86_64.yaml')
    if darwin or errno_overlay:
        shim = 'stdlib/public/SwiftShims/swift/shims/LibcOverlayShims.h'
        shim_hash = digest(resource / 'shims/LibcOverlayShims.h')
        if shim_hash != lock['upstream']['sources'][shim]:
            raise RuntimeError('Darwin requires the matching locked SwiftOverlayShims header')
        record['swift_overlay_shims_sha256'] = shim_hash
    if darwin:
        names += ['macosx/_errno.swiftmodule']
    if dispatch:
        names += ['macosx/ObjectiveC.swiftmodule']
    if args.dispatch_combine:
        names += ['macosx/Combine.swiftmodule']
    if ((needs_foundation and (resource / 'macosx/_Concurrency.swiftmodule').is_file())
            or transferable or coreml or coredata or (dispatch and args.dispatch_concurrency)):
        names += ['macosx/_Concurrency.swiftmodule']
    if transferable:
        names += ['macosx/UniformTypeIdentifiers.swiftmodule']
    if accessibility:
        names += ['macosx/AppKit.swiftmodule']
    if needs_foundation:
        names += ['macosx/Combine.swiftmodule', 'macosx/CoreGraphics.swiftmodule',
                  'macosx/Foundation.swiftmodule', 'macosx/ObjectiveC.swiftmodule']
        # The final Foundation module imports the regex runtime even when the
        # overlay itself disables Swift's implicit regex import.
        names += [name for name in ('macosx/_StringProcessing.swiftmodule', 'macosx/_RegexParser.swiftmodule')
                  if (resource / name).is_file()]
    for name in names:
        (view / name).symlink_to(resource / name, target_is_directory=(resource / name).is_dir())
    # Module header ownership must match the installed SDK, where the generated
    # objc4 public headers and Mine declarations share one include directory.
    # Merely including objc headers through an unrelated umbrella imports BOOL*
    # as Int8* instead of the genuine ObjectiveC.ObjCBool pointer.
    sdk = build / (args.module + '-sdk')
    if sdk.exists():
        shutil.rmtree(sdk)
    shutil.copytree(root / 'sdk/include', sdk)
    shutil.copytree(headers['objc'] / 'objc', sdk / 'objc', dirs_exist_ok=True)
    if dispatch:
        # Match the installed SDK: public generated dispatch/os headers overlay
        # the repository-owned module map, API notes and Swift shim declarations.
        prepared = headers['dispatch']
        for header in (prepared / 'dispatch').rglob('*.h'):
            destination = sdk / 'dispatch' / header.relative_to(prepared / 'dispatch')
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(header, destination)
        for name in ['object.h', 'generic_base.h', 'generic_unix_base.h']:
            shutil.copyfile(prepared / 'os' / name, sdk / 'os' / name)
    record['compiler_sdk_view'] = str(sdk)
    record['module_map_sha256'] = digest(sdk / 'module.modulemap')
    module = resource / 'macosx' / (args.module + '.swiftmodule')
    obj = build / (args.module + '.o')
    targets = {'Accelerate': '10.15', 'Darwin': X86_DEPLOYMENT_TARGET, 'ObjectiveC': X86_DEPLOYMENT_TARGET, 'NaturalLanguage': '10.14',
               'UniformTypeIdentifiers': '11.0', 'os': '15.0', 'SceneKit': '15.0', '_errno': X86_DEPLOYMENT_TARGET, 'CoreFoundation': X86_DEPLOYMENT_TARGET, 'Dispatch': X86_DEPLOYMENT_TARGET,
               'CloudKit': '12.0', 'CoreML': '12.0', 'CoreData': '10.15', 'OSLog': '12.0', 'AppKit': '11.0',
               'CoreTransferable': '13.0', 'Accessibility': '14.0'}
    link_names = {'Dispatch': 'swiftDispatch', '_errno': 'swift_errno', 'CoreML': 'swiftCoreML',
                  'CoreData': 'swiftCoreData', 'OSLog': 'swiftOSLog', 'AppKit': 'swiftAppKit'}
    target = targets[args.module]
    if arch == 'arm64' and int(target.split('.')[0]) < 11: target = '11.0'
    record['target'] = arch + '-apple-macosx' + target
    run([frontend, '-emit-object', '-emit-module', '-emit-module-path', module, '-o', obj,
         '-target', arch + '-apple-macosx' + target, '-enable-objc-interop',
         *([] if standalone_framework else ['-import-underlying-module']),
         '-module-name', args.module,
         *(['-module-link-name', link_names[args.module]] if args.module in link_names else []),
         '-enable-library-evolution', '-parse-as-library', '-O',
         '-resource-dir', view, '-I', view / 'macosx', '-I', sdk,
         '-module-cache-path', build / (args.module + '-clang-cache'), '-runtime-compatibility-version', 'none',
         '-disable-all-autolinking', '-disable-autolinking-runtime-compatibility-dynamic-replacements',
         '-disable-autolinking-runtime-compatibility-concurrency', '-disable-implicit-concurrency-module-import',
         '-disable-implicit-string-processing-module-import', '-disable-objc-attr-requires-foundation-module',
         *(['-Xcc', '-fblocks', '-Xcc', '-DSWIFT_SDK_OVERLAY_DISPATCH_EPOCH=2'] if dispatch else []),
         *(['-Xcc', '-fblocks'] if coreml or coredata else []),
         '-Xcc', '-nostdinc', '-Xcc', '-I' + str(sdk),
         *(['-Xcc', '-I' + str(swift / 'include')] if scenekit else []),
         '-Xcc', '-I' + str(headers['objc']), '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include',
         *source_files], 'swift-' + args.module)
    objects = [obj]
    if legacy_os:
        backend = build / 'OSBackend.o'
        resource_headers = Path(subprocess.check_output(
            [runtime_clang, '-print-resource-dir'], text=True).strip()) / 'include'
        run([runtime_clang, '-target', arch + '-apple-macos' + target, '-nostdinc',
             '-I', sdk, '-isystem', resource_headers, '-fno-objc-arc', '-fobjc-exceptions',
             '-fexceptions', '-fno-stack-protector', '-O1', '-c', root / entry['backend'],
             '-o', backend], 'os-backend')
        objects.append(backend)
    if dispatch:
        backend = build / 'Dispatch-ObjC.o'
        run([runtime_clang, '-target', arch + '-apple-macos' + target, '-x', 'objective-c++',
             '-nostdinc', '-nostdinc++', '-I', sdk, '-isystem', host / 'lib/clang/17/include',
             '-fblocks', '-fno-objc-arc', '-fobjc-exceptions', '-fexceptions',
             '-fno-stack-protector', '-DSWIFT_SDK_OVERLAY_DISPATCH_EPOCH=2', '-O1',
             '-c', root / entry['backend'], '-o', backend], 'Dispatch-ObjC')
        objects.append(backend)
    install_name = '/usr/lib/swift/libswift' + args.module + '.dylib'
    if standalone_framework:
        install_name = f'/System/Library/Frameworks/{args.module}.framework/Versions/A/{args.module}'
    destination = runtime / install_name.lstrip('/')
    if runtime_clang and not standalone_framework:
        force_src = build / (args.module + '-force-load.s')
        force_obj = build / (args.module + '-force-load.o')
        symbol = '__swift_FORCE_LOAD_$_' + destination.name[3:-6]
        force_src.write_text('.section __DATA,__data\n.globl ' + symbol + '\n.p2align 3\n' +
                             symbol + ':\n.quad 1\n')
        run([runtime_clang, '-target', arch + '-apple-macos' + target, '-c', force_src, '-o', force_obj],
            args.module + '-force-load')
        objects.append(force_obj)
    versions = ['-compatibility_version', '1.0', '-current_version', '1.0'] if uti or darwin or accelerate or scenekit or errno_overlay or corefoundation or cloudkit or coreml or coredata or oslog_store else []
    if coreml or coredata:
        framework = args.module
        install_name = '/System/Library/Frameworks/' + framework + '.framework/Versions/A/' + framework
        recipes = [command for command in manifest['commands'] if '-install_name' in command and
                   command[command.index('-install_name') + 1] == install_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal guest ' + framework + ' link recipe')
        guest_objects = [Path(path) for path in recipes[0] if path.endswith('.o')]
        if not guest_objects or any(not path.is_relative_to(guest) or not path.is_file() for path in guest_objects):
            raise RuntimeError(framework + ' must use normal same-build guest objects')
        record['C_' + framework + '_objects'] = [{'path': str(path), 'sha256': digest(path)} for path in guest_objects]
        image = runtime / install_name.lstrip('/')
        image.parent.mkdir(parents=True, exist_ok=True)
        pending = image.with_name(framework + '.swift.tmp')
        command = [str(arg) for arg in recipes[0]]
        output_index = command.index('-o')
        command[output_index:output_index + 2] = [str(obj), *map(str, libraries), '-o', str(pending)]
        run(command, 'link-' + framework + '-framework')
        pending.replace(image)
        for path, target_path in [(image.parents[1] / 'Current', 'A'),
                                  (image.parents[2] / framework, 'Versions/Current/' + framework)]:
            if not path.is_symlink():
                path.symlink_to(target_path)
        record['merged_into_image'] = True
        objects = [force_obj]
        libraries = ['-reexport_library', image]
    if cloudkit:
        install_name = '/System/Library/Frameworks/CloudKit.framework/Versions/A/CloudKit'
        recipes = [c for c in manifest['commands'] if '-install_name' in c and c[c.index('-install_name') + 1] == install_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal guest CloudKit link recipe')
        guest_objects = [Path(x) for x in recipes[0] if x.endswith('.o')]
        if not guest_objects or any(not p.is_relative_to(guest) or not p.is_file() for p in guest_objects):
            raise RuntimeError('CloudKit must use normal same-build guest objects')
        image = runtime / install_name.lstrip('/')
        image.parent.mkdir(parents=True, exist_ok=True)
        pending = image.with_name('CloudKit.tmp')
        run([args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', target, SDK_VERSION,
             '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime, '-L', guest / 'guest-objects',
             '-dylib', '-install_name', install_name, *versions, *guest_objects, obj, *libraries,
             '-o', pending], 'link-CloudKit-framework')
        pending.replace(image)
        bundle = image.parents[2]
        for path, target_path in [(bundle / 'Versions/Current', 'A'), (bundle / 'CloudKit', 'Versions/Current/CloudKit')]:
            if not path.is_symlink():
                path.symlink_to(target_path)
        objects = [force_obj]
        libraries = ['-reexport_library', image]
    if appkit:
        # New clients import Swift entries from AppKit.framework. Older
        # clients reach the same metadata through libswiftAppKit's re-export.
        appkit_name = '/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit'
        image = runtime / appkit_name.lstrip('/')
        recipes = [command for command in manifest['commands'] if '-install_name' in command and
                   command[command.index('-install_name') + 1] == appkit_name]
        if len(recipes) != 1:
            raise RuntimeError('expected one normal Guest AppKit framework link recipe')
        command = list(recipes[0])
        # The base link uses bootstrap Foundation and CoreGraphics. Use their
        # final images so Swift metadata binds alongside ObjC.
        for dependency in libraries:
            suffix = '/' + dependency.relative_to(runtime).as_posix()
            command = [str(dependency) if item.endswith(suffix) else item for item in command]
        pending_framework = build / 'AppKit.framework.tmp'
        output = command.index('-o')
        command[output:output + 2] = [str(obj), *map(str, libraries), '-o', str(pending_framework)]
        run(command, 'link-AppKit-framework')
        objects = [force_obj]
        libraries = ['-reexport_library', pending_framework]
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary_destination = destination.with_name(destination.name + '.tmp')
    aliases = []
    if transferable:
        # The encoder/decoder are fixed. Mine adds their Combine conformances
        # retroactively, which changes the mangled name of this initializer,
        # while callers still pass the same item metadata and two arguments.
        initializer = '_$s16CoreTransferable21CodableRepresentationV3for11contentTypeACyx10Foundation11JSONEncoderCAF11JSONDecoderC'
        signature = 'Gxm_07UniformG11Identifiers6UTTypeVtcAHRs_AJRs0_rlufC'
        retroactive = 'AH7Combine15TopLevelEncoderAAyHCg2_AjK0lM7DecoderAAyHCg3_'
        aliases = ['-alias', initializer + retroactive + signature, initializer + signature]
    run([args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', target, SDK_VERSION,
         '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime, '-L', headers['host_stub'].parent,
         '-dylib', '-install_name', install_name,
         *versions, *aliases, *objects, *libraries, '-o', temporary_destination], 'link-' + args.module)
    if appkit:
        image.parent.mkdir(parents=True, exist_ok=True)
        pending_framework.replace(image)
    temporary_destination.replace(destination)
    if standalone_framework or appkit:
        framework = image if appkit else destination
        bundle = framework.parents[2]
        for path, target_path in [(bundle / 'Versions/Current', framework.parent.name),
                                  (bundle / args.module, 'Versions/Current/' + args.module)]:
            if not path.is_symlink():
                path.symlink_to(target_path)
    outputs = [destination, module, *objects]
    if cloudkit or coreml or coredata or appkit:
        outputs += [image, obj]
    if darwin:
        for index in (1, 2, 3):
            name = f'swift_DarwinFoundation{index}'
            symbol = '__swift_FORCE_LOAD_$_' + name
            source = build / (name + '.s')
            marker = build / (name + '.o')
            source.write_text(f'.section __DATA,__data\n.globl {symbol}\n.p2align 3\n{symbol}:\n.quad 1\n')
            run([runtime_clang, '-target', arch + '-apple-macos' + target, '-c', source, '-o', marker],
                name + '-force-load')
            library = destination.with_name('lib' + name + '.dylib')
            pending = library.with_suffix('.dylib.tmp')
            run([args.linker, '-dylib', '-arch', arch, '-platform_version', 'macos', target, SDK_VERSION,
                 '-no_fixup_chains', '-Z', '-syslibroot', runtime,
                 '-install_name', '/usr/lib/swift/' + library.name, marker,
                 '-reexport_library', destination, '-o', pending], name + '-link')
            pending.replace(library)
            outputs.append(library)
    record['outputs'] = [{'path': str(p), 'sha256': digest(p)} for p in outputs]
    (build / (args.module + '-record.json')).write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps({'module': args.module, 'source_built': True,
                      'record': str(build / (args.module + '-record.json'))}), flush=True)


if __name__ == '__main__':
    main()
