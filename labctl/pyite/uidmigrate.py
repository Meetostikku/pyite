"""Move a lab tree to the ADR-0017 layout: uids, order lists, folders without NN- numbers.

Used by scripts/dev/migrate-uids.py on the course (labs/) and by packs.py on an imported pack that
was written before ADR-0017 (pack format 1). Idempotent: on a migrated tree it only fixes what is
missing, which is what a branch rebased onto the migration needs (a new NN- lab gets its name, a uid
and its list line, at the place its number implied).

Everything is written as text, never by dumping YAML, so hand-written comments stay.

plan(root) works out what to do without touching anything; apply_renames() and apply_edits() do
it, in two steps so the course migration can commit the renames alone (git then follows every file
through a rebase).
"""
from __future__ import annotations

import re
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

from . import core
from .uid import is_uid

NUM = core.NUM_DIR
ID_MAP = core.REPO / "docs" / "adr" / "0017-id-map.tsv"   # old path -> new path, uid (course only)


@dataclass
class Plan:
    root: Path
    course: bool
    renames: list[tuple[Path, Path]] = field(default_factory=list)   # bottom-up: steps, labs, modules
    lists: dict[Path, tuple[str, list[str]]] = field(default_factory=dict)   # yaml file -> (key, entries) after renames
    module_keys: dict[str, str] = field(default_factory=dict)        # old module key -> new
    areas: dict[str, list[str]] = field(default_factory=dict)         # area id -> new module names, in order
    paths: dict[str, str] = field(default_factory=dict)              # old path (relative to root) -> new
    notes: list[str] = field(default_factory=list)


def _old_numbers() -> dict[str, int]:
    """New relative path -> the folder number it had, from the id map the course migration wrote."""
    out = {}
    if ID_MAP.is_file():
        for ln in ID_MAP.read_text().splitlines()[1:]:
            cols = ln.split("\t")
            if len(cols) >= 3 and (m := NUM.match(Path(cols[1]).name)):
                out[cols[2]] = int(m.group(1))
    return out


def _flow_list(text: str, key: str) -> list[str] | None:
    """The entries of `key:` in a yaml text (block or flow), or None when it has none."""
    import yaml
    try:
        v = (yaml.safe_load(text) or {}).get(key)
    except yaml.YAMLError:
        return None
    return [str(x) for x in v] if isinstance(v, list) else None


def _ordered(d: Path, fname: str, key: str, markers: tuple[str, ...], numbers: dict[str, int], rel) -> list[str]:
    """The new list for a parent: its current list (if any) with unlisted folders put in by their
    number, else every child folder in folder-number order. Entries are the new folder names."""
    kids = [c for c in sorted(d.iterdir()) if c.is_dir() and not c.name.startswith((".", "_"))
            and any((c / m).is_file() for m in markers)]
    have = _flow_list((d / fname).read_text(), key) if (d / fname).is_file() else None
    if have is None:
        return [core._slug(c.name) for c in kids]
    out = [e for e in have if (d / e).is_dir()]
    for c in kids:
        if c.name in out or core._slug(c.name) in out:
            continue
        m = NUM.match(c.name)
        n = int(m.group(1)) if m else 10_000
        at = len(out)
        for i, e in enumerate(out):   # before the first listed folder that had a higher number
            old = numbers.get(rel(d / e))
            if old is not None and old > n:
                at = i
                break
        out.insert(at, core._slug(c.name))
    return out


def plan(root: Path, course: bool) -> Plan:
    p = Plan(root=root, course=course)
    numbers = _old_numbers() if course else {}
    rel = lambda x: str(x.relative_to(root.parent if course else root)) if course else str(x.relative_to(root))
    def rename(old: Path, new: Path):
        if old != new:
            if new.exists():
                p.notes.append(f"can't rename {rel(old)}: {new.name} exists already")
                return False
            p.renames.append((old, new))
        return True
    mods = [d for d in sorted(root.iterdir()) if (d / "module.yaml").is_file()]
    # bottom-up renames, worked out on the old names
    for mod in mods:
        newmod = mod.parent / core._slug(mod.name)
        for d in [c for c in sorted(mod.iterdir()) if c.is_dir() and not c.name.startswith((".", "_"))]:
            if (d / "series.yaml").is_file():
                steps = [s for s in sorted(d.iterdir()) if s.is_dir() and (s / "lab.yaml").is_file()]
                p.lists[newmod / core._slug(d.name) / "series.yaml"] = (
                    "steps", _ordered(d, "series.yaml", "steps", ("lab.yaml",), numbers, rel))
                for s in steps:
                    rename(s, d / core._slug(s.name))
            if (d / "series.yaml").is_file() or (d / "lab.yaml").is_file():
                rename(d, mod / core._slug(d.name))
        p.lists[newmod / "module.yaml"] = ("labs", _ordered(mod, "module.yaml", "labs", ("lab.yaml", "series.yaml"), numbers, rel))
        if rename(mod, newmod) and mod.name != newmod.name:
            p.module_keys[mod.name] = newmod.name
    for old, new in p.renames:   # full old path -> full new path, for references in other files
        o, n = rel(old), rel(new)
        for po, pn in list(p.paths.items()):   # a parent renamed after its child: fix the child's new path
            if pn.startswith(o + "/"):
                p.paths[po] = n + pn[len(o):]
        p.paths[o] = n
    if course:
        p.areas = _area_plan(root, mods, numbers)
    else:
        p.lists[root / "pack.yaml"] = ("modules", _ordered(root, "pack.yaml", "modules", ("module.yaml",), {}, rel))
    return p


def _area_plan(root: Path, mods: list[Path], numbers: dict[str, int]) -> dict[str, list[str]]:
    """areas.yaml `modules:` per area: today's lists kept, unlisted modules put in by number (by their
    `area:` before ADR-0017, the first area without one). FRR versions are never listed."""
    import yaml
    data = yaml.safe_load((root / "areas.yaml").read_text()) or {}
    ids = [a["id"] for a in data.get("areas") or []]
    out = {a["id"]: [str(m) for m in a.get("modules") or []] for a in data.get("areas") or []}
    listed = {m for ms in out.values() for m in ms}
    for mod in mods:   # in folder order
        name = core._slug(mod.name)
        y = core._yaml(mod / "module.yaml")
        sfx = f"-{str(y['id_suffix']).strip('-')}" if y.get("id_suffix") else ""
        if sfx and name.endswith(sfx) and any(core._slug(m.name) == name.removesuffix(sfx) for m in mods):
            continue   # an FRR version sits with its original
        if name in listed:
            continue
        area = str(y.get("area") or (ids[0] if ids else "networking"))
        lst = out.setdefault(area, [])
        n = int(NUM.match(mod.name).group(1)) if NUM.match(mod.name) else 10_000
        at = len(lst)
        for i, e in enumerate(lst):
            old = numbers.get(f"labs/{e}")
            if old is not None and old > n:
                at = i
                break
        lst.insert(at, name)
        listed.add(name)
    return out


# ---------------------------------------------------------------- doing it

def apply_renames(p: Plan, git: bool) -> None:
    for old, new in p.renames:
        if git:
            subprocess.run(["git", "mv", str(old), str(new)], cwd=core.REPO, check=True, capture_output=True)
        else:
            old.rename(new)


def _set_block_list(f: Path, key: str, entries: list[str], comment: str) -> None:
    """Write `key:` as a block list in a yaml file, replacing the one there (as text)."""
    text = f.read_text()
    lines = text.splitlines(keepends=True)
    start = next((i for i, ln in enumerate(lines) if re.match(rf"{re.escape(key)}:(\s|$)", ln)), None)
    block = [f"{key}:{'   # ' + comment if comment else ''}\n"] + [f"  - {e}\n" for e in entries]
    if start is None:
        if lines and not lines[-1].endswith("\n"):
            lines[-1] += "\n"
        lines += block
    else:
        end = start + 1
        if not re.match(rf"{re.escape(key)}:\s*\[", lines[start]):
            while end < len(lines) and (re.match(r"\s+-\s", lines[end]) or re.match(r"\s*#", lines[end]) and lines[end].startswith(" ")):
                end += 1
        lines[start:end] = block
    f.write_text("".join(lines))


def _drop_key(f: Path, key: str) -> None:
    lines = f.read_text().splitlines(keepends=True)
    out = [ln for ln in lines if not re.match(rf"{re.escape(key)}:\s", ln)]
    if out != lines:
        f.write_text("".join(out))


def _add_alias(f: Path, alias: str) -> None:
    text = f.read_text()
    have = _flow_list(text, "aliases") or []
    if alias in have:
        return
    if re.search(r"^aliases:\s*\[", text, re.M):
        text = re.sub(r"^(aliases:\s*\[)", lambda m: m.group(1) + alias + ", ", text, count=1, flags=re.M)
        f.write_text(text)
    elif re.search(r"^aliases:\s*(#.*)?$", text, re.M):
        core.list_append_text(f, "aliases", alias)
    else:
        f.write_text(text + ("" if text.endswith("\n") else "\n")
                     + f"aliases: [{alias}]   # the module's key before ADR-0017 (check-ins, links, test-labs)\n")


def _set_after_uid(f: Path, key: str, value: str) -> None:
    """Write `key: value` right after the uid line (or replace it)."""
    text = f.read_text()
    if re.search(rf"^{key}:", text, re.M):
        text = re.sub(rf"^{key}:.*$", f"{key}: {value}", text, count=1, flags=re.M)
    else:
        text = re.sub(r"^(uid:.*\n)", lambda m: m.group(1) + f"{key}: {value}\n", text, count=1, flags=re.M)
    f.write_text(text)


def apply_edits(p: Plan) -> dict:
    """Uids, lists, areas, variant_of, module aliases and references. Returns {uid map rows, counts}."""
    root = p.root
    n = {"uids": 0, "lists": 0, "aliases": 0, "variant_of": 0, "refs": 0}
    for f, (key, entries) in p.lists.items():
        if f.is_file():
            have = _flow_list(f.read_text(), key)
            if have != entries:
                _set_block_list(f, key, entries, "course order (ADR-0017)" if key != "modules" else "")
                n["lists"] += 1
    for f in sorted(root.rglob("*.yaml")):
        if f.name in ("lab.yaml", "series.yaml", "module.yaml") and not any(x.startswith((".", "_")) for x in f.relative_to(root).parts[:-1]) \
                and "solution" not in f.parts and "configs" not in f.parts:
            if not re.search(r"^uid:", f.read_text(), re.M):
                core.add_uid_text(f)
                n["uids"] += 1
    if p.course:
        af = root / "areas.yaml"
        text = af.read_text()
        for aid, mods in p.areas.items():
            text = _area_set(text, aid, mods)
        af.write_text(text)
        for mf in root.glob("*/module.yaml"):
            _drop_key(mf, "area")
    for old, new in p.module_keys.items():   # module aliases: the old key keeps check-ins, links, arguments
        mf = (root / new / "module.yaml")
        if mf.is_file():
            _add_alias(mf, old)
            n["aliases"] += 1
    # FRR versions point at their original by uid
    core._LABS["key"] = None
    core._COURSE["key"] = None
    labs = core.all_labs(include_off=True) if p.course else __import__("pyite.packs", fromlist=["labs_in"]).labs_in(root)[0]
    by_id = {l.id: l for l in labs}
    for l in labs:
        sfx = l.data.get("variant")
        if not sfx:
            continue
        orig = by_id.get(l.id.removesuffix(f"-{sfx}"))
        if orig and orig.data.get("uid") and not core._yaml(l.path / "lab.yaml").get("variant_of"):
            _set_after_uid(l.path / "lab.yaml", "variant_of", orig.data["uid"])
            n["variant_of"] += 1
    if p.module_keys and p.course:
        n["refs"] = _rewrite_refs(p)
    return n


def _area_set(text: str, aid: str, mods: list[str]) -> str:
    """Put `modules: [...]` (one line) under the area `aid` in areas.yaml text."""
    lines = text.splitlines(keepends=True)
    i = next((k for k, ln in enumerate(lines) if re.match(rf"\s*-\s+id:\s*{re.escape(aid)}\s*(#.*)?$", ln)), None)
    if i is None:
        return text
    ind = re.match(r"(\s*)-", lines[i]).group(1) + "  "
    j = i + 1
    while j < len(lines) and lines[j].startswith(ind) and not re.match(r"\s*-\s+id:", lines[j]):
        if re.match(rf"{ind}modules:", lines[j]):
            del lines[j]
            while j < len(lines) and re.match(rf"{ind}\s+-\s", lines[j]):
                del lines[j]
            continue
        j += 1
    lines.insert(j, f"{ind}modules: [{', '.join(mods)}]\n")
    return "".join(lines)


SKIP_REFS = {"labctl/tests/test_layout.py", "labctl/tests/test_uid_layout.py", "scripts/dev/migrate-layout.py",
             "scripts/dev/migrate-uids.py", "docs/adr/0013-lab-layout-and-packs.md",
             "docs/adr/0017-lab-uids-and-list-ordering.md", "docs/adr/0017-id-map.tsv", "CHANGELOG.md"}
TEXT = {".md", ".py", ".sh", ".ts", ".js", ".mjs", ".yaml", ".yml", ".json", ".txt", ".toml", ".cfg", ".html", ""}


def _rewrite_refs(p: Plan) -> int:
    """In the course: old module keys (`06-ospf`) in workbook code spans, check-in files, `after:`,
    CURRICULUM headings, and labs/NN-... paths in every text file of the repository."""
    repo = core.REPO
    count = 0
    keys = p.module_keys
    ck = p.root / "_checkins"
    for old, new in keys.items():   # check-in files take the new key
        f = ck / f"{old}.yaml"
        if f.is_file():
            subprocess.run(["git", "mv", str(f), str(ck / f"{new}.yaml")], cwd=repo, check=True, capture_output=True)
            g = ck / f"{new}.yaml"
            g.write_text(re.sub(rf"^module:\s*{re.escape(old)}\s*$", f"module: {new}", g.read_text(), count=1, flags=re.M))
            count += 1
    for mf in p.root.glob("*/module.yaml"):
        t = mf.read_text()
        u = re.sub(r"^(after:\s*)(\S+)", lambda m: m.group(1) + keys.get(m.group(2), m.group(2)), t, flags=re.M)
        if u != t:
            mf.write_text(u)
            count += 1
    paths = sorted(p.paths.items(), key=lambda kv: -len(kv[0]))
    path_re = re.compile(r"labs/(?:\d\d-[a-z0-9-]+)(?:/[\w.-]+)*")
    span_re = re.compile(r"`(" + "|".join(re.escape(k) for k in sorted(keys, key=len, reverse=True)) + r")`")
    head_re = re.compile(r"^(### )(" + "|".join(re.escape(k) for k in keys) + r")( — )", re.M)
    files = subprocess.run(["git", "ls-files"], cwd=repo, capture_output=True, text=True, check=True).stdout.split("\n")
    for rel in files:
        if not rel or rel in SKIP_REFS or "/vendor/" in rel or rel.startswith(("labctl/ui/vendor", "infra/", "docs/adr/")) \
                or "RELEASE_NOTES" in rel:   # history keeps the names it had
            continue
        f = repo / rel
        if not f.is_file() or f.suffix not in TEXT or f.stat().st_size > 2_000_000:
            continue
        try:
            t = f.read_text()
        except UnicodeDecodeError:
            continue
        def fix_path(m):
            s = m.group(0)
            for o, nw in paths:
                if s == o or s.startswith(o + "/"):
                    return nw + s[len(o):]
            return s
        u = path_re.sub(fix_path, t) if "labs/" in t else t
        if rel.endswith(".py"):   # paths built in code: LABS / "ospf" / "adjacencies", or "ospf/02-x"
            u = _fix_code_paths(u, paths, keys)
        if rel.endswith(".md") and (rel.startswith("labs/") or rel.startswith("docs/")):
            u = span_re.sub(lambda m: f"`{keys[m.group(1)]}`", u)
        if rel == "docs/CURRICULUM.md":
            u = head_re.sub(lambda m: m.group(1) + keys[m.group(2)] + m.group(3), u)
        if u != t:
            f.write_text(u)
            count += 1
    return count


SEG_CHAIN = re.compile(r'"([\w.-]+)"(?:\s*/\s*"[\w.-]+")+|"(\d\d-[a-z0-9-]+(?:/[\w.-]+)+)"')


def _fix_code_paths(text: str, paths: list[tuple[str, str]], keys: dict[str, str]) -> str:
    """"ospf" / "adjacencies" chains and "ospf/02-x" strings that name a real course folder."""
    def mapped(segs: list[str]) -> list[str] | None:
        start = next((i for i, x in enumerate(segs) if x in keys and (i == 0 or segs[i - 1] == "labs")), None)
        if start is None:
            return None
        full = "labs/" + "/".join(segs[start:])
        for o, nw in paths:
            if full == o or full.startswith(o + "/"):
                return segs[:start] + (nw + full[len(o):]).split("/")[1:]
        return None
    def fix(m):
        if m.group(2):
            out = mapped(m.group(2).split("/"))
            return f'"{"/".join(out)}"' if out else m.group(0)
        segs = re.findall(r'"([\w.-]+)"', m.group(0))
        out = mapped(segs)
        return " / ".join(f'"{x}"' for x in out) if out else m.group(0)
    return SEG_CHAIN.sub(fix, text)


def id_map_rows(p: Plan) -> list[str]:
    """old path, new path, uid: one row per renamed folder (course), for reviewers and outside tools."""
    rows = ["kind\told\tnew\tuid\tname"]
    core._LABS["key"] = None
    by_path = {}
    for l in core.all_labs(include_off=True):
        by_path[str(l.path.relative_to(core.REPO))] = l
        if l.series and l.series["step"] == 1:
            by_path[str(l.series["path"].relative_to(core.REPO))] = ("series", l.series)
    for old, new in sorted(p.paths.items()):
        f = core.REPO / new
        kind = "module" if (f / "module.yaml").is_file() else "series" if (f / "series.yaml").is_file() else "lab"
        y = core._yaml(f / f"{kind if kind != 'lab' else 'lab'}.yaml")
        hit = by_path.get(new)
        name = hit.id if isinstance(hit, core.Lab) else hit[1]["id"] if hit else (f.name if kind == "module" else "")
        rows.append(f"{kind}\t{old}\t{new}\t{y.get('uid', '')}\t{name}")
    return rows
