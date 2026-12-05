# EVPN Route Type 5 and inter-subnet forwarding

## Scenario

Both `leaf1` and `leaf2` now have L3 VNI `50000` (Layer 3 Virtual Extensible LAN (VXLAN) Network Identifier) mapped to Virtual Routing and Forwarding (VRF) instance `tenant-a`, yet neither leaf has advertised its tenant subnet into Ethernet Virtual Private Network (EVPN). In this lab you start Border Gateway Protocol (BGP) for VRF `tenant-a`, export its subnets as **Route Type 5** prefixes, and watch `h1` route to `h2` over L3 VNI `50000`.

| Node | Local subnet | L3 VNI | BGP instance for the VRF | Route Target |
|------|--------------|--------------|--------------|------|
| `leaf1` | `192.168.10.0/24` (`h1` `.10`) | `50000` | `router bgp 65101 vrf tenant-a` | `65500:50000` |
| `leaf2` | `192.168.20.0/24` (`h2` `.20`) | `50000` | `router bgp 65102 vrf tenant-a` | `65500:50000` |

## Concepts for this lab

Your L3 VNI (`vxlan50000` in `br50000`, VNI `50000`) is mapped to VRF `tenant-a` on both leaves (`dc-reading-evpn-irb-border` covers the full symmetric Integrated Routing and Bridging (IRB) architecture). Here you enable **EVPN Route Type 5** to exchange tenant subnets across the fabric.

### EVPN Route Type 5 and the interface-less IP-VRF model

Route Type 2 advertises individual host Media Access Control (MAC) and `/32` Internet Protocol (IP) addresses inside a stretched Layer 2 segment. **Request for Comments (RFC) 9136** adds **EVPN Route Type 5, the IP Prefix Route**, to advertise whole IP prefixes (`/24` subnets, summaries, default routes, or external prefixes learned at border leaves) directly between IP-VRFs.

FRR uses the RFC 9136 §4.4.1 **interface-less IP-VRF-to-IP-VRF** model. Each leaf exports the routes in its VRF's BGP table as Route Type 5 Network Layer Reachability Information (NLRI) carrying its **Route Distinguisher (RD)** (`10.255.0.12:3` on `leaf2`), the **IP prefix and length** (`192.168.20.0/24`), and the 24-bit **L3 VNI `50000`** in the **Multiprotocol Label Switching (MPLS) Label** field.

In the interface-less model, the Ethernet Segment Identifier (ESI) and Gateway IP Address fields are all zeros, because the receiver needs no extra overlay lookup: the BGP next hop (`10.255.0.12`) is the egress VXLAN Tunnel Endpoint (VTEP), and three extended communities supply the rest: the Route Target `65500:50000` (which VRF imports it), the **Router's MAC (RMAC)** extended community (RFC 9135 §8.1, `leaf2`'s inner destination MAC), and the VXLAN encapsulation (`ET:8`, tunnel type 8).

```figure
type: header
title: EVPN Route Type 5, IP Prefix (RFC 9136 §3.1), IPv4 variant, from leaf2
fields:
  - {name: Route Type, bits: 8, value: 5, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 34, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.12:3", about: "Makes routes from different VRFs and leaves unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:00:00:00:00:00:00:00:00:00", about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: IP Prefix Length, bytes: 1, value: 24, about: "Prefix length in bits"}
  - {name: IP Prefix, bytes: 4, value: "192.168.20.0", highlight: true, about: "The IPv4 subnet being advertised"}
  - {name: Gateway IP Address, short: Gateway IP, bytes: 4, value: "0.0.0.0", about: "Overlay next hop; all zeros in the interface-less model"}
  - {name: MPLS Label, bytes: 3, value: 50000, highlight: true, about: "Carries the Layer 3 VNI of the IP-VRF"}
```

### Three pieces of FRR configuration

FRR splits the job into a BGP instance per VRF, with three parts:

1. **`router bgp 65101 vrf tenant-a`** creates BGP for the VRF. It uses the same Autonomous System (AS) as the main instance and shares its EVPN sessions: the VRF instance has no neighbors of its own here. Its `bgp router-id 10.255.0.11` also sets the RD, `<router-id>:<number>`.
2. **`redistribute connected`** under `address-family ipv4 unicast` puts the VRF's connected subnet (`192.168.10.0/24` on `br10`) into the VRF's BGP table. Nothing reaches EVPN that is not in this table first.
3. **`advertise ipv4 unicast`** under `address-family l2vpn evpn` exports every best route in the VRF's BGP table as Route Type 5. Without it, FRR sends no Type 5 at all (SR Linux exports its connected subnets automatically).

The route targets go in the same `l2vpn evpn` section. FRR would derive them automatically as `<AS>:<L3 VNI>`, but each leaf is its own AS in this fabric (`65101`, `65102`), so the automatic targets would be `65101:50000` and `65102:50000` and nothing would ever import. Setting both leaves to `65500:50000` (the overlay AS) makes them match, as the L2 VNIs' `65500:10010` and `65500:10020` already do.

### Type 2 host routes join in

Once the VRF has route targets, a second kind of route arrives too. Each leaf's Route Type 2 MAC+IP routes for its hosts (learned from Address Resolution Protocol (ARP) on the bridge) carry both the L2 VNI's route target and, now, the VRF's `65500:50000`, plus the RMAC. `leaf1` imports `h2`'s `192.168.20.20/32` from `leaf2`'s Type 2 route into `tenant-a`, next to the Type 5 `/24`. Longest match picks the `/32` for `h2`; the `/24` covers hosts the remote leaf has not heard from yet (silent hosts).

### Two routing hops, not one

Run `traceroute` from `h1` to `h2` and you will see three lines: `192.168.10.1`, `192.168.20.1`, then `h2`. A Linux leaf is a real router at both ends: `leaf1` decrements the inner Time to Live (TTL) when it routes from `br10` into `br50000` (64 to 63), and `leaf2` decrements it again when it routes from `br50000` into `br20`. The spines are still invisible: they only forward the outer packet and never touch the inner TTL. SR Linux decrements only at the ingress leaf, so the same fabric on SR Linux shows two lines.

### Reading the output in this lab

`show bgp l2vpn evpn route type prefix` on `leaf1`:

| Part | Meaning |
|---|---|
| `Route Distinguisher: 10.255.0.12:3` | Routes from `leaf2`'s VRF `tenant-a` (router ID `:` VRF number) |
| `*>` / `*=` | Valid and best / valid and equal-cost: one copy from each route reflector (spine) |
| `[5]:[0]:[24]:[192.168.20.0]` | Type 5, Ethernet tag 0, a `/24` prefix |
| Next hop `10.255.0.12` | `leaf2`'s VTEP, unchanged by the route reflectors |
| `RT:65500:50000 ET:8 Rmac:...` | Route target, VXLAN encapsulation, `leaf2`'s Router's MAC |

`show ip route vrf tenant-a`: `B>* 192.168.20.0/24 [200/0] via 10.255.0.12, br50000 onlink`. `B` is BGP, `200` is the iBGP administrative distance, and `via 10.255.0.12, br50000 onlink` means "send it out of the L3 VNI towards VTEP `10.255.0.12`", even though that address is not on `br50000`'s subnet (`onlink`). Zebra makes that work with two kernel entries you can see in `show evpn next-hops vni 50000` and `show evpn rmac vni 50000`: a neighbor `10.255.0.12 → leaf2's RMAC` on `br50000`, and a VXLAN forwarding entry `leaf2's RMAC → dst 10.255.0.12` on `vxlan50000`.

## Before you start

- `dc-evpn-irb-symmetric-irb-l3vni-frr`: symmetric IRB, L3 VNI `50000`, and the RMAC.

The overlay sessions that will carry the Type 5 routes are the leaf-to-spine iBGP sessions in AS `65500`. FRR builds them with `neighbor evpn-overlay local-as 65500 no-prepend replace-as`: each leaf speaks AS `65500` on these sessions only, while its underlay sessions stay in `65101` or `65102`. FRR reports such a session as `external link` (the router's own AS is not `65500`), yet the spines treat the leaves as route-reflector clients and the routes arrive with `localpref 100`, `Originator` and `Cluster list`, exactly as on iBGP.

## How EVPN Route Type 5 advertises subnets

Once both leaves run BGP in VRF `tenant-a`, they exchange Route Type 5 updates through the spine route reflectors and start routing inter-subnet packets over L3 VNI `50000`.

```show
title: EVPN Route Type 5 exchange and L3 VNI 50000 forwarding
text: After Task 1, run Ping h1 → h2 from Tests while Live mode animates VXLAN L3 VNI 50000 packets on leaf1–spine1 (the flow may hash to leaf1–spine2 instead).
live: {link: "leaf1:eth1", filter: "udp port 4789", label: "VXLAN L3 VNI 50000", color: "#e8590c"}
simulate:
  - {path: [leaf1, spine1, leaf2], label: "EVPN Type 5: 192.168.10.0/24", at: 0, color: "#1c7ed6"}
  - {path: [leaf2, spine1, leaf1], label: "EVPN Type 5: 192.168.20.0/24", at: 0.9, color: "#1c7ed6"}
  - {path: [h1, leaf1, spine2, leaf2, h2], label: "VXLAN L3 VNI 50000 Echo", at: 2.2, color: "#e8590c"}
  - {path: [h2, leaf2, spine1, leaf1, h1], label: "VXLAN L3 VNI 50000 Reply", at: 3.6, color: "#c2255c"}
```

**Predict.** When `h1` runs `traceroute` to `h2` (`192.168.20.20`), will `spine1` or `spine2` appear as hops? How many lines will you see in total? What VNI will a VXLAN capture on `leaf1`'s uplinks show?

**Task 1.** On both `leaf1` and `leaf2`, start BGP for VRF `tenant-a` with the leaf's own AS and router ID, redistribute its connected routes, advertise them as EVPN Route Type 5, and set the import and export route target `65500:50000`.

```on:leaf1
configure terminal
router bgp 65101 vrf tenant-a
 bgp router-id 10.255.0.11
 address-family ipv4 unicast
  redistribute connected
 exit-address-family
 address-family l2vpn evpn
  advertise ipv4 unicast
  route-target import 65500:50000
  route-target export 65500:50000
 exit-address-family
exit
end
```

```on:leaf2
configure terminal
router bgp 65102 vrf tenant-a
 bgp router-id 10.255.0.12
 address-family ipv4 unicast
  redistribute connected
 exit-address-family
 address-family l2vpn evpn
  advertise ipv4 unicast
  route-target import 65500:50000
  route-target export 65500:50000
 exit-address-family
exit
end
```

Inspect the Route Type 5 table and VRF `tenant-a`'s routing table on `leaf1`:

```on:leaf1
show bgp l2vpn evpn route type prefix
show ip route vrf tenant-a
```

```vendors
eos:
  cmd: |
    show bgp evpn route-type ip-prefix ipv4
    show ip route vrf tenant-a
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```text
   Network          Next Hop            Metric LocPrf Weight Path
                    Extended Community
Route Distinguisher: 10.255.0.11:3
 *>  [5]:[0]:[24]:[192.168.10.0]
                    10.255.0.11              0         32768 ?
                    ET:8 RT:65500:50000 Rmac:c2:44:43:92:d6:89
Route Distinguisher: 10.255.0.12:3
 *>  [5]:[0]:[24]:[192.168.20.0]
                    10.255.0.12              0    100      0 ?
                    RT:65500:50000 ET:8 Rmac:1e:b5:d9:f7:d3:8d
 *=  [5]:[0]:[24]:[192.168.20.0]
                    10.255.0.12              0    100      0 ?
                    RT:65500:50000 ET:8 Rmac:1e:b5:d9:f7:d3:8d

IPv4 unicast VRF tenant-a:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:00:37
C>* 192.168.10.0/24 is directly connected, br10, weight 1, 00:01:15
L>* 192.168.10.1/32 is directly connected, br10, weight 1, 00:01:15
B>* 192.168.20.0/24 [200/0] via 10.255.0.12, br50000 onlink, weight 1, 00:00:09
                            via 10.255.0.12, br50000 onlink, weight 1, 00:00:09
B>* 192.168.20.20/32 [200/0] via 10.255.0.12, br50000 onlink, weight 1, 00:00:03
                             via 10.255.0.12, br50000 onlink, weight 1, 00:00:03
```

The `?` origin (incomplete) is the mark of `redistribute connected`. Look at one Type 5 route in full, the one from `leaf2`:

```on:leaf1
show bgp l2vpn evpn route rd 10.255.0.12:3 type prefix
```

```text
BGP routing table entry for 10.255.0.12:3:[5]:[0]:[24]:[192.168.20.0]
Paths: (2 available, best #1)
  Route [5]:[0]:[24]:[192.168.20.0] VNI 50000
  Local
    10.255.0.12 from 10.255.0.1 (10.255.0.12)
      Origin incomplete, metric 0, localpref 100, valid, external, multipath, best (Neighbor IP)
      Extended Community: RT:65500:50000 ET:8 Rmac:1e:b5:d9:f7:d3:8d
      Originator: 10.255.0.12, Cluster list: 10.255.0.1
```

Your RD number and RMACs may differ. Then see how zebra turned the RMAC into forwarding state:

```on:leaf1
show evpn rmac vni 50000
show evpn next-hops vni 50000
```

```text
Number of Remote RMACs known for this VNI: 1
MAC               Remote VTEP
1e:b5:d9:f7:d3:8d 10.255.0.12
Number of NH Neighbors known for this VNI: 1
IP              RMAC
10.255.0.12     1e:b5:d9:f7:d3:8d
```

Now test from `h1`:

```bash on:h1
ping -c 4 -W 1 192.168.20.20
traceroute -n -q1 -w1 192.168.20.20
```

```text
4 packets transmitted, 4 received, 0% packet loss, time 3072ms
traceroute to 192.168.20.20 (192.168.20.20), 30 hops max, 60 byte packets
 1  192.168.10.1  0.067 ms
 2  192.168.20.1  0.262 ms
 3  192.168.20.20  0.088 ms
```

Open **Capture** on `leaf1–spine1` (or `leaf1–spine2`; the flow hashes onto one of them) with the **VXLAN** preset (`udp port 4789`) while pinging `h2`. Confirm the VXLAN header carries **`vni 50000`**, the inner Ethernet addresses are `leaf1`'s and `leaf2`'s Router MACs, and the inner TTL is `63`. From a capture on `leaf1` (`tcpdump -nev`):

```text
10.255.0.11.37151 > 10.255.0.12.4789: VXLAN, flags [I] (0x08), vni 50000
c2:44:43:92:d6:89 > 1e:b5:d9:f7:d3:8d, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 63, ... proto ICMP (1), length 84)
    192.168.10.10 > 192.168.20.20: ICMP echo request, id 2682, seq 1, length 64
10.255.0.12.37151 > 10.255.0.11.4789: VXLAN, flags [I] (0x08), vni 50000
1e:b5:d9:f7:d3:8d > c2:44:43:92:d6:89, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 63, ... proto ICMP (1), length 84)
    192.168.20.20 > 192.168.10.10: ICMP echo reply, id 2682, seq 1, length 64
```

### What happened

`redistribute connected` put each leaf's gateway subnet into its VRF's BGP table, and `advertise ipv4 unicast` exported it as a Route Type 5 prefix with route target `65500:50000`, L3 VNI `50000`, and the leaf's Router's MAC. The spines reflected it unchanged, the other leaf imported it into `tenant-a`, and zebra programmed the RMAC as the neighbor for the remote VTEP. With route targets in place, the hosts' Type 2 MAC+IP routes joined in as `/32` host routes. `traceroute` showed both leaves as routing hops and no spine: the spines only ever saw the outer header. Neither leaf learned the other's Virtual LAN (VLAN) or host MACs in a bridge table: that is symmetric IRB.

<details class="deeper"><summary>Going deeper: other ways to feed Type 5</summary>

`advertise ipv4 unicast` exports whatever the VRF's BGP table holds, so `network 192.168.10.0/24` would work instead of `redistribute connected`, and a route-map on `advertise ipv4 unicast route-map NAME` can filter what goes out. Two related knobs: `default-originate ipv4` under the VRF's `l2vpn evpn` originates a Type 5 default route, and `vni 50000 prefix-routes-only` under `vrf tenant-a` stops FRR attaching the L3 VNI to Type 2 routes, so only Type 5 prefixes are used for routing.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-route-type-5-forwarding-frr
```

## Security lens

- A route target typo (an import target matching another tenant's export target) leaks Layer 3 subnets straight across tenant VRFs, with no firewall in between.
- Notice it: `show ip route vrf tenant-a` shows unfamiliar prefixes from another tenant's address space, or `show bgp l2vpn evpn route type prefix` lists a route target you did not expect.
- Stop it: enforce per-tenant route target conventions through automation, filter imports with route-maps on border and leaf nodes, and steer inter-tenant traffic through a firewall rather than cross-importing route targets.

## Further consideration

1. Suppose `vlan10` (`192.168.10.0/24`) *were* stretched across both `leaf1` and `leaf2` while `leaf2` also hosted `vlan20`. Why must leaves also advertise `/32` host routes in EVPN Route Type 2 (with both L2 VNI and L3 VNI) alongside the `/24` Type 5 route?
2. In a stretched subnet with symmetric IRB, a silent host has no Type 2 `/32` route. How does a remote leaf still reach that host using the `/24` Type 5 route?

## Reference

- [RFC 9136 §3 & §4.4.1](https://www.rfc-editor.org/rfc/rfc9136#section-3): IP Prefix Advertisement in EVPN, Route Type 5 format and interface-less IP-VRF-to-IP-VRF forwarding
- [RFC 9135 §5 & §8.1](https://www.rfc-editor.org/rfc/rfc9135#section-5): Symmetric IRB and the Router's MAC extended community
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/latest/evpn.html): `advertise ipv4 unicast`, route targets, and L3 VNIs
