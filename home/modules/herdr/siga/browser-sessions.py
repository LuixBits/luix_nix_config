"""Start only the configured SIGA browser sessions, using Nix-provided Chromium."""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from urllib.parse import urlsplit

SERVICES = ("timebooking", "jira", "confluence", "food", "teams")


def service_url(config, service):
    value = config.get(service, "")
    if not isinstance(value, str):
        raise ValueError(f"Invalid {service} URL")
    parsed = urlsplit(value)
    if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password or any(c.isspace() for c in value):
        raise ValueError(f"Configure a valid HTTPS URL for {service} in siga-dashboard.json")
    return value


def command_prefix(agent, chromium, state, service):
    if service not in SERVICES:
        raise ValueError("Unknown SIGA service")
    return [agent, "--config", str(state / "browser-config.json"),
            "--session", f"siga-{service}", "--engine", "chrome",
            "--executable-path", chromium, "--profile", str(state / service / "profile")]


def session_alive(service, env, user_home):
    roots = [user_home / ".agent-browser", Path(env.get("TMPDIR", "/tmp")) / "agent-browser"]
    if env.get("XDG_RUNTIME_DIR"):
        roots.insert(0, Path(env["XDG_RUNTIME_DIR"]) / "agent-browser")
    for root in roots:
        pidfile = root / f"siga-{service}.pid"
        try:
            if pidfile.stat().st_uid != os.getuid():
                continue
            pid = int(pidfile.read_text().strip())
            if pid > 0:
                os.kill(pid, 0)
                return True
        except (OSError, ValueError):
            continue
    return False


def start(service):
    user_home = Path.home()
    app_home = Path(os.environ.get("HERDR_APP_HOME", user_home / ".config/herdr-app"))
    config = json.loads((app_home / "siga-dashboard.json").read_text())
    url = service_url(config, service)
    agent = os.environ.get("SIGA_BROWSER_AGENT") or shutil.which("agent-browser")
    chromium = os.environ.get("SIGA_BROWSER_CHROMIUM") or shutil.which("chromium")
    if not agent or not chromium:
        raise RuntimeError("Browser support is pending the Nix rebuild.")
    state = Path(os.environ.get("XDG_STATE_HOME", user_home / ".local/state")) / "herdr-siga-browsers"
    state.mkdir(parents=True, exist_ok=True, mode=0o700)
    state.chmod(0o700)
    (state / service).mkdir(exist_ok=True, mode=0o700)
    # An explicit empty config isolates these sessions from an agent's provider,
    # CDP, extension and auto-connect configuration. No personal profile is read.
    (state / "browser-config.json").write_text("{}\n")
    env = {key: value for key, value in os.environ.items() if not key.startswith("AGENT_BROWSER_")}
    prefix = command_prefix(agent, chromium, state, service)
    result = None
    if not session_alive(service, env, user_home):
        result = subprocess.run(prefix + ["open", url], env=env, cwd=state, capture_output=True, text=True, timeout=90)
    # Enable the viewer even if navigation reports a timeout: the sign-in page
    # or browser error is still useful to the person in the pane.
    stream = subprocess.run(prefix + ["stream", "enable"], env=env, cwd=state, capture_output=True, text=True, timeout=20)
    if stream.returncode:
        raise RuntimeError(stream.stderr.strip() or stream.stdout.strip() or "Could not enable the browser stream")
    if result is not None and result.returncode:
        raise RuntimeError(result.stderr.strip() or result.stdout.strip() or "The page did not finish loading")
    print(f"Ready: {service}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["start"])
    parser.add_argument("service", choices=SERVICES)
    args = parser.parse_args()
    try:
        start(args.service)
    except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired) as error:
        print(str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
