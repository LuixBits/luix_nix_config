import copy
import importlib.util
from pathlib import Path
import tempfile
import unittest
import sys

sys.dont_write_bytecode = True


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(file))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


assets = load("siga_assets", "materialize-assets.py")
workspaces = load("siga_workspaces", "setup-workspaces.py")


class FakeHerdr:
    def __init__(self, spaces=None):
        self.spaces = copy.deepcopy(spaces or [])
        self.calls = []

    def snapshot(self):
        return copy.deepcopy(self.spaces)

    def command(self, command, **args):
        self.calls.append((command, args))
        if command == "space.new":
            self.spaces.append({"id": f"s{len(self.spaces)}", "name": args["name"], "machine": None,
                                "folder": args["folder"], "tabs": [{"id": f"t{len(self.calls)}", "name": args["tab"]}]})
        elif command == "tab.new":
            space = next(s for s in self.spaces if s["id"] == args["space"])
            space["tabs"].append({"id": f"t{len(self.calls)}", "name": args["name"]})


class SigaSetup(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.specs = []
        for name, category, roles in [
            ("Webshop", "work", ["nvim", "codex", "cli"]),
            ("Roiguard", "work", ["nvim", "codex", "cli"]),
            ("Checkout", "work", ["nvim", "codex", "cli"]),
            ("Nix Config", "system", ["nvim", "codex", "cli"]),
            ("Notes", "knowledge", ["nvim", "codex"]),
        ]:
            folder = self.root / name
            folder.mkdir()
            self.specs.append({"name": name, "category": category, "folder": str(folder), "tabs": roles})

    def test_requested_tabs_and_folders_are_created_once_without_agent_tasks(self):
        client = FakeHerdr()
        workspaces.setup(self.specs, client, emit=lambda _: None)
        self.assertEqual([len(s["tabs"]) for s in client.spaces], [3, 3, 3, 3, 2])
        self.assertEqual([s["folder"] for s in client.spaces], [s["folder"] for s in self.specs])
        commands = {"Nvim": ["nvim", "."], "Codex": ["codex", "--profile", "herdr"], "CLI": None}
        for command, args in client.calls:
            self.assertNotIn("task", args)
            tab = args["tab"] if command == "space.new" else args["name"]
            self.assertEqual(args["argv"], commands[tab])
        client.calls.clear()
        workspaces.setup(self.specs, client, emit=lambda _: None)
        self.assertEqual(client.calls, [])

    def test_existing_terminals_and_active_selection_are_preserved(self):
        existing = {"id": "existing", "name": "Webshop", "folder": str(self.root), "machine": None, "active": True,
                    "tabs": [{"id": "busy", "name": "1", "active": True}, {"id": "editor", "name": "Nvim"}]}
        client = FakeHerdr([existing])
        workspaces.setup(self.specs[:1], client, emit=lambda _: None)
        self.assertEqual(client.spaces[0]["tabs"][:2], existing["tabs"])
        self.assertEqual([t["name"] for t in client.spaces[0]["tabs"]], ["1", "Nvim", "Codex", "CLI"])
        self.assertEqual(client.calls[-2:], [("space.select", {"id": "existing"}), ("tab.select", {"id": "busy"})])
        self.assertFalse(any(command in {"space.close", "tab.close", "terminal.kill"} for command, _ in client.calls))

    def test_remote_space_with_same_name_is_not_modified(self):
        remote = {"id": "remote/s1", "name": "Webshop", "machine": "remote", "tabs": []}
        client = FakeHerdr([remote])
        workspaces.setup(self.specs[:1], client, emit=lambda _: None)
        self.assertEqual(client.spaces[0], remote)
        self.assertEqual(len(client.spaces[1]["tabs"]), 3)

    def test_dry_run_is_non_mutating(self):
        client = FakeHerdr()
        workspaces.setup(self.specs, client, dry_run=True, emit=lambda _: None)
        self.assertEqual(client.calls, [])
        self.assertEqual(client.spaces, [])

    def test_invalid_folder_and_duplicate_names_fail_before_changes(self):
        for invalid in [self.specs + [self.specs[0]], self.specs + [{**self.specs[0], "name": "Missing", "folder": "/siga-no-such-folder"}]]:
            client = FakeHerdr()
            with self.assertRaises(ValueError):
                workspaces.setup(invalid, client, emit=lambda _: None)
            self.assertEqual(client.calls, [])
        client = FakeHerdr([{"id": "1", "name": "Webshop"}, {"id": "2", "name": "webshop"}])
        with self.assertRaises(ValueError):
            workspaces.setup(self.specs, client, emit=lambda _: None)
        self.assertEqual(client.calls, [])


class SigaAssets(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.source = self.root / "store"
        self.target = self.root / "app"
        self.source.mkdir()
        self.target.mkdir()

    def test_replaces_store_symlink_without_changing_source_or_settings(self):
        (self.source / "logo.png").write_bytes(b"original logo")
        (self.source / "main.js").write_text("source JS")
        (self.target / "logo.png").symlink_to(self.source / "logo.png")
        (self.target / "settings.json").write_text('{"appearance":"dark"}')
        assets.materialize(self.source, self.target)
        self.assertFalse((self.target / "logo.png").is_symlink())
        self.assertEqual((self.target / "logo.png").read_bytes(), b"original logo")
        self.assertEqual((self.source / "logo.png").read_bytes(), b"original logo")
        self.assertEqual((self.target / "main.js").read_text(), "source JS")
        self.assertFalse((self.target / "main.js").is_symlink())
        self.assertEqual((self.target / "settings.json").read_text(), '{"appearance":"dark"}')

    def test_identical_assets_are_not_rewritten_and_updates_replace_atomically(self):
        (self.source / "icon.svg").write_text("first")
        assets.materialize(self.source, self.target)
        before = (self.target / "icon.svg").stat()
        assets.materialize(self.source, self.target)
        self.assertEqual((self.target / "icon.svg").stat().st_ino, before.st_ino)
        (self.source / "icon.svg").write_text("second")
        assets.materialize(self.source, self.target)
        self.assertEqual((self.target / "icon.svg").read_text(), "second")
        self.assertFalse(list(self.target.glob(".siga-asset-*")))

    def test_asset_directory_cannot_redirect_writes(self):
        (self.source / "mods").mkdir()
        (self.source / "mods/icon.svg").write_text("new")
        outside = self.root / "outside"
        outside.mkdir()
        (self.target / "mods").symlink_to(outside)
        with self.assertRaises(ValueError):
            assets.materialize(self.source, self.target)
        self.assertFalse((outside / "icon.svg").exists())


if __name__ == "__main__":
    unittest.main()
