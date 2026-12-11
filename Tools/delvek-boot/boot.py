#!/usr/bin/env python3
"""DELvEK boot entry — real Browse / OTA / decrypt client for a-Shell."""

from __future__ import annotations

import sys
from pathlib import Path

# Allow running from Documents/.delvek-boot/app or the repo tree.
_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot.cli import main  # noqa: E402

if __name__ == "__main__":
    raise SystemExit(main())
