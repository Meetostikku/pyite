"""FRR and Linux role renderers for labgen (scripts/labgen/labgen.py).

One function per role, `role_<name>(node, lab) -> {"conf": text, "init": text, "node": {...}}`:

  dc-fabric     a Clos switch with no hosts (spine, super-spine, core): eBGP underlay, passes EVPN on
  dc-leaf       a VTEP: the above plus VRFs, L3 VNIs, L2 VNIs with an anycast gateway for its hosts
  dc-border     a border leaf: vars.wan = vpn (inter-DC EVPN Type-5 over a provider VPN) or
                internet (the DC's Internet edge, VRF-lite to an ISP, public announcements)
  isp-pe        provider edge of an MPLS L3VPN: IS-IS, LDP, iBGP VPNv4, a customer VRF
  isp-router    an Internet provider's router: IS-IS, iBGP, eBGP to customers (default only) and peers
  edge-router   a customer's router on one ISP: eBGP, announces its LAN
  host          a Linux host: address, gateway, and an application from vars.app

Everything a role needs comes from the node (name, asn, lo, ifaces with peers and addresses), its
vars (block vars, tier vars, per-node vars from the spec) and the spec's shared sections (evpn).
"""
from __future__ import annotations

import ipaddress

ANYCAST_MAC = "00:00:5e:00:01:01"


# ------------------------------------------------------------------ shared pieces
def header(n, defaults="datacenter"):
    return (f"frr version 10.4\nfrr defaults {defaults}\nhostname {n['name']}\n"
            f"service integrated-vtysh-config\n!\n")


def iface_block(n, isis=False, skip_vrf_ifaces=False):
    out = []
    if n.get("lo"):
        out.append(f"interface lo\n ip address {n['lo']}/32\n" + (" ip router isis core\n isis passive\n" if isis else "") + "exit\n!\n")
    for i in n["ifaces"]:
        if i.get("host") and not i.get("addr"):
            out.append(f"interface {i['name']}\n description to {i['host']} (access port)\nexit\n!\n")
            continue
        if not i.get("addr"):
            continue
        vrf = f" vrf {i['vrf']}" if i.get("vrf") else ""
        s = f"interface {i['name']}{vrf}\n description to {i['peer']}\n ip address {i['addr']}/{i['plen']}\n"
        if isis and i["link"].get("kind") == "core":
            s += " ip router isis core\n isis network point-to-point\n no isis hello padding\n"
        out.append(s + "exit\n!\n")
    return "".join(out)


def peer_asn(lab, me, i):
    """The AS a neighbour speaks on this link: a DC border talks to its ISP with the DC's public AS."""
    p = lab.nodes[i["peer"]]
    if i["link"].get("kind") in ("internet",) and p["vars"].get("public_asn") and p["role"] == "dc-border":
        return p["vars"]["public_asn"]
    return p["vars"].get("edge_asn") or p["asn"]


def fabric_ifaces(n):
    return [i for i in n["ifaces"] if i["link"].get("kind") == "fabric"]


def evpn_vrfs(lab, n):
    vrfs = lab.spec["evpn"]["vrfs"]
    want = n["vars"].get("vrfs") or list(vrfs)
    return [(v, vrfs[v]) for v in want]


def router_mac(lo):
    """One fixed router MAC per VTEP, the same for every VRF (locally administered, from the loopback),
    as hardware VTEPs use their system MAC. Fixed: a bridge otherwise takes a new MAC when its first port
    joins, after FRR may have advertised the old one (Gitea #42). Shared by VRFs: remote VTEPs keep one
    neighbour entry per VTEP address, so two router MACs for one VTEP would overwrite each other."""
    a = [int(x) for x in lo.split(".")]
    return f"02:00:{a[0]:02x}:{a[1]:02x}:{a[2]:02x}:{a[3]:02x}"


def vrf_init(vrfs, lo):
    s = ""
    for v, d in vrfs:
        t, vni = d["table"], d["l3vni"]
        s += (f"# VRF {v}: routing table {t}, L3 VNI {vni} (symmetric IRB)\n"
              f"ip link add {v} type vrf table {t}\nip link set {v} up\n"
              f"ip route replace unreachable default metric 4278198272 vrf {v}\n"
              f"ip link add br{vni} type bridge\nip link set br{vni} address {router_mac(lo)}\n"
              f"ip link set br{vni} addrgenmode none\nip link set br{vni} master {v}\n"
              f"ip link add vxlan{vni} type vxlan id {vni} local {lo} dstport 4789 nolearning\n"
              f"ip link set vxlan{vni} master br{vni} addrgenmode none\n"
              f"bridge link set dev vxlan{vni} learning off\n"
              f"ip link set vxlan{vni} up\nip link set br{vni} up\n")
    return s


def vrf_vni_conf(vrfs, statics=None):
    statics = statics or {}
    return "".join(f"vrf {v}\n vni {d['l3vni']}\n" + "".join(f" ip route {p} blackhole\n" for p in statics.get(v, []))
                   + "exit-vrf\n!\n" for v, d in vrfs)


def bgp_fabric(n, lab, v4_extra="", evpn_extra="", neigh_extra="", af_v4_neigh=""):
    lines = [f"router bgp {n['asn']}", f" bgp router-id {n['lo']}", " no bgp ebgp-requires-policy",
             " bgp bestpath as-path multipath-relax", " neighbor FABRIC peer-group"]
    for i in fabric_ifaces(n):
        lines += [f" neighbor {i['peer_addr']} remote-as {lab.nodes[i['peer']]['asn']}",
                  f" neighbor {i['peer_addr']} peer-group FABRIC",
                  f" neighbor {i['peer_addr']} description {i['peer']}"]
    s = "\n".join(lines) + "\n" + neigh_extra
    s += " !\n address-family ipv4 unicast\n  redistribute connected route-map LOOPBACK\n" + af_v4_neigh + " exit-address-family\n"
    s += " !\n address-family l2vpn evpn\n  neighbor FABRIC activate\n" + evpn_extra + " exit-address-family\nexit\n!\n"
    return "route-map LOOPBACK permit 10\n match interface lo\nexit\n!\n" + v4_extra + s


def bgp_vrf(n, v, d, af_v4="", evpn=""):
    return (f"router bgp {n['asn']} vrf {v}\n bgp router-id {n['lo']}\n no bgp ebgp-requires-policy\n"
            + (f" !\n address-family ipv4 unicast\n{af_v4} exit-address-family\n" if af_v4 else "")
            + f" !\n address-family l2vpn evpn\n{evpn}  route-target import {d['rt']}\n  route-target export {d['rt']}\n"
            + " exit-address-family\nexit\n!\n")


# ------------------------------------------------------------------ ECMP hash
HASH_FIELD_NAMES = {0x0001: "source address", 0x0002: "destination address", 0x0004: "protocol",
                    0x0010: "source port", 0x0020: "destination port"}


def ecmp_hash_init(n):
    """The kernel's ECMP hash on this switch (Gitea #538, #540). Every switch is a container on one
    Linux kernel, and before Linux 6.11 (net.ipv4.fib_multipath_hash_seed) the hash's seed is one for
    the whole machine: two switches that hash the same fields of a packet make the same choice, so a
    spine's choice follows its leaf's (hash polarization). Policy 3 hashes the fields named in
    fib_multipath_hash_fields, which is per network namespace (Linux 5.12+). Each tier gets its own set
    (tier var hash_fields, default 0x0037: addresses, protocol, ports), always with both ports so that
    flows (and the VXLAN source port) still spread; a field that differs between tiers makes the hash
    input differ, and so the choices stop following each other."""
    f = int(str(n["vars"].get("hash_fields", "0x0037")), 0)
    names = ", ".join(v for k, v in HASH_FIELD_NAMES.items() if f & k)
    return (f"# ECMP hash on fields 0x{f:04x}: {names}.\n"
            "# Every switch here shares one kernel and one hash seed: each tier hashes different fields,\n"
            "# or its choice would follow the tier below's.\n"
            f"sysctl -qw net.ipv4.fib_multipath_hash_fields=0x{f:04x}\nsysctl -qw net.ipv4.fib_multipath_hash_policy=3\n"
            f"sysctl -qw net.ipv6.fib_multipath_hash_fields=0x{f:04x}\nsysctl -qw net.ipv6.fib_multipath_hash_policy=3\n")


def uncached_encap():
    """Linux's VXLAN keeps one cached route per remote VTEP (dst_cache), so every flow to that VTEP would
    leave on the same uplink, whatever its source port. A packet with a mark skips the cache
    (ip_tunnel_dst_cache_usable in include/net/ip_tunnels.h), so the kernel looks the route up, and
    hashes, per packet, as a hardware VTEP does. nftables marks what is bridged (from a server, or out of
    a VXLAN tunnel) or routed here; tc is left to pyite-evpn-mh.sh, which owns the uplinks' tc filters and
    their marks 1 and 2: only an unmarked packet gets 0x10."""
    return ("# VXLAN caches one route per remote VTEP; a marked packet skips that cache, so each flow is hashed\n"
            "# onto an uplink by its own outer header (VXLAN source port included)\n"
            "nft -f - <<'NFT'\n" + "".join(
                f"table {fam} ecmp {{\n  chain pre {{\n    type filter hook prerouting priority 0; policy accept;\n"
                "    meta mark 0 meta mark set 0x10\n  }\n}\n" for fam in ("bridge", "ip")) + "NFT\n")


# ------------------------------------------------------------------ data center roles
def role_dc_fabric(n, lab):
    init = "#!/bin/sh\n# Generated by scripts/labgen: kernel settings of this switch.\n" + ecmp_hash_init(n)
    return {"conf": header(n) + iface_block(n) + bgp_fabric(n, lab), "init": init}


def leaf_segments(lab, n):
    """The segments this leaf serves (it has a host on them), with its access ports."""
    segs = {}
    for i in n["ifaces"]:
        if i.get("host") and i["link"].get("segment"):
            seg = lab.segments[i["link"]["segment"]]
            segs.setdefault(seg["vni"], (seg, []))[1].append(i["name"])
    return list(segs.values())


def role_dc_leaf(n, lab):
    vrfs = evpn_vrfs(lab, n)
    segs = leaf_segments(lab, n)
    l2rt = n["vars"]["l2rt_asn"]
    evpn = "  advertise-all-vni\n" + "".join(
        f"  vni {seg['vni']}\n   route-target import {l2rt}:{seg['vni']}\n   route-target export {l2rt}:{seg['vni']}\n  exit-vni\n"
        for seg, _ in segs)
    conf = header(n) + vrf_vni_conf(vrfs) + iface_block(n) + bgp_fabric(n, lab, evpn_extra=evpn)
    conf += "".join(bgp_vrf(n, v, d) for v, d in vrfs)
    init = "#!/bin/sh\n# Generated by scripts/labgen: this leaf's EVPN-VXLAN data plane (the kernel does the forwarding).\n"
    init += ecmp_hash_init(n)
    init += vrf_init(vrfs, n["lo"])
    for seg, ports in segs:
        vni, net = seg["vni"], seg["net"]
        init += (f"# segment {seg['name']}: {net} in VRF {seg['vrf']}, L2 VNI {vni}, anycast gateway {seg['gw']}\n"
                 f"ip link add br{vni} type bridge\nip link set br{vni} addrgenmode none\n"
                 f"ip link add vxlan{vni} type vxlan id {vni} local {n['lo']} dstport 4789 nolearning\n"
                 f"ip link set vxlan{vni} master br{vni} addrgenmode none\n"
                 f"bridge link set dev vxlan{vni} neigh_suppress on learning off\n")
        for p in ports:
            init += f"ip link set {p} mtu 1500\nip link set {p} master br{vni}\n"
        init += (f"ip link set vxlan{vni} up\nip link set br{vni} up\n"
                 f"ip link set br{vni} address {ANYCAST_MAC}\nip link set br{vni} master {seg['vrf']}\n"
                 f"ip addr replace {seg['gw']}/{net.prefixlen} dev br{vni}\n")
    init += uncached_encap()
    return {"conf": conf, "init": init}


def role_dc_border(n, lab):
    wan = n["vars"]["wan"]
    return border_vpn(n, lab) if wan == "vpn" else border_internet(n, lab)


def border_vpn(n, lab):
    """The DC's WAN gateway: underlay to the provider VPN, EVPN Type-5 to the other DCs' gateways.

    Inside the DC it originates the company aggregate per VRF (evpn.corp) so the
    leaves send every other site's traffic here; to the other DCs it originates only this DC's own
    aggregates. Routes learned from other DCs are tagged and never passed into the fabric: this border
    decapsulates and re-encapsulates (a gateway, RFC 9014 style) instead of stretching tunnels end to end.
    """
    v = n["vars"]
    vrfs = evpn_vrfs(lab, n)
    ev = lab.spec["evpn"]
    pe = next(i for i in n["ifaces"] if i["link"].get("kind") == "vpn")
    others = [m for m in lab.nodes.values() if m["role"] == "dc-border" and m["vars"].get("wan") == "vpn" and m is not n]
    own = {vn: v[f"{vn}_agg"] for vn, _ in vrfs}
    corp = ev["corp"]
    statics = {vn: [corp[vn], own[vn]] for vn, _ in vrfs}
    pl = [f"ip prefix-list SELF-LO seq 5 permit {n['lo']}/32"]
    pl += [f"ip prefix-list REMOTE-GATEWAYS seq {5 * (k + 1)} permit {m['lo']}/32" for k, m in enumerate(others)]
    pl += [f"ip prefix-list DCI-OWN seq {5 * (k + 1)} permit {own[vn]}" for k, (vn, _) in enumerate(vrfs)]
    pol = "\n".join(pl) + "\n!\n" + (
        f"bgp community-list standard FROM-OTHER-DC seq 5 permit {ev['dci_community']}\n!\n"
        "route-map PE-OUT permit 10\n match ip address prefix-list SELF-LO\nexit\n!\n"
        "route-map PE-IN permit 10\n match ip address prefix-list REMOTE-GATEWAYS\nexit\n!\n"
        "route-map FABRIC-V4-OUT deny 10\n match ip address prefix-list REMOTE-GATEWAYS\nexit\n"
        "route-map FABRIC-V4-OUT permit 20\nexit\n!\n"
        f"route-map DCI-IN permit 10\n match evpn route-type prefix\n set community {ev['dci_community']} additive\nexit\n!\n"
        "route-map DCI-OUT permit 10\n match evpn route-type prefix\n match ip address prefix-list DCI-OWN\nexit\n!\n"
        "route-map FABRIC-EVPN-OUT deny 10\n match community FROM-OTHER-DC\nexit\n"
        "route-map FABRIC-EVPN-OUT permit 20\nexit\n!\n")
    neigh = (f" neighbor {pe['peer_addr']} remote-as {lab.nodes[pe['peer']]['asn']}\n"
             f" neighbor {pe['peer_addr']} description {pe['peer']} (provider VPN)\n"
             " neighbor DCI peer-group\n neighbor DCI ebgp-multihop 16\n neighbor DCI update-source lo\n")
    for m in others:
        neigh += (f" neighbor {m['lo']} remote-as {m['asn']}\n neighbor {m['lo']} peer-group DCI\n"
                  f" neighbor {m['lo']} description {m['name']} (DCI)\n")
    v4 = (" neighbor FABRIC route-map FABRIC-V4-OUT out\n"
          f"  neighbor {pe['peer_addr']} route-map PE-IN in\n  neighbor {pe['peer_addr']} route-map PE-OUT out\n"
          "  no neighbor DCI activate\n")
    evpn = ("  neighbor FABRIC route-map FABRIC-EVPN-OUT out\n  neighbor DCI activate\n"
            "  neighbor DCI route-map DCI-IN in\n  neighbor DCI route-map DCI-OUT out\n  advertise-all-vni\n")
    conf = header(n) + vrf_vni_conf(vrfs, statics) + iface_block(n) + pol
    conf += bgp_fabric(n, lab, evpn_extra=evpn, neigh_extra=neigh, af_v4_neigh=" " + v4)
    for vn, d in vrfs:
        conf += bgp_vrf(n, vn, d, af_v4=f"  network {corp[vn]}\n  network {own[vn]}\n", evpn="  advertise ipv4 unicast\n")
    init = "#!/bin/sh\n# Generated by scripts/labgen: VRFs and L3 VNIs of this WAN gateway.\n" + ecmp_hash_init(n)
    init += vrf_init(vrfs, n["lo"])
    init += uncached_encap()   # it decapsulates and re-encapsulates
    return {"conf": conf, "init": init}


def border_internet(n, lab):
    """The DC's Internet edge: the ISP link is in VRF prod (VRF-lite); it announces the anycast service
    prefix and the DC's public block, takes a default route from the ISP and gives it to the fabric."""
    v = n["vars"]
    vrfs = evpn_vrfs(lab, n)
    vrf = v.get("internet_vrf", "prod")
    d = dict(vrfs)[vrf]
    isp = next(i for i in n["ifaces"] if i["link"].get("kind") == "internet")
    pub = ipaddress.ip_interface(v["public"])
    anycast = v["anycast"]
    statics = {vrf: [anycast]}
    pol = ("ip prefix-list DEFAULT seq 5 permit 0.0.0.0/0\n!\n"
           f"ip prefix-list ANNOUNCE seq 5 permit {anycast}\nip prefix-list ANNOUNCE seq 10 permit {pub.network}\n!\n"
           "route-map ISP-IN permit 10\n match ip address prefix-list DEFAULT\nexit\n!\n"
           "route-map ISP-OUT permit 10\n match ip address prefix-list ANNOUNCE\nexit\n!\n"
           "route-map TO-FABRIC permit 10\n match ip address prefix-list DEFAULT\nexit\n!\n")
    conf = header(n) + vrf_vni_conf(vrfs, statics) + iface_block(n) + pol + bgp_fabric(n, lab, evpn_extra="  advertise-all-vni\n")
    for vn, dd in vrfs:
        if vn != vrf:
            conf += bgp_vrf(n, vn, dd)
    ia = isp["peer_addr"]
    conf += (f"router bgp {n['asn']} vrf {vrf}\n bgp router-id {n['lo']}\n no bgp ebgp-requires-policy\n"
             f" neighbor {ia} remote-as {lab.nodes[isp['peer']]['asn']}\n"
             f" neighbor {ia} local-as {v['public_asn']} no-prepend replace-as\n"
             f" neighbor {ia} description {isp['peer']} (Internet transit)\n !\n address-family ipv4 unicast\n"
             f"  network {anycast}\n  network {pub.network}\n"
             f"  neighbor {ia} route-map ISP-IN in\n  neighbor {ia} route-map ISP-OUT out\n exit-address-family\n"
             f" !\n address-family l2vpn evpn\n  advertise ipv4 unicast route-map TO-FABRIC\n"
             f"  route-target import {d['rt']}\n  route-target export {d['rt']}\n exit-address-family\nexit\n!\n")
    init = "#!/bin/sh\n# Generated by scripts/labgen: VRFs and L3 VNIs, the ISP link in VRF " + vrf + ", the public block.\n"
    init += ecmp_hash_init(n)
    init += vrf_init(vrfs, n["lo"])
    init += (f"ip link set {isp['name']} master {vrf}\n"
             f"ip link add pub0 type dummy\nip link set pub0 master {vrf}\n"
             f"ip addr add {pub} dev pub0\nip link set pub0 up\n")
    init += uncached_encap()
    return {"conf": conf, "init": init}


# ------------------------------------------------------------------ provider roles
def isis_router(n):
    return (f"router isis core\n net 49.0001.0000.0000.{n['vars']['isis_area_id'] * 100 + n['attrs']['n']:04d}.00\n"
            " is-type level-2-only\n metric-style wide\nexit\n!\n")


def ibgp_mesh(n, lab, afs):
    peers = [m for m in lab.nodes.values() if m["block"] == n["block"] and m is not n and m.get("lo")]
    s = "".join(f" neighbor {m['lo']} remote-as {n['asn']}\n neighbor {m['lo']} update-source lo\n"
                f" neighbor {m['lo']} description {m['name']} (iBGP)\n" for m in peers)
    return s, peers


def role_isp_pe(n, lab):
    v = n["vars"]
    vrf, rt = v["vpn_vrf"], v["vpn_rt"]
    core = [i for i in n["ifaces"] if i["link"].get("kind") == "core"]
    ces = [i for i in n["ifaces"] if i["link"].get("kind") == "vpn"]
    conf = header(n, "traditional") + f"vrf {vrf}\nexit-vrf\n!\n" + iface_block(n, isis=True) + isis_router(n)
    conf += (f"mpls ldp\n router-id {n['lo']}\n ordered-control\n !\n address-family ipv4\n"
             f"  discovery transport-address {n['lo']}\n  label local allocate host-routes\n"
             + "".join(f"  interface {i['name']}\n  exit\n" for i in core) + " exit-address-family\nexit\n!\n")
    nb, peers = ibgp_mesh(n, lab, ["vpn"])
    conf += (f"router bgp {n['asn']}\n bgp router-id {n['lo']}\n no bgp default ipv4-unicast\n" + nb
             + " !\n address-family ipv4 vpn\n" + "".join(f"  neighbor {m['lo']} activate\n" for m in peers)
             + " exit-address-family\nexit\n!\n")
    conf += (f"router bgp {n['asn']} vrf {vrf}\n bgp router-id {n['lo']}\n no bgp ebgp-requires-policy\n"
             + "".join(f" neighbor {i['peer_addr']} remote-as {lab.nodes[i['peer']]['asn']}\n"
                       f" neighbor {i['peer_addr']} description {i['peer']} (VPN customer)\n" for i in ces)
             + f" !\n address-family ipv4 unicast\n  label vpn export auto\n  rd vpn export {n['lo']}:1\n"
             f"  rt vpn both {rt}\n  export vpn\n  import vpn\n exit-address-family\nexit\n!\n")
    init = (f"#!/bin/sh\n# Generated by scripts/labgen: the customer VRF {vrf} (MPLS L3VPN).\n"
            f"ip link add {vrf} type vrf table 100\nip link set {vrf} up\n"
            f"ip route add table 100 unreachable default metric 4278198272\n"
            + "".join(f"ip link set {i['name']} master {vrf}\n" for i in ces)
            + f"sysctl -qw net.mpls.conf.{vrf}.input=1\n")
    return {"conf": conf, "init": init}


def role_isp_router(n, lab):
    conf = header(n, "traditional") + iface_block(n, isis=True) + isis_router(n)
    custs = [i for i in n["ifaces"] if i["link"].get("kind") in ("internet", "customer")]
    peers_x = [i for i in n["ifaces"] if i["link"].get("kind") == "peering"]
    pol = "route-map NOTHING deny 10\nexit\n!\nroute-map ALL permit 10\nexit\n!\n"
    for i in custs:
        acc = i["link"].get("accept") or []
        tag = i["peer"].upper()
        pol += "".join(f"ip prefix-list {tag} seq {5 * (k + 1)} permit {p}\n" for k, p in enumerate(acc))
        pol += f"!\nroute-map FROM-{tag} permit 10\n match ip address prefix-list {tag}\nexit\n!\n"
    nb, ib = ibgp_mesh(n, lab, ["v4"])
    s = f"router bgp {n['asn']}\n bgp router-id {n['lo']}\n" + nb
    for i in custs + peers_x:
        s += (f" neighbor {i['peer_addr']} remote-as {peer_asn(lab, n, i)}\n"
              f" neighbor {i['peer_addr']} description {i['peer']} ({'customer' if i in custs else 'peer'})\n")
    s += " !\n address-family ipv4 unicast\n"
    s += "".join(f"  neighbor {m['lo']} next-hop-self\n" for m in ib)
    for i in custs:
        s += (f"  neighbor {i['peer_addr']} default-originate\n  neighbor {i['peer_addr']} route-map FROM-{i['peer'].upper()} in\n"
              f"  neighbor {i['peer_addr']} route-map NOTHING out\n")
    for i in peers_x:
        s += f"  neighbor {i['peer_addr']} route-map ALL in\n  neighbor {i['peer_addr']} route-map ALL out\n"
    s += " exit-address-family\nexit\n!\n"
    return {"conf": conf + pol + s}


def role_edge_router(n, lab):
    v = n["vars"]
    up = next(i for i in n["ifaces"] if i["link"].get("kind") == "customer")
    lans = [i for i in n["ifaces"] if i.get("host")]
    seg = lab.segments[lans[0]["link"]["segment"]]
    conf = header(n, "traditional") + (f"interface lo\n ip address {n['lo']}/32\nexit\n!\n" if n.get("lo") else "")
    conf += f"interface {up['name']}\n description to {up['peer']} (ISP)\n ip address {up['addr']}/{up['plen']}\nexit\n!\n"
    init = "#!/bin/sh\n# Generated by scripts/labgen: the users' LAN is one bridge over the access ports.\n"
    init += "ip route del default dev eth0 2>/dev/null   # the default route comes from the ISP, not management\n"
    init += "ip link add lan type bridge\n" + "".join(f"ip link set {i['name']} master lan\n" for i in lans)
    init += f"ip addr add {seg['gw']}/{seg['net'].prefixlen} dev lan\nip link set lan up\n"
    conf += (f"ip prefix-list LAN seq 5 permit {seg['net']}\n!\nroute-map ISP-OUT permit 10\n match ip address prefix-list LAN\nexit\n!\n"
             "route-map ISP-IN permit 10\nexit\n!\n"
             f"router bgp {v['edge_asn']}\n bgp router-id {n.get('lo') or up['addr']}\n"
             f" neighbor {up['peer_addr']} remote-as {lab.nodes[up['peer']]['asn']}\n"
             f" !\n address-family ipv4 unicast\n  network {seg['net']}\n"
             f"  neighbor {up['peer_addr']} route-map ISP-IN in\n  neighbor {up['peer_addr']} route-map ISP-OUT out\n"
             " exit-address-family\nexit\n!\n")
    return {"conf": conf, "init": init}


# ------------------------------------------------------------------ hosts
PG = "/var/lib/postgresql/data"


def _bg(name, body):
    """A small looping job, written to /usr/local/bin and started in the background."""
    return (f"cat > /usr/local/bin/{name} <<'JOB'\n#!/bin/bash\n{body.rstrip()}\nJOB\n"
            f"chmod +x /usr/local/bin/{name}\nsetsid nohup /usr/local/bin/{name} >/var/log/{name}.log 2>&1 < /dev/null &\n")


def role_host(n, lab):
    v = n["vars"]
    up = n["uplink"]
    s = (f"# Generated by scripts/labgen: {n['name']} ({v.get('app', 'host')}).\n"
         f"ip link set {up} mtu 1500\nip addr add {n['addr']}/{n['plen']} dev {up}\nip link set {up} up\n"
         f"ip route del default 2>/dev/null\nip route add default via {n['gw']}\n"
         f"# Talk to the gateway every 15 s, from boot on: the leaf learns this host from its ARP entry (EVPN\n"
         f"# Type 2), and with dozens of containers the kernel's shared neighbour table is big enough that idle\n"
         f"# entries are garbage-collected after a minute, which would withdraw the host from the fabric.\n"
         f"setsid sh -c 'while :; do ping -c 1 -W 1 {n['gw']} >/dev/null 2>&1; sleep 15; done' >/dev/null 2>&1 < /dev/null &\n")
    app = v.get("app")
    if app == "web":
        s += "# the anycast service: nf-services answers HTTP on port 80 with 'hello from <hostname>'\n"
    elif app == "db-primary":
        s += (f"# PostgreSQL primary: streams its write-ahead log to the standby in another DC\n"
              f"mkdir -p /run/postgresql && chown postgres:postgres /run/postgresql\n"
              f"su postgres -s /bin/sh -c 'initdb -D {PG} -A trust -U postgres' >/var/log/initdb.log 2>&1\n"
              f"cat >> {PG}/postgresql.conf <<'EOF'\nlisten_addresses = '*'\nwal_level = replica\nmax_wal_senders = 5\n"
              f"wal_keep_size = '256MB'\nshared_buffers = 16MB\nEOF\n"
              f"printf 'host all all 0.0.0.0/0 trust\\nhost replication all 0.0.0.0/0 trust\\n' >> {PG}/pg_hba.conf\n"
              f"su postgres -s /bin/sh -c 'pg_ctl -D {PG} -l /var/lib/postgresql/server.log start' >/dev/null\n"
              "psql -h 127.0.0.1 -U postgres -qc \"create role shop login; create role repl login replication;"
              " create role report login\"\n"
              "psql -h 127.0.0.1 -U postgres -qc 'create database shop owner shop'\n"
              "psql -h 127.0.0.1 -U shop -d shop -qc \"create table orders (id bigserial primary key, dc text,"
              " amount int, at timestamptz default now()); grant select on orders to report\"\n")
    elif app == "db-standby":
        s += _bg("pg-standby", f"""# PostgreSQL standby: copy the primary once it is reachable, then stream from it
mkdir -p /run/postgresql && chown postgres:postgres /run/postgresql
until su postgres -s /bin/sh -c 'pg_basebackup -h {v['primary']} -U repl -D {PG} -R -X stream -c fast'; do
  rm -rf {PG}; sleep 5
done
su postgres -s /bin/sh -c 'pg_ctl -D {PG} -l /var/lib/postgresql/server.log start'""")
    elif app == "db-writer":
        s += _bg("shop-writer", f"""# the shop application: one order a second into the primary database
until psql -h {v['db']} -U shop -d shop -qAtc 'select 1' >/dev/null 2>&1; do sleep 2; done
while :; do
  psql -h {v['db']} -U shop -d shop -qc "insert into orders (dc, amount) values ('{v.get('dc', '')}', (random()*100)::int)" >/dev/null 2>&1
  sleep 1
done""")
    elif app == "db-reader":
        s += _bg("shop-report", f"""# a reporting job: reads the order count every {v.get('every', 2)} s
while :; do
  PGCONNECT_TIMEOUT=3 psql -h {v['db']} -U {v.get('user', 'report')} -d shop -qAtc 'select count(*) from orders' 2>&1 | tail -1
  sleep {v.get('every', 2)}
done""")
    elif app == "browser":
        s += _bg("browse", f"""# a user browsing the anycast service every {v.get('every', 3)} s
while :; do curl -s -m 3 -o /dev/null -w '%{{http_code}} %{{time_total}}\\n' http://{v['url']}/; sleep {v.get('every', 3)}; done""")
    if v.get("down"):
        s += f"ip link set {up} down   # out of service\n"
    return {"conf": s}
