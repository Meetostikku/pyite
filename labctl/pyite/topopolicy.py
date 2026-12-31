"""The topology policy at deploy (ADR-0022, "Topology policy at deploy"): what the root helper checks and deploys.

With root_helper on, the web server can write labs/, packs/ and .run/, so it could edit the topology a lab is
about to deploy, or a file one of its binds names. The helper therefore deploys only a **staged copy**: it reads
the topology labctl rendered, copies every file it binds (and every startup-config) into a root-only folder,
checks the copy, and runs containerlab on that. Nothing the web server writes after the check reaches the
deploy. The side effect: a node's binds are copies, so a `write memory` in a router no longer reaches
.run/<lab>/configs (nothing reads those back).

A topology passes when:

- its top-level keys are name, prefix and topology, and topology has only nodes, links, groups, defaults and kinds;
- every node setting (defaults, kinds, groups, nodes) is one of NODE_KEYS: no network-mode, ports, devices,
  pid/ipc sharing, capabilities or other containerlab settings that reach the VM;
- every kind is one PYITE's images.yaml kinds use (linux, nokia_srlinux), every image one of its images (a pyite/
  build at any tag, or a kind's image);
- link endpoints are lab nodes (no host:, macvlan: or mgmt-net: endpoints);
- every bind's host side and every startup-config resolves (symlinks followed) inside the lab's folder, its
  .run/<lab> folder or the repo's images/ and security/ folders, is a regular file or a folder of them, and
  nothing in it links outside.

A pack whose settings the learner allowed (`pack.allow`, ADR-0022 question 4) may have the problems that were
listed when it was allowed, and no others; its outside binds are then deployed as they are, not copied. The
allowance is kept by root in ALLOWED.

Only the root helper uses this module (priv.clab inside the helper). With root_helper off, labctl deploys as
before.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import stat
import time
from pathlib import Path

import yaml

from . import core

STAGE = Path(os.environ.get("PYITE_ROOTD_STAGE", "/var/lib/pyite/stage"))
ALLOWED = Path(os.environ.get("PYITE_ROOTD_ALLOWED", "/var/lib/pyite/allowed.json"))
TOP_KEYS = {"name", "prefix", "topology"}
TOPO_KEYS = {"nodes", "links", "groups", "defaults", "kinds"}
NODE_KEYS = {"kind", "image", "group", "labels", "env", "exec", "cmd", "entrypoint", "binds", "startup-config",
             "type", "sysctls", "startup-delay", "memory", "cpu", "mgmt-ipv4", "mgmt-ipv6", "license"}
FILE_KEYS = ("startup-config", "license")
CLAB_MAGIC = re.compile(r"__clab(Node)?Dir__(/.*)?")   # containerlab's own folders, made by root at deploy
MAX_STAGED = 256 * 2**20     # bytes copied per deploy: lab binds are configs and scripts
MAX_FILES = 20000


class PolicyError(core.LabError):
    """The topology asks for something the helper doesn't deploy."""


def _roots(lab, topo_file: Path) -> list[Path]:
    roots = [lab.path, lab.run_dir, core.REPO / "images", core.REPO / "security", topo_file.parent]
    if lab.series:
        roots.append(lab.path.parent)
    return [Path(os.path.realpath(r)) for r in roots]


def _inside(p: Path, roots: list[Path]) -> bool:
    return any(p == r or p.is_relative_to(r) for r in roots)


def _known_images() -> tuple[set[str], set[str]]:
    """(images any kind runs, pyite/ build names), from images.yaml."""
    spec = yaml.safe_load((core.REPO / "images.yaml").read_text()) or {}
    kinds = {k["image"] for k in core.kinds().values() if k.get("image")}
    return kinds, {str(b) for b in (spec.get("builds") or {})}


def _image_ok(image, kind_images: set[str], builds: set[str]) -> bool:
    if not isinstance(image, str):
        return False
    if image in kind_images:
        return True
    m = re.fullmatch(r"pyite/([a-z0-9][a-z0-9-]*):([A-Za-z0-9_.-]{1,64})", image)
    return bool(m and m[1] in builds)


def _layers(t: dict) -> list[tuple[str, dict]]:
    out = [("defaults", t.get("defaults") or {})]
    out += [(f"kind {k}", v or {}) for k, v in (t.get("kinds") or {}).items()]
    out += [(f"group {k}", v or {}) for k, v in (t.get("groups") or {}).items()]
    out += [(f"node {k}", v or {}) for k, v in (t.get("nodes") or {}).items()]
    return out


def _split_bind(b) -> tuple[str, str]:
    if not isinstance(b, str) or ":" not in b:
        raise PolicyError(f"bind {b!r} has no host side")
    src, rest = b.split(":", 1)
    return src, rest


def problems(lab, topo: dict, topo_file: Path) -> list[str]:
    """What the topology asks for beyond the policy, one line each (empty: it passes)."""
    out = []
    if not isinstance(topo, dict):
        return ["the topology is not a mapping"]
    out += [f"topology setting '{k}:'" for k in sorted(set(topo) - TOP_KEYS)]
    t = topo.get("topology") or {}
    if not isinstance(t, dict):
        return out + ["topology: is not a mapping"]
    out += [f"topology '{k}:'" for k in sorted(set(t) - TOPO_KEYS)]
    clab_kinds = {k["clab_kind"] for k in core.kinds().values()}
    kind_images, builds = _known_images()
    for k in t.get("kinds") or {}:
        if k not in clab_kinds:
            out.append(f"kind {k}: not a kind PYITE runs ({', '.join(sorted(clab_kinds))})")
    roots = _roots(lab, topo_file)
    for where, layer in _layers(t):
        if not isinstance(layer, dict):
            out.append(f"{where}: is not a mapping")
            continue
        for k in sorted(set(layer) - NODE_KEYS):
            out.append(f"{where}: {k}: {_short(layer[k])}")
        if "kind" in layer and layer["kind"] not in clab_kinds:
            out.append(f"{where}: kind '{layer['kind']}' is not one PYITE runs")
        if "image" in layer and not _image_ok(layer["image"], kind_images, builds):
            out.append(f"{where}: image '{layer['image']}' is not one of PYITE's (images.yaml)")
        for b in layer.get("binds") or []:
            try:
                src, _ = _split_bind(b)
            except PolicyError as e:
                out.append(f"{where}: {e}")
                continue
            why = _path_problem(src, topo_file, roots)
            if why:
                out.append(f"{where}: bind {src}: {why}")
        for k in FILE_KEYS:
            if layer.get(k):
                why = _path_problem(str(layer[k]), topo_file, roots, dirs=False)
                if why:
                    out.append(f"{where}: {k} {layer[k]}: {why}")
    nodes = set((t.get("nodes") or {}))
    for link in t.get("links") or []:
        if not isinstance(link, dict) or set(link) != {"endpoints"}:
            out.append(f"link {_short(link)}: only endpoints: between lab nodes")
            continue
        for e in link.get("endpoints") or []:
            if not isinstance(e, str) or e.split(":", 1)[0] not in nodes:
                out.append(f"link endpoint {e!r}: not a lab node")
    return out


def _short(v) -> str:
    s = v if isinstance(v, (str, int, float)) else yaml.safe_dump(v, default_flow_style=True).strip()
    s = str(s)
    return s if len(s) <= 120 else s[:117] + "..."


def _resolve(src: str, topo_file: Path) -> Path:
    p = Path(src) if src.startswith("/") else topo_file.parent / src
    return Path(os.path.realpath(p))


def _path_problem(src: str, topo_file: Path, roots: list[Path], dirs: bool = True) -> str | None:
    if CLAB_MAGIC.fullmatch(src):
        return None
    if not src:
        return "an empty host path"
    p = _resolve(src, topo_file)
    if not _inside(p, roots):
        return "outside the lab's folders"
    try:
        st = os.stat(p)
    except OSError:
        return "missing"
    if stat.S_ISREG(st.st_mode):
        return None
    if not (dirs and stat.S_ISDIR(st.st_mode)):
        return "not a regular file" + (" or folder" if dirs else "")
    for top, ds, fs in os.walk(p, followlinks=False):
        for name in ds + fs:
            q = Path(top) / name
            real = Path(os.path.realpath(q))
            if not _inside(real, roots):
                return f"{q.relative_to(p)} links outside the lab's folders"
            m = os.stat(real).st_mode if real.exists() else 0
            if not (stat.S_ISREG(m) or stat.S_ISDIR(m)):
                return f"{q.relative_to(p)} is not a regular file"
    return None


# ---------------------------------------------------------------- pack allowances

def _load_allowed() -> dict:
    try:
        return json.loads(ALLOWED.read_text())
    except (OSError, ValueError):
        return {}


def pack_of(lab) -> str | None:
    """The id of the pack the lab is in, or None for a curriculum lab."""
    real = Path(os.path.realpath(lab.path))
    for d in core.pack_dirs():
        if real.is_relative_to(Path(os.path.realpath(d))):
            return d.name
    return None


def allow(pack: str, labs: dict[str, list[str]], uid: int) -> dict:
    """Record that the learner allowed these problems for each of the pack's labs (lab id -> lines)."""
    data = _load_allowed()
    data[pack] = {"labs": labs, "uid": uid, "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
    ALLOWED.parent.mkdir(parents=True, exist_ok=True)
    tmp = ALLOWED.with_suffix(".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o644)
    with os.fdopen(fd, "w") as f:
        json.dump(data, f, indent=1, sort_keys=True)
    os.replace(tmp, ALLOWED)
    return data[pack]


def allowed_problems(lab) -> set[str]:
    pack = pack_of(lab)
    if not pack:
        return set()
    return set(((_load_allowed().get(pack) or {}).get("labs") or {}).get(lab.id) or [])


# ---------------------------------------------------------------- staging

def stage_dir(lab) -> Path:
    return STAGE / lab.clab_name


def staged_topo(lab) -> Path:
    return stage_dir(lab) / lab.topo_file.name


def _opened_path(fd: int, fallback: Path) -> Path:
    """Where an open file really is (Linux: /proc/self/fd), so a link swapped in after the check is caught."""
    try:
        return Path(os.readlink(f"/proc/self/fd/{fd}"))
    except OSError:
        return Path(os.path.realpath(fallback))


def _copy(src: Path, dst: Path, roots: list[Path], budget: list[int]) -> None:
    """Copy a file or folder as root-owned plain files, links followed. Each file is checked as it is opened
    (inside the lab's folders, a regular file), so what is copied is what was checked."""
    real = Path(os.path.realpath(src))
    if not _inside(real, roots):
        raise PolicyError(f"{src} links outside the lab's folders")
    if real.is_dir():
        dst.mkdir(mode=0o755)
        for child in sorted(real.iterdir()):
            _copy(child, dst / child.name, roots, budget)
        return
    fd = os.open(real, os.O_RDONLY | os.O_NOFOLLOW | getattr(os, "O_NONBLOCK", 0))
    with os.fdopen(fd, "rb") as i:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise PolicyError(f"{src} is not a regular file")
        if not _inside(_opened_path(fd, real), roots):
            raise PolicyError(f"{src} links outside the lab's folders")
        budget[0] -= st.st_size
        budget[1] -= 1
        if budget[0] < 0 or budget[1] < 0:
            raise PolicyError(f"the lab's binds are more than {MAX_STAGED // 2**20} MB or {MAX_FILES} files")
        with open(dst, "xb") as o:
            shutil.copyfileobj(i, o)
    os.chmod(dst, stat.S_IMODE(st.st_mode) & 0o755 | 0o444)


def stage(lab, topo_file: Path | None = None) -> Path:
    """Check the lab's rendered topology and copy it, with what it binds, into a root-only folder; return the
    staged topology for containerlab. Raises PolicyError when it doesn't pass and the pack wasn't allowed."""
    topo_file = Path(topo_file or lab.topo_file)
    raw = topo_file.read_bytes()   # read once; the check and the copy both use these bytes
    try:
        topo = yaml.safe_load(raw)
    except yaml.YAMLError as e:
        raise PolicyError(f"{topo_file.name}: not YAML: {e}") from None
    found = problems(lab, topo, topo_file)
    extra = [p for p in found if p not in allowed_problems(lab)]
    if extra:
        pack = pack_of(lab)
        hint = (f" Pack {pack}: review it and allow it again (labctl packs allow {pack})." if pack else "")
        raise PolicyError(f"{lab.id}: the root helper doesn't deploy this topology (ADR-0022):\n  "
                          + "\n  ".join(extra[:20]) + hint)
    allowed_outside = bool(found)   # an allowed pack: binds the check flagged stay as they are
    d = stage_dir(lab)
    if d.exists():
        shutil.rmtree(d)
    STAGE.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(STAGE, 0o700)
    d.mkdir(mode=0o700)
    files = d / "files"
    files.mkdir()
    roots = _roots(lab, topo_file)
    budget = [MAX_STAGED, MAX_FILES]
    n = 0

    def place(src: str, dirs: bool = True) -> str:
        nonlocal n
        if CLAB_MAGIC.fullmatch(src):
            return src
        if allowed_outside and _path_problem(src, topo_file, roots, dirs):
            return src
        real = _resolve(src, topo_file)
        n += 1
        dst = files / str(n) / (real.name or "root")
        dst.parent.mkdir()
        _copy(real, dst, roots, budget)
        return str(dst)

    t = topo.get("topology") or {}
    for _, layer in _layers(t):
        if layer.get("binds"):
            new = []
            for b in layer["binds"]:
                src, rest = _split_bind(b)
                new.append(f"{place(src)}:{rest}")
            layer["binds"] = new
        for k in FILE_KEYS:
            if layer.get(k):
                layer[k] = place(str(layer[k]), dirs=False)
    out = staged_topo(lab)
    out.write_text(f"# staged by the root helper from {topo_file} (ADR-0022)\n"
                   + yaml.safe_dump(topo, sort_keys=False))
    return out
