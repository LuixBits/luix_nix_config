"""Merge Home Manager's TOML into the files also maintained by the agent CLIs."""

from collections.abc import MutableMapping
import os
from pathlib import Path
import shlex
import sys
import tempfile
import tomllib

import tomlkit


def read_optional(path):
    try:
        return path.read_text()
    except FileNotFoundError:
        return None


def write_atomic(path, original, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as file:
        temporary = Path(file.name)
        try:
            file.write(text)
            file.flush()
            if read_optional(path) != original:
                raise RuntimeError("Settings changed concurrently; retry activation")
            os.replace(temporary, path)
        finally:
            temporary.unlink(missing_ok=True)


def merge_settings(current, managed):
    for key, value in managed.items():
        if isinstance(value, dict):
            section = current.setdefault(key, tomlkit.table())
            if not isinstance(section, MutableMapping):
                raise ValueError(f"Expected a TOML table for {key}")
            merge_settings(section, value)
        else:
            previous = current.get(key)
            plain = previous.unwrap() if hasattr(previous, "unwrap") else previous
            if type(plain) is not type(value) or plain != value:
                current[key] = value


def configure(managed_path, codex_path, kimi_path=None, kimi_command=None):
    managed = tomllib.loads(managed_path.read_text())
    original_codex = read_optional(codex_path)
    codex = tomlkit.parse(original_codex or "")
    managed_environment = managed.get("shell_environment_policy", {})
    if "exclude" in managed_environment:
        # A workstation can exclude extra variables in addition to Nix defaults.
        existing = codex.get("shell_environment_policy", {}).get("exclude", [])
        if not isinstance(existing, list):
            raise ValueError("Expected an array of shell environment exclusions")
        managed_environment["exclude"] = list(dict.fromkeys([*existing, *managed_environment["exclude"]]))
    merge_settings(codex, managed)
    changes = [(codex_path, original_codex, tomlkit.dumps(codex))]

    if kimi_path is not None:
        original_kimi = read_optional(kimi_path)
        kimi = tomlkit.parse(original_kimi or "")
        merge_settings(kimi, {"status_line": {"command": shlex.quote(kimi_command)}})
        changes.append((kimi_path, original_kimi, tomlkit.dumps(kimi)))

    for path, original, text in changes:
        if original != text or path.is_symlink():
            write_atomic(path, original, text)


if __name__ == "__main__":
    managed_file, codex_file = map(Path, sys.argv[1:3])
    if len(sys.argv) == 3:
        configure(managed_file, codex_file)
    elif len(sys.argv) == 5:
        configure(managed_file, codex_file, Path(sys.argv[3]), sys.argv[4])
    else:
        sys.exit("Expected managed TOML, Codex config and optionally the Kimi config and command")
