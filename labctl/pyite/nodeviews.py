"""The node window's view buttons, ordered for the lab and the node (Gitea #2783, layout A).

images.yaml gives each kind a fixed table of views (name -> command). On a router kind (one with a
Routes view) the node window shows them in one row:

    [CLI] [Shell] [Flows] | <focus> <runs here> | Interfaces Routes LLDP Config  ▾more

- focus: the protocols the lab teaches: its lab.yaml `node_views:` list, else its module's track
  (TRACK_FOCUS), else words in its id (ID_FOCUS);
- runs here: views for the protocols this node's own files configure (core.node_protocols). A focus
  protocol the node doesn't configure (LDP on a CE router) moves to ▾more; a node with no files of its
  own keeps every focus view;
- the basics, always (an MPLS lab still wants Interfaces and LLDP);
- ▾more: every other view of the kind, so nothing is lost.

Other kinds (hosts, servers) keep their table's order, with any focus view of theirs first. Only views the
kind has are shown: a focus protocol the kind has no view for (MPLS on SR Linux) is skipped.
"""
from __future__ import annotations

import re

from . import core

BASICS = ["Interfaces", "Routes", "LLDP", "Config"]
# core.node_protocols key -> the view named after it (images.yaml)
PROTOCOL_VIEWS = {"ospf": "OSPF", "ospf6": "OSPFv3", "isis": "IS-IS", "bgp": "BGP", "mpls": "MPLS", "ldp": "LDP",
                  "pim": "PIM", "msdp": "MSDP", "bfd": "BFD"}
# a module's track (module.yaml `track`, else its folder name) -> the views it teaches
TRACK_FOCUS = {
    "ospf": ["OSPF"],
    "isis": ["IS-IS"],
    "bgp": ["BGP"],
    "dc": ["BGP"],
    "inet": ["BGP"],
    "mpls": ["MPLS", "LDP", "BGP"],
    "srmpls": ["MPLS"],
    "mcast": ["PIM", "MSDP"],
}
# a lab in another track (routing, troubleshooting, big labs, ...): words in its id
ID_FOCUS = [
    (re.compile(r"ospfv3|ospf6"), ["OSPFv3"]),
    (re.compile(r"ospf"), ["OSPF"]),
    (re.compile(r"isis"), ["IS-IS"]),
    (re.compile(r"ldp|mpls"), ["MPLS", "LDP"]),
    (re.compile(r"bgp|evpn|vxlan"), ["BGP"]),
    (re.compile(r"pim|multicast|msdp"), ["PIM"]),
    (re.compile(r"bfd"), ["BFD"]),
]


def known_views() -> set[str]:
    """Every view name some kind in images.yaml has: what a lab's `node_views:` may name."""
    return {v for k in core.kinds().values() for v in (k.get("views") or {})}


def lab_focus(lab_id: str, track: str | None, override: list | None) -> list[str]:
    """The views the lab teaches, most important first."""
    if override:
        return [str(v) for v in override]
    if track in TRACK_FOCUS:
        return list(TRACK_FOCUS[track])
    out: list[str] = []
    for rx, views in ID_FOCUS:
        if rx.search(lab_id):
            out += [v for v in views if v not in out]
    return out


def order(kind_views: list[str], focus: list[str], runs: set[str] | None) -> dict:
    """One node's buttons: `views` in the order shown, `focus` how many of them come first (the focus and
    runs-here views, set apart by a separator), `main` how many show before ▾more (the rest are in it).

    kind_views: the kind's view names in images.yaml order; focus: lab_focus(); runs: the node's protocols
    (core.node_protocols keys), None when nothing is known about the node."""
    have = set(kind_views)
    running = {PROTOCOL_VIEWS[p] for p in runs or () if p in PROTOCOL_VIEWS}
    proto = set(PROTOCOL_VIEWS.values())
    first = [v for v in focus if v in have and (runs is None or v not in proto or v in running)]
    first += [v for v in kind_views if v not in first and v in running]
    if "Routes" not in have:   # not a router: the table's own order, focus first, no ▾more
        rest = [v for v in kind_views if v not in first]
        return {"views": first + rest, "focus": len(first), "main": len(first) + len(rest)}
    basics = [v for v in BASICS if v in have and v not in first]
    more = [v for v in kind_views if v not in first and v not in basics]
    return {"views": first + basics + more, "focus": len(first), "main": len(first) + len(basics)}


def for_lab(lab: core.Lab, track: str | None = None) -> dict[str, dict]:
    """order() for every node of the lab, by node id. track: its module's (default: as the loader set it)."""
    kinds = core.kinds()
    track = track or lab.data.get("_track")
    focus = lab_focus(lab.id, track, lab.data.get("node_views"))
    runs = core.node_protocols(lab)
    return {n: order(list(kinds[s["kind"]].get("views") or {}), focus, runs.get(n)) for n, s in lab.nodes.items()}
