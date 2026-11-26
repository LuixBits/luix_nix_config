import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import os

spec = importlib.util.spec_from_file_location("browser_sessions", Path(__file__).with_name("browser-sessions.py"))
browser = importlib.util.module_from_spec(spec)
spec.loader.exec_module(browser)


class BrowserTests(unittest.TestCase):
    def test_service_urls_require_https_and_do_not_accept_credentials(self):
        url = "https://example.test/app?id=a&tenant=b#section"
        self.assertEqual(browser.service_url({"jira": url}, "jira"), url)
        for invalid in [None, "", "file:///tmp/page", "javascript:alert(1)", "http://example.test", "https://a:b@example.test", "https://example.test/a b"]:
            with self.assertRaises(ValueError):
                browser.service_url({"jira": invalid}, "jira")

    def test_each_service_uses_a_separate_persistent_profile_and_explicit_engine(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory)
            commands = [browser.command_prefix("/nix/agent-browser", "/nix/chromium", state, key) for key in browser.SERVICES]
            self.assertEqual(len({cmd[-1] for cmd in commands}), len(browser.SERVICES))
            for key, command in zip(browser.SERVICES, commands):
                self.assertEqual(command[command.index("--session") + 1], f"siga-{key}")
                self.assertEqual(command[command.index("--executable-path") + 1], "/nix/chromium")
                self.assertEqual(command[command.index("--engine") + 1], "chrome")
                self.assertEqual(Path(command[-1]), state / key / "profile")
            with self.assertRaises(ValueError):
                browser.command_prefix("agent-browser", "chromium", state, "../../personal")

    def test_existing_session_is_detected_without_navigating_or_launching_a_browser(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            root = home / ".agent-browser"
            root.mkdir()
            pidfile = root / "siga-jira.pid"
            with patch.object(browser.os, "kill") as kill:
                pidfile.write_text("31415")
                self.assertTrue(browser.session_alive("jira", {"TMPDIR": directory}, home))
                kill.assert_called_once_with(31415, 0)
                pidfile.write_text("-1")
                self.assertFalse(browser.session_alive("jira", {"TMPDIR": directory}, home))


if __name__ == "__main__":
    unittest.main()
