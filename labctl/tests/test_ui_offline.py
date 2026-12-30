"""PYITE runs with no internet connection after it is built (Gitea #955).

The UI's pages may not load anything from an outside host: its libraries are vendored under labctl/ui/vendor/,
pinned by MANIFEST.sha256, and served by the UI server. labctl never lets containerlab pull an image or ask
GitHub for a newer release. The browser half of this guard is scripts/ui-tests/tests/offline.spec.js."""
from __future__ import annotations

import hashlib
import re
import threading
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path
from types import SimpleNamespace

import pytest

from pyite import core, ui_server

REPO = Path(__file__).resolve().parents[2]
UI = REPO / "labctl" / "ui"
VENDOR = UI / "vendor"
URL = re.compile(r"(?:https?:)?//([A-Za-z0-9.-]+\.[A-Za-z]{2,}|localhost|\d+\.\d+\.\d+\.\d+)(?::\d+)?[^\s\"'`<>()]*")

# Outside addresses the UI may name, per file. None of them is loaded by the page: they are links the learner
# clicks (opened in their own browser), sources in comments, example text, or XML namespace names.
ALLOWED = {
    "*": {"www.w3.org"},                                        # xmlns="http://www.w3.org/2000/svg": a name, not a fetch
    "app.js": {"www.wireshark.org", "edgeshark.siemens.io"},    # "Needs Wireshark ...": links in the capture menu
    "protocols.yaml": {"www.iana.org"},                         # where the numbers come from (comments)
    "report.js": {"github.com"},                                # Report a problem: a link the learner's click opens (#2845)
}
LOCAL = {"localhost", "127.0.0.1"}
# names that never reach the internet: RFC 2606/6761 (example text) and the labs' own .lab names
RESERVED = re.compile(r"(^|\.)(example(\.com|\.net|\.org)?|test|invalid|localhost|lab)$")


def ui_files():
    return sorted(p for p in UI.rglob("*") if p.is_file() and VENDOR not in p.parents)


def test_ui_files_name_no_outside_host():
    bad = []
    for f in ui_files():
        text = f.read_text(errors="replace")
        for i, line in enumerate(text.splitlines(), 1):
            for m in URL.finditer(line):
                host = m.group(1).lower()
                if host in LOCAL or RESERVED.search(host) or re.fullmatch(r"\d+\.\d+\.\d+\.\d+", host):
                    continue   # local, example text, or a lab address
                if host in ALLOWED["*"] | ALLOWED.get(f.name, set()):
                    continue
                bad.append(f"{f.relative_to(REPO)}:{i}: {m.group(0)}")
    assert not bad, "the UI may not load from outside hosts (Gitea #955); vendor it under labctl/ui/vendor/:\n" + "\n".join(bad)


def test_pages_load_only_their_own_files():
    """Every <script src> and <link href> of a page is a file of labctl/ui."""
    for page in UI.glob("*.html"):
        html = page.read_text()
        for ref in re.findall(r'<(?:script|link)\b[^>]*\b(?:src|href)="([^"]+)"', html):
            path = ref.split("?")[0].split("#")[0]
            assert not re.match(r"^[a-z]+:|^//", path, re.I), f"{page.name}: {ref} is not a local file"
            assert (UI / path).is_file(), f"{page.name}: {ref} does not exist"


def manifest() -> dict[str, str]:
    out = {}
    for line in (VENDOR / "MANIFEST.sha256").read_text().splitlines():
        digest, name = line.split(None, 1)
        out[name.strip()] = digest
    return out


def test_vendor_files_match_the_manifest():
    want = manifest()
    have = {p.relative_to(VENDOR).as_posix(): p for p in VENDOR.rglob("*") if p.is_file()}
    have.pop("MANIFEST.sha256"), have.pop("README.md")
    assert set(have) == set(want), f"not in MANIFEST.sha256: {sorted(set(have) - set(want))}; " \
                                   f"missing: {sorted(set(want) - set(have))}"
    for name, digest in want.items():
        assert hashlib.sha256(have[name].read_bytes()).hexdigest() == digest, f"vendor/{name} changed"


def test_every_vendored_library_is_listed_in_third_party():
    third = (REPO / "docs" / "THIRD_PARTY.md").read_text()
    for d in VENDOR.iterdir():
        if d.is_dir():
            name, version = d.name.rsplit("-", 1)
            assert f"labctl/ui/vendor/{d.name}" in third, f"docs/THIRD_PARTY.md has no row for {name} {version}"
            assert any(p.name.upper().startswith(("LICENSE", "LICENCE")) for p in d.iterdir()), f"{d.name}: no license"


def test_vscode_webview_allows_no_outside_host():
    pages = (REPO / "vscode" / "src" / "pages.ts").read_text()
    csp = pages[pages.index("const csp = ["):pages.index('].join("; ")')]
    assert "https:" not in csp and "cdn" not in csp.lower()


# ---- the UI server serves the vendored files, fonts included

@pytest.fixture
def server():
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), ui_server.Handler)
    httpd.daemon_threads = True
    t = threading.Thread(target=httpd.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True)
    t.start()
    try:
        yield httpd.server_address[1]
    finally:
        httpd.shutdown()
        httpd.server_close()
        t.join(5)


@pytest.mark.parametrize("path, ctype", [
    ("vendor/marked-12.0.2/marked.min.js", "text/javascript; charset=utf-8"),
    ("vendor/katex-0.19.1/katex.min.css", "text/css; charset=utf-8"),
    ("vendor/katex-0.19.1/fonts/KaTeX_Main-Regular.woff2", "font/woff2"),
])
def test_vendor_files_are_served(server, path, ctype):
    with urllib.request.urlopen(f"http://localhost:{server}/{path}", timeout=5) as r:
        assert r.status == 200 and r.headers["Content-Type"] == ctype
        assert hashlib.sha256(r.read()).hexdigest() == manifest()[path.removeprefix("vendor/")]


def test_katex_fonts_are_all_there():
    css = (VENDOR / "katex-0.19.1" / "katex.min.css").read_text()
    for ref in set(re.findall(r"url\(([^)]+)\)", css)):
        assert (VENDOR / "katex-0.19.1" / ref.strip("'\"")).is_file(), ref


# ---- containerlab: no image pulls, no version check

def test_containerlab_version_check_is_off():
    import os
    assert os.environ.get("CLAB_VERSION_CHECK") == "disable"


def test_topo_images_follow_group_kind_and_defaults():
    topo = {"topology": {"defaults": {"image": "d:1"}, "kinds": {"nokia_srlinux": {"image": "srl:1"}},
                         "groups": {"host": {"kind": "linux", "image": "pyite/host:latest"}, "spare": {"image": "unused:1"}},
                         "nodes": {"a": {"group": "host"}, "b": {"kind": "nokia_srlinux"}, "c": {"image": "own:1"}, "d": None}}}
    assert core.topo_images(topo) == {"pyite/host:latest", "srl:1", "own:1", "d:1"}


def test_deploy_refuses_a_missing_image(tmp_path, monkeypatch):
    topo = tmp_path / "t.clab.yml"
    topo.write_text("name: t\ntopology:\n  nodes:\n    r1: {kind: linux, image: pyite/frr:latest}\n"
                    "    h1: {kind: linux, image: pyite/host:latest}\n")
    calls = []

    def sh(cmd, **kw):
        calls.append(cmd)
        missing = cmd[:3] == ["docker", "image", "inspect"] and cmd[-1] == "pyite/frr:latest"
        return SimpleNamespace(returncode=1 if missing else 0, stdout="", stderr="")

    monkeypatch.setattr(core, "sh", sh)
    with pytest.raises(core.LabError, match=r"pyite/frr:latest.*never downloads"):
        core._clab_deploy(SimpleNamespace(topo_file=topo))
    assert not any(c[:2] == ["containerlab", "deploy"] for c in calls)
