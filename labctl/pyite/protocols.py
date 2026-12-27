"""Capture presets: one BPF filter per protocol a lesson teaches (labctl/ui/protocols.yaml).

The Capture panel reads the same file. Here it gives:
  * `resolve()`: a Live card's or a capture request's `filter:` may name a preset (`filter: VRRP`) instead of
    spelling out the BPF (WORKBOOK_ICD §6.2), so each filter is written down once;
  * `decode_map()`: which protocols tshark decodes in full for a preset's filter (core.tshark_argv);
  * `lint_*()`: `labctl validate` warnings for a workbook naming a preset that doesn't exist, and for a
    glossary protocol with no preset.
"""
from __future__ import annotations

import re
from functools import lru_cache
from pathlib import Path

import yaml

FILE = Path(__file__).resolve().parents[1] / "ui" / "protocols.yaml"


@lru_cache(maxsize=4)
def _load(path: str) -> dict:
    d = yaml.safe_load(Path(path).read_text()) or {}
    d.setdefault("presets", [])
    d.setdefault("no_preset", {})
    return d


def load(path: Path | None = None) -> dict:
    return _load(str(path or FILE))


def presets(path: Path | None = None) -> list[dict]:
    return load(path)["presets"]


def by_name(name: str, path: Path | None = None) -> dict | None:
    """The preset called `name` (exact, case-sensitive: `mpls` stays the BPF keyword, `MPLS` is the preset)."""
    return next((p for p in presets(path) if p["name"] == name), None)


def resolve(text: str | None, path: Path | None = None) -> str:
    """A filter as a Live card or a capture request gives it: a preset's name becomes its BPF, else as is."""
    t = (text or "").strip()
    p = by_name(t, path)
    return p["filter"] if p else t


def decode_map(path: Path | None = None) -> dict[str, str]:
    """BPF filter -> tshark -O protocols, for every preset that says what to decode."""
    return {p["filter"]: p["decode"] for p in presets(path) if p.get("decode") and p.get("filter")}


def covered_terms(path: Path | None = None) -> set[str]:
    """Every name, alias and glossary term a preset covers, plus the glossary terms listed as needing none."""
    out: set[str] = set(load(path)["no_preset"])
    for p in presets(path):
        out.add(p["name"])
        out.update(map(str, p.get("aliases") or []))
        if p.get("glossary"):
            out.add(str(p["glossary"]))
    return out


# a glossary entry is a protocol when its expansion says so, but not a part of one (a PDU, an identifier)
_PROTO = re.compile(r"\bprotocol\b", re.I)
_PART = re.compile(r"\b(data unit|identifier|address|negotiation|television)\b", re.I)


def _expansions(entry: dict) -> list[str]:
    out = [entry.get("expansion") or ""]
    out += [m.get("expansion") or "" for m in entry.get("meanings") or [] if isinstance(m, dict)]
    out += [s.get("expansion") or "" for s in (entry.get("senses") or {}).values() if isinstance(s, dict)]
    return [x for x in out if x]


def glossary_protocols(glossary: dict) -> list[str]:
    """Glossary terms whose expansion names a protocol (Virtual Router Redundancy Protocol)."""
    return [t for t, e in glossary.items() if isinstance(e, dict)
            and any(_PROTO.search(x) and not _PART.search(x) for x in _expansions(e))]


def lint_glossary(glossary: dict, curriculum: str = "", path: Path | None = None) -> list[str]:
    """A warning per glossary protocol that no preset covers and `no_preset:` doesn't excuse. One that a
    curriculum row names says so, since a lab then teaches it."""
    have = covered_terms(path)
    rows = "\n".join(ln for ln in curriculum.splitlines() if ln.lstrip().startswith("|"))
    out = []
    for t in glossary_protocols(glossary):
        if t in have:
            continue
        where = " (a curriculum row names it)" if re.search(rf"(?<![\w-]){re.escape(t)}(?![\w-])", rows) else ""
        out.append(f"glossary protocol {t} has no capture preset{where}: add one to labctl/ui/protocols.yaml "
                   "or list it under no_preset: with the reason")
    return out


# "the **VRRP** preset", "choose the **OSPF** preset", "with the **SIP** capture preset"
PRESET_REF = re.compile(r"\*\*([^*\n]{1,30})\*\*\s+(?:capture\s+)?preset\b")


def lint_workbook(text: str, path: Path | None = None) -> list[str]:
    """Presets a workbook names that the Capture panel doesn't have."""
    names = {p["name"] for p in presets(path)}
    bad = sorted({m.group(1) for m in PRESET_REF.finditer(text)} - names)
    return [f"workbook names the **{n}** capture preset, which labctl/ui/protocols.yaml doesn't have" for n in bad]
