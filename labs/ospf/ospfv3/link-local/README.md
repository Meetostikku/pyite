# Link-local adjacencies and OSPFv3 redesign

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: each router
floods a description of its own links, and every router computes its routes from the map they all
share. The module's first lab, `ospf-adjacencies-hellos`, tells OSPF's story, and every lab before
this series ran OSPF version 2, for Internet Protocol version 4 (IPv4).

**The problem: addresses woven into the protocol.** In OSPF version 2, IPv4 addresses are part of
how the protocol names neighbors and describes links. Internet Protocol version 6 (IPv6) needed more
than wider address fields. OSPF version 3 (OSPFv3) runs per link, talks to its neighbors over
link-local addresses, and keeps the map of links apart from the prefixes.

**Where it came from.** John Moy and two co-authors first brought OSPF to IPv6 in Request for
Comments (RFC) 2740, in December 1999. RFC 5340 replaced it in July 2008 with the same design plus a
set of fixes, and in 2010 RFC 5838 let OSPFv3 carry IPv4 routes as well. The reading
`ospf-reading-ospfv3` tells that story in more depth.

**Where this lab fits.** This is the first of three labs in the OSPFv3 series. It brings up OSPFv3 on
`r2` and follows the next hop to its link-local address. The next labs, `prefix-decoupling` and
`instance-id`, show prefixes moving apart from the topology and an OSPFv3-only header field.

## Before you start

<!-- only: srl -->
- `ospf-multi-area-virtual-links`: how Open Shortest Path First (OSPF) splits a network into areas with one database each,
  and how Area Border Routers (ABRs) join them, on SR Linux and FRRouting (FRR).
<!-- /only -->
<!-- only: frr -->
- `ospf-multi-area-virtual-links-frr`: how Open Shortest Path First (OSPF) splits a network into areas with one database each,
  and how Area Border Routers (ABRs) join them, on FRRouting (FRR).
<!-- /only -->
- Internet Protocol version 6 (IPv6) basics: how to read an address and a prefix length.

## Scenario

<!-- only: srl -->
Four routers carry pure Internet Protocol version 6 (IPv6) traffic between host `h1` in Area 1 and host `h2` in Area 0. `r1` and `r2` run Nokia SR Linux; `r3` and `r4` run FRR. `r1` (Area 1) and `r3`/`r4` (Area 0) already run Open Shortest Path First version 3 (OSPFv3). `r2` has its IPv6 addresses but no routing protocol yet. In this lab you bring up multi-area OSPFv3 on `r2`. You will see how OSPFv3 runs over link-local addresses (`fe80::`) and keeps topology apart from prefixes.
<!-- /only -->
<!-- only: frr -->
Four routers carry pure Internet Protocol version 6 (IPv6) traffic between host `h1` in Area 1 and host `h2` in Area 0. All four run FRR; `ospf6d` is FRR's OSPFv3 daemon. `r1` (Area 1) and `r3`/`r4` (Area 0) already run Open Shortest Path First version 3 (OSPFv3). `r2` has its IPv6 addresses but no routing protocol yet. In this lab you bring up multi-area OSPFv3 on `r2`. You will see how OSPFv3 runs over link-local addresses (`fe80::`) and keeps topology apart from prefixes.
<!-- /only -->

| Node | Platform | Role | IPv6 Loopback (Router ID) | Interfaces |
|------|----------|------|---------------------------|------------|
<!-- only: srl -->
| `r1` | SR Linux | Area 1 internal | `2001:db8:ffff::1/128` (`10.255.0.1`) | `e1-1` `2001:db8:1::1/64` → h1, `e1-2` `2001:db8:0:1::0/127` → r2 |
| `r2` | SR Linux | ABR (Area 1 ↔ Area 0) | `2001:db8:ffff::2/128` (`10.255.0.2`) | `e1-1` `2001:db8:0:1::1/127` → r1, `e1-2` `2001:db8:0:2::0/127` → r3 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | Area 1 internal | `2001:db8:ffff::1/128` (`10.255.0.1`) | `eth1` `2001:db8:1::1/64` → h1, `eth2` `2001:db8:0:1::0/127` → r2 |
| `r2` | FRR | ABR (Area 1 ↔ Area 0) | `2001:db8:ffff::2/128` (`10.255.0.2`) | `eth1` `2001:db8:0:1::1/127` → r1, `eth2` `2001:db8:0:2::0/127` → r3 |
<!-- /only -->
| `r3` | FRR | Area 0 router | `2001:db8:ffff::3/128` (`10.255.0.3`) | `eth1` `2001:db8:0:2::1/127` → r2, `eth2` `2001:db8:0:3::3/64` → r4 |
| `r4` | FRR | Area 0 router | `2001:db8:ffff::4/128` (`10.255.0.4`) | `eth1` `2001:db8:0:3::4/64` → r3, `eth2` `2001:db8:2::1/64` → h2 |

## Concepts for this lab

The reading lesson `ospf-reading-ospfv3` covers the full OSPFv3 background. Everything this lab uses is taught here.

### Why OSPFv3 talks over link-local addresses

**The problem.** In Open Shortest Path First version 2 (OSPFv2), two things were tied to global Internet Protocol version 4 (IPv4) subnets. Adjacencies depended on them, and IP prefixes were mixed into the topology graph. When the Internet Engineering Task Force (IETF) designed OSPFv3 for IPv6 (Request for Comments (RFC) 5340), it untangled both.

**The fix for adjacencies.** OSPFv3 routers talk strictly **per link**. They use IPv6 **link-local addresses** (`fe80::/10`), which every IPv6 interface must have (RFC 4291 §2.1). They send to IPv6 multicast **`ff02::5`** (AllSPFRouters) or **`ff02::6`** (AllDRouters). Each packet rides inside IPv6 with `Next Header = 89` and Hop Limit `1`, so it never leaves the link.

Think of a link-local address like an office intercom that only works inside one room. A transit link needs **no** global IPv6 address at all: both routers still reach `Full` over `fe80::` and forward global IPv6 traffic across it.

Neighbors are still identified by a 32-bit **Router ID**, written in dotted-quad form like `10.255.0.2`. An IPv6-only router has no IPv4 address to borrow one from, so you configure it explicitly.

**A smaller header.** RFC 5340 also trimmed the common OSPF header from 24 bytes to **16 bytes**. Authentication moved out of it, to IPv6 IPsec (RFC 4552) or the Authentication Trailer (RFC 7166). The header also gained an 8-bit **Instance ID**, which the third lab of this series is about.

```figure
type: header
title: OSPFv3 common header
note: "Layout from RFC 5340 Appendix A.3.1."
fields:
  - {name: Version, bits: 8, value: 3, about: "OSPF version; 2 is OSPFv2"}
  - {name: Type, bits: 8, about: "Packet type: 1 Hello, 2 Database Description, 3 Link State Request, 4 Link State Update, 5 Link State Acknowledgment"}
  - {name: Packet Length, short: Length, bits: 16, about: "Whole OSPF packet in bytes, including this header"}
  - {name: Router ID, bits: 32, about: "The sender's unique 32-bit identity"}
  - {name: Area ID, bits: 32, about: "The area this link belongs to"}
  - {name: Checksum, bits: 16, about: "Internet checksum over the packet and an IPv6 pseudo-header"}
  - {name: Instance ID, bits: 8, highlight: true, about: "Separates independent OSPF topologies sharing one link"}
  - {name: Reserved, short: Rsv, bits: 8, value: 0, about: "Unused, always zero"}
```

**Why the link, and not the subnet?** In IPv6, one link can carry several subnets, and two nodes can talk directly over it even if they share none of them. RFC 5340 gives that as its reason for running OSPF per link instead of per subnet ([RFC 5340 §2.1](https://www.rfc-editor.org/rfc/rfc5340.html#section-2.1)). Sharing a subnet no longer decides who your neighbor is. Sharing a wire does.

### How far each LSA travels: flooding scope (RFC 5340 §2.3)

**The idea.** Routers share what they know in Link-State Advertisements (LSAs). Some facts only matter on one wire, some to one area, some to every router. OSPFv3 writes that reach, the **flooding scope**, into the LSA's type number itself.

**How.** The LS Type field is 16 bits: `[U][S2][S1][Function Code]` (RFC 5340 Appendix A.4.2.1). The two `S` bits set the scope, and they show up as the top hex digit of the type:

| `S2 S1` | Scope | Type looks like | Example in this lab |
|---------|-------|-----------------|---------------------|
| `00` | one link | `0x00xx` | `0x0008` Link-LSA |
| `01` | one area | `0x20xx` | `0x2001`, `0x2002`, `0x2003`, `0x2009` |
| `10` | whole Autonomous System (AS) | `0x40xx` | `0x4005` (not used here) |

The `U` bit says what to do with an LSA type a router doesn't understand. `1` means flood it anyway, as if understood; `0` means keep it on the link only.

Because each LSA carries its own scope, OSPFv3 can split LSAs cleanly by job:

- **Link-LSA (`0x0008`, link-local scope):** *"What is my `fe80::` next-hop address (and local prefixes) on this wire?"* Never leaves the single link.
- **Router-LSA (`0x2001`, area scope):** *"Which routers am I connected to?"* Lists only neighbor Router IDs and 32-bit Interface IDs (the number a router gives each of its own interfaces, [RFC 5340 §4.1.2](https://www.rfc-editor.org/rfc/rfc5340.html#section-4.1.2)), with **zero IPv6 prefixes**.
- **Network-LSA (`0x2002`, area scope):** *"Which routers sit on this broadcast segment?"* Originated by the Designated Router (DR); lists only attached Router IDs, with **zero IPv6 prefixes**.
- **Intra-Area-Prefix-LSA (`0x2009`, area scope):** *"Which IPv6 prefixes live on that router or broadcast link?"* Carries intra-area IPv6 prefixes separately from the topology graph.
- **Inter-Area-Prefix-LSA (`0x2003`, area scope):** *"Which IPv6 prefixes live in another area?"* The IPv6 equivalent of OSPFv2's Type 3 Summary-LSA.

Step through how far each kind of LSA travels in this lab once `r2` runs OSPFv3:

<!-- only: srl -->
```show
title: Link, area and inter-area LSAs on this lab's chain
text: r2 is the ABR between Area 1 (r1) and Area 0 (r3, r4). Watch where each LSA stops.
simplifies: "One LSA of each kind; acknowledgments and r1's and r4's own LSAs are left out. r4 is not adjacent to r3 yet (that is the third lab), so Area 0 flooding stops at r3 here."
simulate:
  - caption: "r2's Link-LSA (0x0008) for its e1-2 interface carries its fe80:: address. Its scope is the link, so it reaches r3 and stops there."
    send: [{from: r2, to: r3, label: "0x0008 Link-LSA", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.2, LSA: Link-LSA (0x0008), Scope: link-local, Link-local addr: "r2's fe80:: address"}, tag: [LSA, Scope], color: "#1c7ed6"}]
    ports: {r3:eth1: {text: link-local only, tone: muted}}
  - caption: r2's Area 0 Router-LSA (0x2001) lists only its neighbors and Interface IDs, no prefixes. It floods through Area 0, to every router r2 has a path of adjacencies to, but it never enters Area 1.
    send: [{path: [r2, r3], label: "0x2001 Router-LSA", pdu: {proto: OSPFv3 LS Update, LSA: Router-LSA (0x2001), Adv Router: 10.255.0.2, Area: 0.0.0.0, Links: neighbors + Interface IDs, Prefixes: none}, tag: [LSA, Prefixes], color: "#1c7ed6"}]
    ports: {r3:eth1: null, r2:e1-1: {text: area 0 only, tone: muted}}
  - caption: Area 1's prefixes, such as h1's 2001:db8:1::/64, enter Area 0 as Inter-Area-Prefix-LSAs (0x2003) that r2 originates as ABR.
    send: [{path: [r2, r3], label: "0x2003 · 2001:db8:1::/64", pdu: {proto: OSPFv3 LS Update, LSA: Inter-Area-Prefix (0x2003), Adv Router: 10.255.0.2, Area: 0.0.0.0, Prefix: "2001:db8:1::/64"}, tag: [LSA, Prefix], color: "#2b8a3e"}]
    ports: {r2:e1-1: null}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Link, area and inter-area LSAs on this lab's chain
text: r2 is the ABR between Area 1 (r1) and Area 0 (r3, r4). Watch where each LSA stops.
simplifies: "One LSA of each kind; acknowledgments and r1's and r4's own LSAs are left out. r4 is not adjacent to r3 yet (that is the third lab), so Area 0 flooding stops at r3 here."
simulate:
  - caption: "r2's Link-LSA (0x0008) for its eth2 interface carries its fe80:: address. Its scope is the link, so it reaches r3 and stops there."
    send: [{from: r2, to: r3, label: "0x0008 Link-LSA", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.2, LSA: Link-LSA (0x0008), Scope: link-local, Link-local addr: "r2's fe80:: address", Prefix: "2001:db8:0:2::/127"}, tag: [LSA, Scope], color: "#1c7ed6"}]
    ports: {r3:eth1: {text: link-local only, tone: muted}}
  - caption: r2's Area 0 Router-LSA (0x2001) lists only its neighbors and Interface IDs, no prefixes. It floods through Area 0, to every router r2 has a path of adjacencies to, but it never enters Area 1.
    send: [{path: [r2, r3], label: "0x2001 Router-LSA", pdu: {proto: OSPFv3 LS Update, LSA: Router-LSA (0x2001), Adv Router: 10.255.0.2, Area: 0.0.0.0, Links: neighbors + Interface IDs, Prefixes: none}, tag: [LSA, Prefixes], color: "#1c7ed6"}]
    ports: {r3:eth1: null, r2:eth1: {text: area 0 only, tone: muted}}
  - caption: Area 1's prefixes, such as h1's 2001:db8:1::/64, enter Area 0 as Inter-Area-Prefix-LSAs (0x2003) that r2 originates as ABR.
    send: [{path: [r2, r3], label: "0x2003 · 2001:db8:1::/64", pdu: {proto: OSPFv3 LS Update, LSA: Inter-Area-Prefix (0x2003), Adv Router: 10.255.0.2, Area: 0.0.0.0, Prefix: "2001:db8:1::/64"}, tag: [LSA, Prefix], color: "#2b8a3e"}]
    ports: {r2:eth1: null}
```
<!-- /only -->

### How a router builds an IPv6 route from three layers (RFC 5340 §4.8.2)

Because the LSAs are split by job, a router builds each IPv6 route in three steps:

1. **Topology.** It runs Dijkstra's Shortest Path First (SPF) over the `Router-LSA`s (`0x2001`) and `Network-LSA`s (`0x2002`). They name routers by Router ID and links by Interface ID, never by address. The result is the best neighbor and the interface out.
2. **Next hop.** It looks up that neighbor's `Link-LSA` (`0x0008`) on that outgoing interface. That gives the neighbor's `fe80::` address, the next hop.
3. **Prefixes.** It attaches the destination prefixes from the `Intra-Area-Prefix-LSA`s (`0x2009`) and `Inter-Area-Prefix-LSA`s (`0x2003`).

The result goes into the Forwarding Information Base (FIB), the table the router forwards from:

```mermaid
flowchart LR
  T["Router/Network LSAs<br/>(0x2001 / 0x2002)<br/>Topology only"] --> SPF["Dijkstra SPF"]
  L["Link-LSA (0x0008)<br/>fe80:: next hop"] --> FIB["IPv6 FIB<br/>(prefix via fe80::)"]
  P["Prefix LSAs<br/>(0x2009 / 0x2003)<br/>IPv6 prefixes"] --> FIB
  SPF --> FIB
```

<details class="deeper"><summary>Going deeper: the Link-LSA, the next-hop calculation, and life with link-local next hops (RFC 5340 §4.4.3.8, §4.8.2)</summary>

A router originates one Link-LSA per attached link that supports two or more routers (RFC 5340 says not on virtual links). Its Link State ID is the router's Interface ID on that link, and its body holds four things:

| Field | Size | Example on `r2`–`r3` |
|-------|------|----------------------|
| Router Priority, Options | 1 + 3 bytes | the interface's priority and the router's option bits |
| Link-local Interface Address | 16 bytes | `r2`'s `fe80::` address |
<!-- only: srl -->
| Number of prefixes | 4 bytes | `1` from SR Linux's `r2`, `2` from FRR (see below) |
<!-- /only -->
<!-- only: frr -->
| Number of prefixes | 4 bytes | 2 from FRR (see below) |
<!-- /only -->
| Prefixes | 4 bytes + address words each | `2001:db8:0:2::/127` takes 4 + 16 bytes, a `/64` 4 + 8 |

So a Link-LSA is 44 bytes with no prefixes (20-byte header plus 24). Each prefix adds 4 bytes plus the address rounded up to whole 32-bit words (RFC 5340 A.4.1): 16 bytes for a `/127` or `/128`, 8 for a `/64`.

<!-- only: srl -->
The two platforms list different prefixes. `show ipv6 ospf6 database link detail` on `r3` shows it:

- **FRR 10.4** lists two prefixes on `r2`–`r3`. One is the `/127`. The other is its own interface address as a `/128` with the local-address bit (`LA` in FRR's output). RFC 5340 A.4.1.1 defines that bit as "this prefix is an interface address of the advertising router". An FRR router's Link-LSA on that link shows `Number of Prefix: 2` and `Length: 84` (20 + 24 + 2 × 20). `r3`'s on its `/64` toward `r4` shows `Length: 56`.
- **SR Linux's `r2`** lists one, the `/127` without the `/128`. Its Link-LSA shows `Number of Prefix: 1` and `Length: 64` (20 + 24 + 20).
<!-- /only -->
<!-- only: frr -->
FRR 10.4 lists two prefixes on `r2`–`r3`. One is the `/127`. The other is its own interface address as a `/128` with the local-address bit (`LA` in FRR's output). RFC 5340 A.4.1.1 defines that bit as "this prefix is an interface address of the advertising router". `show ipv6 ospf6 database link detail` on `r3` shows `Number of Prefix: 2` and `Length: 84` (20 + 24 + 2 × 20) for an FRR router's Link-LSA on that link. `r3`'s on its `/64` toward `r4` shows `Length: 56`.
<!-- /only -->

On a Local Area Network (LAN) the prefixes matter: the DR copies them out of every Link-LSA into the LAN's Intra-Area-Prefix-LSA. On a point-to-point link they are informational.

The next-hop rule itself (§4.8.2): when SPF reaches a router that shares a link with you, the next hop is the link-local address in that router's Link-LSA for the link. The RFC also allows the source address of the neighbor's Hellos on links where Hellos are exchanged, which is the same address here. On point-to-point links an operator may switch the Link-LSA off (LinkLSASuppression, §3.5), and the Hello source is then the only way.

A link-local next hop only means something together with its egress interface, because every link reuses `fe80::/10`. That is why IPv6 routes read `via fe80::... , eth1` and why a static route with a link-local next hop needs the interface named.

Operationally, three things change:

- Traceroute shows whichever global address the router picks as the source of its Internet Control Message Protocol version 6 (ICMPv6) errors, which need not be an address on the link.
- Monitoring by interface address needs another key, such as the interface name.
- A replaced line card or a new Media Access Control (MAC) address can change an `fe80::` address derived from the MAC ([RFC 4291 Appendix A](https://www.rfc-editor.org/rfc/rfc4291.html#appendix-A)), which is harmless to OSPF but surprises anyone who wrote it down.

</details>

### Reading `show ipv6 ospf6 database` and `show ipv6 route ospf6` on FRR

<!-- only: srl -->
`show ipv6 ospf6 database` groups LSAs by flooding scope: `Area Scoped`, `I/F Scoped` (one section per interface) and `AS Scoped`. Each row shows `LSId`, `AdvRouter`, `Age` and `SeqNum`. FRR abbreviates the types:
<!-- /only -->
<!-- only: frr -->
`show ipv6 ospf6 database` groups LSAs by flooding scope: `Area Scoped`, `I/F Scoped` (one section per interface) and `AS Scoped`. Each row shows `LSId`, `AdvRouter`, `Age`, `SeqNum` and a `Payload` column with the most useful body field. FRR abbreviates the types:
<!-- /only -->

<!-- only: srl -->
| FRR shows | LS Type | LSA |
|-----------|---------|-----|
| `Rtr` | `0x2001` | Router-LSA |
| `Net` | `0x2002` | Network-LSA |
| `IAP` | `0x2003` | Inter-Area-Prefix-LSA |
| `Lnk` | `0x0008` | Link-LSA |
| `INP` | `0x2009` | Intra-Area-Prefix-LSA |
<!-- /only -->
<!-- only: frr -->
| FRR shows | LS Type | LSA | `Payload` shows |
|-----------|---------|-----|-----------------|
| `Rtr` | `0x2001` | Router-LSA | the neighbor's `Router ID/Interface ID` |
| `Net` | `0x2002` | Network-LSA | an attached router |
| `IAP` | `0x2003` | Inter-Area-Prefix-LSA | the prefix |
| `Lnk` | `0x0008` | Link-LSA | the `fe80::` address, then any global prefix |
| `INP` | `0x2009` | Intra-Area-Prefix-LSA | the prefix |
<!-- /only -->

<!-- only: srl -->
In `show ipv6 route ospf6`, every learned prefix is marked `O>*`: FRR's routing table does not split intra-area from inter-area routes (`show ipv6 ospf6 route` does). Each points to a `fe80::` next hop, learned from the neighbor's `Lnk` LSA, not to a global `/127` address. On SR Linux, `show network-instance default route-table ipv6-unicast summary` shows the same `fe80::` next hop, with protocol `ospfv3`.
<!-- /only -->
<!-- only: frr -->
In `show ipv6 route ospf6`, every learned prefix is marked `O>*`: FRR's routing table (zebra) does not split intra-area from inter-area routes. `show ipv6 ospf6 route` does, with `N IA` for intra-area and `N IE` for inter-area, which is easy to misread. Each route points to a `fe80::` next hop, learned from the neighbor's `Lnk` LSA, not to a global `/127` address. Lines marked just `O` (no `>*`) are OSPFv3's copy of a directly connected prefix, which loses to the connected route.
<!-- /only -->

## Bring up r2 and follow the next hop

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: SR Linux vs FRR differences</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: what FRR puts in a Link-LSA</summary>
<!-- /only -->

<!-- only: srl -->
**SR Linux vs FRR notes:**
- **Point-to-point Link-LSA contents:** SR Linux's `Link-LSA` (`0x0008`) carries its `fe80::` link-local address and the link's prefix (`2001:db8:0:2::/127`); FRR's carries its `fe80::` address, the `/127` and also its global interface address as a `/128` with the `LA` bit (`2001:db8:0:2::1/128`). Both interoperate per RFC 5340 §4.4.3.8.
- **Router-LSA origination with zero neighbors:** On SR Linux 25.10, `r1` does not originate an `ospfv3-router-lsa` until its first transit adjacency comes up.
<!-- /only -->
<!-- only: frr -->
**What FRR puts in a Link-LSA:** RFC 5340 §4.4.3.8 requires the link-local address and lets the router list the link's prefixes too. FRR does both: its `Link-LSA` (`0x0008`) carries the `fe80::` address *and* the interface's global prefix (`2001:db8:0:2::/127`). See it with `show ipv6 ospf6 database link detail`. Neighbors use only the link-local address as the next hop.
<!-- /only -->

</details>

**Predict.** `r2–r3` has global IPv6 addresses `2001:db8:0:2::0/127` and `::1/127`. After `r2` joins Area 0, `r3` will install a route for `2001:db8:1::/64`. Which next hop will it show, `2001:db8:0:2::0` or a `fe80::` address? Which interface will it name with it, and which of `r2`'s LSAs will have supplied the next hop and which the prefix?

<!-- only: srl -->
**Task 1.** On `r2`, configure OSPFv3 (`version ospf-v3`, `address-family ipv6-unicast`, `router-id 10.255.0.2`) as an ABR connecting Area `0.0.0.1` (`ethernet-1/1.0`, point-to-point, metric `10`) and Area `0.0.0.0` (`ethernet-1/2.0`, point-to-point, metric `10`, plus passive `system0.0`):
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `r2`, start OSPFv3 (`router ospf6` with `ospf6 router-id 10.255.0.2`, since an IPv6-only router has no IPv4 address to borrow one from) as an ABR connecting Area `0.0.0.1` (`eth1`, point-to-point, cost `10`) and Area `0.0.0.0` (`eth2`, point-to-point, cost `10`, plus passive `lo`):
<!-- /only -->

<!-- only: srl -->
```on:r2
enter candidate
set / network-instance default protocols ospf instance v3 admin-state enable
set / network-instance default protocols ospf instance v3 version ospf-v3
set / network-instance default protocols ospf instance v3 address-family ipv6-unicast
set / network-instance default protocols ospf instance v3 router-id 10.255.0.2
set / network-instance default protocols ospf instance v3 area 0.0.0.0 interface system0.0 passive true
set / network-instance default protocols ospf instance v3 area 0.0.0.0 interface ethernet-1/2.0 interface-type point-to-point
set / network-instance default protocols ospf instance v3 area 0.0.0.0 interface ethernet-1/2.0 metric 10
set / network-instance default protocols ospf instance v3 area 0.0.0.1 interface ethernet-1/1.0 interface-type point-to-point
set / network-instance default protocols ospf instance v3 area 0.0.0.1 interface ethernet-1/1.0 metric 10
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r2
configure terminal
router ospf6
 ospf6 router-id 10.255.0.2
 log-adjacency-changes
exit
interface lo
 ipv6 ospf6 area 0.0.0.0
 ipv6 ospf6 passive
exit
interface eth1
 ipv6 ospf6 area 0.0.0.1
 ipv6 ospf6 network point-to-point
 ipv6 ospf6 cost 10
exit
interface eth2
 ipv6 ospf6 area 0.0.0.0
 ipv6 ospf6 network point-to-point
 ipv6 ospf6 cost 10
exit
end
```
<!-- /only -->

Inspect the adjacencies, Link-State Database (LSDB), and IPv6 routing table on `r2` and `r3`:

<!-- only: srl -->
```on:r2
show network-instance default protocols ospf neighbor
show network-instance default route-table ipv6-unicast summary
```
<!-- /only -->
<!-- only: frr -->
```on:r2
show ipv6 ospf6 neighbor
show ipv6 route ospf6
```
<!-- /only -->

```on:r3
show ipv6 ospf6 neighbor
show ipv6 ospf6 database
show ipv6 route ospf6
```

```vendors
junos:
  cmd: show ospf3 neighbor
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: /configure router "Base" ospf3 0 area 0.0.0.0 interface "to-r3" interface-type point-to-point
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

<!-- only: srl -->
Open **Capture** on `r2:e1-2` with the **OSPF** preset (`proto 89`). Every OSPFv3 packet rides inside IPv6 (`Next Header: 89`) from a `fe80::` source to `ff02::5`:
<!-- /only -->
<!-- only: frr -->
Open **Capture** on `r2:eth2` with the **OSPF** preset (`proto 89`). Every OSPFv3 packet rides inside IPv6 (`Next Header: 89`) from a `fe80::` source to `ff02::5`:
<!-- /only -->

<!-- only: srl -->
```text
    1 0.000000000 fe80::a8c1:abff:fe87:739e → ff02::5      OSPF 94 Hello Packet
    2 0.230791953 fe80::185e:3ff:feff:2 → ff02::5          OSPF 94 Hello Packet
```
<!-- /only -->
<!-- only: frr -->
```text
17:59:36.882962 IP6 fe80::a8c1:abff:feec:91f1 > ff02::5: OSPFv3, Hello, length 36
17:59:44.983220 IP6 fe80::a8c1:abff:fe5c:bc15 > ff02::5: OSPFv3, Hello, length 40
17:59:44.983307 IP6 fe80::a8c1:abff:feec:91f1 > ff02::5: OSPFv3, Database Description, length 28
17:59:44.983411 IP6 fe80::a8c1:abff:fe5c:bc15 > ff02::5: OSPFv3, Database Description, length 128
17:59:44.983521 IP6 fe80::a8c1:abff:feec:91f1 > ff02::5: OSPFv3, LS-Request, length 76
17:59:44.983528 IP6 fe80::a8c1:abff:feec:91f1 > ff02::5: OSPFv3, Database Description, length 88
17:59:44.983556 IP6 fe80::a8c1:abff:fe5c:bc15 > ff02::5: OSPFv3, LS-Update, length 308
```
<!-- /only -->

<!-- only: srl -->
Each frame is 94 bytes: a 14-byte Ethernet header, the 40-byte IPv6 header, and a 40-byte OSPFv3 Hello (16-byte common header, 20 bytes of fixed Hello fields, and 4 bytes for the one neighbor it lists).
<!-- /only -->
<!-- only: frr -->
tcpdump's `length` is the OSPFv3 packet alone. The first Hello is 36 bytes (16-byte common header plus 20 bytes of fixed Hello fields, no neighbors yet); the answer is 40 because it lists one neighbor. The Database Description (DD) packets grow by 20 bytes for every LSA header they carry: 28 bytes is an empty one, 128 carries five headers.
<!-- /only -->

### What happened

`r2` brought up link-local adjacencies with `r1` (Area 1) and `r3` (Area 0). No global IPv6 subnet was checked. On `r2–r3`, each router sent a `Link-LSA` (`Lnk`) carrying its `fe80::` address. `r3` used `r2`'s `Link-LSA` to install `2001:db8:1::/64` via `fe80::...` on `eth1`, not via `2001:db8:0:2::0`. Because `r2` touches both Area 1 and Area 0, it is the ABR: it turned Area 1's prefixes into `Inter-Area-Prefix-LSAs` (`IAP`) and flooded them into Area 0.

Step through the packets on `r2`–`r3` in the order they appeared:

<!-- only: srl -->
```show
title: "OSPFv3 link-local Hello, Link-LSA, and Inter-Area-Prefix exchange on r2–r3"
text: "Live mode captures real OSPFv3 packets on r2:e1-2 after Task 1. Simulate steps through the link-local Hellos, the Link-LSAs and the first Inter-Area-Prefix LSA."
live: {link: "r2:e1-2", filter: "proto 89", match: "Hello|LS Update", label: "OSPFv3", color: "#1c7ed6"}
simulate:
  - caption: "r2's first Hello on e1-2 is an IPv6 packet with r2's fe80:: link-local source address and destination address ff02::5 (AllSPFRouters), Instance ID 0. Nothing in it mentions the global /127 on the link."
    send:
      - {from: r2, to: r3, label: "Hello fe80:: → ff02::5 (IID 0)", color: "#1c7ed6", pdu: {proto: OSPFv3 Hello, Src address: "r2's fe80:: address", Dst address: ff02::5, Router ID: 10.255.0.2, Instance ID: 0, Hello/Dead: 10/40 s, Neighbors: none}, tag: [Src address, Instance ID]}
  - caption: "r3 answers from its own fe80:: address and lists 10.255.0.2, so both see two-way talk. Neighbors are identified by Router ID, never by address, and on this point-to-point link they go on to Full."
    send:
      - {from: r3, to: r2, label: "Hello fe80:: → ff02::5 (2-Way)", color: "#1c7ed6", pdu: {proto: OSPFv3 Hello, Src address: "r3's fe80:: address", Dst address: ff02::5, Router ID: 10.255.0.3, Instance ID: 0, Neighbors: 10.255.0.2}, new: [Neighbors], tag: [Neighbors]}
  - caption: "Each router sends a Link-LSA (0x0008) carrying its fe80:: address on this wire. Its scope is the link, so neither copy goes any further. This is what r3 will use as the next hop."
    send:
      - {from: r2, to: r3, label: "Link-LSA (0x0008, fe80::)", color: "#2b8a3e", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.2, LSA: Link-LSA (0x0008), Link-local addr: "r2's fe80:: address"}, tag: [Link-local addr]}
      - {from: r3, to: r2, label: "Link-LSA (0x0008, fe80::)", color: "#2b8a3e", at: 0.3, pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.3, LSA: Link-LSA (0x0008), Link-local addr: "r3's fe80:: address"}, tag: [Link-local addr]}
  - caption: "r2 touches Area 1 and Area 0, so it is an ABR. It originates an Inter-Area-Prefix-LSA (0x2003) into Area 0 for Area 1's 2001:db8:1::/64, with itself as Advertising Router."
    send:
      - {from: r2, to: r3, label: "Inter-Area-Prefix (2001:db8:1::/64)", color: "#e8590c", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.2, LSA: Inter-Area-Prefix (0x2003), Adv Router: 10.255.0.2, Prefix: "2001:db8:1::/64"}, tag: [LSA, Prefix]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "OSPFv3 link-local Hello, Link-LSA, and Inter-Area-Prefix exchange on r2–r3"
text: "Live mode captures real OSPFv3 packets on r2:eth2 after Task 1. Simulate steps through the link-local Hellos, the Link-LSAs and the first Inter-Area-Prefix LSA."
live: {link: "r2:eth2", filter: "proto 89", match: "Hello|LS Update", label: "OSPFv3", color: "#1c7ed6"}
simulate:
  - caption: "r2's first Hello on eth2 is an IPv6 packet with r2's fe80:: link-local source address and destination address ff02::5 (AllSPFRouters), Instance ID 0. Nothing in it mentions the global /127 on the link."
    send:
      - {from: r2, to: r3, label: "Hello fe80:: → ff02::5 (IID 0)", color: "#1c7ed6", pdu: {proto: OSPFv3 Hello, Src address: "r2's fe80:: address", Dst address: ff02::5, Router ID: 10.255.0.2, Instance ID: 0, Hello/Dead: 10/40 s, Neighbors: none}, tag: [Src address, Instance ID]}
  - caption: "r3 answers from its own fe80:: address and lists 10.255.0.2, so both see two-way talk. Neighbors are identified by Router ID, never by address, and on this point-to-point link they go on to Full."
    send:
      - {from: r3, to: r2, label: "Hello fe80:: → ff02::5 (2-Way)", color: "#1c7ed6", pdu: {proto: OSPFv3 Hello, Src address: "r3's fe80:: address", Dst address: ff02::5, Router ID: 10.255.0.3, Instance ID: 0, Neighbors: 10.255.0.2}, new: [Neighbors], tag: [Neighbors]}
  - caption: "Each router sends a Link-LSA (0x0008) carrying its fe80:: address on this wire. Its scope is the link, so neither copy goes any further. This is what r3 will use as the next hop."
    send:
      - {from: r2, to: r3, label: "Link-LSA (0x0008, fe80::)", color: "#2b8a3e", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.2, LSA: Link-LSA (0x0008), Link-local addr: "r2's fe80:: address"}, tag: [Link-local addr]}
      - {from: r3, to: r2, label: "Link-LSA (0x0008, fe80::)", color: "#2b8a3e", at: 0.3, pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.3, LSA: Link-LSA (0x0008), Link-local addr: "r3's fe80:: address"}, tag: [Link-local addr]}
  - caption: "r2 touches Area 1 and Area 0, so it is an ABR. It originates an Inter-Area-Prefix-LSA (0x2003) into Area 0 for Area 1's 2001:db8:1::/64, with itself as Advertising Router."
    send:
      - {from: r2, to: r3, label: "Inter-Area-Prefix (2001:db8:1::/64)", color: "#e8590c", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.2, LSA: Inter-Area-Prefix (0x2003), Adv Router: 10.255.0.2, Prefix: "2001:db8:1::/64"}, tag: [LSA, Prefix]}
```
<!-- /only -->

Step through how `r3` built that route, one LSA layer at a time:

<!-- only: srl -->
```show
title: Topology, then next hop, then prefix
text: "r3 installs 2001:db8:1::/64 from three different LSAs in its database after Task 1. Follow the arrows from the prefix back to an address r3 can send to."
simplifies: "Only the LSAs this one route uses; r2's other Inter-Area-Prefix-LSAs, its Intra-Area-Prefix-LSA and r3's own LSAs are left out."
scene:
  type: table
  from: "ospf-ospfv3-link-local, r3's ospf6 database and routes after Task 1 (throwaway run, Dec 21)"
  refs: {"prefixes (0x2003)": {from: "topology (0x2001)"}, "topology (0x2001)": {interface ID: "next hops (0x0008, eth1)"}}
tables:
  "prefixes (0x2003)":
    columns: [prefix, metric, from]
    rows:
      - ["2001:db8:1::/64", "26", r2]
  "topology (0x2001)":
    columns: [router, link, interface ID, metric]
    rows:
      - [r2, point-to-point to 10.255.0.3, 0.0.0.3, "10"]
  "next hops (0x0008, eth1)":
    columns: [Link State ID, from, link-local address, prefix]
    rows:
      - [0.0.0.3, r2, "fe80::18c5:3ff:feff:2", "2001:db8:0:2::/127"]
      - [0.0.11.63, r3 itself, "fe80::a8c1:abff:fe01:8b62", "2001:db8:0:2::/127"]
simulate:
  - caption: "The prefix: r2, the ABR, advertises Area 1's 2001:db8:1::/64 into Area 0 in an Inter-Area-Prefix-LSA, at metric 26 from r2. The LSA says who, not how to get there."
    mark: {"prefixes (0x2003)": {"2001:db8:1::/64": {from: warn}}}
  - caption: "The topology: r2's Router-LSA has one point-to-point link, to r3, on r2's interface 0.0.0.3. No addresses at all, only Router IDs and Interface IDs. r3's own link to r2 costs 10."
    mark: {"topology (0x2001)": {r2: {interface ID: warn}}}
  - caption: "The next hop: on eth1, the Link-LSA whose Link State ID is that same interface ID, 0.0.0.3, is r2's. It carries r2's link-local address, fe80::18c5:3ff:feff:2. The global /127 is in it too, but never used as a next hop."
    mark: {"next hops (0x0008, eth1)": {0.0.0.3: {link-local address: ok}}}
  - caption: "Put together: show ipv6 route gives 2001:db8:1::/64 at metric 36 (r3's 10 to r2 plus r2's 26), via fe80::18c5:3ff:feff:2 out eth1."
    mark: {"prefixes (0x2003)": {"2001:db8:1::/64": ok}, "topology (0x2001)": {r2: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Topology, then next hop, then prefix
text: r3 installs 2001:db8:1::/64 from three different LSAs.
simplifies: Shows r3's lookup only; SPF over Area 0 is shown as its result.
tables:
  "r3: route to 2001:db8:1::/64":
    columns: [step, from LSA, result]
    rows: []
simulate:
  - caption: SPF over the Router-LSAs (0x2001) of Area 0 says r2 is the best neighbor, out eth1. No addresses are involved, only Router IDs and Interface IDs.
    tables: {"r3: route to 2001:db8:1::/64": {set: [[1 topology, 0x2001 Router-LSAs, "r2, egress eth1"]]}}
  - caption: "r3 looks up r2's Link-LSA (0x0008) on eth1 to learn r2's address on that wire, its fe80:: link-local address."
    tables: {"r3: route to 2001:db8:1::/64": {set: [[2 next hop, 0x0008 Link-LSA, "fe80:: of r2"]]}}
  - caption: Finally r3 hangs the prefix on it, taken from r2's Inter-Area-Prefix-LSA (0x2003). The global /127 on the link is never used.
    tables: {"r3: route to 2001:db8:1::/64": {set: [[3 prefix, 0x2003 Inter-Area-Prefix, "2001:db8:1::/64 via fe80::"]]}}
  - caption: Traffic from r3 with destination address in 2001:db8:1::/64 now crosses r2 into Area 1. It would keep working even if the /127 were removed from the r2–r3 link.
    send: [{path: [r3, r2, r1, h1], label: "dst 2001:db8:1::10", color: "#e8590c"}]
```
<!-- /only -->

```quiz
question: "Why does `r3` show `2001:db8:1::/64` via a `fe80::` address instead of `2001:db8:0:2::0`?"
choices:
  - text: "FRR hides global addresses in routing output"
    why: "Nothing is hidden: the next hop really is r2's link-local address."
  - text: "OSPFv3 takes the next hop from r2's Link-LSA, which carries r2's link-local address"
    correct: true
    why: "OSPFv3 runs per link over fe80:: addresses, and the Link-LSA tells neighbors which address to forward to."
  - text: "The /127 is in the wrong area, so OSPFv3 can't use it"
    why: "The /127 is in Area 0 like the link. OSPFv3 simply never uses global addresses as next hops."
```

```quiz
question: "`r2`'s Area 0 Router-LSA (0x2001) arrives on `r3`. Which IPv6 prefixes does it contain?"
choices:
  - text: "r2's loopback and both of its /127s"
    why: "That's how OSPFv2's Router-LSA works. OSPFv3 moved every prefix out into separate prefix LSAs."
  - text: "None: it lists only neighbors and Interface IDs"
    correct: true
    why: "In OSPFv3 the Router-LSA describes topology alone. Prefixes travel in Intra-Area-Prefix and Inter-Area-Prefix LSAs."
  - text: "All of Area 1's prefixes, because r2 is the ABR"
    why: "Area 1's prefixes reach Area 0 as Inter-Area-Prefix-LSAs (0x2003), not inside the Router-LSA."
```

<!-- only: srl -->
```quiz
question: "Does `r1` in Area 1 ever receive `r2`'s Link-LSA for its `e1-2` interface?"
choices:
  - text: "Yes, every router in the area gets it"
    why: "That's area scope (0x20xx). A Link-LSA's type 0x0008 means link-local scope."
  - text: "No: it stays on the r2–r3 link"
    correct: true
    why: "Link-LSAs only describe a router's address on one wire, so they are flooded on that wire alone. r1 gets r2's Link-LSA for e1-1 instead."
  - text: "Only if r1 asks for it in an LS Request"
    why: "LS Requests can only ask for LSAs a neighbor is allowed to share on that link; r2's e1-2 Link-LSA never belongs to the r1–r2 link."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Does `r1` in Area 1 ever receive `r2`'s Link-LSA for its `eth2` interface?"
choices:
  - text: "Yes, every router in the area gets it"
    why: "That's area scope (0x20xx). A Link-LSA's type 0x0008 means link-local scope."
  - text: "No: it stays on the r2–r3 link"
    correct: true
    why: "Link-LSAs only describe a router's address on one wire, so they are flooded on that wire alone. r1 gets r2's Link-LSA for eth1 instead."
  - text: "Only if r1 asks for it in an LS Request"
    why: "LS Requests can only ask for LSAs a neighbor is allowed to share on that link; r2's eth2 Link-LSA never belongs to the r1–r2 link."
```
<!-- /only -->

## Summary

- OSPFv3 runs per link, not per subnet. Routers talk between link-local addresses, so a transit link needs no global
  IPv6 address.
- Every router still needs a 32-bit Router ID. An IPv6-only router has no IPv4 address to borrow one from, so you
  configure it.
- The LS Type itself says how far an LSA travels: one link, one area or the whole Autonomous System.
- Topology and prefixes are kept apart. Router-LSAs and Network-LSAs name routers and links; separate LSAs carry the
  prefixes.
- A router builds a route in three steps: the path from the topology LSAs, the next hop from the neighbor's Link-LSA,
  and the destination from the prefix LSAs.
- You brought up OSPFv3 on r2 in two areas, and r3 installed h1's prefix through r2's link-local address, not
  through a global one.
- Any IPv6 host on an active link could form an adjacency, so keep host-facing interfaces passive and authenticate the
  others.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link-local address | An address from fe80::/10 that works only on one link; every IPv6 interface has one | Why OSPFv3 talks over link-local addresses |
| Router ID | A router's 32-bit identity, written like an IPv4 address | Why OSPFv3 talks over link-local addresses |
| Flooding scope | How far an LSA travels, written into its type number | How far each LSA travels: flooding scope (RFC 5340 §2.3) |
| Interface ID | The number a router gives each of its own interfaces | How far each LSA travels: flooding scope (RFC 5340 §2.3) |
| Link-LSA | A router's link-local address and prefixes on one link | How far each LSA travels: flooding scope (RFC 5340 §2.3) |
| Router-LSA (OSPFv3) | Which routers a router connects to, with no prefixes | How far each LSA travels: flooding scope (RFC 5340 §2.3) |
| Network-LSA (OSPFv3) | Which routers sit on a broadcast segment, with no prefixes | How far each LSA travels: flooding scope (RFC 5340 §2.3) |
| Intra-Area-Prefix-LSA | The prefixes that belong to a router or a broadcast link in the area | How far each LSA travels: flooding scope (RFC 5340 §2.3) |
| Inter-Area-Prefix-LSA | A prefix in another area, the counterpart of the Type 3 Summary-LSA | How far each LSA travels: flooding scope (RFC 5340 §2.3) |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-ospfv3-link-local
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-ospfv3-link-local-frr
```
<!-- /only -->

## Security lens

- OSPFv3 has no authentication field in its header and runs over link-local addresses (`fe80::`). So any IPv6-capable host on a non-passive link can form an OSPFv3 adjacency, without even a global IPv6 address.
<!-- only: srl -->
- Notice it: `show ipv6 ospf6 neighbor` (FRR) or `show network-instance default protocols ospf neighbor` (SR Linux) shows every active OSPFv3 peer and its `fe80::` source.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show ipv6 ospf6 neighbor` shows every active OSPFv3 peer, and `show ipv6 ospf6 neighbor detail` its `fe80::` source.
<!-- /only -->
- Stop it: mark all host-facing interfaces `passive` and enable RFC 7166 Authentication Trailer or RFC 4552 IPsec authentication on router-to-router links.

## Further consideration

1. Because `r3`'s FIB uses `fe80::` next hops, could you delete `2001:db8:0:2::/127` from `r2–r3` and still forward traffic? What operational tools (`traceroute -6` source addresses, interface monitoring) behave differently on link-local-only transit links?
2. RFC 5340 dropped header authentication in favor of IPv6 IPsec (RFC 4552), yet OSPFv3 adjacencies are one-to-many (the Hellos go to `ff02::5`), which forces manually configured IPsec Security Associations without replay protection (RFC 7166 §1), and RFC 7166 added the Authentication Trailer. Compare the deployment trade-offs of both approaches.

## Reference

- [RFC 5340 §2 & §4](https://www.rfc-editor.org/rfc/rfc5340.html#section-2): OSPF for IPv6 — link-local operation, flooding scopes (§2.3), and Link-LSAs (§4.4.3.8)
- [RFC 7166 §1](https://www.rfc-editor.org/rfc/rfc7166.html#section-1): why IPsec for OSPFv3 uses manual keys and lacks replay protection; the Authentication Trailer
- [RFC 4291 §2.1](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.1): every IPv6 interface has a link-local address (Concepts)
- [RFC 5340 Appendix A.4.2.1](https://www.rfc-editor.org/rfc/rfc5340.html#appendix-A.4.2.1): 16-bit LS Type encoding (`U`, `S2`, `S1`, Function Code)
<!-- only: srl -->
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `version ospf-v3` and `address-family ipv6-unicast`
<!-- /only -->
- [FRRouting 10.4 OSPFv3 (`ospf6d`) Documentation](https://docs.frrouting.org/en/latest/ospf6d.html): `show ipv6 ospf6 neighbor` and `show ipv6 ospf6 database`
- [RFC 5340 §4.4.3.8, §4.8.2, §3.5](https://www.rfc-editor.org/rfc/rfc5340.html#section-4.8.2): Link-LSA contents, next-hop calculation, LinkLSASuppression
- [RFC 5340 Appendix A.4.1, A.4.1.1](https://www.rfc-editor.org/rfc/rfc5340.html#appendix-A.4.1): prefix encoding in 32-bit words; the local-address prefix option (Going deeper: the Link-LSA)
- `show ipv6 ospf6 database link detail` on `r3` in a run of the FRR version of this lab (December 2026): Link-LSA lengths 84 and 56, two prefixes from FRR (Going deeper: the Link-LSA)
- [RFC 5340 Appendix A.3.2–A.3.3](https://www.rfc-editor.org/rfc/rfc5340.html#appendix-A.3.2): Hello and Database Description packet sizes
<!-- only: srl -->
- `show ipv6 ospf6 database link detail` on `r3` in a run of this lab after Task 1 (SR Linux `r2`, FRR 10.4.1 `r3`, December 2026): `r2`'s Link-LSA `Length: 64`, `Number of Prefix: 1`, `2001:db8:0:2::/127` (Going deeper: the Link-LSA; Going deeper: SR Linux vs FRR differences)
<!-- /only -->
- R. Coltun, D. Ferguson, J. Moy and A. Lindem, ["OSPF for IPv6"](https://www.rfc-editor.org/rfc/rfc5340.html), RFC 5340, July 2008: why OSPF for IPv6 runs per link (§2.1); obsoletes RFC 2740, with a list of fixes (§3) (Introduction)
- R. Coltun, D. Ferguson and J. Moy, ["OSPF for IPv6"](https://www.rfc-editor.org/rfc/rfc2740.html), RFC 2740, December 1999: the first OSPF for IPv6 (Introduction)
- A. Lindem (editor) and others, ["Support of Address Families in OSPFv3"](https://www.rfc-editor.org/rfc/rfc5838.html), RFC 5838, April 2010: IPv4 and other address families carried in OSPFv3 (Introduction)
