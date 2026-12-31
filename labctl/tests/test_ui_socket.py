"""The UI server's guard over a real socket.

test_ui_guard.py calls Handler._guard directly. These start the real ThreadingHTTPServer on an ephemeral
loopback port and send raw HTTP, so they prove the code that actually serves requests refuses what a web
page on another site could send: a foreign Host (DNS rebinding) or Origin, a cross-origin WebSocket
upgrade to the root terminal, a form-style POST to /exec, static-file path traversal, bad
Content-Length, and that every response carries the no-framing headers.

Nothing here runs a lab command: core.run and the terminal bridge are replaced by recorders, and a test
fails if a refused request reaches them.
"""
from __future__ import annotations

import socket
import threading
from http.server import ThreadingHTTPServer

import pytest

from pyite import core, ui_server

LAB = "shell-first-steps-commands"   # a real course lab (h1, r1, h2); only its definition is read
NODE = "h1"


@pytest.fixture
def server(monkeypatch):
    """The real Handler on 127.0.0.1:<ephemeral>, with lab commands and the pty bridge recorded, not run."""
    calls = {"run": [], "term": []}

    def fake_run(lab, node, cmd, via=None, **kw):
        calls["run"].append((lab.id, node, cmd))
        raise AssertionError("a lab command ran")   # no test here may get this far

    def fake_term(self, lab, node, shell, cols, rows):
        calls["term"].append((lab.id, node, shell))
        self.send_response(101, "Switching Protocols")
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.end_headers()
        self.close_connection = True

    monkeypatch.setattr(core, "run", fake_run)
    monkeypatch.setattr(ui_server.Handler, "_ws_terminal", fake_term)
    # the first lab lookup scans the whole course (2.5 s at load 21, past raw()'s 5 s at load 45: #1609);
    # do it here, so the requests below measure only the server's own checks
    core.find_lab(LAB)
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), ui_server.Handler)
    httpd.daemon_threads = True
    t = threading.Thread(target=httpd.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True)
    t.start()
    port = httpd.server_address[1]
    try:
        yield port, calls
    finally:
        httpd.shutdown()
        httpd.server_close()
        t.join(5)


def raw(port: int, head: str, body: bytes = b"", timeout: float = 5.0) -> tuple[int, dict, bytes]:
    """Send one raw request (head without the final blank line) and read the whole answer."""
    with socket.create_connection(("127.0.0.1", port), timeout=timeout) as s:
        s.sendall(head.replace("\n", "\r\n").encode() + b"\r\n\r\n" + body)
        data = b""
        try:
            while chunk := s.recv(65536):
                data += chunk
                if b"\r\n\r\n" in data:
                    h, _, rest = data.partition(b"\r\n\r\n")
                    n = [int(l.split(b":", 1)[1]) for l in h.split(b"\r\n") if l.lower().startswith(b"content-length:")]
                    if (n and len(rest) >= n[0]) or b" 101 " in h.split(b"\r\n")[0]:
                        break
        except socket.timeout:
            pass
    h, _, rest = data.partition(b"\r\n\r\n")
    lines = h.decode("latin-1").split("\r\n")
    status = int(lines[0].split()[1]) if lines and lines[0] else 0
    headers = {}
    for l in lines[1:]:
        k, _, v = l.partition(":")
        headers.setdefault(k.strip().lower(), v.strip())
    return status, headers, rest


def get(port, path, host=None, extra=""):
    return raw(port, f"GET {path} HTTP/1.1\nHost: {host or f'localhost:{port}'}\nConnection: close{extra}")


def post(port, path, body: bytes, ctype="application/json", host=None, extra=""):
    return raw(port, f"POST {path} HTTP/1.1\nHost: {host or f'localhost:{port}'}\nConnection: close\n"
                     f"Content-Type: {ctype}\nContent-Length: {len(body)}{extra}", body)


def ws_upgrade(port, origin=None, host=None, extra=""):
    o = f"\nOrigin: {origin}" if origin else ""
    return raw(port, f"GET /api/labs/{LAB}/term?node={NODE} HTTP/1.1\nHost: {host or f'localhost:{port}'}\n"
                     f"Upgrade: websocket\nConnection: Upgrade\nSec-WebSocket-Version: 13\n"
                     f"Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ=={o}{extra}")


# ---- Host and Origin, on the paths a browser tab can reach

def test_own_host_is_served(server):
    port, _ = server
    status, _, body = get(port, "/api/areas")
    assert status == 200 and body.startswith(b"[")


@pytest.mark.parametrize("host", ["evil.example", "localhost.evil.example:{port}", "10.0.0.5:{port}", "127.0.0.1.nip.io:{port}", ""])
def test_foreign_host_refused(server, host):
    port, _ = server
    status, _, body = get(port, "/api/areas", host=host.format(port=port) or " ")
    assert status == 403 and b"not allowed" in body


def test_absolute_uri_does_not_bypass_host(server):
    # the request line names a foreign authority; the Host header is the rebound name: refused
    port, _ = server
    status, _, _ = raw(port, "GET http://evil.example/api/areas HTTP/1.1\nHost: evil.example\nConnection: close")
    assert status == 403


@pytest.mark.parametrize("origin", ["http://evil.example", "http://localhost:3000", "null", "file://", "http://localhost:{port}.evil.example"])
def test_foreign_origin_refused(server, origin):
    port, _ = server
    status, _, _ = get(port, "/api/areas", extra=f"\nOrigin: {origin.format(port=port)}")
    assert status == 403


def test_cross_site_fetch_refused(server):
    port, _ = server
    assert get(port, "/api/areas", extra="\nSec-Fetch-Site: cross-site")[0] == 403
    assert get(port, "/api/areas", extra="\nSec-Fetch-Site: same-origin")[0] == 200


# ---- the root terminal (WebSocket) and /exec

def test_terminal_upgrade_same_origin_reaches_the_bridge(server):
    # the positive control: the recorder sits where the pty bridge would start
    port, calls = server
    status, headers, _ = ws_upgrade(port, origin=f"http://localhost:{port}")
    assert status == 101 and headers["upgrade"] == "websocket"
    assert len(calls["term"]) == 1 and calls["term"][0][1] == NODE


@pytest.mark.parametrize("origin", ["http://evil.example", "http://localhost:3000", "null"])
def test_terminal_upgrade_cross_origin_refused(server, origin):
    # browsers let any page open a WebSocket to localhost; only Origin tells them apart
    port, calls = server
    status, _, body = ws_upgrade(port, origin=origin)
    assert status == 403 and b"not allowed" in body
    assert calls["term"] == []


def test_terminal_upgrade_rebound_host_refused(server):
    port, calls = server
    status, _, _ = ws_upgrade(port, origin="http://evil.example:8080", host="evil.example:8080")
    assert status == 403 and calls["term"] == []


def test_terminal_upgrade_cross_site_refused(server):
    port, calls = server
    status, _, _ = ws_upgrade(port, extra="\nSec-Fetch-Site: cross-site")
    assert status == 403 and calls["term"] == []


def test_exec_form_post_refused(server):
    # an HTML form can POST text/plain or urlencoded across sites, never application/json
    port, calls = server
    for ctype in ("text/plain", "application/x-www-form-urlencoded", "multipart/form-data; boundary=x"):
        status, _, _ = post(port, f"/api/labs/{LAB}/exec", b'{"node": "h1", "cmd": "id"}', ctype=ctype)
        assert status == 403, ctype
    status, _, _ = post(port, f"/api/labs/{LAB}/exec", b'{"node": "h1", "cmd": "id"}',
                        extra="\nOrigin: http://evil.example")
    assert status == 403
    assert calls["run"] == []


# ---- static files

@pytest.mark.parametrize("path", [
    "/../../../../etc/passwd", "/..%2f..%2f..%2fetc%2fpasswd", "/%2e%2e/%2e%2e/%2e%2e/etc/passwd",
    "//etc/passwd", "/ui/../../pyite/ui_server.py", "/../pyite/ui_server.py", "/./../pyite/core.py",
    "/..\\..\\pyite\\core.py",
])
def test_static_traversal_refused(server, path):
    port, _ = server
    status, _, body = get(port, path)
    assert status == 404, (path, status)
    assert b"root:" not in body and b"import" not in body


def test_static_symlink_out_of_ui_refused(server, monkeypatch, tmp_path):
    port, _ = server
    ui = tmp_path / "ui"
    ui.mkdir()
    (ui / "ok.js").write_text("ok")
    (tmp_path / "secret.txt").write_text("secret")
    (ui / "link.txt").symlink_to(tmp_path / "secret.txt")
    monkeypatch.setattr(ui_server, "STATIC", ui.resolve())
    assert get(port, "/ok.js")[0] == 200
    status, _, body = get(port, "/link.txt")
    assert status == 404 and b"secret" not in body


def test_static_serves_the_ui(server):
    port, _ = server
    status, headers, body = get(port, "/")
    assert status == 200 and headers["content-type"].startswith("text/html") and b"<html" in body.lower()
    assert headers["x-content-type-options"] == "nosniff"


def test_static_etag_revalidates_with_a_304(server, monkeypatch, tmp_path):
    # the UI's cache-busting: an unchanged file costs a 304 and no body, a changed one comes whole again
    import os
    port, _ = server
    ui = tmp_path / "ui"
    ui.mkdir()
    f = ui / "app.js"
    f.write_text("one")
    monkeypatch.setattr(ui_server, "STATIC", ui.resolve())
    status, h, body = get(port, "/app.js")
    assert status == 200 and body == b"one" and h["cache-control"] == "no-cache"
    tag = h["etag"]
    status, h, body = get(port, "/app.js", extra=f"\nIf-None-Match: {tag}")
    assert status == 304 and body == b"" and h["etag"] == tag
    assert get(port, "/app.js", extra='\nIf-None-Match: "other", ' + tag)[0] == 304
    f.write_text("two!")
    os.utime(f, ns=(f.stat().st_atime_ns, f.stat().st_mtime_ns + 1_000_000))
    status, h, body = get(port, "/app.js", extra=f"\nIf-None-Match: {tag}")
    assert status == 200 and body == b"two!" and h["etag"] != tag


def test_pages_carry_no_hand_kept_cache_busters():
    # ETags do it (test above); a ?v=N would only make merge conflicts again
    import re
    for page in ui_server.STATIC.glob("*.html"):
        assert not re.search(r'(?:src|href)="[^"]+\?v=', page.read_text()), page.name


# ---- request bodies

def test_oversized_body_refused_before_reading(server):
    # the size check comes from Content-Length alone: nothing is read, no command runs
    port, calls = server
    n = ui_server.MAX_BODY + 1
    status, _, body = raw(port, f"POST /api/labs/{LAB}/exec HTTP/1.1\nHost: localhost:{port}\nConnection: close\n"
                                f"Content-Type: application/json\nContent-Length: {n}", b"{}")
    assert status == 400 and b"request body over" in body
    assert calls["run"] == []


def test_non_numeric_content_length_refused(server):
    port, calls = server
    status, _, _ = raw(port, f"POST /api/labs/{LAB}/exec HTTP/1.1\nHost: localhost:{port}\nConnection: close\n"
                             f"Content-Type: application/json\nContent-Length: ten", b"{}")
    assert status == 400 and calls["run"] == []


def test_bad_json_refused(server):
    port, calls = server
    status, _, _ = post(port, f"/api/labs/{LAB}/exec", b'{"node": ')
    assert status == 400 and calls["run"] == []


def test_negative_content_length_refused(server):
    # the client keeps the connection open, as a browser would: the server must answer, not wait for EOF
    port, calls = server
    status, _, _ = raw(port, f"POST /api/labs/{LAB}/exec HTTP/1.1\nHost: localhost:{port}\n"
                             f"Content-Type: application/json\nContent-Length: -1", b'{"node": "h1", "cmd": "id"}',
                       timeout=10)    # a server that waits for EOF never answers; 1 s lost a loaded host's answer (#1675)
    assert status == 400 and calls["run"] == []


def test_duplicate_host_refused(server):
    port, _ = server
    status, _, _ = raw(port, f"GET /api/areas HTTP/1.1\nHost: localhost:{port}\nHost: evil.example\nConnection: close")
    assert status == 400 or status == 403


def test_duplicate_host_foreign_first_refused(server):
    port, _ = server
    status, _, _ = raw(port, f"GET /api/areas HTTP/1.1\nHost: evil.example\nHost: localhost:{port}\nConnection: close")
    assert status == 403


# ---- framing headers on every page and every kind of answer

FRAMING = {"x-frame-options": "DENY", "content-security-policy": "frame-ancestors 'none'"}


def _paths():
    pages = sorted("/" + p.name for p in ui_server.STATIC.glob("*.html"))
    return ["/"] + pages + ["/app.js", "/style.css", "/api/areas", "/api/nope", "/no-such-file.html"]


@pytest.mark.parametrize("path", _paths())
def test_framing_headers_on_every_answer(server, path):
    port, _ = server
    status, headers, _ = get(port, path)
    assert status in (200, 404)
    for k, v in FRAMING.items():
        assert headers.get(k) == v, (path, k)


def test_framing_headers_on_refusals(server):
    port, _ = server
    for status, headers, _ in (get(port, "/", host="evil.example"), ws_upgrade(port, origin="http://evil.example")):
        assert status == 403
        for k, v in FRAMING.items():
            assert headers.get(k) == v
