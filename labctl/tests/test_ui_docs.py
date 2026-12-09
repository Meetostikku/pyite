"""The Help panel's /docs route (#296): guides and their images only, never anything else in the repo."""
import io
import json

import pytest

from pyite import ui_server


@pytest.fixture
def docs(tmp_path, monkeypatch):
    d = tmp_path / "docs"
    (d / "img").mkdir(parents=True)
    (d / "images" / "ui").mkdir(parents=True)
    (d / "adr").mkdir()
    (d / "USER_GUIDE.md").write_text("# Guide\n")
    (d / "img" / "home.png").write_bytes(b"\x89PNG fake")
    (d / "images" / "ui" / "a.svg").write_text("<svg/>")
    (d / "adr" / "0001.md").write_text("# ADR\n")
    (d / "img" / "notes.txt").write_text("not an image")
    (tmp_path / "secret.md").write_text("outside docs")
    (d / "img" / "link.png").symlink_to(tmp_path / "secret.md")
    monkeypatch.setattr(ui_server, "DOCS", d)
    return d


def test_guides_and_images_served(docs):
    assert ui_server.doc_file(["USER_GUIDE.md"]) == (docs / "USER_GUIDE.md").resolve()
    assert ui_server.doc_file(["img", "home.png"]) == (docs / "img" / "home.png").resolve()
    assert ui_server.doc_file(["images", "ui", "a.svg"]) == (docs / "images" / "ui" / "a.svg").resolve()


@pytest.mark.parametrize("parts", [
    [], ["..", "secret.md"], ["img", "..", "..", "secret.md"], ["%2e%2e", "secret.md"], ["img", "%2e%2e", "USER_GUIDE.md"],
    [".hidden.md"], ["adr", "0001.md"],          # only top-level guides, not the rest of docs/
    ["img", "notes.txt"], ["img"], ["MISSING.md"], ["USER_GUIDE.md", "x.png"],
    ["img", "link.png"],                         # a symlink out of the folder
    ["img", "home.png\\..\\..\\secret.md"], ["USER_GUIDE.md\x00.png"],
])
def test_everything_else_refused(docs, parts):
    assert ui_server.doc_file(parts) is None


def _get(monkeypatch, path):
    h = ui_server.Handler.__new__(ui_server.Handler)
    h.path, h.headers, h.wfile = path, {"Host": "localhost:8080"}, io.BytesIO()
    sent = {"headers": {}}
    h.send_response = lambda code: sent.__setitem__("status", code)
    h.send_header = lambda k, v: sent["headers"].setdefault(k, []).append(v)
    monkeypatch.setattr(ui_server.BaseHTTPRequestHandler, "end_headers", lambda self: None)
    h._route("GET")
    return sent, h.wfile.getvalue()


def test_route(docs, monkeypatch):
    sent, body = _get(monkeypatch, "/docs/USER_GUIDE.md")
    assert sent["status"] == 200 and body == b"# Guide\n"
    assert sent["headers"]["Content-Type"][0].startswith("text/markdown")
    assert any("sandbox" in v for v in sent["headers"]["Content-Security-Policy"])
    sent, _ = _get(monkeypatch, "/docs/img/home.png")
    assert sent["status"] == 200 and sent["headers"]["Content-Type"] == ["image/png"]
    for bad in ("/docs/../labctl/labctl", "/docs/%2e%2e/secret.md", "/docs/adr/0001.md", "/docs/"):
        sent, _ = _get(monkeypatch, bad)
        assert sent["status"] == 404, bad


def test_guide_list(docs, monkeypatch):
    sent, body = _get(monkeypatch, "/api/docs")
    assert sent["status"] == 200 and json.loads(body) == ["USER_GUIDE.md"]   # top-level guides only
