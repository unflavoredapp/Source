#!/usr/bin/env python3
"""The `delvek` / `delvek-boot` command.

install.sh and updates write this file to Documents/bin. a-Shell runs a
`#!` file there through the interpreter it names. This launcher imports
the `delvek_boot` package straight from the zip Documents/Delvek/app/current
names — dependencies stay inside Delvek for compatibility.
"""

from __future__ import annotations

import os
import sys

# This file lives in Documents/bin; Delvek sits beside bin/.
_DOCS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(_DOCS, "Delvek", "app")


def build() -> str:
    try:
        with open(os.path.join(APP, "current"), encoding="utf-8") as f:
            name = f.read().strip()
    except OSError:
        return ""
    path = os.path.join(APP, name)
    if name.startswith("delvek-boot-") and name.endswith(".zip") and os.path.isfile(path):
        return path
    return ""


_zip = build()
if not _zip:
    print("DELvEK boot isn't installed whole. Paste its install line again:")
    print(
        "curl -fsSL https://raw.githubusercontent.com/unflavoredapp/Source/"
        "cursor/delvek-boot-real-1017/Tools/delvek-boot/install.sh | sh"
    )
    sys.exit(1)

# Drop any earlier extracted copy so a-Shell reloads from this zip.
for name in [m for m in list(sys.modules) if m == "delvek_boot" or m.startswith("delvek_boot.")]:
    del sys.modules[name]

sys.path.insert(0, _zip)
from delvek_boot.cli import main  # noqa: E402

sys.exit(main())
