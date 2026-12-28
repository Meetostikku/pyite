"""Site-to-site VPN connections on a transit gateway, as platform-cloud-connect-hybrid-vpn builds them by hand: two
route-based IPsec tunnels (IKEv2, pre-shared keys, XFRM interfaces) from the transit gateway's hub node to the
customer gateway, each with an eBGP session over its inside addresses.

A tunnel's inside range and key come from the VPN connection's own tunnel options when it was created with them
(Options.TunnelOptions: tunnel1_inside_cidr, tunnel1_preshared_key in OpenTofu; moto keeps them with patch 20,
Gitea #1853), else from the lab's map, else each is derived from the connection's id, the same on every pass. The
tunnels' outside addresses always come from the lab's map: moto's are placeholders that no lab node holds. The cloud side takes the first address of each inside /30, the customer side the second,
as in AWS. `cloudsync config <vpn id>` prints what the customer side needs (AWS's "download configuration")."""
from __future__ import annotations

import hashlib
import ipaddress

from .aws import name
from .items import Item, Plan, vtysh
from .world import World, table_name

FROM_PEERS, PROPAGATION = "PYITE-FROM-PEERS", "PYITE-TGW-PROPAGATION"      # sync2:net (#1587)


def tunnels(vpn: dict, m: dict, index: int) -> list[dict]:
    out = []
    api = list((vpn.get("Options") or {}).get("TunnelOptions") or [])      # #1853: what the code asked for
    for i, t in enumerate(m.get("tunnels", [])[:2]):
        o = api[i] if i < len(api) else {}
        inside = o.get("TunnelInsideCidr") or t.get("inside") or f"169.254.{10 + index}.{4 * i}/30"
        net = ipaddress.ip_network(inside)
        psk = o.get("PreSharedKey") or t.get("psk") or \
            "pyite-" + hashlib.sha256(f"{vpn['VpnConnectionId']}/{i}".encode()).hexdigest()[:20]
        out.append({"n": i + 1, "addr": t["addr"], "port": t.get("port", m.get("port", "eth9")),
                    "prefix": t.get("prefix", 24), "inside": inside,
                    "cloud": str(net.network_address + 1), "customer": str(net.network_address + 2), "psk": psk,
                    "if_id": 100 + 10 * index + i + 1, "dev": f"vpn{index}t{i + 1}"})
    return out


def connections(w: World) -> list[tuple[dict, dict, dict, list[dict]]]:
    """(VPN connection, its map entry, its customer gateway, its tunnels), for VPNs on a mapped transit gateway."""
    out = []
    cgws = {c["CustomerGatewayId"]: c for c in w.s["customer_gateways"]}
    for v in sorted(w.s["vpn_connections"], key=lambda x: x["VpnConnectionId"]):
        cgw = cgws.get(v.get("CustomerGatewayId", ""), {})
        m = w.lab["vpn_connections"].get(name(v)) or w.lab["vpn_connections"].get(name(cgw))
        if not m:
            w.warn(f"VPN connection {v['VpnConnectionId']} ({name(v) or name(cgw) or 'no Name tag'}): not in the "
                   "lab's map")
            continue
        if not v.get("TransitGatewayId") or not w.hub(v["TransitGatewayId"]):
            w.warn(f"VPN connection {v['VpnConnectionId']}: only VPNs on a transit gateway are modeled")
            continue
        # sync2:net (#1590): the index (device names, if_ids, default inside ranges) is kept in the numbers file, so
        # a new VPN never renumbers one whose tunnels are up; the first VPN gets 0, as before
        idx = w.numbers.get(f"vpn {v['VpnConnectionId']}", 0)
        out.append((v, m, cgw, tunnels(v, m, idx)))
    return sorted(out, key=lambda x: x[3][0]["if_id"] if x[3] else 0)


def config_text(w: World, v: dict, cgw: dict, ts: list[dict]) -> str:
    tgw = next((t for t in w.s["tgws"] if t["TransitGatewayId"] == v["TransitGatewayId"]), {})
    asn = (tgw.get("Options") or {}).get("AmazonSideAsn", 64512)
    lines = [f"# {v['VpnConnectionId']}: site-to-site VPN to customer gateway {cgw.get('CustomerGatewayId')} "
             f"({cgw.get('IpAddress')}, AS {cgw.get('BgpAsn')}) on {v['TransitGatewayId']} (AS {asn})",
             "# IKEv2, pre-shared key, proposals aes256-sha256-modp2048; route-based (0.0.0.0/0 both ways); BGP over "
             "each tunnel's inside addresses", ""]
    for t in ts:
        lines += [f"tunnel {t['n']}:", f"  cloud outside address    {t['addr']}",
                  f"  customer outside address {cgw.get('IpAddress')}", f"  pre-shared key           {t['psk']}",
                  f"  inside range             {t['inside']}  (cloud {t['cloud']}, customer {t['customer']})",
                  f"  BGP                      neighbor {t['cloud']} remote-as {asn}; hold time 30", ""]
    return "\n".join(lines)


def build(w: World, plan: Plan) -> None:
    for v, m, cgw, ts in connections(w):
        vid, tid = v["VpnConnectionId"], v["TransitGatewayId"]
        hub = w.hub(tid)
        tgw = next(t for t in w.s["tgws"] if t["TransitGatewayId"] == tid)
        asn = (tgw.get("Options") or {}).get("AmazonSideAsn", 64512)
        att = next((a for a in w.s["tgw_attachments"] if a.get("ResourceType") == "vpn" and a.get("ResourceId") == vid),
                   {})
        aid = att.get("TransitGatewayAttachmentId", "")
        assoc = w.associated_table(aid)
        vrf = table_name(assoc) if assoc else "tgw-none"
        plan.files[f"{vid}.txt"] = config_text(w, v, cgw, ts)
        for t in ts:
            port = t["port"]
            plan.add(hub, Item(f"vpn outside {t['addr']}", [f"ip link set {port} up",
                                                            f"ip addr replace {t['addr']}/{t['prefix']} dev {port}"],
                               [f"ip addr del {t['addr']}/{t['prefix']} dev {port}"], why=f"{vid} tunnel {t['n']}"))
            plan.add(hub, Item(f"vpn tunnel {t['dev']}", [
                f"ip link show {t['dev']} >/dev/null 2>&1 || ip link add {t['dev']} type xfrm dev {port} "
                f"if_id {t['if_id']}", f"ip link set {t['dev']} master {vrf}",
                f"ip addr replace {t['cloud']}/30 dev {t['dev']}", f"ip link set {t['dev']} up"],
                [f"ip link del {t['dev']}"], why=f"{vid} tunnel {t['n']} ({aid}, associated with {vrf})"))
        conf = ["connections {"]
        secrets = ["secrets {"]
        for t in ts:
            conf += [f"  {vid}-t{t['n']} {{", "    version = 2", f"    local_addrs = {t['addr']}",
                     f"    remote_addrs = {cgw.get('IpAddress')}", "    proposals = aes256-sha256-modp2048",
                     f"    local {{ auth = psk\n            id = {t['addr']} }}",
                     f"    remote {{ auth = psk\n             id = {cgw.get('IpAddress')} }}",
                     "    children {", f"      t{t['n']} {{", "        local_ts = 0.0.0.0/0", "        remote_ts = 0.0.0.0/0",
                     f"        if_id_in = {t['if_id']}", f"        if_id_out = {t['if_id']}",
                     "        esp_proposals = aes256-sha256-modp2048", "        dpd_action = restart",
                     "        start_action = trap", "      }", "    }", "    dpd_delay = 10s", "  }"]
            secrets += [f"  ike-{vid}-t{t['n']} {{", f"    id-1 = {t['addr']}", f"    id-2 = {cgw.get('IpAddress')}",
                        f"    secret = \"{t['psk']}\"", "  }"]
        text = "\n".join(conf + ["}"] + secrets + ["}"])
        # start charon only if none answers: `pgrep -x charon` never matches in pyite/frr, so a re-apply started a
        # second one that took over the vici socket (#1550)
        plan.add(hub, Item(f"vpn ipsec {vid}", [
            "mkdir -p /etc/swanctl/conf.d /etc/strongswan.d",
            "printf 'charon {\\n  install_routes = no\\n}\\n' > /etc/strongswan.d/pyite.conf",
            f"cat > /etc/swanctl/conf.d/{vid}.conf <<'CFG'\n{text}\nCFG",
            "swanctl --stats >/dev/null 2>&1 || { (/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &); "
            "sleep 1; }", "swanctl --load-all >/dev/null"],
            [f"rm -f /etc/swanctl/conf.d/{vid}.conf", "swanctl --load-all >/dev/null 2>&1 || true"],
            why=f"{vid}: two IKEv2 tunnels to {cgw.get('IpAddress')}"))
        # sync2:net (#1590): one router id per VRF, from its lowest-index VPN (a second VPN no longer resets the VRF)
        if f"bgp router-id {vrf}" not in plan.nodes.get(hub, {}):
            plan.add(hub, Item(f"bgp router-id {vrf}", [vtysh(f"router bgp {asn} vrf {vrf}",
                                                               "bgp router-id " + ts[0]["cloud"])],
                               [vtysh(f"router bgp {asn} vrf {vrf}", "no bgp router-id")],
                               why=f"{vrf}: BGP router id, from {vid} tunnel 1"))
        bgp = [f"router bgp {asn} vrf {vrf}", "no bgp ebgp-requires-policy"] + \
              [x for t in ts for x in (f"neighbor {t['customer']} remote-as {cgw.get('BgpAsn')}",
                                       f"neighbor {t['customer']} timers 10 30")] + \
              ["address-family ipv4 unicast", "redistribute kernel", "exit-address-family"]
        plan.add(hub, Item(f"vpn bgp {vid}", [vtysh(*bgp)],
                           [vtysh(*[f"router bgp {asn} vrf {vrf}"] + [f"no neighbor {t['customer']}" for t in ts])],
                           why=f"{vid}: eBGP with AS {cgw.get('BgpAsn')} over both tunnels, in {vrf}"))
        # a static route to the VPN's attachment: into tunnel 1, toward the customer's inside address. The kernel
        # route outranks the BGP routes in the same VRF, as AWS puts a static route above propagated ones (#1553).
        # Which tunnel AWS uses for one is not documented; tunnel 1 is this lab's choice.
        for rt in w.s["tgw_route_tables"]:
            if rt["TransitGatewayId"] != tid:
                continue
            n, other = w.numbers.get(rt["TransitGatewayRouteTableId"], 200), table_name(rt)
            for route in rt.get("Routes", []):
                ta = route.get("TransitGatewayAttachments") or []
                ta = [ta] if isinstance(ta, dict) else ta
                dst = route.get("DestinationCidrBlock")
                if not dst or route.get("Type", "static") != "static" or \
                        (ta[0] if ta else {}).get("TransitGatewayAttachmentId") != aid:
                    continue
                t1 = ts[0]
                plan.add(hub, Item(f"route vrf {n} {dst}", [
                    f"ip route replace {dst} via {t1['customer']} dev {t1['dev']} onlink table {n}"],
                    [f"ip route del {dst} table {n}"],
                    why=f"{rt['TransitGatewayRouteTableId']} ({other}): static route to {aid} ({vid}, tunnel 1)"))
        # propagation of the VPN attachment: the BGP-learned ranges into each route table it propagates to
        for rt in w.s["tgw_route_tables"]:
            if rt["TransitGatewayId"] != tid or not any(
                    p.get("TransitGatewayAttachmentId") == aid and p.get("State", "enabled") == "enabled"
                    for p in rt.get("Propagations", [])):
                continue
            other = table_name(rt)
            if other == vrf:
                continue
            # sync2:net (#1587): only what the VPN's BGP peers sent propagates, not the VPN table's own redistributed
            # kernel routes (other VPCs' ranges, static routes): those have an empty AS path
            plan.add(hub, Item(f"vpn propagate {vid} {other}", [vtysh(
                f"bgp as-path access-list {FROM_PEERS} deny ^$", f"bgp as-path access-list {FROM_PEERS} permit .*",
                f"route-map {PROPAGATION} permit 10", f"match as-path {FROM_PEERS}", "exit",
                f"router bgp {asn} vrf {other}", "address-family ipv4 unicast", f"import vrf route-map {PROPAGATION}",
                f"import vrf {vrf}",
                "exit-address-family")], [vtysh(f"router bgp {asn} vrf {other}", "address-family ipv4 unicast",
                                                f"no import vrf {vrf}", "exit-address-family")],
                why=f"{rt['TransitGatewayRouteTableId']} ({other}): propagated from {aid} (BGP routes of {vid})"))
