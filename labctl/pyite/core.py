"""Lab loading, rendering to containerlab, and running commands inside lab nodes."""
from __future__ import annotations

import contextlib
import copy
import ctypes
import functools
import ctypes.util
import ipaddress
import json
import os
import re
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

import yaml

from . import protocols
from .uid import UID, is_uid, new_uid   # generated lab, series and module ids (ADR-0017)

REPO = Path(__file__).resolve().parents[2]
LABS_DIR = REPO / "labs"
RUN_DIR = REPO / ".run"
PREFIX = "nf"
# A per-session lab-name prefix (Gitea #252): with PYITE_LAB_PREFIX=ci, lab bgp-ebgp runs as the containerlab
# topology "ci--bgp-ebgp" (containers nf-ci--bgp-ebgp-<node>, .run/ci--bgp-ebgp/), so two sessions (agents,
# CI, a learner) can run the same lab at once. Each session sees only its own labs: running_labs() goes by the
# pyite-prefix label render() puts on every node. Unset (learners, the web UI) = today's names.
PREFIX_ENV, PREFIX_LABEL, PREFIX_SEP = "PYITE_LAB_PREFIX", "pyite-prefix", "--"
_PREFIX_RE = re.compile(r"^[a-z0-9]{1,12}$")

LINK_RE = re.compile(r"^\s*([\w.-]+):([\w./-]+)\s+(?:--\s+)?([\w.-]+):([\w./-]+)\s*$")
LEVELS = ["foundation", "intermediate", "advanced", "expert"]


class LabError(Exception):
    pass


def lab_prefix() -> str:
    """This session's lab-name prefix ("" when PYITE_LAB_PREFIX is unset)."""
    p = os.environ.get(PREFIX_ENV, "").strip()
    if p and not _PREFIX_RE.match(p):
        raise LabError(f"{PREFIX_ENV}={p!r}: use 1-12 lowercase letters and digits, e.g. {PREFIX_ENV}=ci")
    return p


def scoped(name: str) -> str:
    """A topology name as this session runs it: bgp-ebgp, or ci--bgp-ebgp with PYITE_LAB_PREFIX=ci."""
    p = lab_prefix()
    return f"{p}{PREFIX_SEP}{name}" if p else name


def unscoped(name: str) -> str:
    """A running topology's name (running_labs()) back to the lab or series id it runs."""
    p = lab_prefix()
    return name[len(p) + len(PREFIX_SEP):] if p and name.startswith(p + PREFIX_SEP) else name


# containerlab asks GitHub for a newer release on every deploy: not from PYITE, which needs no internet
# connection after it is built (Gitea #955). Every containerlab that labctl runs inherits this.
os.environ.setdefault("CLAB_VERSION_CHECK", "disable")

_FAST = getattr(yaml, "CSafeLoader", yaml.SafeLoader)   # libyaml when installed: ~10x faster on 150+ lab files


def _load_yaml(text: str):
    return yaml.load(text, Loader=_FAST)


def _read_mapping(f: Path, tries: int = 4) -> dict:
    """Read a yaml file that must exist and hold a mapping. The VM's view of the Mac's files (/pyite) can
    briefly show a file as missing or half-written right after the Mac rewrites it, so retry a few times."""
    for i in range(tries):
        try:
            d = _load_yaml(f.read_text()) or {}
            if isinstance(d, dict):
                return d
            err: Exception = LabError(f"{f}: expected a mapping at the top, got {type(d).__name__}")
        except (FileNotFoundError, yaml.YAMLError) as e:
            err = e
        if i < tries - 1:
            time.sleep(0.25 * (i + 1))
    raise err


_KINDS: tuple = (None, None)

# Host settings written by scripts/install.sh (P09): `kinds_off: [srl]` leaves SR Linux out, so an
# FRR-only install never pulls its image or lists its labs. PYITE_SETTINGS points elsewhere (tests).
SETTINGS = Path(os.environ.get("PYITE_SETTINGS", "/etc/pyite/settings.yaml"))
_SETTINGS: tuple = (None, {})


def settings() -> dict:
    global _SETTINGS
    try:
        st = SETTINGS.stat()
    except OSError:
        return {}
    m = (st.st_mtime_ns, st.st_size, st.st_ino)   # not mtime alone: ext4 stamps in ticks, two quick writes share one (#1599)
    if _SETTINGS[0] != m:
        _SETTINGS = (m, _load_yaml(SETTINGS.read_text()) or {})
    return _SETTINGS[1]


def kinds_off() -> set[str]:
    """Node kinds this install leaves out (settings.yaml kinds_off): install.sh --no-srlinux, --no-vmguest."""
    return {str(k) for k in (settings().get("kinds_off") or [])}


# Kinds other than SR Linux that an install can leave out, with the install.sh option that puts them back.
# vm: guest-VM nodes (ADR-0019), on by default; --no-vmguest leaves them out. Their labs are greyed, not left out
# of the list (the vmguest image set, Gitea #1487): GREYED_KINDS are not "missing" kinds; sets_missing names them.
KIND_BACK = {"vm": "--with-vmguest"}
GREYED_KINDS = {"vm"}


def kind_back(kind: str) -> str:
    """How to get a left-out kind back: SR Linux's way, or the install.sh option of another kind."""
    if kind in KIND_BACK:
        return (f"{kind} nodes are left out on this install; to put them back, run in the VM: "
                f"sudo bash {REPO}/scripts/install.sh {KIND_BACK[kind]}")
    return srl_back()


def kinds_back(kinds) -> str:
    return "; ".join(kind_back(k) for k in sorted(kinds))


def srl_back_parts() -> tuple[str, str]:
    """How to put SR Linux back on an FRR-only install, as (what to do, the exact command): rerun the
    installer the learner used (vm/up.sh and up.ps1 record themselves as `rerun`) and choose Mixed, or
    run install.sh by hand."""
    rerun = str(settings().get("rerun") or "").strip()
    if rerun:
        return "To add it, run the installer again and choose Mixed:", rerun
    return "To add it, run in the VM:", f"sudo bash {REPO}/scripts/install.sh --with-srlinux"


def srl_back() -> str:
    return " ".join(srl_back_parts())


def kinds_missing(lab) -> list[str]:
    """The kinds a lab uses that this install leaves out; empty when the lab can run."""
    off = kinds_off() - GREYED_KINDS
    return sorted({s.get("kind") for s in lab.nodes.values()} & off) if off else []


# Image sets (images.yaml sets:, Gitea #1487): an install can leave a set's images out (install.sh --areas). A lab
# that needs one stays listed, greyed, and won't start. SR Linux and guest VMs keep their older settings in
# kinds_off (above); SR Linux labs are still left out of the list (their FRR versions are listed instead).
_SETSPEC: tuple = (None, None)


def image_sets() -> dict:
    """images.yaml's sets, builds and kinds (imagesets.load), cached until the file changes."""
    from . import imagesets
    global _SETSPEC
    f = REPO / "images.yaml"
    m = f.stat().st_mtime_ns
    if _SETSPEC[0] != m:
        _SETSPEC = (m, imagesets.load(f))
    return _SETSPEC[1]


def sets_off() -> set[str]:
    """The image sets this install leaves out, kinds_off's SR Linux and guest VMs included."""
    from . import imagesets
    s = settings()
    return imagesets.sets_off(s, image_sets())   # default-off sets count even with no settings


def sets_missing(lab) -> list[str]:
    """The image sets a lab's nodes need that this install leaves out, except SR Linux, whose labs kinds_off
    leaves out of the list (kinds_missing). Empty when the lab can run."""
    off = sets_off()
    if not off:
        return []
    from . import imagesets
    spec, ks = image_sets(), kinds()
    off -= imagesets.HIDDEN_SETS
    nodes = (getattr(lab, "nodes", None) or {}).values()   # a default-off set is off on every install
    need = {imagesets.image_set(spec, n.get("image") or (ks.get(n.get("kind")) or {}).get("image"))
            for n in nodes} | {imagesets.kind_set(spec, n.get("kind")) for n in nodes}
    return sorted(need & off)


def sets_add_cmd(sets) -> str:
    """How to add image sets to this install: on a Mac or Linux host the installer up.sh records itself as
    `rerun`; else install.sh in the VM."""
    names = ",".join(sorted(sets))
    rerun = str(settings().get("rerun") or "").strip()
    if rerun and "up.ps1" in rerun:
        return f"{rerun} -AddAreas {names}"
    if rerun:
        return f"{rerun} --add-areas {names}"
    return f"sudo bash {REPO}/scripts/install.sh --add-areas {names}"


def sets_note(sets) -> str:
    spec = image_sets()["sets"]
    what = ", ".join(f"{s} ({spec.get(s, {}).get('title', s)})" for s in sorted(sets))
    return f"needs the {what} images, which this install leaves out. To add them, run: {sets_add_cmd(sets)}"


def kinds() -> dict:
    f = REPO / "images.yaml"
    m = f.stat().st_mtime_ns
    global _KINDS
    if _KINDS[0] != m:
        raw = _load_yaml(f.read_text())["kinds"]
        # `like: <kind>`: a variant of another kind, its settings on top of that kind's (frr-snmp, #1456)
        _KINDS = (m, {k: ({**raw[v["like"]], **v} if v.get("like") in raw else v) for k, v in raw.items()})
    return _KINDS[1]


def family(kind: str | None) -> str | None:
    """The kind a node behaves as: its images.yaml `like:` (frr-snmp is an frr node), else the kind itself."""
    return (kinds().get(kind) or {}).get("like", kind) if kind else kind


def is_frr(kind: str | None) -> bool:
    """An FRR node: kind frr or a variant of it (frr-snmp): vtysh, frr.conf solutions, FRR daemons."""
    return family(kind) == "frr"


@dataclass
class Link:
    a: str
    a_if: str
    b: str
    b_if: str

    @property
    def id(self) -> str:
        return f"{self.a}:{self.a_if}--{self.b}:{self.b_if}"


@dataclass
class Lab:
    path: Path
    data: dict
    nodes: dict = field(default_factory=dict)
    links: list = field(default_factory=list)
    series: dict | None = None   # {id, title, path, step, next, labs: [ids]} for a lab inside a series

    @property
    def id(self) -> str:
        return self.data["id"]

    @property
    def reading(self) -> bool:
        """A reading lesson (00-start-here): a workbook only, nothing to deploy."""
        return self.data.get("type") == "reading"

    @property
    def title(self) -> str:
        return self.data.get("title", self.id)

    @property
    def clab_name(self) -> str:
        """Containers are per topology: every lab of a series shares its series' running topology. With
        PYITE_LAB_PREFIX the name carries the session's prefix (#252)."""
        return scoped(self.series["id"] if self.series else self.id)

    @property
    def run_dir(self) -> Path:
        return RUN_DIR / self.clab_name

    @property
    def cfg_dir(self) -> Path:
        return (self.series["path"] if self.series else self.path) / "configs"

    @property
    def clab_source(self) -> Path | None:
        """The committed <id>.clab.yml this lab's topology comes from (clabsrc.py), if it has one."""
        return Path(self.data["_clab"]) if self.data.get("_clab") else None

    @property
    def topo_file(self) -> Path:
        """What containerlab deploys: the committed .clab.yml as it is (so labctl, the VS Code extension and
        `containerlab deploy` all run the same file), or labctl's rendering under .run/<lab>/."""
        from . import clabsrc
        if (self.clab_source and not lab_prefix() and self.clab_source_name() == self.clab_name
                and LABS_DIR in self.path.parents and not clabsrc.image_tag_map()):   # a test's tags: a copy (#1643)
            return self.clab_source
        return self.run_dir / "topology.clab.yml"

    def clab_source_name(self) -> str | None:
        """The `name:` in the committed .clab.yml (a pack's labs carry a longer id: they deploy a renamed copy)."""
        try:
            return (yaml.safe_load(self.clab_source.read_text()) or {}).get("name")
        except (OSError, yaml.YAMLError):
            return None

    def container(self, node: str) -> str:
        if node not in self.nodes:
            raise LabError(f"lab {self.id} has no node '{node}'")
        return f"{PREFIX}-{self.clab_name}-{node}"

    def containers(self) -> list[str]:
        """Every node's container name, for `docker exec` (a series lab: nf-<prefix>--<series>-<node>)."""
        return [self.container(n) for n in self.nodes]

    def containers_line(self) -> str:
        return containers_line(self)

    def kind(self, node: str) -> dict:
        return kinds()[self.nodes[node]["kind"]]

    def readme(self) -> str:
        f = self.path / "README.md"
        return f.read_text() if f.exists() else f"# {self.title}\n\n_No workbook yet._"

    def summary(self) -> dict:
        d = self.data
        return {
            "id": self.id,
            "title": self.title,
            "module": d.get("module", "misc"),
            "module_title": d.get("module_title"),
            "area": d.get("area"),
            "after": d.get("after"),
            # prerequisites (#1478): [{kind: module|lab, ref}], the lesson's own and its module's (with after:)
            "requires": d.get("requires") or [],
            "module_requires": d.get("module_requires") or [],
            "type": "reading" if d.get("type") == "reading" else "lab",
            "aliases": d.get("aliases") or [],
            "order": d.get("order", 99),
            "level": d.get("level", "intermediate"),
            "duration": d.get("duration"),
            "tags": d.get("tags", []),
            "summary": d.get("summary", ""),
            "has_solution": (self.path / "solution").is_dir(),
            "troubleshooting": is_troubleshooting(self),   # the UI's guards (play, Experiments) ask this (#73)
            "track": d.get("_track"),   # the module's track: "big" marks a big lab (the Labs menu's kind icons)
            # lab versions (MACHINE_SIZES decision 7): which labs the Mixed and FRR-only modes list
            "needs_srl": any(n.get("kind") == "srl" for n in self.nodes.values()),
            "not_installed": sets_missing(self),   # image sets this install leaves out (Gitea #1487): greyed
            "variant_of": d.get("variant_of"),
            "frr_version": d.get("frr_version"),
            # ADR-0017: the lab's generated id, the key its progress is kept under, and its module's
            "uid": d.get("uid"),
            "pkey": d.get("_pkey") or d.get("uid") or self.id,
            "module_uid": d.get("_module_uid"),
            "module_pkey": d.get("_module_uid") or d.get("module", "misc"),
            "module_aliases": d.get("_module_aliases") or [],
            "module_pos": d.get("_module_pos"),   # the module's place in the course (VS Code numbers it)
            "lab_sequence": d.get("_lab_sequence", True),   # the module's labs in strict order, or suggested
            "series": {k: self.series[k] for k in ("id", "title", "step", "labs", "next")} if self.series else None,
        }


def containers_line(lab) -> str:
    """A lab's container names on one line, for `docker exec`: "containers: nf-bgp-ebgp-{r1,r2,r3}"
    (series labs run as nf-<prefix>--<series>-<node>)."""
    names = list(lab.nodes)
    if not names:
        return "containers: none"
    return f"containers: {PREFIX}-{lab.clab_name}-" + (names[0] if len(names) == 1 else "{" + ",".join(names) + "}")


def _parse_link(raw) -> Link:
    if isinstance(raw, dict) and "endpoints" in raw:
        (a, a_if), (b, b_if) = (e.split(":", 1) for e in raw["endpoints"])
        return Link(a, a_if, b, b_if)
    m = LINK_RE.match(str(raw))
    if not m:
        raise LabError(f"bad link '{raw}', expected 'r1:e1-1 -- r2:e1-1'")
    return Link(*m.groups())


# ---------------------------------------------------------------- layout (ADR-0013)
# Course tree (ADR-0013, ADR-0017): labs/<module>/{module.yaml, <lab>/lab.yaml, <series>/{series.yaml, <step>/lab.yaml}}.
# Packs use the same tree under packs/<pack>/ (or a folder in PYITE_PACKS) with a pack.yaml.
# Order comes from lists: labs/areas.yaml `modules:` per area, module.yaml `labs:`, series.yaml `steps:`,
# pack.yaml `modules:`. A parent without its list falls back to the folder numbers (NN-<slug>), the
# layout before ADR-0017. Ids are derived from the path and carry no numbers; every lab, series and
# module also has a generated `uid:` (uid.py) that never changes and keys progress and check-ins.

PACKS_DIR = REPO / "packs"
NUM_DIR = re.compile(r"^(\d{2})-([a-z0-9]+(?:-[a-z0-9]+)*)$")   # the folder-number fallback only
SLUG = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
PACK_ID = re.compile(r"^[a-z][a-z0-9]{0,15}$")
MIGRATE = "run scripts/dev/migrate-uids.py --apply"


def pack_dirs() -> list[Path]:
    """Every pack folder: packs/* and the packs inside each folder listed in PYITE_PACKS."""
    bases = [PACKS_DIR] + [Path(p).expanduser() for p in os.environ.get("PYITE_PACKS", "").split(":") if p]
    out = []
    for b in bases:
        if b.is_dir():
            out += [d for d in sorted(b.iterdir()) if (d / "pack.yaml").is_file()]
    return out


_YCACHE: dict = {}


def _yaml(f: Path) -> dict:
    """A small layout yaml (module, series, pack, areas), cached by mtime: the loader reads each many times."""
    try:
        st = f.stat()
    except OSError:
        return {}
    key = (str(f), st.st_mtime_ns, st.st_size)
    if key not in _YCACHE:
        if len(_YCACHE) > 4000:
            _YCACHE.clear()
        d = _load_yaml(f.read_text()) or {}
        _YCACHE[key] = d if isinstance(d, dict) else {}
    return copy.deepcopy(_YCACHE[key])   # callers may change what they get


def _slug(name: str) -> str:
    m = NUM_DIR.match(name)
    return m.group(2) if m else name


# what each kind of parent lists, in which file, and which children count
_LISTS = {"module.yaml": ("labs", ("lab.yaml", "series.yaml")), "series.yaml": ("steps", ("lab.yaml",)),
          "pack.yaml": ("modules", ("module.yaml",))}


def children(d: Path) -> tuple[list[Path], bool, list[str]]:
    """A module's labs, a series' steps or a pack's modules, in order: (folders, listed, problems).
    listed: the order came from the parent's list; else from the folder numbers (sorted names)."""
    fname = next((f for f in _LISTS if (d / f).is_file()), None)
    if not fname:
        return [], False, []
    key, markers = _LISTS[fname]
    have = [c for c in sorted(d.iterdir()) if c.is_dir() and not c.name.startswith((".", "_"))
            and any((c / m).is_file() for m in markers)]
    data = _yaml(d / fname)
    if key not in data:
        return have, False, []
    lst = data[key] if data[key] is not None else []   # `labs:` with no entries yet is an empty list (#1012)
    probs, out = [], []
    if not isinstance(lst, list):
        return have, False, [f"{fname}: '{key}:' must be a list of folder names"]
    for entry in lst:
        name = str(entry)
        c = d / name
        if c in out:
            probs.append(f"{fname}: '{name}' is listed twice in '{key}:'")
        elif "/" in name or name.startswith((".", "_")) or c not in have:
            probs.append(f"{fname}: '{name}' is listed in '{key}:' but there is no {name}/{' or '.join(markers)}")
        else:
            out.append(c)
    for c in have:
        if c not in out:
            probs.append(f"{fname}: folder '{c.name}' is not listed in '{key}:' (add it where it belongs)")
    return out + [c for c in have if c not in out], True, probs


def _position(path: Path) -> tuple[float, bool]:
    """Where a lab, series or step sits in its parent: (position, listed)."""
    dirs, listed, _ = children(path.parent)
    if listed:
        return float(dirs.index(path)) if path in dirs else 999.0, True
    m = NUM_DIR.match(path.name)
    return float(int(m.group(1))) if m else 99.0, False


def _area_lists() -> list[dict]:
    return [a for a in areas() if isinstance(a.get("modules"), list)]


_COURSE: dict = {"key": None}


def course_modules() -> dict:
    """The course's module folders (labs/), keyed by folder name: {name: {pos, area, listed}}.
    With `modules:` lists in areas.yaml the order is those lists, area by area; else the folder order.
    FRR versions (<name>-<suffix> with id_suffix:) are not listed: they sit with their original."""
    try:
        key = (tuple(sorted(d.name for d in LABS_DIR.iterdir() if (d / "module.yaml").is_file())),
               (LABS_DIR / "areas.yaml").stat().st_mtime_ns if (LABS_DIR / "areas.yaml").exists() else 0)
    except OSError:
        return {}
    if _COURSE["key"] == key:
        return _COURSE["mods"]
    names, out = key[0], {}
    ids = [a["id"] for a in areas()]
    lists = _area_lists()
    if lists:
        pos = 0
        for a in lists:
            for m in a["modules"]:
                m = str(m)
                if m in names and m not in out:
                    out[m] = {"pos": pos, "area": a["id"], "listed": True}
                pos += 1
        for n in names:   # not listed: an FRR version (placed with its original) or a layout problem
            if n not in out:   # its own area: until it is listed (#1009), else the first area
                mod = _yaml(LABS_DIR / n / "module.yaml")
                out[n] = {"pos": 10_000, "area": str(mod["area"]) if mod.get("area") in ids else (ids[0] if ids else None),
                          "listed": False}
    else:
        pos = 0
        for n in names:
            sfx = _yaml(LABS_DIR / n / "module.yaml").get("id_suffix")
            if sfx and n.endswith(f"-{str(sfx).strip('-')}") and n.removesuffix(f"-{str(sfx).strip('-')}") in names:
                continue
            mod = _yaml(LABS_DIR / n / "module.yaml")
            out[n] = {"pos": pos, "area": str(mod["area"]) if mod.get("area") else (ids[0] if ids else None),
                      "listed": False}
            pos += 1
    _COURSE.update(key=key, mods=out)
    return out


def tree_context(path: Path) -> dict | None:
    """What a folder in a course tree inherits from its module (and pack); None for a flat legacy lab."""
    for anc in [path, path.parent, path.parent.parent]:
        if (anc / "module.yaml").is_file() and anc.parent != anc:
            mod, root = _yaml(anc / "module.yaml"), anc.parent
            pack = None
            if (root / "pack.yaml").is_file():
                pack = {"id": root.name, **_yaml(root / "pack.yaml")}
            elif root != LABS_DIR:
                continue
            track = str(mod["track"] if "track" in mod else _slug(anc.name)).strip()
            sfx = f"-{str(mod['id_suffix']).strip('-')}" if mod.get("id_suffix") else ""
            name, title, orig = anc.name, mod.get("title"), mod
            if sfx and (root / anc.name.removesuffix(sfx) / "module.yaml").is_file():
                # an FRR version is listed in its original's module: the lab-versions mode picks which one shows
                name = anc.name.removesuffix(sfx)
                orig = _yaml(root / name / "module.yaml")
                title = orig.get("title", title)
            if pack:
                pdirs, _, _ = children(root)
                after = str(pack.get("after") or "")
                apos = course_modules().get(after, {}).get("pos", 1_000_000) if after else 1_000_000
                rank = (apos, 1, pack["id"], pdirs.index(anc) if anc in pdirs else 999, 0)
                area = str(orig["area"]) if orig.get("area") else None
            else:
                cm = course_modules().get(name) or {"pos": 10_000, "area": None, "listed": False}
                rank = (cm["pos"], 0, "", 0, 1 if sfx else 0)
                area = cm["area"] if _area_lists() else (str(orig["area"]) if orig.get("area") else None)
            key = f"{pack['id']}.{name}" if pack else name
            return {
                "module": key,
                "module_dir": root / name,                # the original's folder (an FRR version's, too)
                "module_uid": str(orig["uid"]).upper() if orig.get("uid") else None,
                "module_aliases": [f"{pack['id']}.{a}" if pack else str(a) for a in orig.get("aliases") or []],
                "module_title": title,
                # lab_sequence (user, 2026-12-17): yes, the module's labs are done in order (the UI numbers
                # them); no, the list is only a suggested order. Default yes. A series is always in order.
                "lab_sequence": orig.get("lab_sequence", True),
                # the home page's areas (labs/areas.yaml) and the module to do first (a guide)
                "area": area,
                "after": mod.get("after"),
                "track": track,
                # an FRR version of a module (MACHINE_SIZES decision 6) keeps the original ids plus "-frr"
                "suffix": sfx,
                "pack": pack["id"] if pack else None,
                # course modules sort by position; a pack's modules follow its `after:` module, else the course
                "rank": rank,
            }
    return None


ID_OVERRIDE = re.compile(r"^(?:[a-z0-9-]+\.)?[a-z0-9]+(?:-[a-z0-9]+)*$")


def id_override_problem(own: str, ctx: dict, parent, listed: bool) -> str | None:
    """Why a lab.yaml or series.yaml `id:` can't replace the id its folder gives, or None when it can.
    The override keeps a lesson's id when it moves to a module with another track (ADR-0017 amendment,
    #1489). Only a lesson or series in a listed module may have one: a step's id comes from its series."""
    if parent:
        return f"id '{own}': a series step's id comes from its series (set 'id:' in series.yaml instead)"
    if not listed:
        return f"id '{own}' doesn't match its folder (remove 'id:', or keep the old id in 'aliases:')"
    if not ID_OVERRIDE.match(own):
        return f"id '{own}': use lowercase letters, digits and single dashes"
    sfx, pack = ctx.get("suffix", ""), ctx.get("pack")
    if sfx and not own.endswith(sfx):
        return f"id '{own}': a {sfx.lstrip('-')} version's id ends with '{sfx}'"
    if pack and not own.startswith(f"{pack}."):
        return f"id '{own}': a lab in pack {pack} has an id that starts with '{pack}.'"
    if not pack and "." in own:
        return f"id '{own}': only a pack's labs have a dot in their id"
    return None


def _derive(data: dict, path: Path, ctx: dict, parent: tuple[str, float] | None = None) -> None:
    """Fill id, module and order from the folder layout; note layout problems for validate()."""
    probs = []
    pos, listed = _position(path)
    m = NUM_DIR.match(path.name)
    if listed and m:
        probs.append(f"folder '{path.name}' still has its number; {MIGRATE}")
    elif not listed and not m:
        probs.append(f"folder '{path.name}' must be NN-<slug> (two digits, a dash, lowercase letters, digits, dashes),"
                     f" or be listed in its parent's yaml")
    slug = _slug(path.name)
    if listed and not SLUG.match(slug):
        probs.append(f"folder '{path.name}': use lowercase letters, digits and single dashes")
    sfx = ctx.get("suffix", "")
    if parent:   # a series step: <series id><slug>, with the module's suffix once, at the end
        want, order = f"{parent[0].removesuffix(sfx)}-{slug}{sfx}", parent[1] + (pos + (1 if listed else 0)) / 100
    else:   # an empty track (the "my" pack) gives <pack>.<slug>
        want = f"{ctx['pack'] + '.' if ctx['pack'] else ''}{ctx['track'] + '-' if ctx['track'] else ''}{slug}{sfx}"
        order = pos
    if "id" in data and data["id"] != want:
        own, why = str(data["id"]), id_override_problem(str(data["id"]), ctx, parent, listed)
        if why:
            probs.append(why)
        else:   # a lesson moved to another module keeps its id (labctl move, #1489): the folder no longer makes it
            data["_folder_id"], want = want, own
    for k in ("module", "order"):
        if k in data:
            probs.append(f"'{k}:' comes from the folder layout now; remove it")
    uid = data.get("uid")
    if uid is not None and not is_uid(str(uid)):
        probs.append(f"uid '{uid}' is not a ULID (26 characters, Crockford base32); never edit a uid")
    elif uid is None and listed:
        probs.append(f"no 'uid:'; {MIGRATE}")
    vo = data.pop("variant_of", None)   # written: the original's uid; derived below: the original's name
    if vo is not None:
        if is_uid(str(vo)):
            data["_variant_uid"] = str(vo).upper()
        else:
            probs.append(f"variant_of '{vo}' must be the original lab's uid")
    data.update(id=want, module=ctx["module"], order=order)
    if sfx:   # ospf-adjacencies-hellos-frr is the FRR version of ospf-adjacencies-hellos
        data.update(variant=sfx.lstrip("-"), variant_of=want.removesuffix(sfx))
    if ctx.get("module_title"):
        data["module_title"] = ctx["module_title"]
    for k in ("module_uid", "module_aliases"):
        data[f"_{k}"] = ctx.get(k)
    data["_module_pos"] = None if ctx.get("pack") or ctx["rank"][0] >= 10_000 else ctx["rank"][0]
    seq = ctx.get("lab_sequence", True)
    if not isinstance(seq, bool):
        probs.append(f"module.yaml: lab_sequence must be yes or no, not {seq!r}")
    data["_lab_sequence"] = seq is not False
    ids = [a["id"] for a in areas()]
    data["area"], data["after"] = ctx.get("area") or (ids[0] if ids else None), ctx.get("after")
    if ids and data["area"] not in ids:
        probs.append(f"module.yaml: area '{data['area']}' is not in labs/areas.yaml ({', '.join(ids)})")
    data["_track"] = ctx.get("track")   # the lab kind icons: "big" marks a big lab
    data["_rank"] = (*ctx["rank"], float(order))
    data["_layout"] = probs


_AREAS = (None, [])


def areas() -> list[dict]:
    """Subject areas from labs/areas.yaml, in order: [{id, title, color?, note?}]. Data, not code,
    so a new subject (Linux, automation, ...) is a new entry there."""
    global _AREAS
    f = LABS_DIR / "areas.yaml"
    try:
        m = f.stat().st_mtime_ns
    except OSError:
        return [{"id": "networking", "title": "Networking"}]
    if _AREAS[0] != (f, m):
        _AREAS = ((f, m), [a for a in (_yaml(f).get("areas") or []) if isinstance(a, dict) and a.get("id")])
    return _AREAS[1]


MY_PACK = "my"   # where the lab builder and `labctl new <slug>` put your own labs: packs/my/01-labs/NN-<slug>


def ensure_my_pack() -> Path:
    mod = PACKS_DIR / MY_PACK / "01-labs"
    mod.mkdir(parents=True, exist_ok=True)
    if not (PACKS_DIR / MY_PACK / "pack.yaml").exists():
        (PACKS_DIR / MY_PACK / "pack.yaml").write_text("id: my\ntitle: My labs\n")
    if not (mod / "module.yaml").exists():
        (mod / "module.yaml").write_text('title: "My labs"\ntrack: ""   # ids are my.<slug>\n')
    return mod


def new_lab_dir(where: str) -> Path:
    """The folder for a new lab. `<slug>`: your own lab, in the my pack. `<module>/<slug>`: a course lab
    under labs/ (the module must exist). `<module>/<series>/<slug>`: a step in an existing series, or with
    series=True the folder of a new series (`<module>/<series>`). A listed parent (`labs:` / `steps:`)
    gets a folder named <slug> (call register_new_lab once lab.yaml or series.yaml is written); one still
    on folder numbers gets the next free NN-<slug> (or the NN- given)."""
    parts = where.strip("/").split("/")
    series = None
    if len(parts) == 3:
        series, parts = parts[1], [parts[0], parts[2]]
    if len(parts) == 1:
        mod, leaf = ensure_my_pack(), parts[0]
    elif len(parts) == 2:
        mod, leaf = LABS_DIR / parts[0], parts[1]
        if not (mod / "module.yaml").is_file():
            hit = [m for m, info in _module_index().items() if not info["pack"] and parts[0] in info["aliases"]]
            if hit:
                mod = _module_index()[hit[0]]["dir"]
            else:
                raise LabError(f"no module {parts[0]} (labs/<module>/module.yaml)")
    else:
        raise LabError("use <slug> for your own lab, <module>/<slug> for a course lab, or "
                       "<module>/<series>/<slug> for a series step")
    listf, key = mod / "module.yaml", "labs"
    if series is not None:
        sd = next((d for d in mod.iterdir() if d.is_dir() and _slug(d.name) == _slug(series)), None)
        if sd is None or not (sd / "series.yaml").is_file():
            raise LabError(f"no series {series} in {mod.name} ({mod.name}/{series}/series.yaml); "
                           f"make one with labctl new {mod.name}/{series}/<first-step> --series")
        mod, listf, key = sd, sd / "series.yaml", "steps"
    m = NUM_DIR.match(leaf)
    slug = m.group(2) if m else leaf
    if not SLUG.match(slug):
        raise LabError(f"'{slug}': use lowercase letters, digits and single dashes")
    taken = {_slug(d.name): d for d in mod.iterdir() if d.is_dir() and not d.name.startswith((".", "_"))}
    if slug in taken:
        raise LabError(f"{taken[slug]} already exists")
    if key in _yaml(listf):   # a listed parent, even with no entries yet (#1012)
        return mod / slug
    if m:
        path = mod / leaf
        if path.exists() or any(d.name.startswith(leaf[:3]) for d in taken.values()):
            raise LabError(f"position {leaf[:2]} is taken in {mod.name}")
        return path
    nums = [int(d.name[:2]) for d in taken.values() if NUM_DIR.match(d.name)]
    return mod / f"{(max(nums) + 1 if nums else 1):02d}-{slug}"


def add_uid_text(f: Path) -> str:
    """Give a lab.yaml, series.yaml or module.yaml a `uid:` if it has none, as text (comments stay):
    after its title: line, else first. Returns the uid."""
    text = f.read_text()
    have = re.search(r"^uid:\s*([0-9A-Za-z]{26})\s*(?:#.*)?$", text, re.M)
    if have:
        return have.group(1).upper()
    uid = new_uid()
    lines = text.splitlines(keepends=True)
    at = next((i + 1 for i, ln in enumerate(lines) if re.match(r"title:", ln)), 0)
    while at < len(lines) and at and lines[at][:1] in (" ", "\t") and lines[at].strip():   # a folded title
        at += 1
    if at and lines and not lines[at - 1].endswith("\n"):
        lines[at - 1] += "\n"
    lines.insert(at, f"uid: {uid}\n")
    f.write_text("".join(lines))
    return uid


def list_append_text(f: Path, key: str, entry: str, before: str | None = None) -> None:
    """Add one entry to a block list (`key:` then `  - x` lines) in a yaml file, as text, at the end
    or before the entry `before`. Writes `key:` at the end of the file when it has none."""
    lines = f.read_text().splitlines(keepends=True) if f.exists() else []
    if lines and not lines[-1].endswith("\n"):
        lines[-1] += "\n"
    start = next((i for i, ln in enumerate(lines) if re.match(rf"{re.escape(key)}:\s*(#.*)?$", ln)), None)
    if start is None:
        flow = next((i for i, ln in enumerate(lines) if re.match(rf"{re.escape(key)}:\s*\[", ln)), None)
        if flow is not None:
            raise LabError(f"{f}: write '{key}:' as a block list (one '- name' per line) to add to it")
        lines += [f"{key}:\n", f"  - {entry}\n"]
        f.write_text("".join(lines))
        return
    i, last, ind = start + 1, start, "  "
    while i < len(lines):
        m = re.match(r"(\s*)- +([^#\s]+)", lines[i])
        if m:
            ind, last = m.group(1), i
            if before and m.group(2) == before:
                lines.insert(i, f"{ind}- {entry}\n")
                f.write_text("".join(lines))
                return
        elif lines[i].strip() and not lines[i].lstrip().startswith("#"):
            break
        i += 1
    lines.insert(last + 1, f"{ind}- {entry}\n")
    f.write_text("".join(lines))


def register_new_lab(path: Path) -> None:
    """After a new lab's lab.yaml (a new series: its series.yaml) is written: give it a uid and, in a
    listed module or series, its list line."""
    add_uid_text(path / ("series.yaml" if (path / "series.yaml").is_file() else "lab.yaml"))
    for fname, key in (("module.yaml", "labs"), ("series.yaml", "steps")):
        f = path.parent / fname
        if not f.is_file():
            continue
        y = _yaml(f)
        if key in y and path.name not in [str(x) for x in (y[key] or [])]:   # empty `labs:` too (#1012)
            list_append_text(f, key, path.name)
        break


def load_lab(path: Path) -> Lab:
    if (path.parent / "series.yaml").exists():          # a lab inside a series needs the series around it
        return next(l for l in load_series(path.parent) if l.path == path)
    data = _read_mapping(path / "lab.yaml")
    _clab_source(data, path)
    ctx = tree_context(path)
    if ctx:
        _derive(data, path, ctx)
    else:
        data.setdefault("id", path.name)
    return load_lab_data(path, data)


def _clab_source(data: dict, d: Path) -> None:
    """A lab (or series) whose topology is a committed <id>.clab.yml (clabsrc.py): read it from there."""
    if "topology" in data:
        return
    from . import clabsrc
    f = clabsrc.find(d)
    if f:
        data["topology"] = clabsrc.topology(f)
        data["_clab"] = str(f)


def _raw_topology_keys(lab: Lab) -> dict:
    """The lab's own lab.yaml (a series: its series.yaml), as written, for the keys it sets itself."""
    f = (lab.series["path"] / "series.yaml") if lab.series else (lab.path / "lab.yaml")
    try:
        return _read_mapping(f)
    except Exception:
        return {}


DEFENSE_ALIASES = {"role": ("attacker", "tester"), "key": ("attack", "defense_test")}   # old names (#1503)


def _defense_aliases(data: dict, nodes: dict) -> None:
    """The security track's old names still load (#1503): role: attacker is role: tester, and a test's
    or check's attack: is its defense_test: (WORKBOOK_ICD §8.10)."""
    old_role, new_role = DEFENSE_ALIASES["role"]
    for spec in nodes.values():
        if spec.get("role") == old_role:
            spec["role"] = new_role
    old_key, new_key = DEFENSE_ALIASES["key"]
    for e in [*(data.get("tests") or []), *(data.get("checks") or [])]:
        if isinstance(e, dict) and old_key in e and new_key not in e:
            e[new_key] = e.pop(old_key)


def load_lab_data(path: Path, data: dict) -> Lab:
    topo = data.get("topology") or {}
    defaults = topo.get("defaults", {})
    nodes = {}
    for name, spec in (topo.get("nodes") or {}).items():
        spec = {**defaults, **(spec or {})}
        spec.setdefault("kind", "frr")
        nodes[name] = spec
    links = [_parse_link(l) for l in topo.get("links") or []]
    _defense_aliases(data, nodes)
    return Lab(path=path, data=data, nodes=nodes, links=links)


SERIES_NEXT = ("continue", "redeploy")   # series.yaml next: what Next lab does to the running topology (series_goto)
SERIES_SHARED = ("module", "level", "topology", "ipam", "names", "tags", "daemons", "views", "web")   # series.yaml keys every lab inherits
VIEW_TYPES = {"path", "timeline", "control", "meters", "conditions", "runs", "streams", "tabs"}   # lab.yaml `views:` (validate)


def load_series(path: Path) -> list[Lab]:
    """A series: series.yaml holds the shared topology, configs/ the starting
    configs; each step folder (listed in `steps:`) holds one short lab. Lab N starts from labs 1..N-1 solved."""
    sd = _read_mapping(path / "series.yaml")
    _clab_source(sd, path)
    ctx = tree_context(path)
    if ctx:
        _derive(sd, path, ctx)
    sid = sd.get("id", path.name)
    dirs = children(path)[0]
    labs = []
    for step, d in enumerate(dirs, 1):
        own = _read_mapping(d / "lab.yaml")
        data = {k: sd[k] for k in (*SERIES_SHARED, "_clab") if k in sd}
        if ctx:
            _derive(own, d, ctx, parent=(sid, sd["order"]))
            own["_layout"] = sd["_layout"] + own["_layout"]
        data.update(own)
        data["tests"] = (sd.get("tests") or []) + (own.get("tests") or [])
        data.setdefault("id", f"{sid}-{d.name}")
        if not ctx:
            data["order"] = sd.get("order", 99) + step / 100
        lab = load_lab_data(d, data)
        lab.series = {"id": sid, "title": sd.get("title", sid), "path": path, "step": step, "uid": sd.get("uid"),
                      "next": sd.get("next", "continue")}
        labs.append(lab)
    for lab in labs:
        lab.series["labs"] = [l.id for l in labs]
    return labs


BROKEN: dict[str, str] = {}   # lab dir (relative to labs/) -> why its lab.yaml did not load, from the last all_labs()


def load_error(e: Exception, fname: str = "lab.yaml") -> str:
    """One line saying why a lab file did not load, with the file, line and column for a YAML error (#17)."""
    mark = getattr(e, "problem_mark", None)
    if isinstance(e, yaml.YAMLError) and mark is not None:
        what = getattr(e, "problem", None) or str(e).splitlines()[0]
        return f"{fname} line {mark.line + 1}, column {mark.column + 1}: {what}"
    return str(e).splitlines()[0] if str(e) else type(e).__name__


def broken_note(ref: str = "") -> str:
    """The lab files that don't load and might be the one asked for (all of them without a ref)."""
    def slug(name): return re.sub(r"^\d+-", "", name)
    hits = {k: v for k, v in BROKEN.items()
            if not ref or any(slug(part) and slug(part) in ref for part in Path(k).parts[1:])}
    return "; ".join(f"labs/{k}: {v}" for k, v in sorted(hits.items()))


_LABS: dict = {"key": None}
_LABS_LOCK = threading.RLock()   # one rebuild at a time: parallel requests each reloading 700 labs swamp a busy machine


def _fingerprint() -> tuple:
    """Every lab, series, module and pack yaml with its size and mtime: changes whenever a lab is
    added, edited, moved or deleted, and costs a few hundred stat calls instead of parsing them all."""
    out = []
    for root in [LABS_DIR, *pack_dirs()]:
        for dp, dns, fns in os.walk(root):
            dns[:] = sorted(d for d in dns if d not in ("configs", "solution") and not d.startswith("."))
            for f in sorted(fns):
                if f.endswith(".yaml"):
                    st = os.stat(os.path.join(dp, f))
                    out.append((dp, f, st.st_mtime_ns, st.st_size))
    return tuple(out)


_SCAN = threading.local()   # one_scan(): this thread's open blocks and the fingerprint they share


@contextlib.contextmanager
def one_scan():
    """Inside this block a thread checks the lab files on disk once: all_labs() reuses the first
    fingerprint it takes. For one request that looks up hundreds of keys, such as a learner's progress:
    each check is a few hundred stat calls, 0.5 s on the VM's shared folder, so a learner with 400 lab
    records waited minutes for the labs list (Gitea #1349). Blocks nest; the outermost one ends it."""
    _SCAN.depth = getattr(_SCAN, "depth", 0) + 1
    try:
        yield
    finally:
        _SCAN.depth -= 1
        if not _SCAN.depth:
            _SCAN.key = None


def all_labs(include_off: bool = False) -> list[Lab]:
    """Every lab that loads, cached until a lab file changes on disk (the UI asks many times a second).
    Labs that need a kind this install leaves out (kinds_off) are dropped unless include_off: validate
    and the builder's id check still see them, learners and test runs don't."""
    key = getattr(_SCAN, "key", None) if getattr(_SCAN, "depth", 0) else None
    if key is None:
        key = _fingerprint()
        if getattr(_SCAN, "depth", 0):
            _SCAN.key = key
    with _LABS_LOCK:
        if _LABS["key"] != key:
            labs = _load_all()
            _LABS.update(key=key, labs=labs, broken=dict(BROKEN), dups=dict(DUPLICATES))
        BROKEN.clear(); BROKEN.update(_LABS["broken"])
        DUPLICATES.clear(); DUPLICATES.update(_LABS["dups"])
        labs = list(_LABS["labs"])
    return labs if include_off or not kinds_off() else [l for l in labs if not kinds_missing(l)]


def _load_all() -> list[Lab]:
    """Every lab that loads. A lab.yaml that is mid-edit or broken is skipped (and noted in BROKEN)
    so one bad lab does not take down the list, the UI, or commands on other labs. Layout problems
    that belong to no single lab (a list naming a missing folder, a uid used twice) go in LAYOUT."""
    labs = []
    BROKEN.clear()
    DUPLICATES.clear()
    LAYOUT.clear()
    def rel(d):
        try:
            return str(d.relative_to(LABS_DIR))
        except ValueError:
            return str(d)
    items = [d for d in sorted(LABS_DIR.iterdir()) if d.is_dir() and not d.name.startswith((".", "_"))
             and not (d / "module.yaml").is_file() and ((d / "lab.yaml").is_file() or (d / "series.yaml").is_file())]   # legacy flat
    for root in [LABS_DIR, *pack_dirs()]:
        if root != LABS_DIR:
            _, _, probs = children(root)
            if probs:
                LAYOUT.setdefault(rel(root), []).extend(probs)
        for mod in sorted(d for d in root.iterdir() if (d / "module.yaml").is_file()):
            dirs, _, probs = children(mod)
            if probs:
                LAYOUT.setdefault(rel(mod), []).extend(probs)
            items += dirs
            for d in dirs:
                if (d / "series.yaml").is_file():
                    _, _, sp = children(d)
                    if sp:
                        LAYOUT.setdefault(rel(d), []).extend(sp)
    for d in items:
        try:
            if (d / "series.yaml").is_file():
                labs += load_series(d)
            elif (d / "lab.yaml").is_file():
                labs.append(load_lab(d))
        except Exception as e:   # YAML errors, bad links, wrong types
            BROKEN[rel(d)] = load_error(e, "series.yaml" if (d / "series.yaml").is_file() else "lab.yaml")
    _index(labs, LAYOUT)
    return sorted(labs, key=sort_key)


DUPLICATES: dict[str, list[Path]] = {}   # id or alias -> the folders that both claim it, from the last all_labs()
LAYOUT: dict[str, list[str]] = {}       # folder (relative to labs/) -> layout problems no single lab owns
_IDX: dict = {"uids": {}, "names": {}, "modules": {}}


def _index(labs: list[Lab], layout: dict) -> None:
    """Uids, FRR version pointers, progress keys and the module table, from the labs just loaded."""
    uids: dict[str, Lab] = {}
    owners: dict[str, str] = {}   # uid -> where it is used (a lab, series or module), to find duplicates
    def claim(uid, where):
        if not uid:
            return
        u = str(uid).upper()
        if u in owners and owners[u] != where:
            layout.setdefault(where, []).append(f"uid {u} is also used by {owners[u]}; a copy needs a new uid")
        owners.setdefault(u, where)
    for l in labs:
        if l.data.get("uid"):
            u = str(l.data["uid"]).upper()
            l.data["uid"] = u
            claim(u, str(l.path))
            uids.setdefault(u, l)
        if l.series and l.series.get("uid") and l.series["step"] == 1:
            claim(l.series["uid"], str(l.series["path"]))
    by_id = {l.id: l for l in labs}
    for l in labs:   # an FRR version points at its original: by uid when written, else by its name
        if not l.data.get("variant"):
            continue
        vu = l.data.get("_variant_uid")
        orig = uids.get(vu) if vu else by_id.get(l.data.get("variant_of"))
        if vu and not orig:
            l.data["_layout"].append(f"variant_of {vu} names no lab")
        if orig:
            l.data["variant_of"] = orig.id
            orig.data["frr_version"] = l.id
            l.data["_pkey"] = orig.data.get("uid") or orig.id
        else:   # an FRR-only lab with no original: before ADR-0017 its progress sat under the stripped name
            l.data["_pkey"] = l.data.get("uid") or l.data.get("variant_of") or l.id
    for l in labs:
        l.data.setdefault("_pkey", l.data.get("uid") or l.id)
    seen: dict[str, Path] = {}
    names: dict[str, Lab] = {}
    for l in labs:
        for name in [l.id, *(l.data.get("aliases") or [])]:
            if name in seen and seen[name] != l.path:
                DUPLICATES[name] = [seen[name], l.path]
            seen.setdefault(name, l.path)
            names.setdefault(name, l)
    for l in labs:   # the old progress key of an FRR-only lab (its name without -frr) finds it too
        if l.data.get("variant") and l.data.get("variant_of") and l.data["variant_of"] not in names:
            names[l.data["variant_of"]] = l
    mods: dict[str, dict] = {}
    for l in labs:
        k = l.data.get("module")
        if not k or k in mods:
            continue
        ctx = tree_context(l.path) or {}
        mdir = ctx.get("module_dir")
        mods[k] = {"key": k, "uid": (str(ctx["module_uid"]).upper() if ctx.get("module_uid") else None),
                   "aliases": ctx.get("module_aliases") or [], "title": ctx.get("module_title"),
                   "dir": mdir, "pack": ctx.get("pack"), "area": l.data.get("area"), "track": ctx.get("track")}
    for k, m in mods.items():   # module uids and keys: one owner each
        if m["dir"] is not None:
            u = _yaml(m["dir"] / "module.yaml").get("uid")
            where = str(m["dir"])
            if u is not None and not is_uid(str(u)):
                layout.setdefault(where, []).append(f"module.yaml: uid '{u}' is not a ULID")
            claim(u, where)
            for v in m["dir"].parent.glob(f"{m['dir'].name}-*/module.yaml"):   # its FRR versions' own uids
                claim(_yaml(v).get("uid"), str(v.parent))
        for a in m["aliases"]:
            if a in mods and a != k:
                layout.setdefault(str(m["dir"]), []).append(f"module alias '{a}' is another module's name")
    lists = _area_lists()
    if lists:   # every course module in exactly one area (FRR versions sit with their original)
        where: dict[str, str] = {}
        for a in lists:
            for name in a["modules"]:
                name = str(name)
                if name in where:
                    layout.setdefault("areas.yaml", []).append(f"module '{name}' is listed in {where[name]} and {a['id']}")
                where.setdefault(name, a["id"])
                if not (LABS_DIR / name / "module.yaml").is_file():
                    layout.setdefault("areas.yaml", []).append(f"area {a['id']}: no module folder '{name}'")
        for d in sorted(LABS_DIR.iterdir()):
            mf = d / "module.yaml"
            if not mf.is_file() or d.name in where:
                continue
            sfx = _yaml(mf).get("id_suffix")
            if sfx and d.name.removesuffix(f"-{str(sfx).strip('-')}") in where:
                continue
            layout.setdefault(rel_labs(d), []).append("module is in no area's 'modules:' list in labs/areas.yaml")
            if NUM_DIR.match(d.name):
                layout[rel_labs(d)].append(f"folder '{d.name}' still has its number; {MIGRATE}")
        for d in sorted(LABS_DIR.iterdir()):   # listed layout: module uids are required
            mf = d / "module.yaml"
            if mf.is_file() and _yaml(mf).get("uid") is None:
                layout.setdefault(rel_labs(d), []).append(f"module.yaml: no 'uid:'; {MIGRATE}")
    from . import prereqs   # requires: and after:, resolved for the UI, checked for targets and cycles (#1478)
    prereqs.check(labs, mods, names, layout, rel_labs)
    _IDX.update(uids=uids, names=names, modules=mods, rev=None)


def rel_labs(d: Path) -> str:
    try:
        return str(d.relative_to(LABS_DIR))
    except ValueError:
        return str(d)


def _module_index() -> dict[str, dict]:
    """{module key: {key, uid, aliases, title, dir, pack, area, track}} for every module with a lab."""
    all_labs(include_off=True)
    return _IDX["modules"]


def find_module(ref: str) -> dict | None:
    """A module by its key, a module alias (06-ospf), or its uid."""
    mods = _module_index()
    if ref in mods:
        return mods[ref]
    up = str(ref).upper()
    return next((m for m in mods.values() if ref in m["aliases"] or (m["uid"] and m["uid"] == up)), None)


def module_progress_key(ref: str) -> str:
    """The key a module's check-in result is kept under: its uid, else its key (before ADR-0017)."""
    m = find_module(ref)
    return (m["uid"] or m["key"]) if m else ref


def sort_key(l: Lab) -> tuple:
    # a flat legacy lab (before ADR-0013) has no rank: it lists first, as it always has
    rank = l.data.get("_rank") or (-1, 0, str(l.data.get("module", "")), 0, 0, float(l.data.get("order", 99)))
    return (*rank, l.id)


def progress_key(ref: str) -> str:
    """The key a lab's progress is kept under (ADR-0017): its uid; an FRR version shares its
    original's (user, 2026-11-27). Labs without a uid yet use their name. Unknown refs stay as they are."""
    all_labs(include_off=True)
    if is_uid(ref) and ref.upper() in _IDX["uids"]:
        return _IDX["uids"][ref.upper()].data["_pkey"]
    l = _IDX["names"].get(ref)
    return l.data["_pkey"] if l else ref


progress_id = progress_key   # the name before ADR-0017


def progress_name(key: str) -> str:
    """The readable id the page keys a progress record by, from its progress key: the original's id
    (an FRR-only lab: its name without the suffix, as the page's pkey() does). Unknown keys stay."""
    all_labs(include_off=True)
    rev = _IDX.get("rev")
    if rev is None:
        rev = {}
        for l in _IDX["names"].values():
            k = l.data.get("_pkey")
            if not l.data.get("variant"):
                rev[k] = l.id
            elif k not in rev and not (l.data.get("variant_of") in _IDX["names"]
                                       and not _IDX["names"][l.data["variant_of"]].data.get("variant")):
                rev[k] = l.data.get("variant_of") or l.id
        _IDX["rev"] = rev
    return rev.get(key, key)


LAB_REF = re.compile(r"^[A-Za-z0-9][\w.-]{0,80}$")   # an id or id prefix: never a path


def find_lab(ref: str) -> Lab:
    if not LAB_REF.match(ref) or ".." in ref:
        raise LabError(f"bad lab id '{ref}'")
    if (LABS_DIR / ref / "lab.yaml").exists():   # exact id: load just that lab, its own errors surface
        return _usable(load_lab(LABS_DIR / ref))
    off = [l for l in all_labs(include_off=True) if kinds_missing(l)] if kinds_off() else []
    left_out = [l for l in off if l.id == ref or ref in (l.data.get("aliases") or [])]
    if left_out:      # an exact id wins over a prefix of its FRR version (ospf-adjacencies-hellos-frr)
        return _usable(left_out[0])
    lab = _find(ref, all_labs())
    if lab is None:   # not among the labs this install runs: say why if it's one of the left-out ones
        lab = _find(ref, [l for l in all_labs(include_off=True) if kinds_missing(l)])
        if lab is None:
            note = broken_note(ref)
            raise LabError(f"no lab matches '{ref}'" + (f"; a lab file that might be it doesn't load: {note}"
                                                          if note else " (try: labctl list)"))
    return _usable(lab)


def _usable(lab: Lab) -> Lab:
    missing = kinds_missing(lab)
    if missing:
        alt = f"; its FRR version is {lab.data['frr_version']}" if lab.data.get("frr_version") else ""
        raise LabError(f"{lab.id} needs {', '.join(missing)}, which this install leaves out "
                       f"({kinds_back(missing)}){alt}")
    return lab


def _find(ref: str, labs: list[Lab]) -> Lab | None:
    if is_uid(ref):   # a uid (ADR-0017) is tried before names
        hit = [l for l in labs if l.data.get("uid") == ref.upper()]
        if hit:
            return hit[0]
    exact = [l for l in labs if l.id == ref] or [l for l in labs if ref in (l.data.get("aliases") or [])]
    if exact:
        return exact[0]
    series = [l for l in labs if l.series and l.series["id"] == ref]   # a running topology's name
    if series:   # the step it is at while it runs (solve, check... act on that step), else its first lab
        return current_lab(series[0]) if which("docker") and topo_up(series[0]) else series[0]
    hits = [l for l in labs if any(n.startswith(ref) for n in [l.id, *(l.data.get("aliases") or [])])]
    if len(hits) == 1:
        return hits[0]
    if not hits:
        return None
    raise LabError(f"'{ref}' is ambiguous: {', '.join(l.id for l in hits)}")


# ---------------------------------------------------------------- validation

def validate_video(lab: Lab) -> list[str]:
    """`video:` (a big lab's narrated video, the viewer's ?video=1): `chapters`, each `{flows: [ids], title?}`,
    one video per chapter (record-lab.mjs --viewer --part N), its flows played in order."""
    v = lab.data.get("video")
    if v is None:
        return []
    if not isinstance(v, dict) or set(v) - {"chapters"} or not isinstance(v.get("chapters"), list) or not v["chapters"]:
        return ["video: takes `chapters:`, a list of {flows: [flow ids], title}"]
    ids = {f.get("id"): f for f in lab.data.get("flows") or [] if isinstance(f, dict)}
    errs = []
    for i, c in enumerate(v["chapters"], 1):
        if not isinstance(c, dict) or set(c) - {"flows", "title"} or not isinstance(c.get("flows"), list) or not c["flows"]:
            errs.append(f"video chapter {i}: takes flows (a list of flow ids) and an optional title")
            continue
        for fid in c["flows"]:
            f = ids.get(fid)
            if not f:
                errs.append(f"video chapter {i}: no flow '{fid}'")
                continue
            silent = [str(k) for k, h in enumerate(f.get("hops") or [], 1) if not (h or {}).get("say")]
            if silent:
                errs.append(f"video chapter {i}: flow '{fid}' hop(s) {', '.join(silent)} have no say: (the video narrates every hop)")
            if not (f.get("about") or {}).get("watching") or not (f.get("about") or {}).get("watch_for"):
                errs.append(f"video chapter {i}: flow '{fid}' needs about.watching and about.watch_for (its first and last cards)")
    return errs


def validate(lab: Lab) -> list[str]:
    errs = []
    d = lab.data
    known = kinds()
    for key in ("title", "module", "objectives"):
        if key not in d:
            errs.append(f"missing '{key}'")
    if d.get("level") and d["level"] not in LEVELS:
        errs.append(f"level must be one of {LEVELS}")
    if d.get("after") and not (find_module(str(d["after"])) or (LABS_DIR / str(d["after"]) / "module.yaml").is_file()):
        errs.append(f"module.yaml: after '{d['after']}' is not a course module (labs/<name>)")
    if "_layout" in d:   # course tree (ADR-0013): id, module and order come from the folders
        errs += d["_layout"]
        for name in [lab.id, *(d.get("aliases") or [])]:
            if name in DUPLICATES:
                errs.append(f"'{name}' is claimed by more than one lab: {', '.join(str(p) for p in DUPLICATES[name])}")
    else:
        want = f"{lab.series['id']}-{lab.path.name}" if lab.series else lab.path.name
        if lab.id != want:
            errs.append(f"id '{lab.id}' must be '{want}' (from its directory name)")
        if lab.series and lab.series["id"] != lab.series["path"].name:
            errs.append(f"series id '{lab.series['id']}' must match directory name '{lab.series['path'].name}'")
    if lab.series and lab.series.get("next") not in SERIES_NEXT:
        errs.append(f"series.yaml next: '{lab.series.get('next')}' must be one of {', '.join(SERIES_NEXT)}")
    if lab.reading:
        return errs + validate_reading(lab)
    from . import traffic   # crafted flows (ADR-0015): caps and fields
    errs += traffic.validate(lab)
    errs += troubleshooting_lint(lab)
    # the viewer's views for this lab, beside the hop path (user, 2026-12-06): `timeline: tcp` keeps whole
    # TCP connections for the ladder, `timeline: arp` (or another protocol with a ladder, labctl/pyite/decoders/) draws that protocol's
    # exchanges from the control-plane ring (D-ladder, Dec 8); control and meters are planned
    for v in d.get("views") or []:
        kind = next(iter(v)) if isinstance(v, dict) and len(v) == 1 else v if isinstance(v, str) else None
        if kind not in VIEW_TYPES:
            errs.append(f"views: unknown view {v!r} (use {', '.join(sorted(VIEW_TYPES))})")
        elif kind == "timeline" and isinstance(v, dict):
            # `tcp` is the TCP ladder (conversations.py); the others are exchange ladders (exchanges.py)
            from . import decoders   # every protocol whose descriptor has a ladder
            ok = ("tcp", *decoders.ladders())
            w = v[kind]
            for p in (w if isinstance(w, list) else [w]):
                if p not in ok and p is not None:
                    errs.append(f"views: timeline takes {', '.join(ok)} (or a list of them), not {p!r}")
            if isinstance(w, list) and "tcp" in w and len(w) > 1:
                errs.append("views: timeline: tcp is a ladder of its own; list it alone")
            if w not in ("tcp", None) and is_troubleshooting(lab):
                errs.append("views: a troubleshooting lab gets no exchange ladder (it would show the fault)")
        elif kind == "streams":
            # syslog and IPFIX/NetFlow counters and charts (streams.py), a tab beside any exchange ladder
            from . import decoders
            ok = list(decoders.streams())
            w = v[kind] if isinstance(v, dict) else None
            ps = w if isinstance(w, list) else [w]
            for p in ps:
                if p not in ok:
                    errs.append(f"views: streams takes {', '.join(ok)} (or a list of them), not {p!r}")
            from . import history
            if history.tcp_timeline(lab) or "runs" in history.view_kinds(lab):
                errs.append("views: streams shares the Experiments tab with exchange ladders only, "
                            "not with timeline: tcp or runs")
    from . import tabs   # provider tabs (ADR-0020): `views: - tabs: [cloud-path, …]`
    errs += tabs.validate(lab)
    errs += validate_video(lab)
    from . import conditions   # the network conditions panel (opt-in): its links and run command
    errs += conditions.validate(lab)
    from . import levers   # the Runs tab's levers and measured runs (opt-in): commands, ranges, classes
    errs += levers.validate(lab)
    from . import webproxy   # the lab's web pages (`web:`): declared nodes and ports, workbook web: links
    errs += webproxy.validate(lab)
    from . import names   # `names: off` (#865)
    errs += names.validate(lab)
    from . import radios   # simulated Wi-Fi radios (`radios:`, `radio_init:`; ADR-0018)
    errs += radios.errors(lab.nodes)
    for n, spec in lab.nodes.items():
        ri = spec.get("radio_init")
        if ri and ("/" in str(ri) or not (lab.cfg_dir / str(ri)).is_file()):
            errs.append(f"node {n}: radio_init must be a file in configs/ (configs/{ri} not found)")
    if d.get("type", "lab") != "lab":
        errs.append(f"type must be 'lab' or 'reading', not '{d.get('type')}'")
    if not lab.nodes:
        errs.append("topology has no nodes")
    curriculum = LABS_DIR in lab.path.parents   # packs and labs elsewhere may still keep a lab.yaml topology
    if curriculum and "topology" in _raw_topology_keys(lab):
        errs.append(f"the topology lives in the lab's .clab.yml, not in {'series' if lab.series else 'lab'}.yaml "
                    f"(ADR-0016; move it with: labctl clab {lab.id} --migrate)")
    elif curriculum and not lab.clab_source and lab.nodes:
        errs.append("no <id>.clab.yml next to lab.yaml (a series: next to series.yaml)")
    elif curriculum and lab.nodes and (not lab.series or lab.series["step"] == 1):   # a series' file once, on its first lab
        from . import clabsrc
        stale = clabsrc.drift(lab)
        if stale:
            errs.append(f"{lab.clab_source.name} isn't what labctl writes for this lab ({stale[0]}"
                        f"{f'; {len(stale) - 1} more' if len(stale) > 1 else ''}): write it again with "
                        f"labctl clab {lab.id} --write")
    for name, spec in lab.nodes.items():
        if spec["kind"] not in known:
            errs.append(f"node {name}: unknown kind '{spec['kind']}' (known: {', '.join(known)})")
        cfg = spec.get("config")
        if cfg and not (lab.cfg_dir / cfg).exists():
            errs.append(f"node {name}: config file configs/{cfg} not found")
        init = spec.get("init")
        if init and spec["kind"] == "host":
            errs.append(f"node {name}: init is for non-host nodes; a host's config is already its init script")
        elif init and ("/" in str(init) or str(init).startswith(".")):
            errs.append(f"node {name}: init must be a file name in configs/, not a path")
        elif init and not (lab.cfg_dir / init).exists():
            errs.append(f"node {name}: init script configs/{init} not found")
        if "role" in spec and (spec["role"] != "tester" or spec["kind"] != "host"):
            errs.append(f"node {name}: role can only be 'tester', on a host node")
    for where, v in [("daemons", d.get("daemons")), *((f"node {n}: daemons", s.get("daemons")) for n, s in lab.nodes.items())]:
        if v is not None and v not in ("all", "auto") and not (isinstance(v, list) and set(v) <= set(frr_daemon_names())):
            errs.append(f"{where} must be all, auto or a list of {', '.join(frr_daemon_names())} (#61, #347)")
    used = set()
    for l in lab.links:
        for n, i in ((l.a, l.a_if), (l.b, l.b_if)):
            if n not in lab.nodes:
                errs.append(f"link {l.id}: unknown node '{n}'")
            if (n, i) in used:
                errs.append(f"link {l.id}: interface {n}:{i} used twice")
            used.add((n, i))
    defense_tests = {t.get("name") for t in d.get("tests") or [] if t.get("defense_test")}
    for i, c in enumerate(d.get("checks") or []):
        if c.get("node") not in lab.nodes:
            errs.append(f"check #{i+1} '{c.get('name')}': unknown node '{c.get('node')}'")
        if not any(k in c for k in ("contains", "not_contains", "regex", "jq")):
            errs.append(f"check #{i+1} '{c.get('name')}': needs contains/not_contains/regex/jq")
        rx = str(c.get("regex") or "")
        if "(?!" in rx and re.match(r"(\(\?\w+\))?\^\(\?", rx):
            # checks match with re.M, so ^ also matches at every line start: "X present, Y absent" then
            # passes from any line after Y (Gitea #26). Anchor whole-output lookaheads with \A.
            errs.append(f"check #{i+1} '{c.get('name')}': regex starts with ^ and has a negative lookahead; "
                        "use \\A (checks match line by line, so ^ lets it pass from any line after the bad one)")
        if "defense_test" in c and c["defense_test"] not in defense_tests:
            errs.append(f"check #{i+1} '{c.get('name')}': defense_test '{c['defense_test']}' is not a test with "
                        "defense_test: true")
        if "pause" in c and not (isinstance(c["pause"], (int, float)) and 0 <= c["pause"] <= 30):
            errs.append(f"check #{i+1} '{c.get('name')}': pause is 0 to 30 seconds")
        if "wait" in c and not (isinstance(c["wait"], (int, float)) and not isinstance(c["wait"], bool)
                                and 0 <= c["wait"] <= CHECK_WAIT_MAX):
            errs.append(f"check #{i+1} '{c.get('name')}': wait is 0 to {CHECK_WAIT_MAX} seconds")
    for i, t in enumerate(d.get("tests") or []):
        if t.get("node") not in lab.nodes or not t.get("cmd") or not t.get("name"):
            errs.append(f"test #{i+1}: needs name, cmd and a valid node")
        elif t.get("defense_test") and lab.nodes[t["node"]].get("role") != "tester":
            errs.append(f"test #{i+1} '{t['name']}': a defense test runs on a node with role: tester")
        rec = t.get("record")
        if rec is not None and not re.fullmatch(r"\d+\s*[sm]?", str(rec)):
            errs.append(f"test #{i+1}: record must be a duration like 90s or 2m (ICD §8.7)")
        elif rec is not None and int(re.match(r"\d+", str(rec)).group()) * (60 if str(rec).strip().endswith("m") else 1) > 600:
            errs.append(f"test #{i+1}: record is at most 10m (ICD §8.7)")
    sol = lab.path / "solution"
    if sol.is_dir():
        flat = [f for f in sol.iterdir() if f.is_file() and not f.name.startswith(".")]
        tasks = solution_tasks(lab)
        if flat and tasks:
            errs.append("solution/: use per-node files or task<N>/ folders, not both")
        for d in (x for x in sol.iterdir() if x.is_dir() and not TASK_DIR.fullmatch(x.name)):
            errs.append(f"solution/{d.name}/: folders must be named task1, task2, …")
        readme_tasks = {int(n) for n in re.findall(r"\*\*Task (\d+)\.\*\*", (lab.path / "README.md").read_text())} \
            if (lab.path / "README.md").exists() else set()
        for n, files in tasks.items():
            if n not in readme_tasks:
                errs.append(f"solution/task{n}/: the workbook has no **Task {n}.**")
        for f in flat + [f for files in tasks.values() for f in files]:
            if f.stem not in lab.nodes:
                errs.append(f"solution/{f.relative_to(sol)}: no node named '{f.stem}'")
    for kind in ("checks", "tests"):
        for c in d.get(kind) or []:
            if "ecmp" in c and not isinstance(c["ecmp"], bool):
                errs.append(f"{kind[:-1]} '{c.get('name')}': ecmp must be true or false (ICD §8.6)")
            mark = {_norm(str(c.get("cmd", "")))} if c.get("ecmp") is True else frozenset()
            errs += [f"{kind[:-1]} '{c.get('name')}': {e}" for e in traffic_errors(str(c.get("cmd", "")), max_secs=10, ecmp=mark)]
    errs += validate_workbook(lab)
    if SUMMARY_IS_ERROR:
        errs += summary_lint(lab)
    if GLOSS_FIRST_USE_IS_ERROR:   # ICD §1.2, once every lab passed it as a warning
        errs += glossary_first_use(lab)
    return errs


# Traffic budget (docs/WORKBOOK_ICD.md §8.6): labs are a learning environment on a shared VM, so every
# generator is capped. Use the least traffic that makes the mechanism visible.
MAX_RATE_BPS = 20e6      # per iperf stream
MAX_STREAMS = 4
# ECMP and aliasing demonstrations (ICD §8.6, Gitea #247): a test or check marked `ecmp: true`, and README
# blocks that run its very command, may use up to 8 streams, 40M in all. Linux hashes each TCP socket to a
# next hop at random, so with 4 flows all of them take one path in 1 run of 8; with 8 flows, 1 in 128.
MAX_ECMP_STREAMS = 8
MAX_ECMP_TOTAL_BPS = 40e6
MIN_PING_INTERVAL = 0.05  # 20 packets/s
_UNITS = {"": 1, "k": 1e3, "m": 1e6, "g": 1e9}


def _rate(v: str) -> float | None:
    m = re.fullmatch(r"([\d.]+)([kKmMgG]?)(?:/\d+)?", v)
    return float(m.group(1)) * _UNITS[m.group(2).lower()] if m else None


def _opt(argv: list[str], *names: str) -> str | None:
    for i, a in enumerate(argv):
        for n in names:
            if a == n and i + 1 < len(argv):
                return argv[i + 1]
            if n.startswith("--") and a.startswith(n + "="):
                return a.split("=", 1)[1]
            if not n.startswith("--") and a.startswith(n) and len(a) > len(n):
                return a[len(n):]
    return None


def _norm(cmd: str) -> str:
    return " ".join(cmd.split())


def ecmp_cmds(lab) -> set[str]:
    """Commands of the lab's tests and checks marked `ecmp: true` (an ECMP or aliasing demonstration)."""
    return {_norm(str(c.get("cmd", ""))) for k in ("checks", "tests") for c in lab.data.get(k) or []
            if isinstance(c, dict) and c.get("ecmp") is True}


def traffic_errors(cmd: str, max_secs: int = 60, ecmp: set[str] | frozenset = frozenset()) -> list[str]:
    """Flag traffic generators in a shell command line that exceed the traffic budget. `ecmp`: commands
    (as _norm writes them) of tests and checks marked `ecmp: true`, which may run up to 8 iperf streams."""
    errs = []
    for seg in re.split(r"[;&|\n]+|\$\(|`", cmd):
        argv = seg.replace("'", " ").replace('"', " ").split()
        while argv and (argv[0] in ("sudo", "timeout", "exec") or re.fullmatch(r"[\d.]+[smh]?", argv[0])):
            argv = argv[1:]
        if not argv:
            continue
        prog = argv[0].rsplit("/", 1)[-1]
        if prog in ("iperf", "iperf3") and _opt(argv, "-c", "--client") is not None:
            b = _opt(argv, "-b", "--bitrate", "--bandwidth")
            r = _rate(b) if b else None
            if b is None:
                errs.append(f"`{seg.strip()}`: iperf client needs an explicit -b rate (<= 20M)")
            elif r is None or r == 0 or r > MAX_RATE_BPS:
                errs.append(f"`{seg.strip()}`: -b {b} exceeds the 20M per-stream budget (0 means unlimited)")
            par = _opt(argv, "-P", "--parallel")
            demo = _norm(seg) in ecmp
            if par and par.isdigit() and int(par) > (MAX_ECMP_STREAMS if demo else MAX_STREAMS):
                errs.append(f"`{seg.strip()}`: -P {par} exceeds {MAX_ECMP_STREAMS if demo else MAX_STREAMS} streams"
                            + ("" if demo else f" ({MAX_ECMP_STREAMS} only in a test or check marked `ecmp: true`, ICD §8.6)"))
            elif demo and par and par.isdigit() and int(par) > MAX_STREAMS and r and r * int(par) > MAX_ECMP_TOTAL_BPS:
                errs.append(f"`{seg.strip()}`: {par} streams of {b} exceed 40M in all (ICD §8.6)")
            t = _opt(argv, "-t", "--time")
            if t and re.fullmatch(r"[\d.]+", t) and (float(t) == 0 or float(t) > max_secs):
                errs.append(f"`{seg.strip()}`: -t {t} exceeds {max_secs}s here")
        elif prog in ("ping", "ping6"):
            if "-f" in argv or any(re.fullmatch(r"-[a-zA-Z]*f[a-zA-Z]*", a) and not a.startswith("-I") for a in argv[1:]):
                errs.append(f"`{seg.strip()}`: flood ping (-f) is not allowed")
            i = _opt(argv, "-i")
            if i and re.fullmatch(r"[\d.]+", i) and float(i) < MIN_PING_INTERVAL:
                errs.append(f"`{seg.strip()}`: ping -i {i} is faster than 20 packets/s")
        elif prog == "hping3" and any(a in ("--flood", "--faster") for a in argv):
            errs.append(f"`{seg.strip()}`: hping3 flood modes are not allowed")
        elif prog == "nf-traffic" and len(argv) > 1 and argv[1] in ("iperf", "udp"):
            rate = argv[3] if argv[1] == "iperf" and len(argv) > 3 else argv[4] if argv[1] == "udp" and len(argv) > 4 else None
            r = _rate(rate) if rate else None
            if rate and (r is None or r > MAX_RATE_BPS):
                errs.append(f"`{seg.strip()}`: nf-traffic rate {rate} exceeds the 20M budget")
    return errs


# diagram types workbooks may use (ICD §6.3); others render but haven't been checked in the Workbook panel
MERMAID_TYPES = ("sequenceDiagram", "stateDiagram-v2", "flowchart", "block-beta", "packet-beta")
FENCE_RE = re.compile(r"^```([^\n`]*)\n(.*?)^```\s*$", re.M | re.S)


class _BlockLoader(yaml.SafeLoader):
    """Workbook blocks (show, figure, quiz, vendors, play) as strictly as the UI reads them (#689): the
    Workbook parses them with js-yaml, which refuses a block with the same key twice in one mapping, where
    PyYAML would silently keep the last one and labctl validate would pass a card the UI can't draw."""


def _no_duplicate_keys(loader, node):
    seen = {}
    for k, _ in node.value:       # before merge keys (<<) are expanded: overriding a merged key is fine
        if not isinstance(k, yaml.ScalarNode) or k.tag == "tag:yaml.org,2002:merge":
            continue
        key = loader.construct_object(k)
        if key in seen:
            raise yaml.constructor.ConstructorError(
                "while reading a mapping", node.start_mark,
                f"duplicated mapping key '{key}' (first at line {seen[key] + 1} of the block)", k.start_mark)
        seen[key] = k.start_mark.line
    return loader.construct_mapping(node, deep=True)


_BlockLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _no_duplicate_keys)


def load_block(body: str):
    """One workbook block's YAML, read as the Workbook reads it (duplicate keys are an error)."""
    return yaml.load(body, Loader=_BlockLoader)


def _line_of(text: str, offset: int) -> int:
    """The 1-based line number of a character offset (a block's ``` fence)."""
    return text.count("\n", 0, offset) + 1


# keys whose values are prose: an unquoted one with ': ' in it (as after an IPv6 '::') breaks YAML
_PROSE_KEYS = ("title", "caption", "note", "about", "simplifies", "label", "question", "text", "why", "at", "value")


def yaml_block_error(e: Exception, body: str, line0: int | None = None) -> str:
    """'not valid YAML' for a ```show / ```figure block, with where (Q67): the README.md line of the
    problem and of the block's fence, the offending line, and a hint when it is an unquoted title or
    caption whose text has a ': ' in it (IPv6 '2001:db8:: is' reads as a key)."""
    mark = getattr(e, "problem_mark", None)
    msg = getattr(e, "problem", None) or str(e).splitlines()[0]
    lines = body.splitlines()
    if mark is None or mark.line >= len(lines):
        return f"not valid YAML: {msg}" + (f" (README.md, block at line {line0})" if line0 else "")
    bad = lines[mark.line]
    where = (f"README.md line {line0 + 1 + mark.line}, in the block at line {line0}" if line0
             else f"line {mark.line + 1} of the block")
    out = f"not valid YAML at {where}: {msg}: `{bad.strip()}`"
    # the key whose unquoted value holds the ': ' YAML stopped at
    keys = [k for k in re.findall(r"(?:^|[{,\-]\s*)(\w+)\s*:\s", bad[:mark.column + 1]) if k in _PROSE_KEYS]
    if keys and "mapping values" in msg:
        k = keys[-1]
        why = "an IPv6 address's '::' followed by a space" if "::" in bad else "a ': '"
        out += f". Hint: quote the {k} ({k}: \"…\"): {why} reads as a new YAML key"
    return out


# an unquoted prose value with ' #' in it: YAML reads the rest as a comment, so the card shows half a sentence (#850)
_HASH_CUT_RE = re.compile(r"^\s*(?:-\s+)?(" + "|".join(_PROSE_KEYS) + r"):[ \t]+(?![\"'\[{|>&*!])[^\n]*?[ \t]#"
                          r"|[{,]\s*(" + "|".join(_PROSE_KEYS) + r"):[ \t]+(?![\"'\[{|>&*!])[^,}\n]*?[ \t]#")


def hash_cut_lint(text: str) -> list[str]:
    """```show and ```figure values cut at ' #' (#850): `caption: reads #!/bin/bash` is the caption
    "reads", the rest a YAML comment. Quote such a value."""
    errs = []
    for fm in FENCE_RE.finditer(text):
        if (fm.group(1).split()[:1] or [""])[0] not in ("show", "figure"):
            continue
        line0 = _line_of(text, fm.start())
        for i, line in enumerate(fm.group(2).splitlines(), 1):
            m = _HASH_CUT_RE.search(line)
            if m:
                k = m.group(1) or m.group(2)
                errs.append(f"README.md line {line0 + i}: the unquoted {k} has ' #' in it, so YAML cuts it there "
                            f"and reads the rest as a comment: `{line.strip()[:80]}`. Quote the {k} ({k}: \"…\") (ICD §6.1)")
    return errs


PIN_RE = re.compile(r"(?:^|\s)(?:on:|cli\s+)([A-Za-z0-9_-]+)")
# fences the Workbook renders without a paste button (labctl/ui/app.js NO_PASTE, plus drawn blocks)
NO_PASTE = {"show", "console", "text", "yaml", "yml", "json", "plain", "output", "mermaid", "figure", "vendors", "play"}
VENDOR_KEYS = {"ios-xe", "ios", "ios-xr", "junos", "sros", "eos"}          # ICD §5.4
PLAY_KEYS = {"say", "focus", "view", "zoom", "mark", "card", "capture", "show", "run", "highlight", "test", "solve", "link", "until", "check", "wait",
             "type_at", "label", "think"}  # ICD §6.5
PLAY_VIEWS = ("topology", "terminal", "checks", "capture", "card")


SIM_TONES = ("ok", "info", "warn", "bad", "muted")
SIM_LINK_STATES = ("up", "down", "blocked", "none")   # none: not drawn yet
SIM_FRAME_KEYS = {"path", "from", "to", "label", "color", "at", "speed", "drop", "pdu", "new", "tag", "bad"}
SIM_TIMED_KEYS = SIM_FRAME_KEYS | {"every", "count"}
SIM_STEP_KEYS = {"caption", "send", "ports", "links", "tables"}
SIM_MAX_STEPS = 12
# protocol fields on frames (ICD §6.1 "Protocol fields"); labctl/ui/pdu.js PDU.LIMITS
PDU_LIMITS = {"fields": 12, "key": 16, "value": 40, "proto": 32, "tag": 4}
PDU_KEY_RE = re.compile(r"(?:^|[\s{,])pdu\s*:", re.M)


STAGE_KINDS = ("router", "switch", "host",   # + icon kinds, drawn as tiles (stage.js ICONS; same list)
               "phone", "rotary", "operator", "switchboard", "exchange", "pbx", "gateway", "server", "cloud", "mux")
STAGE_LIMITS = {"nodes": 16, "links": 24, "coord": 1000, "gap": 36, "label": 24, "link_label": 12}
STAGE_ID_RE = re.compile(r"^[A-Za-z0-9_.]+(?:-[A-Za-z0-9_.]+)*$")
STAGE_ICON_KINDS = STAGE_KINDS[3:]
STAGE_PATH_RE = re.compile(r"^[Mm][MmLlHhVvCcSsQqTtAaZz0-9.,\s-]*$")
STAGE_ICON_PATH_MAX = 2000


def stage_icon_ok(v) -> bool:
    """A node's `icon:` (as stage.js iconOf): a built-in icon name, SVG path data on the 24 x 24 grid,
    or one or two symbol characters (an emoji)."""
    t = str(v).strip()
    if t in STAGE_ICON_KINDS:
        return True
    if STAGE_PATH_RE.match(t) and len(t) <= STAGE_ICON_PATH_MAX:
        return True
    return 1 <= len(t) <= 2 and not re.search(r"[A-Za-z0-9<>&\"']", t)


def _num(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def stage_graph(stage) -> tuple[list[str], set, dict, set]:
    """Read a show card's `stage:` (ICD §6.1 "Stages"), as labctl/ui/stage.js STAGE.parse does.
    Returns (errors, nodes, adjacency, link ends). A link end is "<node>:<peer>", or
    "<node>:<interface>" when the link names its interfaces (a_if, b_if): one name per end."""
    errs, nodes, adj, ends = [], {}, {}, {}
    if not isinstance(stage, dict):
        return ["stage must be a mapping with nodes and links"], set(), {}, set()
    if set(stage) - {"nodes", "links"}:
        errs.append(f"stage: unknown key(s) {', '.join(sorted(map(str, set(stage) - {'nodes', 'links'})))}")
    raw = stage.get("nodes")
    if not isinstance(raw, dict) or not raw:
        return errs + ["stage: nodes must map each node name to [x, y] or {at: [x, y], label, kind}"], set(), {}, set()
    for nid, v in raw.items():
        nid = str(nid)
        at = v if isinstance(v, list) else v.get("at") if isinstance(v, dict) else None
        if not STAGE_ID_RE.match(nid):
            errs.append(f"stage node '{nid}': use letters, digits, '_', '.' and single '-'")
        if not (isinstance(at, list) and len(at) == 2 and all(_num(c) for c in at)):
            errs.append(f"stage node '{nid}': needs a position [x, y]")
            at = [0, 0]
        elif any(c < 0 or c > STAGE_LIMITS["coord"] for c in at):
            errs.append(f"stage node '{nid}': position {at} is outside 0-{STAGE_LIMITS['coord']}")
        if isinstance(v, dict):
            if set(v) - {"at", "label", "kind", "icon"}:
                errs.append(f"stage node '{nid}': unknown key(s) {', '.join(sorted(map(str, set(v) - {'at', 'label', 'kind', 'icon'})))}")
            if v.get("icon") is not None and not stage_icon_ok(v["icon"]):
                errs.append(f"stage node '{nid}': icon must be one of {', '.join(STAGE_ICON_KINDS)}, SVG path data on a "
                            f"24 x 24 grid (starting with M, at most {STAGE_ICON_PATH_MAX} characters), or one or two symbol characters")
            if v.get("kind") is not None and v.get("kind") not in STAGE_KINDS:
                errs.append(f"stage node '{nid}': kind '{v.get('kind')}' is not one of {', '.join(STAGE_KINDS)}")
            if len(str(v.get("label") or "")) > STAGE_LIMITS["label"]:
                errs.append(f"stage node '{nid}': label is over {STAGE_LIMITS['label']} characters")
        nodes[nid] = at
        adj[nid] = set()
    if len(nodes) > STAGE_LIMITS["nodes"]:
        errs.append(f"stage: {len(nodes)} nodes (at most {STAGE_LIMITS['nodes']}); split the idea into two cards")
    names = list(nodes)
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            if ((nodes[a][0] - nodes[b][0]) ** 2 + (nodes[a][1] - nodes[b][1]) ** 2) ** 0.5 < STAGE_LIMITS["gap"]:
                errs.append(f"stage: nodes '{a}' and '{b}' are closer than {STAGE_LIMITS['gap']}")

    def split(pair):
        parts = str(pair).split("-")
        for i in range(1, len(parts)):
            a, b = "-".join(parts[:i]), "-".join(parts[i:])
            if a in nodes and b in nodes:
                return a, b
        return None, None

    raw_links = stage.get("links") or []
    if not isinstance(raw_links, list):
        errs.append("stage: links must be a list")
        raw_links = []
    pairs, n_links = set(), 0
    for i, v in enumerate(raw_links):
        where = f"stage link {i + 1}"
        a = b = label = a_if = b_if = None
        if isinstance(v, str):
            a, b = split(v)
        elif isinstance(v, dict) and "a" in v:
            a, b, label, a_if, b_if = (v.get(k) for k in ("a", "b", "label", "a_if", "b_if"))
            if set(v) - {"a", "b", "label", "a_if", "b_if"}:
                errs.append(f"{where}: unknown key(s) {', '.join(sorted(map(str, set(v) - {'a', 'b', 'label', 'a_if', 'b_if'})))}")
        elif isinstance(v, dict) and len(v) == 1:
            (k, label), = v.items()
            a, b = split(k)
        if not a or not b:
            errs.append(f"{where}: {v!r} is not \"a-b\" between two stage nodes")
            continue
        a, b = str(a), str(b)
        if a not in nodes or b not in nodes:
            errs.append(f"{where}: unknown node(s) {', '.join(x for x in (a, b) if x not in nodes)}")
            continue
        if a == b:
            errs.append(f"{where}: a link needs two different nodes")
            continue
        if frozenset((a, b)) in pairs:
            errs.append(f"{where}: {a} and {b} are already linked (one link per pair)")
            continue
        pairs.add(frozenset((a, b)))
        n_links += 1
        if label is not None and len(str(label)) > STAGE_LIMITS["link_label"]:
            errs.append(f"{where}: label '{label}' is over {STAGE_LIMITS['link_label']} characters")
        adj[a].add(b)
        adj[b].add(a)
        for node, other, ifn in ((a, b, a_if), (b, a, b_if)):
            end = f"{node}:{ifn}" if ifn is not None else f"{node}:{other}"   # one name per end
            if end in ends and ends[end] != frozenset((a, b)):
                errs.append(f"{where}: end '{end}' already names another link")
            ends[end] = frozenset((a, b))
    if n_links > STAGE_LIMITS["links"]:
        errs.append(f"stage: {n_links} links (at most {STAGE_LIMITS['links']})")
    return errs, set(nodes), adj, set(ends)


def stage_card_errors(sb: dict) -> list[str]:
    """A show card with a `stage:` (ICD §6.1 "Stages"): its stage, the rules only stage cards have,
    and the usual show checks against the stage's own nodes, links and ends."""
    title = sb.get("title") or "(untitled)"
    serrs, nodes, adj, ends = stage_graph(sb.get("stage"))
    errs = [f"show '{title}': {e}" for e in serrs]
    if sb.get("live"):
        errs.append(f"show '{title}': a stage card has no live: (there are no real packets to watch on a stage)")
    sim = sb.get("simulate")
    if not isinstance(sim, list) or not any(isinstance(s, dict) and "caption" in s for s in sim):
        errs.append(f"show '{title}': a stage card plays captioned steps (simulate: entries with caption)")
    if not isinstance(sb.get("simplifies"), str) or not sb["simplifies"].strip():
        errs.append(f"show '{title}': a stage card says what it simplifies (simplifies: one sentence)")
    if serrs:
        return errs
    return errs + show_errors({k: v for k, v in sb.items() if k not in ("stage", "simplifies")}, nodes, adj, ends)


def show_block_errors(sb, nodes: set, adj: dict, ends: set, reading: bool = False, radio_ends: frozenset = frozenset()) -> list[str]:
    """One parsed ```show block: an engine card checks its engine's inputs (reading lessons only), a scene
    card its scene (scene.py), a stage card against its own stage, others against the lab."""
    if not isinstance(sb, dict):
        return ["show block must be a YAML mapping"]
    if "engine" in sb:
        from .engines import engine_card_errors   # engines.py imports core
        return engine_card_errors(sb, reading)
    if "scene" in sb:   # a picture that is not a network (ICD §6.1 "Scenes"; ui/scene.js)
        from .scene import card_errors as scene_card_errors
        return scene_card_errors(sb)
    if "stage" in sb:
        return stage_card_errors(sb)
    return show_errors(sb, nodes, adj, ends, radio_ends)


def show_lint(text: str, nodes: set, adj: dict, ends: set, reading: bool = False) -> list[str]:
    """Every ```show block in a README (used for reading lessons, which have no topology)."""
    errs = []
    for fm in FENCE_RE.finditer(text):
        if (fm.group(1).split()[:1] or [""])[0] != "show":
            continue
        try:
            sb = load_block(fm.group(2)) or {}
        except yaml.YAMLError as e:
            errs.append(f"README: show block {yaml_block_error(e, fm.group(2), _line_of(text, fm.start()))} (ICD §6.1)")
            continue
        if not nodes and isinstance(sb, dict) and "stage" not in sb and "engine" not in sb and "scene" not in sb:
            errs.append(f"README: show '{sb.get('title') or '(untitled)'}': a reading lesson has no topology, so a show card needs a stage: or a scene: (ICD §6.1)")
            continue
        errs += [f"README: {e}" for e in show_block_errors(sb, nodes, adj, ends, reading)]
        errs += pdu_lint(sb, text, fm)
    return errs


def _pdu_text(v) -> str:
    """A field value as the card shows it (pdu.js scalar): lists joined with ", "."""
    return ", ".join(_pdu_text(x) for x in v) if isinstance(v, list) else "" if v is None else str(v)


def pdu_errors(sb) -> list[tuple[int, str]]:
    """ICD §6.1 "Protocol fields": `pdu:` (with `new:` and `tag:`) on simulated frames and timed entries.
    Returns (n, error) pairs; n counts the frames that have a pdu: in the block's order (-1 when the
    error is on a frame without one), so the caller can point at the README line."""
    out = []
    if not isinstance(sb, dict) or not isinstance(sb.get("simulate"), list):
        return out
    title = sb.get("title") or "(untitled)"
    sim = [s for s in sb["simulate"] if isinstance(s, dict)]
    frames = []
    if any("caption" in s for s in sim):
        for j, st in enumerate(sim):
            for k, f in enumerate(st.get("send") or [] if isinstance(st.get("send"), list) else []):
                if isinstance(f, dict):
                    frames.append((f"show '{title}' step {j + 1} frame {k + 1}", f))
    else:
        frames = [(f"show '{title}' step {j + 1}", st) for j, st in enumerate(sim)]
    n = -1
    for where, f in frames:
        if "pdu" not in f:
            out += [(-1, f"{where}: {key}: names fields of a pdu:, and this frame has none") for key in ("new", "tag", "bad") if key in f]
            continue
        n += 1
        p = f["pdu"]
        if not isinstance(p, dict) or not p:
            out.append((n, f"{where}: pdu must be a mapping: {{proto: <protocol and message>, <field>: <value>, ...}}"))
            continue
        proto = p.get("proto")
        if not isinstance(proto, str) or not proto.strip():
            out.append((n, f"{where}: pdu needs proto: the protocol and message, e.g. \"OSPF Hello\""))
        elif len(proto) > PDU_LIMITS["proto"]:
            out.append((n, f"{where}: pdu proto '{proto}' is over {PDU_LIMITS['proto']} characters"))
        fields = {str(k): v for k, v in p.items() if k != "proto"}
        for key in ("new", "tag", "bad"):   # a common slip: written inside pdu: they show as packet fields (#104)
            if key in fields:
                out.append((n, f"{where}: {key}: belongs on the frame, beside pdu:, not inside it"))
        fields = {k: v for k, v in fields.items() if k not in ("new", "tag", "bad")}
        if len(fields) > PDU_LIMITS["fields"]:
            out.append((n, f"{where}: pdu has {len(fields)} fields (at most {PDU_LIMITS['fields']}): keep the key ones"))
        for k, v in fields.items():
            if len(k) > PDU_LIMITS["key"]:
                out.append((n, f"{where}: pdu field name '{k}' is over {PDU_LIMITS['key']} characters"))
            if isinstance(v, dict) or (isinstance(v, list) and any(isinstance(x, (dict, list)) for x in v)):
                out.append((n, f"{where}: pdu field '{k}' must be a value or a list of values"))
            elif isinstance(v, bool) or (isinstance(v, list) and any(isinstance(x, bool) for x in v)):
                out.append((n, f"{where}: pdu field '{k}' reads as true/false in YAML; quote it (\"on\", \"yes\")"))
            elif len(_pdu_text(v)) > PDU_LIMITS["value"]:
                out.append((n, f"{where}: pdu field '{k}' is over {PDU_LIMITS['value']} characters; abbreviate it (the table is compact)"))
        for key in ("new", "tag", "bad"):
            v = f.get(key)
            if v is None:
                continue
            if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
                out.append((n, f"{where}: {key}: must be a list of field names of its pdu"))
                continue
            bad = [x for x in v if x not in fields]
            if bad:
                out.append((n, f"{where}: {key}: {', '.join(bad)} not a field of its pdu ({', '.join(fields) or 'no fields'})"))
            if key == "tag" and len(v) > PDU_LIMITS["tag"]:
                out.append((n, f"{where}: tag: {len(v)} fields (at most {PDU_LIMITS['tag']}): the tag is one line under the dot"))
    return out


def pdu_lint(sb, text: str, fm) -> list[str]:
    """pdu_errors for one ```show fence match, each with the README line of its frame's pdu: key."""
    base = text.count("\n", 0, fm.start(2)) + 1
    hits = [base + fm.group(2).count("\n", 0, m.start() + (m.group(0)[0] in " \t\n{,")) for m in PDU_KEY_RE.finditer(fm.group(2))]
    return [f"README line {hits[n] if 0 <= n < len(hits) else base - 1}: {e}" for n, e in pdu_errors(sb)]


def show_errors(sb: dict, nodes: set, adj: dict, ends: set, radio_ends: frozenset = frozenset()) -> list[str]:
    """Errors in one `show` block (ICD §6.1). `simulate:` is either timed sends or, when its entries
    have a `caption`, steps that also set port chips, link states and table rows."""
    errs = []
    title = sb.get("title") or "(untitled)"
    if not sb.get("title"):
        errs.append("show block needs a title")
    if not sb.get("live") and not sb.get("simulate"):
        errs.append(f"show '{title}' needs live and/or simulate")
    live = sb.get("live")
    if live and live.get("link") not in ends and live.get("link") not in radio_ends:   # a radio: sensor:mon0 (ADR-0018)
        errs.append(f"show '{title}': live.link '{live.get('link')}' is not a link endpoint or a node's radio")
    lf = str((live or {}).get("filter") or "").strip()
    if lf and re.fullmatch(r"[\w.+-]+", lf) and lf != lf.lower() and not protocols.by_name(lf):
        errs.append(f"show '{title}': live.filter '{lf}' is not a capture preset (labctl/ui/protocols.yaml)")
    sim = sb.get("simulate") or []
    if not isinstance(sim, list) or not all(isinstance(st, dict) for st in sim):
        return errs + [f"show '{title}': simulate must be a list of mappings"]

    def frame(where, f, keys):
        out = [f"{where}: unknown key(s) {sorted(set(f) - keys)}"] if set(f) - keys else []
        path = f.get("path") or [f.get("from"), f.get("to")]
        bad = [n for n in path if n not in nodes]
        if bad:
            return out + [f"{where}: unknown node(s) {bad}"]
        return out + [f"{where}: {a} and {b} are not linked" for a, b in zip(path, path[1:]) if b not in adj.get(a, ())]

    def ports(where, d):
        if not isinstance(d, dict):
            return [f"{where}: ports must map '<node>:<interface>' to a chip"]
        out = []
        for end, v in d.items():
            if end not in ends:
                out.append(f"{where}: port '{end}' is not a link endpoint")
            if isinstance(v, dict):
                if not v.get("text") or v.get("tone", "info") not in SIM_TONES:
                    out.append(f"{where}: port '{end}' needs text and a tone from {', '.join(SIM_TONES)}")
            elif v is not None and not isinstance(v, str):
                out.append(f"{where}: port '{end}' must be text, {{text, tone}} or null")
        return out

    def links(where, d):
        if not isinstance(d, dict):
            return [f"{where}: links must map '<node>:<interface>' to a state"]
        return ([f"{where}: link '{e}' is not a link endpoint" for e in d if e not in ends]
                + [f"{where}: link '{e}' is '{v}', not one of {', '.join(SIM_LINK_STATES)}" for e, v in d.items() if v not in SIM_LINK_STATES])

    steps = any("caption" in st for st in sim)
    if not steps:
        for key in ("start", "tables"):
            if key in sb:
                errs.append(f"show '{title}': '{key}' needs captioned steps in simulate")
        for j, st in enumerate(sim):
            errs += frame(f"show '{title}' step {j+1}", st, SIM_TIMED_KEYS)
        return errs

    if not 2 <= len(sim) <= SIM_MAX_STEPS:
        errs.append(f"show '{title}': {len(sim)} steps (2-{SIM_MAX_STEPS})")
    start = sb.get("start") or {}
    if set(start) - {"ports", "links"}:
        errs.append(f"show '{title}' start: unknown key(s) {sorted(set(start) - {'ports', 'links'})}")
    errs += ports(f"show '{title}' start", start.get("ports") or {})
    errs += links(f"show '{title}' start", start.get("links") or {})
    tables = sb.get("tables") or {}
    width = {}
    if not isinstance(tables, dict):
        errs.append(f"show '{title}': tables must map a table title to columns and rows")
        tables = {}
    for name, t in tables.items():
        cols = (t or {}).get("columns") if isinstance(t, dict) else None
        if not isinstance(cols, list) or not cols:
            errs.append(f"show '{title}' table '{name}': needs columns")
            continue
        width[name] = len(cols)
        for r in t.get("rows") or []:
            if not isinstance(r, list) or len(r) != len(cols):
                errs.append(f"show '{title}' table '{name}': row {r} needs {len(cols)} cells")
    for j, st in enumerate(sim):
        where = f"show '{title}' step {j+1}"
        if not isinstance(st.get("caption"), str) or not st["caption"].strip():
            errs.append(f"{where}: every step needs a caption")
        if set(st) - SIM_STEP_KEYS:
            errs.append(f"{where}: unknown key(s) {sorted(set(st) - SIM_STEP_KEYS)} (frames go under send:)")
        for k, f in enumerate(st.get("send") or []):
            errs += frame(f"{where} frame {k+1}", f if isinstance(f, dict) else {}, SIM_FRAME_KEYS)
        errs += ports(where, st.get("ports") or {})
        errs += links(where, st.get("links") or {})
        for name, ch in (st.get("tables") or {}).items():
            if name not in width:
                errs.append(f"{where}: table '{name}' is not in tables")
                continue
            if not isinstance(ch, dict) or set(ch) - {"set", "del"}:
                errs.append(f"{where}: table '{name}' takes set and del")
                continue
            for r in ch.get("set") or []:
                if not isinstance(r, list) or len(r) != width[name]:
                    errs.append(f"{where}: table '{name}': row {r} needs {width[name]} cells")
    return errs


def _vendor_errors(body: str, prev_info: str | None, gap: str) -> list[str]:
    """ICD §5.4: a vendors block follows a command block directly and cites a vendor page per entry."""
    errs = []
    if prev_info is None or gap.strip() or (prev_info.split()[:1] or [""])[0] in NO_PASTE:
        errs.append("vendors block must come directly after a command block (ICD §5.4); "
                    "otherwise the Workbook can't attach its tabs")
    try:
        spec = load_block(body) or {}
    except yaml.YAMLError as e:
        return errs + [f"vendors block is not valid YAML: {str(e).splitlines()[0]}"]
    if not isinstance(spec, dict) or not spec:
        return errs + ["vendors block needs at least one vendor entry"]
    for k, v in spec.items():
        if k not in VENDOR_KEYS:
            errs.append(f"vendors: unknown vendor '{k}' (use {', '.join(sorted(VENDOR_KEYS))})")
        if not isinstance(v, dict) or not str(v.get("cmd") or "").strip():
            errs.append(f"vendors: '{k}' needs a cmd")
            continue
        if not str(v.get("doc") or "").startswith("https://"):
            errs.append(f"vendors: '{k}' needs a doc link (https://) to the vendor page the command came from")
    return errs


def _play_errors(lab: "Lab", body: str, rest: str, ends: set, before: str = "") -> list[str]:
    """ICD §6.5: play steps name real nodes, tasks, tests and links, and 'next' blocks exist."""
    try:
        st = load_block(body) or {}
    except yaml.YAMLError as e:
        return [f"play step is not valid YAML: {str(e).splitlines()[0]}"]
    if not isinstance(st, dict) or not st:
        return ["play step is empty"]
    errs = [f"play: unknown key '{k}' (use {', '.join(sorted(PLAY_KEYS))})" for k in st if k not in PLAY_KEYS]
    focus = st.get("focus") or []
    for n in ([focus] if isinstance(focus, str) else focus):
        if n not in lab.nodes:
            errs.append(f"play: focus node '{n}' is not in the topology")
    if "solve" in st and not (lab.path / "solution" / f"task{st['solve']}").is_dir():
        errs.append(f"play: solve {st['solve']} has no solution/task{st['solve']}/ (ICD §2)")
    if "test" in st and st["test"] not in {t.get("name") for t in lab.data.get("tests") or []}:
        errs.append(f"play: test '{st['test']}' is not a tests: entry in lab.yaml")
    lk = st.get("link")
    if lk is not None and (not isinstance(lk, dict) or lk.get("link") not in ends):
        errs.append(f"play: link must be {{link: <node:iface>, up: true|false}} on an existing link")
    # 'next' means the next matching block before the following play step
    upto = re.split(r"^```play\b", rest, maxsplit=1, flags=re.M)[0]
    infos = [i.strip() for i, _ in FENCE_RE.findall(upto)]
    shows = [b for i, b in FENCE_RE.findall(before + rest) if i.strip().split()[:1] == ["show"]]
    def titled(t):
        for b in shows:
            try:
                d = load_block(b) or {}
            except yaml.YAMLError:
                continue
            if isinstance(d, dict) and d.get("title") == t:
                return b
        return None
    if st.get("show") == "next" and not any(i.split()[:1] == ["show"] for i in infos):
        errs.append("play: show: next, but no show block follows before the next play step")
    elif st.get("show") not in (None, "next") and titled(st["show"]) is None:
        errs.append(f"play: show is 'next' or the title of a show card in this workbook; no card is titled {st['show']!r}")
    if st.get("run") == "next" and not any(PIN_RE.search(" " + i) and (i.split()[:1] or [""])[0] not in NO_PASTE for i in infos):
        errs.append("play: run: next, but no pinned command block follows before the next play step")
    def zoomable(text):   # a figure, a diagram, any other drawn or code block, or a Markdown table
        return any((i.strip().split()[:1] or [""])[0] not in {"show", "quiz", "vendors", "play"} for i, _ in FENCE_RE.findall(text)) or \
            re.search(r"^\|.*\|\s*$", FENCE_RE.sub("", text), re.M)
    if "zoom" in st:
        own = re.split(r"^```play\b.*?^```\s*$", before, flags=re.M | re.S)[-1]   # this step's own stretch of workbook
        prev_play = re.findall(r"^```play\b[^\n]*\n(.*?)^```\s*$", before, flags=re.M | re.S)
        try:
            prev_zoom = (load_block(prev_play[-1]) or {}).get("zoom") if prev_play else None
        except yaml.YAMLError:
            prev_zoom = None
        if st["zoom"] not in ("next", "prev", "same"):
            errs.append("play: zoom is 'next' (the figure, diagram, table or code block below the step), 'prev' (above it)"
                        " or 'same' (the previous play step's)")
        elif st["zoom"] == "same" and not prev_zoom:
            errs.append("play: zoom: same, but the previous play step zooms nothing")
        elif st["zoom"] == "next" and not zoomable(upto):
            errs.append("play: zoom: next, but no figure, diagram, table or code block follows before the next play step")
        elif st["zoom"] == "prev" and not zoomable(own):
            errs.append("play: zoom: prev, but no figure, diagram, table or code block since the last play step")
    if "view" in st and st["view"] not in PLAY_VIEWS:
        errs.append(f"play: view is one of {', '.join(PLAY_VIEWS)}")
    mk = st.get("mark")
    one = lambda x: isinstance(x, (str, int, float)) or (isinstance(x, list) and x and all(isinstance(y, (str, int, float)) for y in x))
    if mk is not None and not (one(mk) if not isinstance(mk, list) else mk and all(x is None or one(x) for x in mk)):
        errs.append("play: mark is a text, or a list with one entry per spoken sentence: a text, a [list] of texts, or ~")
    cd = st.get("card")
    if cd is not None:
        nxt = next((b for i, b in FENCE_RE.findall(upto) if i.strip().split()[:1] == ["show"]), None) \
            if st.get("show") == "next" else titled(st.get("show"))
        try:
            sims = (load_block(nxt) or {}).get("simulate") or [] if nxt else []
        except yaml.YAMLError:
            sims = []
        n = len(sims) if sims and all(isinstance(x, dict) and x.get("caption") for x in sims) else 0
        num = lambda x: isinstance(x, int) and not isinstance(x, bool) and 0 <= x <= n
        ok = lambda x: x is None or num(x) or (isinstance(x, dict) and set(x) == {"still"} and num(x["still"]))   # {still: N}: no packets
        if not st.get("show") or not n:
            errs.append("play: card steps the step's show card (show: next or a title), which must be a card with captioned steps")
        elif not (ok(cd) and cd is not None if not isinstance(cd, list) else cd and all(ok(x) for x in cd)):
            errs.append(f"play: card is a step number (0 for the start, up to {n}) or {{still: N}}, or a list with one per spoken sentence (~ keeps the last)")
    ta = st.get("type_at")
    if ta is not None and not (isinstance(ta, list) and ta and all(x is None or (isinstance(x, int) and not isinstance(x, bool) and x >= 0) for x in ta)):
        errs.append("play: type_at is a list with one entry per command of run: next: the sentence (0 first) it is typed at, or ~")
    if "label" in st and not (isinstance(st["label"], str) and 0 < len(st["label"]) <= 60):
        errs.append("play: label is a short text (60 characters) naming what the step shows")
    th = st.get("think")
    if th is not None and not (isinstance(th, int) and not isinstance(th, bool) and 1 <= th <= 15):
        errs.append("play: think is the seconds (1 to 15) the video holds on a question before it goes on")
    hl = st.get("highlight")
    if hl is not None:
        if not (isinstance(hl, str) and hl) and not (isinstance(hl, list) and hl and all(isinstance(x, str) and x for x in hl)):
            errs.append("play: highlight is a text, or a list of texts, to mark in the run: output")
        elif st.get("run") != "next":
            errs.append("play: highlight marks the output of run: next, so the step needs run: next")
    cap = st.get("capture")
    if cap is not None and (not isinstance(cap, dict) or cap.get("link") not in ends or not isinstance(cap.get("filter", ""), str)):
        errs.append("play: capture must be {link: <node:iface>, filter: <BPF filter>} on an existing link")
    u = st.get("until")
    if u is not None:
        if not isinstance(u, dict) or not u.get("cmd") or not u.get("match"):
            errs.append("play: until must be {node: <node>, cmd: <command>, match: <regex>, timeout: <seconds>}")
        else:
            if u.get("node") not in lab.nodes:
                errs.append(f"play: until node '{u.get('node')}' is not in the topology")
            try:
                re.compile(str(u["match"]))
            except re.error as e:
                errs.append(f"play: until match is not a regular expression: {e}")
            if not isinstance(u.get("timeout", 60), (int, float)) or not 0 < u.get("timeout", 60) <= 600:
                errs.append("play: until timeout is seconds, 1 to 600")
    return errs


READING_SECTIONS = ("## Check your understanding", "## Where you'll see this")


GLOSSARY = REPO / "labctl" / "ui" / "glossary.yaml"
# Capitalised words that aren't acronyms to teach (product names, keywords: NOT_TERMS) and protocol
# field names (IS, LS, MAX-ET: FIELD_WORDS) are data, in not_acronyms.yaml (Q70). Unlike NOT_TERMS,
# FIELD_WORDS don't make a compound like IS-IS known.
NOT_ACRONYMS = Path(__file__).with_name("not_acronyms.yaml")
_NOT_ACR = yaml.load(NOT_ACRONYMS.read_text(), Loader=_FAST) or {}
NOT_TERMS, FIELD_WORDS = set(_NOT_ACR.get("words") or []), set(_NOT_ACR.get("fields") or [])


# FRR daemon names (Gitea #347): images/frr/daemons lists every daemon the image can start (`bgpd=yes`,
# `ripd=no`, ...), so it is the one list of what a lab's `daemons:` may name. zebra, mgmtd and watchfrr
# always run and are not in it.
FRR_DAEMONS_FILE = REPO / "images/frr/daemons"
FRR_CORE_DAEMONS = ("zebra", "mgmtd", "watchfrr")
_FRR_NAMES: tuple[str, ...] | None = None


def frr_daemon_names() -> tuple[str, ...]:
    """The daemons named in images/frr/daemons, in file order (empty if the file is missing)."""
    global _FRR_NAMES
    if _FRR_NAMES is None:
        text = FRR_DAEMONS_FILE.read_text() if FRR_DAEMONS_FILE.is_file() else ""
        _FRR_NAMES = tuple(re.findall(r"^(\w+d)=(?:yes|no)\s*$", text, re.M))
    return _FRR_NAMES


# Restart steps (ICD §5.3, Gitea #249): FRR starts a restarted daemon from the saved configuration, so a
# workbook step that restarts one loses whatever the learner typed since the last `write memory`. The
# lint looks for commands that stop or restart an FRR daemon (kill/pkill/killall naming one, except
# signals that don't end it; systemctl/service/frrinit.sh on frr) in runnable code blocks and inline code,
# and wants a save reminder (`write memory` or `copy running-config startup-config`) in the
# RESTART_WINDOW lines before it, or in the block itself.
# The daemon names come from images/frr/daemons (frr_daemon_names), plus the ones FRR always runs.
_DAEMON = r"\b(?:" + "|".join(FRR_CORE_DAEMONS + frr_daemon_names()) + r")\b"
_KEEP_SIG = r"\s(?:-s\s*|--signal[ =]|-)(?:SIG)?(?:0|HUP|1|USR1|10|USR2|12|STOP|19|CONT|18|TSTP|20)\b"   # don't end it
RESTART_RE = re.compile(
    r"(?:^|[\s;&|'\"(])(?:kill|pkill|killall)\b(?![^;&|]*" + _KEEP_SIG + r")[^;&|]*" + _DAEMON
    + r"|\b(?:systemctl|service)\s+(?:\S+\s+)?(?:restart|stop|start|reload-or-restart)\b.*\bfrr\b"
    + r"|\bservice\s+frr\s+(?:restart|stop|start)\b|frrinit\.sh\s+(?:restart|stop|start)\b", re.I)
SAVE_RE = re.compile(r"\bwrite\s+(?:memory|mem|file)\b|\bcopy\s+running-config\s+startup-config\b", re.I)
RESTART_WINDOW = 40
_RESTART_SKIP = NO_PASTE - {"console"} | {"figure", "quiz", "mermaid", "play"}


def restart_lint(lab: Lab) -> list[str]:
    """Warnings, not errors: a step that restarts an FRR daemon with no `write memory` reminder near it."""
    readme = lab.path / "README.md"
    if not readme.exists():
        return []
    text = readme.read_text()
    lines = text.splitlines()
    hits = []      # (line number of the command, end line of its block, command)
    fences = []
    for m in FENCE_RE.finditer(text):
        start = text.count("\n", 0, m.start())
        end = start + m.group(0).count("\n")
        fences.append((start, end))
        lang = (m.group(1).split() or [""])[0]
        if lang in _RESTART_SKIP or lang == "text":
            continue
        for i, ln in enumerate(m.group(2).splitlines()):
            cmd = ln.strip().lstrip("$# ").strip()
            if RESTART_RE.search(cmd):
                hits.append((start + 1 + i, end, cmd))
    inside = lambda n: any(a <= n <= b for a, b in fences)
    for n, ln in enumerate(lines):
        if inside(n):
            continue
        for code in re.findall(r"`([^`\n]+)`", ln):
            if RESTART_RE.search(code.strip()):
                hits.append((n, n, code.strip()))
    out = []
    for n, end, cmd in hits:
        near = "\n".join(lines[max(0, n - RESTART_WINDOW):end + 1])
        if not SAVE_RE.search(near):
            out.append(f"README line {n + 1}: `{cmd}` restarts an FRR daemon, and nothing in the {RESTART_WINDOW} "
                       f"lines before it says `write memory` first: config typed since the last save is lost (ICD §5.3)")
    return out


# twin drift (Q69): a lab and its FRR version keep the same ## headings and the same ```figure / ```show
# titles; their commands and outputs differ. Fences are dropped first, so a "## " inside a block doesn't count.
_TWIN_FENCE_RE = re.compile(r"^(`{3,})([^\n`]*)\n.*?^\1[ \t]*$", re.M | re.S)
_TWIN_HEAD_RE = re.compile(r"^##[ \t]+(.+?)[ \t#]*$", re.M)
_TWIN_TITLE_RE = re.compile(r"^title:[ \t]*(.+?)[ \t]*$", re.M)


def twin_outline(text: str) -> tuple[list[str], list[str]]:
    """The ## headings in order, and the ```figure / ```show titles, of one README."""
    titles = []
    for m in _TWIN_FENCE_RE.finditer(text):
        if (m.group(2).split() or [""])[0] in ("figure", "show"):
            t = _TWIN_TITLE_RE.search(m.group(0))
            if t:
                titles.append(t.group(1).strip("'\""))
    heads = [h.strip() for h in _TWIN_HEAD_RE.findall(_TWIN_FENCE_RE.sub("", text))]
    return heads, titles


def twin_lint(lab: Lab, labs: dict | None = None) -> list[str]:
    """Warnings, not errors: where a lab's README and its FRR twin's (`frr_version`) drift apart, named on
    each side. Only the original warns, so a pair is reported once."""
    twin_id = (lab.data or {}).get("frr_version")
    if not twin_id or twin_id == lab.id:
        return []
    if labs is None:
        labs = {l.id: l for l in all_labs(include_off=True)}
    twin = labs.get(twin_id)
    mine_p, twin_p = lab.path / "README.md", twin.path / "README.md" if twin else None
    if not twin or not mine_p.exists() or not twin_p.exists():
        return []
    (h1, t1), (h2, t2) = twin_outline(mine_p.read_text()), twin_outline(twin_p.read_text())
    out = []
    q = lambda xs: "; ".join(f"'{x}'" for x in xs)
    if h1 != h2:
        only_here, only_there = [h for h in h1 if h not in h2], [h for h in h2 if h not in h1]
        parts = ([f"only in {lab.id}: {q(only_here)}"] if only_here else []) + \
                ([f"only in {twin_id}: {q(only_there)}"] if only_there else [])
        out.append(f"README ## headings differ from the FRR twin {twin_id}: "
                   + (", ".join(parts) if parts else "the same headings in a different order")
                   + " (keep the twins' outlines the same, Q69)")
    if sorted(t1) != sorted(t2):
        only_here, only_there = [t for t in t1 if t not in t2], [t for t in t2 if t not in t1]
        parts = ([f"only in {lab.id}: {q(only_here)}"] if only_here else []) + \
                ([f"only in {twin_id}: {q(only_there)}"] if only_there else [])
        out.append(f"README figure/show titles differ from the FRR twin {twin_id}: "
                   + (", ".join(parts) if parts else "a title repeats a different number of times")
                   + " (keep the twins' figures and cards the same, Q69)")
    return out


DEPRECATED_LINKS = Path(__file__).with_name("deprecated_links.yaml")
_DEPRECATED: list | None = None


def deprecated_links(rules: list | None = None) -> list[tuple[re.Pattern, str]]:
    """The moved documentation hosts (deprecated_links.yaml): [(pattern, where it lives now)]."""
    global _DEPRECATED
    if rules is None:
        if _DEPRECATED is None:
            _DEPRECATED = deprecated_links(_load_yaml(DEPRECATED_LINKS.read_text()) or [])
        return _DEPRECATED
    return [(re.compile(r["match"], re.I), r["use"]) for r in rules]


def show_gaps(readme: str) -> list[str]:
    """Titles of the Parts with no ```show card (ICD §4.2, §6: every Part gets at least one). A Part is a
    '## Part N' section or, in a lab without those (most series labs), an H2 section with a **Task N.**."""
    secs, fence = [], False
    for line in readme.splitlines():
        if line.startswith("```"):
            if not fence and line[3:].strip().split()[:1] == ["show"] and secs:
                secs[-1]["show"] = True
            fence = not fence
            continue
        if fence:
            continue
        if line.startswith("## "):
            secs.append({"title": line[3:].strip(), "show": False, "task": False})
        elif secs and re.match(r"\*\*Task \d+\.\*\*", line):
            secs[-1]["task"] = True
    parts = [x for x in secs if re.match(r"Part \d+", x["title"])] or [x for x in secs if x["task"]]
    return [x["title"] for x in parts if not x["show"]]


def part_show_lint(lab: Lab) -> list[str]:
    """Warnings, not errors: a Part with no show card, the simulation every lab must have (ICD §4.2, §6).
    Readings have no Parts to check."""
    readme = lab.path / "README.md"
    if getattr(lab, "reading", False) or not readme.exists():
        return []
    return [f"Part '{t}' has no ```show card (ICD §4.2, §6: at least one per Part)"
            for t in show_gaps(readme.read_text())]


def scene_lint(lab: Lab) -> list[str]:
    """Warnings, not errors: a terminal scene card that doesn't say which real run its output comes from
    (ICD §6.1 "Scenes": every value a scene shows comes from a real run)."""
    from .scene import warnings
    readme = lab.path / "README.md"
    if not readme.exists():
        return []
    text, out = readme.read_text(), []
    for fm in FENCE_RE.finditer(text):
        if (fm.group(1).split()[:1] or [""])[0] != "show":
            continue
        try:
            sb = load_block(fm.group(2)) or {}
        except yaml.YAMLError:
            continue   # validate reports it
        if isinstance(sb, dict) and "scene" in sb:
            out += [f"README line {_line_of(text, fm.start())}: show '{sb.get('title') or '(untitled)'}': {w}" for w in warnings(sb)]
    return out


def preset_lint(lab: Lab) -> list[str]:
    """Warnings, not errors: a workbook that names a capture preset the Capture panel doesn't have."""
    readme = lab.path / "README.md"
    return protocols.lint_workbook(readme.read_text()) if readme.exists() else []


def link_lint(lab: Lab, rules: list | None = None) -> list[str]:
    """Warnings, not errors: links to documentation hosts that moved (Q64, #648)."""
    readme = lab.path / "README.md"
    if not readme.exists():
        return []
    pats = deprecated_links(rules)
    out = []
    for n, ln in enumerate(readme.read_text().splitlines(), 1):
        for url in re.findall(r"https?://[^\s<>\"'`)\]]+", ln):
            use = next((u for p, u in pats if p.search(url)), None)
            if use:
                out.append(f"README line {n}: {url} is on a moved documentation site; cite {use}")
    return out


def glossary_entry(glossary: dict, term: str, area: str | None) -> dict:
    """A term's glossary entry for one subject area (ICD §6.4): the area's sense under `senses:` if it
    has one (CO is Color-Only in networking, Central Office in voip), else the entry itself."""
    g = glossary.get(term) or {}
    return (g.get("senses") or {}).get(area) or g


def glossary_meanings(g: dict) -> list[dict]:
    """An entry's meanings (ICD §6.4): its `meanings:` list (CE is Customer Edge and Congestion
    Experienced), or the entry itself as its only meaning."""
    return [m for m in (g.get("meanings") or []) if isinstance(m, dict)] or [g]


def glossary_spellings(g: dict) -> list[str]:
    """Every accepted spelled-out form of an entry, across its meanings: expansion plus `spelled`."""
    return [e for m in glossary_meanings(g) for e in [m.get("expansion", "")] + list(m.get("spelled") or []) if e]


def _hint_names(module: str) -> set[str]:
    """The names a `module:` hint may use for a lab's module: 12-mpls is "12-mpls" or "mpls"."""
    last = str(module or "").rsplit(".", 1)[-1]
    return {str(module), last, re.sub(r"^\d+-", "", last)}


def glossary_meaning(g: dict, module: str | None, tags=()) -> dict | None:
    """The meaning of an entry for a lab in `module` with `tags` (ICD §6.4): the one meaning whose
    `module:` or `tags:` hint matches, else None (more than one meaning, none or several matching).
    The Workbook tip (app.js glossPick) chooses the same way."""
    ms = glossary_meanings(g)
    if len(ms) == 1:
        return ms[0]
    names, tags = _hint_names(module), set(tags or [])
    as_list = lambda v: [v] if isinstance(v, str) else list(v or [])
    hit = [m for m in ms if names & set(map(str, as_list(m.get("module")))) or tags & set(as_list(m.get("tags")))]
    return hit[0] if len(hit) == 1 else None


_TITLE_WORD = re.compile(r"[A-Z0-9][\w'’/.&-]*|of|and|for|to|in|on|the|a|an|with|by|over|from|per")


def _abbreviates(term: str, phrase: str) -> bool:
    """Whether a Title Case phrase spells out `term`: the phrase starts with the term's first letter and
    holds its letters in order ("Experimental" for EXP, "Traffic Conditioning Agreement" for TCA)."""
    letters = re.sub(r"[^a-z0-9]", "", term.lower())
    words = phrase.replace("*", "").replace("_", "").split()
    if not letters or not words:
        return False
    for i in range(len(words) - 1, -1, -1):   # the shortest Title Case run before the parenthesis that fits
        if not _TITLE_WORD.fullmatch(words[i]):
            break
        if words[i][0].isupper() or words[i][0].isdigit():
            rest = iter(re.sub(r"[^a-z0-9]", "", " ".join(words[i:]).lower()))
            if words[i][0].lower() == letters[0] and all(c in rest for c in letters):
                return True
    return False


def inline_expansion(term: str, text: str) -> bool:
    """Whether `text` spells `term` out in the workbook's own words (ICD §1.2): "Words (TERM)" or
    "TERM (Words)", where the words abbreviate to the term. The meaning there may differ from the
    glossary's (TCA, MF, EXP in another protocol), and it still counts as spelled out (Q67)."""
    t = re.escape(term)
    for m in re.finditer(rf"\(\**{t}s?\**[,;)]", text):
        if _abbreviates(term, " ".join(text[max(0, m.start() - 120): m.start()].split()[-10:])):
            return True
    for m in re.finditer(rf"(?<![\w-]){t}s?\**\s*\(([^()]{{3,120}})\)", text):
        if _abbreviates(term, m.group(1).split(",")[0].split(";")[0]):
            return True
    return False


# How far past a term's first use its spelled-out form may come (ICD §1.2 "at its first use"): to the end
# of that sentence, but no further than this many characters ("TERM (Words)", "TERM, the Words, ...").
GLOSS_AFTER = 160
# The §1.2 first-use check fails `labctl validate`: every lab passed it when it was turned on (2026-12-13).
GLOSS_FIRST_USE_IS_ERROR = True
_TERM_RE = r"(?<![\w-])([A-Z][A-Z0-9]{1,6}(?:-[A-Z][A-Z0-9]{0,6})*)s?(?![\w-])"


_GLOSSARY_CACHE: dict | None = None


def load_glossary() -> dict:
    """labctl/ui/glossary.yaml, read once."""
    global _GLOSSARY_CACHE
    if _GLOSSARY_CACHE is None:
        _GLOSSARY_CACHE = yaml.load(GLOSSARY.read_text(), Loader=_FAST) or {}
    return _GLOSSARY_CACHE


def _gloss_body(lab: Lab) -> str | None:
    """The workbook prose the glossary checks read: no code, comments, title or Reference section."""
    readme = lab.path / "README.md"
    if not readme.exists():
        return None
    body = re.sub(r"```.*?```", "", readme.read_text(), flags=re.S)
    body = re.sub(r"`[^`]*`", "", body)
    body = re.sub(r"<!--.*?-->", "", body, flags=re.S)   # author notes (MEASURE: …) aren't shown to learners
    body = re.sub(r"\A#\s.*\n", "", body)        # the title: acronyms there are spelled out in the text
    return re.split(r"^## Reference\b", body, flags=re.M)[0]


def _gloss_used(body: str) -> set[str]:
    """The capitalised terms a workbook uses; a hyphenated acronym (IS-IS, RSVP-TE, SR-MPLS) is one term."""
    return {a for a in re.findall(_TERM_RE, body)
            if a not in NOT_TERMS and a not in FIELD_WORDS and not re.fullmatch(r"[A-Z]\d", a)}


# A closing recap in every lesson (ICD §4.1, §2.2; user, Dec 27, the textbook pass): `## Summary` with a
# `### Key terms` table, right before `## Check your understanding` (readings) or `## Verify` (labs).
# A warning until every lesson has one; then SUMMARY_IS_ERROR turns it into an error.
SUMMARY_IS_ERROR = False


def summary_lint(lab: Lab) -> list[str]:
    readme = lab.path / "README.md"
    if not readme.exists():
        return []
    heads = re.findall(r"^(#{2,3}) +(.+?)\s*$", FENCE_RE.sub("", readme.read_text()), re.M)
    at = next((i for i, (lvl, t) in enumerate(heads) if lvl == "##" and t == "Summary"), None)
    if at is None:
        return ["README: no '## Summary' section (a 5-8 line recap and a '### Key terms' table, ICD §4.1)"]
    end = next((i for i in range(at + 1, len(heads)) if heads[i][0] == "##"), len(heads))
    out = []
    if not any(lvl == "###" and t == "Key terms" for lvl, t in heads[at + 1:end]):
        out.append("README: '## Summary' has no '### Key terms' table (ICD §4.1)")
    want = "Check your understanding" if lab.data.get("type") == "reading" else "Verify"
    if any(lvl == "##" and t == want for lvl, t in heads) and (end == len(heads) or heads[end][1] != want):
        out.append(f"README: '## Summary' goes right before '## {want}' (ICD §4.1)")
    return out


def glossary_lint(lab: Lab, glossary: dict | None = None) -> list[str]:
    """Warnings: acronyms missing from the glossary (ICD §6.4), and (until GLOSS_FIRST_USE_IS_ERROR) acronyms
    not spelled out at first use (§1.2, glossary_first_use)."""
    body = _gloss_body(lab)
    if body is None:
        return []
    if glossary is None:
        glossary = yaml.load(GLOSSARY.read_text(), Loader=_FAST) or {}
    used = _gloss_used(body)
    known = lambda t: t in glossary or t in NOT_TERMS
    # a compound of known terms (HMAC-MD5, TCP-AO) needs no entry of its own; IS-IS or TI-LFA does
    part = lambda p: known(p) or known(p.rstrip("0123456789")) or re.fullmatch(r"[A-Z]\d", p)   # SHA256, L1
    # names, not terms: a known term and a number (DC1, AS64505), a compound ending in one letter (ISP-A, T1-A)
    name = lambda a: (a != a.rstrip("0123456789") and known(a.rstrip("0123456789"))) or (
        "-" in a and re.fullmatch(r"[A-Z]", a.split("-")[-1]) and all(part(p) for p in a.split("-")[:-1]))
    out = []
    unknown = sorted(a for a in used if not known(a) and not name(a)
                     and not ("-" in a and all(part(p) for p in a.split("-"))))
    if unknown:
        out.append("acronyms not in the glossary (add them, ICD §6.4): " + ", ".join(unknown[:20]))
    if not GLOSS_FIRST_USE_IS_ERROR:
        out += glossary_first_use(lab, glossary)
    return out


def glossary_first_use(lab: Lab, glossary: dict | None = None) -> list[str]:
    """ICD §1.2: each glossary term a workbook uses is spelled out (its `expansion`, a `spelled` form, any
    of its `meanings:`, or the workbook's own "Words (TERM)") before its first use, or in the sentence
    of that use. The lab's area picks a term's sense (`senses:`). A heading isn't a use: the prose under
    it spells the term out (headings get no hover cards either)."""
    body = _gloss_body(lab)
    if body is None:
        return []
    glossary = glossary if glossary is not None else load_glossary()
    # headings: same length, letters masked, so offsets stay the same as in `flat`
    masked = re.sub(r"^#{2,6}\s.*$", lambda m: re.sub(r"\S", "x", m.group(0)), body, flags=re.M)
    flat, flat_m = re.sub(r"\s+", " ", body), re.sub(r"\s+", " ", masked)   # an expansion may wrap lines
    norm = lambda t: re.sub(r"[\s-]+", " ", t).lower()   # "Link-State" and "Link State" both count
    area = (getattr(lab, "data", None) or {}).get("area")
    missing = []
    for term in sorted(t for t in _gloss_used(body) if t in glossary):
        g = glossary_entry(glossary, term, area)
        t = re.escape(term)
        # skip uses inside another term's spelled-out form: "LAN" in "Virtual Extensible LAN (VXLAN)"
        pos = next((m for m in re.finditer(rf"(?<![\w-]){t}s?(?![\w-])", flat_m)
                    if not re.match(r"[\w\s-]{0,40}\((?:L\d )?(?!" + t + r"s?\))[A-Z][\w-]*s?\)", flat[m.end():])), None)
        if not pos:
            continue
        stop = re.search(r"[.!?](?=\s|$)|\s\|\s", flat[pos.end():pos.end() + GLOSS_AFTER])
        upto = flat[: pos.end() + (stop.end() if stop else GLOSS_AFTER)]
        # an inline "TERM (Words)" may run past a sentence stop inside its parentheses
        paren = re.match(r"s?\**\s*\([^()]{3,120}\)", flat[pos.end():])
        if paren and len(upto) < pos.end() + paren.end():
            upto = flat[: pos.end() + paren.end()]
        low = norm(upto)
        spelled = [g.get("expansion", "")] + list(g.get("spelled") or []) + glossary_spellings(g)
        if not any(e and norm(e) in low for e in spelled) and not inline_expansion(term, upto):
            missing.append(term)
    return ["acronyms not spelled out at first use (ICD §1.2): " + ", ".join(missing[:20])] if missing else []


def validate_reading(lab: Lab) -> list[str]:
    """A reading lesson: no topology, checks or solution; a README that explains with diagrams and ends
    with questions and the labs that use the idea (docs/WORKBOOK_ICD.md, reading lessons)."""
    d, errs = lab.data, []
    for key in ("topology", "checks", "tests"):
        if d.get(key):
            errs.append(f"a reading lesson has no {key} (remove it, or make this a lab)")
    if (lab.path / "solution").exists():
        errs.append("a reading lesson has no solution/ folder")
    readme = lab.path / "README.md"
    if not readme.exists():
        return errs + ["README.md (the lesson) is missing"]
    text = readme.read_text()
    errs += mermaid_lint(text) + figure_lint(text) + quiz_lint(text) + show_lint(text, set(), {}, set(), reading=True) + hash_cut_lint(text)
    prose = FENCE_RE.sub("", text)
    if len(re.findall(r"^# (.+)$", prose, re.M)) != 1:
        errs.append("README: needs exactly one '# Title' line")
    for sec in READING_SECTIONS:
        if not re.search(rf"^{re.escape(sec)}\b", prose, re.M):
            errs.append(f"README: missing '{sec}' section")
    if not re.search(r"^```(mermaid|figure)\b", text, re.M):
        errs.append("README: a reading lesson needs at least one ```mermaid diagram or ```figure (ICD §6.3, §6.6)")
    paras = prose_blocks(text)
    for p in paras:
        if len(p.split()) > PARA_MAX:
            errs.append(f"README: {len(p.split())}-word paragraph (max {PARA_MAX}, ICD §1.2): \"{' '.join(p.split()[:8])}…\"")
    return errs


# Words of prose, excluding code, tables, headings, quotes, folds and the reference list; list items count
# (user, 2026-12-11, Q59/Q63/Q68). No total budget since Dec 26, 2026 (user: "We can discard our word count
# limits", for the depth sweep); a paragraph or list item still has at most PARA_MAX words, for readability.
PARA_MAX = 150
LIST_ITEM_RE = re.compile(r"\s*([-*+]|\d+[.)])\s+")
_SKIP_LINE_RE = re.compile(r"\s*(#|\||>|<)")


def prose_blocks(text: str) -> list[str]:
    """The prose of a README that the word budgets measure: paragraphs, plus each list item on its own
    (so PARA_MAX applies per item). Code fences, folds (<details>), the reference list, headings, table
    rows, block quotes and HTML lines are left out. `labctl validate` and scripts/review-labs.py both
    count with this, so the two always agree (Q63)."""
    body = FENCE_RE.sub("", text)
    body = re.sub(r"<details.*?</details>", "", body, flags=re.S)
    body = re.split(r"^## Reference\b", body, flags=re.M)[0]
    blocks: list[str] = []
    for para in re.split(r"\n\s*\n", body):
        cur: list[str] = []
        for line in para.splitlines():
            if not line.strip() or _SKIP_LINE_RE.match(line):
                continue
            if LIST_ITEM_RE.match(line):
                if cur:
                    blocks.append(" ".join(cur))
                cur = [LIST_ITEM_RE.sub("", line, count=1)]
            else:
                cur.append(line.strip())   # paragraph text, or a list item's continuation line
        if cur:
            blocks.append(" ".join(cur))
    return [b for b in blocks if b.split()]


def prose_words(text: str) -> int:
    """Words of prose in a README, as the budgets count them (prose_blocks)."""
    return sum(len(b.split()) for b in prose_blocks(text))


def mermaid_lint(text: str) -> list[str]:
    """Mermaid mistakes that render wrong or not at all (found 2026-11-25)."""
    errs = []
    for m in re.finditer(r"```mermaid\n(.*?)```", text, re.S):
        src = m.group(1)
        if "\\n" in src:
            errs.append("README: a mermaid diagram has a literal \\n; Mermaid shows it as text, use <br/>")
        if src.lstrip().startswith("sequenceDiagram"):
            if re.search(r"^\s*(participant|actor)\s+(link|links|box|end|alt|else|opt|loop|par|and|note)\b", src, re.M | re.I):
                errs.append("README: a sequence diagram participant uses a Mermaid keyword as its name (link, box, end…): rename it")
            if re.search(r"^\s*(Note\b|\S+\s*-[->x)]+\s*\S+\s*:).*;", src, re.M):
                errs.append("README: a ';' in a sequence-diagram message or note ends the statement there: use ','")
    return errs


# ```figure blocks (ICD §6.6), drawn by labctl/ui/figure.js; these are the same checks it makes,
# so a mistake shows in `labctl validate` and not first as a red box in the Workbook
FIG_KEYS = {"header": {"type", "title", "note", "width", "fields", "hex"}, "stack": {"type", "title", "note", "layers", "hops"},
            "labels": {"type", "title", "note", "payload", "entries", "hops"},
            "address": {"type", "title", "note", "address", "parts", "binary"}}
FIG_FIELD_KEYS = {"name", "short", "bits", "bytes", "value", "about", "highlight"}
FIG_LAYER_KEYS = {"name", "bits", "bytes", "note", "about", "group", "highlight"}
FIG_LABEL_KEYS = ("label", "tc", "ttl", "s", "name", "about", "highlight")
FIG_ADDR_PART_KEYS = {"name", "bits", "value", "about", "highlight", "group"}


def _fig_label_errors(entries, where: str) -> list[str]:
    """One MPLS label stack (RFC 3032 §2.1), top first: label 0-1048575, tc 0-7, ttl 0-255, and s (if
    given) 1 on the bottom entry only. figure.js works S out by itself."""
    if not isinstance(entries, list):
        return [f"{where}: a list of entries, top label first"]
    errs = []
    for i, e in enumerate(entries, 1):
        w = f"{where} entry {i}"
        o = e if isinstance(e, dict) else {"label": e}
        errs += [f"{w}: unknown key '{k}' (an entry takes {', '.join(FIG_LABEL_KEYS)})" for k in o if k not in FIG_LABEL_KEYS]
        for k, top in (("label", 1048575), ("tc", 7), ("ttl", 255)):
            v = o.get(k)
            if v is None:
                if k == "label":
                    errs.append(f"{w}: needs a label")
                continue
            if not isinstance(v, int) or isinstance(v, bool) or not 0 <= v <= top:
                errs.append(f"{w}: {k} is a whole number from 0 to {top} (got {v!r})")
        want = 1 if i == len(entries) else 0
        if o.get("s") is not None and o.get("s") != want:
            errs.append(f"{w}: s is {want} here (1 only on the bottom entry, RFC 3032 §2.1), not {o.get('s')!r}")
    return errs


def _fig_address_errors(spec: dict) -> list[str]:
    import ipaddress
    raw = str(spec.get("address") or "").strip()
    try:
        addr = ipaddress.ip_address(re.sub(r"/\d+$", "", raw))
    except ValueError:
        return [f"address: {raw!r} is not an IPv4 or IPv6 address"]
    total, errs, used = addr.max_prefixlen, [], 0
    parts = spec.get("parts")
    if not isinstance(parts, list) or not parts:
        return ["address: needs a parts: list (from the left, each with name and bits)"]
    for i, p in enumerate(parts, 1):
        w = f"part {i}" + (f" ({p.get('name')})" if isinstance(p, dict) and p.get("name") else "")
        if not isinstance(p, dict) or not p.get("name"):
            errs.append(f"{w}: needs a name")
            continue
        errs += [f"{w}: unknown key '{k}'" for k in p if k not in FIG_ADDR_PART_KEYS]
        b = p.get("bits")
        if not isinstance(b, int) or isinstance(b, bool) or b < 1:
            errs.append(f"{w}: bits is a whole number of bits (got {b!r})")
        else:
            used += b
    if used > total:
        errs.append(f"address: the parts add up to {used} bits; an IPv{addr.version} address has {total}")
    if spec.get("binary") and addr.version != 4:
        errs.append("address: binary: true is for IPv4 addresses (an IPv6 address is 128 bits, too wide)")
    return errs


def _fig_hex_errors(hexs, fields: list) -> list[str]:
    """hex: on a header figure: whole bytes, as many as the fields (at least those before a variable one)."""
    if not isinstance(hexs, str):
        return ["hex: quote the bytes (hex: \"03 06 40 00\"): unquoted, YAML may read them as a number"]
    t = re.sub(r"[\s:,.\-]+", "", re.sub(r"0x", "", hexs, flags=re.I))
    if not t or not re.fullmatch(r"[0-9a-fA-F]+", t) or len(t) % 2:
        return [f"hex: give whole bytes in hex, e.g. \"45 00 00 54\" (got {hexs[:40]!r})"]
    n, fixed, open_ = len(t) // 2, 0, False
    for f in fields:
        bits = _fig_size(f, "")[0] if isinstance(f, dict) else None
        if bits is None:
            open_ = True
            break
        fixed += bits
    if not open_ and n != fixed // 8:
        return [f"hex: {n} bytes, but the fields add up to {fixed // 8}"]
    if open_ and n < fixed // 8:
        return [f"hex: {n} bytes, fewer than the {fixed // 8} before the first variable field"]
    return []


def _fig_size(f: dict, where: str) -> tuple[int | None, str | None]:
    """(bits, None) for a fixed size, (None, None) for a variable one, or (None, error)."""
    if ("bits" in f) == ("bytes" in f):
        return None, f"{where}: give bits or bytes (one of them)"
    unit = "bits" if "bits" in f else "bytes"
    v = f[unit]
    if isinstance(v, int) and not isinstance(v, bool) and v >= 0:     # 0: an empty field (a keepalive's data)
        return (v if unit == "bits" else v * 8), None
    if v in ("var", "variable") or (isinstance(v, str) and re.fullmatch(r"\d+\s*[-–]\s*\d+", v)):
        return None, None
    return None, f"{where}: {unit} must be a whole number (0 for an empty field), \"var\" or a range like \"46-1500\" (got {v!r})"


def figure_errors(body: str, line0: int | None = None) -> list[str]:
    """Problems with one ```figure block (its YAML source); line0 is the README line of its ``` fence."""
    # YAML reads 0x8100 as the number 33024, and the figure would show that: values in hex must be quoted
    if re.search(r"\b(value|note)\s*:\s*0x[0-9a-fA-F]", body):
        return ["a hex value must be quoted (value: \"0x8100\"): unquoted, YAML turns it into a decimal number"]
    try:
        spec = load_block(body)
    except yaml.YAMLError as e:
        return [yaml_block_error(e, body, line0)]
    if not isinstance(spec, dict):
        return ["a figure is a YAML mapping with a type:"]
    kind = spec.get("type")
    if kind not in FIG_KEYS:
        return [f"figure type {kind!r} is not one of {', '.join(FIG_KEYS)}"]
    errs = [f"unknown key '{k}' (a {kind} figure takes {', '.join(sorted(FIG_KEYS[kind]))})" for k in spec if k not in FIG_KEYS[kind]]
    if not spec.get("title"):
        errs.append("needs a title: (it names the figure for screen readers too)")
    if kind == "labels":
        if ("entries" in spec) == ("hops" in spec):
            return errs + ["labels: give entries: (one stack) or hops: (a stack per hop), not both"]
        if "entries" in spec:
            if not isinstance(spec["entries"], list) or not spec["entries"]:
                return errs + ["labels: entries is a list, top label first"]
            return errs + _fig_label_errors(spec["entries"], "labels:")
        hops = spec["hops"]
        if not isinstance(hops, list) or not hops:
            return errs + ["labels: hops is a list"]
        for i, h in enumerate(hops, 1):
            if not isinstance(h, dict) or not h.get("at"):
                errs.append(f"hop {i}: needs at: (where on the path, e.g. \"r1 → r2\")")
                continue
            errs += [f"hop {i}: unknown key '{k}' (a hop takes at, labels, payload)" for k in h if k not in ("at", "labels", "payload")]
            errs += _fig_label_errors(h.get("labels") or [], f"hop {i}")
        return errs
    if kind == "address":
        return errs + _fig_address_errors(spec)
    if kind == "header":
        fields = spec.get("fields")
        if not isinstance(fields, list) or not fields:
            return errs + ["header: needs a fields: list"]
        width = spec.get("width", 32)
        if width not in (8, 16, 32):
            errs.append("header: width is 8, 16 or 32 bits per row")
            width = 32
        fixed, var, pos = 0, 0, 0
        for i, f in enumerate(fields, 1):
            where = f"field {i}" + (f" ({f.get('name')})" if isinstance(f, dict) and f.get("name") else "")
            if not isinstance(f, dict) or not f.get("name"):
                errs.append(f"{where}: needs a name")
                continue
            errs += [f"{where}: unknown key '{k}'" for k in f if k not in FIG_FIELD_KEYS]
            bits, e = _fig_size(f, where)
            if e:
                errs.append(e)
            elif bits is None:
                var, pos = var + 1, 0          # a variable field ends its row
            else:
                if bits == 0 and pos:
                    errs.append(f"{where}: a 0-byte field starts a row: the fields before it end part-way through one")
                fixed, pos = fixed + bits, (pos + bits) % width
        if not var and fixed % 8:
            errs.append(f"header: the fields add up to {fixed} bits, not whole bytes")
        if "hex" in spec and not errs:
            errs += _fig_hex_errors(spec["hex"], fields)
        return errs
    layers = spec.get("layers")
    if not isinstance(layers, list) or not layers:
        return errs + ["stack: needs a layers: list (outermost first)"]
    names = []
    for i, l in enumerate(layers, 1):
        if not isinstance(l, dict) or not l.get("name"):
            errs.append(f"layer {i}: needs a name")
            continue
        names.append(str(l["name"]))
        errs += [f"layer {i} ({l['name']}): unknown key '{k}'" for k in l if k not in FIG_LAYER_KEYS]
        if "bits" in l or "bytes" in l:
            e = _fig_size(l, f"layer {i} ({l['name']})")[1]
            if e:
                errs.append(e)
    if len(set(names)) != len(names):
        errs.append("stack: two layers share a name")
    hops = spec.get("hops") or []
    if not isinstance(hops, list):
        return errs + ["stack: hops is a list"]
    for i, h in enumerate(hops, 1):
        if not isinstance(h, dict) or not h.get("at"):
            errs.append(f"hop {i}: needs at: (where on the path, e.g. \"r1 → r2\")")
            continue
        errs += [f"hop {i}: unknown key '{k}' (a hop takes at, values, drop)" for k in h if k not in ("at", "values", "drop")]
        for k in (h.get("values") or {}):
            if str(k) not in names:
                errs.append(f"hop {i}: values names '{k}', which is not a layer")
        for k in (h.get("drop") or []):
            if str(k) not in names:
                errs.append(f"hop {i}: drop names '{k}', which is not a layer")
    return errs


def figure_lint(text: str) -> list[str]:
    errs = []
    for n, m in enumerate(re.finditer(r"^```figure[^\n]*\n(.*?)^```", text, re.S | re.M), 1):
        errs += [f"README: figure {n}: {e} (ICD §6.6)" for e in figure_errors(m.group(1), _line_of(text, m.start()))]
    return errs


# ```quiz blocks (ICD §6.7): one "Check your understanding" question, checked the same way quiz.js does
QUIZ_KEYS, QUIZ_CHOICE_KEYS = ("question", "choices", "multi"), ("text", "correct", "why")


SEALED = ("/pyite-init.sh", "/pyite-radios.sh")   # a node's setup scripts, bound read-only from configs/
# Each is a bind mount, so rm alone fails (busy): unmount it, then remove the empty file docker made for it.
# Prints the scripts still there (a node without CAP_SYS_ADMIN can't unmount).
def seal_sh(paths=SEALED) -> str:
    # an image without umount (Keycloak's UBI micro base) carries BusyBox's
    return ("for f in " + " ".join(paths) + "; do [ -e \"$f\" ] || continue; { umount \"$f\" || busybox umount \"$f\"; } 2>/dev/null; "
            "rm -f \"$f\" 2>/dev/null; [ -e \"$f\" ] && echo \"$f\"; done; true")


# What a learner on the node could still read a setup script through: the file, or a process holding it open.
EXPOSED_SH = ("for f in " + " ".join(SEALED) + "; do [ -e \"$f\" ] && echo \"file $f\"; done; "
              "for d in /proc/[0-9]*/fd/*; do case \"$(readlink \"$d\" 2>/dev/null)\" in "
              + "|".join(f"*{p}*" for p in SEALED) + ") echo \"open $d\";; esac; done; true")


def exposed(lab) -> list[str]:
    """`node: what` for each way a troubleshooting lab's setup script is still readable on a node (the
    strict test, scripts/test-labs.py, fails the lab on any). Empty for other labs."""
    if not is_troubleshooting(lab):
        return []
    out = []
    for n in lab.nodes:
        try:
            r = sh(["docker", "exec", "-u", "0", lab.container(n), "sh", "-c", EXPOSED_SH], timeout=30)
        except subprocess.TimeoutExpired:
            out.append(f"{n}: no answer")
            continue
        out += [f"{n}: {line}" for line in r.stdout.splitlines() if line.strip()]
        if r.returncode:
            out.append(f"{n}: exit {r.returncode}")
    return out


def seal(lab, nodes=None) -> list[str]:
    """Take a troubleshooting lab's setup scripts off its nodes once they ran (Gitea #1854): each one
    plants that node's faults, so `cat /pyite-init.sh` would solve the tickets. containerlab's exec runs
    them before deploy returns (the guest VM's pyite-vm init too), and nothing reads them afterwards:
    checks, solve and verify work on the node's state. Other labs keep them (basics-linux-scripting
    reads /pyite-init.sh). A restarted container gets its binds back, so labctl agent seals it again.
    Returns the nodes where a script is still readable."""
    if not is_troubleshooting(lab):
        return []
    left = []
    for n in nodes if nodes is not None else list(lab.nodes):
        try:
            r = sh(["docker", "exec", "-u", "0", lab.container(n), "sh", "-c", seal_sh()], timeout=30)
        except subprocess.TimeoutExpired:
            left.append(n)
            continue
        if r.returncode or r.stdout.strip():
            left.append(n)
    return left


def troubleshooting_lint(lab) -> list[str]:
    """A troubleshooting lab plants its faults in its nodes' setup scripts, which labctl takes off the nodes
    once they ran (seal, #1854). A node's own exec: lines stay in the .clab.yml, which the VS Code extension
    shows, so they go into the node's script instead (an FRR node: an `init:` script beside its config)."""
    errs = []
    flag = (lab.data or {}).get("troubleshooting")
    if flag is not None and not isinstance(flag, bool) and flag != "drill":
        errs.append("troubleshooting: must be true, false or drill")
    if not is_troubleshooting(lab):
        return errs
    for n, spec in lab.nodes.items():
        if spec.get("exec"):
            errs.append(f"node {n}: a troubleshooting lab keeps node setup in the node's script, not exec: (the "
                        f".clab.yml shows it, and so the faults; #1854)")
    return errs


def is_troubleshooting(lab) -> bool:
    """A troubleshooting lab: its tickets hide faults, so it gets no quizzes, play steps, levers or runs
    (Gitea #73). Every guard asks this, never the id's suffix: `*-troubleshooting-frr`,
    `inet-troubleshooting-2` and the tshoot-* ticket labs count too; the tshoot readings and primer don't.
    `troubleshooting: true` in lab.yaml makes any other lab one, `false` takes it out, and `drill` makes it an
    incident drill: a troubleshooting lab whose workbook may keep quizzes on the process (is_drill)."""
    d = getattr(lab, "data", None) or {}
    if d.get("type") == "reading":
        return False
    flag = d.get("troubleshooting")   # lab.yaml says so (true, or drill for an incident drill, #1854); else its id
    if isinstance(flag, bool) or flag == "drill":
        return flag is not False
    return "troubleshooting" in lab.id or lab.id.startswith("tshoot-")


def is_drill(lab) -> bool:
    """An incident drill (`troubleshooting: drill`, ICD §6.7): faults sealed and no play steps, like any
    troubleshooting lab, but its Parts may close with quizzes, which must not name the fault."""
    return (getattr(lab, "data", None) or {}).get("troubleshooting") == "drill"


def quiz_errors(body: str) -> list[str]:
    """Errors in one ```quiz block's YAML: a question, 2-5 choices, each with text and why, one correct."""
    try:
        spec = load_block(body)
    except yaml.YAMLError as e:
        return [f"not valid YAML: {str(e).splitlines()[0]}"]
    if not isinstance(spec, dict):
        return ["a quiz is a YAML mapping with question: and choices:"]
    errs = [f"unknown key '{k}' (a quiz takes {', '.join(QUIZ_KEYS)})" for k in spec if k not in QUIZ_KEYS]
    if spec.get("multi"):
        errs.append("multi: true is reserved for later; a quiz has exactly one right choice for now")
    q = spec.get("question")
    if not isinstance(q, (str, int, float)) or not str(q).strip():
        errs.append("needs a question: (one line of text)")
    choices = spec.get("choices")
    if not isinstance(choices, list):
        return errs + ["needs a choices: list (2 to 5 choices)"]
    if not 2 <= len(choices) <= 5:
        errs.append(f"has {len(choices)} choices; give 2 to 5")
    right, seen = 0, set()
    for i, c in enumerate(choices, 1):
        if not isinstance(c, dict):
            errs.append(f"choice {i}: is a mapping with text: and why: (and correct: true on the right one)")
            continue
        errs += [f"choice {i}: unknown key '{k}' (a choice takes {', '.join(QUIZ_CHOICE_KEYS)})" for k in c if k not in QUIZ_CHOICE_KEYS]
        for k in ("text", "why"):
            v = c.get(k)
            if not isinstance(v, (str, int, float)) or not str(v).strip():
                errs.append(f"choice {i}: needs {k}:" + (" (why this choice is right or wrong, 1-2 sentences)" if k == "why" else ""))
        if "correct" in c and not isinstance(c["correct"], bool):
            errs.append(f"choice {i}: correct is true or false, not {c['correct']!r}")
        right += c.get("correct") is True
        t = str(c.get("text", "")).strip().lower()
        if t and t in seen:
            errs.append(f"choice {i}: the same text as an earlier choice")
        seen.add(t)
    if right != 1:
        errs.append(f"{right} choices are marked correct: true; exactly one must be")
    return errs


def quiz_lint(text: str, troubleshooting: bool = False) -> list[str]:
    """Every ```quiz block in a README, with its line number. Troubleshooting labs have none (they could hint
    at the fault)."""
    errs = []
    for m in FENCE_RE.finditer(text):
        if (m.group(1).split()[:1] or [""])[0] != "quiz":
            continue
        where = f"README line {text.count(chr(10), 0, m.start()) + 1}: quiz"
        if troubleshooting:
            errs.append(f"{where}: troubleshooting labs have no quiz blocks: a question could hint at the fault (ICD §6.7)")
            continue
        errs += [f"{where}: {e} (ICD §6.7)" for e in quiz_errors(m.group(2))]
    return errs


def validate_workbook(lab: Lab) -> list[str]:
    """Lint README.md against the rules in docs/WORKBOOK_ICD.md that a machine can check."""
    readme = lab.path / "README.md"
    if not readme.exists():
        return ["README.md (the workbook) is missing"]
    text = readme.read_text()
    errs = mermaid_lint(text) + figure_lint(text) + quiz_lint(text, is_troubleshooting(lab) and not is_drill(lab)) + hash_cut_lint(text)
    prose = FENCE_RE.sub("", text)
    # ICD §1.2: teach, don't recite. Folds, tables, headings and the reference list don't count.
    if not lab.data.get("builder"):
        paras = prose_blocks(text)
        for p in paras:
            n = len(p.split())
            if n > PARA_MAX:
                errs.append(f"README: {n}-word paragraph (max {PARA_MAX}, ICD §1.2): \"{' '.join(p.split()[:8])}…\"")
    h1 = re.findall(r"^# (.+)$", prose, re.M)
    if len(h1) != 1:
        errs.append(f"README: needs exactly one '# Title' line (found {len(h1)})")
    # labs made in the lab builder are personal sandboxes; curriculum labs follow the full outline
    required = ("## Scenario", "## Verify") if lab.data.get("builder") else ("## Scenario", "## Verify", "## Further consideration", "## Reference")
    if lab.series and not is_troubleshooting(lab):
        required += ("## Security lens",)
    for sec in required:
        if not re.search(rf"^{sec}\b", prose, re.M):
            errs.append(f"README: missing '{sec}' section")
    if not any(lab.id.startswith(m) for m in re.findall(r"labctl check ([\w-]+)", text)):
        errs.append(f"README: the Verify section should show `labctl check {lab.id}`")
    adj = {}
    for l in lab.links:
        adj.setdefault(l.a, set()).add(l.b)
        adj.setdefault(l.b, set()).add(l.a)
    ends = {f"{l.a}:{l.a_if}" for l in lab.links} | {f"{l.b}:{l.b_if}" for l in lab.links}
    from . import radios   # a node's radio (sensor:mon0) is a capture point too (ADR-0018)
    radio_ends = frozenset(f"{n}:{i}" for n, names in radios.radio_nodes(lab.nodes).items() for i in names)
    prev_info, prev_end = None, 0
    plays = 0
    for fm in FENCE_RE.finditer(text):
        info, body = fm.group(1).strip(), fm.group(2)
        gap, prev = text[prev_end:fm.start()], prev_info
        prev_info, prev_end = info, fm.end()
        lang = (info.split()[:1] or [""])[0]
        if lang == "vendors":
            errs += [f"README: {e}" for e in _vendor_errors(body, prev, gap)]
            continue
        if lang == "play":
            plays += 1
            errs += [f"README: {e}" for e in _play_errors(lab, body, text[fm.end():], ends, text[:fm.start()])]
            continue
        if lang in ("figure", "quiz"):       # figure_lint and quiz_lint check them
            continue
        if info.split()[:1] == ["mermaid"]:
            first = next((l.strip() for l in body.splitlines() if l.strip() and not l.strip().startswith("%%")), "")
            if first.split()[:1] and first.split()[0] not in MERMAID_TYPES:
                errs.append(f"README: mermaid diagram type '{first.split()[0]}' is not one of {', '.join(MERMAID_TYPES)} (ICD §6.3)")
            continue
        if info.split()[:1] != ["show"]:
            errs += [f"README: {e}" for e in traffic_errors(body, max_secs=60, ecmp=ecmp_cmds(lab))]
        m = PIN_RE.search(" " + info)
        if m and m.group(1) not in lab.nodes:
            errs.append(f"README: code block pinned to unknown node '{m.group(1)}' ({info})")
        if info.split()[:1] != ["show"]:
            continue
        try:
            sb = load_block(body) or {}
        except yaml.YAMLError as e:
            errs.append(f"README: show block {yaml_block_error(e, fm.group(2), _line_of(text, fm.start()))} (ICD §6.1)")
            continue
        errs += [f"README: {e}" for e in show_block_errors(sb, set(lab.nodes), adj, ends, radio_ends=radio_ends)]
        errs += pdu_lint(sb, text, fm)
    if plays and is_troubleshooting(lab):
        errs.append("README: troubleshooting labs have no play steps: playing the fixes gives the tickets away (ICD §6.5)")
    return errs


# ---------------------------------------------------------------- rendering

# Docker gives every Linux node a default route (IPv4 and IPv6) out of eth0, the management network. Lab
# traffic with no route of its own then leaves that way instead of being dropped: a blackhole the lab
# teaches looks fine, and a reachability check can pass before the learner has fixed anything (#90, #67).
# So each Linux node drops those defaults once deployed and ignores router adverts on eth0; the management
# subnet itself stays reachable (labctl, the web proxy and Edgeshark use it). A node that needs the
# default (k3s refuses to start without one) sets `mgmt_default: true` in lab.yaml.
MGMT_CUT = ("sh -c 'while ip route del default dev eth0 2>/dev/null; do :; done; "
            "while ip -6 route del default dev eth0 2>/dev/null; do :; done; "
            "sysctl -qw net.ipv6.conf.eth0.accept_ra=0 2>/dev/null; true'")
PASSTHROUGH = {"image", "env", "binds", "exec", "ports", "cmd", "entrypoint", "type", "labels",
               "mgmt-ipv4", "mgmt-ipv6", "sysctls", "startup-delay", "memory", "cpu", "license", "group"}


def render(lab: Lab) -> Path:
    """Write a containerlab topology for the lab under .run/<lab>/ and return its path. A lab with a
    committed .clab.yml deploys that file (a prefixed session: a renamed copy of it)."""
    lab.run_dir.mkdir(parents=True, exist_ok=True)
    if lab.clab_source:
        from . import clabsrc
        if LABS_DIR not in lab.path.parents:
            # a pack (or a lab elsewhere): deploy what PYITE read from its .clab.yml, which `labctl pack`
            # reviewed (packs.asks), never the file itself: settings PYITE doesn't read would reach containerlab
            topo, _ = clabsrc.build(lab, clabsrc.topo_dir(lab))
            return clabsrc.session_copy(lab.clab_source, lab.clab_name, lab_prefix(), PREFIX_LABEL, lab.topo_file,
                                        raw=topo)
        if lab.topo_file == lab.clab_source:
            return lab.clab_source
        return clabsrc.session_copy(lab.clab_source, lab.clab_name, lab_prefix(), PREFIX_LABEL, lab.topo_file)
    known = kinds()
    cfg_dir = lab.cfg_dir
    nodes = {}
    from . import names   # the lab's names from ipam (#865), as clabsrc writes them
    names_env = names.env(lab)
    daemons = frr_daemons(lab) if any(is_frr(s["kind"]) for s in lab.nodes.values()) else {}
    for name, spec in lab.nodes.items():
        k = known[spec["kind"]]
        node = {"kind": k["clab_kind"], "image": k["image"]}
        if k.get("type"):
            node["type"] = k["type"]
        node["labels"] = {"graph-level": spec.get("level", 1), "nf-kind": spec["kind"]}
        if lab_prefix():   # whose session the lab belongs to: running_labs() goes by it (#252)
            node["labels"][PREFIX_LABEL] = lab_prefix()
        cfg = spec.get("config")
        cfg_path = str(cfg_dir / cfg) if cfg else None
        if cfg_path and k["clab_kind"] == "nokia_srlinux":
            node["startup-config"] = cfg_path
        binds = []
        for b in k.get("binds", []):
            if "{config}" in b:   # a copy per run: a "write memory" in the router must not change the lab (#41)
                run_cfg = lab.run_dir / "configs" / f"{name}.conf"
                run_cfg.parent.mkdir(parents=True, exist_ok=True)
                run_cfg.write_text(Path(cfg_path).read_text() if cfg_path else f"hostname {name}\n")
                b = b.format(config=run_cfg, repo=REPO)
            if b.startswith("{repo}/images/frr/daemons:") and daemons.get(name) is not None:   # #61
                base = REPO / "images/frr/daemons"
                own = lab.run_dir / "daemons" / name
                own.parent.mkdir(parents=True, exist_ok=True)
                own.write_text(frr_daemons_file(base.read_text(), daemons[name]))
                b = f"{own}:" + b.split(":", 1)[1]
            binds.append(b.format(config=cfg_path, repo=REPO))
        if spec["kind"] == "host" and cfg_path:
            binds.append(f"{cfg_path}:/pyite-init.sh:ro")
        init = spec.get("init") if spec["kind"] != "host" else None
        if init:      # a non-host node's setup script (e.g. Linux services on an FRR node), run once deployed
            binds.append(f"{cfg_dir / init}:/pyite-init.sh:ro")
        if spec.get("role") == "tester":       # the defense tests, read-only (security/defense-tests)
            binds.append(f"{REPO}/security/defense-tests:/opt/defense-tests:ro")
            node["labels"]["nf-role"] = "tester"
        if spec.get("radio_init"):   # the node's radio start script, run once labctl hands it its radios (ADR-0018)
            binds.append(f"{cfg_dir / spec['radio_init']}:/pyite-radios.sh:ro")
        if binds:
            node["binds"] = binds
        # kind-level defaults first, then the lab's own node settings; list fields accumulate
        for src in (k.get("node", {}), spec):
            for key, val in src.items():
                if key in PASSTHROUGH:
                    node[key] = val if key not in ("binds", "exec") else node.get(key, []) + list(val)
        if k["clab_kind"] == "linux" and not spec.get("mgmt_default"):   # before the lab's own init (#90, #67)
            node["exec"] = node.get("exec", []) + [MGMT_CUT]
            if names_env:
                node["env"] = {**names_env, **(node.get("env") or {})}
                node["exec"] = node["exec"] + [names.EXEC]
        if spec["kind"] == "host" and cfg_path:
            from .clabsrc import init_exec
            node["exec"] = node.get("exec", []) + [init_exec(node.get("image"))]
        if init:
            node["exec"] = node.get("exec", []) + ["sh /pyite-init.sh"]
        nodes[name] = node
    if not nodes:   # never deploy an empty lab and call it started (#831)
        raise LabError(f"{lab.id}: its topology has no nodes, so there is nothing to start. If PYITE was just "
                       f"updated, restart the PYITE server (in the VM: sudo systemctl restart pyite-ui).")
    topo = {
        "name": lab.clab_name,
        "prefix": PREFIX,
        "topology": {
            "nodes": nodes,
            "links": [{"endpoints": [f"{l.a}:{l.a_if}", f"{l.b}:{l.b_if}"]} for l in lab.links],
        },
    }
    from . import clabsrc
    clabsrc.map_images(topo["topology"], clabsrc.image_tag_map())   # a lab test's own image tags (#1643)
    lab.topo_file.write_text("# generated by labctl from " + str(lab.path / "lab.yaml") + "\n"
                             + yaml.safe_dump(topo, sort_keys=False))
    return lab.topo_file


# ---------------------------------------------------------------- lifecycle

def sh(cmd: list[str], timeout: int = 600, check: bool = False, input: str | None = None,
       env: dict | None = None) -> subprocess.CompletedProcess:
    """`env`: variables added to this process's environment for the command."""
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, check=check, input=input,
                          env={**os.environ, **env} if env else None)


# Test mode (#1633): scripts/test-labs.py sets PYITE_TEST_LIMITS=1 for itself and the labctl it starts. Then a
# long step prints a heartbeat. When the dispatcher also passes its per-lab watchdog limit PYITE_LAB_LIMIT_S (L),
# the deploy and host-solution limits fall under it, deploy max(540, L - 60) and solution max(420, L - 60), so a
# slow step fails with a reason instead of being killed silently. Without L, or without the flag (a learner's
# `labctl start`, the Start button), the limits stay 900 s and 600 s; without the flag there is no heartbeat.
TEST_LIMITS_ENV = "PYITE_TEST_LIMITS"
HEARTBEAT_S = 60                     # test mode: a step still running after this long says so, then every HEARTBEAT_S
DEPLOY_TIMEOUT, DEPLOY_TIMEOUT_TEST = 900, 540            # containerlab deploy: limit, floor under L
HOST_APPLY_TIMEOUT, HOST_APPLY_TIMEOUT_TEST = 600, 420    # a host node's solution step (a cloud lab's ctl runs tofu)


def test_limits() -> bool:
    """Whether labctl runs under the lab tests (PYITE_TEST_LIMITS=1), read at each call."""
    return os.environ.get(TEST_LIMITS_ENV) == "1"


def lab_limit() -> int | None:
    """In test mode, the dispatcher's per-lab watchdog limit PYITE_LAB_LIMIT_S in seconds; else (or unset, or
    not a number) None."""
    if not test_limits():
        return None
    try:
        return int(os.environ.get("PYITE_LAB_LIMIT_S", ""))
    except ValueError:
        return None


def deploy_timeout() -> int:
    """900 s; under a dispatcher limit L, max(540, L - 60) (a k3s lab's 1200 s gives 1140 s)."""
    L = lab_limit()
    return DEPLOY_TIMEOUT if L is None else max(DEPLOY_TIMEOUT_TEST, L - 60)


def host_apply_timeout() -> int:
    """600 s; under a dispatcher limit L, max(420, L - 60): a Kubernetes solution waiting on pods can pass 7 min."""
    L = lab_limit()
    return HOST_APPLY_TIMEOUT if L is None else max(HOST_APPLY_TIMEOUT_TEST, L - 60)


@contextlib.contextmanager
def heartbeat(label: str, every: float | None = None, limit: int | None = None):
    """In test mode, while the block runs longer than `every` seconds, print `labctl: still <label> (<n> s)`
    to stderr every `every` seconds, so a captured, silent step (sh() keeps all output until it returns)
    doesn't look stalled to the dispatcher's watchdog (#1633). The block's own output and result are
    untouched. With `limit`, the line also says the step's limit: `(120 s of 540 s)`. Outside test mode it
    does nothing."""
    if not test_limits():
        yield
        return
    every = HEARTBEAT_S if every is None else every
    done = threading.Event()
    start = time.monotonic()

    def beat():
        while not done.wait(every):
            of = f" of {limit} s" if limit else ""
            print(f"labctl: still {label} ({time.monotonic() - start:.0f} s{of})", file=sys.stderr, flush=True)

    t = threading.Thread(target=beat, name="labctl-heartbeat", daemon=True)
    t.start()
    try:
        yield
    finally:
        done.set()
        t.join(timeout=1)


def running_labs(every_session: bool = False) -> set[str]:
    """The running topologies (containerlab names) of this session: those whose nodes carry this session's
    PYITE_LAB_PREFIX label, or, with no prefix, those without one, so a learner's labs and the web UI never
    see (or stop) a prefixed session's labs (#252). every_session: all of them."""
    r = sh(["docker", "ps", "--format", '{{.Label "containerlab"}}\t{{.Label "pyite-prefix"}}'])
    return parse_running(r.stdout, None if every_session else lab_prefix())


def parse_running(out: str, prefix: str | None) -> set[str]:
    labels: dict[str, set] = {}
    for line in out.splitlines():
        name, _, p = line.partition("\t")
        if name.strip():
            labels.setdefault(name.strip(), set()).add(p.strip())
    if prefix is None:
        return set(labels)
    if prefix:
        return {n for n, ps in labels.items() if prefix in ps}
    return {n for n, ps in labels.items() if ps <= {""}}   # a helper container without labels doesn't count


KERNEL_NEEDS = {   # what a lab's Linux nodes configure -> the kernel modules it needs (Gitea #13)
    "vrf": (r"^\s*vrf\s+\S+|\brouter bgp \d+ vrf\b|\btype\s+vrf\b|\bip vrf\b", ["vrf"]),
    "mpls": (r"\bmpls\b|\bnet\.mpls\.", ["mpls_router", "mpls_iptunnel"]),
    "rxe": (r"\brdma\s+link\s+add\b.*\btype\s+rxe\b", ["rdma_rxe"]),   # Soft-RoCE: RoCEv2 over a veth
    # Geneve (UDP 6081): a gateway load balancer's appliances (cloudsync builds the load balancer's side) (sync2:inspect)
    "geneve": (r"\btype\s+geneve\b", ["geneve"]),
}
# Modules kernel_preflight loads when a lab needs them (modprobe in _module_ok), not listed in the host's boot-time
# list (scripts/host/pyite-modules.conf), so hostcheck doesn't ask for them (sync2:inspect)
ON_DEMAND_MODULES = {"geneve"}


def series_steps(lab: Lab, upto: bool = False, before: bool = False) -> list[Path]:
    """A series step's sibling step folders in series order (the steps: list, else folder numbers):
    all of them, those up to and including this one (upto), or those before it (before)."""
    dirs = children(lab.path.parent)[0]
    if lab.path not in dirs:
        return []
    i = dirs.index(lab.path)
    return dirs[:i] if before else dirs[:i + 1] if upto else dirs


def kernel_needs(lab: Lab) -> list[str]:
    """Kernel modules this lab's FRR and host nodes rely on, read from its files (SR Linux has its own datapath)."""
    dirs = [lab.path]
    if (lab.path.parent / "series.yaml").exists():
        dirs = [lab.path.parent] + series_steps(lab)
    texts = [f.read_text(errors="ignore") for d in dirs for f in [*(d / "configs").glob("*"), *(d / "solution").rglob("*")]
             if f.is_file() and family(lab.nodes.get(f.stem, {}).get("kind")) in ("frr", "host")]
    texts += [str(n.get("sysctls", "")) for n in lab.nodes.values()]
    need = []
    for rx, mods in KERNEL_NEEDS.values():
        if any(re.search(rx, t, re.M) for t in texts):
            need += mods
    from . import radios
    if radios.radio_nodes(lab.nodes):   # simulated Wi-Fi (ADR-0018)
        need.append(radios.MODULE)
    return need


MODULE_ARGS = {"mac80211_hwsim": ["radios=0"]}   # loaded without radios: labctl makes each lab's own (ADR-0018)


def _module_ok(mod: str) -> bool:
    if Path(f"/sys/module/{mod}").exists():
        return True
    return subprocess.run(["modprobe", mod, *MODULE_ARGS.get(mod, [])], capture_output=True).returncode == 0


def kernel_preflight(lab: Lab) -> None:
    """Stop before deploying a lab whose kernel modules can't load, and say how to get them (Gitea #13).
    Without this, a VRF or MPLS lab deploys, then every check fails with no hint why."""
    missing = [m for m in kernel_needs(lab) if not _module_ok(m)]
    if missing:
        rel = os.uname().release
        raise LabError(f"{lab.id} needs the kernel modules {', '.join(missing)}, which kernel {rel} doesn't have. "
                       f"Install them with: sudo apt-get install linux-modules-extra-{rel} linux-image-generic "
                       f"&& sudo modprobe -a {' '.join(missing)} (or run sudo scripts/install.sh again)")


# containerlab (0.83) picks each node's management address itself, from a snapshot of the `clab` network
# taken when its deploy starts, and asks Docker for exactly that address. Two deploys at once (several
# labs started with --keep, from the CLI and the web UI, or from several checkouts) can pick the same
# free address: one of them fails with Docker's "Address already in use" (Gitea #192). So labctl deploys
# one lab at a time, machine-wide, retries on that error (a deploy that doesn't take the lock, from an older
# labctl, may still be running), and never leaves a failed deploy behind.
DEPLOY_LOCK = Path("/run/lock/pyite-clab-deploy.lock")
ADDR_CLASH = "Address already in use"


def _deploy_lock(what: str = ""):
    """The machine-wide containerlab lock (released when the returned file is closed). When another deploy or stop
    holds it, say so and who holds it, and keep saying so while waiting (#2001: a silent wait read as a stuck
    deploy). The holder writes what it is doing into the lock file for the next waiter to name."""
    import fcntl
    for path in (DEPLOY_LOCK, RUN_DIR / "clab-deploy.lock"):
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            f = open(path, "a+")
        except OSError:
            continue
        try:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            try:
                f.seek(0)
                holder = f.read(200).strip() or "another lab"
            except OSError:
                holder = "another lab"
            print(f"labctl: waiting for the deploy lock (held by {holder})", file=sys.stderr, flush=True)
            with heartbeat("waiting for the deploy lock"):
                fcntl.flock(f, fcntl.LOCK_EX)
        try:
            f.seek(0)
            f.truncate()
            f.write(f"{what or 'a containerlab run'}, pid {os.getpid()}\n")
            f.flush()
        except OSError:
            pass
        return f
    return open(os.devnull)


def _lab_containers(lab: Lab) -> dict[str, str]:
    """This lab's containers and their states (running, created, exited ...)."""
    r = sh(["docker", "ps", "-a", "--filter", f"label=containerlab={lab.clab_name}",
            "--format", "{{.Names}} {{.State}}"])
    return dict(line.split(None, 1) for line in r.stdout.splitlines() if " " in line)


def topo_images(topo: dict) -> set[str]:
    """The image each node of a containerlab topology runs: its own, else its group's, kind's or the defaults'."""
    t = (topo or {}).get("topology") or {}
    groups, kinds, defaults = t.get("groups") or {}, t.get("kinds") or {}, t.get("defaults") or {}
    out = set()
    for n in (t.get("nodes") or {}).values():
        n = n or {}
        g = groups.get(n.get("group")) or {}
        k = kinds.get(n.get("kind") or g.get("kind") or defaults.get("kind")) or {}
        img = n.get("image") or g.get("image") or k.get("image") or defaults.get("image")
        if img:
            out.add(img)
    return out


def _missing_images(lab: Lab) -> list[str]:
    """Images the lab needs that are not on this machine. containerlab would pull them at deploy; PYITE runs
    with no internet connection after it is built (Gitea #955), so the install builds and pulls them instead."""
    try:
        imgs = topo_images(_load_yaml(Path(lab.topo_file).read_text()))
    except (OSError, yaml.YAMLError):
        return []
    return sorted(i for i in imgs if sh(["docker", "image", "inspect", "--format", "{{.Id}}", i]).returncode)


def _clab_deploy(lab: Lab, attempts: int = 3) -> subprocess.CompletedProcess:
    """containerlab deploy, one lab at a time; on failure the half-deployed lab is destroyed, so it is not
    listed as running (Gitea #192). Never pulls an image (Gitea #955)."""
    missing = _missing_images(lab)
    if missing:
        raise LabError(f"this lab needs {', '.join(missing)}, which this machine doesn't have. PYITE never downloads "
                       "while it runs: run scripts/install.sh again (or vm/up.sh on a Mac), which builds and pulls "
                       "every lab image.")
    from . import webproxy
    origins = webproxy.origin_env(lab)   # the lab's page origins, for ${PYITE_WEB_ORIGIN_…} in its .clab.yml (#1565)
    for attempt in range(1, attempts + 1):
        with _deploy_lock(f"deploying {lab.id}"):
            try:
                with heartbeat(f"deploying {lab.id}", limit=deploy_timeout()):
                    r = sh(["containerlab", "deploy", "-t", str(lab.topo_file), "--reconfigure"],
                           timeout=deploy_timeout(), **({"env": origins} if origins else {}))
                out = r.stdout + r.stderr
            except subprocess.TimeoutExpired:
                r, out = None, (f"containerlab deploy of {lab.id} timed out after {deploy_timeout()} s"
                                if test_limits() else "containerlab deploy timed out after 900 s")
        if r is not None and not r.returncode:
            states = _lab_containers(lab)
            # never started (or never created): the deploy stopped part-way
            down = sorted(n for n in lab.nodes if states.get(lab.container(n), "missing") in ("missing", "created"))
            if not down:
                return r
            out += f"\nnot started by the deploy: {', '.join(down)}"
        sh(["containerlab", "destroy", "-t", str(lab.topo_file), "--cleanup"], timeout=300)
        if attempt < attempts and ADDR_CLASH in out:
            time.sleep(10)  # another deploy took the address containerlab had picked: again, once it is done
            continue
        raise LabError(f"containerlab deploy failed, so the lab was removed again (start it once more):\n{out}")
    raise LabError("containerlab deploy failed")   # not reached


# A node's setup scripts (the exec: lines, its sealed /pyite-init.sh) run inside containerlab's deploy, which
# reports a failed one but still exits 0, so a lab could come up half built with no error (#1948, #1937):
#   ERRO Failed to execute command command="bash /pyite-init.sh" node=git rc=1
#     stdout=
#     │ …
#     stderr=
#     │ …
# labctl reads those blocks from its own deploys' output and keeps the failed nodes in .run/<lab>/setup.json
# (on the host, never in a node; a node that succeeded leaves nothing there). A deploy labctl doesn't run (the VS
# Code extension, plain containerlab) shows the same lines in its own log.
SETUP_FILE = "setup.json"
SETUP_TAIL = 15     # lines of a failed script's output kept
ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
_KV = re.compile(r'(\w+)=("(?:[^"\\]|\\.)*"|\S+)')


# #2729: an exec line that only deletes a default route which is already gone is not a failed setup. labctl's own
# MGMT_CUT (the node group's first exec) has removed eth0's defaults before a lab's exec lines run, so a lab's own
# `ip route del default dev eth0` finds nothing and exits 2 ("No such process"); before #1948 that was silent.
# Only this exact command with only that answer; any other failure, an init script's included, stays fatal.
_ROUTE_DEL_GONE = re.compile(r"^(?:sh -c ')?ip (?:-6 )?route del default(?: [^;&|'`$()<>]*)?'?$")


def _route_already_gone(command: str, lines: list[str]) -> bool:
    out = [x for x in lines if x.strip()]
    return bool(_ROUTE_DEL_GONE.match(command.strip())) and bool(out) and all(
        x.strip() == "RTNETLINK answers: No such process" for x in out)


def parse_setup_failures(out: str) -> dict[str, dict]:
    """{node: {"command", "rc", "tail"}} for every exec containerlab says failed in a deploy's output (an exec
    that only deleted an already-missing default route is not one, #2729)."""
    blocks: list[dict] = []   # each failed exec, in order
    cur = None
    for raw in ANSI.sub("", out or "").splitlines():
        if "Failed to execute command" in raw:
            kv = {k: (v[1:-1].replace('\\"', '"') if v.startswith('"') else v)
                  for k, v in _KV.findall(raw.split("Failed to execute command", 1)[1])}
            node = kv.get("node")
            if not node:
                cur = None
                continue
            try:
                rc = int(kv.get("rc", ""))
            except ValueError:
                rc = None
            cur = {"node": node, "command": kv.get("command", ""), "rc": rc, "lines": []}
            blocks.append(cur)
            continue
        if cur is None:
            continue
        if not raw.startswith((" ", "\t")):   # the next log line: this block is over
            cur = None
            continue
        line = raw.strip()
        if line in ("stdout=", "stderr="):
            continue
        if line.startswith("\u2502"):   # │, containerlab's quote bar
            cur["lines"].append(line[1:].lstrip() if len(line) > 1 else "")
    failed: dict[str, dict] = {}
    for b in blocks:
        if _route_already_gone(b["command"], b["lines"]):
            continue
        f = failed.get(b["node"])
        if f is None:
            failed[b["node"]] = {"command": b["command"], "rc": b["rc"], "lines": list(b["lines"])}
        else:              # a second failed exec on the same node: keep the first command, add its lines
            f["lines"] += ([f"-- {b['command']}"] if f["lines"] else []) + b["lines"]
    return {n: {"command": f["command"], "rc": f["rc"], "tail": f["lines"][-SETUP_TAIL:]} for n, f in failed.items()}


def record_setup(lab: Lab, out: str) -> dict[str, dict]:
    """Keep this deploy's failed setup scripts (parse_setup_failures), tied to the start post_deploy recorded,
    so a later deploy labctl didn't run (VS Code) never shows an old failure. None failed: no file."""
    failed = parse_setup_failures(out)
    f = lab.run_dir / SETUP_FILE
    if not failed:
        f.unlink(missing_ok=True)
        return {}
    try:
        started = (lab.run_dir / "started").read_text().strip()
    except OSError:
        started = ""
    f.write_text(json.dumps({"started": started, "failed": failed}, indent=1) + "\n")
    return failed


def setup_failed(lab: Lab) -> dict[str, dict]:
    """The running deploy's failed setup scripts: {node: {"command", "rc", "tail"}}; empty when they all
    succeeded, or when the record belongs to an earlier deploy."""
    run_dir = getattr(lab, "run_dir", None)   # a test's stand-in lab may have none
    if run_dir is None:
        return {}
    try:
        rec = json.loads((run_dir / SETUP_FILE).read_text())
        started = (run_dir / "started").read_text().strip()
    except (OSError, ValueError):
        return {}
    return (rec.get("failed") or {}) if rec.get("started") == started else {}


def setup_text(failed: dict[str, dict], tail: bool = True) -> str:
    """`setup failed on git (exit 1), ws1 (exit 2)` and, with tail, each node's last lines."""
    head = "setup failed on " + ", ".join(f"{n} (exit {f['rc'] if f['rc'] is not None else '?'})"
                                          for n, f in sorted(failed.items()))
    if not tail:
        return head
    body = [f"  {n}: {f['command']}" + "".join(f"\n    | {l}" for l in f["tail"] or ["(no output)"])
            for n, f in sorted(failed.items())]
    return head + "\n" + "\n".join(body)


def deploy(lab: Lab) -> str:
    if lab.reading:
        raise LabError(f"{lab.id} is a reading lesson: there is nothing to start")
    missing = sets_missing(lab)
    if missing:
        raise LabError(f"{lab.id} {sets_note(missing)}")
    kernel_preflight(lab)
    image_preflight(lab)
    render(lab)
    mark = lab.run_dir / "deploying"   # labctl agent leaves this deploy's post_deploy to labctl
    mark.write_text(f"{time.time():.0f}")
    (lab.run_dir / SETUP_FILE).unlink(missing_ok=True)
    try:
        r = _clab_deploy(lab)
        post_deploy(lab, force=True)
        record_setup(lab, r.stdout + r.stderr)
    finally:
        mark.unlink(missing_ok=True)
    return r.stdout + r.stderr   # a failed setup script leaves the lab up, to look at: labctl start reports it (#1948)


def image_preflight(lab: Lab) -> None:
    """A lab with a committed .clab.yml needs an FRR image that copies its start config into place
    (images/frr/pyite-start.sh). An image built before that would boot such a lab without its config."""
    if not lab.clab_source or not any(is_frr(s["kind"]) for s in lab.nodes.values()):
        return
    from . import clabsrc
    raw = yaml.safe_load(lab.clab_source.read_text()) or {}
    images = {m.get("image") for m in clabsrc.merged_nodes(raw).values()
              if is_frr((m.get("labels") or {}).get("nf-kind")) and m.get("image")}
    for img in sorted(images):
        r = sh(["docker", "run", "--rm", "--entrypoint", "test", img, "-f", "/usr/lib/frr/pyite-daemons.base"], timeout=60)
        if r.returncode:
            raise LabError(f"{lab.id} needs a newer {img} (it starts from its committed .clab.yml). "
                           f"Rebuild the images: sudo bash /pyite/scripts/install.sh, or "
                           f"docker build --build-context pins=images/pins -t {img} images/frr")


def labctl_deploying(lab: Lab, stale: int = 1200) -> bool:
    """labctl itself is deploying this lab right now (it does the post-deploy steps itself)."""
    try:
        return time.time() - float((lab.run_dir / "deploying").read_text()) < stale
    except (OSError, ValueError):
        return False


def lab_up_since(lab: Lab) -> float | None:
    """When the last of the lab's containers started (epoch seconds); None unless every node runs."""
    names = lab.containers()
    r = sh(["docker", "inspect", "-f", "{{.State.Running}} {{.State.StartedAt}}", *names])
    lines = r.stdout.split()
    if r.returncode or len(lines) != 2 * len(names) or any(x != "true" for x in lines[0::2]):
        return None
    def epoch(t: str) -> float:
        t = re.sub(r"(\.\d{6})\d*", r"\1", t).replace("Z", "+00:00")
        return datetime.fromisoformat(t).timestamp()
    return max(epoch(t) for t in lines[1::2])


def post_deploy(lab: Lab, force: bool = False) -> bool:
    """What a running lab needs once containerlab has deployed it, whoever ran the deploy (labctl, the VS
    Code extension, `containerlab deploy`): nodes ready, start time, control-plane history, crafted traffic.
    Without force it does nothing when it already ran for this deploy (labctl agent calls it on every
    deploy it sees). Returns whether it ran."""
    import fcntl
    lab.run_dir.mkdir(parents=True, exist_ok=True)
    with open(lab.run_dir / "post-deploy.lock", "w") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX)
        started = lab.run_dir / "started"
        if not force:
            up = lab_up_since(lab)
            try:
                done = float(started.read_text())
            except (OSError, ValueError):
                done = 0.0
            if up is None or done >= up:
                return False
        wait_ready(lab)
        from . import radios   # the lab's simulated Wi-Fi radios, into its nodes (ADR-0018)
        note = radios.setup(lab)
        if note:
            print(note, file=sys.stderr)
        left = seal(lab)   # after every setup script ran: a troubleshooting lab's scripts hold its faults (#1854)
        if left:
            print(f"note: setup scripts still readable on {', '.join(left)} (the tickets' faults show there)",
                  file=sys.stderr)
        try:   # when the lab came up: the "BGP still converging" hint counts from here (peers.bgp_wait)
            started.write_text(f"{time.time():.0f}")
        except OSError:
            pass
        from . import history   # control-plane flow history starts with the lab (ICD §8.7)
        history.clear(lab)
        history.ensure(lab)
        from . import webproxy   # Service pages (web: service:) get their port-forward now (#1483)
        try:
            webproxy.start_forwards(lab)
        except (LabError, OSError, subprocess.SubprocessError):
            pass   # retried when the page is opened
        from . import traffic   # crafted flows (ADR-0015) run from the start, like the labs' real apps
        try:
            traffic.start(lab)
        except (LabError, OSError, subprocess.SubprocessError):
            pass   # never fail a deploy over test traffic: `labctl traffic <lab> start` retries
        return True


def topo_up(lab: Lab, running: set | None = None) -> bool:
    """The lab's containers are up (for a series, at any of its labs)."""
    return lab.clab_name in (running_labs() if running is None else running)


def is_running(lab: Lab, running: set | None = None) -> bool:
    """This lab's state is live: its topology is up and, for a series, the series is at this lab."""
    running = running_labs() if running is None else running
    if lab.clab_name not in running:
        return False
    return not lab.series or series_step(lab) == lab.series["step"]


def series_step(lab: Lab) -> int | None:
    """The lab a running series is at (1-based), or None."""
    try:
        return int((lab.run_dir / "step").read_text())
    except (OSError, ValueError):
        return None


def series_goto(lab: Lab, redeploy: bool = False) -> list[str]:
    """Bring a series' topology to the start of `lab`: deploy if needed (or when going back), then
    apply the solutions of the labs in between. Returns the ids of the labs whose solutions it applied.
    After a fresh deploy, solutions wait for the lab's LDP sessions (wait_ldp).
    A series with `next: redeploy` (series.yaml) also redeploys when it moves on: every lab then starts
    from the reference state, the earlier labs' solutions on clean nodes, not on the learner's own work
    (Gitea #1052: solutions that commit to a Git server opened duplicate pull requests on top of it)."""
    step, at = lab.series["step"], series_step(lab)
    up = lab.clab_name in running_labs()
    fresh = redeploy or not up or at is None or at > step \
        or (lab.series.get("next") == "redeploy" and at < step)
    if fresh:
        if up:
            destroy(lab)
        deploy(lab)
        at = 1
    labs = {l.series["step"]: l for l in load_series(lab.series["path"])}
    applied = []
    if fresh and at < step:   # a running series has long settled: Next lab doesn't wait
        wait_ldp(lab)   # solutions after LDP's label blocks, so VPN labels match every start (Q78)
    for n in range(at, step):
        solve(labs[n])
        applied.append(labs[n].id)
    (lab.run_dir / "step").write_text(str(step))
    return applied


def ldp_nodes(lab: Lab) -> dict[str, dict]:
    """The nodes whose startup config runs LDP, with their kind's `ldp:` entry (images.yaml)."""
    out = {}
    for n, spec in lab.nodes.items():
        ldp = (kinds().get(spec.get("kind")) or {}).get("ldp")
        cfg = spec.get("config")
        if ldp and cfg and (lab.cfg_dir / cfg).is_file() \
                and re.search(ldp["config"], (lab.cfg_dir / cfg).read_text(errors="ignore"), re.M):
            out[n] = ldp
    return out


def _ldp_states(text: str) -> list[str]:
    """Every session `state` in an LDP neighbor JSON reply (empty when it doesn't parse)."""
    try:
        data = json.loads(text or "null")
    except ValueError:
        return []
    found, todo = [], [data]
    while todo:
        o = todo.pop()
        if isinstance(o, dict):
            found += [str(v) for k, v in o.items() if k == "state" and not isinstance(v, (dict, list))]
            todo += [v for v in o.values() if isinstance(v, (dict, list))]
        elif isinstance(o, list):
            todo += o
    return found


LDP_WAIT = 90   # seconds; a lab whose LDP never comes up still starts, only later


def wait_ldp(lab: Lab, timeout: int = LDP_WAIT, every: float = 3) -> bool:
    """Wait until every LDP node has sessions and all of them are up, seen on two polls in a row.

    ldpd asks zebra for label blocks as the IGP brings in routes; bgpd asks when a solution turns on
    VPN labels. Applied before LDP settles, a solution gets whichever block is next, so the VPN label
    differs between starts (Q78). The sessions come up once the IGP has converged, after ldpd's blocks
    (measured: second block at ~30 s, sessions at ~35 s). True when they are up (or nothing runs LDP).
    """
    nodes = ldp_nodes(lab)
    if not nodes:
        return True
    deadline, streak = time.time() + timeout, 0
    while True:
        up = True
        for n, ldp in nodes.items():
            states = _ldp_states(run(lab, n, ldp["neighbors"], timeout=20).stdout)
            if not states or any(s != ldp.get("up", "OPERATIONAL") for s in states):
                up = False
                break
        streak = streak + 1 if up else 0
        if streak >= 2:
            return True
        if time.time() >= deadline:
            return False
        time.sleep(every)


def series_lab(lab: Lab, step: int) -> Lab:
    """Another lab of the same series, by its 1-based step."""
    labs = load_series(lab.series["path"])
    if not 1 <= step <= len(labs):
        raise LabError(f"series {lab.series['id']} has labs 1-{len(labs)}, not {step}")
    return labs[step - 1]


def current_lab(lab: Lab) -> Lab:
    """For a running series, the lab it is at; otherwise the lab itself."""
    at = series_step(lab) if lab.series else None
    return series_lab(lab, at) if at else lab


def start(lab: Lab) -> list[str]:
    """Deploy a lab; a series lab joins (or builds) its series' running topology at that lab."""
    if lab.series:
        return series_goto(lab)
    deploy(lab)
    return []


def reset(lab: Lab) -> list[str]:
    """Redeploy a lab from scratch; a series comes back at the start of `lab` (earlier labs' solutions
    reapplied). Returns the ids of the labs whose solutions it applied."""
    if lab.series:
        return series_goto(lab, redeploy=True)
    if lab.clab_name in running_labs():
        destroy(lab)
    deploy(lab)
    return []


STOP_NOTE = "note: "   # destroy() lines labctl stop prints (the rest is containerlab's own output)


def destroy(lab: Lab) -> str:
    from . import history
    history.stop(lab)
    (lab.run_dir / SETUP_FILE).unlink(missing_ok=True)
    if not lab.topo_file.exists():
        render(lab)
    # One containerlab at a time, as for deploys: both rewrite the VM's /etc/hosts and the lab's clab-<name>/
    # folder, and a stop that ran alongside another session's deploy once said "destroying" and left a
    # series' containers up (#623).
    with _deploy_lock(f"stopping {lab.id}"):
        out = nfs_unmount(lab)
        anon = _anon_volumes(lab)
        r = sh(["containerlab", "destroy", "-t", str(lab.topo_file), "--cleanup"], timeout=300)
        out += r.stdout + r.stderr
        if _lab_containers(lab):   # left containers behind, running or not (#529, #623): once more
            r = sh(["containerlab", "destroy", "-t", str(lab.topo_file), "--cleanup"], timeout=300)
            out += r.stdout + r.stderr
        left = sorted(_lab_containers(lab))
        if left:   # still there: remove them by their lab label, so a stop never leaves a lab half up
            rm = sh(["docker", "rm", "-f", *left])
            if _lab_containers(lab):
                raise LabError(f"{lab.id}: containerlab destroy left containers ({', '.join(left)}) and docker rm "
                               f"could not remove them: {(rm.stderr or r.stderr or r.stdout).strip()[-500:]}")
            out += (f"\n{STOP_NOTE}containerlab destroy (exit {r.returncode}) left {', '.join(left)}; removed them with "
                    f"docker rm -f: {(r.stderr or r.stdout).strip()[-300:]}")
        if anon:   # containerlab --cleanup leaves the nodes' anonymous volumes (pyite/kube: ~260 MB a node, #1533)
            sh(["docker", "volume", "rm", *anon])
    return out + post_destroy(lab)


ANON_VOLUME = re.compile(r"^[0-9a-f]{64}$")


def _anon_volumes(lab: Lab) -> list[str]:
    """The anonymous volumes (Docker's 64-hex names, from an image's VOLUME line) of the lab's containers, so a
    stop can remove them with the containers. Named volumes are left alone."""
    names = list(_lab_containers(lab))
    if not names: return []
    r = sh(["docker", "inspect", "-f", '{{range .Mounts}}{{if eq .Type "volume"}}{{.Name}} {{end}}{{end}}', *names])
    return sorted({v for v in r.stdout.split() if ANON_VOLUME.match(v)})


PROC = Path("/proc")


def nfs_unmount(lab: Lab) -> str:
    """Unmount the NFS file systems mounted in the lab's running containers, before containerlab removes them
    (Gitea #866): it removes them all at once, and a container whose NFS server goes first can't exit in time,
    its processes waiting on a server that is gone. Read from each container's first process's mounts, so a lab
    without NFS costs one docker inspect."""
    running = [c for c, state in _lab_containers(lab).items() if state == "running"]
    if not running:
        return ""
    r = sh(["docker", "inspect", "-f", "{{.Name}} {{.State.Pid}}", *running])
    clients, servers = [], []
    for line in r.stdout.split("\n"):
        name, _, pid = line.strip().lstrip("/").partition(" ")
        try:
            kinds = {m.split()[2] for m in (PROC / pid / "mounts").read_text().splitlines()
                     if len(m.split()) > 2} if pid.isdigit() else set()
        except OSError:
            continue
        if kinds & {"nfs", "nfs4"}:
            clients.append(name)
        if "nfsd" in kinds:   # a kernel NFS server runs here: its threads, in the container's network namespace,
            servers.append(name)   # held the container's exit for minutes when it was killed
    for name in clients:
        sh(["docker", "exec", name, "umount", "-a", "-f", "-l", "-t", "nfs,nfs4"], timeout=60)
    for name in servers:   # after the clients, which would otherwise wait on it
        sh(["docker", "exec", name, "rpc.nfsd", "0"], timeout=60)
    done = [f"unmounted NFS in {', '.join(clients)}"] * bool(clients) + [f"stopped the NFS server in {', '.join(servers)}"] * bool(servers)
    return f"{STOP_NOTE}{' and '.join(done)} first\n" if done else ""


def post_destroy(lab: Lab) -> str:
    """Clean up after a lab is gone, whoever destroyed it (labctl, the VS Code extension, containerlab):
    series step, start time, lever values, the last run's readings, AppArmor namespaces of nodes that are gone,
    the VM clock, the lab's disks. Safe to run twice."""
    from . import history
    history.stop(lab)
    (lab.run_dir / "step").unlink(missing_ok=True)
    (lab.run_dir / "started").unlink(missing_ok=True)
    (RUN_DIR / "levers" / f"{lab.id}.json").unlink(missing_ok=True)   # the Runs tab's lever values: back to the lab's own
    (RUN_DIR / "measure" / f"{lab.clab_name}.ready.json").unlink(missing_ok=True)   # what the last run saw (convergence.py)
    gone = apparmor_ns_reset()
    left = clock_reset()
    out = f"\n{STOP_NOTE}removed the AppArmor namespaces of nodes that are gone: {', '.join(gone)}" if gone else ""
    out += f"\n{STOP_NOTE}reset the VM clock frequency this lab left at {left:+.1f} ppm" if left else ""
    from . import radios   # the kernel removes the lab's radios with its nodes: say so if one is left (ADR-0018)
    out += radios.after_destroy(lab)
    return out + disks_release(lab)


# ---------------------------------------------------------------- AppArmor namespaces of lab nodes (32-linux-security)
# A pyite/linux node that teaches AppArmor gets a policy namespace of its own in the VM's kernel, pyite-<container
# name> (images/linux/pyite-apparmor). Its unit removes it when the node shuts down cleanly, but containerlab's
# destroy doesn't give systemd that chance, so whatever destroyed the lab, the namespaces of nodes that no longer
# exist are removed here. The VM's own profiles and root namespace are never touched.
AA_NS_DIR = Path("/sys/kernel/security/apparmor/policy/namespaces")


def apparmor_ns_reset() -> list[str]:
    """Remove every pyite-* AppArmor namespace whose node container no longer exists; returns their names."""
    try:
        names = sorted(d.name for d in AA_NS_DIR.iterdir() if d.name.startswith("pyite-"))
    except OSError:   # no AppArmor, no securityfs, or not root
        return []
    if not names:
        return []
    r = sh(["docker", "ps", "-a", "--format", "{{.Names}}"])
    if r.returncode != 0:
        return []
    alive = set(r.stdout.split())
    gone = [n for n in names if n[len("pyite-"):] not in alive]
    removed = []
    for n in gone:
        try:
            (AA_NS_DIR.parent.parent / ".remove").write_text(f":{n}:")   # ":ns:" names a whole namespace
            removed.append(n)
        except OSError:
            pass
    return removed


# ---------------------------------------------------------------- a lab's disks (Gitea #846)
# A storage lab's disks are image files attached as loop devices, with partitions, LVM volumes (device-mapper)
# and swap on them. Loop devices, device-mapper and swap belong to the VM's kernel, not to the container, and
# containerlab removes containers by force, so nothing inside one can clean up: the devices would stay
# attached to the deleted image files, and swap on them would stay on for the whole VM. A lab keeps its images
# under /var/lib/pyite-disks/<container name>/, and the kernel records that path as each loop device's backing
# file, so after the lab is gone post_destroy releases exactly the loop devices whose backing file has one of
# the lab's container names as a path component, and what sits on them. Other labs' devices are left alone.
DISKS_DIR = "/var/lib/pyite-disks"   # inside a lab container
SYS_BLOCK = Path("/sys/block")
PROC_SWAPS = Path("/proc/swaps")


def _holders(kname: str) -> list[str]:
    """The block devices built on one (device-mapper volumes on a loop device, a partition or a volume)."""
    d = SYS_BLOCK / kname if (SYS_BLOCK / kname).exists() else next(SYS_BLOCK.glob(f"*/{kname}"), None)
    return sorted(p.name for p in (d / "holders").iterdir()) if d and (d / "holders").is_dir() else []


LVM_VG_UUID_END = len("LVM-") + 32


def _dm_uuid(kname: str) -> str:
    try:
        return (SYS_BLOCK / kname / "dm" / "uuid").read_text().strip()
    except OSError:
        return ""


def lab_loops(lab: Lab) -> list[str]:
    """The loop devices (loop3 ...) whose backing file lives in a folder named after one of the lab's containers."""
    names, loops = set(lab.containers()), []
    for d in sorted(SYS_BLOCK.glob("loop*")):
        try:
            backing = (d / "loop" / "backing_file").read_text().strip()
        except OSError:
            continue   # not attached
        if names & set(Path(backing.removesuffix(" (deleted)")).parts):
            loops.append(d.name)
    return loops


SWAP_MOUNT_DIR = Path("/run")


def _swap_files_off(devices: list[str]) -> list[str]:
    """Swap files on the lab's file systems. /proc/swaps names one by its path from the root of a file system that
    went with the container's mounts, and it holds that file system, and so the loop device, open. Mounting the
    file system again here gives back the same one, where the file can be named for swapoff. Returns what was
    turned off."""
    try:
        files = [ln.split()[0] for ln in PROC_SWAPS.read_text().splitlines()[1:] if ln.split()[1:2] == ["file"]]
    except OSError:
        return []
    off: list[str] = []
    for k in devices if files else []:
        kind = sh(["blkid", "-p", "-o", "value", "-s", "TYPE", f"/dev/{k}"]).stdout.strip()
        if not kind or kind in ("swap", "LVM2_member"):
            continue
        d = tempfile.mkdtemp(prefix="pyite-disks-release.", dir=SWAP_MOUNT_DIR)
        try:
            if sh(["mount", "-o", "nosuid,nodev,noexec", f"/dev/{k}", d]).returncode != 0:
                continue
            for f in files:
                p = Path(d) / f.lstrip("/")
                if p.is_file() and sh(["swapoff", str(p)]).returncode == 0:
                    off.append(f"{k}:{f}")
            sh(["umount", d])
        finally:
            with contextlib.suppress(OSError):
                os.rmdir(d)
    return off


def disks_release(lab: Lab) -> str:
    """Release the lab's disks: swap off, device-mapper volumes removed and RAID arrays stopped (those built on
    others first), loop devices detached. Returns a note for labctl stop, or "" when the lab had none."""
    loops = lab_loops(lab)
    if not loops:
        return ""
    bases = [k for loop in loops for k in [loop] + sorted(p.name for p in (SYS_BLOCK / loop).glob(f"{loop}p*"))]
    dms: list[str] = []

    def visit(kname: str) -> None:   # holders before what they hold: a snapshot before its origin
        for h in _holders(kname):
            visit(h)
            if h not in dms:
                dms.append(h)
    for b in bases:
        visit(b)
    # LVM names each device-mapper device LVM-<volume group UUID><volume UUID>; a merged snapshot leaves one
    # behind (an error target) that is built on nothing, so it isn't anyone's holder. The volume group UUIDs of
    # the lab's volumes find those too.
    vgs = {u[:LVM_VG_UUID_END] for k in dms if (u := _dm_uuid(k)).startswith("LVM-")}
    dms[:0] = [d.name for d in sorted(SYS_BLOCK.glob("dm-*")) if d.name not in dms
               and _dm_uuid(d.name)[:LVM_VG_UUID_END] in vgs and not _holders(d.name)]
    dm_name = {k: (SYS_BLOCK / k / "dm" / "name").read_text().strip() for k in dms if (SYS_BLOCK / k / "dm" / "name").exists()}
    # /proc/swaps names each swap area by the path the container used (its own /dev/sdb1), which means nothing
    # here; so when any swap is on, ask each of the lab's devices whether it holds a swap area
    try:
        swapping = len(PROC_SWAPS.read_text().splitlines()) > 1
    except OSError:
        swapping = False
    swaps = [k for k in bases + dms if swapping
             and sh(["blkid", "-p", "-o", "value", "-s", "TYPE", f"/dev/{k}"]).stdout.strip() == "swap"]
    for k in swaps:
        sh(["swapoff", f"/dev/{k}"])
    swaps += _swap_files_off([k for k in bases + dms if k not in swaps])
    for k in dms:
        if (SYS_BLOCK / k / "md").is_dir():   # a RAID array (md(4)): "clear" in array_state stops it, as mdadm --stop
            try:                              # does, with no mdadm needed in the VM (Gitea #1855)
                (SYS_BLOCK / k / "md" / "array_state").write_text("clear\n")
            except OSError:
                pass
            continue
        sh(["dmsetup", "remove", "--retry", dm_name.get(k, k)])
    for loop in loops:
        sh(["losetup", "-d", f"/dev/{loop}"])
    left = lab_loops(lab)
    done = ", ".join(k if ":" in k else f"/dev/{k}" for k in swaps + dms + loops)
    note = f"\n{STOP_NOTE}released the disks this lab left attached to the VM: {done}"
    return note + (f"\n{STOP_NOTE}still attached: {', '.join(left)}" if left else "")


# ---------------------------------------------------------------- the VM's shared clock (Gitea #19, #30)
# Every lab container is privileged and shares the VM's kernel clock, and containerlab can't drop
# CAP_SYS_TIME from a privileged container. So a time daemon in a lab (SR Linux's NTP client runs
# chronyd with makestep, ptp4l, phc2sys) can steer the clock everyone sees. Inside Lima only the
# guest agent keeps the VM's time (install.sh turns timesyncd off), and it steps the clock back when it
# drifts ~100 ms; what a lab leaves behind is the kernel frequency, which keeps the clock drifting.

class _Timex(ctypes.Structure):   # struct timex, as far as tick
    _fields_ = [("modes", ctypes.c_uint), ("offset", ctypes.c_long), ("freq", ctypes.c_long),
                ("maxerror", ctypes.c_long), ("esterror", ctypes.c_long), ("status", ctypes.c_int),
                ("constant", ctypes.c_long), ("precision", ctypes.c_long), ("tolerance", ctypes.c_long),
                ("tv_sec", ctypes.c_long), ("tv_usec", ctypes.c_long), ("tick", ctypes.c_long)] + \
               [(f"pad{i}", ctypes.c_long) for i in range(20)]


ADJ_FREQUENCY, ADJ_TICK, TICK = 0x0002, 0x4000, 10000   # tick: microseconds per 1/USER_HZ (100) second


def _adjtimex(modes: int = 0, freq: int = 0, tick: int = TICK) -> tuple[float, int] | None:
    """The kernel's (frequency correction in ppm, tick), setting them first as modes says; None off Linux."""
    try:
        libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
        t = _Timex(modes=modes, freq=freq, tick=tick)
        if libc.adjtimex(ctypes.byref(t)) < 0:
            return None
        return t.freq / 65536, t.tick
    except (OSError, AttributeError):
        return None


def clock_freq() -> float | None:
    """How far a lab has pushed the VM clock's rate, in ppm: the frequency correction plus the tick
    (chrony and linuxptp move the tick for more than 500 ppm; 10,030 is +3,000 ppm)."""
    r = _adjtimex()
    return None if r is None else r[0] + (r[1] - TICK) * 100


def _lab_owns_clock_drift() -> bool:
    """No VM service sets the frequency (timesyncd is off under Lima), so a non-zero value came from a lab."""
    return subprocess.run(["systemctl", "is-active", "--quiet", "systemd-timesyncd"]).returncode != 0


def clock_reset() -> float | None:
    """Put back the frequency and tick a lab left behind; return the rate it was (None when there was nothing to do)."""
    f = clock_freq()
    if f is None or abs(f) < 0.5 or not _lab_owns_clock_drift():
        return None
    _adjtimex(modes=ADJ_FREQUENCY | ADJ_TICK, freq=0, tick=TICK)
    return f


READY_TIMEOUT, READY_TIMEOUT_VM = 240, 600   # a guest VM boots a whole OS, slower still under a loaded host (#1907)


def wait_ready(lab: Lab, timeout: int | None = None):
    """SR Linux takes a while to boot its management server, a guest VM (kind vm) its own operating system; wait
    until every node answers."""
    if timeout is None:
        vm = any(v.get("kind") == "vm" for v in lab.nodes.values())
        timeout = READY_TIMEOUT_VM if vm else READY_TIMEOUT
    deadline = time.time() + timeout
    pending = set(lab.nodes)
    while pending and time.time() < deadline:
        for n in list(pending):
            probe = {"srl": "show version", "frr": "show version", "host": "true"}.get(family(lab.nodes[n]["kind"]), "true")
            if run(lab, n, probe, timeout=20).returncode == 0:
                pending.discard(n)
        if pending:
            time.sleep(3)
    if pending:
        raise LabError(f"nodes not ready after {timeout}s: {', '.join(sorted(pending))}")


def run(lab: Lab, node: str, cmd: str, via: str | None = None, timeout: int = 60) -> subprocess.CompletedProcess:
    """Run a command in a node using its native CLI (sr_cli / vtysh) or a shell when via='sh'."""
    k = lab.kind(node)
    if via == "sh":
        argv = [*shell_argv(lab, node), cmd]
    else:
        argv = [a.replace("{cmd}", cmd) for a in k["run"]]
    try:
        with heartbeat(f"running {cmd[:60]!r} on {node}"):
            return sh(["docker", "exec", lab.container(node), *argv], timeout=timeout)
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(argv, 124, "", f"timed out after {timeout}s")


def shell_argv(lab: Lab, node: str, script: bool = False) -> list[str]:
    """The node's Linux shell: sh on FRR (its image has no bash), bash elsewhere. script=True reads the
    script on stdin (-s); else -c, and the command follows."""
    return ["sh" if is_frr(lab.nodes[node]["kind"]) else "bash", "-s" if script else "-c"]


STEP = "/tmp/.pyite-step.$$.sh"   # $$: the staging shell's own pid, so two steps at once never share a file


def staged(argv: list[str]) -> list[str]:
    """A script fed on stdin (`sh -s`, `bash -s`) shares that stdin with every command in it: one that
    reads stdin (`kubectl exec -i`, `crictl exec -i`, ssh without -n) swallows the rest of the script,
    and the shell then exits 0 with those steps never run (#1890). Stage it instead: the same docker
    exec writes stdin to a file only its owner can read (that umask is the subshell's, not the script's:
    a file the script writes keeps the node's own mode), runs that file with stdin from /dev/null, removes
    it, and exits with its code. Output is the script's own. Any other argv (sr_cli, vtysh, pyite-vm)
    comes back as it is."""
    if len(argv) != 2 or argv[0] not in ("sh", "bash") or argv[1] != "-s":
        return list(argv)
    return [argv[0], "-c", f'f={STEP}; (umask 077; cat > "$f") || exit 125; {argv[0]} "$f" </dev/null; '
                           f'rc=$?; rm -f "$f"; exit $rc']


def run_lines(lab: Lab, node: str, lines: list[str], timeout: int = 120,
              via: str | None = None) -> subprocess.CompletedProcess:
    """Type a block of lines into one session of the node's own CLI, as the workbook's paste button
    does: `enter candidate … commit now` on SR Linux, `configure terminal … end` on FRR. With via="sh"
    the block is a script for the node's Linux shell instead (labctl exec --shell --file)."""
    if via == "sh":
        argv = staged(shell_argv(lab, node, script=True))
        try:
            with heartbeat(f"running a script on {node}"):
                return sh(["docker", "exec", "-i", lab.container(node), *argv], input="\n".join(lines) + "\n",
                          timeout=timeout)
        except subprocess.TimeoutExpired:
            return subprocess.CompletedProcess(argv, 124, "", f"timed out after {timeout}s")
    k = lab.kind(node)
    argv = k.get("shell") if lab.nodes[node]["kind"] != "host" else staged(["bash", "-s"])
    if not argv:
        raise LabError(f"kind {lab.nodes[node]['kind']} has no CLI to type into")
    try:
        with heartbeat(f"typing lines into {node}"):
            r = sh(["docker", "exec", "-i", lab.container(node), *argv], input="\n".join(lines) + "\n",
                   timeout=timeout)
    except subprocess.TimeoutExpired:
        r = subprocess.CompletedProcess(argv, 124, "", f"timed out after {timeout}s")
    return _discard_on_error(lab, node, r)


def _discard_on_error(lab: Lab, node: str, r: subprocess.CompletedProcess) -> subprocess.CompletedProcess:
    """A failed CLI session leaves SR Linux's shared candidate holding its changes, and the next commit
    from anyone would carry them in: type the kind's `discard` lines (images.yaml) when it failed."""
    lines = lab.kind(node).get("discard") if lab.nodes[node]["kind"] != "host" else None
    if r.returncode != 0 and lines and lab.kind(node).get("shell"):
        try:
            sh(["docker", "exec", "-i", lab.container(node), *lab.kind(node)["shell"]],
               input="\n".join(lines) + "\n", timeout=30)
        except subprocess.TimeoutExpired:
            pass
    return r


def apply_config(lab: Lab, node: str, text: str, shell: bool = False,
                 name: str | None = None) -> subprocess.CompletedProcess:
    """Apply a solution file to a node: through its config path (sr_cli -ec, vtysh -f), or with shell=True
    (a `<node>.sh` file) as a script in the node's Linux shell, for what the router CLI can't do:
    tunnel devices, sysctls such as rp_filter. `name` (the solution file) is for progress and errors."""
    k = lab.kind(node)
    step = f"applying {name or 'the solution'} on {node}"
    if shell and lab.nodes[node]["kind"] != "host":
        # a kind's `script:` names where a .sh runs (a vm node: in the guest, ADR-0019); else the node's own shell
        argv = staged(k.get("script") or (["sh", "-s"] if is_frr(lab.nodes[node]["kind"]) else ["bash", "-s"]))   # the FRR image has no bash
        with heartbeat(step):
            return sh(["docker", "exec", "-i", lab.container(node), *argv], input=text, timeout=120)
    argv = k.get("apply")
    if not argv:
        raise LabError(f"kind {lab.nodes[node]['kind']} does not support applying config")
    argv = staged(argv)   # a kind whose config is a shell script (host, Linux service kinds)
    if lab.nodes[node]["kind"] == "host":
        try:
            with heartbeat(step, limit=host_apply_timeout()):
                return sh(["docker", "exec", "-i", lab.container(node), *argv], input=text,
                          timeout=host_apply_timeout())
        except subprocess.TimeoutExpired:
            if not test_limits():
                raise   # as before test mode existed
            raise LabError(f"{lab.id}: {step} timed out after {host_apply_timeout()} s") from None
    with heartbeat(step):
        r = sh(["docker", "exec", "-i", lab.container(node), *argv], input=text, timeout=120)
    return _discard_on_error(lab, node, r)


TASK_DIR = re.compile(r"task(\d+)")


def _sol_order(f: Path) -> tuple:
    """Node order; for one node its .sh file first, since the config may use what the script creates."""
    return (f.stem, f.suffix != ".sh", f.name)


def solution_tasks(lab: Lab) -> dict[int, list[Path]]:
    """Per-task solution steps: solution/task<N>/<node>.<ext>, keyed by task number, files in node order."""
    sol = lab.path / "solution"
    out = {}
    for d in sol.iterdir() if sol.is_dir() else []:
        if d.is_dir() and (m := TASK_DIR.fullmatch(d.name)):
            out[int(m.group(1))] = sorted((f for f in d.iterdir() if f.is_file() and not f.name.startswith(".")),
                                          key=_sol_order)
    return dict(sorted(out.items()))


def solve(lab: Lab, task: int | None = None) -> list[tuple[str, subprocess.CompletedProcess]]:
    """Apply the reference solution. With per-task folders, apply them in task order, or only `task`."""
    sol = lab.path / "solution"
    if not sol.is_dir():
        raise LabError(f"lab {lab.id} has no solution/ directory")
    tasks = solution_tasks(lab)
    if task is not None:
        if task not in tasks:
            raise LabError(f"lab {lab.id} has no solution/task{task}/ (per-task steps: {sorted(tasks) or 'none'})")
        tasks = {task: tasks[task]}
    if tasks:
        return [(f"task{n}/{f.name}", apply_config(lab, f.stem, f.read_text(), shell=f.suffix == ".sh",
                                                    name=f"task{n}/{f.name}"))
                for n, files in tasks.items() for f in files if f.stem in lab.nodes]
    return [(f.name, apply_config(lab, f.stem, f.read_text(), shell=f.suffix == ".sh", name=f.name))
            for f in sorted(sol.iterdir(), key=_sol_order) if f.is_file() and f.stem in lab.nodes]


# ---------------------------------------------------------------- checks

def _jq(expr: str, text: str) -> str:
    r = sh(["jq", "-r", expr], input=text)
    if r.returncode:
        raise LabError(f"jq error: {r.stderr.strip()}")
    return r.stdout.strip()


def run_defense_test(lab: Lab, name: str) -> str:
    """Run the lab's defense test `name` (a test with defense_test: true) and return its output."""
    t = next((t for t in lab.data.get("tests") or [] if t.get("name") == name and t.get("defense_test")), None)
    if not t:
        raise LabError(f"lab {lab.id} has no defense test named '{name}'")
    r = run(lab, t["node"], t["cmd"], via="sh", timeout=90)
    return ((r.stdout or "") + (r.stderr or "")).strip()


def eval_check(lab: Lab, c: dict) -> dict:
    # a security check re-runs its defense test first, then looks at the protected host
    pre = ""
    if c.get("defense_test"):
        try:
            pre = f"[defense test re-run: {c['defense_test']}]\n{run_defense_test(lab, c['defense_test'])}\n\n"
        except (LabError, subprocess.TimeoutExpired) as e:
            pre = f"[defense test re-run failed: {e}]\n\n"
        time.sleep(c.get("pause", 2))
    r = run(lab, c["node"], c["cmd"], via=c.get("via"), timeout=c.get("timeout", 30))
    out = pre + (r.stdout or "") + (r.stderr or "")
    ok, detail = True, ""
    try:
        if "contains" in c and str(c["contains"]) not in out:
            ok, detail = False, f"expected output to contain {c['contains']!r}"
        if ok and "not_contains" in c and str(c["not_contains"]) in out:
            ok, detail = False, f"expected output NOT to contain {c['not_contains']!r}"
        if ok and "regex" in c and not re.search(c["regex"], out, re.M):
            ok, detail = False, f"expected output to match /{c['regex']}/"
        if ok and "jq" in c:
            got = _jq(c["jq"], r.stdout)   # the command's own output, not the defense test's
            want = c.get("equals", "true")
            if str(got) != str(want):
                ok, detail = False, f"jq {c['jq']} = {got!r}, expected {want!r}"
    except LabError as e:
        ok, detail = False, str(e)
    return {"name": c.get("name", c["cmd"]), "node": c["node"], "cmd": c["cmd"], "ok": ok,
            "detail": detail, "hint": c.get("hint", ""), "output": out[-4000:]}


CHECK_WAIT_MAX = 90   # a check's own `wait:` is at most this many seconds


def run_checks(lab: Lab, wait: int = 0, check_waits: bool = True) -> list[dict]:
    """Evaluate all checks; retry failing ones until they pass or time runs out.

    Each check may retry for max(wait, its own `wait:` field) seconds: `wait:` covers a protocol that is
    slow by design, such as FRR IS-IS rebuilding its LSP once per lsp-gen-interval (30 s), so a learner
    who checks straight after configuring still gets a pass (Q75). While any failing check still has
    time left, every failing check is read again, so a quicker one (an adjacency a few seconds behind)
    passes too; once none has time left, the failures stand. check_waits=False ignores the field
    (scripts/test-labs.py, which expects checks to fail before the solution and need not wait for that).
    """
    checks = lab.data.get("checks") or []
    start = time.time()
    limits = [max(wait, float(c.get("wait") or 0) if check_waits else 0) for c in checks]
    results = [eval_check(lab, c) for c in checks]
    while any(not r["ok"] and time.time() - start < limits[i] for i, r in enumerate(results)):
        time.sleep(5 if wait else 3)
        for i, r in enumerate(results):
            if not r["ok"]:
                results[i] = eval_check(lab, checks[i])
    return results


# ---------------------------------------------------------------- live state helpers

def pid(lab: Lab, node: str) -> int:
    r = sh(["docker", "inspect", "-f", "{{.State.Pid}}", lab.container(node)])
    if r.returncode or not r.stdout.strip().isdigit() or r.stdout.strip() == "0":
        raise LabError(f"node {node} is not running")
    return int(r.stdout.strip())


def _node_links(lab: Lab, node: str) -> dict:
    """{ifname: {"state", "tx", "rx"}} for one node, read with netlink inside its namespace."""
    try:
        r = sh(["nsenter", "-t", str(pid(lab, node)), "-n", "ip", "-j", "-s", "link"], timeout=10)
        out = {}
        for i in json.loads(r.stdout or "[]"):
            st = i.get("stats64", {})
            out[i["ifname"]] = {"state": i.get("operstate", "UNKNOWN"),
                                "tx": st.get("tx", {}).get("packets", 0), "rx": st.get("rx", {}).get("packets", 0)}
        return out
    except (LabError, ValueError, subprocess.TimeoutExpired):
        return {}


def link_states(lab: Lab) -> dict:
    """State and packet counters of every link endpoint. The UI diffs the counters for its traffic overlay.

    a_tx counts packets sent from side a towards b; b_tx the reverse direction.
    """
    with ThreadPoolExecutor(max_workers=16) as pool:
        cache = dict(zip(lab.nodes, pool.map(lambda n: _node_links(lab, n), lab.nodes)))
    states = {}
    down = {"state": "DOWN", "tx": 0, "rx": 0}
    for l in lab.links:
        a, b = cache[l.a].get(l.a_if, down), cache[l.b].get(l.b_if, down)
        states[l.id] = {"a": a["state"], "b": b["state"], "a_tx": a["tx"], "b_tx": b["tx"],
                        "up": a["state"] in ("UP", "UNKNOWN") and b["state"] in ("UP", "UNKNOWN")}
    return states


# ---------------------------------------------------------------- switches (Linux bridges)

STP_STATES = {0: "disabled", 1: "listening", 2: "learning", 3: "forwarding", 4: "blocking"}
_SWITCH_SCRIPT = r"""
for b in /sys/class/net/*/bridge; do
  [ -d "$b" ] || continue
  br=$(basename "$(dirname "$b")")
  echo "@@BR $br bridge_id=$(cat $b/bridge_id) root_id=$(cat $b/root_id) root_port=$(cat $b/root_port) root_cost=$(cat $b/root_path_cost) stp=$(cat $b/stp_state) vlan_filtering=$(cat $b/vlan_filtering) ageing=$(cat $b/ageing_time)"
  for p in /sys/class/net/$br/brif/*; do
    [ -d "$p" ] || continue
    echo "@@PORT $(basename "$p") state=$(cat $p/state) port_no=$(cat $p/port_no) port_id=$(cat $p/port_id) cost=$(cat $p/path_cost) dbridge=$(cat $p/designated_bridge) dport=$(cat $p/designated_port)"
  done
done
echo "@@FDB"; bridge -s -j fdb show 2>/dev/null
echo; echo "@@VLAN"; bridge -j vlan show 2>/dev/null
"""


def _kv(s: str) -> dict:
    return dict(x.split("=", 1) for x in s.split() if "=" in x)


def switch_state(lab: Lab, node: str) -> dict | None:
    """Live L2 state of a host node acting as a switch (a Linux bridge), or None if it has no bridge.

    Ports carry their STP state and role, VLANs and the link they attach to; `fdb` is the MAC table
    (learned and static entries, with seconds since last seen; `ageing` is the bridge's ageing time in s). STP here is classic 802.1D (kernel STP).
    """
    r = sh(["docker", "exec", lab.container(node), "sh", "-c", _SWITCH_SCRIPT], timeout=15)
    if "@@BR" not in r.stdout:
        return None
    head, _, rest = r.stdout.partition("@@FDB")
    fdb_txt, _, vlan_txt = rest.partition("@@VLAN")
    peers = {}
    for l in lab.links:
        if l.a == node:
            peers[l.a_if] = f"{l.b}:{l.b_if}"
        if l.b == node:
            peers[l.b_if] = f"{l.a}:{l.a_if}"
    try:
        vlans = {v["ifname"]: v.get("vlans", []) for v in json.loads(vlan_txt.strip() or "[]")}
    except ValueError:
        vlans = {}
    bridges, cur = [], None
    for line in head.splitlines():
        if line.startswith("@@BR "):
            name, kv = line[5:].split(" ", 1)
            kv = _kv(kv)
            cur = {"name": name, "stp": kv["stp"] != "0", "bridge_id": kv["bridge_id"], "root_id": kv["root_id"],
                   "is_root": kv["bridge_id"] == kv["root_id"], "root_cost": int(kv["root_cost"] or 0),
                   "root_port": None, "vlan_filtering": kv["vlan_filtering"] == "1", "ports": [], "fdb": [],
                   "ageing": int(kv.get("ageing") or 30000) // 100}
            cur["_root_port_no"] = int(kv["root_port"] or 0, 0)
            bridges.append(cur)
        elif line.startswith("@@PORT ") and cur:
            ifname, kv = line[7:].split(" ", 1)
            kv = _kv(kv)
            state = STP_STATES.get(int(kv["state"]), kv["state"])
            port_no = int(kv["port_no"], 0)
            if not cur["stp"] or state == "disabled":
                role = ""
            elif port_no == cur["_root_port_no"]:
                role, cur["root_port"] = "root", ifname
            elif kv["dbridge"] == cur["bridge_id"]:
                role = "designated"
            else:
                role = "alternate"
            v = [{"vid": x["vlan"], "pvid": "PVID" in x.get("flags", []), "untagged": "Egress Untagged" in x.get("flags", [])}
                 for x in vlans.get(ifname, [])]
            cur["ports"].append({"ifname": ifname, "peer": peers.get(ifname, ""), "state": state, "role": role,
                                 "cost": int(kv["cost"]), "vlans": v})
    try:
        fdb = json.loads(fdb_txt.strip() or "[]")
    except ValueError:
        fdb = []
    for br in bridges:
        ports = {p["ifname"] for p in br["ports"]}
        for e in fdb:
            if e.get("ifname") in ports and "self" not in e.get("flags", []) and e.get("state") != "permanent":
                vlan = e.get("vlan") if br["vlan_filtering"] else None   # without VLANs, the kernel lists static entries twice
                if any(f["mac"] == e["mac"] and f["port"] == e["ifname"] and f["vlan"] == vlan for f in br["fdb"]):
                    continue
                br["fdb"].append({"mac": e["mac"], "port": e["ifname"], "vlan": vlan,
                                  "age": e.get("updated", e.get("used")), "static": e.get("state") == "static"})
        br["fdb"].sort(key=lambda x: (x["port"], x["mac"]))
        del br["_root_port_no"]
    return {"node": node, "bridges": bridges}


def switch_states(lab: Lab) -> dict:
    """switch_state() of every host node that has a bridge, keyed by node."""
    hosts = [n for n, s in lab.nodes.items() if s["kind"] == "host"]
    with ThreadPoolExecutor(max_workers=8) as pool:
        res = dict(zip(hosts, pool.map(lambda n: _safe_switch(lab, n), hosts)))
    return {n: s for n, s in res.items() if s}


def lab_features(lab: Lab) -> dict:
    """What live marks this lab's diagram can show, read from its files (no lab needs to run).

    Looks at the startup configs and every solution step (for a series step: the series' configs and
    the solutions up to this step). A host node is a switch when its files create a Linux bridge;
    `vlans` when one of those bridges filters VLANs; `pim`, `vrrp`, `ptp`, `ntp`, `isis`, `ospf6`, `ldp`,
    `bfd`, `msdp`, `lacp`, `ospf` (OSPFv2) and `bgp` when any node's files configure them. The UI legend uses this to list every mark the lab may draw while it runs,
    not only those drawn right now.
    """
    dirs = [lab.path]
    if (lab.path.parent / "series.yaml").exists():
        dirs = [lab.path.parent] + series_steps(lab, upto=True)   # this step and the ones before it
    files = [f for d in dirs for f in [*(d / "configs").glob("*"), *(d / "solution").rglob("*")]]
    out = {"switches": set(), "vlans": False, "pim": False, "vrrp": False, "ptp": False, "ntp": False,
           "isis": False, "ospf6": False, "ldp": False, "bfd": False, "msdp": False, "lacp": False,
           "ospf": False, "bgp": False}
    pats = {"pim": r"\bip pim\b|\bipv6 pim\b|\brouter pim\b", "vrrp": r"^\s*vrrp\s+\d+", "ptp": r"\bptp4l\b",
            "ntp": r"\bchronyd\b|\bntpd\b", "isis": r"\bisis\b", "ospf6": r"\bospf6\b|\bospfv3\b|\bospf-v3\b",
            "ldp": r"\bmpls ldp\b|\bprotocols ldp\b", "bfd": r"\bbfd\b", "msdp": r"\bmsdp\b", "lacp": r"\blacp\b|802\.3ad",
            "ospf": r"\brouter ospf\b|\bip ospf\b", "bgp": r"\brouter bgp\b"}
    for f in files:
        if not f.is_file() or f.stem not in lab.nodes:
            continue
        text = f.read_text(errors="ignore")
        if lab.nodes[f.stem]["kind"] == "host" and re.search(r"\btype\s+bridge\b", text):
            out["switches"].add(f.stem)
            out["vlans"] = out["vlans"] or bool(re.search(r"vlan_filtering\s+1", text))
        for k, rx in pats.items():
            out[k] = out[k] or bool(re.search(rx, text, re.M))
    out["switches"] = sorted(out["switches"])
    return out


# ---------------------------------------------------------------- FRR daemons per node (Gitea #61)
# images/frr/daemons turns on every daemon a lab might use. Each one wakes on its own timers, and across
# 80 routers that is most of a big lab's idle CPU. So a lab in labs/ runs only the daemons its files use;
# zebra, mgmtd, staticd and watchfrr always run. The patterns are case-sensitive on purpose: config and
# commands are lower case, prose says "BGP" or "OSPF". Matching too much costs only CPU; matching too
# little breaks a solution, so they lean wide.
FRR_DAEMON_PATTERNS = {   # auto-detect only; the daemons that exist are frr_daemon_names() (#347)
    "bgpd": r"\bbgp\b|\brpki\b",
    "ospfd": r"\brouter ospf\b|\bip ospf\b",
    "ospf6d": r"\bospf6\b|\bipv6 ospf\b",
    "isisd": r"\bisis\b",
    "pimd": r"\bip (pim|igmp|msdp|mroute|multicast)\b|\brouter pim\b",
    "pim6d": r"\bipv6 (pim|mld|mroute|multicast)\b|\brouter pim6\b",
    "ldpd": r"\bmpls ldp\b|\bl2vpn \S+ type\b",
    "sharpd": r"\bsharp (install|remove|watch|data|lsp|send|create|import|redistribute|logpump|neigh|srv6)\b",
    "pbrd": r"\bpbr\b|\bpbr-map\b|\bpbr-policy\b",
    "bfdd": r"\bbfd\b",
    "vrrpd": r"\bvrrp\b",
    "pathd": r"\btraffic-eng\b|\bsr-te\b|\bpcep\b",
    "nhrpd": r"\bnhrp\b|\btunnel protection\b",   # DMVPN (#94): ip nhrp ..., nhrp nflog-group, show ip nhrp
}
FRR_ALWAYS = {"staticd"}
_ON_BLOCK = re.compile(r"^```on:([^\n`]*)\n(.*?)^```", re.M | re.S)
_VENDORS_BLOCK = re.compile(r"^```vendors\n.*?^```", re.M | re.S)   # other vendors' syntax, never run here (#806)


_FENCE = re.compile(r"^(`{3,})([^\n`]*)\n(.*?)^\1[ \t]*$", re.M | re.S)
_INLINE_CODE = re.compile(r"`([^`\n]+)`")


def _daemons_in(text: str) -> set[str]:
    return {d for d, rx in FRR_DAEMON_PATTERNS.items() if re.search(rx, text)}


@functools.lru_cache(maxsize=4)
def _lab_names(root: Path) -> frozenset[str]:
    """Every lab id, alias and series id: in a README they are names (ICD §5.6 links), not commands. Every lab
    counts, including one whose kind this install leaves out (#1826: without SR Linux, an inline `routing-pbr`
    read as a command turned pbrd on, and 16 labs no longer matched their committed .clab.yml)."""
    names = set()
    for l in all_labs(include_off=True):
        names.update([l.id, *(l.data.get("aliases") or [])])
        if l.series:
            names.add(l.series["id"])
    return frozenset(names)


def _readme_commands(text: str) -> str:
    """What in a README can configure or query a node: its code blocks (other vendors' syntax left out,
    #806) and inline code, never the prose around them, and never an inline lab id (#876): a hyphen is a
    word boundary, so `routing-bfd` would match \\bbfd\\b and turn bfdd on for every node."""
    text = _VENDORS_BLOCK.sub("", text)
    blocks = [m.group(3) for m in _FENCE.finditer(text)]
    prose = _FENCE.sub("", text)
    spans = [s for s in _INLINE_CODE.findall(prose) if s.strip() not in _lab_names(LABS_DIR)]
    return "\n".join(blocks + spans)


def frr_daemons(lab: Lab) -> dict[str, set[str] | None]:
    """The FRR daemons each FRR node runs (besides zebra, mgmtd and watchfrr); None means all of them.

    A lab in labs/ derives them from what can configure or query a node, across its whole series, since
    the series' labs share one set of containers: the node's startup config and init script, its file in
    every solution step, its `exec:` lines, the checks and tests that run on it, and the workbook's
    `on:<node>` blocks. The README's other code blocks and inline code count for every node (a command
    there may be run anywhere); its prose and inline lab ids don't (#876). `daemons:` in lab.yaml (or series.yaml) adds daemons to every FRR node, or says `all`;
    a node's own `daemons:` does the same for that node. Labs elsewhere (packs, your own labs) are built
    by hand at the CLI, so they keep every daemon unless they say `daemons: auto`.
    """
    frr = [n for n, s in lab.nodes.items() if is_frr(s["kind"])]
    want = lab.data.get("daemons", "auto" if LABS_DIR in lab.path.parents else "all")
    if want == "all":
        return {n: None for n in frr}
    extra = set(want) if isinstance(want, list) else set()
    labs = load_series(lab.series["path"]) if lab.series else [lab]
    dirs = [lab.series["path"]] + [l.path for l in labs] if lab.series else [lab.path]
    per = {n: set() for n in frr}
    shared = ""
    for d in dirs:
        for f in [*(d / "configs").glob("*"), *(d / "solution").rglob("*")]:
            if f.is_file() and f.stem in per:
                per[f.stem] |= _daemons_in(f.read_text(errors="ignore"))
        readme = d / "README.md"
        if readme.is_file():
            text = _VENDORS_BLOCK.sub("", readme.read_text(errors="ignore"))
            for m in _ON_BLOCK.finditer(text):
                for n in re.split(r"[,\s]+", m.group(1).strip()):
                    if n in per:
                        per[n] |= _daemons_in(m.group(2))
            shared += _readme_commands(_ON_BLOCK.sub("", text)) + "\n"
    common = _daemons_in(shared) | extra
    for l in labs:
        for c in [*(l.data.get("checks") or []), *(l.data.get("tests") or [])]:
            if c.get("node") in per:
                per[c["node"]] |= _daemons_in(json.dumps(c))
    out = {}
    for n in frr:
        spec = lab.nodes[n]
        for key in ("config", "init"):   # a startup file not named after its node
            if spec.get(key) and (lab.cfg_dir / spec[key]).is_file():
                per[n] |= _daemons_in((lab.cfg_dir / spec[key]).read_text(errors="ignore"))
        per[n] |= _daemons_in(json.dumps(spec.get("exec") or []))
        own = spec.get("daemons")
        out[n] = None if own == "all" else per[n] | common | FRR_ALWAYS | set(own or [])
    return out


def frr_daemons_file(base: str, on: set[str] | None) -> str:
    """images/frr/daemons with only the daemons in `on` set to yes (all as they are when on is None)."""
    if on is None:
        return base
    return re.sub(r"^(\w+d)=(yes|no)$", lambda m: f"{m.group(1)}={'yes' if m.group(1) in on else 'no'}", base, flags=re.M)


def _safe_switch(lab: Lab, node: str):
    try:
        return switch_state(lab, node)
    except LabError:
        return None


def find_link(lab: Lab, ref: str) -> Link:
    """A link by its id (`r1:e1-1--r2:eth1`) or by either end (`r1:e1-1`)."""
    for l in lab.links:
        if ref in (l.id, f"{l.a}:{l.a_if}", f"{l.b}:{l.b_if}"):
            return l
    raise LabError(f"lab {lab.id} has no link '{ref}' (use node:interface, e.g. "
                   f"{lab.links[0].a}:{lab.links[0].a_if})" if lab.links else f"lab {lab.id} has no links")


def set_link(lab: Lab, ref: str, up: bool) -> dict:
    """Pull or reconnect a link's 'cable': set one end's veth down (both ends lose carrier), or both up.

    Down uses a Linux end (FRR or host) when there is one, so SR Linux sees a real loss of signal
    rather than a change it made itself.
    """
    l = find_link(lab, ref)
    ends = [(l.a, l.a_if), (l.b, l.b_if)]
    if not up:
        ends = sorted(ends, key=lambda e: lab.nodes[e[0]]["kind"] == "srl")[:1]
    for node, ifc in ends:
        r = sh(["nsenter", "-t", str(pid(lab, node)), "-n", "ip", "link", "set", ifc, "up" if up else "down"], timeout=10)
        if r.returncode:
            raise LabError(f"could not set {node}:{ifc} {'up' if up else 'down'}: {r.stderr.strip()}")
    if up:   # a recorder on the pulled interface exits when it goes down: restart it (ICD §8.7)
        from . import history
        history.ensure(lab)
    return {"link": l.id, "up": up, "changed": [f"{n}:{i}" for n, i in ends]}


def address_map(lab: Lab) -> dict:
    """Map every IP configured in the lab to {node, iface}, for placing traceroute hops on the graph."""
    def addrs(node):
        cmds = [["nsenter", "-t", str(pid(lab, node)), "-n", "ip", "-j", "addr"]]
        if lab.nodes[node]["kind"] == "srl":   # SR Linux keeps data-plane IPs in its srbase-default netns
            cmds.append(["docker", "exec", lab.container(node), "ip", "netns", "exec", "srbase-default", "ip", "-j", "addr"])
        found = {}
        for argv in cmds:
            try:
                for i in json.loads(sh(argv, timeout=10).stdout or "[]"):
                    if i["ifname"] in ("eth0", "mgmt0", "mgmt0-0"):
                        continue
                    for a in i.get("addr_info", []):
                        if not a["local"].startswith(("127.", "::1", "fe80")):
                            found[a["local"]] = {"node": node, "iface": i["ifname"], "plen": a.get("prefixlen")}
            except (LabError, ValueError, subprocess.TimeoutExpired):
                pass
        return found
    out = {}
    with ThreadPoolExecutor(max_workers=16) as pool:
        for m in pool.map(addrs, lab.nodes):
            out.update(m)
    return out


def ipam(lab: Lab, live: bool = False) -> list[dict]:
    """Allocated prefixes: the lab's `ipam:` plan, merged with what is configured on the nodes when live.

    Each entry is {prefix, use, description, source: plan|live|both, hosts: [{ip, node, iface}]}.
    """
    entries = {}
    for e in lab.data.get("ipam") or []:
        entries[e["prefix"]] = {"prefix": e["prefix"], "use": e.get("use", ""), "description": e.get("description", ""),
                                "source": "plan", "hosts": [dict(h, live=False) for h in e.get("hosts") or []]}
    if live:
        for ip, where in address_map(lab).items():
            if lab.nodes[where["node"]]["kind"] == "srl":   # SR Linux subinterfaces: e1-1.0 -> e1-1 as in the topology
                where = {**where, "iface": where["iface"].removesuffix(".0")}
            net = str(ipaddress.ip_interface(f"{ip}/{where.get('plen') or 32}").network)
            e = entries.setdefault(net, {"prefix": net, "use": "", "description": "", "source": "live", "hosts": []})
            if e["source"] == "plan":
                e["source"] = "both"
            h = next((h for h in e["hosts"] if h["ip"] == ip), None)
            if h:
                h["live"] = True
            else:
                e["hosts"].append({"ip": ip, "node": where["node"], "iface": where["iface"], "live": True})
    for e in entries.values():
        if not e["use"]:
            n = ipaddress.ip_network(e["prefix"])
            e["use"] = "loopback" if n.prefixlen in (32, 128) else "p2p" if n.prefixlen in (31, 127) else "lan"
        if not e["description"]:
            names = sorted({h["node"] for h in e["hosts"]})
            e["description"] = (f"{names[0]} loopback" if e["use"] == "loopback" and names
                                else " ↔ ".join(names) if names else e["use"])
    return sorted(entries.values(), key=lambda e: ipaddress.ip_network(e["prefix"]))


def tcpdump_argv(lab: Lab, node: str, iface: str, bpf: str = "", pcap: bool = False, count: int = 0) -> list[str]:
    argv = ["nsenter", "-t", str(pid(lab, node)), "-n", "tcpdump", "-i", iface, "-U" if pcap else "-l", "-nn"]
    if pcap:
        argv += ["-w", "-"]
    else:
        argv += ["-v", "-e"]
    if count:
        argv += ["-c", str(count)]
    if bpf:
        # "--" ends tcpdump's options, so a filter like "-z /bin/sh" can't smuggle one in
        argv += ["--", *shlex.split(bpf)]
    return argv


# capture presets: BPF filter + the protocol tshark should decode in full. The presets' own filters come
# from labctl/ui/protocols.yaml (`decode:`); these are filters Live cards spell out that differ from a preset's.
DECODE = {"isis": "isis", "udp port 3784": "bfd", "tcp port 646": "ldp", "udp port 5060": "sip,sdp",
          "udp": "ip,udp,sip,sdp,rtp",   # the Voice preset before it narrowed to SIP and RTP
          **protocols.decode_map()}
# ports that tshark doesn't decode by default (BMP has no IANA port; PYITE labs use 11019)
from . import decoders as _decoders   # noqa: E402 - the protocol descriptors' own -d rules (syslog on TCP 514)
DECODE_AS = ["tcp.port==11019,bmp", *_decoders.decode_as()]
# protocol names a capture filter can say outright, decoded in full when it does
DECODE_NAMED = ("bgp", "isis", "ospf", "lldp", "bfd", "arp", "icmp", "icmpv6", "vxlan", "mpls", "ipv6")


def tshark_argv(lab: Lab, node: str, iface: str, bpf: str = "", detail: str = "auto", save: Path | None = None) -> list[str]:
    """Decoded live capture: a summary line per packet, then the decoded protocol tree, blank-line separated.
    With `save`, tshark also writes the very packets it prints to that pcapng (-P prints while -w writes), so
    the capture panel can export what is on screen (#817)."""
    argv = ["nsenter", "-t", str(pid(lab, node)), "-n", "tshark", "-l", "-n", "-Q", "-i", iface, "-P"]
    if save:
        argv += ["-w", str(save)]
    for d in DECODE_AS:
        argv += ["-d", d]
    if detail == "full":
        argv.append("-V")
    elif detail != "summary":
        # the protocols the filter names (all of them: "arp or icmp" decodes both, #339), else the usual layers
        words = bpf.split()
        proto = DECODE.get(bpf.strip()) or ",".join(p for p in DECODE_NAMED if p in words)
        argv += ["-O", proto or "arp,ip,ipv6,icmp,icmpv6,tcp,udp,mpls,ipv6.routing"]
    if bpf:
        argv += ["-f", bpf]
    return argv


# The capture panel's packets, saved as it captures them, so "Export these packets" hands over what the
# learner saw (#817). One pcapng per capture under .run/<lab>/captures/, the newest CAPTURE_KEEP kept.
CAPTURE_ID = re.compile(r"[a-z0-9]{8,32}")
CAPTURE_KEEP = 20


def capture_file(lab: Lab, cid: str, new: bool = False) -> Path:
    """The pcapng of the capture `cid` (an id the panel made up). `new`: make room for it first."""
    if not CAPTURE_ID.fullmatch(cid or ""):
        raise LabError("bad capture id")
    d = lab.run_dir / "captures"
    if new:
        d.mkdir(parents=True, exist_ok=True)
        old = sorted(d.glob("*.pcapng"), key=lambda f: f.stat().st_mtime)
        for f in old[:max(0, len(old) - CAPTURE_KEEP + 1)]:
            f.unlink(missing_ok=True)
    return d / f"{cid}.pcapng"


def wireshark_routes(lab: Lab, node: str, iface: str) -> dict:
    """How to watch this link live in Wireshark on the learner's own computer (#817): containerlab's capture
    piped into Wireshark, from the Mac through Lima or from any computer through SSH."""
    if node not in lab.nodes or not re.fullmatch(r"[A-Za-z0-9._/-]+", iface or ""):
        raise LabError("no such node or interface")
    cap = f"containerlab capture --name {lab.clab_name} --target {node}:{iface} -w -"   # by lab name: no paths
    return {"command": cap, "target": f"{node}:{iface}",
            "lima": f"limactl shell pyite -- {cap} | /Applications/Wireshark.app/Contents/MacOS/Wireshark -k -i -",
            "ssh": f"ssh <pyite-host> {cap} | wireshark -k -i -"}


def which(cmd: str) -> bool:
    return shutil.which(cmd) is not None


def share_run_dir(run_dir: Path | None = None) -> None:
    """labctl runs as root through sudo, so what it writes under .run (history, pcaps, progress) would
    need sudo to clean up. Keep .run the learner's: new files and folders are group-writable (umask
    002) and take the learner's group (setgid on every folder, which new folders inherit), so the
    learner can edit and delete them without sudo. Older folders are brought into line once."""
    gid = os.environ.get("SUDO_GID")
    if os.geteuid() != 0 or not (gid or "").isdigit() or int(gid) == 0:
        return
    os.umask(0o002)
    run_dir = run_dir or RUN_DIR
    try:
        run_dir.mkdir(parents=True, exist_ok=True)
        st = run_dir.stat()
        if st.st_gid == int(gid) and st.st_mode & stat.S_ISGID:
            return   # done before
        os.chown(run_dir, -1, int(gid))
        os.chmod(run_dir, st.st_mode | stat.S_ISGID | 0o070)
        st = run_dir.stat()
        if st.st_gid != int(gid) or not st.st_mode & stat.S_ISGID:
            return   # a mount that keeps its own owners (the Mac's shared folder): files there are the learner's already
        for d, dirs, files in os.walk(run_dir):
            for name in [None, *files]:
                q = Path(d) / name if name else Path(d)
                if q.is_symlink():
                    continue
                os.chown(q, -1, int(gid))
                m = q.stat().st_mode
                os.chmod(q, m | 0o020 | (stat.S_ISGID | 0o070 if name is None else 0))
    except OSError:
        pass   # a read-only or foreign-owned mount: nothing to share


def require_root():
    if os.geteuid() != 0:
        raise LabError("this needs root (containerlab/nsenter); run with sudo, or install via scripts/install.sh")
