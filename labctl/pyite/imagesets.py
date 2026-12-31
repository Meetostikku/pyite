"""Image sets (Gitea #1487): which lab images an install builds and pulls.

images.yaml lists the sets (`sets:`), the images install.sh builds from images/<name> (`builds:`, each with
its set), and gives a pulled kind a `set:` of its own. An install picks sets with `--areas` (vm/up.sh,
vm/up.ps1, scripts/install.sh); the default is every set except those marked `default: off` (OpenSearch, 3.4 GB:
only learners who choose its lab pull it). /etc/pyite/settings.yaml keeps what is left out: `sets_off: [...]`,
except SR Linux and guest VMs, which keep their older settings (`kinds_off: [srl]`, `kinds_off: [vm]`), so
--no-srlinux and --no-vmguest mean what they always did; and what is put in of the default-off sets: `sets_on: [...]`.

Only PyYAML and the standard library: scripts/install.sh and scripts/pyite-settings.py import this before
labctl is installed.
"""
import hashlib
import os
import re
from pathlib import Path

import yaml

REPO = Path(__file__).resolve().parents[2]
IMAGES = REPO / "images.yaml"
# The release's prebuilt images (roadmap: one-step installers): per built image, its registry digest and the
# context hash it was built from. install.sh pulls one only when this tree's context hash is the same.
PREBUILT = Path(os.environ.get("PYITE_PREBUILT") or REPO / "prebuilt.yaml")   # PYITE_PREBUILT: tests
CONTEXT_LABEL = "org.pyite.context"   # each built image carries its context hash (install.sh --label)
SKIP_NAMES = {".DS_Store", "__pycache__"}
# sets kept in kinds_off (older settings): leaving the set out is leaving its kind out
KIND_SETS = {"srlinux": "srl", "vmguest": "vm"}
# of those, the sets whose labs are left out of the list rather than greyed: SR Linux labs are listed in their
# FRR versions instead (Lab versions, FRR only). Guest-VM labs are greyed like every other set (user, Dec 23).
HIDDEN_SETS = {"srlinux"}


class SetError(ValueError):
    pass


def load(path: Path = IMAGES) -> dict:
    """images.yaml as {sets, builds, kinds}. A file without `sets:` (an older one) is one set, `all`."""
    data = yaml.safe_load(Path(path).read_text()) or {}
    sets = data.get("sets") or {}
    return {"sets": {k: (v or {}) for k, v in sets.items()}, "builds": data.get("builds") or {},
            "kinds": data.get("kinds") or {}}


def image_set(spec: dict, image: str | None) -> str | None:
    """The set an image belongs to: a built image (pyite/<name>:latest) by builds:, else its kind's set:.
    None: an image no set names, which every install has (or a lab's own)."""
    if not image:
        return None
    m = re.fullmatch(r"pyite/([\w.-]+):latest", image)
    if m and m.group(1) in spec["builds"]:
        return spec["builds"][m.group(1)]
    for k in spec["kinds"].values():
        if k.get("image") == image and k.get("set"):
            return k["set"]
    return None


def kind_set(spec: dict, kind: str) -> str | None:
    k = spec["kinds"].get(kind) or {}
    return k.get("set") or image_set(spec, k.get("image"))


def name(spec: dict, word: str) -> str:
    """A set's own name from what was typed: its name or one of its aliases (an area id, say)."""
    w = word.strip().lower()
    for s, v in spec["sets"].items():
        if w == s or w in [str(a).lower() for a in v.get("aliases") or []]:
            return s
    raise SetError(f"no image set '{word}' (sets: {', '.join(spec['sets'])}, or all)")


def names(spec: dict, words) -> set[str]:
    if isinstance(words, str):
        words = [w for w in re.split(r"[,\s]+", words) if w]
    if any(w.lower() == "all" for w in words):
        return set(spec["sets"])
    return {name(spec, w) for w in words}


def default_off(spec: dict) -> set[str]:
    """The sets an install leaves out unless it asks for them (`default: off`; YAML reads a bare off as False)."""
    return {s for s, v in spec["sets"].items() if v.get("default") in (False, "off")}


SET_KEYS = {"title", "required", "needs", "aliases", "size", "default"}


def lint(spec: dict) -> list[str]:
    """images.yaml's sets as `labctl validate` checks them: known fields, `default:` only `off` (a set is on unless
    it says so) and never on a required set or one a default-on set needs, `needs:` naming sets."""
    errs, off = [], default_off(spec)
    for s, v in spec["sets"].items():
        for k in sorted(set(v) - SET_KEYS):
            errs.append(f"set {s}: unknown field {k} (fields: {', '.join(sorted(SET_KEYS))})")
        if "default" in v and v["default"] not in (False, "off"):
            errs.append(f"set {s}: default: must be off (leave it out for a set every install has), not {v['default']!r}")
        if s in off and v.get("required"):
            errs.append(f"set {s}: a required set can't be default: off")
        if not isinstance(v.get("size"), (int, float)):
            errs.append(f"set {s}: size: (GB, for the installer's question) is missing")
        for n in v.get("needs") or []:
            if n not in spec["sets"]:
                errs.append(f"set {s}: needs unknown set {n}")
            elif n in off and s not in off:
                errs.append(f"set {s}: needs {n}, which is default: off; make {s} default: off too, or {n} on")
    return errs


def required(spec: dict) -> set[str]:
    return {s for s, v in spec["sets"].items() if v.get("required")}


def closure(spec: dict, on: set[str]) -> set[str]:
    """The sets on, with the required sets and every set they need."""
    out, todo = set(), list(on | required(spec))
    while todo:
        s = todo.pop()
        if s in out:
            continue
        out.add(s)
        todo += list(spec["sets"].get(s, {}).get("needs") or [])
    return out


def sets_off(settings: dict, spec: dict) -> set[str]:
    """The sets this install leaves out, from its settings (sets_off, and kinds_off for SR Linux and guest VMs)."""
    off = {str(s) for s in settings.get("sets_off") or []}
    kinds_off = {str(k) for k in settings.get("kinds_off") or []}
    off |= {s for s, k in KIND_SETS.items() if k in kinds_off}
    off |= default_off(spec) - {str(s) for s in settings.get("sets_on") or []}
    return off & set(spec["sets"])


def choose(settings: dict, spec: dict, areas=None, add=(), drop=()) -> dict:
    """New settings with these sets: `areas` names every set to have (None: keep the current choice), then
    `add` puts sets back and `drop` leaves sets out. The required sets and what a chosen set needs stay on."""
    on = set(spec["sets"]) - sets_off(settings, spec)
    if areas is not None:
        on = names(spec, areas)
    on |= names(spec, add) if add else set()
    dropped = names(spec, drop) if drop else set()
    keep = required(spec) & dropped
    if keep:
        raise SetError(f"{', '.join(sorted(keep))} can't be left out: every install has it")
    on -= dropped
    full = closure(spec, on)
    pulled_back = full & dropped
    if pulled_back:
        users = sorted(s for s in on if set(spec["sets"][s].get("needs") or []) & pulled_back)
        raise SetError(f"{', '.join(sorted(pulled_back))} can't be left out while {', '.join(users)} "
                       f"{'is' if len(users) == 1 else 'are'} in: it needs it. Leave those out too.")
    off = set(spec["sets"]) - full
    s = dict(settings)
    kinds_off = {str(k) for k in s.get("kinds_off") or []}
    for st, k in KIND_SETS.items():
        if st in spec["sets"]:
            (kinds_off.add if st in off else kinds_off.discard)(k)
    other = sorted(off - set(KIND_SETS) - default_off(spec))
    on_extra = sorted(full & default_off(spec))
    for key, val in (("kinds_off", sorted(kinds_off)), ("sets_off", other), ("sets_on", on_extra)):
        if val:
            s[key] = val
        else:
            s.pop(key, None)
    return s


def _bases(repo: Path, build: str) -> list[str]:
    """The pyite/<name> images a build's Dockerfile starts FROM."""
    try:
        text = (repo / "images" / build / "Dockerfile").read_text()
    except OSError:
        return []
    return re.findall(r"^\s*FROM\s+pyite/([\w.-]+):latest\b", text, re.M | re.I)


def _files(d: Path):
    if not d.is_dir():
        return
    for f in sorted(d.rglob("*")):
        if f.is_file() and not SKIP_NAMES & set(f.relative_to(d).parts):
            yield f


def context_hash(repo: Path, build: str, _memo: dict | None = None) -> str:
    """sha256 over everything a build reads: every file of images/<build>/ and images/pins/ (path and bytes, not
    mode or time), and the context hashes of the pyite/ images it starts FROM. The same tree gives the same hash
    in a git checkout, a release tarball and the VM, so install.sh can tell whether a prebuilt image is this
    tree's build."""
    memo = {} if _memo is None else _memo
    if build in memo:
        return memo[build]
    h = hashlib.sha256()
    for label, d in ((f"images/{build}", repo / "images" / build), ("images/pins", repo / "images" / "pins")):
        for f in _files(d):
            h.update(f"{label}/{f.relative_to(d).as_posix()}\0{hashlib.sha256(f.read_bytes()).hexdigest()}\n".encode())
    for b in _bases(repo, build):
        h.update(f"FROM {b} {context_hash(repo, b, memo)}\n".encode())
    memo[build] = h.hexdigest()
    return memo[build]


def load_prebuilt(path: Path | None = None) -> dict:
    """prebuilt.yaml as {"registry": str, "release": str, "images": {name: {"digest", "context"}}}; none: empty."""
    try:
        data = yaml.safe_load(Path(path or PREBUILT).read_text()) or {}
    except OSError:
        data = {}
    images = {}
    for n, v in (data.get("images") or {}).items():
        v = v or {}
        d, c = str(v.get("digest") or ""), str(v.get("context") or "")
        if re.fullmatch(r"sha256:[0-9a-f]{64}", d) and re.fullmatch(r"[0-9a-f]{64}", c):
            images[str(n)] = {"digest": d, "context": c}
    return {"registry": str(data.get("registry") or "").rstrip("/"), "release": str(data.get("release") or ""),
            "images": images}


def prebuilt_ref(pre: dict, build: str, context: str) -> str:
    """The registry reference (registry/name@sha256:...) of this build's prebuilt image, or "" when there is none
    or it was built from another context (a newer checkout than the release)."""
    v = pre["images"].get(build)
    if not v or not pre["registry"] or v["context"] != context:
        return ""
    return f"{pre['registry']}/{build}@{v['digest']}"


def plan(spec: dict, off: set[str], kinds_off: set[str] = frozenset(), repo: Path = REPO) -> dict:
    """What install.sh builds and pulls: {"build": [names, in builds: order], "pull": [(image, digest)]}.
    A build whose set is left out is still built when a chosen build starts FROM it."""
    want = [b for b, s in spec["builds"].items() if s not in off]
    need, todo = set(), list(want)
    while todo:
        b = todo.pop()
        if b not in need:
            need.add(b)
            todo += [x for x in _bases(repo, b) if x in spec["builds"]]
    pulls = []
    for k, v in spec["kinds"].items():
        if v.get("pull", True) is False or k in kinds_off or kind_set(spec, k) in off:
            continue
        pulls.append((v["image"], v.get("digest", "")))
    return {"build": [b for b in spec["builds"] if b in need], "pull": pulls}


def describe(spec: dict, off: set[str]) -> list[str]:
    """One line per set: in or left out, with its title."""
    out = []
    for s, v in spec["sets"].items():
        state = "left out" if s in off else "included"
        note = " (optional: add with --add-areas " + s + ")" if s in off and s in default_off(spec) else ""
        out.append(f"  {s:<14} {state:<9} {v.get('title', '')}{note}")
    return out
