#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compile application-side Mach-O from Mine sources, without a vendor sysroot."""
import argparse
import fcntl
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
from prepare_dispatch import prepare_dispatch
from prepare_objc import prepare_objc, rewrite_initializer_sections
from prepare_icu import prepare_icu, build_icu_data
from prepare_libxml2 import prepare_libxml2
from build_frameworks import build_frameworks
from build_curl import build_curl
from build_lcms import build_lcms
from build_security import verify_security_source
from build_sysvipc import prepare_sysvipc, SYSVIPC_INSTALL_NAME, SYSVIPC_LINK_OPTIONS
from guest_versions import SDK_VERSION, X86_DEPLOYMENT_TARGET, with_macos_deployment
from prepare_vision_detector import recipe_for as vision_recipe_for, stage_detector

ROOT = Path(__file__).resolve().parents[1]

APPLE_READPASSPHRASE = "gen/FreeBSD/readpassphrase.c"


def stage_readpassphrase(source, output):
    text = (source / APPLE_READPASSPHRASE).read_text()
    private_headers = {"xlocale_private.h", "namespace.h", "un-namespace.h", "libc_private.h",
                       "paths.h", "pwd.h"}
    lines = [line for line in text.splitlines()
             if not (match := re.fullmatch(r'#include [<"]([^>"]+)[>"]', line))
             or match[1] not in private_headers]
    replacements = {"_open": "open", "_read": "read", "_write": "write", "_close": "close",
                    "_sigaction": "sigaction"}
    text = "\n".join(lines).replace("\tlocale_t loc = __current_locale();\n", "")
    text = re.sub(r"\b_(?:open|read|write|close|sigaction)\b", lambda match: replacements[match[0]], text)
    text = re.sub(r"\b(isalpha|tolower|toupper)_l\(ch, loc\)", r"\1((unsigned char)ch)", text)
    staged = ('#include <stdlib.h>\n#define _PATH_TTY "/dev/tty"\n'
              '#define _PASSWORD_LEN 128\n#define _POSIX_VDISABLE 255\n' + text + "\n")
    if not output.is_file() or output.read_text() != staged:
        output.write_text(staged)
    return output

def file_digest(path, hashes):
    try:
        stat = path.stat()
        key = (path, stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns)
        digest = hashes.get(key)
        if digest is None:
            with path.open('rb') as handle:
                digest = hashlib.file_digest(handle, 'sha256').hexdigest()
            hashes[key] = digest
        return digest
    except OSError:
        return None


def guest_compiler_identity(clang, hashes):
    path = Path(shutil.which(clang) or clang).resolve()
    environment = {key: os.environ.get(key) for key in ('CPATH', 'C_INCLUDE_PATH', 'CPLUS_INCLUDE_PATH',
                   'OBJC_INCLUDE_PATH', 'SDKROOT', 'SOURCE_DATE_EPOCH', 'CCC_OVERRIDE_OPTIONS')}
    return [str(path), file_digest(path, hashes), environment]


def make_dependencies(path):
    # Clang emits one rule with our fixed target. Read Make escapes so paths
    # with spaces, backslashes, or dollar signs survive without shell parsing.
    raw = path.read_text().replace('\\\n', '')
    if not raw.startswith('mine-guest-object:'):
        return []
    tokens = re.findall(r'(?:\\[^\n]|[^\s\\])+', raw[len('mine-guest-object:'):])
    return [Path(re.sub(r'\\(.)', r'\1', token).replace('$$', '$')) for token in tokens]


def build_cached_object(command, output, hashes, compiler_identity, extra_inputs):
    metadata = output.with_suffix('.o.inputs.json')
    depfile = output.with_suffix('.o.d')
    try:
        previous = json.loads(metadata.read_text())
    except (OSError, ValueError):
        previous = {}
    identity = [compiler_identity, command]
    previous_inputs = previous.get('inputs') if isinstance(previous, dict) else None
    if (previous_inputs and isinstance(previous_inputs, dict) and previous.get('identity') == identity and
            previous.get('output') and previous['output'] == file_digest(output, hashes) and
            all(digest and file_digest(Path(path), hashes) == digest for path, digest in previous_inputs.items())):
        return None

    metadata.unlink(missing_ok=True)
    depfile.unlink(missing_ok=True)
    # Keep the normal object basename for Clang's debug and assembler records.
    temporary_dir = output.parent / '.compiling' / output.stem
    temporary_dir.mkdir(parents=True, exist_ok=True)
    temporary = temporary_dir / output.name
    temporary.unlink(missing_ok=True)
    result = subprocess.run([*command[:-1], str(temporary), '-MD', '-MF', str(depfile),
                             '-MT', 'mine-guest-object'], stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, check=False)
    if result.returncode:
        temporary.unlink(missing_ok=True)
        return result

    os.replace(temporary, output)
    try:
        dependencies = make_dependencies(depfile)
        if dependencies:
            dependencies += extra_inputs
            inputs = {str(path): file_digest(path, hashes) for path in dependencies}
            if all(inputs.values()):
                metadata.write_text(json.dumps({'identity': identity, 'inputs': inputs,
                                                'output': file_digest(output, hashes)}) + '\n')
    except OSError:
        pass
    finally:
        depfile.unlink(missing_ok=True)
    return result


def configure_cxx_headers(source, recipe, output):
    output.mkdir(parents=True, exist_ok=True)
    values = recipe['site_config']
    template = (source / recipe['configuration_template']).read_text()
    template = re.sub(r'^#cmakedefine01 (\w+)$',
        lambda m: '#define ' + m[1] + ' ' + values.get(m[1], '0'), template, flags=re.M)
    template = re.sub(r'^#cmakedefine (\w+)(.*)$',
        lambda m: '#define ' + m[1] + m[2] if m[1] in values else '/* #undef ' + m[1] + ' */',
        template, flags=re.M)
    template = re.sub(r'@(\w+)@', lambda m: values.get(m[1], ''), template)
    # Keep the installed C++ headers in sync with each guest library profile.
    # Native Linux tools do not use this configuration.
    overrides = recipe.get('arm64_disabled_features', ())
    if overrides:
        changes = ''.join(f'#undef {name}\n#define {name} 0\n' for name in overrides)
        position = template.rfind('#endif')
        template = template[:position] + '#if defined(__arm64__)\n' + changes + '#endif\n' + template[position:]
    (output / '__config_site').write_text(template)
    shutil.copyfile(source / recipe['assertion_handler'], output / '__assertion_handler')

def prepare_expat(root, source, component, config):
    recipe = json.loads((root / component['recipe']).read_text())
    for name, checksum in recipe['source_sha256'].items():
        file = source / name
        if not file.is_file() or hashlib.sha256(file.read_bytes()).hexdigest() != checksum:
            raise SystemExit('missing or changed locked Expat source; run tools/fetch_sources.py expat')
    license_file = root / component['license_file']
    if hashlib.sha256(license_file.read_bytes()).hexdigest() != recipe['source_sha256']['COPYING']:
        raise SystemExit('Expat license differs from the locked release')
    config.mkdir(parents=True, exist_ok=True)
    (config / 'expat_config.h').write_text(''.join(
        f'#define {name} {value}\n' for name, value in recipe['config'].items()))
    return recipe


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--build', type=Path, required=True)
    p.add_argument('--clang', required=True)
    p.add_argument('--linker', required=True)
    p.add_argument('--archiver', required=True)
    p.add_argument('--resource-dir', type=Path)
    p.add_argument('--libunwind-source', type=Path)
    p.add_argument('--libcxx-source', type=Path)
    p.add_argument('--libcxxabi-source', type=Path)
    p.add_argument('--compiler-rt-source', type=Path)
    p.add_argument('--apple-libc-source', type=Path)
    p.add_argument('--libc-common-source', type=Path)
    p.add_argument('--blocks-source', type=Path)
    p.add_argument('--dispatch-source', type=Path)
    p.add_argument('--objc-trampolines-source', type=Path)
    p.add_argument('--objc-source', type=Path)
    p.add_argument('--dyld-objc-source', type=Path)
    p.add_argument('--zlib-source', type=Path)
    p.add_argument('--expat-source', type=Path)
    p.add_argument('--libxml2-source', type=Path)
    p.add_argument('--bzip2-source', type=Path)
    p.add_argument('--math-source', type=Path)
    p.add_argument('--icu-source', type=Path)
    p.add_argument('--prepared-icu-data-record', type=Path)
    p.add_argument('--sqlite-source', type=Path)
    p.add_argument('--mbedtls-source', type=Path)
    p.add_argument('--curl-source', type=Path)
    p.add_argument('--lcms-source', type=Path)
    p.add_argument('--soundanalysis-python', required=True)
    p.add_argument('--soundanalysis-ffmpeg-prefix', type=Path, required=True)
    p.add_argument('--soundanalysis-cxx', default='c++')
    p.add_argument('--soundanalysis-inputs', type=Path)
    p.add_argument('--stage-swift-frameworks', action='store_true')
    p.add_argument('--swift-network', action='store_true')
    p.add_argument('--stage-swift-coreml', action='store_true')
    args = p.parse_args()
    # Record when this build started. The stamp mtime is set to this instant at
    # the end instead of "now", so a source edited while the build was running
    # is necessarily newer than the stamp and triggers the next build. With a
    # plain touch, an edit made concurrently with a long build would be older
    # than the stamp and silently skipped by ninja.
    build = args.build.resolve()
    build.mkdir(parents=True, exist_ok=True)
    # Independent Ninja invocations can target the same guest tree (including
    # wheel extraction and dylib staging). Serialize its writers per build root.
    build_lock = (build / '.mine-guest-build.lock').open('a')
    fcntl.flock(build_lock, fcntl.LOCK_EX)
    build_started_ns = time.time_ns()
    resource_dir = args.resource_dir or Path(subprocess.check_output(
        [args.clang, '-print-resource-dir'], text=True).strip())
    if not (resource_dir / 'include/stddef.h').is_file():
        raise SystemExit(f'missing Clang builtin headers: {resource_dir}')
    components = {item['name']: item for item in json.loads(
        (ROOT / 'third_party/sources.lock.json').read_text())['components']}
    bitmap_codec = components['stb-image']
    bitmap_header = ROOT / bitmap_codec['vendored_input']
    if hashlib.sha256(bitmap_header.read_bytes()).hexdigest() != bitmap_codec['sha256']:
        raise SystemExit('stb_image.h does not match the locked source')
    bitmap_writer = components['stb-image-write']
    writer_header = ROOT / bitmap_writer['vendored_input']
    if hashlib.sha256(writer_header.read_bytes()).hexdigest() != bitmap_writer['sha256']:
        raise SystemExit('stb_image_write.h does not match the locked source')
    compression_sources = {}
    for name, directory in [('bzip2', args.bzip2_source), ('zlib', args.zlib_source)]:
        component = components[name]
        source = directory or ROOT / '.cache/sources' / component['source_directory']
        recipe = json.loads((ROOT / component['recipe']).read_text())
        if not all((source / f).is_file() for f in recipe['required_source_files']):
            raise SystemExit(f'Fetch the pinned release with tools/fetch_sources.py {name}')
        compression_sources[name] = (source, recipe)
    expat_component = components['expat']
    expat_source = args.expat_source or ROOT / '.cache/sources' / expat_component['source_directory']
    expat_config = build / 'expat-config'
    expat_recipe = prepare_expat(ROOT, expat_source, expat_component, expat_config)
    math_component = components['openlibm']
    math_recipe = json.loads((ROOT / math_component['recipe']).read_text())
    math_source = args.math_source or ROOT / '.cache/sources' / math_component['source_directory']
    if not all((math_source / file).is_file() for file in math_recipe['required_source_files']):
        raise SystemExit('missing locked OpenLibm sources; run tools/fetch_sources.py openlibm')
    sqlite_component = components['sqlite']
    sqlite_recipe = json.loads((ROOT / sqlite_component['recipe']).read_text())
    sqlite_source = args.sqlite_source or ROOT / '.cache/sources' / sqlite_component['source_directory']
    for name in sqlite_recipe['required_source_files']:
        file = sqlite_source / name
        if not file.is_file() or hashlib.sha256(file.read_bytes()).hexdigest() != sqlite_recipe['source_sha256'][name]:
            raise SystemExit('missing or changed locked SQLite source; run tools/fetch_sources.py sqlite')
    mbedtls_component = components['mbedtls']
    mbedtls_source = verify_security_source(ROOT, args.mbedtls_source)
    curl_source = args.curl_source or ROOT / '.cache/sources' / components['curl']['source_directory']
    lcms_component = components['lcms2']
    lcms_source = args.lcms_source or ROOT / '.cache/sources' / lcms_component['source_directory']
    unwind_component = components['llvm-libunwind']
    unwind_source = args.libunwind_source or ROOT / '.cache/sources' / unwind_component['source_directory']
    unwind_recipe = json.loads((ROOT / unwind_component['recipe']).read_text())
    if not (unwind_source / 'src/libunwind.cpp').is_file():
        raise SystemExit(f'missing locked libunwind sources: {unwind_source}')
    cxx_component, abi_component = components['llvm-libcxx-headers'], components['llvm-libcxxabi']
    cxx_source = args.libcxx_source or ROOT / '.cache/sources' / cxx_component['source_directory']
    abi_source = args.libcxxabi_source or ROOT / '.cache/sources' / abi_component['source_directory']
    cxx_recipe = json.loads((ROOT / cxx_component['recipe']).read_text())
    abi_recipe = json.loads((ROOT / abi_component['recipe']).read_text())
    integer_component = components['llvm-compiler-rt-integer']
    integer_source = args.compiler_rt_source or ROOT / '.cache/sources' / integer_component['source_directory']
    integer_recipe = json.loads((ROOT / integer_component['recipe']).read_text())
    personality_component = components['llvm-compiler-rt-c-personality']
    personality_recipe = json.loads((ROOT / personality_component['recipe']).read_text())
    errors_component = components['apple-libc-error-messages']
    errors_source = args.apple_libc_source or ROOT / '.cache/sources' / errors_component['source_directory']
    errors_recipe = json.loads((ROOT / errors_component['recipe']).read_text())
    cxx_runtime_component = components['llvm-libcxx']
    cxx_runtime_recipe = json.loads((ROOT / cxx_runtime_component['recipe']).read_text())
    common_component = components['llvm-libc-common-utilities']
    common_source = args.libc_common_source or ROOT / '.cache/sources' / common_component['source_directory']
    blocks_component = components['swift-blocks-runtime']
    blocks_source = args.blocks_source or ROOT / '.cache/sources' / blocks_component['source_directory']
    blocks_recipe = json.loads((ROOT / blocks_component['recipe']).read_text())
    if not all((blocks_source / path).is_file() for path in blocks_recipe['required_source_files']):
        raise SystemExit('missing locked Swift Blocks sources; run tools/fetch_sources.py blocks')
    tramp_component = components['apple-objc-trampolines']
    tramp_source = args.objc_trampolines_source or ROOT / '.cache/sources' / tramp_component['source_directory']
    tramp_recipe = json.loads((ROOT / tramp_component['recipe']).read_text())
    if not all((tramp_source / path).is_file() for path in tramp_recipe['required_source_files']):
        raise SystemExit('missing locked objc4 trampolines; run tools/fetch_sources.py objc-trampolines')
    if not (cxx_source / 'include/__config').is_file() or not (abi_source / 'src/cxa_exception.cpp').is_file():
        raise SystemExit('missing locked libc++ headers or libc++abi source; run tools/fetch_sources.py llvm')
    libxml2_component = components['libxml2']
    libxml2_recipe = json.loads((ROOT / libxml2_component['recipe']).read_text())
    libxml2_source = args.libxml2_source or ROOT / '.cache/sources' / libxml2_component['source_directory']
    libxml2_config = prepare_libxml2(ROOT, build, libxml2_source, libxml2_component, libxml2_recipe)
    icu_component = components['apple-icu']
    icu_recipe = json.loads((ROOT / icu_component['recipe']).read_text())
    icu_original = args.icu_source or ROOT / '.cache/sources' / icu_component['source_directory']
    icu_source = build / 'icu-source'
    if args.prepared_icu_data_record:
        icu_data_record = json.loads(args.prepared_icu_data_record.read_text())
        icu_data = Path(icu_data_record['data_file'])
        if file_digest(icu_data, {}) != icu_data_record['sha256']:
            raise RuntimeError('The prepared ICU data package differs from its build record')
    else:
        prepare_icu(icu_original, icu_source, icu_component, icu_recipe)
        icu_data, icu_data_record = build_icu_data(icu_source, build / 'icu-host', icu_recipe,
                                                 args.clang, resource_dir, args.archiver)
    dispatch_component = components['swift-libdispatch']
    dispatch_recipe = json.loads((ROOT / dispatch_component['recipe']).read_text())
    dispatch_original = args.dispatch_source or ROOT / '.cache/sources' / dispatch_component['source_directory']
    dispatch_source = prepare_dispatch(dispatch_original, build / 'dispatch-source', dispatch_component, dispatch_recipe)
    dispatch_c_source = prepare_dispatch(dispatch_original, build / 'dispatch-c-source',
                                        dispatch_component, dispatch_recipe, objc=False)
    objc_component, dyld_objc_component = components['apple-objc4'], components['apple-dyld-objc-header']
    objc_recipe = json.loads((ROOT / objc_component['recipe']).read_text())
    dyld_objc_recipe = json.loads((ROOT / dyld_objc_component['recipe']).read_text())
    objc_original = args.objc_source or ROOT / '.cache/sources' / objc_component['source_directory']
    dyld_objc_source = args.dyld_objc_source or ROOT / '.cache/sources' / dyld_objc_component['source_directory']
    objc_headers = build / 'objc-headers'
    objc_source = prepare_objc(objc_original, dyld_objc_source, build / 'objc-source',
                              objc_headers, objc_component, objc_recipe, dyld_objc_recipe)
    obj = build / 'guest-objects'
    probes = build / 'probes'
    libraries = probes / 'libraries'
    runtime = build / 'runtime/usr/lib'
    for path in (obj, probes, libraries, runtime, runtime / 'system'):
        path.mkdir(parents=True, exist_ok=True)
    cxx_config = build / 'cxx-headers'
    configure_cxx_headers(cxx_source, cxx_recipe, cxx_config)
    cxx_headers = ['-nostdinc++', '-I', str(cxx_config), '-I', str(cxx_source / 'include'),
                   '-I', str(abi_source / 'include')]
    clang = [args.clang, '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-nostdinc',
             '-I', str(ROOT / 'sdk/include'), '-I', str(blocks_source / 'src/BlocksRuntime'),
             '-isystem', str(resource_dir / 'include'),
             '-ffreestanding', '-fno-builtin',
             '-fno-stack-protector', '-fno-asynchronous-unwind-tables', '-O1', '-g']
    linker = [args.linker, '-arch', 'x86_64', '-platform_version', 'macos',
              X86_DEPLOYMENT_TARGET, SDK_VERSION]
    # rust-lld can also be selected explicitly for development, never implicitly.
    if Path(args.linker).name == 'rust-lld':
        linker[1:1] = ['-flavor', 'darwin']
    linker += ['-Z', '-L', str(obj), '-L', str(libraries), '-L', str(runtime), '-L', str(runtime / 'system')]
    recipes = []
    available = len(os.sched_getaffinity(0))
    workers = min(available, 6)
    if jobs := os.environ.get('CMAKE_BUILD_PARALLEL_LEVEL'):
        workers = min(available, max(1, int(jobs)))
    compiler_pool = ThreadPoolExecutor(max_workers=workers)
    pending_compiles = []
    hashes = {}
    compiler_identity = guest_compiler_identity(args.clang, hashes)
    reused_objects = 0
    def finish_compiles():
        nonlocal reused_objects
        if not pending_compiles:
            return
        failure = None
        for future in pending_compiles:
            result = future.result()
            if result is None:
                reused_objects += 1
                continue
            sys.stdout.buffer.write(result.stdout)
            if result.returncode and failure is None:
                failure = subprocess.CalledProcessError(result.returncode, result.args)
        sys.stdout.buffer.flush()
        pending_compiles.clear()
        if failure is not None:
            raise failure
    def run(cmd):
        # A link, archive or generator may consume the immediately preceding
        # objects. Keep recipe order deterministic and wait at that boundary.
        finish_compiles()
        subprocess.run(cmd, check=True)
        recipes.append(cmd)
    def compile_file(file, name=None, extra=(), cxx=False, prefix=(), inputs=()):
        dest = obj / ((name or file.stem) + '.o')
        compiler = clang[:3] + list(prefix) + (cxx_headers if cxx else []) + clang[3:]
        command = compiler + list(extra) + ['-c', str(file), '-o', str(dest)]
        recipes.append(command)
        pending_compiles.append(compiler_pool.submit(build_cached_object, command, dest, hashes,
                                                     compiler_identity, list(inputs)))
        return dest
    system_sources = sorted((ROOT / 'src/system').glob('*.c'))
    host_symbols = sorted(set(re.findall(r'\bmine_host_\w+',
        '\n'.join(source.read_text() for source in system_sources))))
    # The snapshot-owner diagnostic is used to check that guest lists release
    # their Native leases; its implementation lives with the same backend.
    host_symbols = sorted(set(host_symbols) | {'mine_host_ifaddrs_live_snapshots',
                                             'mine_host_cc_live_contexts',
                                             'mine_host_resolver_snapshot',
                                             'mine_host_dispatch_mach_send_open',
                                             'mine_host_dispatch_mach_send_close',
                                             'mine_host_dispatch_mach_recv_validate',
                                             'mine_host_dispatch_mach_recv_open',
                                             'mine_host_dispatch_mach_recv_close',
                                             'mine_host_dispatch_mach_recv_stats',
                                             'mine_host_dispatch_resource_open',
                                             'mine_host_dispatch_resource_read',
                                             'mine_host_dispatch_resource_close',
                                             'mine_host_dispatch_proc_open',
                                             'mine_host_dispatch_proc_close',
                                             'mine_host_dispatch_proc_stats'})
    xar_file = ROOT / 'src/runtime/xar/xar.c'
    # XAR forwards the public C ABI without exposing its native objects' layout.
    xar_functions = re.findall(r'\b(xar_[a-z0-9_]+)\(', (ROOT / 'sdk/include/xar/xar.h').read_text())
    host_symbols = sorted(set(host_symbols) | {'mine_host_' + name for name in xar_functions})
    login_hosts = ('mine_host_login_items_read', 'mine_host_login_items_release',
                   'mine_host_login_items_live', 'mine_host_login_items_insert',
                   'mine_host_login_items_remove')
    host_symbols = sorted(set(host_symbols) | set(login_hosts))
    (obj / 'libLoginHost.tbd').write_text('--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n'
        "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n  - archs: [ x86_64 ]\n    symbols: [ "
        + ', '.join('_' + s for s in login_hosts) + ' ]\n...\n')
    tbd = obj / 'libHost.tbd'
    tbd_text = ('--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n'
                "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                '  - archs: [ x86_64 ]\n    symbols: [ dyld_stub_binder, ' + ', '.join('_' + s for s in host_symbols) + ' ]\n...\n')
    tbd.write_text(tbd_text)
    mine_runtime_tbd = runtime / 'mine/libHost.tbd'
    mine_runtime_tbd.parent.mkdir(parents=True, exist_ok=True)
    mine_runtime_tbd.write_text(tbd_text)
    system_destination = runtime / 'libSystem.B.dylib'
    # Several reduced images break the libSystem, dispatch and Objective-C
    # link cycle. Keep them on the linker's object search path until the
    # complete umbrella has every re-export.
    system = obj / system_destination.name
    system_alias = runtime / 'libSystem.dylib'
    if not system_alias.exists() and not system_alias.is_symlink():
        system_alias.symlink_to(system_destination.name)
    math_flags = list(math_recipe['flags'])
    for directory in math_recipe['include_directories']:
        math_flags += ['-I', str(math_source / directory)]
    # OpenLibm's own sources keep their private 32-byte environment ABI.
    math_internal_flags = math_flags + ['-D' + name + '=' + value
        for name, value in math_recipe.get('guest_internal_defines', {}).items()]
    math_objects = [str(compile_file(math_source / file, 'math-' + file.replace('/', '-'),
                                    math_internal_flags)) for file in math_recipe['sources']]
    darwin_math_flags = [flag for flag in math_flags if flag != '-fvisibility=hidden']
    for local_math in ('darwin_fenv', 'darwin_exp10', 'darwin_vector', 'darwin_long_double'):
        math_objects.append(str(compile_file(ROOT / ('src/runtime/math/' + local_math + '.c'),
                                            'math-' + local_math, darwin_math_flags)))
    math_runtime = build / math_recipe['output']
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', math_recipe['install_name'],
                  *math_objects, *[flag for alias, target in math_recipe.get('aliases', {}).items()
                                   for flag in ('-alias', '_' + target, '_' + alias)],
                  *[flag for name in math_recipe['exports'] + ['__kernel_sin', '__kernel_cos', '__kernel_rem_pio2', '__cospi']
                                   for flag in ('-exported_symbol', '_' + name)], '-o', str(math_runtime)])
    crash_object = compile_file(ROOT / 'src/support/crash_annotations.c')
    crash_client = obj / 'libCrashReporterClient.a'
    crash_client.unlink(missing_ok=True)
    run([args.archiver, '--format=darwin', 'rcsD', str(crash_client), str(crash_object)])
    system_objects = [str(compile_file(source, 'system-' + source.stem,
                                       extra=['-fblocks'] if source.name in ('word_compat.c', 'glob.c') else []))
                      for source in system_sources if source.name != 'backtrace.c']
    for name in ('setjmp-x86_64', 'stack-probe-x86_64'):
        system_objects.append(str(compile_file(ROOT / ('src/system/' + name + '.S'), 'system-' + name)))
    for component, source, recipe in ((integer_component, integer_source, integer_recipe),
            (errors_component, errors_source, errors_recipe)):
        for file in recipe['sources']:
            flags = [*recipe['flags'], *recipe.get('source_flags', {}).get(file, ())]
            if file in ('gen/FreeBSD/fmtcheck.c', 'stdlib/FreeBSD/random.c',
                        'stdlib/FreeBSD/getopt.c', 'stdlib/FreeBSD/getopt_long.c'):
                compat = ROOT/'src/runtime/bsd'
                flags += ['-I', str(compat), '-include', str(compat/'bsd_compat.h')]
                if file.endswith('/random.c'):
                    flags += ['-D' + n + '=mine_bsd_' + n for n in
                              ('random', 'srandom', 'srandomdev', 'initstate', 'setstate')]
            system_objects.append(str(compile_file(source/file, component['name'] + '-' + Path(file).name, flags)))
    compat = ROOT / 'src/runtime/bsd'
    for file in errors_recipe['network_sources']:
        flags = ['-I', str(compat), '-I', str(errors_source / 'fbsdcompat'),
                 '-include', str(compat / 'bsd_compat.h')]
        system_objects.append(str(compile_file(errors_source / file, 'system-' + Path(file).stem, extra=flags)))
    system_objects.append(str(compile_file(
        errors_source / errors_recipe['string_hash_source'], 'system-strhash',
        extra=[*errors_recipe['string_hash_flags'], '-I', str(errors_source / 'include'),
               '-include', str(compat / 'bsd_compat.h')])))
    passphrase = stage_readpassphrase(errors_source, obj / 'apple-readpassphrase.c')
    system_objects.append(str(compile_file(passphrase, 'apple-readpassphrase')))
    from build_cups import regex_inputs, cups_inputs
    regex_sources, regex_flags = regex_inputs(ROOT, cxx_source.parent)
    system_objects += [str(compile_file(path, 'system-regex-' + path.stem, list(map(str,regex_flags)))) for path in regex_sources]
    system_link = linker + ['-no_fixup_chains', '-dylib', '-install_name', '/usr/lib/libSystem.B.dylib',
                           '-alias', '_getopt', '_getopt$UNIX2003',
                           *[argument for name in ('open', 'read', 'children', 'set', 'close')
                             for argument in ('-alias', '_fts_' + name, '_fts_' + name + '$INODE64')],
                           *system_objects, str(crash_client), '-reexport_library', str(tbd),
                           '-reexport_library', str(math_runtime), '-o', str(system)]
    # Bootstrap the API dependency, then build libunwind and the umbrella reexport.
    run(system_link)
    unwind_objects = []
    for file in unwind_recipe['sources']:
        flags = [*unwind_recipe['flags'], '-I', str(unwind_source / 'include')]
        if file.endswith('.cpp'):
            flags += unwind_recipe['cxx_flags']
        elif file.endswith('.c'):
            flags += unwind_recipe['c_flags']
        unwind_objects.append(str(compile_file(unwind_source / file, 'unwind-' + Path(file).name, flags)))
    unwind = build / unwind_recipe['output']
    unwind.parent.mkdir(parents=True, exist_ok=True)
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', unwind_recipe['install_name'],
                  *unwind_objects, str(system), '-o', str(unwind)])
    personality_objects = [str(compile_file(integer_source / file, 'c-personality-' + Path(file).name,
        [*personality_recipe['flags'], '-I', str(unwind_source / 'include')]))
        for file in personality_recipe['sources']]
    system_link += personality_objects
    blocks_objects = [str(compile_file(blocks_source / file, 'blocks-' + Path(file).name,
                                      blocks_recipe['flags'])) for file in blocks_recipe['sources']]
    blocks_objects.append(str(compile_file(ROOT/'src/blocks/atexit_blocks.c', 'blocks-atexit', ['-fblocks'])))
    blocks_runtime = build / blocks_recipe['output']
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', blocks_recipe['install_name'],
        *blocks_objects, str(system), '-o', str(blocks_runtime)])
    backtrace_object = compile_file(ROOT / 'src/system/backtrace.c', 'system-backtrace', extra=[
        '-funwind-tables', '-fno-omit-frame-pointer', '-fno-optimize-sibling-calls',
        '-D_LIBUNWIND_IS_NATIVE_ONLY', '-I', str(unwind_source / 'include')])
    run(system_link + [str(backtrace_object), '-reexport_library', str(unwind), '-reexport_library', str(blocks_runtime)])
    tramp_objects = [str(compile_file(tramp_source / file, 'trampoline-' + Path(file).name,
                                     tramp_recipe['flags'])) for file in tramp_recipe['sources']]
    tramp_objects += [str(compile_file(ROOT / file, 'trampoline-' + Path(file).name,
                                      tramp_recipe['flags'])) for file in tramp_recipe['mine_sources']]
    trampolines = build / tramp_recipe['output']
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', tramp_recipe['install_name'],
        *tramp_objects, '-o', str(trampolines)])
    abi_objects = [str(compile_file(abi_source / file, 'cxxabi-' + Path(file).name,
        [*abi_recipe['flags'], '-I', str(cxx_source / 'src'), '-I', str(unwind_source / 'include')],
        cxx=True)) for file in abi_recipe['sources']]
    abi = build / abi_recipe['output']
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', abi_recipe['install_name'],
                  *abi_objects, str(crash_client), str(system), '-o', str(abi)])
    cxx_objects = [str(compile_file(cxx_source / file, 'libcxx-' + file.replace('/', '-'),
        [*cxx_runtime_recipe['flags'], '-I', str(cxx_source / 'src'), '-I', str(common_source)],
        cxx=True)) for file in cxx_runtime_recipe['sources']]
    cxx_objects.append(str(compile_file(ROOT / 'src/runtime/cxx/type_descriptor.cpp', 'libcxx-type-descriptor',
        [*cxx_runtime_recipe['flags'], '-fvisibility=default', '-I', str(cxx_source / 'src'),
         '-I', str(common_source)], cxx=True)))
    cxx_library = build / cxx_runtime_recipe['output']
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', cxx_runtime_recipe['install_name'],
                  *cxx_objects, str(crash_client), str(system), '-reexport_library', str(abi),
                  '-o', str(cxx_library)])
    icu_headers = ['-iquote', str(icu_source / 'icuSources/common'),
                   '-iquote', str(icu_source / 'icuSources/i18n'),
                   '-I', str(icu_source / 'icuSources/common'),
                   '-I', str(icu_source / 'icuSources/i18n')]
    icu_objects = []
    for file in icu_recipe['sources']:
        cpp = file.endswith('.cpp')
        flags = [*icu_recipe['flags'], *icu_recipe['cxx_flags' if cpp else 'c_flags'],
                 *icu_headers, '-I', str(ROOT / 'src/runtime/icu/include'),
                 '-DU_' + ('COMMON' if file.startswith('common/') else 'I18N') + '_IMPLEMENTATION']
        icu_objects.append(str(compile_file(icu_source / 'icuSources' / file,
                                           'icu-' + file.replace('/', '-'), flags, cxx=cpp)))
    data_assembly = obj / 'icu-data.s'
    data_assembly.write_text('.section __TEXT,__const\n.p2align 4\n.globl ' + icu_recipe['data_symbol'] +
                             '\n' + icu_recipe['data_symbol'] + ':\n.incbin ' +
                             json.dumps(str(icu_data), ensure_ascii=False) + '\n')
    icu_objects.append(str(compile_file(data_assembly, 'icu-data', inputs=(icu_data,))))
    icu_runtime = build / icu_recipe['output']
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', icu_recipe['install_name'],
                  *icu_objects, str(system), str(cxx_library), '-o', str(icu_runtime)])
    xar_runtime = runtime / 'libxar.1.dylib'
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', '/usr/lib/libxar.1.dylib',
                  '-compatibility_version', '1.0', str(compile_file(xar_file, 'mine-xar')),
                  str(tbd), str(system), '-o', str(xar_runtime)])
    compression_images = {}
    for name, (source, recipe) in compression_sources.items():
        output = Path(components[name]['outputs'][0])
        library = build / output
        flags = ['-DHAVE_UNISTD_H'] if name == 'zlib' else []
        objects = [str(compile_file(source/f, name+'-'+Path(f).stem, extra=flags))
                   for f in recipe['sources']]
        run(linker + ['-no_fixup_chains', '-dylib', '-install_name', '/usr/lib/' + library.name,
                      '-compatibility_version', '1.0', '-current_version', components[name]['version'],
                      *objects, str(system), '-o', str(library)])
        compression_images[name] = library
    lzfse = components['lzfse']
    lzfse_source = ROOT / '.cache/sources' / lzfse['source_directory']
    lzfse_recipe = json.loads((ROOT / lzfse['recipe']).read_text())
    lzfse_objects = [str(compile_file(lzfse_source / file, 'compression-' + Path(file).stem,
                                      extra=['-fvisibility=hidden'])) for file in lzfse_recipe['sources']]
    compression_runtime = runtime / 'libcompression.dylib'
    compression_object = compile_file(ROOT / 'src/runtime/compression/compression.c', 'mine-compression',
                                      extra=['-I', str(compression_sources['zlib'][0]), '-I', str(lzfse_source / 'src')])
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', '/usr/lib/libcompression.dylib',
                  '-compatibility_version', '1.0', '-current_version', '1.0', str(compression_object), *lzfse_objects,
                  str(compression_images['zlib']), str(system), '-o', str(compression_runtime)])
    expat_objects = [str(compile_file(expat_source / file, 'expat-' + Path(file).stem,
        extra=[*expat_recipe['flags'], '-I', str(expat_config)])) for file in expat_recipe['sources']]
    expat_runtime = build / expat_recipe['output']
    run(linker + ['-no_fixup_chains', '-no_implicit_dylibs', '-dylib',
        '-install_name', expat_recipe['install_name'],
        '-compatibility_version', expat_recipe['compatibility_version'],
        '-current_version', expat_recipe['current_version'], '-exported_symbol', '_XML_*',
        *expat_objects, str(system), '-o', str(expat_runtime)])
    iconv_runtime = runtime / 'libiconv.2.dylib'
    iconv_object = compile_file(ROOT / 'src/runtime/iconv/iconv.c', 'mine-iconv', extra=icu_headers)
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', '/usr/lib/libiconv.2.dylib',
                  '-compatibility_version', '7.0', '-current_version', '7.0',
                  str(iconv_object), str(icu_runtime), str(system), '-o', str(iconv_runtime)])

    libxml2_flags = [*libxml2_recipe['flags'], '-I', str(libxml2_config),
                     '-I', str(libxml2_source/'include'), '-I', str(compression_sources['zlib'][0])]
    libxml2_objects = [str(compile_file(libxml2_source / file, 'libxml2-' + Path(file).stem,
        extra=libxml2_flags)) for file in libxml2_recipe['sources']]
    libxml2_runtime = build / libxml2_recipe['output']
    run(linker + ['-no_fixup_chains', '-no_implicit_dylibs', '-dylib',
        '-install_name', libxml2_recipe['install_name'],
        '-compatibility_version', libxml2_recipe['compatibility_version'],
        '-current_version', libxml2_recipe['current_version'],
        *libxml2_objects, str(compression_images['zlib']), str(iconv_runtime),
        str(system), '-o', str(libxml2_runtime)])

    def dispatch_objects(source, *, objc):
        objects = []
        for file in dispatch_recipe['sources']:
            if file.endswith('.m') and not objc:
                continue
            cpp = file.endswith('.cpp')
            language = 'objc_flags' if file.endswith('.m') else 'cxx_flags' if cpp else 'c_flags'
            flags = [*dispatch_recipe['flags'], *dispatch_recipe[language], '-I', str(objc_headers)]
            for directory in ('', 'src', 'private'):
                flags += ['-I', str(source / directory)]
            objects.append(str(compile_file(source / file,
                ('dispatch-' if objc else 'dispatch-c-') + file.replace('/', '-'), flags, cxx=cpp,
                prefix=['-I', str(ROOT / 'src/runtime/dispatch/include')])))
        return objects
    # The source-built C fixture breaks the libSystem/dispatch/objc link cycle.
    # Its install name is the real dispatch name; it is never installed, and
    # the final umbrella is relinked against the ObjC implementation below.
    dispatch_c_fixture = build / dispatch_recipe['c_fixture']['output']
    aliases = [argument for pair in dispatch_recipe['aliases'] for argument in ['-alias', *pair]]
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', dispatch_recipe['install_name'],
        *dispatch_objects(dispatch_c_source, objc=False), str(system), str(abi), str(crash_client),
        *aliases, '-o', str(dispatch_c_fixture)])
    dispatch_runtime = build / dispatch_recipe['output']
    # Subsequent links find the umbrella reexport by its install-name basename.
    # Supply that path in an empty build tree. Keep an existing ObjC image
    # intact until its replacement is linked; truncating it here also corrupts
    # hard-linked runtime snapshots used by already running applications.
    if not dispatch_runtime.exists():
        temporary = dispatch_runtime.with_name(dispatch_runtime.name + '.bootstrap.tmp')
        shutil.copy2(dispatch_c_fixture, temporary)
        temporary.replace(dispatch_runtime)
    run(system_link + [str(backtrace_object), '-reexport_library', str(unwind),
        '-reexport_library', str(blocks_runtime), '-reexport_library', str(dispatch_c_fixture)])
    shutil.copy2(system, libraries / 'libSystem_c_fixture.dylib')
    objc_objects = []
    for file in [*objc_recipe['sources'], *objc_recipe['mine_sources']]:
        assembly = file.endswith('.s')
        flags = [*objc_recipe['flags'], '-DMINE_NATIVE_X86_64=1',
                 '-I', str(objc_headers), '-I', str(objc_source / 'runtime'),
                 '-I', str(dispatch_source), '-I', str(unwind_source / 'include')]
        if assembly:
            flags += ['-x', 'assembler-with-cpp']
        else:
            flags += [*objc_recipe['objcxx_flags'],
                      '-fexceptions' if file in objc_recipe['exception_sources'] else '-fno-exceptions']
        source_file = ROOT / file if file in objc_recipe['mine_sources'] else objc_source / file
        objc_objects.append(str(compile_file(source_file, 'objc4-' + Path(file).name,
                                             flags, cxx=not assembly,
                                             prefix=['-I', str(ROOT / 'src/runtime/objc/include')])))
    objc_runtime = build / objc_recipe['output']
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', objc_recipe['install_name'],
                  '-unexported_symbols_list', str(objc_source / 'unexported_symbols'),
                  *objc_objects, str(cxx_library), str(abi), str(system), str(crash_client),
                  '-o', str(objc_runtime)])
    objc_postprocess = rewrite_initializer_sections(objc_runtime)
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', dispatch_recipe['install_name'],
        *dispatch_objects(dispatch_source, objc=True), str(system), str(abi), str(objc_runtime),
        str(crash_client), *aliases, '-order_file', str(dispatch_source / dispatch_recipe['order_file']),
        '-o', str(dispatch_runtime)])
    xpc_runtime = runtime / 'system/libxpc.dylib'
    xpc_objects = [str(compile_file(ROOT / 'src/runtime/xpc' / file, 'xpc-' + file,
        extra=['-I', str(objc_headers), '-I', str(dispatch_source), '-fno-objc-arc', '-fblocks']))
        for file in ('Objects.m', 'Wire.m', 'Connection.m')]
    xpc_transport = compile_file(ROOT / 'src/frameworks/Foundation/xpc_transport.c', 'xpc-transport',
        extra=['-fvisibility=hidden'])
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', '/usr/lib/system/libxpc.dylib',
        *xpc_objects, str(xpc_transport), str(objc_runtime), str(system), str(dispatch_runtime),
        str(blocks_runtime), '-o', str(xpc_runtime)])
    trace_runtime = runtime / 'system/libsystem_trace.dylib'
    trace_object = compile_file(ROOT / 'src/runtime/oslog/Log.m', 'os-log',
        extra=['-I', str(objc_headers), '-fno-objc-arc', '-fblocks', '-fobjc-exceptions', '-fexceptions', '-funwind-tables'])
    asl_object = compile_file(ROOT / 'src/runtime/oslog/ASL.c', 'os-asl')
    notify_object = compile_file(ROOT / 'src/runtime/oslog/Notify.c', 'os-notify',
        extra=['-I', str(dispatch_source), '-fblocks'])
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', '/usr/lib/system/libsystem_trace.dylib',
        str(trace_object), str(asl_object), str(notify_object), str(objc_runtime), str(system),
        str(dispatch_runtime), str(blocks_runtime), str(unwind), '-o', str(trace_runtime)])
    sysvipc_runtime = runtime / 'libmine_sysvipc.dylib'
    sysvipc = compile_file(prepare_sysvipc(ROOT, obj), 'mine-hsl-sysvipc')
    sysvipc_abi = compile_file(ROOT / 'src/runtime/sysvipc/darwin.c', 'mine-sysvipc-darwin')
    run(linker + ['-syslibroot', str(build / 'runtime'), '-no_fixup_chains', '-no_implicit_dylibs', '-dylib',
                  '-install_name', SYSVIPC_INSTALL_NAME, *SYSVIPC_LINK_OPTIONS,
                  str(sysvipc), str(sysvipc_abi), str(system), '-o', str(sysvipc_runtime)])
    run(system_link + [str(backtrace_object), '-reexport_library', str(unwind),
        '-reexport_library', str(blocks_runtime), '-reexport_library', str(dispatch_runtime),
        '-reexport_library', str(xpc_runtime), '-reexport_library', str(trace_runtime),
        '-reexport_library', str(sysvipc_runtime)])
    system.replace(system_destination)
    system = system_destination
    resolver_runtime = runtime / 'libresolv.9.dylib'
    resolver_object = compile_file(ROOT / 'src/libraries/resolver/resolver.c', 'resolver')
    run(linker + ['-syslibroot', str(build / 'runtime'), '-no_fixup_chains',
                  '-no_implicit_dylibs', '-dylib', '-install_name', '/usr/lib/libresolv.9.dylib',
                  str(resolver_object), str(tbd), str(system), '-o', str(resolver_runtime)])
    resolver_alias = runtime / 'libresolv.dylib'
    if not resolver_alias.is_symlink() or resolver_alias.readlink() != Path(resolver_runtime.name):
        resolver_alias.unlink(missing_ok=True)
        resolver_alias.symlink_to(resolver_runtime.name)

    def library(name, source, extra=None, compile_flags=(), install_name=None):
        out = libraries / ('lib' + name + '.dylib')
        run(linker + ['-no_fixup_chains', '-dylib', '-install_name', install_name or '@rpath/' + out.name,
                      str(compile_file(source, name, extra=compile_flags)), str(system), '-o', str(out)] + (extra or []))
        return out
    # Public audit-token extraction uses the caller's immutable value. This
    # leaf requires neither audit-session creation nor a host library.
    sandbox_runtime = runtime / 'libsandbox.1.dylib'
    run(linker + ['-no_fixup_chains','-dylib','-install_name','/usr/lib/libsandbox.1.dylib','-compatibility_version','1','-current_version','1',
                  '-reexport_library',str(system),'-o',str(sandbox_runtime)])
    bsm_runtime = runtime / 'libbsm.0.dylib' 
    run(linker + ['-no_fixup_chains', '-no_implicit_dylibs', '-dylib',
        '-install_name', '/usr/lib/libbsm.0.dylib', '-compatibility_version', '1.0',
        '-current_version', '1.0',
        str(compile_file(ROOT / 'src/runtime/bsm/AuditToken.c', 'bsm-audit-token')),
        '-o', str(bsm_runtime)])
    # Genuine bounded pmenergy ABI: thread-safe Mach tick -> double ns.
    # Sampling/energy-impact entry points are intentionally not synthesized.
    pmenergy_runtime = runtime / 'libpmenergy.dylib'
    run(linker + ['-no_fixup_chains', '-no_implicit_dylibs', '-dylib',
        '-install_name', '/usr/lib/libpmenergy.dylib', '-compatibility_version', '1.0',
        '-current_version', '1.0',
        str(compile_file(ROOT / 'src/runtime/pmenergy/MachTime.c', 'pmenergy-mach-time')),
        str(system), '-o', str(pmenergy_runtime)])
    # Bounded genuine process identity/name samples; no synthetic energy data.
    pmsample_runtime = runtime / 'libpmsample.dylib'
    run(linker + ['-no_fixup_chains', '-no_implicit_dylibs', '-dylib',
        '-install_name', '/usr/lib/libpmsample.dylib', '-compatibility_version', '1.0',
        '-current_version', '1.0',
        str(compile_file(ROOT / 'src/runtime/pmsample/ProcessSample.c', 'pmsample-process')),
        str(system), '-o', str(pmsample_runtime)])
    fixture = library('fixture', ROOT / 'tests/loader/guest/fixture.c')
    plugin = library('plugin', ROOT / 'tests/loader/guest/plugin.c')
    library('reexport', ROOT / 'tests/loader/guest/reexport.c', ['-reexport_library', str(fixture)])
    guest = ROOT / 'tests/loader/guest'
    archive_headers = [arg for src, _ in compression_sources.values() for arg in ('-I', str(src))]
    run(linker + ['-no_fixup_chains', '-e', '_main',
                  str(compile_file(guest / 'vlc_archives.c', extra=archive_headers)),
                  *map(str, compression_images.values()), str(xar_runtime), str(system), '-o', str(probes / 'vlc_archives')])
    run(linker + ['-no_fixup_chains', '-e', '_main', str(compile_file(guest / 'iconv_runtime.c')),
                  str(iconv_runtime), str(system), '-o', str(probes / 'iconv_runtime')])
    # The pinned ld64.lld emits LC_MAIN. Use reserved header space to encode
    # the legacy entry without moving any section or applying any new fixups.
    start = compile_file(guest / 'unixthread_start.S', 'unixthread_entry')
    for name, source in [('legacy-probe', 'unixthread_start.c'), ('legacy-retire', 'unixthread_retire.c')]:
        template = obj / (name + '.template')
        run(linker + ['-no_fixup_chains', '-headerpad', '0x200', '-e', '_legacy_start',
                      str(start), str(compile_file(guest / source)), str(system), '-o', str(template)])
        run([sys.executable, str(ROOT / 'tests/loader/unixthread_fixture.py'), str(template),
             str(probes / name)])
    for name in ('icu_unicode', 'icu_format', 'icu_threads'):
        source = compile_file(guest / (name + '.c'), extra=icu_headers)
        run(linker + ['-no_fixup_chains', '-e', '_main', str(source), str(icu_runtime),
                      str(system), '-o', str(probes / name)])
    visibility_dep = library('visibility_dep', guest / 'visibility_dep.c')
    library('visibility_local', guest / 'visibility_local.c', [str(visibility_dep)])
    library('visibility_flat', guest / 'visibility_flat.c', ['-undefined', 'dynamic_lookup'])
    library('visibility_reexport', guest / 'reexport.c', ['-reexport_library', str(visibility_dep)])
    for suffix, value in (('local', 22), ('global', 33)):
        library('visibility_weak_' + suffix, guest / 'visibility_weak.c', compile_flags=['-DVALUE=' + str(value)])
    # This observer is a test fixture, placed only in probes/libraries. The test
    # runner copies it into a temporary runtime; it never enters runtime/install.
    observer = library('objc_observer', guest / 'objc_observer.c', install_name='/usr/lib/libobjc.A.dylib')
    objc_dependency = None
    for suffix, identifier in (('dep', 2), ('nested', 4), ('plain', 5), ('plugin', 3)):
        flags = ['-DMINE_OBJC_TEST_ID=' + str(identifier), '-DMINE_OBJC_TEST_FUNCTION=objc_' + suffix + '_value']
        imports = [str(observer)]
        if suffix == 'plain':
            flags += ['-DMINE_OBJC_TEST_PLAIN']
        if suffix == 'plugin':
            flags += ['-DMINE_OBJC_TEST_DEPENDENCY']
            imports += [str(objc_dependency)]
        output = library('objc_' + suffix, guest / 'objc_notify_image.c', imports, flags)
        if suffix == 'dep':
            objc_dependency = output
    library('objc_late_image', guest / 'objc_late_image.c')
    process_fixture = library('process_fixture', guest / 'process_fixture.c')
    diagnostics_fixture = library('diagnostics_fixture', guest / 'diagnostics_fixture.c', [str(crash_client)])
    run(linker + ['-no_fixup_chains', '-bundle',
        str(compile_file(guest / 'dyld_modules.c', 'dyld-module-fixture', extra=['-DMINE_MODULE_FIXTURE'])),
        str(system), '-o', str(libraries / 'module-fixture.bundle')])
    for name in ('hello', 'linked', 'tls', 'callback', 'dynamic', 'dynamic_failure', 'export_prefix', 'weak', 'errors', 'direct', 'unknown_syscall', 'exit', 'images', 'reexport_main', 'synchronization', 'thread_exit',
                 'thread_lifecycle', 'thread_keys', 'main_thread_exit', 'thread_once',
                 'thread_attributes', 'thread_cancel', 'poll_cancel', 'poll_interrupt', 'poll_limit', 'network_interfaces', 'network_ifaddrs', 'network_select', 'network_select_unlimited', 'dns_configuration', 'thread_rwlock', 'condition_notification', 'media_posix', 'varargs',
                 'dynamic_noload', 'dyld_modules', 'cxx_c_support', 'locale', 'rune_mask', 'playlist_strings', 'osatomic_add', 'nrand48', 'multibyte', 'filesystem', 'directory_rewind',
                 'streams', 'stdio_lifecycle', 'locale_format', 'stdio_scan', 'stdio_tempnam', 'file_acl', 'popen_close', 'system_command', 'runtime_support', 'calendar_timegm', 'socket_error', 'socket_messages', 'catalog', 'unfair_lock', 'allocation',
                 'mach_threads', 'mach_vm', 'mach_semaphores', 'vm_remap', 'dyld_metadata', 'dyld_visibility',
                 'objc_notifications', 'objc_notify_late', 'blocks', 'block_trampolines',
                 'process_runtime', 'resource_limits', 'thread_names', 'diagnostics_runtime', 'asl_query', 'signals_semaphores',
                 'objc_blocks_late', 'math_runtime', 'math_finite', 'math_ldexpl', 'math_llround', 'math_exp10', 'setjmp_runtime', 'timezone_runtime',
                 'cf_system_support', 'accounts_runtime', 'process_wait', 'pdf_signals'):
        src = ROOT / 'tests/loader/guest' / (name + '.c')
        imports = [str(fixture)] if name in ('linked','tls') else []
        if name == 'reexport_main':
            imports = [str(libraries / 'libreexport.dylib')]
        if name == 'objc_notifications':
            imports = [str(observer), str(objc_dependency), str(libraries / 'libobjc_plain.dylib')]
        if name == 'process_runtime':
            imports = [str(process_fixture)]
        if name == 'diagnostics_runtime':
            imports = [str(diagnostics_fixture), str(crash_client)]
        if name == 'setjmp_runtime':
            imports = [str(compile_file(guest / 'setjmp_registers.S', 'setjmp-registers'))]
        options = ['-undefined', 'dynamic_lookup'] if name == 'weak' else []
        compile_flags = {'objc_blocks_late': ['-fblocks'], 'media_posix': ['-fblocks'], 'dns_configuration': ['-fblocks', '-I', str(dispatch_source)], 'process_wait': ['-fstack-protector-all'], 'math_ldexpl': ['-ffp-model=strict']}
        run(linker + ['-no_fixup_chains', '-e', '_main', '-rpath', '@loader_path/libraries',
                      str(compile_file(src, extra=compile_flags.get(name, []))),
                      str(system), *imports, *options, '-o', str(probes / name)])
    modern_linker = linker.copy()
    version_index = modern_linker.index('-platform_version')
    modern_linker[version_index + 2:version_index + 4] = ['10.14', '11.0']
    run(modern_linker + ['-no_fixup_chains', '-e', '_main', str(obj / 'dyld_metadata.o'), str(system),
        '-o', str(probes / 'dyld_metadata_modern')])
    unwind_probe_flags = ['-funwind-tables', '-fno-omit-frame-pointer', '-fno-optimize-sibling-calls',
                          '-D_LIBUNWIND_IS_NATIVE_ONLY', '-I', str(unwind_source / 'include')]
    backtrace_flags = unwind_probe_flags + ['-fomit-frame-pointer']
    backtrace_fixture = library('backtrace_fixture', guest / 'backtrace_fixture.c',
                                compile_flags=backtrace_flags)
    for kind, flags in (('compact', []), ('dwarf', ['-DMINE_FORCE_DWARF'])):
        source = compile_file(guest / 'backtrace_runtime.c', 'backtrace-' + kind,
                              extra=backtrace_flags + flags)
        run(linker + ['-no_fixup_chains', '-e', '_main', '-rpath', '@loader_path/libraries',
            str(source), str(backtrace_fixture), str(system), '-o', str(probes / ('backtrace_' + kind))])
    unwind_fixture = libraries / 'libunwind_fixture.dylib'
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', '@rpath/libunwind_fixture.dylib',
        str(compile_file(ROOT / 'tests/loader/guest/unwind_fixture.c', extra=unwind_probe_flags)),
        str(system), '-o', str(unwind_fixture)])
    for kind, flags in (('compact', []), ('dwarf', ['-DMINE_FORCE_DWARF'])):
        unwind_probe = compile_file(ROOT / 'tests/loader/guest/unwind.c', 'unwind-' + kind,
                                    extra=unwind_probe_flags + flags)
        run(linker + ['-no_fixup_chains', '-e', '_main', '-export_dynamic',
            '-rpath', '@loader_path/libraries', str(unwind_probe), str(system), str(unwind_fixture),
            '-o', str(probes / ('unwind_' + kind))])
    cxx_probe_flags = ['-std=c++23', '-funwind-tables', '-fno-omit-frame-pointer',
                       '-fno-optimize-sibling-calls', '-D_LIBUNWIND_IS_NATIVE_ONLY',
                       '-I', str(unwind_source / 'include')]
    cleanup_fixture = library('c_cleanup', guest / 'c_cleanup_fixture.c',
        compile_flags=unwind_probe_flags + ['-fexceptions'])
    for kind, flags in (('compact', []), ('dwarf', ['-DMINE_FORCE_DWARF'])):
        cleanup_probe = compile_file(guest / 'c_cleanup.cpp', 'c_cleanup_' + kind,
            extra=cxx_probe_flags + flags, cxx=True)
        run(linker + ['-no_fixup_chains', '-e', '_main', '-rpath', '@loader_path/libraries',
            str(cleanup_probe), str(cleanup_fixture), str(abi), str(system),
            '-o', str(probes / ('c_cleanup_' + kind))])
    blocks_fixture = library('blocks_fixture', guest / 'blocks_fixture.c',
                             compile_flags=['-fexceptions', '-funwind-tables'])
    blocks_probe = compile_file(guest / 'blocks_ownership.cpp', extra=cxx_probe_flags, cxx=True)
    run(linker + ['-no_fixup_chains', '-e', '_main', '-rpath', '@loader_path/libraries',
        str(blocks_probe), str(blocks_fixture), str(cxx_library), str(system),
        '-o', str(probes / 'blocks_ownership')])
    cxx_fixture = libraries / 'libcxx_fixture.dylib'
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', '@rpath/libcxx_fixture.dylib',
        str(compile_file(ROOT / 'tests/loader/guest/cxx_fixture.cpp', extra=cxx_probe_flags, cxx=True)),
        str(abi), str(system), '-o', str(cxx_fixture)])
    for kind, flags in (('compact', []), ('dwarf', ['-DMINE_FORCE_DWARF'])):
        source = compile_file(ROOT / 'tests/loader/guest/cxx_exceptions.cpp', 'exceptions-' + kind,
                              extra=cxx_probe_flags + flags, cxx=True)
        run(linker + ['-no_fixup_chains', '-e', '_main', '-export_dynamic',
            '-rpath', '@loader_path/libraries', str(source), str(cxx_fixture), str(abi), str(system),
            '-o', str(probes / ('exceptions_' + kind))])
    for name in ('cxx_runtime', 'cxx_exception_lifetime', 'cxx_terminate', 'inet_ntop_cxx'):
        source = compile_file(ROOT / 'tests/loader/guest' / (name + '.cpp'), extra=cxx_probe_flags, cxx=True)
        run(linker + ['-no_fixup_chains', '-e', '_main', str(source), str(abi), str(system),
                      '-o', str(probes / name)])
    for name in ('cxx_library', 'cxx_filesystem', 'cxx_threads', 'cxx_messages', 'cxx_crash_annotations'):
        source = compile_file(ROOT / 'tests/loader/guest' / (name + '.cpp'), extra=cxx_probe_flags, cxx=True)
        run(linker + ['-no_fixup_chains', '-e', '_main', str(source), str(cxx_library), str(system),
                      '-o', str(probes / name)])
    for name, cpp in (('dispatch', False), ('dispatch_ownership', True)):
        source = compile_file(ROOT / 'tests/loader/guest' / (name + ('.cpp' if cpp else '.c')),
            extra=[*cxx_probe_flags, '-fblocks', '-I', str(dispatch_source)] if cpp else
                  ['-fblocks', '-I', str(dispatch_source)], cxx=cpp)
        run(linker + ['-no_fixup_chains', '-e', '_main', str(source), str(system),
                      *([str(cxx_library)] if cpp else []), '-o', str(probes / name)])
    objc_probe_flags = ['-I', str(objc_headers), '-fblocks', '-fobjc-exceptions',
                        '-fexceptions', '-funwind-tables', '-fno-omit-frame-pointer',
                        '-fno-optimize-sibling-calls']
    library('objc_object_plugin', guest / 'objc_object_plugin.m', [str(objc_runtime)],
            compile_flags=objc_probe_flags + ['-fno-objc-arc'])
    dispatch_pool = compile_file(guest / 'dispatch_objc_pool.m',
        extra=objc_probe_flags + ['-fno-objc-arc'])
    for name in ('objc_runtime', 'objc_arc', 'objc_threads', 'objc_blocks_mrc',
                 'objc_blocks_arc', 'objc_blocks_threads', 'objc_block_imp',
                 'dispatch_objc_arc', 'dispatch_objc_mrc', 'dispatch_objc_source'):
        source = compile_file(guest / (name + '.m'), extra=objc_probe_flags + [
            '-I', str(dispatch_source),
            '-fobjc-arc' if name in ('objc_arc', 'objc_blocks_arc', 'objc_blocks_threads',
                                    'dispatch_objc_arc', 'dispatch_objc_source') else '-fno-objc-arc',
            *(['-fobjc-weak'] if name == 'dispatch_objc_mrc' else [])])
        run(linker + ['-no_fixup_chains', '-e', '_main', '-rpath', '@loader_path/libraries',
            str(source), *([str(dispatch_pool)] if name == 'dispatch_objc_arc' else []),
            str(objc_runtime), str(system), '-o', str(probes / name)])
    source = compile_file(guest / 'dispatch_objc_exceptions.mm',
        extra=[*objc_probe_flags, *cxx_probe_flags, '-fno-objc-arc', '-I', str(dispatch_source)], cxx=True)
    run(linker + ['-no_fixup_chains', '-e', '_main', str(source), str(objc_runtime),
        str(cxx_library), str(system), '-o', str(probes / 'dispatch_objc_exceptions')])
    for kind, flags in (('compact', []), ('dwarf', ['-DMINE_FORCE_DWARF'])):
        options = [*objc_probe_flags, *cxx_probe_flags, '-fno-objc-arc', *flags]
        objc_exception_fixture = libraries / ('libobjc_exception_' + kind + '.dylib')
        source = compile_file(guest / 'objc_exception_fixture.mm', 'objc-exception-fixture-' + kind,
                              extra=options, cxx=True)
        run(linker + ['-no_fixup_chains', '-dylib', '-install_name', '@rpath/' + objc_exception_fixture.name,
                      str(source), str(objc_runtime), str(cxx_library), str(system), '-o', str(objc_exception_fixture)])
        source = compile_file(guest / 'objc_exceptions.mm', 'objc-exceptions-' + kind,
                              extra=options, cxx=True)
        run(linker + ['-no_fixup_chains', '-e', '_main', '-rpath', '@loader_path/libraries',
            str(source), str(objc_exception_fixture), str(objc_runtime), str(cxx_library), str(system),
            '-o', str(probes / ('objc_exceptions_' + kind))])
    # Modern chained fixups are separately exercised; legacy binaries retain dyld info.
    run(with_macos_deployment(linker, '13.0') + ['-fixup_chains', '-e', '_main',
        '-rpath', '@loader_path/libraries', str(obj / 'linked.o'), str(system), str(fixture), '-o', str(probes / 'chained')])
    # CoreData and original applications use this same real POSIX/WAL SQLite
    # image. Keep the official amalgamation unmodified and stage its headers
    # from the very source that produces the library.
    sqlite_headers = build / 'sqlite-source'
    sqlite_headers.mkdir(parents=True, exist_ok=True)
    for name in sqlite_recipe['public_headers']:
        shutil.copyfile(sqlite_source / name, sqlite_headers / name)
    sqlite_objects = [str(compile_file(sqlite_source / file, 'sqlite-' + Path(file).stem,
        extra=sqlite_recipe['flags'])) for file in sqlite_recipe['sources']]
    sqlite_runtime = build / sqlite_recipe['output']
    run(linker + ['-no_fixup_chains', '-no_implicit_dylibs', '-dylib',
        '-install_name', sqlite_recipe['install_name'], *sqlite_objects,
        str(system), str(math_runtime), '-o', str(sqlite_runtime)])
    lcms_include, lcms_archive, lcms_record = build_lcms(ROOT, build, lcms_source, lcms_component,
                                                       compile_file, run, args.archiver)
    frameworks = build_frameworks(ROOT, build, compile_file, run, linker, system, objc_runtime, objc_headers, mbedtls_source,
        soundanalysis={'python': args.soundanalysis_python, 'ffmpeg_prefix': args.soundanalysis_ffmpeg_prefix,
                       'cxx': args.soundanalysis_cxx, 'inputs': args.soundanalysis_inputs},
        zlib_source=compression_sources['zlib'][0], lcms=(lcms_include, lcms_archive), libxml2_source=libxml2_source,
        stage_swift_frameworks=args.stage_swift_frameworks, stage_coreml=args.stage_swift_coreml,
        swift_network=args.swift_network)
    vision_recipe = vision_recipe_for(ROOT)
    vision_detector = stage_detector(ROOT, build, build/'runtime/System/Library/Frameworks/Vision.framework/Versions/A',
                                     vision_recipe, ROOT/'.cache/downloads'/vision_recipe['archive'])
    security_tool = build / 'runtime/usr/bin/security'
    security_tool.parent.mkdir(parents=True, exist_ok=True)
    foundation_link_root = build / ('guest-bootstrap' if args.stage_swift_frameworks else 'runtime')
    foundation_image = foundation_link_root / 'System/Library/Frameworks/Foundation.framework/Versions/C/Foundation'
    framework_root = build / 'runtime/System/Library/Frameworks'
    security_object = compile_file(ROOT / 'src/runtime/tools/security.m', 'tool-security',
                                   extra=['-I', str(objc_headers), '-fno-objc-arc'])
    run(linker + ['-syslibroot', str(foundation_link_root),
        '-F', str(foundation_link_root / 'System/Library/Frameworks'), '-F', str(framework_root),
        '-no_fixup_chains', '-e', '_main', str(security_object), str(foundation_image),
        str(framework_root / 'CoreFoundation.framework/Versions/A/CoreFoundation'),
        str(framework_root / 'Security.framework/Versions/A/Security'), str(objc_runtime), str(system),
        '-o', str(security_tool)])
    disk_tool = security_tool.with_name('hdiutil')
    disk_object = compile_file(ROOT / 'src/runtime/tools/hdiutil.m', 'tool-hdiutil',
                               extra=['-I', str(objc_headers), '-fno-objc-arc'])
    run(linker + ['-syslibroot', str(foundation_link_root),
        '-F', str(foundation_link_root / 'System/Library/Frameworks'), '-F', str(framework_root),
        '-no_fixup_chains', '-e', '_main', str(disk_object), str(foundation_image),
        str(framework_root / 'DiskArbitration.framework/Versions/A/DiskArbitration'),
        str(framework_root / 'CoreFoundation.framework/Versions/A/CoreFoundation'), str(objc_runtime), str(system),
        '-o', str(disk_tool)])
    registry_tool = build / 'runtime/usr/sbin/ioreg'
    registry_tool.parent.mkdir(parents=True, exist_ok=True)
    registry_object = compile_file(ROOT / 'src/runtime/tools/ioreg.m', 'tool-ioreg',
                                   extra=['-I', str(objc_headers), '-fblocks', '-fno-objc-arc'])
    run(linker + ['-syslibroot', str(build / 'runtime'),
        '-F', str(foundation_link_root / 'System/Library/Frameworks'), '-F', str(framework_root),
        '-no_fixup_chains', '-e', '_main', str(registry_object), str(foundation_image),
        str(framework_root / 'IOKit.framework/Versions/A/IOKit'),
        str(framework_root / 'CoreFoundation.framework/Versions/A/CoreFoundation'), str(objc_runtime), str(system),
        '-o', str(registry_tool)])
    version_tool = security_tool.with_name('sw_vers')
    version_object = compile_file(ROOT / 'src/runtime/tools/sw_vers.c', 'tool-sw_vers')
    run(linker + ['-no_fixup_chains', '-e', '_main', str(version_object), str(system),
                  '-o', str(version_tool)])
    # Real +1 CoreFoundation answers; unknown/device-ID/permission keys are absent.
    mobilegestalt_runtime = runtime / 'libMobileGestalt.dylib'
    run(linker + ['-syslibroot', str(build / 'runtime'), '-no_fixup_chains',
        '-no_implicit_dylibs', '-dylib', '-install_name', '/usr/lib/libMobileGestalt.dylib',
        '-compatibility_version', '1.0', '-current_version', '1.0',
        str(compile_file(ROOT / 'src/runtime/mobilegestalt/Answers.c', 'mobilegestalt-answers')),
        str(build / 'runtime/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation'),
        str(system), '-o', str(mobilegestalt_runtime)])
    sound_resources = build/'runtime/System/Library/Frameworks/SoundAnalysis.framework/Versions/A/Resources'
    outputs = [system, system_alias, security_tool, disk_tool, bsm_runtime, sandbox_runtime, pmenergy_runtime, pmsample_runtime, mobilegestalt_runtime, xar_runtime, resolver_runtime, resolver_alias, *compression_images.values(), compression_runtime, expat_runtime, libxml2_runtime, math_runtime, icu_runtime, iconv_runtime, sqlite_runtime, unwind, blocks_runtime, dispatch_runtime, trampolines, objc_runtime, abi, cxx_library, tbd, crash_client, *frameworks, *sorted(cxx_config.iterdir()), *sorted(objc_headers.rglob('*.h')), *sorted(libraries.glob('*.dylib')),
               *sorted(p for p in probes.iterdir() if p.is_file())]
    outputs.extend([registry_tool, version_tool])
    curl_runtime, curl_record = build_curl(ROOT, build, curl_source, mbedtls_source,
        components, compile_file, run, linker, system)
    cups_sources, cups_flags = cups_inputs(ROOT, build, mbedtls_source, compression_sources['zlib'][0])
    cups_objects = [str(compile_file(source, 'cups-' + source.stem, list(map(str, cups_flags)))) for source in cups_sources]
    tls_objects = [str(obj / ('guest-tls-' + source.stem + '.o')) for source in sorted((mbedtls_source / 'library').glob('*.c'))]
    cups_runtime = runtime / 'libcups.2.dylib'
    run(linker + ['-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', str(build/'runtime'), '-dylib', '-install_name', '/usr/lib/libcups.2.dylib', '-compatibility_version', '2.0',
                  '-current_version', '2.4.20', *cups_objects, *tls_objects, str(obj/'guest-curl-inet-bridge.o'),
                  str(obj/'guest-curl-curlx-inet_pton.c.o'),str(obj/'guest-curl-curlx-strparse.c.o'),str(obj/'guest-curl-strequal.c.o'),str(obj/'guest-curl-strcase.c.o'),
                  str(iconv_runtime), str(compression_images['zlib']), str(math_runtime), str(system), '-o', str(cups_runtime)])
    outputs.append(cups_runtime)
    outputs.extend([libxml2_config/'libxml/xmlversion.h', curl_runtime, curl_runtime.with_name('libcurl.dylib')])
    outputs += sorted(p for p in sound_resources.rglob('*') if p.is_file())
    if vision_detector:
        outputs += sorted(p for p in (build/vision_detector['resource_path']).iterdir() if p.is_file())
    upstream = [{**components[name], 'source_root': str(source),
                 'source_files': [{'path': f, 'sha256': hashlib.sha256((source / f).read_bytes()).hexdigest()}
                                  for f in recipe['required_source_files']]}
                for name, (source, recipe) in compression_sources.items()]
    upstream.append({**expat_component, 'source_root': str(expat_source),
        'source_files': [{'path': name, 'sha256': checksum}
                         for name, checksum in expat_recipe['source_sha256'].items()]})
    upstream.append({**libxml2_component, 'source_root': str(libxml2_source),
        'source_files': [{'path': name, 'sha256': checksum}
                         for name, checksum in libxml2_recipe['source_sha256'].items()]})
    upstream.append({**bitmap_codec, 'source_root': str(bitmap_header.parent),
                     'source_files': [{'path': bitmap_header.name, 'sha256': bitmap_codec['sha256']}]})
    upstream.append({**bitmap_writer, 'source_root': str(writer_header.parent),
                     'source_files': [{'path': writer_header.name, 'sha256': bitmap_writer['sha256']}]})
    security_recipe = json.loads((ROOT/'third_party/recipes/mbedtls-security.json').read_text())
    upstream.append({**mbedtls_component, 'source_root': str(mbedtls_source),
        'guest_use': 'Security X.509 parser, Apache-2.0',
        'source_files': [{'path': name, 'sha256': value}
                         for name,value in security_recipe['source_sha256'].items()]})
    upstream.append({**sqlite_component, 'source_root': str(sqlite_source),
        'source_files': [{'path': name, 'sha256': sqlite_recipe['source_sha256'][name]}
                         for name in sqlite_recipe['required_source_files']]})
    upstream.append(lcms_record)
    for component, source, directories in ((unwind_component, unwind_source, ('src', 'include')),
            (math_component, math_source, tuple(math_recipe['extract_directories'])),
            (icu_component, icu_source, ('icuSources',)),
            (abi_component, abi_source, ('src', 'include', 'lib')),
            (cxx_component, cxx_source, ('include', 'src/include', 'vendor/llvm')),
            (cxx_runtime_component, cxx_source, ('src', 'lib')),
            (common_component, common_source, ('src/__support', 'include')),
            (integer_component, integer_source, ('lib/builtins',)),
            (personality_component, integer_source, ('lib/builtins',)),
            (errors_component, errors_source, ('gen', 'stdlib/FreeBSD')),
            (blocks_component, blocks_source, ('src/BlocksRuntime',)),
            (dispatch_component, dispatch_source, ('src', 'dispatch', 'os', 'private', 'config', 'cmake', 'xcodeconfig')),
            (objc_component, objc_source, ('runtime', 'objc.xcodeproj')),
            (dyld_objc_component, dyld_objc_source, ('include',)),
            (tramp_component, tramp_source, ('runtime',))):
        upstream.append({**component, 'source_root': str(source),
                    'source_files': [{'path': str(file.relative_to(source)),
                        'sha256': hashlib.sha256(file.read_bytes()).hexdigest()}
                        for directory in directories
                        for file in sorted((source / directory).rglob('*')) if file.is_file()]})
        if component['name'] == 'apple-objc4':
            upstream[-1]['source_files'] += [
                {'path': name, 'sha256': hashlib.sha256((source / name).read_bytes()).hexdigest()}
                for name in ('APPLE_LICENSE', 'markgc.cpp', 'unexported_symbols')]
    finish_compiles()
    compiler_pool.shutdown()
    manifest = {'schema': 1, 'runtime_origin': 'Mine MIT sources, locked LLVM/Swift Blocks/libdispatch runtimes, Apple objc4/trampolines, ICU and Libc error table, OpenLibm binary64 and binary32 math, and unmodified SQLite', 'vendor_sysroot': None,
                'icu_data_build': icu_data_record,
                'curl_guest': curl_record,
                'soundanalysis': json.loads((sound_resources/'build-record.json').read_text()),
                'vision_detector': vision_detector,
                'objc_initializer_postprocessing': objc_postprocess,
                'dispatch_c_fixture': {'source_component': dispatch_component['name'],
                    'source_root': str(dispatch_c_source), 'installed': False,
                    'output': str(dispatch_c_fixture.relative_to(build)),
                    'configuration_sha256': hashlib.sha256((dispatch_c_source / 'config/config_ac.h').read_bytes()).hexdigest()},
                'upstream_runtime': upstream,
                'compiler_resource_directory': str(resource_dir),
                'compiler_builtin_headers': [{'path': str(file.relative_to(resource_dir)),
                    'sha256': hashlib.sha256(file.read_bytes()).hexdigest()}
                    for file in sorted((resource_dir / 'include').rglob('*')) if file.is_file()],
                'clang_version': subprocess.check_output([args.clang, '--version'], text=True).splitlines()[0],
                'archiver_version': subprocess.check_output([args.archiver, '--version'], text=True).strip(),
                'linker_version': subprocess.check_output(linker[:3] + ['--version'] if Path(args.linker).name == 'rust-lld' else [args.linker, '--version'], text=True).strip(),
                'commands': recipes, 'outputs': [{'path': str(p.relative_to(build)), 'sha256': hashlib.sha256(p.read_bytes()).hexdigest()} for p in outputs]}
    toolchain_record = Path(args.clang).parent / 'mine-toolchain.json'
    manifest['toolchain_source_record'] = json.loads(toolchain_record.read_text()) if toolchain_record.is_file() else None
    manifest['tool_binaries'] = [{'name': name, 'sha256': hashlib.sha256(Path(path).read_bytes()).hexdigest()}
                               for name, path in (('clang', args.clang), ('ld64.lld', args.linker), ('llvm-ar', args.archiver))]
    (build / 'build-manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    # Backdate the stamp to this build's start so a source edited during the
    # build stays newer than it. CMake touches guest.stamp after we return;
    # writing the start time here makes that touch unnecessary and correct.
    stamp = build / 'guest.stamp'
    stamp.touch()
    os.utime(stamp, ns=(build_started_ns, build_started_ns))
    print(f'Reused {reused_objects} guest objects with unchanged inputs.', flush=True)

if __name__ == '__main__':
    main()
