"""How much of the VM PYITE is using: memory, CPU and disk, per running lab and node.

A background sampler runs while someone is looking (it stops a minute after the last request):
/proc for the VM's totals, and each container's cgroup for its memory and CPU. (`docker stats`
reports 0 for SR Linux containers, and takes 2.5 s a call.) Each node kind's largest measured memory is kept in .run/footprint.json, so a lab's
memory can be estimated before it starts."""
from __future__ import annotations

import json
import os
import threading
import time
from collections import deque

from . import core

INTERVAL = 5          # seconds between samples
IDLE = 60             # stop sampling this long after the last request
AMBER, RED = 75, 90   # percent
# first guesses (MB) before a kind has been measured: SR Linux is the heavy one
DEFAULT_MB = {"srl": 1800, "frr": 120, "host": 30,
              "netbox": 600, "netbox-db": 120, "netbox-cache": 20}   # measured in the sot-nb series (#1040)
FOOTPRINT = core.RUN_DIR / "footprint.json"
MANY, AVG_HEADROOM = 8, 1.3   # a kind with this many nodes in a lab is estimated from its average, +30%
PREFIX = core.PREFIX + "-"

_lock = threading.Lock()
_state: dict = {}
_last_request = 0.0
_thread: threading.Thread | None = None
_cpu = deque(maxlen=6)    # the last 30 s of VM CPU %, so a short burst doesn't turn the meter red


def _meminfo() -> dict:
    out = {}
    with open("/proc/meminfo") as f:
        for line in f:
            k, v = line.split(":", 1)
            out[k] = int(v.split()[0]) // 1024
    return out


def _cpu_times() -> tuple[int, int]:
    with open("/proc/stat") as f:
        v = [int(x) for x in f.readline().split()[1:]]
    idle = v[3] + v[4]
    return sum(v), idle


def _rss_mb(names: tuple[str, ...]) -> float:
    """Resident memory of PYITE's own processes in the VM (the UI server, tshark captures)."""
    total = 0
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            with open(f"/proc/{pid}/cmdline", "rb") as f:
                argv = f.read().split(b"\0")
            if not any(n.encode() in a for a in argv[:2] for n in names):
                continue
            with open(f"/proc/{pid}/status") as f:
                for line in f:
                    if line.startswith("VmRSS:"):
                        total += int(line.split()[1])
        except OSError:
            continue
    return total / 1024


def _footprint() -> dict:
    try:
        return json.loads(FOOTPRINT.read_text())
    except (OSError, ValueError):
        return {}


_prev_usage: dict[str, tuple[float, int]] = {}   # container id -> (time, cpu usage_usec)


def _cgroup(cid: str) -> tuple[float, float | None]:
    """A container's memory (MB, without reclaimable file cache, like docker stats) and CPU (% of the VM)."""
    base = f"/sys/fs/cgroup/system.slice/docker-{cid}.scope"
    try:
        with open(f"{base}/memory.current") as f:
            cur = int(f.read())
        inactive = 0
        with open(f"{base}/memory.stat") as f:
            for line in f:
                if line.startswith("inactive_file "):
                    inactive = int(line.split()[1])
        with open(f"{base}/cpu.stat") as f:
            usage = int(f.readline().split()[1])     # usage_usec
    except (OSError, ValueError, IndexError):
        return 0.0, None
    now = time.time()
    prev = _prev_usage.get(cid)
    _prev_usage[cid] = (now, usage)
    cpu = None
    if prev and now > prev[0]:
        cpu = 100 * (usage - prev[1]) / ((now - prev[0]) * 1e6) / (os.cpu_count() or 1)
    return max(cur - inactive, 0) / 2**20, cpu


def _sample(prev_cpu):
    mem = _meminfo()
    total, idle = _cpu_times()
    cpu = None
    if prev_cpu:
        dt, di = total - prev_cpu[0], idle - prev_cpu[1]
        cpu = 100 * (dt - di) / dt if dt > 0 else 0.0
    st = os.statvfs("/")
    disk_total = st.f_blocks * st.f_frsize / 2**30
    disk_used = (st.f_blocks - st.f_bfree) * st.f_frsize / 2**30

    ps = core.sh(["docker", "ps", "--no-trunc", "--format", '{{.ID}}\t{{.Names}}\t{{.Label "nf-kind"}}\t{{.Label "containerlab"}}'])
    ncpu = os.cpu_count() or 1
    labs: dict[str, dict] = {}
    services = 0.0
    seen = set()
    for line in ps.stdout.splitlines():
        cid, name, kind, lab = (line.split("\t") + ["", "", ""])[:4]
        seen.add(cid)
        c_mem, c_cpu = _cgroup(cid)
        c_cpu = c_cpu or 0.0
        if not lab or not name.startswith(PREFIX + lab + "-"):
            services += c_mem                               # edgeshark and anything else
            continue
        node = name[len(PREFIX + lab + "-"):]
        node = node[:-6] if node.endswith("-netns") else node  # SR Linux's namespace holder is part of its node
        L = labs.setdefault(lab, {"id": lab, "mem_mb": 0.0, "cpu": 0.0, "nodes": {}})
        n = L["nodes"].setdefault(node, {"node": node, "kind": kind, "mem_mb": 0.0, "cpu": 0.0})
        n["mem_mb"] += c_mem
        n["cpu"] += c_cpu
        if kind and not n["kind"]:
            n["kind"] = kind
        L["mem_mb"] += c_mem
        L["cpu"] += c_cpu
    for cid in set(_prev_usage) - seen:
        del _prev_usage[cid]
    # learn each kind's footprint from what's running (its largest node seen)
    # and each kind's average where many of its nodes run at once: big labs are estimated from that
    fp = _footprint()
    changed = False
    per_kind: dict = {}
    for L in labs.values():
        for n in L["nodes"].values():
            if n["kind"] and n["mem_mb"] > fp.get(n["kind"], 0):
                fp[n["kind"]] = round(n["mem_mb"])
                changed = True
            if n["kind"]:
                per_kind.setdefault(n["kind"], []).append(n["mem_mb"])
    avg = fp.setdefault("avg", {})
    for kind, mems in per_kind.items():
        if len(mems) >= MANY and sum(mems) / len(mems) > avg.get(kind, 0):
            avg[kind] = round(sum(mems) / len(mems))
            changed = True
    if changed:
        try:
            FOOTPRINT.write_text(json.dumps(fp, indent=1))
        except OSError:
            pass
    pyite = services + _rss_mb(("labctl", "tshark", "dumpcap"))
    out_labs = []
    for L in sorted(labs.values(), key=lambda x: -x["mem_mb"]):
        L["nodes"] = sorted(L["nodes"].values(), key=lambda x: (-x["mem_mb"], x["node"]))
        out_labs.append(L)
    return (total, idle), cpu, {
        "mem": {"total_mb": mem["MemTotal"], "used_mb": mem["MemTotal"] - mem["MemAvailable"], "free_mb": mem["MemAvailable"]},
        "disk": {"total_gb": round(disk_total, 1), "used_gb": round(disk_used, 1)},
        "ncpu": ncpu, "labs": out_labs, "pyite_mb": round(pyite), "t": time.time(),
        "size": vm_size(mem["MemTotal"]),
    }


def _loop():
    global _thread
    prev = None
    while time.time() - _last_request < IDLE:
        try:
            prev, cpu, snap = _sample(prev)
            if cpu is not None:
                _cpu.append(cpu)
            snap["cpu"] = round(sum(_cpu) / len(_cpu), 1) if _cpu else None
            mem_pct = 100 * snap["mem"]["used_mb"] / snap["mem"]["total_mb"]
            disk_pct = 100 * snap["disk"]["used_gb"] / snap["disk"]["total_gb"]
            worst = max(("memory", mem_pct), ("CPU", snap["cpu"] or 0), ("disk", disk_pct), key=lambda x: x[1])
            snap["pct"] = {"mem": round(mem_pct), "cpu": round(snap["cpu"] or 0), "disk": round(disk_pct)}
            snap["worst"] = {"what": worst[0], "pct": round(worst[1])}
            snap["level"] = "red" if worst[1] >= RED else "amber" if worst[1] >= AMBER else "ok"
            with _lock:
                _state.clear()
                _state.update(snap)
        except Exception:   # a failed sample keeps the last good one
            pass
        time.sleep(INTERVAL)
    with _lock:
        _thread = None


def snapshot() -> dict:
    """The latest sample; starts the sampler if it isn't running (the first answer may be partial)."""
    global _last_request, _thread
    _last_request = time.time()
    with _lock:
        if _thread is None:
            _thread = threading.Thread(target=_loop, daemon=True)
            _thread.start()
        return dict(_state) if _state else {"pending": True}


def estimate_mb(lab: core.Lab, fp: dict | None = None) -> int:
    """Memory the lab's topology needs, from measured footprints (or first guesses) per node kind.

    A few nodes of a kind are each counted at the kind's largest node seen. MANY or more are counted at
    the kind's measured average plus AVG_HEADROOM (when known): in a big lab most routers are far
    lighter than the heaviest one (52 FRR routers averaged 58 MB; the largest FRR node seen was 168)."""
    fp = _footprint() if fp is None else fp
    avg = fp.get("avg") or {}
    count: dict = {}
    for n in lab.nodes.values():
        count[n["kind"]] = count.get(n["kind"], 0) + 1
    total = 0.0
    for kind, k in count.items():
        largest = fp.get(kind, DEFAULT_MB.get(kind, 200))
        if k >= MANY and avg.get(kind):
            total += min(largest, avg[kind] * AVG_HEADROOM) * k
        else:
            total += largest * k
    return round(total)


# ---------------------------------------------------------------- machine sizes (docs/MACHINE_SIZES.md)
# name, VM memory (GB), VM CPUs. vm/up.sh has the same table; a test keeps them equal.
SIZES = [("S", 8, 4), ("M", 16, 8), ("L", 24, 12), ("XL", 48, 24), ("XXL", 64, 32)]
BASE_MB, SPARE_MB = 1536, 512     # what the VM itself uses, and room to spare


def size_for(need_mb: int) -> str:
    """The smallest size whose VM holds a topology of need_mb, with the VM's own use and spare."""
    for name, gb, _ in SIZES:
        if need_mb + BASE_MB + SPARE_MB <= gb * 1024:
            return name
    return SIZES[-1][0]


def lab_size(lab: core.Lab, fp: dict | None = None) -> dict:
    need = estimate_mb(lab, fp)
    return {"size": size_for(need), "need_mb": need}


def vm_size(mem_total_mb: int | None = None) -> str | None:
    """This VM's size: as recorded by the installer (settings.yaml `size`), else read from its memory
    (the largest size it has, allowing for the few hundred MB the kernel keeps)."""
    s = core.settings().get("size")
    if s in {n for n, _, _ in SIZES}:
        return s
    if not mem_total_mb:
        return None
    fit = [n for n, gb, _ in SIZES if gb * 1024 * 0.9 <= mem_total_mb]
    return fit[-1] if fit else "S"


def size_rank(name: str) -> int:
    return [n for n, _, _ in SIZES].index(name)
