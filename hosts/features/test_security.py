"""Offline checks for the system scanner and its desktop handoff."""

import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "security"))
sys.path.insert(0, str(HERE.parents[1] / "home/modules/security"))

from security import __main__ as jobs
import antivirus
import publish


class TestSecurity(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        self.home = self.base / "home"
        self.home.mkdir()
        self.state = self.base / "state"
        self.state.mkdir()
        self.config = dict(user="test", versions={}, daily=[str(self.home)], weekly=[str(self.home)],
                           home=str(self.home), downloads=str(self.home / "Downloads"), probe="probe",
                           publish="publish", socket="dummy", vulnerabilities="vulnix", maxMiB={"daily": 1})
        self.report = jobs.Report()

    def test_traversal(self):
        (self.home / ".hidden").write_text("sample")
        (self.home / "bad\nname").write_text("sample")
        os.mkfifo(self.home / "pipe")
        (self.home / "escape").symlink_to(self.base)
        folder = self.home / "mounted"
        folder.mkdir()
        (folder / "private").write_text("must not scan")
        with (self.home / "large").open("wb") as file:
            file.truncate(2**21)
        scanner = antivirus.Scanner(self.config, self.report, Mock(pace=Mock(return_value="test")))
        scanner.mounts = {Path("/"): "ext4", folder: "nfs"}
        with patch.object(antivirus, "request", side_effect=["fd[1]: TEST FOUND", "fd[2]: OK"]) as send:
            scanner.run(self.config, "daily")
        self.assertEqual(send.call_count, 2)
        self.assertEqual(scanner.detections, 1)
        self.assertEqual(scanner.oversized, 1)
        self.assertEqual(scanner.skipped, 2)
        self.assertTrue((self.home / ".hidden").exists())
        self.assertIn("INCOMPLETE / CRITICAL", self.report.render()[0])

    def test_unavailable_engine_and_network_root(self):
        scanner = antivirus.Scanner(self.config, self.report, Mock(pace=Mock(return_value="test")))
        scanner.mounts = {self.base: "cifs"}
        scanner.run(self.config, "daily")
        self.assertEqual(self.report.errors, 1)
        scanner.mounts = {}
        (self.home / "one").write_text("data")
        with patch.object(antivirus, "request", side_effect=ConnectionRefusedError):
            self.report.check("clamd", lambda: scanner.run(self.config, "daily"))
        self.assertIn("transport failure", self.report.render()[1].decode())

    def test_weekly_continues_and_keeps_evidence(self):
        def desktop(_, args, timeout, data=None):
            if data:
                publish.publish(*args[-3:], data)
            return "probe result"

        old = os.umask(0o077)
        self.addCleanup(os.umask, old)
        with (patch.object(jobs, "as_user", desktop),
              patch.object(jobs, "vulnerabilities", side_effect=ValueError("invalid feed")),
              patch.object(jobs, "lynis", side_effect=RuntimeError("timeout")) as audit,
              patch.object(antivirus, "check") as av,
              contextlib.redirect_stdout(io.StringIO()) as journal):
            self.assertNotEqual(jobs.main(self.config, "weekly", self.state), 0)
        audit.assert_called_once()
        av.assert_called_once()
        original, = (self.state / "weekly").iterdir()
        copy = self.home / "Documents/Security-Reports/weekly" / original.name
        self.assertEqual(original.read_bytes(), copy.read_bytes())
        self.assertEqual(copy.stat().st_mode & 0o777, 0o600)
        self.assertEqual(original.stat().st_mode & 0o777, 0o600)
        self.assertIn("INCOMPLETE", original.read_text().splitlines()[0])
        self.assertIn(hashlib.sha256(copy.read_bytes()).hexdigest(), journal.getvalue())
        self.assertFalse((self.state / "lynis.json").exists())

    def test_publication_refuses_symlinks_and_overwrites(self):
        (self.home / "Documents").symlink_to(self.state)
        with self.assertRaises(OSError):
            publish.publish(self.home, "daily", "one", b"sample")
        self.assertFalse(any(self.state.iterdir()))
        (self.home / "Documents").unlink()
        publish.publish(self.home, "daily", "one", b"sample")
        with self.assertRaises(FileExistsError):
            publish.publish(self.home, "daily", "one", b"another")

    def test_history_rejects_partial_audits(self):
        last = self.state / "lynis.json"
        last.write_text(json.dumps(dict(date="previous", score=60, tests=99, ids=["OLD-1234"])))
        sample = ("warning[]=NEW-1234|sample|||\nsuggestion[]=NEW-2222|test|||\n"
                  "hardening_index=70\nlynis_tests_done=101\n")
        with self.assertRaises(ValueError):
            jobs.parse_lynis(sample, self.report, last)
        self.assertIsNone(self.report.baseline)
        jobs.parse_lynis(sample + "finish=true\n", self.report, last)
        _, data = self.report.render()
        self.assertIn(b"index +10, tests +2", data)
        self.assertIn(b"New IDs: NEW-1234, NEW-2222", data)
        self.assertIn(b"Resolved IDs: OLD-1234", data)

    def test_pacing_uses_daemon_cpu(self):
        with (patch.object(antivirus, "group_stats", side_effect=[(1, 8), (1.25, 9)]),
              patch.object(antivirus.time, "monotonic", side_effect=[0, .25, .25, .5]),
              patch.object(antivirus.time, "sleep") as sleep):
            stats = antivirus.Pacer(None, 50).pace()
        sleep.assert_called_once_with(.25)
        self.assertIn("50.0%", stats)


if __name__ == "__main__":
    unittest.main()
