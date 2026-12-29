"""Lite browser copies of a lab (user, Dec 29): a smaller topology for the browser, beside the full one.

The full lab is the source of truth. A lab too big for the browser as written can have a lite copy:

- `<name>.browser.yml` next to the lab's `<name>.clab.yml`, in containerlab format, with a top-level
      pyite:
        lite_of: <name>.clab.yml        # its full parent, in the same folder
        parent_sha: <sha256 of it>      # the parent as the lite copy was last checked against
  It isn't named `*.clab.yml`, so labctl, containerlab and the tools that look for a lab's topology never take it
  for one (clabsrc.find() wants exactly one).
- Its nodes are some of the parent's, with the same names and kinds, and every address a lite node's configs set is
  one the same node has in the parent: a strict subset, never a different design.
- One README: what only the browser copy says sits in `<!-- only: browser -->` blocks (vblocks.py), allowed only
  in a lab with a lite copy.
- One check list: a check that only makes sense on the full lab says `vm-only: <why>`; the browser copy skips it.

errors() are validate errors; warnings() is the drift warning: the parent changed since the lite copy was checked
(its parent_sha no longer matches), so someone should look at whether the lite copy needs the same change.
"""
from __future__ import annotations

import hashlib
import re
from pathlib import Path

import yaml

SUFFIX = ".browser.yml"
# Where the labs being loaded will run. "vm" (the default) is the installed PYITE: lite copies are ignored. The browser
# build sets "browser" before it loads any lab: a lab with a lite copy then loads with the lite topology, its workbook
# renders the browser blocks, and its vm-only checks are left out, so the bundle, the UI's API answers and the checks
# all see one lab (use(), loader._clab_source, Lab.workbook).
TARGET = "vm"


def use(target: str) -> None:
    """Load labs for this target from now on: "vm" or "browser"."""
    global TARGET
    if target not in ("vm", "browser"):
        raise ValueError(f"target must be vm or browser, not {target!r}")
    TARGET = target


def for_target(checks: list) -> list:
    """The checks that run on the current target: on the browser, the vm-only ones are left out."""
    return [c for c in checks if TARGET == "vm" or not (isinstance(c, dict) and "vm-only" in c)]
_ADDR = re.compile(r"\b(?:ipv6 address|ip address|addr(?:ess)? (?:add|replace))\s+([0-9A-Fa-f:.]+/\d+)")


def path(lab) -> Path | None:
    """The lab's lite topology file, if it has one: <name>.browser.yml beside its <name>.clab.yml."""
    src = getattr(lab, "clab_source", None)
    if not src:
        return None
    p = src.with_name(src.name.removesuffix(".clab.yml") + SUFFIX)
    return p if p.is_file() else None


def sha(f: Path) -> str:
    return hashlib.sha256(f.read_bytes()).hexdigest()


def meta(f: Path) -> dict:
    return ((yaml.safe_load(f.read_text()) or {}).get("pyite") or {})


def topology(lab) -> dict | None:
    """The lite copy's lab.yaml-shaped topology (nodes, links), as clabsrc reads a committed topology."""
    from . import clabsrc
    f = path(lab)
    return clabsrc.topology(f) if f else None


def addresses(cfg_dir: Path, files) -> set[str]:
    """The addresses (address/length) the given config files set: FRR's `ip address`/`ipv6 address`, and
    `ip addr add|replace` in a node's shell script."""
    out: set[str] = set()
    for name in files:
        f = cfg_dir / name if name else None
        if f and f.is_file():
            out |= set(_ADDR.findall(f.read_text(errors="ignore")))
    return out


def _node_files(spec: dict) -> list[str]:
    return [spec[k] for k in ("config", "init") if spec.get(k)]


def _frr_version_has_lite(lab) -> bool:
    """An SR Linux lab shares its README with its FRR version (vblocks.py): a browser block there belongs to the FRR
    version's lite copy, if it has one."""
    if (getattr(lab, "data", None) or {}).get("variant"):
        return False
    from . import core
    try:
        return path(core.find_lab(f"{lab.id}-frr")) is not None
    except Exception:   # noqa: BLE001 - no FRR version
        return False


def check_errors(lab) -> list[str]:
    """`vm-only:` on a check must give its reason (a non-empty string)."""
    errs = []
    for i, c in enumerate(lab.data.get("checks") or [], 1):
        if "vm-only" in c and not (isinstance(c["vm-only"], str) and c["vm-only"].strip()):
            errs.append(f"check {i} ({c.get('name', '?')}): vm-only needs its reason, e.g. "
                        "vm-only: \"line-rate iperf3; the browser copy limits it to 1 Mbit/s\"")
    return errs


def errors(lab) -> list[str]:
    """Validate errors for the lab's lite copy, its browser blocks and its vm-only checks."""
    from . import vblocks
    errs = check_errors(lab)
    f = path(lab)
    src = vblocks.readme_path_of(lab)   # the source README: the rendered workbook has no markers left
    raw = src.read_text() if src.is_file() else ""
    if f is None:
        if any(m.group(1) == "browser" for m in vblocks.OPEN.finditer(raw)) and not _frr_version_has_lite(lab):
            errs.append("README.md: an <!-- only: browser --> block needs a lite copy "
                        f"(<name>{SUFFIX} beside the lab's topology, labctl/pyite/lite.py)")
        if any("vm-only" in c for c in lab.data.get("checks") or []):
            errs.append(f"checks: vm-only only means something in a lab with a lite copy (<name>{SUFFIX})")
        return errs
    where = f.name
    try:
        m = meta(f)
    except yaml.YAMLError as e:
        return errs + [f"{where}: not YAML ({e})"]
    parent = lab.clab_source
    if m.get("lite_of") != parent.name:
        errs.append(f"{where}: pyite.lite_of must name its full parent in the same folder, {parent.name}")
    if not m.get("parent_sha"):
        errs.append(f"{where}: pyite.parent_sha missing (sha256 of {parent.name}; scripts/dev/lite-sha.py writes it)")
    from . import clabsrc
    try:
        lite = clabsrc.topology(f)
    except Exception as e:   # noqa: BLE001 - any parse failure is the file's error
        return errs + [f"{where}: can't be read as a topology ({e})"]
    full = lab.nodes
    cfg = lab.cfg_dir
    for n, spec in (lite.get("nodes") or {}).items():
        if n not in full:
            errs.append(f"{where}: node {n} isn't in {parent.name} (a lite copy keeps a subset of the parent's nodes)")
            continue
        if spec.get("kind") != full[n].get("kind"):
            errs.append(f"{where}: node {n} is kind {spec.get('kind')}, but {full[n].get('kind')} in {parent.name}")
        extra = addresses(cfg, _node_files(spec)) - addresses(cfg, _node_files(full[n]))
        if extra:
            errs.append(f"{where}: node {n} sets {', '.join(sorted(extra))}, which it doesn't have in {parent.name} "
                        "(same names and addresses as the full lab)")
    if not lite.get("nodes"):
        errs.append(f"{where}: no nodes")
    return errs


def warnings(lab) -> list[str]:
    """The drift warning: the parent changed since the lite copy was last checked against it."""
    f = path(lab)
    if f is None:
        return []
    try:
        want = meta(f).get("parent_sha")
    except yaml.YAMLError:
        return []
    if want and want != sha(lab.clab_source):
        return [f"{f.name}: {lab.clab_source.name} changed since this lite copy was checked: does the lite copy need "
                "the same change? Then update pyite.parent_sha (scripts/dev/lite-sha.py)"]
    return []
