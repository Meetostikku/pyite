"""cloudsync events: what each reconcile pass decided and when each node's agent fetched it, for the viewer's
"API to data plane" tab (labctl/pyite/tabs/cloud_api.py, ADR-0020).

    GET :5001/events          {"t": now, "events": [...]}, oldest first (the running cloudsync only)

A bounded in-memory ring (a restart forgets it, as moto forgets its objects); times are time.time() on the api
node, sub-second. Two kinds of event:

  pass   {kind, t, read, nodes: [{node, generation, added, changed, removed}]}  a pass that changed some node's
         items: `read` when it began reading moto, `t` when it had decided; each item {id, why, apply} (apply: the
         commands the agent will run, each cut to CMD_MAX characters), removed items {id, why, undo}
  fetch  {kind, t, node, generation}  the first time a node's agent fetched a generation (later fetches of the same
         generation are not kept)

Hooked into __main__.run() (passed) and Store.get (fetched); pure apart from the clock: tested in
labctl/tests/test_cloudsync_events.py."""
from __future__ import annotations

import collections
import threading
import time

MAX_EVENTS = 300
CMD_MAX = 1500

_lock = threading.Lock()
_ring: collections.deque = collections.deque(maxlen=MAX_EVENTS)
_fetched: dict[str, int] = {}


def _cut(cmds: list[str]) -> list[str]:
    return [c if len(c) <= CMD_MAX else c[:CMD_MAX] + " …" for c in cmds]


def diff(old: dict | None, new: dict) -> dict:
    """One node's change between two served documents, by item id (the agent's own rule: same apply and undo)."""
    before = {i["id"]: i for i in (old or {}).get("items", [])}
    after = {i["id"]: i for i in new.get("items", [])}
    same = lambda a, b: a["apply"] == b["apply"] and a["undo"] == b["undo"]   # noqa: E731
    return {"node": new.get("node", ""), "generation": new.get("generation", 0),
            "added": [{"id": i["id"], "why": i.get("why", ""), "apply": _cut(i["apply"])}
                      for k, i in after.items() if k not in before],
            "changed": [{"id": i["id"], "why": i.get("why", ""), "apply": _cut(i["apply"])}
                        for k, i in after.items() if k in before and not same(before[k], i)],
            "removed": [{"id": i["id"], "why": i.get("why", ""), "undo": _cut(i.get("undo", []))}
                        for k, i in before.items() if k not in after]}


def passed(read: float, old: dict, docs: dict, changed: list[str], now: float | None = None) -> dict | None:
    """A reconcile pass: `old` the served documents before it, `docs` after, `changed` the nodes it bumped."""
    if not changed:
        return None
    ev = {"kind": "pass", "t": time.time() if now is None else now, "read": read,
          "nodes": [diff(old.get(n), docs[n]) for n in changed]}
    with _lock:
        _ring.append(ev)
    return ev


def fetched(node: str, generation: int, now: float | None = None) -> None:
    """A node's agent fetched its document: kept the first time for each generation."""
    with _lock:
        if _fetched.get(node) == generation:
            return
        _fetched[node] = generation
        _ring.append({"kind": "fetch", "t": time.time() if now is None else now, "node": node,
                      "generation": generation})


def get() -> tuple[int, dict]:
    with _lock:
        return 200, {"t": time.time(), "events": list(_ring)}


def reset() -> None:
    with _lock:
        _ring.clear()
        _fetched.clear()
