#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Read AppKit nib connection and resource metadata without instantiating objects."""

import plistlib
import struct


class Cursor:
    def __init__(self, data, offset, end):
        self.data, self.offset, self.end = data, offset, end

    def take(self, count):
        start = self.offset
        self.offset += count
        if self.offset > self.end:
            raise ValueError("Truncated nib table")
        return self.data[start:self.offset]

    def varint(self):
        value = 0
        for shift in range(0, 35, 7):
            byte = self.take(1)[0]
            value |= (byte & 0x7F) << shift
            if byte & 0x80:
                if value < 1 << 32:
                    return value
                break
        raise ValueError("Invalid nib integer")


def compact_objects(data):
    # Keep the table format in sync with Foundation/MineNibArchive.hpp. Here the
    # records remain raw so even unimplemented classes and malformed nibs can be audited.
    if len(data) < 50 or struct.unpack_from("<I", data, 10)[0] != 1:
        raise ValueError("Unsupported NIBArchive header")
    records = [struct.unpack_from("<II", data, offset) for offset in range(18, 50, 8)]
    tables = []
    for count, offset in records:
        end = min((start for _, start in records if start > offset), default=len(data))
        if offset < 50 or end > len(data) or count > end - offset:
            raise ValueError("Invalid nib table bounds")
        tables.append((count, Cursor(data, offset, end)))
    (object_count, objects), (key_count, keys), (field_count, fields), (class_count, classes) = tables
    names = [keys.take(keys.varint()).decode() for _ in range(key_count)]
    types = []
    for _ in range(class_count):
        length, extra = classes.varint(), classes.varint()
        classes.take(4 * extra)
        types.append(classes.take(length).rstrip(b"\0").decode())
    values = []
    fixed_sizes = {0: 1, 1: 2, 2: 4, 3: 8, 4: 0, 5: 0, 6: 4, 7: 8, 9: 0, 10: 4}
    for _ in range(field_count):
        name, kind = names[fields.varint()], fields.take(1)[0]
        size = fields.varint() if kind == 8 else fixed_sizes.get(kind)
        if size is None:
            raise ValueError("Unknown nib field type")
        raw = fields.take(size)
        value = raw if kind == 8 else None
        if kind == 10:
            target = int.from_bytes(raw, "little")
            if target >= object_count:
                raise ValueError("Invalid nib object reference")
            value = plistlib.UID(target)
        values.append((name, value))
    result = []
    for _ in range(object_count):
        kind, start, count = objects.varint(), objects.varint(), objects.varint()
        if start + count > len(values):
            raise ValueError("Invalid nib field range")
        result.append((types[kind], dict(values[start:start + count])))
    return result


def keyed_objects(data):
    objects = plistlib.loads(data)["$objects"]
    result = []
    for item in objects:
        if isinstance(item, dict) and isinstance(item.get("$class"), plistlib.UID):
            result.append((objects[item["$class"].data]["$classname"], item))
        else:
            result.append((None, item))
    return result


def read_nib(path):
    data = path.read_bytes()
    objects = compact_objects(data) if data.startswith(b"NIBArchive") else keyed_objects(data)

    def string(value):
        if isinstance(value, plistlib.UID):
            kind, value = objects[value.data]
            if kind in ("NSString", "NSMutableString") and isinstance(value, dict):
                value = value.get("NS.bytes", value.get("NS.string"))
        if isinstance(value, bytes):
            return value.decode("utf-8", errors="replace")
        return value if isinstance(value, str) else None

    def object_type(reference):
        if not isinstance(reference, plistlib.UID):
            return None
        kind, node = objects[reference.data]
        if kind in ("NSClassSwapper", "NSCustomObject", "NSCustomView", "NSWindowTemplate"):
            return {"class": string(node.get("NSClassName")) or kind,
                    "original_class": string(node.get("NSOriginalClassName")), "archive_class": kind}
        return {"class": kind} if kind else None

    connections, images = [], set()
    for kind, item in objects:
        if kind in ("NSNibBindingConnector", "NSNibControlConnector", "NSNibOutletConnector"):
            entry = {"kind": kind, "label": string(item.get("NSLabel")),
                     "source": object_type(item.get("NSSource")),
                     "destination": object_type(item.get("NSDestination"))}
            if kind == "NSNibBindingConnector":
                entry.update(binding=string(item.get("NSBinding")), key_path=string(item.get("NSKeyPath")))
            connections.append(entry)
        if kind == "NSCustomResource" and string(item.get("NSClassName")) == "NSImage":
            name = string(item.get("NSResourceName"))
            if name:
                images.add(name)
    return {"connections": connections, "images": sorted(images)}


def nib_resources(roots):
    archives = set()
    for root in roots:
        paths = root.rglob("*.nib") if root.is_dir() else [root]
        archives.update(path for path in paths if path.suffix == ".nib" and path.name != "designable.nib"
                        and path.is_file() and not path.is_symlink())
    results = {}
    for archive in sorted(archives):
        try:
            results[str(archive)] = read_nib(archive)
        except (OSError, ValueError, IndexError, KeyError, TypeError, AttributeError, struct.error,
                plistlib.InvalidFileException) as error:
            results[str(archive)] = {"error": f"{type(error).__name__}: {error}"}
    return results
