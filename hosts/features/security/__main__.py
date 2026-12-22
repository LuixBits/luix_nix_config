"""Single writer for local scan evidence. Invoked under a shared systemd job lock."""

from dataclasses import dataclass, field
from datetime import datetime
import hashlib
import json
import os
from pathlib import Path
import pwd
import re
import socket
import subprocess
import sys
import tempfile
import time

import antivirus


@dataclass
class Report:
    lines: list = field(default_factory=list)
    summary: list = field(default_factory=list)
    errors: int = 0
    critical: bool = False
    review: bool = False
    baseline: dict | None = None

    def error(self, message):
        self.errors += 1
        if self.errors <= 100:
            self.lines.append(f"INCOMPLETE {message}")

    def check(self, name, action):
        before = time.monotonic()
        self.lines.append(f"\n== {name} ==")
        try:
            action()
        except Exception as exc:
            # Keep later tools independent, including when a parser changes upstream.
            self.errors += 1
            self.lines.append(f"INCOMPLETE {name}: {exc!r}")
        self.lines.append(f"Duration: {time.monotonic() - before:.2f} s")

    def render(self):
        result = "INCOMPLETE" if self.errors else "COMPLETED"
        if self.critical:
            result += " / CRITICAL FINDINGS"
        elif self.review:
            result += " / REVIEW FINDINGS"
        summary = f"{result} ({self.errors} errors) " + ", ".join(self.summary)
        return summary, ("\n".join([summary, *self.lines, ""])).encode(errors="backslashreplace")


def as_user(name, args, timeout, data=None):
    account = pwd.getpwnam(name)
    if account.pw_uid == 0:
        raise ValueError("expected an unprivileged account")
    runtime = f"/run/user/{account.pw_uid}"
    proc = subprocess.run(
        args, user=account.pw_uid, group=account.pw_gid, extra_groups=[], cwd="/",
        env={"PATH": os.environ["PATH"], "HOME": account.pw_dir, "USER": name, "LANG": "C.UTF-8",
             "DBUS_SESSION_BUS_ADDRESS": f"unix:path={runtime}/bus"},
        input=data, capture_output=True, timeout=timeout,
    )
    if proc.returncode:
        raise RuntimeError(f"exit {proc.returncode}: {proc.stderr[-800:]!r}")
    return proc.stdout.decode()


def python(script, *args):
    return [sys.executable, "-IB", script, *args]


def vulnerabilities(config, report):
    output = as_user("security-vulnix", python(config["vulnerabilities"]), 3700)
    report.lines.append(output)
    for label in ("Vulnerable packages", "Critical CVEs"):
        count = int(re.search(rf"^{label}: ([0-9]+)$", output, re.M)[1])
        report.summary.append(f"{label}: {count}")
        if count:
            report.review = True
            if label == "Critical CVEs":
                report.critical = True


def parse_lynis(text, report, previous):
    values, ids = {}, set()
    counts = {"warning[]": 0, "suggestion[]": 0}
    for line in text.splitlines():
        key, _, value = line.partition("=")
        if key == "exception_event[]":
            report.lines.append(f"Lynis test exception: {value!r}")
            report.review = True
        elif key in counts:
            finding, separator, description = value.partition("|")
            if not separator or not finding:
                raise ValueError("invalid Lynis finding")
            ids.add(finding)
            counts[key] += 1
            report.lines.append(f"{key[:-2].upper()} {finding} {description.rstrip('|')!r}")
        else:
            values[key] = value
    score, tests = int(values["hardening_index"]), int(values["lynis_tests_done"])
    if values.get("finish") != "true" or tests <= 0 or not 0 <= score <= 100:
        raise ValueError("missing completion marker or invalid Lynis totals")
    report.review |= bool(ids)
    report.summary.append(f"Lynis {score}/100, {counts['warning[]']} warnings")
    report.lines.append(f"Hardening index: {score}/100, tests: {tests}, warnings: {counts['warning[]']}, "
                        f"suggestions: {counts['suggestion[]']}")
    if values.get("tests_skipped"):
        report.lines.append(f"Skipped test IDs: {values['tests_skipped']}")
    if previous.exists():
        old = json.loads(previous.read_text())
        report.lines.extend([
            f"Since {old['date']}: index {score - old['score']:+}, tests {tests - old['tests']:+}",
            "New IDs: " + (", ".join(sorted(ids - set(old["ids"]))) or "none"),
            "Resolved IDs: " + (", ".join(sorted(set(old["ids"]) - ids)) or "none"),
        ])
    else:
        report.lines.append("No previous successful audit. Establishing baseline.")
    report.baseline = dict(date=datetime.now().astimezone().isoformat(), score=score, tests=tests, ids=sorted(ids))


def lynis(state, report):
    if os.geteuid() != 0:
        raise PermissionError("Lynis requires a privileged host audit")
    with tempfile.TemporaryDirectory(dir=state) as directory:
        raw = Path(directory) / "audit.dat"
        result = subprocess.run(
            ["lynis", "audit", "system", "--cronjob", "--no-colors",
             "--report-file", raw, "--log-file", Path(directory) / "lynis.log"],
            cwd=directory, capture_output=True, timeout=3600,
        )
        if result.returncode or b"[X] Security check failed" in result.stdout:
            raise RuntimeError(f"Lynis exit {result.returncode}: {(result.stdout + result.stderr)[-800:]!r}")
        parse_lynis(raw.read_text(errors="replace"), report, state / "lynis.json")


def system_info(report):
    active = Path("/run/current-system").resolve(strict=True)
    profile = Path("/nix/var/nix/profiles/system")
    generation = profile.readlink().name
    if profile.resolve() != active:
        matches = [p.name for p in profile.parent.glob("system-*-link") if p.resolve() == active]
        generation = ", ".join(matches) or "unprofiled"
    report.lines.extend([
        "NixOS: " + (active / "nixos-version").read_text().strip(),
        f"Active generation: {generation} ({active})",
    ])


def save(state, kind, stamp, config, report):
    directory = state / kind
    directory.mkdir(mode=0o700, exist_ok=True)
    path = directory / f"{stamp}.txt"
    summary, data = report.render()
    with path.open("xb") as original:
        original.write(data)
        original.flush()
        os.fsync(original.fileno())
    try:
        if report.baseline:
            temporary = state / "lynis.new"
            temporary.write_text(json.dumps(report.baseline))
            temporary.replace(state / "lynis.json")
        as_user(config["user"], python(config["publish"], config["home"], kind, path.name), 30, data)
    except Exception as exc:
        report.error(f"Could not save the baseline or publish the copy: {exc!r}")
        summary, data = report.render()
        path.write_bytes(data)
        raise
    finally:
        print(f"SHA-256 {hashlib.sha256(data).hexdigest()}  {path}", flush=True)
    return summary


def main(config, kind, state):
    start = datetime.now().astimezone()
    before = time.monotonic()
    report = Report([f"{socket.gethostname()} {kind} {start.isoformat()}",
                     "Tools: " + ", ".join(f"{k} {v}" for k, v in config["versions"].items())])
    report.check("System", lambda: system_info(report))
    if kind == "weekly":
        def verify():
            message = as_user(config["user"], python(config["probe"], config["downloads"]), 90)
            report.lines.append(message.strip())

        report.check("Downloads prevention (EICAR)", verify)
        report.check("vulnix --system --closure", lambda: vulnerabilities(config, report))
        report.check("Lynis host audit", lambda: lynis(state, report))
    report.check("ClamAV", lambda: antivirus.check(config, kind, report))

    def metrics():
        group = Path("/proc/self/cgroup").read_text().strip().split("::")[1]
        cpu, peak = antivirus.group_stats(Path("/sys/fs/cgroup" + group))
        duration = time.monotonic() - before
        report.lines.append(f"Scan unit: {cpu:.2f} CPU s, {100 * cpu / duration:.1f}% of one CPU, "
                            f"{peak:.1f} MiB peak (cgroup incl. file cache, excluding shared clamd)")

    report.check("Resources", metrics)
    if report.errors > 100:
        report.lines.append("File error details limited to the first 100 errors.")
    report.lines.append(f"Total duration: {time.monotonic() - before:.2f} s")
    summary = save(state, kind, start.strftime("%Y-%m-%dT%H%M%S.%f%z"), config, report)
    if kind == "weekly":
        (state / "initial").touch()
    if kind == "weekly" or report.errors or report.critical:
        urgency = "critical" if report.errors or report.critical else "normal"
        try:
            as_user(config["user"], ["notify-send", "-u", urgency, f"Security {kind}", summary], 15)
        except (RuntimeError, OSError, subprocess.TimeoutExpired) as exc:
            print(f"Desktop notification unavailable: {exc}")
    # The failure handler sends a fallback alert only for unexpected failures.
    return 3 if report.errors else 0


if __name__ == "__main__":
    sys.exit(main(json.loads(Path(sys.argv[1]).read_text()), sys.argv[2], Path(os.environ["STATE_DIRECTORY"])))
