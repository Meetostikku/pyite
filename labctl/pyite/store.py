"""Writes into labs/ and packs/ (ADR-0022, Gitea #2903): directly when this process may, else through the root helper.

On a Linux host the VM mounts labs/ and packs/ from the host over 9p, which keeps the host's owner and refuses
chgrp, so the web UI (user pyite-ui) can't write them. With root_helper on, the builder, pack import and plugins
write through these functions: the helper does the write (actions fs.*) after checking the path is inside labs/
or packs/ and no folder on the way is a link. Everywhere else (the CLI as the learner, the Mac's virtiofs, the
Windows VM's own copy, root_helper off) they are the plain os/shutil calls.
"""
from __future__ import annotations

import os
import shutil
import tempfile
from pathlib import Path

from . import core, priv


def areas() -> list[Path]:
    return [Path(os.path.realpath(core.LABS_DIR)), Path(os.path.realpath(core.PACKS_DIR))]


def _existing(p: Path) -> Path:
    while not p.exists() and p != p.parent:
        p = p.parent
    return p


def _via_helper(path) -> bool:
    if not priv.remote():
        return False
    p = Path(os.path.abspath(path))
    if not any(p == a or p.is_relative_to(a) for a in areas()):
        return False
    return not os.access(_existing(p if p.is_dir() else p.parent), os.W_OK)


def _call(action: str, params: dict, fds: list[int] | None = None):
    return priv._rootd().call(action, params, fds or [])


def write_bytes(path, data: bytes, mode: int | None = None) -> None:
    path = Path(path)
    if not _via_helper(path):
        path.write_bytes(data)
        if mode is not None:
            os.chmod(path, mode)
        return
    with tempfile.TemporaryFile() as f:   # the data goes as a file descriptor, so its size has no frame limit
        f.write(data)
        f.flush()
        f.seek(0)
        _call("fs.write", {"path": os.path.abspath(path), **({"mode": mode} if mode is not None else {})},
              [f.fileno()])


def write_text(path, text: str, mode: int | None = None) -> None:
    write_bytes(path, text.encode(), mode)


def mkdir(path, parents: bool = True, exist_ok: bool = True) -> None:
    path = Path(path)
    if not _via_helper(path):
        path.mkdir(parents=parents, exist_ok=exist_ok)
        return
    if path.is_dir() and exist_ok:
        return
    _call("fs.mkdir", {"path": os.path.abspath(path)})


def rmtree(path, ignore_errors: bool = False) -> None:
    path = Path(path)
    if not _via_helper(path):
        shutil.rmtree(path, ignore_errors=ignore_errors)
        return
    try:
        _call("fs.remove", {"path": os.path.abspath(path)})
    except core.LabError:
        if not ignore_errors:
            raise


def unlink(path, missing_ok: bool = True) -> None:
    path = Path(path)
    if not _via_helper(path):
        path.unlink(missing_ok=missing_ok)
        return
    if path.exists() or path.is_symlink():
        _call("fs.remove", {"path": os.path.abspath(path)})


def rename(src, dst) -> None:
    """Move a file or folder within labs/ or packs/ (shutil.move's job when both are there)."""
    src, dst = Path(src), Path(dst)
    if not (_via_helper(src) or _via_helper(dst)):
        shutil.move(str(src), str(dst))
        return
    _call("fs.rename", {"src": os.path.abspath(src), "dst": os.path.abspath(dst)})


def copytree(src, dst, ignore=None) -> None:
    """Copy a folder into labs/ or packs/, links not followed out (as shutil.copytree(symlinks=False))."""
    src, dst = Path(src), Path(dst)
    if not _via_helper(dst):
        shutil.copytree(src, dst, symlinks=False, ignore=ignore)
        return
    for top, dirs, files in os.walk(src):
        rel = Path(top).relative_to(src)
        skip = set(ignore(top, dirs + files)) if ignore else set()
        dirs[:] = [d for d in dirs if d not in skip]
        mkdir(dst / rel)
        for name in files:
            if name not in skip:
                write_bytes(dst / rel / name, (Path(top) / name).read_bytes())
