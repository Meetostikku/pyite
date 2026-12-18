"""The UI's request guard: loopback names on any port (#40), same-origin only, no rebound names."""
import pytest

from pyite import ui_server


def guard(headers: dict, method: str = "GET"):
    h = ui_server.Handler.__new__(ui_server.Handler)   # no socket: _guard only reads the headers
    h.headers = headers
    return h._guard(method)


@pytest.mark.parametrize("host", ["localhost:8080", "localhost:18080", "127.0.0.1:9000", "[::1]:8080", "localhost"])
def test_loopback_any_port(host):
    assert guard({"Host": host}) is None


@pytest.mark.parametrize("host", ["evil.example:8080", "localhost.evil.example:8080", "10.0.0.5:8080", "", "127.0.0.1.nip.io:8080"])
def test_other_names_refused(host):
    assert guard({"Host": host}) is not None


def test_same_origin_only():
    assert guard({"Host": "localhost:18080", "Origin": "http://localhost:18080"}) is None
    # a page from another local app must not drive the UI
    assert guard({"Host": "localhost:8080", "Origin": "http://localhost:3000"}) is not None
    assert guard({"Host": "localhost:8080", "Origin": "http://evil.example"}) is not None


def test_extra_hosts(monkeypatch):
    monkeypatch.setattr(ui_server, "EXTRA_HOSTS", {"pyite.mshome.net:8080"})
    assert guard({"Host": "pyite.mshome.net:8080", "Origin": "http://pyite.mshome.net:8080"}) is None
    assert guard({"Host": "pyite.mshome.net:9999"}) is not None


def test_post_must_be_json():
    assert guard({"Host": "localhost:8080", "Content-Type": "text/plain"}, "POST") is not None
    assert guard({"Host": "localhost:8080", "Content-Type": "application/json"}, "POST") is None



def _frame_headers(monkeypatch, path):
    h = ui_server.Handler.__new__(ui_server.Handler)
    h.path, sent = path, {}
    h.send_header = lambda k, v: sent.__setitem__(k, v)
    monkeypatch.setattr(ui_server.BaseHTTPRequestHandler, "end_headers", lambda self: None)
    h.end_headers()
    return sent


def test_no_page_may_be_framed(monkeypatch):
    # the viewer was docked in a frame for a day (Dec 6) and went back to its own window: no exceptions
    for p in ("/", "/index.html", "/api/labs", "/popout.html", "/viewer.html"):
        sent = _frame_headers(monkeypatch, p)
        assert sent["X-Frame-Options"] == "DENY" and sent["Content-Security-Policy"] == "frame-ancestors 'none'", p
