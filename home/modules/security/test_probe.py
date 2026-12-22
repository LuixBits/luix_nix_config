import errno
import hashlib
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import probe


class ProbeTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        self.downloads = root / "Downloads"
        self.downloads.mkdir()
        self.marker = root / "marker"
        self.enterContext(patch.object(probe, "MARKER", self.marker))
        self.enterContext(patch.object(probe.time, "sleep"))
        self.assertEqual(len(probe.EICAR), 68)
        self.assertEqual(hashlib.sha256(probe.EICAR).hexdigest(), probe.EICAR_SHA256)
        # Tests only write dummy bytes. The real probe needs a running clamonacc.
        fixture = b"0" * 68
        self.enterContext(patch.object(probe, "EICAR", fixture))
        self.enterContext(patch.object(probe, "EICAR_SHA256", hashlib.sha256(fixture).hexdigest()))

    def test_enforcement_after_watch_startup(self):
        read = probe.read_back
        samples = []

        def enforce(directory, name):
            value = read(directory, name)
            if value == probe.EICAR:
                samples.append(name)
                if len(samples) == 2:
                    self.marker.touch()
                    raise PermissionError(errno.EPERM, "blocked")
            return value

        with patch.object(probe, "read_back", side_effect=enforce):
            probe.probe(self.downloads)
        self.assertEqual(len(samples), 2)
        self.assertEqual(list(self.downloads.iterdir()), [])

    def test_stale_marker_or_readable_file_fails(self):
        self.marker.touch()
        blocked = PermissionError(errno.EPERM, "blocked")
        with patch.object(probe, "read_back", side_effect=[b"control", blocked]):
            with self.assertRaisesRegex(RuntimeError, "without a fresh"):
                probe.probe(self.downloads)
        with self.assertRaisesRegex(RuntimeError, "remained readable"):
            probe.probe(self.downloads)
        self.assertEqual(list(self.downloads.iterdir()), [])

    def test_denied_control_fails(self):
        with patch.object(probe, "read_back", side_effect=PermissionError(errno.EPERM, "blocked")):
            with self.assertRaises(PermissionError):
                probe.probe(self.downloads)
        self.assertEqual(list(self.downloads.iterdir()), [])

    def test_existing_file_and_symlink_are_preserved(self):
        existing = self.downloads / ".clamav-probe-known.txt"
        existing.write_bytes(b"original")
        with patch.object(probe.secrets, "token_hex", return_value="known"):
            with self.assertRaises(FileExistsError):
                probe.probe(self.downloads)
        self.assertEqual(existing.read_bytes(), b"original")
        link = self.downloads.parent / "link"
        link.symlink_to(self.downloads)
        with self.assertRaises(OSError):
            probe.probe(link)
        self.assertTrue(os.path.samefile(link, self.downloads))


if __name__ == "__main__":
    unittest.main()
