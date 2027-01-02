# OSPFv3: OSPF redesigned for IPv6

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: each router
floods a description of its own links, and every router computes its routes from the map they all
share. The `ospf-primer` lesson tells OSPF's full story.

The Internet Engineering Task Force (IETF) brought Open Shortest Path First (OSPF) to Internet Protocol version 6 (IPv6) in **Request for Comments (RFC) 5340**. It did not just widen the address fields from 32 bits to 128. It also fixed two old design knots in OSPF version 2 (OSPFv2). Adjacencies were tied to global subnets, and IP prefixes were buried inside the map of links.

This lesson explains what changed in **OSPFv3**, how its Link-State Advertisements (LSAs) work, and why it scales more cleanly.

**Where it came from: two versions of the standard.** John Moy, OSPF's author, and two co-authors brought OSPF to IPv6 in [RFC 2740](https://www.rfc-editor.org/rfc/rfc2740.html), in December 1999. RFC 5340 replaced RFC 2740 in July 2008 with the same design, plus a set of fixes it lists in its §3 ([RFC 5340](https://www.rfc-editor.org/rfc/rfc5340.html)). The design paid off in 2010, when [RFC 5838](https://www.rfc-editor.org/rfc/rfc5838.html) let OSPFv3 carry IPv4 routes as well.

**Where this lesson fits.** This is the fourth reading of the OSPF module, after
`ospf-reading-areas-external-and-stubs`. It goes with the `ospf-ospfv3-link-local`,
`ospf-ospfv3-prefix-decoupling` and `ospf-ospfv3-instance-id` labs. The last reading,
`ospf-reading-convergence-and-operations`, is about how fast OSPF reacts.

## Before you start

This lesson compares OSPFv3 with OSPFv2, so it assumes the earlier OSPF readings:

- how neighbors move from 2-Way to Full, and what the Designated Router (DR) does on a shared network;
- what Router-LSAs and Network-LSAs describe, how LSAs are flooded, and how Shortest Path First (SPF) builds a tree from them;
- areas, the routers that join them, external routes and Not-So-Stubby Areas.

You should also be able to read an IPv6 address and its prefix length.

## Running per link over link-local addresses

In OSPFv2, IPv4 addresses are woven into the protocol itself. A neighbor on a LAN is known by its IPv4
address, and the LAN's own LSA is named after the Designated Router's IPv4 address (RFC 2328 §7.3,
RFC 5340 §2.2). Each of those fields is 32 bits, the size of an IPv4 address. An IPv6 address is 128
bits, so it can't take an IPv4 address's place in any of them.

OSPFv3 keeps OSPF's machinery (flooding, the DR election, areas and SPF) and changes what it carries.
**OSPFv3 takes addresses out of OSPF's core: Router IDs and the other 32-bit IDs become plain numbers,
Router- and Network-LSAs describe only topology, and new LSA types carry the addresses and
prefixes.** That also lets OSPFv3 carry IPv4 routes, with few extensions, by running one instance per
address family (RFC 5838).

```play
show: next
say: >-
  In OSPF version 2, IPv4 addresses are woven into the protocol itself. A neighbor on a LAN is known by its
  IPv4 address, and the LAN's own LSA is named after the Designated Router's IPv4 address. Each of those
  fields is 32 bits, the size of an IPv4 address. An IPv6 address is 128 bits, so it can't take an IPv4
  address's place in any of them. When John Moy, OSPF's author, and two co-authors brought OSPF to IPv6, in
  RFC 2740, in December 1999, they kept OSPF's machinery and changed what it carries. OSPF version 3 takes
  addresses out of OSPF's core: Router IDs and the other 32-bit IDs become plain numbers, and Router- and
  Network-LSAs describe only topology. New LSA types carry the addresses and prefixes. RFC 5340 replaced RFC
  2740 in July 2008, with the same design. It paid off in 2010, when RFC 5838 let OSPF version 3 carry IPv4
  routes as well, by running one instance per address family.
card: [{still: 0}, ~, ~, 1, ~, 2, 3, ~, 4]
mark: [(none), ["neighbor: its IPv4", "LAN's LSA: DR's IPv4"], ["32 bits", "neighbor: its IPv4", "LAN's LSA: DR's IPv4"], ["128 bits: won't fit", r2], (none), ["neighbor: Router ID", "topology only", r1], ["prefixes: own LSAs", r2], (none), ["IPv4 too, in 2010", r1]]
```

```show
title: Why OSPFv3 took the addresses out
text: Two routers on one LAN. What does OSPF use to name a neighbor and the LAN itself?
simplifies: Two routers on one link; the new LSA types (Link-LSA and Intra-Area-Prefix-LSA) are covered later in this lesson.
stage:
  nodes:
    r1: {at: [40, 40], label: DR}
    r2: {at: [460, 260]}
  links: [{r1-r2: 32 bits}]
start:
  ports:
    r1:r2: {text: "LAN's LSA: DR's IPv4", tone: info}
    r2:r1: {text: "neighbor: its IPv4", tone: info}
simulate:
  - caption: OSPFv2 names a neighbor by its IPv4 address and the LAN's LSA by the DR's IPv4 address. An IPv6 address is 128 bits and can't fit those 32-bit fields.
    ports: {r2:r1: {text: "128 bits: won't fit", tone: bad}}
  - caption: "OSPFv3 (RFC 2740, 1999): a neighbor is known by its Router ID, a plain 32-bit number, and Router- and Network-LSAs carry topology only."
    ports: {r1:r2: {text: "neighbor: Router ID", tone: ok}, r2:r1: {text: "topology only", tone: ok}}
  - caption: Addresses and prefixes travel in new LSA types of their own.
    send: [{from: r1, to: r2, label: prefix LSA, color: "#1c7ed6"}]
    ports: {r2:r1: {text: "prefixes: own LSAs", tone: ok}}
  - caption: "The payoff: in 2010, RFC 5838 let the same OSPFv3 carry IPv4 routes too, one instance per address family."
    ports: {r1:r2: {text: "IPv4 too, in 2010", tone: ok}}
```

In OSPFv2, two routers on an Ethernet link cannot peer unless their global IPv4 subnets and masks match. In IPv6, an interface can hold several global addresses at once. And every IPv6 interface automatically has a **link-local address** in `fe80::/10`, unique on that one wire.

OSPFv3 takes advantage of that by running **strictly per link** (RFC 5340 §2.1, §2.5):

- Every OSPFv3 packet rides inside IPv6 (`Next Header = 89`). Packets sent to the multicast addresses carry Hop Limit `1`, so they never leave the link (RFC 5340 Appendix A.1). Its source is the interface's **`fe80::` link-local address** (virtual links use a global address instead, §2.5).
- Link-local multicast addresses replace IPv4's `.5` and `.6`: **`ff02::5`** (AllSPFRouters) and **`ff02::6`** (AllDRouters).
- Two routers can form a `Full` adjacency and forward global IPv6 traffic even if the link between them has **no global IPv6 addresses at all** (unnumbered transit).
- Every OSPFv3 router still uses a **32-bit Router ID**, written like an IPv4 address (`10.255.0.2`). IPv6 has no 32-bit address to borrow one from, so on an IPv6-only router you must set it yourself.

Most of OSPF stays the same. The neighbor and interface state machines, the Designated Router (DR) election, flooding, areas, Shortest Path First (SPF), and the Hello and dead intervals all work as in OSPFv2 (RFC 2328 Appendix C.3 gives 10 seconds and a multiple of it, say 4, as sample values, so 10 and 40 seconds). RFC 5340 §2 lists the differences.

```play
zoom: next
say: >-
  In OSPF version 2, two routers on an Ethernet link can't peer unless their global IPv4 subnets and masks
  match. IPv6 works differently. An interface can hold several global addresses at once, and every IPv6
  interface also gets a link-local address automatically, from F E 80 slash 10, unique on that one wire. OSPF
  version 3 takes advantage of that, and runs strictly per link. Every packet rides inside IPv6, with Next
  Header 89, and multicast packets use a Hop Limit of 1. The source is the interface's link-local address. And two link-local
  multicast addresses replace IPv4's two OSPF groups: AllSPFRouters, ending in 5, and AllDRouters, ending in
  6. Two routers can even become Full, and forward global IPv6 traffic, over a link with no global IPv6
  addresses at all. That's called unnumbered transit. Every router still has a 32-bit Router ID, written like
  an IPv4 address, such as 10.255.0.2. IPv6 has no 32-bit address to borrow one from, so on a router that
  runs only IPv6 you must set it yourself. The rest of OSPF stays the same: the neighbor and interface state
  machines, the Designated Router election, flooding, areas, the shortest path first calculation, and the
  default Hello and dead intervals of 10 and 40 seconds.
mark: [[OSPFv2 peering, matching global IPv4 subnets and masks], (none), [Addresses on an interface, "several global IPv6 addresses, plus an automatic link-local address in fe80::/10"], (none), [Packets, "inside IPv6: Next Header = 89; multicast packets use Hop Limit 1"], [Source address, "the interface's fe80:: link-local address"], [Multicast, "ff02::5 (AllSPFRouters) and ff02::6 (AllDRouters), for IPv4's .5 and .6"], [Global addresses on the link, "not needed: unnumbered transit"], ~, [Router ID, "32 bits, written like an IPv4 address (10.255.0.2)"], [IPv6-only router, Router ID set by hand], [Same as OSPFv2, "state machines, DR election, flooding, areas, SPF, Hello 10 s, dead 40 s"]]
```

| On one link | OSPFv3 |
|---|---|
| OSPFv2 peering | matching global IPv4 subnets and masks |
| Addresses on an interface | several global IPv6 addresses, plus an automatic link-local address in `fe80::/10` |
| Packets | inside IPv6: `Next Header = 89`; multicast packets use Hop Limit `1` |
| Source address | the interface's `fe80::` link-local address |
| Multicast | `ff02::5` (AllSPFRouters) and `ff02::6` (AllDRouters), for IPv4's `.5` and `.6` |
| Global addresses on the link | not needed: unnumbered transit |
| Router ID | 32 bits, written like an IPv4 address (`10.255.0.2`) |
| IPv6-only router | Router ID set by hand |
| Same as OSPFv2 | state machines, DR election, flooding, areas, SPF, Hello 10 s, dead 40 s |

Think of a link-local address as an office intercom that works only inside one room. The two routers use the intercom to talk to each other and to name next hops across the wire. Whatever global prefixes change later, the intercom stays the same.

Step through two OSPFv3 routers peering over a link with no global addresses at all:

```play
show: next
say: >-
  Here are two routers, r2 and r3, on a link with no global addresses at all. On that link, each has only
  its automatic link-local address, ending in 2 on r2 and in 3 on r3. r2 sends the first Hello. It's an IPv6
  packet with Next Header 89 and Hop Limit 1. Its source is r2's link-local address, and its destination is
  AllSPFRouters. r3 answers the same way, from its own link-local address. Neither router needs a global
  address on this link: both are known by their 32-bit Router IDs, and the adjacency comes up Full. Then r2
  sends a Link-LSA that only this link sees. It announces r2's link-local address there. Now r3 installs the
  prefix of r2's LAN. Its next hop is r2's link-local address, taken from that Link-LSA, and it leaves over
  the link between them. So a next hop via an F E 80 address in an IPv6 routing table is normal. Think of a
  link-local address as an office intercom that works only inside one room. The two routers use the
  intercom to talk to each other, and to name next hops across the wire. Whatever global prefixes change
  later, the intercom stays the same.
card: [{still: 0}, ~, 1, ~, ~, 2, ~, 3, ~, 4, ~, ~, ~, ~, ~]
mark: [no global IP, ["RID 10.255.0.2 · fe80::2", "RID 10.255.0.3 · fe80::3"], r2, [Next Header · Hop Limit, "89 · 1"], [Src, "fe80::2 (link-local)", Dst, "ff02::5 (AllSPFRouters)"], "RID 10.255.0.3 · fe80::3", [Router ID, 10.255.0.2, 10.255.0.3, Full], r2, ["r2's Link-LSA (0x0008)", "fe80::2, kept to this link"], lan, [route to 2001:db8:1::/64, "next hop fe80::2, out the r2–r3 link", "r2's Link-LSA (0x0008)", "fe80::2, kept to this link"], [route to 2001:db8:1::/64, "next hop fe80::2, out the r2–r3 link"], ["RID 10.255.0.2 · fe80::2", "RID 10.255.0.3 · fe80::3"], ~, ~]
```

```show
title: Peering and next hops over link-local addresses
text: "r2 and r3 share an unnumbered transit link; each has only its automatic fe80:: address there."
simplifies: The database exchange before Full is one step; only one prefix behind r2 is shown.
stage:
  nodes:
    r2: {at: [300, 120], label: "RID 10.255.0.2 · fe80::2"}
    r3: {at: [640, 120], label: "RID 10.255.0.3 · fe80::3"}
    lan: {at: [40, 120], kind: switch, label: "2001:db8:1::/64"}
  links: [{r2-r3: no global IP}, r2-lan]
tables:
  "Hellos on the r2–r3 link":
    columns: [field, from r2, from r3]
    rows: []
  "What r3 learns":
    columns: [from, value]
    rows: []
simulate:
  - caption: r2's Hello is an IPv6 packet with Next Header 89 and Hop Limit 1, source address fe80::2 (link-local) and destination address ff02::5 (AllSPFRouters).
    send: [{from: r2, to: r3, label: "Hello · src fe80::2", pdu: {proto: OSPFv3 Hello, Src: fe80::2, Dst: ff02::5, Next Header: 89, Hop Limit: 1, Router ID: 10.255.0.2}, tag: [Src, Dst], color: "#1c7ed6"}]
    tables: {"Hellos on the r2–r3 link": {set: [[Src, "fe80::2 (link-local)", ""], [Dst, "ff02::5 (AllSPFRouters)", ""], [Next Header · Hop Limit, "89 · 1", ""], [Router ID, 10.255.0.2, ""]]}}
  - caption: r3 answers the same way from fe80::3. Neither needs a global address on this link; both are identified by their 32-bit Router IDs.
    send: [{from: r3, to: r2, label: "Hello · src fe80::3", pdu: {proto: OSPFv3 Hello, Src: fe80::3, Dst: ff02::5, Hop Limit: 1, Router ID: 10.255.0.3, Neighbors: 10.255.0.2}, tag: [Src, Neighbors], color: "#1c7ed6"}]
    tables: {"Hellos on the r2–r3 link": {set: [[Src, "fe80::2 (link-local)", "fe80::3 (link-local)"], [Dst, "ff02::5 (AllSPFRouters)", "ff02::5 (AllSPFRouters)"], [Next Header · Hop Limit, "89 · 1", "89 · 1"], [Router ID, 10.255.0.2, 10.255.0.3]]}}
    ports: {r2:r3: {text: Full, tone: ok}, r3:r2: {text: Full, tone: ok}}
  - caption: r2 sends a Link-LSA (0x0008) that only this link sees, announcing fe80::2 as its address here.
    send: [{from: r2, to: r3, label: "Link-LSA · fe80::2", pdu: {proto: OSPFv3 LS Update, LSA: Link-LSA (0x0008), Scope: link-local, Link-local addr: fe80::2}, tag: [LSA, Link-local addr], color: "#2b8a3e"}]
    tables: {"What r3 learns": {set: [["r2's Link-LSA (0x0008)", "fe80::2, kept to this link"]]}}
  - caption: When r3 installs r2's LAN prefix, the next hop is r2's link-local address, taken from that Link-LSA. "via fe80::2" in an IPv6 routing table is normal.
    tables: {"What r3 learns": {set: [[route to 2001:db8:1::/64, "next hop fe80::2, out the r2–r3 link"]]}}
```

<details class="deeper"><summary>Going deeper: the OSPFv3 Hello and the Interface ID (RFC 5340 Appendix A.3.2)</summary>

An OSPFv3 Hello is the 16-byte common header plus 20 bytes of fixed fields plus 4 bytes per neighbor, so `r2`'s Hello listing one neighbor is 40 bytes, as in the header figure below.

| Field | Size | Compared with OSPFv2 |
|-------|------|----------------------|
| Interface ID | 4 bytes | New. A number the router picks to name this interface (FRR writes the Linux interface index there: `stream_putl(s, oi->interface->ifindex)` in `ospf6d/ospf6_message.c`). Replaces the Network Mask: OSPFv3 never checks that neighbors share a subnet. |
| Router Priority | 1 byte | Same, 0–255; 0 never becomes DR. |
| Options | 3 bytes | Widened from 1 byte to 24 bits (below). |
| HelloInterval, RouterDeadInterval | 2 bytes each | The dead interval shrank from 4 bytes to 2. Both must still match. |
| Designated Router, Backup Designated Router | 4 bytes each | Now Router IDs, not interface addresses. |
| Neighbor | 4 bytes each | Router IDs of every router heard on this link, as in OSPFv2. |

The Interface ID replaces IP addresses inside the LSAs too. A Router-LSA link says "my interface 3 connects to Router ID 10.255.0.3's interface 5" (Interface ID, Neighbor Interface ID, Neighbor Router ID), and a Network-LSA's Link State ID is the DR's Interface ID on that Local Area Network (LAN). No address appears anywhere in the topology LSAs.

The 24-bit Options field adds two bits that matter for SPF. The **V6-bit** clear means "don't route IPv6 through me". The **R-bit** clear means "don't use me for transit traffic", which suits a multihomed host that takes part in OSPF but is not a router (RFC 5340 §2.7). SPF won't send transit traffic through it. The `E`, `N` and `DC` bits keep their OSPFv2 meanings, and RFC 5838 adds an **AF-bit** for address families.

</details>

Why did "per subnet" become "per link"? RFC 5340 gives a reason that comes from IPv6 itself. One link can carry several IPv6 subnets, and two nodes on it can talk directly even if they share none of them ([RFC 5340 §2.1](https://www.rfc-editor.org/rfc/rfc5340.html#section-2.1)). The old question, "are we in the same subnet?", no longer tells you who your neighbor is. "Are we on the same wire?" does.

```quiz
question: "An IPv6-only router has no IPv4 addresses. What does OSPFv3 still need you to configure before it starts?"
choices:
  - text: "A global IPv6 address on every transit link"
    why: "OSPFv3 peers over fe80:: link-local addresses, so transit links can be unnumbered."
  - text: "A 32-bit Router ID"
    correct: true
    why: "OSPFv3 still names routers with 32-bit IDs. With no IPv4 address to borrow one from, it must be set by hand."
  - text: "The neighbors' link-local addresses"
    why: "Neighbors are discovered automatically with Hellos sent with destination ff02::5."
```

## The streamlined 16-byte header and Instance ID

OSPFv3 shrinks the common packet header from 24 bytes to **16 bytes** (RFC 5340 Appendix A.3.1). Authentication left the OSPF header. It moved to IPv6 IPsec (RFC 4552), or later to the **OSPFv3 Authentication Trailer** (RFC 7166), both covered below. That freed space for a new 8-bit **Instance ID** field.

```play
zoom: next
say: >-
  OSPF version 3 shrinks the common packet header from 24 bytes to 16. Authentication left the OSPF header.
  It moved to IP security in IPv6, or later to the OSPF version 3 Authentication Trailer, both covered later
  in this lesson. That freed space for a new 8-bit field, the Instance ID. Here is the header of a real
  Hello sent by r2. Version is 3. Type 1 is a Hello, one of the same five packet types. Packet Length is
  40, the whole OSPF packet in bytes, this header included. The Router ID, 10.255.0.2, is still a 32-bit
  dotted quad, and the Area ID, 0.0.0.0, is the same 32-bit area identifier. The checksum is now computed
  with an IPv6 pseudo-header, the way UDP and TCP do it. Then comes the new Instance ID, 0 here, and 8
  reserved bits, always zero.
mark: [(none), (none), ~, Instance ID, (none), Version, Type, Packet Length, [Router ID, Area ID], Checksum, [Instance ID, Reserved]]
```

```figure
type: header
title: OSPFv3 common header, from a Hello sent by r2 in ospf-ospfv3-link-local
note: "Layout from RFC 5340 Appendix A.3.1."
fields:
  - {name: Version, bits: 8, value: 3, about: "OSPF version; 2 is OSPFv2"}
  - {name: Type, bits: 8, value: 1, about: "Packet type: 1 Hello, 2 Database Description, 3 Link State Request, 4 Link State Update, 5 Link State Acknowledgment"}
  - {name: Packet Length, short: Length, bits: 16, value: 40, about: "Whole OSPF packet in bytes, including this header"}
  - {name: Router ID, bits: 32, value: "10.255.0.2", about: "The sender's unique 32-bit identity"}
  - {name: Area ID, bits: 32, value: "0.0.0.0", about: "The area this link belongs to"}
  - {name: Checksum, bits: 16, value: "0xcc54", about: "Internet checksum over the packet and an IPv6 pseudo-header"}
  - {name: Instance ID, bits: 8, value: 0, highlight: true, about: "Separates independent OSPF topologies sharing one link"}
  - {name: Reserved, short: Rsv, bits: 8, value: 0, about: "Unused, always zero"}
```

| Field | Size | Worked example | What changed from OSPFv2 |
|---|---|---|---|
| Version | 8 bits | `3` | Protocol version 3 |
| Type | 8 bits | `1` (Hello) | Same 5 packet types (`1`–`5`) |
| Packet Length | 16 bits | `40` | Total OSPF packet bytes |
| Router ID | 32 bits | `10.255.0.2` | Still 32-bit dotted-quad |
| Area ID | 32 bits | `0.0.0.0` | Same 32-bit area identifier |
| Checksum | 16 bits | `0xcc54` | Computed using an IPv6 pseudo-header (like User Datagram Protocol (UDP) and Transmission Control Protocol (TCP)) |
| **Instance ID** | 8 bits | `0` | New: lets separate OSPF topologies share one physical link |
| Zero | 8 bits | `0` | Reserved |

An **Instance ID** (`0`–`255`, RFC 5340 §2.4) works for OSPF packets like a Virtual LAN (VLAN) tag on a Local Area Network (LAN). A router drops any OSPFv3 packet whose Instance ID does not match its interface. **RFC 5838 §2.1** assigns ranges of Instance IDs, so OSPFv3 can carry several address families on the same wire:

```play
zoom: next
say: >-
  An Instance ID, from 0 to 255, works for OSPF packets like a VLAN tag on a LAN. A router drops
  any OSPF version 3 packet whose Instance ID doesn't match its interface. RFC 5838 assigns ranges of
  Instance IDs, so OSPF version 3 can carry several address families on the same wire. 0 to 31 is IPv6
  unicast, with a default of 0. 32 to 63 is IPv6 multicast. 64 to 95 is IPv4 unicast, with a default of 64
  on platforms that support OSPF version 3 address families. And 96 to 127 is IPv4 multicast.
mark: [(none), ~, ["0–31", IPv6 unicast (default 0), "32–63", IPv6 multicast, "64–95", IPv4 unicast (default 64 on platforms supporting OSPFv3 address families), "96–127", IPv4 multicast], ["0–31", IPv6 unicast (default 0)], ["32–63", IPv6 multicast], ["64–95", IPv4 unicast (default 64 on platforms supporting OSPFv3 address families)], ["96–127", IPv4 multicast]]
```

| Instance IDs | Address family |
|---|---|
| `0`–`31` | IPv6 unicast (default `0`) |
| `32`–`63` | IPv6 multicast |
| `64`–`95` | IPv4 unicast (default `64` on platforms supporting OSPFv3 address families) |
| `96`–`127` | IPv4 multicast |

Step through what the Instance ID does on a shared link:

```play
show: next
say: >-
  Here three routers share one LAN. r3 and r4 should peer, and the Instance IDs decide who hears whom. r3
  sends a Hello with Instance ID 0. r4's interface runs Instance ID 10, so r4 drops it before Init,
  even though the area and timers match. r4's Hello, with Instance ID 10, is dropped by r3 the same way.
  Their neighbor tables stay empty. r2 runs Instance ID 64, the range RFC 5838 sets aside for IPv4 unicast.
  r3 and r4 ignore its Hellos on purpose. Instances let separate topologies or address families share one
  wire without mixing. So what one change brings r3 and r4 together?
card: [{still: 0}, ~, 1, ~, 2, ~, 3, ~, ~, ~]
mark: [sw, [instance 0, instance 10], instance 0, [instance 10, "instance 0 ≠ 10"], "instance 10 ≠ 0", [r3, still empty, r4], instance 64, [other instance, r3, r4], (none), [instance 0, instance 10]]
think: 4
wait: 1
```

```show
title: Instance ID separates OSPFv3 topologies on one wire
text: Three routers on one LAN. r3 and r4 should peer; the Instance IDs decide who hears whom.
simplifies: Hellos only; one Hello each is shown.
stage:
  nodes:
    sw: {at: [250, 130], kind: switch}
    r2: {at: [40, 30]}
    r3: {at: [460, 30]}
    r4: {at: [460, 230]}
  links: [r2-sw, r3-sw, r4-sw]
start:
  ports: {r2:sw: "instance 64", r3:sw: "instance 0", r4:sw: "instance 10"}
tables:
  "Neighbor tables":
    columns: [router, neighbors]
    rows: [[r3, "-"], [r4, "-"]]
simulate:
  - caption: r3 sends a Hello with Instance ID 0. r4's interface runs Instance ID 10, so r4 drops it before Init, even though area and timers match.
    send: [{path: [r3, sw, r4], label: "Hello · instance 0", pdu: {proto: OSPFv3 Hello, Sent by: r3, Instance ID: 0}, tag: [Instance ID], color: "#1c7ed6", drop: "instance 0 ≠ 10"}]
  - caption: r4's Hello with Instance ID 10 is dropped by r3 the same way. Their neighbor tables stay empty.
    send: [{path: [r4, sw, r3], label: "Hello · instance 10", pdu: {proto: OSPFv3 Hello, Sent by: r4, Instance ID: 10}, tag: [Instance ID], color: "#1c7ed6", drop: "instance 10 ≠ 0"}]
    tables: {"Neighbor tables": {set: [[r3, still empty], [r4, still empty]]}}
  - caption: r2 runs Instance ID 64, the range RFC 5838 sets aside for IPv4 unicast. Its Hellos are ignored by r3 and r4 on purpose. Instances let separate topologies or address families share one wire without mixing.
    send: [{path: [r2, sw, r3], label: "Hello · instance 64", pdu: {proto: OSPFv3 Hello, Sent by: r2, Instance ID: 64 (IPv4 unicast AF)}, tag: [Instance ID], color: "#1c7ed6", drop: "other instance"}]
  - caption: Set r4 to Instance ID 0.
    ports: {r4:sw: {text: instance 0, tone: ok}}
  - caption: Its Hellos now match r3's. The two become neighbors.
    send: [{path: [r4, sw, r3], label: "Hello · instance 0", pdu: {proto: OSPFv3 Hello, Sent by: r4, Instance ID: 0}, tag: [Instance ID], new: [Instance ID], color: "#1c7ed6"}]
    tables: {"Neighbor tables": {set: [[r3, "r4, 2-Way"], [r4, "r3, 2-Way"]]}}
```

```play
show: Instance ID separates OSPFv3 topologies on one wire
say: >-
  Set r4 to Instance ID 0. Now its Hellos match r3's. The two become neighbors, and both reach two-way.
card: [4, 5, ~]
mark: ["instance 0", [r3, r4], [r3, "r4, 2-Way", r4, "r3, 2-Way"]]
```

RFC 5340 gives a case where this helps: several providers share one segment, and each wants its own separate OSPF. The RFC adds a second use: putting one link in two areas ([RFC 5340 §2.4](https://www.rfc-editor.org/rfc/rfc5340.html#section-2.4)).

```quiz
question: "OSPFv3 removed the authentication fields from its header. What took their place in those bytes?"
choices:
  - text: "A longer Router ID for IPv6"
    why: "The Router ID is still 32 bits. The header shrank from 24 to 16 bytes and gained an 8-bit Instance ID."
  - text: "The Instance ID, which separates topologies on one link"
    correct: true
    why: "Authentication moved to IPsec or the RFC 7166 trailer, and the new Instance ID lets several OSPFv3 instances share a wire."
  - text: "Nothing; OSPFv3 can't be authenticated"
    why: "It can: with IPv6 IPsec (RFC 4552) or the OSPFv3 Authentication Trailer (RFC 7166)."
```

<details class="deeper"><summary>Going deeper: where the Instance ID came from</summary>

**Where the Instance ID came from.** The providers in RFC 5340's example share a segment at a network access point, a place where networks meet to swap traffic. With IPv4, keeping their OSPF separate was possible only "in a haphazard fashion", by borrowing the authentication fields in the packet header to tell the groups apart. The Instance ID gives that job a field of its own ([RFC 5340 §2.4](https://www.rfc-editor.org/rfc/rfc5340.html#section-2.4)). OSPFv2 later got an instance number of its own, in [RFC 6549](https://www.rfc-editor.org/rfc/rfc6549.html#section-1), in 2012.

</details>

## 16-bit LS Types and flooding scope

In OSPFv2, a router had to recognize an LSA's 8-bit type just to know how far to flood it. OSPFv3 widens the **LS Type** to **16 bits** (`[U][S2][S1][13-bit Function Code]`, RFC 5340 Appendix A.4.2.1). The top three bits carry the flooding rules:

```play
zoom: next
say: >-
  In OSPF version 2, a router had to recognize an LSA's 8-bit type just to know how far to flood it. OSPF
  version 3 widens the LS Type to 16 bits. The low 13 bits are the function code, and the top three bits
  carry the flooding rules. The U bit says what to do with an LSA the router doesn't recognize. At 0, it
  treats the unknown LSA as link-local only. At 1, it stores and floods it anyway, as far as S2 and S1 say.
  Those two bits are the flooding scope.
mark: [(none), (none), [Function Code, U, a, b], U, ~, ~, [a, b]]
```

```figure
type: header
title: The 16-bit OSPFv3 LS Type
note: "Layout from RFC 5340 Appendix A.4.2.1."
fields:
  - {name: U, bits: 1, about: "Unknown handling: 0 = treat an unknown LSA as link-local only; 1 = store and flood it anyway according to S2 S1"}
  - {name: S2, bits: 1, about: "Flooding scope, high bit"}
  - {name: S1, bits: 1, about: "Flooding scope, low bit"}
  - {name: Function Code, bits: 13, about: "Which LSA this is"}
```

```play
zoom: next
say: >-
  Bits 0 0, types starting with hex 0 0, mean link-local scope: the LSA never leaves the single link. Bits
  0 1, types starting with hex 2 0, mean area scope: it floods throughout one area. Bits 1 0, types
  starting with hex 4 0, mean Autonomous System scope: it floods across all normal areas. And 1 1 is
  reserved. So a router receives an LSA of type hex 2 0 0 9. Without knowing anything else, how far does it
  flood it?
mark: [["00", "0x00xx", "Link-local: never leaves the single link"], ["01", "0x20xx", "Area: floods throughout one area"], ["10", "0x40xx", "Autonomous System (AS): floods across all normal areas"], ["11", "0x60xx", reserved], (none), ~]
think: 4
wait: 1
```

| `S2 S1` | Hex | Flooding scope |
|---|---|---|
| `00` | `0x00xx` | **Link-local:** never leaves the single link |
| `01` | `0x20xx` | **Area:** floods throughout one area |
| `10` | `0x40xx` | **Autonomous System (AS):** floods across all normal areas |
| `11` | `0x60xx` | reserved |

```play
zoom: same
say: >-
  Throughout its area. Hex 2 0 means scope bits 0 1, area scope. It's the Intra-Area-Prefix-LSA, which
  stays in its area.
mark: [["01", "0x20xx", "Area: floods throughout one area"], ~, ~]
```

Here are the core OSPFv3 LSAs and how they map to OSPFv2:

```play
zoom: next
say: >-
  Here are the core LSAs of OSPF version 3, and how they map to version 2. The Link-LSA, hex 0 0 0 8, has
  link-local scope. It advertises the router's link-local next-hop address and its link prefixes to the
  neighbors on the wire, and it's new in OSPF version 3. The Router-LSA, hex 2 0 0 1, describes only
  router-to-router links, with zero IPv6 prefixes. The Network-LSA, hex 2 0 0 2, is originated by the
  Designated Router, and lists the attached Router IDs, again with zero prefixes. The Inter-Area-Prefix-LSA
  comes from an Area Border Router, for IPv6 prefixes in other areas, like the Type 3 Summary-LSA of version
  2. The Inter-Area-Router-LSA, also from an Area Border Router, locates an AS Boundary Router, like Type 4.
  The AS-External-LSA, hex 4 0 0 5, floods AS-wide, and carries an AS Boundary Router's external IPv6
  prefixes. The NSSA-LSA comes from an AS Boundary Router inside a Not-So-Stubby Area. And the
  Intra-Area-Prefix-LSA, hex 2 0 0 9, carries all the intra-area IPv6 prefixes, attached to a Router-LSA or
  a Designated Router's Network-LSA. It was split out of version 2's Types 1 and 2.
mark: [(none), [Link-LSA, "0x0008", Link-local], ["Advertises this router's fe80:: next-hop address and link prefixes to neighbors on the wire", (New in OSPFv3)], [Router-LSA, "0x2001", "Describes only router-to-router links (neighbor Router ID + interface IDs) — zero IPv6 prefixes", Type 1 Router-LSA (links only)], [Network-LSA, "0x2002", "Originated by the DR; lists attached Router IDs — zero IPv6 prefixes", Type 2 Network-LSA (routers only)], [Inter-Area-Prefix-LSA, "0x2003", Originated by Area Border Router (ABR) for IPv6 prefixes in other areas, Type 3 Summary-LSA], [Inter-Area-Router-LSA, "0x2004", Originated by ABR to locate an Autonomous System Boundary Router (ASBR), Type 4 ASBR-Summary], [AS-External-LSA, "0x4005", AS-wide, Originated by ASBR for external IPv6 prefixes, Type 5 AS-External], [NSSA-LSA, "0x2007", Originated by an ASBR inside a Not-So-Stubby Area (NSSA), Type 7 NSSA-External], [Intra-Area-Prefix-LSA, "0x2009", "Carries all intra-area IPv6 prefixes, attached to a Router-LSA or a DR's Network-LSA"], [Intra-Area-Prefix-LSA, (Split out from Types 1 & 2)]]
```

| OSPFv3 LS Type | Hex | Scope | Plain-English job | OSPFv2 equivalent |
|---|---|---|---|---|
| **Link-LSA** | `0x0008` | Link-local | Advertises this router's `fe80::` next-hop address and link prefixes to neighbors on the wire | *(New in OSPFv3)* |
| **Router-LSA** | `0x2001` | Area | Describes **only** router-to-router links (neighbor Router ID + interface IDs) — **zero IPv6 prefixes** | Type 1 Router-LSA (links only) |
| **Network-LSA** | `0x2002` | Area | Originated by the DR; lists attached Router IDs — **zero IPv6 prefixes** | Type 2 Network-LSA (routers only) |
| **Inter-Area-Prefix-LSA** | `0x2003` | Area | Originated by Area Border Router (ABR) for IPv6 prefixes in other areas | Type 3 Summary-LSA |
| **Inter-Area-Router-LSA** | `0x2004` | Area | Originated by ABR to locate an Autonomous System Boundary Router (ASBR) | Type 4 ASBR-Summary |
| **AS-External-LSA** | `0x4005` | AS-wide | Originated by ASBR for external IPv6 prefixes | Type 5 AS-External |
| **NSSA-LSA** | `0x2007` | Area | Originated by an ASBR inside a Not-So-Stubby Area (NSSA) | Type 7 NSSA-External |
| **Intra-Area-Prefix-LSA** | `0x2009` | Area | Carries all intra-area IPv6 prefixes, attached to a Router-LSA or a DR's Network-LSA | *(Split out from Types 1 & 2)* |

Step through three LSAs with three different flooding scopes:

```play
show: next
say: >-
  Now watch three LSAs with three different scopes. r1 is in Area 1, r2 is the Area Border Router between
  Areas 1 and 0, r3 is in Area 0, and r4 is an AS Boundary Router in Area 0. r3's Link-LSA has scope bits
  0 0, link-local. It reaches r4 on that one link, and goes no further. r3's Router-LSA has scope bits 0 1,
  area. It floods through Area 0, but r2 keeps it out of Area 1. r4's AS-External-LSA has scope bits 1 0,
  AS-wide. It floods through every normal area, Area 1 included. Because the scope is in the type itself, a
  router can flood even an LSA type it doesn't understand the right distance, if the U bit asks it to.
card: [{still: 0}, ~, 1, ~, 2, ~, 3, ~, 4]
mark: [(none), [Area 1, "ABR 1–0", Area 0, "ASBR · Area 0"], r3, ["0x0008 Link-LSA", "00 · link-local", "r4, on that one link", link-local only], r3, ["0x2001 Router-LSA", "01 · area", "Area 0; kept out of Area 1", area 0 only], r4, ["0x4005 AS-External", "10 · AS", "every normal area, Area 1 too"], (none)]
```

```show
title: The LS Type's top bits say how far an LSA floods
text: r1 is in Area 1, r2 is the ABR, r3 is in Area 0 and r4 is an ASBR in Area 0.
simplifies: One LSA of each scope; the ABR's own Inter-Area-Prefix-LSAs are left out.
stage:
  nodes:
    r1: {at: [40, 40], label: Area 1}
    r2: {at: [360, 40], label: "ABR 1–0"}
    r3: {at: [360, 240], label: Area 0}
    r4: {at: [40, 240], label: "ASBR · Area 0"}
  links: [{r1-r2: area 1}, {r2-r3: area 0}, {r3-r4: area 0}]
tables:
  "How far each LSA floods":
    columns: [LSA, scope bits, reached]
    rows: []
simulate:
  - caption: r3's Link-LSA, type 0x0008, has scope bits 00, link-local. It reaches r4 on that one link and goes no further.
    send: [{from: r3, to: r4, label: "0x0008 Link-LSA", pdu: {proto: OSPFv3 LS Update, LSA: Link-LSA, LS Type: "0x0008", Scope bits: 00 link-local}, tag: [LS Type, Scope bits], color: "#1c7ed6"}]
    ports: {r4:r3: {text: link-local only, tone: muted}}
    tables: {"How far each LSA floods": {set: [["0x0008 Link-LSA", "00 · link-local", "r4, on that one link"]]}}
  - caption: r3's Router-LSA, type 0x2001, has scope bits 01, area. It floods through Area 0 but r2 keeps it out of Area 1.
    send: [{path: [r3, r2], label: "0x2001 Router-LSA", pdu: {proto: OSPFv3 LS Update, LSA: Router-LSA, LS Type: "0x2001", Scope bits: 01 area}, tag: [LS Type, Scope bits], color: "#1c7ed6"}, {from: r3, to: r4, label: "0x2001 Router-LSA", color: "#1c7ed6"}]
    ports: {r4:r3: null, r2:r1: {text: area 0 only, tone: muted}}
    tables: {"How far each LSA floods": {set: [["0x2001 Router-LSA", "01 · area", "Area 0; kept out of Area 1"]]}}
  - caption: r4's AS-External-LSA, type 0x4005, has scope bits 10, AS-wide. It floods through every normal area, Area 1 included.
    send: [{path: [r4, r3, r2, r1], label: "0x4005 AS-External", pdu: {proto: OSPFv3 LS Update, LSA: AS-External-LSA, LS Type: "0x4005", Scope bits: 10 AS}, tag: [LS Type, Scope bits], color: "#2b8a3e"}]
    ports: {r2:r1: null}
    tables: {"How far each LSA floods": {set: [["0x4005 AS-External", "10 · AS", "every normal area, Area 1 too"]]}}
  - caption: Because the scope is in the type itself, a router can flood even an LSA type it doesn't understand the right distance, if the U-bit asks it to.
```

The U-bit answers a problem in OSPFv2, which simply discarded any LSA type it didn't know. RFC 5340 says discarding unknown types causes problems when the Designated Router supports fewer options than the other routers on the link, so it dropped the old behavior to let routers with different capabilities share a link ([RFC 5340 §2.9](https://www.rfc-editor.org/rfc/rfc5340.html#section-2.9)).

```quiz
question: "A router receives an LSA with type 0x2009. Without knowing anything else, how far does it flood it?"
choices:
  - text: "Only on the link it arrived on"
    why: "That's 0x00xx, link-local scope. 0x20 means the scope bits are 01."
  - text: "Throughout the area"
    correct: true
    why: "The top bits 0x20 encode area scope. 0x2009 is the Intra-Area-Prefix-LSA, which stays in its area."
  - text: "Across every normal area"
    why: "That's 0x40xx, AS scope, like the AS-External-LSA 0x4005."
```

## Decoupling topology from prefixes: Partial Route Calculation

Why did RFC 5340 pull IPv6 prefixes out of `Router-LSA` (`0x2001`) and `Network-LSA` (`0x2002`) into a separate **`Intra-Area-Prefix-LSA` (`0x2009`)**?

Think of a road map versus a phone book. In OSPFv2, every stub subnet sits inside the Type 1 Router-LSA. So when one customer loopback or access subnet flaps, the router rebuilds its Router-LSA and floods it across the area. Every router then re-runs a **full Dijkstra SPF** calculation, even though not a single router-to-router cable moved.

In OSPFv3, the **road map** (`Router-LSA` + `Network-LSA`) is completely separate from the **phone book** (`Intra-Area-Prefix-LSA`). When a stub IPv6 prefix is added or withdrawn:

1. Only the `Intra-Area-Prefix-LSA` (`0x2009`) increments its sequence number and floods.
2. The `Router-LSA` (`0x2001`) stays **completely untouched** (same sequence number, same checksum, age keeps ticking).
3. Receiving routers already know the shortest-path tree to every router. So they can run a lightweight **Partial Route Calculation (PRC)**: update only the affected prefix, without rebuilding the SPF tree.

```play
zoom: next
say: >-
  Why did RFC 5340 pull IPv6 prefixes out of the Router-LSA and the Network-LSA, into a separate
  Intra-Area-Prefix-LSA? Think of a road map versus a phone book. In OSPF version 3, the road map, the
  Router-LSA plus the Network-LSA, is completely separate from the phone book, the Intra-Area-Prefix-LSA.
  So when a stub IPv6 prefix is added or withdrawn, only the phone book changes. The road map stays exactly
  as it was.
mark: [(none), ["Phone bookIntra-Area-Prefix-LSA (0x2009)Seq +1 -> PRC is enough", "Road mapRouter-LSA (0x2001)Same Seq -> full SPF not needed"], ["Road mapRouter-LSA (0x2001)Same Seq -> full SPF not needed", "Phone bookIntra-Area-Prefix-LSA (0x2009)Seq +1 -> PRC is enough"], ["Stub IPv6 prefix added(2001:db8:100::/64)", "Phone bookIntra-Area-Prefix-LSA (0x2009)Seq +1 -> PRC is enough"], [unchanged!, "Road mapRouter-LSA (0x2001)Same Seq -> full SPF not needed"]]
```

```mermaid
flowchart LR
  C["Stub IPv6 prefix added<br/>(2001:db8:100::/64)"] --> INP["Phone book<br/>Intra-Area-Prefix-LSA (0x2009)<br/>Seq +1 -> PRC is enough"]
  C -. "unchanged!" .-> RTR["Road map<br/>Router-LSA (0x2001)<br/>Same Seq -> full SPF not needed"]
```

Step through a new loopback on `r1` in OSPFv2 and in OSPFv3:

```play
show: next
say: >-
  Here r1 adds a new loopback, and no cable changes. In OSPF version 2, every stub subnet sits inside the
  router's Type 1 Router-LSA. So r1 rebuilds its Router-LSA and floods it across the area. Every router then
  re-runs a full Dijkstra SPF calculation, even though not a single router-to-router cable moved. In OSPF
  version 3, r1's Router-LSA holds no prefixes, so it stays completely untouched: the same sequence number,
  the same checksum, and its age keeps ticking. Only the Intra-Area-Prefix-LSA increments its sequence
  number and floods. The receiving routers already know the shortest-path tree to every router. So they can
  run a lightweight Partial Route Calculation, or PRC: update only the affected prefix, without rebuilding
  the tree.
card: [{still: 0}, 1, ~, ~, 2, 3, 4, ~]
mark: [new loopback, r1, r1, [OSPFv2, "Type 1 Router-LSA", full SPF], 0x2001 unchanged, [OSPFv3, "0x2009 Intra-Area-Prefix only"], [r2, r3], [OSPFv3, "0x2009 Intra-Area-Prefix only", "partial (PRC) is enough"]]
```

```show
title: A new prefix, a full SPF in OSPFv2, a partial one enough in OSPFv3
text: r1 adds loopback 2001:db8:100::1/64 (or its IPv4 equivalent). No cable changes.
simplifies: Three routers in a line; the SPF and PRC work is shown as each router's last step.
stage:
  nodes:
    r1: {at: [40, 120], label: new loopback}
    r2: {at: [300, 120]}
    r3: {at: [560, 120]}
  links: [r1-r2, r2-r3]
tables:
  "What changes":
    columns: [protocol, LSA re-flooded, receivers need]
    rows: []
simulate:
  - caption: In OSPFv2, the loopback is a stub link inside r1's Router-LSA, so r1 re-floods its Router-LSA and every router rebuilds its whole shortest-path tree.
    send: [{path: [r1, r2, r3], label: "v2 Router-LSA seq+1", pdu: {proto: OSPFv2 LS Update, LSA: Router-LSA of r1, Change: new stub link, Receivers need: full SPF}, tag: [Change, Receivers need], color: "#c92a2a"}]
    tables: {"What changes": {set: [[OSPFv2, "Type 1 Router-LSA", full SPF]]}}
  - caption: In OSPFv3, r1's Router-LSA (0x2001) holds no prefixes, so it stays exactly as it was, same sequence number and checksum.
    ports: {r1:r2: {text: 0x2001 unchanged, tone: ok}}
  - caption: Only r1's Intra-Area-Prefix-LSA (0x2009) gets a new sequence number and floods.
    send: [{path: [r1, r2, r3], label: "0x2009 seq+1", pdu: {proto: OSPFv3 LS Update, LSA: Intra-Area-Prefix (0x2009), Change: "+2001:db8:100::/64", Receivers need: partial (PRC)}, tag: [Change, Receivers need], color: "#2b8a3e"}]
    tables: {"What changes": {set: [[OSPFv3, "0x2009 Intra-Area-Prefix only", ""]]}}
  - caption: The tree of router-to-router paths didn't change, so r2 and r3 can run a Partial Route Calculation, hanging the new prefix off the tree they already have. FRR does exactly that; SR Linux 25.10 runs a full SPF anyway and gets the same routes.
    tables: {"What changes": {set: [[OSPFv3, "0x2009 Intra-Area-Prefix only", "partial (PRC) is enough"]]}}
```

RFC 5340 makes this shortcut possible. Whether an implementation takes it is up to its code, and the two in these labs differ. In `ospf-ospfv3-prefix-decoupling`:

```play
zoom: next
say: >-
  RFC 5340 makes this shortcut possible, but whether an implementation takes it is up to its code, and the
  two in these labs differ. FRR routers installed a new /64 without running SPF at all: FRR's OSPF
  version 3 daemon hands the changed Intra-Area-Prefix-LSA to a function that recomputes only that LSA's
  prefixes. SR Linux counted one more full SPF run in each of its areas, for every prefix change. Both end
  up with the same routes; only the work differs. Some OSPF version 2 implementations also do a partial
  calculation for stub-link changes. But they first have to compare the old and new Router-LSA, to find out
  that only a stub link changed.
mark: [(none), [FRR 10.4.1, "installed a new /64 without running SPF at all", "ospf6d hands a changed Intra-Area-Prefix-LSA to ospf6_intra_prefix_lsa_add(), which recomputes only that LSA's prefixes"], [SR Linux 25.10.1, "counted one more full-spf-runs in each of its areas"], [FRR 10.4.1, SR Linux 25.10.1, same routes], (none), ~]
```

| Implementation | For every prefix change | How | Routes |
|---|---|---|---|
| **FRR 10.4.1** | installed a new `/64` without running SPF at all | `ospf6d` hands a changed Intra-Area-Prefix-LSA to `ospf6_intra_prefix_lsa_add()`, which recomputes only that LSA's prefixes | same routes |
| **SR Linux 25.10.1** | counted one more `full-spf-runs` in each of its areas | | same routes |

Both end up with the same routes; only the work differs. In OSPFv2 the stub prefixes sit inside the Router-LSA, so a prefix change alters the body of that LSA, and RFC 2328 §13.2 then calls for the shortest-path calculation to run again.

On a broadcast LAN, the DR splits its job in two the same way. It originates a prefix-free **Network-LSA (`0x2002`)** listing the attached routers. And it originates a matching **Intra-Area-Prefix-LSA (`0x2009`)** carrying the LAN's `/64` prefix, built from the prefixes each attached router reports in its Link-LSA.

```play
zoom: next
say: >-
  On a broadcast LAN, the Designated Router splits its job in two the same way. It originates a prefix-free
  Network-LSA, listing the attached routers. And it originates a matching Intra-Area-Prefix-LSA, carrying
  the LAN's /64 prefix, built from the prefixes each attached router reports in its Link-LSA.
mark: [DR, "Network-LSA (0x2002)listing the attached routers, no prefix", ["Intra-Area-Prefix-LSA (0x2009)the LAN's /64 prefix", "Link-LSAs of the attached routerstheir prefixes"]]
```

```mermaid
flowchart LR
  L["Link-LSAs of the attached routers<br/>their prefixes"] --> DR["DR"]
  DR --> N["Network-LSA (0x2002)<br/>listing the attached routers, no prefix"]
  DR --> I["Intra-Area-Prefix-LSA (0x2009)<br/>the LAN's /64 prefix"]
```

<details class="deeper"><summary>Going deeper: how prefixes are encoded (RFC 5340 Appendix A.4.1)</summary>

OSPFv2 carried a prefix as a 4-byte address plus a 4-byte mask. OSPFv3 carries it as three fields plus only as many address bytes as the prefix needs:

| Field | Size | Meaning |
|-------|------|---------|
| PrefixLength | 1 byte | `64` for a /64, `128` for a host |
| PrefixOptions | 1 byte | Flag bits, below |
| Metric (Intra-Area-Prefix-LSA) or reserved | 2 bytes | Cost of the prefix from the router that advertises it |
| Address Prefix | 0–16 bytes, whole 32-bit words | Only the significant bits: a /64 takes 8 bytes, a /48 also 8, a /128 takes 16 |

The PrefixOptions flags:

- `NU` (no unicast): leave this prefix out of the unicast routing calculation.
- `LA` (local address): this is one of the router's own addresses, advertised as a /128; it lets other routers reach that address even when the prefix around it isn't advertised.
- `P` (propagate): on an NSSA prefix, translate it into the backbone, the OSPFv3 form of the Type 7 P-bit.
- `DN` (down): loop prevention for routes learned from a Border Gateway Protocol (BGP) Virtual Private Network (VPN), as in OSPFv2.

Each Intra-Area-Prefix-LSA also says which topology LSA its prefixes hang off, with three fields: Referenced LS Type (`0x2001` for a router's own prefixes, `0x2002` for a LAN's), Referenced Link State ID, and Referenced Advertising Router. That link is how the PRC finds the tree node to attach the prefix to.

</details>

```quiz
question: "On an OSPFv3 router, a customer /64 flaps many times a minute. Why is that cheaper for the other routers than in OSPFv2?"
choices:
  - text: "OSPFv3 doesn't flood stub prefixes at all"
    why: "It does flood them, in the Intra-Area-Prefix-LSA. What changes is what the receivers must recompute."
  - text: "Only the Intra-Area-Prefix-LSA changes, so receivers can run a Partial Route Calculation instead of a full SPF"
    correct: true
    why: "The Router-LSA, the road map, is untouched, so routers only need to update one prefix leaf on the tree they already have. FRR takes that shortcut; SR Linux 25.10 measurably runs a full SPF anyway, so the saving depends on the implementation."
  - text: "OSPFv3 waits for the flapping to stop before flooding"
    why: "Throttling exists in both versions. The real saving is the split between topology LSAs and prefix LSAs."
```

## The Link-LSA and the next hop

The Router-LSA says which router is next; it doesn't say which address to send to. OSPFv3 gets
that address from a third LSA that never leaves the wire: the **Link-LSA** (`0x0008`). RFC 5340
§4.4.3.8 gives it three jobs:

- It tells the other routers on the link this router's link-local address.
- It lists the IPv6 prefixes configured on the link.
- It carries this router's Options bits. On a broadcast or Non-Broadcast Multi-Access (NBMA) link,
  the DR combines the bits of all fully adjacent neighbors (a logical OR) into the Network-LSA.

A router originates one Link-LSA per link that has at least two routers on it. Its Link State ID is
the router's Interface ID on that link, and it is flooded only on that link: every router there
stores it, and none passes it on. In the lab, `r2`'s Link-LSA on the `r2`–`r3` link has Link State
ID `0.0.0.3`, `r2`'s Interface ID there, and carries `fe80::182c:3ff:feff:2` and the link's prefix
`2001:db8:0:2::/127`.

```play
zoom: next
say: >-
  The Router-LSA says which router is next, but it doesn't say which address to send to. OSPF version 3
  gets that address from a third LSA that never leaves the wire: the Link-LSA. RFC 5340 gives it three
  jobs. It tells the other routers on the link this router's link-local address. It lists the IPv6
  prefixes configured on the link. And it carries this router's Options bits. On a broadcast or
  Non-Broadcast Multi-Access link, an NBMA link, the Designated Router combines the bits of all fully
  adjacent neighbors, a logical OR, into the Network-LSA. Here is the body of r2's real Link-LSA on its
  link to r3. After the priority and the Options comes r2's link-local address, the next-hop address the
  other routers on the link use. Then one prefix: length 127, no prefix options, and the address prefix
  itself, all four 32-bit words of it, because a /127 needs them all.
mark: [(none), (none), (none), Link-local Interface Address, [Number of prefixes, Address Prefix], Options, Options, (none), [Router Priority, Options, Link-local Interface Address], [Number of prefixes, PrefixLength, PrefixOptions, Address Prefix]]
```

```figure
type: header
title: "Body of r2's Link-LSA on the r2–r3 link, after the 20-byte LSA header"
note: "Layout from RFC 5340 Appendix A.4.9; prefix encoding from Appendix A.4.1."
fields:
  - {name: Router Priority, short: Pri, bits: 8, about: "The interface's DR priority"}
  - {name: Options, bits: 24, about: "This router's capabilities; the DR ORs them into the Network-LSA"}
  - {name: Link-local Interface Address, bytes: 16, value: "fe80::182c:3ff:feff:2", highlight: true, about: "The next-hop address other routers on the link use"}
  - {name: Number of prefixes, bits: 32, value: 1}
  - {name: PrefixLength, short: Len, bits: 8, value: 127}
  - {name: PrefixOptions, short: Opt, bits: 8, value: 0}
  - {name: Reserved, bits: 16, value: 0}
  - {name: Address Prefix, bytes: 16, value: "2001:db8:0:2::", about: "Whole 32-bit words: a /127 needs all four"}
```

**How the next hop is chosen.** RFC 5340 §4.8.2 says that when the calculating router reaches a
neighboring router X across a shared link, the next-hop address is "the link-local interface
address contained in Router X's link-LSA". That is why `r3`'s routes to Area 1 read
`via fe80::182c:3ff:feff:2`.

The RFC explains why it goes through an LSA at all: on some link types,
such as NBMA, two routers that need each other as next hop may not be exchanging Hellos. On other
link types the address may instead be taken from the source of the neighbor's Hello, which is the
same link-local address. For a prefix attached to a directly connected Network-LSA there is no next
hop address at all, only the outgoing interface.

**Suppressing it.** On an interface that isn't broadcast or NBMA an operator may set
`LinkLSASuppression` (RFC 5340 Appendix C.3); the router may then not originate a Link-LSA there,
and its neighbor learns the next hop some other way, such as from the Hello. On broadcast and NBMA
links the RFC doesn't allow suppression.

```play
zoom: next
say: >-
  So how is the next hop chosen? When the calculating router reaches a neighboring router across a shared
  link, RFC 5340 says the next-hop address is the link-local interface address in that router's Link-LSA.
  Why go through an LSA at all? On some link types, such as NBMA, two routers that need each other as next
  hop may not be exchanging Hellos. On other link types, the address may instead be taken from the source
  of the neighbor's Hello, which is the same link-local address. For a prefix attached to a directly
  connected Network-LSA, there's no next-hop address at all, only the outgoing interface. On an interface
  that isn't broadcast or NBMA, an operator may set LinkLSASuppression. The router may then not originate
  a Link-LSA there, and its neighbor learns the next hop some other way, such as from the Hello. On
  broadcast and NBMA links, the RFC doesn't allow Link-LSA suppression there.
mark: [(none), [Neighbor X across a shared link, "the link-local address in X's Link-LSA (RFC 5340 §4.8.2)"], (none), [Why an LSA, "NBMA: two routers that need each other as next hop may not exchange Hellos"], [Other link types, "may come from the source of X's Hello, the same link-local address"], [Prefix on a directly connected Network-LSA, "no next-hop address, only the outgoing interface"], [LinkLSASuppression set (not broadcast or NBMA), "no Link-LSA; the neighbor learns the next hop another way, such as from the Hello"], ~, [Broadcast and NBMA links, "the RFC doesn't allow Link-LSA suppression there"]]
```

| Situation | Next hop |
|---|---|
| Neighbor X across a shared link | the link-local address in X's Link-LSA (RFC 5340 §4.8.2) |
| Why an LSA | NBMA: two routers that need each other as next hop may not exchange Hellos |
| Other link types | may come from the source of X's Hello, the same link-local address |
| Prefix on a directly connected Network-LSA | no next-hop address, only the outgoing interface |
| `LinkLSASuppression` set (not broadcast or NBMA) | no Link-LSA; the neighbor learns the next hop another way, such as from the Hello |
| Broadcast and NBMA links | the RFC doesn't allow Link-LSA suppression there |

Step through `r3`'s lookup in a fresh run of `ospf-ospfv3-link-local` (link-local addresses and Interface IDs change from run to run):

```play
show: next
say: >-
  Now watch r3's lookup in a fresh run of the lab, where the link-local addresses and Interface IDs differ
  from the ones above. Here are the two Link-LSAs on r3's eth1, and two of r3's routes through r2. A router
  originates one Link-LSA per link that has at least two routers on it, and every router there stores it,
  but none passes it on. Its Link State ID is the sender's Interface ID: r2's is 0.0.0.3, the same number
  r2's Router-LSA gives for its end of this link. SPF over the Router-LSAs says both prefixes are reached
  through r2. So r3 takes the address from r2's Link-LSA, not from the global /127. Both routes are
  installed via that link-local address, out eth1. It's exactly the address in r2's Link-LSA.
card: [{still: 0}, ~, 1, ~, 2, ~, 3, ~]
mark: [(none), [Link-LSAs on eth1 (0x0008), "r3's routes via r2"], [r2, r3], "0.0.0.3", ["2001:db8:1::/64", "2001:db8:ffff::1/128"], ["fe80::18c5:3ff:feff:2", "2001:db8:0:2::/127"], (none), ["fe80::18c5:3ff:feff:2", "fe80::18c5:3ff:feff:2, eth1"]]
```

```show
title: From a Link-LSA to r3's next hop
text: "r3 after Task 1 of ospf-ospfv3-link-local. The two Link-LSAs on r3's eth1, and the routes that use one of them."
simplifies: "Two of r3's four OSPF routes through r2; the Router-LSA step that picks r2 is folded into the first caption."
scene:
  type: table
  from: "ospf-ospfv3-link-local, r3's ospf6 database and routes after Task 1 (throwaway run, Dec 21)"
  refs: {"r3's routes via r2": {next hop from: "Link-LSAs on eth1 (0x0008)"}}
tables:
  "Link-LSAs on eth1 (0x0008)":
    columns: [from, Link State ID, link-local address, prefixes]
    rows:
      - [r2, 0.0.0.3, "fe80::18c5:3ff:feff:2", "2001:db8:0:2::/127"]
      - [r3, 0.0.11.63, "fe80::a8c1:abff:fe01:8b62", "the /127 and r3's ::1/128 (LA)"]
  "r3's routes via r2":
    columns: [prefix, metric, next hop from, installed via]
    rows:
      - ["2001:db8:1::/64", "36", r2, ""]
      - ["2001:db8:ffff::1/128", "20", r2, ""]
simulate:
  - caption: "Each router on the link sends its own Link-LSA, kept to this link. Its Link State ID is the sender's Interface ID: r2's is 0.0.0.3, the same number r2's Router-LSA gives for its end of this link."
    mark: {"Link-LSAs on eth1 (0x0008)": {r2: {Link State ID: info}, r3: muted}}
  - caption: "SPF over the Router-LSAs says both prefixes are reached through r2. So r3 takes the address from r2's Link-LSA, not from the global /127."
    mark: {"r3's routes via r2": {"2001:db8:1::/64": {next hop from: warn}, "2001:db8:ffff::1/128": {next hop from: warn}}}
  - caption: "Both routes are installed via fe80::18c5:3ff:feff:2 out eth1, exactly the address in r2's Link-LSA."
    tables: {"r3's routes via r2": {set: [["2001:db8:1::/64", "36", r2, "fe80::18c5:3ff:feff:2, eth1"], ["2001:db8:ffff::1/128", "20", r2, "fe80::18c5:3ff:feff:2, eth1"]]}}
    mark: {"Link-LSAs on eth1 (0x0008)": {r2: {link-local address: ok}}, "r3's routes via r2": {"2001:db8:1::/64": {installed via: ok}, "2001:db8:ffff::1/128": {installed via: ok}}}
```

Keeping these addresses on the link is also a small saving. An OSPFv2 Router-LSA carries the router's interface addresses to the whole area, though only the routers on that link ever use them as next hops. RFC 5340 calls the Link-LSA more efficient for that reason ([RFC 5340 §2.8](https://www.rfc-editor.org/rfc/rfc5340.html#section-2.8)).

## Securing OSPFv3: IPsec or the Authentication Trailer

OSPFv2 authenticated its packets in its own header. OSPFv3 removed those fields, so authentication
has to come from outside the header. There are two standard ways.

**IPsec (RFC 4552).** The first answer was to let IPv6 do it with IP Security (IPsec). OSPFv3
implementations MUST support the Encapsulating Security Payload (ESP), and may support the
Authentication Header (AH).

The catch is keys. OSPFv3 sends multicast Hellos and floods to `ff02::5`, so every router on the
link must check the same packet. But Internet Key Exchange (IKE) only negotiates keys between two
parties. So RFC 4552 §7 requires **manual keying**: the same static Security Association (SA),
configured on every router on the link. Manual keying couldn't give full replay protection with the
standards of the time. So §13 says plainly that this solution doesn't protect against replayed
packets.

```play
zoom: next
say: >-
  OSPF version 2 authenticated its packets in its own header. OSPF version 3 removed its authentication fields, so
  authentication has to come from outside the header, and there are two standard ways. The first answer
  was to let IPv6 do it, with IP Security. Implementations must support the Encapsulating Security
  Payload, ESP, and may support the Authentication Header, AH. The catch is keys. OSPF version 3 sends
  multicast Hellos and floods to AllSPFRouters, so every router on the link must check the same packet.
  But Internet Key Exchange, IKE, only negotiates keys between two parties. So RFC 4552 requires manual
  keying: the same static Security Association, configured on every router on the link. Manual keying
  couldn't give full replay protection with the standards of the time. So the RFC says plainly that this
  solution doesn't protect against replayed packets.
mark: [[OSPFv2, authentication in its own header], [OSPFv3, "authentication fields removed: it comes from outside the header, two standard ways"], [First way, "IPsec (RFC 4552)"], [Encapsulating Security Payload (ESP), MUST be supported, Authentication Header (AH), may be supported], (none), [Why manual keys, "OSPFv3 multicasts to ff02::5, so every router on the link checks the same packet; IKE negotiates keys between two parties only"], ~, [Keying, "manual: the same static Security Association (SA) on every router on the link"], [Replays, "not protected against (§13)"], ~]
```

| Authentication | |
|---|---|
| OSPFv2 | authentication in its own header |
| OSPFv3 | authentication fields removed: it comes from outside the header, two standard ways |
| First way | IPsec (RFC 4552) |
| Encapsulating Security Payload (ESP) | MUST be supported |
| Authentication Header (AH) | may be supported |
| Why manual keys | OSPFv3 multicasts to `ff02::5`, so every router on the link checks the same packet; IKE negotiates keys between two parties only |
| Keying | manual: the same static Security Association (SA) on every router on the link |
| Replays | not protected against (§13) |

**The Authentication Trailer (RFC 7166).** The second answer works without IPsec. The router
appends an **Authentication Trailer** after the OSPFv3 packet (and after the optional Link-Local
Signaling block).

The trailer is counted in the IPv6 Payload Length but not in the OSPFv3 Packet
Length field, so a router that checks lengths can tell where the packet ends and the trailer
begins.

A router announces it by setting the **AT-bit** in the Options of its Hello and Database
Description packets; for the other packet types, which have no Options field, the neighbor
remembers the setting.

```play
zoom: next
say: >-
  The second answer, the Authentication Trailer from RFC 7166, works without IP Security. The router
  appends the trailer after the OSPF version 3 packet, and after the optional Link-Local Signaling block.
  The trailer is counted in the IPv6 Payload Length, but not in the OSPF version 3 Packet Length field. So
  a router that checks lengths can tell where the packet ends and the trailer begins. A router announces
  the trailer with a bit in the Options of its Hello and Database Description packets. For the other packet
  types, which have no Options field, the neighbor remembers the setting.
mark: [[Authentication Trailer, OSPFv3 packet], [OSPFv3 packet, Link-Local Signaling (optional), Authentication Trailer], ["IPv6 Payload Length: counts all of it", "OSPFv3 Packet Length: the packet only"], ~, "AT-bit in the Options of Hello and DD packets", ~]
```

```mermaid
flowchart LR
  P["OSPFv3 packet"] --> L["Link-Local Signaling (optional)"] --> T["Authentication Trailer"]
  PL["OSPFv3 Packet Length: the packet only"] -.- P
  IL["IPv6 Payload Length: counts all of it"] -.- T
  AT["AT-bit in the Options of Hello and DD packets"] -. "announces" .- T
```

```play
zoom: next
say: >-
  The trailer itself opens with the Authentication Type, where 1 means HMAC cryptographic authentication.
  Auth Data Len is the length of the whole trailer: 16 fixed bytes plus the digest. After a reserved field,
  the Security Association ID names the key and the algorithm, like a key ID. Then comes a 64-bit
  Cryptographic Sequence Number, and the Authentication Data, the HMAC digest.
mark: [Authentication Type, Auth Data Len, [Reserved, Security Association ID], [Cryptographic Sequence Number, Authentication Data]]
```

```figure
type: header
title: OSPFv3 Authentication Trailer, appended after the packet
note: "Layout from RFC 7166 §4.1."
fields:
  - {name: Authentication Type, bits: 16, value: 1, about: "1 is HMAC cryptographic authentication"}
  - {name: Auth Data Len, bits: 16, about: "The whole trailer: 16 fixed bytes plus the digest"}
  - {name: Reserved, bits: 16, value: 0}
  - {name: Security Association ID, short: SA ID, bits: 16, about: "Names the key and algorithm, like a key ID"}
  - {name: Cryptographic Sequence Number, bits: 64, highlight: true, about: "Strictly increasing for every packet sent"}
  - {name: Authentication Data, bytes: var, about: "The Hash-based Message Authentication Code (HMAC) digest"}
```

Three details make the trailer stronger than OSPFv2's version (RFC 7166 §2.2, §2.3, §4.1):

- **A 64-bit sequence number** goes up with every packet sent. A receiver drops any packet whose
  number isn't higher than the last one it accepted of the same packet type from that neighbor.
  That stops replays. The RFC asks routers to keep the number increasing across reboots, for example
  by using the high 32 bits as a boot count.
- **The digest also covers the IPv6 source address.** OSPFv3 copies the neighbor's address from its
  Hello, so an attacker who rewrote it could steal the next hop.
- **Stronger hashes.** Implementations MUST support HMAC-SHA-256, a Hash-based Message
  Authentication Code (HMAC) built on SHA-256. HMAC-SHA-1 is a SHOULD.

```play
show: next
say: >-
  Three details make the trailer stronger than OSPF version 2's version. First, a 64-bit sequence number
  goes up with every packet sent. A receiver drops any packet whose number isn't higher than the last one it
  accepted, of the same packet type, from that neighbor. That stops replays. Watch r3 accept r2's
  authenticated Hellos, and reject an old one played back. r2 sends a Hello with a trailer whose sequence
  number is 41. The HMAC checks out with the shared key, so r3 accepts it. The attacker recorded that
  Hello. It can't forge a new one without the key, so it plays the old one back, and r3 drops it. r2's next
  Hello carries 42, higher than 41, and is accepted. Under RFC 4552's manual-key IP Security, the replayed
  copy would have passed, since that solution has no replay protection.
card: [{still: 0}, ~, ~, ~, ~, 1, ~, 2, ~, 3, ~]
mark: [(none), [sequence, "-"], ~, ~, [r2 (SR Linux), r3 (FRR)], [r2 (SR Linux), sequence, "41"], [sequence, "41"], attacker, [attacker, seq not higher], [sequence, "42"], (none)]
```

```show
title: The trailer's sequence number stops a replayed Hello
text: Step through r3 accepting r2's authenticated Hellos and rejecting an old one played back.
simplifies: Sequence numbers are shortened to small numbers; real ones are 64-bit, and the check is per packet type and per neighbor.
stage:
  nodes:
    r2: {at: [40, 130], label: "r2 (SR Linux)"}
    sw: {at: [250, 130], kind: switch, label: shared link}
    r3: {at: [460, 130], label: "r3 (FRR)"}
    x: {at: [250, 260], kind: host, label: attacker}
  links: [r2-sw, sw-r3, sw-x]
tables:
  "r3: last Hello accepted from r2":
    columns: [field, value]
    rows: [[sequence, "-"]]
simulate:
  - caption: r2 sends a Hello with the AT-bit set and a trailer whose sequence number is 41. The HMAC checks out with the shared key, so r3 accepts it.
    send: [{path: [r2, sw, r3], label: "Hello AT, seq 41", color: "#2b8a3e"}]
    tables: {"r3: last Hello accepted from r2": {set: [[sequence, "41"]]}}
  - caption: The attacker recorded that Hello. It can't forge a new one without the key, so it plays the old one back.
    send: [{path: [x, sw, r3], label: "copy of seq 41", color: "#c92a2a", drop: "seq not higher"}]
  - caption: r2's next Hello carries 42, higher than 41, and is accepted. Under RFC 4552's manual-key IPsec the replayed copy would have passed, since that solution has no replay protection.
    send: [{path: [r2, sw, r3], label: "Hello AT, seq 42", color: "#2b8a3e"}]
    tables: {"r3: last Hello accepted from r2": {set: [[sequence, "42"]]}}
```

```play
zoom: next
say: >-
  The RFC asks routers to keep the sequence number increasing across reboots, for example by using the
  high 32 bits as a boot count. Second, the digest also covers the IPv6 source address. OSPF version 3
  copies the neighbor's address from its Hello, so an attacker who rewrote it could steal the next hop.
  Third, stronger hashes. Implementations must support HMAC-SHA-256, a hash-based message authentication
  code built on SHA-256, and HMAC-SHA-1 is a should.
mark: [[Sequence number, "64 bits, higher with every packet; kept increasing across reboots (high 32 bits as a boot count)"], [Digest covers, "the IPv6 source address too, so rewriting it can't steal the next hop"], ~, [Hashes, "HMAC-SHA-256 MUST, HMAC-SHA-1 SHOULD"], ~]
```

| Trailer detail (RFC 7166) | |
|---|---|
| Sequence number | 64 bits, higher with every packet; kept increasing across reboots (high 32 bits as a boot count) |
| Digest covers | the IPv6 source address too, so rewriting it can't steal the next hop |
| Hashes | HMAC-SHA-256 MUST, HMAC-SHA-1 SHOULD |

<details class="deeper"><summary>Going deeper: Extended LSAs (RFC 8362), where the U-bit earns its keep</summary>

The fixed LSA formats of RFC 5340 leave no room for new information, so every new feature had to
invent another LSA and tie it to the old ones. RFC 8362 re-encodes each LSA as a list of
Type-Length-Value (TLV) records, keeping the prefix encoding of Appendix A.4.1. The new types
mirror the old: E-Router-LSA `0xA021`, E-Network-LSA `0xA022`, E-Inter-Area-Prefix-LSA `0xA023`,
E-Inter-Area-Router-LSA `0xA024`, E-AS-External-LSA `0xC025`, E-Type-7-LSA `0xA027`, E-Link-LSA
`0x8028` and E-Intra-Area-Prefix-LSA `0xA029`.

Read those numbers with the LS Type bits from earlier. `0xA021` is U = 1, S2 S1 = 01, function
33: area scope, and "flood it even if you don't understand it". `0xC025` is AS scope and `0x8028`
link scope, both with U = 1. That is the U-bit's purpose: a router that predates RFC 8362 still
floods Extended LSAs correctly, so new LSAs can roll out router by router.

RFC 8362 §6 offers two ways to move:

- In **full migration** an area originates Extended LSAs and
uses them for SPF. To do that without disruption, the RFC suggests running the Extended LSAs in a
separate OSPFv3 instance with a worse administrative distance, then preferring it once the whole
area has moved and been verified, and finally removing the legacy instance.
- In **sparse mode** the
routers keep computing SPF from the legacy LSAs and originate Extended LSAs only to carry new
information, which needs no migration at all.

Unknown TLVs and sub-TLVs inside an Extended LSA are
ignored (§6.3).

</details>

## Seen in a running lab

Everything above can be checked in `ospf-ospfv3-link-local`. The outputs below come from that lab after its Task 1 (Dec 2026): `r2` is SR Linux 25.10, `r3` and `r4` run FRR 10.4.

**A Hello on the r2–r3 link.** This is `r2`'s Hello as `r3` received it, the packet the header figure above was taken from:

```play
zoom: next
say: >-
  Everything above can be checked in a running lab. These outputs come from the link-local lab after its
  Task 1, where r2 runs SR Linux, and r3 and r4 run FRR. This is r2's Hello on the link to r3, as r3
  received it: the packet the header figure earlier was taken from. The IPv6 header has a Hop Limit of 1
  and Next Header 89, with the link-local source and AllSPFRouters as the destination. Traffic class hex C
  0 is the Differentiated Services Code Point value Class Selector 6, the class RFC 4594 recommends for
  routing traffic.
mark: [(none), (none), "OSPFv3, Hello, length 40", ["hlim 1", "next-header OSPF (89)", "fe80::182c:3ff:feff:2 > ff02::5"], "class 0xc0"]
```

```text
IP6 (class 0xc0, hlim 1, next-header OSPF (89) payload length: 40)
  fe80::182c:3ff:feff:2 > ff02::5: OSPFv3, Hello, length 40
0x0020:                           0301 0028 0aff 0002
0x0030:  0000 0000 cc54 0000 0000 0003 0100 0013
0x0040:  000a 0028 0000 0000 0000 0000 0aff 0003
```

The IPv6 header has a Hop Limit of 1 and Next Header 89, with the link-local source and `ff02::5` as destination, as described at the start of this lesson. Traffic class `0xc0` is the Differentiated Services Code Point (DSCP) value Class Selector 6 (CS6), the class RFC 4594 recommends for routing traffic. After the 16-byte common header, the Hello body:

```play
zoom: next
say: >-
  After the 16-byte common header comes the Hello body, 24 bytes. The Interface ID is 3: SR Linux numbers
  this interface 3, while FRR's r3 sends 26466, its Linux interface index. Router Priority is 1, and the
  Options carry the V6, E and R bits. HelloInterval is 10, and RouterDeadInterval is 40, now in 2 bytes, not
  4 as in OSPF version 2. The Designated Router and Backup Designated Router IDs are 0.0.0.0: a
  point-to-point link has no DR. And the Neighbor ID is 10.255.0.3, r3's Router ID: r2 has heard r3.
  There's no network mask anywhere. The link has global addresses, but they appear only in LSAs, never in
  the Hello.
mark: [(none), Interface ID, [Rtr Priority, Options], [HelloInterval, RouterDeadInterval], [Designated Router ID, Backup Designated Router ID], Neighbor ID, (none), ~]
```

```figure
type: header
title: "Body of r2's OSPFv3 Hello on the r2–r3 link (24 bytes)"
fields:
  - {name: Interface ID, bits: 32, value: 3, highlight: true, about: "SR Linux numbers this interface 3; FRR's r3 sends 26466 (0.0.103.98), its Linux ifindex"}
  - {name: Rtr Priority, bits: 8, value: 1}
  - {name: Options, bits: 24, value: "0x000013", about: "V6 (0x01), E (0x02) and R (0x10)"}
  - {name: HelloInterval, bits: 16, value: 10}
  - {name: RouterDeadInterval, bits: 16, value: 40, about: "2 bytes, not 4 as in OSPFv2"}
  - {name: Designated Router ID, bits: 32, value: "0.0.0.0", about: "Point-to-point link: no DR"}
  - {name: Backup Designated Router ID, bits: 32, value: "0.0.0.0"}
  - {name: Neighbor ID, bits: 32, value: "10.255.0.3", about: "r3's Router ID: r2 has heard r3"}
```

There is no network mask anywhere. The link has global addresses (`2001:db8:0:2::/127`), but they appear only in LSAs, never in the Hello.

**The Instance ID at work.** In this lab `r4`'s `eth1` starts at Instance ID 10, so it doesn't peer with `r3` until `ospf-ospfv3-instance-id`. Their Hellos cross the same wire. `r3`'s header ends `51c8 0000` (checksum, Instance ID 0, reserved), `r4`'s ends `3220 0a00` (Instance ID 10). Each ignores the other's Hello. Both Hellos list no neighbors, each router names itself DR, and `show ipv6 ospf6 neighbor` on `r4` is empty.

```play
zoom: next
say: >-
  The Instance ID is at work in this lab too. r4's eth1 starts at Instance ID 10, so it doesn't peer with
  r3 until the Instance ID lab. Their Hellos cross the same wire. r3's header ends with Instance ID 0, and
  r4's with Instance ID 10. Each ignores the other's Hello. Both Hellos list no neighbors, each router names
  itself DR, and r4's neighbor table is empty.
mark: [(none), [Instance ID, "10"], (none), [Header ends, "51c8 0000", "3220 0a00", Instance ID, "0", "10"], ~, [Neighbors listed, none, none, DR named, r3 (itself), r4 (itself)]]
```

| On the r3–r4 wire | `r3`'s Hello | `r4`'s Hello |
|---|---|---|
| Header ends | `51c8 0000` | `3220 0a00` |
| Instance ID | 0 | 10 |
| Neighbors listed | none | none |
| DR named | r3 (itself) | r4 (itself) |

**The link-state database (LSDB), by scope.** `show ipv6 ospf6 database` on `r3` groups LSAs by flooding scope, exactly the S2 S1 bits: an `Area Scoped` table, one `I/F Scoped` table per interface for Link-LSAs, and an `AS Scoped` table (empty here, no external routes):

```play
zoom: next
say: >-
  r3's link-state database groups the LSAs by flooding scope, exactly the S2 S1 bits. There's an
  area-scoped table, one interface-scoped table per interface for the Link-LSAs, and an AS-scoped table,
  empty here because there are no external routes, so it isn't shown. In FRR's labels, IAP is an Inter-Area-Prefix-LSA, which
  the Area Border Router r2 builds for Area 1's prefixes, and INP is an Intra-Area-Prefix-LSA. The
  Router-LSAs carry no prefixes at all. Their payload is the neighbor's Router ID and the neighbor's
  Interface ID.
mark: [(none), ["Area Scoped Link State Database", "I/F Scoped Link State Database"], [IAP, INP], ["10.255.0.3/0.0.103.98", "10.255.0.2/0.0.0.3"], ~]
```

```text
        Area Scoped Link State Database (Area 0.0.0.0)
Type LSId           AdvRouter       Age   SeqNum                        Payload
Rtr  0.0.0.0        10.255.0.2       62 80000001          10.255.0.3/0.0.103.98
Rtr  0.0.0.0        10.255.0.3       61 80000002             10.255.0.2/0.0.0.3
IAP  0.0.0.2        10.255.0.2       65 80000001                2001:db8:1::/64
INP  0.0.0.0        10.255.0.3       61 80000004              2001:db8:0:3::/64
        I/F Scoped Link State Database (I/F eth1 in Area 0.0.0.0)
Lnk  0.0.0.3        10.255.0.2       61 80000002          fe80::182c:3ff:feff:2
```

(Shortened: `r2` and `r3` each had more IAP and INP entries.) In FRR's labels, `IAP` is an Inter-Area-Prefix-LSA, which ABR `r2` builds for Area 1's prefixes, and `INP` is an Intra-Area-Prefix-LSA. The Router-LSAs carry no prefixes at all. Their payload, `10.255.0.3/0.0.103.98`, is the neighbor's Router ID and the neighbor's Interface ID. The `detail` view of `r3`'s Router-LSA shows one point-to-point link: `Interface ID: 0.0.103.98`, `Neighbor Interface ID: 0.0.0.3`, `Neighbor Router ID: 10.255.0.2`, 40 bytes in all.

**Where the prefixes went.** `r3`'s Intra-Area-Prefix-LSA (104 bytes) carries its four prefixes and references its Router-LSA (`Reference: Router Id: 0.0.0.0 Adv: 10.255.0.3`):

```play
zoom: next
say: >-
  So where did the prefixes go? r3's Intra-Area-Prefix-LSA, 104 bytes long, carries its four prefixes, and
  references its Router-LSA. The two /128 entries with the LA bit are r3's own addresses. The /64 is the
  LAN between r3 and r4. With no neighbor there, it's advertised as a plain stub prefix, and no
  Network-LSA exists for it.
mark: [(none), ["2001:db8:0:2::/127", "2001:db8:0:2::1/128", "2001:db8:0:3::/64", "2001:db8:ffff::3/128", none, LA, "10", "0"], ["2001:db8:0:2::1/128", LA, "0", "2001:db8:ffff::3/128"], "2001:db8:0:3::/64", ~]
```

| Prefix | Prefix Options | Metric |
|---|---|---|
| `2001:db8:0:2::/127` | none | 10 |
| `2001:db8:0:2::1/128` | `LA` | 0 |
| `2001:db8:0:3::/64` | none | 10 |
| `2001:db8:ffff::3/128` | `LA` | 0 |

The two `/128` entries with the LA bit are `r3`'s own addresses. `2001:db8:0:3::/64` is the `r3–r4` LAN. With no neighbor there, it is advertised as a plain stub prefix and no Network-LSA exists for it.

The prefix encoding shows in the sizes: `r2`'s Inter-Area-Prefix-LSA for a `/128` is 44 bytes and for a `/64` 36 bytes. That is a 20-byte LSA header, 4 bytes holding the metric, 4 for prefix length and options, then 16 or 8 bytes of address.

**The next hop.** `r2`'s Link-LSA on `eth1` gives its link-local address `fe80::182c:3ff:feff:2` and the link's prefix `2001:db8:0:2::/127`. `r3`'s kernel routes to Area 1 all use that address:

```play
zoom: next
say: >-
  Last, the next hop. r3's kernel routes to Area 1 all go via r2's link-local address, the one r2's
  Link-LSA on eth1 gives.
mark: [(none), "via fe80::182c:3ff:feff:2"]
```

```text
2001:db8:1::/64 nhid 23 via fe80::182c:3ff:feff:2 dev eth1 proto ospf metric 20 pref medium
```

Step through the same checks in a fresh run (its Interface IDs and link-local addresses differ from the ones above):

```show
title: Reading r3's OSPFv3 database and routes
text: "r3 (FRR) about 45 s after Task 1 of ospf-ospfv3-link-local brought r2 up."
simplifies: "The database trimmed to a few rows of each kind; the route list to two routes through r2."
scene: {type: terminal, host: "r3 (FRR 10.4.1)", prompt: "r3#", from: "ospf-ospfv3-link-local, r3 after Task 1 (throwaway run, Dec 21)"}
simulate:
  - caption: "One neighbor, r2, Full on a point-to-point link."
    run:
      cmd: show ipv6 ospf6 neighbor
      out: |
        Neighbor ID     Pri    DeadTime    State/IfState         Duration I/F[State]
        10.255.0.2        1    00:00:39     Full/PointToPoint    00:00:40 eth1[PointToPoint]
      hl: {"Full/PointToPoint": ok}
  - caption: "The area-scoped table. The Router-LSAs carry no prefix: each payload is the neighbor's Router ID and Interface ID. The prefixes are in IAP (inter-area, from ABR r2) and INP (intra-area) rows."
    run:
      cmd: show ipv6 ospf6 database
      out: |2
                Area Scoped Link State Database (Area 0.0.0.0)
        Type LSId           AdvRouter       Age   SeqNum                        Payload
        Rtr  0.0.0.0        10.255.0.2       44 80000001           10.255.0.3/0.0.11.63
        Rtr  0.0.0.0        10.255.0.3       43 80000002             10.255.0.2/0.0.0.3
        IAP  0.0.0.2        10.255.0.2       44 80000001                2001:db8:1::/64
        INP  0.0.0.0        10.255.0.3       43 80000004              2001:db8:0:3::/64
      hl: {"10.255.0.3/0.0.11.63": info, "IAP": warn, "INP": warn}
  - caption: "The link-scoped tables, one per interface. r2's Link-LSA appears under eth1 only: link scope, never flooded on."
    run:
      cmd: ""
      out: |2
                I/F Scoped Link State Database (I/F eth1 in Area 0.0.0.0)
        Type LSId           AdvRouter       Age   SeqNum                        Payload
        Lnk  0.0.0.3        10.255.0.2       41 80000002          fe80::18c5:3ff:feff:2
        Lnk  0.0.11.63      10.255.0.3      112 80000002      fe80::a8c1:abff:fe01:8b62
      hl: {"fe80::18c5:3ff:feff:2": ok, "I/F eth1": info}
  - caption: "The AS-scoped table is empty: nothing is redistributed in this lab."
    run:
      cmd: ""
      out: |2
                AS Scoped Link State Database
        Type LSId           AdvRouter       Age   SeqNum                        Payload
      hl: {"AS Scoped": muted}
  - caption: "And the routes through r2 all use r2's link-local address from that Link-LSA, never the global /127."
    run:
      cmd: show ipv6 route ospf6
      out: |
        O>* 2001:db8:1::/64 [110/36] via fe80::18c5:3ff:feff:2, eth1, weight 1, 00:00:45
        O>* 2001:db8:ffff::1/128 [110/20] via fe80::18c5:3ff:feff:2, eth1, weight 1, 00:00:45
      hl: {"via fe80::18c5:3ff:feff:2": ok}
```

## What goes wrong and how you see it

```play
zoom: next
say: >-
  Four problems show up again and again with OSPF version 3. First, an Instance ID mismatch: one end of
  the link runs Instance ID 0 and the other runs 10. Each router drops the other's Hellos before
  Init. So the neighbor table stays empty, even though the Area ID and timers match, and a packet capture
  shows the two Instance ID values in the header. Second, a router with only IPv6 addresses and no Router ID set. With no
  IPv4 address on the box, OSPF version 3 won't start until you configure a 32-bit router ID by hand.
  Third, seeing F E 80 next hops in the routing table, instead of global ones. That's normal: next hops come
  from the neighbor's Link-LSA. Fourth, no authentication on link-local peers. The header has no
  authentication, and the protocol runs over automatic F E 80 addresses. So any host on a non-passive
  Ethernet port can form an adjacency. To prevent that, mark host ports passive, and turn on the
  Authentication Trailer, or manual-key IP Security.
mark: [(none), [Instance ID mismatch, "one end runs Instance ID 0, the other Instance ID 10; each drops the other's Hellos before Init"], ~, [Instance ID mismatch, "one end runs Instance ID 0, the other Instance ID 10; each drops the other's Hellos before Init", "neighbor table stays empty, though Area ID and timers match; a capture shows the two Instance ID values in the header"], [No Router ID on an IPv6-only router, "no IPv4 address on the box"], [No Router ID on an IPv6-only router, "no IPv4 address on the box", "OSPFv3 won't start until you configure a 32-bit router-id by hand"], [Expecting global next hops, "via fe80::... instead of 2001:db8:0:2::0 in the routing table"], [Expecting global next hops, "normal: next hops come from the neighbor's Link-LSA (0x0008)", "via fe80::... instead of 2001:db8:0:2::0 in the routing table"], [No authentication on link-local peers, "no authentication in the header; peers use automatic fe80:: addresses", "any host on a non-passive Ethernet port can form an adjacency", "host ports passive, plus the RFC 7166 Authentication Trailer or RFC 4552 IPsec"], [No authentication on link-local peers, "no authentication in the header; peers use automatic fe80:: addresses"], [No authentication on link-local peers, "no authentication in the header; peers use automatic fe80:: addresses", "any host on a non-passive Ethernet port can form an adjacency"], [No authentication on link-local peers, "host ports passive, plus the RFC 7166 Authentication Trailer or RFC 4552 IPsec"]]
```

| Problem | Cause | What you see | Prevent it with |
|---|---|---|---|
| Instance ID mismatch | one end runs Instance ID 0, the other Instance ID 10; each drops the other's Hellos before Init | neighbor table stays empty, though Area ID and timers match; a capture shows the two Instance ID values in the header | |
| No Router ID on an IPv6-only router | no IPv4 address on the box | OSPFv3 won't start until you configure a 32-bit router-id by hand | |
| Expecting global next hops | normal: next hops come from the neighbor's Link-LSA (0x0008) | via fe80::... instead of 2001:db8:0:2::0 in the routing table | |
| No authentication on link-local peers | no authentication in the header; peers use automatic fe80:: addresses | any host on a non-passive Ethernet port can form an adjacency | host ports passive, plus the RFC 7166 Authentication Trailer or RFC 4552 IPsec |

The trailer, described above, holds a key ID, a 64-bit sequence number against replays, and a keyed hash such as HMAC-SHA-256. A router signals it with the AT-bit in the Options of its Hello and Database Description (DD) packets. FRR supports it with `ipv6 ospf6 authentication key-id ... hash-algo ... key ...` or a key chain (FRR `ospf6d` documentation, "Authentication trailer support").

Step through why link-local peering needs host ports passive or authenticated:

```play
show: next
say: >-
  Here's why link-local peering needs host ports to be passive or authenticated. r2's LAN interface runs
  OSPF version 3 and isn't passive, and a laptop on that LAN runs an OSPF daemon. r2 sends its Hellos to
  AllSPFRouters, and the laptop answers. It already has an F E 80 address, as every IPv6 interface does,
  and the header has no password field. So its Hello is accepted, and r2 goes Full with the laptop. Now the
  laptop can flood LSAs, say a better route for someone else's prefix, and pull traffic its way. The fix is
  to make the LAN interface passive, or to turn on the Authentication Trailer. Then r2 sends no Hellos
  there, and ignores the laptop's.
card: [{still: 0}, ~, 1, ~, ~, 2, 3, ~]
mark: [(none), [not passive, rogue], [r2, rogue], rogue, "Full · rogue", rogue, passive, passive interface]
```

```show
title: Any host on a non-passive port can join
text: r2's LAN interface runs OSPFv3 and isn't passive; a laptop on that LAN runs an OSPF daemon.
simplifies: The rogue adjacency is compressed into two steps; the fix shown is making the port passive.
stage:
  nodes:
    r2: {at: [40, 120], label: "r2"}
    sw: {at: [300, 120], kind: switch, label: user LAN}
    rogue: {at: [560, 120], kind: host, label: laptop with OSPF}
  links: [r2-sw, rogue-sw]
start:
  ports: {r2:sw: "not passive"}
simulate:
  - caption: "The laptop already has a fe80:: address, as every IPv6 interface does, and the OSPFv3 header has no password field. Its Hello is accepted."
    send:
      - {path: [r2, sw, rogue], label: "Hello · ff02::5", pdu: {proto: OSPFv3 Hello, Sent by: r2, Dst: ff02::5, Auth: none in header}, tag: [Dst], color: "#1c7ed6"}
      - {path: [rogue, sw, r2], label: "Hello · fe80::bad", pdu: {proto: OSPFv3 Hello, Src: "fe80::bad", Router ID: rogue's choice, Neighbors: r2}, tag: [Src], color: "#c92a2a", at: 1.5}
    ports: {r2:sw: {text: Full · rogue, tone: bad}}
  - caption: The laptop can now flood LSAs, say a better route for someone else's prefix, and pull traffic its way.
    send: [{path: [rogue, sw, r2], label: "fake prefix LSA", pdu: {proto: OSPFv3 LS Update, LSA: Intra-Area-Prefix (forged), Prefix: someone else's, Metric: very low}, tag: [LSA, Metric], color: "#c92a2a"}]
  - caption: With the LAN interface passive (or the RFC 7166 Authentication Trailer on), r2 sends no Hellos there and ignores the laptop's.
    send: [{path: [rogue, sw, r2], label: "Hello · fe80::bad", pdu: {proto: OSPFv3 Hello, Src: "fe80::bad", Router ID: rogue's choice}, tag: [Src], color: "#c92a2a", drop: passive interface}]
    ports: {r2:sw: {text: passive, tone: ok}}
```

## Summary

- OSPFv3 keeps OSPF's flooding, elections, areas and SPF. It takes addresses out of the
  topology LSAs and carries them in LSA types of their own.
- It runs per link, over link-local addresses. Two routers can become Full on a link with no global IPv6 address.
- Every router still needs a 32-bit Router ID. On an IPv6-only router you must set it by hand.
- The common header is 16 bytes and holds an Instance ID. Routers whose Instance IDs differ ignore each other, so
  separate topologies can share one link.
- The top bits of the 16-bit LS Type give the flooding scope: link, area or autonomous system. The U-bit says what to
  do with an unknown type.
- Prefixes travel in the Intra-Area-Prefix-LSA, so a prefix change leaves the Router-LSA alone. A partial calculation is
  then enough, though not every implementation takes that shortcut.
- The Link-LSA stays on its link and supplies the link-local next hop that appears in the routing table.
- Authentication comes from outside the header: IPsec with manual keys, or the Authentication Trailer, which also stops
  replays.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link-local address | An automatic IPv6 address, unique on one link, that OSPFv3 peers and next hops use | Running per link over link-local addresses |
| Unnumbered transit | A link that carries traffic with no global address of its own | Running per link over link-local addresses |
| Interface ID | A number the router picks to name an interface, used where OSPFv2 used addresses | Running per link over link-local addresses |
| Instance ID | An 8-bit header field that separates OSPF topologies on one link | The streamlined 16-byte header and Instance ID |
| Flooding scope | How far an LSA travels: one link, one area or the whole autonomous system | 16-bit LS Types and flooding scope |
| U-bit | The LS Type bit that says how to treat an LSA the router does not recognize | 16-bit LS Types and flooding scope |
| Intra-Area-Prefix-LSA | The LSA that carries an area's own IPv6 prefixes | Decoupling topology from prefixes: Partial Route Calculation |
| Partial Route Calculation (PRC) | Updating only the affected prefix, without rebuilding the SPF tree | Decoupling topology from prefixes: Partial Route Calculation |
| Link-LSA | The LSA that tells a link's routers this router's link-local address and prefixes | The Link-LSA and the next hop |
| Manual keying | The same static Security Association set by hand on every router on the link | Securing OSPFv3: IPsec or the Authentication Trailer |
| Authentication Trailer | A key ID, sequence number and keyed hash added after the OSPFv3 packet | Securing OSPFv3: IPsec or the Authentication Trailer |

## Check your understanding

1. Two OSPFv3 routers share a point-to-point link with global addresses `2001:db8:0:2::0/127` and `::1/127`. Which address appears as the next hop in `r3`'s IPv6 routing table for routes learned from `r2`, and which LSA delivered it?

   <details class="deeper"><summary>Answer</summary>

   `r2`'s `fe80::` link-local address, delivered by `r2`'s link-local **Link-LSA (`0x0008`)**.

   </details>

2. You add a new passive loopback `2001:db8:100::1/64` on an OSPFv3 router. Which LSA increments its sequence number, and which LSA stays untouched?

   <details class="deeper"><summary>Answer</summary>

   Only the **Intra-Area-Prefix-LSA (`0x2009`)** increments its sequence number. The **Router-LSA (`0x2001`)** carries no IPv6 prefixes and stays completely untouched, so neighbors can run a Partial Route Calculation (PRC) instead of a full SPF (FRR does; SR Linux 25.10 runs a full SPF anyway).

   </details>

3. What does the hex prefix `0x00`, `0x20`, or `0x40` in an OSPFv3 LS Type (`0x0008`, `0x2001`, `0x4005`) tell a router?

   <details class="deeper"><summary>Answer</summary>

   It encodes the flooding scope in bits `S2 S1`: `0x00xx` is link-local scope (never leaves the wire), `0x20xx` is area scope, and `0x40xx` is AS-wide scope.

   </details>

4. Why does `r3` (`Instance ID 0`) fail to peer with `r4` (`Instance ID 10`) on the same broadcast segment, even though Area ID and timers match?

   <details class="deeper"><summary>Answer</summary>

   OSPFv3 checks the 8-bit `Instance ID` in every packet header before processing Hellos and drops packets whose Instance ID does not match the interface.

   </details>

## Where you'll see this

- `ospf-ospfv3-link-local`: bringing up multi-area OSPFv3 across SR Linux and FRR, capturing `fe80:: → ff02::5` Hellos, and inspecting Link-LSAs and `fe80::` next hops.
- `ospf-ospfv3-prefix-decoupling`: adding a stub IPv6 prefix and proving that `Router-LSA` (`0x2001`) stays unchanged while `Intra-Area-Prefix-LSA` (`0x2009`) increments.
- `ospf-ospfv3-instance-id`: diagnosing an Instance ID mismatch and seeing how the DR splits a broadcast segment across `Network-LSA` (`0x2002`) and `Intra-Area-Prefix-LSA` (`0x2009`).

## Reference

- R. Coltun, D. Ferguson and J. Moy, ["OSPF for IPv6"](https://www.rfc-editor.org/rfc/rfc2740.html), RFC 2740, December 1999: the first OSPF for IPv6; fundamental mechanisms unchanged, addressing semantics removed from packets and the basic LSAs, new LSAs for addresses and prefixes (Abstract)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2328.html), RFC 2328, 1998: the Network-LSA's Link State ID is the DR's IP interface address (§7.3)
- R. Coltun, D. Ferguson, J. Moy and A. Lindem, ["OSPF for IPv6"](https://www.rfc-editor.org/rfc/rfc5340.html), RFC 5340, July 2008: obsoletes RFC 2740; neighbors once identified by IPv4 address, now always by Router ID; Router IDs, Area IDs and Link State IDs stay 32 bits and are no longer addresses (§2.2); why OSPF runs per link (§2.1), what the Instance ID is for (§2.4), why unknown LSA types are no longer discarded (§2.9), why next-hop addresses stay on the link (§2.8)
- A. Lindem (editor) and others, ["Support of Address Families in OSPFv3"](https://www.rfc-editor.org/rfc/rfc5838.html), RFC 5838, April 2010: IPv4 unicast and other address families, one OSPFv3 instance each, minimizing extensions (Abstract, §1, §1.1)
- [RFC 5340](https://www.rfc-editor.org/rfc/rfc5340.html): differences from OSPFv2 (§2) and from RFC 2740 (§3), Instance ID (§2.4), Hop Limit and encapsulation (Appendix A.1), R-bit and V6-bit (§2.7), Link-LSA purposes and origination, Intra-Area-Prefix-LSA, and the next hop taken from the neighbor's Link-LSA (§4.4.3.8, §4.4.3.9, §4.8.2), common header and Hello format (Appendix A.3.1, A.3.2), Options (Appendix A.2), prefix encoding and PrefixOptions (Appendix A.4.1), LS type encoding (Appendix A.4.2.1), Link-LSA format (Appendix A.4.9), LinkLSASuppression (Appendix C.3).
- [RFC 4594 §3.2](https://www.rfc-editor.org/rfc/rfc4594.html#section-3.2): CS6 for network control traffic such as routing protocols.
- [RFC 5838](https://www.rfc-editor.org/rfc/rfc5838.html): address families in OSPFv3, Instance ID ranges (§2.1) and the AF-bit.
- [FRR `ospf6d/ospf6_area.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospf6d/ospf6_area.c) (`ospf6_area_lsdb_hook_add()`): only Router- and Network-LSA changes schedule SPF; an Intra-Area-Prefix-LSA goes to `ospf6_intra_prefix_lsa_add()` in [`ospf6_intra.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospf6d/ospf6_intra.c).
- Live output from `ospf-ospfv3-link-local` (Dec 2026): Hellos captured on `r3`'s `eth1` and `eth2`, `show ipv6 ospf6 database` and its `detail` views on `r3`, `ip -6 route` on `r3`.
- Live output from `ospf-ospfv3-prefix-decoupling` (SR Linux 25.10.1 `full-spf-runs`, FRR 10.4.1 `SPF algorithm last executed`) across three prefix changes on `r1`.
- [FRR `ospf6d` documentation, "Authentication trailer support"](https://docs.frrouting.org/en/latest/ospf6d.html) and [`ospf6d/ospf6_message.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospf6d/ospf6_message.c): trailer configuration; the Hello's Interface ID is the Linux ifindex.
- [RFC 4552 §3, §7, §13](https://www.rfc-editor.org/rfc/rfc4552.html): ESP required, manual keying because IKE is two-party, no replay protection.
- [RFC 7166](https://www.rfc-editor.org/rfc/rfc7166.html): the OSPFv3 Authentication Trailer. Trailer placement and lengths, the AT-bit, trailer format, 64-bit sequence number, IPv6 source address in the digest, HMAC-SHA-256 required (§2, §2.1–2.3, §4.1, §4.3).
- [RFC 8362](https://www.rfc-editor.org/rfc/rfc8362.html): OSPFv3 Extended LSAs. Extended LSA types and codes, full migration and sparse mode, unknown TLVs ignored (§1, §6).
- A. Lindem, A. Roy and S. Mirtorabi, ["OSPFv2 Multi-Instance Extensions"](https://www.rfc-editor.org/rfc/rfc6549.html), RFC 6549, March 2012: an Instance ID for OSPFv2
