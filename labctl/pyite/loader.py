"""Layout (ADR-0013): moved out of core.py as is (cleanup step 4, Dec 2026). core re-exports every name here,
so `core.<name>` keeps working; names tests patch on core are read as `core.<name>`."""
from __future__ import annotations

import contextlib
import copy
import os
import re
import threading
from pathlib import Path
import yaml
from .uid import is_uid, new_uid

from . import core
from . import store   # labs/ and packs/ through the root helper where this process can't write (#2903)
from .core import (Lab, LabError, _load_yaml, _parse_link, _read_mapping, areas, current_lab, kinds_back, kinds_missing)


NUM_DIR = re.compile(r"^(\d{2})-([a-z0-9]+(?:-[a-z0-9]+)*)$")   # the folder-number fallback only


SLUG = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")


PACK_ID = re.compile(r"^[a-z][a-z0-9]{0,15}$")


MIGRATE = "run scripts/dev/migrate-uids.py --apply"


def pack_dirs() -> list[Path]:
    """Every pack folder: packs/* and the packs inside each folder listed in PYITE_PACKS."""
    bases = [core.PACKS_DIR] + [Path(p).expanduser() for p in os.environ.get("PYITE_PACKS", "").split(":") if p]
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
        key = (tuple(sorted(d.name for d in core.LABS_DIR.iterdir() if (d / "module.yaml").is_file())),
               (core.LABS_DIR / "areas.yaml").stat().st_mtime_ns if (core.LABS_DIR / "areas.yaml").exists() else 0)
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
                mod = _yaml(core.LABS_DIR / n / "module.yaml")
                out[n] = {"pos": 10_000, "area": str(mod["area"]) if mod.get("area") in ids else (ids[0] if ids else None),
                          "listed": False}
    else:
        pos = 0
        for n in names:
            sfx = _yaml(core.LABS_DIR / n / "module.yaml").get("id_suffix")
            if sfx and n.endswith(f"-{str(sfx).strip('-')}") and n.removesuffix(f"-{str(sfx).strip('-')}") in names:
                continue
            mod = _yaml(core.LABS_DIR / n / "module.yaml")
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
            elif root != core.LABS_DIR:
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


MY_PACK = "my"   # where the lab builder and `labctl new <slug>` put your own labs: packs/my/01-labs/NN-<slug>


def ensure_my_pack() -> Path:
    mod = core.PACKS_DIR / MY_PACK / "01-labs"
    store.mkdir(mod)
    if not (core.PACKS_DIR / MY_PACK / "pack.yaml").exists():
        store.write_text((core.PACKS_DIR / MY_PACK / "pack.yaml"), "id: my\ntitle: My labs\n")
    if not (mod / "module.yaml").exists():
        store.write_text((mod / "module.yaml"), 'title: "My labs"\ntrack: ""   # ids are my.<slug>\n')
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
        mod, leaf = core.LABS_DIR / parts[0], parts[1]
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
    store.write_text(f, "".join(lines))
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
        store.write_text(f, "".join(lines))
        return
    i, last, ind = start + 1, start, "  "
    while i < len(lines):
        m = re.match(r"(\s*)- +([^#\s]+)", lines[i])
        if m:
            ind, last = m.group(1), i
            if before and m.group(2) == before:
                lines.insert(i, f"{ind}- {entry}\n")
                store.write_text(f, "".join(lines))
                return
        elif lines[i].strip() and not lines[i].lstrip().startswith("#"):
            break
        i += 1
    lines.insert(last + 1, f"{ind}- {entry}\n")
    store.write_text(f, "".join(lines))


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
    data["_yaml_keys"] = list(data)   # as written, for keys_lint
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
    from . import clabsrc, lite
    f = clabsrc.find(d)
    if f:
        lf = f.with_name(f.name.removesuffix(".clab.yml") + lite.SUFFIX)
        browser = lite.TARGET == "browser" and lf.is_file()   # the browser build: the lite copy's topology
        data["topology"] = clabsrc.topology(lf if browser else f)
        data["_clab"] = str(f)
        if browser:
            data["_lite"] = str(lf)
            full = clabsrc.topology(f)["nodes"]   # same node names: the lite copy keeps the parent's layout
            for n, spec in data["topology"]["nodes"].items():
                if "pos" not in spec and "pos" in full.get(n, {}):
                    spec["pos"] = full[n]["pos"]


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
    from . import lite
    if lite.TARGET != "vm" and data.get("checks"):   # the browser build: vm-only checks don't run there
        data["checks"] = lite.for_target(data["checks"])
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
        own_keys = list(own)   # as written, for keys_lint
        data = {k: sd[k] for k in (*SERIES_SHARED, "_clab") if k in sd}
        if ctx:
            _derive(own, d, ctx, parent=(sid, sd["order"]))
            own["_layout"] = sd["_layout"] + own["_layout"]
        data.update(own)
        data["_yaml_keys"] = own_keys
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


_LABS_LOCK = threading.RLock()   # one rebuild at a time: parallel requests each reloading 700 labs swamp a busy machine


def _fingerprint() -> tuple:
    """Every lab, series, module and pack yaml with its size and mtime: changes whenever a lab is
    added, edited, moved or deleted, and costs a few hundred stat calls instead of parsing them all."""
    out = []
    for root in [core.LABS_DIR, *pack_dirs()]:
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
        key = core._fingerprint()
        if getattr(_SCAN, "depth", 0):
            _SCAN.key = key
    with _LABS_LOCK:
        if core._LABS["key"] != key:
            labs = _load_all()
            core._LABS.update(key=key, labs=labs, broken=dict(BROKEN), dups=dict(DUPLICATES))
        BROKEN.clear(); BROKEN.update(core._LABS["broken"])
        DUPLICATES.clear(); DUPLICATES.update(core._LABS["dups"])
        labs = list(core._LABS["labs"])
    return labs if include_off or not core.kinds_off() else [l for l in labs if not kinds_missing(l)]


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
            return str(d.relative_to(core.LABS_DIR))
        except ValueError:
            return str(d)
    items = [d for d in sorted(core.LABS_DIR.iterdir()) if d.is_dir() and not d.name.startswith((".", "_"))
             and not (d / "module.yaml").is_file() and ((d / "lab.yaml").is_file() or (d / "series.yaml").is_file())]   # legacy flat
    for root in [core.LABS_DIR, *pack_dirs()]:
        if root != core.LABS_DIR:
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
            l.data["_readme_from"] = str(orig.path)   # its workbook, when it has no README of its own (Lab.readme_path)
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
                if not (core.LABS_DIR / name / "module.yaml").is_file():
                    layout.setdefault("areas.yaml", []).append(f"area {a['id']}: no module folder '{name}'")
        for d in sorted(core.LABS_DIR.iterdir()):
            mf = d / "module.yaml"
            if not mf.is_file() or d.name in where:
                continue
            sfx = _yaml(mf).get("id_suffix")
            if sfx and d.name.removesuffix(f"-{str(sfx).strip('-')}") in where:
                continue
            layout.setdefault(rel_labs(d), []).append("module is in no area's 'modules:' list in labs/areas.yaml")
            if NUM_DIR.match(d.name):
                layout[rel_labs(d)].append(f"folder '{d.name}' still has its number; {MIGRATE}")
        for d in sorted(core.LABS_DIR.iterdir()):   # listed layout: module uids are required
            mf = d / "module.yaml"
            if mf.is_file() and _yaml(mf).get("uid") is None:
                layout.setdefault(rel_labs(d), []).append(f"module.yaml: no 'uid:'; {MIGRATE}")
    from . import prereqs   # requires: and after:, resolved for the UI, checked for targets and cycles (#1478)
    prereqs.check(labs, mods, names, layout, rel_labs)
    _IDX.update(uids=uids, names=names, modules=mods, rev=None)


def rel_labs(d: Path) -> str:
    try:
        return str(d.relative_to(core.LABS_DIR))
    except ValueError:
        return str(d)


def _module_index() -> dict[str, dict]:
    """{module key: {key, uid, aliases, title, dir, pack, area, track}} for every module with a lab."""
    core.all_labs(include_off=True)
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
    m = core.find_module(ref)
    return (m["uid"] or m["key"]) if m else ref


def sort_key(l: Lab) -> tuple:
    # a flat legacy lab (before ADR-0013) has no rank: it lists first, as it always has
    rank = l.data.get("_rank") or (-1, 0, str(l.data.get("module", "")), 0, 0, float(l.data.get("order", 99)))
    return (*rank, l.id)


def progress_key(ref: str) -> str:
    """The key a lab's progress is kept under (ADR-0017): its uid; an FRR version shares its
    original's (user, 2026-11-27). Labs without a uid yet use their name. Unknown refs stay as they are."""
    core.all_labs(include_off=True)
    if is_uid(ref) and ref.upper() in _IDX["uids"]:
        return _IDX["uids"][ref.upper()].data["_pkey"]
    l = _IDX["names"].get(ref)
    return l.data["_pkey"] if l else ref


def progress_name(key: str) -> str:
    """The readable id the page keys a progress record by, from its progress key: the original's id
    (an FRR-only lab: its name without the suffix, as the page's pkey() does). Unknown keys stay."""
    core.all_labs(include_off=True)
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
    if (core.LABS_DIR / ref / "lab.yaml").exists():   # exact id: load just that lab, its own errors surface
        return _usable(load_lab(core.LABS_DIR / ref))
    off = [l for l in core.all_labs(include_off=True) if kinds_missing(l)] if core.kinds_off() else []
    left_out = [l for l in off if l.id == ref or ref in (l.data.get("aliases") or [])]
    if left_out:      # an exact id wins over a prefix of its FRR version (ospf-adjacencies-hellos-frr)
        return _usable(left_out[0])
    lab = _find(ref, core.all_labs())
    if lab is None:   # not among the labs this install runs: say why if it's one of the left-out ones
        lab = _find(ref, [l for l in core.all_labs(include_off=True) if kinds_missing(l)])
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
        return current_lab(series[0]) if core.which("docker") and core.topo_up(series[0]) else series[0]
    hits = [l for l in labs if any(n.startswith(ref) for n in [l.id, *(l.data.get("aliases") or [])])]
    if len(hits) == 1:
        return hits[0]
    if not hits:
        return None
    raise LabError(f"'{ref}' is ambiguous: {', '.join(l.id for l in hits)}")
