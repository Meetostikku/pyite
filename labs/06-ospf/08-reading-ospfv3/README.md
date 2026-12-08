# OSPFv3: OSPF redesigned for IPv6

When the Internet Engineering Task Force (IETF) brought Open Shortest Path First (OSPF) to Internet Protocol version 6 (IPv6) in **Request for Comments (RFC) 5340**, they did not just widen the address fields from 32 bits to 128 bits. They fixed two old design tangles from Open Shortest Path First version 2 (OSPFv2): tying adjacencies to global subnets, and burying IP prefixes inside the topology graph. This lesson explains what changed in **OSPFv3**, how its Link-State Advertisements (LSAs) work, and why it scales more cleanly.

## Running per link over link-local addresses

In OSPFv2, two routers on an Ethernet link cannot peer unless their global IPv4 subnets and masks match. In IPv6, every interface can hold multiple global addresses at once — and every IPv6 interface automatically has a **link-local address** in `fe80::/10` that is unique on that single wire.

OSPFv3 takes advantage of that by running **strictly per link** (RFC 5340 §2.1, §2.5):

- Every OSPFv3 packet rides inside IPv6 (`Next Header = 89`, Hop Limit `1`) sourced from the interface's **`fe80::` link-local address**.
- Link-local multicast addresses replace IPv4's `.5` and `.6`: **`ff02::5`** (AllSPFRouters) and **`ff02::6`** (AllDRouters).
- Two routers can form a `Full` adjacency and forward global IPv6 traffic even if the transit link between them has **zero global IPv6 addresses** (unnumbered transit).
- Because IPv6 has no 32-bit IP addresses to borrow, every OSPFv3 router still uses a **32-bit Router ID** (written in dotted-quad form such as `10.255.0.2`), which you must configure explicitly on an IPv6-only router.

What stays the same is most of OSPF: the neighbor and interface state machines, Designated Router (DR) election, flooding, areas, SPF, and the default 10-second Hello and 40-second dead intervals all work as in OSPFv2 (RFC 5340 §2 lists the differences).

Think of a link-local address like an office intercom that works only inside one room: the two routers use the intercom to talk to each other and point next hops across the wire, regardless of what global prefixes change later.

Step through two OSPFv3 routers peering over a link with no global addresses at all:

```show
title: Peering and next hops over link-local addresses
text: "r2 and r3 share an unnumbered transit link; each has only its automatic fe80:: address there."
simplifies: The database exchange before Full is one step; only one prefix behind r2 is shown.
stage:
  nodes:
    r2: {at: [80, 120], label: "RID 10.255.0.2 · fe80::2"}
    r3: {at: [460, 120], label: "RID 10.255.0.3 · fe80::3"}
    lan: {at: [80, 260], kind: switch, label: "2001:db8:1::/64"}
  links: [{r2-r3: no global IP}, r2-lan]
tables:
  "r3: route to 2001:db8:1::/64":
    columns: [field, value]
    rows: []
simulate:
  - caption: r2's Hello is an IPv6 packet with Next Header 89 and Hop Limit 1, source address fe80::2 (link-local) and destination address ff02::5 (AllSPFRouters).
    send: [{from: r2, to: r3, label: "Hello · src fe80::2", pdu: {proto: OSPFv3 Hello, Src: fe80::2, Dst: ff02::5, Next Header: 89, Hop Limit: 1, Router ID: 10.255.0.2}, tag: [Src, Dst], color: "#1c7ed6"}]
  - caption: r3 answers the same way from fe80::3. Neither needs a global address on this link; both are identified by their 32-bit Router IDs.
    send: [{from: r3, to: r2, label: "Hello · src fe80::3", pdu: {proto: OSPFv3 Hello, Src: fe80::3, Dst: ff02::5, Hop Limit: 1, Router ID: 10.255.0.3, Neighbors: 10.255.0.2}, tag: [Src, Neighbors], color: "#1c7ed6"}]
    ports: {r2:r3: {text: Full, tone: ok}, r3:r2: {text: Full, tone: ok}}
  - caption: r2 sends a Link-LSA (0x0008) that only this link sees, announcing fe80::2 as its address here.
    send: [{from: r2, to: r3, label: "Link-LSA · fe80::2", pdu: {proto: OSPFv3 LS Update, LSA: Link-LSA (0x0008), Scope: link-local, Link-local addr: fe80::2}, tag: [LSA, Link-local addr], color: "#2b8a3e"}]
  - caption: When r3 installs r2's LAN prefix, the next hop is r2's link-local address, taken from that Link-LSA. "via fe80::2" in an IPv6 routing table is normal.
    tables: {"r3: route to 2001:db8:1::/64": {set: [[next hop, fe80::2], [egress interface, the r2–r3 link]]}}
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

The 24-bit Options field adds two bits that matter for SPF. The **V6-bit** clear means "don't route IPv6 through me", and the **R-bit** clear means "I'm not a router at all" (a multihomed host taking part in OSPF); SPF won't use such a router for transit traffic. The `E`, `N` and `DC` bits keep their OSPFv2 meanings, and RFC 5838 adds an **AF-bit** for address families.

</details>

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

OSPFv3 shrinks the common packet header from 24 bytes down to **16 bytes** (RFC 5340 Appendix A.3.1). Authentication was removed from the OSPF header itself — delegated to IPv6 IPsec (RFC 4552) or the later **OSPFv3 Authentication Trailer** (RFC 7166) — freeing space for a new 8-bit **Instance ID** field.

```figure
type: header
title: OSPFv3 common header (RFC 5340 Appendix A.3.1), from a Hello sent by r2
fields:
  - {name: Version, bits: 8, value: 3, about: "OSPF version; 2 is OSPFv2"}
  - {name: Type, bits: 8, value: 1, about: "Packet type: 1 Hello, 2 Database Description, 3 Link State Request, 4 Link State Update, 5 Link State Acknowledgment"}
  - {name: Packet Length, short: Length, bits: 16, value: 40, about: "Whole OSPF packet in bytes, including this header"}
  - {name: Router ID, bits: 32, value: "10.255.0.2", about: "The sender's unique 32-bit identity"}
  - {name: Area ID, bits: 32, value: "0.0.0.0", about: "The area this link belongs to"}
  - {name: Checksum, bits: 16, value: "0x8c12", about: "Internet checksum over the packet and an IPv6 pseudo-header"}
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
| Checksum | 16 bits | `0x8c12` | Computed using an IPv6 pseudo-header (like User Datagram Protocol (UDP) and Transmission Control Protocol (TCP)) |
| **Instance ID** | 8 bits | `0` | New! Multiplexes separate OSPF topologies on one physical link |
| Zero | 8 bits | `0` | Reserved |

An **Instance ID** (`0`–`255`, RFC 5340 §2.4) works like a Virtual LAN (VLAN) tag on a Local Area Network (LAN) for OSPF control packets: a router silently drops any OSPFv3 packet whose Instance ID does not match its interface. **RFC 5838 §2.1** assigns Instance ID ranges so one OSPFv3 protocol can carry multiple address families on the same wire:

- **`0`–`31`:** IPv6 unicast (default `0`).
- **`32`–`63`:** IPv6 multicast.
- **`64`–`95`:** IPv4 unicast (default `64` on platforms supporting OSPFv3 address families).
- **`96`–`127`:** IPv4 multicast.

Step through what the Instance ID does on a shared link:

```show
title: Instance ID separates OSPFv3 topologies on one wire
text: Three routers on one LAN. r3 and r4 should peer; the Instance IDs decide who hears whom.
simplifies: Hellos only; one Hello each is shown.
stage:
  nodes:
    sw: {at: [250, 130], kind: switch}
    r2: {at: [40, 30], label: "instance 64 · IPv4 AF"}
    r3: {at: [460, 30], label: instance 0}
    r4: {at: [460, 230], label: instance 10}
  links: [r2-sw, r3-sw, r4-sw]
simulate:
  - caption: r3 sends a Hello with Instance ID 0. r4's interface runs Instance ID 10, so r4 silently drops it before Init, even though area and timers match.
    send: [{path: [r3, sw, r4], label: "Hello · instance 0", pdu: {proto: OSPFv3 Hello, Sent by: r3, Instance ID: 0}, tag: [Instance ID], color: "#1c7ed6", drop: "instance 0 ≠ 10"}]
  - caption: r4's Hello with Instance ID 10 is dropped by r3 the same way. Their neighbor tables stay empty.
    send: [{path: [r4, sw, r3], label: "Hello · instance 10", pdu: {proto: OSPFv3 Hello, Sent by: r4, Instance ID: 10}, tag: [Instance ID], color: "#1c7ed6", drop: "instance 10 ≠ 0"}]
    ports: {r3:sw: {text: no neighbor, tone: bad}, r4:sw: {text: no neighbor, tone: bad}}
  - caption: r2 runs Instance ID 64, the range RFC 5838 sets aside for IPv4 unicast. Its Hellos are ignored by r3 and r4 on purpose. Instances let separate topologies or address families share one wire without mixing.
    send: [{path: [r2, sw, r3], label: "Hello · instance 64", pdu: {proto: OSPFv3 Hello, Sent by: r2, Instance ID: 64 (IPv4 unicast AF)}, tag: [Instance ID], color: "#1c7ed6", drop: "other instance"}]
  - caption: Set r4 to Instance ID 0 and its Hellos match r3's. The two become neighbors.
    send: [{path: [r4, sw, r3], label: "Hello · instance 0", pdu: {proto: OSPFv3 Hello, Sent by: r4, Instance ID: 0}, tag: [Instance ID], new: [Instance ID], color: "#1c7ed6"}]
    ports: {r3:sw: {text: 2-Way · r4, tone: ok}, r4:sw: {text: 2-Way · r3, tone: ok}}
```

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

## 16-bit LS Types and flooding scope

In OSPFv2, a router had to recognize an LSA's 8-bit type just to know how far to flood it. OSPFv3 expands **LS Type** to **16 bits** (`[U][S2][S1][13-bit Function Code]`, RFC 5340 Appendix A.4.2.1), encoding flooding rules directly in the top three bits:

- **`U`-bit (Unknown handling):** `0` = treat an unknown LSA as link-local only; `1` = store and flood it anyway according to `S2/S1`.
- **`S2 S1` (Flooding Scope):**
  - `00` (`0x00xx`) — **Link-local scope:** never leaves the single link.
  - `01` (`0x20xx`) — **Area scope:** floods throughout one area.
  - `10` (`0x40xx`) — **Autonomous System (AS) scope:** floods across all normal areas.
  - `11` (`0x60xx`) — reserved.

Here are the core OSPFv3 LSAs and how they map to OSPFv2:

| OSPFv3 LS Type | Hex | Scope | Plain-English job | OSPFv2 equivalent |
|---|---|---|---|---|
| **Link-LSA** | `0x0008` | Link-local | Advertises this router's `fe80::` next-hop address and link prefixes to neighbors on the wire | *(New in OSPFv3)* |
| **Router-LSA** | `0x2001` | Area | Describes **only** router-to-router links (neighbor Router ID + interface IDs) — **zero IPv6 prefixes** | Type 1 Router-LSA (links only) |
| **Network-LSA** | `0x2002` | Area | Originated by Designated Router (DR); lists attached Router IDs — **zero IPv6 prefixes** | Type 2 Network-LSA (routers only) |
| **Inter-Area-Prefix-LSA** | `0x2003` | Area | Originated by Area Border Router (ABR) for IPv6 prefixes in other areas | Type 3 Summary-LSA |
| **Inter-Area-Router-LSA** | `0x2004` | Area | Originated by ABR to locate an Autonomous System Boundary Router (ASBR) | Type 4 ASBR-Summary |
| **AS-External-LSA** | `0x4005` | AS-wide | Originated by ASBR for external IPv6 prefixes | Type 5 AS-External |
| **NSSA-LSA** | `0x2007` | Area | Originated by an ASBR inside a Not-So-Stubby Area (NSSA) | Type 7 NSSA-External |
| **Intra-Area-Prefix-LSA** | `0x2009` | Area | Carries all intra-area IPv6 prefixes, attached to a Router-LSA or a DR's Network-LSA | *(Split out from Types 1 & 2)* |

Step through three LSAs with three different flooding scopes:

```show
title: The LS Type's top bits say how far an LSA floods
text: r1 is in Area 1, r2 is the ABR, r3 is in Area 0 and r4 is an ASBR in Area 0.
simplifies: One LSA of each scope; the ABR's own Inter-Area-Prefix-LSAs are left out.
stage:
  nodes:
    r1: {at: [40, 130], label: Area 1}
    r2: {at: [300, 130], label: "ABR 1–0"}
    r3: {at: [560, 130], label: Area 0}
    r4: {at: [820, 130], label: "ASBR · Area 0"}
  links: [{r1-r2: area 1}, {r2-r3: area 0}, {r3-r4: area 0}]
simulate:
  - caption: r3's Link-LSA, type 0x0008, has scope bits 00, link-local. It reaches r4 on that one link and goes no further.
    send: [{from: r3, to: r4, label: "0x0008 Link-LSA", pdu: {proto: OSPFv3 LS Update, LSA: Link-LSA, LS Type: "0x0008", Scope bits: 00 link-local}, tag: [LS Type, Scope bits], color: "#1c7ed6"}]
    ports: {r4:r3: {text: link-local only, tone: muted}}
  - caption: r3's Router-LSA, type 0x2001, has scope bits 01, area. It floods through Area 0 but r2 keeps it out of Area 1.
    send: [{path: [r3, r2], label: "0x2001 Router-LSA", pdu: {proto: OSPFv3 LS Update, LSA: Router-LSA, LS Type: "0x2001", Scope bits: 01 area}, tag: [LS Type, Scope bits], color: "#1c7ed6"}, {from: r3, to: r4, label: "0x2001 Router-LSA", color: "#1c7ed6"}]
    ports: {r4:r3: null, r2:r1: {text: area 0 only, tone: muted}}
  - caption: r4's AS-External-LSA, type 0x4005, has scope bits 10, AS-wide. It floods through every normal area, Area 1 included.
    send: [{path: [r4, r3, r2, r1], label: "0x4005 AS-External", pdu: {proto: OSPFv3 LS Update, LSA: AS-External-LSA, LS Type: "0x4005", Scope bits: 10 AS}, tag: [LS Type, Scope bits], color: "#2b8a3e"}]
    ports: {r2:r1: null}
  - caption: Because the scope is in the type itself, a router can flood even an LSA type it doesn't understand the right distance, if the U-bit asks it to.
```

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

Think of a road map versus a phone book. In OSPFv2, every stub subnet sits inside the Type 1 Router-LSA — so when one customer loopback or access subnet flaps, the router rebuilds its Router-LSA, floods it across the area, and forces every router to re-run a **full Dijkstra Shortest Path First (SPF)** tree calculation even though not a single router-to-router cable moved.

In OSPFv3, the **road map** (`Router-LSA` + `Network-LSA`) is completely separate from the **phone book** (`Intra-Area-Prefix-LSA`). When a stub IPv6 prefix is added or withdrawn:

1. Only the `Intra-Area-Prefix-LSA` (`0x2009`) increments its sequence number and floods.
2. The `Router-LSA` (`0x2001`) stays **completely untouched** (same sequence number, same checksum, age keeps ticking).
3. Receiving routers already know the shortest-path tree to every router, so they can run a lightweight **Partial Route Calculation (PRC)** — updating only the affected IPv6 prefix leaves without rebuilding the SPF tree. RFC 5340 makes this possible; how much work an implementation actually saves is up to its code. Some OSPFv2 implementations also do a partial calculation for stub-link changes, but they have to compare the old and new Router-LSA to find out that only a stub link changed.

```mermaid
flowchart LR
  C["Stub IPv6 prefix added<br/>(2001:db8:100::/64)"] --> INP["Intra-Area-Prefix-LSA (0x2009)<br/>Seq +1 -> lightweight PRC"]
  C -. "unchanged!" .-> RTR["Router-LSA (0x2001)<br/>Same Seq -> no full SPF"]
```

Step through a new loopback on `r1` in OSPFv2 and in OSPFv3:

```show
title: A new prefix, a full SPF in OSPFv2, a partial one in OSPFv3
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
    columns: [protocol, LSA re-flooded, receivers run]
    rows: []
simulate:
  - caption: In OSPFv2, the loopback is a stub link inside r1's Router-LSA, so r1 re-floods its Router-LSA and every router rebuilds its whole shortest-path tree.
    send: [{path: [r1, r2, r3], label: "v2 Router-LSA seq+1", pdu: {proto: OSPFv2 LS Update, LSA: Router-LSA of r1, Change: new stub link, Receivers run: full SPF}, tag: [Change, Receivers run], color: "#c92a2a"}]
    tables: {"What changes": {set: [[OSPFv2, "Type 1 Router-LSA", full SPF]]}}
  - caption: In OSPFv3, r1's Router-LSA (0x2001) holds no prefixes, so it stays exactly as it was, same sequence number and checksum.
    ports: {r1:r2: {text: 0x2001 unchanged, tone: ok}}
  - caption: Only r1's Intra-Area-Prefix-LSA (0x2009) gets a new sequence number and floods.
    send: [{path: [r1, r2, r3], label: "0x2009 seq+1", pdu: {proto: OSPFv3 LS Update, LSA: Intra-Area-Prefix (0x2009), Change: "+2001:db8:100::/64", Receivers run: partial (PRC)}, tag: [Change, Receivers run], color: "#2b8a3e"}]
  - caption: The tree of router-to-router paths didn't change, so r2 and r3 run a Partial Route Calculation, hanging the new prefix off the tree they already have.
    tables: {"What changes": {set: [[OSPFv3, "0x2009 Intra-Area-Prefix only", partial (PRC)]]}}
```

On a broadcast LAN, the DR similarly splits its job in two: it originates a prefix-free **Network-LSA (`0x2002`)** listing the attached routers, and a matching **Intra-Area-Prefix-LSA (`0x2009`)** (built by combining the prefixes reported in each attached router's Link-LSA) carrying the LAN's `/64` prefix.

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
  - text: "Only the Intra-Area-Prefix-LSA changes, so receivers run a Partial Route Calculation instead of a full SPF"
    correct: true
    why: "The Router-LSA, the road map, is untouched, so routers just update one prefix leaf on the tree they already have."
  - text: "OSPFv3 waits for the flapping to stop before flooding"
    why: "Throttling exists in both versions. The real saving is the split between topology LSAs and prefix LSAs."
```

## What goes wrong and how you see it

- **Instance ID mismatch:** One end of a link runs `Instance ID 0` while the other runs `Instance ID 10`. Both routers silently drop each other's Hellos before `Init`, leaving an empty neighbor table even though both use the same Area ID and timers. Packet captures show the disagreeing `Instance ID` in the 16-byte header.
- **Missing explicit Router ID on IPv6-only routers:** Without any IPv4 addresses on the box, OSPFv3 refuses to start until a 32-bit `router-id` is configured manually.
- **Expecting global next hops in the routing table:** Seeing `via fe80::...` instead of `2001:db8:0:2::0` in an IPv6 routing table is normal and expected in OSPFv3 — next hops come from the neighbor's `Link-LSA` (`0x0008`).
- **Missing authentication on link-local peers:** Because OSPFv3 dropped header authentication and runs over automatic `fe80::` addresses, any host on a non-passive Ethernet port can form an adjacency unless host ports are marked passive and RFC 7166 Authentication Trailer or RFC 4552 IPsec is enabled. The trailer is a block appended after the OSPFv3 packet, holding a key ID, a 64-bit sequence number against replays, and a keyed hash such as HMAC-SHA-256 (Hash-based Message Authentication Code); a router signals it with the AT-bit in the Options of Hello and Database Description (DD) packets. FRR supports it with `ipv6 ospf6 authentication key-id ... hash-algo ... key ...` or a key chain (FRR `ospf6d` documentation, "Authentication trailer support").

Step through why link-local peering needs host ports passive or authenticated:

```show
title: Any host on a non-passive port can join
text: r2's LAN interface runs OSPFv3 and isn't passive; a laptop on that LAN runs an OSPF daemon.
simplifies: The rogue adjacency is compressed into two steps; the fix shown is making the port passive.
stage:
  nodes:
    r2: {at: [40, 120], label: "r2 · not passive"}
    sw: {at: [300, 120], kind: switch, label: user LAN}
    rogue: {at: [560, 120], kind: host, label: laptop with OSPF}
  links: [r2-sw, rogue-sw]
simulate:
  - caption: "The laptop already has a fe80:: address, as every IPv6 interface does, and the OSPFv3 header has no password field. Its Hello is accepted."
    send:
      - {path: [r2, sw, rogue], label: "Hello · ff02::5", pdu: {proto: OSPFv3 Hello, Sent by: r2, Dst: ff02::5, Auth: none in header}, tag: [Dst], color: "#1c7ed6"}
      - {path: [rogue, sw, r2], label: "Hello · fe80::bad", pdu: {proto: OSPFv3 Hello, Src: "fe80::bad", Router ID: rogue's choice, Neighbors: r2}, tag: [Src], color: "#c92a2a", at: 0.5}
    ports: {r2:sw: {text: Full · rogue, tone: bad}}
  - caption: The laptop can now flood LSAs, say a better route for someone else's prefix, and pull traffic its way.
    send: [{path: [rogue, sw, r2], label: "fake prefix LSA", pdu: {proto: OSPFv3 LS Update, LSA: Intra-Area-Prefix (forged), Prefix: someone else's, Metric: very low}, tag: [LSA, Metric], color: "#c92a2a"}]
  - caption: With the LAN interface passive (or the RFC 7166 Authentication Trailer on), r2 sends no Hellos there and ignores the laptop's.
    send: [{path: [rogue, sw, r2], label: "Hello · fe80::bad", pdu: {proto: OSPFv3 Hello, Src: "fe80::bad", Router ID: rogue's choice}, tag: [Src], color: "#c92a2a", drop: passive interface}]
    ports: {r2:sw: {text: passive, tone: ok}}
```

## Check your understanding

1. Two OSPFv3 routers share a point-to-point link with global addresses `2001:db8:0:2::0/127` and `::1/127`. Which address appears as the next hop in `r3`'s IPv6 routing table for routes learned from `r2`, and which LSA delivered it?

   <details class="deeper"><summary>Answer</summary>

   `r2`'s `fe80::` link-local address, delivered by `r2`'s link-local **Link-LSA (`0x0008`)**.

   </details>

2. You add a new passive loopback `2001:db8:100::1/64` on an OSPFv3 router. Which LSA increments its sequence number, and which LSA stays untouched?

   <details class="deeper"><summary>Answer</summary>

   Only the **Intra-Area-Prefix-LSA (`0x2009`)** increments its sequence number. The **Router-LSA (`0x2001`)** carries no IPv6 prefixes and stays completely untouched, letting neighbors run Partial Route Calculation (PRC) instead of full SPF.

   </details>

3. What does the hex prefix `0x00`, `0x20`, or `0x40` in an OSPFv3 LS Type (`0x0008`, `0x2001`, `0x4005`) tell a router?

   <details class="deeper"><summary>Answer</summary>

   It encodes the flooding scope in bits `S2 S1`: `0x00xx` is link-local scope (never leaves the wire), `0x20xx` is area scope, and `0x40xx` is AS-wide scope.

   </details>

4. Why does `r3` (`Instance ID 0`) fail to peer with `r4` (`Instance ID 10`) on the same broadcast segment, even though Area ID and timers match?

   <details class="deeper"><summary>Answer</summary>

   OSPFv3 checks the 8-bit `Instance ID` in every packet header before processing Hellos and silently drops packets whose Instance ID does not match the interface.

   </details>

## Where you'll see this

- `ospf-ospfv3-link-local`: bringing up multi-area OSPFv3 across SR Linux and FRR, capturing `fe80:: → ff02::5` Hellos, and inspecting Link-LSAs and `fe80::` next hops.
- `ospf-ospfv3-prefix-decoupling`: adding a stub IPv6 prefix and proving that `Router-LSA` (`0x2001`) stays unchanged while `Intra-Area-Prefix-LSA` (`0x2009`) increments.
- `ospf-ospfv3-instance-id`: diagnosing an Instance ID mismatch and seeing how the DR splits a broadcast segment across `Network-LSA` (`0x2002`) and `Intra-Area-Prefix-LSA` (`0x2009`).

## Reference

- [RFC 5340](https://www.rfc-editor.org/rfc/rfc5340): differences from OSPFv2 (§2), Link-LSA, Intra-Area-Prefix-LSA and next hops (§4.4.3.8, §4.4.3.9, §4.8.2), Hello format (Appendix A.3.2), Options (Appendix A.2), prefix encoding and PrefixOptions (Appendix A.4.1), LS type encoding (Appendix A.4.2.1).
- [RFC 5838](https://www.rfc-editor.org/rfc/rfc5838): address families in OSPFv3 and the AF-bit.
- [RFC 7166](https://www.rfc-editor.org/rfc/rfc7166): OSPFv3 Authentication Trailer and the AT-bit.
- [RFC 8362](https://www.rfc-editor.org/rfc/rfc8362): OSPFv3 Extended LSAs.
- [FRR `ospf6d` documentation, "Authentication trailer support"](https://docs.frrouting.org/en/latest/ospf6d.html) and [`ospf6d/ospf6_message.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospf6d/ospf6_message.c): trailer configuration; the Hello's Interface ID is the Linux ifindex.
