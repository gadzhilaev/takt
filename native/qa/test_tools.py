"""Contract checks for the device harness and the Flutter inventory."""

import io
import json
import os
import re
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

import backend_tests
import check_structure
import device
import large_board


class BackendIsolationTests(unittest.TestCase):
    def test_refuses_a_directory_without_a_private_postgres_socket(self):
        with tempfile.TemporaryDirectory(prefix="takt-qa-", dir="/tmp") as name:
            folder = Path(name)
            (folder / "pg").mkdir()
            (folder / "pg/PG_VERSION").write_text("16")
            with patch("backend_tests.subprocess.run") as command:
                with self.assertRaises(RuntimeError):
                    backend_tests.run_tests(folder, device.ROOT / "backend")
                command.assert_not_called()


class InventoryTests(unittest.TestCase):
    def test_flutter_actions_have_unique_ids_and_sources(self):
        root = device.ROOT
        table = (root / "native/PARITY.md").read_text()
        rows = [row for row in table.splitlines() if re.match(r"^\| \d\d\.\d{3} ", row)]
        self.assertGreaterEqual(len(rows), 120)
        self.assertEqual(len({row.split()[1] for row in rows}), len(rows))
        for row in rows:
            columns = row.split("|")[1:-1]
            self.assertEqual(len(columns), 6, row)
            for status in columns[2:4]:
                self.assertIn(
                    status.strip(),
                    {"done", "partial", "todo", "blocked-tech", "blocked-user", "—"},
                )
            for source in re.findall(r"`([^`]+)`", columns[1]):
                if source != "docs/codex-native-plan.md":
                    self.assertTrue((root / source).is_file(), source)
        mobile = root / "mobile"
        for path in [
            *(mobile / "lib/features").rglob("*.dart"),
            *(mobile / "ios/Runner").rglob("*.swift"),
            *(mobile / "ios/TaktHomeWidget").rglob("*.swift"),
            *(mobile / "android/app/src/main").rglob("TaktWidget*.kt"),
        ]:
            self.assertIn(path.relative_to(root).as_posix(), table)

    def test_exact_source_limit(self):
        with tempfile.TemporaryDirectory() as work, redirect_stdout(io.StringIO()):
            root = Path(work)
            with (
                patch.object(check_structure, "NATIVE", root),
                patch.object(check_structure, "ROOTS", [(root, ("*.swift", "*.kt"))]),
            ):
                self.assertEqual(check_structure.main(), 1)
                source = root / "Screen.swift"
                source.write_text("// line\n" * 400)
                self.assertEqual(check_structure.main(), 0)
                (root / "Screen.kt").write_text("// line\n" * 401)
                self.assertEqual(check_structure.main(), 1)


class DatasetTests(unittest.TestCase):
    def test_seed_only_targets_own_disposable_socket(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work).resolve()
            with patch.object(Path, "cwd", return_value=folder):
                base = "postgresql+asyncpg:///qa?host=" + str(folder)
                with patch.dict(os.environ, DATABASE_URL=base):
                    self.assertFalse(large_board.local_socket())
                    (folder / "pg").mkdir()
                    (folder / "pg/PG_VERSION").write_text("16")
                    self.assertTrue(large_board.local_socket())
                    for dsn in (
                        "postgresql+asyncpg://localhost/qa",
                        "postgresql+asyncpg://example.com/qa?host=" + str(folder),
                        "postgresql+asyncpg:///qa?host=/tmp",
                        base + "&host=/tmp",
                    ):
                        os.environ["DATABASE_URL"] = dsn
                        self.assertFalse(large_board.local_socket())


class DeviceTests(unittest.TestCase):
    def test_ios_requires_named_booted_simulator(self):
        inventory = {
            "devices": {
                "runtime": [
                    {"name": "Other", "udid": "other"},
                    {"name": "Takt SE", "udid": "test"},
                ]
            }
        }
        with patch.object(device, "output", return_value=json.dumps(inventory)):
            device.require_takt_simulator("test")
            for udid in ("other", "unknown"):
                with self.assertRaises(ValueError):
                    device.require_takt_simulator(udid)

    def test_android_never_installs_on_phone_or_unrelated_avd(self):
        from argparse import Namespace

        with (
            patch.object(device, "output", return_value="Other\nOK"),
            patch.object(device, "run") as action,
        ):
            for serial in ("phone", "emulator-5554"):
                with self.assertRaises(ValueError):
                    device.android_ui(Namespace(device=serial), {})
            action.assert_not_called()


if __name__ == "__main__":
    unittest.main()
