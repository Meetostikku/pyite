"""Flow export: NetFlow v5, NetFlow v9 (RFC 3954) and IPFIX (RFC 7011), with their template and data sets,
from an exporter to a collector on UDP 2055 (NetFlow, by convention) or 4739 (IPFIX, IANA) (#1457 #1458).

A one-way bulk stream: no ladder. The recorder keeps it in a ring of its own (ring="bulk",
history.BULK_FILTER, #1482), and streams.py turns it into counters and per-exporter charts.
tshark calls all three "cflow".
"""
from __future__ import annotations

from ._base import Descriptor, Stream
from ._ladder import _1, _int
from ._pdu import _all, _int as _pint, _one, _Pdu

PROTO = {1: "ICMP", 6: "TCP", 17: "UDP", 47: "GRE", 50: "ESP", 58: "ICMPv6", 89: "OSPF", 132: "SCTP"}
VERSIONS = {5: "NetFlow v5", 9: "NetFlow v9", 10: "IPFIX"}


# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ["cflow.version", "cflow.count", "cflow.len", "cflow.sequence", "cflow.source_id", "cflow.od_id",
              "cflow.flowset_id", "cflow.template_id", "cflow.template_field_count", "cflow.srcaddr", "cflow.dstaddr",
              "cflow.srcport", "cflow.dstport", "cflow.protocol", "cflow.octets", "cflow.packets"]


def _flow(src, dst, proto, sport, dport) -> str:
    p = PROTO.get(_pint(proto), proto)
    if p in ("ICMP", "ICMPv6"):
        t = _pint(dport) or 0     # exporters put ICMP's type * 256 + code in the destination port
        return f"{src} → {dst} {p} type {t >> 8} code {t & 0xFF}"
    return f"{src}:{sport} → {dst}:{dport} {p}"


def pdu_ipfix(L: dict) -> dict | None:
    v = _pint(_one(L, "cflow.version"))
    p = _Pdu(VERSIONS.get(v, f"cflow v{v}") + (" export" if v == 5 else " message"))
    tids = _all(L, "cflow.template_id")
    src = _all(L, "cflow.srcaddr")
    p.add("Data records", len(src), tag=True)
    if tids:
        p.add("Templates", ", ".join(tids), tag=True)
    p.add("Sequence", _one(L, "cflow.sequence"), tag=True)
    dom = _one(L, "cflow.od_id") or _one(L, "cflow.source_id")
    p.add("Observation domain" if v == 10 else "Source ID", dom if v != 5 else "")
    if src:
        p.add("First flow", _flow(src[0], (_all(L, "cflow.dstaddr") or ["?"])[0], (_all(L, "cflow.protocol") or [""])[0],
                                  (_all(L, "cflow.srcport") or [""])[0], (_all(L, "cflow.dstport") or [""])[0]), tag=True)
        octs = _all(L, "cflow.octets")
        if octs:
            p.add("First flow bytes", octs[0])
    return p.out()


# ---------------------------------------------------------------- stream (streams.py)
STREAM_FIELDS = ["frame.len", "ip.src", "ipv6.src", "udp.srcport", *PDU_FIELDS]


def record(r) -> list[dict]:
    """One record per export packet, with its flows: the counters are over packets, records and templates."""
    v = _int(_1(r, "cflow.version"))
    if v is None:
        return []
    srcs, dsts = r.get("cflow.srcaddr") or [], r.get("cflow.dstaddr") or []
    protos, sps, dps = r.get("cflow.protocol") or [], r.get("cflow.srcport") or [], r.get("cflow.dstport") or []
    octs, pkts = r.get("cflow.octets") or [], r.get("cflow.packets") or []
    flows = []
    for i, s in enumerate(srcs[:20]):
        flows.append({"flow": _flow(s, dsts[i] if i < len(dsts) else "?", protos[i] if i < len(protos) else "",
                                    sps[i] if i < len(sps) else "", dps[i] if i < len(dps) else ""),
                      "bytes": _int(octs[i]) if i < len(octs) else None, "packets": _int(pkts[i]) if i < len(pkts) else None})
    return [{"sender": _1(r, "ip.src") or _1(r, "ipv6.src"), "version": VERSIONS.get(v, f"v{v}"), "v": v,
             "records": len(srcs), "templates": list(dict.fromkeys(r.get("cflow.template_id") or [])),
             "sequence": _int(_1(r, "cflow.sequence")), "domain": _1(r, "cflow.od_id") or _1(r, "cflow.source_id"),
             "flows": flows, "first": flows[0]["flow"] if flows else "", "bytes": sum(f["bytes"] or 0 for f in flows),
             "size": _int(_1(r, "frame.len")) or 0}]


def lost(recs: list[dict]) -> int:
    """Records (or packets) the collector missed, from the sequence numbers of each exporter and domain.
    IPFIX and NetFlow v5 count data records (RFC 7011 §3.1; v5's flow_sequence counts flows); NetFlow v9
    counts export packets (RFC 3954 §5.1)."""
    gone, last = 0, {}
    for r in recs:
        if r["sequence"] is None:
            continue
        k = (r["sender"], r["v"], r["domain"])
        if k in last:
            exp = last[k]
            if r["sequence"] > exp:
                gone += r["sequence"] - exp
        last[k] = r["sequence"] + (1 if r["v"] == 9 else r["records"])
    return gone


def tiles(recs: list[dict], window: float) -> list[dict]:
    exporters = {r["sender"] for r in recs}
    nrec = sum(r["records"] for r in recs)
    tmpl = sorted({t for r in recs for t in r["templates"]}, key=lambda t: _int(t) or 0)
    versions = sorted({r["version"] for r in recs})
    return [{"label": "export packets", "value": len(recs)},
            {"label": "flow records", "value": nrec},
            {"label": "exporters", "value": len(exporters)},
            {"label": "templates", "value": ", ".join(tmpl) or "none",
             "tip": "Template IDs seen (NetFlow v9 and IPFIX); v5 has a fixed record and none"},
            {"label": "records per second", "value": round(nrec / window, 2) if window else 0},
            {"label": "lost", "value": lost(recs), "tip": "Gaps in the sequence numbers: records (v5, IPFIX) or packets (v9)"},
            {"label": "versions", "value": ", ".join(versions)}]


DESCRIPTOR = Descriptor(
    name="ipfix",
    title="IPFIX",
    udp={2055: ("cflow", "CFLOW"), 4739: ("cflow", "CFLOW")},
    capture=["udp port 2055", "port 4739"],
    ring="bulk",
    control_ports=["2055", "4739"],
    pdu_fields=PDU_FIELDS,
    pdu=[("cflow", pdu_ipfix, 84)],
    stream=Stream(name="IPFIX and NetFlow", fields=STREAM_FIELDS, filter="cflow", record=record, tiles=tiles,
                  columns=[("node", "Exporter"), ("version", "Version"), ("records", "Records"),
                           ("templates", "Templates"), ("first", "First flow")],
                  how="Send traffic through a router that exports flows (a <code>ping</code> across it will do); "
                      "an exporter sends its templates first, then data records"),
    presets=["IPFIX", "NetFlow"],
)
