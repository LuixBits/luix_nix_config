"""Check the active system, or compare two pinned system output paths."""

import json
import os
import re
import subprocess
import sys
from pathlib import Path


def parse(output, status):
    # vulnix 1.12.x also exits 2 for some RuntimeErrors. Require matching JSON.
    rows = json.loads(output)
    if not isinstance(rows, list) or status != (2 if rows else 0):
        raise ValueError("inconsistent vulnix status and JSON")
    findings = {}
    for row in rows:
        name, pname = row["name"], row["pname"]
        if not all(isinstance(s, str) and s and s.isprintable() for s in (name, pname)):
            raise ValueError("invalid package name")
        cves, scores = row["affected_by"], row["cvssv3_basescore"]
        if not isinstance(cves, list) or not cves or not isinstance(scores, dict):
            raise ValueError("invalid vulnix findings")
        for cve in cves:
            if not re.fullmatch(r"CVE-[0-9]{4}-[0-9]{4,}", cve):
                raise ValueError("invalid CVE identifier")
            score = scores.get(cve)
            if score is not None and (type(score) not in (int, float) or not 0 <= score <= 10):
                raise ValueError("invalid CVSS score")
            findings[pname, cve, name] = score
    return findings


def coverage(log):
    # --closure quietly drops unavailable derivations. Check the pinned tool's
    # verbose diagnostics, distinguishing raw store inputs from lost packages.
    paths = inputs = missing = 0
    raw = False
    for line in log.splitlines():
        if line.startswith("DEBUG:vulnix.nix:qpi_deriver: "):
            paths += 1
            raw = line.endswith(": None")
        elif line.startswith("DEBUG:vulnix.nix:Skipping closure path without deriver:"):
            if raw:
                inputs += 1
            else:
                missing += 1
        elif line.startswith(("ERROR:", "CRITICAL:", "WARNING:vulnix.nix:",
                              "DEBUG:vulnix.nvd:Failed to parse NVD item:")):
            raise ValueError("vulnix reported a database or closure error")
    if not paths or paths <= inputs or missing or "DEBUG:vulnix.derivation:Loading drv " not in log:
        raise ValueError(f"unverified runtime closure ({paths} paths, {missing} missing derivations)")
    print(f"Runtime closure: {paths} paths including {inputs} raw inputs without derivations")


def scan(target):
    # Use the existing NixOS CA bundle, including the workstation's WARP CA.
    result = subprocess.run(
        ["vulnix", "--json", "--closure", "-vv", target],
        env=dict(os.environ, REQUESTS_CA_BUNDLE="/etc/ssl/certs/ca-certificates.crt"),
        text=True, capture_output=True, timeout=3600,
    )
    if result.returncode not in (0, 2) or not result.stdout.strip():
        detail = result.stderr.strip().splitlines()
        message = detail[-1][:500] if detail else "no output"
        raise ValueError(f"vulnix exited {result.returncode}: {message!r}")
    coverage(result.stderr)
    return parse(result.stdout, result.returncode)


def severity(score):
    if score is None:
        return "unavailable"
    for cutoff, label in ((9, "CRITICAL"), (7, "High"), (4, "Medium"), (0.1, "Low"), (0, "None")):
        if score >= cutoff:
            return f"{score:.1f} {label}"


def report(findings, baseline=None):
    # A version bump with the same advisory isn't a new package/CVE pair.
    pairs = {(p, c) for p, c, _ in findings}
    new = pairs - {(p, c) for p, c, _ in baseline} if baseline is not None else set()
    print("Heuristic matches only. Check vendor advisories and Nixpkgs backports.")
    print("vulnix recognizes some fixes by CVE in patch names and can miss others.")
    for key in sorted(findings, key=lambda k: (k[:2] in new, k)):
        pname, cve, name = key
        flag = "[NEW] " if (pname, cve) in new else ""
        print(f"{flag}{name}  {cve}  CVSS v3 {severity(findings[key])}")
    print(f"Vulnerable packages: {len({name for _, _, name in findings})}")
    critical = {cve for (_, cve, _), score in findings.items() if score is not None and score >= 9}
    print(f"Critical CVEs: {len(critical)}")
    if baseline is not None:
        print(f"New package/CVE pairs: {len(new)}")


def main(args):
    if not args:
        active = Path("/run/current-system").resolve(strict=True)
        findings = scan("--system")
        if Path("/nix/var/nix/gcroots/current-system").resolve(strict=True) != active:
            raise ValueError("the active system changed during the scan")
        report(findings)
    elif len(args) == 2:
        print("Checking current system", args[0], flush=True)
        baseline = scan(args[0])
        print("Checking candidate", args[1], flush=True)
        report(scan(args[1]), baseline)
    else:
        raise ValueError("expected no arguments or CURRENT CANDIDATE")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (KeyError, OSError, TypeError, ValueError, subprocess.SubprocessError) as e:
        sys.exit(f"Incomplete vulnerability check: {e}")
