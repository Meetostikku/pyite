"""Narration that points at several marked things must light each of them (#1161).

A Play step's sentence that says "the highlighted fields" (or these fields, the marked rows) is checked against
its mark: entry for that sentence: it must name at least two things. Video review found a step that said "the
highlighted fields" while only one field was lit.
"""
import re

import yaml

from pyite import core

PLURAL = re.compile(r"\b(the highlighted|highlighted fields|these fields|those fields|the marked|these rows|highlighted rows)\b", re.I)
PLAY = re.compile(r"^```play\n(.*?)^```", re.S | re.M)


def sentences(text):   # as labctl/ui/play.js splits them (a closing quote or bracket stays with its sentence there)
    return [t.strip() for t in re.split(r"(?<=[.!?])[\"')\]]*\s+", text) if t.strip()]


def mark_at(mark, k):
    if mark is None:
        return None
    if not isinstance(mark, list):
        return mark
    for j in range(min(k, len(mark) - 1), -1, -1):
        if mark[j] is not None:
            return mark[j]
    return None


def offenders():
    out = []
    for lab in core.all_labs():
        text = lab.workbook()   # an FRR version's comes from its base lab's README
        if text is None:
            continue
        for m in PLAY.finditer(text):
            try:
                st = yaml.safe_load(m.group(1)) or {}
            except yaml.YAMLError:
                continue
            say = st.get("say")
            if not isinstance(say, str):
                continue
            for k, t in enumerate(sentences(say)):
                if PLURAL.search(t):
                    got = mark_at(st.get("mark"), k)
                    n = len(got) if isinstance(got, list) else (0 if got is None else 1)
                    if n < 2:
                        out.append(f"{lab.id}: sentence {k + 1} {t[:60]!r} lights {n} thing(s)")
    return out


def test_plural_narration_lights_every_thing_it_names():
    assert offenders() == []
