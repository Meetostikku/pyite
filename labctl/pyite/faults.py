"""Faults for the big-lab viewer: pull a cable, lose a node, then restore.

Four kinds, all undone by `restore`:
- link: pull one cable (core.set_link down; both ends lose carrier, the neighbours reroute at once).
- link, mode "silent": the link stops carrying frames but both ends keep carrier, as when a switch or an
  optical box in the middle fails. Each end's egress drops every frame (tc clsact, a matchall filter at
  SILENT_PREF), so neither router's interface goes down: only Hellos, a dead interval or BFD notice.
- node, mode "off": power it off: every cable it has goes dark, so its neighbours notice at once.
- node, mode "hang": freeze it (docker pause). Its cables stay up, so its neighbours notice only when
  BGP's hold timer runs out (9 s with FRR's datacenter defaults): why timers and BFD matter. Pausing
  stops the node's processes but not its kernel, which would go on forwarding, so its own link ends
  also drop every frame they send while it is frozen (tc, a matchall filter at HANG_PREF) (#2872).

A probe measures what the fault did to a flow: ping at 100 per second from the flow's source to its
destination, from a second before the fault until a while after it. The longest gap between replies
after the fault is how long the flow was down; the probes that got no reply are the packets lost.
Only one probe runs per lab at a time; the lab's own traffic (a packet every 1 to 3 s) is too sparse
to time a reroute that takes a fraction of a second. A crafted flow (ADR-0015: numbered packets) is
also counted exactly from its own sequence numbers, so it needs no probe's ECMP luck.

Active faults are kept in .run/faults/<lab>.json, so a restart of the UI server still knows what to
restore; `active(scan=True)` also finds nodes left paused. Links that are down for any other reason
(a challenge's starting fault, a learner's `shutdown`) are not faults here: Restore all never touches them.
"""
from __future__ import annotations

import json
import re
import subprocess
import threading
import time

from . import core, flows, priv

SILENT_PREF = 49152                 # the silent fault's tc filter priority: removed by it, nothing else
HANG_PREF = 49153                   # the hang fault's: a frozen node forwards nothing (#2872)
INTERVAL = 0.01                     # the probe: 100 pings a second
PRE = 1.0                           # seconds probed before the fault, so a gap at the fault shows
POST = {"link": 6.0, "off": 6.0, "hang": 20.0, "restore": 12.0}   # seconds probed after it

_state: dict[str, dict] = {}        # lab id -> {"faults": {id: fault}, "probe": dict | None}
_lock = threading.Lock()


def _file(lab: core.Lab):
    return core.RUN_DIR / "faults" / f"{lab.id}.json"


def _lab_state(lab: core.Lab) -> dict:
    with _lock:
        st = _state.get(lab.id)
        if st is None:
            try:
                saved = json.loads(_file(lab).read_text())
            except (OSError, ValueError):
                saved = {}
            st = _state[lab.id] = {"faults": saved, "probe": None}
        return st


def _save(lab: core.Lab, st: dict):
    try:
        _file(lab).parent.mkdir(parents=True, exist_ok=True)
        _file(lab).write_text(json.dumps(st["faults"]))
    except OSError:
        pass


def _node_links(lab: core.Lab, node: str) -> list:
    return [l for l in lab.links if node in (l.a, l.b)]


def _held_down(st: dict, link_id: str, but: str) -> bool:
    """Another active fault (but `but`) also keeps this link down."""
    return any(link_id in f.get("links", []) for fid, f in st["faults"].items() if fid != but)


def _paused(lab: core.Lab) -> set:
    r = priv.docker_read(["ps", "--filter", "status=paused", "--format", "{{.Names}}"], timeout=10)
    names = set(r.stdout.split())
    return {n for n in lab.nodes if lab.container(n) in names}


def active(lab: core.Lab, scan: bool = False) -> list[dict]:
    """The lab's active faults, oldest first. `scan` also looks at the lab for paused nodes (nothing but
    a fault pauses a node) and forgets faults the lab no longer shows."""
    st = _lab_state(lab)
    if scan and core.topo_up(lab):
        paused = _paused(lab)
        for n in paused:
            st["faults"].setdefault(f"node:{n}", {"id": f"node:{n}", "kind": "node", "target": n, "mode": "hang",
                                                  "t": time.time(), "links": [], "found": True})
        for fid, f in list(st["faults"].items()):
            if f["mode"] == "hang" and f["target"] not in paused:
                del st["faults"][fid]
        if any(f.get("links") for f in st["faults"].values()):
            states = core.link_states(lab)
            for fid, f in list(st["faults"].items()):   # reconnected some other way (labctl link, a reset)
                if f.get("links") and all(states.get(lid, {}).get("up") for lid in f["links"]):
                    del st["faults"][fid]
        _save(lab, st)
    return sorted(st["faults"].values(), key=lambda f: f["t"])


def _tc(lab: core.Lab, node: str, args: list[str]) -> subprocess.CompletedProcess:
    """tc in a node's network namespace, with the host's tc (the node may not have one)."""
    return priv.netns(lab, node, ["tc", *args], timeout=10)


def _mute(lab: core.Lab, node: str, ifc: str, pref: int, on: bool):
    """Drop every frame the node sends out of ifc (on), or stop (off)."""
    if on:
        _tc(lab, node, ["qdisc", "add", "dev", ifc, "clsact"])          # "exists" is fine
        r = _tc(lab, node, ["filter", "replace", "dev", ifc, "egress", "pref", str(pref), "matchall", "action", "drop"])
        if r.returncode:
            raise core.LabError(f"could not silence {node}:{ifc}: {r.stderr.strip()}")
    else:
        _tc(lab, node, ["filter", "del", "dev", ifc, "egress", "pref", str(pref)])


def stop_forwarding(lab: core.Lab, node: str, on: bool):
    """A frozen node's kernel forwards nothing: every one of its own link ends drops what it sends (#2872)."""
    for l in _node_links(lab, node):
        _mute(lab, node, l.a_if if l.a == node else l.b_if, HANG_PREF, on)


def silence(lab: core.Lab, link: core.Link, on: bool):
    """Drop every frame either end of the link sends, keeping carrier up (or stop dropping)."""
    for node, ifc in ((link.a, link.a_if), (link.b, link.b_if)):
        _mute(lab, node, ifc, SILENT_PREF, on)


def apply(lab: core.Lab, kind: str, target: str, mode: str = "") -> dict:
    """Put one fault in. Returns the fault."""
    st = _lab_state(lab)
    if kind == "link":
        l = core.find_link(lab, target)
        fid = f"link:{l.id}"
        if fid in st["faults"]:
            raise core.LabError(f"the cable {l.id} is already pulled")
        if mode == "silent":
            silence(lab, l, True)
            f = {"id": fid, "kind": "link", "target": l.id, "mode": "silent", "links": []}
        else:
            if not _held_down(st, l.id, fid):
                core.set_link(lab, l.id, False)
            f = {"id": fid, "kind": "link", "target": l.id, "mode": "cut", "links": [l.id]}
    elif kind == "node":
        if target not in lab.nodes:
            raise core.LabError(f"lab {lab.id} has no node '{target}'")
        fid = f"node:{target}"
        if fid in st["faults"]:
            raise core.LabError(f"{target} is already lost")
        if mode == "off":
            ids = []
            for l in _node_links(lab, target):
                if not _held_down(st, l.id, fid):
                    core.set_link(lab, l.id, False)
                ids.append(l.id)
            f = {"id": fid, "kind": "node", "target": target, "mode": "off", "links": ids}
        elif mode == "hang":
            stop_forwarding(lab, target, True)   # before the pause: the kernel would keep forwarding
            r = priv.node_pause(lab, target, True, timeout=20)
            if r.returncode:
                stop_forwarding(lab, target, False)
                raise core.LabError(f"could not freeze {target}: {r.stderr.strip()}")
            f = {"id": fid, "kind": "node", "target": target, "mode": "hang", "links": []}
        else:
            raise core.LabError(f"unknown node fault '{mode}' (off or hang)")
    else:
        raise core.LabError(f"unknown fault kind '{kind}' (link or node)")
    f["t"] = time.time()
    with _lock:
        st["faults"][f["id"]] = f
        _save(lab, st)
    return f


def restore(lab: core.Lab, fid: str) -> dict:
    """Undo one fault: reconnect its cables (those no other fault holds down) or unfreeze the node."""
    st = _lab_state(lab)
    f = st["faults"].get(fid)
    if not f:
        raise core.LabError(f"no active fault '{fid}'")
    if f["mode"] == "hang":
        r = priv.node_pause(lab, f["target"], False, timeout=20)
        if r.returncode and "is not paused" not in r.stderr:
            raise core.LabError(f"could not unfreeze {f['target']}: {r.stderr.strip()}")
        stop_forwarding(lab, f["target"], False)
    elif f["mode"] == "silent":
        silence(lab, core.find_link(lab, f["target"]), False)
    else:
        for lid in f["links"]:
            if not _held_down(st, lid, fid):
                core.set_link(lab, lid, True)
    with _lock:
        st["faults"].pop(fid, None)
        _save(lab, st)
    return f


def restore_all(lab: core.Lab) -> list[str]:
    done = []
    for f in reversed(active(lab, scan=True)):
        restore(lab, f["id"])
        done.append(f["id"])
    return done


def clear(lab: core.Lab):
    """Before the lab stops or resets: unfreeze hung nodes (so they can be removed) and forget them all."""
    st = _lab_state(lab)
    try:
        for n in _paused(lab):
            priv.node_pause(lab, n, False, timeout=20)
            stop_forwarding(lab, n, False)
    except (subprocess.TimeoutExpired, core.LabError):
        pass
    with _lock:
        st["faults"].clear()
        st["probe"] = None
        _save(lab, st)


# ---------------------------------------------------------------------------------------------
# The probe
# ---------------------------------------------------------------------------------------------
REPLY = re.compile(r"^\[(\d+\.\d+)\] \d+ bytes from .*icmp_seq=(\d+)")   # an echo reply, not "From x icmp_seq=N Destination Net Unreachable"
SENT = re.compile(r"(\d+) packets transmitted, (\d+) received")


def measure(lines: list[str], t_fault: float, t_end: float) -> dict:
    """What the probe saw (ping -D output), from its sequence numbers: the runs of probes that got no
    reply after the fault. The longest run is how long the flow was down, timed from the answers on
    either side of it; all of them are the packets lost. Pure, so it's tested on its own."""
    replies = {}
    for ln in lines:
        m = REPLY.match(ln.strip())
        if m:
            replies.setdefault(int(m.group(2)), float(m.group(1)))
    sent = None
    for ln in lines:
        m = SENT.search(ln)
        if m:
            sent = int(m.group(1))
    if sent is None:
        sent = max(replies, default=0)
    at_fault = max((q for q, t in replies.items() if t <= t_fault), default=0)
    back = any(t > t_fault for t in replies.values())
    runs, start = [], None
    for q in range(1, sent + 1):
        if q not in replies:
            start = q if start is None else start
        elif start is not None:
            runs.append([start, q - 1])
            start = None
    if start is not None and not (back and sent - start < 20):   # the last few were still in flight at the deadline
        runs.append([start, sent])
    if start is not None and back and sent - start < 20:
        sent = start - 1                                          # don't count them as sent
    runs = [r for r in runs if r[1] > at_fault or r[0] > at_fault - 5]
    lost = sum(b - a + 1 for a, b in runs)
    out = {"sent": sent, "received": len(replies), "lost": lost, "runs": runs[:20],
           "first_lost": runs[0][0] if runs else None, "t_fault": t_fault, "t_end": t_end, "back": back,
           "last_at": max(replies.values(), default=None)}
    if not back:
        out.update(down_s=round(t_end - t_fault, 2), back_at=None, stopped_at=replies.get(at_fault))
        return out
    longest = max(runs, key=lambda r: r[1] - r[0], default=None)
    if not longest or longest[1] - longest[0] + 1 < 3:   # a lost probe or two is not an outage
        out.update(down_s=0.0, back_at=None, stopped_at=None)
        if longest:   # but say when the answers around the gap came, for those who count it (convergence.downtime)
            a, b = longest
            out["brief"] = {"probes": b - a + 1, "stopped_at": replies.get(a - 1), "back_at": replies.get(b + 1)}
    else:
        a, b = longest
        stopped = replies.get(a - 1)
        back_at = replies.get(b + 1) or min((t for q, t in replies.items() if q > b), default=None)
        if stopped is not None and back_at is not None:   # the answers' own times on either side (#88)
            down = back_at - stopped
        else:   # the gap opened at the first probe: count it at the pace ping really kept
            down = (b - a + 1) * pace(replies)
        out.update(down_s=round(down, 3), stopped_at=stopped, back_at=back_at)
    return out


def pace(replies: dict) -> float:
    """Seconds between two probes as ping really sent them, from the answers' sequence numbers and
    times ({seq: time}). Asked for every 10 ms, ping manages about 92 a second in the lab, so counting
    lost probes times INTERVAL comes out short (#88). INTERVAL when there are too few answers. Pure."""
    if len(replies) < 2:
        return INTERVAL
    (q0, t0), (q1, t1) = min(replies.items()), max(replies.items())
    return (t1 - t0) / (q1 - q0) if t1 > t0 else INTERVAL


def _owns(lab: core.Lab, node: str, ip: str) -> bool:
    """Whether the node has this address on one of its interfaces now."""
    r = priv.node_exec(lab, node, ["ip", "-o", "addr"], timeout=10)
    return any(w.split("/")[0] == ip for line in r.stdout.splitlines() for w in line.split())


def probes(secs: float) -> int:
    """How many probes cover `secs` at INTERVAL (ping keeps a slightly slower pace, so they last a
    little longer, which the wait in _run_probe allows for)."""
    return max(1, int(round(secs / INTERVAL)))


def _run_probe(lab: core.Lab, probe: dict, action, post: float):
    """Ping from the flow's source while `action` runs a second in; record the measurement."""
    node, dst, src = probe["node"], probe["dst"], probe.get("src")
    total = PRE + post
    # a count, not a deadline: with -w, iputils ping exits at the first ICMP error, such as a router's
    # "Destination Net Unreachable" while it has no route, and the probe would stop mid-outage (#87)
    argv = ["ping", "-D", "-n", "-i", str(INTERVAL), "-W", "1", "-c", str(probes(total))]
    if src and _owns(lab, node, src):   # a DHCP or SLAAC host may not have the flow's example address (#68)
        argv += ["-I", src]
    argv.append(dst)
    rec = probe
    try:
        p = priv.node_popen(lab, node, argv, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    except OSError as e:
        rec.update(state="error", error=str(e))
        return
    out: list[str] = []   # read while it runs: 100 lines a second overflow the pipe within a few seconds (#50)
    reader = threading.Thread(target=lambda: out.extend(p.stdout), daemon=True)
    reader.start()
    time.sleep(PRE)
    rec["t_fault"] = time.time()
    try:
        rec["result_of_action"] = action()
    except (core.LabError, subprocess.TimeoutExpired) as e:
        rec["error"] = str(e)
        p.terminate()
    # keep the lab's capture thread alive while we wait: the viewer asks /flows for the paths afterwards
    stop_by = time.time() + 1.5 * total + 10   # its probes last longer than `total` when ping is slow
    while p.poll() is None:
        if time.time() > stop_by:   # never wait on a probe that won't end
            p.kill()
        lf = flows._collector(lab)
        if lf:
            lf.last_request = time.time()
        time.sleep(0.5)
    reader.join(timeout=5)
    rec["t_end"] = time.time()
    if rec.get("error"):
        rec["state"] = "error"
        return
    rec.update(measure(out, rec["t_fault"], rec["t_end"]))
    # a crafted flow (ADR-0015) is counted exactly: its own numbered packets, sent against delivered
    fl = next((f for f in lab.data.get("flows") or [] if f.get("id") == rec.get("flow")), None)
    if fl and (fl.get("traffic") or {}).get("generator"):
        time.sleep(1.0)   # the last packets still in flight
        rec["crafted"] = flows.crafted_loss(lab, fl["from"]["ip"], fl["to"]["ip"], fl["from"]["node"], fl["to"]["node"],
                                            rec["t_fault"] - PRE, rec["t_end"] - 1.0)
    rec["state"] = "done"


def start(lab: core.Lab, op: str, probe: dict | None, **kw) -> dict:
    """apply / restore / restore_all, with a probe of one flow when `probe` ({node, dst, src}) is given.
    Without a probe it acts at once and returns what it did; with one it returns the running probe,
    which `probe_state` reports until it's done."""
    st = _lab_state(lab)
    if op == "apply":
        mode = kw.get("mode") or ("cut" if kw["kind"] == "link" else "off")
        action = lambda: apply(lab, kw["kind"], kw["target"], mode)
        post = POST["link" if kw["kind"] == "link" else mode]
    elif op == "restore":
        f = st["faults"].get(kw["id"])
        action = lambda: restore(lab, kw["id"])
        post = POST["restore"] if f and f["mode"] == "hang" else POST["link"]
    elif op == "restore_all":
        action = lambda: restore_all(lab)
        post = POST["restore"]
    else:
        raise core.LabError(f"unknown fault op '{op}'")
    if not probe:
        return {"done": action()}
    with _lock:
        cur = st["probe"]
        if cur and cur.get("state") == "running":
            raise core.LabError("a measurement is still running: wait for it to finish")
        rec = st["probe"] = {"state": "running", "op": op, "args": kw, "flow": probe.get("flow"), "node": probe["node"],
                             "dst": probe["dst"], "src": probe.get("src"), "t_start": time.time(),
                             "pre": PRE, "post": post, "interval": INTERVAL}
    threading.Thread(target=_run_probe, args=(lab, rec, action, post), daemon=True).start()
    return {"probe": rec}


def probe_state(lab: core.Lab) -> dict | None:
    return _lab_state(lab)["probe"]
