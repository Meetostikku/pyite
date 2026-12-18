"""A lab's web pages in the browser (docs/ROADMAP.md "Open a lab's web pages", user, 2026-12-06).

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
"""
from __future__ import annotations

import hashlib
import os
import re
import socket
import sys
import threading
import time
from http.client import parse_headers
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from . import core

PORT = int(os.environ.get("PYITE_WEB_PORT", "8081"))
# Page ports, for browsers that reach the VM by a name of its own (Windows: pyite.mshome.net, set in
# PYITE_UI_HOSTS by vm/up.ps1), where *.localhost can't point at the VM and no wildcard name exists:
# each page gets a port of its own from this range on that name, which is still an origin of its own.
# On when PYITE_UI_HOSTS is set (default 8101-8124), or set PYITE_WEB_PAGE_PORTS=8101-8124 (or "off").
_ALT = os.environ.get("PYITE_WEB_PAGE_PORTS") or ("8101-8124" if os.environ.get("PYITE_UI_HOSTS", "").strip() else "off")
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

def declared(lab) -> list[dict]:
    """The lab's `web:` list, each with its path defaulted to /."""
    out = []
    for w in lab.data.get("web") or []:
        if isinstance(w, dict):
            out.append({"node": w.get("node"), "port": w.get("port"), "label": str(w.get("label") or ""),
                        "path": str(w.get("path") or "/")})
    return out


def host_label(lab, node: str, port: int) -> str:
    """The page's own host name label: one per topology (a series shares one), node and port. Building the
    URL and looking a request up both go through here, so a shortened name (fit_label) is the page's name."""
    return fit_label(f"{lab.clab_name}--{node}--{int(port)}".lower(), f"--{node}--{int(port)}".lower())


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
        return ["web: must be a list of {node, port, label, path?}"]
    errs, seen = [], set()
    for i, w in enumerate(raw):
        where = f"web #{i + 1}"
        if not isinstance(w, dict):
            errs.append(f"{where}: must be a mapping {{node, port, label, path?}}")
            continue
        unknown = set(w) - {"node", "port", "label", "path"}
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
        if node in lab.nodes and isinstance(port, int):
            # the lab file's own name, without this session's PYITE_LAB_PREFIX (whose "--" would fail the
            # count below, so every web: lab was refused under a prefix: Gitea #312)
            name = f"{core.unscoped(lab.clab_name)}--{node}--{int(port)}".lower()
            if not LABEL.fullmatch(name) or name.count("--") != 2:
                errs.append(f"{where}: {name}.localhost is not a usable host name (lowercase letters, digits and "
                            "single dashes in the lab and node names; 63 characters at most)")
            if (node, port) in seen:
                errs.append(f"{where}: {node}:{port} is declared twice")
            seen.add((node, port))
    readme = lab.path / "README.md"
    if readme.is_file():
        for node, port in LINK.findall(readme.read_text()):
            if (node, int(port)) not in seen:
                errs.append(f"README: link web:{node}:{port} is not in web: (declare the page first)")
    return errs


def pages(lab) -> list[dict]:
    """The lab's pages for the UI: label, node and the URL to open in a new tab."""
    out = []
    for w in declared(lab):
        if w["node"] in lab.nodes and isinstance(w["port"], int):
            name = host_label(lab, w["node"], w["port"])
            page = {**w, "url": f"http://{name}{SUFFIX}:{PORT}{w['path']}", "window": f"pyite-web-{name}"}
            alt = page_port(name) if PAGE_PORTS and name in routes() else None   # running labs only
            if alt:   # the UI uses http://<the name it was opened by>:<alt_port><path> when that isn't localhost
                page["alt_port"] = alt
            out.append(page)
    return out


_ALT_OF: dict[str, int] = {}   # host label -> page port, given out as pages are listed (this process only)


def page_port(name: str) -> int | None:
    """The page port of a host label: the one it has, else a free one, else one whose lab isn't running."""
    if not PAGE_PORTS:
        return None
    with _LOCK:
        if name in _ALT_OF:
            return _ALT_OF[name]
        used = set(_ALT_OF.values())
        free = next((p for p in PAGE_PORTS if p not in used), None)
    if free is None:
        live = set(routes())
        with _LOCK:
            old = next((n for n in _ALT_OF if n not in live), None)
            if old is None:
                return None
            free = _ALT_OF.pop(old)
    with _LOCK:
        _ALT_OF[name] = free
    return free


# ---------------------------------------------------------------- routes and connections

_ROUTES: dict = {"t": 0.0, "map": {}}
_PIDS: dict[str, tuple[int, float]] = {}
_LOCK = threading.Lock()


def routes() -> dict[str, tuple]:
    """host label -> (lab, node, port) for every page declared by a running lab, cached for TTL seconds."""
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
                table.setdefault(host_label(lab, w["node"], w["port"]), (lab, w["node"], w["port"]))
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


# ---------------------------------------------------------------- the guard

def guard(method: str, headers, page_port: int | None = None) -> tuple[int, str] | tuple[None, tuple]:
    """(status, why) to refuse the request, or (None, route) to serve it. `page_port`: the request came in
    on that page port, so the page is the one given that port, and Host must be one of ALT_HOSTS."""
    host = (headers.get("Host") or "").strip().lower()
    if page_port:
        name = host.rsplit(":", 1)[0] if not host.endswith("]") else host
        if name not in ALT_HOSTS:
            return 403, f"host {host or '(none)'} not allowed on a page port"
        label = next((n for n, p in _ALT_OF.items() if p == page_port), None)
    else:
        m = HOST.fullmatch(host)
        if not m:
            return 403, f"host {host or '(none)'} not allowed: lab pages are <lab>--<node>--<port>.localhost"
        label = m.group(1)
    origin = headers.get("Origin")
    if origin is not None and origin.strip().lower() != f"http://{host}":
        return 403, f"origin {origin} not allowed"
    # opening a page from the UI (localhost:8080) is a cross-site navigation; anything else cross-site is refused
    if (headers.get("Sec-Fetch-Site") or "").lower() == "cross-site" and \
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
        lab, node, port = route
        ws = (self.headers.get("Upgrade") or "").lower() == "websocket"
        try:
            up = CONNECT(lab, node, port)
        except (OSError, core.LabError) as e:
            return self._refuse(502, f"{e}. Is the service running on {node}?")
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
    started = []
    for p in PAGE_PORTS:   # one listener per page port (Windows: pyite.mshome.net:<port>)
        try:
            alt = ThreadingHTTPServer((host, p), ProxyHandler)
        except OSError as e:
            print(f"PYITE page port {p} not served: {e}", file=sys.stderr, flush=True)
            continue
        alt.daemon_threads, alt.page_port = True, p
        threading.Thread(target=alt.serve_forever, daemon=True, name=f"webproxy-{p}").start()
        started.append(p)
    if started:
        print(f"PYITE lab web pages also on page ports {started[0]}-{started[-1]} of {', '.join(sorted(ALT_HOSTS))}")
    httpd.page_servers = started
    return httpd
