#!/usr/bin/env python3
"""Discord front end for the FairDump store bot.

Uses the same StoreBot commands and welcome text as the Telegram bot.

  DISCORD_BOT_TOKEN=… \\
  STORE_BOT_DIR=/var/lib/ipalore-store-bot \\
  python3 Tools/delvek-boot/discord_store_bot.py
"""

from __future__ import annotations

import json
import os
import re
import secrets
import shutil
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import bot_stats  # noqa: E402
from delvek_boot.tgstore import Incoming, Outgoing, SessionBook, StoreBot  # noqa: E402

API = "https://discord.com/api/v10"
DISCORD_ID_FLAG = 1 << 62
USER_AGENT = "FairDumpDiscordBot (https://fairdump.com, 1.0)"
INTENTS = 1 | 512 | 4096 | 32768  # guilds, guild messages, DMs, message content
MAX_UPLOAD = 20 * 1024 * 1024

PUBLIC_COMMANDS = [
    ("start", "Show how to decrypt an app"),
    ("help", "Show how to decrypt an app"),
    ("tv", "Decrypt the tvOS build"),
    ("vision", "Decrypt the visionOS build"),
    ("ipad", "Decrypt the iPadOS build"),
    ("watch", "Decrypt the watchOS build"),
    ("tf", "Decrypt a TestFlight beta"),
    ("quota", "Show remaining decrypts"),
]


def namespaced_id(snowflake: int | str) -> int:
    return int(snowflake) | DISCORD_ID_FLAG


def plain_text(text: str) -> str:
    cleaned = re.sub(r"<tg-emoji[^>]*>(.*?)</tg-emoji>", r"\1", text or "", flags=re.S)
    cleaned = re.sub(r"</?(?:b|strong|i|em|code|pre|u|s)>", "", cleaned)
    cleaned = cleaned.replace("<br>", "\n").replace("<br/>", "\n")
    cleaned = re.sub(r"<[^>]+>", "", cleaned)
    return cleaned.strip()


def keyboard_components(markup: dict | None) -> list[dict]:
    rows = (markup or {}).get("inline_keyboard") or []
    buttons: list[dict] = []
    for row in rows:
        for button in row:
            if not isinstance(button, dict):
                continue
            label = str(button.get("text") or "Button")[:80]
            url = str(button.get("url") or "").strip()
            if url:
                buttons.append({"type": 2, "style": 5, "label": label, "url": url})
                continue
            custom_id = str(button.get("callback_data") or "").strip()
            if not custom_id or len(custom_id) > 100:
                continue
            buttons.append({"type": 2, "style": 1, "label": label, "custom_id": custom_id})
    components: list[dict] = []
    for index in range(0, len(buttons), 5):
        components.append({"type": 1, "components": buttons[index : index + 5]})
        if len(components) == 5:
            break
    return components


def _message_id(payload: dict | None) -> int | None:
    if not isinstance(payload, dict):
        return None
    raw = str(payload.get("id") or "").strip()
    return int(raw) if raw.isdigit() else None


def _retry_after(detail: str, headers) -> float:
    wait = 0.0
    try:
        payload = json.loads(detail)
        wait = float(payload.get("retry_after") or 0)
    except (TypeError, ValueError, json.JSONDecodeError):
        wait = 0.0
    if wait <= 0 and headers is not None:
        try:
            wait = float(headers.get("Retry-After") or 0)
        except (TypeError, ValueError):
            wait = 0.0
    if wait <= 0:
        wait = 1.0
    return min(max(wait, 0.2), 5.0)


def _temp_download_allowed(path: Path) -> bool:
    try:
        resolved = path.resolve()
    except OSError:
        return False
    if not resolved.is_file():
        return False
    roots = [
        Path(os.environ.get("STORE_BOT_DIR") or "/var/lib/ipalore-store-bot"),
        Path("/var/www/ipalore/files"),
        Path("/opt/unl-license-api/data"),
        Path(os.environ.get("IPALORE_TEMP_DOWNLOADS") or "/var/lib/ipalore/temp-downloads"),
    ]
    for root in roots:
        try:
            resolved.relative_to(root.resolve())
            return True
        except (OSError, ValueError):
            continue
    return False


def _publish_temp_download_locally(path: Path) -> str:
    if not _temp_download_allowed(path):
        raise RuntimeError("That file cannot be published.")
    source = path.resolve()
    token = secrets.token_urlsafe(18)
    filename = source.name.replace('"', "") or "app.ipa"
    folder = Path(os.environ.get("IPALORE_TEMP_DOWNLOADS") or "/var/lib/ipalore/temp-downloads") / token
    folder.mkdir(parents=True, exist_ok=True)
    dest = folder / filename
    try:
        os.link(source, dest)
    except OSError:
        shutil.copyfile(source, dest)
    expires = time.time() + 300
    (folder / "meta.json").write_text(
        json.dumps({"filename": filename, "expires": expires}) + "\n",
        encoding="utf-8",
    )
    try:
        shutil.chown(folder, user="www-data", group="www-data")
        shutil.chown(folder / "meta.json", user="www-data", group="www-data")
        if dest.stat().st_uid != source.stat().st_uid:
            shutil.chown(dest, user="www-data", group="www-data")
    except (LookupError, OSError, PermissionError):
        pass
    quoted = urllib.parse.quote(filename)
    return f"https://fairdump.com/t/{token}/{quoted}"


def _publish_temp_download_api(path: Path) -> str:
    payload = json.dumps({"path": str(path)}).encode()
    req = urllib.request.Request(
        "http://127.0.0.1:8787/api/temp-download",
        data=payload,
        method="POST",
        headers={"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=180) as res:
            data = json.loads(res.read().decode())
    except urllib.error.HTTPError as exc:
        detail = ""
        try:
            detail = exc.read().decode()[:300]
        except Exception:
            detail = ""
        raise RuntimeError(f"HTTP {exc.code} {detail}".strip()) from exc
    url = str((data or {}).get("url") or "").strip()
    if not url:
        raise RuntimeError("Temporary download URL missing")
    return url


def publish_temp_download(path: Path) -> str:
    try:
        return _publish_temp_download_locally(path)
    except Exception as local_error:
        print(f"temp download local publish failed for {path}: {local_error}", flush=True)
    last_error: Exception | None = None
    for attempt in range(3):
        try:
            return _publish_temp_download_api(path)
        except Exception as exc:
            last_error = exc
            print(f"temp download api failed ({attempt + 1}/3) for {path}: {exc}", flush=True)
            time.sleep(0.4)
    raise RuntimeError(f"Temporary download failed: {last_error}")


def _copied_ipa(message_id: int) -> Path | None:
    try:
        from delvek_boot.tgstore import local_ipa_for_message
    except Exception:
        return None
    return local_ipa_for_message(message_id)


def slash_text(name: str, options: list[dict] | None) -> str:
    command = "/" + str(name or "").strip().lstrip("/")
    values = []
    for option in options or []:
        value = str(option.get("value") or "").strip()
        if value:
            values.append(value)
    return (command + " " + " ".join(values)).strip()


class DiscordAPI:
    def __init__(self, token: str):
        self.token = token

    def call(self, method: str, path: str, payload: dict | list | None = None, raw: bytes | None = None, content_type: str = "application/json") -> dict | list | None:
        data = raw if raw is not None else (None if payload is None else json.dumps(payload).encode())
        last_error: Exception | None = None
        for attempt in range(6):
            req = urllib.request.Request(
                API + path,
                data=data,
                method=method,
                headers={
                    "Authorization": "Bot " + self.token,
                    "User-Agent": USER_AGENT,
                    "Content-Type": content_type,
                },
            )
            try:
                with urllib.request.urlopen(req, timeout=60) as res:
                    body = res.read()
            except urllib.error.HTTPError as exc:
                detail = exc.read().decode("utf-8", "replace")[:300]
                last_error = RuntimeError(f"Discord {method} {path} failed: {exc.code} {detail}")
                if exc.code == 429 and attempt < 5:
                    time.sleep(_retry_after(detail, exc.headers))
                    continue
                raise last_error from exc
            if not body:
                return None
            return json.loads(body.decode())
        raise last_error or RuntimeError(f"Discord {method} {path} failed")

    def upload(self, channel_id: str, text: str, path: Path, components: list[dict]) -> dict:
        boundary = "fairdumpdiscord"
        payload = {"content": text[:2000], "components": components}
        filename = path.name.replace('"', "")
        file_bytes = path.read_bytes()
        parts = [
            f"--{boundary}\r\nContent-Disposition: form-data; name=\"payload_json\"\r\nContent-Type: application/json\r\n\r\n".encode()
            + json.dumps(payload).encode()
            + b"\r\n",
            (
                f"--{boundary}\r\nContent-Disposition: form-data; name=\"files[0]\"; filename=\"{filename}\"\r\n"
                "Content-Type: application/octet-stream\r\n\r\n"
            ).encode()
            + file_bytes
            + b"\r\n",
            f"--{boundary}--\r\n".encode(),
        ]
        result = self.call(
            "POST",
            f"/channels/{channel_id}/messages",
            raw=b"".join(parts),
            content_type=f"multipart/form-data; boundary={boundary}",
        )
        return result if isinstance(result, dict) else {}


class DiscordBridge:
    def __init__(self, api: DiscordAPI, bot: StoreBot):
        self.api = api
        self.bot = bot
        self.channels: dict[int, str] = {}
        self.admin_users: set[int] = set()
        self._reply = threading.local()

    def remember(self, chat_id: int, channel_id: str) -> None:
        self.channels[int(chat_id)] = str(channel_id)

    def _job_busy(self, chat_id: int) -> bool:
        book = getattr(self.bot, "book", None)
        if book is None:
            return False
        try:
            return book.step(int(chat_id)) == "busy"
        except Exception:
            return False

    def emit(self, msg: Outgoing) -> int | None:
        channel_id = getattr(self._reply, "channel", None) or self.channels.get(int(msg.chat_id))
        if not channel_id:
            return None
        if msg.delete_message_id:
            try:
                self.api.call("DELETE", f"/channels/{channel_id}/messages/{int(msg.delete_message_id)}")
            except RuntimeError:
                pass
            if not msg.text and not msg.document and not msg.photo and not msg.copy_message_id:
                return None
        text = plain_text(msg.text)
        components = keyboard_components(msg.reply_markup)
        upload = msg.document or msg.photo
        if (upload is None or not Path(upload).is_file()) and msg.copy_message_id:
            upload = _copied_ipa(int(msg.copy_message_id))
        if upload and Path(upload).is_file():
            path = Path(upload)
            if path.stat().st_size <= MAX_UPLOAD:
                sent = self.api.upload(channel_id, text or path.name, path, components)
                return _message_id(sent)
            try:
                link = publish_temp_download(path)
                text = (text + "\n" if text else "") + f"Download, expires in 5 minutes:\n{link}"
            except Exception as exc:
                print(f"temp download failed for {path}: {exc}", flush=True)
                text = (text + "\n" if text else "") + f"{path.name} is too large for Discord."
        body = {"content": (text or " ")[:2000], "components": components}
        if msg.edit_message_id:
            try:
                self.api.call("PATCH", f"/channels/{channel_id}/messages/{int(msg.edit_message_id)}", body)
                return int(msg.edit_message_id)
            except RuntimeError as exc:
                # A missing message can be replaced. Any other edit failure,
                # including a rate limit that already retried, must stay on
                # the same bubble instead of posting a new status message.
                detail = str(exc)
                if " 404 " not in detail and "Unknown Message" not in detail:
                    raise
        sent = self.api.call("POST", f"/channels/{channel_id}/messages", body)
        return _message_id(sent if isinstance(sent, dict) else None)

    def handle_text(self, *, channel_id: str, user: dict, text: str, message_id: str = "") -> None:
        user_id = namespaced_id(user.get("id") or 0)
        if not self._job_busy(user_id):
            self.remember(user_id, channel_id)
        self._reply.channel = str(channel_id)
        incoming = Incoming(
            chat_id=user_id,
            message_id=int(message_id or 0),
            text=text,
            username=str(user.get("username") or ""),
            first_name=str(user.get("global_name") or user.get("username") or ""),
            user_id=user_id,
        )
        try:
            self.bot.handle(incoming)
        finally:
            self._reply.channel = None

    def handle_callback(self, *, channel_id: str, user: dict, message_id: str, custom_id: str) -> None:
        user_id = namespaced_id(user.get("id") or 0)
        if not self._job_busy(user_id):
            self.remember(user_id, channel_id)
        self._reply.channel = str(channel_id)
        try:
            self.bot.handle_callback(Incoming(
                chat_id=user_id,
                message_id=int(message_id or 0),
                text="",
                username=str(user.get("username") or ""),
                first_name=str(user.get("global_name") or user.get("username") or ""),
                user_id=user_id,
                callback_data=custom_id,
                callback_query_id=custom_id,
            ))
        finally:
            self._reply.channel = None


def _temp_download_self_test(root: Path) -> None:
    probe = root / "temp-download-self-test.ipa"
    token = ""
    try:
        probe.write_bytes(b"fairdump-temp-download-self-test")
        url = publish_temp_download(probe)
        parts = urllib.parse.urlparse(url).path.strip("/").split("/")
        if len(parts) != 3 or parts[0] != "t":
            raise RuntimeError("self test URL was not a temporary download")
        token = parts[1]
        local = f"http://127.0.0.1:8787/t/{token}/{parts[2]}"
        with urllib.request.urlopen(local, timeout=30) as res:
            body = res.read()
        if body != b"fairdump-temp-download-self-test":
            raise RuntimeError("self test download did not match")
        print("temp download ready", flush=True)
    except Exception as exc:
        print(f"temp download self test failed: {exc}", flush=True)
    finally:
        probe.unlink(missing_ok=True)
        if token:
            shutil.rmtree(
                Path(os.environ.get("IPALORE_TEMP_DOWNLOADS") or "/var/lib/ipalore/temp-downloads") / token,
                ignore_errors=True,
            )


def _admin_ids(api: DiscordAPI) -> set[int]:
    ids: set[int] = set()
    raw = (os.environ.get("DISCORD_ADMIN_IDS") or "").strip()
    for part in raw.replace(";", ",").split(","):
        part = part.strip()
        if part.isdigit():
            ids.add(namespaced_id(part))
    try:
        app = api.call("GET", "/oauth2/applications/@me")
    except RuntimeError:
        app = None
    if isinstance(app, dict):
        owner = app.get("owner") if isinstance(app.get("owner"), dict) else {}
        owner_id = str(owner.get("id") or app.get("owner_id") or "")
        if owner_id.isdigit():
            ids.add(namespaced_id(owner_id))
    return ids


def _register_commands(api: DiscordAPI, app_id: str) -> None:
    commands = []
    for name, description in PUBLIC_COMMANDS:
        command = {"name": name, "description": description, "type": 1}
        if name in ("tv", "vision", "ipad", "watch", "tf"):
            command["options"] = [{
                "name": "link",
                "description": "App Store link, App ID, Bundle ID, or TestFlight link",
                "type": 3,
                "required": True,
            }]
        commands.append(command)
    api.call("PUT", f"/applications/{app_id}/commands", commands)  # type: ignore[arg-type]


def run() -> None:
    token = (os.environ.get("DISCORD_BOT_TOKEN") or "").strip()
    if not token:
        raise SystemExit("DISCORD_BOT_TOKEN is not set")
    os.environ.setdefault("STORE_BOT_JOIN_REQUIRED", "0")
    os.environ.setdefault("STORE_BOT_BRAND", "FairDump")
    root = Path(os.environ.get("STORE_BOT_DIR") or (Path.home() / ".delvek-store-bot"))
    api = DiscordAPI(token)
    me = api.call("GET", "/users/@me")
    if not isinstance(me, dict) or not me.get("id"):
        raise SystemExit("Discord bot login failed")
    app_id = str(me.get("id"))
    try:
        bot_stats.set_discord_bot_identity(
            bot_id=int(me.get("id") or 0) or None,
            username=str(me.get("username") or "") or None,
            first_name=str(me.get("global_name") or me.get("username") or "") or None,
            root=root,
        )
    except Exception as exc:
        print(f"discord bot stats: {exc}", flush=True)
    try:
        _register_commands(api, app_id)
    except RuntimeError as exc:
        print(f"slash commands: {exc}", flush=True)
    _temp_download_self_test(root)

    book = SessionBook(root / "discord-sessions")
    bridge_holder: dict[str, DiscordBridge] = {}

    def emit(msg: Outgoing) -> int | None:
        return bridge_holder["bridge"].emit(msg)

    bot = StoreBot(book, emit, data_root=root, spawn=True)
    bridge = DiscordBridge(api, bot)
    bridge.admin_users = _admin_ids(api)
    bridge_holder["bridge"] = bridge

    # Operator checks use the Discord user id. Add those ids to the admin set
    # for this process without changing the Telegram admin list on disk.
    from delvek_boot import store_accounts

    original_admin = store_accounts.is_admin_chat

    def is_admin(chat_id: int) -> bool:
        return int(chat_id) in bridge.admin_users or original_admin(chat_id)

    store_accounts.is_admin_chat = is_admin  # type: ignore[method-assign]

    import websocket

    gateway = api.call("GET", "/gateway")
    if not isinstance(gateway, dict) or not gateway.get("url"):
        raise SystemExit("Discord gateway URL missing")
    url = str(gateway["url"]) + "/?v=10&encoding=json"
    sequence = {"value": None}
    intents = INTENTS
    print(f"discord bot {me.get('username')} id={app_id}", flush=True)

    def heartbeat(ws, interval: float) -> None:
        while True:
            time.sleep(interval)
            try:
                ws.send(json.dumps({"op": 1, "d": sequence["value"]}))
                bot_stats.mark_discord_poll(root)
            except Exception:
                return

    while True:
        ws = websocket.create_connection(url, timeout=60)
        hello = json.loads(ws.recv())
        interval = float((hello.get("d") or {}).get("heartbeat_interval") or 45000) / 1000
        threading.Thread(target=heartbeat, args=(ws, interval), daemon=True).start()
        ws.send(json.dumps({
            "op": 2,
            "d": {
                "token": token,
                "intents": intents,
                "properties": {"os": "linux", "browser": "fairdump", "device": "fairdump"},
            },
        }))
        try:
            while True:
                raw = ws.recv()
                if not raw:
                    if intents & 32768:
                        intents &= ~32768
                        print("discord message content intent is off; slash commands still work", flush=True)
                    break
                event = json.loads(raw)
                if event.get("s") is not None:
                    sequence["value"] = event["s"]
                op = event.get("op")
                if op == 1:
                    ws.send(json.dumps({"op": 1, "d": sequence["value"]}))
                    continue
                if op in (7, 9):
                    break
                if op != 0:
                    continue
                kind = event.get("t")
                data = event.get("d") or {}
                if kind == "READY":
                    print("discord gateway ready", flush=True)
                    try:
                        bot_stats.mark_discord_poll(root)
                    except Exception as exc:
                        print(f"discord bot stats: {exc}", flush=True)
                    continue
                if kind == "MESSAGE_CREATE":
                    author = data.get("author") or {}
                    if author.get("bot"):
                        continue
                    content = str(data.get("content") or "").strip()
                    if not content:
                        continue
                    bridge.handle_text(
                        channel_id=str(data.get("channel_id") or ""),
                        user=author,
                        text=content,
                        message_id=str(data.get("id") or ""),
                    )
                    continue
                if kind == "INTERACTION_CREATE":
                    interaction_id = str(data.get("id") or "")
                    interaction_token = str(data.get("token") or "")
                    user = ((data.get("member") or {}).get("user") or data.get("user") or {})
                    channel_id = str(data.get("channel_id") or "")
                    try:
                        api.call("POST", f"/interactions/{interaction_id}/{interaction_token}/callback", {"type": 6})
                    except RuntimeError:
                        try:
                            api.call("POST", f"/interactions/{interaction_id}/{interaction_token}/callback", {"type": 5})
                        except RuntimeError:
                            pass
                    if int(data.get("type") or 0) == 2:
                        payload = data.get("data") or {}
                        bridge.handle_text(
                            channel_id=channel_id,
                            user=user,
                            text=slash_text(str(payload.get("name") or ""), payload.get("options") or []),
                        )
                    elif int(data.get("type") or 0) == 3:
                        payload = data.get("data") or {}
                        message = data.get("message") or {}
                        bridge.handle_callback(
                            channel_id=channel_id,
                            user=user,
                            message_id=str(message.get("id") or ""),
                            custom_id=str(payload.get("custom_id") or ""),
                        )
        except Exception as exc:
            print(f"discord gateway: {exc}", flush=True)
        finally:
            try:
                ws.close()
            except Exception:
                pass
        time.sleep(3)


if __name__ == "__main__":
    run()
