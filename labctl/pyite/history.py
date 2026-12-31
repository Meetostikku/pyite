"""Flow history: a rolling record of each link's traffic, so learners can look back (ICD §8.7).

One recorder process per lab (recorder.py) reads every link through raw sockets.

Control plane (always on): from the lab's start it records protocol traffic
(ARP, STP, LLDP, OSPF, IS-IS, BGP, LDP, BFD, PIM, IGMP, VRRP, DHCP, DNS, NTP, ICMP, traceroute's UDP probes) into a small
ring of pcap files. These packets are small and rare, so this is cheap. Reads return the last
WINDOW seconds.

Bulk streams (always on): syslog, NetFlow and IPFIX (history.BULK_FILTER) go to a ring of their own,
2 x 4 MB per link, instead of the control-plane ring; streams.py counts and charts them.

Data plane (opt-in): record(lab, seconds) captures every packet's headers (snaplen 128) on every
link for a limited time, into a capped ring of its own.

The recorder is a detached process (it outlives `labctl start`), tracked by .run/<lab>/history/
recorder.pid and stopped by stop(lab) when the lab is destroyed.
"""
from __future__ import annotations

import fcntl
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

from . import core, decoders, flows, priv

WINDOW = 300                  # seconds of history the UI can scroll back over
MAX_EVENTS = 4000             # newest events returned per request
CP_RING = ("-C", "1", "-W", "4")      # control plane: 4 x 1 MB per link
DATA_RING = ("-C", "4", "-W", "2")    # data plane:    2 x 4 MB per link
DATA_SNAPLEN = "128"
MAX_RECORD = 600              # longest data recording a request may ask for, in seconds
# Whole TCP connections, for labs whose `views:` has a timeline (the viewer's Connections tab, user
# 2026-12-06): headers only, on the links that touch a host, always on while the lab runs.
CONV_FILTER = "tcp and not port 179 and not port 646"
CONV_RING = ("-C", "1", "-W", "4")    # 4 x 1 MB per host link: minutes of a small lab's connections
CONV_SNAPLEN = 128

# What the control-plane ring records: every protocol descriptor's capture clauses (labctl/pyite/decoders/),
# traceroute's UDP probes among them (for the ICMP ladder, exchanges.py).
CP_FILTER = decoders.capture_filter("cp")
# One-way bulk streams (syslog, NetFlow, IPFIX: descriptors with ring="bulk", #1482) get a ring of their own,
# so a chatty exporter can't push the routing protocols out of the control-plane ring. Whole packets: the
# messages and the flow templates are what they carry.
BULK_FILTER = decoders.capture_filter("bulk")
BULK_RING = ("-C", "4", "-W", "2")    # bulk streams:  2 x 4 MB per link
FIELDS = ["frame.time_epoch", "frame.number", *flows.FIELDS, "_ws.col.Info"]

_cache: dict[tuple, list] = {}
_macs: dict[str, tuple[float, dict]] = {}
_lock = threading.Lock()


def _dir(lab: core.Lab) -> Path:
    return lab.run_dir / "history"


# ---------------------------------------------------------------- disk used (the resource meter)
# A lab's history files stay after it stops (until its next start). Adding them up for every lab that ever
# ran is slow (13,311 files in 1,510 lab folders took 23 s over the Mac's shared folder, Dec 29), so each
# lab's total is written once when it stops, into one small index next to the labs' folders, and the meter
# reads that. Running labs are scanned by the meter itself, every 30 s.
SIZES_NAME = "history-sizes.json"


def disk_bytes(run_dir: Path) -> int:
    """Bytes of flow-history files in one lab's run folder (<run_dir>/history/<link>/*.pcap*)."""
    total = 0
    try:
        links = list(os.scandir(run_dir / "history"))
    except OSError:
        return 0
    for e in links:
        try:
            if not e.is_dir(follow_symlinks=False):
                continue
            for f in os.scandir(e.path):
                if ".pcap" in f.name:
                    total += f.stat(follow_symlinks=False).st_size
        except OSError:
            continue
    return total


def recorded_sizes(run_root: Path | None = None) -> dict:
    """{run folder name: bytes} as written at each lab's stop, and "_all": True once every older folder was added."""
    try:
        d = json.loads(((run_root or core.RUN_DIR) / SIZES_NAME).read_text())
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def note_sizes(run_root: Path, update: dict) -> None:
    """Merge `update` into the index ({name: bytes}; None removes a name), under a lock: labctl and the UI
    server both stop labs."""
    try:
        with open(run_root / f".{SIZES_NAME}.lock", "a") as lk:
            fcntl.flock(lk, fcntl.LOCK_EX)
            d = recorded_sizes(run_root)
            for k, v in update.items():
                if v is None:
                    d.pop(k, None)
                else:
                    d[k] = v
            tmp = run_root / f".{SIZES_NAME}.tmp"
            tmp.write_text(json.dumps(d, sort_keys=True))
            tmp.replace(run_root / SIZES_NAME)
    except OSError:
        pass


def view_kinds(lab: core.Lab) -> set[str]:
    """The view types the lab (or its series) asks for in `views:`: "timeline", "control", "meters"."""
    out = set()
    for v in lab.data.get("views") or []:
        out |= set(v) if isinstance(v, dict) else {str(v)}
    return out


def tcp_timeline(lab: core.Lab) -> bool:
    """`timeline: tcp` (or a bare `timeline`): the TCP ladder. Other protocols' ladders read the cp ring."""
    for v in lab.data.get("views") or []:
        if v == "timeline":
            return True
        if isinstance(v, dict) and "timeline" in v:
            w = v["timeline"]
            if w in (None, "tcp") or (isinstance(w, list) and "tcp" in w):
                return True
    return False


def conv_links(lab: core.Lab) -> list:
    """The links the connection recorder watches: those with a host at one end."""
    if not tcp_timeline(lab):
        return []
    hosts = {n for n, sp in lab.nodes.items() if sp.get("kind") == "host"}
    return [l for l in lab.links if l.a in hosts or l.b in hosts]


def _safe(link: core.Link) -> str:
    return link.id.replace(":", "_").replace("/", "_")


def _alive(pidfile: Path) -> bool:
    try:
        os.kill(int(pidfile.read_text()), 0)
        return True
    except (OSError, ValueError):
        return False


def _spawn_recorder(lab: core.Lab):
    d = _dir(lab)
    d.mkdir(parents=True, exist_ok=True)
    argv = [sys.executable, str(Path(__file__).with_name("recorder.py")), lab.id]
    if core.lab_prefix():   # the session's copy of the lab (#252): its containers, and recorder_pids tells them apart
        argv.append(core.lab_prefix())
    p = priv.recorder_popen(argv, stdout=subprocess.DEVNULL, stderr=(d / "recorder.log").open("ab"),
                         start_new_session=True)
    (d / "recorder.pid").write_text(str(p.pid))


def _kill(pidfile: Path):
    try:
        os.killpg(int(pidfile.read_text()), signal.SIGTERM)
    except (OSError, ValueError):
        pass
    pidfile.unlink(missing_ok=True)


def ensure(lab: core.Lab):
    """Start the lab's recorder (one process for every link) if it isn't running already. It retries
    links whose node isn't up yet, so calling this early is fine."""
    if _alive(_dir(lab) / "recorder.pid"):
        return
    for old in _dir(lab).glob("*/*.pid"):    # a tcpdump per link, from before the recorder
        _kill(old)
    _spawn_recorder(lab)


def record(lab: core.Lab, seconds: int) -> float:
    """Record data-plane headers on every link for `seconds`; returns when the recording ends."""
    seconds = max(10, min(int(seconds), MAX_RECORD))
    for old in _dir(lab).glob("*/data.pcap*"):
        old.unlink()
    until = time.time() + seconds
    _dir(lab).mkdir(parents=True, exist_ok=True)
    (_dir(lab) / "data.until").write_text(str(until))
    ensure(lab)          # the recorder sees data.until within a second
    return until


def recording_until(lab: core.Lab) -> float:
    try:
        until = float((_dir(lab) / "data.until").read_text())
    except (OSError, ValueError):
        return 0.0
    return until if until > time.time() else 0.0


def recorder_pids(lab_id: str, proc: Path = Path("/proc"), prefix: str | None = None) -> list[int]:
    """Every recorder.py process for this lab id, whichever checkout started it (#226): another
    checkout's recorder has its PID file under that checkout's .run, out of this one's sight. Only this
    session's (PYITE_LAB_PREFIX, #252): another session's copy of the same lab keeps its recorder."""
    want = [lab_id] + ([p] if (p := core.lab_prefix() if prefix is None else prefix) else [])
    out = []
    for d in proc.glob("[0-9]*"):
        try:
            argv = (d / "cmdline").read_bytes().split(b"\0")
        except OSError:
            continue
        argv = [a.decode(errors="replace") for a in argv if a]
        at = [i for i, a in enumerate(argv) if Path(a).name == "recorder.py"]
        if at and argv[at[-1] + 1:] == want:
            out.append(int(d.name))
    return out


def stop(lab: core.Lab):
    """Stop every recorder of a lab (on destroy). The files stay until the next start."""
    for pidfile in [_dir(lab) / "recorder.pid", *_dir(lab).glob("*/*.pid")]:
        _kill(pidfile)
    for pid in recorder_pids(lab.id):
        try:
            if os.getpgid(pid) == pid:      # its own session (_spawn_recorder): stop its group
                os.killpg(pid, signal.SIGTERM)
            else:
                os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
    (_dir(lab) / "data.until").unlink(missing_ok=True)
    if _dir(lab).is_dir():   # what it leaves on disk, for the resource meter
        note_sizes(lab.run_dir.parent, {lab.run_dir.name: disk_bytes(lab.run_dir)})


def clear(lab: core.Lab):
    """Forget the previous run's history (on start)."""
    stop(lab)
    for f in _dir(lab).glob("*/*.pcap*"):
        f.unlink(missing_ok=True)
    if lab.run_dir.name in recorded_sizes(lab.run_dir.parent):
        note_sizes(lab.run_dir.parent, {lab.run_dir.name: None})


def _parse(path: Path) -> list[tuple]:
    st = path.stat()
    key = (str(path), st.st_mtime, st.st_size)
    with _lock:
        if key in _cache:
            return _cache[key]
    argv = ["tshark", "-r", str(path), "-n", "-T", "fields", "-E", "separator=\x1f", "-E", "occurrence=a"]
    for d in core.DECODE_AS:      # syslog on TCP 514, BMP: named as the capture panel names them
        argv += ["-d", d]
    for f in FIELDS:
        argv += ["-e", f]
    r = subprocess.run(argv, capture_output=True, text=True, timeout=60)
    rows = []
    for line in r.stdout.splitlines():
        vals = line.split("\x1f")
        if len(vals) == len(FIELDS):
            rows.append(dict(zip(FIELDS, vals)))
    with _lock:
        for k in [k for k in _cache if k[0] == key[0]]:
            del _cache[k]
        _cache[key] = rows
    return rows


def _endpoint_macs(lab: core.Lab) -> dict:
    t, m = _macs.get(lab.id, (0.0, {}))
    if time.time() - t > 60:
        m = flows.endpoint_macs(lab)
        _macs[lab.id] = (time.time(), m)
    return m


def events(lab: core.Lab, window: int = WINDOW) -> dict:
    """Decoded packets from the last `window` seconds, oldest first."""
    now = time.time()
    start = now - window
    macs = _endpoint_macs(lab)
    try:
        blocked = {(n, p["ifname"]) for n, s in core.switch_states(lab).items()
                   for b in s["bridges"] for p in b["ports"] if p["state"] == "blocking"}
    except core.LabError:
        blocked = set()
    direction = flows.Direction(lab, macs, blocked)
    try:
        names = {ip: v["node"] for ip, v in core.address_map(lab).items()}
    except core.LabError:
        names = {}
    out, seen = [], set()
    for link in lab.links:
        d = _dir(lab) / _safe(link)
        mac_a = macs.get((link.a, link.a_if), set())
        mac_b = macs.get((link.b, link.b_if), set())
        for path in sorted(d.glob("*.pcap*")) if d.is_dir() else []:
            if path.name.startswith("conv"):
                continue              # the connection ring (conversations.py), not History's
            data_file = path.name.startswith("data")      # bulk.pcap*: syslog and flow export, control too
            for f in _parse(path):
                try:
                    t = float(f["frame.time_epoch"])
                except ValueError:
                    continue
                if t < start:
                    continue
                key, encap, cp = flows.classify(f)
                if data_file and cp:
                    continue          # the control-plane ring has it already
                dup = (link.id, f["frame.time_epoch"], f["eth.src"], f["ip.src"], f["ip.dst"], f["ipv6.src"], f["ipv6.dst"], f["_ws.col.Protocol"])
                if dup in seen:       # ICMP, DNS and DHCP are in both rings while data is recording
                    continue
                seen.add(dup)
                fwd = direction(link, flows._first(f["eth.src"]).lower(), mac_a, mac_b, flows._first(f.get("eth.dst") or "").lower()) == "ab"
                src, dst, proto = key
                if not dst:           # non-IP: attribute to the sending node
                    src, dst = (link.a, link.b) if fwd else (link.b, link.a)
                out.append({"t": round(t, 6), "link": link.id, "dir": "ab" if fwd else "ba",
                            "from": link.a if fwd else link.b, "to": link.b if fwd else link.a,
                            "src": names.get(src, src), "dst": names.get(dst, dst),
                            "proto": f["_ws.col.Protocol"] or proto, "info": f["_ws.col.Info"][:160],
                            "encap": encap, "control": bool(cp),
                            "pk": f"{_safe(link)}/{path.name}#{f['frame.number']}"})
    out.sort(key=lambda e: e["t"])
    return {"now": now, "start": start, "window": window, "recording_until": recording_until(lab),
            "events": out[-MAX_EVENTS:], "truncated": len(out) > MAX_EVENTS}


def decode(lab: core.Lab, pk: str, t: float) -> str:
    """Full protocol decode (tshark -V) of one recorded packet. `pk` is an event's "<link dir>/<file>#<frame>";
    `t` its time, which must still match: the ring files rotate, and a frame number may then be another packet."""
    try:
        rel, n = pk.rsplit("#", 1)
        n = int(n)
    except ValueError:
        raise core.LabError("bad packet reference")
    base = _dir(lab).resolve()
    path = (base / rel).resolve()
    if base not in path.parents or not path.is_file():
        raise core.LabError("that packet is no longer recorded")
    r = subprocess.run(["tshark", "-r", str(path), "-n", "-Y", f"frame.number == {n}", "-T", "fields", "-e", "frame.time_epoch"],
                       capture_output=True, text=True, timeout=30)
    try:
        if abs(float(r.stdout.split()[0]) - t) > 1e-4:
            raise ValueError
    except (ValueError, IndexError):
        raise core.LabError("that packet has rotated out of the recording")
    r = subprocess.run(["tshark", "-r", str(path), "-n", *[a for d in core.DECODE_AS for a in ("-d", d)],
                        "-Y", f"frame.number == {n}", "-V"],
                       capture_output=True, text=True, timeout=30)
    # keep the Frame section's one-line summary; its timestamps and counters aren't what a learner is after
    lines = redact(r.stdout).splitlines()
    rest = next((i for i, l in enumerate(lines[1:], 1) if l and not l[0].isspace()), len(lines))
    return "\n".join(lines[:1] + lines[rest:])[:40000]


_REDACT = [re.compile(p) for p in decoders.redactions()]


def redact(text: str) -> str:
    """A full decode without its secrets: the lines the descriptors' `redact` patterns match (an LDAP simple
    bind's password, Kerberos ciphertext) keep their label and lose their value."""
    out = []
    for line in text.splitlines():
        for rx in _REDACT:
            m = rx.match(line)
            if m:
                line = m.group(1) + "(not shown)"
                break
        out.append(line)
    return "\n".join(out) + ("\n" if text.endswith("\n") else "")


def pcap_files(lab: core.Lab) -> list[str]:
    return [str(p) for p in sorted(_dir(lab).glob("*/*.pcap*"))]
