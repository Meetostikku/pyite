"""One workbook for a lab and its FRR version: version blocks in the base README (cleanup step 5, user Dec 28).

A lab with an FRR version keeps one README.md. Text that only one version shows sits in a block:

    <!-- only: srl -->
    `r1` and `r3` run Nokia SR Linux; `r2` and `r4` run FRR.
    <!-- /only -->
    <!-- only: frr -->
    All four routers run FRR.
    <!-- /only -->

`srl` is the original version (the SR Linux lab, which may mix FRR nodes), `frr` the FRR version.

A second kind of block says where the lab runs, for a lab with a lite browser copy (`<name>.browser.yml` beside its
topology, user Dec 29): `<!-- only: browser -->` holds what only the browser copy says ("this version uses 4 routers
instead of 8"), `<!-- only: vm -->` what only the full lab says. Shared text stays shared, so a fix reaches both.

render() gives one version's workbook for one target (vm unless asked); the markers never reach the UI, search, the lab guide or narration (Lab.readme() renders).
The markers are HTML comments, so any Markdown viewer shows nothing extra.

Rules (lint(), validate errors): a marker sits alone on its line; blocks don't nest; every block closes; a block never
starts or ends inside a fenced block (a card or command block that differs is copied whole into each block); the
tags are `srl`, `frr`, `vm` and `browser`. A browser block needs a lite topology (validation.lite_errors).

merge() builds such a README from two old ones, losslessly: render(merge(a, b), "srl") == a and
render(merge(a, b), "frr") == b, byte for byte (scripts/dev/merge-twins.py checks this before it writes).
"""
from __future__ import annotations

import difflib
import re

VERSIONS = ("srl", "frr")
TARGETS = ("vm", "browser")   # where the lab runs: installed PYITE, or the lite copy in the browser
TAGS = VERSIONS + TARGETS
OPEN = re.compile(r"<!--\s*only:\s*([A-Za-z0-9_-]+)\s*-->")
CLOSE = re.compile(r"<!--\s*/only\s*-->")
_FENCE = re.compile(r"^\s*(`{3,}|~{3,})")
_ANY = re.compile(r"<!--\s*/?only\b")


def has_blocks(text: str) -> bool:
    return bool(_ANY.search(text))


def _keep(tag: str, version: str, target: str) -> bool:
    return tag == (target if tag in TARGETS else version)


def has_target_blocks(text: str) -> bool:
    """Whether the text has a browser or vm block."""
    return any(m.group(1) in TARGETS for m in OPEN.finditer(text))


def render(text: str, version: str, target: str = "vm") -> str:
    """The workbook one version shows on one target: its own blocks kept (markers dropped), the other version's and
    the other target's blocks left out. Text without markers comes back unchanged. Assumes lint() passes; a broken
    file renders as best it can."""
    if not has_blocks(text):
        return text
    out, keep = [], True
    for line in text.split("\n"):
        m = OPEN.fullmatch(line.strip())
        if m:
            keep = _keep(m.group(1), version, target)
            continue
        if CLOSE.fullmatch(line.strip()):
            keep = True
            continue
        if keep:
            out.append(line)
    return "\n".join(out)


def lint(text: str) -> list[str]:
    """Errors in the version blocks, each with its line number."""
    errs, open_at, fence = [], None, None
    for n, line in enumerate(text.split("\n"), 1):
        s = line.strip()
        f = _FENCE.match(line)
        if fence is None and f:
            fence = f.group(1)
        elif fence is not None and f and f.group(1)[0] == fence[0] and len(f.group(1)) >= len(fence) and s == f.group(1):
            fence = None
            continue
        if not _ANY.search(line):
            continue
        m, c = OPEN.fullmatch(s), CLOSE.fullmatch(s)
        if not (m or c):
            errs.append(f"README line {n}: a version marker must sit alone on its line")
            continue
        if fence is not None:
            errs.append(f"README line {n}: a version block may not start or end inside a fenced block")
        if m:
            if m.group(1) not in TAGS:
                errs.append(f"README line {n}: unknown block {m.group(1)!r} (the blocks are srl, frr, vm and browser)")
            if open_at is not None:
                errs.append(f"README line {n}: a version block opens inside the one from line {open_at} (no nesting)")
            open_at = n
        else:
            if open_at is None:
                errs.append(f"README line {n}: <!-- /only --> with no open block")
            open_at = None
    if open_at is not None:
        errs.append(f"README line {open_at}: version block never closed (<!-- /only -->)")
    return errs


def _units(lines: list[str]) -> list[tuple[str, ...]]:
    """Lines, with each fenced block as one unit, so a block boundary never falls inside a fence."""
    out, cur, fence = [], [], None
    for line in lines:
        m = _FENCE.match(line)
        if fence is None:
            if m:
                fence, cur = m.group(1), [line]
            else:
                out.append((line,))
        else:
            cur.append(line)
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) and line.strip() == m.group(1):
                out.append(tuple(cur))
                fence = None
    if fence is not None:
        out.append(tuple(cur))
    return out


def merge(srl: str, frr: str) -> str:
    """One README from the two versions' READMEs: shared units as they are, each differing stretch as an srl block
    and an frr block. Lossless (see the module docstring)."""
    a, b = _units(srl.split("\n")), _units(frr.split("\n"))
    flat = lambda xs: [line for x in xs for line in x]   # noqa: E731
    out: list[str] = []
    for op, i1, i2, j1, j2 in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes():
        if op == "equal":
            out += flat(a[i1:i2])
            continue
        if i2 > i1:
            out += ["<!-- only: srl -->", *flat(a[i1:i2]), "<!-- /only -->"]
        if j2 > j1:
            out += ["<!-- only: frr -->", *flat(b[j1:j2]), "<!-- /only -->"]
    return "\n".join(out)


def block_lines(text: str) -> dict[str, int]:
    """Lines inside blocks, per version: the drift still to unify (validate reports it as information)."""
    n = dict.fromkeys(VERSIONS, 0)
    cur = None
    for line in text.split("\n"):
        m = OPEN.fullmatch(line.strip())
        if m:
            cur = m.group(1)
        elif CLOSE.fullmatch(line.strip()):
            cur = None
        elif cur in n:
            n[cur] += 1
    return n


def source_lines(text: str, version: str, target: str = "vm") -> list[int]:
    """For each line of render(text, version, target), its line number in text (1-based): to point a validate message
    about an FRR version's workbook at the line of the base README to edit."""
    out, keep = [], True
    for n, line in enumerate(text.split("\n"), 1):
        if OPEN.fullmatch(line.strip()):
            keep = _keep(OPEN.fullmatch(line.strip()).group(1), version, target)
            continue
        if CLOSE.fullmatch(line.strip()):
            keep = True
            continue
        if keep:
            out.append(n)
    return out


def point_at_source(msgs: list[str], text: str, version: str, where: str) -> list[str]:
    """'README line N' in messages about a rendered workbook -> 'README.md of <where> line M' in the source file."""
    if not has_blocks(text):
        return [re.sub(r"\bREADME(?:\.md)? line (\d+)", lambda m: f"README.md of {where} line {m.group(1)}", x) for x in msgs]
    src = source_lines(text, version)
    def fix(m):
        i = int(m.group(1))
        return f"README.md of {where} line {src[i - 1]}" if 0 < i <= len(src) else m.group(0)
    return [re.sub(r"\bREADME(?:\.md)? line (\d+)", fix, x) for x in msgs]


def readme_path_of(lab):
    """lab.readme_path for a Lab (an FRR version's is its base lab's README); for a stand-in, its own README.md."""
    return getattr(lab, "readme_path", None) or lab.path / "README.md"


def workbook_of(lab):
    """lab.workbook() for a Lab; for any other object with a .path (the lint functions take those too, and the tests
    pass light stand-ins), that folder's README.md as it is. None when there is none."""
    w = getattr(lab, "workbook", None)
    if callable(w):
        return w()
    f = readme_path_of(lab)
    return f.read_text() if f.is_file() else None
