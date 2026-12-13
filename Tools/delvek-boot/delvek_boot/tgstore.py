"""Telegram App Store download for the signed-in Apple ID.

The password is sent to Apple's Store login and then dropped. Session files
keep the Store token only. An App Store URL downloads the IPA that account
is allowed to fetch.
"""

from __future__ import annotations

import json
import os
import queue
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

from .api import extract_adam_id
from . import ipadecrypt_fetch
from . import ipatool_fetch
from . import phone_decrypt
from .storefetch import StoreFetchError, StoreSession, download_ipa, login as store_login

LoginFn = Callable[..., StoreSession]
DownloadFn = Callable[..., Path]


@dataclass
class Incoming:
    chat_id: int
    message_id: int
    text: str


@dataclass
class Outgoing:
    chat_id: int
    text: str = ""
    delete_message_id: int | None = None
    document: Path | None = None


def _chmod(path: Path, mode: int) -> None:
    try:
        os.chmod(path, mode)
    except OSError:
        pass


class SessionBook:
    """Per-chat Store session. Never writes a password."""

    def __init__(self, root: Path):
        self.root = root
        self.root.mkdir(parents=True, exist_ok=True)
        _chmod(self.root, 0o700)
        self._lock = threading.Lock()
        self._step: dict[int, str] = {}
        self._email: dict[int, str] = {}
        self._otp: dict[int, queue.Queue[str]] = {}

    def path_for(self, chat_id: int) -> Path:
        return self.root / f"{int(chat_id)}.json"

    def save_session(self, chat_id: int, session: StoreSession) -> None:
        backend = ""
        if isinstance(session.raw, dict):
            backend = str(session.raw.get("backend") or "")
        if session.password_token == ipatool_fetch.IPATOOL_SESSION_TOKEN:
            backend = "ipatool"
        payload = {
            "email": session.email,
            "dsid": session.dsid,
            "passwordToken": session.password_token,
            "storeFront": session.store_front,
            "cookies": session.cookies,
            "pod": session.pod,
            "guid": session.guid,
            "backend": backend,
            "chatId": int(chat_id),
        }
        if any(k.lower() in ("password", "passwd") for k in payload):
            raise RuntimeError("refusing to store a password")
        dest = self.path_for(chat_id)
        tmp = dest.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(payload) + "\n", encoding="utf-8")
        _chmod(tmp, 0o600)
        tmp.replace(dest)
        _chmod(dest, 0o600)

    def load_session(self, chat_id: int) -> StoreSession | None:
        dest = self.path_for(chat_id)
        try:
            raw = json.loads(dest.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return None
        if not isinstance(raw, dict):
            return None
        email = str(raw.get("email") or "").strip()
        token = str(raw.get("passwordToken") or "").strip()
        dsid = str(raw.get("dsid") or "").strip()
        if not email or not token or not dsid:
            return None
        backend = str(raw.get("backend") or "")
        return StoreSession(
            email=email,
            dsid=dsid,
            password_token=token,
            store_front=str(raw.get("storeFront") or "143441-1,34"),
            cookies=str(raw.get("cookies") or ""),
            pod=str(raw.get("pod") or ""),
            guid=str(raw.get("guid") or ""),
            raw={
                "backend": backend,
                "chat_id": int(raw.get("chatId") or chat_id),
            },
        )

    def clear_session(self, chat_id: int) -> None:
        try:
            self.path_for(chat_id).unlink()
        except OSError:
            pass

    def step(self, chat_id: int) -> str:
        with self._lock:
            return self._step.get(chat_id, "")

    def set_step(self, chat_id: int, step: str, email: str | None = None) -> None:
        with self._lock:
            if step:
                self._step[chat_id] = step
            else:
                self._step.pop(chat_id, None)
            if email is not None:
                self._email[chat_id] = email

    def take_email(self, chat_id: int) -> str:
        with self._lock:
            return self._email.get(chat_id, "")

    def arm_otp(self, chat_id: int) -> queue.Queue[str]:
        q: queue.Queue[str] = queue.Queue(maxsize=1)
        with self._lock:
            self._otp[chat_id] = q
            self._step[chat_id] = "otp"
        return q

    def submit_otp(self, chat_id: int, code: str) -> bool:
        with self._lock:
            q = self._otp.get(chat_id)
        if q is None:
            return False
        try:
            q.put_nowait(code)
        except queue.Full:
            return False
        return True

    def clear_otp(self, chat_id: int) -> None:
        with self._lock:
            self._otp.pop(chat_id, None)
            if self._step.get(chat_id) == "otp":
                self._step.pop(chat_id, None)


def make_store_backend(data_root: Path) -> tuple[LoginFn, DownloadFn]:
    """Build chat-aware login/download callables (ipatool SAP by default)."""
    root = Path(data_root)

    def login_fn(
        email: str,
        password: str,
        code: str = "",
        *,
        progress: Callable[[str], None] | None = None,
        otp_prompt: Callable[[], str] | None = None,
        chat_id: int | None = None,
    ) -> StoreSession:
        prefer = (os.environ.get("STORE_BOT_STORE_BACKEND") or "ipatool").strip().lower()
        if prefer == "legacy":
            return store_login(
                email,
                password,
                code,
                progress=progress,
                otp_prompt=otp_prompt,
            )
        if not ipatool_fetch.available():
            raise StoreFetchError(
                "ipatool is required for VPS Store login (Apple rejects unsigned "
                "authenticate with HTTP 403). Install it with "
                "Tools/delvek-boot/scripts/install_ipatool.sh and set STORE_BOT_IPATOOL."
            )
        if chat_id is None:
            raise StoreFetchError("ipatool login needs a Telegram chat id")
        return ipatool_fetch.login(
            email,
            password,
            code,
            root=root,
            chat_id=chat_id,
            progress=progress,
            otp_prompt=otp_prompt,
        )

    def download_fn(
        session: StoreSession,
        adam_id: str,
        dest: Path,
        progress: Callable[[str], None] | None,
        *,
        chat_id: int | None = None,
    ) -> Path:
        if ipatool_fetch.is_ipatool_session(session) and ipatool_fetch.available():
            return ipatool_fetch.download(
                session,
                adam_id,
                dest,
                root=root,
                chat_id=chat_id,
                progress=progress,
            )
        return download_ipa(session, adam_id, "", dest, progress=progress)

    return login_fn, download_fn


class StoreBot:
    def __init__(
        self,
        book: SessionBook,
        emit: Callable[[Outgoing], None],
        *,
        login_fn: LoginFn | None = None,
        download_fn: DownloadFn | None = None,
        out_dir: Path | None = None,
        public_base: str = "",
        spawn: bool = True,
        data_root: Path | None = None,
    ):
        self.book = book
        self.emit = emit
        self.data_root = Path(
            data_root
            or os.environ.get("STORE_BOT_DIR")
            or (Path.home() / ".delvek-store-bot")
        )
        default_login, default_download = make_store_backend(self.data_root)
        self.login_fn = login_fn or default_login
        self.download_fn = download_fn or default_download
        self.out_dir = out_dir or (self.data_root / "out")
        self.out_dir.mkdir(parents=True, exist_ok=True)
        self.public_base = (public_base or "").rstrip("/")
        self.spawn = spawn

    def handle(self, msg: Incoming) -> None:
        text = (msg.text or "").strip()
        chat = msg.chat_id
        if not text:
            return
        step = self.book.step(chat)
        if step == "otp":
            self._on_otp(msg, text)
            return
        if step == "password":
            self._on_password(msg, text)
            return
        if step == "email":
            self._on_email(msg, text)
            return
        if step == "busy":
            self.emit(Outgoing(chat, "Still working on the last request."))
            return
        cmd, _, arg = text.partition(" ")
        cmd = cmd.split("@", 1)[0].lower()
        if cmd in ("/start", "/help"):
            phone = (
                "Flow: /login → App Store URL → VPS downloads → phone FairPlay "
                "decrypts → VPS uploads the decrypted IPA.\n"
                if phone_decrypt.available()
                else ""
            )
            self.emit(Outgoing(
                chat,
                phone
                + "/login — Apple ID (VPS Store download)\n"
                "/logout — forget this chat's Store session\n"
                "Then paste an apps.apple.com URL.",
            ))
            return
        if cmd == "/logout":
            self.book.clear_session(chat)
            self.book.set_step(chat, "")
            self.emit(Outgoing(chat, "Signed out."))
            return
        if cmd == "/cancel":
            self.book.set_step(chat, "")
            self.book.clear_otp(chat)
            self.emit(Outgoing(chat, "Cancelled."))
            return
        if cmd == "/login":
            email = arg.strip()
            if email and "@" in email and " " not in email:
                self.book.set_step(chat, "password", email=email)
                self.emit(Outgoing(
                    chat,
                    f"Send the password for {email}. "
                    "That message is deleted after sign-in.",
                ))
                return
            self.book.set_step(chat, "email")
            self.emit(Outgoing(chat, "Send your Apple ID email."))
            return
        if cmd == "/whoami":
            session = self.book.load_session(chat)
            if session is None:
                self.emit(Outgoing(chat, "Not signed in. Use /login."))
            else:
                self.emit(Outgoing(chat, f"Signed in as {session.email}."))
            return
        adam = extract_adam_id(text)
        if adam and (text.isdigit() or "apple.com" in text.lower()):
            self._start_download(chat, adam)
            return
        self.emit(Outgoing(chat, "Send an App Store URL after /login."))

    def _on_email(self, msg: Incoming, text: str) -> None:
        email = text.strip()
        if "@" not in email or " " in email:
            self.emit(Outgoing(msg.chat_id, "That email doesn't look right. Send it again."))
            return
        self.book.set_step(msg.chat_id, "password", email=email)
        self.emit(Outgoing(
            msg.chat_id,
            f"Send the password for {email}. That message is deleted after sign-in.",
        ))

    def _on_password(self, msg: Incoming, password: str) -> None:
        chat = msg.chat_id
        email = self.book.take_email(chat)
        self.book.set_step(chat, "busy")
        self.emit(Outgoing(
            chat,
            "Signing in to the App Store…",
            delete_message_id=msg.message_id,
        ))
        if not email or not password:
            self.book.set_step(chat, "")
            self.emit(Outgoing(chat, "Missing Apple ID or password. Use /login."))
            return
        self._run(
            lambda: self._login_worker(chat, email, password),
        )

    def _on_otp(self, msg: Incoming, text: str) -> None:
        digits = "".join(ch for ch in text if ch.isdigit())
        self.emit(Outgoing(msg.chat_id, delete_message_id=msg.message_id))
        if len(digits) != 6:
            self.emit(Outgoing(msg.chat_id, "Send the 6-digit code."))
            return
        if not self.book.submit_otp(msg.chat_id, digits):
            self.emit(Outgoing(msg.chat_id, "No sign-in is waiting for a code. Use /login."))

    def _login_worker(self, chat: int, email: str, password: str) -> None:
        def otp_prompt() -> str:
            q = self.book.arm_otp(chat)
            self.emit(Outgoing(
                chat,
                "Apple sent a code. Reply with the 6 digits.",
            ))
            try:
                return q.get(timeout=180)
            except queue.Empty:
                return ""

        try:
            try:
                session = self.login_fn(
                    email,
                    password,
                    "",
                    progress=None,
                    otp_prompt=otp_prompt,
                    chat_id=chat,
                )
            except TypeError:
                session = self.login_fn(
                    email,
                    password,
                    "",
                    progress=None,
                    otp_prompt=otp_prompt,
                )
            self.book.save_session(chat, session)
            self.emit(Outgoing(
                chat,
                f"Signed in as {session.email}. Send an App Store URL.",
            ))
        except Exception as e:
            self.emit(Outgoing(chat, f"Sign-in failed: {e}"))
        finally:
            self.book.clear_otp(chat)
            self.book.set_step(chat, "")

    def _wants_phone_decrypt(self) -> bool:
        mode = ipadecrypt_fetch.decrypt_mode()
        if mode == "off":
            return False
        if mode in ("phone", "auto"):
            return phone_decrypt.available()
        return False

    def _start_download(self, chat: int, adam: str) -> None:
        session = self.book.load_session(chat)
        # Phone FairPlay path still needs VPS Store download (ipatool) first so
        # the VPS owns the IPA and Telegram upload; phone only decrypts.
        if session is None:
            self.emit(Outgoing(
                chat,
                "Sign in with /login first — VPS downloads the IPA, "
                "your phone FairPlay-decrypts it, then VPS uploads.",
            ))
            return
        self.book.set_step(chat, "busy")
        if self._wants_phone_decrypt():
            self.emit(Outgoing(
                chat,
                f"VPS downloading {adam}, then phone decrypt…",
            ))
        else:
            self.emit(Outgoing(chat, f"Downloading {adam}…"))
        self._run(lambda: self._download_worker(chat, session, adam))

    def _deliver(self, chat: int, deliver: Path) -> None:
        size = deliver.stat().st_size if deliver.is_file() else 0
        link = ""
        if self.public_base:
            link = f"{self.public_base}/{deliver.name}"
        if size > 49 * 1024 * 1024:
            extra = f"\n{link}" if link else ""
            self.emit(Outgoing(
                chat,
                f"Saved {deliver.name} ({size // (1024 * 1024)} MB). "
                f"Telegram only attaches files up to 50 MB.{extra}",
            ))
            return
        caption = link or deliver.name
        self.emit(Outgoing(chat, caption, document=deliver))

    def _download_worker(
        self,
        chat: int,
        session: StoreSession | None,
        adam: str,
    ) -> None:
        stamp = int(time.time())
        try:
            def progress(line: str) -> None:
                if line:
                    self.emit(Outgoing(chat, line))

            mode = ipadecrypt_fetch.decrypt_mode()
            if session is None:
                self.emit(Outgoing(chat, "Sign in with /login first."))
                return

            dest = self.out_dir / f"{adam}-{chat}-{stamp}.ipa"
            try:
                self.download_fn(session, adam, dest, progress, chat_id=chat)
            except TypeError:
                self.download_fn(session, adam, dest, progress)

            # Prefer: VPS IPA → phone FairPlay → VPS fetch/upload to Telegram.
            if mode != "off" and mode in ("phone", "auto") and phone_decrypt.available():
                decrypted = self.out_dir / f"{adam}-{chat}-{stamp}.decrypted.ipa"
                try:
                    deliver = phone_decrypt.decrypt(
                        adam,
                        decrypted,
                        progress=progress,
                        encrypted_ipa=dest,
                    )
                    self._deliver(chat, deliver)
                    return
                except StoreFetchError as e:
                    if mode == "phone":
                        self.emit(Outgoing(chat, f"On-device decrypt failed: {e}"))
                        return
                    self.emit(Outgoing(
                        chat,
                        f"On-device decrypt unavailable ({e}); keeping encrypted IPA…",
                    ))

            deliver = dest
            try:
                if ipadecrypt_fetch.should_decrypt(self.data_root, dsid=session.dsid):
                    decrypted = self.out_dir / f"{adam}-{chat}-{stamp}.decrypted.ipa"
                    deliver = ipadecrypt_fetch.decrypt_local(
                        dest,
                        decrypted,
                        data_root=self.data_root,
                        progress=progress,
                    )
            except StoreFetchError as e:
                self.emit(Outgoing(chat, f"Offline decrypt skipped: {e}"))
            self._deliver(chat, deliver)
        except StoreFetchError as e:
            self.emit(Outgoing(chat, f"Download failed: {e}"))
        except Exception as e:
            self.emit(Outgoing(chat, f"Download failed: {e}"))
        finally:
            self.book.set_step(chat, "")

    def _run(self, fn: Callable[[], None]) -> None:
        if not self.spawn:
            fn()
            return
        threading.Thread(target=fn, daemon=True).start()

