"""How much of the VM PYITE is using: memory, CPU and disk, per running lab and node.

A background sampler runs while someone is looking (it stops a minute after the last request):
/proc for the VM's totals, and each container's cgroup for its memory and CPU. (`docker stats`
reports 0 for SR Linux containers, and takes 2.5 s a call.) Each image's largest measured memory is kept in
.run/footprint.json, so a lab's memory can be estimated before it starts. Better still, a lab test run
(scripts/test-labs.py) records each lab's measured peak in labs/_sizes/<lab id>.json, a committed file per lab,
and the estimate uses that when there is one (Gitea #1488)."""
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
              "netbox": 600, "netbox-db": 120, "netbox-cache": 20,   # measured in the sot-nb series (#1040)
              "opensearch": 1130, "opensearch-dashboards": 345,   # trial T11 (Dec 24): RSS after 10 min, Dashboards' start peak
              "vm": 900}   # a 1 GiB guest: QEMU's resident memory with KVM (ADR-0019); TCG uses more, the meter learns it
# first guesses (MB) for images a host node can set (`image:`): the largest node of each seen in lab test runs
# on 2026-12-23 (#1488), sampled every 3 s. The meter learns better numbers on each machine.
DEFAULT_IMAGE_MB = {"pyite/linux:latest": 232, "pyite/linux-el:latest": 583, "pyite/webapp:latest": 272, "pyite/sse:latest": 300,
                    "pyite/docker:latest": 229, "pyite/kube:latest": 579, "pyite/voip:latest": 50,
                    "pyite/auto:latest": 131,
                    "pyite/otel:latest": 220,   # obs-tracing trial, Dec 24: the obs node (Collector, Jaeger, Prometheus)
                    "pyite/ident:latest": 420, "pyite/keycloak:latest": 740,   # Identity labs on the Mac, Dec 25: a Samba DC 416, Keycloak 734
                    # the largest node of each in the Dec 25 sizes run of the five new areas on the Mac (FOOTPRINT lines in
                    # ci/dispatch-logs/20261225-032145-build-sizes-new-areas/, rounded up to 10): before these, kube-images
                    # fell back to 200 and frr-snmp to frr's 120; netbox and netbox-db had only their kinds' guesses
                    "pyite/kube-images:latest": 30,     # mac-ms0iv-33.log: 27
                    "pyite/frr-snmp:latest": 70,        # mac-ms2wa-40.log: 61
                    "pyite/netbox:latest": 480,         # mac-ms1lb-15.log: 478 (kind netbox's guess was 600)
                    "pyite/netbox-db:latest": 120,      # mac-ms1lb-15.log: 115
                    # ci/dispatch-logs/20261225-032313-build-sizes-new-areas/mac-ms0my-1.log, hardening-selinux-guest: 636 (a
                    # 1 GiB guest under KVM); kind vm's 900 stays the guess for other guests
                    "pyite/vmguest:latest": 640}
# footprint.json once kept one number per kind. Kind host's mixes every image a host node can run (pyite/linux,
# voip, kube...): 7392 MB, so it is not used. Other kinds' old numbers stand for nodes on the kind's own image.
LEGACY_MIXED = {"host"}
FOOTPRINT = core.RUN_DIR / "footprint.json"
SIZES_DIR = core.LABS_DIR / "_sizes"    # a lab test run's measured peak, one committed file per lab (#1488)
RERECORD = 0.10                         # a new peak is written when it differs from the recorded one by more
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

    ncpu = os.cpu_count() or 1
    labs, services = measure()
    learn(labs)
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


def measure(only: set[str] | None = None) -> tuple[dict, float]:
    """Each running lab's memory and CPU now, per node (with its kind and image), and the memory of the
    containers that aren't lab nodes (edgeshark and the like). only: just these containerlab labs."""
    ps = core.sh(["docker", "ps", "--no-trunc", "--format",
                  '{{.ID}}\t{{.Names}}\t{{.Label "nf-kind"}}\t{{.Label "containerlab"}}\t{{.Image}}'])
    labs: dict[str, dict] = {}
    services = 0.0
    seen = set()
    for line in ps.stdout.splitlines():
        cid, name, kind, lab, image = (line.split("\t") + ["", "", "", ""])[:5]
        if only is not None and lab not in only:
            continue
        seen.add(cid)
        c_mem, c_cpu = _cgroup(cid)
        c_cpu = c_cpu or 0.0
        if not lab or not name.startswith(PREFIX + lab + "-"):
            services += c_mem                               # edgeshark and anything else
            continue
        node = name[len(PREFIX + lab + "-"):]
        netns = node.endswith("-netns")
        node = node[:-6] if netns else node                 # SR Linux's namespace holder is part of its node
        L = labs.setdefault(lab, {"id": lab, "mem_mb": 0.0, "cpu": 0.0, "nodes": {}})
        n = L["nodes"].setdefault(node, {"node": node, "kind": kind, "image": "", "mem_mb": 0.0, "cpu": 0.0})
        n["mem_mb"] += c_mem
        n["cpu"] += c_cpu
        if kind and not n["kind"]:
            n["kind"] = kind
        if image and not netns:
            n["image"] = image
        L["mem_mb"] += c_mem
        L["cpu"] += c_cpu
    if only is None:
        for cid in set(_prev_usage) - seen:
            del _prev_usage[cid]
    return labs, services


def learn(labs: dict) -> None:
    """Keep each image's largest node seen, and its average where many of its nodes run at once (big labs are
    estimated from that), in footprint.json. Keyed by image, not kind: one kind (host) runs many images."""
    fp = _footprint()
    largest, avg = fp.setdefault("image", {}), fp.setdefault("image_avg", {})
    changed = False
    per_image: dict = {}
    for L in labs.values():
        for n in L["nodes"].values():
            img = n.get("image")
            if not img:
                continue
            if n["mem_mb"] > largest.get(img, 0):
                largest[img] = round(n["mem_mb"])
                changed = True
            per_image.setdefault(img, []).append(n["mem_mb"])
    for img, mems in per_image.items():
        if len(mems) >= MANY and sum(mems) / len(mems) > avg.get(img, 0):
            avg[img] = round(sum(mems) / len(mems))
            changed = True
    if changed:
        try:
            FOOTPRINT.write_text(json.dumps(fp, indent=1))
        except OSError:
            pass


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


def node_image(spec: dict) -> str:
    """The image a lab node runs: its own `image:`, else its kind's (images.yaml)."""
    if spec.get("image"):
        return str(spec["image"])
    try:
        return str((core.kinds().get(spec.get("kind")) or {}).get("image") or "")
    except (OSError, KeyError, TypeError):
        return ""


def _node_mb(kind: str, image: str, fp: dict, many: bool) -> float:
    """One node's memory: its image's measured largest (or, for many of them, average +30%), else the old
    per-kind number when the node runs its kind's own image, else a first guess."""
    largest = (fp.get("image") or {}).get(image)
    if largest is None and kind not in LEGACY_MIXED and image == node_image({"kind": kind}):
        largest = fp.get(kind)
    if largest is None:
        largest = DEFAULT_IMAGE_MB.get(image) or DEFAULT_MB.get(kind, DEFAULT_MB.get(core.family(kind), 200))
    avg = (fp.get("image_avg") or {}).get(image)
    if avg is None and kind not in LEGACY_MIXED and image == node_image({"kind": kind}):
        avg = (fp.get("avg") or {}).get(kind)
    if many and avg:
        return min(largest, avg * AVG_HEADROOM)
    return largest


def nodes_estimate_mb(lab: core.Lab, fp: dict | None = None) -> int:
    """Memory the lab's topology needs, from measured footprints (or first guesses) per image.

    A few nodes of an image are each counted at the image's largest node seen. MANY or more are counted at
    the image's measured average plus AVG_HEADROOM (when known): in a big lab most routers are far
    lighter than the heaviest one (52 FRR routers averaged 58 MB; the largest FRR node seen was 168)."""
    fp = _footprint() if fp is None else fp
    count: dict = {}
    for n in lab.nodes.values():
        key = (n.get("kind", "frr"), node_image(n))
        count[key] = count.get(key, 0) + 1
    return round(sum(_node_mb(kind, img, fp, k >= MANY) * k for (kind, img), k in count.items()))


_SIZES: tuple = (None, {})


def measured() -> dict:
    """Every lab's recorded peak, {lab id: {"peak_mb": ..., ...}}, from labs/_sizes/ (read again when it changes)."""
    global _SIZES
    try:
        m = (str(SIZES_DIR), SIZES_DIR.stat().st_mtime_ns)
    except OSError:
        return {}
    if _SIZES[0] != m:
        out = {}
        for f in SIZES_DIR.glob("*.json"):
            try:
                d = json.loads(f.read_text())
            except (OSError, ValueError):
                continue
            if isinstance(d, dict) and isinstance(d.get("peak_mb"), (int, float)):
                out[f.stem] = d
        _SIZES = (m, out)
    return _SIZES[1]


def measured_mb(lab) -> int | None:
    rec = measured().get(getattr(lab, "id", None))
    return int(rec["peak_mb"]) if rec else None


def estimate_mb(lab: core.Lab, fp: dict | None = None) -> int:
    """Memory the lab needs: its measured peak from a lab test run when one is recorded (labs/_sizes/),
    else the estimate from its nodes' images (nodes_estimate_mb)."""
    m = measured_mb(lab)
    return m if m is not None else nodes_estimate_mb(lab, fp)


def record(lab_id: str, peak_mb: float, nodes: int, vm: str | None = None) -> bool:
    """Write a lab's measured peak to labs/_sizes/<lab id>.json, when it has none yet or the new peak differs
    from the recorded one by more than RERECORD: a re-run that measures about the same leaves the file alone,
    so CI runs don't churn the files. Returns whether it wrote."""
    old = measured().get(lab_id)
    peak = round(peak_mb)
    if old and abs(peak - old["peak_mb"]) <= RERECORD * max(old["peak_mb"], 1):
        return False
    rec = {"peak_mb": peak, "nodes": nodes, "measured": time.strftime("%Y-%m-%d"), "size": size_for(peak)}
    if vm:
        rec["vm"] = vm
    try:
        SIZES_DIR.mkdir(exist_ok=True)
        tmp = SIZES_DIR / f".{lab_id}.tmp"
        tmp.write_text(json.dumps(rec) + "\n")
        tmp.replace(SIZES_DIR / f"{lab_id}.json")
    except OSError:
        return False
    return True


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
    m = measured_mb(lab)
    need = m if m is not None else nodes_estimate_mb(lab, fp)
    return {"size": size_for(need), "need_mb": need, "measured": m is not None}


def size_lint(lab, fp: dict | None = None) -> list[str]:
    """`labctl validate` warns when a lab needs more than size S, the smallest machine PYITE supports."""
    if not lab.nodes:
        return []
    sz = lab_size(lab, fp)
    if sz["size"] == SIZES[0][0]:
        return []
    how = "measured in a lab test run" if sz["measured"] else "estimated from its images"
    return [f"needs size {sz['size']}: about {sz['need_mb'] / 1024:.1f} GB of nodes ({how}), more than size "
            f"{SIZES[0][0]} ({SIZES[0][1]} GB, less the VM's own {(BASE_MB + SPARE_MB) / 1024:.0f} GB) holds"]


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
