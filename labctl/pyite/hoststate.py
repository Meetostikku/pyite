"""Host-state sources for Runs probes and the Runs tab's Live panel (docs/VISUALIZATION_PLAN.md §6b, host-state
view; Gitea #1477). A probe that says `state:` instead of `cmd:` gets a fixed command and its own reader, so a
Linux lab can show what systemd, the cgroups, `ss` and `df` report without writing a parser:

    probes:
      - id: srv1
        label: srv1
        node: srv1
        every: 1
        state:
          units: [cachesvc, pyite-load]      # systemd units: state, memory, CPU time, restarts, OOM kills
          mounts: [/var/log/shop]            # file systems: size, used, use %
          sockets: true                      # TCP sockets by state, UDP sockets; or {ports: [22, 80]} as well
          load: true                         # load average, memory available, processors
          disks: [sdb, sdc]                  # block devices: each disk's tree (md, crypt, LVM, partitions), RAID state

The metrics each source gives (a value is a number unless it says text):

  units    <unit>.active (1 or 0), <unit>.state (text: "active (running)"), <unit>.mem_mib, <unit>.mem_peak_mib,
           <unit>.cpu_s (processor seconds used, a counter: a tile's `rate` of it is the share of one
           processor), <unit>.restarts, <unit>.oom_kills (from the unit's cgroup memory.events, while it runs),
           <unit>.oom_ended (1 when systemd says the unit last ended by the out-of-memory killer)
  mounts   <path>.size_mib, <path>.used_mib, <path>.use_pct
  sockets  tcp.listen, tcp.established, tcp.time_wait, tcp.other, udp.sockets; with ports: tcp.listen.<port> (1 or 0)
  load     load1, mem_avail_mib, cpus
  disks    <disk>.size_mib, <disk>.tree (text: one line per path down the tree, "sdb 1.0 GiB disk → md127 raid1
           1022 MiB → ext4 /srv/data"), <disk>.holders (devices built directly on it), <disk>.mounted (1 when a file
           system anywhere on it is mounted), <disk>.md_state (text: its state as a RAID member, "in_sync", "faulty",
           "spare"), <disk>.md_degraded (missing members of its array), <disk>.md_sync_pct (a resync or recovery
           underway, in %)

A disk is named as the lab names it (/dev/sdb): a storage lab's disks are loop devices that pyite-disks gives these
names (images/linux/pyite-disks), so the source looks the loop device up in /run/pyite-disks/map; elsewhere the name
is the kernel's. lsblk reads the kernel's tree from /sys and the mounts from the node's own mount table (lsblk(8)).

Everything here is pure except `command`, which only builds text from checked names. Sizes are MiB (1,048,576
bytes), as systemd's M and free -m count them.
"""
from __future__ import annotations

import re

UNIT = re.compile(r"[A-Za-z0-9@._:-]{1,64}")
PATH = re.compile(r"/[A-Za-z0-9._/-]{0,127}")
SOURCES = ("units", "mounts", "sockets", "load", "disks")
DISK = re.compile(r"[a-z][a-z0-9]{1,15}")
SHOW = "Id,ActiveState,SubState,Result,MemoryCurrent,CPUUsageNSec,NRestarts,ControlGroup"
MIB = 1024 * 1024


def validate(st, where: str) -> list[str]:
    if not isinstance(st, dict) or not st or any(k not in SOURCES for k in st):
        return [f"{where}: state is a mapping of {', '.join(SOURCES)}"]
    errs = []
    u = st.get("units")
    if u is not None and not (isinstance(u, list) and u and len(u) <= 12 and all(isinstance(x, str) and UNIT.fullmatch(x) for x in u)):
        errs.append(f"{where}: state units is a list of up to 12 systemd unit names")
    m = st.get("mounts")
    if m is not None and not (isinstance(m, list) and m and len(m) <= 12 and all(isinstance(x, str) and PATH.fullmatch(x) and ".." not in x for x in m)):
        errs.append(f"{where}: state mounts is a list of up to 12 absolute paths")
    s = st.get("sockets")
    if s is not None and s is not True:
        ports = s.get("ports") if isinstance(s, dict) else None
        if not (isinstance(ports, list) and ports and all(isinstance(p, int) and not isinstance(p, bool) and 0 < p < 65536 for p in ports)):
            errs.append(f"{where}: state sockets is true, or {{ports: [port numbers]}}")
    if "load" in st and st["load"] is not True:
        errs.append(f"{where}: state load is true (or left out)")
    d = st.get("disks")
    if d is not None and not (isinstance(d, list) and d and len(d) <= 12 and all(isinstance(x, str) and DISK.fullmatch(x) for x in d)):
        errs.append(f"{where}: state disks is a list of up to 12 block device names (sdb, md127)")
    return errs


UNIT_METRICS = ("active", "state", "mem_mib", "mem_peak_mib", "cpu_s", "restarts", "oom_kills", "oom_ended")
DISK_METRICS = ("size_mib", "tree", "holders", "mounted", "md_state", "md_degraded", "md_sync_pct")


def names(st: dict) -> set:
    """Every metric name a probe with these sources can give (for labctl validate)."""
    out = {f"{u}.{m}" for u in st.get("units") or [] for m in UNIT_METRICS}
    out |= {f"{p}.{m}" for p in st.get("mounts") or [] for m in ("size_mib", "used_mib", "use_pct")}
    if st.get("sockets"):
        out |= {"tcp.listen", "tcp.established", "tcp.time_wait", "tcp.other", "udp.sockets"}
        out |= {f"tcp.listen.{p}" for p in (st["sockets"].get("ports") if isinstance(st["sockets"], dict) else None) or []}
    if st.get("load"):
        out |= {"load1", "mem_avail_mib", "cpus"}
    out |= {f"{d}.{m}" for d in st.get("disks") or [] for m in DISK_METRICS}
    return out


def command(st: dict) -> str:
    """One shell command for every source, its sections marked `@@<source>` (the names were checked)."""
    parts = []
    units = [u for u in st.get("units") or [] if UNIT.fullmatch(u)]
    if units:
        names = " ".join(units)
        parts.append(f"echo @@units; systemctl show {names} -p {SHOW} --no-pager 2>/dev/null; "
                     f"for u in {names}; do cg=$(systemctl show -p ControlGroup --value $u 2>/dev/null); "
                     f"[ -n \"$cg\" ] || continue; "   # a unit that isn't running has no cgroup (and / is the root's)
                     f"echo \"@cg $u $(cat /sys/fs/cgroup$cg/memory.peak 2>/dev/null || echo -) "
                     f"$(sed -n 's/^oom_kill //p' /sys/fs/cgroup$cg/memory.events 2>/dev/null | grep . || echo -)\"; done")
    mounts = [m for m in st.get("mounts") or [] if PATH.fullmatch(m) and ".." not in m]
    if mounts:
        parts.append(f"echo @@mounts; df -P -B1 {' '.join(mounts)} 2>/dev/null")
    if st.get("sockets"):
        parts.append("echo @@tcp; ss -Htan 2>/dev/null; echo @@udp; ss -Huan 2>/dev/null")
    if st.get("load"):
        parts.append("echo @@load; cat /proc/loadavg; grep -E '^MemAvailable:' /proc/meminfo; nproc")
    disks = [d for d in st.get("disks") or [] if DISK.fullmatch(d)]
    if disks:
        # per disk: its kernel name (the loop device pyite-disks gave this name, else the name), lsblk's tree as one
        # JSON line, then one @md line per array built on it or on one of its partitions (md(4): /sys/block/mdN/md)
        parts.append("echo @@disks; for d in " + " ".join(disks) + "; do "
                     "k=$(awk -v n=$d '$1==n{print $2}' /run/pyite-disks/map 2>/dev/null); [ -n \"$k\" ] || k=$d; "
                     "echo \"@disk $d $k\"; lsblk -J -b -o NAME,TYPE,SIZE,FSTYPE,MOUNTPOINT /dev/$d 2>/dev/null | tr -d '\\n'; echo; "
                     "for h in /sys/block/$k/holders/md* /sys/block/$k/$k*/holders/md*; do [ -d \"$h/md\" ] || continue; "
                     "m=$(basename \"$(dirname \"$(dirname \"$h\")\")\"); "
                     "echo \"@md $d $(basename $h) $(cat $h/md/degraded 2>/dev/null || echo -) "
                     "$(cat $h/md/dev-$m/state 2>/dev/null | tr ',' '+' | grep . || echo -) "
                     "$(cat $h/md/sync_completed 2>/dev/null | tr -d ' ' | grep . || echo -)\"; done; done")
    return "; ".join(parts) or "true"


def _sections(text: str) -> dict:
    out, cur = {}, None
    for line in (text or "").splitlines():
        if line.startswith("@@"):
            cur = line[2:].strip()
            out[cur] = []
        elif cur:
            out[cur].append(line)
    return out


def _int(x):
    try:
        return int(x)
    except (TypeError, ValueError):
        return None


def _size(b) -> str:
    b = _int(b) or 0
    return f"{b / 1024**3:.1f} GiB" if b >= 1024**3 else f"{round(b / MIB)} MiB"


def _paths(node, top=None, rename=None) -> list[str]:
    """One text line per path from this device down to each leaf of lsblk's tree. rename (kernel name, lab name):
    a partition of a renamed disk gets the name pyite-disks gives its node (loop2p1 of sdd is /dev/sdd1)."""
    name = top or node.get("name", "?")
    if rename and not top and name.startswith(rename[0] + "p") and name[len(rename[0]) + 1:].isdigit():
        name = rename[1] + name[len(rename[0]) + 1:]
    me = " ".join(x for x in (name, _size(node.get("size")), node.get("type") or "") if x)
    leaf = " ".join(x for x in (node.get("fstype"), node.get("mountpoint") or next(iter(node.get("mountpoints") or []), None)) if x)
    me = f"{me} {leaf}" if leaf else me
    kids = node.get("children") or []
    return [me] if not kids else [f"{me} → {p}" for k in kids for p in _paths(k, rename=rename)]


def _mounted(node) -> bool:
    mp = [node.get("mountpoint")] + list(node.get("mountpoints") or [])
    return any(mp) or any(_mounted(k) for k in node.get("children") or [])


def parse(st: dict, text: str) -> dict:
    """The metrics of one sample, from `command`'s output."""
    sec, v = _sections(text), {}
    if st.get("units"):
        blocks, cur = [], {}
        for line in sec.get("units", []):
            if line.startswith("@cg "):
                p = line.split()
                if len(p) >= 4:
                    peak, oom = _int(p[2]), _int(p[3])
                    if peak is not None:
                        v[f"{p[1]}.mem_peak_mib"] = round(peak / MIB, 1)
                    if oom is not None:
                        v[f"{p[1]}.oom_kills"] = oom
                continue
            if not line.strip():
                if cur:
                    blocks.append(cur)
                cur = {}
                continue
            k, _, val = line.partition("=")
            cur[k] = val
        if cur:
            blocks.append(cur)
        for b in blocks:
            name = b.get("Id", "").removesuffix(".service")
            if not name:
                continue
            want = next((u for u in st["units"] if u == name or u == b.get("Id")), name)
            act = b.get("ActiveState", "")
            v[f"{want}.active"] = 1 if act == "active" else 0
            v[f"{want}.state"] = f"{act} ({b.get('SubState', '')})" if b.get("SubState") else act
            mem, cpu = _int(b.get("MemoryCurrent")), _int(b.get("CPUUsageNSec"))
            if mem is not None and mem < 2**63:
                v[f"{want}.mem_mib"] = round(mem / MIB, 1)
            if cpu is not None and cpu < 2**63:
                v[f"{want}.cpu_s"] = round(cpu / 1e9, 3)
            v[f"{want}.oom_ended"] = 1 if b.get("Result") == "oom-kill" else 0
            r = _int(b.get("NRestarts"))
            if r is not None:
                v[f"{want}.restarts"] = r
    if st.get("mounts"):
        for line in sec.get("mounts", [])[1:]:
            p = line.split()
            if len(p) >= 6 and p[-1] in st["mounts"]:
                size, used = _int(p[1]), _int(p[2])
                if size:
                    v[f"{p[-1]}.size_mib"] = round(size / MIB, 1)
                    v[f"{p[-1]}.used_mib"] = round((used or 0) / MIB, 1)
                    v[f"{p[-1]}.use_pct"] = round(100 * (used or 0) / size, 1)
    if st.get("sockets"):
        counts = {"listen": 0, "established": 0, "time_wait": 0, "other": 0}
        ports = (st["sockets"].get("ports") if isinstance(st["sockets"], dict) else None) or []
        open_ports = set()
        for line in sec.get("tcp", []):
            p = line.split()
            if not p:
                continue
            s = {"LISTEN": "listen", "ESTAB": "established", "TIME-WAIT": "time_wait"}.get(p[0], "other")
            counts[s] += 1
            if s == "listen" and len(p) >= 4:
                port = _int(p[3].rpartition(":")[2])
                if port:
                    open_ports.add(port)
        for k, n in counts.items():
            v[f"tcp.{k}"] = n
        v["udp.sockets"] = sum(1 for line in sec.get("udp", []) if line.strip())
        for port in ports:
            v[f"tcp.listen.{port}"] = 1 if port in open_ports else 0
    if st.get("load"):
        lines = sec.get("load", [])
        if lines:
            try:
                v["load1"] = float(lines[0].split()[0])
            except (IndexError, ValueError):
                pass
        for line in lines[1:]:
            if line.startswith("MemAvailable:"):
                kb = _int(line.split()[1]) if len(line.split()) > 1 else None
                if kb is not None:
                    v["mem_avail_mib"] = round(kb * 1024 / MIB, 1)
            elif line.strip().isdigit():
                v["cpus"] = int(line.strip())
    if st.get("disks"):
        import json
        cur = kname = None
        for line in sec.get("disks", []):
            if line.startswith("@disk "):
                p = line.split()
                cur = p[1] if len(p) >= 2 and p[1] in st["disks"] else None
                kname = p[2] if cur and len(p) >= 3 else None
            elif line.startswith("@md ") and cur:
                p = line.split()
                if len(p) >= 6 and p[1] == cur:
                    deg = _int(p[3])
                    if deg is not None:
                        v[f"{cur}.md_degraded"] = max(deg, v.get(f"{cur}.md_degraded", 0))
                    if p[4] != "-":
                        v[f"{cur}.md_state"] = p[4].replace("+", ",")
                    done, _, total = p[5].partition("/")
                    if _int(done) is not None and _int(total):
                        v[f"{cur}.md_sync_pct"] = round(100 * _int(done) / _int(total), 1)
            elif cur and line.startswith("{"):
                try:
                    devs = json.loads(line).get("blockdevices") or []
                except ValueError:
                    continue
                if devs:
                    top = devs[0]
                    v[f"{cur}.size_mib"] = round((_int(top.get("size")) or 0) / MIB, 1)
                    v[f"{cur}.tree"] = "\n".join(_paths(top, top=cur, rename=(kname, cur) if kname and kname != cur else None))
                    v[f"{cur}.holders"] = len(top.get("children") or [])
                    v[f"{cur}.mounted"] = 1 if _mounted(top) else 0
    return v
