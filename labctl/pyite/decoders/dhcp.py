"""DHCP (RFC 2131): a client asks for an address and a server leases one.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._ladder import BCAST_MAC, Names, _1, _Msg, _X, _group, _int, _lane, _ms, _node
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['dhcp.option.dhcp', 'dhcp.hw.mac_addr', 'dhcp.ip.your', 'dhcp.ip.relay', 'dhcp.hops', 'dhcp.option.requested_ip_address', 'dhcp.option.dhcp_server_id', 'dhcp.option.ip_address_lease_time', 'dhcp.option.router']

DHCP_MSG = {1: "DISCOVER", 2: "OFFER", 3: "REQUEST", 4: "DECLINE", 5: "ACK", 6: "NAK", 7: "RELEASE", 8: "INFORM"}


def pdu_dhcp(L: dict) -> dict | None:
    m = _pint(_one(L, "dhcp.option.dhcp"))
    p = _Pdu(f"DHCP {DHCP_MSG.get(m, f'type {m}')}")
    p.add("Client MAC", _one(L, "dhcp.hw.mac_addr"))
    your = _one(L, "dhcp.ip.your")
    if your and your != "0.0.0.0":
        p.add("yiaddr", your, tag=True)
    p.add("giaddr", _one(L, "dhcp.ip.relay"), tag=True)
    p.add("Requested IP", _one(L, "dhcp.option.requested_ip_address"), tag=True)
    p.add("Server ID", _one(L, "dhcp.option.dhcp_server_id"))
    p.add("Router", _one(L, "dhcp.option.router"))
    lease = _one(L, "dhcp.option.ip_address_lease_time")
    p.add("Lease", f"{lease} s" if lease else "", tag=True)
    return p.out()


# ---------------------------------------------------------------- ladder (exchanges.py)
GAP = 60.0            # a pause this long starts a new exchange
FIELDS = ['dhcp.id', 'dhcp.option.dhcp', 'dhcp.hw.mac_addr', 'dhcp.ip.client', 'dhcp.ip.your', 'dhcp.ip.relay', 'dhcp.flags.bc', 'dhcp.option.requested_ip_address', 'dhcp.option.dhcp_server_id', 'dhcp.option.ip_address_lease_time', 'dhcp.option.subnet_mask', 'dhcp.option.router', 'dhcp.option.domain_name_server', 'dhcp.option.hostname']
FILTER = 'dhcp'
DHCP_TYPES = {1: "DHCPDISCOVER", 2: "DHCPOFFER", 3: "DHCPREQUEST", 4: "DHCPDECLINE", 5: "DHCPACK", 6: "DHCPNAK",
              7: "DHCPRELEASE", 8: "DHCPINFORM"}


def parse(r):
    mt = _int(_1(r, "dhcp.option.dhcp"))
    xid = _1(r, "dhcp.id")
    if mt is None or not xid:
        return []
    name = DHCP_TYPES.get(mt, f"DHCP type {mt}")
    yi, ci, gi = _1(r, "dhcp.ip.your"), _1(r, "dhcp.ip.client"), _1(r, "dhcp.ip.relay")
    req, sid = _1(r, "dhcp.option.requested_ip_address"), _1(r, "dhcp.option.dhcp_server_id")
    lease = _int(_1(r, "dhcp.option.ip_address_lease_time"))
    addr = yi if yi and yi != "0.0.0.0" else req or (ci if ci and ci != "0.0.0.0" else None)
    label = f"{name}{' ' + addr if addr else ''}{f' · lease {lease} s' if lease and mt == 5 else ''}"
    z = lambda v: None if not v or v == "0.0.0.0" else v
    fields = [("Message type", f"{name} ({mt})"), ("Transaction ID", xid), ("Client MAC (chaddr)", _1(r, "dhcp.hw.mac_addr")),
              ("Client address (ciaddr)", z(ci)), ("Your address (yiaddr)", z(yi)), ("Relay agent (giaddr)", z(gi)),
              ("Broadcast flag", "set" if _1(r, "dhcp.flags.bc") in ("1", "True", "true") else None),
              ("Requested address (option 50)", req), ("Server identifier (option 54)", sid),
              ("Lease time (option 51)", f"{lease} s" if lease else None), ("Subnet mask (option 1)", _1(r, "dhcp.option.subnet_mask")),
              ("Router (option 3)", ", ".join(r.get("dhcp.option.router") or []) or None),
              ("DNS servers (option 6)", ", ".join(r.get("dhcp.option.domain_name_server") or []) or None),
              ("Host name (option 12)", _1(r, "dhcp.option.hostname"))]
    src, dst = _1(r, "ip.src"), _1(r, "ip.dst")
    return [dict(dkey=(xid, mt, src, dst), xkey=xid, label=label, kind={1: "req", 3: "req", 2: "rep", 5: "rep", 6: "err"}.get(mt, "ctl"),
                 fields=fields, data={"mt": mt, "chaddr": (_1(r, "dhcp.hw.mac_addr") or "").lower(), "yi": z(yi), "ci": z(ci),
                                      "gi": z(gi), "sid": sid, "req": req, "lease": lease, "src_ip": src, "dst_ip": dst,
                                      "src_mac": (_1(r, "eth.src") or "").lower(), "bcast": dst == "255.255.255.255"})]


def group(msgs, names: Names):
    xs = _group(msgs, "dhcp", lambda m: m.xkey)
    for x in xs:
        client = None
        for m in x.msgs:
            if m.data["chaddr"]:
                client = names.mac(m.data["chaddr"]) or m.data["chaddr"]
                break
        _lane(x, client)
        state = None
        for i, m in enumerate(x.msgs):
            d = m.data
            from_client = d["src_mac"] == d["chaddr"] or d["src_ip"] in (None, "0.0.0.0")
            if from_client:
                m.src = client
                if d["src_ip"] and d["src_ip"] != "0.0.0.0":
                    x.sub.setdefault(client, d["src_ip"])
            else:
                m.src = _lane(x, _node(names, d["src_ip"], d["src_mac"]) or d["src_ip"], d["src_ip"])
            if d["bcast"] or not d["dst_ip"]:
                if from_client:   # who answers: the next message's source that isn't the client
                    nxt = next((n for n in x.msgs[i + 1:] if not (n.data["src_mac"] == n.data["chaddr"] or n.data["src_ip"] in (None, "0.0.0.0"))), None)
                    m.dst = _lane(x, _node(names, nxt.data["src_ip"], nxt.data["src_mac"]) or nxt.data["src_ip"], nxt.data["src_ip"]) if nxt else _lane(x, "(every host on the LAN)")
                else:
                    m.dst = client
            elif d["dst_ip"] == (d["yi"] or d["ci"]) and not from_client:
                m.dst = client
            else:
                m.dst = _lane(x, _node(names, d["dst_ip"]) or d["dst_ip"], d["dst_ip"])
            if from_client or m.dst == client:   # RFC 2131 Figure 5: the client's states
                new = state
                if d["mt"] == 1 and from_client:
                    new = "SELECTING"
                elif d["mt"] == 3 and from_client:
                    new = "RENEWING" if d["ci"] and not d["bcast"] else "REBINDING" if d["ci"] else "REQUESTING" if state == "SELECTING" else "REBOOTING"
                elif d["mt"] == 5 and m.dst == client:
                    new = "BOUND"
                elif d["mt"] == 6 and m.dst == client:
                    new = "INIT"
                elif d["mt"] == 7 and from_client:
                    new = "INIT"
                if new and new != state:
                    x.states.append((i, client, new))
                    state = new
    return xs


def words(x, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    relayed = d["gi"] and m.src != x.lanes[0] and m.dst != x.lanes[0]
    mt = d["mt"]
    if mt == 1:
        out.append("The client has no address yet and doesn't know where a DHCP server is, so it sends a DISCOVER with "
                   "source address 0.0.0.0 and destination 255.255.255.255 (UDP port 68 to port 67). Every device on its "
                   "LAN receives it." if not relayed else
                   f"The relay agent {m.src} heard the client's broadcast and sends it on as a unicast packet, destination "
                   f"the DHCP server. It writes its own address on the client's LAN, {d['gi']}, in the giaddr field: the server "
                   "picks the address pool by it and sends its answer back to it (RFC 2131 §4.1).")
    elif mt == 2:
        out.append(f"The server offers {d['yi']} (yiaddr) for {d['lease']} seconds, with the options the client needs. It is only an offer: "
                   "nothing is reserved for good until the client asks for it." if not relayed else
                   f"The server answers the relay agent (giaddr {d['gi']}), offering {d['yi']}. The relay passes it on to the client on its LAN.")
        if m.dst == x.lanes[0] and d["gi"]:
            out[-1] = f"The relay agent passes the server's offer of {d['yi']} on to the client on its LAN."
    elif mt == 3:
        if d["ci"]:
            out.append(f"The client already uses {d['ci']} (ciaddr) and asks to keep it: a renewal. Half-way through the lease "
                       "(T1) it asks the server that granted it, by unicast; if that fails, at 87.5% (T2) it asks any server by broadcast (RFC 2131 §4.4.5).")
        else:
            out.append(f"The client asks for {d['req']} (option 50) from the server named in option 54 ({d['sid']}). It is still a "
                       "broadcast: every server that made an offer sees which one was chosen, and the others take theirs back." if not relayed else
                       f"The relay agent sends the client's REQUEST on to the server, again with giaddr {d['gi']}.")
    elif mt == 5:
        out.append(f"The server confirms: {d['yi'] or d['ci']} is the client's for {d['lease']} seconds. The client configures the "
                   "address, mask, gateway and DNS servers from the options and is BOUND." if m.dst == x.lanes[0] or not relayed else
                   f"The server's ACK for {d['yi']}, sent to the relay agent, which passes it on to the client.")
    elif mt == 6:
        out.append("A NAK: the server refuses the address the client asked for (wrong subnet, or the lease is gone). The client "
                   "goes back to INIT and starts again with a DISCOVER.")
    elif mt == 7:
        out.append("The client gives its address back before the lease ends (a RELEASE).")
    elif mt == 4:
        out.append("A DECLINE: the client found the offered address already in use (it checked with ARP) and refuses it.")
    else:
        out.append(f"{DHCP_TYPES.get(mt, 'DHCP')} message.")
    out.append(f"Recorded on {len(m.seen)} link{'s' if len(m.seen) != 1 else ''}: {', '.join(m.seen)}.")
    return out


def pills(x):
    p = []
    ack = next((m for m in reversed(x.msgs) if m.data["mt"] == 5), None)   # the last: a relay's copy is the one the client gets
    first = x.msgs[0]
    if ack:
        p.append({"text": f"{ack.data['yi'] or ack.data['ci']} bound in {_ms((ack.last - first.t) * 1000)}", "tip": "First message to the ACK, on the client's link"})
        if ack.data["lease"]:
            p.append({"text": f"lease {ack.data['lease']} s"})
    elif any(m.data["mt"] == 6 for m in x.msgs):
        p.append({"text": "refused (NAK)", "tone": "bad"})
    else:
        p.append({"text": "no ACK", "tone": "warn"})
    if any(m.data["gi"] for m in x.msgs):
        p.append({"text": f"through a relay ({next(m.data['gi'] for m in x.msgs if m.data['gi'])})"})
    return p


def title(x) -> str:
    return f"{x.lanes[0]} · transaction {x.key}"


DESCRIPTOR = Descriptor(
    name="dhcp",
    title="DHCP",
    udp={67: ('dhcp', 'DHCP'), 68: ('dhcp', 'DHCP')},
    capture=['udp port 67', 'udp port 68'],
    pdu_fields=PDU_FIELDS,
    pdu=[("dhcp", pdu_dhcp, 80)],
    ladder=Ladder(name="DHCP", how='Have a client ask for a lease again (the workbook shows how)',
                  fields=FIELDS, filter=FILTER, gap=GAP, parse=parse, group=group, words=words,
                  pills=pills, title=title),
    presets=['DHCP'],
)
