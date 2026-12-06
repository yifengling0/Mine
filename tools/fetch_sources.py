#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify locked downloads, then optionally build official LLVM from source."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / '.cache'

def sha256(path):
    h = hashlib.sha256()
    with path.open('rb') as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()

def download(item):
    if not re.fullmatch(r'[a-f0-9]{64}', item['sha256']):
        raise ValueError('source must have a complete SHA-256')
    if 'vendored_input' in item:
        path = ROOT / item['vendored_input']
        if sha256(path) != item['sha256']:
            raise ValueError(f'vendored source checksum mismatch: {path}')
        return path
    path = CACHE / 'downloads' / item['archive']
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        if sha256(path) != item['sha256']:
            raise ValueError(f'cached archive checksum mismatch: {path}')
        return path
    request = urllib.request.Request(item['url'], headers={'User-Agent': 'Mine-macos-source-fetch/0.1'})
    temporary = None
    try:
        with urllib.request.urlopen(request, timeout=60) as source, tempfile.NamedTemporaryFile(
                dir=path.parent, prefix=path.name + '.', suffix='.partial', delete=False) as dest:
            temporary = Path(dest.name)
            while chunk := source.read(1024 * 1024):
                dest.write(chunk)
        if sha256(temporary) != item['sha256']:
            raise ValueError(f'download checksum mismatch: {item["name"]}')
        temporary.replace(path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)
    return path

def apply_patches(source, patches):
    for item in patches:
        patch = ROOT / item['path']
        if sha256(patch) != item['sha256']:
            raise ValueError(f'patch checksum mismatch: {patch}')
        if all(sha256(source / file['path']) == file['patched_sha256'] for file in item['files']):
            continue
        if not all(sha256(source / file['path']) == file['original_sha256'] for file in item['files']):
            raise ValueError(f'patch source does not match locked inputs: {patch}')
        subprocess.run(['patch', '--batch', '--fuzz=0', '-p1', '-i', str(patch)], cwd=source, check=True)
        if not all(sha256(source / file['path']) == file['patched_sha256'] for file in item['files']):
            raise ValueError(f'patched source checksum mismatch: {patch}')

def llvm(jobs):
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == 'llvm-toolchain')
    recipe = json.loads((ROOT / item['recipe']).read_text())
    archive = download(item)
    parent = CACHE / 'sources'
    source = parent / item['source_directory']
    # A directory may already exist from an earlier partial extraction. Check
    # actual build inputs before trusting the source tree.
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        parent.mkdir(parents=True, exist_ok=True)
        with tarfile.open(archive) as tar:
            selected = []
            for member in tar.getmembers():
                parts = Path(member.name).parts
                if len(parts) > 1 and parts[0] == item['source_directory'] and (parts[1] in recipe['extract_directories'] or parts[1] == 'LICENSE.TXT'):
                    selected.append(member)
            tar.extractall(parent, members=selected, filter='data')
        if not all((source / file).is_file() for file in recipe['required_source_files']):
            raise ValueError('locked LLVM archive is missing required build inputs')
    apply_patches(source, item['patches'])
    out = CACHE / 'llvm-build'
    subprocess.run(['cmake', '-S', str(source / recipe['source_subdirectory']), '-B', str(out), '-G', 'Ninja',
                    *[f'-D{k}={v}' for k, v in recipe['cmake'].items()]], check=True)
    subprocess.run(['cmake', '--build', str(out), '--target', *recipe['targets'], '-j', str(jobs)], check=True)
    (out / 'bin/mine-toolchain.json').write_text(json.dumps({
        'component': item, 'recipe_sha256': sha256(ROOT / item['recipe']),
        'outputs': [{'path': name, 'sha256': sha256(out / name)} for name in item['outputs']],
    }, indent=2) + '\n')
    return out

def vlc():
    item = json.loads((ROOT / 'tests/integration/apps.lock.json').read_text())['applications'][0]
    archive = download(item)
    dest = CACHE / 'vlc'
    bundle = dest / item['extracted_bundle']
    if not bundle.exists():
        subprocess.run(['7z', 'x', '-y', f'-o{dest}', str(archive)], check=True)
    return bundle

def apple_libc():
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == 'apple-libc-error-messages')
    recipe = json.loads((ROOT / item['recipe']).read_text())
    archive = download(item)
    source = CACHE / 'sources' / item['source_directory']
    with tarfile.open(archive) as tar:
        entries = [member for member in tar.getmembers()
                   if member.name.startswith(item['source_directory'] + '/')
                   and member.name.partition('/')[2] in recipe['required_source_files']]
        tar.extractall(source.parent, members=entries, filter='data')
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('incomplete official Apple Libc error-table archive')
    apply_patches(source, item['patches'])
    return source

def blocks():
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == 'swift-blocks-runtime')
    recipe = json.loads((ROOT / item['recipe']).read_text())
    archive = download(item)
    source = CACHE / 'sources' / item['source_directory']
    with tarfile.open(archive) as tar:
        entries = [member for member in tar.getmembers()
                   if member.name.startswith(item['source_directory'] + '/')
                   and member.name.partition('/')[2] in recipe['required_source_files']]
        tar.extractall(source.parent, members=entries, filter='data')
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('incomplete official Swift Blocks runtime archive')
    return source

def objc_trampolines():
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == 'apple-objc-trampolines')
    recipe = json.loads((ROOT / item['recipe']).read_text())
    archive = download(item)
    source = CACHE / 'sources' / item['source_directory']
    with tarfile.open(archive) as tar:
        entries = [member for member in tar.getmembers()
                   if member.name.startswith(item['source_directory'] + '/')
                   and member.name.partition('/')[2] in recipe['required_source_files']]
        tar.extractall(source.parent, members=entries, filter='data')
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('incomplete official objc4 trampoline archive')
    return source

def dispatch():
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == 'swift-libdispatch')
    recipe = json.loads((ROOT / item['recipe']).read_text())
    archive = download(item)
    source = CACHE / 'sources' / item['source_directory']
    with tarfile.open(archive) as tar:
        entries = [member for member in tar.getmembers()
                   if len(Path(member.name).parts) > 1
                   and Path(member.name).parts[0] == item['source_directory']
                   and (Path(member.name).parts[1] in recipe['extract_directories']
                        or Path(member.name).parts[1] == 'LICENSE')]
        tar.extractall(source.parent, members=entries, filter='data')
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('incomplete official Swift libdispatch archive')
    return source

def objc4():
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    paths = []
    for name in ('apple-dyld-objc-header', 'apple-objc4'):
        item = next(c for c in lock['components'] if c['name'] == name)
        recipe = json.loads((ROOT / item['recipe']).read_text())
        source = CACHE / 'sources' / item['source_directory']
        with tarfile.open(download(item)) as tar:
            entries = [member for member in tar.getmembers()
                       if len(Path(member.name).parts) > 1
                       and Path(member.name).parts[0] == item['source_directory']
                       and (member.name.partition('/')[2] in recipe['required_source_files']
                            or Path(member.name).parts[1] in recipe.get('extract_directories', []))]
            tar.extractall(source.parent, members=entries, filter='data')
        if not all((source / file).is_file() for file in recipe['required_source_files']):
            raise RuntimeError('incomplete official source archive: ' + name)
        paths.append(str(source))
    return '\n'.join(paths)

def portable_runtime(name):
    lock = json.loads((ROOT / 'third_party/sources.lock.json').read_text())
    item = next(c for c in lock['components'] if c['name'] == name)
    recipe = json.loads((ROOT / item['recipe']).read_text())
    archive = download(item)
    source = CACHE / 'sources' / item['source_directory']
    if item.get('archive_format') == 'zip':
        # The SQLite amalgamation has three exact build inputs. Do not unpack
        # its CLI or unrelated archive entries into the source cache.
        source.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(archive) as zipped:
            for name in recipe['required_source_files']:
                data = zipped.read(item['source_directory'] + '/' + name)
                expected = recipe['source_sha256'][name]
                if hashlib.sha256(data).hexdigest() != expected:
                    raise ValueError('locked ZIP source checksum mismatch: ' + name)
                (source / name).write_bytes(data)
    else:
        with tarfile.open(archive) as tar:
            selected = [member for member in tar.getmembers()
                        if len(Path(member.name).parts) > 1
                        and Path(member.name).parts[0] == item['source_directory']
                        and (recipe.get('full_archive') or Path(member.name).parts[1] in recipe['extract_directories']
                             or member.name.partition('/')[2] in recipe['required_source_files'])]
            tar.extractall(source.parent, members=selected, filter='data')
    if not all((source / file).is_file() for file in recipe['required_source_files']):
        raise RuntimeError('incomplete official source archive: ' + name)
    return source


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('component', choices=['llvm', 'apple-libc', 'blocks', 'dispatch', 'objc-trampolines', 'objc4', 'openlibm', 'bzip2', 'zlib', 'lzfse', 'apfs-fuse', 'cups', 'quirc', 'expat', 'libxml2', 'apple-ncurses', 'apple-libedit', 'sqlite', 'lcms2', 'xar', 'icu', 'text', 'network', 'graphics', 'ffmpeg-video', 'nv-codec-headers', 'soundanalysis', 'vision-detector', 'vlc', 'verify'])
    parser.add_argument('--jobs', type=int, default=4)
    args = parser.parse_args()
    if args.component == 'llvm':
        print(llvm(args.jobs))
    elif args.component == 'soundanalysis':
        from prepare_sound_classifier import fetch_inputs
        print(fetch_inputs(ROOT, download))
    elif args.component == 'vision-detector':
        from prepare_vision_detector import recipe_for
        print(download(recipe_for(ROOT)))
    elif args.component == 'vlc':
        print(vlc())
    elif args.component == 'apple-libc':
        print(apple_libc())
    elif args.component == 'blocks':
        print(blocks())
    elif args.component == 'dispatch':
        print(dispatch())
    elif args.component == 'objc-trampolines':
        print(objc_trampolines())
    elif args.component == 'objc4':
        print(objc4())
    elif args.component == 'ffmpeg-video':
        print(portable_runtime('nv-codec-headers'))
        print(portable_runtime('ffmpeg-video'))
    elif args.component in ('openlibm', 'bzip2', 'zlib', 'lzfse', 'apfs-fuse', 'cups', 'quirc', 'expat', 'libxml2', 'apple-ncurses', 'apple-libedit', 'sqlite', 'lcms2', 'xar', 'nv-codec-headers'):
        print(portable_runtime(args.component))
    elif args.component == 'icu':
        print(portable_runtime('apple-icu'))
    elif args.component == 'text':
        for name in ('freetype', 'harfbuzz'):
            print(portable_runtime(name))
    elif args.component == 'graphics':
        print(portable_runtime('poppler'))
        print(portable_runtime('lcms2'))
        print(download(next(c for c in json.loads((ROOT/'third_party/sources.lock.json').read_text())['components'] if c['name']=='stb-image')))
    elif args.component == 'network':
        for name in ('curl', 'mbedtls'):
            print(portable_runtime(name))
    else:
        for item in json.loads((ROOT / 'third_party/sources.lock.json').read_text())['components']:
            print(download(item))

if __name__ == '__main__':
    main()
