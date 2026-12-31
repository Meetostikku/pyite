"""Lab sharing (P06): export a lab or a pack as one file, import one from a file or a URL.

The file is a gzipped tar of one pack folder (ADR-0013, ADR-0017): `<pack>/pack.yaml` (with its
`modules:` list), `<pack>/<module>/...`. A single lab exports as a pack holding just that lab (a series
step brings its whole series). Format 2 (ADR-0017) carries every lab's, series' and module's `uid:`:
an export is the same lab, so importing it again, or an update of it, finds the same progress. A
format-1 pack (NN- folders, no uids) is upgraded when it is staged.

Importing is two steps, so a person sees what a pack asks for before it lands:
  stage(data)  unpacks into packs/.incoming/<token>/ (safely: no paths outside the folder, no links,
               size and file caps) and returns a review: the labs, validate's problems, and the
               settings that reach outside a lab's containers (host folders, ports, other images).
  commit(token) moves it to packs/<pack>/. A pack that asks for more than the safe settings needs
               allow=True; an existing pack needs replace=True.

A lab always runs its own scripts and commands in its nodes, so an imported pack is only as safe as
the person who wrote it: the review says so, and the UI repeats it.
"""
from __future__ import annotations

import io
import os
import re
import secrets
import shutil
import tarfile
import time
import urllib.request
from pathlib import Path

import yaml

from . import core
from . import store   # packs/ through the root helper where this process can't write it (#2903)
from .core import LabError

FORMAT = 2   # ADR-0017: uids and order lists
SUFFIX = ".pyite.tgz"
MAX_FILE = 20 * 1024 * 1024        # the .tgz itself
MAX_UNPACKED = 64 * 1024 * 1024    # everything in it, unpacked
MAX_MEMBERS = 3000
STAGE_TTL = 3600                   # an import not committed within an hour is cleaned up

# lab.yaml node settings an imported pack may use without asking. Anything else is passed straight to
# containerlab (core.PASSTHROUGH) and can reach outside the lab: host folders (binds), host ports,
# another image, the container's command or management address.
SAFE_NODE_KEYS = {"kind", "config", "label", "pos", "level", "role", "exec", "init", "env", "sysctls",
                  "startup-delay", "memory", "cpu", "group", "description", "note"}
SAFE_TOPO_KEYS = {"nodes", "links", "defaults"}
SKIP = {"__pycache__", ".DS_Store", ".git"}


def incoming_dir() -> Path:
    """Where a pack is unpacked and checked before it is installed: packs/.incoming, or .run/incoming where this
    process can't write packs/ (the web UI on a Linux host with the root helper on, #2903)."""
    d = core.PACKS_DIR / ".incoming"
    return core.RUN_DIR / "incoming" if store._via_helper(d) else d


# ---------------------------------------------------------------- export

def _pack_id(text: str) -> str:
    """A pack id from free text: lowercase letters and digits, starting with a letter, 16 at most."""
    s = re.sub(r"[^a-z0-9]", "", text.lower())
    s = re.sub(r"^[0-9]+", "", s)[:16]
    return s or "shared"


def _copy_tree(src: Path, dst: Path) -> None:
    """Copy a lab folder, leaving out hidden files, caches and links."""
    for dp, dns, fns in os.walk(src):
        dns[:] = sorted(d for d in dns if d not in SKIP and not d.startswith("."))
        out = dst / Path(dp).relative_to(src)
        out.mkdir(parents=True, exist_ok=True)
        for f in sorted(fns):
            p = Path(dp) / f
            if f in SKIP or f.startswith(".") or p.is_symlink() or not p.is_file():
                continue
            shutil.copyfile(p, out / f)
            if f in ("lab.yaml", "series.yaml"):   # an `id:` kept by labctl move is the course's id: in a pack its place names it (#1489)
                text = (out / f).read_text()
                kept = re.sub(r"(?m)^id:[^\n]*\n", "", text)
                if kept != text:
                    (out / f).write_text(kept)


def _dump(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(yaml.safe_dump(data, sort_keys=False, allow_unicode=True))


def _lab_key(lab: core.Lab, root: Path) -> str:
    return str(lab.path.relative_to(root))


def _rewrite_ids(old_root: Path, old_labs: list[core.Lab], new_root: Path) -> None:
    """A lab's id comes from where it sits, so it changes when it moves into another pack. Rewrite the
    old ids in the copied workbooks (labctl commands, links to other labs of the pack) to the new ones."""
    new = {_lab_key(l, new_root): l.id for l in labs_in(new_root)[0]}
    ids = {l.id: new[k] for l in old_labs if (k := _lab_key(l, old_root)) in new and new[k] != l.id}
    for s in {l.series["id"] for l in old_labs if l.series}:   # a series' own id prefixes its steps' ids
        steps = [l for l in old_labs if l.series and l.series["id"] == s]
        if steps and steps[0].id in ids:
            ids.setdefault(s, ids[steps[0].id][: -(len(steps[0].id) - len(s))] if steps[0].id.startswith(s) else s)
    if not ids:
        return
    pat = re.compile(r"(?<![\w.-])(" + "|".join(re.escape(i) for i in sorted(ids, key=len, reverse=True)) + r")(?![\w-])")
    for md in new_root.rglob("*.md"):
        text = md.read_text()
        out = pat.sub(lambda m: ids[m.group(1)], text)
        if out != text:
            md.write_text(out)


def export(ref: str, as_id: str | None = None) -> tuple[bytes, str]:
    """(file bytes, file name) for a pack id, or for one lab (or the series a step belongs to)."""
    import tempfile
    packs = {d.name: d for d in core.pack_dirs()}
    with tempfile.TemporaryDirectory(prefix="pyite-export-") as tmp:
        if ref in packs:
            src = packs[ref]
            pid = _pack_id(as_id) if as_id else (ref if ref != core.MY_PACK else "mylabs")
            root = Path(tmp) / pid
            meta = core._yaml(src / "pack.yaml")
            meta.update(id=pid, pyite_format=FORMAT)
            meta.setdefault("title", pid)
            _dump(root / "pack.yaml", meta)
            for d in sorted(src.iterdir()):
                if d.is_dir() and (d / "module.yaml").is_file():
                    _copy_tree(d, root / d.name)
            old_root, old_labs = src, labs_in(src)[0]
        else:
            lab = core.find_lab(ref)
            folder = lab.series["path"] if lab.series else lab.path
            mod = folder.parent
            if not (mod / "module.yaml").is_file():
                raise LabError(f"{lab.id} is not in a module folder (<module>/module.yaml), so it can't be exported")
            src_pack = (mod.parent / "pack.yaml").is_file() and mod.parent.name
            title = lab.series["title"] if lab.series else lab.data.get("title", lab.id)
            pid = _pack_id(as_id or (src_pack if src_pack and src_pack != core.MY_PACK else core._slug(folder.name)))
            root = Path(tmp) / pid
            meta = {"id": pid, "title": title, "pyite_format": FORMAT,
                    "exported_from": lab.series["id"] if lab.series else lab.id}
            mod_meta = core._yaml(mod / "module.yaml")
            if isinstance(mod_meta.get("labs"), list):   # the module of one lab lists just that lab
                mod_meta["labs"] = [folder.name]
                meta["modules"] = [mod.name]
            mod_meta.pop("aliases", None)   # the course module's old keys mean nothing in the pack
            _dump(root / "pack.yaml", meta)
            if src_pack == core.MY_PACK:   # "my" labs have an empty track: keep the slug-only ids
                mod_meta.setdefault("track", "")
            _dump(root / mod.name / "module.yaml", mod_meta)
            _copy_tree(folder, root / mod.name / folder.name)
            old_root = mod.parent
            old_labs = [l for l in core.all_labs(include_off=True) if l.path.is_relative_to(folder)] or [lab]
        _rewrite_ids(old_root, old_labs, root)
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode="w:gz", format=tarfile.PAX_FORMAT) as tar:
            for p in sorted(root.rglob("*")):
                if p.is_file():
                    info = tar.gettarinfo(str(p), arcname=str(p.relative_to(tmp)))
                    info.uid = info.gid = 0; info.uname = info.gname = ""; info.mode = 0o644
                    with open(p, "rb") as f:
                        tar.addfile(info, f)
    return buf.getvalue(), f"{pid}{SUFFIX}"


# ---------------------------------------------------------------- import: fetch and unpack

def fetch(url: str) -> bytes:
    """Download a pack file (http or https), at most MAX_FILE bytes."""
    if not re.match(r"^https?://", url, re.I):
        raise LabError("give an http:// or https:// address")
    req = urllib.request.Request(url, headers={"User-Agent": "pyite-import"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            data = r.read(MAX_FILE + 1)
    except Exception as e:
        raise LabError(f"could not download {url}: {e}") from None
    if len(data) > MAX_FILE:
        raise LabError(f"the file is bigger than {MAX_FILE // 2**20} MB")
    return data


def _unpack(data: bytes, dest: Path) -> str:
    """Unpack a pack file into dest/<pack>/ and return the pack folder name. Refuses anything that is
    not plain folders and files under one top folder, and archives that are too big."""
    if len(data) > MAX_FILE:
        raise LabError(f"the file is bigger than {MAX_FILE // 2**20} MB")
    try:
        tar = tarfile.open(fileobj=io.BytesIO(data), mode="r:*")
        members = tar.getmembers()
    except (tarfile.TarError, EOFError, OSError) as e:
        raise LabError(f"not a PYITE pack file ({e})") from None
    if len(members) > MAX_MEMBERS:
        raise LabError(f"the pack has more than {MAX_MEMBERS} files")
    tops, total, names = set(), 0, {}
    for m in members:
        name = m.name[2:] if m.name.startswith("./") else m.name
        if name in ("", "."):
            continue
        names[m.name] = name
        parts = Path(name).parts
        if not parts or name.startswith("/") or ".." in parts or "\\" in name:
            raise LabError(f"refused: '{m.name}' points outside the pack folder")
        if not (m.isfile() or m.isdir()):
            raise LabError(f"refused: '{m.name}' is a link or a special file")
        total += m.size
        if total > MAX_UNPACKED:
            raise LabError(f"the pack unpacks to more than {MAX_UNPACKED // 2**20} MB")
        tops.add(parts[0])
    if len(tops) != 1:
        raise LabError("a pack file holds exactly one top folder (the pack)")
    top = tops.pop()
    if not core.PACK_ID.match(top):
        raise LabError(f"'{top}' is not a pack id (lowercase letters and digits, starting with a letter)")
    dest.mkdir(parents=True, exist_ok=True)
    for m in members:
        if m.name not in names:
            continue
        target = dest / names[m.name]
        if not target.resolve().is_relative_to(dest.resolve()):
            raise LabError(f"refused: '{m.name}' points outside the pack folder")
        if m.isdir():
            target.mkdir(parents=True, exist_ok=True)
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        src = tar.extractfile(m)
        with open(target, "wb") as out:
            shutil.copyfileobj(src, out)
        os.chmod(target, 0o644)
    if not (dest / top / "pack.yaml").is_file():
        raise LabError(f"no {top}/pack.yaml: not a PYITE pack")
    return top


# ---------------------------------------------------------------- import: review

def labs_in(root: Path) -> tuple[list[core.Lab], dict[str, str]]:
    """The labs of one pack folder, and the folders that failed to load (name -> why)."""
    labs, broken = [], {}
    for mod in core.children(root)[0]:
        for d in core.children(mod)[0]:
            try:
                if (d / "series.yaml").is_file():
                    labs += core.load_series(d)
                elif (d / "lab.yaml").is_file():
                    labs.append(core.load_lab(d))
            except Exception as e:
                broken[f"{mod.name}/{d.name}"] = str(e).splitlines()[0]
    return labs, broken


def asks(lab: core.Lab) -> list[str]:
    """What a lab's topology asks for beyond the safe settings, one line each."""
    out = []
    topo = lab.data.get("topology") or {}
    for k in sorted(set(topo) - SAFE_TOPO_KEYS):
        out.append(f"topology '{k}:'")
    if lab.clab_source:   # labctl deploys only what it reads from the file (core.render); say what it leaves out
        from . import clabsrc
        ignored = clabsrc.ignored(lab)
        if ignored:
            out.append(f"{lab.clab_source.name} has settings labctl won't deploy: {ignored[0]}"
                       + (f" (and {len(ignored) - 1} more)" if len(ignored) > 1 else ""))
    known = core.kinds()
    for name, spec in lab.nodes.items():
        if spec.get("kind") not in known:
            out.append(f"node {name}: kind '{spec.get('kind')}' is not one of PYITE's ({', '.join(known)})")
        for k in sorted(set(spec) - SAFE_NODE_KEYS):
            v = spec[k]
            out.append(f"node {name}: {k}: {v if isinstance(v, (str, int, float)) else yaml.safe_dump(v, default_flow_style=True).strip()}")
        cfg = spec.get("config")
        if cfg is not None and (not isinstance(cfg, str) or "/" in cfg or "\\" in cfg or cfg.startswith(".")):
            out.append(f"node {name}: config '{cfg}' is not a file in the lab's configs/ folder")
    return out


# ---------------------------------------------------------------- uids (ADR-0017)

def upgrade(root: Path) -> bool:
    """A format-1 pack (NN- folders, no uids) gets the ADR-0017 layout: the same code as the course
    migration, run on the staged copy. True if it changed anything."""
    from . import uidmigrate
    p = uidmigrate.plan(root, course=False)
    missing = any(not core._yaml(f).get("uid") for f in _uid_files(root))
    if not p.renames and not missing and all((f.is_file() and uidmigrate._flow_list(f.read_text(), k) == e)
                                             for f, (k, e) in p.lists.items()):
        return False
    uidmigrate.apply_renames(p, git=False)
    uidmigrate.apply_edits(p)
    meta = core._yaml(root / "pack.yaml")
    if meta.get("pyite_format") != FORMAT:
        text = (root / "pack.yaml").read_text()
        text = re.sub(r"^pyite_format:.*$", f"pyite_format: {FORMAT}", text, flags=re.M) if "pyite_format:" in text \
            else text + f"pyite_format: {FORMAT}\n"
        (root / "pack.yaml").write_text(text)
    core._LABS["key"] = None
    return True


def _uid_files(root: Path) -> list[Path]:
    return [f for f in sorted(root.rglob("*.yaml")) if f.name in ("lab.yaml", "series.yaml", "module.yaml")
            and not {"solution", "configs"} & set(f.relative_to(root).parts[:-1])]


def _own_duplicates(root: Path):
    seen = {}
    for f in _uid_files(root):
        u = str(core._yaml(f).get("uid") or "").upper()
        if u and u in seen:
            return u, seen[u].relative_to(root), f.relative_to(root)
        seen.setdefault(u, f)
    return None


def _taken_uids(except_pack: str | None) -> dict[str, str]:
    """uid -> where it is used, over labs/ and every installed pack but one (an update of itself)."""
    out = {}
    for base in [core.LABS_DIR, *[d for d in core.pack_dirs() if d.name != except_pack]]:
        for f in _uid_files(base):
            u = core._yaml(f).get("uid")
            if u:
                out[str(u).upper()] = str(f.parent.relative_to(core.REPO) if f.is_relative_to(core.REPO) else f.parent)
    return out


def copies(root: Path, replace: bool) -> dict[str, str]:
    """The pack's uids that belong to another lab already (a copy): {uid: where it is used}. An update
    of an installed pack (same id, replace) keeps its own uids."""
    taken = _taken_uids(root.name if replace else None)
    return {u: taken[u] for f in _uid_files(root) if (u := str(core._yaml(f).get("uid") or "").upper()) in taken}


def _reissue(root: Path, hits: dict[str, str]) -> dict[str, str]:
    """A copy never takes over another lab's progress: new uids for `hits`, `copied_from:` on each, and
    the pack's own variant_of pointers moved with them. Returns {old: new}."""
    from .uid import new_uid
    new = {}
    for f in _uid_files(root):
        text = f.read_text()
        m = re.search(r"^uid:\s*(\S+)", text, re.M)
        if m and m.group(1).upper() in hits:
            u = new.setdefault(m.group(1).upper(), new_uid())
            text = text[:m.start()] + f"uid: {u}\ncopied_from: {m.group(1).upper()}" + text[m.end():]
            f.write_text(text)
    for f in _uid_files(root):
        text = f.read_text()
        out = re.sub(r"^(variant_of:\s*)(\S+)", lambda m: m.group(1) + new.get(m.group(2).upper(), m.group(2)), text, flags=re.M)
        if out != text:
            f.write_text(out)
    core._LABS["key"] = None
    return new


def review(root: Path) -> dict:
    labs, broken = labs_in(root)
    meta = core._yaml(root / "pack.yaml")
    problems = {f"{k}": [v] for k, v in broken.items()}
    for l in labs:
        try:
            errs = core.validate(l)
        except Exception as e:
            errs = [str(e)]
        if errs:
            problems[l.id] = errs
    wants = {l.id: a for l in labs if (a := asks(l))}
    scripts = sum(1 for p in root.rglob("*") if p.is_file() and p.suffix in (".sh", ".py"))
    return {
        "id": root.name, "title": meta.get("title") or root.name, "version": meta.get("version"),
        "license": meta.get("license"),
        "labs": [{"id": l.id, "title": l.data.get("title", l.id), "module": l.data.get("module"),
                  "nodes": len(l.nodes)} for l in labs],
        "problems": problems, "asks": wants, "scripts": scripts,
        "exists": (core.PACKS_DIR / root.name).exists(),
        # uids another lab already has: on import these labs get new ones (a copy keeps no one's progress)
        "copies": copies(root, replace=(core.PACKS_DIR / root.name).exists()),
        "reserved": root.name == core.MY_PACK,
    }


# ---------------------------------------------------------------- import: stage and commit

def _clean_incoming() -> None:
    d = incoming_dir()
    if not d.is_dir():
        return
    for t in d.iterdir():
        try:
            if time.time() - t.stat().st_mtime > STAGE_TTL:
                shutil.rmtree(t, ignore_errors=True)
        except OSError:
            pass


def _rename(stage: Path, top: str, new: str) -> str:
    if not core.PACK_ID.match(new):
        raise LabError(f"'{new}' is not a pack id (lowercase letters and digits, starting with a letter, 16 at most)")
    if new != top:
        (stage / top).rename(stage / new)
        meta = core._yaml(stage / new / "pack.yaml")
        meta["id"] = new
        (stage / new / "pack.yaml").write_text(yaml.safe_dump(meta, sort_keys=False, allow_unicode=True))
    return new


def stage(data: bytes, as_id: str | None = None) -> dict:
    """Unpack into packs/.incoming/<token>/ and review it. Returns the review with its token."""
    _clean_incoming()
    token = secrets.token_hex(8)
    st = incoming_dir() / token
    try:
        top = _unpack(data, st)
        if as_id:
            top = _rename(st, top, as_id)
        upgraded = upgrade(st / top)
        dup = _own_duplicates(st / top)
        if dup:
            raise LabError(f"the pack uses uid {dup[0]} twice ({dup[1]} and {dup[2]}): it can't be imported")
        r = review(st / top)
        r["upgraded"] = upgraded
    except Exception:
        shutil.rmtree(st, ignore_errors=True)
        raise
    if not r["labs"]:
        shutil.rmtree(st, ignore_errors=True)
        raise LabError("the pack holds no labs that load" + (": " + "; ".join(f"{k}: {v[0]}" for k, v in r["problems"].items()) if r["problems"] else ""))
    return {"token": token, **r}


def _staged(token: str) -> Path:
    if not re.fullmatch(r"[0-9a-f]{16}", token or ""):
        raise LabError("bad import token")
    st = incoming_dir() / token
    tops = [d for d in st.iterdir() if d.is_dir()] if st.is_dir() else []
    if len(tops) != 1:
        raise LabError("that import has expired: upload the file again")
    return tops[0]


def commit(token: str, replace: bool = False, allow: bool = False, as_id: str | None = None) -> dict:
    """Install a staged pack as packs/<id>/."""
    root = _staged(token)
    if as_id and as_id != root.name:
        root = root.parent / _rename(root.parent, root.name, as_id)
    r = review(root)
    if r["reserved"]:
        raise LabError(f"'{core.MY_PACK}' is your own labs' pack: import it under another name")
    if r["asks"] and not allow:
        raise LabError("this pack asks for settings outside its own containers: review them, then allow them to import")
    dest = core.PACKS_DIR / root.name
    if dest.exists():
        if not replace:
            raise LabError(f"a pack called '{root.name}' is already installed: replace it, or import under another name")
        if store._via_helper(dest):
            store.rmtree(dest)
        else:
            old = core.PACKS_DIR / ".incoming" / f"replaced-{root.name}-{int(time.time())}"
            dest.rename(old)
            shutil.rmtree(old, ignore_errors=True)
    reissued = _reissue(root, copies(root, replace=replace))
    if store._via_helper(dest):   # staged in .run: copied in through the root helper (#2903)
        store.copytree(root, dest)
    else:
        shutil.move(str(root), str(dest))
    shutil.rmtree(root.parent, ignore_errors=True)
    allow_note = None
    if allow and r["asks"]:   # the root helper keeps the allowance (ADR-0022); with it off, nothing to record
        from . import priv
        try:
            priv.pack_allow(dest.name)
        except LabError as e:
            allow_note = f"installed, but its settings are not allowed yet ({e}): labctl packs --allow {dest.name}"
    return {"id": dest.name, "reissued": reissued, **({"allow_note": allow_note} if allow_note else {}), "path": str(dest.relative_to(core.REPO)) if dest.is_relative_to(core.REPO) else str(dest),
            "labs": [l["id"] for l in r["labs"]]}


def discard(token: str) -> None:
    try:
        root = _staged(token)
    except LabError:
        return
    shutil.rmtree(root.parent, ignore_errors=True)


def remove(pack_id: str) -> None:
    """Delete an installed pack (not your own labs)."""
    if not core.PACK_ID.match(pack_id or "") or pack_id == core.MY_PACK:
        raise LabError(f"can't remove '{pack_id}'")
    d = core.PACKS_DIR / pack_id
    if not (d / "pack.yaml").is_file():
        raise LabError(f"no pack '{pack_id}' in packs/")
    store.rmtree(d)
