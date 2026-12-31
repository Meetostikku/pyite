"""The root helper's actions (ADR-0022, "The actions"): each checks its parameters, resolves the lab and node
itself and runs the priv.py function in-process. rootd.py calls run() with the caller's request.

A caller never sends a container name, a host path or a program for a host tool. It names a lab by id, a node
in it, and typed fields. The few actions that take a pid (netns.run, netns.popen and node.connect with `pid`)
check that it is the first process of a lab node with the caller's prefix.
"""
from __future__ import annotations

import contextlib
import os
import re
import shutil
import subprocess
import threading
import time
from pathlib import Path

import yaml

from . import clabsrc, core, priv, rootd

HANDLED = object()   # the action sent its own reply (a spawn)

LAB_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,120}")
PATH_RE = re.compile(r"/[A-Za-z0-9._/-]{1,255}")
SIGNALS = {"TERM": 15, "KILL": 9, "INT": 2}


def _str(p: dict, key: str, rx: re.Pattern | None = None, required: bool = True) -> str | None:
    v = p.get(key)
    if v is None and not required:
        return None
    if not isinstance(v, str) or (rx is not None and not rx.fullmatch(v)):
        raise rootd.Refused(f"bad {key}")
    return v


def _argv(p: dict) -> list[str]:
    a = p.get("argv")
    if not isinstance(a, list) or not a or not all(isinstance(x, str) for x in a) or len(a) > 512:
        raise rootd.Refused("bad argv")
    return a


def _timeout(p: dict, default: int, cap: int = 3600) -> int:
    t = p.get("timeout", default)
    if t is None:
        return default
    if not isinstance(t, (int, float)) or not 0 < t <= cap:
        raise rootd.Refused("bad timeout")
    return int(t)


def _lab(p: dict):
    lid = _str(p, "lab", LAB_ID)
    try:
        lab = core.find_lab(lid)
    except core.LabError as e:
        raise rootd.Refused(str(e)) from None
    if lab.reading:
        raise rootd.Refused(f"{lid} is a reading, not a lab")
    return lab


def _node(p: dict):
    lab = _lab(p)
    node = _str(p, "node")
    if node not in lab.nodes:
        raise rootd.Refused(f"lab {lab.id} has no node {node!r}")
    return lab, node


_PIDS: dict = {"t": 0.0, "pids": {}}
_pid_lock = threading.Lock()


def _lab_pids() -> dict[int, str]:
    """{first pid: prefix label} of every running containerlab node, kept 3 s."""
    with _pid_lock:
        if time.monotonic() - _PIDS["t"] < 3:
            return _PIDS["pids"]
        ids = priv.docker_read(["ps", "-q", "--filter", "label=containerlab"]).stdout.split()
        pids = {}
        if ids:
            r = priv.docker_read(["inspect", "-f", '{{.State.Pid}} {{index .Config.Labels "' + core.PREFIX_LABEL + '"}}', *ids])
            for line in r.stdout.splitlines():
                pid, _, prefix = line.strip().partition(" ")
                if pid.isdigit() and pid != "0":
                    pids[int(pid)] = "" if prefix == "<no value>" else prefix
        _PIDS.update(t=time.monotonic(), pids=pids)
        return pids


def _lab_pid(p: dict) -> int:
    pid = p.get("pid")
    if not isinstance(pid, int) or pid <= 1:
        raise rootd.Refused("bad pid")
    if _lab_pids().get(pid) != core.lab_prefix():
        _PIDS["t"] = 0.0   # a node that just started: look once more
        if _lab_pids().get(pid) != core.lab_prefix():
            raise rootd.Refused("that pid is not a lab node of this session")
    return pid


def _netns_target(p: dict) -> int:
    if "pid" in p:
        return _lab_pid(p)
    lab, node = _node(p)
    return core.pid(lab, node)


def _done(r: subprocess.CompletedProcess) -> dict:
    return {"returncode": r.returncode, "stdout": r.stdout or "", "stderr": r.stderr or ""}


# ---------------------------------------------------------------- spawns

def _spawn(argv: list[str], p: dict, fds: list[int], conn, **popen):
    """Start argv on the caller's fds, reply with its pid, then serve the control channel until it ends."""
    kinds = p.get("stdio") or []
    if not isinstance(kinds, list) or len(kinds) != 3 or kinds.count("fd") != len(fds):
        raise rootd.Refused("bad stdio")
    given = iter(fds)
    std = []
    for k in kinds:
        if k == "fd":
            std.append(next(given))
        elif k == "null":
            std.append(subprocess.DEVNULL)
        elif k == "stdout":
            std.append(subprocess.STDOUT)
        else:
            raise rootd.Refused("bad stdio")
    if std[0] is subprocess.STDOUT or std[1] is subprocess.STDOUT:
        raise rootd.Refused("bad stdio")
    proc = subprocess.Popen(argv, stdin=std[0], stdout=std[1], stderr=std[2], close_fds=True, **popen)
    for fd in fds:   # the child has them now
        with contextlib.suppress(OSError):
            os.close(fd)
    fds.clear()
    rootd.send(conn, {"ok": True, "result": {"pid": proc.pid}})

    def wait():
        rc = proc.wait()
        with contextlib.suppress(OSError):
            rootd.send(conn, {"exit": rc})
            conn.shutdown(2)   # wakes the control loop below
    threading.Thread(target=wait, daemon=True).start()
    try:
        while proc.poll() is None:
            msg, extra = rootd.recv(conn)
            for fd in extra:
                os.close(fd)
            if msg is None:
                break
            sig = SIGNALS.get(msg.get("signal"))
            if sig and proc.poll() is None:
                proc.send_signal(sig)
    except (OSError, ConnectionError, rootd.Refused, ValueError):
        pass
    finally:
        if proc.poll() is None:   # the caller went away: its process goes too
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
    return HANDLED


# ---------------------------------------------------------------- the actions

def a_status(p, fds, conn):
    return {"protocol": rootd.PROTOCOL, "pid": os.getpid(), "uptime": round(time.time() - _START, 1)}


def a_lab_start(p, fds, conn):
    return priv.lab_start(_lab(p))


def a_lab_reset(p, fds, conn):
    return priv.lab_reset(_lab(p))


def a_lab_destroy(p, fds, conn):
    return priv.lab_destroy(_lab(p))


def a_history_ensure(p, fds, conn):
    priv.history_ensure(_lab(p))


def a_history_stop(p, fds, conn):
    priv.history_stop(_lab(p))


def a_docker_read(p, fds, conn):
    args = p.get("args")
    if not isinstance(args, list) or not all(isinstance(a, str) for a in args):
        raise rootd.Refused("bad args")
    if any(a.startswith("--host") or a.startswith("-H") or a.startswith("--context") or a == "-c" for a in args):
        raise rootd.Refused("no docker connection options")
    t = p.get("timeout")
    return _done(priv.docker_read(args, timeout=_timeout(p, 600) if t is not None else None))


def a_node_pid(p, fds, conn):
    lab, node = _node(p)
    return core.pid(lab, node)


def a_node_exec(p, fds, conn):
    lab, node = _node(p)
    user = _str(p, "user", re.compile(r"[A-Za-z0-9_.-]{1,32}"), required=False)
    inp = p.get("input")
    if inp is not None and not isinstance(inp, str):
        raise rootd.Refused("bad input")
    return _done(priv.node_exec(lab, node, _argv(p), input=inp, stdin=bool(p.get("stdin")), user=user,
                                detach=bool(p.get("detach")), timeout=_timeout(p, 60)))


def a_node_popen(p, fds, conn):
    lab, node = _node(p)
    return _spawn(priv._exec_argv(lab.container(node), _argv(p), False, None, False), p, fds, conn)


def a_node_shell(p, fds, conn):
    lab, node = _node(p)
    term = _str(p, "term", priv.TERM_RE, required=False)
    return _spawn(priv._exec_argv(lab.container(node), _argv(p), False, None, False, tty=True, term=term), p, fds, conn,
                  start_new_session=True)


def a_node_pause(p, fds, conn):
    lab, node = _node(p)
    return _done(priv.node_pause(lab, node, bool(p.get("pause")), timeout=_timeout(p, 20, 120)))


def a_netns_run(p, fds, conn):
    argv = _argv(p)
    return _done(core.sh(priv._netns_argv(_netns_target(p), argv), timeout=_timeout(p, 10, 120)))


def a_netns_popen(p, fds, conn):
    argv = _argv(p)
    env = {"TZ": "UTC", "PATH": "/usr/sbin:/usr/bin:/sbin:/bin"} if p.get("utc") else None
    return _spawn(priv._netns_argv(_netns_target(p), argv), p, fds, conn, env=env)


def a_node_connect(p, fds, conn):
    port = p.get("port")
    if not isinstance(port, int) or not 0 < port < 65536:
        raise rootd.Refused("bad port")
    t = p.get("timeout", 10)
    if not isinstance(t, (int, float)) or not 0 < t <= 60:
        raise rootd.Refused("bad timeout")
    try:
        s = priv.netns_connect(_netns_target(p), port, float(t))
    except priv.NetnsError as e:
        raise core.LabError(f"the node's namespace: {e}") from None
    fd = os.dup(s.fileno())
    s.close()
    return None, [fd]


def a_node_read(p, fds, conn):
    lab, node = _node(p)
    path = _str(p, "path", PATH_RE)
    if ".." in path.split("/"):
        raise rootd.Refused("bad path")
    return priv.node_read_file(lab, node, path, core.pid(lab, node))


def a_capture_open(p, fds, conn):
    lab, node = _node(p)
    iface = _str(p, "iface", priv.IFACE_RE)
    tool = _str(p, "tool")
    if tool not in priv.CAPTURE_KINDS:
        raise rootd.Refused("bad tool")
    bpf = p.get("bpf") or ""
    if not isinstance(bpf, str) or len(bpf) > 2000:
        raise rootd.Refused("bad filter")
    detail = _str(p, "detail", re.compile(r"auto|full|summary"), required=False) or "auto"
    save = _str(p, "save", core.CAPTURE_ID, required=False)
    count = p.get("count") or 0
    if not isinstance(count, int) or not 0 <= count <= 10_000_000:
        raise rootd.Refused("bad count")
    if tool == "tcpdump":
        argv = core.tcpdump_argv(lab, node, iface, bpf, pcap=bool(p.get("pcap")), count=count)
    elif tool == "tshark":
        argv = core.tshark_argv(lab, node, iface, bpf, detail, save=core.capture_file(lab, save, new=True) if save else None)
    else:
        from . import pdu
        argv = pdu.argv(core.pid(lab, node), iface, bpf, core.DECODE_AS)
    return _spawn(argv, p, fds, conn)


def a_capture_reap(p, fds, conn):
    priv.capture_reap()


ACTIONS = {
    "helper.status": a_status,
    "lab.start": a_lab_start, "lab.reset": a_lab_reset, "lab.destroy": a_lab_destroy,
    "history.ensure": a_history_ensure, "history.stop": a_history_stop,
    "docker.read": a_docker_read,
    "node.pid": a_node_pid, "node.exec": a_node_exec, "node.popen": a_node_popen, "node.shell": a_node_shell,
    "node.pause": a_node_pause, "node.connect": a_node_connect, "node.read": a_node_read,
    "netns.run": a_netns_run, "netns.popen": a_netns_popen,
    "capture.open": a_capture_open, "capture.reap": a_capture_reap,
}
_START = time.time()


def a_pack_allow(p, fds, conn):
    """Record the learner's allowance of a pack's settings beyond the policy: the helper renders and checks each
    of the pack's labs itself and keeps what it found (topopolicy.ALLOWED). `pack_allow: cli` in settings.yaml
    takes it from the web UI: then only root (sudo labctl packs --allow) may."""
    from . import topopolicy
    pack = _str(p, "pack", core.PACK_ID)
    uid = rootd.PEER_UID.get()
    if core.settings().get("pack_allow") == "cli" and uid != 0:
        raise rootd.Refused("this install allows packs from the command line only: sudo labctl packs --allow " + pack)
    dirs = [d for d in core.pack_dirs() if d.name == pack]
    if not dirs:
        raise rootd.Refused(f"no installed pack {pack}")
    root = Path(os.path.realpath(dirs[0]))
    found = {}
    for lab in core.all_labs(include_off=True):
        if lab.reading or not Path(os.path.realpath(lab.path)).is_relative_to(root):
            continue
        topo_file = core.render(lab)
        lines = topopolicy.problems(lab, yaml.safe_load(topo_file.read_bytes()), topo_file)
        if lines:
            found[lab.id] = lines
    topopolicy.allow(pack, found, -1 if uid is None else uid)
    return {"pack": pack, "labs": found}


ACTIONS["pack.allow"] = a_pack_allow


# ---------------------------------------------------------------- writes into labs/ and packs/ (store.py, #2903)

def _fs_path(p: dict, key: str = "path") -> Path:
    """An absolute path inside labs/ or packs/ (not the folder itself) with no link on the way: the web UI may
    write there on a Mac, so the helper writes nothing it couldn't."""
    from . import store
    raw = _str(p, key)
    if not raw.startswith("/") or "\0" in raw or len(raw) > 4096:
        raise rootd.Refused(f"{key}: not an absolute path")
    path = Path(os.path.normpath(raw))
    area = next((a for a in store.areas() if path.is_relative_to(a) and path != a), None)
    if area is None:
        raise rootd.Refused(f"{key}: not inside labs/ or packs/")
    cur = area
    for part in path.relative_to(area).parts[:-1]:
        cur = cur / part
        if cur.is_symlink():
            raise rootd.Refused(f"{key}: {cur} is a link")
    if path.is_symlink():
        raise rootd.Refused(f"{key}: {path} is a link")
    return path


def a_fs_write(p, fds, conn):
    path = _fs_path(p)
    if len(fds) != 1:
        raise rootd.Refused("fs.write needs the data as one file descriptor")
    mode = p.get("mode", 0o644)
    if not isinstance(mode, int) or mode & ~0o777 or mode & 0o022:
        raise rootd.Refused("bad mode")
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.rootd-{os.getpid()}")
    with os.fdopen(os.dup(fds[0]), "rb") as src:
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode)
        try:
            with os.fdopen(fd, "wb") as out:
                shutil.copyfileobj(src, out)
            os.chmod(tmp, mode)
            os.replace(tmp, path)
        except BaseException:
            with contextlib.suppress(OSError):
                os.unlink(tmp)
            raise
    return {"path": str(path)}


def a_fs_mkdir(p, fds, conn):
    path = _fs_path(p)
    path.mkdir(parents=True, exist_ok=True)
    return {"path": str(path)}


def a_fs_remove(p, fds, conn):
    path = _fs_path(p)
    if path.is_dir():
        shutil.rmtree(path)
    elif path.exists():
        path.unlink()
    return {"path": str(path)}


def a_fs_rename(p, fds, conn):
    src, dst = _fs_path(p, "src"), _fs_path(p, "dst")
    if not src.exists():
        raise core.LabError(f"no {src}")
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.move(str(src), str(dst))
    return {"path": str(dst)}


ACTIONS.update({"fs.write": a_fs_write, "fs.mkdir": a_fs_mkdir, "fs.remove": a_fs_remove, "fs.rename": a_fs_rename})


def run(action, params: dict, fds: list[int], conn):
    fn = ACTIONS.get(action)
    if fn is None:
        raise rootd.Refused(f"unknown action {action!r}")
    if not isinstance(params, dict):
        raise rootd.Refused("bad params")
    prefix = params.get("prefix") or ""
    if not isinstance(prefix, str) or (prefix and not core._PREFIX_RE.match(prefix)):
        raise rootd.Refused("bad prefix")
    tags = _image_tags(params.get("image_tags"))
    token = core.PREFIX_OVERRIDE.set(prefix)
    ttoken = clabsrc.IMAGE_MAP_OVERRIDE.set(tags)
    try:
        return fn(params, fds, conn)
    finally:
        clabsrc.IMAGE_MAP_OVERRIDE.reset(ttoken)
        core.PREFIX_OVERRIDE.reset(token)


def _image_tags(raw) -> str:
    """The caller's PYITE_IMAGE_TAG_MAP (a lab test's own image tags, Gitea #2898): each entry a pyite/ build that
    images.yaml has. The tags still go through the topology policy and are never pulled. None given: none."""
    if raw is None:
        return ""
    if not isinstance(raw, str) or len(raw) > 4000:
        raise rootd.Refused("bad image_tags")
    import yaml
    builds = set((yaml.safe_load((core.REPO / "images.yaml").read_text()) or {}).get("builds") or {})
    for item in filter(None, (x.strip() for x in raw.split(","))):
        m = clabsrc._MAP_ITEM.fullmatch(item)
        if not m or m[1].removeprefix("pyite/") not in builds:
            raise rootd.Refused(f"image_tags: {item!r} isn't pyite/<an image PYITE builds>=<tag>")
    return raw
