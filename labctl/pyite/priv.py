"""The one place labctl runs anything that needs root (ADR-0022, migration step 1).

Every command that needs root or the Docker socket (which is the same thing) goes through a function here:
`docker exec` in a lab node, `nsenter` into a node's network namespace for `ip` and `tc`, live captures,
containerlab, Docker queries, the storage labs' block devices, kernel modules, and the root child processes
(the flow-history recorder, the Wi-Fi radio setup). test_priv_choke_point.py fails the build when a module
outside this one starts such a command itself.

With `root_helper: off` (the default) every function runs in-process, as root, exactly as the code it replaced
did: the same argv, the same timeouts, through `core.sh`. With `root_helper: on` (step 2), the actions a web
server may ask for (ADR-0022, "The actions") go to pyite-rootd (rootd.py, actions_rootd.py) over its socket,
and the deploy and stop internals refuse to run outside the helper: lab_start, lab_reset and lab_destroy run
them there as a whole.

The functions check what they are asked to run (a tool from a short list, a node that exists in the lab),
so that the helper in step 2 can keep these checks as its first line of defense.
"""
from __future__ import annotations

import os
import re
import signal
import socket
import subprocess
import sys
import threading
from pathlib import Path

from . import core

# ---------------------------------------------------------------- local or through the helper

def remote() -> bool:
    """Whether actions go to pyite-rootd: the `root_helper: on` setting (/etc/pyite/settings.yaml, or
    PYITE_ROOT_HELPER=on|off for one process), and not inside the helper itself."""
    from . import rootd
    if rootd.IN_HELPER.get():
        return False
    v = os.environ.get("PYITE_ROOT_HELPER") or core.settings().get("root_helper") or "off"
    return str(v).lower() in ("on", "true", "yes", "1")


def _in_helper() -> bool:
    from . import rootd
    return rootd.IN_HELPER.get()


def _rootd():
    from . import rootd
    return rootd


def _where(lab, node: str | None = None) -> dict:
    return {"lab": lab.id, **({"node": node} if node is not None else {})}


def _helper_only(what: str) -> None:
    """Deploy and stop internals run inside the helper (lab.start, lab.reset, lab.destroy), never as a request."""
    if remote():
        raise core.LabError(f"{what} runs only inside the root helper (ADR-0022): this is a labctl bug")


# ---------------------------------------------------------------- a lab's lifecycle

def lab_start(lab) -> list[str]:
    """core.start: deploy the lab (a series joins at that lab); the ids of labs whose solutions it applied."""
    return _rootd().call("lab.start", _where(lab)) if remote() else core.start(lab)


def lab_reset(lab) -> list[str]:
    return _rootd().call("lab.reset", _where(lab)) if remote() else core.reset(lab)


def lab_destroy(lab) -> str:
    return _rootd().call("lab.destroy", _where(lab)) if remote() else core.destroy(lab)


def pack_allow(pack: str) -> dict | None:
    """Record in the root helper that the learner allowed a pack's settings beyond the topology policy
    (ADR-0022 question 4). Nothing to record with root_helper off: labctl deploys as before."""
    return _rootd().call("pack.allow", {"pack": pack}) if remote() else None


def history_ensure(lab) -> None:
    """Start the lab's flow-history recorder if it isn't running (history.ensure)."""
    from . import history
    return _rootd().call("history.ensure", _where(lab)) if remote() else history.ensure(lab)


def history_stop(lab) -> None:
    from . import history
    return _rootd().call("history.stop", _where(lab)) if remote() else history.stop(lab)


# ---------------------------------------------------------------- Docker, read only

# Docker subcommands that only read: ("ps",), ("inspect",), ("image", "inspect"), ...
DOCKER_READ = {("ps",), ("inspect",), ("image", "inspect"), ("container", "inspect"), ("volume", "ls")}


def docker_read(args: list[str], timeout: int | None = None) -> subprocess.CompletedProcess:
    """`docker ps` / `docker inspect` / `docker image inspect` / `docker container inspect` / `docker volume ls`.
    `timeout`: core.sh's own default when not given."""
    if tuple(args[:1]) not in DOCKER_READ and tuple(args[:2]) not in DOCKER_READ:
        raise core.LabError(f"not a read-only docker command: docker {' '.join(args[:2])}")
    if remote():
        return _rootd().completed(_rootd().call("docker.read", {"args": list(args), "timeout": timeout}))
    return core.sh(["docker", *args]) if timeout is None else core.sh(["docker", *args], timeout=timeout)


def node_pid(lab, node: str) -> int:
    """The pid of the node's first process, for entering its namespaces (core.pid calls this; the
    functions here call core.pid, so a test that stands in for core.pid still does)."""
    if remote():
        return int(_rootd().call("node.pid", _where(lab, node)))
    r = docker_read(["inspect", "-f", "{{.State.Pid}}", lab.container(node)])
    if r.returncode or not r.stdout.strip().isdigit() or r.stdout.strip() == "0":
        raise core.LabError(f"node {node} is not running")
    return int(r.stdout.strip())


# ---------------------------------------------------------------- commands in a node (docker exec)

CONTAINER_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]*")


TERM_RE = re.compile(r"[a-z0-9-]+")


def _exec_argv(container: str, argv: list[str], stdin: bool, user: str | None, detach: bool, tty: bool = False,
               term: str | None = None) -> list[str]:
    if not CONTAINER_RE.fullmatch(container or ""):
        raise core.LabError(f"bad container name {container!r}")
    if not argv:
        raise core.LabError("nothing to run")
    if term is not None and not TERM_RE.fullmatch(term):
        raise core.LabError(f"bad TERM {term!r}")
    flags = (["-d"] if detach else []) + (["-it"] if tty else ["-i"] if stdin else []) + (["-u", user] if user else []) \
        + (["-e", f"TERM={term}"] if term else [])
    return ["docker", "exec", *flags, container, *argv]


def _node_container(lab, node: str) -> str:
    if node not in lab.nodes:
        raise core.LabError(f"lab {lab.id} has no node '{node}'")
    return lab.container(node)


def node_exec(lab, node: str, argv: list[str], *, input: str | None = None, stdin: bool = False,
              user: str | None = None, detach: bool = False, timeout: int = 60) -> subprocess.CompletedProcess:
    """argv in a lab node (`docker exec`). `stdin` (or `input`) passes -i; `user` -u; `detach` -d."""
    a = _exec_argv(_node_container(lab, node), argv, stdin or input is not None, user, detach)
    if remote():
        return _rootd().completed(_rootd().call("node.exec", {**_where(lab, node), "argv": list(argv), "input": input,
                                                              "stdin": stdin, "user": user, "detach": detach,
                                                              "timeout": timeout}))
    # input only when there is some, so the call reads as the code it replaced (and as tests stand in for core.sh)
    return core.sh(a, timeout=timeout, input=input) if input is not None else core.sh(a, timeout=timeout)


def node_popen(lab, node: str, argv: list[str], **popen) -> subprocess.Popen:
    """argv in a lab node, still running: its output read while it runs (probes, runs)."""
    if remote():
        _node_container(lab, node)
        return _rootd().RemoteProc("node.popen", {**_where(lab, node), "argv": list(argv)}, **popen)
    return subprocess.Popen(_exec_argv(_node_container(lab, node), argv, False, None, False), **popen)


def node_shell_popen(lab, node: str, argv: list[str], term: str | None = None, **popen) -> subprocess.Popen:
    """An interactive session in a node (`docker exec -it`), on the pty the caller passes as its stdio: the
    UI's terminal. Through the helper, the pty's fds go with the request."""
    if remote():
        _node_container(lab, node)
        return _rootd().RemoteProc("node.shell", {**_where(lab, node), "argv": list(argv), "term": term}, **popen)
    return subprocess.Popen(_exec_argv(_node_container(lab, node), argv, False, None, False, tty=True, term=term), **popen)


def node_execvp(lab, node: str, argv: list[str]):
    """Replace this process with an interactive session in the node (`labctl connect`). Through the helper the
    session runs on this terminal and labctl exits with its code."""
    if remote():
        _node_container(lab, node)
        p = _rootd().RemoteProc("node.shell", {**_where(lab, node), "argv": list(argv), "term": None})
        sys.exit(p.wait())
    a = _exec_argv(_node_container(lab, node), argv, False, None, False, tty=True)
    os.execvp(a[0], a)


def container_exec(container: str, argv: list[str], timeout: int = 60) -> subprocess.CompletedProcess:
    """argv in a container named by Docker itself (stop's NFS unmount, which finds the containers by
    their mounts). Only from lab lifecycle code, which runs inside the helper."""
    _helper_only("container_exec")
    return core.sh(_exec_argv(container, argv, False, None, False), timeout=timeout)


# ---------------------------------------------------------------- Docker, changes

def docker_rm(containers: list[str]) -> subprocess.CompletedProcess:
    _helper_only("docker_rm")
    for c in containers:
        if not CONTAINER_RE.fullmatch(c):
            raise core.LabError(f"bad container name {c!r}")
    return core.sh(["docker", "rm", "-f", *containers])


VOLUME_RE = re.compile(r"[0-9a-f]{64}")


def docker_volume_rm(volumes: list[str]) -> subprocess.CompletedProcess:
    """Remove anonymous volumes (Docker's 64-hex names) only."""
    _helper_only("docker_volume_rm")
    for v in volumes:
        if not VOLUME_RE.fullmatch(v):
            raise core.LabError(f"not an anonymous volume: {v!r}")
    return core.sh(["docker", "volume", "rm", *volumes])


def node_pause(lab, node: str, pause: bool = True, timeout: int = 20) -> subprocess.CompletedProcess:
    """Freeze (`docker pause`) or thaw (`docker unpause`) a node: the hang fault."""
    if remote():
        _node_container(lab, node)
        return _rootd().completed(_rootd().call("node.pause", {**_where(lab, node), "pause": bool(pause), "timeout": timeout}))
    return core.sh(["docker", "pause" if pause else "unpause", _node_container(lab, node)], timeout=timeout)


def image_has_file(image: str, path: str, timeout: int = 60) -> subprocess.CompletedProcess:
    """`test -f path` in a throwaway container of the image (an FRR image's daemons file)."""
    _helper_only("image_has_file")
    return core.sh(["docker", "run", "--rm", "--entrypoint", "test", image, "-f", path], timeout=timeout)


# ---------------------------------------------------------------- containerlab

def clab(lab, action: str, timeout: int = 300, env: dict | None = None) -> subprocess.CompletedProcess:
    """`containerlab deploy --reconfigure` or `containerlab destroy --cleanup` of the lab's rendered topology.
    `env`: variables added for the deploy (the lab's page origins)."""
    _helper_only("containerlab")
    topo = lab.topo_file
    if _in_helper():   # the root helper deploys a checked, root-only copy (ADR-0022, topopolicy.py)
        from . import topopolicy
        if action == "deploy":
            topo = topopolicy.stage(lab)
        elif topopolicy.staged_topo(lab).is_file():
            topo = topopolicy.staged_topo(lab)
    if action == "deploy":
        return core.sh(["containerlab", "deploy", "-t", str(topo), "--reconfigure"], timeout=timeout,
                       **({"env": env} if env else {}))
    if action == "destroy":
        return core.sh(["containerlab", "destroy", "-t", str(topo), "--cleanup"], timeout=timeout)
    raise core.LabError(f"unknown containerlab action {action!r}")


def clab_events() -> subprocess.Popen:
    """`containerlab events` as JSON lines, for labctl agent."""
    _helper_only("containerlab events")
    return subprocess.Popen(["containerlab", "events", "--format", "json"], stdout=subprocess.PIPE, text=True)


# ---------------------------------------------------------------- a node's network namespace

NETNS_TOOLS = ("ip", "tc")


def _netns_argv(pid: int, argv: list[str]) -> list[str]:
    if not argv or argv[0] not in NETNS_TOOLS:
        raise core.LabError(f"not allowed in a node's namespace: {argv[:1]}")
    return ["nsenter", "-t", str(int(pid)), "-n", *argv]


def netns(lab, node: str, argv: list[str], timeout: int = 10) -> subprocess.CompletedProcess:
    """The VM's own `ip` or `tc` inside the node's network namespace (the node may have neither)."""
    if remote():
        _netns_argv(1, argv)
        return _rootd().completed(_rootd().call("netns.run", {**_where(lab, _node_name(lab, node)), "argv": list(argv),
                                                              "timeout": timeout}))
    return core.sh(_netns_argv(core.pid(lab, _node_name(lab, node)), argv), timeout=timeout)


def netns_at(pid: int, argv: list[str], timeout: int = 10) -> subprocess.CompletedProcess:
    """As netns, for a caller that already has the node's pid (a live check reads it once). The helper checks
    that the pid is a lab node's."""
    if remote():
        _netns_argv(pid, argv)
        return _rootd().completed(_rootd().call("netns.run", {"pid": int(pid), "argv": list(argv), "timeout": timeout}))
    return core.sh(_netns_argv(pid, argv), timeout=timeout)


def netns_popen(lab, node: str, argv: list[str], **popen) -> subprocess.Popen:
    """As netns, still running (`ip monitor`)."""
    if remote():
        _netns_argv(1, argv)
        return _rootd().RemoteProc("netns.popen", {**_where(lab, _node_name(lab, node)), "argv": list(argv),
                                                   "utc": "TZ" in (popen.get("env") or {})}, **popen)
    return subprocess.Popen(_netns_argv(core.pid(lab, _node_name(lab, node)), argv), **popen)


def netns_popen_at(pid: int, argv: list[str], **popen) -> subprocess.Popen:
    if remote():
        _netns_argv(pid, argv)
        return _rootd().RemoteProc("netns.popen", {"pid": int(pid), "argv": list(argv),
                                                   "utc": "TZ" in (popen.get("env") or {})}, **popen)
    return subprocess.Popen(_netns_argv(pid, argv), **popen)


def _node_name(lab, node: str) -> str:
    if node not in lab.nodes:
        raise core.LabError(f"lab {lab.id} has no node '{node}'")
    return node


class NetnsError(OSError):
    """The node's namespace couldn't be entered (it stopped or restarted)."""


def netns_connect(pid: int, port: int, timeout: float = 10, name: str = "the node") -> socket.socket:
    """A TCP connection to 127.0.0.1:<port> (else [::1]:<port>) inside the network namespace of `pid` (a lab
    node's web page, webproxy.py). setns moves only the calling thread, so a short-lived thread enters the
    namespace, connects and ends; the socket stays in the namespace it was made in. In step 2 the helper
    connects and passes the socket back."""
    if remote():
        try:
            _, fds, s = _rootd().call("node.connect", {"pid": int(pid), "port": int(port), "timeout": timeout}, keep=True)
        except core.LabError as e:
            raise (NetnsError if "namespace" in str(e) else OSError)(f"nothing answers on {name} port {port} ({e})") from None
        s.close()
        if not fds:
            raise OSError(f"nothing answers on {name} port {port}")
        sock = socket.socket(fileno=fds[0])
        sock.settimeout(timeout)
        return sock
    box: dict = {}

    def work():
        try:
            fd = os.open(f"/proc/{int(pid)}/ns/net", os.O_RDONLY)
            try:
                os.setns(fd, os.CLONE_NEWNET)
            finally:
                os.close(fd)
        except OSError as e:
            box["netns"] = e
            return
        for fam, addr in ((socket.AF_INET, ("127.0.0.1", int(port))), (socket.AF_INET6, ("::1", int(port)))):
            s = socket.socket(fam, socket.SOCK_STREAM)
            s.settimeout(timeout)
            try:
                s.connect(addr)
                box["sock"] = s
                return
            except OSError as e:
                s.close()
                box["err"] = e
    t = threading.Thread(target=work, daemon=True, name=f"netns-{name}-{port}")
    t.start()
    t.join(timeout * 2 + 1)
    if "netns" in box:
        raise NetnsError(f"nothing answers on {name} port {port} ({box['netns']})")
    if "sock" not in box:
        raise OSError(f"nothing answers on {name} port {port} ({box.get('err', 'timed out')})")
    return box["sock"]


def node_read_file(lab, node: str, path: str, pid: int) -> str:
    """A small text file inside a node (a lab CA's certificate): read through /proc/<pid>/root, else `cat`."""
    if remote():
        return _rootd().call("node.read", {**_where(lab, node), "path": path})
    try:
        with open(f"/proc/{int(pid)}/root{path}", encoding="utf-8", errors="replace") as f:
            return f.read(1 << 20)
    except OSError:
        r = node_exec(lab, node, ["cat", path], timeout=10)
        return (r.stdout or "") if r.returncode == 0 else ""


# ---------------------------------------------------------------- captures

CAPTURE_TOOLS = ("tcpdump", "tshark")


CAPTURE_KINDS = ("tcpdump", "tshark", "pdu")


def capture_open(lab, node: str, iface: str, tool: str, *, bpf: str = "", pcap: bool = False, count: int = 0,
                 detail: str = "auto", save: str | None = None, **popen):
    """A live capture on a node's interface, still running, its packets on stdout:
    - tcpdump: text lines, or a pcap with pcap=True (`count` packets, 0 for no limit);
    - tshark: the decoded tree at `detail`, also saved to .run/<lab>/captures/<save>.pcapng when `save` names one;
    - pdu: one JSON document per packet (pdu.py).
    The filter goes after `--` or `-f`, never among the options. Through the helper with root_helper on."""
    if tool not in CAPTURE_KINDS:
        raise core.LabError(f"unknown capture tool {tool!r}")
    if not IFACE_RE.fullmatch(iface or ""):
        raise core.LabError(f"bad interface name {iface!r}")
    _node_name(lab, node)
    opts = {"bpf": str(bpf or ""), "pcap": bool(pcap), "count": int(count or 0),
            "detail": detail if detail in ("full", "summary") else "auto", "save": save}   # tshark_argv: anything else is auto
    if remote():
        return _rootd().RemoteProc("capture.open", {**_where(lab, node), "iface": iface, "tool": tool, **opts}, **popen)
    if tool == "tcpdump":
        argv = core.tcpdump_argv(lab, node, iface, opts["bpf"], pcap=opts["pcap"], count=opts["count"])
    elif tool == "tshark":
        argv = core.tshark_argv(lab, node, iface, opts["bpf"], opts["detail"],
                                save=core.capture_file(lab, save, new=True) if save else None)
    else:
        from . import pdu
        argv = pdu.argv(core.pid(lab, node), iface, opts["bpf"], core.DECODE_AS)
    return subprocess.Popen(argv, **popen)


IFACE_RE = re.compile(r"[A-Za-z0-9_.@/-]{1,32}")


def compile_filter_argv(expr: str) -> list[str]:
    """tcpdump's own BPF compile of a filter (`-ddd`), for the recorder's raw sockets."""
    return ["tcpdump", "-i", "lo", "-ddd", expr]


def compile_filter(expr: str) -> subprocess.CompletedProcess:
    """Only in the recorder, a root child of the helper."""
    return subprocess.run(compile_filter_argv(expr), capture_output=True, text=True, timeout=30)


def capture_reap() -> None:
    """Flow-overlay tshark processes left by a previous UI server (killed without cleanup) keep
    capturing forever with nobody reading. They are re-parented to init; stop them. History
    recorders are left alone: they are meant to outlive the server."""
    if remote():
        return _rootd().call("capture.reap", {})
    for d in Path("/proc").iterdir():
        if not d.name.isdigit():
            continue
        try:
            argv = (d / "cmdline").read_bytes().split(b"\0")
            ppid = int((d / "stat").read_text().rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            continue
        # tshark rewrites its argv ("separator=|" reads back as "separator", "|"): match loosely
        if ppid == 1 and argv[:1] == [b"tshark"] and b"fields" in argv and b"-Q" in argv and any(x.startswith(b"separator") for x in argv):
            try:
                os.kill(int(d.name), signal.SIGTERM)
            except OSError:
                pass


# ---------------------------------------------------------------- root child processes

PYITE_DIR = Path(__file__).resolve().parent


def recorder_popen(argv: list[str], **popen) -> subprocess.Popen:
    """The flow-history recorder (recorder.py), a root child that opens raw sockets in the lab's nodes. Started
    by history.ensure, which goes to the helper as a whole (history_ensure)."""
    _helper_only("the flow-history recorder")
    if len(argv) < 3 or argv[0] != sys.executable or Path(argv[1]).resolve() != PYITE_DIR / "recorder.py":
        raise core.LabError("not the flow-history recorder")
    return subprocess.Popen(argv, **popen)


def radios_child(cmd: str, payload: str, timeout: int = 60) -> subprocess.CompletedProcess:
    """radios.py's root child (ADR-0018): it enters node namespaces and talks nl80211."""
    _helper_only("the radios child")
    if cmd not in ("setup", "delete"):
        raise core.LabError(f"unknown radios step {cmd!r}")
    return subprocess.run([sys.executable, "-I", str(PYITE_DIR / "radios.py"), cmd], input=payload,
                          capture_output=True, text=True, timeout=timeout)


# ---------------------------------------------------------------- the VM's kernel: modules and block devices

MODULE_RE = re.compile(r"[a-z0-9_]+")


def modprobe(mod: str, args: list[str]) -> bool:
    _helper_only("modprobe")
    if not MODULE_RE.fullmatch(mod):
        raise core.LabError(f"bad module name {mod!r}")
    return subprocess.run(["modprobe", mod, *args], capture_output=True).returncode == 0


BLOCK_TOOLS = ("blkid", "mount", "umount", "swapoff", "dmsetup", "losetup")


def block(argv: list[str]) -> subprocess.CompletedProcess:
    """A storage lab's block devices (core.disks_release): blkid, mount, umount, swapoff, dmsetup, losetup."""
    _helper_only("block-device tools")
    if not argv or argv[0] not in BLOCK_TOOLS:
        raise core.LabError(f"not a block-device tool: {argv[:1]}")
    return core.sh(argv)
