#!/usr/bin/env python3
"""DELvEK boot entry for repo-tree / extracted runs.

The a-Shell install path imports from Documents/Delvek/app/*.zip via
Documents/bin/delvek (see delvek_boot/command.py). This file is for local
dev: `python3 Tools/delvek-boot/boot.py`.
"""

from __future__ import annotations

import sys
from pathlib import Path

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot.cli import main  # noqa: E402

if __name__ == "__main__":
    raise SystemExit(main())
