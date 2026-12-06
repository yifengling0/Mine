# SPDX-License-Identifier: MIT
"""Build Mine's shared framework sources as ARM64 Mach-O framework images.

The source lists, dependency graph and re-export graph all come from
`tools/build_frameworks.py`'s `FRAMEWORKS`/`REEXPORTS`, so the ARM slice is the
same implementation the x86_64 guest ships -- not a parallel ARM port.

Every link is strict. `ld64.lld -dylib` defaults to `-undefined error`, so a
symbol the ARM runtime set does not provide fails the build here instead of
becoming a load-time surprise.
"""
import subprocess
from pathlib import Path

from build_frameworks import (FRAMEWORKS, PRIVATE_FRAMEWORKS, REEXPORTS, qr_decoder,
                              write_packagekit_resources)
from build_security import build_security_source_objects


# frameworks whose image directory uses "Versions/A" (identical CONDITION to
# tools/build_frameworks.py, kept in sync deliberately rather than guessed).
_VERSION_A = {
    'CoreData', 'CoreFoundation', 'CFNetwork', 'CoreServices', 'Cocoa', 'Carbon',
    'IOKit', 'CoreVideo', 'CoreGraphics', 'CoreText', 'ApplicationServices',
    'Security', 'QuartzCore', 'ScriptingBridge', 'SystemConfiguration',
    'CoreAudio', 'OpenGL', 'AVFoundation', 'AVFAudio', 'WebKit', 'CoreMedia',
    'VideoToolbox', 'VideoDecodeAcceleration', 'IOSurface', 'AddressBook', 'AudioToolbox', 'AudioUnit',
    'Metal', 'MetalKit', 'MetalPerformanceShaders', 'UniformTypeIdentifiers',
    'NaturalLanguage', 'SoundAnalysis', 'StoreKit', 'MLCompute', 'CoreML',
    'Vision', 'iTunesLibrary', 'AVKit', 'ServiceManagement', 'LocalAuthentication', 'CoreBluetooth', 'IOBluetooth', 'CoreMIDI', 'MediaAccessibility', 'MediaPlayer', 'SecurityInterface', 'ForceFeedback', 'CryptoTokenKit',
}
_VERSION_A_EXTRA = {
    'SceneKit', 'JavaScriptCore', 'LDAP', 'GSS', 'AGL', 'PencilKit', 'QuickLook',
    'QuickLookThumbnailing', 'PDFKit', 'CoreTelephony', 'GLKit', 'QuickLookUI',
    'Quartz', 'Photos', 'GLUT', 'OpenCL', '_LocationEssentials', 'CoreLocation',
    'CoreWLAN', 'CoreAudioKit', 'ImageCaptureCore', 'Accelerate', 'OpenDirectory',
    'DiskArbitration', 'MediaToolbox', 'CoreMediaIO', 'ImageIO', 'CoreImage',
    'Cinematic', 'MetalPerformanceShadersGraph', 'ColorSync', 'GameController',
    'MultipeerConnectivity', 'UserNotifications', 'CloudKit', 'FinderSync',
    'AuthenticationServices', 'SafariServices',
    'DeviceCheck', 'Speech', 'OSLog', 'MetalFX', 'ScreenCaptureKit', 'BackgroundAssets',
    'EventKit', 'Contacts', 'MapKit', 'VisionKit',
    'Hypervisor', 'SpriteKit', 'GameplayKit', 'ModelIO',
    'MetricKit', 'FileProvider', 'CoreHaptics', 'ExceptionHandling', 'Kerberos', 'NetFS', 'Network',
}


def framework_version_letter(name):
    if name in PRIVATE_FRAMEWORKS or name in _VERSION_A_EXTRA:
        return 'A'
    return 'A' if name in _VERSION_A else 'C'


def framework_install_name(name, letter):
    directory = 'PrivateFrameworks' if name in PRIVATE_FRAMEWORKS else 'Frameworks'
    return f'/System/Library/{directory}/{name}.framework/Versions/{letter}/{name}'


def arm_source_name(name, file):
    """The manifest names x86_64 assembly; use the AArch64 counterpart instead.

    `Invocation-arm64.S` provides _mineInvocationCall, _mineCocoaForward and
    _mineXPCBlockCapture for Apple AArch64, so the three x86_64 assembly inputs
    collapse into that one object. This mirrors what the x86_64 build does with
    its own `-x86_64.S` files -- same sources, arch-appropriate spelling.
    """
    if name == 'Foundation':
        if file == 'Invocation-x86_64.S':
            return ['Invocation-arm64.S']
        if file in ('Forward-x86_64.S', 'XPCBlockCapture.S'):
            return []  # both symbols live in Invocation-arm64.S
    if file.endswith('.S') and name not in ('Foundation', 'JavaScriptCore', 'LDAP', 'OpenCL'):
        # The remaining assembly inputs are x86_64-only.
        return []
    if name == 'Accelerate' and file == 'Lapack.c':
        # LAPACK's variable-size matrix ABI requires its own ARM64 bridge.
        return []
    return [file]


def build_arm64_frameworks(*, root, runtime, objects, compile, link, host_stub,
                           arm_system, arm_objc, extra_libraries, framework_names,
                           cxx_headers, icu_common=None, icu_i18n=None,
                           libxml2_include=None, zlib_source=None, sqlite_include=None,
                           lcms_include=None, dispatch_include=None,
                           framework_tables=None, text_include=None,
                           metal_include=None, mbedtls_source=None, bootstrap=None, stage_coredata=False, log=print):
    """Compile and strictly link `framework_names` in dependency order."""
    dest = runtime / 'System/Library/Frameworks'
    private_dest = runtime / 'System/Library/PrivateFrameworks'
    images = {}
    built = []
    staged = {"Foundation", "CoreGraphics", "AppKit"}
    if stage_coredata:
        staged.add("CoreData")

    for name in framework_names:
        sources, dependencies = FRAMEWORKS[name]
        private = name in PRIVATE_FRAMEWORKS
        directory = private_dest if private else dest
        if bootstrap is not None and name in staged:
            directory = bootstrap / "System/Library/Frameworks"
        letter = framework_version_letter(name)
        bundle = directory / f'{name}.framework'
        version = bundle / 'Versions' / letter
        image = version / name
        install_name = framework_install_name(name, letter)

        flags = [
            '-I', str(root / 'sdk/include'),
            '-I', str(objects / 'objc-headers'),
            '-I', str(root / 'src/runtime/objc/include'),
            '-I', str(dispatch_include),
            '-I', str(root / '.cache/sources/swift-corelibs-libdispatch-swift-6.1.2-RELEASE/src/BlocksRuntime'),
            '-fblocks', '-fobjc-exceptions', '-fexceptions', '-funwind-tables', '-fobjc-weak',
        ]
        flags.append('-fobjc-arc' if name == 'UserNotifications' else '-fno-objc-arc')
        if name in ('Foundation', 'CoreFoundation', 'CoreGraphics', 'CoreServices', 'ColorSync',
                    'CoreText', 'NaturalLanguage'):
            if icu_common and icu_i18n:
                flags += ['-DU_DISABLE_RENAMING=1', '-I', str(icu_common), '-I', str(icu_i18n)]
        if name in ('Foundation', 'WebKit'):
            if libxml2_include:
                flags += ['-I', str(objects / 'guest-libxml2'), '-I', str(libxml2_include)]
        if name == 'Foundation':
            if framework_tables:
                flags += ['-I', str(framework_tables)]
        if name in ('CoreText', 'NaturalLanguage'):
            if text_include:
                flags += ['-I', str(text_include)]
            if framework_tables:
                flags += ['-I', str(framework_tables)]
        if name in ('IOSurface', 'QuartzCore', 'CoreData', 'AppKit', 'SystemConfiguration', 'IOKit', 'LocalAuthentication', 'CoreBluetooth', 'IOBluetooth', 'CoreMIDI', 'CryptoTokenKit', 'MetricKit', 'FileProvider', 'CoreHaptics'):
            flags += ['-I', str(dispatch_include)]
        if name in ('CoreData', 'CoreServices', 'EventKit', 'Contacts', 'DeviceCheck', 'FileProvider') and sqlite_include:
            flags += ['-I', str(sqlite_include)]
        if name in ('Metal', 'MetalPerformanceShaders', 'MetalPerformanceShadersGraph') and metal_include:
            flags += ['-I', str(metal_include)]
        if name in ('CoreGraphics', 'ColorSync'):
            flags += ['-I', str(root / 'src/frameworks/ColorSync/compat')]
            if lcms_include:
                flags += ['-I', str(lcms_include)]
        if name == 'ImageIO' and zlib_source:
            flags += ['-I', str(zlib_source), '-fno-strict-aliasing']

        compiled = []
        if name == 'CoreImage':
            qr_directory, qr_sources = qr_decoder(root)
            flags += ['-I', str(qr_directory)]
            compiled.extend(compile(qr_directory / file, 'CoreImage-quirc-' + Path(file).stem,
                            ['-std=c11', '-fvisibility=hidden'], False) for file in qr_sources)
        if name == 'Security':
            def compile_security(path, stem, extra):
                return compile(path, stem, extra, False)
            compiled = build_security_source_objects(root, compile_security, mbedtls_source, objects / 'objc-headers')
        for file in ([] if name == 'Security' else sources):
            for actual in arm_source_name(name, file):
                path = root / 'src/frameworks' / name / actual
                cxx = actual.endswith('.mm')
                extra = list(flags)
                if cxx:
                    extra = [*cxx_headers, *extra, '-std=c++20']
                    if name == 'Accelerate':
                        extra.append('-ffp-contract=off')
                elif actual.endswith('.c'):
                    extra = ['-I', str(objects / 'objc-headers'), *extra]
                elif actual.endswith('.S'):
                    extra = [*extra, '-x', 'assembler-with-cpp']
                if name == 'StoreKit' and actual in ('ReceiptRequest.m', 'Commerce.m'):
                    extra = [*extra, '-fobjc-arc']
                compiled.append(compile(path, f'{name}-{Path(actual).stem}', extra, cxx))

        arguments = list(compiled)
        if name == 'WebKit':
            arguments += [str(runtime / 'usr/lib/libxml2.2.dylib')]
        if name in ('QuickLook', 'QuickLookUI', 'Quartz', 'GLUT', 'MediaPlayer', 'Vision', 'AuthenticationServices',
                    'CoreLocation', '_LocationEssentials', 'CoreWLAN', 'ImageCaptureCore'):
            arguments += ['-compatibility_version', '1.0']
        if name in ('Quartz', 'GLUT', 'MediaPlayer', 'Vision', 'AuthenticationServices',
                    '_LocationEssentials', 'CoreWLAN', 'ImageCaptureCore'):
            arguments += ['-current_version', '1.0']
        if name == 'SafariServices':
            arguments += ['-compatibility_version', '535.0', '-current_version', '535.0']
        if name == 'PackageKit':
            arguments += ['-compatibility_version', '1.0', '-current_version', '434.0']
        if name == 'CoreAnalytics':
            arguments += ['-compatibility_version', '1.0', '-current_version', '1.0']
        if name == 'CoreLocation':
            arguments += ['-current_version', '3077.0.4']
        if name == 'Security':
            arguments += ['-exported_symbols_list', str(root / 'src/frameworks/Security/exports.list'),
                          str(runtime / 'usr/lib/system/libunwind.dylib')]
        for dependency in dependencies:
            if dependency in images:
                arguments.append(images[dependency])
        for dependency in REEXPORTS.get(name, ()):
            if dependency in images:
                arguments += ['-reexport_library', images[dependency]]
        if any(file.endswith('.mm') for file in sources):
            arguments += [str(runtime / 'usr/lib/libc++.1.dylib'),
                          str(runtime / 'usr/lib/libc++abi.dylib')]
        if name == 'Foundation':
            # Clang's CFSTR records take the address of the Objective-C constant
            # string class on both architectures. build_frameworks.py links the
            # x86_64 Foundation with this exact alias; the ARM image needs the
            # same so ___CFConstantStringClassReference resolves inside the
            # Foundation image that owns NSConstantString.
            arguments += ['-alias', '_OBJC_CLASS_$_NSConstantString',
                          '___CFConstantStringClassReference']
        elif 'Foundation' in images:
            # Clang emits ___CFConstantStringClassReference for every CFSTR record.
            # On x86_64 the symbol is defined once, by Foundation's alias, and the
            # other images import it from the framework they re-export. The strict
            # ARM link needs the same edge, so any image that has CF records
            # imports Foundation explicitly and CoreFoundation re-exports it.
            undefined = {line.split()[-1] for line in subprocess.run(
                ['llvm-nm', '-u', *map(str, compiled)], capture_output=True, text=True,
            ).stdout.splitlines() if line.strip()}
            if '___CFConstantStringClassReference' in undefined:
                arguments.append('-reexport_library' if name == 'CoreFoundation'
                                 else '-lazy_library')
                arguments.append(images['Foundation'])
        # The host bridge is an import-only .tbd on both architectures: it names
        # the typed handlers the runtime answers, so the framework image records
        # an honest dependency instead of quietly linking zero.
        arguments += [host_stub]
        arguments += [*extra_libraries, arm_objc, arm_system]
        link(install_name, image, arguments)
        for path, target in ((bundle / 'Versions/Current', letter),
                             (bundle / name, 'Versions/Current/' + name)):
            if not path.is_symlink():
                path.symlink_to(target)
        if name == 'PackageKit':
            write_packagekit_resources(bundle, version)
        images[name] = image
        if name == 'Network':
            path = 'usr/lib/libnetwork.dylib'
            link('/' + path, runtime / path, ['-reexport_library', image])
        built.append((name, image))
        log(f'  ARM64 framework {name}: {image}')

    return built
