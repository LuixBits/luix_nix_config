# Framework security

[The Framework import](../../../hosts/framework/default.nix) enables
[security.nix](../../../hosts/features/security.nix) for this laptop only.
It selects the primary user's home and imports this Home Manager module.
The NixOS module holds the paths, schedules, packages and limits. Home Manager
provides the desktop alerts, `security-test` and `buildchecked`.

## Operation

A first weekly run is queued automatically on activation. The weekly job
also tests prevention as the desktop user. Expect one harmless EICAR alert.
The timers use local time, catch up after downtime and never request a wake.
A shared lock serializes scans even after a missed Friday.

Routine checks run without interaction. In a new Fish shell, type a shortcut
and press Space to see the command, then Enter to run it.

| Fish | Command or action | Automatic schedule |
| --- | --- | --- |
| `sd` | `security-daily` scans incoming files and startup locations | Daily at 12:15 |
| `sw` | `security-weekly` runs all three checks | Friday at 12:30 |
| `sf` | `security-freshclam` checks signatures | Hourly |
| `st` | `security-test` checks Downloads enforcement | During each weekly audit |
| `sl` | Show security timers | On demand |
| `sr` | Go to the reports folder | On demand |
| `sb` | `buildchecked` reviews the current checkout | On demand |
| `sbu` | `buildchecked --update` updates the nixpkgs inputs before review | On demand |

The first three queue a background job and return immediately. A Polkit
rule lets processes in the primary user's active local session start only
these three fixed services without a password. Stopping or changing services
and activating a rebuild retain their normal authorization requirements.

```sh
systemctl list-timers --all 'clamav-*' 'security-*'
systemctl status clamav-daemon clamav-clamonacc security-weekly
journalctl -u clamav-freshclam -u clamav-clamonacc -u clamav-daemon -b
journalctl -u security-daily -u security-weekly --no-pager
systemctl --user list-units 'security-*.path'
```

The read test writes the [official EICAR sample](https://www.eicar.org/download-anti-malware-testfile/)
to a new private file, never executes it and cleans up that fixture. It requires
a successful control read, a denied sample read and a fresh EICAR event from
clamd. Retry after replacing Downloads or restarting the scanner. Do not run
the test under sudo. No scanner deletes or quarantines files.

Originals are root-owned under `/var/lib/security-reports/{daily,weekly}/`.
A separate process running as the desktop user publishes mode 0600 copies to
`~/Documents/Security-Reports/{daily,weekly}/`. It refuses symlinks, overwrites
and non-private report directories. The journal records the SHA-256 of each
original. Compare it with `sha256sum` on a copy. This detects edits while the
journal is retained. It cannot protect against a compromised administrator.
There is no upload or automatic deletion. Keep the report folder out of cloud
sync and review retention locally. Desktop delivery needs a running session.

A failed check produces INCOMPLETE and a nonzero service exit. Other checks
continue. An unreadable or changing file, a stale database (over 48 hours),
a failed probe or exceeding a scan limit all warrant investigation. A daemon
or storage failure can leave only a journal entry. Check file paths in the
private report and the ClamAV journal before opening a flagged download.
Review critical vulnerability matches even if another check failed.

## Coverage and cost

- [ClamAV prevention](https://docs.clamav.net/manual/OnAccess.html) is confined
  to Downloads. Root clamonacc passes descriptors to an unprivileged clamd
  through a restricted local socket. Only the daemon account is excluded to
  prevent recursion. Scan errors can block reads there while the watcher is
  running. Files above 256 MiB are outside on-access protection. Loss of the
  watcher leaves no enforcement. FreshClam checks hourly and clamd checks for
  database changes every five minutes, avoiding a synchronous boot-time reload.
- The daily job scans existing Downloads, local binaries, autostart, user
  systemd paths and shell startup files, including Fish. Its limit is 256 MiB.
  The weekly scan includes hidden files, caches, generated output and project
  dependencies across the home directory, plus `/etc`, `/root`, `/boot`,
  `/opt`, `/srv`, `/usr/local`, `/tmp`, `/var/tmp` and `/var/spool`.
  There are no blanket cache or build directory exclusions. The weekly per-file
  limit is 1 GiB. A file above that limit remains uninspected. The engine also
  limits total expanded data to 1536 MiB per input and retains its normal time,
  recursion and format limits. Encrypted contents may evade inspection.
- The scanner skips empty and special files, symlinks (including Home Manager
  links to the store), and nested mounts, including bind mounts. Explicit roots
  must be on a recognized local filesystem. This avoids traversing remote data,
  virtual filesystems and the Nix store. Data reachable only through these
  exclusions needs separate review. Live scans are not filesystem snapshots.
- Both jobs use idle disk priority, nice 15 and a 50% CPU quota for the service
  and its children. The [descriptor client](https://docs.clamav.net/manual/Usage/ClamdProtocol.html)
  submits one file at a time and paces requests from clamd's cgroup CPU time.
  Individual files can burst above target. The shared daemon stays responsive
  to on-access requests. Its reported lifetime memory peak and CPU interval
  include other clients. The scan unit peak includes file cache.
- [vulnix](https://github.com/nix-community/vulnix#theory-of-operation) checks
  the active runtime closure. It downloads public NVD data, keeps a local
  cache and matches package metadata locally. Its default feed window covers
  the current year and five prior years. Raw inputs without derivations cannot
  be matched. CVSS v3 scores of at least 9 are highlighted. Review vendor
  advisories, the derivation and backported patches before treating a match
  as exploitable. Name collisions and unrecognized fixes cause false positives.
- [Lynis](https://cisofy.com/documentation/lynis/) runs a privileged audit
  with plugins and no hardening actions. Its journal integrity test can be
  slow. The previous completed audit supplies the baseline for score, test
  count and finding IDs. Resolved means absent this time. Check skipped tests
  and exceptions before concluding that a problem was fixed.

## Rebuild review and trust

Run `buildchecked` to review the local Git checkout using the current lock.
Use `buildchecked --update` to update both nixpkgs inputs and show the lock
diff first. The latter changes the working lockfile even when you decline
activation. Check new files are in Git's index. The command uses the existing
work certificate via impure evaluation, shares the hostname and filesystem
guards and honors `CONFIG_FLAKE` for a local checkout.

Review `nix store diff-closures`, the candidate's CVEs and the new package/CVE
pairs. Type `switch` only to activate that exact reviewed store path. Press
Enter to stop. The helper never pulls, commits or pushes. Ordinary rebuilds
retain their existing behavior. Neither path runs an antivirus scan of the
store. The module selects the newest numeric upstream release of each tool
available in the two locked package sets. Upstream releases can precede Nix
packaging. FreshClam flags outdated engines. Signature updates cannot upgrade
the executable and weekly scans never rewrite the lock or activate a system.

[The Nix settings](https://nix.dev/manual/nix/stable/command-ref/conf-file.html)
keep sandboxing on, fallback off, signatures required and root as the only
trusted user. Framework adds the non-login security-vulnix account to
`allowed-users` alongside wheel. This permits ordinary daemon queries and
builds without membership in wheel or control of trust settings.

The existing caches are cache.nixos.org and cache.numtide.com, with their
respective cache.nixos.org-1 and niks3.numtide.com-1 keys. Trusting Numtide
extends the set of accepted signers. The flake requests the same extra cache
and key and the local account has previously accepted them. Automatic flake
configuration acceptance stays off. Review changes to cache keys, input URLs,
revisions, hashes and the local work CA. A lock hash establishes content
identity, not publisher trust. No cache, key or lock change is needed here.

Run offline regression checks from the repository root.

```sh
python3 -B -m unittest discover -s home/modules/security
python3 -B hosts/features/test_security.py
```
