#!/usr/bin/env python3
"""Website decrypts should land in the same Telegram channel as bot decrypts."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from delvek_boot import channel_cache
from delvek_boot import web_channel_upload


class WebChannelUploadTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.db = self.root / "licenses.json"
        self.artifacts = self.root / "artifacts"
        self.artifacts.mkdir()
        self.job_id = "job_webchannel1"
        (self.artifacts / f"{self.job_id}.ipa").write_bytes(b"PK" + b"\0" * 80)
        self.db.write_text(json.dumps({
            "jobs": {
                self.job_id: {
                    "id": self.job_id,
                    "source": "web",
                    "status": "completed",
                    "createdAt": "2026-12-21T09:00:00Z",
                    "updatedAt": "2026-12-21T09:02:00Z",
                    "meta": {
                        "web": True,
                        "adamId": "544007664",
                        "trackName": "YouTube",
                        "versionString": "19.1",
                        "bundleId": "com.google.ios.youtube",
                        "platform": "iphone",
                        "fileName": "YouTube.ipa",
                    },
                }
            }
        }))

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_pending_lists_completed_web_decrypt(self) -> None:
        rows = web_channel_upload.pending_web_jobs(self.db, self.artifacts)
        self.assertEqual([row["id"] for row in rows], [self.job_id])

    def test_cached_version_is_not_uploaded_again(self) -> None:
        channel_cache.store(
            adam="544007664",
            version="19.1",
            channel_id=-1001,
            message_id=44,
            root=self.root,
        )
        with mock.patch.object(web_channel_upload, "_artifacts_dir", return_value=self.artifacts), mock.patch.object(
            web_channel_upload.tg_user_send, "upload_to_channel"
        ) as upload:
            result = web_channel_upload.upload_one(
                json.loads(self.db.read_text())["jobs"][self.job_id],
                root=self.root,
            )
        upload.assert_not_called()
        self.assertEqual(result["status"], "cached")
        self.assertEqual(result["messageId"], 44)

    def test_deleted_channel_post_is_uploaded_again(self) -> None:
        channel_cache.store(
            adam="544007664",
            version="19.1",
            channel_id=-1001,
            message_id=44,
            root=self.root,
        )
        job = json.loads(self.db.read_text())["jobs"][self.job_id]
        with mock.patch.object(web_channel_upload, "_artifacts_dir", return_value=self.artifacts), mock.patch.object(
            web_channel_upload.tg_user_send, "channel_message_present", return_value=False
        ), mock.patch.object(
            web_channel_upload.tg_user_send, "available", return_value=True
        ), mock.patch.object(
            web_channel_upload.tg_user_send, "max_attach_bytes", return_value=10_000_000
        ), mock.patch.object(
            web_channel_upload.tg_user_send, "upload_to_channel", return_value=(-1004317220426, 91)
        ) as upload, mock.patch.object(web_channel_upload, "_paint"):
            result = web_channel_upload.upload_one(job, root=self.root, token="1:token")
        upload.assert_called_once()
        self.assertEqual(result["status"], "uploaded")
        self.assertEqual(result["messageId"], 91)
        cached = channel_cache.lookup("544007664", "19.1", root=self.root)
        self.assertIsNotNone(cached)
        self.assertEqual(cached["messageId"], 91)

    def test_new_web_decrypt_uploads_and_is_cached(self) -> None:
        job = json.loads(self.db.read_text())["jobs"][self.job_id]
        with mock.patch.object(web_channel_upload, "_artifacts_dir", return_value=self.artifacts), mock.patch.object(
            web_channel_upload.tg_user_send, "available", return_value=True
        ), mock.patch.object(
            web_channel_upload.tg_user_send, "max_attach_bytes", return_value=10_000_000
        ), mock.patch.object(
            web_channel_upload.tg_user_send, "upload_to_channel", return_value=(-1004317220426, 91)
        ) as upload, mock.patch.object(web_channel_upload, "_paint"):
            result = web_channel_upload.upload_one(job, root=self.root, token="1:token")
        upload.assert_called_once()
        self.assertEqual(result["status"], "uploaded")
        cached = channel_cache.lookup("544007664", "19.1", root=self.root)
        self.assertIsNotNone(cached)
        self.assertEqual(cached["messageId"], 91)
        self.assertIn("YouTube", upload.call_args.kwargs["display_name"])
        log_path = self.root / "decrypt-logs" / "jobwebchannel1.txt"
        self.assertTrue(log_path.is_file())
        self.assertIn("YouTube", log_path.read_text())

    def test_overlapping_uploads_post_once(self) -> None:
        import threading

        job = json.loads(self.db.read_text())["jobs"][self.job_id]
        started = threading.Event()
        release = threading.Event()
        calls = []

        def slow_upload(*_args, **_kwargs):
            calls.append(1)
            started.set()
            release.wait(2)
            return (-1004317220426, 91)

        results = []

        def run() -> None:
            results.append(web_channel_upload.upload_one(job, root=self.root, token="1:token"))

        with mock.patch.object(web_channel_upload, "_artifacts_dir", return_value=self.artifacts), mock.patch.object(
            web_channel_upload.tg_user_send, "available", return_value=True
        ), mock.patch.object(
            web_channel_upload.tg_user_send, "max_attach_bytes", return_value=10_000_000
        ), mock.patch.object(
            web_channel_upload.tg_user_send, "upload_to_channel", side_effect=slow_upload
        ), mock.patch.object(web_channel_upload, "_paint"):
            first = threading.Thread(target=run)
            second = threading.Thread(target=run)
            first.start()
            self.assertTrue(started.wait(2))
            second.start()
            release.set()
            first.join(3)
            second.join(3)
        self.assertEqual(len(calls), 1)
        self.assertEqual(sorted(row["status"] for row in results), ["cached", "uploaded"])

    def test_upload_lock_blocks_another_process(self) -> None:
        import subprocess
        import sys

        lock = channel_cache.upload_lock("1668705222", "0.9.88", root=self.root)
        lock.acquire()
        script = (
            "import fcntl, sys\n"
            "handle = open(sys.argv[1], 'a+')\n"
            "try:\n"
            "    fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)\n"
            "except BlockingIOError:\n"
            "    raise SystemExit(2)\n"
            "raise SystemExit(0)\n"
        )
        lock_path = channel_cache.cache_path(self.root).parent / "channel-upload-1668705222_0.9.88.lock"
        try:
            blocked = subprocess.run([sys.executable, "-c", script, str(lock_path)], check=False)
        finally:
            lock.release()
        self.assertEqual(blocked.returncode, 2)
        free = subprocess.run([sys.executable, "-c", script, str(lock_path)], check=False)
        self.assertEqual(free.returncode, 0)


if __name__ == "__main__":
    unittest.main()
