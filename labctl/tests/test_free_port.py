"""scripts/ci/free-port.py: the UI test server's port is free and held, not worked out from the run number (#1717)."""
import fcntl
import os
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

FREE_PORT = Path(__file__).resolve().parents[2] / "scripts" / "ci" / "free-port.py"


def run(tmp_path, lo, hi, *cmd, **kw):
    return subprocess.Popen([sys.executable, str(FREE_PORT), str(lo), str(hi), "--", *cmd],
                            env={"FREE_PORT_LOCKS": str(tmp_path), "PATH": "/usr/bin:/bin"},
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, **kw)


_HELD = []   # this process's range locks, held until it exits: no other test process takes the same ports


def free_range(n):
    """n ports in a row that nothing holds now, and that no other test process will pick (Gitea #1772: unit (3.12)
    and unit (3.15) ran this file at once on one Mac, both took 42000-42001 from a fixed scan start, and each one's
    free-port.py, locking in its own tmp_path, gave the other's ports away). The scan starts at an offset from this
    process's pid, and the range is held by a lock in the shared temp folder for as long as the process lives."""
    lo_all, hi_all = 40000, 48000
    span = (hi_all - lo_all) // n
    start = os.getpid() * 7919 % span
    for k in range(span):
        lo = lo_all + ((start + k) % span) * n
        lock = os.open(os.path.join(tempfile.gettempdir(), f"pyite-test-free-port.{lo}.lock"), os.O_CREAT | os.O_RDWR, 0o666)
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            os.close(lock)
            continue
        ok = True
        for p in range(lo, lo + n):
            with socket.socket() as s:
                try:
                    s.bind(("127.0.0.1", p))
                except OSError:
                    ok = False
                    break
        if ok:
            _HELD.append(lock)
            return lo
        os.close(lock)
    raise RuntimeError("no free range")


def test_a_listening_port_is_skipped(tmp_path):
    lo = free_range(2)
    with socket.socket() as busy:   # as the orphan Chrome held 9334
        busy.bind(("127.0.0.1", lo))
        busy.listen()
        r = run(tmp_path, lo, lo + 1, "sh", "-c", 'echo "$PYITE_UI_TEST_PORT"')
        out, err = r.communicate(timeout=20)
    assert r.returncode == 0, err
    assert out.strip() == str(lo + 1)


def test_two_runs_at_once_get_different_ports_and_hold_them_while_they_run(tmp_path):
    lo = free_range(2)
    first = run(tmp_path, lo, lo + 1, "sh", "-c", 'echo "$PYITE_UI_TEST_PORT"; sleep 3')
    time.sleep(1)   # the first one holds its port's lock now (its command still runs)
    second = run(tmp_path, lo, lo + 1, "sh", "-c", 'echo "$PYITE_UI_TEST_PORT"')
    o2, _ = second.communicate(timeout=20)
    o1, _ = first.communicate(timeout=20)
    assert {o1.strip(), o2.strip()} == {str(lo), str(lo + 1)}
    third = run(tmp_path, lo, lo, "sh", "-c", 'echo "$PYITE_UI_TEST_PORT"')   # the first one ended: free again
    assert third.communicate(timeout=20)[0].strip() == str(lo)


def test_no_free_port_fails_clearly(tmp_path):
    lo = free_range(1)
    with socket.socket() as busy:
        busy.bind(("127.0.0.1", lo))
        busy.listen()
        r = run(tmp_path, lo, lo, "true")
        _, err = r.communicate(timeout=20)
    assert r.returncode != 0 and f"no free port in {lo}-{lo}" in err
