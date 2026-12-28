"""Lesson videos: one per Part of a reading lesson, streamed from the internet or kept for offline use.

The list is `videos.yaml` at the repository root: a base URL and, per lesson, its Parts with each file's
key, size and sha256. A browser streams a Part straight from `base/key` (the one place PYITE uses the
internet at run time; user decision Dec 21). A learner can also download a lesson's files into
`.run/videos/<key>`; the UI then plays them from here, at /videos/<key>, with no internet needed.

A download goes to `<file>.part` and is renamed into place only when its size and sha256 match the list,
so a half-done or wrong file is never served. Keys come only from the list, never from a request.
"""
from __future__ import annotations

import hashlib
import re
import threading
import time
import urllib.request
from pathlib import Path

import yaml

from . import core

MANIFEST = core.REPO / "videos.yaml"
STORE = core.RUN_DIR / "videos"
KEY = re.compile(r"[a-z0-9][a-z0-9._/-]*\.(mp4|vtt)")
TYPES = {"mp4": "video/mp4", "vtt": "text/vtt; charset=utf-8"}
CHUNK = 1 << 20

_LOCK = threading.Lock()
JOB: dict = {}   # the one download running or last run: lessons, done/total bytes, state, error


def load(path: Path | None = None) -> dict:
    """The video list: {"base": url, "lessons": {lab id: [part, ...]}}, each part {part, seconds,
    video: {key, bytes, sha256}, subtitles: {...} (optional)}. A missing file means no videos."""
    f = path or MANIFEST
    if not f.is_file():
        return {"base": "", "lessons": {}}
    raw = yaml.safe_load(f.read_text()) or {}
    lessons = {}
    for lab, parts in (raw.get("lessons") or {}).items():
        out = []
        for p in parts or []:
            files = {k: p[k] for k in ("video", "subtitles") if p.get(k)}
            for v in files.values():
                if not KEY.fullmatch(str(v["key"])) or ".." in str(v["key"]).split("/"):
                    raise ValueError(f"videos.yaml: bad key {v['key']!r}")
                if not re.fullmatch(r"[0-9a-f]{64}", str(v.get("sha256"))) or not isinstance(v["sha256"], str):
                    raise ValueError(f"videos.yaml: {v['key']}: sha256 must be 64 hex digits, quoted")
            out.append({"part": int(p["part"]), "seconds": int(p.get("seconds") or 0), **files})
        lessons[str(lab)] = sorted(out, key=lambda x: x["part"])
    return {"base": str(raw.get("base") or "").rstrip("/"), "lessons": lessons}


def files_of(m: dict, lab: str) -> list[dict]:
    """Every file a lesson's videos need (video and subtitles), in Part order."""
    return [p[k] for p in m["lessons"].get(lab, []) for k in ("video", "subtitles") if k in p]


def local(key: str, store: Path | None = None) -> Path | None:
    """The downloaded copy of a listed file, or None."""
    f = (store or STORE) / key
    return f if f.is_file() else None


def status(store: Path | None = None, m: dict | None = None) -> dict:
    """What the UI needs: the list, which files are here, and the download job."""
    m = m or load()
    lessons = {}
    for lab, parts in m["lessons"].items():
        fs = files_of(m, lab)
        here = [f for f in fs if local(f["key"], store)]
        lessons[lab] = {"parts": [{**p, "local": all(local(p[k]["key"], store) for k in ("video", "subtitles") if k in p)}
                                  for p in parts],
                        "bytes": sum(f["bytes"] for f in fs), "downloaded": len(here) == len(fs) and bool(fs),
                        "bytes_here": sum(f["bytes"] for f in here)}
    with _LOCK:
        job = dict(JOB)
    return {"base": m["base"], "lessons": lessons, "job": job}


def _fetch(url: str, f: dict, dest: Path, progress) -> None:
    """Download one file to dest, checking its size and sha256; raise on any mismatch."""
    tmp = dest.with_name(dest.name + ".part")
    dest.parent.mkdir(parents=True, exist_ok=True)
    h = hashlib.sha256()
    n = 0
    req = urllib.request.Request(url, headers={"User-Agent": "pyite-videos"})
    with urllib.request.urlopen(req, timeout=30) as r, open(tmp, "wb") as out:
        while chunk := r.read(CHUNK):
            out.write(chunk)
            h.update(chunk)
            n += len(chunk)
            progress(len(chunk))
    if n != f["bytes"] or h.hexdigest() != f["sha256"]:
        tmp.unlink(missing_ok=True)
        raise ValueError(f"{f['key']}: got {n} bytes, sha256 {h.hexdigest()[:12]}; expected {f['bytes']}, {f['sha256'][:12]}")
    tmp.replace(dest)


def download(labs: list[str], store: Path | None = None, m: dict | None = None, wait: bool = False) -> dict:
    """Start downloading these lessons' files (those not here yet) in the background. One job at a time."""
    m = m or load()
    store = store or STORE
    unknown = [lab for lab in labs if lab not in m["lessons"]]
    if unknown:
        raise ValueError(f"no videos for {', '.join(unknown)}")
    todo = [f for lab in labs for f in files_of(m, lab) if not local(f["key"], store)]
    with _LOCK:
        if JOB.get("state") == "running":
            raise ValueError("a download is already running")
        JOB.clear()
        JOB.update(lessons=labs, done=0, total=sum(f["bytes"] for f in todo), files=len(todo), state="running",
                   error="", started=time.time())

    def tick(n):
        with _LOCK:
            JOB["done"] += n

    def work():
        err = ""
        for f in todo:
            try:
                _fetch(f"{m['base']}/{f['key']}", f, store / f["key"], tick)
            except Exception as e:   # no internet, a wrong file: stop, keep what finished
                err = f"{type(e).__name__}: {e}"
                break
        with _LOCK:
            JOB.update(state="failed" if err else "done", error=err, ended=time.time())

    t = threading.Thread(target=work, daemon=True)
    t.start()
    if wait:
        t.join()
    with _LOCK:
        return dict(JOB)


def remove(labs: list[str], store: Path | None = None, m: dict | None = None) -> int:
    """Delete these lessons' downloaded files; returns the bytes freed."""
    m = m or load()
    store = store or STORE
    with _LOCK:
        if JOB.get("state") == "running":
            raise ValueError("wait for the download to finish")
    freed = 0
    for lab in labs:
        for f in files_of(m, lab):
            p = local(f["key"], store)
            if p:
                freed += p.stat().st_size
                p.unlink()
    return freed


def byte_range(header: str | None, size: int) -> tuple[int, int] | None:
    """The (start, end) inclusive a Range header asks for, None for the whole file; ValueError if it can't be met."""
    if not header:
        return None
    m = re.fullmatch(r"\s*bytes=(\d*)-(\d*)\s*", header)
    if not m or (m[1] == "" and m[2] == ""):
        return None   # several ranges or an odd unit: send the whole file (RFC 9110 §14.2 lets a server ignore Range)
    if m[1] == "":
        n = int(m[2])
        if n == 0:
            raise ValueError("empty suffix range")
        return max(0, size - n), size - 1
    start = int(m[1])
    end = min(int(m[2]), size - 1) if m[2] else size - 1
    if start >= size or start > end:
        raise ValueError("range not satisfiable")
    return start, end
