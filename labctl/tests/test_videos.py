"""Lesson videos (videos.yaml, pyite/videos.py): the list, downloads checked by sha256, the local file route
with Range requests, and that every listed lesson and Part exists."""
import hashlib
import json
import re
import threading
import urllib.error
import urllib.request
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from functools import partial

import pytest

from pyite import core, videos


def _manifest(tmp_path, files: dict[str, bytes], base: str, sha_override: dict | None = None):
    parts = []
    for n, (key, data) in enumerate(files.items(), 1):
        sha = (sha_override or {}).get(key) or hashlib.sha256(data).hexdigest()
        parts.append(f"    - part: {n}\n      seconds: {60 * n}\n      video: {{key: {key}, bytes: {len(data)}, sha256: \"{sha}\"}}\n")
    f = tmp_path / "videos.yaml"
    f.write_text(f"base: {base}\nlessons:\n  demo-reading:\n" + "".join(parts))
    return videos.load(f)


@pytest.fixture
def origin(tmp_path):
    """A local web server standing in for the video site."""
    root = tmp_path / "site"
    root.mkdir()
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory=str(root)))
    httpd.daemon_threads = True
    threading.Thread(target=httpd.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True).start()
    yield root, f"http://127.0.0.1:{httpd.server_address[1]}"
    httpd.shutdown()


@pytest.fixture(autouse=True)
def _no_job():
    videos.JOB.clear()
    yield
    videos.JOB.clear()


def test_download_checks_size_and_sha256_then_status_and_remove(tmp_path, origin):
    root, base = origin
    data = {"demo/a.part-1.0123456789ab.mp4": b"x" * 3000, "demo/a.part-2.0123456789ab.mp4": b"y" * 1234}
    for k, v in data.items():
        (root / k).parent.mkdir(parents=True, exist_ok=True)
        (root / k).write_bytes(v)
    m = _manifest(tmp_path, data, base)
    store = tmp_path / "store"
    job = videos.download(["demo-reading"], store=store, m=m, wait=True)
    assert videos.JOB["state"] == "done" and videos.JOB["done"] == 4234 and job["total"] == 4234
    st = videos.status(store=store, m=m)["lessons"]["demo-reading"]
    assert st["downloaded"] and st["bytes"] == 4234 and all(p["local"] for p in st["parts"])
    assert not list(store.rglob("*.part"))
    assert videos.remove(["demo-reading"], store=store, m=m) == 4234
    assert not videos.status(store=store, m=m)["lessons"]["demo-reading"]["downloaded"]


def test_a_wrong_file_is_never_kept(tmp_path, origin):
    root, base = origin
    key = "demo/a.part-1.0123456789ab.mp4"
    (root / "demo").mkdir()
    (root / key).write_bytes(b"tampered")
    m = _manifest(tmp_path, {key: b"tampered"}, base, sha_override={key: "0" * 64})
    store = tmp_path / "store"
    videos.download(["demo-reading"], store=store, m=m, wait=True)
    assert videos.JOB["state"] == "failed" and "sha256" in videos.JOB["error"]
    assert not list(store.rglob("*.mp4")) and not list(store.rglob("*.part"))


def test_no_internet_fails_cleanly(tmp_path):
    key = "demo/a.part-1.0123456789ab.mp4"
    m = _manifest(tmp_path, {key: b"z"}, "http://127.0.0.1:9")   # port 9 (discard): nothing listens
    videos.download(["demo-reading"], store=tmp_path / "store", m=m, wait=True)
    assert videos.JOB["state"] == "failed" and videos.JOB["error"]


def test_unknown_lessons_and_a_second_job_are_refused(tmp_path):
    m = _manifest(tmp_path, {"demo/a.part-1.0123456789ab.mp4": b"z"}, "http://127.0.0.1:9")
    with pytest.raises(ValueError, match="no videos"):
        videos.download(["nope"], store=tmp_path, m=m)
    videos.JOB.update(state="running")
    with pytest.raises(ValueError, match="already running"):
        videos.download(["demo-reading"], store=tmp_path, m=m)
    with pytest.raises(ValueError, match="wait"):
        videos.remove(["demo-reading"], store=tmp_path, m=m)


@pytest.mark.parametrize("key", ["../etc/passwd.mp4", "a/../../b.mp4", "/abs.mp4", "a.exe", "A.mp4"])
def test_bad_keys_are_refused(tmp_path, key):
    f = tmp_path / "videos.yaml"
    f.write_text(f"base: x\nlessons:\n  l:\n    - part: 1\n      video: {{key: '{key}', bytes: 1, sha256: '0'}}\n")
    with pytest.raises(ValueError, match="bad key"):
        videos.load(f)


def test_an_unquoted_all_digit_sha256_is_refused(tmp_path):
    """YAML reads 64 decimal digits as a number and loses leading zeros: the list must quote it."""
    f = tmp_path / "videos.yaml"
    f.write_text("base: x\nlessons:\n  l:\n    - part: 1\n      video: {key: a.mp4, bytes: 1, sha256: " + "0" * 64 + "}\n")
    with pytest.raises(ValueError, match="sha256"):
        videos.load(f)


@pytest.mark.parametrize("header,want", [
    (None, None), ("bytes=0-99", (0, 99)), ("bytes=100-", (100, 999)), ("bytes=-10", (990, 999)),
    ("bytes=900-5000", (900, 999)), ("bytes=0-1,5-6", None), ("items=0-1", None)])
def test_byte_range(header, want):
    assert videos.byte_range(header, 1000) == want


@pytest.mark.parametrize("header", ["bytes=1000-", "bytes=5-2", "bytes=-0"])
def test_byte_range_unsatisfiable(header):
    with pytest.raises(ValueError):
        videos.byte_range(header, 1000)


def test_local_files_are_served_with_ranges_and_only_listed_keys(tmp_path, monkeypatch):
    from pyite import ui_server
    key = "demo/a.part-1.0123456789ab.mp4"
    m = _manifest(tmp_path, {key: bytes(range(256)) * 4}, "http://127.0.0.1:9")
    store = tmp_path / "store"
    (store / "demo").mkdir(parents=True)
    (store / key).write_bytes(bytes(range(256)) * 4)
    (store / "demo" / "unlisted.mp4").write_bytes(b"secret")
    monkeypatch.setattr(videos, "load", lambda path=None: m)
    monkeypatch.setattr(videos, "STORE", store)
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), ui_server.Handler)
    httpd.daemon_threads = True
    threading.Thread(target=httpd.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True).start()
    base = f"http://127.0.0.1:{httpd.server_address[1]}"
    try:
        r = urllib.request.urlopen(urllib.request.Request(f"{base}/videos/{key}", headers={"Range": "bytes=10-19"}), timeout=5)
        assert r.status == 206 and r.read() == bytes(range(10, 20))
        assert r.headers["Content-Range"] == "bytes 10-19/1024" and r.headers["Content-Type"] == "video/mp4"
        assert urllib.request.urlopen(f"{base}/videos/{key}", timeout=5).read() == bytes(range(256)) * 4
        for bad in ("demo/unlisted.mp4", "demo/../demo/unlisted.mp4"):
            with pytest.raises(urllib.error.HTTPError) as e:
                urllib.request.urlopen(f"{base}/videos/{bad}", timeout=5)
            assert e.value.code == 404
        with pytest.raises(urllib.error.HTTPError) as e:
            urllib.request.urlopen(urllib.request.Request(f"{base}/videos/{key}", headers={"Range": "bytes=5000-"}), timeout=5)
        assert e.value.code == 416
        st = json.load(urllib.request.urlopen(f"{base}/api/videos", timeout=5))
        assert st["lessons"]["demo-reading"]["downloaded"] is True
    finally:
        httpd.shutdown()


PART_SKIP = re.compile(r"^(Reference|Before you start|Check your understanding|Where you'll see this|Introduction)\b", re.I)


def test_the_real_list_names_real_readings_and_parts():
    """Every lesson in videos.yaml is a reading, and each Part number is one of its teaching ## sections
    (counted as play.js and videos.js count them)."""
    m = videos.load()
    play = (core.REPO / "labctl" / "ui" / "play.js").read_text()
    assert "Reference|Before you start|Check your understanding|Where you'll see this|Introduction" in play   # same rule as here
    labs = {lab.id: lab for lab in core.all_labs()}
    for lab_id, parts in m["lessons"].items():
        assert lab_id in labs, lab_id
        readme = (labs[lab_id].path / "README.md").read_text()
        heads = [h for h in re.findall(r"^## (.+)$", re.sub(r"```.*?```", "", readme, flags=re.S), re.M)
                 if not PART_SKIP.match(h.strip())]
        for p in parts:
            assert 1 <= p["part"] <= len(heads), (lab_id, p["part"], len(heads))
            for f in ("video", "subtitles"):
                if f in p:
                    assert re.search(rf"\.{p[f]['sha256'][:12]}\.(mp4|vtt)$", p[f]["key"]), p[f]["key"]


def test_an_introduction_is_never_a_part():
    """The ## Introduction every lab and reading now opens with (user, 2027-01-01) isn't counted, so adding one shifts
    no Part number in videos.yaml; the teaching sections after it keep their numbers."""
    readme = "## Introduction\n\nwhy\n\n## Before you start\n\n## How OSPF finds neighbors\n\n## Reference\n"
    heads = [h for h in re.findall(r"^## (.+)$", readme, re.M) if not PART_SKIP.match(h.strip())]
    assert heads == ["How OSPF finds neighbors"]
