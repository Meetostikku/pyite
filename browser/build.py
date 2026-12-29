#!/usr/bin/env python3
"""Build the browser-labs preview: a static site whose labs run in the learner's browser (browser/README.md).

    ~/Workspace/pyite/.venv/bin/python browser/build.py            # → browser/dist/
    ~/Workspace/pyite/.venv/bin/python browser/build.py --relock   # resolve the Alpine packages again → apk.lock

Every download is pinned by sha256 (pins.json, apk.lock) and cached in ~/.cache/pyite-browser, so a rebuild
fetches nothing. The output never fetches anything at run time from another host: v86, the Linux image and the
UI are all files under dist/.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
CACHE = Path(os.environ.get("PYITE_BROWSER_CACHE", Path.home() / ".cache" / "pyite-browser"))
PINS = json.loads((HERE / "pins.json").read_text())
LOCK = HERE / "apk.lock"
INITRD_MODS = ["fs/netfs/netfs", "net/9p/9pnet", "net/9p/9pnet_virtio", "fs/9p/9p"]
MTIME = 1_766_880_000   # fixed file times, so the same inputs give the same image (and the same sha256 names)


def log(*a):
    print("build:", *a, file=sys.stderr, flush=True)


def sha256(p: Path) -> str:
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def fetch(url: str, want: str | None, name: str | None = None) -> Path:
    """The file at url, from the cache when it is there; checked against its pinned sha256."""
    p = CACHE / "dl" / (name or url.rsplit("/", 1)[-1])
    if not p.exists() or (want and sha256(p) != want):
        p.parent.mkdir(parents=True, exist_ok=True)
        log("download", url)
        tmp = p.with_suffix(p.suffix + ".part")
        with urllib.request.urlopen(url, timeout=120) as r, open(tmp, "wb") as f:
            shutil.copyfileobj(r, f)
        tmp.rename(p)
    got = sha256(p)
    if want and got != want:
        raise SystemExit(f"build: {url}: sha256 {got}, pinned {want}")
    return p


# ---------------------------------------------------------------- Alpine packages

def apkindex(repo: str) -> dict[str, dict]:
    a = PINS["alpine"]
    data = urllib.request.urlopen(f"{a['mirror']}/{a['release']}/{repo}/{a['arch']}/APKINDEX.tar.gz", timeout=120).read()
    idx = tarfile.open(fileobj=io.BytesIO(data)).extractfile("APKINDEX").read().decode()
    out = {}
    for block in idx.split("\n\n"):
        f: dict = {}
        for line in block.splitlines():
            if len(line) > 2 and line[1] == ":":
                f.setdefault(line[0], line[2:])
        if "P" in f:
            f["repo"] = repo
            out.setdefault(f["P"], f)
    return out


def relock() -> None:
    """Resolve pins.json's package list and its dependencies from APKINDEX; download them and write apk.lock."""
    a = PINS["alpine"]
    pkgs: dict[str, dict] = {}
    for r in a["repos"]:
        for k, v in apkindex(r).items():
            pkgs.setdefault(k, v)
    provides = {}
    for n, f in pkgs.items():
        provides.setdefault(n, n)
        for p in f.get("p", "").split():
            provides.setdefault(p.split("=")[0], n)
    seen, stack = set(), list(a["packages"])
    while stack:
        d = stack.pop()
        if d.startswith("!"):
            continue
        for op in ("><", ">=", "<=", "=", ">", "<", "~"):
            d = d.split(op)[0]
        n = provides.get(d)
        if n is None:
            raise SystemExit(f"build: cannot resolve {d}")
        if n in seen or n in a["exclude"]:
            continue
        seen.add(n)
        stack.extend(pkgs[n].get("D", "").split())
    lines = ["# Alpine packages in the browser image: repo, file, sha256, license. Written by build.py --relock."]
    for n in sorted(seen):
        f = pkgs[n]
        fn = f"{n}-{f['V']}.apk"
        p = fetch(f"{a['mirror']}/{a['release']}/{f['repo']}/{a['arch']}/{fn}", None)
        lines.append(f"{f['repo']} {fn} {sha256(p)} {f.get('L', '?').replace(' ', '_')}")
    LOCK.write_text("\n".join(lines) + "\n")
    log(f"apk.lock: {len(seen)} packages")


def locked_apks() -> list[tuple[Path, str]]:
    a = PINS["alpine"]
    out = []
    for line in LOCK.read_text().splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        repo, fn, sha, lic = line.split()
        out.append((fetch(f"{a['mirror']}/{a['release']}/{repo}/{a['arch']}/{fn}", sha), lic))
    return out


# ---------------------------------------------------------------- root filesystem

class Tree:
    """The image's files, by path: (TarInfo, bytes or None)."""

    def __init__(self):
        self.e: dict[str, tuple[tarfile.TarInfo, bytes | None]] = {}

    def apk(self, path: Path) -> None:
        with tarfile.open(path, "r:gz", ignore_zeros=True) as t:
            for m in t:
                if m.name.startswith("."):
                    continue
                data = t.extractfile(m).read() if m.isreg() else None
                m.uid = m.gid = 0
                m.uname = m.gname = "root"
                m.pax_headers = {}
                self.e[m.name] = (m, data)

    def file(self, name: str, data: bytes, mode: int = 0o644) -> None:
        ti = tarfile.TarInfo(name)
        ti.size, ti.mode, ti.mtime = len(data), mode, MTIME
        self.e[name] = (ti, data)

    def dir(self, name: str, mode: int = 0o755) -> None:
        ti = tarfile.TarInfo(name)
        ti.type, ti.mode, ti.mtime = tarfile.DIRTYPE, mode, MTIME
        self.e.setdefault(name, (ti, None))

    def tree(self, src: Path, dest: str = "") -> None:
        for p in sorted(src.rglob("*")):
            name = os.path.normpath(os.path.join(dest, str(p.relative_to(src))))
            if p.is_dir():
                self.dir(name)
            elif p.is_file():
                self.file(name, p.read_bytes(), 0o755 if os.access(p, os.X_OK) else 0o644)

    def append(self, name: str, text: str) -> None:
        ti, data = self.e[name]
        self.file(name, (data or b"") + text.encode(), ti.mode)

    def drop(self, patterns: list[str]) -> None:
        rx = [re.compile(x) for x in patterns]
        for name in [n for n in self.e if any(r.search(n) for r in rx)]:
            del self.e[name]

    def write(self, out: Path) -> None:
        for name in list(self.e):
            parts = name.split("/")
            for i in range(1, len(parts)):
                self.dir("/".join(parts[:i]))
        with tarfile.open(out, "w", format=tarfile.GNU_FORMAT) as t:
            for name in sorted(self.e):
                ti, data = self.e[name]
                ti.name = name
                t.addfile(ti, io.BytesIO(data) if data is not None else None)


def initramfs(tree: Tree, kver: str) -> bytes:
    """A 5 kB /init plus static busybox and the four 9p modules: it mounts the 9p root v86 serves and
    switches to it. (Alpine's own initramfs has no 9p root support.)"""
    cpio = io.BytesIO()
    ino = [1]

    def add(name, mode, data=b"", target=None):
        if target is not None:
            data = target.encode()
        nb = name.encode() + b"\0"
        hdr = "070701" + "".join("%08X" % v for v in [ino[0], mode, 0, 0, 1, MTIME, len(data), 0, 0, 0, 0, len(nb), 0])
        ino[0] += 1
        cpio.write(hdr.encode() + nb)
        cpio.write(b"\0" * ((4 - (110 + len(nb)) % 4) % 4))
        cpio.write(data)
        cpio.write(b"\0" * ((4 - len(data) % 4) % 4))

    for d in ["bin", "dev", "proc", "sys", "newroot", "mods"]:
        add(d, stat.S_IFDIR | 0o755)
    add("bin/busybox", stat.S_IFREG | 0o755, tree.e["bin/busybox.static"][1])
    for a in ["sh", "mount", "insmod", "switch_root", "umount", "cat", "mkdir", "echo"]:
        add("bin/" + a, stat.S_IFLNK | 0o777, target="busybox")
    for m in INITRD_MODS:
        add("mods/" + m.split("/")[-1] + ".ko", stat.S_IFREG | 0o644,
            gzip.decompress(tree.e[f"lib/modules/{kver}/kernel/{m}.ko.gz"][1]))
    add("init", stat.S_IFREG | 0o755, (HERE / "guest-init").read_bytes())
    add("TRAILER!!!", 0)
    return gzip.compress(cpio.getvalue(), 9, mtime=MTIME)


def rootfs(out: Path, labs_dir: Path) -> list[str]:
    """Write the image as a tar; return the license list of what went in."""
    k = PINS["alpine"]["kernel"]
    tree = Tree()
    lics = []
    for p, lic in locked_apks():
        tree.apk(p)
        lics.append(f"{p.name} {lic}")
    tree.apk(fetch(k["url"], k["sha256"]))
    lics.append(f"{k['url'].rsplit('/', 1)[-1]} GPL-2.0-only")
    tree.tree(HERE / "guest")
    tree.tree(labs_dir, "pyite/labs")
    tree.append("etc/passwd", "frr:x:100:101:frr:/var/run/frr:/sbin/nologin\n")
    tree.append("etc/group", "frr:x:101:frr\nfrrvty:x:102:frr\n")
    for d in ["proc", "sys", "dev", "run", "tmp", "root", "var/log/frr", "var/log/pyite", "var/lib/pyite/nodes", "etc/netns"]:
        tree.dir(d)
    tree.file("boot/initramfs-virt", initramfs(tree, k["version"]))   # before drop: it takes fs/9p and fs/netfs
    tree.drop(PINS["trim"]["drop"])
    tree.write(out)
    return lics


def image(dist: Path, labs_dir: Path) -> None:
    """dist/image/: fs.json (the 9p index) and flat/<sha256>.bin.zst, one file per file, fetched lazily."""
    src = {f: fetch(PINS["v86_src"]["base"] + f, sha, "v86-" + f.replace("/", "-"))
           for f, sha in PINS["v86_src"]["files"].items()}
    work = CACHE / "work"
    work.mkdir(parents=True, exist_ok=True)
    tar = work / "rootfs.tar"
    lics = rootfs(tar, labs_dir)
    img = dist / "image"
    if img.exists():
        shutil.rmtree(img)
    (img / "flat").mkdir(parents=True)
    py = [sys.executable, "-I"]
    subprocess.run([*py, str(src["tools/fs2json.py"]), "--zstd", "--out", str(img / "fs.json"), str(tar)],
                   check=True, capture_output=True)
    subprocess.run([*py, str(src["tools/copy-to-sha256.py"]), "--zstd", str(tar), str(img / "flat")],
                   check=True, capture_output=True)
    (img / "PACKAGES.txt").write_text("\n".join(lics) + "\n")
    # v86 itself: the engine, its wasm, and SeaBIOS / VGABIOS from the same commit
    v = dist / "v86"
    v.mkdir(parents=True, exist_ok=True)
    with tarfile.open(fetch(PINS["v86"]["url"], PINS["v86"]["sha256"])) as t:
        for m in ("package/build/libv86.js", "package/build/v86.wasm"):
            (v / m.rsplit("/", 1)[-1]).write_bytes(t.extractfile(m).read())
    for f in ("bios/seabios.bin", "bios/vgabios.bin"):
        shutil.copy(src[f], v / f.rsplit("/", 1)[-1])
    shutil.copy(src["LICENSE"], v / "LICENSE")
    shutil.copy(src["bios/COPYING.LESSER"], v / "SEABIOS-COPYING.LESSER")
    (img / "files.json").write_text(json.dumps(sorted(p.name for p in (img / "flat").iterdir())))   # sw.js precache
    n = sum(1 for _ in (img / "flat").iterdir())
    size = sum(p.stat().st_size for p in (img / "flat").iterdir())
    log(f"image: {n} files, {size / 1e6:.1f} MB zstd")


FIRST_MB = 22   # what the first start downloads, page and UI included (21.8 MB measured in Chromium, Dec 28)
UI_SCRIPTS = ('<link rel="stylesheet" href="../browser.css">\n<script>window.PYITE_FIRST_MB = %d;</script>\n'
              '<script src="../v86/libv86.js"></script>\n<script src="../vm.js"></script>\n<script src="../backend.js"></script>\n')


def page(dist: Path, labs: list) -> None:
    """The bundle's pages: browser/web as it is (index.html lists the labs), and lab/: the PYITE UI from
    labctl/ui, unchanged but for the preview's scripts ahead of its own (backend.js answers its /api)."""
    for p in (HERE / "web").iterdir():
        if p.is_file():
            shutil.copy(p, dist / p.name)
    ui = dist / "lab"
    if ui.exists():
        shutil.rmtree(ui)
    shutil.copytree(REPO / "labctl" / "ui", ui, ignore=shutil.ignore_patterns("builder.*", "*.md"))
    html = (ui / "index.html").read_text()
    i = html.index("<script")
    (ui / "index.html").write_text(html[:i] + UI_SCRIPTS % FIRST_MB + html[i:])
    sys.path.insert(0, str(HERE))
    import apisnap
    apisnap.write(labs, dist / "api.json")
    (dist / "labs" / "index.json").write_text(json.dumps({"first_mb": FIRST_MB, "labs": [
        {"id": l.id, "title": l.title, "summary": l.data.get("summary", "")} for l in labs]}, indent=1))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--relock", action="store_true", help="resolve the Alpine packages again and rewrite apk.lock")
    ap.add_argument("--out", default=str(HERE / "dist"))
    ap.add_argument("--no-image", action="store_true", help="rebuild only the labs and the page, keep dist/image")
    args = ap.parse_args()
    if args.relock or not LOCK.exists():
        relock()
    dist = Path(args.out)
    dist.mkdir(parents=True, exist_ok=True)
    sys.path.insert(0, str(HERE))
    import labbundle
    labs_dir = CACHE / "work" / "labs"
    t0 = time.time()
    built = labbundle.build(labs_dir, dist)
    page(dist, built)
    if not args.no_image or not (dist / "image" / "fs.json").exists():
        image(dist, labs_dir)
    log(f"done in {time.time() - t0:.0f} s → {dist}")


if __name__ == "__main__":
    main()
