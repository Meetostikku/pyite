"""Simulated Wi-Fi radios (mac80211_hwsim) for wireless labs (ADR-0018, docs/LAB_FORMAT.md "Radios").

A node's `radios:` (the .clab.yml label `pyite-radios`) lists the wireless interfaces it gets, such as
`[wlan0]` or `[mon0]`. After the deploy, post_deploy calls setup(): every radio of the lab is created in the
network namespace of its first radio node, so the radios form one hwsim group (they hear each other and no other lab's
radios, even on the same channel: mac80211_hwsim delivers frames only between radios made in the same
namespace). Each radio is then moved into its node, where its interface is made with the declared name:
`wlanN` a station (down; hostapd turns it into an AP), `monN` a monitor (up, on channel 6). Nothing is left
behind: radios made outside the VM's own namespace die with the namespace they are in (the kernel destroys
them when a node goes, it never hands them back).

The netlink part runs in a child process (`python3 -I radios.py setup`, the plan on stdin), so labctl's own
process never changes namespace. It needs only the standard library, root and the kernel module; no `iw`.
"""
from __future__ import annotations

import errno
import hashlib
import json
import os
import re
import socket
import struct
import subprocess
import sys
import time
from pathlib import Path

LABEL = "pyite-radios"
INIT_TARGET = "/pyite-radios.sh"          # a node's radio start script (its `radio_init:`), run once its radios are in
INIT_LOG = "/var/log/pyite-radios.log"
INIT_TIMEOUT = 60
MODULE = "mac80211_hwsim"
MODULE_ARGS = ["radios=0"]                # never a default radio in the VM's own namespace
MON_FREQ = 2437                           # channel 6, where a monitor radio starts
NAME_RE = re.compile(r"(wlan|mon)[0-9]{1,3}")
DEBUGFS = Path("/sys/kernel/debug/ieee80211")   # every wiphy of every namespace (debugfs is not namespaced)

# ---------------------------------------------------------------- the plan (pure: unit-tested without a kernel)


def parse_label(value) -> list[str]:
    """The interface names of a `pyite-radios` label or a `radios:` field: a list, a space-separated string,
    or a count N (wlan0 .. wlanN-1)."""
    if value is None or value == "":
        return []
    if isinstance(value, bool):
        raise ValueError("radios: give a list of interface names (wlan0, mon0) or a count")
    if isinstance(value, int):
        return [f"wlan{i}" for i in range(value)]
    if isinstance(value, str):
        value = value.strip()
        if value.isdigit():
            return [f"wlan{i}" for i in range(int(value))]
        return value.replace(",", " ").split()
    if isinstance(value, (list, tuple)):
        return [str(v) for v in value]
    raise ValueError("radios: give a list of interface names (wlan0, mon0) or a count")


def label_value(names: list[str]) -> str:
    return " ".join(names)


def errors(nodes: dict) -> list[str]:
    """Validation of every node's `radios:` (lab.yaml-shaped node specs)."""
    errs = []
    for n, spec in nodes.items():
        try:
            names = parse_label(spec.get("radios"))
        except ValueError as e:
            errs.append(f"node {n}: {e}")
            continue
        if spec.get("radio_init") and not names:
            errs.append(f"node {n}: radio_init without radios")
        if not names:
            continue
        if spec.get("kind") != "host":
            errs.append(f"node {n}: radios are for host nodes (pyite/host, pyite/linux), not {spec.get('kind')}")
        bad = [x for x in names if not NAME_RE.fullmatch(x)]
        if bad:
            errs.append(f"node {n}: radio names {', '.join(bad)} must be wlanN or monN")
        if len(set(names)) != len(names):
            errs.append(f"node {n}: a radio name is listed twice")
        if len(names) > 8:
            errs.append(f"node {n}: at most 8 radios on a node")
    return errs


def radio_nodes(nodes: dict) -> dict[str, list[str]]:
    """node -> its radio interface names, in the lab's node order, for nodes that have any."""
    out = {}
    for n, spec in nodes.items():
        try:
            names = parse_label(spec.get("radios"))
        except ValueError:
            names = []
        if names:
            out[n] = names
    return out


def lab_mac(clab_name: str, node_no: int, radio_no: int, salt: int = 0) -> str:
    """02:<3 bytes from the lab's containerlab name>:<node number>:<radio number>: locally administered,
    the same each time this lab starts, different for another copy of the lab (another prefix)."""
    h = hashlib.sha1(f"{clab_name}/{salt}".encode()).digest()
    return ":".join(f"{b:02x}" for b in (0x02, h[0], h[1], h[2], node_no & 0xff, radio_no & 0xff))


def remac(mac: str, salt: int) -> str:
    """Another address for a radio whose address is taken: bytes 2-4 rehashed, node and radio numbers kept."""
    b = bytes.fromhex(mac.replace(":", ""))
    h = hashlib.sha1(b + bytes([salt])).digest()
    return ":".join(f"{x:02x}" for x in (b[0], h[0], h[1], h[2], b[4], b[5]))


def phy_name(container: str, radio_no: int) -> str:
    """A wiphy name unique on the machine (names are global across namespaces), at most 64 characters."""
    name = f"{container}-{radio_no}"
    if len(name) > 64:
        name = f"{container[:48]}-{hashlib.sha1(container.encode()).hexdigest()[:8]}-{radio_no}"
    return name


def plan(clab_name: str, nodes: dict, container, pids: dict[str, int]) -> list[dict]:
    """One entry per radio: node, pid, ifname, phy, mac, monitor. `container(node)` names its container."""
    out = []
    for node_no, (n, names) in enumerate(radio_nodes(nodes).items(), start=1):
        for i, ifname in enumerate(names):
            out.append({"node": n, "pid": pids[n], "ifname": ifname, "phy": phy_name(container(n), i),
                        "mac": lab_mac(clab_name, node_no, i), "monitor": ifname.startswith("mon")})
    return out


# ---------------------------------------------------------------- netlink (stdlib only)

NETLINK_GENERIC = 16
NLM_F_REQUEST, NLM_F_ACK, NLM_F_DUMP = 0x1, 0x4, 0x300
NLMSG_ERROR, NLMSG_DONE = 2, 3
GENL_ID_CTRL, CTRL_CMD_GETFAMILY, CTRL_ATTR_FAMILY_ID, CTRL_ATTR_FAMILY_NAME = 0x10, 3, 1, 2
NLA_F_NESTED = 0x8000

# include/uapi/linux/... mac80211_hwsim.h (drivers/net/wireless/virtual/mac80211_hwsim.h)
HWSIM_CMD_NEW_RADIO, HWSIM_CMD_DEL_RADIO = 4, 5
HWSIM_ATTR_RADIO_NAME, HWSIM_ATTR_NO_VIF, HWSIM_ATTR_PERM_ADDR = 17, 18, 22
# include/uapi/linux/nl80211.h
NL80211_CMD_GET_WIPHY, NL80211_CMD_SET_WIPHY, NL80211_CMD_NEW_INTERFACE, NL80211_CMD_SET_WIPHY_NETNS = 1, 2, 7, 49
NL80211_ATTR_WIPHY, NL80211_ATTR_WIPHY_NAME, NL80211_ATTR_IFINDEX, NL80211_ATTR_IFNAME = 1, 2, 3, 4
NL80211_ATTR_IFTYPE, NL80211_ATTR_MNTR_FLAGS, NL80211_ATTR_WIPHY_FREQ, NL80211_ATTR_PID = 5, 23, 38, 82
NL80211_IFTYPE_STATION, NL80211_IFTYPE_MONITOR = 2, 6
NL80211_MNTR_FLAG_CONTROL, NL80211_MNTR_FLAG_OTHER_BSS = 3, 4


def nla(t: int, data: bytes) -> bytes:
    n = 4 + len(data)
    return struct.pack("HH", n, t) + data + b"\0" * ((4 - n % 4) % 4)


def nla_u32(t: int, v: int) -> bytes:
    return nla(t, struct.pack("I", v))


def nla_str(t: int, s: str) -> bytes:
    return nla(t, s.encode() + b"\0")


def parse_attrs(buf: bytes, off: int = 0) -> dict[int, bytes]:
    out = {}
    while off + 4 <= len(buf):
        n, t = struct.unpack_from("HH", buf, off)
        if n < 4:
            break
        out[t & ~NLA_F_NESTED & 0x7fff] = buf[off + 4: off + n]
        off += (n + 3) & ~3
    return out


def messages(buf: bytes):
    """(type, flags, seq, payload) of each netlink message in one receive buffer."""
    off = 0
    while off + 16 <= len(buf):
        n, typ, flags, seq, _ = struct.unpack_from("IHHII", buf, off)
        if n < 16:
            break
        yield typ, flags, seq, buf[off + 16: off + n]
        off += (n + 3) & ~3


class NetlinkError(OSError):
    pass


class Genl:
    """One generic-netlink socket, in the namespace the process is in when it is made."""

    def __init__(self):
        self.s = socket.socket(socket.AF_NETLINK, socket.SOCK_RAW, NETLINK_GENERIC)
        self.s.bind((0, 0))
        self.s.settimeout(10)
        self.seq = 0

    def close(self):
        self.s.close()

    def request(self, fam: int, cmd: int, attrs: bytes = b"", dump: bool = False) -> tuple[int, list[bytes]]:
        """Send one request; returns (the ack's error value, the attribute payloads of the replies)."""
        self.seq += 1
        body = struct.pack("BBH", cmd, 1, 0) + attrs
        flags = NLM_F_REQUEST | NLM_F_ACK | (NLM_F_DUMP if dump else 0)
        self.s.send(struct.pack("IHHII", 16 + len(body), fam, flags, self.seq, 0) + body)
        replies = []
        while True:
            for typ, _, seq, p in messages(self.s.recv(1 << 16)):
                if seq != self.seq:
                    continue
                if typ == NLMSG_ERROR:
                    err = struct.unpack_from("i", p)[0]
                    if err < 0 or not dump:
                        return err, replies
                elif typ == NLMSG_DONE:
                    return 0, replies
                else:
                    replies.append(p[4:])

    def family(self, name: str) -> int:
        err, rep = self.request(GENL_ID_CTRL, CTRL_CMD_GETFAMILY, nla_str(CTRL_ATTR_FAMILY_NAME, name))
        for p in rep:
            a = parse_attrs(p)
            if CTRL_ATTR_FAMILY_ID in a:
                return struct.unpack("H", a[CTRL_ATTR_FAMILY_ID][:2])[0]
        raise NetlinkError(errno.ENOENT, f"no generic netlink family {name} (is {MODULE} loaded?)")


def _check(err: int, what: str) -> int:
    if err < 0:
        raise NetlinkError(-err, f"{what}: {os.strerror(-err)}")
    return err


def new_radio(g: Genl, hwsim: int, phy: str, mac: str | None) -> int:
    a = nla_str(HWSIM_ATTR_RADIO_NAME, phy) + nla(HWSIM_ATTR_NO_VIF, b"")
    if mac:
        a += nla(HWSIM_ATTR_PERM_ADDR, bytes.fromhex(mac.replace(":", "")))
    err, _ = g.request(hwsim, HWSIM_CMD_NEW_RADIO, a)
    return _check(err, f"new radio {phy}")


def del_radio(g: Genl, hwsim: int, phy: str) -> int:
    err, _ = g.request(hwsim, HWSIM_CMD_DEL_RADIO, nla_str(HWSIM_ATTR_RADIO_NAME, phy))
    return err


def wiphys(g: Genl, nl80211: int) -> dict[str, int]:
    """name -> wiphy index of the wiphys in this namespace."""
    err, rep = g.request(nl80211, NL80211_CMD_GET_WIPHY, dump=True)
    _check(err, "list wiphys")
    out = {}
    for p in rep:
        a = parse_attrs(p)
        if NL80211_ATTR_WIPHY in a and NL80211_ATTR_WIPHY_NAME in a:
            out[a[NL80211_ATTR_WIPHY_NAME].rstrip(b"\0").decode()] = struct.unpack("I", a[NL80211_ATTR_WIPHY][:4])[0]
    return out


def move(g: Genl, nl80211: int, wiphy: int, pid: int) -> None:
    err, _ = g.request(nl80211, NL80211_CMD_SET_WIPHY_NETNS, nla_u32(NL80211_ATTR_WIPHY, wiphy) + nla_u32(NL80211_ATTR_PID, pid))
    _check(err, f"move wiphy {wiphy} to pid {pid}")


def new_interface(g: Genl, nl80211: int, wiphy: int, ifname: str, monitor: bool) -> None:
    a = nla_u32(NL80211_ATTR_WIPHY, wiphy) + nla_str(NL80211_ATTR_IFNAME, ifname)
    a += nla_u32(NL80211_ATTR_IFTYPE, NL80211_IFTYPE_MONITOR if monitor else NL80211_IFTYPE_STATION)
    if monitor:
        a += nla(NL80211_ATTR_MNTR_FLAGS | NLA_F_NESTED, nla(NL80211_MNTR_FLAG_OTHER_BSS, b"") + nla(NL80211_MNTR_FLAG_CONTROL, b""))
    err, _ = g.request(nl80211, NL80211_CMD_NEW_INTERFACE, a)
    _check(err, f"new interface {ifname}")


def set_freq(g: Genl, nl80211: int, ifindex: int, mhz: int) -> None:
    err, _ = g.request(nl80211, NL80211_CMD_SET_WIPHY, nla_u32(NL80211_ATTR_IFINDEX, ifindex) + nla_u32(NL80211_ATTR_WIPHY_FREQ, mhz))
    _check(err, f"set frequency {mhz}")


# ---------------------------------------------------------------- the child process: create, move, name


def _enter(pid: int) -> None:
    with open(f"/proc/{pid}/ns/net") as f:
        os.setns(f.fileno(), os.CLONE_NEWNET)


def child_setup(entries: list[dict], freq: int = MON_FREQ) -> list[dict]:
    """In the first radio node's namespace: create every radio of the lab, move each other node's radios to
    it, then make each interface in its node. The radios' group is the namespace they were made in, and the
    kernel reuses a group number once its namespace is gone, so they are made in a namespace that lives as long
    as the lab (a namespace of labctl's own, gone when this process ends, let the next lab's radios share the
    group: measured)."""
    home = entries[0]["pid"]
    _enter(home)
    g = Genl()
    hwsim, nl80211 = g.family("MAC80211_HWSIM"), g.family("nl80211")
    for e in entries:
        for salt in range(4):   # a MAC another lab's radio already has: another one (the kernel keeps them unique)
            try:
                new_radio(g, hwsim, e["phy"], e["mac"])
                break
            except NetlinkError as err:
                if err.errno != errno.EEXIST or salt == 3 or e["phy"] in wiphys(g, nl80211):
                    raise
                e["mac"] = remac(e["mac"], salt)
    idx = wiphys(g, nl80211)
    for e in entries:
        e["wiphy"] = idx[e["phy"]]
        if e["pid"] != home:
            move(g, nl80211, e["wiphy"], e["pid"])
    g.close()
    for e in entries:
        _enter(e["pid"])
        g = Genl()
        nl = g.family("nl80211")
        new_interface(g, nl, e["wiphy"], e["ifname"], e["monitor"])
        if e["monitor"]:
            subprocess.run(["ip", "link", "set", e["ifname"], "up"], check=True, timeout=10)
            set_freq(g, nl, socket.if_nametoindex(e["ifname"]), freq)
        g.close()
    return entries


def child_delete(entries: list[dict]) -> list[str]:
    """Delete the lab's radios, wherever in its nodes they are (a retried setup starts clean)."""
    gone, todo = [], [e["phy"] for e in entries]
    for p in dict.fromkeys(e["pid"] for e in entries):
        try:
            _enter(p)
        except OSError:
            continue
        g = Genl()
        try:
            fam = g.family("MAC80211_HWSIM")
            for phy in list(todo):
                if del_radio(g, fam, phy) == 0:
                    gone.append(phy)
                    todo.remove(phy)
        finally:
            g.close()
    return gone


def _main(argv: list[str]) -> int:
    req = json.loads(sys.stdin.read() or "{}")
    try:
        if argv[:1] == ["setup"]:
            out = {"ok": True, "radios": child_setup(req["radios"], req.get("freq", MON_FREQ))}
        elif argv[:1] == ["delete"]:
            out = {"ok": True, "deleted": child_delete(req["radios"])}
        else:
            out = {"ok": False, "error": "use setup or delete"}
    except (OSError, KeyError, subprocess.SubprocessError) as e:
        out = {"ok": False, "error": str(e)}
    print(json.dumps(out))
    return 0 if out["ok"] else 1


# ---------------------------------------------------------------- labctl side


def _child(cmd: str, entries: list[dict], timeout: int = 60) -> dict:
    r = subprocess.run([sys.executable, "-I", str(Path(__file__).resolve()), cmd], input=json.dumps({"radios": entries}),
                       capture_output=True, text=True, timeout=timeout)
    try:
        return json.loads(r.stdout.strip().splitlines()[-1])
    except (ValueError, IndexError):
        return {"ok": False, "error": (r.stderr or r.stdout).strip()[-500:] or f"exit {r.returncode}"}


def leftover(prefix: str, debugfs: Path = DEBUGFS) -> list[str]:
    """Radios (wiphy names) still on the machine whose names start with prefix, from debugfs (every namespace);
    [] when debugfs isn't readable."""
    try:
        return sorted(d.name for d in debugfs.iterdir() if d.name.startswith(prefix))
    except OSError:
        return []


def setup(lab) -> str:
    """Create the lab's radios and hand them to its nodes, then run each node's radio start script.
    Returns notes for the deploy output ("" when the lab has no radios)."""
    from . import core
    want = radio_nodes(lab.nodes)
    if not want:
        return ""
    pids = {n: core.pid(lab, n) for n in want}
    entries = plan(lab.clab_name, lab.nodes, lab.container, pids)
    r = _child("setup", entries)
    if not r.get("ok"):   # radios already moved before the failure: removed, so a retry makes one group again
        _child("delete", entries)
        raise core.LabError(f"{lab.id}: could not create its Wi-Fi radios: {r.get('error')}")
    notes = []
    for n in want:
        if lab.nodes[n].get("radio_init"):
            c = lab.container(n)
            try:
                p = core.sh(["docker", "exec", c, "sh", "-c", f"sh {INIT_TARGET} > {INIT_LOG} 2>&1"],
                            timeout=INIT_TIMEOUT + 5)
                if p.returncode:
                    notes.append(f"{n}: {INIT_TARGET} exited {p.returncode} (see {INIT_LOG} in the node)")
            except subprocess.TimeoutExpired:
                notes.append(f"{n}: {INIT_TARGET} took more than {INIT_TIMEOUT} s")
    return "\n".join(notes)


def after_destroy(lab, wait: float = 5.0) -> str:
    """Check that none of the lab's radios is left (the kernel removes them as the nodes' namespaces go,
    a moment after the containers). A note when some are."""
    from . import core
    want = radio_nodes(getattr(lab, "nodes", None) or {})   # post_destroy also runs for labs it knows little of
    if not want:
        return ""
    mine = {e["phy"] for e in plan(lab.clab_name, lab.nodes, lab.container, {n: 0 for n in want})}
    deadline = time.time() + wait
    left = [p for p in leftover(f"{core.PREFIX}-{lab.clab_name}-") if p in mine]
    while left and time.time() < deadline:
        time.sleep(0.5)
        left = [p for p in leftover(f"{core.PREFIX}-{lab.clab_name}-") if p in mine]
    return f"\n{core.STOP_NOTE}Wi-Fi radios still on the machine after the stop: {', '.join(left)}" if left else ""


if __name__ == "__main__":
    sys.exit(_main(sys.argv[1:]))
