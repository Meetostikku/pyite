"""Lab web pages (webproxy.py): declarations, the Host guard, only declared pages of running labs, framing,
and HTTP and WebSocket relayed through the proxy to a local stand-in for a service inside a node."""
import base64
import contextlib
import hashlib
import http.client
import json
import socket
import struct
import subprocess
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
    assert webproxy.validate(lab("grafana")) == ["web: must be a list of {node, port, label, path?, service?, tls?}"]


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
    assert p == [{"node": "monitor", "port": 9090, "label": "Prometheus", "path": "/targets", "ref": "monitor",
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


def test_null_origin_only_from_the_page_itself(labs):
    # a page with Referrer-Policy: no-referrer posts its own form with Origin: null (#1562, Keycloak's sign-in)
    h = "obs--monitor--3000.localhost:8081"
    assert _guard(h, Origin="null", Sec_Fetch_Site="same-origin", method="POST")[0] is None
    assert _guard(h, Origin="null", method="POST")[0] == 403                                # no browser marker
    assert _guard(h, Origin="null", Sec_Fetch_Site="same-site", method="POST")[0] == 403    # another lab page
    assert _guard(h, Origin="null", Sec_Fetch_Site="cross-site", method="POST")[0] == 403   # a sandboxed frame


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
        if self.path.startswith("/https-redirect"):   # Pomerium: always https, to itself or another page (#1656)
            self.send_response(302)
            self.send_header("Location", self.path.split("to=", 1)[1])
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


def test_https_redirect_to_a_page_becomes_http(proxy):
    # the proxy serves pages over http only: an https Location to any page on its own port is the same page over http
    port, _ = proxy
    for to, want in ((f"https://{HOSTNAME}:{port}/x?a=1", f"http://{HOSTNAME}:{port}/x?a=1"),
                     (f"https://obs--idp--8443.localhost:{port}/oauth2/callback?code=z", f"http://obs--idp--8443.localhost:{port}/oauth2/callback?code=z"),
                     (f"https://{HOSTNAME}:{port}", f"http://{HOSTNAME}:{port}"),
                     ("https://example.com/", "https://example.com/"),                 # not a page: left alone
                     (f"https://{HOSTNAME}:{port + 1}/", f"https://{HOSTNAME}:{port + 1}/")):   # another port: left alone
        r, _, _ = get(port, "/https-redirect?to=" + to)
        assert r.status == 302 and r.getheader("Location") == want, to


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
def page_ports(labs, monkeypatch, tmp_path):
    monkeypatch.setattr(webproxy, "PAGE_PORTS", [8101, 8102])
    monkeypatch.setattr(webproxy, "ALT_HOSTS", {"pyite.mshome.net", "localhost", "127.0.0.1", "[::1]"})
    monkeypatch.setattr(webproxy, "PAGE_REGISTRY", tmp_path / "web" / "page-ports.json")
    monkeypatch.setattr(webproxy, "_SERVING", {"host": None, "ports": {}})
    fresh()
    yield labs
    fresh()


def fresh():
    """As a new labctl process would start: nothing in memory, only the registry file."""
    webproxy._ALT_OF.clear(); webproxy._BAD.clear(); webproxy._REG["mtime"] = None


def two_names(want_same: bool):
    """Two page names whose preferred ports (of 8101, 8102) are the same, or differ."""
    names = [f"lab{i}--n--80" for i in range(40)]
    first = names[0]
    other = next(n for n in names[1:] if (webproxy.preferred_port(n) == webproxy.preferred_port(first)) == want_same)
    return first, other


def test_page_port_comes_from_the_name_and_is_kept(page_ports):
    """#1565: a page's port is worked out from its name, recorded, and the same in a new process."""
    a, b = two_names(want_same=False)
    pa, pb = webproxy.page_port(a), webproxy.page_port(b)
    assert pa == webproxy.preferred_port(a) and pb == webproxy.preferred_port(b) and pa != pb
    assert webproxy.page_port(a) == pa                                  # stable
    assert json.loads(webproxy.PAGE_REGISTRY.read_text())["ports"] == {a: pa, b: pb}
    fresh()                                                             # labctl ui restarted, or the VM
    assert webproxy.page_port(b) == pb and webproxy.page_port(a) == pa
    webproxy.PAGE_REGISTRY.unlink(); fresh()                            # a reinstalled VM: no registry
    assert webproxy.page_port(a) == pa                                  # the name alone gives the same port


def test_page_port_collision_takes_the_next_and_keeps_it(page_ports):
    a, b = two_names(want_same=True)
    pa = webproxy.page_port(a)
    pb = webproxy.page_port(b)
    assert pb != pa and {pa, pb} == {8101, 8102}
    fresh()
    assert webproxy.page_port(b) == pb                                  # remembered, not worked out again


def test_page_port_another_process_sees_the_same_registry(page_ports):
    a, b = two_names(want_same=True)
    pa = webproxy.page_port(a)                       # labctl up gave a port out
    webproxy._ALT_OF.clear()                         # labctl ui, which had read the file before that
    webproxy._REG["mtime"] = -1
    assert webproxy.page_port(b) != pa               # it reads the file again before giving b a port


def test_page_port_full_range_gives_up_only_a_stopped_labs_port(page_ports):
    webproxy._SERVING["host"] = None
    running = {"obs--monitor--3000"}
    p1 = webproxy.page_port("obs--monitor--3000")
    p2 = webproxy.page_port("stopped--web--80")
    assert {p1, p2} == {8101, 8102}
    assert webproxy.page_port("other--x--1", live=running) == p2        # the stopped lab's page gives its port up
    assert webproxy.page_port("more--y--2", live=running | {"other--x--1"}) is None   # nothing to give up
    p = webproxy.pages(lab([{"node": "monitor", "port": 3000, "label": "Grafana"}]))
    assert p[0]["alt_port"] == p1
    # a stopped lab's pages aren't listed with a page port
    assert "alt_port" not in webproxy.pages(lab([{"node": "a", "port": 1, "label": "A"}], nodes=("a",), clab="idle"))[0]


def test_page_port_held_by_something_else_moves_the_page(page_ports, monkeypatch):
    s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(); held = s.getsockname()[1]
    t = socket.socket(); t.bind(("127.0.0.1", 0)); spare = t.getsockname()[1]; t.close()
    try:
        monkeypatch.setattr(webproxy, "PAGE_PORTS", [held, spare])
        monkeypatch.setattr(webproxy, "preferred_port", lambda name: held)
        webproxy._SERVING["host"] = "127.0.0.1"
        assert webproxy.page_port("obs--monitor--3000") == held          # given out, then the bind fails
        assert webproxy.page_port("obs--monitor--3000") == spare         # so the page moved, for good
        assert json.loads(webproxy.PAGE_REGISTRY.read_text())["ports"] == {"obs--monitor--3000": spare}
        assert spare in webproxy._SERVING["ports"]
    finally:
        s.close()
        for srv in webproxy._SERVING["ports"].values():
            srv.server_close()


def test_page_origin_is_the_localhost_name_on_every_os(page_ports):
    """#1565, option A: a lab is told the same origin everywhere; Windows reaches it through the relay (#1485)."""
    l = lab([{"node": "monitor", "port": 3000, "label": "Grafana"}])
    assert webproxy.page_origin(l, "monitor", 3000) == "http://obs--monitor--3000.localhost:8081"


def test_a_page_whose_origin_the_lab_uses_gets_no_page_port(page_ports, tmp_path):
    """The UI must open such a page at the origin the lab was told, never on a page port."""
    topo = tmp_path / "obs.clab.yml"
    topo.write_text("topology:\n  nodes:\n    monitor:\n      env:\n"
                    "        GF_SERVER_ROOT_URL: ${PYITE_WEB_ORIGIN_MONITOR_3000:=http://obs--monitor--3000.localhost:8081}\n")
    l = lab([{"node": "monitor", "port": 3000, "label": "Grafana"}, {"node": "r1", "port": 80, "label": "Site"}])
    l.clab_source = topo
    assert webproxy.origins_used(l) == {"PYITE_WEB_ORIGIN_MONITOR_3000"}
    p = {w["node"]: w for w in webproxy.pages(l)}
    assert p["monitor"]["fixed_origin"] is True and "alt_port" not in p["monitor"]
    assert p["monitor"]["url"] == "http://obs--monitor--3000.localhost:8081/"
    assert "fixed_origin" not in p["r1"]


def test_page_port_guard(page_ports, monkeypatch):
    monkeypatch.setattr(webproxy, "preferred_port", lambda name: 8101)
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
        assert list(px.page_servers) == [free]
        r, body, _ = get(free, host="pyite.mshome.net")
        assert r.status == 200 and body == f"host=pyite.mshome.net:{free}".encode()
        assert r.getheader("Content-Security-Policy") == "frame-ancestors 'self'"
    finally:
        px.shutdown()


# ---------------------------------------------------------------- Kubernetes Service pages (#1483)

HUBBLE = {"node": "cp", "service": "kube-system/hubble-ui", "port": 80, "label": "Hubble UI"}
WHISKER = {"node": "cp", "service": "calico-system/whisker", "port": 8081, "label": "Whisker"}


def k8s(web, clab="k8s-cilium"):
    return lab(web, nodes=("cp", "w1"), clab=clab)


def test_service_declarations():
    assert webproxy.validate(k8s([HUBBLE, WHISKER])) == []
    assert webproxy.validate(k8s([{**HUBBLE, "service": "hubble-ui"}])) == []          # namespace default
    for bad in ("Kube-System/hubble-ui", "kube-system/", "a/b/c", "kube_system/x", 80):
        errs = webproxy.validate(k8s([{**HUBBLE, "service": bad}]))
        assert any("service must be namespace/name" in e for e in errs), (bad, errs)
    # named after the Service, so two Services on one node and port are two pages; the same one twice isn't
    assert webproxy.validate(k8s([HUBBLE, {**HUBBLE, "service": "default/other-ui", "label": "Other"}])) == []
    assert any("twice" in e for e in webproxy.validate(k8s([HUBBLE, {**HUBBLE, "label": "again"}])))
    # a node page and a Service page on the same node and port don't clash either
    assert webproxy.validate(k8s([HUBBLE, {"node": "cp", "port": 80, "label": "cp's own"}])) == []


def test_service_workbook_links_use_the_service_name(tmp_path):
    l = lab([HUBBLE], nodes=("cp",), clab="k8s", tmp=tmp_path, readme="[Open Hubble](web:hubble-ui:80)")
    assert webproxy.validate(l) == []
    l = lab([HUBBLE], nodes=("cp",), clab="k8s", tmp=tmp_path, readme="[Open Hubble](web:cp:80)")
    assert webproxy.validate(l) == ["README: link web:cp:80 is not in web: (declare the page first)"]


def test_service_page_url_and_route(monkeypatch):
    l = k8s([HUBBLE, WHISKER])
    p = webproxy.pages(l)
    assert [w["url"] for w in p] == [f"http://k8s-cilium--hubble-ui--80.localhost:{webproxy.PORT}/",
                                     f"http://k8s-cilium--whisker--8081.localhost:{webproxy.PORT}/"]
    assert p[0]["node"] == "cp" and p[0]["service"] == "kube-system/hubble-ui" and p[0]["ref"] == "hubble-ui"
    monkeypatch.setattr(core, "running_labs", lambda: {"k8s-cilium"})
    monkeypatch.setattr(core, "all_labs", lambda: [l])
    webproxy._ROUTES.update(t=0.0, map={})
    try:
        st, route = webproxy.guard("GET", {"Host": "k8s-cilium--whisker--8081.localhost:8081"})
        assert st is None and route[1:] == ("cp", 8081) and route.web["service"] == "calico-system/whisker"
        assert webproxy.guard("GET", {"Host": "k8s-cilium--cp--8081.localhost:8081"})[0] == 404   # not the node
    finally:
        webproxy._ROUTES.update(t=0.0, map={})


def test_forward_port_is_stable_and_out_of_nodeport_range():
    a = webproxy.forward_port("kube-system/hubble-ui", 80)
    assert a == webproxy.forward_port("kube-system/hubble-ui", 80)
    assert a != webproxy.forward_port("calico-system/whisker", 8081)
    assert webproxy.FORWARD_BASE <= a < webproxy.FORWARD_BASE + webproxy.FORWARD_SPAN
    assert not 30000 <= a <= 32767


def test_forward_script_supervises_kubectl():
    lp = webproxy.forward_port("kube-system/hubble-ui", 80)
    s = webproxy.forward_script("kube-system/hubble-ui", 80, lp)
    assert f"kubectl port-forward --address 127.0.0.1 -n kube-system svc/hubble-ui {lp}:80" in s
    assert s.count("while :; do") == 1 and "sleep 2; done" in s                       # restarted when it exits
    assert f"/run/pyite-web/{lp}.pid" in s and f"/run/pyite-web/{lp}.target" in s


def test_ensure_forward_starts_once_and_replaces_another_target(monkeypatch):
    l = k8s([HUBBLE])
    calls, state = [], {"target": "", "alive": False}

    def sh(argv, **kw):
        calls.append(argv)
        if argv[:3] == ["docker", "exec", "-d"]:
            state.update(target="kube-system/hubble-ui:80", alive=True)
        out = (state["target"] + ("\nALIVE" if state["alive"] else "")) if "kill -0" in argv[-1] else ""
        return SimpleNamespace(returncode=0, stdout=out, stderr="")
    monkeypatch.setattr(core, "sh", sh)
    monkeypatch.setattr(webproxy, "_pid", lambda lab, node: 4242)
    monkeypatch.setattr(webproxy, "_FORWARDS", {})
    lp = webproxy.ensure_forward(l, "cp", "kube-system/hubble-ui", 80)
    assert lp == webproxy.forward_port("kube-system/hubble-ui", 80)
    started = [c for c in calls if c[:3] == ["docker", "exec", "-d"]]
    assert len(started) == 1 and started[0][3] == "nf-k8s-cilium-cp"
    assert webproxy.ensure_forward(l, "cp", "kube-system/hubble-ui", 80) == lp       # cached: nothing run
    assert len([c for c in calls if c[:3] == ["docker", "exec", "-d"]]) == 1
    # found running (another process started it): not started again
    monkeypatch.setattr(webproxy, "_FORWARDS", {})
    webproxy.ensure_forward(l, "cp", "kube-system/hubble-ui", 80)
    assert len([c for c in calls if c[:3] == ["docker", "exec", "-d"]]) == 1
    # a series lab left another Service's forward on that port: stopped and replaced
    monkeypatch.setattr(webproxy, "_FORWARDS", {})
    state.update(target="default/other:80", alive=True)
    webproxy.ensure_forward(l, "cp", "kube-system/hubble-ui", 80)
    assert len([c for c in calls if c[:3] == ["docker", "exec", "-d"]]) == 2
    assert any("pkill -P" in c[-1] for c in calls)


def test_service_page_end_to_end_connects_to_the_forward(labs, monkeypatch):
    up = ThreadingHTTPServer(("127.0.0.1", 0), Upstream)
    threading.Thread(target=up.serve_forever, daemon=True).start()
    l = k8s([HUBBLE], clab="obs")
    labs.add("obs")
    monkeypatch.setattr(core, "all_labs", lambda: [l])
    webproxy._ROUTES.update(t=0.0, map={})
    calls = []
    monkeypatch.setattr(webproxy, "ensure_forward", lambda lab, node, svc, port: 42123)
    monkeypatch.setattr(webproxy, "CONNECT", lambda l, node, port, timeout=10: calls.append((node, port)) or
                        socket.create_connection(("127.0.0.1", up.server_address[1]), timeout))
    px = webproxy.start("127.0.0.1", 0)
    try:
        r, body, _ = get(px.server_address[1], host="obs--hubble-ui--80.localhost")
        assert r.status == 200 and calls == [("cp", 42123)]
    finally:
        px.shutdown(); up.shutdown()


def test_service_page_not_up_says_what_kubectl_said(labs, monkeypatch):
    l = k8s([HUBBLE], clab="obs")
    labs.add("obs")
    monkeypatch.setattr(core, "all_labs", lambda: [l])
    webproxy._ROUTES.update(t=0.0, map={})
    monkeypatch.setattr(webproxy, "ensure_forward", lambda lab, node, svc, port: 42123)
    monkeypatch.setattr(webproxy, "forward_log", lambda lab, node, lp: 'error: services "hubble-ui" not found')
    monkeypatch.setattr(webproxy.time, "sleep", lambda s: None)

    def refuse(*a, **k):
        raise OSError("connection refused")
    monkeypatch.setattr(webproxy, "CONNECT", refuse)
    px = webproxy.start("127.0.0.1", 0)
    try:
        r, body, _ = get(px.server_address[1], host="obs--hubble-ui--80.localhost")
        assert r.status == 502 and b'services "hubble-ui" not found' in body and b"kube-system/hubble-ui" in body
    finally:
        px.shutdown()


def test_post_deploy_starts_service_forwards(monkeypatch):
    l = k8s([HUBBLE, {"node": "cp", "port": 9090, "label": "plain"}, WHISKER])
    got = []
    monkeypatch.setattr(webproxy, "ensure_forward", lambda lab, node, svc, port: got.append((node, svc, port)))
    webproxy.start_forwards(l)
    assert got == [("cp", "kube-system/hubble-ui", 80), ("cp", "calico-system/whisker", 8081)]

    def broken(*a):
        raise OSError("node gone")
    monkeypatch.setattr(webproxy, "ensure_forward", broken)
    webproxy.start_forwards(l)   # never raises: retried when the page is opened


# ---------------------------------------------------------------- HTTPS pages, the lab CA only (#1484)

def test_tls_declarations():
    ok = {"node": "monitor", "port": 9200, "label": "OpenSearch", "tls": {"ca": "/etc/lab-ca/ca.crt"}}
    assert webproxy.validate(lab([ok])) == []
    assert webproxy.validate(lab([{**ok, "tls": {"ca": "/ca.crt", "ca_node": "r1", "server_name": "search.lab"}}])) == []
    for tls, want in (({}, "tls needs ca"), ({"ca": "ca.crt"}, "tls needs ca"), ("/ca.crt", "tls must be a mapping"),
                      ({"ca": "/c", "verify": False}, "unknown tls field"), ({"ca": "/c", "ca_node": "x"}, "ca_node"),
                      ({"ca": "/c", "server_name": "a b"}, "server_name")):
        errs = webproxy.validate(lab([{**ok, "tls": tls}]))
        assert any(want in e for e in errs), (tls, errs)
    page = webproxy.pages(lab([ok]))[0]
    assert page["tls"] is True and "/etc/lab-ca" not in str(page)   # the UI isn't told the CA's path


def test_server_name_defaults():
    assert webproxy.server_name("search", {"tls": {"ca": "/c"}}) == "search"
    assert webproxy.server_name("cp", {"service": "calico-system/whisker", "tls": {"ca": "/c"}}) == "whisker.calico-system.svc"
    assert webproxy.server_name("cp", {"service": "a/b", "tls": {"ca": "/c", "server_name": "x.lab"}}) == "x.lab"


def _openssl(*args, cwd):
    import subprocess
    subprocess.run(["openssl", *args], cwd=cwd, check=True, capture_output=True)


@pytest.fixture(scope="module")
def certs(tmp_path_factory):
    """A lab CA, a certificate it signs for `monitor`, and one from another CA."""
    import shutil
    if not shutil.which("openssl"):
        pytest.skip("openssl not installed")
    d = tmp_path_factory.mktemp("ca")
    for ca in ("ca", "other"):
        # what Python 3.13+'s strict check asks of a CA (VERIFY_X509_STRICT): critical constraints, key usage
        _openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", f"/CN=PYITE lab {ca}",
                 "-addext", "basicConstraints=critical,CA:TRUE", "-addext", "keyUsage=critical,keyCertSign,cRLSign",
                 "-keyout", f"{ca}.key", "-out", f"{ca}.crt", cwd=d)
    (d / "san.ext").write_text("subjectAltName=DNS:monitor\nbasicConstraints=critical,CA:FALSE\n"
                               "keyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\n"
                               "subjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid,issuer\n")
    for ca, name in (("ca", "srv"), ("other", "rogue")):
        _openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=monitor", "-keyout", f"{name}.key",
                 "-out", f"{name}.csr", cwd=d)
        _openssl("x509", "-req", "-in", f"{name}.csr", "-CA", f"{ca}.crt", "-CAkey", f"{ca}.key", "-CAcreateserial",
                 "-days", "2", "-extfile", "san.ext", "-out", f"{name}.crt", cwd=d)
    return d


@pytest.fixture
def tls_proxy(labs, certs, monkeypatch):
    """The proxy in front of an HTTPS stand-in, the page declared with tls: {ca}; returns a function that
    starts the stand-in with a given certificate."""
    import ssl
    started = []

    def run(cert="srv", tls=None):
        up = ThreadingHTTPServer(("127.0.0.1", 0), Upstream)
        sctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        sctx.load_cert_chain(certs / f"{cert}.crt", certs / f"{cert}.key")
        up.socket = sctx.wrap_socket(up.socket, server_side=True)
        threading.Thread(target=up.serve_forever, daemon=True).start()
        l = lab([{"node": "monitor", "port": 9200, "label": "OpenSearch", "tls": tls or {"ca": "/etc/lab-ca/ca.crt"}}])
        monkeypatch.setattr(core, "all_labs", lambda: [l])
        webproxy._ROUTES.update(t=0.0, map={})
        monkeypatch.setattr(webproxy, "CONNECT", lambda l, node, port, timeout=10:
                            socket.create_connection(("127.0.0.1", up.server_address[1]), timeout))
        monkeypatch.setattr(webproxy, "_CTX", {})
        monkeypatch.setattr(webproxy, "_pid", lambda lab, node: 1)
        monkeypatch.setattr(webproxy, "read_node_file", lambda lab, node, path:
                            (certs / "ca.crt").read_text() if path == "/etc/lab-ca/ca.crt" else "")
        px = webproxy.start("127.0.0.1", 0)
        started.extend([up, px])
        return px.server_address[1]
    yield run
    for s in started:
        s.shutdown()


def test_https_page_trusted_by_the_lab_ca(tls_proxy):
    port = tls_proxy()
    r, body, _ = get(port, host="obs--monitor--9200.localhost")
    assert r.status == 200 and body == f"host=obs--monitor--9200.localhost:{port}".encode()


def test_https_page_from_another_ca_is_refused(tls_proxy):
    port = tls_proxy(cert="rogue")
    r, body, _ = get(port, host="obs--monitor--9200.localhost")
    assert r.status == 502 and b"lab CA doesn't vouch for" in body


def test_https_page_with_the_wrong_name_is_refused(tls_proxy):
    port = tls_proxy(tls={"ca": "/etc/lab-ca/ca.crt", "server_name": "search.lab"})
    r, body, _ = get(port, host="obs--monitor--9200.localhost")
    assert r.status == 502 and b"search.lab" in body


def test_https_page_before_the_ca_exists(tls_proxy):
    port = tls_proxy(tls={"ca": "/not/yet.crt"})
    r, body, _ = get(port, host="obs--monitor--9200.localhost")
    assert r.status == 502 and b"isn't on monitor yet" in body


def test_https_websocket_echo(tls_proxy):
    port = tls_proxy()
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    host = f"obs--monitor--9200.localhost:{port}"
    key = base64.b64encode(b"0123456789abcdef").decode()
    s.sendall((f"GET /ws HTTP/1.1\r\nHost: {host}\r\nOrigin: http://{host}\r\nUpgrade: websocket\r\n"
               f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
    f = s.makefile("rb")
    assert f.readline().startswith(b"HTTP/1.1 101")
    while f.readline() not in (b"\r\n", b""):
        pass
    msg, mask = b"flows over tls", b"\x05\x06\x07\x08"
    s.sendall(bytes([0x81, 0x80 | len(msg)]) + mask + bytes(c ^ mask[i % 4] for i, c in enumerate(msg)))
    b0, n = f.read(2)
    assert b0 == 0x81 and f.read(n) == msg
    s.close()


def test_no_switch_turns_verification_off():
    src = (Path(webproxy.__file__)).read_text()
    assert "CERT_NONE" not in src and "check_hostname = False" not in src and "_create_unverified_context" not in src


# ---------------------------------------------------------------- the origins a lab is told (#1565)

def test_origin_var_names():
    assert webproxy.origin_var("idp", 8080) == "PYITE_WEB_ORIGIN_IDP_8080"
    assert webproxy.origin_var("hubble-ui", 80) == "PYITE_WEB_ORIGIN_HUBBLE_UI_80"


def test_origin_env_covers_every_declared_page(monkeypatch):
    monkeypatch.setattr(webproxy, "PAGE_PORTS", [])
    l = lab([{"node": "monitor", "port": 3000, "label": "Grafana"}, {"node": "r1", "port": 80, "label": "Site"},
             {"node": "gone", "port": 1, "label": "No such node"}], clab="sso-web")
    assert webproxy.origin_env(l) == {"PYITE_WEB_ORIGIN_MONITOR_3000": "http://sso-web--monitor--3000.localhost:8081",
                                      "PYITE_WEB_ORIGIN_R1_80": "http://sso-web--r1--80.localhost:8081"}
    assert webproxy.origin_env(lab([])) == {}


def test_origin_env_has_no_session_prefix(monkeypatch):
    """#1882: a prefixed (test) session gets the topology's own origin, the one the lab's configs and checks name."""
    monkeypatch.setattr(webproxy, "PAGE_PORTS", [])
    monkeypatch.setenv("PYITE_LAB_PREFIX", "ws1cl")
    l = lab([{"node": "idp", "port": 8080, "label": "Keycloak"}], nodes=("idp",), clab="ws1cl--sso-web")
    assert webproxy.origin_env(l) == {"PYITE_WEB_ORIGIN_IDP_8080": "http://sso-web--idp--8080.localhost:8081"}


def test_deploy_gives_containerlab_the_origins(monkeypatch):
    """labctl's containerlab deploy gets the variables; a lab with no pages deploys as before (no env)."""
    seen = []
    def sh(cmd, timeout=0, **k):
        seen.append((cmd[:2], k.get("env")))
        return subprocess.CompletedProcess(cmd, 0, "", "")
    monkeypatch.setattr(webproxy, "PAGE_PORTS", [])
    monkeypatch.setattr(core, "sh", sh)
    monkeypatch.setattr(core, "_missing_images", lambda l: [])
    monkeypatch.setattr(core, "_lab_containers", lambda l: {l.container(n): "running" for n in l.nodes})
    monkeypatch.setattr(core, "_deploy_lock", contextlib.nullcontext)
    l = lab([{"node": "monitor", "port": 3000, "label": "Grafana"}], clab="sso-web")
    l.topo_file = Path("/x.clab.yml")
    core._clab_deploy(l)
    assert seen == [(["containerlab", "deploy"], {"PYITE_WEB_ORIGIN_MONITOR_3000": "http://sso-web--monitor--3000.localhost:8081"})]
    seen.clear(); l.data = {}
    core._clab_deploy(l)
    assert seen == [(["containerlab", "deploy"], None)]
