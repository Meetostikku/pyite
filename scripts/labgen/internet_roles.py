"""Role renderers for Lab 1, the Internet (labs/big-labs/the-internet), used by labgen.

Every router is built from the same pieces; its role and its block's vars choose which:

  vars.x          the AS's index: it owns 198.18.(16x).0/20 and 2001:db8:x::/48
  vars.igp        isis | ospf (none for single-router networks)
  vars.transport  ldp | sr | srv6: how a tier-1 carries traffic across its core (and its VPN)
  vars.rr         the AS's route reflectors (none: a full iBGP mesh)
  vars.rov        drop RPKI-invalid routes from other networks (needs the RPKI validator)
  vars.aggregates what the AS announces (IPv4 and IPv6), with a blackhole route for each
  vars.vpn        {name, rt}: the L3VPN a tier-1 sells on its links of kind vpn
  vars.multicast  {igmp, rp, anycast}: PIM on the AS's core links and IGMP (version `igmp`) on its LANs. `rp`
                  is the ASM rendezvous point, a node (its loopback) or an address; with `anycast`, the routers
                  that all hold that address, MSDP peers of each other. No rp: SSM only (232/8).
  vars.costs      [[a, b, cost], ...]: OSPF costs for some of the AS's core links (all others 10)

Links say what two networks are to each other: transit (a buys from b), peer (settlement-free), ixp (a port
on an IXP's peering LAN, sessions with its route servers) and vpn (a is a VPN site of b). A link with
`multicast: true` also carries PIM, an MSDP session (link addresses, admin-scoped 239/8 filtered out) and
MBGP (BGP's ipv4 multicast family: the routes multicast's RPF check uses). Routing policy is
Gao-Rexford with communities: routes are tagged on the way in (x:100 from a customer, x:200 from a peer,
x:300 from a provider) and given a local preference (200, 150, 100); peers and providers are sent only the
AS's own prefixes and its customers' routes.

IPv6: every infrastructure address has a twin, 2001:db8:ffff:: plus the IPv4 address as a number (a /31
becomes a /127, an IXP's /24 a /120); a LAN with hosts gets 2001:db8:x:c::/64 for its IPv4 198.18.c.0/24 or
100.64.c.0/24.
"""
from __future__ import annotations

import ipaddress
import json

from frr_roles import _bg, header

INFRA6 = int(ipaddress.IPv6Address("2001:db8:ffff::"))
LP = {"customer": 200, "peer": 150, "provider": 100}
TAG = {"customer": 100, "peer": 200, "provider": 300}
QUIET = {"env": {"NF_LISTEN": "tcp:22"}}     # hosts whose own servers use 53, 80 or 443


# ------------------------------------------------------------------ addresses
def six(a) -> str:
    """The IPv6 twin of an IPv4 infrastructure address."""
    return str(ipaddress.IPv6Address(INFRA6 + int(ipaddress.IPv4Address(str(a)))))


def plen6(plen: int) -> int:
    return 128 - (32 - plen)


def bvars(lab, block) -> dict:
    return (lab.spec["blocks"].get(block) or {}).get("vars") or {}


def lan6(lab, seg, host=None):
    """A LAN's IPv6 /64 (or, on an IXP, the twin of its /24), and a host's address in it."""
    if (lab.spec["blocks"].get(seg["block"]) or {}).get("kind") == "ixp":
        net = f"{six(seg['net'].network_address)}/{plen6(seg['net'].prefixlen)}"
        return net, (six(host) if host else None)
    x = bvars(lab, seg["block"]).get("x")
    if not x:
        return None, None
    c = seg["net"].network_address.packed[2]
    last = ipaddress.IPv4Address(host).packed[3] if host else None
    return f"2001:db8:{x}:{c}::/64", (f"2001:db8:{x}:{c}::{last}" if host else None)


def isv6(p) -> bool:
    return ":" in str(p)


# ------------------------------------------------------------------ multicast
def mc(n):
    """The AS's multicast settings, or None."""
    return n["vars"].get("multicast")


def mc_link(i) -> bool:
    return bool(i["link"].get("multicast"))


def rp_addr(n, lab):
    rp = (mc(n) or {}).get("rp")
    if not rp:
        return None
    return lab.nodes[rp]["lo"] if rp in lab.nodes else rp


def cost(n, i):
    for a, b, c in n["vars"].get("costs") or []:
        if {a, b} == {n["name"], i["peer"]}:
            return c
    return 10


# ------------------------------------------------------------------ neighbours
def sessions(n, lab):
    """The router's eBGP sessions: (iface, peer node, relationship, peer v4 address, peer v6 address)."""
    out = []
    for i in n["ifaces"]:
        kind = i["link"].get("kind")
        if kind == "transit":
            rel = "provider" if i["side"] == "a" else "customer"
            out.append((i, lab.nodes[i["peer"]], rel, i["peer_addr"], six(i["peer_addr"])))
        elif kind == "peer":
            out.append((i, lab.nodes[i["peer"]], "peer", i["peer_addr"], six(i["peer_addr"])))
        elif kind == "ixp" and i["side"] == "a" and n["role"] != "ixp-rs" and n["vars"].get("ixp_sessions", True):
            seg = lab.segments[i["link"]["segment"]]
            for m in seg.get("members") or []:
                rs = lab.nodes[m["node"]]
                if rs["role"] == "ixp-rs":
                    out.append((i, rs, "peer", m["ip"], six(m["ip"])))
    return out


def ibgp_peers(n, lab):
    """(peers, am I a route reflector): reflectors talk to everyone in the AS, clients to the reflectors."""
    rr = n["vars"].get("rr") or []
    mates = [m for m in lab.nodes.values() if m["block"] == n["block"] and m is not n and m.get("lo") and m["kind"] != "host"]
    if not rr:
        return mates, False
    if n["name"] in rr:
        return mates, True
    return [m for m in mates if m["name"] in rr], False


# ------------------------------------------------------------------ pieces of a router's config
def iface_conf(n, lab, igp, lan=None):
    """Loopback, links and the LAN (if the router has hosts), with the IGP on the AS's own links."""
    lo = n.get("lo")
    m = mc(n)
    s = ""
    if lo:
        s += f"interface lo\n ip address {lo}/32\n ipv6 address {six(lo)}/128\n" + (" ip pim\n" if m else "") + igp_if(igp, passive=True) + "exit\n!\n"
    if m and n["name"] in (m.get("anycast") or []):     # a dummy interface, made in the init script
        s += (f"interface rp\n description the anycast RP address, shared with "
              + ", ".join(o for o in m["anycast"] if o != n["name"]) + f"\n ip address {m['rp']}/32\n ip pim\n"
              + igp_if(igp, passive=True).replace(" ipv6 ospf6 area 0\n", "").replace(" ipv6 ospf6 passive\n", "")
              + "exit\n!\n")
    for i in n["ifaces"]:
        kind = i["link"].get("kind")
        if i.get("host") or not i.get("addr"):
            continue
        vrf = f" vrf {i['vrf']}" if i.get("vrf") else ""
        s += f"interface {i['name']}{vrf}\n description to {i['peer']}" + {
            "transit": " (transit)", "peer": " (peering)", "ixp": " (IXP peering LAN)", "vpn": " (VPN site)"}.get(kind, "") + "\n"
        if m and (kind == "core" or mc_link(i)):
            s += " ip pim\n"
        s += f" ip address {i['addr']}/{i['plen']}\n"
        if kind != "vpn":
            p6 = plen6(i["plen"])
            s += f" ipv6 address {six(i['addr'])}/{p6}\n"
        if kind == "core":
            s += igp_if(igp)
            if igp == "ospf" and n["vars"].get("costs"):
                s += f" ip ospf cost {cost(n, i)}\n ipv6 ospf6 cost {cost(n, i)}\n"
        s += "exit\n!\n"
    if lan:
        seg = lan
        net6, gw6 = lan6(lab, seg, seg["gw"])
        s += f"interface lan\n description {seg['name']}: the hosts' LAN\n ip address {seg['gw']}/{seg['net'].prefixlen}\n"
        if gw6:
            s += f" ipv6 address {gw6}/64\n"
        s += igp_if(igp, passive=True)
        if m:
            s += f" ip pim passive\n ip igmp\n ip igmp version {m.get('igmp', 3)}\n"
        s += "exit\n!\n"
    return s


def igp_if(igp, passive=False):
    if igp == "isis":
        return " ip router isis core\n ipv6 router isis core\n" + (" isis passive\n" if passive else
                                                                  " isis network point-to-point\n no isis hello padding\n")
    if igp == "ospf":
        return (" ip ospf area 0\n ipv6 ospf6 area 0\n" + (" ip ospf passive\n ipv6 ospf6 passive\n" if passive else
                " ip ospf network point-to-point\n ipv6 ospf6 network point-to-point\n"))
    return ""


def igp_conf(n, igp, transport):
    v = n["vars"]
    nn = int(str(n["lo"]).split(".")[-1])   # unique in the AS: the loopback's last octet
    if igp == "isis":
        s = (f"router isis core\n is-type level-2-only\n net 49.{v['x']:04d}.0000.0000.{nn:04d}.00\n"
             " metric-style wide\n log-adjacency-changes\n")
        if transport == "sr":
            s += (" segment-routing on\n segment-routing global-block 16000 23999\n segment-routing node-msd 8\n"
                  f" segment-routing prefix {n['lo']}/32 index {nn}\n")
        if transport == "srv6":
            s += " segment-routing srv6\n  locator MAIN\n exit\n"
        return s + "exit\n!\n"
    if igp == "ospf":
        extra = " redistribute static\n" if n["role"] == "isp-bng" else ""
        return (f"router ospf\n ospf router-id {n['lo']}\n log-adjacency-changes\n{extra}exit\n!\n"
                f"router ospf6\n ospf6 router-id {n['lo']}\n{extra}exit\n!\n")
    return ""


def transport_conf(n, transport):
    core = [i for i in n["ifaces"] if i["link"].get("kind") == "core"]
    if transport == "ldp":
        return (f"mpls ldp\n router-id {n['lo']}\n ordered-control\n !\n address-family ipv4\n"
                f"  discovery transport-address {n['lo']}\n  label local allocate host-routes\n"
                + "".join(f"  interface {i['name']}\n  exit\n" for i in core) + " exit-address-family\nexit\n!\n")
    if transport == "srv6":
        nn = int(str(n["lo"]).split(".")[-1])   # unique in the AS: the loopback's last octet
        return ("segment-routing\n srv6\n  encapsulation\n   source-address " + six(n["lo"]) + "\n  exit\n"
                f"  locators\n   locator MAIN\n    prefix fc00:0:{nn}::/48 block-len 32 node-len 16 func-bits 16\n"
                "   exit\n  exit\n exit\nexit\n!\n")
    return ""


def pim_conf(n, lab):
    """PIM's settings: the RP, MSDP (between the anycast RPs, and sessions on multicast links) and where
    the RPF check looks first: the MRIB (MBGP's multicast routes), then the unicast table."""
    m = mc(n)
    if not m:
        return ""
    s = "router pim\n"
    rp = rp_addr(n, lab)
    if rp:
        s += f" rp {rp} 224.0.0.0/4\n"
    s += " rpf-lookup-mode mrib-then-urib\n"
    any_ = m.get("anycast") or []
    if n["name"] in any_:
        # the other anycast RPs as plain MSDP peers (RFC 3446 allows either). A mesh group would save SAs, but
        # FRR 10.4's pimd crashes with one on an RP that also has a peer outside it (Gitea #56)
        s += f" msdp originator-id {n['lo']}\n"
        s += "".join(f" msdp peer {lab.nodes[o]['lo']} source {n['lo']}\n" for o in any_ if o != n["name"])
    for i in n["ifaces"]:
        if mc_link(i) and i.get("addr"):
            s += (f" msdp peer {i['peer_addr']} source {i['addr']}\n"
                  f" msdp peer {i['peer_addr']} sa-filter NO-ADMIN-SCOPE out\n")
    s += "exit\n!\n"
    if any(mc_link(i) for i in n["ifaces"]):
        s = ("access-list NO-ADMIN-SCOPE seq 5 deny ip any 239.0.0.0 0.255.255.255\n"
             "access-list NO-ADMIN-SCOPE seq 10 permit ip any any\n!\n") + s
    return s


def rpki_conf(n, lab):
    addr = lab.nodes["rpki"]["nics"][0]["addr"]
    net = ipaddress.ip_network(f"{addr}/20", strict=False)     # the validator's AS's aggregate (198.18.(16x).0/20)
    # A router that reaches the validator over an eBGP route would talk to it from its link address, which no
    # one announces, so the answer never comes back (Gitea #189). zebra gives BGP's routes towards the
    # validator the loopback as their source address, which is inside the AS's own announced aggregate.
    # (`rpki cache tcp ... source` is not enough: in our runs FRR 10.4 used it only for the first attempt.)
    s = (f"ip prefix-list RPKI-CACHE seq 5 permit {net} le 32\n!\n"
         f"route-map RPKI-SRC permit 10\n match ip address prefix-list RPKI-CACHE\n set src {n['lo']}\nexit\n"
         "route-map RPKI-SRC permit 20\nexit\n!\nip protocol bgp route-map RPKI-SRC\n!\n")
    # retry every 30 s (FRR waits 600 s by default): at boot the validator isn't reachable yet
    return s + f"rpki\n rpki retry_interval 30\n rpki cache tcp {addr} 3323 preference 1\nexit\n!\n"


# Routes that arrive before the RPKI cache has synced are accepted unvalidated, and FRR 10.4 doesn't drop them
# when the cache's data comes in later (Gitea #189). Once the cache is connected and its table is loaded, run
# every inbound route-map again over the routes kept by `soft-reconfiguration inbound`.
RPKI_REFILTER = ("# once the RPKI cache has synced, filter the routes that came in before it again (Gitea #189)\n"
                 "setsid nohup sh -c 'for i in $(seq 180); do sleep 5; "
                 "vtysh -c \"show rpki cache-connection\" | grep -q \"(connected)\" || continue; "
                 "vtysh -c \"show rpki prefix-table\" | grep -q \"IPv4 Prefixes: [1-9]\" || continue; "
                 "sleep 5; vtysh -c \"clear bgp ipv4 unicast * soft in\" -c \"clear bgp ipv6 unicast * soft in\"; "
                 "break; done' >/dev/null 2>&1 </dev/null &\n")


def policy_conf(n, own, rov):
    asn = n["asn"]
    v4 = [p for p in own if not isv6(p)]
    v6 = [p for p in own if isv6(p)]
    s = f"bgp community-list standard CUSTOMER permit {asn}:{TAG['customer']}\n!\n"
    s += "".join(f"ip prefix-list OWN4 seq {5 * (k + 1)} permit {p}\n" for k, p in enumerate(v4)) or "ip prefix-list OWN4 seq 5 deny any\n"
    s += "".join(f"ipv6 prefix-list OWN6 seq {5 * (k + 1)} permit {p}\n" for k, p in enumerate(v6)) or "ipv6 prefix-list OWN6 seq 5 deny any\n"
    s += "!\n"
    for rel in ("customer", "peer", "provider"):
        name = f"FROM-{rel.upper()}"
        if rov:
            s += f"route-map {name} deny 5\n match rpki invalid\nexit\n"
        s += f"route-map {name} permit 10\n set local-preference {LP[rel]}\n set community {asn}:{TAG[rel]} additive\nexit\n!\n"
    s += "route-map TO-CUSTOMER permit 10\nexit\n!\n"
    for rel in ("PEER", "PROVIDER"):
        s += (f"route-map TO-{rel} permit 10\n match community CUSTOMER\nexit\n"
              f"route-map TO-{rel} permit 20\n match ip address prefix-list OWN4\nexit\n"
              f"route-map TO-{rel} permit 30\n match ipv6 address prefix-list OWN6\nexit\n!\n")
    return s


def statics(own, extra=""):
    s = "".join(f"{'ipv6' if isv6(p) else 'ip'} route {p} blackhole\n" for p in own)
    return (s + extra + "!\n") if (s or extra) else ""


def bgp_conf(n, lab, own, ebgp, ibgp=True, vpn_af=None, srv6=False, rov=False):
    asn, lo = n["asn"], n["lo"]
    s = (f"router bgp {asn}\n bgp router-id {lo}\n no bgp default ipv4-unicast\n no bgp ebgp-requires-policy\n"
         " bgp log-neighbor-changes\n")
    peers, is_rr = ibgp_peers(n, lab) if ibgp else ([], False)
    for m in peers:
        s += (f" neighbor {m['lo']} remote-as {asn}\n neighbor {m['lo']} update-source lo\n"
              f" neighbor {m['lo']} description {m['name']} (iBGP)\n"
              f" neighbor {six(m['lo'])} remote-as {asn}\n neighbor {six(m['lo'])} update-source lo\n"
              f" neighbor {six(m['lo'])} description {m['name']} (iBGP, IPv6)\n")
    for i, p, rel, a4, a6 in ebgp:
        what = {"customer": "customer", "peer": "peer", "provider": "transit provider"}[rel]
        if p["role"] == "ixp-rs":
            what = f"route server, {p['block'].upper()}"
        s += (f" neighbor {a4} remote-as {p['asn']}\n neighbor {a4} description {p['name']} ({what})\n"
              f" neighbor {a6} remote-as {p['asn']}\n neighbor {a6} description {p['name']} ({what}, IPv6)\n")
        if p["role"] == "ixp-rs":
            s += f" no neighbor {a4} enforce-first-as\n no neighbor {a6} enforce-first-as\n"
    if srv6:
        s += " segment-routing srv6\n  locator MAIN\n exit\n"
    for af, fam in (("ipv4 unicast", 4), ("ipv6 unicast", 6)):
        s += f" !\n address-family {af}\n"
        s += "".join(f"  network {p}\n" for p in own if isv6(p) == (fam == 6))
        for m in peers:
            a = m["lo"] if fam == 4 else six(m["lo"])
            s += f"  neighbor {a} activate\n  neighbor {a} next-hop-self\n"
            if is_rr and m["name"] not in (n["vars"].get("rr") or []):
                s += f"  neighbor {a} route-reflector-client\n"
        for i, p, rel, a4, a6 in ebgp:
            a = a4 if fam == 4 else a6
            s += (f"  neighbor {a} activate\n  neighbor {a} route-map FROM-{rel.upper()} in\n"
                  f"  neighbor {a} route-map TO-{rel.upper()} out\n")
            if rov:   # keep what the neighbour sent, so new RPKI data re-runs `match rpki` on it (Gitea #189)
                s += f"  neighbor {a} soft-reconfiguration inbound\n"
        s += " exit-address-family\n"
    mcast = [(i, a4) for i, p, rel, a4, a6 in ebgp if mc_link(i)]
    if mcast:      # MBGP: routes for multicast's RPF check, here different from unicast's
        s += " !\n address-family ipv4 multicast\n"
        s += "".join(f"  network {p}\n" for p in own if not isv6(p))
        s += "".join(f"  neighbor {a4} activate\n" for i, a4 in mcast)
        s += " exit-address-family\n"
    if vpn_af:     # VPN routes between the PEs, through the reflectors: over IPv4 (LDP) or IPv6 (SRv6)
        s += " !\n address-family ipv4 vpn\n"
        for m in peers:
            a = m["lo"] if vpn_af == 4 else six(m["lo"])
            s += f"  neighbor {a} activate\n"
            if is_rr and m["name"] not in (n["vars"].get("rr") or []):
                s += f"  neighbor {a} route-reflector-client\n"
        s += " exit-address-family\n"
    return s + "exit\n!\n"


def vrf_conf(n, lab, ces, transport):
    v = n["vars"]["vpn"]
    vrf, lo = v["name"], n["lo"]
    s = (f"router bgp {n['asn']} vrf {vrf}\n bgp router-id {lo}\n no bgp ebgp-requires-policy\n"
         + "".join(f" neighbor {i['peer_addr']} remote-as {lab.nodes[i['peer']]['asn']}\n"
                   f" neighbor {i['peer_addr']} description {i['peer']} ({vrf} site)\n" for i in ces)
         + " !\n address-family ipv4 unicast\n")
    s += "  sid vpn export auto\n" if transport == "srv6" else "  label vpn export auto\n"
    s += (f"  rd vpn export {lo}:1\n  rt vpn both {v['rt']}\n  export vpn\n  import vpn\n"
          + "".join(f"  neighbor {i['peer_addr']} activate\n" for i in ces) + " exit-address-family\nexit\n!\n")
    init = (f"# the VPN customer's VRF, {vrf}: its sites' links are in it\n"
            + ("sysctl -qw net.vrf.strict_mode=1\n" if transport == "srv6" else "")
            + f"ip link add {vrf} type vrf table 100\nip link set {vrf} up\n"
            f"ip route add table 100 unreachable default metric 4278198272\n"
            + "".join(f"ip link set {i['name']} master {vrf}\n" for i in ces))
    init += f"sysctl -qw net.mpls.conf.{vrf}.input=1\n" if transport == "ldp" else ""
    return s, init


def lan_of(n, lab):
    """The segment this router is the gateway of (its host ports are bridged into `lan`), if any."""
    for i in n["ifaces"]:
        if i.get("host") and i["link"].get("segment"):
            return lab.segments[i["link"]["segment"]]
    return None


def lan_init(n, seg):
    ports = [i["name"] for i in n["ifaces"] if i.get("host")]
    return ("# the hosts' LAN: one bridge over the host ports\nip link add lan type bridge\n"
            + ("# multicast goes to every port (no IGMP snooping): the router's IGMP sees every receiver\n"
               "ip link set lan type bridge mcast_snooping 0\n" if mc(n) else "")
            + "".join(f"ip link set {p} master lan\nip link set {p} up\n" for p in ports)
            + "ip link set lan up\n")


# ------------------------------------------------------------------ the router
def router(n, lab, *, ibgp=True, originate=None, extra_static="", extra_conf="", extra_init=""):
    v = n["vars"]
    igp, transport = v.get("igp"), v.get("transport")
    seg = lan_of(n, lab)
    ebgp = sessions(n, lab)
    if originate is None:
        originate = bool(ebgp)
    own = list(v.get("aggregates") or []) if originate else []
    ces = [i for i in n["ifaces"] if i["link"].get("kind") == "vpn" and i["side"] == "b"]
    if ces:
        for i in ces:
            i["vrf"] = v["vpn"]["name"]
    rov = v.get("rov") and ebgp
    conf = header(n, "traditional")
    if ces:
        conf += f"vrf {v['vpn']['name']}\nexit-vrf\n!\n"
    conf += iface_conf(n, lab, igp, seg) + extra_conf
    conf += statics([p for p in own if not (seg and str(seg["net"]) == p)], extra_static)   # a LAN needs none
    conf += transport_conf(n, transport) + igp_conf(n, igp, transport) + pim_conf(n, lab)
    if rov:
        conf += rpki_conf(n, lab)
    conf += policy_conf(n, own, rov)
    vpn_af = (6 if transport == "srv6" else 4) if v.get("vpn") and n["block"].startswith("t1") else None
    conf += bgp_conf(n, lab, own, ebgp, ibgp=ibgp, vpn_af=vpn_af, srv6=bool(ces) and transport == "srv6",
                     rov=bool(rov))
    init = "ip route del default dev eth0 2>/dev/null || true   # no way out but the lab's own links\n"
    if seg:
        init += lan_init(n, seg)
    if mc(n) and n["name"] in (mc(n).get("anycast") or []):
        init += (f"# the anycast RP address lives on its own interface, so BGP and MSDP keep using the loopback\n"
                 "ip link add rp type dummy\nip link set rp up\n")
    if transport == "srv6":
        init += ("# SRv6: the kernel must accept packets with a segment routing header on every interface\n"
                 "for f in /proc/sys/net/ipv6/conf/*/seg6_enabled; do echo 1 > $f; done\n")
    if ces:
        vc, vi = vrf_conf(n, lab, ces, transport)
        conf += vc
        init += vi
        if transport == "srv6":
            init += "for f in /proc/sys/net/ipv6/conf/*/seg6_enabled; do echo 1 > $f; done\n"
    if any(mc_link(i) for i in n["ifaces"] if i["link"].get("kind") in ("transit", "peer")):
        # FRR 10.4: the first time an ipv4 multicast `network` is entered (at boot, too) its route stays
        # "inaccessible"; entering it again makes it valid (Gitea #55). A minute after boot, re-enter
        # whichever ones the running config has.
        init += ("setsid nohup sh -c 'sleep 60; for p in $(vtysh -c \"show running-config\" | sed -n "
                 "\"/address-family ipv4 multicast/,/exit-address-family/s/^  network //p\"); do vtysh -c \"conf t\" "
                 f"-c \"router bgp {n['asn']}\" -c \"address-family ipv4 multicast\" -c \"no network $p\" -c \"network $p\"; done' "
                 ">/dev/null 2>&1 </dev/null &\n")
    if rov:
        init += RPKI_REFILTER
    init += extra_init
    out = {"conf": conf}
    if init:
        out["init"] = f"#!/bin/sh\n# Generated by scripts/labgen (internet_roles): {n['name']}.\n" + init
    return out


# ------------------------------------------------------------------ roles
def role_t1_p(n, lab):
    return router(n, lab, originate=False)


def role_t1_pe(n, lab):
    return router(n, lab)


def role_regional(n, lab):
    return router(n, lab)


def role_isp_border(n, lab):
    return router(n, lab)


def role_isp_core(n, lab):
    return router(n, lab, originate=False)


def role_isp_bng(n, lab):
    """A broadband network gateway: the subscribers' LAN with DHCP (dnsmasq), IPv6 router advertisements
    (zebra) and, unless the ISP's `cgnat` is false, carrier-grade NAT (nftables) to a /28 of public addresses."""
    v = n["vars"]
    seg = lan_of(n, lab)
    x, b = v["x"], n["attrs"]["i"]
    pool = ipaddress.ip_network(f"198.18.{16 * x + 3}.{(b - 1) * 16}/28")
    first, last = pool.network_address + 1, pool.broadcast_address - 1
    res = lab.nodes[f"isp{v['k']}-dns"]
    res6 = lan6(lab, res["segment"], res["addr"])[1]
    net6, gw6 = lan6(lab, seg, seg["gw"])
    gw, net = seg["gw"], seg["net"]
    lo_dhcp, hi_dhcp = net.network_address + 100, net.network_address + 199
    ra = (f"interface lan\n no ipv6 nd suppress-ra\n ipv6 nd ra-interval 10\n ipv6 nd prefix {net6}\n"
          f" ipv6 nd rdnss {res6}\nexit\n!\n")
    init = (f"ip addr add {gw}/{net.prefixlen} dev lan 2>/dev/null\n"
            f"# DHCP for the subscribers: {lo_dhcp}-{hi_dhcp}, gateway {gw}, the ISP's resolver for DNS\n"
            f"dnsmasq --interface=lan --bind-dynamic --port=0 --dhcp-authoritative "
            f"--dhcp-range={lo_dhcp},{hi_dhcp},10m --dhcp-option=option:router,{gw} "
            f"--dhcp-option=option:dns-server,{res['addr']} --log-dhcp --log-facility=/var/log/dnsmasq.log\n")
    if not v.get("cgnat", True):   # standard service: each home has a public address of the ISP's own
        return router(n, lab, originate=False, extra_conf=ra, extra_init=init)
    init += (f"# CGNAT: subscribers share {pool} on the way to the Internet (not to the ISP's own network)\n"
            "nft -f - <<'NFT'\ntable ip cgnat {\n  chain postrouting {\n    type nat hook postrouting priority srcnat;\n"
            f"    ip saddr {net} ip daddr != {{ {v['aggregates'][0]}, 100.64.0.0/10 }} snat to {first}-{last}\n"
            "  }\n}\nNFT\n")
    return router(n, lab, originate=False, extra_static=f"ip route {pool} blackhole\n", extra_conf=ra, extra_init=init)


def role_cdn_pop(n, lab):
    """A CDN PoP: announces the anycast prefix and its own LAN, and routes the anycast address to its cache."""
    v = n["vars"]
    seg = lan_of(n, lab)
    cache = next(lab.nodes[h] for h, _ in seg["hosts"] if lab.nodes[h]["vars"].get("app") == "cache")
    c6 = lan6(lab, seg, cache["addr"])[1]
    a4, a6 = v["anycast_ip"]
    n["vars"] = {**v, "aggregates": list(v["anycast"]) + [str(seg["net"])]}
    st = f"ip route {a4}/32 {cache['addr']}\nipv6 route {a6}/128 {c6}\n"
    return router(n, lab, ibgp=False, originate=True, extra_static=st)


def role_edge(n, lab):
    return router(n, lab, ibgp=False, originate=True)


def role_vpn_ce(n, lab):
    """A VPN site's router: one eBGP session to its provider's PE, announcing the site's LAN."""
    seg = lan_of(n, lab)
    up = next(i for i in n["ifaces"] if i["link"].get("kind") == "vpn")
    conf = header(n, "traditional")
    conf += f"interface {up['name']}\n description to {up['peer']} (VPN provider)\n ip address {up['addr']}/{up['plen']}\nexit\n!\n"
    conf += f"interface lan\n ip address {seg['gw']}/{seg['net'].prefixlen}\nexit\n!\n"
    conf += ("route-map ALL permit 10\nexit\n!\n"
             f"router bgp {n['asn']}\n bgp router-id {n.get('lo') or up['addr']}\n no bgp ebgp-requires-policy\n"
             f" neighbor {up['peer_addr']} remote-as {lab.nodes[up['peer']]['asn']}\n"
             f" neighbor {up['peer_addr']} description {up['peer']} (VPN provider)\n"
             f" !\n address-family ipv4 unicast\n  network {seg['net']}\n"
             f"  neighbor {up['peer_addr']} route-map ALL in\n  neighbor {up['peer_addr']} route-map ALL out\n"
             " exit-address-family\nexit\n!\n")
    init = ("#!/bin/sh\n# Generated by scripts/labgen (internet_roles): the site's LAN.\n"
            "ip route del default dev eth0 2>/dev/null\n" + lan_init(n, seg))
    return {"conf": conf, "init": init}


def role_ixp_rs(n, lab):
    """An IXP route server: one session with every member, routes passed on unchanged (route-server-client),
    RPKI-invalid routes dropped. It talks to the validator directly on the peering LAN."""
    port = next(i for i in n["ifaces"] if i["link"].get("kind") == "ixp")
    seg = lab.segments[port["link"]["segment"]]
    members = [m for m in seg.get("members") or [] if lab.nodes[m["node"]]["role"] != "ixp-rs"]
    rp = next(nic["addr"] for nic in lab.nodes["rpki"]["nics"] if nic["segment"] is seg)
    conf = header(n, "traditional")
    conf += f"interface lo\n ip address {n['lo']}/32\nexit\n!\n"
    conf += (f"interface {port['name']}\n description the peering LAN\n ip address {port['addr']}/{port['plen']}\n"
             f" ipv6 address {six(port['addr'])}/{plen6(port['plen'])}\nexit\n!\n")
    conf += f"rpki\n rpki retry_interval 30\n rpki cache tcp {rp} 3323 preference 1\nexit\n!\n"
    conf += "route-map RS-IN deny 5\n match rpki invalid\nexit\nroute-map RS-IN permit 10\nexit\n!\nroute-map RS-OUT permit 10\nexit\n!\n"
    s = f"router bgp {n['asn']}\n bgp router-id {n['lo']}\n no bgp default ipv4-unicast\n bgp log-neighbor-changes\n"
    for m in members:
        p = lab.nodes[m["node"]]
        s += (f" neighbor {m['ip']} remote-as {p['asn']}\n neighbor {m['ip']} description {p['name']}\n"
              f" neighbor {six(m['ip'])} remote-as {p['asn']}\n neighbor {six(m['ip'])} description {p['name']} (IPv6)\n")
    for af, fam in (("ipv4 unicast", 4), ("ipv6 unicast", 6)):
        s += f" !\n address-family {af}\n"
        for m in members:
            a = m["ip"] if fam == 4 else six(m["ip"])
            s += (f"  neighbor {a} activate\n  neighbor {a} route-server-client\n"
                  f"  neighbor {a} route-map RS-IN in\n  neighbor {a} route-map RS-OUT out\n"
                  # FRR re-applies `match rpki` to new RPKI data only with the routes kept (Gitea #189)
                  f"  neighbor {a} soft-reconfiguration inbound\n")
        s += " exit-address-family\n"
    conf += s + "exit\n!\n"
    init = ("#!/bin/sh\n# Generated by scripts/labgen (internet_roles): no default route but the peering LAN's.\n"
            "ip route del default dev eth0 2>/dev/null\n" + RPKI_REFILTER)
    return {"conf": conf, "init": init}


# ------------------------------------------------------------------ hosts
def role_ixp_switch(n, lab):
    ports = [i["name"] for i in n["ifaces"]]
    s = (f"# Generated by scripts/labgen (internet_roles): {n['name']}, the IXP's peering LAN: one bridge over every port\n"
         "ip link add ixp type bridge\nip link set ixp type bridge mcast_snooping 0\n"
         + "".join(f"ip link set {p} mtu 1500\nip link set {p} master ixp\nip link set {p} up\n" for p in ports)
         + "ip link set ixp up\n")
    return {"conf": s, "node": QUIET}


def _addr(n, lab, nic, default=True):
    seg = nic["segment"]
    s = f"ip link set {nic['iface']} mtu 1500\nip link set {nic['iface']} up\n"
    if nic.get("addr"):
        s += f"ip addr add {nic['addr']}/{nic['plen']} dev {nic['iface']}\n"
        a6 = lan6(lab, seg, nic["addr"])
        if a6[1]:
            s += f"ip -6 addr add {a6[1]}/{a6[0].split('/')[1]} dev {nic['iface']} nodad\n"
        if default:
            s += f"ip route del default 2>/dev/null\nip route add default via {nic['gw']}\n"
            if a6[1] and (lab.spec["blocks"].get(seg["block"]) or {}).get("kind") != "ixp":
                s += f"ip -6 route add default via {lan6(lab, seg, nic['gw'])[1]}\n"
    return s


NGINX = """user nginx;
worker_processes 1;
error_log /var/log/nginx/error.log;
pid /run/nginx.pid;
events {{ worker_connections 256; }}
http {{
  proxy_cache_path /var/cache/nginx/shop keys_zone=shop:10m max_size=100m inactive=10m;
  log_format cdn '$remote_addr "$request" $status cache=$upstream_cache_status $request_time s';
  access_log /var/log/nginx/access.log cdn;
  server {{
    listen 80;
    listen [::]:80;
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name {zone} www.{zone};
    ssl_certificate /etc/nginx/shop.crt;
    ssl_certificate_key /etc/nginx/shop.key;
    add_header X-Served-By {name} always;
    add_header X-Cache $upstream_cache_status always;
    location / {{
      proxy_pass http://{origin};
      proxy_set_header Host www.{zone};
      proxy_cache shop;
      proxy_cache_valid 200 30s;
    }}
  }}
}}
"""


def role_host(n, lab):
    v = n["vars"]
    app = v.get("app")
    nics = n["nics"]
    s = f"# Generated by scripts/labgen (internet_roles): {n['name']} ({app}).\n"
    if True:   # Docker's IPv6 default on eth0 would win over the lab's (same metric)
        s += "ip -6 route del default dev eth0 2>/dev/null\n"
    if app != "user":
        s += "sysctl -qw net.ipv6.conf.all.disable_ipv6=0\n" + _addr(n, lab, nics[0])
        for nic in nics[1:]:
            s += _addr(n, lab, nic, default=False)
    dns = lab.spec["dns"]
    zone = dns["zone"]
    node = None
    if app == "cache":
        a4, a6 = bvars(lab, n["block"])["anycast_ip"]
        origin = dns["records"]["origin"][0]
        s += (f"# the anycast address: every cache has it, and BGP brings each user to the nearest\n"
              f"ip addr add {a4}/32 dev lo\nip -6 addr add {a6}/128 dev lo\n"
              f"# a certificate for www.{zone}, made here, signed by no one: users' curl runs with -k\n"
              "mkdir -p /etc/nginx /var/cache/nginx/shop /var/log/nginx /run/nginx && chown nginx /var/cache/nginx/shop\n"
              f"openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj /CN=www.{zone} "
              f"-addext subjectAltName=DNS:www.{zone},DNS:{zone} -keyout /etc/nginx/shop.key -out /etc/nginx/shop.crt 2>/dev/null\n"
              f"cat > /etc/nginx/shop.conf <<'CONF'\n{NGINX.format(zone=zone, name=n['name'], origin=origin)}CONF\n"
              "nginx -c /etc/nginx/shop.conf\n")
        node = QUIET
    elif app == "origin":
        s += (f"# the origin: the page every cache fetches and keeps for 30 s (nf-services serves /srv on port 80)\n"
              f"cat > /srv/index.html <<'HTML'\n<html><body><h1>shop.example</h1><p>The home page, from the origin "
              f"({n['name']}).</p></body></html>\nHTML\nhead -c 300000 /dev/urandom > /srv/hero.jpg\n")
    elif app == "game":
        port = v.get("port", 27015)
        s += (f"# a game server: every player sends its moves over UDP {port} many times a second, and the server\n"
              "# answers each with the game's state (here it echoes them: the size and rate are what matter)\n"
              f"setsid nohup socat UDP6-LISTEN:{port},ipv6only=0,fork,reuseaddr EXEC:cat >/var/log/game.log 2>&1 < /dev/null &\n")
    elif app == "authoritative":
        recs = "".join(f"{name:<8} {'AAAA' if isv6(a) else 'A':<5} {a}\n" for name, addrs in dns["records"].items() for a in addrs)
        recs += "".join(f"ns{k + 1:<6} A     {a}\n" for k, a in enumerate(dns["servers"]))
        s += (f"# authoritative for {zone} (nsd)\nmkdir -p /etc/nsd\ncat > /etc/nsd/nsd.conf <<'CONF'\nserver:\n  ip-address: 0.0.0.0\n"
              "  ip-address: ::0\n  zonesdir: /etc/nsd\n  pidfile: /run/nsd.pid\n  username: \"\"\n  database: \"\"\n  verbosity: 1\n"
              f"zone:\n  name: \"{zone}.\"\n  zonefile: {zone}.zone\nCONF\n"
              f"cat > /etc/nsd/{zone}.zone <<'ZONE'\n$TTL 60\n@        SOA   ns1.{zone}. hostmaster.{zone}. 1 3600 600 86400 60\n"
              f"@        NS    ns1\n@        NS    ns2\n{recs}ZONE\nnsd -c /etc/nsd/nsd.conf\n")
        node = QUIET
    elif app == "resolver":
        stubs = "".join(f"  stub-addr: {a}\n" for a in dns["servers"])
        s += ("# the ISP's recursive resolver (unbound); the lab has no root servers, so it asks the zone's own\n"
              f"# servers directly (a stub zone) for {zone}\ncat > /etc/unbound/unbound.conf <<'CONF'\nserver:\n"
              "  interface: 0.0.0.0\n  interface: ::0\n  access-control: 0.0.0.0/0 allow\n  access-control: ::/0 allow\n"
              "  module-config: \"iterator\"\n  do-ip6: yes\n  username: \"\"\n  chroot: \"\"\n  use-syslog: no\n"
              "  logfile: /var/log/unbound.log\n  verbosity: 1\n  log-queries: yes\n  cache-max-ttl: 60\n"
              f"stub-zone:\n  name: \"{zone}.\"\n{stubs}CONF\nunbound -c /etc/unbound/unbound.conf\n")
        node = QUIET
    elif app == "rpki":
        roas = []
        for b in lab.spec["blocks"].values():
            bv = b.get("vars") or {}
            for p in bv.get("aggregates") or []:
                net = ipaddress.ip_network(p)
                if net.subnet_of(ipaddress.ip_network("198.18.0.0/15") if net.version == 4 else ipaddress.ip_network("2001:db8::/32")):
                    roas.append({"prefix": p, "maxLength": net.prefixlen, "asn": f"AS{bv['asn']}", "ta": "lab"})
        roas += [{"prefix": r["prefix"], "maxLength": r["maxLength"], "asn": f"AS{r['asn']}", "ta": "lab"} for r in lab.spec["roas"]]
        body = json.dumps({"metadata": {"counts": len(roas), "generated": 1764547200, "valid": 4102444800}, "roas": roas}, indent=1)
        s += ("# the RPKI validator: serves these ROAs to routers over RTR (TCP 3323). A real validator builds\n"
              "# the list by fetching and checking the five RIRs' signed objects; this one is given it.\n"
              f"mkdir -p /etc/rpki\ncat > /etc/rpki/roas.json <<'JSON'\n{body}\nJSON\n"
              "setsid nohup stayrtr -bind :3323 -cache /etc/rpki/roas.json -checktime=false -refresh 60 "
              ">/var/log/stayrtr.log 2>&1 < /dev/null &\n")
        node = QUIET
    elif app == "user":
        nic = nics[0]
        s += ("# a home user: an address by DHCP from the BNG (CGNAT space), IPv6 by router advertisement\n"
              f"sysctl -qw net.ipv6.conf.all.disable_ipv6=0\nsysctl -qw net.ipv6.conf.{nic['iface']}.accept_ra=2\n"
              f"sysctl -qw net.ipv6.conf.{nic['iface']}.autoconf=1\nip link set {nic['iface']} mtu 1500\nip link set {nic['iface']} up\n"
              f"ip route del default 2>/dev/null\n"
              "# Docker bind-mounts /etc/resolv.conf, so udhcpc's own script can't replace it (mv): write it in place\n"
              "cat > /usr/local/bin/udhcpc-lab <<'SH'\n#!/bin/sh\n/usr/share/udhcpc/default.script \"$@\" 2>/dev/null\n"
              "case \"$1\" in bound|renew) [ -n \"$dns\" ] && for d in $dns; do echo \"nameserver $d\"; done > /etc/resolv.conf ;; esac\n"
              "exit 0\nSH\nchmod +x /usr/local/bin/udhcpc-lab\n"
              f"udhcpc -i {nic['iface']} -b -p /run/udhcpc.pid -s /usr/local/bin/udhcpc-lab >/var/log/udhcpc.log 2>&1\n")
        # Both address families every round: curl alone prefers IPv6, and the CGNAT story is IPv4 (#68)
        s += _bg("browse", f"""# opening https://www.{zone}/ every 10 s, as a browser would: DNS, then TCP and TLS, then HTTP, over IPv4 and IPv6
while :; do
  for af in -4 -6; do
    curl $af -sk -o /dev/null --max-time 8 -w '%{{time_namelookup}} dns, %{{time_connect}} tcp, %{{time_appconnect}} tls, %{{time_total}} total: %{{http_code}} from %{{remote_ip}}\\n' https://www.{zone}/
  done
  sleep 10
done""")
        if v.get("game"):   # a player: 20 moves a second to the game server, as long as the lab runs
            g = v["game"]
            s += _bg("play", f"""# playing an online game: 20 updates a second to {g['server']} (UDP {g.get('port', 27015)}), each answered
while :; do
  while :; do echo move; sleep 0.05; done | socat - UDP4:{g['server']}:{g.get('port', 27015)} >/dev/null
  sleep 2
done""")
        node = QUIET
    s += host_multicast(n, lab)
    return {"conf": s, **({"node": node} if node else {})}


TV = """#!/bin/sh
# tv: watch a multicast channel, as a set-top box does. Joining a group makes the kernel send an IGMP
# report; the router on the LAN then joins the group's tree with PIM. Leaving sends an IGMP leave.
#   tv on GROUP [SOURCE]   watch GROUP (from SOURCE only: an SSM channel, IGMPv3); stops any other channel
#   tv zap GROUP [SOURCE]  watch GROUP for a minute, then go back to the channel that was on
#   tv off                 stop watching
#   tv                     what is on, and the last few seconds' packets
case "$1" in
  on)  pkill -f "iperf -s -u -B" 2>/dev/null; sleep 1
       setsid nohup iperf -s -u -B "$2" ${3:+-H $3} -i 5 >/var/log/tv.log 2>&1 </dev/null &
       echo "$2 ${3:-any source}" >/run/tv; echo "$2 $3" >/run/tv.args; echo "watching $2${3:+ from $3}" ;;
  zap) prev=$(cat /run/tv.args 2>/dev/null); pkill -f "tv-zap-back" 2>/dev/null
       "$0" on "$2" $3
       setsid nohup sh -c "sleep 60; if [ -n '$prev' ]; then $0 on $prev; else $0 off; fi" tv-zap-back >/dev/null 2>&1 </dev/null &
       echo "back to ${prev:-nothing} in 60 s" ;;
  off) pkill -f "iperf -s -u -B" 2>/dev/null; rm -f /run/tv /run/tv.args; echo "tv off" ;;
  *)   echo "on: $(cat /run/tv 2>/dev/null || echo nothing)"; tail -n 3 /var/log/tv.log 2>/dev/null ;;
esac
"""


def host_multicast(n, lab):
    """Senders (vars.send: groups, sent forever) and viewers (vars.tv: [group, source]) in a multicast AS."""
    v = n["vars"]
    m = bvars(lab, n["block"]).get("multicast")
    s = ""
    if v.get("send"):
        s += ("# the streams: 16 kbit/s each (10 packets of 200 bytes a second), TTL 16, forever\n"
              f"for g in {' '.join(v['send'])}; do\n"
              "  setsid nohup sh -c \"while :; do iperf -c $g -u -T 16 -b 16k -l 200 -t 600; sleep 1; done\" "
              ">/dev/null 2>&1 </dev/null &\ndone\n")
    if m and not v.get("send"):
        up = n["nics"][0]["iface"]
        s += f"cat > /usr/local/bin/tv <<'TV'\n{TV}TV\nchmod +x /usr/local/bin/tv\n"
        if m.get("igmp") == 2:
            s += f"# this network's routers speak IGMPv2: no source lists, so no SSM channels\nsysctl -qw net.ipv4.conf.{up}.force_igmp_version=2\n"
        if v.get("tv"):
            # wait for the default route too: iperf's join fails (No such device) before DHCP sets it (#614)
            s += (f"# watching {v['tv'][0]} from boot on (once the address and default route are up)\n"
                  f"setsid nohup sh -c 'sleep 20; for i in $(seq 60); do ip -4 route show default | grep -q . && break; "
                  f"sleep 2; done; tv on {' '.join(v['tv'])}' >/dev/null 2>&1 </dev/null &\n")
    return s
