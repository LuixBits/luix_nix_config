"""Install SIGA images and JS as app-local files so relative imports work."""

import os
from pathlib import Path
import sys
import tempfile


def materialize(source, target):
    source, target = Path(source), Path(target)
    target.mkdir(parents=True, exist_ok=True)
    for src in sorted(source.rglob("*")):
        if not src.is_file() or src.suffix not in {".png", ".svg", ".js"}:
            continue
        relative = src.relative_to(source)
        parent = target
        for part in relative.parts[:-1]:
            parent = parent / part
            if parent.is_symlink():
                raise ValueError(f"Asset directory must not be a symlink: {parent}")
            parent.mkdir(exist_ok=True)
        dest = target / relative
        content = src.read_bytes()
        if not dest.is_symlink() and dest.is_file() and dest.read_bytes() == content:
            continue
        temporary = None
        try:
            with tempfile.NamedTemporaryFile(dir=parent, prefix=".siga-asset-", delete=False) as stream:
                temporary = Path(stream.name)
                stream.write(content)
            temporary.chmod(0o644)
            os.replace(temporary, dest)
        finally:
            if temporary is not None:
                temporary.unlink(missing_ok=True)


if __name__ == "__main__":
    materialize(*sys.argv[1:])
