# External eBGP and EVPN Type 5 re-origination

## Scenario

`border1` now terminates Tenant A's Internet Protocol Virtual Routing and Forwarding (`ip-vrf tenant-a`) table and holds `leaf1`'s subnet `192.168.10.0/24`, while `wan1` (Autonomous System Number (ASN) `65200`) is waiting to peer over `10.0.100.0/31`. In this lab you bring up External Border Gateway Protocol (eBGP) inside `tenant-a` on `border1`, filter both directions, and watch `border1` re-originate `203.0.113.0/24` into Ethernet Virtual Private Network (EVPN) Route Type 5 so `h1` reaches `ext1`.

| Node | VRF / ASN | External peer | Advertised prefix |
|------|-----------|---------------|-------------------|
| `border1` | `tenant-a` / `65102` | `10.0.100.1` (`wan1`) | `192.168.10.0/24` |
| `wan1` | Global / `65200` | `10.0.100.0` (`border1`) | `203.0.113.0/24` (`ext1` `.10`) |

## Concepts for this lab

In lab 1 you terminated `ip-vrf tenant-a` on `border1` (`dc-reading-evpn-irb-border` covers the full border leaf architecture). Here you bring up **per-VRF external eBGP** and observe **EVPN Route Type 5 re-origination**.

### Two separate BGP instances on `border1`

`border1` runs two completely independent Border Gateway Protocol (BGP) instances in separate network instances. Inside `default`, fabric BGP maintains the `/31` eBGP underlay and the loopback Internal Border Gateway Protocol (iBGP) EVPN (`AFI 25 / SAFI 70`) sessions to `spine1` and `spine2`. Inside `network-instance tenant-a`, a second, tenant-scoped BGP instance runs plain Internet Protocol version 4 (IPv4) eBGP (`AS 65102`) over `ethernet-1/3.0` to `wan1` (`10.0.100.1`, `AS 65200`).

Keeping the external peering inside `network-instance tenant-a` ensures external prefixes never touch the underlay `default` table and lets each tenant enforce its own ASN, prefix filters, and maximum-prefix limits. Because Request for Comments (RFC) 8212 §4 enforces default-deny on eBGP sessions, `border1` requires explicit `import-wan` (matching `203.0.113.0/24`) and `export-tenant` (matching `192.168.10.0/24`) policies before a single prefix moves in either direction.

### Re-originating external eBGP into EVPN Route Type 5

`border1` acts as a two-way routing translator between external IPv4 eBGP and internal EVPN (RFC 9136 §4.4). In the inbound direction, `wan1` advertises `203.0.113.0/24` over IPv4 eBGP; `border1` accepts it via `import-wan` into `tenant-a`'s active route table, and `border1`'s `bgp-evpn` instance automatically **re-originates** it as an **EVPN Route Type 5** carrying Route Distinguisher `10.255.0.12:500`, Layer 3 Virtual Extensible LAN Network Identifier (L3 VNI) `50000`, Route Target `target:65500:50000`, `border1`'s Router's MAC (RMAC), and `border1`'s Virtual Extensible LAN Tunnel Endpoint (VTEP) loopback (`10.255.0.12`) as BGP next hop.

In the outbound direction, `border1` already holds `192.168.10.0/24` inside `tenant-a` from `leaf1`'s EVPN Route Type 5. Because `export-tenant` permits `192.168.10.0/24`, `border1` advertises it to `wan1` as a standard IPv4 eBGP prefix (`Next Hop 10.0.100.0`, `AS_PATH [65102]`) with all EVPN and VXLAN attributes stripped. Neither `leaf1` nor `wan1` needs to know the other's routing protocol or address space.

Notice why `leaf1` installs `203.0.113.0/24` with next hop `10.255.0.12` (`border1`'s VTEP loopback) instead of `10.0.100.1` (`wan1`'s link IP): the `default` underlay carries only fabric `/31` links and switch loopbacks, never external Wide Area Network (WAN) subnets. Rewriting the EVPN next hop to `10.255.0.12` lets `leaf1` resolve the route over its existing Equal-Cost Multi-Path (ECMP) underlay paths to `border1` cleanly.

### Reading the `show` output in this lab

On `wan1`, `show bgp ipv4 unicast` shows `*> 192.168.10.0/24` with `Next Hop 10.0.100.0` and `Path 65102 i`—ordinary IPv4 eBGP with no EVPN attributes exposed. On `leaf1`, `show network-instance tenant-a route-table ipv4-unicast summary` shows `203.0.113.0/24` with `Route Type: bgp-evpn` and `Next-hop (Type): 10.255.0.12/32 (indirect/vxlan)`. On `h1`, `traceroute -n -q1 -w1 203.0.113.10` shows `192.168.10.1` (`leaf1` Integrated Routing and Bridging (IRB)) → `10.0.100.1` (`wan1`) → `203.0.113.10` (`ext1`), while the spines remain invisible inside the VXLAN tunnel.

## Before you start

- `dc-border-leaf-vrf-lite-handoff`: `ip-vrf tenant-a` and L3 VNI `50000` on `border1`.
- `bgp-policy-communities-ingress-filters`: prefix lists and eBGP import/export policies.

## How a border leaf bridges IPv4 eBGP and EVPN

Watch how `border1` translates `wan1`'s IPv4 eBGP `UPDATE` into an EVPN Route Type 5 for `leaf1`, and exports `192.168.10.0/24` back out as IPv4 eBGP:

```show
title: Route exchange between wan1 (eBGP) and leaf1 (EVPN Type 5)
text: After Task 1, Live mode animates BGP messages on border1–wan1. Simulate shows external eBGP turning into EVPN Route Type 5.
live: {link: "border1:e1-3", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "External eBGP", color: "#1c7ed6"}
simulate:
  - {from: wan1, to: border1, label: "eBGP UPDATE 203.0.113.0/24", at: 0, color: "#1c7ed6"}
  - {path: [border1, spine1, leaf1], label: "EVPN Type 5: 203.0.113.0/24", at: 1.0, color: "#2b8a3e"}
  - {from: border1, to: wan1, label: "eBGP UPDATE 192.168.10.0/24", at: 2.0, color: "#1c7ed6"}
  - {path: [h1, leaf1, spine1, border1, wan1, ext1], label: "ICMP Echo → ext1", at: 3.2, color: "#e8590c"}
```

**Predict.** Once `border1` peers with `wan1` inside `tenant-a` and accepts `203.0.113.0/24`, what next hop will `leaf1` show for `203.0.113.0/24`—`wan1` (`10.0.100.1`) or `border1` (`10.255.0.12`)?

**Task 1.** On `border1`, create scoped policies `export-tenant` (`192.168.10.0/24`) and `import-wan` (`203.0.113.0/24`), and configure eBGP inside `network-instance tenant-a` (AS `65102`) peering with `wan1` (`10.0.100.1`, AS `65200`).

```on:border1
enter candidate
set / routing-policy prefix-set tenant-prefixes prefix 192.168.10.0/24 mask-length-range exact
set / routing-policy prefix-set wan-prefixes prefix 203.0.113.0/24 mask-length-range exact
set / routing-policy policy export-tenant statement 10 match prefix prefix-set tenant-prefixes
set / routing-policy policy export-tenant statement 10 action policy-result accept
set / routing-policy policy export-tenant default-action policy-result reject
set / routing-policy policy import-wan statement 10 match prefix prefix-set wan-prefixes
set / routing-policy policy import-wan statement 10 action policy-result accept
set / routing-policy policy import-wan default-action policy-result reject
set / network-instance tenant-a protocols bgp autonomous-system 65102
set / network-instance tenant-a protocols bgp router-id 10.255.0.12
set / network-instance tenant-a protocols bgp afi-safi ipv4-unicast admin-state enable
set / network-instance tenant-a protocols bgp group external peer-as 65200
set / network-instance tenant-a protocols bgp group external import-policy [ import-wan ]
set / network-instance tenant-a protocols bgp group external export-policy [ export-tenant ]
set / network-instance tenant-a protocols bgp neighbor 10.0.100.1 peer-group external
commit now
```

```vendors
eos:
  cmd: |
    router bgp 65102
     vrf tenant-a
      neighbor 10.0.100.1 remote-as 65200
      neighbor 10.0.100.1 route-map import-wan in
      neighbor 10.0.100.1 route-map export-tenant out
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

Verify the routes on `wan1` and `leaf1`, then ping and traceroute `ext1` from `h1`:

```on:wan1
show bgp ipv4 unicast
```

```on:leaf1
show network-instance tenant-a route-table ipv4-unicast summary
```

```bash on:h1
ping -c 4 -W 1 203.0.113.10
traceroute -n -q1 -w1 203.0.113.10
```

### What happened

`border1` bridged two routing worlds cleanly: `wan1` received `192.168.10.0/24` as ordinary IPv4 eBGP (`AS_PATH [65102]`), while `leaf1` received `203.0.113.0/24` as an EVPN Route Type 5 pointing at `border1`'s VTEP (`10.255.0.12`, L3 VNI `50000`). Compute leaf `leaf1` never needs to know `wan1`'s IP address or ASN.

<details class="deeper"><summary>Going deeper: SR Linux vs FRRouting Type 5 re-origination</summary>

On SR Linux, active eBGP routes inside an `ip-vrf` are automatically re-originated into EVPN Route Type 5 when `bgp-evpn` is enabled on that `ip-vrf`, while explicit `import-policy` and `export-policy` are mandatory (RFC 8212 §4). On FRRouting, re-origination requires `advertise ipv4 unicast` under `address-family l2vpn evpn` inside `router bgp <as> vrf <name>`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-border-leaf-external-ebgp-type-5
```

## Security lens

- Without a strict `import-wan` prefix filter and maximum-prefix limit, a misconfigured or compromised Wide Area Network (WAN) peer could flood thousands of external prefixes—or a more-specific route matching `192.168.10.0/24`—straight into every compute leaf's EVPN table.
- Notice it: `show network-instance tenant-a protocols bgp neighbor` on `border1` shows unexpected `received-routes` from `10.0.100.1`.
- Stop it: filter inbound WAN routes with explicit prefix-sets (`import-wan`), enforce `max-prefix` limits, and reject internal tenant prefixes on inbound external sessions.

## Further consideration

1. Suppose two data centers both use private ASN `65102` on their border leaves and connect over a WAN (`AS 65200`). Why will `border1` drop routes from the remote data center's border leaf, and how do `as-override` or `allow-own-as` solve it?
2. Why does `leaf1` see `border1`'s loopback (`10.255.0.12`) rather than `wan1`'s link IP (`10.0.100.1`) as the next hop for `203.0.113.0/24`?

## Reference

- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136#section-4.4): EVPN Route Type 5 re-origination from external IPv4 eBGP
- [RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212#section-4): Default eBGP policy requirements
- [Nokia SR Linux 25.10 BGP Configuration Guide](https://documentation.nokia.com/srlinux/): Per-VRF eBGP peering and routing policy
