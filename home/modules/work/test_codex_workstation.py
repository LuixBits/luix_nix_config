import ast
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from codex_workstation import POLICY_PAGE, check, installed_plugins, policy_document, sync_rules, weekly


class WorkstationRulesTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.home = Path(temporary.name)
        self.codex = self.home / ".codex"
        self.rules = self.codex / "rules"
        self.rules.mkdir(parents=True)
        self.defaults = self.rules / "default.rules"
        self.managed = self.rules / "siga-workstation-desktop.rules"
        target = self.home / "store/executable"
        target.parent.mkdir()
        target.touch()
        self.executable = self.home / "viewer"
        self.executable.symlink_to(target)
        self.policy = {
            "desktopRules": [{
                "executable": str(self.executable), "arguments": ["view"],
                "decision": "forbidden", "justification": "fixture",
            }],
            "retiredApprovals": {
                "prefixes": [["viewer", "view"]],
                "exact": [["docker", "compose"]],
                "interpreters": ["node"], "tempDirectories": ["/tmp/"], "scriptExtensions": [".mjs"],
            },
        }

    def test_sync_uses_declared_rules_and_preserves_other_approvals(self):
        keep = ('prefix_rule(pattern=["git", "diff"], decision="allow")\n'
                'prefix_rule(pattern=["node", "/tmp/example.mjs"], decision="prompt")\n')
        self.defaults.write_text(keep + 'prefix_rule(\n  pattern=["viewer", "view"],\n  decision="allow")\n'
                                 + 'prefix_rule(pattern=["node", "/tmp/old.mjs"], decision="allow")\n')
        sync_rules(self.codex, self.policy)
        self.assertEqual(self.defaults.read_text(), keep)
        call = ast.parse(self.managed.read_text()).body[0].value
        rule = {arg.arg: ast.literal_eval(arg.value) for arg in call.keywords}
        self.assertEqual(rule["decision"], "forbidden")
        self.assertEqual(rule["pattern"][1:], ["view"])
        self.assertEqual(set(rule["pattern"][0]),
                         {"viewer", str(self.executable), str(self.executable.resolve())})
        paths = (self.defaults, self.managed)
        before = [(p.read_bytes(), p.stat().st_mtime_ns) for p in paths]
        sync_rules(self.codex, self.policy)
        self.assertEqual(before, [(p.read_bytes(), p.stat().st_mtime_ns) for p in paths])
        self.assertFalse((self.codex / "config.toml").exists())

    def test_invalid_or_user_owned_rules_are_preserved(self):
        self.defaults.write_text("prefix_rule(\n")
        with self.assertRaises(SyntaxError):
            sync_rules(self.codex, self.policy)
        self.assertEqual(self.defaults.read_text(), "prefix_rule(\n")
        self.assertFalse(self.managed.exists())
        self.defaults.unlink()
        self.managed.write_text("# user rules\n")
        with self.assertRaises(ValueError):
            sync_rules(self.codex, self.policy)
        self.assertEqual(self.managed.read_text(), "# user rules\n")

    def test_compose_migration_removes_only_the_blanket_allow(self):
        keep = ('prefix_rule(pattern=["docker", "compose", "ps"], decision="allow")\n'
                'prefix_rule(pattern=["docker", "compose"], decision="prompt")\n')
        self.defaults.write_text(keep + 'prefix_rule(pattern=["docker", "compose"], decision="allow")\n')
        sync_rules(self.codex, self.policy)
        self.assertEqual(self.defaults.read_text(), keep)

    def test_local_report_records_drift_without_changing_settings(self):
        sync_rules(self.codex, self.policy)
        (self.codex / "AGENTS.md").write_text("Stop development work if Full access is active.")
        settings = self.codex / "config.toml"
        settings.write_text('approval_policy = "on-request"\nsandbox_mode = "workspace-write"\n'
                            '[features]\ncomputer_use = true\n')
        original = settings.read_bytes()
        report = self.home / "state/latest.json"
        with redirect_stdout(io.StringIO()):
            self.assertFalse(check(self.codex, self.home, self.policy, report))
        result = json.loads(report.read_text())
        self.assertFalse(result["checks"]["saved_approval_mode"])
        self.assertFalse(result["checks"]["native_computer_use_disabled"])
        self.assertTrue(result["checks"]["managed_desktop_rules_current"])
        self.assertIn("pending", result["policy_comparison"])
        self.assertEqual(original, settings.read_bytes())
        self.assertEqual(report.stat().st_mode & 0o777, 0o600)

    def test_policy_requires_the_complete_fixed_page_and_revision(self):
        data = {"id": POLICY_PAGE, "detail": "full", "body": {"value": "current policy"},
                "metadata": {"version": {"number": 47}}}

        def response():
            return {"content": [{"type": "text", "text": json.dumps({"data": data})}]}

        self.assertEqual(policy_document(response()), (47, "current policy"))
        for key, invalid in (("detail", "summary"), ("id", "a different page"), ("body", {"value": ""}),
                             ("metadata", {"version": {"number": None}})):
            with self.subTest(key=key), patch.dict(data, {key: invalid}), self.assertRaises(ValueError):
                policy_document(response())

    def test_installed_plugin_uses_the_verified_publishers_legal_name(self):
        client = Mock()
        client.request.return_value = {"marketplaces": [{"plugins": [
            {"id": "one", "installed": True, "name": "connector", "enabled": True,
             "interface": {"developerName": "Atlassian Pty Ltd"}},
            {"id": "two", "installed": True, "name": "other", "enabled": True,
             "interface": {"developerName": "Unknown publisher"}},
        ]}]}
        self.assertEqual([p["publisher"] for p in installed_plugins(client, self.home)], ["Atlassian", "unverified"])

    def test_weekly_failure_replaces_a_previous_pass_without_saving_policy_or_error_text(self):
        skill = self.home / ".agents/skills/system-check/SKILL.md"
        skill.parent.mkdir(parents=True)
        skill.write_text("Review the workstation.")
        report = self.home / "weekly.json"
        report.write_text('{"status":"passed","policy_revision":45}')
        config = {"workspace": str(self.home), "codex": "fixture"}
        with patch("codex_workstation.command_json", return_value=[]), \
             patch("codex_workstation.read_policy_and_session", side_effect=RuntimeError("private diagnostic")), \
             redirect_stdout(io.StringIO()):
            self.assertFalse(weekly(self.codex, self.home, self.policy, config, report))
        result = json.loads(report.read_text())
        self.assertEqual(result["status"], "verification_open")
        self.assertEqual(result["incomplete_stage"], "policy_access")
        self.assertIsNone(result["policy_revision"])
        self.assertNotIn("private diagnostic", report.read_text())

    def test_weekly_cannot_pass_with_missing_or_unsafe_client_evidence(self):
        skill = self.home / ".agents/skills/system-check/SKILL.md"
        skill.parent.mkdir(parents=True)
        skill.write_text("Review the workstation.")
        session = {"approval": "on-request", "reviewer": "auto_review", "sandbox": "workspaceWrite",
                   "expected_instruction_chain": True, "installed_plugin_inventory": []}
        work = {"approval": "on-request", "reviewer": "auto_review", "sandbox": "workspace-write"}
        inventory = {"last_observed_work_session": work, "compose_decisions": {"ps": "prompt", "up": "prompt"},
                     "native_gui_flags": {k: "false" for k in ("computer_use", "browser_use", "browser_use_external",
                                                                "browser_use_full_cdp_access")},
                     "portal_saved_grants": {"screencast": 0, "remote-desktop": 0, "screenshot": 0},
                     "timer": {"ActiveState": "active", "UnitFileState": "enabled"}, "timer_starts_policy_review": True}
        local = {"local_checks_passed": True, "checks": {"fixture": True}}
        config = {"workspace": str(self.home), "codex": "fixture"}
        findings = {"required": [], "unverified": [], "recommended": []}
        report = self.home / "weekly.json"
        with patch("codex_workstation.local_result", return_value=local), \
             patch("codex_workstation.command_json", return_value=[]), \
             patch("codex_workstation.read_policy_and_session", return_value=(session, 47, "private policy body")), \
             patch("codex_workstation.audit_inventory", return_value=inventory), \
             patch("codex_workstation.interpret_review", return_value=findings), redirect_stdout(io.StringIO()):
            self.assertTrue(weekly(self.codex, self.home, self.policy, config, report))
            self.assertEqual(json.loads(report.read_text())["policy_revision"], 47)
            self.assertNotIn("private policy body", report.read_text())
            with patch.dict(inventory, {"last_observed_work_session": None}):
                self.assertFalse(weekly(self.codex, self.home, self.policy, config, report))
                self.assertEqual(json.loads(report.read_text())["status"], "verification_open")
            with patch.dict(work, {"sandbox": "danger-full-access"}):
                self.assertFalse(weekly(self.codex, self.home, self.policy, config, report))
                self.assertEqual(json.loads(report.read_text())["status"], "action_required")


if __name__ == "__main__":
    unittest.main()
