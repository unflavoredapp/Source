#!/usr/bin/env python3
"""Channel IPA host cache keyed by adam+version."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import channel_cache  # noqa: E402


class ChannelCacheTests(unittest.TestCase):
    def test_store_lookup_and_hits(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            channel_cache.store(
                adam="389801252",
                version="1.6.1",
                channel_id=-100123,
                message_id=42,
                display_name="StarDesk_v1.6.1-[XIPAgent].ipa",
                file_size=39_000_000,
                track_name="StarDesk",
                bundle_id="com.stardesk",
                root=root,
            )
            hit = channel_cache.lookup("389801252", "1.6.1", root=root)
            self.assertIsNotNone(hit)
            assert hit is not None
            self.assertEqual(hit["messageId"], 42)
            self.assertEqual(hit["channelId"], -100123)
            channel_cache.bump_hit("389801252", "1.6.1", root=root)
            again = channel_cache.lookup("389801252", "1.6.1", root=root)
            assert again is not None
            self.assertEqual(again["hits"], 1)
            self.assertIsNone(channel_cache.lookup("389801252", "9.9.9", root=root))
            by_message = channel_cache.row_for_message(42, root=root)
            self.assertIsNotNone(by_message)
            assert by_message is not None
            self.assertEqual(by_message["displayName"], "StarDesk_v1.6.1-[XIPAgent].ipa")

    def test_testflight_invites_do_not_share_a_digit_key(self) -> None:
        self.assertEqual(
            channel_cache.cache_key("tf-dkujmNW6", "TestFlight beta"),
            "tf-dkujmNW6|TestFlight beta",
        )
        self.assertNotEqual(
            channel_cache.cache_key("tf-dkujmNW6", "TestFlight beta"),
            channel_cache.cache_key("tf-CY6uMBDF", "TestFlight beta"),
        )
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            channel_cache.store(
                adam="tf-CY6uMBDF",
                version="TestFlight beta",
                channel_id=-100123,
                message_id=120,
                bundle_id="com.zerodivide.iris",
                root=root,
            )
            hit = channel_cache.lookup("tf-CY6uMBDF", "TestFlight beta", root=root)
            self.assertIsNotNone(hit)
            self.assertIsNone(channel_cache.lookup("tf-dkujmNW6", "TestFlight beta", root=root))
            self.assertTrue(channel_cache.drop("tf-CY6uMBDF", "TestFlight beta", root=root))
            self.assertIsNone(channel_cache.lookup("tf-CY6uMBDF", "TestFlight beta", root=root))


if __name__ == "__main__":
    unittest.main()
