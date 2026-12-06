#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Read Mach-O install names and export tries in a modern macOS dyld cache."""

from bisect import bisect_right
from contextlib import ExitStack
from mmap import mmap, ACCESS_READ
import re
import struct


def cstring(data, offset, limit):
    if not 0 <= offset < limit:
        raise ValueError("string offset outside data")
    end = data.find(b"\0", offset, limit)
    if end < 0:
        raise ValueError("unterminated string")
    return data[offset:end].decode("utf-8")


def uleb(data, offset):
    value = 0
    for shift in range(0, 64, 7):
        if offset >= len(data):
            break
        byte = data[offset]
        offset += 1
        value |= (byte & 127) << shift
        if byte < 128 and value < 1 << 64:
            return value, offset
    raise ValueError("invalid ULEB128 in export trie")


def export_names(data):
    names = set()
    pending = [(0, "", ())]
    visited = 0
    while pending:
        start, prefix, parents = pending.pop()
        visited += 1
        if start in parents or len(parents) > 256 or visited > 250_000:
            raise ValueError("export trie exceeds traversal limits")
        terminal_size, pos = uleb(data, start)
        if terminal_size:
            names.add(prefix)
        pos += terminal_size
        if pos >= len(data):
            raise ValueError("export trie terminal outside data")
        count = data[pos]
        pos += 1
        for _ in range(count):
            suffix = cstring(data, pos, len(data))
            child, pos = uleb(data, pos + len(suffix.encode("utf-8")) + 1)
            pending.append((child, prefix + suffix, (*parents, start)))
    return names


def macho_exports(read_vm, address):
    header = read_vm(address, 32)
    magic, _, _, filetype, count, command_size, *_ = struct.unpack("<8I", header)
    if magic != 0xFEEDFACF or filetype not in (6, 7):
        raise ValueError("cache entry is neither a 64-bit dylib nor the dynamic linker")
    commands = read_vm(address + 32, command_size)
    offset = 0
    install_name, reexports, linkedit, exports = None, [], None, (0, 0)
    for _ in range(count):
        command, size = struct.unpack_from("<II", commands, offset)
        if size < 8 or offset + size > len(commands):
            raise ValueError("invalid load command size")
        if command in (0xD, 0xF, 0x8000001F):
            if size < (12 if command == 0xF else 24):
                raise ValueError("invalid dylib load command size")
            name_offset, = struct.unpack_from("<I", commands, offset + 8)
            name = cstring(commands, offset + name_offset, offset + size)
            if command in (0xD, 0xF):
                install_name = name
            else:
                reexports.append(name)
        elif command == 0x19 and size >= 72 and commands[offset + 8:offset + 24] == b"__LINKEDIT\0\0\0\0\0\0":
            linkedit = struct.unpack_from("<4Q", commands, offset + 24)
        elif command == 0x80000033 and size >= 16:
            exports = struct.unpack_from("<II", commands, offset + 8)
        elif command in (0x22, 0x80000022) and size >= 48 and not exports[1]:
            exports = struct.unpack_from("<II", commands, offset + 40)
        offset += size
    if not install_name:
        raise ValueError("dylib has no install name")
    export_offset, export_size = exports
    symbols = set()
    if export_size:
        if not linkedit:
            raise ValueError("export trie without __LINKEDIT")
        vm, _, file_offset, file_size = linkedit
        if not file_offset <= export_offset <= export_offset + export_size <= file_offset + file_size:
            raise ValueError("export trie outside __LINKEDIT")
        symbols = export_names(read_vm(vm + export_offset - file_offset, export_size))
    return install_name, symbols, sorted(set(reexports))


def read_cache(path, arch):
    mappings = []
    libraries, failures = {}, {}
    with ExitStack() as resources:
        def open_cache(file):
            stream = resources.enter_context(file.open("rb"))
            data = resources.enter_context(mmap(stream.fileno(), 0, access=ACCESS_READ))
            magic = data[:16].rstrip(b"\0").split()
            expected = {b"arm64", b"arm64e"} if arch == "arm64" else {b"x86_64", b"x86_64h"}
            if len(magic) != 2 or magic[0] != b"dyld_v1" or magic[1] not in expected:
                raise ValueError(f"{file}: incompatible cache architecture")
            mapping_offset, count = struct.unpack_from("<II", data, 16)
            if mapping_offset < 456 or count > 256 or mapping_offset + count * 32 > len(data):
                raise ValueError(f"{file}: unsupported cache mapping table")
            for index in range(count):
                address, size, offset = struct.unpack_from("<3Q", data, mapping_offset + index * 32)
                if offset + size > len(data):
                    raise ValueError(f"{file}: truncated cache mapping")
                mappings.append((address, address + size, offset, data))
            return data

        main = open_cache(path)
        subcache_offset, count = struct.unpack_from("<II", main, 392)
        if count > 128 or subcache_offset + count * 56 > len(main):
            raise ValueError("invalid subcache table")
        for index in range(count):
            start = subcache_offset + index * 56
            suffix = cstring(main, start + 24, start + 56)
            if not re.fullmatch(r"\.[a-zA-Z0-9._-]+", suffix):
                raise ValueError("invalid subcache suffix")
            data = open_cache(path.with_name(path.name + suffix))
            if data[88:104] != main[start:start + 16]:
                raise ValueError(f"{suffix}: subcache UUID differs from the main cache")
        mappings.sort(key=lambda row: row[0])
        starts = [mapping[0] for mapping in mappings]

        def read_vm(address, size):
            index = bisect_right(starts, address) - 1
            if index < 0:
                raise ValueError("address outside dyld cache mappings")
            start, end, offset, data = mappings[index]
            if address + size > end:
                raise ValueError("range outside dyld cache mapping")
            offset += address - start
            return data[offset:offset + size]

        images, count = struct.unpack_from("<II", main, 448)
        if not count or count > 20_000 or images + count * 32 > len(main):
            raise ValueError("invalid cache image table")
        for index in range(count):
            address, _, _, name_offset = struct.unpack_from("<3QI", main, images + index * 32)
            cache_name = cstring(main, name_offset, min(len(main), name_offset + 4096))
            try:
                name, symbols, reexports = macho_exports(read_vm, address)
                existing = libraries.get(name)
                if existing and existing[:2] != (symbols, reexports):
                    raise ValueError(f"conflicting cached install name {name}")
                libraries[name] = (symbols, reexports, cache_name)
            except (ValueError, struct.error) as error:
                failures[cache_name] = str(error)
        version, = struct.unpack_from("<I", main, 364)
        uuid = main[88:104].hex()
    return libraries, failures, count, {"uuid": uuid, "version": f"{version >> 16}.{version >> 8 & 255}.{version & 255}"}
