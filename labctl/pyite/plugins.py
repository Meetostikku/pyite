"""Plugins (ADR-0021): Python packages installed next to PYITE that add an importer, a lesson generator, a UI
panel, or settings for those. PYITE finds them through package entry points; it never downloads or installs
one. With none installed, nothing here shows anywhere: no menu item, an empty list from the API.

Three entry-point groups. Each entry point's name is the plugin's name; it loads an object (a module, a class
instance, anything with these attributes):

  pyite.importers          title, params (optional JSON schema), settings (optional JSON schema), and
                           run(dest, params, settings, log) -> writes one pack folder (pack.yaml, modules, labs)
                           inside `dest`. A lab with a spec.yaml is built by labgen before it's checked.
  pyite.lesson_generators  title, settings (optional), and generate(lab_dir, settings, log) -> rewrites the
                           workbook (README.md) and lab.yaml of the lab at `lab_dir`, a copy of the real one.
  pyite.ui                 title, static (a folder), panels ([{id, title, module}], module a path in static)

Installing a plugin is trusting it, like any Python package: it runs with this server's rights, and its panel
runs in the page. A plugin that fails to load is listed with its error and skipped, never fatal.

Settings: .run/plugins/<name>.json. Fields the plugin's settings schema marks `"format": "secret"` go to
.run/plugins/<name>.secret.json (mode 0600) instead; the API shows them only as set or not set. Neither file is
part of a lab or a pack, so neither is ever in an export.
"""
from __future__ import annotations

import json
import os
import re
import secrets as _secrets
import shutil
import subprocess
import sys
import threading
import time
from importlib import metadata
from pathlib import Path

from . import core
from . import store
from .core import LabError

GROUPS = {"importer": "pyite.importers", "generator": "pyite.lesson_generators", "ui": "pyite.ui"}
NAME = re.compile(r"^[a-z][a-z0-9_-]{0,31}$")
LABGEN = core.REPO / "scripts" / "labgen" / "labgen.py"

_LOCK = threading.Lock()
_CACHE: dict | None = None


def _dir() -> Path:
    return core.RUN_DIR / "plugins"


# ---------------------------------------------------------------- discovery

def discover(refresh: bool = False) -> dict:
    """{"plugins": {name: {kind: obj}}, "errors": {"<kind>:<name>": message}}, read once per process."""
    global _CACHE
    with _LOCK:
        if _CACHE is not None and not refresh:
            return _CACHE
        found: dict = {}
        errors: dict = {}
        for kind, group in GROUPS.items():
            try:
                eps = metadata.entry_points(group=group)
            except Exception as e:   # a broken distribution in the environment: report, don't fail
                errors[f"{kind}:*"] = f"{type(e).__name__}: {e}"
                continue
            for ep in sorted(eps, key=lambda e: e.name):
                if not NAME.match(ep.name):
                    errors[f"{kind}:{ep.name}"] = "a plugin name is lowercase letters, digits, - and _ (32 at most)"
                    continue
                try:
                    obj = ep.load()
                    _check(kind, obj)
                except Exception as e:
                    errors[f"{kind}:{ep.name}"] = f"{type(e).__name__}: {e}".splitlines()[0]
                    continue
                found.setdefault(ep.name, {})[kind] = obj
        _CACHE = {"plugins": found, "errors": errors}
        return _CACHE


def _check(kind: str, obj) -> None:
    need = {"importer": ["run"], "generator": ["generate"], "ui": ["static", "panels"]}[kind]
    missing = [a for a in need if not hasattr(obj, a)]
    if missing:
        raise TypeError(f"no {', '.join(missing)}")
    if kind == "ui":
        for p in obj.panels:
            if not (isinstance(p, dict) and NAME.match(str(p.get("id", ""))) and p.get("module")):
                raise TypeError("each panel needs an id (like a plugin name) and a module")


def _get(name: str, kind: str):
    p = discover()["plugins"].get(name, {})
    if kind not in p:
        raise LabError(f"no {kind} plugin called '{name}' (labctl plugins lists them)")
    return p[kind]


def settings_schema(name: str) -> dict:
    """The plugin's settings schema: the first of its parts that declares one."""
    for obj in discover()["plugins"].get(name, {}).values():
        s = getattr(obj, "settings", None)
        if isinstance(s, dict):
            return s
    return {}


def _secret_keys(name: str) -> set[str]:
    props = settings_schema(name).get("properties") or {}
    return {k for k, v in props.items() if isinstance(v, dict) and v.get("format") == "secret"}


def listing() -> dict:
    """What the API and `labctl plugins` show. No setting values, only which secret fields are set."""
    d = discover()
    out = []
    for name, parts in sorted(d["plugins"].items()):
        entry = {"name": name, "title": next((getattr(o, "title", "") for o in parts.values() if getattr(o, "title", "")), name),
                 "kinds": sorted(parts), "settings": settings_schema(name)}
        if "importer" in parts:
            entry["params"] = getattr(parts["importer"], "params", None) or {}
        if "ui" in parts:
            entry["panels"] = [{"id": p["id"], "title": p.get("title") or p["id"],
                                "module": f"/plugins/{name}/{str(p['module']).lstrip('/')}"} for p in parts["ui"].panels]
        out.append(entry)
    return {"plugins": out, "errors": d["errors"]}


# ---------------------------------------------------------------- settings

def _read(f: Path) -> dict:
    try:
        d = json.loads(f.read_text())
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def _write(f: Path, data: dict, mode: int) -> None:
    f.parent.mkdir(parents=True, exist_ok=True)
    tmp = f.with_name(f.name + f".{os.getpid()}.tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    with os.fdopen(fd, "w") as fh:
        json.dump(data, fh, indent=2, sort_keys=True)
    os.chmod(tmp, mode)
    os.replace(tmp, f)


def settings(name: str) -> dict:
    """The plugin's settings with its secrets, for the plugin itself only (never sent to a browser)."""
    _need_plugin(name)
    return {**_read(_dir() / f"{name}.json"), **_read(_dir() / f"{name}.secret.json")}


def settings_public(name: str) -> dict:
    """What the API returns: plain values, and each secret field as {"set": bool}."""
    _need_plugin(name)
    plain = _read(_dir() / f"{name}.json")
    sec = _read(_dir() / f"{name}.secret.json")
    return {"values": plain, "secrets": {k: {"set": bool(sec.get(k))} for k in sorted(_secret_keys(name))}}


def save_settings(name: str, values: dict) -> dict:
    """Store new values. A secret field given as "" or null is cleared; one left out is kept."""
    _need_plugin(name)
    if not isinstance(values, dict):
        raise LabError("settings are a JSON object")
    known = set((settings_schema(name).get("properties") or {}))
    unknown = sorted(set(values) - known) if known else []
    if unknown:
        raise LabError(f"unknown setting(s): {', '.join(unknown)}")
    skeys = _secret_keys(name)
    plain = _read(_dir() / f"{name}.json")
    sec = _read(_dir() / f"{name}.secret.json")
    for k, v in values.items():
        if k in skeys:
            if v in ("", None):
                sec.pop(k, None)
            else:
                sec[k] = v
        else:
            plain[k] = v
    _write(_dir() / f"{name}.json", plain, 0o644)
    _write(_dir() / f"{name}.secret.json", sec, 0o600)
    return settings_public(name)


def _need_plugin(name: str) -> None:
    if name not in discover()["plugins"]:
        raise LabError(f"no plugin called '{name}'")


# ---------------------------------------------------------------- static files of a UI plugin

def static_file(name: str, rel: str) -> Path | None:
    """A file under the plugin's static folder, or None: no path may leave that folder."""
    obj = discover()["plugins"].get(name, {}).get("ui")
    if obj is None:
        return None
    root = Path(obj.static).resolve()
    f = (root / rel).resolve()
    return f if root in f.parents and f.is_file() else None


# ---------------------------------------------------------------- import: plugin → staged pack → check → install

def _log_to(lines: list[str] | None):
    def log(msg) -> None:
        msg = str(msg)
        if lines is not None:
            lines.append(msg)
        else:
            print(msg, flush=True)
    return log


def _labgen(root: Path, log) -> None:
    for spec in sorted(root.rglob("spec.yaml")):
        if {"configs", "solution"} & set(spec.relative_to(root).parts[:-1]):
            continue
        r = subprocess.run([sys.executable, str(LABGEN), str(spec.parent)], capture_output=True, text=True)
        for line in (r.stdout + r.stderr).splitlines():
            log(line)
        if r.returncode:
            raise LabError(f"labgen failed on {spec.parent.relative_to(root)}")


def _problems(root: Path, only: set[str] | None = None) -> dict:
    """packs.review's problems plus lab.yaml key errors, for every lab (or the ids in `only`)."""
    from . import packs
    core._LABS["key"] = None
    r = packs.review(root)
    labs, _ = packs.labs_in(root)
    probs = {k: list(v) for k, v in r["problems"].items()}
    for lab in labs:
        errs = core.keys_lint(lab)
        if errs:
            probs.setdefault(lab.id, []).extend(errs)
    if only is not None:
        probs = {k: v for k, v in probs.items() if k in only}
    return {"review": r, "problems": probs}


def import_from(name: str, params: dict | None = None, replace: bool = False, allow: bool = False,
                log_lines: list[str] | None = None) -> dict:
    """Run an importer into packs/.incoming/<token>/, build spec labs with labgen, check every lab, and install
    the pack only if every lab passes (the same commit as `labctl import`)."""
    from . import packs
    imp = _get(name, "importer")
    log = _log_to(log_lines)
    packs._clean_incoming()
    token = _secrets.token_hex(8)
    st = packs.incoming_dir() / token
    st.mkdir(parents=True)
    try:
        imp.run(st, dict(params or {}), settings(name), log)
        tops = [d for d in st.iterdir() if d.is_dir() and (d / "pack.yaml").is_file()]
        if len(tops) != 1:
            raise LabError(f"the importer wrote {len(tops)} packs: it must write exactly one folder with a pack.yaml")
        root = tops[0]
        if not core.PACK_ID.match(root.name):
            raise LabError(f"'{root.name}' is not a pack id")
        _labgen(root, log)
        packs.upgrade(root)   # uids and the ADR-0017 layout, as for a shared pack
        dup = packs._own_duplicates(root)
        if dup:
            raise LabError(f"the pack uses uid {dup[0]} twice ({dup[1]} and {dup[2]})")
        chk = _problems(root)
        r = chk["review"]
        if not r["labs"]:
            raise LabError("the importer wrote no lab that loads")
        if chk["problems"]:
            for lab_id, errs in chk["problems"].items():
                for e in errs:
                    log(f"{lab_id}: {e}")
            raise LabError(f"not installed: {sum(map(len, chk['problems'].values()))} problem(s) in the imported labs")
        if r["exists"] and not replace:
            raise LabError(f"a pack called '{r['id']}' is already installed: replace it to import again")
        done = packs.commit(token, replace=replace, allow=allow)
        log(f"installed {done['id']}: {len(done['labs'])} lab(s)")
        return done
    except Exception:
        shutil.rmtree(st, ignore_errors=True)
        raise


# ---------------------------------------------------------------- lessons: generator on a copy → check → replace

def lessons(lab_ref: str, name: str, log_lines: list[str] | None = None) -> dict:
    """Run a lesson generator on a staged copy of the lab's pack; replace the lab's files only if the lab
    still passes. Only labs in installed packs (packs/, PYITE_PACKS), never the built-in course."""
    from . import packs
    gen = _get(name, "generator")
    log = _log_to(log_lines)
    lab = core.find_lab(lab_ref)
    pack = next((d for d in core.pack_dirs() if lab.path.is_relative_to(d)), None)
    if pack is None:
        raise LabError(f"{lab.id} is not in an installed pack: lesson generators only write to packs")
    if lab.series:
        raise LabError(f"{lab.id} is a step of a series: lesson generators work on single labs")
    rel = lab.path.relative_to(pack)
    packs._clean_incoming()
    st = packs.incoming_dir() / _secrets.token_hex(8)
    try:
        copy = st / pack.name
        shutil.copytree(pack, copy, symlinks=False, ignore=shutil.ignore_patterns(".*", "__pycache__"))
        gen.generate(copy / rel, settings(name), log)
        chk = _problems(copy, only={lab.id})
        if lab.id not in {l["id"] for l in chk["review"]["labs"]}:
            raise LabError(f"after the generator, {lab.id} no longer loads: nothing changed")
        if chk["problems"]:
            for e in chk["problems"][lab.id]:
                log(f"{lab.id}: {e}")
            raise LabError(f"not saved: {len(chk['problems'][lab.id])} problem(s); the lab is unchanged")
        changed = []
        src = copy / rel
        for f in sorted(p for p in src.rglob("*") if p.is_file()):
            dst = lab.path / f.relative_to(src)
            if not dst.is_file() or dst.read_bytes() != f.read_bytes():
                if store._via_helper(dst):   # through the root helper (#2903)
                    store.mkdir(dst.parent)
                    store.write_bytes(dst, f.read_bytes())
                else:
                    dst.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(f, dst)
                changed.append(str(f.relative_to(src)))
        core._LABS["key"] = None
        log(f"saved {lab.id}: {len(changed)} file(s) changed")
        return {"id": lab.id, "changed": changed}
    finally:
        shutil.rmtree(st, ignore_errors=True)


# ---------------------------------------------------------------- background jobs for the UI

JOBS: dict[str, dict] = {}   # job id -> {"kind", "plugin", "state", "log": [lines], "result", "started"}


def start_job(kind: str, fn, plugin: str) -> str:
    jid = _secrets.token_hex(6)
    job = {"kind": kind, "plugin": plugin, "state": "running", "log": [], "result": None, "started": time.time()}
    JOBS[jid] = job

    def work():
        try:
            job["result"] = fn(job["log"])
            job["state"] = "done"
        except LabError as e:
            job["log"].append(str(e))
            job["state"] = "error"
        except Exception as e:   # the plugin's own bug: the message, not a traceback
            job["log"].append(f"the plugin failed: {type(e).__name__}: {e}".splitlines()[0])
            job["state"] = "error"
    threading.Thread(target=work, daemon=True).start()
    for old in [k for k, j in JOBS.items() if j["state"] != "running" and time.time() - j["started"] > 3600]:
        JOBS.pop(old, None)
    return jid
