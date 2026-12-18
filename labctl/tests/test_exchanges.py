"""Exchange ladders (exchanges.py): ARP, DHCP, DNS, ICMP and BGP from hand-built tshark rows."""
import types

from pyite import core, exchanges as ex, history


def row(proto, t, **kw):
    r = {k: [] for k in ex.COMMON + ex.FIELDS[proto]}
    r["frame.time_epoch"] = [str(t)]
    r["frame.number"] = ["1"]
    for k, v in kw.items():
        r[k.replace("__", ".")] = [str(x) for x in (v if isinstance(v, list) else [v])]
    return r


NAMES = ex.Names({"192.168.10.1": "r1", "192.168.10.11": "pc1", "192.168.10.12": "pc2"},
                 {"aa:00:00:00:00:01": "r1", "aa:00:00:00:00:11": "pc1", "aa:00:00:00:00:13": "pc3"},
                 {"pc1": "host", "pc2": "host", "pc3": "host", "r1": "srl"})


def arp(t, op, sha, spa, tha, tpa, dst):
    return row("arp", t, **{"arp__opcode": op, "arp__src__hw_mac": sha, "arp__src__proto_ipv4": spa,
                            "arp__dst__hw_mac": tha, "arp__dst__proto_ipv4": tpa, "eth__dst": dst})


def test_rows_of_splits_occurrences():
    names = ex.COMMON + ex.FIELDS["arp"]
    line = "\x1f".join("1,2" if k == "ip.src" else "" for k in names)
    [r] = ex.rows_of(line, "arp")
    assert r["ip.src"] == ["1", "2"] and r["arp.opcode"] == []


def test_arp_request_flooded_reply_unicast():
    req = lambda t: arp(t, 1, "aa:00:00:00:00:11", "192.168.10.11", "00:00:00:00:00:00", "192.168.10.1", "ff:ff:ff:ff:ff:ff")
    rep = lambda t: arp(t, 2, "aa:00:00:00:00:01", "192.168.10.1", "aa:00:00:00:00:11", "192.168.10.11", "aa:00:00:00:00:11")
    per = {"pc1:eth1--sw1:eth1": [req(100.0), rep(100.0012)], "pc2:eth1--sw1:eth2": [req(100.0002)],
           "pc3:eth1--sw1:eth3": [req(100.0002)], "sw1:eth4--r1:e1-1": [req(100.0003), rep(100.001)]}
    [x] = ex.build("arp", per, NAMES)
    assert [l["id"] for l in x["lanes"]] == ["pc1", "r1"]
    a, b = x["messages"]
    assert (a["src"], a["dst"], b["src"], b["dst"]) == ("pc1", "r1", "r1", "pc1")
    assert len(a["seen_on"]) == 4 and a["link"] == "pc1:eth1--sw1:eth1"
    assert sorted(b["seen_on"]) == ["pc1:eth1--sw1:eth1", "sw1:eth4--r1:e1-1"]
    assert b["link"] == "sw1:eth4--r1:e1-1"           # first sighting: nearest its source
    assert [s["state"] for s in a["states"] + b["states"]] == ["INCOMPLETE", "REACHABLE"]
    assert any("answered in" in p["text"] for p in x["pills"]) and any(p["text"] == "request on 4 links" for p in x["pills"])
    assert "broadcast" in " ".join(a["what"])


def test_arp_duplicate_address_shows_two_nodes():
    per = {"l": [arp(1.0, 1, "aa:00:00:00:00:01", "192.168.10.1", "00:00:00:00:00:00", "192.168.10.12", "ff:ff:ff:ff:ff:ff"),
                 arp(1.001, 2, "aa:00:00:00:00:13", "192.168.10.12", "aa:00:00:00:00:01", "192.168.10.1", "aa:00:00:00:00:01"),
                 arp(1.002, 2, "aa:00:00:00:00:12", "192.168.10.12", "aa:00:00:00:00:01", "192.168.10.1", "aa:00:00:00:00:01")]}
    [x] = ex.build("arp", per, ex.Names({"192.168.10.12": "pc2", "192.168.10.1": "r1"},
                                        {"aa:00:00:00:00:13": "pc3", "aa:00:00:00:00:12": "pc2", "aa:00:00:00:00:01": "r1"}))
    assert [m["src"] for m in x["messages"]] == ["r1", "pc3", "pc2"]
    assert any(p["text"] == "2 different MACs answered" for p in x["pills"])


def dhcp(t, mt, src, dst, smac, **kw):
    return row("dhcp", t, **{"dhcp__id": "0x1234", "dhcp__option__dhcp": mt, "ip__src": src, "ip__dst": dst,
                             "eth__src": smac, "dhcp__hw__mac_addr": "aa:00:00:00:00:21", **kw})


def test_dhcp_dora_through_a_relay():
    names = ex.Names({"192.168.20.1": "r1", "10.0.0.1": "r1", "10.0.0.2": "srv"}, {"aa:00:00:00:00:21": "pc1", "aa:00:00:00:00:01": "r1"})
    lan, core_ = "pc1:eth1--r1:eth1", "r1:eth2--srv:eth1"
    per = {lan: [dhcp(1.0, 1, "0.0.0.0", "255.255.255.255", "aa:00:00:00:00:21"),
                 dhcp(1.05, 2, "192.168.20.1", "255.255.255.255", "aa:00:00:00:00:01", dhcp__ip__your="192.168.20.50", dhcp__ip__relay="192.168.20.1"),
                 dhcp(1.06, 3, "0.0.0.0", "255.255.255.255", "aa:00:00:00:00:21", dhcp__option__requested_ip_address="192.168.20.50", dhcp__option__dhcp_server_id="10.0.0.2"),
                 dhcp(1.10, 5, "192.168.20.1", "255.255.255.255", "aa:00:00:00:00:01", dhcp__ip__your="192.168.20.50", dhcp__ip__relay="192.168.20.1", dhcp__option__ip_address_lease_time=600)],
           core_: [dhcp(1.01, 1, "10.0.0.1", "10.0.0.2", "aa:00:00:00:00:01", dhcp__ip__relay="192.168.20.1"),
                   dhcp(1.04, 2, "10.0.0.2", "192.168.20.1", "bb", dhcp__ip__your="192.168.20.50", dhcp__ip__relay="192.168.20.1"),
                   dhcp(1.07, 3, "10.0.0.1", "10.0.0.2", "aa:00:00:00:00:01", dhcp__ip__relay="192.168.20.1"),
                   dhcp(1.09, 5, "10.0.0.2", "192.168.20.1", "bb", dhcp__ip__your="192.168.20.50", dhcp__ip__relay="192.168.20.1", dhcp__option__ip_address_lease_time=600)]}
    [x] = ex.build("dhcp", per, names)
    assert [l["id"] for l in x["lanes"]] == ["pc1", "r1", "srv"]
    assert [(m["src"], m["dst"]) for m in x["messages"]] == [("pc1", "r1"), ("r1", "srv"), ("srv", "r1"), ("r1", "pc1"),
                                                             ("pc1", "r1"), ("r1", "srv"), ("srv", "r1"), ("r1", "pc1")]
    st = [s["state"] for m in x["messages"] for s in m["states"]]
    assert st == ["SELECTING", "REQUESTING", "BOUND"]
    assert x["pills"][0]["text"].startswith("192.168.20.50 bound in") and any("relay" in p["text"] for p in x["pills"])
    assert "giaddr" in " ".join(x["messages"][1]["what"])


def dns(t, qid, resp, src, dst, sport, dport, qn="www.example.com", **kw):
    return row("dns", t, **{"dns__id": qid, "dns__flags__response": int(resp), "ip__src": src, "ip__dst": dst,
                            "udp__srcport": sport, "udp__dstport": dport, "dns__qry__name": qn, "dns__qry__type": 1, **kw})


def test_dns_resolver_walks_root_tld_auth_then_cache():
    names = ex.Names({"10.0.1.10": "pc1", "10.0.2.53": "res", "10.0.3.1": "root", "10.0.4.1": "tld", "10.0.5.1": "auth"})
    rows = [dns(1.0, "0x1", 0, "10.0.1.10", "10.0.2.53", 40000, 53, dns__flags__recdesired=1),
            dns(1.001, "0x2", 0, "10.0.2.53", "10.0.3.1", 50000, 53, qn="com", dns__flags__recdesired=0),
            dns(1.002, "0x2", 1, "10.0.3.1", "10.0.2.53", 53, 50000, qn="com", dns__count__answers=0, dns__count__auth_rr=1,
                dns__resp__name="com", dns__resp__type=2, dns__ns="ns.com"),
            dns(1.003, "0x3", 0, "10.0.2.53", "10.0.4.1", 50001, 53, dns__flags__recdesired=0),
            dns(1.004, "0x3", 1, "10.0.4.1", "10.0.2.53", 53, 50001, dns__count__answers=0, dns__count__auth_rr=1,
                dns__resp__name="example.com", dns__resp__type=2, dns__ns="ns.example.com"),
            dns(1.005, "0x4", 0, "10.0.2.53", "10.0.5.1", 50002, 53, dns__flags__recdesired=0),
            dns(1.006, "0x4", 1, "10.0.5.1", "10.0.2.53", 53, 50002, dns__count__answers=1, dns__count__auth_rr=1,
                dns__resp__name=["www.example.com", "example.com", "ns.example.com"], dns__resp__type=[1, 2, 1],
                dns__ns="ns.example.com", dns__a=["10.9.9.9", "10.0.5.1"], dns__flags__authoritative=1),   # glue in additional
            dns(1.007, "0x1", 1, "10.0.2.53", "10.0.1.10", 53, 40000, dns__count__answers=1, dns__resp__type=1, dns__a="10.9.9.9", dns__flags__recavail=1),
            dns(5.0, "0x5", 0, "10.0.1.10", "10.0.2.53", 40001, 53, dns__flags__recdesired=1),
            dns(5.001, "0x5", 1, "10.0.2.53", "10.0.1.10", 53, 40001, dns__count__answers=1, dns__resp__type=1, dns__a="10.9.9.9")]
    a, b = ex.build("dns", {"l": rows}, names)
    assert [l["id"] for l in a["lanes"]] == ["pc1", "res", "root", "tld", "auth"] and len(a["messages"]) == 8
    assert a["messages"][2]["label"] == "Referral · ask the servers for com"
    assert a["messages"][6]["label"] == "Response A www.example.com → 10.9.9.9 · authoritative"   # not the glue
    assert "QNAME minimisation" in " ".join(a["messages"][1]["what"])
    assert any(p["text"] == "3 queries by the resolver" for p in a["pills"])
    assert [l["id"] for l in b["lanes"]] == ["pc1", "res"]
    assert any(p["text"] == "from the resolver's cache" for p in b["pills"])


def test_traceroute_probes_hops_and_lost():
    names = ex.Names({"10.0.1.10": "pc1", "10.0.1.1": "r1", "10.0.12.2": "r2", "10.0.2.10": "pc2"})
    probe = lambda t, ttl, port: row("icmp", t, ip__src="10.0.1.10", ip__dst="10.0.2.10", ip__ttl=ttl, udp__srcport=40000, udp__dstport=port)
    err = lambda t, src, ty, code, port: row("icmp", t, ip__src=[src, "10.0.1.10"], ip__dst=["10.0.1.10", "10.0.2.10"],
                                             ip__ttl=[64, 1], icmp__type=ty, icmp__code=code, udp__dstport=port)
    rows = [probe(1.0, 1, 33434), probe(1.0001, 2, 33435), probe(1.0002, 3, 33436), probe(1.0003, 4, 33437),
            err(1.001, "10.0.1.1", 11, 0, 33434), err(1.002, "10.0.12.2", 11, 0, 33435), err(1.003, "10.0.2.10", 3, 3, 33436)]
    [x] = ex.build("icmp", {"l": rows}, names)
    assert x["kind"] == "traceroute" and [l["id"] for l in x["lanes"]] == ["pc1", "r1", "r2", "pc2"]
    m = x["messages"]
    assert [(k["src"], k["dst"]) for k in m[:4]] == [("pc1", "r1"), ("pc1", "r2"), ("pc1", "pc2"), ("pc1", "pc2")]
    assert any(p["text"] == "destination reached" for p in x["pills"]) and any(p["text"] == "1 probe past the destination" for p in x["pills"])
    assert "rate" in " ".join(m[3]["what"])
    # the destination never reached: an unanswered probe is lost (*)
    [y] = ex.build("icmp", {"l": rows[:2] + rows[4:6]}, names)
    assert y["messages"][1]["dst"] == "r2" and any(p["text"] == "destination not reached" for p in y["pills"])
    [z] = ex.build("icmp", {"l": [rows[0], rows[1], rows[5]]}, names)
    assert z["messages"][0]["dst"] is None and any("without an answer" in p["text"] for p in z["pills"])


def test_ping_to_a_dead_host_ends_at_the_router():
    names = ex.Names({"192.168.1.10": "client", "10.0.3.1": "r3"})
    rows = [row("icmp", 1.0, ip__src="192.168.1.10", ip__dst="192.168.2.99", ip__ttl=64, icmp__type=8, icmp__code=0, icmp__ident=9, icmp__seq=1),
            row("icmp", 4.0, ip__src=["10.0.3.1", "192.168.1.10"], ip__dst=["192.168.1.10", "192.168.2.99"], ip__ttl=[64, 62],
                icmp__type=[3, 8], icmp__code=[1, 0], icmp__ident=9, icmp__seq=1)]
    [x] = ex.build("icmp", {"l": rows}, names)
    assert [l["id"] for l in x["lanes"]] == ["client", "r3", "192.168.2.99"]
    assert [(m["src"], m["dst"]) for m in x["messages"]] == [("client", "r3"), ("r3", "client")]
    assert x["messages"][1]["kind"] == "err" and "host unreachable" in x["messages"][1]["label"]


def test_ping_round_trip_on_the_source_link():
    names = ex.Names({"10.0.1.10": "pc1", "10.0.2.10": "pc2"})
    e = lambda t, ty, s, d, seq: row("icmp", t, ip__src=s, ip__dst=d, ip__ttl=64, icmp__type=ty, icmp__code=0, icmp__ident=7, icmp__seq=seq)
    per = {"near": [e(1.0, 8, "10.0.1.10", "10.0.2.10", 1), e(1.004, 0, "10.0.2.10", "10.0.1.10", 1)],
           "far": [e(1.001, 8, "10.0.1.10", "10.0.2.10", 1), e(1.003, 0, "10.0.2.10", "10.0.1.10", 1)]}
    [x] = ex.build("icmp", per, names)
    assert x["kind"] == "ping" and len(x["messages"]) == 2
    assert x["pills"][0]["text"] == "1 sent, 1 answered" and x["pills"][1]["text"] == "round trip 4.0 ms"


def test_bgp_session_fsm_and_hold_time():
    names = ex.Names({"10.0.0.1": "r1", "10.0.0.2": "r2"})
    b = lambda t, s, d, sp, dp, seq, **kw: row("bgp", t, ip__src=s, ip__dst=d, tcp__srcport=sp, tcp__dstport=dp, tcp__seq_raw=seq, **kw)
    rows = [b(1.0, "10.0.0.1", "10.0.0.2", 40000, 179, 1, tcp__flags__syn=1, tcp__flags__ack=0),
            b(1.001, "10.0.0.2", "10.0.0.1", 179, 40000, 9, tcp__flags__syn=1, tcp__flags__ack=1),
            b(1.01, "10.0.0.1", "10.0.0.2", 40000, 179, 2, bgp__type=1, bgp__open__myas=65001, bgp__open__holdtime=180, bgp__open__identifier="1.1.1.1"),
            b(1.02, "10.0.0.2", "10.0.0.1", 179, 40000, 10, bgp__type=[1, 4], bgp__open__myas=65002, bgp__open__holdtime=9, bgp__open__identifier="2.2.2.2"),
            b(1.03, "10.0.0.1", "10.0.0.2", 40000, 179, 3, bgp__type=4),
            b(1.04, "10.0.0.2", "10.0.0.1", 179, 40000, 11, bgp__type=2, bgp__nlri_prefix="192.168.2.0", bgp__prefix_length=24,
              bgp__update__path_attribute__as_path_segment__as4=65002)]
    [x] = ex.build("bgp", {"l": rows}, names)
    msgs = x["messages"]
    assert [m["label"].split(" ·")[0] for m in msgs] == ["TCP SYN", "TCP SYN-ACK", "OPEN", "OPEN", "KEEPALIVE", "KEEPALIVE", "UPDATE"]
    st = [(s["lane"], s["state"]) for m in msgs for s in m["states"]]
    assert st == [("r1", "Connect"), ("r1", "OpenSent"), ("r2", "OpenSent"), ("r2", "OpenConfirm"), ("r1", "OpenConfirm"), ("r1", "Established"), ("r2", "Established")]
    assert {"text": "Established", "tone": "ok"} in x["pills"] and any(p["text"] == "hold time 9 s" for p in x["pills"])
    assert msgs[-1]["label"] == "UPDATE · +1 prefix" and ["Announced", "192.168.2.0/24"] in msgs[-1]["fields"]
    assert x["title"] == "r1 ↔ r2 · TCP 40000/179"
    # the higher address opens the connection: the title still lists the opener's port first
    rows = [b(2.0, "10.0.0.2", "10.0.0.1", 48684, 179, 1, tcp__flags__syn=1, tcp__flags__ack=0),
            b(2.001, "10.0.0.1", "10.0.0.2", 179, 48684, 9, tcp__flags__syn=1, tcp__flags__ack=1)]
    [y] = ex.build("bgp", {"l": rows}, names)
    assert y["title"] == "r2 ↔ r1 · TCP 48684/179"
    # a NOTIFICATION and the FIN in one segment: the FIN is drawn after it
    rows.append(b(3.0, "10.0.0.2", "10.0.0.1", 48684, 179, 5, tcp__flags__fin=1, tcp__flags__ack=1, bgp__type=[4, 3],
                  bgp__notify__major_error=4))
    [y] = ex.build("bgp", {"l": rows}, names)
    assert [m["label"] for m in y["messages"]][-3:] == ["KEEPALIVE", "NOTIFICATION · Hold timer expired", "TCP FIN"]
    # a connection closed before any session came up on it (a collision's loser) says so
    rows = [b(4.0, "10.0.0.1", "10.0.0.2", 46229, 179, 1, tcp__flags__syn=1, tcp__flags__ack=0),
            b(4.001, "10.0.0.2", "10.0.0.1", 179, 46229, 9, tcp__flags__syn=1, tcp__flags__ack=1),
            b(4.005, "10.0.0.2", "10.0.0.1", 179, 46229, 10, bgp__type=1, bgp__open__myas=65002, bgp__open__holdtime=90, bgp__open__identifier="2.2.2.2"),
            b(4.01, "10.0.0.1", "10.0.0.2", 46229, 179, 2, tcp__flags__fin=1, tcp__flags__ack=1)]
    [z] = ex.build("bgp", {"l": rows}, names)
    assert "before a session was established" in " ".join(z["messages"][-1]["what"])


def lab_with(views, lab_id="basics-ethernet-arp"):
    return types.SimpleNamespace(id=lab_id, data={"views": views})


def test_protos_and_tcp_timeline():
    assert ex.protos_of(lab_with([{"timeline": ["arp", "dhcp"]}])) == ["arp", "dhcp"]
    assert ex.protos_of(lab_with([{"timeline": "tcp"}])) == []
    assert history.tcp_timeline(lab_with([{"timeline": "tcp"}])) and history.tcp_timeline(lab_with(["timeline"]))
    assert not history.tcp_timeline(lab_with([{"timeline": "dns"}]))


def test_ping_reply_dropped_on_the_way_back():
    # #219: r3 has no route back; the server's replies die at r3, which sends network unreachable to the server
    names = ex.Names({"192.168.1.10": "client", "192.168.2.10": "server", "192.168.2.1": "r3"})
    e = lambda t, ty, s, d, seq: row("icmp", t, ip__src=s, ip__dst=d, ip__ttl=64, icmp__type=ty, icmp__code=0, icmp__ident=7, icmp__seq=seq)
    err = lambda t, seq: row("icmp", t, ip__src=["192.168.2.1", "192.168.2.10"], ip__dst=["192.168.2.10", "192.168.1.10"],
                             ip__ttl=[64, 64], icmp__type=[3, 0], icmp__code=[0, 0], icmp__ident=7, icmp__seq=seq)
    per = {"client-r1": [e(1.0, 8, "192.168.1.10", "192.168.2.10", 1)],
           "r3-server": [e(1.001, 8, "192.168.1.10", "192.168.2.10", 1), e(1.002, 0, "192.168.2.10", "192.168.1.10", 1), err(1.003, 1)]}
    [x] = ex.build("icmp", per, names)
    assert x["kind"] == "ping" and x["title"] == "ping client → server"
    assert [p["text"] for p in x["pills"]] == ["1 sent, 0 answered", "1 ICMP error"]
    m = x["messages"]
    assert (m[0]["src"], m[0]["dst"]) == ("client", "server")        # the request did arrive
    assert (m[2]["src"], m[2]["dst"]) == ("r3", "server") and "echo reply" in " ".join(m[2]["what"])
    assert "did not get back" in " ".join(m[0]["what"])


def test_traceroute_host_unreachable_from_a_router_is_not_arrival():
    names = ex.Names({"10.0.1.10": "pc1", "10.0.1.1": "r1", "10.0.2.10": "pc2"})
    rows = [row("icmp", 1.0, ip__src="10.0.1.10", ip__dst="10.0.2.10", ip__ttl=1, udp__srcport=40000, udp__dstport=33434),
            row("icmp", 1.0001, ip__src="10.0.1.10", ip__dst="10.0.2.10", ip__ttl=2, udp__srcport=40000, udp__dstport=33435),
            row("icmp", 1.001, ip__src=["10.0.1.1", "10.0.1.10"], ip__dst=["10.0.1.10", "10.0.2.10"], ip__ttl=[64, 1], icmp__type=11, icmp__code=0, udp__dstport=33434),
            row("icmp", 4.0, ip__src=["10.0.1.1", "10.0.1.10"], ip__dst=["10.0.1.10", "10.0.2.10"], ip__ttl=[64, 1], icmp__type=3, icmp__code=1, udp__dstport=33435)]
    [x] = ex.build("icmp", {"l": rows}, names)
    assert any(p["text"] == "destination not reached" for p in x["pills"])


def test_dns_mx_and_ptr_answers():
    # #224: an MX or PTR answer was an empty label
    names = ex.Names({"10.0.1.10": "client", "10.0.2.53": "res"})
    q = row("dns", 1.0, ip__src="10.0.1.10", ip__dst="10.0.2.53", udp__srcport=40000, udp__dstport=53, dns__id="0x1",
            dns__flags__response=0, dns__qry__name="pyite.lab", dns__qry__type=15, dns__flags__recdesired=1)
    a = row("dns", 1.001, ip__src="10.0.2.53", ip__dst="10.0.1.10", udp__srcport=53, udp__dstport=40000, dns__id="0x1",
            dns__flags__response=1, dns__qry__name="pyite.lab", dns__qry__type=15, dns__count__answers=1,
            dns__resp__name="pyite.lab", dns__resp__type=15, dns__mx__preference=10, dns__mx__mail_exchange="mail.pyite.lab")
    [x] = ex.build("dns", {"l": [q, a]}, names)
    assert x["messages"][1]["label"] == "Response MX pyite.lab → 10 mail.pyite.lab"
    p = row("dns", 2.001, ip__src="10.0.2.53", ip__dst="10.0.1.10", udp__srcport=53, udp__dstport=40001, dns__id="0x2",
            dns__flags__response=1, dns__qry__name="80.0.0.10.in-addr.arpa", dns__qry__type=12, dns__count__answers=1,
            dns__resp__name="80.0.0.10.in-addr.arpa", dns__resp__type=12, dns__ptr__domain_name="www.pyite.lab")
    assert ex._dns(p)[0]["label"] == "Response PTR 80.0.0.10.in-addr.arpa → www.pyite.lab"
