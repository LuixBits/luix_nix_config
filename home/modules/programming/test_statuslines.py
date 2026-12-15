from pathlib import Path
import tempfile
import unittest

import tomlkit

from configure_statuslines import configure


class StatuslineTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.managed = Path(temporary.name) / "managed.toml"
        self.managed.write_text(
            'approvals_reviewer = "auto_review"\n[features]\ncomputer_use = false\nremote_control = false\n'
            '[shell_environment_policy]\nexclude = ["DISPLAY"]\n'
            '[tui]\nstatus_line = ["model-with-reasoning", "weekly-limit"]\n'
            '[tui.keymap.chat]\nedit_queued_message = ["alt-q", "shift-left", "alt-up"]\n'
        )

    def test_merge_preserves_models_comments_and_tui_settings(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            codex_path = root / "codex.toml"
            kimi_path = root / "kimi.toml"
            codex_path.write_text('''# Keep this comment
model = "keep-me"
approvals_reviewer = "user"
[features]
hooks = true
computer_use = true
[shell_environment_policy]
exclude = ["EXISTING"]
[tui]
status_line = [
  "current-dir",
]
status_line_use_colors = true
[tui.model_availability_nux]
"keep-me" = 2
[tui.keymap.chat]
edit_queued_message = "f8"
interrupt_turn = "f12"
[tui.keymap.global]
open_transcript = "ctrl-t"
[mcp_servers.example]
command = "example-server"
''')
            kimi_path.write_text('''# Keep the Kimi comment
theme = "dark"
[status_line]
items = ["model", "cwd"]
[notifications]
enabled = false
''')
            before = tomlkit.parse(codex_path.read_text()).unwrap()
            before_kimi = tomlkit.parse(kimi_path.read_text()).unwrap()
            configure(self.managed, codex_path, kimi_path, "/path with spaces/kimi")
            after_codex = tomlkit.parse(codex_path.read_text()).unwrap()
            before["approvals_reviewer"] = "auto_review"
            before["features"].update(computer_use=False, remote_control=False)
            before["shell_environment_policy"]["exclude"] = ["EXISTING", "DISPLAY"]
            before["tui"]["status_line"] = ["model-with-reasoning", "weekly-limit"]
            before["tui"]["keymap"]["chat"]["edit_queued_message"] = ["alt-q", "shift-left", "alt-up"]
            self.assertEqual(after_codex, before)
            before_kimi["status_line"]["command"] = "'/path with spaces/kimi'"
            self.assertEqual(tomlkit.parse(kimi_path.read_text()).unwrap(), before_kimi)
            self.assertIn("# Keep this comment", codex_path.read_text())
            self.assertIn("# Keep the Kimi comment", kimi_path.read_text())
            paths = (codex_path, kimi_path)
            for path in paths:
                self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            original = {path: (path.read_bytes(), path.stat().st_mtime_ns) for path in paths}
            configure(self.managed, codex_path, kimi_path, "/path with spaces/kimi")
            for path in paths:
                self.assertEqual(original[path], (path.read_bytes(), path.stat().st_mtime_ns))

    def test_new_settings_and_legacy_symlink(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            original = root / "store-config.toml"
            original.write_text('model = "keep-me"\n')
            original.chmod(0o444)
            codex_path, kimi_path = root / "codex.toml", root / "kimi.toml"
            codex_path.symlink_to(original)
            configure(self.managed, codex_path, kimi_path, "/kimi-statusline")
            self.assertFalse(codex_path.is_symlink())
            self.assertEqual(original.read_text(), 'model = "keep-me"\n')
            self.assertEqual(tomlkit.parse(codex_path.read_text())["model"], "keep-me")
            self.assertEqual(tomlkit.parse(codex_path.read_text())["tui"]["status_line"],
                             ["model-with-reasoning", "weekly-limit"])
            self.assertEqual(tomlkit.parse(codex_path.read_text())["tui"]["keymap"]["chat"]["edit_queued_message"],
                             ["alt-q", "shift-left", "alt-up"])
            self.assertEqual(tomlkit.parse(kimi_path.read_text())["status_line"]["command"], "/kimi-statusline")

    def test_changing_the_declaration_updates_the_live_config(self):
        codex = self.managed.parent / "config.toml"
        configure(self.managed, codex)
        self.assertIs(tomlkit.parse(codex.read_text())["features"]["computer_use"], False)
        self.managed.write_text('[features]\ncomputer_use = true\n')
        configure(self.managed, codex)
        self.assertIs(tomlkit.parse(codex.read_text())["features"]["computer_use"], True)

    def test_invalid_config_leaves_all_files_untouched(self):
        for invalid in ("codex", "kimi"):
            with self.subTest(invalid=invalid), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                codex_path, kimi_path = root / "codex.toml", root / "kimi.toml"
                codex_path.write_text("[invalid" if invalid == "codex" else "model = \"keep-me\"\n")
                kimi_path.write_text("[invalid" if invalid == "kimi" else "theme = \"dark\"\n")
                paths = (codex_path, kimi_path)
                before = tuple(path.read_bytes() for path in paths)
                with self.assertRaises(tomlkit.exceptions.ParseError):
                    configure(self.managed, codex_path, kimi_path, "/kimi-statusline")
                self.assertEqual(before, tuple(path.read_bytes() for path in paths))


if __name__ == "__main__":
    unittest.main()
