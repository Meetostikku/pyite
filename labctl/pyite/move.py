"""labctl move: move a lesson, a series or a module, and everything that names it (Gitea #1489).

    labctl move platform-docker k8s-basics            # a lesson (or a series, by its id) to another module
    labctl move platform-kubernetes k8s-basics/k3s    # ... into a folder with another name
    labctl move platform-docker k8s-basics --after reading-kubernetes
    labctl move wan-vpn cloud                         # a module to another area (labs/areas.yaml)
    labctl move platform-docker k8s-basics --dry-run  # print the impact table, change nothing

A moved lesson keeps its id by default (ADR-0017, amendment of 2026-12-23): when the new module's track
would give it another id, lab.yaml (a series: series.yaml) gets `id: <old id>`, and nothing else that names
it changes. Learner progress and check-in results are keyed by uid, so they follow the folder either way.
With --rename the lesson takes the id its new place gives, and every old id goes in `aliases:`.

What a lesson move changes, all as text so comments stay:
- the folder (git mv), and the FRR version's folder when the destination module has an FRR version too;
- the `labs:` lists of both modules;
- the check-in questions whose `lab:` is a moved lab (labs/_checkins/<module>.yaml);
- its row in docs/CURRICULUM.md, from the old module's table to the new one's;
- `labs/<module>/<folder>` paths in tracked files (docs/adr and CHANGELOG.md are history: left alone);
- with --rename only: the old ids in workbooks, docs, check-ins, the glossary and videos.yaml's lesson
  keys, and the committed <id>.clab.yml files' names. The video files' own keys never change: they are
  where the files are stored.
Then it writes the VS Code lab guides (.clab.md) again and refreshes docs/CURRICULUM_STATUS.md.
"""
from __future__ import annotations

import re
import shutil
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

from . import core
from .core import LabError

ROW = re.compile(r"^\| (\d+) \| `([a-z0-9-]+)`")
SECTION = re.compile(r"^### ((?:\d\d-)?[a-z0-9-]+) — ")
TEXT_SUFFIXES = {".md", ".yaml", ".yml", ".py", ".sh", ".js", ".ts", ".json", ".txt", ".tsv", ".toml", ".html", ""}
HISTORY = ("docs/adr/", "CHANGELOG.md")   # what was true then: never rewritten


# ---------------------------------------------------------------- text helpers (comments stay)

def _flow(line: str, key: str):
    return re.match(rf"^(\s*{re.escape(key)}:\s*)\[([^\]]*)\](.*)$", line.rstrip("\n"))


def list_remove(text: str, key: str, entry: str) -> str:
    """Remove `entry` from the yaml list `key:` (block or one-line flow list)."""
    lines = text.splitlines(keepends=True)
    for i, ln in enumerate(lines):
        if (m := _flow(ln, key)):
            items = [x.strip() for x in m.group(2).split(",") if x.strip()]
            if entry in items:
                items.remove(entry)
                lines[i] = f"{m.group(1)}[{', '.join(items)}]{m.group(3)}\n"
                return "".join(lines)
        if re.match(rf"{re.escape(key)}:\s*(#.*)?$", ln):
            for j in range(i + 1, len(lines)):
                b = re.match(r"\s*- +([^#\s]+)", lines[j])
                if b and b.group(1) == entry:
                    del lines[j]
                    return "".join(lines)
                if not b and lines[j].strip() and not lines[j].lstrip().startswith("#"):
                    break
    raise LabError(f"'{entry}' is not in the '{key}:' list")


def list_insert(text: str, key: str, entry: str, before: str | None = None, after: str | None = None) -> str:
    """Add `entry` to the yaml list `key:`: at the end, or before / after another entry.
    A missing list is added at the end of the file as a block list."""
    lines = text.splitlines(keepends=True)
    if lines and not lines[-1].endswith("\n"):
        lines[-1] += "\n"
    for i, ln in enumerate(lines):
        if (m := _flow(ln, key)):
            items = [x.strip() for x in m.group(2).split(",") if x.strip()]
            items.insert(_at(items, before, after), entry)
            lines[i] = f"{m.group(1)}[{', '.join(items)}]{m.group(3)}\n"
            return "".join(lines)
        if re.match(rf"{re.escape(key)}:\s*(#.*)?$", ln):
            rows, ind = [], "  "
            for j in range(i + 1, len(lines)):
                b = re.match(r"(\s*)- +([^#\s]+)", lines[j])
                if b:
                    rows.append((j, b.group(2)))
                    ind = b.group(1)
                elif lines[j].strip() and not lines[j].lstrip().startswith("#"):
                    break
            names = [n for _, n in rows]
            k = _at(names, before, after)
            if after:   # right under it, above any comment that leads into the next entry
                at = rows[k - 1][0] + 1
            else:
                at = rows[k][0] if k < len(rows) else (rows[-1][0] + 1 if rows else i + 1)
            lines.insert(at, f"{ind}- {entry}\n")
            return "".join(lines)
    return "".join(lines) + f"{key}:\n  - {entry}\n"


def _at(items: list[str], before: str | None, after: str | None) -> int:
    for ref, off in ((before, 0), (after, 1)):
        if ref:
            if ref not in items:
                raise LabError(f"'{ref}' is not in the list ({', '.join(items)})")
            return items.index(ref) + off
    return len(items)


def set_id(text: str, value: str | None, folder_id: str) -> str:
    """Write `id: <value>` into a lab.yaml or series.yaml (after its uid: line), or remove it (None)."""
    lines = [ln for ln in text.splitlines(keepends=True) if not re.match(r"id:\s", ln)]
    if value is None:
        return "".join(lines)
    at = next((i + 1 for i, ln in enumerate(lines) if re.match(r"uid:", ln)), None)
    if at is None:
        at = next((i + 1 for i, ln in enumerate(lines) if re.match(r"title:", ln)), 0)
    lines.insert(at, f"id: {value}   # kept when it moved (labctl move); its folder alone gives {folder_id}\n")
    return "".join(lines)


def add_alias(text: str, alias: str) -> str:
    y = core._load_yaml(text) or {}
    if alias in [str(a) for a in y.get("aliases") or []]:
        return text
    if "aliases" in y and not y["aliases"]:   # `aliases:` with nothing
        return re.sub(r"(?m)^aliases:.*$", f"aliases: [{alias}]", text, count=1)
    return list_insert(text, "aliases", alias) if "aliases" in y else (text.rstrip("\n") + f"\naliases: [{alias}]\n")


def area_list_edit(text: str, area: str, fn) -> str:
    """Apply fn(items) -> items to one area's one-line `modules: [...]` list in labs/areas.yaml."""
    lines = text.splitlines(keepends=True)
    start = next((i for i, ln in enumerate(lines) if re.match(rf"\s*- id: {re.escape(area)}\s*(#.*)?$", ln)), None)
    if start is None:
        raise LabError(f"no area '{area}' in labs/areas.yaml")
    for i in range(start + 1, len(lines)):
        if re.match(r"\s*- id:", lines[i]):
            break
        if (m := _flow(lines[i], "modules")):
            items = fn([x.strip() for x in m.group(2).split(",") if x.strip()])
            lines[i] = f"{m.group(1)}[{', '.join(items)}]{m.group(3)}\n"
            return "".join(lines)
    raise LabError(f"area '{area}' in labs/areas.yaml has no one-line 'modules: [...]' list")


def split_questions(text: str) -> tuple[str, list[str]]:
    """A check-in file as (everything up to and including `questions:`, [one text block per question])."""
    lines = text.splitlines(keepends=True)
    q = next((i for i, ln in enumerate(lines) if re.match(r"questions:\s*(#.*)?$", ln)), None)
    if q is None:
        return text, []
    head, blocks, ind = "".join(lines[:q + 1]), [], None
    for ln in lines[q + 1:]:
        m = re.match(r"(\s*)- ", ln)
        if m and (ind is None or m.group(1) == ind):
            ind = m.group(1)
            blocks.append(ln)
        elif blocks:
            blocks[-1] += ln
        else:
            head += ln
    return head, blocks


def question_lab(block: str) -> str | None:
    m = re.search(r"^\s+lab:\s*([\w.-]+)", block, re.M)
    return m.group(1) if m else None


def id_pattern(ids) -> re.Pattern:
    """An old id as a whole token: not part of a longer id, a path or a file name's stem."""
    alts = "|".join(re.escape(i) for i in sorted(ids, key=len, reverse=True))
    return re.compile(rf"(?<![\w./-])({alts})(?![\w-]|\.(?:clab|part)\b)")


# ---------------------------------------------------------------- the plan

@dataclass
class Unit:
    """One folder that moves: a lesson or a series (an FRR version is a unit of its own)."""
    src: Path
    dst: Path
    yaml_name: str            # lab.yaml or series.yaml
    old_id: str               # the lesson's id, or the series' id
    new_id: str               # the same unless --rename
    folder_id: str            # the id the new folder gives
    ids: dict[str, str]       # every old lab id in it -> its new id (a series: each step)
    labs: list                # the loaded labs, before the move
    version: bool = False


@dataclass
class Plan:
    kind: str                 # lesson, series or module
    what: str
    dest: str
    rename: bool
    units: list[Unit] = field(default_factory=list)
    moves: list[tuple[Path, Path]] = field(default_factory=list)
    texts: dict[Path, str] = field(default_factory=dict)       # file (where it is now) -> its new text
    rows: list[tuple[str, str, str]] = field(default_factory=list)
    todo: list[str] = field(default_factory=list)              # what is left for a person to do
    guides: bool = False
    checkins: tuple = (0, None, None)                          # (questions moved, from file, to file)
    curriculum: int | str | None = None                        # rows moved, "missing", or None (no row)
    path_hits: list[str] = field(default_factory=list)
    id_hits: list[str] = field(default_factory=list)

    @property
    def root(self) -> Path:
        return core.LABS_DIR.parent

    def text(self, f: Path) -> str:
        return self.texts[f] if f in self.texts else f.read_text()

    def put(self, f: Path, t: str) -> None:
        if f.exists() and t == f.read_text():
            self.texts.pop(f, None)
        else:
            self.texts[f] = t

    def rel(self, f: Path) -> str:
        try:
            return str(f.relative_to(self.root))
        except ValueError:
            return str(f)

    def changed(self, *prefixes: str) -> list[str]:
        return sorted(self.rel(f) for f in self.texts if self.rel(f).startswith(prefixes))

    def row(self, concern: str, effect: str, files: list[str] | str = "") -> None:
        if isinstance(files, list):
            files = ", ".join(f"`{f}`" for f in files[:6]) + (f" and {len(files) - 6} more" if len(files) > 6 else "")
        self.rows.append((concern, effect, files))


def plan(ref: str, dest: str, rename: bool = False, before: str | None = None, after: str | None = None) -> Plan:
    """Work out every change a move makes, without writing anything."""
    mod = core.find_module(ref)
    if mod and not mod["pack"]:
        return _plan_module(mod, dest, before, after)
    lab = core.find_lab(ref)
    if lab.series and ref != lab.series["id"]:
        raise LabError(f"{lab.id} is a step of series {lab.series['id']}: a step moves with its series "
                       f"(labctl move {lab.series['id']} <module>)")
    return _plan_lesson(lab, dest, rename, before, after)


def _module_dir(ref: str) -> tuple[dict, Path]:
    m = core.find_module(ref)
    if not m or m["pack"] or m["dir"] is None:
        raise LabError(f"no course module '{ref}' (labs/<module>/module.yaml; labctl list shows them)")
    return m, m["dir"]


def _versions(mdir: Path) -> dict[str, Path]:
    """A module's FRR (or other) versions: {suffix like -frr: folder}."""
    out = {}
    for v in mdir.parent.glob(f"{mdir.name}-*/module.yaml"):
        sfx = core._yaml(v).get("id_suffix")
        if sfx and v.parent.name == f"{mdir.name}-{str(sfx).strip('-')}":
            out[f"-{str(sfx).strip('-')}"] = v.parent
    return out


def _unit(src: Path, dst: Path, labs: list, rename: bool, version: bool = False) -> Unit:
    ctx = core.tree_context(dst.parent) or {}
    sfx = ctx.get("suffix", "")
    track = ctx.get("track", "")
    folder_id = f"{track + '-' if track else ''}{core._slug(dst.name)}{sfx}"
    first = labs[0]
    is_series = bool(first.series)
    old = first.series["id"] if is_series else first.id
    new = folder_id if rename else old
    base_old, base_new = old.removesuffix(sfx), new.removesuffix(sfx)
    if is_series:   # a step's id is <series id>-<step>, with the version's suffix once, at the end
        ids = {l.id: base_new + l.id[len(base_old):] if l.id.startswith(base_old) else l.id for l in labs}
    else:
        ids = {l.id: new for l in labs}
    return Unit(src=src, dst=dst, yaml_name="series.yaml" if is_series else "lab.yaml", old_id=old, new_id=new,
                folder_id=folder_id, ids=ids, labs=labs, version=version)


def _plan_lesson(lab, dest: str, rename: bool, before, after) -> Plan:
    src = lab.series["path"] if lab.series else lab.path
    src_mod = src.parent
    if not (src_mod / "module.yaml").is_file() or src_mod.parent != core.LABS_DIR:
        raise LabError(f"{lab.id} is not in a course module (labs/<module>/), so labctl move can't move it")
    dkey, _, dname = dest.partition("/")
    dmod, dst_mod = _module_dir(dkey)
    name = dname or src.name
    if not core.SLUG.match(name):
        raise LabError(f"'{name}': use lowercase letters, digits and single dashes")
    if dst_mod == src_mod and name == src.name:
        raise LabError(f"{lab.series['id'] if lab.series else lab.id} is already in {dmod['key']}")
    if (dst_mod / name).exists():
        raise LabError(f"labs/{dst_mod.name}/{name} already exists")
    every = core.all_labs(include_off=True)
    p = Plan(kind="series" if lab.series else "lesson", what=lab.series["id"] if lab.series else lab.id,
             dest=dmod["key"], rename=rename)
    units = [(src, dst_mod / name, [l for l in every if l.path == src or l.path.parent == src], False)]
    src_v, dst_v = _versions(src_mod), _versions(dst_mod)
    for sfx, vdir in src_v.items():
        vsrc = vdir / src.name
        if not vsrc.is_dir():
            continue
        vlabs = [l for l in every if l.path == vsrc or l.path.parent == vsrc]
        if sfx in dst_v:
            units.append((vsrc, dst_v[sfx] / name, vlabs, True))
        else:
            vid = vlabs[0].series["id"] if vlabs and vlabs[0].series else (vlabs[0].id if vlabs else vsrc.name)
            p.todo.append(f"{vid} stays in labs/{vdir.name}: labs/{dst_mod.name}{sfx} doesn't exist. Its link to "
                          f"the original is by uid, so it keeps working, but it shows under {vdir.name}. Make "
                          f"labs/{dst_mod.name}{sfx} and move it there, or leave it")
    for s, d, labs, ver in units:
        u = _unit(s, d, labs, rename, ver)
        p.units.append(u)
        p.moves.append((s, d))
        f = s / u.yaml_name
        t = p.text(f)
        if rename:
            t = set_id(t, None, u.folder_id)
        else:
            t = set_id(t, None if u.old_id == u.folder_id else u.old_id, u.folder_id)
        if rename and u.new_id != u.old_id and not u.labs[0].series:
            t = add_alias(t, u.old_id)
        p.put(f, t)
        if rename and u.labs and u.labs[0].series:
            for l in u.labs:
                if u.ids[l.id] != l.id:
                    lf = l.path / "lab.yaml"
                    p.put(lf, add_alias(p.text(lf), l.id))
        mlist = s.parent / "module.yaml"
        p.put(mlist, list_remove(p.text(mlist), "labs", s.name))
        dlist = d.parent / "module.yaml"
        p.put(dlist, list_insert(p.text(dlist), "labs", name, before if not ver else None, after if not ver else None))
    _checkins(p, src_mod, dst_mod)
    _curriculum(p, src_mod, dst_mod)
    _paths(p)
    if rename:
        _rename_refs(p)
        _clab_renames(p)
    _rows(p, src_mod, dst_mod)
    return p


def _all_ids(p: Plan) -> dict[str, str]:
    out = {}
    for u in p.units:
        out.update(u.ids)
        out[u.old_id] = u.new_id
    return out


def _checkins(p: Plan, src_mod: Path, dst_mod: Path) -> None:
    d = core.LABS_DIR / "_checkins"
    sf, df = d / f"{src_mod.name}.yaml", d / f"{dst_mod.name}.yaml"
    if not sf.is_file():
        return
    moved = {i for u in p.units if not u.version for i in (*u.ids, u.old_id)}
    head, blocks = split_questions(p.text(sf))
    go = [b for b in blocks if question_lab(b) in moved]
    if not go:
        return
    p.put(sf, head + "".join(b for b in blocks if b not in go))
    dtext = p.text(df) if df.exists() else (
        f"# Check-in for {dst_mod.name} (docs/CHECKIN_DESIGN.md). The first option is the right one; the UI shuffles.\n"
        f"module: {dst_mod.name}\nask: 8\npass: 6\nquestions:\n")
    if not dtext.endswith("\n"):
        dtext += "\n"
    p.put(df, dtext + "".join(go))
    p.checkins = (len(go), sf, df)


def _sections(lines: list[str]) -> dict[str, tuple[int, int]]:
    """CURRICULUM.md's module sections: {module key: (heading line, line after its last table row)}."""
    out, cur = {}, None
    for i, ln in enumerate(lines):
        if (m := SECTION.match(ln)):
            cur = m.group(1)
            out[cur] = (i, i + 1)
        elif ln.startswith("## "):
            cur = None
        elif cur and ROW.match(ln):
            out[cur] = (out[cur][0], i + 1)
    return out


def _curriculum(p: Plan, src_mod: Path, dst_mod: Path) -> None:
    f = p.root / "docs" / "CURRICULUM.md"
    if not f.is_file():
        return
    lines = p.text(f).splitlines(keepends=True)
    secs = _sections(lines)
    keys = lambda d: [d.name, *[str(a) for a in core._yaml(d / "module.yaml").get("aliases") or []]]   # noqa: E731
    s = next((secs[k] for k in keys(src_mod) if k in secs), None)
    dsec = next((k for k in keys(dst_mod) if k in secs), None)
    tops = {u.old_id: u.new_id for u in p.units if not u.version}
    rows = [i for i in range(*s) if (m := ROW.match(lines[i])) and m.group(2) in tops] if s else []
    if not rows:
        return
    if dsec is None:
        p.todo.append(f"docs/CURRICULUM.md has no '### {dst_mod.name} — …' section: move the row for "
                      f"{', '.join(tops)} by hand once it has one")
        p.curriculum = "missing"
        return
    nums = [int(ROW.match(lines[i]).group(1)) for i in range(*secs[dsec]) if ROW.match(lines[i])]
    moved = []
    for n, i in enumerate(rows, 1):
        m = ROW.match(lines[i])
        ln = lines[i].replace(f"| {m.group(1)} | `{m.group(2)}`", f"| {max(nums, default=0) + n} | `{tops[m.group(2)]}`", 1)
        moved.append(ln)
    at = secs[dsec][1]
    for i in reversed(rows):
        del lines[i]
        if i < at:
            at -= 1
    if not nums:   # the section has no table yet
        p.todo.append(f"docs/CURRICULUM.md: the {dst_mod.name} section has no lab table; the row went under its heading")
    lines[at:at] = moved
    p.put(f, "".join(lines))
    p.curriculum = len(moved)


def _tracked(root: Path) -> list[Path]:
    try:
        out = subprocess.run(["git", "-C", str(root), "ls-files"], capture_output=True, text=True, check=True).stdout
        files = [root / x for x in out.splitlines()]
    except (OSError, subprocess.CalledProcessError):
        files = []
    if not files:
        files = [f for f in root.rglob("*") if f.is_file() and not ({".git", ".run", "node_modules"} & set(f.parts))]
    return [f for f in files if f.suffix in TEXT_SUFFIXES and f.is_file()
            and not str(f.relative_to(root)).startswith(HISTORY)]


def _read(f: Path) -> str | None:
    try:
        return f.read_text()
    except (UnicodeDecodeError, OSError):
        return None


def _paths(p: Plan) -> None:
    """labs/<module>/<folder> in tracked files -> the new path."""
    subs = [(f"labs/{s.parent.name}/{s.name}", f"labs/{d.parent.name}/{d.name}") for s, d in p.moves]
    pat = re.compile(r"(" + "|".join(re.escape(a) for a, _ in subs) + r")(?![a-z0-9-])")
    new = dict(subs)
    hits = []
    for f in _tracked(p.root):
        if f.name == "0017-id-map.tsv":
            continue
        t = p.text(f) if f in p.texts else _read(f)
        if t is None or not pat.search(t):
            continue
        p.put(f, pat.sub(lambda m: new[m.group(1)], t))
        hits.append(p.rel(f))
    p.path_hits = hits


def _rename_refs(p: Plan) -> None:
    """--rename: old ids -> new ids in workbooks, docs, check-ins, the glossary and videos.yaml's lesson keys."""
    ids = {o: n for o, n in _all_ids(p).items() if o != n}
    if not ids:
        return
    pat = id_pattern(ids)
    root = p.root
    for f in dict.fromkeys([*_tracked(root), *p.texts]):   # with files the move makes, such as a new check-in
        r = p.rel(f)
        md = f.suffix == ".md" and r.startswith(("labs/", "docs/"))
        ok = md or r.startswith("labs/_checkins/") or r == "labctl/ui/glossary.yaml"
        if not ok:
            continue
        t = p.text(f) if f in p.texts else _read(f)
        if t is None or not pat.search(t):
            continue
        p.put(f, pat.sub(lambda m: ids[m.group(1)], t))
        p.id_hits.append(r)
    vf = root / "videos.yaml"
    if vf.is_file():
        t = p.text(vf)
        out = re.sub(r"(?m)^(  )([\w.-]+):(\s*)$", lambda m: f"{m.group(1)}{ids.get(m.group(2), m.group(2))}:{m.group(3)}", t)
        if out != t:
            p.put(vf, out)
            p.id_hits.append("videos.yaml")
    left = set()
    for f in _tracked(root):   # what still says an old id: tests, scripts, code (for a person to read)
        if f.suffix == ".md" or p.rel(f) in p.id_hits:
            continue
        t = p.texts.get(f) or _read(f)
        if t and pat.search(t) and not any(f.is_relative_to(u.src) for u in p.units):
            left.add(p.rel(f))
    if left:
        p.todo.append(f"old ids still appear in {', '.join(sorted(left)[:8])}{' …' if len(left) > 8 else ''}: "
                      f"aliases keep them working; rewrite them if they are meant to name the lab")


def _clab_renames(p: Plan) -> None:
    for u in p.units:
        if u.new_id == u.old_id:
            continue
        for f in sorted(u.src.glob(f"{u.old_id}.clab.*")):
            p.moves.append((f, u.src / (u.new_id + f.name[len(u.old_id):])))
        if any(u.src.glob(f"{u.old_id}.clab.yml")):
            running = core.RUN_DIR / core.scoped(u.old_id)
            if running.exists():
                p.todo.append(f"{u.old_id} has run state in .run/: stop it (labctl stop {u.old_id}) before you rename it")


def _n(n: int, word: str) -> str:
    return f"{n} {word}{'' if n == 1 else 's'}"


def _rows(p: Plan, src_mod: Path, dst_mod: Path) -> None:
    main = [u for u in p.units if not u.version]
    u = main[0]
    n_labs = sum(len(x.labs) for x in p.units)
    if p.rename and u.new_id != u.old_id:
        p.row("Lab ids", f"**renamed**: {u.old_id} → {u.new_id}" + (f" (and its {len(u.labs)} steps)" if u.labs[0].series else ""),
              [p.rel(x.src / x.yaml_name) for x in p.units])
        p.row("aliases:", "every old id goes in `aliases:`, so `labctl start`, links and bookmarks still find it",
              sorted({p.rel(l.path / "lab.yaml") for x in p.units for l in x.labs}))
    elif u.old_id != u.folder_id:
        p.row("Lab ids", f"**unchanged**: `id: {u.old_id}` is written, because module {p.dest} would give {u.folder_id}",
              [p.rel(x.src / x.yaml_name) for x in p.units])
        p.row("aliases:", "none needed (ids stay)")
    else:
        p.row("Lab ids", f"**unchanged**: module {p.dest} has the same track, so its folder gives the same id")
        p.row("aliases:", "none needed (ids stay)")
    p.row("uids, progress", f"**kept** for {'the lab' if n_labs == 1 else f'all {n_labs} labs'}: progress and check-in results key on the uid, which moves with the folder")
    p.row("Folders", "; ".join(f"labs/{s.parent.name}/{s.name} → labs/{d.parent.name}/{d.name}" for s, d in p.moves
                               if s.is_dir()), "git mv")
    p.row("Module lists", f"`labs:` loses {u.src.name} in {src_mod.name}, gains {u.dst.name} in {dst_mod.name}",
          [x for x in p.changed("labs/") if x.endswith("module.yaml")])
    n, sf, df = p.checkins
    if n:
        p.row("Check-in questions", f"{n} move from {sf.name} to {df.name}" + ("" if df.exists() else " (a new file)"),
              [p.rel(sf), p.rel(df)])
        for f in (sf, df):
            have = len(split_questions(p.text(f))[1])
            y = core._load_yaml(p.text(f)) or {}
            ask = y.get("ask", 8)
            if have < ask + 2:
                p.todo.append(f"{p.rel(f)}: {have} questions for ask={ask}; a check-in wants at least {ask + 2}: write more")
    else:
        p.row("Check-in questions", "none name the moved labs")
    c = p.curriculum
    p.row("CURRICULUM", f"{c} row moves to the {dst_mod.name} table" if isinstance(c, int) else
          ("no row found" if c is None else "**by hand**: no section for the new module"), "docs/CURRICULUM.md" if isinstance(c, int) else "")
    guides = [l for x in p.units for l in x.labs if l.data.get("_clab") and not l.reading]
    p.guides = bool(guides)
    p.row("Series clab files", ("names stay (they follow the id); " if u.new_id == u.old_id else "renamed to the new id; ")
          + ("lab guides (.clab.md) written again after the move" if guides else "none (no committed .clab.yml)"))
    if p.rename and u.new_id != u.old_id:
        p.row("videos.yaml", "lesson keys renamed" if "videos.yaml" in p.id_hits else "no entry",
              "videos.yaml" if "videos.yaml" in p.id_hits else "")
        p.row("Links by id", f"rewritten in {_n(len([h for h in p.id_hits if h != 'videos.yaml']), 'file')}", [h for h in p.id_hits if h != "videos.yaml"])
    else:
        p.row("videos.yaml", "no change: lessons are keyed by id, which stays; the files' own keys never change")
        p.row("Links by id", "none break (ids stay)")
    hits = p.path_hits
    p.row("Paths", f"`labs/{src_mod.name}/{u.src.name}` rewritten in {_n(len(hits), 'file')}" if hits else "no file names the old path", hits)
    p.row("areas.yaml", "no change (a lesson move; modules stay where they are)")
    p.todo.append("read the moved workbooks for text such as \"this module\", \"lab 4\" or \"next in this module\"")


def _plan_module(mod: dict, dest: str, before, after) -> Plan:
    area_ids = [a["id"] for a in core.areas()]
    if dest not in area_ids:
        raise LabError(f"move a module to an area ({', '.join(area_ids)}); '{dest}' is not one")
    key = mod["key"]
    f = core.LABS_DIR / "areas.yaml"
    cur = next((a["id"] for a in core.areas() if key in [str(m) for m in a.get("modules") or []]), None)
    p = Plan(kind="module", what=key, dest=dest, rename=False)
    t = p.text(f)
    if cur == dest and not (before or after):
        raise LabError(f"{key} is already in area {dest} (give --before or --after to move it within it)")
    if cur:
        t = area_list_edit(t, cur, lambda xs: [x for x in xs if x != key])
    t = area_list_edit(t, dest, lambda xs: xs[:_at(xs, before, after)] + [key] + xs[_at(xs, before, after):])
    p.put(f, t)
    p.row("Lab ids, uids, progress", "**unchanged**: the module's folder, key and labs stay where they are")
    p.row("areas.yaml", f"{key} leaves {cur or 'no area'} and joins {dest}", ["labs/areas.yaml"])
    p.row("Check-in questions", "no change (keyed by the module)")
    cf = p.root / "docs" / "CURRICULUM.md"
    if cf.is_file():
        _curriculum_section(p, cf, mod, dest)
    p.row("videos.yaml, links, clab files", "no change")
    return p


def _area_heading(area: str) -> list[str]:
    a = next(x for x in core.areas() if x["id"] == area)
    title = str(a.get("title", area)).split("#")[0].strip()
    first = core.areas()[0]["id"] == area
    return [f"## {title}"] + (["## Modules and labs"] if first else [])


def _curriculum_section(p: Plan, f: Path, mod: dict, dest: str) -> None:
    lines = p.text(f).splitlines(keepends=True)
    keys = [mod["key"], *mod["aliases"]]
    start = next((i for i, ln in enumerate(lines) if (m := SECTION.match(ln)) and m.group(1) in keys), None)
    if start is None:
        p.row("CURRICULUM", "no section for this module")
        return
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith(("### ", "## "))), len(lines))
    heads = _area_heading(dest)
    h = next((i for i, ln in enumerate(lines) if ln.rstrip() in heads or any(ln.startswith(x + " ") for x in heads)), None)
    if h is None:
        p.row("CURRICULUM", f"**by hand**: no '{heads[0]}' part to move the {mod['key']} section to")
        p.todo.append(f"docs/CURRICULUM.md: move the '### {mod['key']} — …' section to the {dest} part")
        return
    if h < start and all(not lines[i].startswith("## ") for i in range(h + 1, start)):
        p.row("CURRICULUM", "the section is already in that part")
        return
    block = lines[start:end]
    del lines[start:end]
    if h > start:
        h -= len(block)
    at = next((i for i in range(h + 1, len(lines)) if lines[i].startswith("## ")), len(lines))
    if block and block[-1].strip():
        block.append("\n")
    lines[at:at] = block
    p.put(f, "".join(lines))
    p.row("CURRICULUM", f"the '### {mod['key']}' section moves to the end of '{heads[0]}'", ["docs/CURRICULUM.md"])


# ---------------------------------------------------------------- output and apply

def table(p: Plan) -> str:
    out = [f"labctl move {p.what} → {p.dest}" + (" (--rename)" if p.rename else ""), "",
           "| Concern | Effect | Files |", "|---|---|---|"]
    out += [f"| {a} | {b} | {c} |" for a, b, c in p.rows]
    if p.todo:
        out += ["", "Left for you:"] + [f"- {t}" for t in p.todo]
    return "\n".join(out) + "\n"


def _in_git(root: Path, f: Path) -> bool:
    r = subprocess.run(["git", "-C", str(root), "ls-files", "--error-unmatch", str(f)], capture_output=True)
    return r.returncode == 0


def _mv(root: Path, a: Path, b: Path) -> None:
    b.parent.mkdir(parents=True, exist_ok=True)
    if _in_git(root, a):
        subprocess.run(["git", "-C", str(root), "mv", str(a), str(b)], check=True, capture_output=True)
    else:
        shutil.move(str(a), str(b))


def apply(p: Plan) -> list[str]:
    """Make the planned changes; returns what was regenerated afterwards."""
    root = p.root
    for f, t in p.texts.items():   # edits first, where the files are now; then the moves carry them along
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(t)
    files = sorted([m for m in p.moves if m[0].is_file()], key=lambda m: str(m[0]))
    for a, b in files:             # clab file renames inside a folder that moves next
        _mv(root, a, b)
    for a, b in [m for m in p.moves if m not in files]:
        _mv(root, a, b)
    done = []
    if p.guides:
        done += _write_guides(p)
    if "docs/CURRICULUM.md" in [p.rel(f) for f in p.texts] and (root / "scripts" / "curriculum-status.py").is_file():
        subprocess.run([sys.executable, str(root / "scripts" / "curriculum-status.py")], cwd=root, check=False,
                       capture_output=True)
        done.append("docs/CURRICULUM_STATUS.md")
    return done


def _write_guides(p: Plan) -> list[str]:
    from . import clabguide, clabsrc
    uids = {l.data.get("uid") for u in p.units for l in u.labs if l.data.get("uid")}
    out, seen = [], set()
    for l in core.all_labs(include_off=True):
        if l.data.get("uid") not in uids or l.reading or not l.clab_source:
            continue
        top = clabsrc.topo_dir(l)
        if p.rename and top not in seen:   # its name: is the new id
            clabsrc.write(l)
        seen.add(top)
        out += [p.rel(Path(g)) for g in clabguide.write(l)]
    return sorted(set(out))


def cmd_move(a) -> int:
    p = plan(a.what, a.dest, rename=a.rename, before=a.before, after=a.after)
    print(table(p), end="")
    if a.dry_run:
        print("\n(dry run: nothing changed)")
        return 0
    done = apply(p)
    print(f"\nmoved. Written again: {', '.join(done) or 'nothing'}.")
    print("Next: labctl validate, then scripts/dev/precheck.sh; nothing is committed.")
    return 0


def add_parser(sub) -> None:
    s = sub.add_parser("move", help="move a lesson or series to another module, or a module to another area")
    s.add_argument("what", help="a lab id, a series id, or a module")
    s.add_argument("dest", help="a module (a lesson or series; <module>/<folder> to rename the folder), or an area (a module)")
    s.add_argument("--rename", action="store_true", help="take the id the new place gives; the old ids go in aliases:")
    g = s.add_mutually_exclusive_group()
    g.add_argument("--before", help="put it before this entry of the new list")
    g.add_argument("--after", help="put it after this entry of the new list")
    s.add_argument("--dry-run", action="store_true", help="print the impact table and change nothing")
    s.set_defaults(fn=cmd_move)
