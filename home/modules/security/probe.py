"""Check fanotify enforcement as the desktop user, without executing the sample."""

import errno
import hashlib
import os
from pathlib import Path
import secrets
import signal
import sys
import time


# Official 68-byte fixture from https://www.eicar.org/download-anti-malware-testfile/
# Keep the test signature out of the source file and compiled bytecode.
EICAR = b"".join((rb"X5O!P%@AP[4\PZX54(P^)7CC)7}$", b"EICAR-STANDARD-", b"ANTIVIRUS-TEST-FILE!$H+H*"))
EICAR_SHA256 = "275a021bbfb6489e54d471899f7db9d1663fc695ec2fe2a2c4538aabf651fd0f"
MARKER = Path("/run/clamav/eicar")


def marker_time():
    try:
        return MARKER.stat().st_mtime_ns
    except FileNotFoundError:
        return 0


def read_back(directory, name):
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    with os.fdopen(fd, "rb") as file:
        return file.read(69)


def attempt(directory):
    name = f".clamav-probe-{secrets.token_hex(16)}.txt"
    fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=directory)
    created = os.fstat(fd)
    try:
        with os.fdopen(fd, "wb") as file:
            file.write(b"control")
            file.flush()
            if read_back(directory, name) != b"control":
                raise RuntimeError("clean control read failed")
            file.seek(0)
            file.write(EICAR)

        # VirusEvent runs before clamd sends the verdict. A permissions error
        # alone could also indicate an unrelated access restriction.
        before = marker_time()
        try:
            read_back(directory, name)
        except PermissionError as error:
            if error.errno != errno.EPERM:
                raise
            if marker_time() <= before:
                raise RuntimeError("access denied without a fresh ClamAV EICAR event")
            return True
        return False
    finally:
        if os.path.samestat(created, os.stat(name, dir_fd=directory, follow_symlinks=False)):
            os.unlink(name, dir_fd=directory)
        else:
            raise RuntimeError("probe file was replaced")


def probe(downloads):
    if len(EICAR) != 68 or hashlib.sha256(EICAR).hexdigest() != EICAR_SHA256:
        raise RuntimeError("EICAR fixture checksum mismatch")
    directory = os.open(downloads, os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        # An active clamonacc service may still be installing its watches.
        for retry in range(6):
            if retry:
                time.sleep(2)
            if attempt(directory):
                return
        raise RuntimeError("EICAR remained readable")
    finally:
        os.close(directory)


def timeout(*_):
    raise TimeoutError("timed out waiting for on-access protection")


if __name__ == "__main__":
    if len(sys.argv) != 2 or os.geteuid() == 0:
        sys.exit("Run as the desktop user with the Downloads directory as argument")
    # Unwind and clean up the fixture before the caller's 60-second deadline.
    signal.signal(signal.SIGALRM, timeout)
    signal.alarm(45)
    try:
        probe(sys.argv[1])
    except (OSError, RuntimeError) as error:
        sys.exit(f"On-access verification failed for UID {os.geteuid()} ({error})")
    finally:
        signal.alarm(0)
    print(f"UID {os.geteuid()} read the clean control. ClamAV detected EICAR and blocked the read.")
