"""Parallel Telethon upload (multi-connection SaveBigFilePart).

Stock ``client.send_file`` uploads 512 KiB parts one-by-one on a single
connection. For 100–350 MB IPAs that is the long pole after decrypt.
This opens several MTProto senders on the same auth key and ships parts
concurrently — same approach as FastTelethon / mautrix-telegram.
"""

from __future__ import annotations

import asyncio
import os
import random
from pathlib import Path
from typing import Callable

ProgressFn = Callable[[str], None]

_PART = 512 * 1024
_DEFAULT_WORKERS = 8


def upload_workers() -> int:
    raw = (os.environ.get("STORE_BOT_TG_UPLOAD_WORKERS") or "").strip()
    try:
        n = int(raw) if raw else _DEFAULT_WORKERS
    except ValueError:
        n = _DEFAULT_WORKERS
    return max(1, min(16, n))


async def upload_file_parallel(
    client,
    path: Path,
    *,
    workers: int | None = None,
    progress: ProgressFn | None = None,
):
    """Return ``InputFile`` / ``InputFileBig`` after parallel part upload.

    Falls back to ``client.upload_file`` when the file is small or when
    opening extra senders fails.
    """
    from telethon.errors import FloodWaitError
    from telethon.tl.functions.upload import SaveBigFilePartRequest, SaveFilePartRequest
    from telethon.tl.types import InputFile, InputFileBig

    path = Path(path)
    size = path.stat().st_size
    name = path.name
    n_workers = workers if workers is not None else upload_workers()

    # Small files: Telethon's own path is fine (and needs MD5).
    if size <= 10 * 1024 * 1024 or n_workers <= 1:
        return await client.upload_file(str(path), part_size_kb=512, file_name=name)

    part_count = (size + _PART - 1) // _PART
    file_id = random.getrandbits(63)
    senders = []
    fd = -1

    try:
        dc = await client._get_dc(client.session.dc_id)  # type: ignore[attr-defined]
    except Exception:
        return await client.upload_file(str(path), part_size_kb=512, file_name=name)

    try:
        from telethon.network import MTProtoSender

        Conn = client._connection  # type: ignore[attr-defined]
        for _ in range(n_workers):
            sender = MTProtoSender(client.session.auth_key, loggers=client._log)
            conn = Conn(
                dc.ip_address,
                dc.port,
                dc.id,
                loggers=client._log,
                proxy=client._proxy,
            )
            await sender.connect(conn)
            senders.append(sender)
    except Exception:
        for s in senders:
            try:
                await s.disconnect()
            except Exception:
                pass
        return await client.upload_file(str(path), part_size_kb=512, file_name=name)

    if progress:
        progress(
            f"Telegram upload {size // (1024 * 1024)} MB · {n_workers} connections…"
        )

    queue: asyncio.Queue[int | None] = asyncio.Queue()
    for i in range(part_count):
        queue.put_nowait(i)
    for _ in senders:
        queue.put_nowait(None)  # sentinel per worker

    done = 0
    done_lock = asyncio.Lock()
    fd = os.open(str(path), os.O_RDONLY)

    async def worker(sender) -> None:
        nonlocal done
        while True:
            idx = await queue.get()
            if idx is None:
                return
            offset = idx * _PART
            length = min(_PART, size - offset)
            chunk = os.pread(fd, length, offset)
            last_err: Exception | None = None
            for attempt in range(6):
                try:
                    if size > 10 * 1024 * 1024:
                        req = SaveBigFilePartRequest(file_id, idx, part_count, chunk)
                    else:
                        req = SaveFilePartRequest(file_id, idx, chunk)
                    ok = await sender.send(req)
                    if ok is False:
                        raise RuntimeError(f"SaveBigFilePart returned false for part {idx}")
                    break
                except FloodWaitError as e:
                    last_err = e
                    await asyncio.sleep(int(getattr(e, "seconds", 1) or 1) + 1)
                except Exception as e:
                    last_err = e
                    await asyncio.sleep(min(8.0, 0.5 * (2**attempt)))
            else:
                raise RuntimeError(f"upload part {idx}/{part_count} failed: {last_err}")
            async with done_lock:
                done += 1
                if progress and (done == part_count or done % max(1, part_count // 10) == 0):
                    pct = int(done * 100 / part_count)
                    progress(f"Telegram upload {pct}%")

    try:
        await asyncio.gather(*(worker(s) for s in senders))
    finally:
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass
        for s in senders:
            try:
                await s.disconnect()
            except Exception:
                pass

    if size > 10 * 1024 * 1024:
        return InputFileBig(file_id, part_count, name)
    import hashlib

    digest = hashlib.md5(path.read_bytes()).hexdigest()
    return InputFile(file_id, part_count, name, digest)
