"""Lab web pages (webproxy.py): declarations, the Host guard, only declared pages of running labs, framing,
and HTTP and WebSocket relayed through the proxy to a local stand-in for a service inside a node."""
import base64
import hashlib
import http.client
import socket
import struct
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from types import SimpleNamespace

import pytest

from pyite import core, webproxy

WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


def lab(web, nodes=("monitor", "r1"), clab="obs", readme="", tmp=None, lid=None):
    path = Path(tmp) if tmp else Path("/nonexistent")
    if tmp and readme:
        (path / "README.md").write_text(readme)
    return SimpleNamespace(id=lid or clab, clab_name=clab, data={"web": web} if web is not None else {},
                           nodes={n: {"kind": "host"} for n in nodes}, path=path,
                           container=lambda n: f"nf-{clab}-{n}")


# ---------------------------------------------------------------- declarations

def test_valid_declaration(tmp_path):
    l = lab([{"node": "monitor", "port": 3000, "label": "Grafana"},
             {"node": "monitor", "port": 9090, "label": "Prometheus", "path": "/targets"}],
            tmp=tmp_path, readme="[Open Grafana](web:monitor:3000)")
    assert webproxy.validate(l) == []
    assert webproxy.validate(lab(None)) == []


@pytest.mark.parametrize("entry, want", [
    ({"node": "nope", "port": 3000, "label": "X"}, "unknown node"),
    ({"node": "monitor", "port": 0, "label": "X"}, "port must be"),
    ({"node": "monitor", "port": 65536, "label": "X"}, "port must be"),
    ({"node": "monitor", "port": "3000", "label": "X"}, "port must be"),
    ({"node": "monitor", "port": 3000}, "needs a label"),
    ({"node": "monitor", "port": 3000, "label": "X", "path": "grafana"}, "path must start"),
    ({"node": "monitor", "port": 3000, "label": "X", "url": "http://x"}, "unknown field"),
])
def test_bad_declarations(entry, want):
    errs = webproxy.validate(lab([entry]))
    assert any(want in e for e in errs), errs


def test_duplicate_and_host_name_rules():
    assert any("twice" in e for e in webproxy.validate(lab([{"node": "r1", "port": 80, "label": "a"}] * 2)))
    assert any("host name" in e for e in webproxy.validate(lab([{"node": "r_1", "port": 80, "label": "a"}], nodes=("r_1",))))
    assert webproxy.validate(lab("grafana")) == ["web: must be a list of {node, port, label, path?}"]


def test_session_prefix_does_not_invalidate(monkeypatch):
    """Under PYITE_LAB_PREFIX the topology is fx--obs; the lab file itself is still valid (Gitea #312)."""
    monkeypatch.setenv(core.PREFIX_ENV, "fx")
    assert webproxy.validate(lab([{"node": "monitor", "port": 3000, "label": "Grafana"}], clab="fx--obs")) == []


def test_workbook_links_must_be_declared(tmp_path):
    l = lab([{"node": "monitor", "port": 3000, "label": "Grafana"}], tmp=tmp_path,
            readme="[Open Grafana](web:monitor:3000) and [Prometheus](web:monitor:9090)")
    assert webproxy.validate(l) == ["README: link web:monitor:9090 is not in web: (declare the page first)"]


def test_series_shares_web():
    assert "web" in core.SERIES_SHARED


def test_pages_for_the_ui():
    p = webproxy.pages(lab([{"node": "monitor", "port": 9090, "label": "Prometheus", "path": "/targets"}]))
    assert p == [{"node": "monitor", "port": 9090, "label": "Prometheus", "path": "/targets",
                  "url": f"http://obs--monitor--9090.localhost:{webproxy.PORT}/targets", "window": "pyite-web-obs--monitor--9090"}]


# ---------------------------------------------------------------- long names (#317): one DNS label at most

LONG = "fx--auto-observability-grafana-loki-dashboards-tour"   # a prefixed topology


def test_names_that_fit_are_unchanged():
    assert webproxy.fit_label("obs--monitor--3000", "--monitor--3000") == "obs--monitor--3000"
    n = "a" * 63
    assert webproxy.fit_label(n) == n


def test_long_names_are_shortened_the_same_way_every_time():
    full = f"{LONG}--monitor--3000"
    assert len(full) > 63
    a = webproxy.host_label(lab(None, clab=LONG), "monitor", 3000)
    assert a == webproxy.host_label(lab(None, clab=LONG), "monitor", 3000)
    assert len(a) <= 63 and webproxy.LABEL.fullmatch(a) and webproxy.HOST.fullmatch(f"{a}.localhost:8081")
    assert a.startswith("fx--auto-observability") and a.endswith("--monitor--3000")   # readable: topology, node, port
    assert a != webproxy.host_label(lab(None, clab=LONG + "x"), "monitor", 3000)     # a hash of the whole name
    assert a != webproxy.host_label(lab(None, clab=LONG), "monitor", 3001)


def test_long_node_name_still_fits():
    a = webproxy.fit_label("fx--obs--" + "n" * 60 + "--3000", "--" + "n" * 60 + "--3000")
    assert len(a) == 63 and webproxy.LABEL.fullmatch(a)


def test_prefix_does_not_fail_validate(monkeypatch):
    monkeypatch.setenv(core.PREFIX_ENV, "fx")
    l = lab([{"node": "monitor", "port": 3000, "label": "Grafana"}], clab=core.scoped("auto-observability-grafana-dashboards"))
    assert webproxy.validate(l) == []


def test_long_name_is_routed(monkeypatch):
    up = lab([{"node": "monitor", "port": 3000, "label": "Grafana"}], clab=LONG)
    monkeypatch.setattr(core, "running_labs", lambda: {LONG})
    monkeypatch.setattr(core, "all_labs", lambda: [up])
    webproxy._ROUTES.update(t=0.0, map={})
    try:
        url = webproxy.pages(up)[0]["url"]
        host = url.split("//", 1)[1].split("/", 1)[0]
        assert len(host.split(".")[0]) <= 63
        st, route = webproxy.guard("GET", {"Host": host})
        assert st is None and route[1:] == ("monitor", 3000)
    finally:
        webproxy._ROUTES.update(t=0.0, map={})


# ---------------------------------------------------------------- routes: declared pages of running labs only

@pytest.fixture
def labs(monkeypatch):
    running = {"obs"}
    up = lab([{"node": "monitor", "port": 3000, "label": "Grafana"}], clab="obs")
    down = lab([{"node": "web", "port": 80, "label": "Site"}], nodes=("web",), clab="stopped")
    monkeypatch.setattr(core, "running_labs", lambda: set(running))
    monkeypatch.setattr(core, "all_labs", lambda: [up, down])
    webproxy._ROUTES.update(t=0.0, map={})
    yield running
    webproxy._ROUTES.update(t=0.0, map={})


def test_routes_only_declared_pages_of_running_labs(labs):
    r = webproxy.routes()
    assert set(r) == {"obs--monitor--3000"}
    assert r["obs--monitor--3000"][1:] == ("monitor", 3000)


def _guard(host, **h):
    return webproxy.guard(h.pop("method", "GET"), {"Host": host, **{k.replace("_", "-"): v for k, v in h.items()}})


def test_undeclared_port_and_stopped_lab_are_404(labs):
    assert _guard("obs--monitor--3000.localhost:8081")[0] is None
    assert _guard("obs--monitor--9090.localhost:8081")[0] == 404     # a port the lab didn't declare
    assert _guard("obs--r1--3000.localhost:8081")[0] == 404          # a node it didn't declare
    assert _guard("stopped--web--80.localhost:8081")[0] == 404       # a lab that isn't running
    labs.clear(); webproxy._ROUTES["t"] = 0.0
    assert _guard("obs--monitor--3000.localhost:8081")[0] == 404     # stopped since


@pytest.mark.parametrize("host", ["localhost:8081", "evil.example:8081", "obs--monitor--3000.localhost.evil.example",
                                  "obs--monitor--3000.example:8081", "127.0.0.1:8081", "", "obs.monitor.3000.localhost"])
def test_host_must_match_the_pattern(labs, host):
    assert _guard(host)[0] in (403, 404)


def test_rebound_names_refused(labs):
    assert _guard("evil.example:8081")[0] == 403


def test_origin_and_cross_site(labs):
    h = "obs--monitor--3000.localhost:8081"
    assert _guard(h, Origin=f"http://{h}", method="POST")[0] is None
    assert _guard(h, Origin="http://localhost:8080", method="POST")[0] == 403          # not even the UI
    assert _guard(h, Origin="http://other--monitor--9090.localhost:8081")[0] == 403    # nor another lab page
    assert _guard(h, Sec_Fetch_Site="cross-site", Sec_Fetch_Mode="navigate")[0] is None  # opened from the UI
    assert _guard(h, Sec_Fetch_Site="cross-site", Sec_Fetch_Mode="no-cors")[0] == 403    # embedded by another site
    assert _guard(h, Sec_Fetch_Site="cross-site", Sec_Fetch_Mode="navigate", method="POST")[0] == 403


# ---------------------------------------------------------------- end to end, with a local stand-in service

class Upstream(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def do_GET(self):
        if self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "http://localhost:3000/login")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path == "/stream":   # chunked, written in pieces
            self.send_response(200)
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            for part in (b"one ", b"two ", b"three"):
                self.wfile.write(b"%x\r\n%s\r\n" % (len(part), part))
            self.wfile.write(b"0\r\n\r\n")
            return
        if self.headers.get("Upgrade", "").lower() == "websocket":
            return self._ws()
        body = f"host={self.headers['Host']}".encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Set-Cookie", "grafana_session=abc; Domain=localhost; Path=/; HttpOnly")
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body[::-1])

    def _ws(self):   # a WebSocket echo: one masked text frame in, the same text back
        accept = base64.b64encode(hashlib.sha1((self.headers["Sec-WebSocket-Key"] + WS_GUID).encode()).digest()).decode()
        self.send_response(101, "Switching Protocols")
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        self.end_headers()
        b0, b1 = self.rfile.read(2)
        n, mask = b1 & 0x7F, self.rfile.read(4)
        data = bytes(c ^ mask[i % 4] for i, c in enumerate(self.rfile.read(n)))
        self.wfile.write(bytes([0x81, len(data)]) + data)
        self.close_connection = True


@pytest.fixture
def proxy(labs, monkeypatch):
    up = ThreadingHTTPServer(("127.0.0.1", 0), Upstream)
    threading.Thread(target=up.serve_forever, daemon=True).start()
    calls = []

    def connect(l, node, port, timeout=10):   # stands in for entering the node's netns
        calls.append((l.clab_name, node, port))
        return socket.create_connection(("127.0.0.1", up.server_address[1]), timeout)
    monkeypatch.setattr(webproxy, "CONNECT", connect)
    px = webproxy.start("127.0.0.1", 0)
    yield px.server_address[1], calls
    px.shutdown(); up.shutdown()


HOSTNAME = "obs--monitor--3000.localhost"


def get(port, path="/", host=HOSTNAME, method="GET", body=None, headers=None):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    c.request(method, path, body=body, headers={"Host": f"{host}:{port}", **(headers or {})})
    r = c.getresponse()
    return r, r.read(), c


def test_proxied_page_headers(proxy):
    port, calls = proxy
    r, body, _ = get(port)
    assert r.status == 200 and body == f"host={HOSTNAME}:{port}".encode()   # Host passes unchanged
    assert calls == [("obs", "monitor", 3000)]
    assert r.getheader("Access-Control-Allow-Origin") is None                  # no CORS
    assert "domain" not in r.getheader("Set-Cookie").lower()                   # host-only cookie
    assert r.getheader("Content-Security-Policy") == "frame-ancestors 'self'"  # never framed by PYITE or anyone else
    assert r.getheader("X-Frame-Options") == "SAMEORIGIN"


def test_refusals_are_never_framed_and_never_connect(proxy):
    port, calls = proxy
    r, body, _ = get(port, host="obs--monitor--9090.localhost")
    assert r.status == 404 and b"start the lab" in body
    assert r.getheader("X-Frame-Options") == "DENY" and r.getheader("Content-Security-Policy") == "frame-ancestors 'none'"
    r, _, _ = get(port, host="evil.example")
    assert r.status == 403
    assert calls == []


def test_keepalive_post_stream_and_redirect(proxy):
    port, _ = proxy
    r, body, c = get(port, "/x", method="POST", body=b"abc",
                     headers={"Content-Type": "application/json", "Origin": f"http://{HOSTNAME}:{port}"})
    assert body == b"cba"
    c.request("GET", "/stream", headers={"Host": f"{HOSTNAME}:{port}"})   # same client connection
    r = c.getresponse()
    assert r.getheader("Transfer-Encoding") == "chunked" and r.read() == b"one two three"
    r, _, _ = get(port, "/redirect")
    assert r.status == 302 and r.getheader("Location") == f"http://{HOSTNAME}:{port}/login"


def test_websocket_echo(proxy):
    port, _ = proxy
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    key = base64.b64encode(b"0123456789abcdef").decode()
    s.sendall((f"GET /api/live/ws HTTP/1.1\r\nHost: {HOSTNAME}:{port}\r\nOrigin: http://{HOSTNAME}:{port}\r\n"
               f"Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
    f = s.makefile("rb")
    assert f.readline().startswith(b"HTTP/1.1 101")
    head = {}
    while (line := f.readline()) not in (b"\r\n", b""):
        k, v = line.decode().split(":", 1)
        head[k.strip().lower()] = v.strip()
    assert head["sec-websocket-accept"] == base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest()).decode()
    assert head["upgrade"] == "websocket"
    msg, mask = b"hello grafana live", b"\x01\x02\x03\x04"
    s.sendall(bytes([0x81, 0x80 | len(msg)]) + mask + bytes(c ^ mask[i % 4] for i, c in enumerate(msg)))
    b0, n = f.read(2)
    assert b0 == 0x81 and f.read(n) == msg
    s.close()


def test_websocket_from_another_origin_refused(proxy):
    port, calls = proxy
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    s.sendall((f"GET /api/live/ws HTTP/1.1\r\nHost: {HOSTNAME}:{port}\r\nOrigin: http://localhost:8080\r\n"
               "Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: x\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
    assert s.makefile("rb").readline().startswith(b"HTTP/1.1 403")
    assert calls == []


# ---------------------------------------------------------------- page ports (Windows: pyite.mshome.net)

@pytest.fixture
def page_ports(labs, monkeypatch):
    monkeypatch.setattr(webproxy, "PAGE_PORTS", [8101, 8102])
    monkeypatch.setattr(webproxy, "ALT_HOSTS", {"pyite.mshome.net", "localhost", "127.0.0.1", "[::1]"})
    monkeypatch.setattr(webproxy, "_ALT_OF", {})
    return labs


def test_page_ports_given_out_and_reused(page_ports):
    assert webproxy.page_port("obs--monitor--3000") == 8101
    assert webproxy.page_port("obs--monitor--3000") == 8101          # stable
    assert webproxy.page_port("stopped--web--80") == 8102
    # the range is full: a page of a lab that isn't running gives its port up, a running one never does
    assert webproxy.page_port("other--x--1") == 8102
    page_ports.add("stopped")           # both labs run now: nothing to give up
    webproxy._ROUTES["t"] = 0.0
    webproxy._ALT_OF.pop("other--x--1"); webproxy._ALT_OF["stopped--web--80"] = 8102
    assert webproxy.page_port("more--y--2") is None
    p = webproxy.pages(lab([{"node": "monitor", "port": 3000, "label": "Grafana"}]))
    assert p[0]["alt_port"] == 8101
    # a stopped lab's pages get no page port (it could be given to another page before the lab starts)
    assert "alt_port" not in webproxy.pages(lab([{"node": "a", "port": 1, "label": "A"}], nodes=("a",), clab="idle"))[0]


def test_page_port_guard(page_ports):
    webproxy.page_port("obs--monitor--3000")
    g = lambda host, port, **h: webproxy.guard(h.pop("method", "GET"), {"Host": host, **{k.replace("_", "-"): v for k, v in h.items()}}, port)
    assert g("pyite.mshome.net:8101", 8101)[0] is None
    assert g("pyite.mshome.net:8101", 8101)[1][1:] == ("monitor", 3000)
    assert g("localhost:18101", 8101)[0] is None                                  # an SSH tunnel
    assert g("evil.example:8101", 8101)[0] == 403                                 # DNS rebinding
    assert g("obs--monitor--3000.localhost:8101", 8101)[0] == 403                 # page names belong on 8081
    assert g("pyite.mshome.net:8102", 8102)[0] == 404                             # no page on that port
    assert g("pyite.mshome.net:8101", 8101, Origin="http://pyite.mshome.net:8080", method="POST")[0] == 403   # not even the UI
    assert g("pyite.mshome.net:8101", 8101, Origin="http://pyite.mshome.net:8101", method="POST")[0] is None
    page_ports.clear(); webproxy._ROUTES["t"] = 0.0
    assert g("pyite.mshome.net:8101", 8101)[0] == 404                             # lab stopped


def test_page_port_end_to_end(page_ports, proxy, monkeypatch):
    s = socket.socket(); s.bind(("127.0.0.1", 0)); free = s.getsockname()[1]; s.close()
    monkeypatch.setattr(webproxy, "PAGE_PORTS", [free])
    assert webproxy.page_port("obs--monitor--3000") == free
    px = webproxy.start("127.0.0.1", 0)
    try:
        assert px.page_servers == [free]
        r, body, _ = get(free, host="pyite.mshome.net")
        assert r.status == 200 and body == f"host=pyite.mshome.net:{free}".encode()
        assert r.getheader("Content-Security-Policy") == "frame-ancestors 'self'"
    finally:
        px.shutdown()
