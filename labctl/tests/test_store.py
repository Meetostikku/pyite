"""Writes into labs/ and packs/ through the root helper where the web UI can't write (store.py, Gitea #2903).

The helper runs in this process on a temporary socket; "can't write" is stood in for by os.access in store."""
import os
import shutil
import tempfile
import threading
from pathlib import Path

import pytest

from pyite import core, packs, rootd, store


@pytest.fixture
def via_helper(monkeypatch, tmp_path):
    d = Path(tempfile.mkdtemp(prefix="st", dir="/tmp"))
    monkeypatch.setattr(rootd, "SOCKET", d / "s")
    monkeypatch.setattr(rootd, "LOG", tmp_path / "rootd.jsonl")
    monkeypatch.setattr(rootd, "allowed", lambda uid, gid: uid == os.getuid())
    monkeypatch.setenv("PYITE_ROOT_HELPER", "on")
    labs, pk = tmp_path / "labs", tmp_path / "packs"
    labs.mkdir(), pk.mkdir()
    monkeypatch.setattr(core, "LABS_DIR", labs)
    monkeypatch.setattr(core, "PACKS_DIR", pk)
    monkeypatch.setattr(core, "RUN_DIR", tmp_path / ".run")
    real = os.access
    monkeypatch.setattr(store.os, "access", lambda p, m: False if Path(p).is_relative_to(tmp_path) and m == os.W_OK
                        and not Path(p).is_relative_to(tmp_path / ".run") else real(p, m))
    ready, stop = threading.Event(), threading.Event()
    t = threading.Thread(target=rootd.serve, args=(d / "s", ready, stop), daemon=True)
    t.start()
    assert ready.wait(5)
    yield labs, pk, tmp_path / "rootd.jsonl"
    stop.set()
    t.join(5)
    shutil.rmtree(d, ignore_errors=True)


def test_writes_go_through_the_helper_with_no_size_limit(via_helper):
    labs, pk, log = via_helper
    big = b"x" * (3 * 2**20)   # more than one 2 MB frame: the data goes as a file descriptor
    store.write_bytes(pk / "acme" / "m" / "f.bin", big)
    assert (pk / "acme" / "m" / "f.bin").read_bytes() == big
    assert oct((pk / "acme" / "m" / "f.bin").stat().st_mode & 0o777) == "0o644"
    assert '"action":"fs.write"' in log.read_text()
    store.write_text(labs / "m" / "l" / "lab.yaml", "title: x\n")
    assert (labs / "m" / "l" / "lab.yaml").read_text() == "title: x\n"


def test_mkdir_rename_remove(via_helper):
    labs, pk, _ = via_helper
    store.mkdir(pk / "a" / "b")
    store.write_text(pk / "a" / "b" / "f", "1")
    store.rename(pk / "a", pk / "c")
    assert (pk / "c" / "b" / "f").read_text() == "1" and not (pk / "a").exists()
    store.copytree(pk / "c", pk / "d")
    assert (pk / "d" / "b" / "f").read_text() == "1"
    store.rmtree(pk / "c")
    store.unlink(pk / "d" / "b" / "f")
    assert not (pk / "c").exists() and not (pk / "d" / "b" / "f").exists()


@pytest.mark.parametrize("target, why", [
    ("/etc/pyite-test", "not inside labs/ or packs/"),
    ("{pk}", "not inside labs/ or packs/"),
    ("{pk}/../x", "not inside labs/ or packs/"),
    ("{pk}/link/f", "is a link"),
    ("relative/f", "not an absolute path"),
])
def test_refused(via_helper, target, why, tmp_path):
    labs, pk, _ = via_helper
    (tmp_path / "outside").mkdir()
    (pk / "link").symlink_to(tmp_path / "outside")
    with pytest.raises(core.LabError, match=why):
        rootd.call("fs.mkdir", {"path": target.format(pk=pk)})
    assert not any((tmp_path / "outside").iterdir())


def test_a_group_writable_mode_is_refused(via_helper):
    _, pk, _ = via_helper
    with pytest.raises(core.LabError, match="bad mode"):
        store.write_bytes(pk / "f", b"1", mode=0o666)


def test_a_pack_is_staged_in_run_where_packs_is_not_writable(via_helper, tmp_path):
    assert packs.incoming_dir() == tmp_path / ".run" / "incoming"


def test_off_writes_directly(monkeypatch, tmp_path):
    monkeypatch.setenv("PYITE_ROOT_HELPER", "off")
    monkeypatch.setattr(core, "PACKS_DIR", tmp_path)
    store.write_text(tmp_path / "x" / "f", "1") if (tmp_path / "x").mkdir() is None else None
    assert (tmp_path / "x" / "f").read_text() == "1"
    assert packs.incoming_dir() == tmp_path / ".incoming"
