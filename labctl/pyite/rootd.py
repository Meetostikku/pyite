"""pyite-rootd: the root helper (ADR-0022, migration step 2).

One Unix socket, a fixed list of actions, every request logged. A caller names a lab (by id), a node in it
and typed parameters; the helper loads the lab itself and runs the action through priv.py in-process.

Wire format, both ways: a 4-byte big-endian length, then that many bytes of JSON (at most MAX_FRAME).
File descriptors ride on the first byte of a frame (SCM_RIGHTS).

    request   {"v": 1, "action": "node.exec", "params": {...}}            + the child's stdio fds for a spawn
    reply     {"ok": true, "result": ...} | {"ok": false, "error": "...", "kind": "lab" | "refused" | "timeout"}
              node.connect's reply carries the connected socket's fd.

A spawn (node.popen, node.shell, netns.popen, capture.open) keeps its connection open as the control
channel: the helper sends {"exit": rc} when the process ends; the caller may send {"signal": "TERM"} or
{"signal": "KILL"}; when the caller closes the connection, a process that is still running is killed.

Who may call: root, and members of the `pyite` group (SO_PEERCRED). Run by systemd socket activation
(pyite-rootd.socket, LISTEN_FDS) or `labctl rootd --socket PATH` in the foreground.
"""
from __future__ import annotations

import contextlib
import contextvars
import grp
import json
import os
import signal
import socket
import struct
import subprocess
import sys
import threading
import time
from pathlib import Path

from . import core

PROTOCOL = 1
MAX_FRAME = 2 * 1024 * 1024
MAX_FDS = 3
SOCKET = Path(os.environ.get("PYITE_ROOTD_SOCK", "/run/pyite/rootd.sock"))
LOG = Path(os.environ.get("PYITE_ROOTD_LOG", "/var/log/pyite/rootd.jsonl"))
GROUP = "pyite"

# True inside the helper while it serves a request: priv.py then runs the action itself
IN_HELPER: contextvars.ContextVar[bool] = contextvars.ContextVar("pyite_in_helper", default=False)
PEER_UID: contextvars.ContextVar[int | None] = contextvars.ContextVar("pyite_peer_uid", default=None)   # the caller


class Refused(Exception):
    """A request the helper won't run (unknown action, bad parameters, a caller not allowed)."""


class HelperDown(core.LabError):
    """The helper isn't running or didn't answer: the message says how to start it."""


# ---------------------------------------------------------------- frames

def send(sock: socket.socket, obj: dict, fds: list[int] = ()) -> None:
    data = json.dumps(obj, separators=(",", ":")).encode()
    if len(data) > MAX_FRAME:
        raise Refused(f"message over {MAX_FRAME // 1024 // 1024} MB")
    frame = struct.pack(">I", len(data)) + data
    if fds:
        n = socket.send_fds(sock, [frame], list(fds))
        if n < len(frame):
            sock.sendall(frame[n:])
    else:
        sock.sendall(frame)


def recv(sock: socket.socket) -> tuple[dict | None, list[int]]:
    """One frame, and the fds that came with it; (None, []) at a clean end of the connection."""
    head, fds, _, _ = socket.recv_fds(sock, 4, MAX_FDS)
    if not head:
        return None, []
    while len(head) < 4:
        more = sock.recv(4 - len(head))
        if not more:
            raise ConnectionError("connection closed inside a frame")
        head += more
    (n,) = struct.unpack(">I", head)
    if n > MAX_FRAME:
        for fd in fds:
            os.close(fd)
        raise Refused(f"message over {MAX_FRAME // 1024 // 1024} MB")
    buf = bytearray()
    while len(buf) < n:
        chunk = sock.recv(min(65536, n - len(buf)))
        if not chunk:
            raise ConnectionError("connection closed inside a frame")
        buf += chunk
    return json.loads(buf), fds


# ---------------------------------------------------------------- the client

def connect(path: Path | None = None) -> socket.socket:
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        s.connect(str(path or SOCKET))
    except OSError as e:   # not there, nobody listening, not allowed to connect
        s.close()
        raise HelperDown(f"the PYITE root helper isn't answering on {path or SOCKET} ({e.strerror or e}). "
                         "Start it with `sudo systemctl start pyite-rootd.socket`; its log is "
                         "`journalctl -u pyite-rootd`.") from None
    return s


def call(action: str, params: dict, fds: list[int] = (), keep: bool = False):
    """One request. Returns the result, or (result, reply fds, socket) with keep=True (a spawn, node.connect)."""
    s = connect()
    try:
        tags = os.environ.get("PYITE_IMAGE_TAG_MAP", "").strip()   # a lab test's own image tags (#1643, #2898)
        send(s, {"v": PROTOCOL, "action": action,
                 "params": {**params, "prefix": core.lab_prefix(), **({"image_tags": tags} if tags else {})}}, fds)
        reply, rfds = recv(s)
    except BaseException:
        s.close()
        raise
    if reply is None:
        s.close()
        raise HelperDown("the PYITE root helper closed the connection without an answer (see journalctl -u pyite-rootd)")
    if not reply.get("ok"):
        s.close()
        for fd in rfds:
            os.close(fd)
        if reply.get("kind") == "timeout":
            raise subprocess.TimeoutExpired(action, reply.get("timeout") or 0)
        raise core.LabError(reply.get("error") or "the root helper refused the request")
    if keep:
        return reply.get("result"), rfds, s
    s.close()
    for fd in rfds:
        os.close(fd)
    return reply.get("result")


def completed(r: dict) -> subprocess.CompletedProcess:
    return subprocess.CompletedProcess(r.get("args") or [], r["returncode"], r.get("stdout", ""), r.get("stderr", ""))


class RemoteProc:
    """A process the helper started, seen as a subprocess.Popen: stdout/stderr pipes, poll, wait, terminate.
    Its stdio are fds this process made (pipes, a pty, a file) and handed over in the request."""

    def __init__(self, action: str, params: dict, stdin=None, stdout=None, stderr=None, text: bool = False, **_ignored):
        self.returncode = None
        self.stdin = self.stdout = self.stderr = None
        self._sock = None   # set once the helper accepts: a refusal raises before (Gitea #2910)
        give, mine, kinds = [], [], []
        for name, spec, mode in (("in", stdin, "w"), ("out", stdout, "r"), ("err", stderr, "r")):
            if spec is subprocess.DEVNULL:
                kinds.append("null")
            elif spec is subprocess.STDOUT:
                kinds.append("stdout")
            elif spec is subprocess.PIPE:
                r, w = os.pipe()
                child, parent = (r, w) if mode == "w" else (w, r)
                give.append(child)
                mine.append(child)
                f = os.fdopen(parent, mode + ("" if text else "b"), **({"encoding": "utf-8", "errors": "replace"} if text else {}))
                setattr(self, "std" + name, f)
                kinds.append("fd")
            elif spec is None:
                give.append({"in": 0, "out": 1, "err": 2}[name])
                kinds.append("fd")
            else:
                give.append(spec if isinstance(spec, int) else spec.fileno())
                kinds.append("fd")
        try:
            result, _, self._sock = call(action, {**params, "stdio": kinds}, give, keep=True)
        finally:
            for fd in mine:
                os.close(fd)
        self.pid = result.get("pid") if isinstance(result, dict) else None
        self._lock = threading.Lock()

    def _read_exit(self, block: bool) -> None:
        with self._lock:
            if self.returncode is not None:
                return
            self._sock.setblocking(block)
            try:
                while True:
                    msg, fds = recv(self._sock)
                    for fd in fds:
                        os.close(fd)
                    if msg is None:
                        self.returncode = -9 if self.returncode is None else self.returncode
                        return
                    if "exit" in msg:
                        self.returncode = msg["exit"]
                        return
            except BlockingIOError:
                return
            except (ConnectionError, OSError):
                self.returncode = -9
            finally:
                with contextlib.suppress(OSError):
                    self._sock.setblocking(True)

    def poll(self):
        self._read_exit(False)
        return self.returncode

    def wait(self, timeout: float | None = None):
        if timeout is None:
            self._read_exit(True)
            return self.returncode
        end = time.monotonic() + timeout
        while self.poll() is None:
            if time.monotonic() > end:
                raise subprocess.TimeoutExpired("remote process", timeout)
            time.sleep(0.05)
        return self.returncode

    def send_signal(self, sig: str) -> None:
        if self.returncode is None:
            with contextlib.suppress(OSError):
                send(self._sock, {"signal": sig})

    def terminate(self):
        self.send_signal("TERM")

    def kill(self):
        self.send_signal("KILL")

    def close(self):
        if self._sock is not None:
            with contextlib.suppress(OSError):
                self._sock.close()

    def __del__(self):
        self.close()


# ---------------------------------------------------------------- the server

def _peer(conn: socket.socket) -> tuple[int, int, int]:
    """(pid, uid, gid) of the process at the other end, from the kernel (SO_PEERCRED; LOCAL_PEERCRED on macOS,
    where only the unit tests run, pid 0)."""
    if hasattr(socket, "SO_PEERCRED"):
        return struct.unpack("3i", conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i")))
    raw = conn.getsockopt(0, 0x001, struct.calcsize("IIh16I") + 8)   # SOL_LOCAL, LOCAL_PEERCRED: struct xucred
    _, uid, ngroups = struct.unpack_from("IIh", raw)
    gid = struct.unpack_from("I", raw, struct.calcsize("IIh") + (-struct.calcsize("IIh")) % 4)[0] if ngroups else -1
    return 0, uid, gid


def allowed(uid: int, gid: int) -> bool:
    """Root, or a member of group pyite (its primary group or a supplementary one)."""
    if uid == 0:
        return True
    try:
        g = grp.getgrnam(GROUP)
    except KeyError:
        return False
    if gid == g.gr_gid:
        return True
    try:
        import pwd
        return pwd.getpwuid(uid).pw_name in g.gr_mem
    except KeyError:
        return False


_log_lock = threading.Lock()


def audit(entry: dict) -> None:
    line = json.dumps({"t": round(time.time(), 3), **entry}, separators=(",", ":"), default=str)
    print(f"pyite-rootd: {line}", file=sys.stderr, flush=True)
    with _log_lock, contextlib.suppress(OSError):
        LOG.parent.mkdir(parents=True, exist_ok=True)
        with open(LOG, "a") as f:
            f.write(line + "\n")


def _summary(params: dict) -> dict:
    """What the log keeps of a request: everything but bulk input."""
    return {k: (f"<{len(v)} chars>" if k == "input" and isinstance(v, str) else v) for k, v in params.items()}


def _serve_conn(conn: socket.socket) -> None:
    from . import actions_rootd
    fds: list[int] = []
    try:
        pid, uid, gid = _peer(conn)
        try:
            req, fds = recv(conn)
        except (Refused, ValueError) as e:
            audit({"peer": [pid, uid], "refused": str(e)})
            send(conn, {"ok": False, "error": str(e), "kind": "refused"})
            return
        if req is None:
            return
        action, params = req.get("action"), req.get("params") or {}
        entry = {"peer": [pid, uid], "action": action, "params": _summary(params)}
        if not allowed(uid, gid):
            audit({**entry, "refused": "caller not root or in group pyite"})
            send(conn, {"ok": False, "error": "not allowed: run as root or as a member of group pyite", "kind": "refused"})
            return
        if req.get("v") != PROTOCOL:
            audit({**entry, "refused": f"protocol {req.get('v')}"})
            send(conn, {"ok": False, "error": f"protocol {req.get('v')} (this helper speaks {PROTOCOL}): restart labctl ui",
                        "kind": "refused"})
            return
        IN_HELPER.set(True)
        PEER_UID.set(uid)
        try:
            out = actions_rootd.run(action, params, fds, conn)
        except Refused as e:
            audit({**entry, "refused": str(e)})
            send(conn, {"ok": False, "error": str(e), "kind": "refused"})
            return
        except subprocess.TimeoutExpired as e:
            audit({**entry, "timeout": e.timeout})
            send(conn, {"ok": False, "error": f"timed out after {e.timeout}s", "kind": "timeout", "timeout": e.timeout})
            return
        except Exception as e:   # a LabError, or a bug: the caller gets the message, the log the type
            audit({**entry, "error": f"{type(e).__name__}: {e}"})
            send(conn, {"ok": False, "error": str(e) or type(e).__name__, "kind": "lab"})
            return
        finally:
            for fd in fds:
                with contextlib.suppress(OSError):
                    os.close(fd)
            fds = []
        audit({**entry, "ok": True})
        if out is not actions_rootd.HANDLED:
            result, rfds = out if isinstance(out, tuple) else (out, [])
            send(conn, {"ok": True, "result": result}, rfds)
            for fd in rfds:
                os.close(fd)
    except (ConnectionError, OSError) as e:
        print(f"pyite-rootd: connection: {e}", file=sys.stderr, flush=True)
    finally:
        for fd in fds:
            with contextlib.suppress(OSError):
                os.close(fd)
        with contextlib.suppress(OSError):
            conn.close()


def _listener(path: Path | None) -> socket.socket:
    if path is None and os.environ.get("LISTEN_PID") == str(os.getpid()) and int(os.environ.get("LISTEN_FDS", "0")) >= 1:
        return socket.socket(fileno=3)   # systemd socket activation: the first passed fd
    path = path or SOCKET
    path.parent.mkdir(parents=True, exist_ok=True)
    with contextlib.suppress(FileNotFoundError):
        path.unlink()
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    old = os.umask(0o117)   # srw-rw----
    try:
        s.bind(str(path))
    finally:
        os.umask(old)
    with contextlib.suppress(KeyError, PermissionError):
        os.chown(path, 0, grp.getgrnam(GROUP).gr_gid)
    s.listen(64)
    return s


def serve(path: Path | None = None, ready: threading.Event | None = None, stop: threading.Event | None = None) -> None:
    """Accept connections until `stop` (tests) or forever; one thread per connection."""
    os.umask(0o002)   # what the helper writes under .run stays writable by the web UI's group (setgid folders)
    s = _listener(path)
    audit({"start": True, "protocol": PROTOCOL, "pid": os.getpid()})
    if stop is None:
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    if stop is None:   # the real helper, not a test's: it follows containerlab events too (labctl agent, ADR-0022)
        IN_HELPER.set(True)
        from . import agent
        agent.start_in_helper()
    if ready:
        ready.set()
    s.settimeout(0.2 if stop else None)
    try:
        while not (stop and stop.is_set()):
            try:
                conn, _ = s.accept()
            except TimeoutError:
                continue
            conn.settimeout(None)
            threading.Thread(target=_serve_conn, args=(conn,), daemon=True).start()
    finally:
        s.close()
