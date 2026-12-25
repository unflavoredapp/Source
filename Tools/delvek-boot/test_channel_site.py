#!/usr/bin/env python3
"""Channel IPAs should be published to the website library, including updates."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from delvek_boot import channel_site


class ChannelSiteTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.site = Path(self.tmp.name)
        self.source = self.site / "YouTube.ipa"
        self.source.write_bytes(b"PK" + b"\1" * 40)

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_staging_patched_ipa_is_not_kept_on_the_website(self) -> None:
        self.assertTrue(channel_site.is_staging_ipa("App-patched.ipa"))
        self.assertTrue(channel_site.is_staging_ipa("App-tweaked.ipa"))
        self.assertFalse(channel_site.is_staging_ipa("App-[FairDumpBot].ipa"))

    def test_publish_adds_channel_file_to_website(self) -> None:
        dest = channel_site.publish_file(
            chat_id="-1001",
            message_id=56,
            file_name="YouTube_v21.50.4-[FairDumpBot].ipa",
            source=self.source,
            caption="YouTube",
            date=100,
            site_root=self.site,
        )
        self.assertIsNotNone(dest)
        self.assertTrue(dest.is_file())
        apps = json.loads((self.site / "data" / "apps.json").read_text())["apps"]
        self.assertEqual(apps[0]["id"], "-1001_56")
        self.assertEqual(apps[0]["name"], "YouTube_v21.50.4-[FairDumpBot].ipa")
        self.assertEqual(apps[0]["source"], "telegram")

    def test_publish_stores_bundle_and_track_identity(self) -> None:
        channel_site.publish_file(
            chat_id="-1001",
            message_id=77,
            file_name="Nanny.ipa",
            source=self.source,
            caption="bundle caption",
            title="Nanny Network: Child Care Jobs",
            version="1.0.15",
            bundle_id="com.nanny-network.ios",
            track_id="6780954353",
            site_root=self.site,
        )
        apps = json.loads((self.site / "data" / "apps.json").read_text())["apps"]
        self.assertEqual(apps[0]["title"], "Nanny Network: Child Care Jobs")
        self.assertEqual(apps[0]["version"], "1.0.15")
        self.assertEqual(apps[0]["bundleId"], "com.nanny-network.ios")
        self.assertEqual(apps[0]["trackId"], 6780954353)

    def test_edited_channel_post_updates_caption_without_new_row(self) -> None:
        channel_site.publish_file(
            chat_id="-1001",
            message_id=56,
            file_name="YouTube.ipa",
            source=self.source,
            caption="old",
            site_root=self.site,
        )
        channel_site.publish_file(
            chat_id="-1001",
            message_id=56,
            file_name="YouTube.ipa",
            source=self.source,
            caption="YouTube updated",
            site_root=self.site,
        )
        apps = json.loads((self.site / "data" / "apps.json").read_text())["apps"]
        self.assertEqual(len(apps), 1)
        self.assertEqual(apps[0]["caption"], "YouTube updated")
        self.assertEqual(apps[0]["title"], "YouTube updated")

    def test_flat_caption_does_not_replace_the_app_name(self) -> None:
        channel_site.publish_file(
            chat_id="-1001",
            message_id=90,
            file_name="Text_Me_-_Phone_Call_Texting_v3.58.0-[FairDumpBot].ipa",
            source=self.source,
            title="Text Me - Phone Call Texting",
            version="3.58.0",
            bundle_id="com.textmeinc.textme2",
            site_root=self.site,
        )
        channel_site.publish_file(
            chat_id="-1001",
            message_id=90,
            file_name="Text_Me_-_Phone_Call_Texting_v3.58.0-[FairDumpBot].ipa",
            source=self.source,
            caption="Bundle ID: com.textmeinc.textme2\nVersion: 3.58.0\nPatched: no",
            site_root=self.site,
        )
        apps = json.loads((self.site / "data" / "apps.json").read_text())["apps"]
        self.assertEqual(apps[0]["title"], "Text Me - Phone Call Texting")
        self.assertEqual(apps[0]["bundleId"], "com.textmeinc.textme2")
        self.assertEqual(apps[0]["version"], "3.58.0")


if __name__ == "__main__":
    unittest.main()
