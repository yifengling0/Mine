#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build the licensed HSL file IPC backend as a separate Darwin dylib."""
import hashlib
import json
from pathlib import Path
import subprocess


def prepare_sysvipc(root, objects):
    recipe = json.loads((root / "third_party/recipes/hsl-sysvipc.json").read_text())
    source, license_file = (
        root / recipe[name]["path"] for name in ("source", "license")
    )
    for path, name in ((source, "source"), (license_file, "license")):
        if hashlib.sha256(path.read_bytes()).hexdigest() != recipe[name]["sha256"]:
            raise RuntimeError(f"source or license differs from the locked HSL component: {path}")
    staged = objects / "hsl-sysvipc.c"
    adapted = subprocess.run(
        ["patch", "--batch", "-o", "-", source, root / recipe["patch"]],
        check=True, capture_output=True,
    )
    staged.write_bytes(adapted.stdout)
    return staged


SYSVIPC_INSTALL_NAME = "/usr/lib/libmine_sysvipc.dylib"
SYSVIPC_LINK_OPTIONS = [
    "-alias", "_semctl", "_semctl$UNIX2003",
    "-alias", "_shmctl", "_shmctl$UNIX2003",
]
