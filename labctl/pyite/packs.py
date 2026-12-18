"""Lab sharing (P06): export a lab or a pack as one file, import one from a file or a URL.

The file is a gzipped tar of one pack folder (ADR-0013): `<pack>/pack.yaml`, `<pack>/NN-module/...`.
A single lab exports as a pack holding just that lab (a series step brings its whole series).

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
from .core import LabError

FORMAT = 1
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
    return core.PACKS_DIR / ".incoming"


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
                if d.is_dir() and core.NUM_DIR.match(d.name):
                    _copy_tree(d, root / d.name)
            old_root, old_labs = src, labs_in(src)[0]
        else:
            lab = core.find_lab(ref)
            folder = lab.series["path"] if lab.series else lab.path
            mod = folder.parent
            if not (mod / "module.yaml").is_file():
                raise LabError(f"{lab.id} is not in a module folder (NN-module/module.yaml), so it can't be exported")
            src_pack = (mod.parent / "pack.yaml").is_file() and mod.parent.name
            title = lab.series["title"] if lab.series else lab.data.get("title", lab.id)
            pid = _pack_id(as_id or (src_pack if src_pack and src_pack != core.MY_PACK else folder.name[3:]))
            root = Path(tmp) / pid
            _dump(root / "pack.yaml", {"id": pid, "title": title, "pyite_format": FORMAT,
                                       "exported_from": lab.series["id"] if lab.series else lab.id})
            mod_meta = core._yaml(mod / "module.yaml")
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
    for mod in sorted(d for d in root.iterdir() if d.is_dir() and core.NUM_DIR.match(d.name)):
        for d in sorted(d for d in mod.iterdir() if d.is_dir() and not d.name.startswith((".", "_"))):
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
        r = review(st / top)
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
        old = core.PACKS_DIR / ".incoming" / f"replaced-{root.name}-{int(time.time())}"
        dest.rename(old)
        shutil.rmtree(old, ignore_errors=True)
    shutil.move(str(root), str(dest))
    shutil.rmtree(root.parent, ignore_errors=True)
    return {"id": dest.name, "path": str(dest.relative_to(core.REPO)) if dest.is_relative_to(core.REPO) else str(dest),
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
    shutil.rmtree(d)
