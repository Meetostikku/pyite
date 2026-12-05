# The Clos fabric and eBGP underlay

## Scenario

You are bringing up a small data center fabric with two **spines** (`spine1`, `spine2`) and two **leaves** (`leaf1`, `leaf2`), all running FRRouting (FRR), with servers `h1` and `h2` plugged into the leaves. Every `/31` link, `/32` loopback, and `/24` server subnet is addressed and up, and both spines already run External Border Gateway Protocol (eBGP). Right now `h1` cannot reach `h2`; your job is to bring up eBGP on both leaves.

| Node | Role | Autonomous System Number (ASN) | Loopback (`lo`) | Interfaces |
|------|------|-----|----------------------|------------|
| `spine1` | Spine | `65001` | `10.255.0.1/32` | `eth1` `10.0.1.1/31` → `leaf1`, `eth2` `10.0.3.1/31` → `leaf2` |
| `spine2` | Spine | `65002` | `10.255.0.2/32` | `eth1` `10.0.2.1/31` → `leaf1`, `eth2` `10.0.4.1/31` → `leaf2` |
| `leaf1` | Leaf | `65101` | `10.255.0.11/32` | `eth1` `10.0.1.0/31` → `spine1`, `eth2` `10.0.2.0/31` → `spine2`, `eth3` `192.168.1.1/24` → `h1` |
| `leaf2` | Leaf | `65102` | `10.255.0.12/32` | `eth1` `10.0.3.0/31` → `spine1`, `eth2` `10.0.4.0/31` → `spine2`, `eth3` `192.168.2.1/24` → `h2` |
| `h1`, `h2` | Servers | — | — | `eth1` `192.168.1.10/24` (gw `.1`), `192.168.2.10/24` (gw `.1`) |

## Concepts for this lab

For the full background on Clos scaling, oversubscription, and Border Gateway Protocol (BGP) underlay design, read `dc-reading-clos-underlay`. Everything you need to build and understand this lab is taught here.

### Why a Clos fabric beats a Spanning Tree

Classic campus networks stacked switches in a Layer 2 (L2) tree and relied on Spanning Tree Protocol (STP) to block redundant links so Ethernet frames could not loop forever. That worked when most traffic climbed north-south to the Internet, but modern data centers carry mostly **east-west** (server-to-server) traffic. Blocking half the uplinks wastes half the paid bandwidth, forces traffic through a single root switch, and turns any broadcast storm into a building-wide outage.

A **two-stage Clos fabric** (Request for Comments (RFC) 7938 §3.2) solves this with one structural rule: every **leaf** connects to every **spine**, leaves never connect to leaves, and spines never connect to spines. Every leaf-spine link is a routed Layer 3 (L3) point-to-point `/31` subnet (RFC 3021), which uses both addresses for the two router interfaces with no wasted network or broadcast address—cutting underlay Internet Protocol (IP) space in half compared to `/30` subnets. Because every inter-switch link is routed, there are no Layer 2 loops and no STP, and every inter-rack path crosses exactly three switches (`leaf → spine → leaf`), giving uniform latency across the data center.

Clos topologies also make capacity planning predictable. If a leaf has forty-eight `10 Gbps` server ports (`480 Gbps` downlink) and four `40 Gbps` uplinks to spines (`160 Gbps` uplink), its **oversubscription ratio** is `3:1`. Adding spines increases east-west bisection bandwidth without touching server cabling, and adding leaves scales server ports without changing hop count.

### Why large fabrics route the underlay with eBGP

You could route a leaf-spine underlay with an Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS). Large data centers frequently choose **eBGP** on every `/31` link instead (RFC 7938 §4.3, §5.1).

An IGP acts like a shared whiteboard: when any link flaps, every switch in the area floods link-state updates and recomputes Shortest Path First (SPF). With eBGP, each switch is its own Autonomous System (AS) using a private 16-bit ASN from `64512–65534` (RFC 6996 §4)—here `65001`/`65002` on the spines and `65101`/`65102` on the leaves. Link flaps stay localized to affected prefixes, routing policy can be enforced at every hop, and operators run one protocol family (BGP) for both underlay and overlay.

Each leaf-spine peering follows the standard BGP Finite State Machine (RFC 4271 §8). After the Transmission Control Protocol (TCP) three-way handshake on port `179`, both switches exchange `OPEN` messages carrying their ASN, BGP Router ID, Hold Time (FRR's default is `180 s`), and address-family capabilities (IPv4 unicast), then confirm with `KEEPALIVE` to reach `Established`. Once established, each leaf advertises both its `/24` server subnet and its `/32` loopback in BGP `UPDATE` messages; the loopback stays reachable as long as at least one uplink is up and later serves as the stable tunnel endpoint for Virtual Extensible LAN (VXLAN) overlays.

### What BGP advertises on FRR: `network` statements

BGP does not advertise a router's interfaces on its own. On FRR you tell it which prefixes to originate. A `network 192.168.1.0/24` line under `address-family ipv4 unicast` says "originate this prefix, as long as an exactly matching route is in my routing table". The server subnet is a connected route on `eth3`, so it qualifies the moment `eth3` is up; the loopback `10.255.0.11/32` qualifies through `lo`.

You could use `redistribute connected` instead, but in this lab every node also has a management network (`172.20.20.0/24` on `eth0`) that the lab platform uses to reach it. `redistribute connected` would leak that network into the fabric, and every node would then see every other node's management subnet as a BGP route. Two explicit `network` lines say exactly what this leaf brings to the fabric: one loopback and one server subnet.

### RFC 8212 default deny and BGP best-path selection

Under **RFC 8212 §4**, an eBGP speaker MUST NOT accept or advertise routes until an explicit import and export policy is attached. FRR enforces this with `bgp ebgp-requires-policy`, which is on by default: an eBGP session can reach `Established` yet exchange zero routes, and `show bgp summary` shows `(Policy)` in place of the prefix counts. On FRR a policy is a **route-map** applied to a neighbor `in` (import) or `out` (export). The smallest one, `route-map accept-all permit 10`, has no `match` lines, so it permits every route. That is enough to bring the fabric up; lab 3 tightens the export side.

When `leaf1` learns `192.168.2.0/24` through both `spine1` (`AS_PATH 65001 65102`) and `spine2` (`AS_PATH 65002 65102`), it runs the BGP decision process (RFC 4271 §9.1.2.2) in order: highest Local Preference (both default `100`), shortest `AS_PATH` (both length `2`), lowest Origin (`i` on both), lowest Multi-Exit Discriminator (MED), eBGP over Internal BGP (iBGP), and lowest IGP cost to the next hop (both directly connected). Every attribute ties. RFC 4271 then breaks the tie on the lowest BGP Router ID, where `spine1` (`10.255.0.1`) beats `spine2` (`10.255.0.2`).

FRR adds one twist. Between those two steps, it prefers the **older** of two eBGP paths (RFC 5004), so a route doesn't flap between peers every time one of them refreshes. That makes the winner depend on which spine happened to answer first. The command `bgp bestpath compare-routerid` switches that rule off and goes straight to the router-ID comparison, so every learner sees the same winner. The spines in this lab already use it, and you add it on the leaves.

Even with two valid paths, `leaf1` installs only **one** next hop in its Forwarding Information Base (FIB) and leaves `spine2` idle. Why, given that FRR's `maximum-paths` already defaults to 64, is the subject of the next lab.

```mermaid
sequenceDiagram
  participant L as leaf1 (AS 65101)
  participant S as spine1 (AS 65001)
  L->>S: TCP SYN (port 179)
  S->>L: TCP SYN-ACK
  L->>S: TCP ACK
  L->>S: OPEN (AS 65101, Router ID, Hold Time 180)
  S->>L: OPEN (AS 65001, Router ID, Hold Time 180)
  L->>S: KEEPALIVE
  S->>L: KEEPALIVE
  Note over L,S: Established
  L->>S: UPDATE 192.168.1.0/24, 10.255.0.11/32
```

### Reading the `show` output in this lab

`show bgp summary` gives one line per neighbor. `Neighbor` and `AS` name the peer; `MsgRcvd`/`MsgSent` count BGP messages each way; `Up/Down` is how long the session has been in its current state. `State/PfxRcd` shows the state name (`Active`, `Connect`) while the session is down, and once it's `Established`, the number of prefixes accepted from the peer. `PfxSnt` counts prefixes sent.

`show bgp ipv4 unicast 192.168.2.0/24` lists every path `leaf1` holds for one prefix:

| Field | Meaning |
|---|---|
| `Paths: (2 available, best #1, ...)` | Total candidate paths in `leaf1`'s BGP Routing Information Base (RIB) for this prefix, and which one won |
| `Advertised to peers:` | Peers to which `leaf1` re-advertised its best path—watch this line closely for valley routing |
| `65001 65102` | The `AS_PATH`, from the nearest neighbor (`65001`) to the origin (`65102`) |
| `10.0.1.1 from 10.0.1.1 (10.255.0.1)` | Next hop, the neighbor that sent the path, and that neighbor's router ID |
| `Origin IGP, valid, external` | Origin code `i`; `valid` means the next hop is reachable; `external` means learned over eBGP |
| `best (Router ID)` | This path won, and the decision step that decided it |

`show ip route 192.168.2.0/24` then shows what reached the kernel: one line per next hop, with `*` marking next hops installed in the FIB.

## Before you start

- `bgp-best-path-multipath-ecmp-frr`: BGP path selection and why one prefix can have several paths.
- `routing-static-frr`: RIB, FIB, and Equal-Cost Multi-Path (ECMP) forwarding.

## The Clos fabric and eBGP underlay

Every leaf-spine link in this topology is already addressed with a `/31` subnet, and both spines (`spine1` in AS `65001`, `spine2` in AS `65002`) are already configured to peer with `leaf1` and `leaf2`.

```mermaid
flowchart TD
  S1["spine1 · AS 65001"]
  S2["spine2 · AS 65002"]
  L1["leaf1 · AS 65101"]
  L2["leaf2 · AS 65102"]
  H1["h1 · 192.168.1.10"]
  H2["h2 · 192.168.2.10"]
  S1 ---|"10.0.1.0/31"| L1
  S2 ---|"10.0.2.0/31"| L1
  S1 ---|"10.0.3.0/31"| L2
  S2 ---|"10.0.4.0/31"| L2
  L1 ---|"192.168.1.0/24"| H1
  L2 ---|"192.168.2.0/24"| H2
```

When you bring up eBGP on both leaves, each leaf opens Transmission Control Protocol (TCP) port 179 sessions to both spines, exchanges `OPEN` messages carrying its ASN and router ID, and advertises its loopback and server `/24` from its two `network` lines, because `accept-all` permits all routes in and out.

```show
title: eBGP underlay session bring-up on leaf1–spine1
text: After Task 1, Live mode animates real BGP messages on leaf1–spine1. Simulate shows session bring-up and prefix exchange.
live: {link: "leaf1:eth1", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "BGP", color: "#1c7ed6"}
simulate:
  - {from: leaf1, to: spine1, label: "OPEN AS 65101", at: 0, color: "#1c7ed6"}
  - {from: spine1, to: leaf1, label: "OPEN AS 65001", at: 0.7, color: "#1c7ed6"}
  - {from: leaf1, to: spine1, label: "UPDATE 192.168.1.0/24", at: 1.6, color: "#2b8a3e"}
  - {from: spine1, to: leaf1, label: "UPDATE 10.255.0.1/32", at: 2.2, color: "#2b8a3e"}
```

**Predict.** After you bring up eBGP on both leaves with an `accept-all` route-map, how many BGP paths to `192.168.2.0/24` will `leaf1` learn, and how many next hops will `leaf1` install in its forwarding table?

**Task 1.** On `leaf1`, create an `accept-all` route-map and configure eBGP (AS `65101`, router ID `10.255.0.11`) peering with `spine1` (`10.0.1.1`, AS `65001`) and `spine2` (`10.0.2.1`, AS `65002`) in a peer group `spines`. Originate the loopback and the server subnet with `network` lines.

```on:leaf1
configure terminal
route-map accept-all permit 10
exit
router bgp 65101
 bgp router-id 10.255.0.11
 bgp bestpath compare-routerid
 neighbor spines peer-group
 neighbor 10.0.1.1 remote-as 65001
 neighbor 10.0.1.1 peer-group spines
 neighbor 10.0.2.1 remote-as 65002
 neighbor 10.0.2.1 peer-group spines
 address-family ipv4 unicast
  network 10.255.0.11/32
  network 192.168.1.0/24
  neighbor spines route-map accept-all in
  neighbor spines route-map accept-all out
 exit-address-family
end
```

A **peer group** is a template: settings on `spines` (here the two route-maps) apply to every neighbor in it. Each spine is in a different AS, so `remote-as` goes on the neighbor, not on the group.

**Task 2.** Configure the mirror eBGP underlay on `leaf2` (AS `65102`, router ID `10.255.0.12`) peering with `spine1` (`10.0.3.1`, AS `65001`) and `spine2` (`10.0.4.1`, AS `65002`).

```on:leaf2
configure terminal
route-map accept-all permit 10
exit
router bgp 65102
 bgp router-id 10.255.0.12
 bgp bestpath compare-routerid
 neighbor spines peer-group
 neighbor 10.0.3.1 remote-as 65001
 neighbor 10.0.3.1 peer-group spines
 neighbor 10.0.4.1 remote-as 65002
 neighbor 10.0.4.1 peer-group spines
 address-family ipv4 unicast
  network 10.255.0.12/32
  network 192.168.2.0/24
  neighbor spines route-map accept-all in
  neighbor spines route-map accept-all out
 exit-address-family
end
```

Inspect `leaf1`'s neighbors, BGP table, and route table for `192.168.2.0/24`, then ping `h2` from `h1`:

```on:leaf1
show bgp summary
show bgp ipv4 unicast 192.168.2.0/24
show ip route 192.168.2.0/24
```

```vendors
eos:
  cmd: |
    show ip bgp summary
    show ip bgp 192.168.2.0/24
    show ip route 192.168.2.0/24
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
junos:
  cmd: |
    show bgp summary
    show route protocol bgp 192.168.2.0/24
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```

```bash on:h1
ping -c 3 -W 1 192.168.2.10
```

Both sessions are up, each with three prefixes received and six sent:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65001        13        16        6    0    0 00:00:12            3        6 N/A
10.0.2.1        4      65002        13        16        6    0    0 00:00:12            3        6 N/A
```

`leaf1` sends six prefixes but owns only two. The other four are routes it learned from one spine and passes on to the other: keep that number in mind for lab 3. Now look at the BGP paths on `leaf1`—both are `valid`, yet only the first is `best`:

```text
BGP routing table entry for 192.168.2.0/24, version 5
Paths: (2 available, best #1, table default)
  Advertised to peers:
  10.0.1.1 10.0.2.1
  65001 65102
    10.0.1.1 from 10.0.1.1 (10.255.0.1)
      Origin IGP, valid, external, best (Router ID)
  65002 65102
    10.0.2.1 from 10.0.2.1 (10.255.0.2)
      Origin IGP, valid, external
```

And the kernel route has a single next hop:

```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.1.1, via eth1, weight 1
```

### What happened

Both spines re-advertised `leaf2`'s subnet `192.168.2.0/24` to `leaf1`, giving `leaf1` two valid paths (`65001 65102` and `65002 65102`) with equal `AS_PATH` length and Origin. Every attribute tied, so `leaf1` broke the tie on the lowest BGP router ID (`best (Router ID)`: `10.255.0.1 < 10.255.0.2`, RFC 4271 §9.1.2.2) and installed only `eth1` (`spine1`), leaving `spine2` idle.

Notice the `Advertised to peers:` line too: `leaf1` sent its best path to **both** spines. FRR sends a route even to the peer it came from (`spine1` throws it away on receipt, because it sees its own AS `65001` in the `AS_PATH`). The copy sent to `spine2` is worse: `spine2` accepts a path to `leaf2`'s subnet that runs `spine2 → leaf1 → spine1 → leaf2`. We fix the single next hop in the next lab and the leaked routes in lab 3.

<details class="deeper"><summary>Going deeper: scaling Clos tiers, 4-byte private ASNs, and RFC 8212</summary>

Need more server ports? Add leaves (up to the spines' port count). Need more east-west bandwidth? Add spines (up to the leaves' uplink count). A 2-stage fabric with 32-port switches tops out at 32 leaves, so hyperscale fabrics add a 3rd "super-spine" stage connecting pods (RFC 7938 §3.2.3). When a fabric outgrows the 1,023 16-bit private ASNs (`64512–65534`), operators use the 32-bit private ASN range `4200000000–4294967294` (RFC 6996 §5).

FRR rejects all routes in and out of an eBGP session until a route-map is attached in each direction (`bgp ebgp-requires-policy`, RFC 8212 §4). Juniper and newer Cisco releases follow RFC 8212 too, whereas older Cisco and Juniper releases shipped open. FRR's `frr defaults datacenter` profile (used by many Clos deployments) changes several defaults at once: faster timers, multipath relax on, and logging of neighbor changes. This lab uses `frr defaults traditional` so you set each knob yourself and see what it does.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-ebgp-underlay-frr
```

## Security lens

- An `accept-all` import route-map lets a compromised leaf or rogue peer inject any prefix—including another rack's `/24` or a more-specific `/25`—to hijack east-west traffic across the fabric.
- Unauthenticated TCP port 179 sessions on fabric links can be reset or spoofed by anyone who gains access to a leaf-spine link.
- Notice it: `show bgp summary` shows unexpected `State/PfxRcd` counts, or `show bgp ipv4 unicast` shows unfamiliar prefixes.
- Stop it: enforce strict prefix-list import/export filters per role (covered in lab 3), add `neighbor spines maximum-prefix` limits, and authenticate eBGP sessions with TCP Authentication Option (TCP-AO) or `neighbor ... password` plus Time to Live (TTL) hop-limit checks (`neighbor ... ttl-security hops 1`).

## Further consideration

1. Many operators run IS-IS or OSPF as the underlay and Internal BGP (iBGP) only for the overlay, while hyperscalers prefer eBGP for the underlay (RFC 7938 §5.1). What operational problems does eBGP solve at 1,000+ switches, and what extra complexity does it introduce when you layer an overlay on top?
2. This lab configured `/31` Internet Protocol version 4 (IPv4) addresses on every leaf-spine link. How does BGP unnumbered (RFC 5549 / RFC 8950, `neighbor eth1 interface remote-as external` on FRR) eliminate `/31` link addressing using Internet Protocol version 6 (IPv6) link-local addresses learned from Router Advertisements, and what changes when you run `traceroute`?
3. You used `network` lines instead of `redistribute connected`. Which connected prefixes on `leaf1` would `redistribute connected` have advertised, and which of them would you not want in the fabric?

## Reference

- [RFC 7938 §3.2 & §4.3](https://www.rfc-editor.org/rfc/rfc7938#section-3.2): Clos topology scaling and eBGP-only data center underlay
- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.2): BGP single best-path tie-breaking
- [RFC 5004](https://www.rfc-editor.org/rfc/rfc5004): Avoid BGP best path transitions from one external to another (FRR's "older path" rule)
- [RFC 6996 §4–§5](https://www.rfc-editor.org/rfc/rfc6996#section-4): Private Use 16-bit and 32-bit Autonomous System Numbers
- [RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212#section-4): Default eBGP route propagation behavior without policies
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `network`, peer groups, `bgp bestpath compare-routerid`, `bgp ebgp-requires-policy`
