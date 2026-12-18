"""Module check-ins: a short multiple-choice quiz that lets a learner skip a module they already know.

One file per module, labs/_checkins/<module key>.yaml (docs/CHECKIN_DESIGN.md); an old key
(02-switching) in the module's aliases still finds it:

    module: switching
    pass: 6          # right answers needed, out of `ask`
    ask: 8           # questions per attempt, drawn from the pool
    questions:
      - q: the question
        options: [right answer first, wrong, wrong]   # shuffled when served
        lab: the lab that teaches it
        why: one sentence, shown after answering

Grading happens here, so the page never holds the answers before they are given.
"""
from __future__ import annotations

import random
import secrets
import time

import yaml

from . import core
from .core import LabError

DIR = core.LABS_DIR / "_checkins"
ATTEMPTS: dict[str, dict] = {}       # attempt token -> {module, questions: [(qi, order)], started}


def module_key(module: str) -> str:
    """A module's key from its key, an old key kept in its aliases (06-ospf, before ADR-0017) or its uid."""
    if not core.LAB_REF.match(module or ""):
        raise LabError(f"bad module '{module}'")
    if (DIR / f"{module}.yaml").exists():
        return module
    m = core.find_module(module)
    return m["key"] if m else module


def _load(module: str) -> dict:
    module = module_key(module)
    f = DIR / f"{module}.yaml"
    if not f.exists():
        raise LabError(f"no check-in for {module}")
    return yaml.safe_load(f.read_text()) or {}


def listing() -> dict:
    """{module: {ask, pass}} for every module that has a check-in."""
    out = {}
    for f in sorted(DIR.glob("*.yaml")) if DIR.exists() else []:
        try:
            d = yaml.safe_load(f.read_text()) or {}
            out[d.get("module", f.stem)] = {"ask": d.get("ask", 8), "pass": d.get("pass", 6)}
        except (OSError, yaml.YAMLError):
            continue
    return out


def validate(module: str) -> list[str]:
    try:
        d = _load(module)
    except (LabError, yaml.YAMLError) as e:
        return [str(e)]
    errs, qs = [], d.get("questions") or []
    module = module_key(module)
    if d.get("module") != module:
        errs.append(f"module must be '{module}' (the file name)")
    ask, need = d.get("ask", 8), d.get("pass", 6)
    if not 1 <= need <= ask <= len(qs):
        errs.append(f"need 1 <= pass ({need}) <= ask ({ask}) <= questions ({len(qs)})")
    if len(qs) < ask + 2:
        errs.append(f"pool of {len(qs)} is barely bigger than ask={ask}: a retry repeats the quiz (aim for ~1.5x)")
    labs = {l.id: l for l in core.all_labs(include_off=True)}   # check-ins name every lab, run here or not
    for i, q in enumerate(qs, 1):
        where = f"question {i}"
        for key in ("q", "options", "lab", "why"):
            if not q.get(key):
                errs.append(f"{where}: missing '{key}'")
        opts = [str(o) for o in q.get("options") or []]
        if not 2 <= len(opts) <= 5 or len(set(opts)) != len(opts):
            errs.append(f"{where}: needs 2-5 different options")
        lab = labs.get(q.get("lab"))
        if q.get("lab") and not lab:
            errs.append(f"{where}: no lab '{q.get('lab')}'")
        elif lab and lab.data.get("module") != module:
            errs.append(f"{where}: lab {lab.id} is in module {lab.data.get('module')}, not {module}")
    return errs


def start(module: str) -> dict:
    d = _load(module)
    qs = d.get("questions") or []
    pick = random.sample(range(len(qs)), min(d.get("ask", 8), len(qs)))
    token = secrets.token_hex(8)
    served, plan = [], []
    for qi in pick:
        order = list(range(len(qs[qi]["options"])))
        random.shuffle(order)
        plan.append((qi, order))
        served.append({"q": qs[qi]["q"], "options": [qs[qi]["options"][o] for o in order]})
    for t in [t for t, a in ATTEMPTS.items() if time.time() - a["started"] > 6 * 3600]:
        del ATTEMPTS[t]                                  # forget abandoned attempts
    module = module_key(module)
    ATTEMPTS[token] = {"module": module, "plan": plan, "answers": {}, "started": time.time()}
    return {"token": token, "module": module, "pass": d.get("pass", 6), "questions": served}


def answer(token: str, n: int, choice: int | None) -> dict:
    """Grade question n (0-based) of an attempt; choice None means skipped."""
    a = ATTEMPTS.get(token)
    if not a:
        raise LabError("this check-in has expired: start it again")
    qi, order = a["plan"][n]
    q = _load(a["module"])["questions"][qi]
    right = order.index(0)
    ok = choice == right
    a["answers"].setdefault(n, ok)                      # the first answer counts
    lab = next((l for l in core.all_labs() if l.id == q["lab"]), None)
    return {"ok": ok, "right": right, "why": q["why"], "lab": q["lab"], "lab_title": lab.title if lab else q["lab"]}


def finish(token: str) -> dict:
    a = ATTEMPTS.pop(token, None)
    if not a:
        raise LabError("this check-in has expired: start it again")
    d = _load(a["module"])
    score, of = sum(a["answers"].values()), len(a["plan"])
    wrong = sorted({d["questions"][a["plan"][n][0]]["lab"] for n in range(of) if not a["answers"].get(n)})
    return {"module": a["module"], "score": score, "of": of, "passed": score >= d.get("pass", 6), "review": wrong}
