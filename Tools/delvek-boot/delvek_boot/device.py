"""Host / iOS version probes for a-Shell."""

from __future__ import annotations

import os
import platform
import re
import subprocess


def _parse_major(text: str) -> int | None:
    m = re.search(r"\b(\d{2})(?:\.\d+)*\b", text.strip())
    if not m:
        return None
    n = int(m.group(1))
    # iOS product versions we care about (15–40); ignore Darwin majors misread as iOS.
    if 15 <= n <= 40:
        return n
    return None


def ios_major() -> int | None:
    """Best-effort iOS major version inside a-Shell.

    Returns None when unknown — caller should ask or refuse gated features.
    """
    for key in (
        "IOS_VERSION",
        "IPHONE_OS_VERSION",
        "OS_VERSION",
        "DELVEK_IOS_VERSION",
    ):
        raw = (os.environ.get(key) or "").strip()
        if raw:
            maj = _parse_major(raw)
            if maj is not None:
                return maj

    # a-Shell occasionally exposes a tiny helper; ignore failures.
    for argv in (
        ["ios-version"],
        ["uname", "-v"],
    ):
        try:
            out = subprocess.check_output(argv, stderr=subprocess.DEVNULL, timeout=3, text=True)
        except (FileNotFoundError, OSError, subprocess.SubprocessError):
            continue
        maj = _parse_major(out)
        if maj is not None:
            return maj

    # Last resort: platform string (rarely includes "iOS 27.0").
    for blob in (platform.platform(), platform.version(), platform.release()):
        maj = _parse_major(blob)
        if maj is not None:
            return maj
    return None


def is_ios27_plus(*, override: int | None = None) -> bool:
    maj = override if override is not None else ios_major()
    return maj is not None and maj >= 27
