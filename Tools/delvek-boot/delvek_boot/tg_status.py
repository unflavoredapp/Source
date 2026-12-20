"""Single editable Telegram status message with custom emoji steps."""

from __future__ import annotations

import os
import threading
import time
from dataclasses import dataclass, field
from typing import Callable

# Defaults: Loading Status (blue spinner) + Icon-2 FREE badge.
# Override with STORE_BOT_EMOJI_LOADING / STORE_BOT_EMOJI_FREE / STORE_BOT_EMOJI_DONE.
_DEFAULT_LOADING = "5258372840389888502"
_DEFAULT_FREE = "5981112937480195877"
_DEFAULT_DONE = "5981112937480195877"


def _emoji_id(name: str, default: str) -> str:
    return (os.environ.get(name) or default).strip()


def tg_emoji(emoji_id: str, fallback: str) -> str:
    eid = "".join(ch for ch in str(emoji_id or "") if ch.isdigit())
    alt = fallback or "▪️"
    if not eid:
        return alt
    return f'<tg-emoji emoji-id="{eid}">{alt}</tg-emoji>'


def loading_emoji() -> str:
    return tg_emoji(_emoji_id("STORE_BOT_EMOJI_LOADING", _DEFAULT_LOADING), "⏳")


def free_emoji() -> str:
    return tg_emoji(_emoji_id("STORE_BOT_EMOJI_FREE", _DEFAULT_FREE), "🆓")


def done_emoji() -> str:
    return tg_emoji(_emoji_id("STORE_BOT_EMOJI_DONE", _DEFAULT_DONE), "✅")


EmitFn = Callable[..., int | None]


@dataclass
class StatusPanel:
    """One chat bubble that edits through download → decrypt → deliver."""

    chat_id: int
    emit: EmitFn
    title: str = ""
    message_id: int | None = None
    steps: list[str] = field(default_factory=lambda: ["Download app", "Decrypt", "Upload"])
    active: int = 0
    detail: str = ""
    failed: bool = False
    _lock: threading.Lock = field(default_factory=threading.Lock)
    _last_edit: float = 0.0
    _custom_ok: bool = True

    def start(self, title: str = "", *, steps: list[str] | None = None) -> None:
        if title:
            self.title = title
        if steps:
            self.steps = list(steps)
        self.active = 0
        self.failed = False
        self.detail = ""
        self.message_id = self._send_or_edit(force=True)

    def set_step(self, index: int, *, detail: str = "") -> None:
        with self._lock:
            self.active = max(0, min(int(index), max(0, len(self.steps) - 1)))
            if detail:
                self.detail = str(detail).strip()
            self._send_or_edit(force=True)

    def set_detail(self, detail: str) -> None:
        with self._lock:
            self.detail = str(detail or "").strip()
            self._send_or_edit(throttle_s=1.25)

    def fail(self, reason: str) -> None:
        with self._lock:
            self.failed = True
            self.detail = str(reason or "").strip()
            self._send_or_edit(force=True)

    def finish(self, *, delete: bool = True) -> None:
        with self._lock:
            if delete and self.message_id:
                try:
                    from .tgstore import Outgoing

                    self.emit(Outgoing(self.chat_id, delete_message_id=self.message_id))
                except Exception:
                    pass
                self.message_id = None
                return
            self.active = len(self.steps)
            self.detail = ""
            self._send_or_edit(force=True)

    def render(self) -> str:
        title = (self.title or "App").strip()
        lines = ["🗒 Processing", "", _escape(title), ""]
        for idx, label in enumerate(self.steps):
            if self.failed and idx == self.active:
                mark = "❌"
            elif idx < self.active or (not self.failed and self.active >= len(self.steps)):
                mark = "☑️"
            else:
                mark = "○"
            text = _escape(label)
            if not self.failed and idx == self.active and self.active < len(self.steps):
                lines.append(f"{mark} <b>{text}</b> •••")
            elif idx < self.active or (not self.failed and self.active >= len(self.steps)):
                lines.append(f"{mark} {text}")
            else:
                lines.append(f"{mark} {text}")
        if self.failed and self.detail:
            lines.extend(["", _escape(self.detail)])
        return "\n".join(lines)

    def _emit_safe(self, out: object) -> int | None:
        """Never let Telegram status I/O abort the download/decrypt worker."""
        try:
            return self.emit(out)  # type: ignore[misc]
        except Exception:
            return None

    def _send_or_edit(self, *, force: bool = False, throttle_s: float = 0.35) -> int | None:
        now = time.time()
        if not force and self.message_id and (now - self._last_edit) < throttle_s:
            return self.message_id
        from .tgstore import Outgoing

        text = self.render()
        parse = "HTML"
        if self.message_id:
            out = Outgoing(
                self.chat_id,
                text,
                parse_mode=parse,
                edit_message_id=self.message_id,
            )
            mid = self._emit_safe(out)
            if mid == -1 and self._custom_ok:
                # Custom emoji rejected — fall back to unicode and retry once.
                self._custom_ok = False
                out = Outgoing(
                    self.chat_id,
                    self.render(),
                    parse_mode=parse,
                    edit_message_id=self.message_id,
                )
                mid = self._emit_safe(out)
            # Lost the bubble (deleted / too old) — start a fresh one.
            if mid is None and self.message_id:
                self.message_id = None
                return self._send_or_edit(force=True)
            self._last_edit = time.time()
            return self.message_id if mid is None else mid

        mid = self._emit_safe(Outgoing(self.chat_id, text, parse_mode=parse))
        if mid == -1 and self._custom_ok:
            self._custom_ok = False
            mid = self._emit_safe(Outgoing(self.chat_id, self.render(), parse_mode=parse))
        if isinstance(mid, int) and mid > 0:
            self.message_id = mid
        self._last_edit = time.time()
        return self.message_id


def _escape(text: str) -> str:
    return (
        str(text or "")
        .replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
    )


def map_progress_to_step(line: str) -> tuple[int | None, str]:
    """Map noisy backend progress lines → (step index, short detail)."""
    raw = str(line or "").strip()
    if not raw:
        return None, ""
    low = raw.lower()
    # Suppress giant version lists / catalog dumps.
    if "versions available" in low or raw.startswith("• v"):
        return None, ""
    if low.startswith("trying ") and "·" in raw:
        return 0, "Storefront…"
    if "ipatool download" in low or "download" in low and "evid" in low:
        return 0, ""
    if "grabbing decrypted" in low or "fetching decrypted" in low or "library pull" in low:
        pct = ""
        for token in raw.replace("%", " % ").split():
            if token.isdigit():
                pct = f" {token}%"
                break
        return 1, f"Pulling from phone…{pct}"
    if "ipa " in low and "%" in low:
        return 0, raw
    if "queuing" in low or "staged encrypted" in low or "waiting for phone" in low:
        return 1, ""
    if "has decrypted ipa" in low or "artifact" in low:
        return 2, ""
    if "channel" in low and ("upload" in low or "cached" in low):
        return 2, ""
    # Ignore the rest — keep the panel quiet.
    return None, ""
