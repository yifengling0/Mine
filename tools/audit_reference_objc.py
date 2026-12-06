#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Inventory classes, categories, and protocol methods in a local Apple dyld cache."""
import argparse
from collections import defaultdict
import gzip
import json
from pathlib import Path
import plistlib
import re
import subprocess
from tempfile import TemporaryFile


DECLARATION = re.compile(r"^@(interface|protocol)\s+([^\s(:<]+)(?:\s*(\([^)]*\)))?(?:\s*:\s*([^\s<{]+))?")
METHOD = re.compile(r"^([+-])\[([^\s(]+)(?:\([^)]*\))?\s+([^\s\]]+)\];$")


def read_metadata(lines, classes, protocols):
    active = None
    for text in lines:
        line = text.strip()
        if match := DECLARATION.match(line):
            kind, owner, category, parent = match.groups()
            group = classes if kind == "interface" else protocols
            active = owner, group
            record = group[owner]
            if parent and not category:
                record["super"] = parent
        elif line == "@end":
            active = None
        elif active and (match := METHOD.match(line)):
            kind, owner, selector = match.groups()
            name, group = active
            if name == owner:
                group[owner]["methods"].add(kind + selector)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", required=True, type=Path)
    parser.add_argument("--ipsw", default="ipsw")
    parser.add_argument("--system-version", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--image", action="append", default=[],
                        help="select one install name, repeat to select more, or omit to scan every image")
    args = parser.parse_args()
    cache = args.cache.resolve(strict=True)
    version = plistlib.loads(args.system_version.read_bytes())
    classes, protocols = (defaultdict(lambda: {"methods": set()}) for _ in range(2))
    for image in args.image or [None]:
        argv = [args.ipsw, "dyld", "macho", str(cache), image or "--all", "--objc", "--no-color"]
        with TemporaryFile() as log:
            with subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=log,
                                  text=True, encoding="utf-8", errors="replace") as child:
                read_metadata(child.stdout, classes, protocols)
                if child.wait():
                    log.seek(max(0, log.tell() - 2500))
                    raise RuntimeError(log.read().decode("utf-8", errors="replace"))
    if not classes or not any(record["methods"] for record in classes.values()):
        raise ValueError("the cache scan did not yield class methods")

    def export(group):
        return {name: {**record, "methods": sorted(record["methods"])}
                for name, record in sorted(group.items())}

    counts = {"classes": len(classes), "class_methods": sum(len(c["methods"]) for c in classes.values()),
              "protocols": len(protocols), "protocol_methods": sum(len(p["methods"]) for p in protocols.values())}
    report = {"product_version": version["ProductVersion"], "build": version["ProductBuildVersion"],
              "cache": cache.name, "images": args.image or "all",
              "counts": counts, "classes": export(classes), "protocols": export(protocols),
              "scope": "Objective-C metadata names from dyld cache images. Review signatures and behavior separately."}
    with gzip.open(args.output, "wt", encoding="utf-8") as output:
        json.dump(report, output, ensure_ascii=False, separators=(",", ":"))
    print(json.dumps(counts))


if __name__ == "__main__":
    main()
