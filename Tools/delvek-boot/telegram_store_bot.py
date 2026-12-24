#!/usr/bin/env python3
"""Telegram bot: Apple ID sign-in, then an App Store URL downloads that IPA.

Requires SAP-signed login via ipatool on a VPS (unsigned Store auth → HTTP 403):

  bash Tools/delvek-boot/scripts/install_ipatool.sh
  STORE_BOT_TOKEN=123:abc \\
  STORE_BOT_IPATOOL=~/.delvek-store-bot/bin/ipatool \\
  python3 Tools/delvek-boot/telegram_store_bot.py

Preferred FairPlay path — on-device phone worker (no jailbreak):

  STORE_BOT_AS_CODE=IL-XXXXXX-XX     # FairDump Settings loreID (or /linklore)
  STORE_BOT_DECRYPT_API=https://fairdump.com
  STORE_BOT_DECRYPT=auto              # auto|phone|appstorectl|ipadecrypt|off
  # Arm Website Decrypt Worker in the app, then paste an App Store URL
  # and tap the version button (not only latest).

Optional offline decrypt (londek/ipadecrypt, one-time JB mint):

  bash Tools/delvek-boot/scripts/install_ipadecrypt.sh
  STORE_BOT_IPADECRYPT=~/.delvek-store-bot/bin/ipadecrypt

Optional:
  STORE_BOT_DIR=~/.delvek-store-bot
  STORE_BOT_PUBLIC_BASE=https://fairdump.com/store-ipa
  STORE_BOT_KEYCHAIN_PASS=…          # ipatool file keychain (not Apple ID)
  STORE_BOT_STORE_BACKEND=ipatool|legacy
  STORE_BOT_IPADECRYPT_ROOT=…        # default $STORE_BOT_DIR/ipadecrypt
"""

from __future__ import annotations

import json
import os
import re
import sys
import threading
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import bot_stats  # noqa: E402
from delvek_boot import tg_user_send  # noqa: E402
from delvek_boot.tgstore import Incoming, Outgoing, SessionBook, StoreBot  # noqa: E402


def _is_transient_telegram_error(exc: BaseException) -> bool:
    """True for connection resets / timeouts that often clear on retry."""
    if isinstance(exc, TimeoutError):
        return True
    if isinstance(exc, urllib.error.URLError):
        reason = exc.reason
        if isinstance(reason, TimeoutError):
            return True
        text = str(reason or exc).lower()
        return any(
            needle in text
            for needle in (
                "connection reset",
                "errno 104",
                "timed out",
                "temporary failure",
                "broken pipe",
                "connection aborted",
                "network is unreachable",
            )
        )
    text = str(exc).lower()
    return "connection reset" in text or "errno 104" in text


def _api(
    token: str,
    method: str,
    *,
    body: bytes | None = None,
    content_type: str | None = None,
    attempts: int = 4,
) -> dict:
    url = f"https://api.telegram.org/bot{token}/{method}"
    headers = {}
    if content_type:
        headers["Content-Type"] = content_type
    last_err: BaseException | None = None
    tries = max(1, int(attempts))
    for attempt in range(tries):
        req = urllib.request.Request(url, data=body, headers=headers, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=70) as resp:
                data = json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as e:
            # Telegram returns JSON error bodies with HTTP 400; surface the description
            # instead of the opaque "HTTP Error 400: Bad Request" from urllib.
            raw = ""
            try:
                raw = e.read().decode("utf-8", errors="replace")
                data = json.loads(raw) if raw else {}
            except Exception:
                data = {}
            if isinstance(data, dict) and data.get("description"):
                raise RuntimeError(f"telegram {method} failed: {data}") from e
            raise RuntimeError(
                f"telegram {method} failed: HTTP {e.code} {data or raw or e.reason}"
            ) from e
        except (urllib.error.URLError, TimeoutError, ConnectionError, OSError) as e:
            last_err = e
            if attempt + 1 >= tries or not _is_transient_telegram_error(e):
                raise
            # 0.6s, 1.2s, 2.4s… — Telegram API blips (RST) are usually brief.
            time.sleep(0.6 * (2**attempt))
            continue
        if not isinstance(data, dict) or not data.get("ok"):
            raise RuntimeError(f"telegram {method} failed: {data}")
        return data
    assert last_err is not None
    raise last_err


def _json_call(token: str, method: str, payload: dict) -> dict:
    body = json.dumps(payload).encode("utf-8")
    return _api(token, method, body=body, content_type="application/json")


def _welcome_sticker_id(token: str) -> str:
    """One Premium sticker from Hot Cherry, unless STORE_BOT_WELCOME_STICKER is set."""
    override = (os.environ.get("STORE_BOT_WELCOME_STICKER") or "").strip()
    if override.lower() in ("0", "off", "false", "none"):
        return ""
    if override:
        return override
    try:
        data = _json_call(token, "getStickerSet", {"name": "HotCherry"})
    except (urllib.error.URLError, RuntimeError, TimeoutError, TypeError, ValueError) as exc:
        print(f"premium sticker lookup failed: {exc}", flush=True)
        return ""
    stickers = ((data.get("result") or {}).get("stickers") or []) if isinstance(data, dict) else []
    for sticker in stickers:
        if isinstance(sticker, dict) and sticker.get("premium_animation") and sticker.get("file_id"):
            return str(sticker["file_id"])
    return ""


def _multipart(
    fields: dict[str, str],
    file_field: str,
    filename: str,
    data: bytes,
    extra_files: list[tuple[str, str, bytes]] | None = None,
) -> tuple[bytes, str]:
    boundary = uuid.uuid4().hex
    chunks: list[bytes] = []
    for key, value in fields.items():
        chunks.append(
            (
                f"--{boundary}\r\n"
                f'Content-Disposition: form-data; name="{key}"\r\n\r\n'
                f"{value}\r\n"
            ).encode()
        )
    chunks.append(
        (
            f"--{boundary}\r\n"
            f'Content-Disposition: form-data; name="{file_field}"; filename="{filename}"\r\n'
            f"Content-Type: application/octet-stream\r\n\r\n"
        ).encode()
        + data
        + b"\r\n"
    )
    for name, extra_name, extra_data in extra_files or []:
        chunks.append(
            (
                f"--{boundary}\r\n"
                f'Content-Disposition: form-data; name="{name}"; filename="{extra_name}"\r\n'
                f"Content-Type: image/jpeg\r\n\r\n"
            ).encode()
            + extra_data
            + b"\r\n"
        )
    chunks.append(f"--{boundary}--\r\n".encode())
    return b"".join(chunks), f"multipart/form-data; boundary={boundary}"


_TG_EMOJI_RE = re.compile(r'<tg-emoji emoji-id="\d+">(.*?)</tg-emoji>')


def _plain_markup(markup: dict | None) -> dict | None:
    if not isinstance(markup, dict):
        return markup
    rows = markup.get("inline_keyboard")
    if not isinstance(rows, list):
        return markup
    plain_rows = []
    for row in rows:
        if not isinstance(row, list):
            continue
        plain_row = []
        for button in row:
            if not isinstance(button, dict):
                continue
            clean = {
                key: value
                for key, value in button.items()
                if key not in ("icon_custom_emoji_id", "style")
            }
            plain_row.append(clean)
        plain_rows.append(plain_row)
    return {"inline_keyboard": plain_rows}


def _plain_outgoing(msg: Outgoing) -> Outgoing:
    text = _TG_EMOJI_RE.sub(r"\1", msg.text or "")
    return Outgoing(
        msg.chat_id,
        text,
        delete_message_id=msg.delete_message_id,
        document=msg.document,
        photo=msg.photo,
        thumb=msg.thumb,
        copy_from_chat_id=msg.copy_from_chat_id,
        copy_message_id=msg.copy_message_id,
        parse_mode=msg.parse_mode,
        reply_markup=_plain_markup(msg.reply_markup),
        edit_message_id=msg.edit_message_id,
        edit_caption=msg.edit_caption,
        sticker=msg.sticker,
    )


def _premium_rejected(err: str) -> bool:
    low = err.lower()
    return any(
        needle in low
        for needle in (
            "custom emoji",
            "can't parse entities",
            "unsupported",
            "icon_custom_emoji",
            "button_type_invalid",
        )
    )


def emit_telegram(token: str, msg: Outgoing) -> int | None:
    """Send/edit/delete a Telegram message. Returns message_id when available.

    Returns ``-1`` when Telegram rejects custom emoji so the caller can retry
    with a unicode fallback.
    """
    try:
        return _emit_telegram(token, msg)
    except RuntimeError as exc:
        if msg.sticker or not _premium_rejected(str(exc)):
            raise
        if "<tg-emoji" not in (msg.text or "") and not _markup_has_premium(msg.reply_markup):
            raise
        return _emit_telegram(token, _plain_outgoing(msg))


def _markup_has_premium(markup: dict | None) -> bool:
    if not isinstance(markup, dict):
        return False
    for row in markup.get("inline_keyboard") or []:
        if not isinstance(row, list):
            continue
        for button in row:
            if isinstance(button, dict) and (
                button.get("icon_custom_emoji_id") or button.get("style")
            ):
                return True
    return False


def _emit_telegram(token: str, msg: Outgoing) -> int | None:
    if msg.callback_query_id and msg.callback_alert:
        _json_call(token, "answerCallbackQuery", {
            "callback_query_id": msg.callback_query_id,
            "text": msg.callback_alert[:200],
            "show_alert": True,
        })
        return None
    if msg.delete_message_id:
        try:
            _json_call(token, "deleteMessage", {
                "chat_id": msg.chat_id,
                "message_id": msg.delete_message_id,
            })
        except (urllib.error.URLError, RuntimeError, TimeoutError):
            pass
        if (
            not msg.text
            and msg.document is None
            and msg.photo is None
            and not msg.copy_message_id
            and not msg.sticker
        ):
            return None
    if msg.sticker:
        data = _json_call(token, "sendSticker", {
            "chat_id": msg.chat_id,
            "sticker": msg.sticker,
        })
        result = data.get("result") if isinstance(data, dict) else None
        if isinstance(result, dict) and result.get("message_id"):
            return int(result["message_id"])
        return None
    # Premium user uploaded to staging channel → bot copies the document card.
    if msg.copy_from_chat_id is not None and msg.copy_message_id:
        payload: dict = {
            "chat_id": msg.chat_id,
            "from_chat_id": msg.copy_from_chat_id,
            "message_id": int(msg.copy_message_id),
        }
        if msg.text:
            payload["caption"] = msg.text[:1024]
        if msg.parse_mode:
            payload["parse_mode"] = msg.parse_mode
        if msg.reply_markup:
            payload["reply_markup"] = msg.reply_markup
        data = _json_call(token, "copyMessage", payload)
        result = data.get("result") if isinstance(data, dict) else None
        if isinstance(result, dict) and result.get("message_id"):
            return int(result["message_id"])
        return None
    if msg.photo and msg.photo.is_file():
        fields = {
            "chat_id": str(msg.chat_id),
            "caption": (msg.text or "")[:1024],
        }
        if msg.parse_mode:
            fields["parse_mode"] = msg.parse_mode
        raw = msg.photo.read_bytes()
        body, ctype = _multipart(
            fields,
            "photo",
            msg.photo.name or "icon.jpg",
            raw,
        )
        data = _api(token, "sendPhoto", body=body, content_type=ctype)
        result = data.get("result") if isinstance(data, dict) else None
        if isinstance(result, dict) and result.get("message_id"):
            return int(result["message_id"])
        return None
    if msg.document and msg.document.is_file():
        size = msg.document.stat().st_size
        if size > 49 * 1024 * 1024:
            _json_call(token, "sendMessage", {
                "chat_id": msg.chat_id,
                "text": (
                    "IPA is over Telegram Bot API’s 50 MB limit. "
                    "Configure Premium channel upload "
                    "(STORE_BOT_TG_API_ID/HASH + STORE_BOT_TG_CHANNEL + "
                    "scripts/tg_premium_login.py)."
                ),
            })
            return None
        fields = {
            "chat_id": str(msg.chat_id),
            "caption": (msg.text or msg.document.name)[:900],
        }
        if msg.parse_mode:
            fields["parse_mode"] = msg.parse_mode
        if msg.reply_markup:
            fields["reply_markup"] = json.dumps(msg.reply_markup)
        raw = msg.document.read_bytes()
        extra_files = []
        if msg.thumb and msg.thumb.is_file():
            from delvek_boot.tg_user_send import document_thumb

            thumb_path = document_thumb(msg.thumb)
            if thumb_path and thumb_path.is_file():
                fields["thumb"] = "attach://thumb"
                extra_files.append(("thumb", "thumb.jpg", thumb_path.read_bytes()))
        body, ctype = _multipart(
            fields,
            "document",
            msg.document.name,
            raw,
            extra_files=extra_files,
        )
        data = _api(token, "sendDocument", body=body, content_type=ctype)
        result = data.get("result") if isinstance(data, dict) else None
        if isinstance(result, dict) and result.get("message_id"):
            return int(result["message_id"])
        return None
    if msg.edit_caption and msg.edit_message_id:
        payload = {
            "chat_id": msg.chat_id,
            "message_id": int(msg.edit_message_id),
            "caption": (msg.text or "")[:1024],
        }
        if msg.parse_mode:
            payload["parse_mode"] = msg.parse_mode
        if msg.reply_markup:
            payload["reply_markup"] = msg.reply_markup
        for attempt in range(4):
            try:
                _json_call(token, "editMessageCaption", payload)
                break
            except RuntimeError as e:
                err = str(e)
                if "message is not modified" in err.lower():
                    break
                wait = 0
                if "retry after" in err.lower():
                    tail = err.lower().split("retry after", 1)[-1]
                    digits = ""
                    for ch in tail:
                        if ch.isdigit():
                            digits += ch
                        elif digits:
                            break
                    wait = int(digits or "6")
                if wait and attempt < 3:
                    time.sleep(wait + 1)
                    continue
                print(f"channel caption edit failed: {e}", flush=True)
                break
        return int(msg.edit_message_id)
    if msg.text:
        payload = {
            "chat_id": msg.chat_id,
            "text": msg.text[:4000],
        }
        if msg.parse_mode:
            payload["parse_mode"] = msg.parse_mode
        if msg.reply_markup:
            payload["reply_markup"] = msg.reply_markup
        method = "editMessageText" if msg.edit_message_id else "sendMessage"
        if msg.edit_message_id:
            payload["message_id"] = int(msg.edit_message_id)
        try:
            data = _json_call(token, method, payload)
        except RuntimeError as e:
            err = str(e).lower()
            if "message is not modified" in err:
                return msg.edit_message_id
            if _premium_rejected(err):
                raise
            if msg.edit_message_id and (
                "message to edit not found" in err or "message can't be edited" in err
            ):
                payload.pop("message_id", None)
                data = _json_call(token, "sendMessage", payload)
            else:
                raise
        result = data.get("result") if isinstance(data, dict) else None
        if isinstance(result, dict) and result.get("message_id"):
            return int(result["message_id"])
        if msg.edit_message_id:
            return int(msg.edit_message_id)
        return None
    return None


def _ingest_channel_ipa(token: str, post: dict, root: Path) -> None:
    """Save channel IPA documents into STORE_BOT_INGEST_DIR for the website."""
    from delvek_boot.channel_site import enqueue_channel_post

    enqueue_channel_post(token, post, root)


def main() -> int:
    token = (os.environ.get("STORE_BOT_TOKEN") or os.environ.get("TELEGRAM_BOT_TOKEN") or "").strip()
    if not token or ":" not in token:
        print("Set STORE_BOT_TOKEN to the Telegram bot token.", file=sys.stderr)
        return 2
    root = Path(os.environ.get("STORE_BOT_DIR") or (Path.home() / ".delvek-store-bot"))
    root.mkdir(parents=True, exist_ok=True)
    os.environ.setdefault("STORE_BOT_DIR", str(root))
    book = SessionBook(root / "sessions")
    bot = StoreBot(
        book,
        lambda msg: emit_telegram(token, msg),
        out_dir=root / "out",
        public_base=os.environ.get("STORE_BOT_PUBLIC_BASE") or "",
        data_root=root,
    )
    bot.welcome_sticker = _welcome_sticker_id(token)
    offset = 0
    from delvek_boot import ipadecrypt_fetch  # noqa: WPS433
    from delvek_boot import ipatool_fetch  # noqa: WPS433
    from delvek_boot import phone_decrypt  # noqa: WPS433

    backend = (os.environ.get("STORE_BOT_STORE_BACKEND") or "ipatool").strip().lower()
    ipa = ipatool_fetch.ipatool_bin() or "(missing — run scripts/install_ipatool.sh)"
    dec = ipadecrypt_fetch.ipadecrypt_bin() or "(missing — run scripts/install_ipadecrypt.sh)"
    mode = ipadecrypt_fetch.decrypt_mode()
    ready = ipadecrypt_fetch.credentials_ready(root)
    phone = phone_decrypt.as_code() or "(set STORE_BOT_AS_CODE)"
    api_base = phone_decrypt.decrypt_api_base()
    premium = tg_user_send.available(root)
    print(
        f"store bot listening (sessions in {book.root}; backend={backend}; "
        f"ipatool={ipa}; decrypt={mode}; phone={phone}; api={api_base}; "
        f"ipadecrypt={dec}; mint_ready={ready}; "
        f"channel_card={'yes' if premium else 'no'} channel="
        f"{tg_user_send.channel_ref() or '-'} max_attach_mb="
        f"{tg_user_send.max_attach_bytes(root) // (1024 * 1024)})",
        flush=True,
    )
    from delvek_boot import channel_site  # noqa: WPS433
    from delvek_boot import web_channel_upload  # noqa: WPS433

    channel_site.start_background(bot_root=root)
    web_channel_upload.start_background(root=root, token=token)
    from delvek_boot import patch_help  # noqa: WPS433

    patch_help.start_sync(token=token, bot_root=root)

    def _edit_app_post_buttons(chat_id, message_id, keyboard) -> None:
        payload = {
            "chat_id": chat_id,
            "message_id": int(message_id),
            "reply_markup": keyboard,
        }
        try:
            _json_call(token, "editMessageReplyMarkup", payload)
        except RuntimeError as exc:
            if not _premium_rejected(str(exc)):
                if "message is not modified" in str(exc).lower():
                    return
                raise
            payload["reply_markup"] = _plain_markup(keyboard)
            _json_call(token, "editMessageReplyMarkup", payload)

    threading.Thread(
        target=patch_help.refresh_app_post_buttons,
        kwargs={"bot_root": root, "edit_markup": _edit_app_post_buttons},
        name="patch-help-buttons",
        daemon=True,
    ).start()
    try:
        recovered = phone_decrypt.recover_ready_pulls(
            progress=lambda msg: print(msg, flush=True)
        )
        if recovered:
            print(f"recovered {len(recovered)} VPS pull(s) after restart", flush=True)
    except Exception as e:
        print(f"pull recovery skipped: {e}", flush=True)
    identity_ready = False
    for attempt in range(1, 6):
        try:
            me = _json_call(token, "getMe", {})
            result = me.get("result") if isinstance(me, dict) else {}
            if isinstance(result, dict):
                bot_stats.set_bot_identity(
                    bot_id=int(result.get("id") or 0) or None,
                    username=str(result.get("username") or "") or None,
                    first_name=str(result.get("first_name") or "") or None,
                    root=root,
                )
                identity_ready = True
                print(
                    f"store bot @{result.get('username') or '?'} id={result.get('id')}",
                    flush=True,
                )
                try:
                    _json_call(token, "setMyCommands", {"commands": [
                        {"command": "start", "description": "Show how to decrypt an app"},
                        {"command": "tv", "description": "Decrypt the tvOS build"},
                        {"command": "vision", "description": "Decrypt the visionOS build"},
                        {"command": "ipad", "description": "Decrypt the iPadOS build"},
                        {"command": "watch", "description": "Decrypt the watchOS build"},
                        {"command": "tf", "description": "Decrypt a TestFlight beta"},
                        {"command": "quota", "description": "Show remaining decrypts"},
                    ]})
                except (urllib.error.URLError, RuntimeError, TimeoutError) as e:
                    print(f"setMyCommands: {e}", flush=True)
                break
        except (urllib.error.URLError, RuntimeError, TimeoutError, TypeError, ValueError) as e:
            print(f"telegram getMe ({attempt}/5): {e}", flush=True)
            time.sleep(min(8, attempt * 1.5))
    while True:
        try:
            data = _json_call(token, "getUpdates", {
                "timeout": 50,
                "offset": offset,
                "allowed_updates": ["message", "edited_message", "callback_query", "channel_post", "edited_channel_post", "inline_query"],
            })
            bot_stats.mark_poll(root)
            if not identity_ready:
                try:
                    me = _json_call(token, "getMe", {})
                    result = me.get("result") if isinstance(me, dict) else {}
                    if isinstance(result, dict):
                        bot_stats.set_bot_identity(
                            bot_id=int(result.get("id") or 0) or None,
                            username=str(result.get("username") or "") or None,
                            first_name=str(result.get("first_name") or "") or None,
                            root=root,
                        )
                        identity_ready = True
                except (urllib.error.URLError, RuntimeError, TimeoutError, TypeError, ValueError):
                    pass
        except (urllib.error.URLError, RuntimeError, TimeoutError) as e:
            print(f"telegram poll: {e}", flush=True)
            continue
        for update in data.get("result") or []:
            if not isinstance(update, dict):
                continue
            offset = int(update.get("update_id") or offset) + 1
            # Channel IPA posts → optional website ingest (FairDump Decrypted).
            channel_post = update.get("channel_post") or update.get("edited_channel_post")
            if isinstance(channel_post, dict):
                try:
                    _ingest_channel_ipa(token, channel_post, root)
                except Exception as e:
                    print(f"channel ingest: {e}", flush=True)
                continue
            inline = update.get("inline_query")
            if isinstance(inline, dict):
                query = str(inline.get("query") or "").strip()
                inline_id = str(inline.get("id") or "")
                results = []
                if query:
                    from delvek_boot.tgstore import inline_start_payload, platform_from_text, resolve_store_adam
                    platform = platform_from_text(query)
                    lookup = query
                    for prefix in ("tv ", "vision ", "/tv ", "/vision "):
                        if lookup.lower().startswith(prefix):
                            lookup = lookup[len(prefix):].strip()
                            break
                    adam = ""
                    try:
                        adam = resolve_store_adam(lookup)
                    except Exception:
                        adam = ""
                    if adam:
                        label = {"appletv": "tvOS", "visionos": "visionOS"}.get(platform, "iOS")
                        payload = inline_start_payload(adam, platform)
                        results.append({
                            "type": "article",
                            "id": f"{platform}-{adam}"[:64],
                            "title": f"Decrypt {label} build",
                            "description": lookup[:120],
                            "input_message_content": {
                                "message_text": f"Pick a {label} version in @FairDumpBot:\n{lookup}"
                            },
                            "reply_markup": {
                                "inline_keyboard": [[{
                                    "text": "Choose version",
                                    "url": f"https://t.me/FairDumpBot?start={payload}",
                                }]]
                            },
                        })
                if inline_id:
                    try:
                        _json_call(token, "answerInlineQuery", {
                            "inline_query_id": inline_id,
                            "results": results,
                            "cache_time": 5,
                            "is_personal": True,
                        })
                    except (urllib.error.URLError, RuntimeError, TimeoutError) as e:
                        print(f"inline query: {e}", flush=True)
                continue
            callback = update.get("callback_query")
            if isinstance(callback, dict):
                message = callback.get("message") or {}
                chat = message.get("chat") if isinstance(message, dict) else {}
                if not isinstance(chat, dict):
                    chat = {}
                sender = callback.get("from") or {}
                chat_id = chat.get("id")
                if chat_id is None:
                    continue
                cq_id = str(callback.get("id") or "")
                if cq_id and str(callback.get("data") or "") != "m:quota":
                    try:
                        _json_call(token, "answerCallbackQuery", {"callback_query_id": cq_id})
                    except (urllib.error.URLError, RuntimeError, TimeoutError):
                        pass
                bot.handle_callback(Incoming(
                    chat_id=int(chat_id),
                    message_id=int(message.get("message_id") or 0) if isinstance(message, dict) else 0,
                    text="",
                    username=str(sender.get("username") or ""),
                    first_name=str(sender.get("first_name") or ""),
                    last_name=str(sender.get("last_name") or ""),
                    user_id=int(sender.get("id") or chat_id),
                    callback_query_id=cq_id,
                    callback_data=str(callback.get("data") or ""),
                ))
                continue
            message = update.get("message") or update.get("edited_message") or {}
            if not isinstance(message, dict):
                continue
            chat = message.get("chat") or {}
            sender = message.get("from") or {}
            chat_id = chat.get("id")
            text = message.get("text") or ""
            if chat_id is None or not str(text).strip():
                continue
            bot.handle(Incoming(
                chat_id=int(chat_id),
                message_id=int(message.get("message_id") or 0),
                text=str(text),
                username=str(sender.get("username") or chat.get("username") or ""),
                first_name=str(sender.get("first_name") or chat.get("first_name") or ""),
                last_name=str(sender.get("last_name") or chat.get("last_name") or ""),
                user_id=int(sender.get("id") or chat_id),
            ))


if __name__ == "__main__":
    raise SystemExit(main())
