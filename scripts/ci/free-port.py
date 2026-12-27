#!/usr/bin/env python3
"""free-port.py LO HI [--env NAME] -- COMMAND...: run COMMAND with NAME (default PYITE_UI_TEST_PORT) set to a TCP port
in LO..HI that nothing listens on now and that no other free-port.py run holds (Gitea #1717).

A port worked out from the run number (8100 + run % 250 * 6 + shard) was never checked: a process left listening on
it (an orphan headless Chrome's --remote-debugging-port) failed the UI server's bind and the whole train. Here each
port has a lock file; the lock is taken without waiting, kept open across the exec, and so held until COMMAND ends:
overlapping runs and shards never get the same port, and a port taken by anything else (refused bind or an answered
connect) is skipped. Keep LO..HI apart from other users of ports (prehandover's uislot: 8300-8999).
"""
import fcntl
import os
import socket
import sys
import tempfile


def in_use(port):
    """Something listens on port (a connect is answered) or holds it (a bind is refused)."""
    with socket.socket() as c:
        c.settimeout(0.5)
        if c.connect_ex(("127.0.0.1", port)) == 0:
            return True
    for host in ("127.0.0.1", ""):
        with socket.socket() as s:
            try:
                s.bind((host, port))
            except OSError:
                return True
    return False


def pick(lo, hi, locks):
    """(port, the open lock fd) for the first free port, from a start that varies by process; None if none is."""
    n = hi - lo + 1
    start = os.getpid() % n
    for k in range(n):
        port = lo + (start + k) % n
        fd = os.open(os.path.join(locks, f"pyite-free-port.{port}.lock"), os.O_CREAT | os.O_RDWR, 0o666)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            os.close(fd)
            continue
        if in_use(port):
            os.close(fd)
            continue
        return port, fd
    return None


def main(argv):
    if "--" not in argv:
        sys.exit(__doc__)
    i = argv.index("--")
    opts, cmd = argv[:i], argv[i + 1:]
    env = "PYITE_UI_TEST_PORT"
    if "--env" in opts:
        j = opts.index("--env")
        env = opts[j + 1]
        del opts[j:j + 2]
    if len(opts) != 2 or not cmd:
        sys.exit(__doc__)
    lo, hi = int(opts[0]), int(opts[1])
    got = pick(lo, hi, os.environ.get("FREE_PORT_LOCKS", tempfile.gettempdir()))
    if got is None:
        sys.exit(f"free-port: no free port in {lo}-{hi}")
    port, fd = got
    os.set_inheritable(fd, True)   # the lock lives as long as COMMAND does
    os.environ[env] = str(port)
    print(f"free-port: {env}={port}", file=sys.stderr, flush=True)
    os.execvp(cmd[0], cmd)


if __name__ == "__main__":
    main(sys.argv[1:])
