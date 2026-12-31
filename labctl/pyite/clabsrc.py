"""A lab's topology as a committed containerlab file (ADR-0016).

Every lab keeps `<lab-id>.clab.yml` next to its lab.yaml (a series: `<series-id>.clab.yml` next to
series.yaml), and lab.yaml has no `topology:`. Any containerlab tool can deploy that file as it is: the
containerlab VS Code extension, `containerlab deploy -t`, or labctl. PYITE reads the topology back from it:

- each PYITE kind is a containerlab group (`group: frr`), whose `labels: {nf-kind: frr}` names the kind;
  hosts that keep their management default route (`mgmt_default`) are in a second group, `host-mgmt`,
  labelled `pyite-mgmt: default`;
- a node's own extras are containerlab fields: `labels` (graph-level, pyite-label, nf-role), `image`,
  `exec`, `env` (PYITE_FRR_DAEMONS, derived from the lab's files), `sysctls` and the like, and its start
  file: a bind `configs/<f>:/etc/pyite/start.conf:ro` (FRR, copied into place by the image's
  pyite-start.sh), `configs/<f>:/pyite-init.sh:ro` (hosts and init scripts), or `startup-config`
  (SR Linux); a test host (role: tester) also mounts security/defense-tests;
- node positions live where the extension keeps them: `<name>.clab.yml.annotations.json`.

containerlab merges defaults, kinds, groups and the node for labels, env, binds and exec (checked with
containerlab 0.83.0: the group's exec runs first), and this module merges them the same way.

`build` writes the file from a loaded lab, and `topology` reads it back; `drift` says where a committed
file differs from what `build` writes (`labctl clab <lab> --write` brings it back in line).
"""
from __future__ import annotations

import contextvars
import json
import os
import re
from pathlib import Path

import yaml
from . import store   # labs/ and packs/ through the root helper where this process can't write (#2903)

START_FRR = "/etc/pyite/start.conf"
START_INIT = "/pyite-init.sh"
SYSTEMD_IMAGES = ("pyite/linux", "pyite/auto", "pyite/ident", "pyite/webapp", "pyite/sse")   # images (systemd as process 1) whose host nodes start /pyite-init.sh through the image's pyite-init (#852)
INIT_WRAPPER = "pyite-init"


def init_exec(image: str | None, shell: list | None = None) -> str:
    """The exec line that runs a host node's /pyite-init.sh: through pyite-init on the systemd images, which
    first leaves the container's top cgroup and waits for systemd (Gitea #852), else bash; sh on a kind whose
    image has no bash (its `shell: [sh]` in images.yaml, such as the Alpine Valkey image, #1854)."""
    if str(image or "").startswith(SYSTEMD_IMAGES):
        return INIT_WRAPPER
    return f"sh {START_INIT}" if list(shell or [])[:1] == ["sh"] else f"bash {START_INIT}"
LIST_KEYS = ("binds", "exec")
MAP_KEYS = ("labels", "env")
NODE_FIELDS = ("sysctls", "startup-delay", "memory", "cpu")   # PYITE node keys that are containerlab node fields as they are
MGMT_LABEL = "pyite-mgmt"     # on the group whose hosts keep their management default route (mgmt_default)
DEFENSE_TESTS = "security/defense-tests"
WRITABLE = {"kind", "config", "init", "label", "pos", "level", "exec", "role", "image", "env", "mgmt_default",
            "daemons", "radios", "radio_init", *NODE_FIELDS}
RADIOS_LABEL = "pyite-radios"     # a node's simulated Wi-Fi radios, `wlan0 mon0` (radios.py, ADR-0018)
RADIO_INIT = "/pyite-radios.sh"   # where a node's `radio_init:` script is bound; labctl runs it once the radios are in
DAEMONS_LABEL = "pyite-daemons"   # a node's own `daemons:` (all, or the names), so PYITE reads it back
DERIVED_ENV = "PYITE_FRR_DAEMONS"


def find(d: Path) -> Path | None:
    """The committed topology in a lab or series folder, if it has one."""
    hits = sorted(f for f in d.glob("*.clab.yml") if not f.name.startswith("."))   # not macOS ._ files
    return hits[0] if len(hits) == 1 else None


def annotations_path(topo: Path) -> Path:
    return topo.with_name(topo.name + ".annotations.json")


def read_annotations(topo: Path) -> dict:
    p = annotations_path(topo)
    try:
        return json.loads(p.read_text()) if p.exists() else {}
    except (OSError, ValueError):
        return {}


def merged_nodes(raw: dict) -> dict[str, dict]:
    """Every node with defaults, its kind's and its group's settings merged in, as containerlab does."""
    topo = raw.get("topology") or {}
    defaults, kinds, groups = topo.get("defaults") or {}, topo.get("kinds") or {}, topo.get("groups") or {}
    out = {}
    for name, node in (topo.get("nodes") or {}).items():
        node = node or {}
        group = groups.get(node.get("group"), {}) if node.get("group") else {}
        kind = node.get("kind") or group.get("kind") or defaults.get("kind")
        m: dict = {}
        for layer in (defaults, kinds.get(kind) or {}, group, node):
            for k, v in layer.items():
                if k in LIST_KEYS:
                    m[k] = m.get(k, []) + list(v or [])
                elif k in MAP_KEYS:
                    m[k] = {**m.get(k, {}), **(v or {})}
                else:
                    m[k] = v
        m["kind"] = kind
        out[name] = m
    return out


def _file_name(src: str) -> str:
    p = Path(src)
    return p.name if p.parent.name == "configs" else str(p)


def _start_file(binds: list, target: str) -> str | None:
    for b in binds:
        parts = str(b).split(":")
        if len(parts) >= 2 and parts[1] == target:
            return _file_name(parts[0])
    return None


def topology(topo_file: Path) -> dict:
    """The lab.yaml-shaped `topology:` (nodes, links) PYITE uses, read from a committed .clab.yml."""
    from . import core
    raw = yaml.safe_load(topo_file.read_text()) or {}
    pos = {a.get("id"): a.get("position") for a in read_annotations(topo_file).get("nodeAnnotations") or []}
    own = (raw.get("topology") or {}).get("nodes") or {}
    nodes = {}
    for name, m in merged_nodes(raw).items():
        mine = own.get(name) or {}
        labels = m.get("labels") or {}
        kind = str(labels.get("nf-kind") or "frr")
        spec: dict = {"kind": kind}
        binds = m.get("binds") or []
        if kind == "srl":
            cfg, init = (_file_name(m["startup-config"]) if m.get("startup-config") else None), None
        elif core.is_frr(kind):
            cfg, init = _start_file(binds, START_FRR), _start_file(binds, START_INIT)
        else:
            cfg, init = _start_file(binds, START_INIT), None
        if cfg:
            spec["config"] = cfg
        if init:
            spec["init"] = init
        if labels.get("pyite-label"):
            spec["label"] = str(labels["pyite-label"])
        if labels.get("graph-level") not in (None, "") and int(labels["graph-level"]) != 1:
            spec["level"] = int(labels["graph-level"])   # PYITE's default level is 1
        if labels.get("nf-role"):
            spec["role"] = str(labels["nf-role"])
        if labels.get(DAEMONS_LABEL):
            d = str(labels[DAEMONS_LABEL])
            spec["daemons"] = d if d == "all" else d.split()
        if labels.get(MGMT_LABEL) == "default":
            spec["mgmt_default"] = True
        if labels.get(RADIOS_LABEL):
            spec["radios"] = str(labels[RADIOS_LABEL]).split()
        ri = _start_file(binds, RADIO_INIT)
        if ri:
            spec["radio_init"] = ri
        if mine.get("image"):
            spec["image"] = mine["image"]
        env = {k: v for k, v in (mine.get("env") or {}).items() if k != DERIVED_ENV}
        if env:
            spec["env"] = env
        node_exec = [e for e in (mine.get("exec") or []) if e not in (f"bash {START_INIT}", f"sh {START_INIT}", INIT_WRAPPER)]
        if node_exec:
            spec["exec"] = node_exec
        for k in NODE_FIELDS:
            if k in mine:
                spec[k] = mine[k]
        p = pos.get(name)
        if isinstance(p, dict) and "x" in p and "y" in p:
            spec["pos"] = [round(p["x"]), round(p["y"])]
        nodes[name] = spec
    links = []
    for l in (raw.get("topology") or {}).get("links") or []:
        ends = l.get("endpoints") or []
        if len(ends) == 2:
            links.append(f"{ends[0]} -- {ends[1]}")
    return {"nodes": nodes, "links": links}


# ---------------------------------------------------------------- writing: one writer for labctl clab, the builder, labctl new and packs

def _group(kind: str, mgmt_default: bool, names_on: bool = False) -> dict:
    from . import core, names
    k = core.kinds()[kind]
    g: dict = {"kind": k["clab_kind"], "image": k["image"]}
    if k.get("type"):
        g["type"] = k["type"]
    g["labels"] = {"nf-kind": kind, **({MGMT_LABEL: "default"} if mgmt_default else {})}
    node = k.get("node", {})
    if node.get("cmd"):
        g["cmd"] = node["cmd"]
    ex = list(node.get("exec", []))
    if k["clab_kind"] == "linux" and not mgmt_default:   # before the lab's own init (#90, #67)
        ex.append(core.MGMT_CUT)
        if names_on:   # the lab's names from ipam, before the lab's own init too (#865)
            ex.append(names.EXEC)
    if ex:
        g["exec"] = ex
    return g


def _base_daemons() -> set[str]:
    import re

    from . import core
    return set(re.findall(r"^(\w+d)=yes$", (core.REPO / "images/frr/daemons").read_text(), re.M))


def build(lab, topo_dir: Path) -> tuple[dict, dict]:
    """The containerlab topology and annotations for a lab (or series) as PYITE loaded it. topo_dir is
    where the .clab.yml goes (the lab's folder, or the series' folder): its binds are relative to it."""
    from . import core, names
    unsupported = sorted({k for s in lab.nodes.values() for k in s} - WRITABLE)
    if unsupported:
        raise core.LabError(f"{lab.id}: node settings {unsupported} have no place in a .clab.yml")
    daemons = core.frr_daemons(lab) if any(core.is_frr(s["kind"]) for s in lab.nodes.values()) else {}
    cfg_rel = os.path.relpath(lab.cfg_dir, topo_dir)
    defense_tests = os.path.relpath(core.REPO / DEFENSE_TESTS, topo_dir)
    groups: dict = {}
    nodes: dict = {}
    names_env = names.env(lab)
    for name, spec in lab.nodes.items():
        kind = spec["kind"]
        gname = f"{kind}-mgmt" if spec.get("mgmt_default") else kind
        if gname not in groups:
            groups[gname] = _group(kind, bool(spec.get("mgmt_default")), bool(names_env))
        n: dict = {"group": gname}
        if spec.get("image") and spec["image"] != groups[gname]["image"]:
            n["image"] = spec["image"]
        labels = {"graph-level": spec.get("level", 1)}
        if spec.get("label"):
            labels["pyite-label"] = spec["label"]
        if spec.get("role"):
            labels["nf-role"] = spec["role"]
        if spec.get("daemons"):
            d = spec["daemons"]
            labels[DAEMONS_LABEL] = d if isinstance(d, str) else " ".join(d)
        if spec.get("radios"):
            from . import radios
            labels[RADIOS_LABEL] = radios.label_value(radios.parse_label(spec["radios"]))
        n["labels"] = labels
        env = dict(spec.get("env") or {})
        if core.is_frr(kind) and name in daemons:   # None (daemons: all): every daemon the base file turns on
            env[DERIVED_ENV] = " ".join(sorted(daemons[name] if daemons[name] is not None else _base_daemons()))
        if env:
            n["env"] = env
        cfg, init = spec.get("config"), spec.get("init") if kind != "host" else None
        binds, ex = [], list(spec.get("exec") or [])
        if cfg and kind == "srl":
            n["startup-config"] = f"{cfg_rel}/{cfg}"
        elif cfg:
            binds.append(f"{cfg_rel}/{cfg}:{START_FRR if core.is_frr(kind) else START_INIT}:ro")
        if init:
            binds.append(f"{cfg_rel}/{init}:{START_INIT}:ro")
        if spec.get("radio_init"):
            binds.append(f"{cfg_rel}/{spec['radio_init']}:{RADIO_INIT}:ro")
        if spec.get("role") == "tester":             # the defense tests, read-only (security/defense-tests)
            binds.append(f"{defense_tests}:/opt/defense-tests:ro")
        if cfg and core.family(kind) not in ("srl", "frr", "vm"):   # a container kind (by its like:) whose start file is /pyite-init.sh runs it (a VM's guest runs its own)
            ex.append(init_exec(spec.get("image"), (core.kinds().get(kind) or {}).get("shell")))
        if init:
            ex.append(f"sh {START_INIT}")
        if binds:
            n["binds"] = binds
        if ex:
            n["exec"] = ex
        for k in NODE_FIELDS:
            if k in spec:
                n[k] = spec[k]
        nodes[name] = n
    topo = {"name": lab.series["id"] if lab.series else lab.id, "prefix": core.PREFIX,
            "topology": {**({"defaults": {"env": names_env}} if names_env else {}), "groups": groups, "nodes": nodes,
                         "links": [{"endpoints": [f"{l.a}:{l.a_if}", f"{l.b}:{l.b_if}"]} for l in lab.links]}}
    ann = {"nodeAnnotations": [{"id": n, "position": {"x": s["pos"][0], "y": s["pos"][1]}}
                               for n, s in lab.nodes.items() if s.get("pos")]}
    return topo, ann


class _Dumper(yaml.SafeDumper):
    """safe_dump, with a multi-line string (the lab's names) as a literal block, one line per line."""


_Dumper.add_representer(str, lambda d, s: d.represent_scalar("tag:yaml.org,2002:str", s, style="|" if "\n" in s else None))


def dump(topo: dict, title: str) -> str:
    return (f"# {title}: containerlab topology. PYITE reads it too; lab.yaml holds the rest.\n"
            f"# After changing configs or the workbook, write it again: labctl clab <lab> --write\n"
            + yaml.dump(topo, Dumper=_Dumper, sort_keys=False, allow_unicode=True, width=120))


def topo_dir(lab) -> Path:
    return lab.series["path"] if lab.series else lab.path


def write(lab) -> Path:
    """Write <name>.clab.yml and its node positions in the lab's (or series') folder; the annotations
    file keeps everything else in it (script buttons, notes drawn in the extension)."""
    d = topo_dir(lab)
    topo, ann = build(lab, d)
    f = d / f"{topo['name']}.clab.yml"
    others = [o.name for o in d.glob("*.clab.yml") if o != f]
    if others:
        raise ValueError(f"{d} already has {', '.join(others)}")
    store.write_text(f, dump(topo, lab.series["title"] if lab.series else lab.title))
    cur = read_annotations(f)
    cur["nodeAnnotations"] = ann["nodeAnnotations"]
    store.write_text(annotations_path(f), json.dumps(cur, indent=2, ensure_ascii=False) + "\n")
    return f


def drift(lab) -> list[str]:
    """How a lab's committed .clab.yml differs from what `labctl clab <lab> --write` would write (daemons
    gone stale after a workbook change, a setting edited by hand that PYITE doesn't read back...)."""
    f = lab.clab_source
    if not f:
        return []
    want, ann = build(lab, f.parent)
    have = yaml.safe_load(f.read_text()) or {}
    out = [f"{k}: {have.get(k)!r}, expected {want[k]!r}" for k in ("name", "prefix") if have.get(k) != want[k]]
    extra = sorted(set(have) - {"name", "prefix", "topology"})
    if extra:
        out.append(f"top-level keys PYITE doesn't write: {extra}")
    ht, wt = have.get("topology") or {}, want["topology"]
    hn = ht.get("nodes") or {}
    for n in sorted(set(hn) | set(wt["nodes"])):
        if hn.get(n) != wt["nodes"].get(n):
            out.append(f"node {n}: {hn.get(n)}, expected {wt['nodes'].get(n)}")
    for key in sorted((set(ht) | set(wt)) - {"nodes"}):
        if ht.get(key) != wt.get(key):
            out.append(f"topology.{key} isn't what PYITE writes")
    return out


def ignored(lab) -> list[str]:
    """What containerlab would get from a lab's own .clab.yml that labctl doesn't deploy (it deploys what it
    read back, core.render): per node, the settings that differ once merged, besides env and labels."""
    f = lab.clab_source
    want = merged_nodes(build(lab, f.parent)[0])
    raw = yaml.safe_load(f.read_text()) or {}
    have = merged_nodes(raw)
    out = [f"top-level {k}:" for k in sorted(set(raw) - {"name", "prefix", "topology"})]
    out += [f"topology {k}:" for k in sorted(set(raw.get("topology") or {}) - {"nodes", "links", "groups", "defaults"})]
    for n, m in have.items():
        keys = sorted(k for k in set(m) | set(want.get(n, {})) if k not in ("env", "labels")
                      and m.get(k) != want.get(n, {}).get(k))
        if keys:
            out.append(f"node {n}: {', '.join(keys)}")
    return out


# ---------------------------------------------------------------- sessions

IMAGE_MAP_ENV = "PYITE_IMAGE_TAG_MAP"
# inside the root helper: the calling test session's map, for that request only (ADR-0022, Gitea #2898)
IMAGE_MAP_OVERRIDE: contextvars.ContextVar[str | None] = contextvars.ContextVar("pyite_image_map", default=None)
_MAP_ITEM = re.compile(r"(pyite/[a-z0-9][a-z0-9._-]*)=([A-Za-z0-9_][A-Za-z0-9_.-]{0,127})")


def image_tag_map() -> dict[str, str]:
    """Lab tests only (Gitea #1643): PYITE_IMAGE_TAG_MAP="pyite/frr=k-abc,pyite/kube=k-def" runs a session's labs
    on the test job's own image tags instead of pyite/<name>:latest, so jobs with different images/ trees run side
    by side (#1626). Only the lab-test runner (infra/laptop-runner/pyite-test.sh) sets it; unset, nothing changes.
    It reaches only labctl's own session copy (session_copy), never the committed .clab.yml, so drift() still
    compares the committed file with what labctl writes."""
    raw = IMAGE_MAP_OVERRIDE.get()
    raw = (os.environ.get(IMAGE_MAP_ENV, "") if raw is None else raw).strip()
    out = {}
    for item in filter(None, (x.strip() for x in raw.split(","))):
        m = _MAP_ITEM.fullmatch(item)
        if not m:
            raise ValueError(f"{IMAGE_MAP_ENV}: {item!r} isn't pyite/<image>=<tag>")
        out[f"{m[1]}:latest"] = f"{m[1]}:{m[2]}"
    return out


def map_images(topo: dict, tags: dict[str, str]) -> None:
    """Point a topology's image references (defaults, kinds, groups, nodes) at the mapped tags: only `image`
    values that are exactly a mapped pyite/<name>:latest change; names, groups and the rest stay as they are."""
    if not tags:
        return
    for section in ("defaults", "kinds", "groups", "nodes"):
        items = topo.get(section) or {}
        for t in [items] if section == "defaults" else list(items.values()):
            if isinstance(t, dict) and isinstance(t.get("image"), str) and t["image"] in tags:
                t["image"] = tags[t["image"]]


def session_copy(topo_file: Path, name: str, prefix: str, label_key: str, dest: Path, raw: dict | None = None) -> Path:
    """A copy for a prefixed session (PYITE_LAB_PREFIX, e.g. CI): renamed, binds and startup-configs made
    absolute (they were relative to the committed file), every node labelled with the session's prefix."""
    raw = raw if raw is not None else (yaml.safe_load(topo_file.read_text()) or {})
    raw["name"] = name
    base = topo_file.parent.resolve()
    topo = raw.setdefault("topology", {})
    for section in ("defaults", "kinds", "groups", "nodes"):
        items = topo.get(section) or {}
        targets = [items] if section == "defaults" else list(items.values())
        for t in targets:
            if not isinstance(t, dict):
                continue
            if t.get("binds"):
                t["binds"] = [_abs_bind(b, base) for b in t["binds"]]
            if t.get("startup-config"):
                t["startup-config"] = _abs_path(t["startup-config"], base)
    for n in (topo.get("nodes") or {}).values():
        if prefix:   # a renamed copy without a session prefix (a pack's lab) stays a learner's lab (#252)
            n.setdefault("labels", {})[label_key] = prefix
    map_images(topo, image_tag_map())   # a lab test's own image tags (#1643); unset: none
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(f"# session copy of {topo_file}\n" + yaml.safe_dump(raw, sort_keys=False))
    return dest


def _abs_path(src: str, base: Path) -> str:
    return src if src.startswith("/") or src.startswith("__") else str((base / src).resolve())


def _abs_bind(b: str, base: Path) -> str:
    src, sep, rest = str(b).partition(":")
    return (_abs_path(src, base) if src else src) + sep + rest


# ---------------------------------------------------------------- migrating a lab.yaml topology

def strip_topology(text: str) -> str:
    """A lab.yaml (or series.yaml) without its top-level `topology:` block, and the comments right above it."""
    import re
    lines = text.splitlines(keepends=True)
    out, i = [], 0
    while i < len(lines):
        if re.match(r"^topology:\s*(#.*)?$", lines[i]):
            while out and out[-1].lstrip().startswith("#"):
                out.pop()
            i += 1
            while i < len(lines) and (not lines[i].strip() or lines[i][0] in " \t#"):
                i += 1
            continue
        out.append(lines[i])
        i += 1
    return "".join(out)


def migrate(lab) -> Path:
    """Move a lab's (or series') `topology:` out of lab.yaml (series.yaml) into a .clab.yml, and check
    that PYITE reads the very same nodes and links back."""
    from . import core
    d = topo_dir(lab)
    src = d / ("series.yaml" if lab.series else "lab.yaml")
    f = write(lab)
    before = (_plain(lab.nodes), [l.id for l in lab.links])
    store.write_text(src, strip_topology(src.read_text()))
    back = core.load_series(d)[0] if lab.series else core.load_lab(d)
    if (_plain(back.nodes), [l.id for l in back.links]) != before or back.clab_source != f:
        bad = [n for n in lab.nodes if before[0][n] != _plain(back.nodes).get(n)]
        raise core.LabError(f"{lab.id}: the topology read back from {f.name} differs: "
                            + "; ".join(f"{n}: {lab.nodes[n]} -> {back.nodes.get(n)}" for n in bad[:3]))
    return f


def _plain(nodes: dict) -> dict:
    """Nodes without an `image:` that only repeats their kind's image (nothing to write for it)."""
    from . import core
    k = core.kinds()
    return {n: {key: v for key, v in s.items() if not (key == "image" and v == k[s["kind"]]["image"])}
            for n, s in nodes.items()}
