"""Peering v2 (ROADMAP §3): every neighbor state change an FRR router logs, at the time the router logged it.

The peering chips poll each router's neighbor table (peers.py), and one poll takes 4–5 s, so the short OSPF
states (Init, ExStart, Exchange, Loading: milliseconds each when a link comes back) are nearly always missed.
The routers log every one of them. Here one long-lived `vtysh` per FRR router runs `terminal monitor`: the
daemons send it each log line as it is written, with a millisecond timestamp, and nothing is written to the
router's configuration. It turns on the debugs that log each change whatever the config says (`debug ospf nsm status`,
`debug isis events` for its %ADJCHANGE lines): debugs, not config, so they show in `show debugging`, never in `show running-config`, and each is turned off again when
the tail stops if it was off before. BGP stays polled: its neighbor-events debug writes about a hundred lines a
session reset into the learner's own `terminal monitor`, and its states last long enough for a poll anyway.

Tails start when the peers endpoint is first read for a running lab (Layers ▸ Peering on) and stop after
IDLE seconds without a read, or when the lab stops. Each tail lives at most LIFE seconds inside the router (a
server that dies leaves nothing behind for long) and is started again if still read.

    recent(lab)  -> [{t, node, proto, if, peer, addr, from, to, why}]   the last KEEP seconds, oldest first
    stop(lab)    stop every tail of the lab
"""
from __future__ import annotations

import collections
import re
import subprocess
import threading
import time
from datetime import datetime, timedelta, timezone

from . import core, priv

TAG = "pyite-peerlog"
IDLE = 60        # s without a read: the lab's tails stop
KEEP = 120       # s of transitions kept and served
LIFE = 600       # s a tail lives inside the router before it ends by itself
# the debug each protocol's changes need, and how `show debugging` says it is on
DEBUGS = {"ospf": ("debug ospf nsm status", "OSPF NSM status debugging is on"),
          "isis": ("debug isis events", "IS-IS Event debugging is on")}

_TS = r"(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d(?:\.\d+)?)"
# 2026-12-31 03:08:09.691 [DEBG] ospfd: [J91RT-VKRP4] NSM[eth1:10.0.1.1:10.255.0.1:default]: State change Full -> Deleted (KillNbr)
_NSM = re.compile(_TS + r" \[\w+\] ospfd: (?:\[[\w-]+\] )?NSM\[([^:\]]+):([\d.]+):([\d.]+)(?::[^\]]*)?\]: "
                  r"State change (\S+) -> (\S+)(?: \(([\w-]+)\))?")
# 2026-12-31 03:09:47.357 [NTFY] ospfd: [Y05P2-YJVXY] AdjChg: Nbr 10.255.0.1, NbrIP 10.0.1.0 (default) on eth1:10.0.1.1: Down -> Init (HelloReceived)
_ADJ = re.compile(_TS + r" \[\w+\] ospfd: (?:\[[\w-]+\] )?AdjChg: Nbr ([\d.]+), NbrIP ([\d.]+) \([^)]*\) on ([^:\s]+):[\d.]+: "
                  r"(\S+) -> (\S+)(?: \(([\w-]+)\))?")
# 2026-12-31 03:15:18.794 [INFO] isisd: [Q7SVW-YVKRH] %ADJCHANGE: Adjacency to rr1 (eth1) for level-2 changed from Initializing to Up, unspecified
_ISIS = re.compile(_TS + r" \[\w+\] isisd: (?:\[[\w-]+\] )?%ADJCHANGE: Adjacency to (\S+) \(([^)]+)\) for level-(\d) "
                   r"changed from (\w+) to (\w+)(?:, (.*))?")
# the router's own names for a state, as the neighbor table (and so the chip) spells them
_STATE = {"deleted": "Down", "2-way": "2-Way", "exstart": "ExStart", "exchange": "Exchange", "loading": "Loading",
          "full": "Full", "init": "Init", "down": "Down", "attempt": "Attempt"}
_DUP = 0.05      # s: NSM debug and AdjChg log the same change; one is kept


def _when(ts: str, tz: str) -> float:
    off = timedelta(hours=int(tz[1:3] or 0), minutes=int(tz[3:5] or 0)) * (-1 if tz.startswith("-") else 1) if re.fullmatch(r"[+-]\d{4}", tz or "") else timedelta()
    fmt = "%Y-%m-%d %H:%M:%S.%f" if "." in ts else "%Y-%m-%d %H:%M:%S"
    return datetime.strptime(ts, fmt).replace(tzinfo=timezone(off)).timestamp()


def parse(line: str, node: str, tz: str = "+0000") -> dict | None:
    """One transition from one log line, or None."""
    m = _ISIS.search(line)
    if m:
        ts, adj, ifname, lvl, a, b, why = m.groups()
        return {"t": round(_when(ts, tz), 3), "node": node, "proto": "isis", "if": ifname, "peer": adj, "addr": "",
                "from": f"L{lvl} {a}", "to": f"L{lvl} {b}", "why": why or ""}
    m = _NSM.search(line)
    if m:
        ts, ifname, _own, rid, a, b, why = m.groups()   # _own: the interface's own address
        addr = ""
    else:
        m = _ADJ.search(line)
        if not m:
            return None
        ts, rid, addr, ifname, a, b, why = m.groups()
    st = lambda s: _STATE.get(s.lower(), s)
    return {"t": round(_when(ts, tz), 3), "node": node, "proto": "ospf", "if": ifname, "peer": rid, "addr": addr,
            "from": st(a), "to": st(b), "why": why or ""}


def add(out: collections.deque, e: dict) -> bool:
    """Keep one transition; False for the same change logged twice (the NSM debug and AdjChg lines)."""
    if any(abs(x["t"] - e["t"]) < _DUP and x["node"] == e["node"] and x["if"] == e["if"] and x["peer"] == e["peer"]
           and x["to"] == e["to"] for x in list(out)[-8:]):
        return False
    out.append(e)
    return True


class Tail:
    """One router's `terminal monitor`, read by a thread into the lab's shared list."""
    def __init__(self, lab, node: str, out: collections.deque, lock: threading.Lock, wanted=lambda: True):
        self.lab, self.node, self.out, self.lock, self.wanted = lab, node, out, lock, wanted
        self.proc = None
        self.dead = False
        self.tz = core.run(lab, node, "date +%z", via="sh", timeout=10).stdout.strip() or "+0000"
        had = core.run(lab, node, "show debugging", timeout=10).stdout
        self.turned_on = [cmd for cmd, on in DEBUGS.values() if on not in had]
        self.thread = threading.Thread(target=self._loop, daemon=True)
        self.thread.start()

    def _argv(self) -> list[str]:
        cmds = "".join(f"{c}\\n" for c, _ in DEBUGS.values()) + "terminal monitor\\n"
        # vtysh reads its commands, then keeps listening until its input ends (LIFE seconds); $0 is the tag, so
        # stop() finds the shell (and its subshell) by it
        script = f'{{ printf "{cmds}"; i=0; while [ $i -lt {LIFE // 5} ]; do sleep 5; i=$((i+1)); done; }} | vtysh'
        return ["sh", "-c", script, TAG]

    def _loop(self):
        while not self.dead and self.wanted():
            try:
                self.proc = priv.node_popen(self.lab, self.node, self._argv(), stdout=subprocess.PIPE,
                                            stderr=subprocess.DEVNULL, text=True)
            except Exception:   # noqa: BLE001 - the node is gone or still starting: try again later
                time.sleep(5)
                continue
            for line in self.proc.stdout:
                e = parse(line, self.node, self.tz)
                if not e:
                    continue
                with self.lock:
                    add(self.out, e)
            self.proc.wait()
            if not self.dead:
                time.sleep(1)

    def stop(self):
        self.dead = True
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()
        try:
            core.run(self.lab, self.node, f"pkill -f '{TAG}$' 2>/dev/null; true", via="sh", timeout=10)
            if self.turned_on:
                core.run_lines(self.lab, self.node, [f"no {c}" for c in self.turned_on])
        except Exception:   # noqa: BLE001 - the lab is being torn down
            pass


_LABS: dict[str, dict] = {}
_LOCK = threading.Lock()


def _frr_nodes(lab) -> list[str]:
    return [n for n, v in lab.nodes.items() if core.is_frr(v["kind"])]


def recent(lab) -> list[dict]:
    """The lab's transitions of the last KEEP seconds, oldest first; starts its tails on the first read."""
    _reap()
    if not core.topo_up(lab):
        stop(lab)
        return []
    with _LOCK:
        st = _LABS.get(lab.id)
        if st is None:
            st = _LABS[lab.id] = {"out": collections.deque(maxlen=2000), "lock": threading.Lock(), "tails": {}, "read": 0.0}
            start = True
        else:
            start = False
        st["read"] = time.time()
    if start:
        for n in _frr_nodes(lab):
            try:
                st["tails"][n] = Tail(lab, n, st["out"], st["lock"], lambda: time.time() - st["read"] <= IDLE)
            except Exception:   # noqa: BLE001 - one router not answering leaves the others' logs
                pass
    cut = time.time() - KEEP
    with st["lock"]:
        return sorted((e for e in st["out"] if e["t"] >= cut), key=lambda e: e["t"])


def stop(lab) -> None:
    with _LOCK:
        st = _LABS.pop(lab.id, None)
    for t in (st or {}).get("tails", {}).values():
        t.stop()


def _reap() -> None:
    now = time.time()
    with _LOCK:
        idle = [k for k, v in _LABS.items() if now - v["read"] > IDLE]
        gone = [_LABS.pop(k) for k in idle]
    for st in gone:
        for t in st["tails"].values():
            threading.Thread(target=t.stop, daemon=True).start()
