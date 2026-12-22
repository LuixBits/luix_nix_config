"""Copy a report from stdin with desktop user privileges and no symlink traversal."""

import os
from pathlib import Path
import sys


def publish(home, kind, filename, data):
    if kind not in ("daily", "weekly") or Path(filename).name != filename:
        raise ValueError("invalid report path")
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    directory = os.open(home, flags)
    try:
        for name in ("Documents", "Security-Reports", kind):
            try:
                os.mkdir(name, 0o700, dir_fd=directory)
            except FileExistsError:
                pass
            child = os.open(name, flags, dir_fd=directory)
            os.close(directory)
            directory = child
            info = os.fstat(directory)
            if info.st_uid != os.getuid() or (name != "Documents" and info.st_mode & 0o077):
                raise PermissionError(f"unsafe owner or permissions on {name}")
        fd = os.open(filename, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=directory)
        with os.fdopen(fd, "wb") as output:
            output.write(data)
            output.flush()
            os.fsync(fd)
    finally:
        os.close(directory)


if __name__ == "__main__":
    if os.getuid() == 0:
        sys.exit("Refusing to publish as root")
    publish(*sys.argv[1:], sys.stdin.buffer.read())
