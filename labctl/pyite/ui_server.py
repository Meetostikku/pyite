"""PYITE web UI: topology graph, node views, live captures, pcap download, checks, workbook.

Stdlib only. Binds to 127.0.0.1 by default; Lima forwards that port to the Mac host.
It runs commands as root inside lab containers, so do not expose it on a shared network.
"""
from __future__ import annotations

import base64
import fcntl
import hashlib
import json
import os
import pty
import re
import struct
import subprocess
import sys
import termios
import threading
import time
import traceback
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from . import builder, checkins, conditions, conversations, core, exchanges, faults, flows, history, levers, measure, packs, peerlog, peers, plugins, priv, probes, progress, protocols, resources, routing, runs, search, streams, videos
from .vblocks import workbook_of
from .core import LabError
from . import webproxy   # lab web pages (own listener, own origin)
from . import pdu        # compact protocol fields of live packets (show cards)
from . import radios     # simulated Wi-Fi radios as capture points (ADR-0018)

WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
STATIC = Path(__file__).resolve().parent.parent / "ui"
# labctl/ui and its vendor/ libraries (KaTeX's fonts too): the UI loads nothing from outside hosts (Gitea #955)
STATIC_TYPES = {"html": "text/html", "js": "text/javascript", "css": "text/css", "svg": "image/svg+xml",
                "yaml": "text/yaml", "md": "text/markdown", "json": "application/json", "png": "image/png",
                "woff2": "font/woff2", "woff": "font/woff", "ttf": "font/ttf"}
# The in-app Help panel reads the guides in docs/: only docs/<name>.md and the images under docs/img and
# docs/images are served, nothing else from the repository (see Handler._doc).
DOCS = Path(__file__).resolve().parent.parent.parent / "docs"
DOC_SEG = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,127}")   # no "..", no hidden files, no encoded slashes
DOC_IMAGE_DIRS = ("img", "images")
DOC_TYPES = {"md": "text/markdown; charset=utf-8", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg",
             "gif": "image/gif", "webp": "image/webp", "svg": "image/svg+xml"}
JOBS: dict[str, dict] = {}   # lab id -> {"action", "state", "log", "started"}
LOCK = threading.Lock()
MAX_BODY = 2 * 1024 * 1024   # largest JSON body accepted (a builder save with configs is ~tens of KB)
# Extra host names the UI may be reached by (comma separated, e.g. "pyite.local:8080"). Requests naming
# any other Host are refused, which stops DNS rebinding; see Handler._guard.
EXTRA_HOSTS = {h.strip().lower() for h in os.environ.get("PYITE_UI_HOSTS", "").split(",") if h.strip()}
LOOPBACK_HOST = re.compile(r"(localhost|127\.0\.0\.1|\[::1\])(:\d{1,5})?")   # any port: tunnels and forwards (#40)


def doc_file(parts: list[str]) -> Path | None:
    """The file a /docs/... request may read, or None: docs/<name>.md, or an image under docs/img or
    docs/images (any depth). Every path segment is a plain name, and the resolved file (symlinks followed)
    must still sit in that folder, so nothing outside it can be reached."""
    if not parts or not all(DOC_SEG.fullmatch(p) for p in parts):
        return None
    ext = parts[-1].rsplit(".", 1)[-1].lower() if "." in parts[-1] else ""
    if len(parts) == 1 and ext == "md":
        base = DOCS.resolve()
    elif len(parts) >= 2 and parts[0] in DOC_IMAGE_DIRS and ext in DOC_TYPES and ext != "md":
        base = (DOCS / parts[0]).resolve()
    else:
        return None
    f = DOCS.joinpath(*parts).resolve()
    if base not in f.parents or not f.is_file():
        return None
    return f


def _code_stamp() -> float:
    """Newest change time of the server's own Python code (labctl/pyite)."""
    return max(f.stat().st_mtime for f in Path(core.__file__).parent.glob("*.py"))


_CODE_AT_START = _code_stamp()
STALE_MSG = ("PYITE was updated after this server started, so it is still running the old code. Restart the "
             "PYITE server before starting or resetting a lab (in the VM: sudo systemctl restart pyite-ui).")


def code_is_stale() -> bool:
    """True when labctl's code changed on disk since this server started (#831): an old server reading new lab
    files can build a wrong topology."""
    try:
        return _code_stamp() > _CODE_AT_START + 1
    except (OSError, ValueError):
        return False


def _job(lab: core.Lab, action: str, fn):
    # The steps of a series share one topology (lab.clab_name), so a job on any step makes them all
    # busy: otherwise a reset on step 1 and a stop on step 2 can run at once on the same containers.
    topo = lab.clab_name
    with LOCK:
        for lid, j in JOBS.items():
            if j.get("state") == "running" and (lid == lab.id or j.get("topo") == topo):
                raise LabError(f"{lid} is busy ({j['action']})")
        JOBS[lab.id] = {"action": action, "state": "running", "log": "", "started": time.time(), "topo": topo}

    def work():
        try:
            out = fn()
            JOBS[lab.id].update(state="done", log=str(out or ""))
        except LabError as e:  # an expected failure: its message is meant for the learner
            JOBS[lab.id].update(state="error", log=str(e))
        except Exception as e:  # a bug: full detail goes to the VM log, a short note to the browser
            JOBS[lab.id].update(state="error", log=_internal(e))
    threading.Thread(target=work, daemon=True).start()


def _host(ref: str | None = None) -> dict:
    """What a Start would affect: the labs running now and the VM's free memory, and with `ref`,
    roughly how much memory that lab's topology needs (0 when it's already up)."""
    mem = {}
    try:
        for line in Path("/proc/meminfo").read_text().splitlines():
            k, v = line.split(":", 1)
            mem[k] = int(v.split()[0]) // 1024
    except (OSError, ValueError):
        pass
    running = core.running_labs()
    out = {"running": sorted(core.unscoped(r) for r in running), "mem_free_mb": mem.get("MemAvailable"), "mem_total_mb": mem.get("MemTotal"),
           "size": resources.vm_size(mem.get("MemTotal"))}
    if ref:
        lab = core.find_lab(ref)
        out["need_mb"] = 0 if core.topo_up(lab, running) else resources.estimate_mb(lab)
    return out


def _internal(e: Exception) -> str:
    """Log an unexpected error with its traceback (VM: /tmp/ui.log) and return a short message for the
    browser: tracebacks show code paths and file names, which a page has no need to see."""
    eid = os.urandom(3).hex()
    print(f"[error {eid}] {time.strftime('%H:%M:%S')}\n{traceback.format_exc()}", file=sys.stderr, flush=True)
    return f"internal error {eid}: {type(e).__name__}. Details are in the PYITE server log (error {eid})."


def _start(lab: core.Lab, solved: bool, pid: str | None = None, keep_others: bool = True):
    for other in set() if keep_others else core.running_labs() - {lab.clab_name}:
        try:
            priv.lab_destroy(core.find_lab(core.unscoped(other)))
            progress.run_stopped(other)
        except LabError:
            pass
    out = priv.lab_start(lab)
    progress.run_started(pid, lab.id, lab.clab_name)   # lab time: running from now (progress.py)
    for lid in out:                       # a series moved past these labs by applying their solutions
        progress.passed(pid, lid)
    if solved:
        core.solve(lab)
    return out


def _lab_list() -> list[dict]:
    """Every lab's summary with its task count, in core.all_labs() order."""
    return [{**l.summary(), "tasks": len(progress.lab_tasks(l.data.get("checks") or []))} for l in core.all_labs()]


def _time_keeper():
    """Lab time (progress.py): every minute, match the open runs against the topologies really up, so a
    lab stopped outside the UI (labctl stop, a crash) stops counting. At start too: after a VM restart
    nothing is up and every open run ends."""
    while True:
        try:
            if progress.has_open():
                progress.reconcile(core.running_labs())
        except Exception as e:   # never let one bad pass stop the keeper
            _internal(e)
        time.sleep(60)


SNIPPETS_MAX = 40   # hits snippeted per request: the results list shows about this many at once


def search_index() -> Path:
    """The gzipped search index, rebuilt first if a workbook, lab.yaml or the glossary changed."""
    # .run/search/: never in git; read core.RUN_DIR each time, as the UI tests point it elsewhere
    return search.ensure(core.RUN_DIR / "search", core.all_labs(), core.GLOSSARY, core.load_glossary())


def search_snippets(query: str, ids: list[str]) -> dict:
    """{hit id: a line of its text around the query's first word} for the hits the results list shows:
    p:<lab>:<n> a workbook Part, l:<lab> a lab's summary, g:<term> a glossary entry."""
    labs, out, readmes = {l.id: l for l in core.all_labs()}, {}, {}
    gloss = core.load_glossary()
    for hid in ids:
        kind, _, ref = hid.partition(":")
        text = None
        if kind == "p":
            lid, _, n = ref.rpartition(":")
            lab = labs.get(lid)
            if lab and n.isdigit():
                if lid not in readmes:
                    readmes[lid] = workbook_of(lab) or ""
                part = search.part_text(readmes[lid], int(n))
                text = part and part[1]
        elif kind == "l" and ref in labs:
            d = labs[ref].data
            text = search.plain(" ".join([d.get("summary") or "", *map(str, d.get("objectives") or [])]))
        elif kind == "g" and ref in gloss:
            text = search.gloss_text(gloss[ref])[1]
        if text:
            out[hid] = search.snippet(text, query)
    return out


def _warm_search():
    """Build the search index in the background at start, so the first search doesn't wait for it."""
    try:
        search_index()
    except Exception as e:   # a broken workbook mustn't stop the UI; the search route reports it later
        _internal(e)


def lab_detail(lab: core.Lab) -> dict:
    from . import nodeviews, tabs
    track = (core.tree_context(lab.path) or {}).get("track")
    views = nodeviews.for_lab(lab, track)   # the node window's buttons in their order (#2783)
    return {
        **lab.summary(),
        # image sets this install leaves out (Gitea #1487): the command that adds them, for the workbook's note
        **({"install_cmd": core.sets_add_cmd(miss), "install_sets": [
            {"id": x, **{k: v for k, v in core.image_sets()["sets"].get(x, {}).items() if k in ("title", "size")}}
            for x in miss]} if (miss := core.sets_missing(lab)) else {}),
        "objectives": lab.data.get("objectives", []),
        "area": lab.data.get("area"),   # picks a glossary term's meaning for this subject (ICD §6.4)
        "readme": lab.readme(),
        "running": (running := core.is_running(lab)),
        "topo_up": core.topo_up(lab),
        # "BGP still converging" next to the running state, until its sessions are up (peers.bgp_wait)
        "bgp_wait": (w := peers.bgp_wait(lab) if running else None) and {**w, "text": peers.bgp_text(w)},
        # a node setup script that failed in this deploy: the lab is up but partly built (#1948)
        "setup_failed": core.setup_failed(lab) if core.topo_up(lab) else {},
        "container_prefix": f"{core.PREFIX}-{lab.clab_name}-",   # + node = its container (a series shares one, #255)
        "series_at": core.series_step(lab) if lab.series else None,
        "job": JOBS.get(lab.id),
        "nodes": [{"id": n, "kind": s["kind"], "family": core.family(s["kind"]), "label": s.get("label", ""), "level": s.get("level", 1),
                   "pos": s.get("pos"), "views": views[n]["views"], "views_focus": views[n]["focus"],
                   "views_main": views[n]["main"], "role": s.get("role"),
                   "radios": radios.radio_nodes({n: s}).get(n, [])}   # simulated Wi-Fi radios, capture points (ADR-0018)
                  for n, s in lab.nodes.items()],
        "links": [{"id": l.id, "a": l.a, "a_if": l.a_if, "b": l.b, "b_if": l.b_if} for l in lab.links],
        "checks": [{"name": c.get("name"), "node": c.get("node"), **({"defense_test": c["defense_test"]} if c.get("defense_test") else {}),
                    # the big-lab viewer's start-up checklist
                    **{k: c[k] for k in ("baseline", "stage", "box", "wait") if c.get(k) is not None}}
                   for c in lab.data.get("checks") or []],
        "tests": lab.data.get("tests") or [],
        "features": core.lab_features(lab),
        # the big-lab viewer: its track, the flows it plays and the boxes it draws
        "track": track,
        "flows": lab.data.get("flows") or [],
        "groups": lab.data.get("groups") or [],
        "video": lab.data.get("video"),   # the narrated video's chapters (viewer ?video=1, core.validate_video)
        "views": lab.data.get("views") or [],
        "layers": lab.data.get("layers"),   # the map's Layers the lab opens with (lab.yaml layers:)
        "tabs": [pid for pid, _ in tabs.declared(lab)],   # provider tabs (ADR-0020; a step inherits the series')
        # the lab's web pages (webproxy.py): each opens in its own tab on its own origin, never framed here
        "web": webproxy.pages(lab),
    }


def startup(lab: core.Lab) -> dict:
    """The big-lab viewer's start-up checklist: which nodes are up,
    each node's BGP sessions (established, total) and the baseline checks (`baseline: true`, with their
    `stage` and `box`), gathered in parallel. Nothing is recorded: progress counts a learner's own Checks."""
    from concurrent.futures import ThreadPoolExecutor
    checks = [c for c in lab.data.get("checks") or [] if c.get("baseline")]
    out = {"topo_up": core.topo_up(lab), "running": core.is_running(lab), "job": JOBS.get(lab.id),
           "nodes_up": [], "bgp": {}, "checks": []}
    def check(c):
        try:
            r = core.eval_check(lab, {**c, "timeout": min(int(c.get("timeout", 10)), 10)})
        except Exception as e:   # a node still starting: not passing yet
            r = {"ok": False, "detail": str(e)}
        return {"name": c.get("name"), "node": c.get("node"), "stage": c.get("stage"), "box": c.get("box"),
                "ok": bool(r["ok"]), "detail": r.get("detail", "")}
    if not out["topo_up"]:
        out["checks"] = [{"name": c.get("name"), "node": c.get("node"), "stage": c.get("stage"), "box": c.get("box"),
                          "ok": False, "detail": "the lab is not running"} for c in checks]
        return out
    names = {lab.container(n): n for n in lab.nodes}
    with ThreadPoolExecutor(max_workers=9) as ex:
        ps = ex.submit(core.sh, ["docker", "ps", "--format", "{{.Names}}"])
        pe = ex.submit(peers.snapshot, lab)
        res = list(ex.map(check, checks))
        up = [names[x] for x in ps.result().stdout.split() if x in names]
        try:
            ends = pe.result()["ends"]
        except Exception:
            ends = []
    bgp: dict = {}
    for e in ends:
        if e.get("proto") == "bgp":
            n = bgp.setdefault(e["node"], [0, 0])
            n[1] += 1
            n[0] += e.get("level") == "up"
    out.update(nodes_up=sorted(up), bgp=bgp, checks=res)
    return out


class Handler(BaseHTTPRequestHandler):
    server_version = "pyite"

    def log_message(self, fmt, *args):
        pass

    def end_headers(self):
        # no framing (clickjacking), no MIME sniffing, no referrer leaking lab URLs
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Content-Security-Policy", "frame-ancestors 'none'")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "same-origin")
        super().end_headers()

    def _host_ok(self, netloc: str) -> bool:
        """The UI's own names: localhost on any port (an SSH tunnel or port forward may use another local
        port, #40; DNS rebinding always arrives under the attacker's name, never localhost), or a name
        set in PYITE_UI_HOSTS."""
        return netloc in EXTRA_HOSTS or LOOPBACK_HOST.fullmatch(netloc) is not None

    def _guard(self, method: str) -> str | None:
        """Refuse requests a web page on another site could make: the UI runs root commands in labs.

        - Host must be the UI's own name, so a rebound DNS name (evil.example -> 127.0.0.1) is refused.
        - Origin, when a browser sends one, must be the UI's own origin: this covers cross-site fetch,
          form posts and WebSockets (which browsers let any page open).
        - Sec-Fetch-Site, when sent, must not be cross-site.
        - POSTs must be JSON, which a plain HTML form cannot send.
        Command-line clients (curl) send no Origin and pass, as long as they use the right Host.
        """
        if len(getattr(self.headers, "get_all", lambda _k: None)("Host") or []) > 1:   # RFC 9112 §3.2: more than one Host is a bad request
            return "more than one Host header"
        host = (self.headers.get("Host") or "").strip().lower()
        if not self._host_ok(host):
            return f"host {host or '(none)'} not allowed"
        origin = self.headers.get("Origin")
        if origin is not None:   # same origin only: a page from another local app (localhost:3000) is refused
            o = urlparse(origin.strip().lower())
            if o.scheme not in ("http", "https") or o.netloc != host:
                return f"origin {origin} not allowed"
        if (self.headers.get("Sec-Fetch-Site") or "").lower() == "cross-site":
            return "cross-site request refused"
        if method == "POST":
            ctype = (self.headers.get("Content-Type") or "").split(";")[0].strip().lower()
            if ctype != "application/json":
                return "POST bodies must be application/json"
        return None

    # ---- helpers
    def _json(self, obj, status=200):
        body = json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _static(self, name):
        f = (STATIC / name).resolve()
        if STATIC not in f.parents or not f.is_file():
            return self._json({"error": "not found"}, 404)
        return self._file(f)

    def _file(self, f: Path):
        """A static file with the UI's headers: ETag revalidation, no-cache."""
        ctype = STATIC_TYPES.get(f.suffix[1:], "application/octet-stream")
        # The browser keeps each file and asks again on every load (no-cache) with the ETag it has: an unchanged
        # file costs a 304 and no body, a changed one has a new ETag and comes whole. That is the cache-busting,
        # so the pages carry no hand-kept ?v=N any more (the workspace sent 5 MB on every load before).
        st = f.stat()
        etag = f'"{st.st_size:x}-{st.st_mtime_ns:x}"'
        if etag in [t.strip() for t in (self.headers.get("If-None-Match") or "").split(",")]:
            self.send_response(304)
            self.send_header("ETag", etag)
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            return
        body = f.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", ctype + ("; charset=utf-8" if ctype.startswith("text/") or ctype.endswith("+xml") else ""))
        self.send_header("Content-Length", str(len(body)))
        self.send_header("ETag", etag)
        self.send_header("Cache-Control", "no-cache")   # revalidate, so UI updates show up without a hard reload
        self.end_headers()
        self.wfile.write(body)

    def _narration(self, lab, name: str):
        """A lab's narration clips under .run/narration/<lab>/: no name gives the manifest ({} when the lab
        has none, so the player shows captions only), else one .mp3 clip."""
        d = core.RUN_DIR / "narration" / lab.id
        if not name:
            f = d / "narration.json"
            return self._json(json.loads(f.read_text()) if f.is_file() else {})
        f = d / name
        if not re.fullmatch(r"[0-9a-f]{16}\.mp3", name) or not f.is_file():
            return self._json({"error": "not found"}, 404)
        body = f.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "audio/mpeg")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "max-age=86400")   # named by a hash of its text: never changes
        self.end_headers()
        self.wfile.write(body)

    def _video_file(self, key: str):
        """A downloaded lesson-video file (.run/videos/<key>), with Range requests so the player can seek.
        Only keys in videos.yaml are served."""
        known = {f["key"] for m in [videos.load()] for lab in m["lessons"] for f in videos.files_of(m, lab)}
        f = videos.local(key) if key in known else None
        if f is None:
            return self._json({"error": "not found"}, 404)
        size = f.stat().st_size
        try:
            rng = videos.byte_range(self.headers.get("Range"), size)
        except ValueError:
            self.send_response(HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE)
            self.send_header("Content-Range", f"bytes */{size}")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        start, end = rng or (0, size - 1)
        self.send_response(206 if rng else 200)
        self.send_header("Content-Type", videos.TYPES[f.suffix[1:]])
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if rng:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.send_header("Cache-Control", "max-age=31536000, immutable")   # a key's content never changes (videos.yaml)
        self.end_headers()
        with open(f, "rb") as fh:
            fh.seek(start)
            left = end - start + 1
            while left > 0:
                chunk = fh.read(min(videos.CHUNK, left))
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except (BrokenPipeError, ConnectionResetError):   # the player seeks by dropping a request
                    return
                left -= len(chunk)

    def _videos(self, method: str, action: str):
        """GET: the video list and what's downloaded; POST download/remove {"lessons": [ids] | "all"}."""
        if method == "GET" and action == "":
            return self._json(videos.status())
        if method == "POST" and action in ("download", "remove"):
            want = self._body().get("lessons")
            m = videos.load()
            labs = list(m["lessons"]) if want == "all" else [str(x) for x in (want or [])]
            try:
                if action == "download":
                    videos.download(labs, m=m)
                    return self._json(videos.status(m=m))
                return self._json({"freed": videos.remove(labs, m=m), **videos.status(m=m)})
            except ValueError as e:
                return self._json({"error": str(e)}, 400)
        return self._json({"error": "not found"}, 404)

    def _doc(self, parts: list[str]):
        f = doc_file(parts)
        if f is None:
            return self._json({"error": "not found"}, 404)
        body = f.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", DOC_TYPES[f.suffix[1:].lower()])
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-cache")
        # opened on their own (an SVG in a tab), these files may not run scripts or load anything
        self.send_header("Content-Security-Policy", "sandbox; default-src 'none'; img-src 'self'; style-src 'unsafe-inline'")
        self.end_headers()
        self.wfile.write(body)

    def _body(self, limit: int = MAX_BODY) -> dict:
        raw = (self.headers.get("Content-Length") or "0").strip()
        if not raw.isdigit():   # negative or garbage: rfile.read(-1) would read until the client closes (Gitea #81)
            raise LabError("bad Content-Length")
        n = int(raw)
        if n > limit:
            raise LabError(f"request body over {limit // 1024} KB")
        return json.loads(self.rfile.read(n) or b"{}") if n else {}

    def _stream(self, argv, ctype, filename=None, seconds=0, transform=None, capture: dict | None = None):
        """Pipe a subprocess's stdout to the client until it exits or the client goes away.
        With `transform`, line by line: each line becomes transform(line) (None drops it). With `capture`,
        the process is a live capture (priv.capture_open's arguments) and argv is unused."""
        err = subprocess.STDOUT if not filename else subprocess.DEVNULL
        if capture:   # a live capture in a node's namespace
            proc = priv.capture_open(**capture, stdout=subprocess.PIPE, stderr=err)
        else:                         # mergecap and cat of saved files: no root needed
            proc = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=err)
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-cache")
        self.send_header("X-Accel-Buffering", "no")
        if filename:
            self.send_header("Content-Disposition", f'attachment; filename="{filename}"')
        self.end_headers()
        if seconds:
            threading.Timer(seconds, proc.terminate).start()
        try:
            while True:
                chunk = proc.stdout.readline() if transform else proc.stdout.read1(65536)
                if not chunk:
                    break
                if transform:
                    out = transform(chunk)
                    if out is None:
                        continue
                    chunk = (out + "\n").encode()
                self.wfile.write(chunk)
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()

    def _ws_terminal(self, lab, node: str, shell: list[str], cols: int, rows: int):
        """Upgrade to a WebSocket and bridge it to a session in the node (its CLI or shell) running on a pty.

        Binary frames carry terminal bytes both ways; text frames from the browser carry
        JSON control messages ({"resize": [cols, rows]}).
        """
        key = self.headers.get("Sec-WebSocket-Key", "")
        accept = base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest()).decode()
        self.send_response(101, "Switching Protocols")
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        self.end_headers()
        self.close_connection = True
        master, slave = pty.openpty()
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        proc = priv.node_shell_popen(lab, node, shell, term="xterm-256color", stdin=slave, stdout=slave, stderr=slave,
                                     start_new_session=True, close_fds=True)
        os.close(slave)
        send_lock = threading.Lock()

        def send(opcode: int, data: bytes):
            n = len(data)
            head = bytes([0x80 | opcode]) + (bytes([n]) if n < 126 else
                                             b"\x7e" + struct.pack(">H", n) if n < 65536 else b"\x7f" + struct.pack(">Q", n))
            with send_lock:
                self.wfile.write(head + data)
                self.wfile.flush()

        def pump():
            try:
                while True:
                    data = os.read(master, 65536)
                    if not data:
                        break
                    send(2, data)
            except (OSError, ValueError):   # ValueError: the client closed the socket, wfile is closed (#1236)
                pass
            try:
                send(8, b"")
            except (OSError, ValueError):
                pass
        threading.Thread(target=pump, daemon=True).start()
        try:
            while proc.poll() is None:
                head = self.rfile.read(2)
                if len(head) < 2:
                    break
                opcode, n = head[0] & 0x0F, head[1] & 0x7F
                if n == 126:
                    n = struct.unpack(">H", self.rfile.read(2))[0]
                elif n == 127:
                    n = struct.unpack(">Q", self.rfile.read(8))[0]
                mask = self.rfile.read(4) if head[1] & 0x80 else b"\0\0\0\0"
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(n)))
                if opcode == 8:
                    break
                if opcode == 9:
                    send(10, payload)
                elif opcode == 1:
                    msg = json.loads(payload or b"{}")
                    if "resize" in msg:
                        c, r = msg["resize"]
                        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", int(r), int(c), 0, 0))
                elif opcode in (0, 2):
                    os.write(master, payload)
        except (OSError, ValueError, ConnectionError):
            pass
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
            os.close(master)

    # ---- routing
    def _profiles(self, method, rest):
        """/api/profiles (GET list, POST {name} creates), /api/profiles/<id> (GET progress, POST {name}
        renames, POST {lab_mode: mixed|frr} sets the lab versions shown), /api/profiles/<id>/delete, /api/profiles/<id>/dashboard (GET: the home page's numbers),
        /api/profiles/<id>/labs/<lab> (POST {action: open|done|undone}, or {action: beat, secs, tz}).
        One check of the lab files per request: a learner's records each look up their lab (#1349)."""
        with core.one_scan():
            return self._profiles_in_scan(method, rest)

    def _profiles_in_scan(self, method, rest):
        if not rest:
            if method == "GET":
                return self._json(progress.listing())
            return self._json(progress.create(self._body().get("name")))
        pid = rest[0]
        if len(rest) == 1:
            if method == "GET":
                return self._json(progress.get(pid))
            b = self._body()
            if "lab_mode" in b:
                return self._json(progress.set_mode(pid, b["lab_mode"]))
            return self._json(progress.rename(pid, b.get("name")))
        if method == "GET" and rest[1:] == ["dashboard"]:
            mode = "frr" if "srl" in core.kinds_off() else None
            try:
                return self._json(progress.dashboard(pid, _lab_list(), mode))
            except LabError:
                # the page asked just as this learner was deleted or renamed away: not an error, and a 4xx
                # would be logged in the browser's console (Gitea #1234)
                return self._json({"gone": True})
        if method == "POST" and rest[1:] == ["delete"]:
            return self._json(progress.delete(pid))
        if method == "POST" and len(rest) == 3 and rest[1] == "labs":
            progress.get(pid)                           # 400 for an unknown profile
            lab = core.find_lab(rest[2])
            b = self._body()
            act = b.get("action")
            if act == "open":
                return self._json(progress.opened(pid, lab.id) or {})
            if act in ("done", "undone"):
                return self._json(progress.mark(pid, lab.id, act == "done") or {})
            if act == "beat":   # the lab page's active-time heartbeat
                return self._json(progress.beat(pid, lab.id, b.get("secs"), b.get("tz")))
            raise LabError("action must be open, done, undone or beat")
        return self._json({"error": "not found"}, 404)

    def _checkins(self, method, rest):
        """/api/checkins (GET {module: {ask, pass}}), /api/checkins/<module>/start (POST),
        /api/checkins/answer (POST {token, n, choice}), /api/checkins/finish (POST {token, profile}),
        /api/checkins/<module>/unskip (POST {profile})."""
        if not rest and method == "GET":
            return self._json(checkins.listing())
        b = self._body() if method == "POST" else {}
        if rest == ["answer"]:
            c = b.get("choice")
            return self._json(checkins.answer(str(b.get("token")), int(b.get("n", 0)), None if c is None else int(c)))
        if rest == ["finish"]:
            res = checkins.finish(str(b.get("token")))
            return self._json({**res, "record": progress.checkin(b.get("profile"), res)})
        if len(rest) == 2 and rest[1] == "start":
            return self._json(checkins.start(rest[0]))
        if len(rest) == 2 and rest[1] == "unskip":
            return self._json(progress.clear_checkin(b.get("profile"), rest[0]))
        return self._json({"error": "not found"}, 404)

    def _download(self, data: bytes, name: str, ctype: str = "application/gzip"):
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Content-Disposition", f'attachment; filename="{name}"')
        self.end_headers()
        self.wfile.write(data)

    def _search(self, method, rest, q):
        """Full-text search (search.py, Gitea #1486): the MiniSearch index the browser's worker loads, and
        snippets of the hits it shows. The index is built at start and again after a workbook changes."""
        if method != "GET":
            return self._json({"error": "not found"}, 404)
        if rest == ["index"]:
            body = search_index().read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Encoding", "gzip")   # the file is kept gzipped; every browser inflates it
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            return self.wfile.write(body)
        if rest == ["snippets"]:
            return self._json(search_snippets(q.get("q", ""), q.get("ids", "").split(",")[:SNIPPETS_MAX]))
        return self._json({"error": "not found"}, 404)

    def _packs(self, method, rest):
        """Lab sharing (P06, packs.py): list, export, import (stage, then commit) and remove packs."""
        if method == "GET" and not rest:
            labs = core.all_labs(include_off=True)
            return self._json([{"id": d.name, "title": core._yaml(d / "pack.yaml").get("title") or d.name,
                                "labs": sum(1 for l in labs if l.path.is_relative_to(d)), "mine": d.name == core.MY_PACK}
                               for d in core.pack_dirs()])
        if method == "GET" and len(rest) == 2 and rest[1] == "export":
            return self._download(*packs.export(rest[0]))
        if method == "POST" and rest == ["import"]:
            b = self._body(limit=packs.MAX_FILE * 4 // 3 + 4096)   # the file comes base64 in JSON
            if b.get("url"):
                data = packs.fetch(str(b["url"]).strip())
            else:
                try:
                    data = base64.b64decode(b.get("data") or "", validate=True)
                except ValueError:
                    raise LabError("the upload is not a pack file") from None
            return self._json(packs.stage(data, b.get("as") or None))
        if method == "POST" and len(rest) == 2 and rest[0] == "import":
            b = self._body()
            return self._json(packs.commit(rest[1], replace=bool(b.get("replace")), allow=bool(b.get("allow")),
                                           as_id=b.get("as") or None))
        if method == "POST" and len(rest) == 3 and rest[0] == "import" and rest[2] == "discard":
            packs.discard(rest[1])
            return self._json({"ok": True})
        if method == "POST" and len(rest) == 2 and rest[1] == "delete":
            packs.remove(rest[0])
            return self._json({"ok": True})
        return self._json({"error": "not found"}, 404)

    def _plugins(self, method, rest):
        """Installed plugins (ADR-0021): the list, an importer run, a job's progress, settings."""
        if method == "GET" and not rest:
            return self._json(plugins.listing())
        if not rest or rest[0] not in plugins.discover()["plugins"]:
            return self._json({"error": "not found"}, 404)
        name = rest[0]
        if method == "POST" and rest[1:] == ["import"]:
            b = self._body()
            params = b.get("params") or {}
            if not isinstance(params, dict):
                raise LabError("params are a JSON object")
            jid = plugins.start_job("import", lambda log: plugins.import_from(
                name, params, replace=bool(b.get("replace")), allow=bool(b.get("allow")), log_lines=log), name)
            return self._json({"job": jid})
        if method == "GET" and len(rest) == 3 and rest[1] == "jobs":
            j = plugins.JOBS.get(rest[2])
            if not j or j["plugin"] != name:
                return self._json({"error": "not found"}, 404)
            return self._json({k: j[k] for k in ("kind", "state", "log", "result")})
        if rest[1:] == ["settings"]:
            if method == "GET":
                return self._json(plugins.settings_public(name))
            return self._json(plugins.save_settings(name, self._body()))
        return self._json({"error": "not found"}, 404)

    def _builder(self, method, action):
        if method == "GET" and action == "kinds":
            ks, off = core.kinds(), core.kinds_off()   # the builder offers only kinds this install runs
            return self._json({"kinds": {k: {"label": v.get("label", k), "image": v.get("image")} for k, v in ks.items() if k not in off},
                               "starters": builder.STARTERS})
        if method == "GET" and action == "source":
            q = {k: v[0] for k, v in parse_qs(urlparse(self.path).query).items()}
            return self._json(builder.source(core.find_lab(q["id"])))
        b = self._body()
        if method == "POST" and action == "preview":
            p = builder.Plan(b["data"])
            return self._json({"files": builder.generate(b["data"], b.get("starter", "addressed")),
                               "ipam": p.ipam if b.get("starter") != "blank" else [],
                               "checks": builder.checks_for(p, b.get("starter", "addressed"))})
        if method == "POST" and action == "save":
            return self._json(builder.save(b["data"], b.get("starter", "addressed"), bool(b.get("regenerate", True))))
        return self._json({"error": "not found"}, 404)

    def do_GET(self):
        self._route("GET")

    def do_POST(self):
        self._route("POST")

    def _route(self, method):
        refused = self._guard(method)
        if refused:
            return self._json({"error": refused}, HTTPStatus.FORBIDDEN)
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        parts = [p for p in u.path.split("/") if p]
        try:
            if method == "GET" and parts and parts[0] == "videos":
                return self._video_file("/".join(parts[1:]))
            if method == "GET" and parts and parts[0] == "docs":
                return self._doc(parts[1:])
            if method == "GET" and parts and parts[0] == "plugins":   # a plugin panel's own files (ADR-0021)
                f = plugins.static_file(parts[1], "/".join(parts[2:])) if len(parts) > 2 else None
                return self._file(f) if f else self._json({"error": "not found"}, 404)
            if method == "GET" and (not parts or parts[0] != "api"):
                return self._static("/".join(parts) or "index.html")
            if parts == ["api", "labs"]:
                running, fp = core.running_labs(), resources._footprint()
                return self._json([{**l, "running": core.is_running(lab, running), **resources.lab_size(lab, fp)}
                                   for lab, l in zip(core.all_labs(), _lab_list())])
            if parts == ["api", "install"] and method == "GET":   # what this install leaves out (--no-srlinux)
                off = sorted(core.kinds_off())
                spec = core.image_sets()["sets"]   # image sets (Gitea #1487): which are left out, how to add them
                sets_off = sorted(core.sets_off())
                sets = {"sets": [{"id": k, "title": v.get("title", k), "size": v.get("size"), "required": bool(v.get("required")),
                                  "off": k in sets_off} for k, v in spec.items()],
                        "sets_add": {k: core.sets_add_cmd([k]) for k in sets_off}}
                from .cli import version_line   # the release and commit (labctl --version), for Report a problem
                return self._json({"kinds_off": off, "version": version_line().removeprefix("PYITE "), **sets, **(dict(zip(("srl_back", "srl_cmd"), core.srl_back_parts())) if "srl" in off else {})})
            if parts == ["api", "docs"] and method == "GET":   # the guides the Help panel can show
                return self._json(sorted(f.name for f in DOCS.glob("*.md") if doc_file([f.name])))
            if parts == ["api", "areas"]:
                return self._json(core.areas())
            if parts[:2] == ["api", "profiles"]:
                return self._profiles(method, parts[2:])
            if parts == ["api", "host"] and method == "GET":
                return self._json(_host(q.get("lab")))
            if parts == ["api", "resources"] and method == "GET":
                return self._json(resources.snapshot())
            if parts[:2] == ["api", "checkins"]:
                return self._checkins(method, parts[2:])
            if parts[:2] == ["api", "videos"]:
                return self._videos(method, parts[2] if len(parts) > 2 else "")
            if parts[:2] == ["api", "packs"]:
                return self._packs(method, parts[2:])
            if parts[:2] == ["api", "search"]:
                return self._search(method, parts[2:], q)
            if parts[:2] == ["api", "plugins"]:
                return self._plugins(method, parts[2:])
            if parts[:2] == ["api", "builder"]:
                return self._builder(method, parts[2] if len(parts) > 2 else "")
            if len(parts) < 3 or parts[1] != "labs":
                return self._json({"error": "not found"}, 404)
            lab = core.find_lab(parts[2])
            action = parts[3] if len(parts) > 3 else ""

            if method == "GET" and action == "":
                return self._json(lab_detail(lab))
            if method == "POST" and action == "lessons":   # a plugin's lesson generator (ADR-0021)
                gen = str(self._body().get("generator") or "")
                if "generator" not in plugins.discover()["plugins"].get(gen, {}):
                    return self._json({"error": f"no lesson generator called '{gen}'"}, 404)
                return self._json({"job": plugins.start_job("lessons", lambda log: plugins.lessons(lab.id, gen, log), gen),
                                   "plugin": gen})
            if method == "GET" and action == "job":
                return self._json(JOBS.get(lab.id) or {})
            if method == "GET" and action == "links":
                return self._json(core.link_states(lab))
            if method == "GET" and action == "peers":   # + trans: the routers' own log of each state change (peerlog.py)
                return self._json({**peers.snapshot(lab), "trans": peerlog.recent(lab)})
            if method == "GET" and action == "ports":   # Layers ▸ IP addresses, OSPF areas / IS-IS levels
                return self._json(peers.ports(lab))
            if method == "GET" and action == "switches":
                return self._json(core.switch_states(lab) if core.topo_up(lab) else {})
            if method == "POST" and action == "link":
                b = self._body()
                return self._json(core.set_link(lab, b["link"], bool(b.get("up"))))
            if method == "POST" and action in ("start", "reset") and code_is_stale():
                return self._json({"error": STALE_MSG}, HTTPStatus.CONFLICT)
            if method == "POST" and action in ("start", "reset") and (miss := core.sets_missing(lab)):
                # its images are left out of this install (Gitea #1487): say so now, not in a failed job
                return self._json({"error": f"{lab.id} {core.sets_note(miss)}"}, HTTPStatus.CONFLICT)
            if method == "POST" and action == "start":
                b = self._body()
                solved = bool(b.get("solved"))
                progress.started(b.get("profile"), lab.id, solved)
                keep = b.get("others") != "stop"   # other labs stop only when the learner chose it (#501)
                _job(lab, "start", lambda: _start(lab, solved, b.get("profile"), keep))
                return self._json({"ok": True})
            if method == "POST" and action == "stop":
                faults.clear(lab)
                flows.stop(lab.id)
                runs.stop_lab(lab.id)
                progress.run_stopped(lab.clab_name)
                _job(lab, "stop", lambda: priv.lab_destroy(lab))
                return self._json({"ok": True})
            if method == "POST" and action == "reset":
                pid = self._body().get("profile")
                progress.started(pid, lab.id, False)   # a fresh, unsolved run: checks count again
                faults.clear(lab)
                flows.stop(lab.id)
                runs.stop_lab(lab.id)
                def work():
                    applied = priv.lab_reset(lab)
                    if pid:
                        progress.run_started(pid, lab.id, lab.clab_name)
                    for lid in applied:
                        progress.passed(pid, lid)
                    return "reapplied: " + ", ".join(applied) if applied else "redeployed"
                _job(lab, "reset", work)
                return self._json({"ok": True})
            if method == "POST" and action == "solve":
                b = self._body()
                task = b.get("task")
                res = core.solve(lab, int(task) if task is not None else None)
                progress.solved(b.get("profile"), lab.id)
                return self._json([{"node": n, "rc": r.returncode, "out": r.stdout + r.stderr} for n, r in res])
            if method == "POST" and action == "check":
                res = core.run_checks(lab)
                rec = progress.checks_ran(self._body().get("profile"), lab.id, lab.data.get("checks") or [], res)
                return self._json({"results": res, "progress": rec})
            if method == "GET" and action == "view":
                node, name = q["node"], q["name"]
                cmd = core.kinds()[lab.nodes[node]["kind"]]["views"][name]
                via = "sh" if cmd.startswith("sh:") or lab.nodes[node]["kind"] == "host" else None
                r = core.run(lab, node, cmd.removeprefix("sh:"), via=via)
                return self._json({"cmd": cmd, "rc": r.returncode, "out": r.stdout + r.stderr})
            if method == "POST" and action == "exec":
                b = self._body()
                r = core.run(lab, b["node"], b["cmd"], via="sh" if b.get("shell") else None)
                return self._json({"rc": r.returncode, "out": r.stdout + r.stderr})
            if method == "GET" and action == "term":
                node = q["node"]
                k = lab.kind(node)
                if q.get("mode") == "shell":
                    shell = ["sh"] if core.is_frr(lab.nodes[node]["kind"]) else ["bash"]
                else:
                    shell = k.get("shell", ["sh"])
                return self._ws_terminal(lab, node, shell, int(q.get("cols") or 120), int(q.get("rows") or 30))
            if method == "GET" and action == "floods":
                return self._json(flows.floods(lab, float(q.get("since") or 0)))
            if method == "GET" and action == "narration":   # pre-rendered Play narration (scripts/dev/narrate.py), if any
                return self._narration(lab, parts[4] if len(parts) > 4 else "")
            if method == "GET" and action == "startup":
                return self._json(startup(lab))
            if method == "GET" and action == "skeleton":   # a flow the capture sees, as a viewer flow (flowgen)
                from . import flowgen
                f = flowgen.skeleton(lab, q["flow"])
                f["id"] = "cap:" + q["flow"]
                lab_id = re.sub(r"[^a-z0-9]+", "-", f"{f['from']['node']}-to-{f['to']['node']}-{f['traffic'].get('port', '')}".lower()).strip("-")
                port = f" --port {f['traffic']['port']}" if f["traffic"].get("port") else ""
                return self._json({"flow": f, "yaml": flowgen.to_yaml({**f, "id": lab_id}),
                                   "cli": f"labctl flows capture {lab.id} --from {f['from']['node']} --to {f['to']['node']}{port} --id {lab_id}"})
            if method == "GET" and action == "packets":   # one flow's last real packet on each link (viewer)
                return self._json(flows.packets(lab, q["flow"]))
            if method == "GET" and action == "flows":
                num = lambda k: float(q[k]) if q.get(k) else None
                return self._json(flows.snapshot(lab, num("since"), num("until")))
            if method == "GET" and action == "faults":   # the viewer's faults: active ones and the last probe
                return self._json({"faults": faults.active(lab, scan=q.get("scan") == "1"),
                                   "probe": faults.probe_state(lab), "now": time.time()})
            if method == "POST" and action == "faults":
                b = self._body()
                kw = {k: b[k] for k in ("kind", "target", "mode", "id") if k in b}
                return self._json(faults.start(lab, b.get("op", "apply"), b.get("probe"), **kw))
            if method == "GET" and action == "history":
                if core.topo_up(lab):
                    priv.history_ensure(lab)   # labs started before flow history existed
                return self._json(history.events(lab, int(q.get("window") or history.WINDOW)))
            if action == "impair":   # Impair this link: netem on one link, any lab but troubleshooting (#810)
                if method == "GET":
                    return self._json(conditions.link_current(lab, q["link"]))
                if method == "POST":
                    b = self._body()
                    try:
                        return self._json(conditions.link_reset(lab, b["link"]) if b.get("op") == "reset"
                                          else conditions.link_apply(lab, b["link"], b, b.get("end", "both")))
                    except ValueError as e:
                        raise LabError(str(e))
            if action == "conditions":   # the viewer's network conditions panel (labs that declare it)
                if method == "GET":
                    return self._json(conditions.current(lab))
                if method == "POST":
                    b = self._body()
                    try:
                        return self._json(conditions.reset(lab) if b.get("op") == "reset" else conditions.apply(lab, b))
                    except ValueError as e:
                        raise LabError(str(e))
            if action == "levers":   # the Runs tab's lever strip (labs whose views: declare runs or conditions)
                if method == "GET":
                    return self._json(levers.current(lab))
                if method == "POST":
                    if measure.busy(lab):
                        raise LabError("a run is going on: wait for it to finish")
                    b = self._body()
                    try:
                        if b.get("op") == "reset":
                            return self._json(levers.apply(lab, {}, reset=True))
                        return self._json(levers.apply(lab, b.get("values") or {}))
                    except ValueError as e:
                        raise LabError(str(e))
            if action == "hoststate" and method == "GET":   # the Runs tab's Live panel: host state now (probes.py, #1477)
                return self._json(probes.live(lab))
            if action == "measure":   # the Runs tab's measured runs: GET the job and kept results, POST starts one
                if method == "GET":
                    return self._json(measure.status(lab))
                if method == "POST":
                    try:
                        return self._json(measure.start(lab, self._body().get("values") or {}))
                    except ValueError as e:
                        raise LabError(str(e))
            if method == "GET" and action in ("routing", "spf", "bgp"):   # the viewer's Routing tab (routing.py)
                try:
                    if action == "routing":
                        routing.guard(lab)
                        return self._json({"protocols": routing.protocols(lab)})
                    if action == "spf":
                        return self._json(routing.spf(lab, q.get("node") or "", q.get("proto") or "", q.get("sel") or None))
                    if q.get("all"):
                        return self._json(routing.everyone(lab, q.get("prefix") or ""))
                    return self._json(routing.bgp(lab, q.get("node") or "", q.get("prefix") or None))
                except routing.RoutingError as e:
                    raise LabError(str(e))
            if method == "POST" and action == "acl-probe":   # next layers: one probe, the nftables rule each node matched
                from . import acltrace
                b = self._body()
                try:
                    return self._json(acltrace.probe(lab, b.get("from") or "", b.get("to") or "", b.get("proto") or "icmp", str(b.get("port") or "")))
                except acltrace.AclError as e:
                    raise LabError(str(e))
            if method == "GET" and action == "route-maps":   # next layers: BGP route-map rule hits (rmap.py)
                from . import rmap
                try:
                    return self._json(rmap.layer(lab))
                except rmap.RmapError as e:
                    raise LabError(str(e))
            if method == "GET" and action == "vxlan":   # next layers: VTEPs, VNIs and the tunnels between them (vxlan.py)
                from . import vxlan
                try:
                    return self._json(vxlan.layer(lab))
                except vxlan.VxlanError as e:
                    raise LabError(str(e))
            if method == "GET" and action == "route-path":   # next layers: one packet's path and labels (fibpath.py)
                from . import fibpath
                try:
                    return self._json(fibpath.path(lab, q.get("from") or "", q.get("dst") or ""))
                except fibpath.PathError as e:
                    raise LabError(str(e))
            if method == "GET" and action in ("tabs", "tab"):   # provider tabs (labctl/pyite/tabs/, ADR-0020)
                from . import tabs
                try:
                    if action == "tabs":
                        return self._json({"tabs": tabs.listing(lab)})
                    return self._json(tabs.answer(lab, parts[4] if len(parts) > 4 else "", q))
                except tabs.TabError as e:
                    raise LabError(str(e))
            if method == "GET" and action == "exchanges":   # a protocol's exchanges as a ladder (views: timeline: arp, …)
                if core.topo_up(lab):
                    priv.history_ensure(lab)
                return self._json(exchanges.exchanges(lab, q.get("proto") or "", int(q.get("window") or exchanges.WINDOW)))
            if method == "GET" and action == "streams":   # syslog and IPFIX counters and charts (bulk rings, #1482)
                if core.topo_up(lab):
                    priv.history_ensure(lab)
                return self._json(streams.streams(lab, q.get("proto") or "", int(q.get("window") or streams.WINDOW)))
            if method == "GET" and action == "connections":
                if core.topo_up(lab):
                    priv.history_ensure(lab)
                return self._json(conversations.connections(lab, int(q.get("window") or conversations.WINDOW)))
            if method == "POST" and action == "record":
                return self._json({"until": history.record(lab, int(self._body().get("seconds") or 120))})
            if method == "GET" and action == "decode":
                return self._json({"text": history.decode(lab, q["pk"], float(q["t"]))})
            if method == "GET" and action == "export":
                return self._download(*packs.export(lab.id))
            if method == "GET" and action == "history.pcap":
                files = history.pcap_files(lab)
                if not files:
                    return self._json({"error": "no history recorded yet"}, 404)
                return self._stream(["mergecap", "-F", "pcap", "-w", "-", *files], "application/vnd.tcpdump.pcap",
                                    filename=f"{lab.id}-history.pcap")
            if method == "GET" and action == "ipam":
                return self._json(core.ipam(lab, live=core.topo_up(lab)))
            if method == "GET" and action == "addrs":
                return self._json(core.address_map(lab))
            if action == "runs":
                # /runs (list, POST starts one), /runs/<id>?since=N (status + new output), /runs/<id>/stop
                rid = parts[4] if len(parts) > 4 else ""
                if method == "GET" and not rid:
                    return self._json(runs.listing(lab.id))
                if method == "POST" and not rid:
                    if not core.topo_up(lab):
                        raise LabError("start the lab first")
                    b = self._body()
                    return self._json(runs.start(lab, b["node"], b["cmd"], b.get("name", ""), bool(b.get("trace"))))
                if method == "GET":
                    return self._json(runs.get(rid, int(q.get("since") or 0)))
                if method == "POST" and len(parts) > 5 and parts[5] == "stop":
                    return self._json(runs.stop(rid))
            if method == "GET" and action == "capture":
                # a preset's name (a Live card's `filter: VRRP`) stands for its BPF (protocols.yaml, ICD §6.2)
                node, iface, bpf = q["node"], q["iface"], protocols.resolve(q.get("filter", ""))
                if q.get("format") == "pcap":
                    cap = {"lab": lab, "node": node, "iface": iface, "tool": "tcpdump", "bpf": bpf, "pcap": True,
                           "count": int(q.get("count") or 0)}
                    fname = f"{lab.id}_{node}_{iface}_{time.strftime('%H%M%S')}.pcap"
                    return self._stream(None, "application/vnd.tcpdump.pcap", fname, seconds=int(q.get("seconds") or 30),
                                        capture=cap)
                if q.get("detail") == "pdu":   # one JSON line per packet with its key fields (pdu.py, ICD §6.1)
                    p = core.pid(lab, node)
                    mac = pdu.iface_mac(p, iface)
                    return self._stream(None, "application/x-ndjson; charset=utf-8", transform=lambda raw: pdu.line(raw, mac),
                                        capture={"lab": lab, "node": node, "iface": iface, "tool": "pdu", "bpf": bpf})
                # with save=<id> the packets are also written to a pcapng, for "Export these packets" (#817)
                if q.get("save"):
                    core.capture_file(lab, q["save"])   # a bad id fails here, before the capture starts
                return self._stream(None, "text/plain; charset=utf-8",
                                    capture={"lab": lab, "node": node, "iface": iface, "tool": "tshark", "bpf": bpf,
                                             "detail": q.get("detail", "auto"), "save": q.get("save") or None})
            if method == "GET" and action == "capture-file":   # the packets a capture showed, as a pcapng (#817)
                f = core.capture_file(lab, q.get("id", ""))
                if not f.exists():
                    return self._json({"error": "that capture has no packets saved (it may be older than the last 20)"}, 404)
                name = re.sub(r"[^A-Za-z0-9._-]", "_", q.get("name") or f"{lab.id}-{f.stem}") + ".pcapng"
                return self._stream(["cat", str(f)], "application/x-pcapng", name)
            if method == "GET" and action == "wireshark":   # how to watch a link live in Wireshark (#817)
                return self._json(core.wireshark_routes(lab, q["node"], q["iface"]))
            return self._json({"error": "not found"}, 404)
        except LabError as e:
            return self._json({"error": str(e)}, 400)
        except (KeyError, ValueError) as e:
            return self._json({"error": f"bad request: {e}"}, 400)
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as e:
            return self._json({"error": _internal(e)}, HTTPStatus.INTERNAL_SERVER_ERROR)


def serve(host: str, port: int):
    if priv.remote():   # root_helper on (ADR-0022): this server needs no root; say early when the helper is missing
        try:
            priv._rootd().call("helper.status", {})
        except LabError as e:
            print(f"labctl ui: {e}", file=sys.stderr, flush=True)
    else:
        core.require_root()
    priv.capture_reap()
    threading.Thread(target=_time_keeper, daemon=True).start()
    core.all_labs()   # load the course before the first page asks: a cold load takes seconds
    threading.Thread(target=_warm_search, daemon=True).start()   # full-text search index (search.py)
    httpd = ThreadingHTTPServer((host, port), Handler)
    httpd.daemon_threads = True
    print(f"PYITE UI on http://{host}:{port}  (from the Mac: http://localhost:{port})")
    webproxy.start(host)   # lab web pages on their own origin, :8081
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
