#!/usr/bin/env python3
"""Join a big lab's chapter videos into one video with chapters.

    scripts/dev/join-chapters.py <video dir> <lab-id> <out.mp4> [--titles "A|B|C"]

Reads <lab-id>.part-1.mp4, .part-2.mp4, … (record-lab.mjs --viewer --part N) and their .vtt and .events.json,
and writes <out.mp4> (the parts back to back, no re-encode, with one chapter per part: its title from --titles
or from the flows' "chapter" events), <out>.vtt (the captions, shifted) and <out>.chapters.vtt (a chapters track
for an HTML video element). Needs ffmpeg and ffprobe. Videos are not committed to git.
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import tempfile
from pathlib import Path


def dur(f: Path) -> float:
    return float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(f)],
                                capture_output=True, text=True, check=True).stdout.strip())


def ts(s: float) -> str:
    h, m = int(s // 3600), int(s // 60) % 60
    return f"{h:02d}:{m:02d}:{s % 60:06.3f}"


def secs(t: str) -> float:
    h, m, r = t.split(":")
    return int(h) * 3600 + int(m) * 60 + float(r)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dir"); ap.add_argument("lab"); ap.add_argument("out")
    ap.add_argument("--titles", help="chapter titles, separated by |")
    a = ap.parse_args()
    d, out = Path(a.dir).resolve(), Path(a.out)
    parts = []
    n = 1
    while (d / f"{a.lab}.part-{n}.mp4").is_file():
        parts.append(d / f"{a.lab}.part-{n}"); n += 1
    if not parts:
        raise SystemExit(f"no {a.lab}.part-N.mp4 in {d}")
    titles = a.titles.split("|") if a.titles else []
    meta, cues, chaps, t = [";FFMETADATA1"], [], [], 0.0
    for i, p in enumerate(parts):
        length = dur(Path(f"{p}.mp4"))
        title = titles[i] if i < len(titles) else None
        if not title:
            ev = json.loads(Path(f"{p}.events.json").read_text())["events"]
            title = " · ".join(e["title"] for e in ev if e.get("kind") == "chapter") or f"Chapter {i + 1}"
        meta += ["[CHAPTER]", "TIMEBASE=1/1000", f"START={round(t * 1000)}", f"END={round((t + length) * 1000)}",
                 "title=" + re.sub(r"([=;#\\\n])", r"\\\1", title)]
        chaps.append(f"{len(chaps) + 1}\n{ts(t)} --> {ts(t + length)}\n{title}\n")
        vtt = Path(f"{p}.vtt")
        for blk in (vtt.read_text().split("\n\n") if vtt.is_file() else []):
            m = re.search(r"([\d:.]+) --> ([\d:.]+)\n(.*)", blk, re.S)
            if m:
                cues.append(f"{len(cues) + 1}\n{ts(secs(m.group(1)) + t)} --> {ts(secs(m.group(2)) + t)}\n{m.group(3).strip()}\n")
        t += length
    with tempfile.TemporaryDirectory() as tmp:
        lst, mf = Path(tmp, "list.txt"), Path(tmp, "meta.txt")
        lst.write_text("".join(f"file '{p}.mp4'\n" for p in parts))
        mf.write_text("\n".join(meta) + "\n")
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", str(lst), "-i", str(mf),
                        "-map_metadata", "1", "-map_chapters", "1", "-c", "copy", "-movflags", "+faststart", str(out)], check=True)
    out.with_suffix(".vtt").write_text("WEBVTT\n\n" + "\n".join(cues))
    out.with_suffix(".chapters.vtt").write_text("WEBVTT\n\n" + "\n".join(chaps))
    print(f"wrote {out} ({ts(t)}, {len(parts)} chapters), {out.with_suffix('.vtt').name}, {out.with_suffix('.chapters.vtt').name}")


if __name__ == "__main__":
    main()
