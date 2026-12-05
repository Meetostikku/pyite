# The Clos fabric and eBGP underlay

## Scenario

You are bringing up a small data center fabric with two **spines** (`spine1`, `spine2`) and two **leaves** (`leaf1`, `leaf2`), all running Nokia SR Linux, with servers `h1` and `h2` plugged into the leaves. Every `/31` link, `/32` loopback, and `/24` server subnet is addressed and up, and both spines already run External Border Gateway Protocol (eBGP). Right now `h1` cannot reach `h2`; your job is to bring up eBGP on both leaves.

| Node | Role | Autonomous System Number (ASN) | Loopback (`system0`) | Interfaces |
|------|------|-----|----------------------|------------|
| `spine1` | Spine | `65001` | `10.255.0.1/32` | `e1-1` `10.0.1.1/31` → `leaf1`, `e1-2` `10.0.3.1/31` → `leaf2` |
| `spine2` | Spine | `65002` | `10.255.0.2/32` | `e1-1` `10.0.2.1/31` → `leaf1`, `e1-2` `10.0.4.1/31` → `leaf2` |
| `leaf1` | Leaf | `65101` | `10.255.0.11/32` | `e1-1` `10.0.1.0/31` → `spine1`, `e1-2` `10.0.2.0/31` → `spine2`, `e1-3` `192.168.1.1/24` → `h1` |
| `leaf2` | Leaf | `65102` | `10.255.0.12/32` | `e1-1` `10.0.3.0/31` → `spine1`, `e1-2` `10.0.4.0/31` → `spine2`, `e1-3` `192.168.2.1/24` → `h2` |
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

Each leaf-spine peering follows the standard BGP Finite State Machine (RFC 4271 §8). After the Transmission Control Protocol (TCP) three-way handshake on port `179`, both switches exchange `OPEN` messages carrying their ASN, BGP Router ID, Hold Time (default `90 s`), and address-family capabilities (`ipv4-unicast`), then confirm with `KEEPALIVE` to reach `Established`. Once established, each leaf advertises both its `/24` server subnet and its `/32` `system0` loopback in BGP `UPDATE` messages; the loopback stays reachable as long as at least one uplink is up and later serves as the stable tunnel endpoint for Virtual Extensible LAN (VXLAN) overlays.

### RFC 8212 default deny and BGP best-path selection

Under **RFC 8212 §4**, an eBGP speaker MUST NOT accept or advertise routes until explicit `import-policy` and `export-policy` statements are attached. SR Linux enforces this strictly: an eBGP session can reach `established` state yet exchange zero routes until both policies are configured.

When `leaf1` learns `192.168.2.0/24` through both `spine1` (`AS_PATH [65001, 65102]`) and `spine2` (`AS_PATH [65002, 65102]`), it runs the BGP decision process (RFC 4271 §9.1.2.2) in order: highest Local Preference (both default `100`), shortest `AS_PATH` (both length `2`), lowest Origin (`i` on both), lowest Multi-Exit Discriminator (MED), eBGP over Internal BGP (iBGP), and lowest IGP cost to the next hop (both directly connected). Every attribute ties until the router-ID step, where `spine1`'s BGP Router ID (`10.255.0.1`) beats `spine2`'s (`10.255.0.2`). Because BGP installs only **one** best path by default (`ebgp maximum-paths 1`), `leaf1` programs only `spine1` into its Forwarding Information Base (FIB) and leaves `spine2` idle.

```mermaid
sequenceDiagram
  participant L as leaf1 (AS 65101)
  participant S as spine1 (AS 65001)
  L->>S: TCP SYN (port 179)
  S->>L: TCP SYN-ACK
  L->>S: TCP ACK
  L->>S: OPEN (AS 65101, Router ID, Hold Time 90)
  S->>L: OPEN (AS 65001, Router ID, Hold Time 90)
  L->>S: KEEPALIVE
  S->>L: KEEPALIVE
  Note over L,S: Established
  L->>S: UPDATE 192.168.1.0/24, 10.255.0.11/32
```

### Reading the `show` output in this lab

When you inspect `show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24` on SR Linux, read each field as follows:

| Field | Meaning |
|---|---|
| `Received Paths` | Total candidate paths in `leaf1`'s BGP Routing Information Base (RIB) for this prefix |
| `<Best,Valid,Used,>` | `Valid` means next hop is reachable; `Best` won the BGP decision process; `Used` means installed in the Forwarding Information Base (FIB) |
| `Route source` | The neighbor Internet Protocol (IP) address (`10.0.1.1` = `spine1`, `10.0.2.1` = `spine2`) that advertised this path |
| `Path : i [65001, 65102]` | Origin code `i` (IGP/locally originated) followed by `AS_PATH` from nearest neighbor (`65001`) to origin (`65102`) |
| `Path 1 was advertised to` | Peers to which `leaf1` re-advertised its best path—watch this line closely for valley routing |

## Before you start

- `bgp-best-path-multipath-ecmp`: BGP path selection and why BGP installs one best path by default.
- `routing-static`: RIB, FIB, and Equal-Cost Multi-Path (ECMP) forwarding.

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

When you bring up eBGP on both leaves, each leaf opens Transmission Control Protocol (TCP) port 179 sessions to both spines, exchanges `OPEN` messages carrying its ASN and router ID, and advertises its connected loopback and server `/24` because `accept-all` permits all routes in and out.

```show
title: eBGP underlay session bring-up on leaf1–spine1
text: After Task 1, Live mode animates real BGP messages on leaf1–spine1. Simulate shows session bring-up and prefix exchange.
live: {link: "leaf1:e1-1", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "BGP", color: "#1c7ed6"}
simulate:
  - {from: leaf1, to: spine1, label: "OPEN AS 65101", at: 0, color: "#1c7ed6"}
  - {from: spine1, to: leaf1, label: "OPEN AS 65001", at: 0.7, color: "#1c7ed6"}
  - {from: leaf1, to: spine1, label: "UPDATE 192.168.1.0/24", at: 1.6, color: "#2b8a3e"}
  - {from: spine1, to: leaf1, label: "UPDATE 10.255.0.1/32", at: 2.2, color: "#2b8a3e"}
```

**Predict.** After you bring up eBGP on both leaves with an `accept-all` policy, how many BGP routes to `192.168.2.0/24` will `leaf1` learn, and how many next hops will `leaf1` install in its forwarding table?

**Task 1.** On `leaf1`, create an `accept-all` routing policy and configure eBGP (AS `65101`, router ID `10.255.0.11`) peering with `spine1` (`10.0.1.1`, AS `65001`) and `spine2` (`10.0.2.1`, AS `65002`).

```on:leaf1
enter candidate
set / routing-policy policy accept-all default-action policy-result accept
set / network-instance default protocols bgp autonomous-system 65101
set / network-instance default protocols bgp router-id 10.255.0.11
set / network-instance default protocols bgp afi-safi ipv4-unicast admin-state enable
set / network-instance default protocols bgp group spines import-policy [ accept-all ]
set / network-instance default protocols bgp group spines export-policy [ accept-all ]
set / network-instance default protocols bgp neighbor 10.0.1.1 peer-group spines
set / network-instance default protocols bgp neighbor 10.0.1.1 peer-as 65001
set / network-instance default protocols bgp neighbor 10.0.2.1 peer-group spines
set / network-instance default protocols bgp neighbor 10.0.2.1 peer-as 65002
commit now
```

**Task 2.** Configure the mirror eBGP underlay on `leaf2` (AS `65102`, router ID `10.255.0.12`) peering with `spine1` (`10.0.3.1`, AS `65001`) and `spine2` (`10.0.4.1`, AS `65002`).

```on:leaf2
enter candidate
set / routing-policy policy accept-all default-action policy-result accept
set / network-instance default protocols bgp autonomous-system 65102
set / network-instance default protocols bgp router-id 10.255.0.12
set / network-instance default protocols bgp afi-safi ipv4-unicast admin-state enable
set / network-instance default protocols bgp group spines import-policy [ accept-all ]
set / network-instance default protocols bgp group spines export-policy [ accept-all ]
set / network-instance default protocols bgp neighbor 10.0.3.1 peer-group spines
set / network-instance default protocols bgp neighbor 10.0.3.1 peer-as 65001
set / network-instance default protocols bgp neighbor 10.0.4.1 peer-group spines
set / network-instance default protocols bgp neighbor 10.0.4.1 peer-as 65002
commit now
```

Inspect `leaf1`'s neighbors, BGP table, and route table for `192.168.2.0/24`, then ping `h2` from `h1`:

```on:leaf1
show network-instance default protocols bgp neighbor
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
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

Look at the BGP routes on `leaf1`—both paths are `Valid`, yet only Path 1 is `<Best,Valid,Used,>`:

```text
Network: 192.168.2.0/24
Received Paths: 2
  Path 1: <Best,Valid,Used,>
    Route source    : neighbor 10.0.1.1
    Path            :  i [65001, 65102]
  Path 2: <Valid,>
    Route source    : neighbor 10.0.2.1
    Path            :  i [65002, 65102]
Path 1 was advertised to:
[ 10.0.2.1 ]
```

### What happened

Both spines re-advertised `leaf2`'s subnet `192.168.2.0/24` to `leaf1`, giving `leaf1` two valid paths (`[65001, 65102]` and `[65002, 65102]`) with equal `AS_PATH` length and Origin. Because BGP installs one best path by default (`ebgp maximum-paths 1`), `leaf1` broke the tie on the lowest BGP router ID (`10.255.0.1 < 10.255.0.2`, RFC 4271 §9.1.2.2) and installed only `ethernet-1/1.0` (`spine1`), leaving `spine2` idle. Notice that last line too (`Path 1 was advertised to: [ 10.0.2.1 ]`)—`leaf1` leaked `spine1`'s route right back up to `spine2`. We fix both issues in the next two labs.

<details class="deeper"><summary>Going deeper: scaling Clos tiers, 4-byte private ASNs, and RFC 8212</summary>

Need more server ports? Add leaves (up to the spines' port count). Need more east-west bandwidth? Add spines (up to the leaves' uplink count). A 2-stage fabric with 32-port switches tops out at 32 leaves, so hyperscale fabrics add a 3rd "super-spine" stage connecting pods (RFC 7938 §3.2.3). When a fabric outgrows the 1,023 16-bit private ASNs (`64512–65534`), operators use the 32-bit private ASN range `4200000000–4294967294` (RFC 6996 §5).

SR Linux rejects all routes in and out of an eBGP session until explicit `import-policy` and `export-policy` are attached (RFC 8212 §4). FRRouting enforces a similar default (`bgp ebgp-requires-policy`), whereas older Cisco and Juniper releases shipped open.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-ebgp-underlay
```

## Security lens

- An `accept-all` import policy lets a compromised leaf or rogue peer inject any prefix—including another rack's `/24` or a more-specific `/25`—to hijack east-west traffic across the fabric.
- Unauthenticated TCP port 179 sessions on fabric links can be reset or spoofed by anyone who gains access to a leaf-spine link.
- Notice it: `show network-instance default protocols bgp neighbor` shows unexpected `received-routes` counts or unfamiliar peer prefixes.
- Stop it: enforce strict prefix-list import/export filters per role (covered in lab 3), add BGP maximum-prefix limits, and authenticate eBGP sessions with TCP Authentication Option (TCP-AO) plus Time to Live (TTL) hop-limit checks (covered in the internet-edge module).

## Further consideration

1. Many operators run IS-IS or OSPF as the underlay and Internal BGP (iBGP) only for the overlay, while hyperscalers prefer eBGP for the underlay (RFC 7938 §5.1). What operational problems does eBGP solve at 1,000+ switches, and what extra complexity does it introduce when you layer an overlay on top?
2. This lab configured `/31` Internet Protocol version 4 (IPv4) addresses on every leaf-spine link. How does BGP unnumbered (RFC 5549 / RFC 8950) eliminate `/31` link addressing using Internet Protocol version 6 (IPv6) link-local Router Advertisements, and what changes when you run `traceroute`?

## Reference

- [RFC 7938 §3.2 & §4.3](https://www.rfc-editor.org/rfc/rfc7938#section-3.2): Clos topology scaling and eBGP-only data center underlay
- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.2): BGP single best-path tie-breaking
- [RFC 6996 §4–§5](https://www.rfc-editor.org/rfc/rfc6996#section-4): Private Use 16-bit and 32-bit Autonomous System Numbers
- [RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212#section-4): Default eBGP route propagation behavior without policies
- [Nokia SR Linux 25.10 BGP Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux eBGP and routing-policy syntax
