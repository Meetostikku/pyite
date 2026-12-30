"""Lab loading, rendering to containerlab, and running commands inside lab nodes."""
from __future__ import annotations

import contextlib
import copy
import ctypes
import difflib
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

    @property
    def readme_path(self) -> Path:
        """The file this lab's workbook comes from: its own README.md, or, for an FRR version without one, its base
        lab's README, which holds both versions in version blocks (vblocks.py, cleanup step 5)."""
        own = self.path / "README.md"
        if own.exists() or not self.data.get("variant"):
            return own
        base = self.data.get("_readme_from")
        if not base:   # loaded on its own (a series step from load_series) and never indexed: ask the index, which
            # sees left-out labs too, so an FRR-only install still finds a base that needs SR Linux (#2807)
            base = next((l.data.get("_readme_from") for l in all_labs(include_off=True) if l.path == self.path), None)
        if not base and self.data.get("variant_of"):
            try:
                base = str(find_lab(self.data["variant_of"]).path)
            except LabError:
                base = None
        return Path(base) / "README.md" if base else own

    def workbook(self, target: str | None = None) -> str | None:
        """The workbook as this lab shows it: version blocks rendered for this lab's version (srl, or frr for an FRR
        version) and for where it runs (vm, or browser for its lite copy; default lite.TARGET), markers gone. None when there is no
        README. Everything that reads a workbook goes through here."""
        f = self.readme_path
        if not f.exists():
            return None
        from . import lite, vblocks
        return vblocks.render(f.read_text(), "frr" if self.data.get("variant") else "srl", target or lite.TARGET)

    def readme(self) -> str:
        w = self.workbook()
        return w if w is not None else f"# {self.title}\n\n_No workbook yet._"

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

# ---------------------------------------------------------------- validation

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
    leftover = orphan_disks_release()   # a gone lab's RAID array would answer to this one's array name (#2803)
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
    return r.stdout + r.stderr + leftover   # a failed setup script leaves the lab up, to look at: labctl start reports it (#1948)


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
    return out + disks_release(lab) + orphan_disks_release()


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
    done = _release_loops(loops)
    left = lab_loops(lab)
    note = f"\n{STOP_NOTE}released the disks this lab left attached to the VM: {done}"
    return note + (f"\n{STOP_NOTE}still attached: {', '.join(left)}" if left else "")


def orphan_loops() -> list[str]:
    """Loop devices of lab disks whose container is gone (Gitea #2803): a lab removed without labctl (a killed test
    run that CI tore down with containerlab destroy) leaves its disks, and a RAID array on them keeps its name, so
    the next run of that lab finds the old array under it. A disk's backing file is DISKS_DIR/<container name>/...,
    so a device is an orphan when Docker says no container, running or not, has that name. Only that answer counts:
    a docker that fails or says nothing leaves every device alone, as do devices that are not lab disks."""
    named: dict[str, str] = {}
    for d in sorted(SYS_BLOCK.glob("loop*")):
        try:
            backing = Path((d / "loop" / "backing_file").read_text().strip().removesuffix(" (deleted)"))
        except OSError:
            continue
        if backing.is_relative_to(DISKS_DIR) and len(backing.parts) > len(Path(DISKS_DIR).parts) + 1:
            named[d.name] = backing.parts[len(Path(DISKS_DIR).parts)]
    if not named:
        return []
    # asked after reading the devices: a container whose disks were attached by then exists for this answer
    r = sh(["docker", "container", "inspect", "--format", "{{.Name}}", *sorted(set(named.values()))])
    gone = set(re.findall(r"No such container: (\S+)", r.stderr or ""))
    return [k for k, name in named.items() if name in gone]


def orphan_disks_release() -> str:
    """Release the disks of labs that are gone (orphan_loops); "" when there are none."""
    loops = orphan_loops()
    if not loops:
        return ""
    done = _release_loops(loops)
    left = [k for k in orphan_loops() if k in loops]
    note = f"\n{STOP_NOTE}released disks a lab that is gone left attached to the VM: {done}"
    return note + (f"\n{STOP_NOTE}still attached: {', '.join(left)}" if left else "")


def _release_loops(loops: list[str]) -> str:
    """Release these loop devices and what is built on them. Returns what was released, for a note."""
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
    return ", ".join(k if ":" in k else f"/dev/{k}" for k in swaps + dms + loops)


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
    `bfd`, `msdp`, `lacp`, `ospf` (OSPFv2), `bgp`, `igmp`, `mld`, `rpki` (an RPKI-RTR cache), `bmp` and `lldp` (a
    lab that works with lldpcli) when any node's files configure them. The UI legend uses this to list every mark the lab may draw while it runs,
    not only those drawn right now.
    """
    out = {"switches": set(), "vlans": False, **{k: False for k in FEATURE_PATTERNS}}
    for node, text in _node_files_text(lab):
        if lab.nodes[node]["kind"] == "host" and re.search(r"\btype\s+bridge\b", text):
            out["switches"].add(node)
            out["vlans"] = out["vlans"] or bool(re.search(r"vlan_filtering\s+1", text))
        for k, rx in FEATURE_PATTERNS.items():
            out[k] = out[k] or bool(re.search(rx, text, re.M))
    out["switches"] = sorted(out["switches"])
    return out


# What lab_features and node_protocols look for in a node's startup config and solution files.
FEATURE_PATTERNS = {"pim": r"\bip pim\b|\bipv6 pim\b|\brouter pim\b", "vrrp": r"^\s*vrrp\s+\d+", "ptp": r"\bptp4l\b",
                    "ntp": r"\bchronyd\b|\bntpd\b", "isis": r"\bisis\b", "ospf6": r"\bospf6\b|\bospfv3\b|\bospf-v3\b",
                    "ldp": r"\bmpls ldp\b|\bprotocols ldp\b", "bfd": r"\bbfd\b", "msdp": r"\bmsdp\b", "lacp": r"\blacp\b|802\.3ad",
                    "ospf": r"\brouter ospf\b|\bip ospf\b", "bgp": r"\brouter bgp\b",
                    "igmp": r"\bip igmp\b", "mld": r"\bipv6 mld\b", "lldp": r"\blldpcli\b",
                    "rpki": r"\brpki cache\b", "bmp": r"\bbmp targets\b"}
# node_protocols: the same, plus SR Linux's `protocols ospf`/`protocols bgp` and MPLS (labels on a router, by LDP,
# segment routing or static LSPs), which the legend doesn't use
NODE_PATTERNS = {**FEATURE_PATTERNS, "ospf": FEATURE_PATTERNS["ospf"] + r"|\bprotocols ospf\b",
                 "bgp": FEATURE_PATTERNS["bgp"] + r"|\bprotocols bgp\b", "mpls": r"\bmpls\b|\bsegment-routing\b"}


def _node_files_text(lab: Lab):
    """(node, text) for each of the lab's startup configs and solution files that belong to a node: for a
    series step, the series' configs and the solutions up to this step."""
    dirs = [lab.path]
    if (lab.path.parent / "series.yaml").exists():
        dirs = [lab.path.parent] + series_steps(lab, upto=True)   # this step and the ones before it
    for d in dirs:
        for f in [*(d / "configs").glob("*"), *(d / "solution").rglob("*")]:
            if f.is_file() and f.stem in lab.nodes:
                yield f.stem, f.read_text(errors="ignore")


def node_protocols(lab: Lab) -> dict[str, set[str]]:
    """The protocols each node's own files configure (the keys of NODE_PATTERNS), read the same way as
    lab_features: the node window shows these protocols' views first (nodeviews.py). A node with no startup
    config or solution file of its own is left out: nothing is known about it."""
    out: dict[str, set[str]] = {}
    for node, text in _node_files_text(lab):
        out.setdefault(node, set()).update(k for k, rx in NODE_PATTERNS.items() if re.search(rx, text, re.M))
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
    by_dir = {l.path: l for l in labs}   # each lab's rendered workbook (an FRR version's comes from its base)
    shared = ""
    for d in dirs:
        for f in [*(d / "configs").glob("*"), *(d / "solution").rglob("*")]:
            if f.is_file() and f.stem in per:
                per[f.stem] |= _daemons_in(f.read_text(errors="ignore"))
        wb = by_dir[d].workbook() if d in by_dir else ((d / "README.md").read_text(errors="ignore") if (d / "README.md").is_file() else None)
        if wb is not None:
            text = _VENDORS_BLOCK.sub("", wb)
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
    nets = {p: ipaddress.ip_network(p) for p in entries}   # IPv4 first, then IPv6: the two don't compare (#2773)
    return sorted(entries.values(), key=lambda e: (nets[e["prefix"]].version, nets[e["prefix"]]))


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


PACKS_DIR = REPO / "packs"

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

_LABS: dict = {"key": None}

# moved out of core (cleanup step 4): core.<name> keeps working for every name below
from .loader import (  # noqa: F401, E402
    BROKEN, DEFENSE_ALIASES, DUPLICATES, ID_OVERRIDE, LAB_REF, LAYOUT,
    MIGRATE, MY_PACK, NUM_DIR, PACK_ID, SERIES_NEXT, SERIES_SHARED,
    SLUG, VIEW_TYPES, _COURSE, _IDX, _LABS_LOCK, _LISTS,
    _SCAN, _YCACHE, _area_lists, _clab_source, _defense_aliases, _derive,
    _find, _fingerprint, _index, _load_all, _module_index, _position,
    _raw_topology_keys, _slug, _usable, _yaml, add_uid_text, all_labs,
    broken_note, children, course_modules, ensure_my_pack, find_lab, find_module,
    id_override_problem, list_append_text, load_error, load_lab, load_lab_data, load_series,
    module_progress_key, new_lab_dir, one_scan, pack_dirs, progress_key, progress_name,
    register_new_lab, rel_labs, sort_key, tree_context,
)

progress_id = progress_key   # the name before ADR-0017

# The §1.2 first-use check fails `labctl validate`: every lab passed it when it was turned on (2026-12-13).
GLOSS_FIRST_USE_IS_ERROR = True

# moved out of core (cleanup step 4): core.<name> keeps working for every name below
from .validation import (  # noqa: F401, E402
    version_block_errors,
    DEPRECATED_LINKS, EXPOSED_SH, FENCE_RE, FIELD_WORDS, FIG_ADDR_PART_KEYS, FIG_FIELD_KEYS,
    FIG_KEYS, FIG_LABEL_KEYS, FIG_LAYER_KEYS, FRR_CORE_DAEMONS, FRR_DAEMONS_FILE, GLOSSARY,
    GLOSS_AFTER, LAB_KEYS, LIST_ITEM_RE, MAX_ECMP_STREAMS, MAX_ECMP_TOTAL_BPS, MAX_RATE_BPS,
    MAX_STREAMS, MERMAID_TYPES, MIN_PING_INTERVAL, NOT_ACRONYMS, NOT_TERMS, NO_PASTE,
    PARA_MAX, PDU_KEY_RE, PDU_LIMITS, PIN_RE, PLAY_KEYS, PLAY_VIEWS,
    QUIZ_CHOICE_KEYS, QUIZ_KEYS, READING_SECTIONS, RESTART_RE, RESTART_WINDOW, SAVE_RE,
    SEALED, SIM_FRAME_KEYS, SIM_LINK_STATES, SIM_MAX_STEPS, SIM_STEP_KEYS, SIM_TIMED_KEYS,
    SIM_TONES, STAGE_ICON_KINDS, STAGE_ICON_PATH_MAX, STAGE_ID_RE, STAGE_KINDS, STAGE_LIMITS,
    STAGE_PATH_RE, SUMMARY_IS_ERROR, VENDOR_KEYS, _BlockLoader, _DAEMON, _DEPRECATED,
    _FRR_NAMES, _GLOSSARY_CACHE, _HASH_CUT_RE, _KEEP_SIG, _NOT_ACR, _PROSE_KEYS,
    _RESTART_SKIP, _SKIP_LINE_RE, _TERM_RE, _TITLE_WORD, _TWIN_FENCE_RE, _TWIN_HEAD_RE,
    _TWIN_TITLE_RE, _UNITS, _abbreviates, _fig_address_errors, _fig_hex_errors, _fig_label_errors,
    _fig_size, _gloss_body, _gloss_used, _hint_names, _line_of, _no_duplicate_keys,
    _norm, _num, _opt, _pdu_text, _play_errors, _rate,
    _vendor_errors, deprecated_links, ecmp_cmds, exposed, figure_errors, figure_lint,
    frr_daemon_names, glossary_entry, glossary_first_use, glossary_lint, glossary_meaning, glossary_meanings,
    glossary_spellings, hash_cut_lint, inline_expansion, is_drill, is_troubleshooting, keys_lint,
    link_lint, load_block, load_glossary, mermaid_lint, part_show_lint, pdu_errors,
    pdu_lint, preset_lint, prose_blocks, prose_words, quiz_errors, quiz_lint,
    restart_lint, scene_lint, seal, seal_sh, show_block_errors, show_errors,
    show_gaps, show_lint, stage_card_errors, stage_graph, stage_icon_ok, summary_lint,
    traffic_errors, troubleshooting_lint, twin_lint, twin_outline, validate, validate_reading,
    validate_video, validate_workbook, yaml_block_error,
)
