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
3. Receiving routers already know the shortest-path tree to every router, so they can run a lightweight **Partial Route Calculation (PRC)** — updating only the affected IPv6 prefix leaves without rebuilding the SPF tree. RFC 5340 makes this possible; whether an implementation takes the shortcut is up to its code, and the two in these labs differ. In `ospf-ospfv3-prefix-decoupling`, FRR 10.4.1 routers installed a new `/64` without running SPF at all (`ospf6d` hands a changed Intra-Area-Prefix-LSA to `ospf6_intra_prefix_lsa_add()`, which recomputes only that LSA's prefixes), while SR Linux 25.10.1 counted one more `full-spf-runs` in each of its areas for every prefix change. Both end up with the same routes; only the work differs. Some OSPFv2 implementations also do a partial calculation for stub-link changes, but they have to compare the old and new Router-LSA to find out that only a stub link changed.

```mermaid
flowchart LR
  C["Stub IPv6 prefix added<br/>(2001:db8:100::/64)"] --> INP["Intra-Area-Prefix-LSA (0x2009)<br/>Seq +1 -> PRC is enough"]
  C -. "unchanged!" .-> RTR["Router-LSA (0x2001)<br/>Same Seq -> full SPF not needed"]
```

Step through a new loopback on `r1` in OSPFv2 and in OSPFv3:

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
  - caption: The tree of router-to-router paths didn't change, so r2 and r3 can run a Partial Route Calculation, hanging the new prefix off the tree they already have. FRR does exactly that; SR Linux 25.10 runs a full SPF anyway and gets the same routes.
    tables: {"What changes": {set: [[OSPFv3, "0x2009 Intra-Area-Prefix only", "partial (PRC) is enough"]]}}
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
  - text: "Only the Intra-Area-Prefix-LSA changes, so receivers can run a Partial Route Calculation instead of a full SPF"
    correct: true
    why: "The Router-LSA, the road map, is untouched, so routers only need to update one prefix leaf on the tree they already have. FRR takes that shortcut; SR Linux 25.10 measurably runs a full SPF anyway, so the saving depends on the implementation."
  - text: "OSPFv3 waits for the flapping to stop before flooding"
    why: "Throttling exists in both versions. The real saving is the split between topology LSAs and prefix LSAs."
```

## The Link-LSA and the next hop

The Router-LSA says which router is next; it doesn't say which address to send to. OSPFv3 gets
that address from a third LSA that never leaves the wire: the **Link-LSA** (`0x0008`). RFC 5340
§4.4.3.8 gives it three jobs. It tells the other routers on the link this router's link-local
address; it lists the IPv6 prefixes configured on the link; and it carries this router's Options
bits, which the Designated Router (DR) combines (a logical OR over all fully adjacent neighbours)
into the Network-LSA on a broadcast or Non-Broadcast Multi-Access (NBMA) link.

A router originates one Link-LSA per link that has at least two routers on it. Its Link State ID is
the router's Interface ID on that link, and it is flooded only on that link: every router there
stores it, and none passes it on. In the lab, `r2`'s Link-LSA on the `r2`–`r3` link has Link State
ID `0.0.0.3`, `r2`'s Interface ID there, and carries `fe80::182c:3ff:feff:2` and the link's prefix
`2001:db8:0:2::/127`.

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
neighbouring router X across a shared link, the next-hop address is "the link-local interface
address contained in Router X's link-LSA". That is why `r3`'s routes to Area 1 read
`via fe80::182c:3ff:feff:2`. The RFC explains why it goes through an LSA at all: on some link types,
such as NBMA, two routers that need each other as next hop may not be exchanging Hellos. On other
link types the address may instead be taken from the source of the neighbour's Hello, which is the
same link-local address. For a prefix attached to a directly connected Network-LSA there is no next
hop address at all, only the outgoing interface.

**Suppressing it.** On an interface that isn't broadcast or NBMA an operator may set
`LinkLSASuppression` (RFC 5340 Appendix C.3); the router may then not originate a Link-LSA there,
and its neighbour learns the next hop some other way, such as from the Hello. On broadcast and NBMA
links the Link-LSA can't be suppressed, because the DR needs it.

## Securing OSPFv3: IPsec or the Authentication Trailer

OSPFv2 authenticated its packets in its own header. OSPFv3 removed those fields, so authentication
has to come from outside the header. There are two standard ways.

**IPsec (RFC 4552).** The first answer was to let IPv6 do it with IP Security (IPsec): OSPFv3
implementations MUST support the Encapsulating Security Payload (ESP) and may support the
Authentication Header (AH). The catch is keys. OSPFv3 sends multicast Hellos and floods to
`ff02::5`, so one packet must be checked by every router on the link, and Internet Key Exchange
(IKE) only negotiates keys between two parties. RFC 4552 §7 therefore mandates **manual keying**:
the same static Security Association (SA) configured on every router on the link. And because
manual keying can't give full replay protection with the standards of the time, §13 says plainly
that this solution doesn't protect against replayed packets.

**The Authentication Trailer (RFC 7166).** The second answer works without IPsec. The router
appends an **Authentication Trailer** after the OSPFv3 packet (and after the optional Link-Local
Signalling block). The trailer is counted in the IPv6 Payload Length but not in the OSPFv3 Packet
Length field, so a router that checks lengths can tell where the packet ends and the trailer
begins. A router announces it by setting the **AT-bit** in the Options of its Hello and Database
Description packets; for the other packet types, which have no Options field, the neighbour
remembers the setting.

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

Three details make the trailer stronger than OSPFv2's version (RFC 7166 §2.2, §2.3, §4.1). The
**64-bit sequence number** goes up with every packet sent, and a receiver drops any packet whose
number isn't higher than the last one it accepted of the same packet type from that neighbour,
which stops replays; the RFC asks routers to keep it increasing across reboots, for example by
using the high 32 bits as a boot count. The digest also covers the **IPv6 source address**, because
OSPFv3 copies the neighbour's address from its Hello, and an attacker who rewrote it could steal
the next hop. Implementations MUST support HMAC-SHA-256; HMAC-SHA-1 is a SHOULD.

```show
title: The trailer's sequence number stops a replayed Hello
text: Step through r3 accepting r2's authenticated Hellos and rejecting an old one played back.
simplifies: Sequence numbers are shortened to small numbers; real ones are 64-bit, and the check is per packet type and per neighbour.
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

RFC 8362 §6 offers two ways to move. In **full migration** an area originates Extended LSAs and
uses them for SPF. To do that without disruption, the RFC suggests running the Extended LSAs in a
separate OSPFv3 instance with a worse administrative distance, then preferring it once the whole
area has moved and been verified, and finally removing the legacy instance. In **sparse mode** the
routers keep computing SPF from the legacy LSAs and originate Extended LSAs only to carry new
information, which needs no migration at all. Unknown TLVs and sub-TLVs inside an Extended LSA are
ignored (§6.3).

</details>

## Seen in a running lab

Everything above can be checked in `ospf-ospfv3-link-local`. The outputs below come from that lab after its Task 1 (Dec 2026): `r2` is SR Linux 25.10, `r3` and `r4` run FRR 10.4.

**A Hello on the r2–r3 link.** This is `r2`'s Hello as `r3` received it, the packet the header figure above was taken from:

```text
IP6 (class 0xc0, hlim 1, next-header OSPF (89) payload length: 40)
  fe80::182c:3ff:feff:2 > ff02::5: OSPFv3, Hello, length 40
0x0020:                           0301 0028 0aff 0002
0x0030:  0000 0000 cc54 0000 0000 0003 0100 0013
0x0040:  000a 0028 0000 0000 0000 0000 0aff 0003
```

The IPv6 header has a Hop Limit of 1 and Next Header 89, with the link-local source and `ff02::5` as destination, as described at the start of this lesson. Traffic class `0xc0` is the Differentiated Services Code Point (DSCP) value Class Selector 6 (CS6), the class RFC 4594 recommends for routing traffic. After the 16-byte common header, the Hello body:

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

**The link-state database (LSDB), by scope.** `show ipv6 ospf6 database` on `r3` groups LSAs by flooding scope, exactly the S2 S1 bits: an `Area Scoped` table, one `I/F Scoped` table per interface for Link-LSAs, and an `AS Scoped` table (empty here, no external routes):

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

| Prefix | Prefix Options | Metric |
|---|---|---|
| `2001:db8:0:2::/127` | none | 10 |
| `2001:db8:0:2::1/128` | `LA` | 0 |
| `2001:db8:0:3::/64` | none | 10 |
| `2001:db8:ffff::3/128` | `LA` | 0 |

The two `/128` entries with the LA bit are `r3`'s own addresses. `2001:db8:0:3::/64` is the `r3–r4` LAN. With no neighbor there, it is advertised as a plain stub prefix and no Network-LSA exists for it. The prefix encoding shows in the sizes: `r2`'s Inter-Area-Prefix-LSA for a `/128` is 44 bytes and for a `/64` 36 bytes. That is a 20-byte LSA header, 4 bytes holding the metric, 4 for prefix length and options, then 16 or 8 bytes of address.

**The next hop.** `r2`'s Link-LSA on `eth1` gives its link-local address `fe80::182c:3ff:feff:2` and the link's prefix `2001:db8:0:2::/127`. `r3`'s kernel routes to Area 1 all use that address:

```text
2001:db8:1::/64 nhid 23 via fe80::182c:3ff:feff:2 dev eth1 proto ospf metric 20 pref medium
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

   Only the **Intra-Area-Prefix-LSA (`0x2009`)** increments its sequence number. The **Router-LSA (`0x2001`)** carries no IPv6 prefixes and stays completely untouched, so neighbors can run a Partial Route Calculation (PRC) instead of a full SPF (FRR does; SR Linux 25.10 runs a full SPF anyway).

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
- [RFC 4594 §3.2](https://www.rfc-editor.org/rfc/rfc4594#section-3.2): CS6 for network control traffic such as routing protocols.
- [RFC 5838](https://www.rfc-editor.org/rfc/rfc5838): address families in OSPFv3 and the AF-bit.
- [RFC 7166](https://www.rfc-editor.org/rfc/rfc7166): OSPFv3 Authentication Trailer and the AT-bit.
- [RFC 8362](https://www.rfc-editor.org/rfc/rfc8362): OSPFv3 Extended LSAs.
- [FRR `ospf6d/ospf6_area.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospf6d/ospf6_area.c) (`ospf6_area_lsdb_hook_add()`): only Router- and Network-LSA changes schedule SPF; an Intra-Area-Prefix-LSA goes to `ospf6_intra_prefix_lsa_add()` in [`ospf6_intra.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospf6d/ospf6_intra.c).
- Live output from `ospf-ospfv3-link-local` (Dec 2026): Hellos captured on `r3`'s `eth1` and `eth2`, `show ipv6 ospf6 database` and its `detail` views on `r3`, `ip -6 route` on `r3`.
- Live output from `ospf-ospfv3-prefix-decoupling` (SR Linux 25.10.1 `full-spf-runs`, FRR 10.4.1 `SPF algorithm last executed`) across three prefix changes on `r1`.
- [FRR `ospf6d` documentation, "Authentication trailer support"](https://docs.frrouting.org/en/latest/ospf6d.html) and [`ospf6d/ospf6_message.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospf6d/ospf6_message.c): trailer configuration; the Hello's Interface ID is the Linux ifindex.
- [RFC 5340 §4.4.3.8, §4.8.2, Appendix A.4.9, Appendix C.3](https://www.rfc-editor.org/rfc/rfc5340#section-4.4.3.8): Link-LSA purposes, origination, format and LinkLSASuppression; the next hop taken from the neighbour's Link-LSA.
- [RFC 4552 §3, §7, §13](https://www.rfc-editor.org/rfc/rfc4552): ESP required, manual keying because IKE is two-party, no replay protection.
- [RFC 7166 §2, §2.1–2.3, §4.1, §4.3](https://www.rfc-editor.org/rfc/rfc7166#section-4.1): trailer placement and lengths, AT-bit, trailer format, 64-bit sequence number, IPv6 source address in the digest, HMAC-SHA-256 required.
- [RFC 8362 §1, §6](https://www.rfc-editor.org/rfc/rfc8362#section-6): Extended LSA types and codes, full migration and sparse mode, unknown TLVs ignored.
