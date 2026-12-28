import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import device
from evidence import android_failed_frames, expected, ios_failure_kind, require_fresh


class EvidenceTests(unittest.TestCase):
    def test_ios_diagnostics_never_include_asserted_values(self):
        self.assertEqual(
            ios_failure_kind("XCTAssertFalse failed - private"), "XCTAssertFalse"
        )
        self.assertEqual(
            ios_failure_kind("XCTAssertEqual failed: private"), "XCTAssertEqual"
        )
        self.assertEqual(ios_failure_kind("XCTAssertUnlisted - private"), "XCTest")
        self.assertEqual(ios_failure_kind(None), "XCTest")

    def test_stale_evidence_does_not_count(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            result = folder / "test.xcresult"
            result.mkdir()
            files = folder / "attachments"
            files.mkdir()
            (folder / "card-deadline.png").write_bytes(b"old")
            source = files / "file.png"
            source.write_bytes(b"\x89PNG\r\n\x1a\n")
            entries = [
                {
                    "exportedFileName": source.name,
                    "suggestedHumanReadableName": "takt-card-blocked_0_abc.png",
                }
            ]
            (files / "manifest.json").write_text(json.dumps([{"attachments": entries}]))
            with patch.object(device, "run"):
                recent = device.extract_screenshots(result, folder)
            self.assertEqual(recent, {"card-blocked.png"})
            with self.assertRaisesRegex(RuntimeError, "card-deadline"):
                require_fresh(expected("ios", "card", "standard"), recent)

    def test_scenario_names_are_explicit(self):
        for platform in ("ios", "android"):
            self.assertIn("search-completed.png", expected(platform, "search", "large"))
            self.assertIn("task-author.png", expected(platform, "history", "standard"))
        with self.assertRaises(ValueError):
            expected("android", "unknown", "standard")

    def test_failures_hide_messages_and_keep_app_frames(self):
        error = "some private value\n" + "at (Http1ExchangeCodec.kt:210)\n" * 10
        error += "at (TaktApi.kt:342)\nat (HistoryTest.kt:18)"
        self.assertEqual(
            android_failed_frames(error),
            "TaktApi.kt:342, HistoryTest.kt:18, Http1ExchangeCodec.kt:210",
        )
