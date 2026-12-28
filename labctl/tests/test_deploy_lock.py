"""#2001: labctl's machine-wide containerlab lock says when it waits, and names who holds it."""
import threading
import time

from pyite import core


def test_deploy_lock_names_the_holder_while_waiting(tmp_path, monkeypatch, capsys):
    lock = tmp_path / "pyite-clab-deploy.lock"
    monkeypatch.setattr(core, "DEPLOY_LOCK", lock)
    monkeypatch.setattr(core, "RUN_DIR", tmp_path / "run")

    held = core._deploy_lock("deploying lab-a")          # the first deploy takes the lock and names itself
    assert "deploying lab-a, pid" in lock.read_text()

    got = {}

    def second():
        with core._deploy_lock("stopping lab-b") as f:
            got["took"] = time.monotonic()
            got["f"] = f

    t = threading.Thread(target=second)
    t.start()
    time.sleep(0.5)
    assert "took" not in got                             # it waits while the first holds the lock
    released = time.monotonic()
    held.close()
    t.join(timeout=5)
    assert got["took"] >= released
    err = capsys.readouterr().err
    assert "labctl: waiting for the deploy lock (held by deploying lab-a, pid" in err
    assert "stopping lab-b, pid" in lock.read_text()     # the new holder names itself for the next waiter


def test_deploy_lock_is_silent_when_free(tmp_path, monkeypatch, capsys):
    monkeypatch.setattr(core, "DEPLOY_LOCK", tmp_path / "pyite-clab-deploy.lock")
    with core._deploy_lock("deploying lab-c"):
        pass
    assert "waiting for the deploy lock" not in capsys.readouterr().err
