"""A lab's web pages in the browser.

Grafana, Prometheus, a load balancer's stats page or a learner's own web server run inside lab nodes,
which the Mac can't reach. A lab declares the pages it wants shown, in lab.yaml or series.yaml:

    web:
      - {node: monitor, port: 3000, label: Grafana}
      - {node: monitor, port: 9090, label: Prometheus, path: /targets}

and `labctl ui` serves each one on its own origin, `http://<topology>--<node>--<port>.localhost:8081/`.

- **Declared, not open.** Only declared node:port pairs of a running lab are served; anything else is a
  404. It is never a general proxy into the lab network.
- **Its own origin.** Lab pages never run in the UI's origin (8080), where their scripts could call
  /api/* (exec, levers, solutions), and each page gets its own host name, so pages are isolated from the
  UI and from each other (cookies, storage), and apps run at `/` with no path rewriting. Browsers resolve
  every `*.localhost` name to the loopback address (RFC 6761): Chrome, Firefox and Safari (macOS's own
  resolver answers for them too).
- **The same guard as the UI.** Host must match the pattern (a rebound DNS name is refused), an Origin
  must be the page's own, and a cross-site request that isn't a top-level navigation is refused. No CORS:
  upstream Access-Control-* headers are dropped, cookies are kept host-only, and only the page itself may
  frame the page (PYITE never frames lab pages).
- **Reached where it listens.** A worker thread enters the node's network namespace (os.setns) and
  connects to 127.0.0.1:<port> there, so a service bound to the node's loopback needs no change and
  nothing new listens on the management network.

HTTP/1.1 with streaming bodies (chunked or not, server-sent events), redirects passed through, and
WebSocket upgrades (Grafana Live) relayed as raw bytes once both sides agree.

Two more kinds of page (Gitea #1483, #1484):

- **A Kubernetes Service** (`service: kube-system/hubble-ui`): the page lives in a pod behind a Service,
  not on the node's loopback. labctl keeps a `kubectl port-forward --address 127.0.0.1` running inside the
  node, on a loopback port of its own (forward_port), restarted when it exits; it lives in the node, so it
  stops with the lab. The page is named after the Service: `<lab>--hubble-ui--80.localhost:8081`.
- **HTTPS** (`tls: {ca: /path/in/node}`): the proxy speaks TLS to the page and checks its certificate
  against the lab's own CA, read from a node, and the name (`server_name`, default the node, or
  `<service>.<namespace>.svc`). Only that CA is trusted, and verification is never turned off: a page
  whose certificate doesn't check out is a 502 that says why. The browser still sees the page's own
  http://…localhost:8081 origin.
"""
from __future__ import annotations

import fcntl
import hashlib
import json
import os
import re
import selectors
import shlex
import socket
import ssl
import subprocess
import sys
import threading
import time
from http.client import parse_headers
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from types import SimpleNamespace

from . import core
from .vblocks import workbook_of

PORT = int(os.environ.get("PYITE_WEB_PORT", "8081"))
# Page ports, for browsers that reach the VM by a name of its own (Windows: pyite.mshome.net, set in
# PYITE_UI_HOSTS by vm/up.ps1), where *.localhost can't point at the VM and no wildcard name exists:
# each page gets a port of its own from this range on that name, which is still an origin of its own.
# The port is fixed per page (Gitea #1565: OIDC and SAML need exact URLs): page_port() works it out from
# the page's name and keeps it in PAGE_REGISTRY. On when PYITE_UI_HOSTS is set (default 8101-8999), or
# set PYITE_WEB_PAGE_PORTS=8101-8999 (or "off").
_ALT = os.environ.get("PYITE_WEB_PAGE_PORTS") or ("8101-8999" if os.environ.get("PYITE_UI_HOSTS", "").strip() else "off")
PAGE_PORTS = [] if _ALT == "off" else list(range(int(_ALT.split("-")[0]), int(_ALT.split("-")[-1]) + 1))
# the host names (without port) a page port answers to: the UI's extra names and the loopback names
ALT_HOSTS = {h.strip().lower().rsplit(":", 1)[0] for h in os.environ.get("PYITE_UI_HOSTS", "").split(",") if h.strip()} \
    | {"localhost", "127.0.0.1", "[::1]"}
SUFFIX = ".localhost"
LABEL = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?")             # one DNS label
HOST = re.compile(r"([a-z0-9][a-z0-9-]*)\.localhost(?::(\d{1,5}))?")    # <label>.localhost[:port]
LINK = re.compile(r"\]\(web:([^)\s:]+):(\d+)\)")                          # workbook [Open Grafana](web:monitor:3000)
HOP = {"connection", "keep-alive", "proxy-connection", "proxy-authenticate", "proxy-authorization", "te",
       "trailer", "trailers", "transfer-encoding", "upgrade", "expect", "content-length"}
TTL = 3.0   # seconds a route table or a container PID is reused before docker is asked again


# ---------------------------------------------------------------- declarations

FIELDS = {"node", "port", "label", "path", "service", "tls"}
TLS_FIELDS = {"ca", "ca_node", "server_name"}
DNS1123 = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?")          # a Kubernetes name or namespace
SERVER_NAME = re.compile(r"[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?")


def split_service(svc) -> tuple[str, str] | None:
    """`namespace/name` (or `name`, in namespace default) -> (namespace, name); None when malformed."""
    if not isinstance(svc, str):
        return None
    ns, _, name = svc.rpartition("/")
    ns = ns or "default"
    return (ns, name) if DNS1123.fullmatch(ns) and DNS1123.fullmatch(name) and len(name) <= 63 else None


def declared(lab) -> list[dict]:
    """The lab's `web:` list, each with its path defaulted to / and `ref`, the name its host name and its
    workbook links use: the Service's name for a Service page, else the node."""
    out = []
    for w in lab.data.get("web") or []:
        if isinstance(w, dict):
            d = {"node": w.get("node"), "port": w.get("port"), "label": str(w.get("label") or ""),
                 "path": str(w.get("path") or "/")}
            svc = split_service(w.get("service")) if w.get("service") is not None else None
            if svc:
                d["service"] = f"{svc[0]}/{svc[1]}"
            if isinstance(w.get("tls"), dict):
                d["tls"] = dict(w["tls"])
            d["ref"] = svc[1] if svc else d["node"]
            out.append(d)
    return out


def host_label(lab, ref: str, port: int) -> str:
    """The page's own host name label: one per topology (a series shares one), node (or Service) and port.
    Building the URL and looking a request up both go through here, so a shortened name (fit_label) is the
    page's name."""
    return fit_label(f"{lab.clab_name}--{ref}--{int(port)}".lower(), f"--{ref}--{int(port)}".lower())


MAX_LABEL = 63   # one DNS label (RFC 1035 §2.3.4)


def fit_label(name: str, tail: str = "") -> str:
    """`name` if it fits one DNS label, else a shorter one, the same every time: its head, a dash and 8 hex
    digits of its SHA-1, then `tail` (the node and port) when that still leaves room for a readable head.
    Only a session's prefix makes names this long (#317): `<prefix>--<topology>--<node>--<port>`."""
    if len(name) <= MAX_LABEL:
        return name
    h = hashlib.sha1(name.encode()).hexdigest()[:8]
    if tail and name.endswith(tail) and MAX_LABEL - len(tail) - 9 >= 12:
        head = name[:MAX_LABEL - len(tail) - 9].rstrip("-")
        return f"{head}-{h}{tail}"
    return f"{name[:MAX_LABEL - 9].rstrip('-')}-{h}"


def validate(lab) -> list[str]:
    raw = lab.data.get("web")
    if raw is None:
        return []
    if not isinstance(raw, list):
        return ["web: must be a list of {node, port, label, path?, service?, tls?}"]
    errs, seen = [], set()
    for i, w in enumerate(raw):
        where = f"web #{i + 1}"
        if not isinstance(w, dict):
            errs.append(f"{where}: must be a mapping {{node, port, label, path?, service?, tls?}}")
            continue
        unknown = set(w) - FIELDS
        if unknown:
            errs.append(f"{where}: unknown field(s) {', '.join(sorted(unknown))}")
        node, port = w.get("node"), w.get("port")
        if node not in lab.nodes:
            errs.append(f"{where}: unknown node {node!r}")
        if not isinstance(port, int) or isinstance(port, bool) or not 1 <= port <= 65535:
            errs.append(f"{where}: port must be a number from 1 to 65535, not {port!r}")
        if not str(w.get("label") or "").strip():
            errs.append(f"{where}: needs a label (the button's name, e.g. Grafana)")
        path = w.get("path", "/")
        if not isinstance(path, str) or not path.startswith("/") or any(c in path for c in " \t\r\n#"):
            errs.append(f"{where}: path must start with / and have no spaces or #, not {path!r}")
        ref = node
        if "service" in w:   # a Kubernetes Service, reached through a port-forward inside the node (#1483)
            svc = split_service(w["service"])
            if not svc:
                errs.append(f"{where}: service must be namespace/name (lowercase letters, digits and dashes), "
                            f"not {w['service']!r}")
            else:
                ref = svc[1]
        if "tls" in w:
            errs += _validate_tls(lab, w["tls"], where)
        if node in lab.nodes and isinstance(port, int) and isinstance(ref, str):
            # the lab file's own name, without this session's PYITE_LAB_PREFIX (whose "--" would fail the
            # count below, so every web: lab was refused under a prefix: Gitea #312)
            name = f"{core.unscoped(lab.clab_name)}--{ref}--{int(port)}".lower()
            if not LABEL.fullmatch(name) or name.count("--") != 2:
                what = "Service" if ref != node else "node"
                errs.append(f"{where}: {name}.localhost is not a usable host name (lowercase letters, digits and "
                            f"single dashes in the lab and {what} names; 63 characters at most)")
            if (ref, port) in seen:
                errs.append(f"{where}: {ref}:{port} is declared twice")
            seen.add((ref, port))
    forwards = {}
    for w in declared(lab):   # two Services of one node must not get the same loopback port
        if w.get("service") and w["node"] in lab.nodes and isinstance(w["port"], int):
            lp = forward_port(w["service"], w["port"])
            other = forwards.get((w["node"], lp))
            if other and other != (w["service"], w["port"]):
                errs.append(f"web: {w['service']}:{w['port']} and {other[0]}:{other[1]} on {w['node']} get the "
                            f"same forward port {lp}; change one's port or name")
            forwards[(w["node"], lp)] = (w["service"], w["port"])
    readme = workbook_of(lab)
    if readme is not None:
        for node, port in LINK.findall(readme):
            if (node, int(port)) not in seen:
                errs.append(f"README: link web:{node}:{port} is not in web: (declare the page first)")
    return errs


def _validate_tls(lab, t, where: str) -> list[str]:
    if not isinstance(t, dict):
        return [f"{where}: tls must be a mapping {{ca, ca_node?, server_name?}}"]
    errs = []
    unknown = set(t) - TLS_FIELDS
    if unknown:
        errs.append(f"{where}: unknown tls field(s) {', '.join(sorted(unknown))}")
    ca = t.get("ca")
    if not isinstance(ca, str) or not ca.startswith("/") or any(c in ca for c in " \t\r\n"):
        errs.append(f"{where}: tls needs ca, the lab CA's certificate file in a node (an absolute path), "
                    f"not {ca!r}; the proxy trusts only that CA")
    if "ca_node" in t and t["ca_node"] not in lab.nodes:
        errs.append(f"{where}: tls ca_node {t['ca_node']!r} is not a node of the topology")
    sn = t.get("server_name")
    if "server_name" in t and (not isinstance(sn, str) or not SERVER_NAME.fullmatch(sn)):
        errs.append(f"{where}: tls server_name must be a host name, not {sn!r}")
    return errs


def pages(lab) -> list[dict]:
    """The lab's pages for the UI: label, node and the URL to open in a new tab."""
    out = []
    fixed = origins_used(lab)
    for w in declared(lab):
        if w["node"] in lab.nodes and isinstance(w["port"], int):
            name = host_label(lab, w["ref"], w["port"])
            page = {k: v for k, v in w.items() if k != "tls"}
            if "tls" in w:
                page["tls"] = True   # the UI only says so; the CA's path stays in the lab file
            page = {**page, "url": f"http://{name}{SUFFIX}:{PORT}{w['path']}", "window": f"pyite-web-{name}"}
            if origin_var(w["ref"], w["port"]) in fixed:
                page["fixed_origin"] = True   # the lab set this origin as an issuer or redirect URI: no page port
            alt = page_port(name) if PAGE_PORTS and name in routes() and not page.get("fixed_origin") else None
            if alt:   # the UI uses http://<the name it was opened by>:<alt_port><path> when that isn't localhost
                page["alt_port"] = alt
            out.append(page)
    return out


# host label -> page port. Kept in PAGE_REGISTRY (under .run/, so a restart of labctl ui or of the VM keeps
# it), shared with `labctl up`, which tells a lab its pages' origins (page_origin) before the UI lists them.
PAGE_REGISTRY = Path(os.environ.get("PYITE_WEB_PAGE_REGISTRY") or core.RUN_DIR / "web" / "page-ports.json")
_ALT_OF: dict[str, int] = {}
_REG = {"mtime": None}
_BAD: set[int] = set()   # page ports something else on the VM already holds (bind failed)


def preferred_port(name: str) -> int:
    """Where a page's port search starts: from its name alone, so a page gets the same port on every VM,
    even a reinstalled one with an empty registry (unless another page took that port first)."""
    return PAGE_PORTS[int(hashlib.sha256(name.encode()).hexdigest()[:8], 16) % len(PAGE_PORTS)]


def _load_registry() -> None:
    """Refresh _ALT_OF from PAGE_REGISTRY when the file changed (another process gave out a port). Caller holds _LOCK."""
    try:
        mtime = PAGE_REGISTRY.stat().st_mtime_ns
    except OSError:
        mtime = None
    if mtime == _REG["mtime"]:
        return
    try:
        data = json.loads(PAGE_REGISTRY.read_text()) if mtime else {}
    except (OSError, ValueError):
        data = {}
    _ALT_OF.clear()
    _ALT_OF.update({n: p for n, p in (data.get("ports") or {}).items()
                    if isinstance(n, str) and isinstance(p, int) and p in PAGE_PORTS})
    _REG["mtime"] = mtime


def _save_registry() -> None:
    """Write _ALT_OF to PAGE_REGISTRY (atomically). Caller holds _LOCK and the file lock."""
    PAGE_REGISTRY.parent.mkdir(parents=True, exist_ok=True)
    tmp = PAGE_REGISTRY.with_name(f".{PAGE_REGISTRY.name}.{os.getpid()}")
    tmp.write_text(json.dumps({"ports": dict(sorted(_ALT_OF.items()))}, indent=1) + "\n")
    os.replace(tmp, PAGE_REGISTRY)
    _REG["mtime"] = PAGE_REGISTRY.stat().st_mtime_ns


class _FileLock:
    """An flock on PAGE_REGISTRY's lock file: labctl ui and labctl up may give out ports at the same time."""
    def __enter__(self):
        PAGE_REGISTRY.parent.mkdir(parents=True, exist_ok=True)
        self.f = open(PAGE_REGISTRY.with_name(PAGE_REGISTRY.name + ".lock"), "a")
        fcntl.flock(self.f, fcntl.LOCK_EX)
        return self

    def __exit__(self, *exc):
        self.f.close()


def page_port(name: str, live: set | None = None) -> int | None:
    """The page port of a host label: the one the registry has, else the first free one from
    preferred_port(name) on (wrapping round), recorded so it stays the page's. A port is never taken from
    a page while the range has room; when it is full, one whose lab isn't running gives its port up."""
    if not PAGE_PORTS:
        return None
    with _LOCK:
        _load_registry()
        if name in _ALT_OF:
            return _ALT_OF[name]
    alive = live if live is not None else set(routes())   # before taking _LOCK: routes() takes it too
    with _FileLock(), _LOCK:
        _load_registry()   # again, under the file lock
        if name in _ALT_OF:
            return _ALT_OF[name]
        used = set(_ALT_OF.values()) | _BAD
        start = PAGE_PORTS.index(preferred_port(name))
        free = next((p for p in PAGE_PORTS[start:] + PAGE_PORTS[:start] if p not in used), None)
        if free is None:
            old = next((n for n in sorted(_ALT_OF) if n not in alive), None)
            if old is None:
                return None
            free = _ALT_OF.pop(old)
        _ALT_OF[name] = free
        _save_registry()
    _listen(free)
    return free


def origin_var(ref: str, port: int) -> str:
    """The variable a lab reads a page's origin from (Gitea #1565): PYITE_WEB_ORIGIN_<NODE or SERVICE>_<PORT>,
    upper case, every other character an underscore: idp:8080 is PYITE_WEB_ORIGIN_IDP_8080."""
    return f"PYITE_WEB_ORIGIN_{re.sub(r'[^A-Z0-9]', '_', str(ref).upper())}_{int(port)}"


def origin_env(lab) -> dict[str, str]:
    """origin_var -> page_origin for every page the lab declares. labctl gives these to `containerlab
    deploy`, which fills in ${PYITE_WEB_ORIGIN_IDP_8080:=http://sso-web--idp--8080.localhost:8081} in the
    lab's .clab.yml; a lab deployed without labctl gets the default after :=, the same origin."""
    # the topology's own origin, without the session's prefix (#1882): it is what docs/LAB_FORMAT.md promises and
    # what the lab's configs and checks name, so a prefixed test session runs the lab as a learner gets it
    plain = SimpleNamespace(clab_name=core.unscoped(lab.clab_name))
    return {origin_var(w["ref"], w["port"]): page_origin(plain, w["ref"], w["port"])
            for w in declared(lab) if w["node"] in lab.nodes and isinstance(w["port"], int) and 1 <= w["port"] <= 65535}


def page_origin(lab, ref: str, port: int) -> str:
    """The origin a page of this lab has in the browser, for a lab to set as an issuer or a redirect URI
    (Gitea #1565): http://<lab>--<node>--<port>.localhost:8081 on every OS. Windows reaches it through the
    localhost relay (vm/localhost.ps1, #1485); the UI opens such a page there even when it was opened by
    the VM's name (pages: fixed_origin), never on a page port, whose origin a lab can't know."""
    return f"http://{host_label(lab, ref, port)}{SUFFIX}:{PORT}"


def origins_used(lab) -> set[str]:
    """The PYITE_WEB_ORIGIN_* variables the lab's topology file reads: those pages have a fixed origin."""
    for f in (getattr(lab, "clab_source", None), getattr(lab, "topo_file", None)):
        try:
            if f:
                return set(re.findall(r"PYITE_WEB_ORIGIN_[A-Z0-9_]+?_\d+\b", Path(f).read_text()))
        except OSError:
            continue
    return set()


# ---------------------------------------------------------------- routes and connections

_ROUTES: dict = {"t": 0.0, "map": {}}
_PIDS: dict[str, tuple[int, float]] = {}
_LOCK = threading.Lock()


class Route(tuple):
    """(lab, node, port) of a page, with its declaration (`web`: service, tls) as an attribute."""
    def __new__(cls, lab, node, port, web=None):
        r = super().__new__(cls, (lab, node, port))
        r.web = web or {}
        return r


def routes() -> dict[str, tuple]:
    """host label -> Route(lab, node, port) for every page declared by a running lab, cached for TTL seconds."""
    with _LOCK:
        if time.time() - _ROUTES["t"] < TTL:
            return _ROUTES["map"]
    running = core.running_labs()
    table = {}
    for lab in core.all_labs():
        if lab.clab_name not in running:
            continue
        for w in declared(lab):
            if w["node"] in lab.nodes and isinstance(w["port"], int) and 1 <= w["port"] <= 65535:
                table.setdefault(host_label(lab, w["ref"], w["port"]), Route(lab, w["node"], w["port"], w))
    with _LOCK:
        _ROUTES.update(t=time.time(), map=table)
    return table


def _pid(lab, node: str) -> int:
    c = lab.container(node)
    hit = _PIDS.get(c)
    if hit and time.time() - hit[1] < TTL and os.path.exists(f"/proc/{hit[0]}/ns/net"):
        return hit[0]
    pid = core.pid(lab, node)
    _PIDS[c] = (pid, time.time())
    return pid


def connect_in_node(lab, node: str, port: int, timeout: float = 10) -> socket.socket:
    """A TCP connection to 127.0.0.1:<port> (else [::1]:<port>) inside the node's network namespace.

    setns moves only the calling thread, so a short-lived thread enters the namespace, connects and ends;
    the socket stays in the namespace it was made in."""
    pid = _pid(lab, node)
    box: dict = {}

    def work():
        try:
            fd = os.open(f"/proc/{pid}/ns/net", os.O_RDONLY)
            try:
                os.setns(fd, os.CLONE_NEWNET)
            finally:
                os.close(fd)
            for fam, addr in ((socket.AF_INET, ("127.0.0.1", port)), (socket.AF_INET6, ("::1", port))):
                s = socket.socket(fam, socket.SOCK_STREAM)
                s.settimeout(timeout)
                try:
                    s.connect(addr)
                    box["sock"] = s
                    return
                except OSError as e:
                    s.close()
                    box["err"] = e
        except OSError as e:
            _PIDS.pop(lab.container(node), None)
            box["err"] = e
    t = threading.Thread(target=work, daemon=True, name=f"netns-{node}-{port}")
    t.start()
    t.join(timeout * 2 + 1)
    if "sock" not in box:
        raise OSError(f"nothing answers on {node} port {port} ({box.get('err', 'timed out')})")
    return box["sock"]


CONNECT = connect_in_node   # tests swap in a plain local connection


# ---------------------------------------------------------------- Kubernetes Services (#1483)

FORWARD_BASE, FORWARD_SPAN = 42000, 2000   # loopback ports inside the node, away from NodePorts (30000-32767)
FORWARD_DIR = "/run/pyite-web"
_FORWARDS: dict[tuple, float] = {}           # (container, node pid, loopback port, target) -> checked at


def forward_port(service: str, port: int) -> int:
    """The loopback port inside the node that forwards to `service:port`: the same in every process and
    for every lab of a series, so a forward one lab started is found by the next."""
    h = int(hashlib.sha1(f"{service}:{int(port)}".encode()).hexdigest()[:8], 16)
    return FORWARD_BASE + h % FORWARD_SPAN


def forward_script(service: str, port: int, lp: int) -> str:
    """The supervisor run inside the node: kubectl port-forward on 127.0.0.1:<lp>, started again whenever
    it exits (the pod restarted, the Service isn't there yet), its last output kept for the error page."""
    ns, name = split_service(service)
    q = shlex.quote
    d = f"{FORWARD_DIR}/{lp}"
    return (f"mkdir -p {FORWARD_DIR}; echo $$ > {d}.pid; echo {q(f'{service}:{port}')} > {d}.target; "
            f"while :; do kubectl port-forward --address 127.0.0.1 -n {q(ns)} svc/{q(name)} {lp}:{int(port)} "
            f"> {d}.log 2>&1; sleep 2; done")


def _forward_state(container: str, lp: int) -> tuple[str, bool]:
    d = f"{FORWARD_DIR}/{lp}"
    r = core.sh(["docker", "exec", container, "sh", "-c",
                 f"cat {d}.target 2>/dev/null; p=$(cat {d}.pid 2>/dev/null); "
                 f"[ -n \"$p\" ] && kill -0 \"$p\" 2>/dev/null && echo ALIVE"], timeout=15)
    lines = (r.stdout or "").split()
    return (lines[0] if lines and lines[0] != "ALIVE" else ""), "ALIVE" in lines


def ensure_forward(lab, node: str, service: str, port: int) -> int:
    """Start (or find) the node's port-forward to `service:port` and return its loopback port."""
    lp = forward_port(service, port)
    target = f"{service}:{int(port)}"
    c = lab.container(node)
    key = (c, _pid(lab, node), lp, target)
    if time.time() - _FORWARDS.get(key, 0.0) < 30:
        return lp
    have, alive = _forward_state(c, lp)
    if not (alive and have == target):
        d = f"{FORWARD_DIR}/{lp}"
        # another target on this port (a series lab that declared other Services), or a dead supervisor
        core.sh(["docker", "exec", c, "sh", "-c", f"p=$(cat {d}.pid 2>/dev/null); [ -n \"$p\" ] && "
                 f"{{ pkill -P \"$p\"; kill \"$p\"; }} 2>/dev/null; rm -f {d}.pid {d}.target; true"], timeout=15)
        r = core.sh(["docker", "exec", "-d", c, "sh", "-c", forward_script(service, port, lp)], timeout=15)
        if r.returncode:
            raise OSError(f"could not start the port-forward to {service} in {node}: {(r.stderr or '').strip()}")
    _FORWARDS[key] = time.time()
    return lp


def forward_log(lab, node: str, lp: int) -> str:
    """The last thing the node's port-forward said (why it isn't up), for the error page."""
    r = core.sh(["docker", "exec", lab.container(node), "sh", "-c", f"tail -n 3 {FORWARD_DIR}/{lp}.log 2>/dev/null"],
                timeout=10)
    return " ".join((r.stdout or "").split())[:300]


def start_forwards(lab) -> None:
    """At lab start (core.post_deploy): a port-forward for every Service page, so flow logs (Whisker) have
    their forward before the page is first opened. A failure here is retried when the page is opened."""
    for w in declared(lab):
        if w.get("service") and w["node"] in lab.nodes and isinstance(w["port"], int):
            try:
                ensure_forward(lab, w["node"], w["service"], w["port"])
            except (OSError, core.LabError, subprocess.SubprocessError):
                pass


# ---------------------------------------------------------------- HTTPS to the page (#1484)

_CTX: dict[tuple, ssl.SSLContext] = {}   # (container, node pid, CA file) -> a context trusting that CA only


def tls_context(lab, node: str, tls: dict) -> ssl.SSLContext:
    """A client context that trusts the lab's own CA and nothing else, with hostname checks on."""
    ca_node = tls.get("ca_node") or node
    ca = tls["ca"]
    key = (lab.container(ca_node), _pid(lab, ca_node), ca)
    if key in _CTX:
        return _CTX[key]
    pem = read_node_file(lab, ca_node, ca)
    if "-----BEGIN CERTIFICATE-----" not in pem:
        raise OSError(f"the lab CA {ca} isn't on {ca_node} yet (it is made at lab start)")
    ctx = ssl.create_default_context(ssl.Purpose.SERVER_AUTH, cadata=pem)   # only this CA: no system store
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.set_alpn_protocols(["http/1.1"])
    _CTX[key] = ctx
    return ctx


def read_node_file(lab, node: str, path: str) -> str:
    """A small text file inside a node (the lab CA's certificate)."""
    try:   # the node's root, seen from here (labctl ui runs as root to enter namespaces)
        with open(f"/proc/{_pid(lab, node)}/root{path}", encoding="utf-8", errors="replace") as f:
            return f.read(1 << 20)
    except OSError:
        r = core.sh(["docker", "exec", lab.container(node), "cat", path], timeout=10)
        return (r.stdout or "") if r.returncode == 0 else ""


def server_name(node: str, web: dict) -> str:
    """The name the page's certificate must carry: tls.server_name, else <service>.<namespace>.svc for a
    Service page, else the node's name."""
    if web.get("tls", {}).get("server_name"):
        return web["tls"]["server_name"]
    if web.get("service"):
        ns, name = split_service(web["service"])
        return f"{name}.{ns}.svc"
    return node


def wrap_tls(sock: socket.socket, ctx: ssl.SSLContext, name: str, what: str) -> ssl.SSLSocket:
    try:
        return ctx.wrap_socket(sock, server_hostname=name)
    except ssl.SSLCertVerificationError as e:
        sock.close()
        raise OSError(f"{what} gave a certificate the lab CA doesn't vouch for, or not for {name} "
                      f"({e.verify_message or e.reason})") from None
    except (ssl.SSLError, OSError) as e:
        sock.close()
        raise OSError(f"no TLS with {what}: {e}") from None


def open_upstream(route) -> socket.socket:
    """The connection to the page: inside the node, through its port-forward for a Service, wrapped in
    TLS checked against the lab CA when the page declares `tls`."""
    lab, node, port = route[0], route[1], route[2]
    web = getattr(route, "web", {}) or {}
    what = f"{node} port {port}"
    if web.get("service"):
        lp = ensure_forward(lab, node, web["service"], port)
        what = f"Service {web['service']} port {port}"
        try:
            sock = CONNECT(lab, node, lp)
        except OSError:
            _FORWARDS.clear()   # look again next time: the forward may have died
            time.sleep(2)       # a fresh forward needs a moment to listen
            try:
                sock = CONNECT(lab, node, lp)
            except OSError:
                said = forward_log(lab, node, lp)
                raise OSError(f"the port-forward to {what} in {node} isn't up yet"
                              + (f" (kubectl: {said})" if said else "")) from None
    else:
        sock = CONNECT(lab, node, port)
    if web.get("tls"):
        sock = wrap_tls(sock, tls_context(lab, node, web["tls"]), server_name(node, web), what)
    return sock


# ---------------------------------------------------------------- the guard

def guard(method: str, headers, page_port: int | None = None) -> tuple[int, str] | tuple[None, tuple]:
    """(status, why) to refuse the request, or (None, route) to serve it. `page_port`: the request came in
    on that page port, so the page is the one given that port, and Host must be one of ALT_HOSTS."""
    host = (headers.get("Host") or "").strip().lower()
    if page_port:
        name = host.rsplit(":", 1)[0] if not host.endswith("]") else host
        if name not in ALT_HOSTS:
            return 403, f"host {host or '(none)'} not allowed on a page port"
        with _LOCK:
            _load_registry()
            label = next((n for n, p in _ALT_OF.items() if p == page_port), None)
    else:
        m = HOST.fullmatch(host)
        if not m:
            return 403, f"host {host or '(none)'} not allowed: lab pages are <lab>--<node>--<port>.localhost"
        label = m.group(1)
    origin = headers.get("Origin")
    fetch_site = (headers.get("Sec-Fetch-Site") or "").lower()
    # a page served with Referrer-Policy: no-referrer posts its own forms with Origin: null (Fetch standard,
    # "origin header"; Keycloak's sign-in page does): accepted only when the browser itself says same-origin (#1562)
    same_origin_null = origin is not None and origin.strip().lower() == "null" and fetch_site == "same-origin"
    if origin is not None and origin.strip().lower() != f"http://{host}" and not same_origin_null:
        return 403, f"origin {origin} not allowed"
    # opening a page from the UI (localhost:8080) is a cross-site navigation; anything else cross-site is refused
    if fetch_site == "cross-site" and \
            ((headers.get("Sec-Fetch-Mode") or "").lower() != "navigate" or method not in ("GET", "HEAD")):
        return 403, "cross-site request refused"
    route = routes().get(label) if label else None
    if not route:
        return 404, (f"No lab page at {host}. It opens while its lab is running, for the pages "
                     "the lab declares; start the lab in PYITE, then try again.")
    return None, route


# ---------------------------------------------------------------- HTTP/1.1 relay

def _relay_n(src, dst, n: int):
    while n > 0:
        chunk = src.read1(min(n, 65536)) if hasattr(src, "read1") else src.read(min(n, 65536))
        if not chunk:
            raise ConnectionError("body cut short")
        dst.write(chunk) if hasattr(dst, "write") else dst.sendall(chunk)
        n -= len(chunk)


def _send(dst, data: bytes):
    dst.sendall(data) if isinstance(dst, socket.socket) else (dst.write(data), dst.flush())


def _relay_chunked(src, dst):
    """Copy one chunked body verbatim (sizes, data, trailers), chunk by chunk, so streams stay live."""
    while True:
        line = src.readline(1024)
        if not line.endswith(b"\n"):
            raise ConnectionError("bad chunk size line")
        size = int(line.split(b";", 1)[0].strip() or b"0", 16)
        _send(dst, line)
        if size == 0:
            while True:   # trailers, then the empty line
                t = src.readline(8192)
                _send(dst, t)
                if t in (b"\r\n", b"\n", b""):
                    return
        left = size + 2   # data and its CRLF
        while left:
            part = src.read1(min(left, 65536))
            if not part:
                raise ConnectionError("chunk cut short")
            _send(dst, part)
            left -= len(part)


def _cookie(v: str) -> str:
    """Keep a lab page's cookies host-only: drop Domain=, so no page sets cookies for another."""
    return "; ".join(p for p in v.split(";") if not p.strip().lower().startswith("domain="))


class ProxyHandler(BaseHTTPRequestHandler):
    server_version = "pyite-web"
    protocol_version = "HTTP/1.1"
    timeout = 300   # an idle keep-alive connection is closed after this

    def log_message(self, fmt, *args):
        pass

    def _refuse(self, status: int, text: str):
        body = (text + "\n").encode()
        self.close_connection = True   # any request body is left unread
        self.send_response_only(status)
        for k, v in (("Content-Type", "text/plain; charset=utf-8"), ("Content-Length", str(len(body))),
                     ("X-Frame-Options", "DENY"), ("Content-Security-Policy", "frame-ancestors 'none'"),
                     ("X-Content-Type-Options", "nosniff"), ("Cache-Control", "no-store"), ("Connection", "close")):
            self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _proxy(self):
        if not self.path.startswith("/"):
            return self._refuse(400, "absolute-form requests are not served: this is not a forward proxy")
        status, route = guard(self.command, self.headers, getattr(self.server, "page_port", None))
        if status:
            return self._refuse(status, route)
        lab, node, port = route[0], route[1], route[2]
        ws = (self.headers.get("Upgrade") or "").lower() == "websocket"
        try:
            up = open_upstream(route)
        except (OSError, core.LabError, subprocess.SubprocessError) as e:
            web = getattr(route, "web", {}) or {}
            return self._refuse(502, f"{e}. Is {web.get('service') or 'the service'} running on {node}?")
        up.settimeout(300)   # a slow answer or a quiet stream, but not forever
        try:
            self._exchange(up, ws)
        except (OSError, ConnectionError, ValueError):
            self.close_connection = True
        finally:
            try:
                up.close()
            except OSError:
                pass

    def _exchange(self, up: socket.socket, ws: bool):
        h = self.headers
        drop = HOP | {k.strip().lower() for k in (h.get("Connection") or "").split(",")}
        lines = [f"{self.command} {self.path} HTTP/1.1"]
        lines += [f"{k}: {v}" for k, v in h.items() if k.lower() not in drop]   # Host passes unchanged
        chunked = "chunked" in (h.get("Transfer-Encoding") or "").lower()
        length = int(h.get("Content-Length") or 0) if not chunked else 0
        if chunked:
            lines.append("Transfer-Encoding: chunked")
        elif h.get("Content-Length") is not None:
            lines.append(f"Content-Length: {length}")
        lines += ["Connection: Upgrade", "Upgrade: websocket"] if ws else ["Connection: close"]
        up.sendall(("\r\n".join(lines) + "\r\n\r\n").encode("latin-1"))
        if chunked:
            _relay_chunked(self.rfile, up)
        elif length:
            _relay_n(self.rfile, up, length)
        upf = up.makefile("rb")
        while True:   # interim answers (100 Continue, 103 Early Hints) are not passed on
            status_line = upf.readline(65537).decode("latin-1")
            parts = status_line.split(" ", 2)
            if len(parts) < 2 or not parts[0].startswith("HTTP/"):
                raise ConnectionError("bad upstream status line")
            status = int(parts[1])
            reason = parts[2].strip() if len(parts) > 2 else ""
            rh = parse_headers(upf)
            if not (100 <= status < 200) or status == 101:
                break
        host = (h.get("Host") or "").strip()
        out = []
        for k, v in rh.items():
            kl = k.lower()
            if kl in HOP or kl.startswith("access-control-"):
                continue
            if kl == "location":
                v = re.sub(r"^https?://(localhost|127\.0\.0\.1|\[::1\])(:\d+)?(?=/|$)", f"http://{host}", v)
                # a page behind TLS (tls:), or one that always says https (Pomerium), sends the browser to
                # https://<page>.localhost:8081, which this plain-HTTP proxy never serves: the same page over http
                # (also another page's https callback, from an identity provider's answer) (#1656)
                v = re.sub(rf"^https://([a-z0-9][a-z0-9-]*\.localhost:{self.server.server_address[1]})(?=[/?#]|$)",
                           r"http://\1", v, flags=re.I)
            elif kl == "set-cookie":
                v = _cookie(v)
            out.append((k, v))
        # only the page itself may frame it: never PYITE (which opens lab pages in their own tab), never another site
        if not any(k.lower() == "x-frame-options" for k, _ in out):
            out.append(("X-Frame-Options", "SAMEORIGIN"))
        out.append(("Content-Security-Policy", "frame-ancestors 'self'"))
        if ws and status == 101:
            out += [("Connection", "Upgrade"), ("Upgrade", rh.get("Upgrade", "websocket"))]
            self._head(status, reason, out)
            return self._pipe(up, upf)
        no_body = self.command == "HEAD" or status in (204, 304) or 100 <= status < 200
        up_chunked = "chunked" in (rh.get("Transfer-Encoding") or "").lower()
        up_len = rh.get("Content-Length")
        if no_body:
            if up_len is not None:
                out.append(("Content-Length", up_len))
            self._head(status, reason, out)
        elif up_chunked:
            self._head(status, reason, out + [("Transfer-Encoding", "chunked")])
            _relay_chunked(upf, self.wfile)
        elif up_len is not None:
            self._head(status, reason, out + [("Content-Length", up_len)])
            _relay_n(upf, self.wfile, int(up_len))
        elif self.request_version == "HTTP/1.1":   # ends when upstream closes: re-chunk, keep the client's connection
            self._head(status, reason, out + [("Transfer-Encoding", "chunked")])
            while chunk := upf.read1(65536):
                self.wfile.write(b"%x\r\n%s\r\n" % (len(chunk), chunk))
            self.wfile.write(b"0\r\n\r\n")
        else:
            self.close_connection = True
            self._head(status, reason, out + [("Connection", "close")])
            while chunk := upf.read1(65536):
                self.wfile.write(chunk)

    def _head(self, status: int, reason: str, headers: list):
        text = f"HTTP/1.1 {status} {reason}\r\n" + "".join(f"{k}: {v}\r\n" for k, v in headers) + "\r\n"
        self.wfile.write(text.encode("latin-1"))
        self.wfile.flush()

    def _pipe(self, up: socket.socket, upf):
        """A WebSocket both sides agreed on: copy bytes each way until either side closes."""
        if isinstance(up, ssl.SSLSocket):
            return self._pipe_tls(up, upf)
        self.close_connection = True
        self.connection.settimeout(None)
        up.settimeout(None)

        def browser_to_lab():
            try:
                while data := self.rfile.read1(65536):
                    up.sendall(data)
            except OSError:
                pass
            try:
                up.shutdown(socket.SHUT_WR)
            except OSError:
                pass
        t = threading.Thread(target=browser_to_lab, daemon=True)
        t.start()
        try:
            while data := upf.read1(65536):
                self.wfile.write(data)
        except OSError:
            pass
        try:
            self.connection.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        t.join(5)

    def _pipe_tls(self, up: ssl.SSLSocket, upf):
        """The same over TLS, in one thread: an SSL socket mustn't be read and written by two at once."""
        self.close_connection = True
        cli = self.connection
        cli.settimeout(None)
        up.setblocking(False)
        sel = selectors.DefaultSelector()

        def send_up(data: bytes):
            view = memoryview(data)
            while view:
                try:
                    view = view[up.send(view):]
                except (ssl.SSLWantWriteError, ssl.SSLWantReadError):
                    select_one(up, selectors.EVENT_WRITE)

        def select_one(sock, ev):
            s1 = selectors.DefaultSelector()
            s1.register(sock, ev)
            if not s1.select(300):
                raise TimeoutError("lab page stopped taking data")
            s1.close()
        try:
            try:   # what the reader already holds past the 101 head goes first
                left = upf.peek(1)
                if left:
                    self.wfile.write(upf.read1(len(left)))
            except (ssl.SSLWantReadError, BlockingIOError):
                pass
            try:   # and what the browser sent right behind its upgrade request
                cli.setblocking(False)
                early = self.rfile.peek(1)
                if early:
                    send_up(self.rfile.read1(len(early)))
            except BlockingIOError:
                pass
            finally:
                cli.settimeout(None)
            sel.register(cli, selectors.EVENT_READ)
            sel.register(up, selectors.EVENT_READ)
            while True:
                ready = [k.fileobj for k, _ in sel.select(None if up.pending() == 0 else 0)]
                if up.pending() and up not in ready:
                    ready.append(up)
                for sock in ready:
                    if sock is up:
                        try:
                            data = up.recv(65536)
                        except (ssl.SSLWantReadError, ssl.SSLWantWriteError):
                            continue
                        if not data:
                            return
                        cli.sendall(data)
                    else:
                        data = cli.recv(65536)
                        if not data:
                            return
                        send_up(data)
        except (OSError, TimeoutError):
            pass
        finally:
            sel.close()
            try:
                cli.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = do_OPTIONS = _proxy


def start(host: str = "127.0.0.1", port: int = PORT) -> ThreadingHTTPServer | None:
    """Serve lab pages beside the UI (labctl ui). A busy port only costs the web pages, not the UI."""
    try:
        httpd = ThreadingHTTPServer((host, port), ProxyHandler)
    except OSError as e:
        print(f"PYITE lab web pages not served: port {port}: {e}", file=sys.stderr, flush=True)
        return None
    httpd.daemon_threads = True
    httpd.page_port = None
    threading.Thread(target=httpd.serve_forever, daemon=True, name="webproxy").start()
    print(f"PYITE lab web pages on http://<lab>--<node>--<port>.localhost:{port}/")
    _SERVING["host"] = host   # listeners already up (an earlier start in this process) stay
    httpd.page_servers = _SERVING["ports"]
    if PAGE_PORTS:   # a listener per page port given out, now and as pages get one (Windows: pyite.mshome.net:<port>)
        with _LOCK:
            _load_registry()
            given = sorted(set(_ALT_OF.values()))
        for p in given:
            _listen(p)
        print(f"PYITE lab web pages also on page ports {PAGE_PORTS[0]}-{PAGE_PORTS[-1]} of {', '.join(sorted(ALT_HOSTS))}"
              f" ({len(httpd.page_servers)} given out)")
    return httpd


_SERVING: dict = {"host": None, "ports": {}}   # set by start(): where page ports listen, and the listeners up


def _listen(p: int) -> None:
    """Listen on page port p, once, if this process serves pages (labctl ui). A port something else holds
    goes to _BAD and its page gets another one (page_port)."""
    host = _SERVING["host"]
    if host is None or p in _SERVING["ports"]:
        return
    try:
        alt = ThreadingHTTPServer((host, p), ProxyHandler)
    except OSError as e:
        print(f"PYITE page port {p} not served: {e}", file=sys.stderr, flush=True)
        with _FileLock(), _LOCK:
            _load_registry()
            _BAD.add(p)
            gone = [n for n, q in _ALT_OF.items() if q == p]
            for n in gone:
                del _ALT_OF[n]
            _save_registry()
        for n in gone:
            page_port(n)
        return
    alt.daemon_threads, alt.page_port = True, p
    _SERVING["ports"][p] = alt
    threading.Thread(target=alt.serve_forever, daemon=True, name=f"webproxy-{p}").start()
