"""Compact protocol fields of live packets, for show cards (WORKBOOK_ICD §6.1 "Protocol fields").

A live show card animates real packets on a link. With `detail=pdu` the capture endpoint runs tshark
with `-T ek` and a fixed list of fields (FIELDS), and this module turns each packet into one JSON line:

    {"src": "10.0.10.2", "dst": "224.0.0.5", "proto": "OSPF", "info": "Hello Packet", "egress": true,
     "pdu": {"proto": "OSPF Hello", "fields": [["Router ID", "10.255.0.2"], ...], "tag": ["Router ID", ...]}}

`src`, `dst`, `proto` and `info` are what the summary capture gave (tshark's columns), so a card's
`match:` works as before; `egress` says whether the captured interface sent the frame (its MAC is the
source MAC), which places packets that have no IP address (IS-IS, ARP). `pdu` is a handful of key
fields per message, the same compact form a card's simulated frames carry (`pdu:` in the YAML), not a
full dissection. Protocols without a decoder get no `pdu` and animate as before. Each protocol's summary lives in its
descriptor (labctl/pyite/decoders/<proto>.py, `pdu=`).

tshark is already in the VM (the capture panel uses it); nothing new is installed in the lab images.
"""
from __future__ import annotations

import json
import re
import subprocess

from . import decoders
from .decoders._pdu import MAX_FIELDS, _all, _bit, _hex, _int, _list, _one, _Pdu  # noqa: F401 - shared with the descriptors

# Every field any decoder reads (each protocol's PDU_FIELDS, labctl/pyite/decoders/); tshark prints only
# those present in a packet.
FIELDS = list(dict.fromkeys(["frame.protocols", "eth.src", "ip.src", "ip.dst", "ipv6.src", "ipv6.dst", "_ws.col.Protocol",
                             "_ws.col.Info", *decoders.pdu_fields()]))


def argv(nsenter_pid: int, iface: str, bpf: str = "", decode_as=()) -> list[str]:
    """tshark in the node's network namespace, one JSON document per packet with FIELDS only.
    `decode_as` are tshark -d rules (core.DECODE_AS), so the Info column matches the summary capture's."""
    out = ["nsenter", "-t", str(nsenter_pid), "-n", "tshark", "-l", "-n", "-Q", "-i", iface, "-T", "ek"]
    for d in decode_as:
        out += ["-d", d]
    for f in FIELDS:
        out += ["-e", f]
    if bpf:
        out += ["-f", bpf]
    return out


IFACE_RE = re.compile(r"^[A-Za-z0-9_.@-]{1,32}$")


def iface_mac(nsenter_pid: int, iface: str) -> str:
    """The captured interface's MAC, so each packet can say whether this interface sent it.
    Asked over netlink (`ip link`) inside the node's namespace: /sys stays the VM's own sysfs under
    `nsenter -n`, so reading /sys/class/net there never finds the node's interface (#337)."""
    if not IFACE_RE.match(iface):
        return ""
    try:
        r = subprocess.run(["nsenter", "-t", str(nsenter_pid), "-n", "ip", "-o", "link", "show", "dev", iface],
                           capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return link_mac(r.stdout) if r.returncode == 0 else ""


MAC_RE = re.compile(r"\blink/ether\s+([0-9a-fA-F]{2}(?::[0-9a-fA-F]{2}){5})\b")


def link_mac(ip_link: str) -> str:
    """The MAC in one `ip -o link show` line, lower case; "" when the line has none."""
    m = MAC_RE.search(ip_link)
    return m.group(1).lower() if m else ""


# frame.protocols names, most specific first: the first one present decodes the packet (each descriptor's pdu rank)
DECODERS = decoders.pdu_decoders()


def compact(layers: dict, mac: str = "") -> dict:
    """One packet's `layers` (tshark -T ek -e ...) as the line the browser reads."""
    protos = _one(layers, "frame.protocols").split(":")
    out = {"src": _one(layers, "ip.src") or _one(layers, "ipv6.src") or _one(layers, "eth.src"),
           "dst": _one(layers, "ip.dst") or _one(layers, "ipv6.dst"),
           "proto": _one(layers, "_ws.col.Protocol"), "info": _one(layers, "_ws.col.Info")}
    src_mac = _one(layers, "eth.src").lower()
    if mac and src_mac:
        out["egress"] = src_mac == mac.lower()
    for name, fn in DECODERS:
        if name in protos:
            try:
                pdu = fn(layers)
            except (TypeError, ValueError, KeyError):   # a malformed packet: animate it without fields
                pdu = None
            if pdu:
                out["pdu"] = pdu
            break
    return out


def line(raw: bytes | str, mac: str = "") -> str | None:
    """Turn one line of tshark's -T ek output into one JSON line, or None for the index lines and
    anything that isn't a packet (tshark's own messages)."""
    s = raw.decode("utf-8", "replace") if isinstance(raw, bytes) else raw
    s = s.strip()
    if not s.startswith("{"):
        return None
    try:
        doc = json.loads(s)
    except ValueError:
        return None
    layers = doc.get("layers") if isinstance(doc, dict) else None
    if not isinstance(layers, dict):
        return None
    return json.dumps(compact(layers, mac), separators=(",", ":"))
