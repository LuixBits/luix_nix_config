"""Local, descriptor-based scans using the same clamd as fanotify."""

import array
from datetime import datetime
import os
from pathlib import Path
import re
import socket
import stat
import subprocess
import time


def request(address, fd=None):
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(150)
        client.connect(address)
        if fd is None:
            client.sendall(b"zVERSION\0")
        else:
            client.sendall(b"zFILDES\0")
            client.sendmsg([b"\0"], [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", [fd]))])
        reply = bytearray()
        while not reply.endswith(b"\0"):
            part = client.recv(4096)
            if not part or len(reply) > 8192:
                raise RuntimeError("invalid or truncated clamd reply")
            reply.extend(part)
        return reply[:-1].decode()


def group_stats(group):
    cpu = dict(line.split() for line in (group / "cpu.stat").read_text().splitlines())
    return int(cpu["usage_usec"]) / 1e6, int((group / "memory.peak").read_text()) / 2**20


class Pacer:
    """Short feedback windows, no accumulated credits and only one outstanding request."""

    def __init__(self, group, percent):
        self.group = group
        self.share = percent / 100
        self.cpu = self.start_cpu = group_stats(group)[0]
        self.tick = self.start = time.monotonic()

    def pace(self, force=False):
        if not force and time.monotonic() - self.tick < 0.2:
            return
        cpu, peak = group_stats(self.group)
        if cpu < self.cpu:
            raise RuntimeError("clamd restarted during scan")
        delay = (cpu - self.cpu) / self.share - (time.monotonic() - self.tick)
        if delay > 0:
            time.sleep(delay)
        self.tick = time.monotonic()
        self.cpu = cpu
        return (f"Shared clamd including concurrent activity: {cpu - self.start_cpu:.2f} CPU s, "
                f"{100 * (cpu - self.start_cpu) / max(0.01, self.tick - self.start):.1f}% of one CPU, "
                f"{peak:.1f} MiB lifetime cgroup peak")


def mounts():
    # Check even the ancestors of a configured root (e.g. an NFS /home).
    table = {}
    for row in Path("/proc/self/mountinfo").read_text(errors="surrogateescape").splitlines():
        before, after = row.split(" - ", 1)
        path = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), before.split()[4])
        table[Path(path)] = after.split()[0]
    return table


LOCAL = {"ext2", "ext3", "ext4", "btrfs", "xfs", "f2fs", "zfs", "vfat", "exfat", "tmpfs"}
DIRECTORY = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW


class Scanner:
    def __init__(self, config, report, pacer):
        self.address = config["socket"]
        self.limits = config["maxMiB"]
        self.report = report
        self.pacer = pacer
        self.mounts = mounts()
        self.scanned = self.skipped = self.oversized = self.detections = self.blocked = 0

    def visit(self, parent, path):
        if path in self.mounts:
            self.report.lines.append(f"Excluded nested mount {str(path)!r} ({self.mounts[path]})")
            return
        try:
            self.entry(parent, path)
        except OSError as exc:
            self.report.error(f"{str(path)!r}: {exc}")

    def entry(self, parent, path):
        info = os.stat(path.name, dir_fd=parent, follow_symlinks=False)
        if stat.S_ISDIR(info.st_mode):
            directory = os.open(path.name, DIRECTORY, dir_fd=parent)
            try:
                with os.scandir(directory) as children:
                    for child in children:
                        self.visit(directory, path / child.name)
            finally:
                os.close(directory)
            return
        if not stat.S_ISREG(info.st_mode) or info.st_size == 0:
            self.skipped += 1
            return
        if info.st_size > self.limit:
            self.oversized += 1
            self.report.error(f"Above file limit: {str(path)!r}")
            return

        self.pacer.pace()
        # Pin the inode before opening it for reading. A replacement symlink,
        # FIFO or device in an untrusted directory must never be opened as root.
        handle = os.open(path.name, os.O_PATH | os.O_NOFOLLOW, dir_fd=parent)
        try:
            if not os.path.samestat(info, os.fstat(handle)):
                raise OSError("file changed before open")
            try:
                fd = os.open(f"/proc/self/fd/{handle}", os.O_RDONLY | os.O_NONBLOCK)
            except PermissionError:
                # Fanotify may already have denied the scheduled open.
                self.blocked += 1
                self.report.critical = True
                self.report.error(f"Read blocked, check clamonacc for a possible detection: {str(path)!r}")
                return
        finally:
            os.close(handle)
        try:
            try:
                reply = request(self.address, fd)
            except OSError as exc:
                raise RuntimeError(f"clamd transport failure at {str(path)!r}: {exc}") from exc
            if os.fstat(fd).st_mtime_ns != info.st_mtime_ns:
                self.report.error(f"Changed while scanning: {str(path)!r}")
        finally:
            os.close(fd)
        if "Heuristics.Limits.Exceeded" in reply or not reply.endswith((": OK", " FOUND")):
            self.report.error(f"{str(path)!r}: {reply!r}")
            return
        self.scanned += 1
        if reply.endswith(" FOUND"):
            self.report.lines.append(f"DETECTION {str(path)!r} {reply!r}")
            self.detections += 1
            self.report.critical = True

    def root(self, path, required):
        if any(self.mounts[p] not in LOCAL for p in (path, *path.parents) if p in self.mounts):
            self.report.error(f"Excluded non-local or unknown root: {path}")
            return
        parent = os.open("/", DIRECTORY)
        try:
            for name in path.parts[1:-1]:
                child = os.open(name, DIRECTORY, dir_fd=parent)
                os.close(parent)
                parent = child
            if required and not stat.S_ISDIR(os.stat(path.name, dir_fd=parent, follow_symlinks=False).st_mode):
                self.report.error(f"Required root is not a directory: {path}")
                return
            self.entry(parent, path)
        except FileNotFoundError:
            if required:
                self.report.error(f"Missing required root: {path}")
            else:
                self.report.lines.append(f"Absent: {path}")
        except OSError as exc:
            self.report.error(f"{path}: {exc}")
        finally:
            os.close(parent)

    def run(self, config, kind):
        roots = config[kind]
        self.limit = self.limits[kind] * 2**20
        self.report.lines.extend([
            "Targets: " + ", ".join(roots),
            "Exclusions: symlinks, special/empty files and nested mounts. No cache exclusions.",
            f"Files over {self.limits[kind]} MiB and engine limit alerts count as incomplete.",
        ])
        try:
            for root in roots:
                self.root(Path(root), root in (config["home"], config["downloads"], "/etc", "/root", "/boot"))
        finally:
            self.report.lines.extend([
                f"Files scanned: {self.scanned}, skipped by type/empty: {self.skipped}, oversized: {self.oversized}",
                f"Malware detections: {self.detections}, blocked before inspection: {self.blocked}",
            ])
            self.report.summary.append(f"{self.detections} detections, {self.blocked} blocked")
            self.report.lines.append(self.pacer.pace(force=True))


def check(config, kind, report):
    status = subprocess.run(["systemctl", "is-active", "clamav-clamonacc.service"],
                            text=True, capture_output=True, timeout=15)
    report.lines.append(f"Downloads prevention configured, clamonacc: {status.stdout.strip() or 'unknown'}")
    if status.returncode:
        report.error("On-access protection inactive or unavailable")
    if Path(f"/var/lib/clamav/outdated-{config['versions']['clamav']}").exists():
        report.error("FreshClam reports an outdated engine. Update flake inputs and run buildchecked.")
    version = request(config["socket"])
    report.lines.append(f"Loaded engine / signature version / database date: {version}")
    date = datetime.strptime(version.split("/", 2)[2], "%a %b %d %H:%M:%S %Y")
    age = (datetime.now() - date).total_seconds() / 3600
    report.lines.append(f"Signature age: {age:.1f} hours")
    if age > 48 or age < -1:
        report.error("Stale database or clock error")
    cgroup = subprocess.check_output(
        ["systemctl", "show", "-p", "ControlGroup", "--value", "clamav-daemon.service"],
        text=True, timeout=15,
    ).strip()
    if not cgroup.endswith("/clamav-daemon.service"):
        raise RuntimeError("cannot meter clamd")
    pacer = Pacer(Path("/sys/fs/cgroup" + cgroup), config["cpuPercent"])
    Scanner(config, report, pacer).run(config, kind)
