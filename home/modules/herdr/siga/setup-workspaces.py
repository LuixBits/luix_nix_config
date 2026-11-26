"""Add the configured Herdr GUI spaces/tabs without replacing existing work."""

import argparse
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import time

TABS = {
    "nvim": ("Nvim", ["nvim", "."]),
    "codex": ("Codex", ["codex"]),
    "claude": ("Claude", ["claude"]),
    "cli": ("CLI", None),
}


def validate_specs(specs):
    if not isinstance(specs, list) or not specs:
        raise ValueError("Configure at least one workspace.")
    names = set()
    for spec in specs:
        name = spec["name"].strip()
        if not name or name.casefold() in names:
            raise ValueError(f"Empty or duplicate workspace name: {name!r}")
        names.add(name.casefold())
        if spec["category"] not in {"work", "system", "knowledge"}:
            raise ValueError(f"Unknown category for {name}")
        folder = Path(spec["folder"]).expanduser()
        if not folder.is_absolute() or not folder.is_dir():
            raise ValueError(f"Workspace folder does not exist: {folder}")
        roles = spec["tabs"]
        if not roles or len(roles) != len(set(roles)) or any(role not in TABS for role in roles):
            raise ValueError(f"Invalid tabs for {name}")


class Herdr:
    def call(self, *args):
        result = subprocess.run(["herdr-app", *args], text=True, capture_output=True, timeout=30)
        if result.returncode:
            raise RuntimeError(result.stderr.strip() or result.stdout.strip() or "Herdr command failed")
        return result.stdout

    def snapshot(self):
        return json.loads(self.call("ls"))["spaces"]

    def command(self, command, **kwargs):
        args = ["do", command]
        for key, value in kwargs.items():
            if value is not None:
                args.extend([f"--{key}", json.dumps(value) if isinstance(value, (list, dict, bool)) else str(value)])
        self.call(*args)


def matching(spaces, name):
    found = [s for s in spaces if not s.get("machine") and s["name"].casefold() == name.casefold()]
    if len(found) > 1:
        raise ValueError(f"Multiple local spaces named {name!r}; rename one first.")
    return found[0] if found else None


def setup(specs, client, dry_run=False, emit=print):
    validate_specs(specs)
    initial = client.snapshot()  # An open GUI is required; never start a core implicitly.
    for spec in specs:
        matching(initial, spec["name"])  # Reject ambiguity before any mutation.
    active = next((s for s in initial if s.get("active")), None)
    active_tab = next((t for t in active.get("tabs", []) if t.get("active")), None) if active else None
    changed = False
    try:
        for spec in specs:
            name = spec["name"]
            folder = str(Path(spec["folder"]).expanduser())
            space = matching(client.snapshot(), name)
            existing = {t["name"].casefold() for t in space.get("tabs", [])} if space else set()
            for role in spec["tabs"]:
                label, argv = TABS[role]
                if label.casefold() in existing:
                    continue
                emit(f"{'Would add' if dry_run else 'Adding'} {name} / {label} in {folder}")
                if dry_run:
                    existing.add(label.casefold())
                    continue
                if space is None:
                    client.command("space.new", name=name, folder=folder, tab=label, argv=argv, machine="")
                    changed = True
                    deadline = time.monotonic() + 5
                    while space is None:
                        space = matching(client.snapshot(), name)
                        if space is None:
                            if time.monotonic() > deadline:
                                raise RuntimeError(f"Herdr did not report the new {name} space.")
                            time.sleep(0.1)
                else:
                    client.command("tab.new", name=label, space=space["id"], folder=folder, argv=argv)
                    changed = True
                existing.add(label.casefold())
    finally:
        if changed and active:
            client.command("space.select", id=active["id"])
            if active_tab:
                client.command("tab.select", id=active_tab["id"])
    emit("Workspace plan complete." if dry_run else "SIGA workspaces are ready. Existing terminals were kept.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dry-run", action="store_true", help="show missing spaces/tabs without starting programs")
    parser.add_argument("--config", type=Path, help="workspace JSON (defaults to the Herdr app home)")
    args = parser.parse_args()
    app_home = Path(os.environ.get("HERDR_APP_HOME") or Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "herdr-app")
    config = args.config or app_home / "siga-workspaces.json"
    try:
        specs = json.loads(config.read_text())
        if args.dry_run:
            setup(specs, Herdr(), True)
            return 0
        # Repeated button presses or terminal invocations cannot create duplicates.
        with (app_home / ".siga-setup.lock").open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            setup(specs, Herdr(), args.dry_run)
    except (OSError, ValueError, KeyError, TypeError, RuntimeError, subprocess.TimeoutExpired) as error:
        print(f"SIGA setup: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
