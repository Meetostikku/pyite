"""Provider tabs (ADR-0020): viewer sidebar tabs that a lab declares in data and a provider fills.

A lab lists the tabs it wants in lab.yaml (or series.yaml) `views:`

    views:
      - tabs: [cloud-path, cloud-api]                 # provider ids, in tab order
      - tabs: [{cloud-routes: {api: api}}, cloud-flowlogs]   # or with the provider's options

Each provider is one module in this package with `PROVIDER = Provider(...)`. It says what the tab is called, which
generic renderer draws its answer (labctl/ui/viewer-tabs.js: `table`, `hops`, `ladder`), which pickers the tab shows
above the answer (`form`), and how to answer one query (`query`). The UI server has two routes for every provider:

    GET /api/labs/<id>/tabs              the lab's declared tabs: [{id, title, render, poll, button, about, form}]
    GET /api/labs/<id>/tab/<provider>?k=v one answer: the provider's dict, plus `t` (server time)

A provider never names a lab: what differs between labs is in its options or read from the lab's own nodes. Pure
parts (turning recorded command output into the answer) are module functions with unit tests on real captures
(labctl/tests/test_tab_<provider>.py).

The answer shapes the renderers take (every key optional unless said):
  table   {columns: [{id, label}], rows: [{cells: {id: text}, tone: ok|bad|warn|muted, mark: text, detail: text}],
           caption, empty}
  hops    {verdict: {ok: bool|None, text}, hops: [{kind, name, node, ok: bool|None, entry, decided: bool, detail}]}
  ladder  {lanes: [{id, sub}], messages: [{src, dst, label, kind, t, fields: [[k, v]], what: [text], states: []}],
           pills: [{text, tone}], title}  (the exchange ladder's shape, exchanges.py)
Every answer may carry `notes` (plain sentences), `source` (the commands it ran, shown as code), `simulated`
(true: labeled "simulated, not real packets") and `error`.
"""
from __future__ import annotations

import pkgutil
import time
from dataclasses import dataclass, field
from importlib import import_module
from typing import Callable

from .. import core

RENDERERS = ("table", "hops", "ladder")


class TabError(ValueError):
    """A query the provider can't answer: shown in the tab as a sentence, HTTP 400."""


@dataclass
class Provider:
    id: str                              # "cloud-path": the name labs use in `views: - tabs:`
    title: str                           # the tab's button
    render: str                          # one of RENDERERS
    query: Callable                      # query(lab, opts, params: dict[str, str]) -> dict
    form: Callable | None = None         # form(lab, opts) -> [{id, label, kind: select|text, choices, default}]
    validate: Callable | None = None     # validate(lab, opts) -> [error strings], for labctl validate
    about: str = ""                      # the tab's footnote: where its data comes from
    poll: float = 0                      # seconds between automatic refreshes while the tab is open; 0: on demand
    button: str = ""                     # the on-demand button's words ("Trace"); empty with poll: no button
    troubleshooting: bool = False        # allowed in troubleshooting labs (then shown as evidence, no verdict)
    options: dict = field(default_factory=dict)   # option name -> what it means (validate rejects others)


_all: dict[str, Provider] | None = None


def providers() -> dict[str, Provider]:
    """Every provider module in this package (a name starting with _ is a helper)."""
    global _all
    if _all is None:
        out = {}
        for m in pkgutil.iter_modules(__path__):
            if m.name.startswith("_"):
                continue
            p = getattr(import_module(f".{m.name}", __name__), "PROVIDER", None)
            if p is None:
                continue
            if p.id in out:
                raise ValueError(f"two tab providers named {p.id!r}")
            if p.render not in RENDERERS:
                raise ValueError(f"tab provider {p.id}: render {p.render!r} is not one of {RENDERERS}")
            out[p.id] = p
        _all = out
    return _all


def _entries(v) -> list:
    return v if isinstance(v, list) else [v] if v else []


def _views(lab) -> list:
    """The lab's views, and for a series step whose own `views:` (which replace the series') lists no tabs, the
    series' tabs: a step that adds a Runs tab keeps the series' provider tabs."""
    own = list((getattr(lab, "data", None) or {}).get("views") or [])
    has = lambda vs: any(isinstance(v, dict) and "tabs" in v for v in vs)
    path = (getattr(lab, "series", None) or {}).get("path")
    if not has(own) and path is not None and (path / "series.yaml").is_file():
        try:
            sv = core._read_mapping(path / "series.yaml").get("views") or []
        except Exception:
            sv = []
        own += [v for v in sv if isinstance(v, dict) and "tabs" in v]
    return own


def declared(lab) -> list[tuple[str, dict]]:
    """[(provider id, options)] from the lab's `views: - tabs:` entries, in order (a step inherits the series')."""
    out = []
    for v in _views(lab):
        if isinstance(v, dict) and "tabs" in v:
            for e in _entries(v["tabs"]):
                if isinstance(e, str):
                    out.append((e, {}))
                elif isinstance(e, dict) and len(e) == 1:
                    (pid, opts), = e.items()
                    out.append((str(pid), opts if isinstance(opts, dict) else {}))
                else:
                    out.append((repr(e), {}))
    return out


def validate(lab) -> list[str]:
    errs = []
    known = providers()
    seen = set()
    for pid, opts in declared(lab):
        p = known.get(pid)
        if not p:
            errs.append(f"views: tabs: unknown tab {pid} (known: {', '.join(sorted(known))})")
            continue
        if pid in seen:
            errs.append(f"views: tabs: {pid} is listed twice")
        seen.add(pid)
        if core.is_troubleshooting(lab) and not p.troubleshooting:
            errs.append(f"views: tabs: {pid} is off in troubleshooting labs (it would show the fault)")
        bad = sorted(set(opts) - set(p.options))
        if bad:
            errs.append(f"views: tabs: {pid} has no option {', '.join(bad)}"
                        + (f" (it takes {', '.join(sorted(p.options))})" if p.options else " (it takes none)"))
        if p.validate:
            errs += [f"views: tabs: {pid}: {e}" for e in p.validate(lab, opts)]
    return errs


def _find(lab, pid: str) -> tuple[Provider, dict]:
    for d, opts in declared(lab):
        if d == pid and d in providers():
            return providers()[d], opts
    raise TabError(f"this lab has no {pid} tab")


def listing(lab) -> list[dict]:
    """The lab's tabs for the viewer, each with its pickers (a form that fails says why, and the tab still shows)."""
    out = []
    for pid, opts in declared(lab):
        p = providers().get(pid)
        if not p:
            continue
        try:
            form, err = (p.form(lab, opts) if p.form else []), ""
        except Exception as e:   # a lab still starting: the tab says so and asks again later
            form, err = [], str(e)
        out.append({"id": p.id, "title": p.title, "render": p.render, "poll": p.poll, "button": p.button,
                    "about": p.about, "form": form, "evidence": core.is_troubleshooting(lab),
                    **({"error": err} if err else {})})
    return out


def answer(lab, pid: str, params: dict) -> dict:
    p, opts = _find(lab, pid)
    if not core.topo_up(lab):
        raise TabError("start the lab first: this tab reads the lab's own nodes")
    out = p.query(lab, opts, {k: v for k, v in params.items() if k != "p"})
    out.setdefault("t", time.time())
    if core.is_troubleshooting(lab):
        out["evidence"] = True   # the viewer draws state only: no verdict, no red marks (VISUALIZATION_PLAN Q5 b)
        out.pop("verdict", None)
    return out
