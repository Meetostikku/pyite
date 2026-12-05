# External eBGP and EVPN Type 5 re-origination

## Scenario

`border1` now holds Tenant A's Virtual Routing and Forwarding (VRF) instance `tenant-a`, with `leaf1`'s subnet `192.168.10.0/24` in it, while `wan1` (Autonomous System Number (ASN) `65200`) is waiting to peer over `10.0.100.0/31`. In this lab you bring up External Border Gateway Protocol (eBGP) inside `tenant-a` on `border1`, filter both directions, and watch `border1` re-originate `203.0.113.0/24` into Ethernet Virtual Private Network (EVPN) Route Type 5 so `h1` reaches `ext1`.

| Node | VRF / ASN | External peer | Advertised prefix |
|------|-----------|---------------|-------------------|
| `border1` | `tenant-a` / `65102` | `10.0.100.1` (`wan1`) | `192.168.10.0/24` |
| `wan1` | default / `65200` | `10.0.100.0` (`border1`) | `203.0.113.0/24` (`ext1` is `.10`) |

## Concepts for this lab

In lab 1 you built VRF `tenant-a` on `border1` (`dc-reading-evpn-irb-border` covers the full border leaf architecture). Here you bring up **per-VRF external eBGP** toward the Wide Area Network (WAN) and observe **EVPN Route Type 5 re-origination**.

### Two BGP instances on `border1`

The tenant's routes reach the other leaves over Virtual Extensible LAN (VXLAN), but reach `wan1` as plain routing.

`border1` now runs two separate Border Gateway Protocol (BGP) instances inside one FRR `bgpd`:

| Instance | FRR block | Sessions | Tables |
|---|---|---|---|
| Default | `router bgp 65102` | Underlay eBGP to both spines over `/31` links; overlay EVPN to both spines from the loopback | Main routing table; the EVPN table |
| Tenant | `router bgp 65102 vrf tenant-a` | Plain Internet Protocol version 4 (IPv4) eBGP to `wan1` (`10.0.100.1`) over `eth3` | VRF `tenant-a` (kernel table `1001`) |

Keeping the external peering inside the VRF instance means external prefixes never touch the underlay's main table, and each tenant gets its own neighbors, prefix filters, and maximum-prefix limits. The session to `wan1` is sourced from `eth3`, which lives in `tenant-a`, so it can only be configured in the VRF instance: the default instance cannot even reach `10.0.100.1`.

### FRR's eBGP default-deny

Request for Comments (RFC) 8212 says an eBGP speaker must not accept or send any route until a policy has been configured for the session. FRR enforces this by default (`bgp ebgp-requires-policy`, on with `frr defaults traditional`): a session with no route-map comes up `Established` but `show bgp summary` shows `(Policy)` instead of a prefix count, and nothing moves. On `border1` you add two route-maps, built from prefix lists:

| Route-map | Direction | Prefix list | Allows |
|---|---|---|---|
| `import-wan` | `in` from `wan1` | `wan-prefixes` | `203.0.113.0/24` only |
| `export-tenant` | `out` to `wan1` | `tenant-prefixes` | `192.168.10.0/24` only |

An FRR route-map ends with an implicit deny, so anything the `permit` entry does not match is dropped. (`wan1` is the other organisation's router: it runs `frr defaults datacenter`, which turns `ebgp-requires-policy` off.)

The filters matter more than they look. `border1`'s `tenant-a` table holds more than `leaf1`'s `/24`: because `h1`'s Type 2 route carries the route target of the Layer 3 VXLAN Network Identifier (L3 VNI), FRR also installs `h1`'s host route `192.168.10.10/32` in the VRF. Without `export-tenant`, `border1` would advertise every tenant host route to the WAN.

### Re-originating external routes into EVPN Route Type 5

`border1` translates between external IPv4 eBGP and internal EVPN (RFC 9136 §4.4) in both directions.

**Inbound.** `wan1` advertises `203.0.113.0/24` over IPv4 eBGP. `border1` accepts it through `import-wan` into the `tenant-a` instance. Because that instance has `advertise ipv4 unicast` under `address-family l2vpn evpn` (from lab 1), FRR **re-originates** every best IPv4 route in the VRF as an **EVPN Route Type 5**: route distinguisher `10.255.0.12:3`, route target `65500:50000`, Layer 3 VXLAN Network Identifier (L3 VNI) `50000` (`ET:8` is the VXLAN encapsulation community), `border1`'s Router's MAC (RMAC), and `border1`'s own VXLAN Tunnel Endpoint (VTEP) address `10.255.0.12` as next hop. The external AS path `65200` travels along.

**Outbound.** `border1` already holds `192.168.10.0/24` in `tenant-a` from `leaf1`'s Type 5 route. `export-tenant` permits it, so `border1` sends it to `wan1` as an ordinary IPv4 route with next hop `10.0.100.0` and AS path `65102`, all EVPN and VXLAN attributes stripped. The route's origin code stays `?` (incomplete), because `leaf1` put it into BGP with `redistribute connected`.

Neither `leaf1` nor `wan1` knows the other's routing protocol. Notice why `leaf1` gets next hop `10.255.0.12` (`border1`'s VTEP) rather than `10.0.100.1` (`wan1`'s link address): the underlay carries only fabric links and loopbacks, never external subnets, and VXLAN needs a VTEP to tunnel to. `leaf1` reaches `10.255.0.12` over both spines with Equal-Cost Multi-Path (ECMP), as with any other VTEP.

### Reading the output in this lab

| Where | Command | What to look for |
|---|---|---|
| `border1` | `show bgp vrf tenant-a summary` | `10.0.100.1` with `PfxRcd 1` and `PfxSnt 1`; `(Policy)` would mean a route-map is missing |
| `wan1` | `show bgp ipv4 unicast` | `192.168.10.0/24` via `10.0.100.0`, path `65102 ?`: ordinary IPv4 eBGP |
| `border1` | `show bgp l2vpn evpn route type prefix` | A new route distinguisher `10.255.0.12:3` holding `[5]:[0]:[24]:[203.0.113.0]`, path `65200 i` |
| `leaf1` | `show ip route vrf tenant-a` | `B>* 203.0.113.0/24 [200/0] via 10.255.0.12, br50000 onlink` |
| `h1` | `traceroute -n -q1 -w1 203.0.113.10` | Four hops: `leaf1`'s gateway, `border1`, `wan1`, `ext1`; the spines stay hidden inside the tunnel |

## Before you start

- `dc-border-leaf-vrf-lite-handoff-frr`: VRF `tenant-a` and L3 VNI `50000` on `border1`.
- `bgp-policy-communities-ingress-filters`: prefix lists and eBGP import and export policies.

Right now `wan1` keeps trying to connect, but `border1` has no neighbor in `tenant-a` to answer it: `show bgp summary` on `wan1` lists `10.0.100.0` in state `Active` with `Up/Down` `never`, and `show bgp vrf tenant-a summary` on `border1` answers `% No BGP neighbors found in VRF tenant-a`.

And `h1`'s ping to `ext1` stops at `leaf1`, which has no route and hits the VRF's unreachable default:

```bash on:h1
ping -c2 -W1 203.0.113.10
```

```text
From 192.168.10.1 icmp_seq=1 Destination Host Unreachable
```

## How a border leaf bridges IPv4 eBGP and EVPN

Watch how `border1` turns `wan1`'s IPv4 eBGP `UPDATE` into an EVPN Route Type 5 for `leaf1`, and exports `192.168.10.0/24` back out as IPv4 eBGP:

```show
title: Route exchange between wan1 (eBGP) and leaf1 (EVPN Type 5)
text: After Task 1, Live mode animates BGP messages on border1–wan1. Simulate shows external eBGP turning into EVPN Route Type 5.
live: {link: "border1:eth3", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "External eBGP", color: "#1c7ed6"}
simulate:
  - {from: wan1, to: border1, label: "eBGP UPDATE 203.0.113.0/24", at: 0, color: "#1c7ed6"}
  - {path: [border1, spine1, leaf1], label: "EVPN Type 5: 203.0.113.0/24", at: 1.0, color: "#2b8a3e"}
  - {from: border1, to: wan1, label: "eBGP UPDATE 192.168.10.0/24", at: 2.0, color: "#1c7ed6"}
  - {path: [h1, leaf1, spine1, border1, wan1, ext1], label: "ICMP Echo → ext1", at: 3.2, color: "#e8590c"}
```

**Predict.** Once `border1` peers with `wan1` inside `tenant-a` and accepts `203.0.113.0/24`, what next hop will `leaf1` show for `203.0.113.0/24`: `wan1` (`10.0.100.1`) or `border1` (`10.255.0.12`)? And how many hops will `traceroute` from `h1` to `ext1` show?

**Task 1.** On `border1`, create prefix lists `tenant-prefixes` (`192.168.10.0/24`) and `wan-prefixes` (`203.0.113.0/24`), route-maps `export-tenant` and `import-wan` that permit them, and an eBGP neighbor `10.0.100.1` (AS `65200`, description `wan1`) in the `tenant-a` BGP instance with `import-wan` inbound and `export-tenant` outbound.

```on:border1
configure terminal
ip prefix-list tenant-prefixes seq 10 permit 192.168.10.0/24
ip prefix-list wan-prefixes seq 10 permit 203.0.113.0/24
route-map export-tenant permit 10
 match ip address prefix-list tenant-prefixes
exit
route-map import-wan permit 10
 match ip address prefix-list wan-prefixes
exit
router bgp 65102 vrf tenant-a
 neighbor 10.0.100.1 remote-as 65200
 neighbor 10.0.100.1 description wan1
 address-family ipv4 unicast
  neighbor 10.0.100.1 activate
  neighbor 10.0.100.1 route-map import-wan in
  neighbor 10.0.100.1 route-map export-tenant out
 exit-address-family
exit
end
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

Check the session from `border1`:

```on:border1
show bgp vrf tenant-a summary
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.100.1      4      65200        12        10        3    0    0 00:00:09            1        1 wan1
```

`border1`'s `tenant-a` BGP table now has routes from both worlds:

```on:border1
show bgp vrf tenant-a ipv4 unicast
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.10.0/24  10.255.0.11<             0    100      0 ?
 *=                   10.255.0.11<             0    100      0 ?
 *>  192.168.10.10/32 10.255.0.11<             0    100      0 i
 *=                   10.255.0.11<             0    100      0 i
 *>  203.0.113.0/24   10.0.100.1               0             0 65200 i
```

`192.168.10.10/32` is `h1`'s host route, imported from its Type 2 route. `export-tenant` keeps it away from `wan1`, which sees only the `/24`:

```on:wan1
show bgp ipv4 unicast
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.10.0/24  10.0.100.0(border1)
                                                           0 65102 ?
 *>  203.0.113.0/24   0.0.0.0(wan1)            0         32768 i
```

The re-originated Type 5 route, as `border1` sends it into the fabric:

```on:border1
show bgp l2vpn evpn route type prefix
```

```text
Route Distinguisher: 10.255.0.12:3
 *>  [5]:[0]:[24]:[203.0.113.0]
                    10.255.0.12              0             0 65200 i
                    ET:8 RT:65500:50000 Rmac:42:f1:b9:0b:38:65
```

(`leaf1`'s `192.168.10.0/24` under `10.255.0.11:3` is left out.) And `leaf1`'s tenant table:

```on:leaf1
show ip route vrf tenant-a
```

```text
IPv4 unicast VRF tenant-a:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:01:22
C>* 192.168.10.0/24 is directly connected, br10, weight 1, 00:01:22
L>* 192.168.10.1/32 is directly connected, br10, weight 1, 00:01:22
B>* 203.0.113.0/24 [200/0] via 10.255.0.12, br50000 onlink, weight 1, 00:00:11
                           via 10.255.0.12, br50000 onlink, weight 1, 00:00:11
```

Finally, the data path from `h1`:

```bash on:h1
ping -c 4 -W 1 203.0.113.10
traceroute -n -q1 -w1 203.0.113.10
```

```text
traceroute to 203.0.113.10 (203.0.113.10), 30 hops max, 60 byte packets
 1  192.168.10.1  0.047 ms
 2  10.0.100.0  0.071 ms
 3  10.0.100.1  0.033 ms
 4  203.0.113.10  0.030 ms
```

Hop 1 is `leaf1`'s anycast gateway. Hop 2 is `border1`: the packet's Time to Live (TTL) runs out when `border1` routes it in `tenant-a`, and `border1` answers from `10.0.100.0`, the only address it has in that VRF. Hop 3 is `wan1` and hop 4 is `ext1`. The spines never appear: they only forward the outer VXLAN packet and never see the inner TTL.

### What happened

`border1` joined two routing worlds: `wan1` received `192.168.10.0/24` as ordinary IPv4 eBGP (AS path `65102`), while `leaf1` received `203.0.113.0/24` as an EVPN Route Type 5 pointing at `border1`'s VTEP (`10.255.0.12`, L3 VNI `50000`). The route-maps decided exactly which prefixes crossed in each direction; `advertise ipv4 unicast` turned every external route `border1` accepted into a Type 5 route. `leaf1` never learns `wan1`'s address or ASN.

<details class="deeper"><summary>Going deeper: how FRR and SR Linux decide what becomes a Type 5 route</summary>

FRR re-originates from the VRF's BGP table: `advertise ipv4 unicast` sends every best IPv4 route in `router bgp ... vrf tenant-a` as Type 5, and an optional `route-map` on that line filters what goes out. Routes the VRF learns from EVPN are not sent back into EVPN, which is why `leaf1`'s `/24` does not reappear under `border1`'s route distinguisher. SR Linux behaves the same way once `bgp-evpn` is enabled on the `ip-vrf`, but needs explicit import and export policies on every eBGP group; FRR expresses the same requirement as `ebgp-requires-policy`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-border-leaf-external-ebgp-type-5-frr
```

## Security lens

- Without a strict `import-wan` filter and a maximum-prefix limit, a misconfigured or compromised Wide Area Network (WAN) peer could flood thousands of external prefixes, or a more-specific route inside `192.168.10.0/24`, straight into every compute leaf's EVPN table.
- Notice it: `show bgp vrf tenant-a summary` on `border1` shows an unexpected `PfxRcd` count from `10.0.100.1`, or `show bgp vrf tenant-a neighbors 10.0.100.1 received-routes` (with soft reconfiguration inbound enabled) lists prefixes you never agreed to.
- Stop it: filter inbound WAN routes with explicit prefix lists (`import-wan`), add `neighbor 10.0.100.1 maximum-prefix` under the VRF's IPv4 address family, and never accept your own tenant prefixes from an external session.

## Further consideration

1. Suppose two data centers both use private ASN `65102` on their border leaves and connect over a WAN (AS `65200`). Why will `border1` drop routes from the remote data center's border leaf, and how do `as-override` (on the WAN side) or `allowas-in` (on the border leaf) solve it?
2. Why does `leaf1` see `border1`'s loopback (`10.255.0.12`) rather than `wan1`'s link address (`10.0.100.1`) as the next hop for `203.0.113.0/24`?

## Reference

- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136#section-4.4): EVPN Route Type 5 and IP-VRF-to-IP-VRF forwarding
- [RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212#section-4): Default eBGP route propagation behavior without policies
- [FRR 10.4 user guide: BGP](https://docs.frrouting.org/en/latest/bgp.html): `bgp ebgp-requires-policy`, VRF instances, and route-maps
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/latest/evpn.html): `advertise ipv4 unicast` and Type 5 routes
