# SRv6 L3VPN, BGP Prefix-SID, and service decapsulation

Earlier labs steered packets across an Internet Protocol (IP) version 6 core using `End` and `End.X` Segment Identifiers (SIDs) and host-side tunnels. In a real service provider network, the biggest reason carriers adopt Segment Routing over IPv6 (SRv6) is **Layer 3 Virtual Private Networks (L3VPNs)**: carrying isolated customer IPv4 and IPv6 routing tables across a shared backbone without running Multiprotocol Label Switching (MPLS) anywhere in the core.

## Two MPLS labels collapsed into one IPv6 address

In an MPLS L3VPN, every customer packet crossing the provider core carries a **two-label stack**:

- an **outer transport label** (from Label Distribution Protocol, LDP, or Segment Routing over MPLS, SR-MPLS) that tells core Provider (`P`) routers how to reach the egress Provider Edge (`PE`) router;
- an **inner Virtual Private Network (VPN) label** (from Multiprotocol Border Gateway Protocol, MP-BGP) that tells the egress PE which customer Virtual Routing and Forwarding (VRF) table to look the inner packet up in.

SRv6 collapses both jobs into **one 128-bit IPv6 address** (Request for Comments, RFC 9252 §1):

```mermaid
block-beta
  columns 3
  M1["MPLS L3VPN (8 B):"]:1 M2["Transport Label (20 b) + VPN Label (20 b)"]:1 M3["Customer IP Packet"]:1
  S1["SRv6 L3VPN (40 B):"]:1 S2["Outer IPv6 dst = fc00:0:3:1:: (Locator + VRF Func)"]:1 S3["Customer IP Packet"]:1
```

The top 48 bits (`fc00:0:3::/48`) are `pe2`'s **Locator**, advertised in Intermediate System to Intermediate System (IS-IS). The core router `p1` runs **no MPLS, no LDP, no IPv4, and no BGP** — it simply forwards the outer IPv6 packet toward `fc00:0:3::/48` using its plain IPv6 Forwarding Information Base (FIB). The next 16 bits (`:1::`) are `pe2`'s **Service Function**, which replaces the MPLS VPN label and tells `pe2` exactly which customer VRF table to consult.

Because a best-effort L3VPN path needs only one SID — the egress PE's service SID — the ingress PE uses **reduced encapsulation (`H.Encaps.Red`, RFC 8986 §5.2)** and inserts **no Segment Routing Header (SRH) at all**. On the wire between `pe1` and `pe2`, every customer packet is a bare 40-byte IPv6 header (`Next Header = 4` for IPv4-in-IPv6 or `41` for IPv6-in-IPv6, RFC 2473) wrapping the customer's packet.

| Property | MPLS L3VPN | SRv6 L3VPN |
|---|---|---|
| Reach the egress PE | Outer transport label (LDP / SR-MPLS) | Locator prefix (`fc00:0:3::/48`) in IS-IS |
| Identify the customer VRF | Inner VPN label (20 bits) | Service Function (`:1::`, 16 bits) in the SID |
| Core router requirements | MPLS forwarding plane + Label Forwarding Information Base (LFIB) | Plain Internet Protocol (IP) v6 forwarding only |
| Overhead (shortest path) | 8 bytes (two 4-byte labels) | 40 bytes (one IPv6 header, zero SRH) |
| Traffic engineering | Push extra MPLS labels | Add an SRH (or pack micro-SIDs in the address) |

Step through the same customer packet in an MPLS L3VPN and in an SRv6 L3VPN.

```show
title: Two labels, or one address
text: Step through cust-a's IPv4 packet crossing the core both ways.
simplifies: The MPLS labels are example values. In the SRv6 case pe2's End.DT4 SID for cust-a is fc00:0:3:1::, sent with H.Encaps.Red and no SRH.
stage:
  nodes:
    ca1: {at: [40, 60], kind: host, label: cust-a}
    cb1: {at: [40, 220], kind: host, label: cust-b}
    pe1: {at: [220, 140], label: "fc00:0:1::/48"}
    p1: {at: [420, 140], label: IPv6 only}
    pe2: {at: [620, 140], label: "fc00:0:3::/48"}
    ca2: {at: [800, 60], kind: host, label: cust-a}
    cb2: {at: [800, 220], kind: host, label: cust-b}
  links: [ca1-pe1, cb1-pe1, pe1-p1, p1-pe2, pe2-ca2, pe2-cb2]
simulate:
  - caption: MPLS. pe1 pushes a transport label to reach pe2 and a VPN label that names cust-a's VRF. p1 needs MPLS and an LFIB.
    send:
      - path: [ca1, pe1, p1, pe2]
        label: "2 labels + IPv4"
        color: "#e8590c"
        pdu: {proto: MPLS + IPv4, Transport label: 16003, VPN label: 24001, Inner: "192.168.1.10 > 192.168.2.10", Overhead: 8 bytes}
        tag: [Transport label, VPN label]
  - caption: SRv6. pe1 wraps the packet in one outer IPv6 header whose destination is pe2's service SID. p1 just routes on fc00:0:3::/48.
    send:
      - path: [ca1, pe1, p1, pe2]
        label: "dst fc00:0:3:1::"
        color: "#2b8a3e"
        pdu: {proto: IPv6 + IPv4, Outer Dst: "fc00:0:3:1::", Next Header: 4 (IPv4), SRH: none, Inner: "192.168.1.10 > 192.168.2.10", Overhead: 40 bytes}
        tag: [Outer Dst, Next Header]
  - caption: pe2 matches its own SID, runs End.DT4, strips the outer header and looks the packet up in cust-a's VRF.
    send: [{path: [pe2, ca2], label: "IPv4", color: "#e8590c", pdu: {proto: IPv4, Src: "192.168.1.10", Dst: "192.168.2.10"}}]
```

```quiz
question: "In fc00:0:3:1::, which part replaces the MPLS VPN label?"
choices:
  - text: "The function, :1, which tells pe2 which customer VRF to look in"
    correct: true
    why: "The locator gets the packet to pe2 (the transport label's job); the function picks the VRF (the VPN label's job)."
  - text: "The locator, fc00:0:3::/48"
    why: "The locator replaces the transport label: it reaches pe2."
  - text: "Nothing; SRv6 still carries a VPN label"
    why: "SRv6 L3VPN carries no MPLS labels at all."
```

```quiz
question: "Why does a best-effort SRv6 L3VPN packet carry no SRH?"
choices:
  - text: "It needs only one SID, pe2's service SID, which fits in the outer destination address (H.Encaps.Red)"
    correct: true
    why: "An SRH holds a list; with one segment the destination address is enough, so the overhead is 40 bytes."
  - text: "Because p1 can't process an SRH"
    why: "p1 never reads an SRH anyway; the reason is that there's nothing to list."
  - text: "Because VPN traffic can't use an SRH"
    why: "Traffic-engineered VPN traffic does add an SRH (or micro-SIDs)."
```

## MP-BGP over IPv6: VPNv4 and VPNv6

Even though `pe1` and `pe2` connect across an IPv6-only core over their IPv6 loopbacks (`2001:db8:ffff::1` ↔ `2001:db8:ffff::3`), a single Transmission Control Protocol (TCP) port 179 session carries **both** IPv4 VPN (`VPNv4`, Address Family Identifier 1 / Subsequent Address Family Identifier 128) and IPv6 VPN (`VPNv6`, AFI 2 / SAFI 128) routes. MP-BGP (RFC 4760) separates the transport session from the Network Layer Reachability Information (NLRI) carried inside `MP_REACH_NLRI` updates, and RFC 8950 (Extended Next Hop) lets IPv4 routes carry an IPv6 next hop directly.

Two classic L3VPN identifiers remain unchanged from MPLS:

- **Route Distinguisher (RD):** an 8-byte value (such as `10.255.0.3:100`) prepended to each customer prefix so two customers using overlapping private space (`192.168.1.0/24`) stay distinct in BGP.
- **Route Target (RT):** an 8-byte BGP extended community (such as `65000:100`) attached to exported routes. Each VRF imports routes whose RT matches its import policy, keeping customers isolated or building hub-and-spoke and extranet topologies.

Step through two customers using the same private prefix, kept apart by RD and RT.

```show
title: Overlapping prefixes, one BGP session
text: Step through pe2 advertising 192.168.2.0/24 for two customers and pe1 importing each into the right VRF.
simplifies: The session is pe1–pe2 iBGP over IPv6 loopbacks, drawn along the core. The RDs, RTs and SIDs for cust-b are example values.
stage:
  nodes:
    ca1: {at: [40, 60], kind: host, label: cust-a}
    cb1: {at: [40, 220], kind: host, label: cust-b}
    pe1: {at: [220, 140], label: "fc00:0:1::/48"}
    p1: {at: [420, 140], label: IPv6 only}
    pe2: {at: [620, 140], label: "fc00:0:3::/48"}
    ca2: {at: [800, 60], kind: host, label: cust-a}
    cb2: {at: [800, 220], kind: host, label: cust-b}
  links: [ca1-pe1, cb1-pe1, pe1-p1, p1-pe2, pe2-ca2, pe2-cb2]
tables:
  "pe1: VRF tables":
    columns: [VRF, prefix, via SID]
    rows: []
simulate:
  - caption: pe2 sends two VPNv4 routes for 192.168.2.0/24 on one TCP session. Different RDs keep them distinct in BGP.
    send:
      - path: [pe2, p1, pe1]
        label: "UPDATE VPNv4 x2"
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE (VPNv4), "Route 1": "10.255.0.3:100:192.168.2.0/24", "RT 1": "65000:100", "Route 2": "10.255.0.3:200:192.168.2.0/24", "RT 2": "65000:200", Next hop: "2001:db8:ffff::3"}
        tag: [Route 1, Route 2]
  - caption: pe1's cust-a VRF imports RT 65000:100, and cust-b imports 65000:200. Each customer gets only its own route.
    tables: {"pe1: VRF tables": {set: [[cust-a, "192.168.2.0/24", "fc00:0:3:1::"], [cust-b, "192.168.2.0/24", "fc00:0:3:2::"]]}}
  - caption: Traffic from each customer is sent to a different service SID, so pe2 drops each packet into the right VRF.
    send:
      - {path: [ca1, pe1, p1, pe2, ca2], label: "cust-a", color: "#2b8a3e"}
      - {path: [cb1, pe1, p1, pe2, cb2], label: "cust-b", color: "#e8590c"}
```

```quiz
question: "Two customers both use 192.168.2.0/24. What keeps their routes distinct inside BGP?"
choices:
  - text: "The Route Distinguisher prepended to each prefix"
    correct: true
    why: "The RD makes 10.255.0.3:100:192.168.2.0/24 and 10.255.0.3:200:192.168.2.0/24 different NLRI."
  - text: "The Route Target"
    why: "RTs decide which VRF imports a route; the RD is what makes overlapping prefixes unique in BGP."
  - text: "Separate BGP sessions per customer"
    why: "One session carries every VRF's VPNv4 and VPNv6 routes."
```

## How BGP advertises service SIDs (RFC 9252)

To attach an SRv6 service SID to a VPNv4 or VPNv6 route, RFC 9252 §3 uses the **BGP Prefix-SID Attribute (Path Attribute Type 40, RFC 8669)**. Inside it sits a nested hierarchy of Type-Length-Value (TLV) records:

```mermaid
flowchart TD
  A["BGP Prefix-SID Attribute (Type 40)"] --> B["SRv6 L3 Service TLV (Type 5)"]
  B --> C["SRv6 SID Information Sub-TLV (Type 1)<br/>128-bit SID · Endpoint Behavior · Flags"]
  C --> D["SRv6 SID Structure Sub-Sub-TLV (Type 1)<br/>LBL · LNL · FL · AL · TPOS-L · TPOS-O"]
```

```figure
type: header
title: SRv6 L3 Service TLV, Type 5, inside the BGP Prefix-SID attribute (Type 40)
note: "Layout from RFC 9252 §2."
fields:
  - {name: Type, bits: 8, value: 5, highlight: true, about: "5 means SRv6 L3 Service"}
  - {name: Length, bits: 16, about: "Length of the rest of the TLV in bytes"}
  - {name: Reserved, bits: 8, about: "Sent as 0, ignored on receipt"}
  - {name: Sub-TLVs, bits: var, about: "One or more SRv6 SID Information sub-TLVs"}
```

```figure
type: header
title: SRv6 SID Information sub-TLV, Type 1, for pe2's service SID
note: "Layout from RFC 9252 §3.1."
fields:
  - {name: Type, bits: 8, value: 1, about: "1 means SRv6 SID Information"}
  - {name: Length, bits: 16, about: "Length of the rest of the sub-TLV in bytes"}
  - {name: Reserved 1, bits: 8, about: "Sent as 0, ignored on receipt"}
  - {name: SRv6 SID Value, bits: 128, value: "fc00:0:3:1::", highlight: true, about: "The 128-bit service SID"}
  - {name: SID Flags, bits: 8, about: "Unused; sent as 0"}
  - {name: Endpoint Behavior, bits: 16, about: "Which behavior the SID runs, such as End.DT4 or End.DT6"}
  - {name: Reserved 2, bits: 8, about: "Sent as 0, ignored on receipt"}
  - {name: Sub-Sub-TLVs, bits: var, about: "Optional, such as the SID Structure"}
```

```figure
type: header
title: SRv6 SID Structure sub-sub-TLV, Type 1
note: "Layout from RFC 9252 §3.2.1."
fields:
  - {name: Type, bits: 8, value: 1, about: "1 means SRv6 SID Structure"}
  - {name: Length, bits: 16, value: 6, about: "Length of the rest in bytes"}
  - {name: Locator Block Length, short: LBL, bits: 8, about: "Bits in the Locator Block"}
  - {name: Locator Node Length, short: LNL, bits: 8, about: "Bits in the Locator Node"}
  - {name: Function Length, short: FL, bits: 8, about: "Bits in the Function"}
  - {name: Argument Length, short: AL, bits: 8, about: "Bits in the Argument"}
  - {name: Transposition Length, short: TPOS-L, bits: 8, about: "Bits of the SID moved into the BGP label field"}
  - {name: Transposition Offset, short: TPOS-O, bits: 8, about: "Bit position where the moved bits start"}
```

Each layer carries specific facts:

- **SRv6 L3 Service TLV (Type 5):** marks the SID as belonging to an L3 overlay service (VPNv4, VPNv6, or global IPv4/IPv6).
- **SRv6 SID Information Sub-TLV (Type 1):** carries the 128-bit SID value and the 16-bit **Endpoint Behavior** codepoint (from the IANA SRv6 Endpoint Behaviors registry, e.g., `End.DT4`, `End.DT6`, `End.DT46`, or `End.DX4`).
- **SRv6 SID Structure Sub-Sub-TLV (Type 1):** carries the bit lengths — Locator Block Length (`LBL`), Locator Node Length (`LNL`), Function Length (`FL`), Argument Length (`AL`) — plus two fields used by **Transposition**: Transposition Length (`TPOS-L`) and Transposition Offset (`TPOS-O`).

### Why Transposition exists (RFC 9252 §4)

RFC 9252 §4 starts from a simple observation: with per-VRF SIDs (`End.DT4`, `End.DT6`) every prefix of one VRF already shares one SID, so those routes pack well. The problem is services that need a different SID per route, such as its own example, Ethernet VPN Virtual Private Wire Service (EVPN VPWS) with one `End.DX2` SID per pseudowire, or per-Customer Edge `End.DX4` SIDs. The scenario below shows the same arithmetic with many distinct SIDs on one PE.

BGP packs multiple prefixes into one `UPDATE` message only when they share identical path attributes. If `pe2` hosts 500 customer VRFs and puts each VRF's unique 128-bit service SID straight into Path Attribute 40, then routes from different VRFs have different path attributes and can never be packed together — multiplying BGP `UPDATE` count by the number of VRFs.

**Transposition** (RFC 9252 §4) solves this neatly:

1. In the Prefix-SID attribute, `pe2` advertises only the shared **Locator** (`fc00:0:3::`, with the Function bits zeroed) and sets `TPOS-L = 16`, `TPOS-O = 48`.
2. `pe2` places each VRF's 16-bit **Function** (`0x0001`, `0x0002`, …) into the existing 20-bit **MPLS Label** field that already exists inside every VPNv4/VPNv6 NLRI entry.
3. Because every VRF now shares the exact same Path Attribute 40, BGP packs routes from different VRFs into shared `UPDATE` messages. On receipt, `pe1` reads `TPOS-O` and `TPOS-L`, extracts the 16-bit Function from the NLRI label field, and splices it back into `fc00:0:3::` at bit offset 48 to reconstruct `fc00:0:3:1::`.

Step through transposition: how 500 VRFs' routes can share one set of path attributes.

```show
title: Transposition splits the SID across the UPDATE
text: Step through pe2 advertising cust-a's route with the function in the label field, and pe1 rebuilding the SID.
simplifies: One route shown; the point is that many VRFs' routes can share the same attribute 40 and pack into one UPDATE.
stage:
  nodes:
    ca1: {at: [40, 60], kind: host, label: cust-a}
    cb1: {at: [40, 220], kind: host, label: cust-b}
    pe1: {at: [220, 140], label: "fc00:0:1::/48"}
    p1: {at: [420, 140], label: IPv6 only}
    pe2: {at: [620, 140], label: "fc00:0:3::/48"}
    ca2: {at: [800, 60], kind: host, label: cust-a}
    cb2: {at: [800, 220], kind: host, label: cust-b}
  links: [ca1-pe1, cb1-pe1, pe1-p1, p1-pe2, pe2-ca2, pe2-cb2]
simulate:
  - caption: pe2 puts only the shared locator in the Prefix-SID attribute, with the function bits zeroed and TPOS-L 16, TPOS-O 48. The function, 0x0001, rides in the NLRI's label field.
    send:
      - path: [pe2, p1, pe1]
        label: "UPDATE (transposed)"
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE (VPNv4), NLRI: "10.255.0.3:100:192.168.2.0/24", Label field: 0x0001, Attr 40 SID: "fc00:0:3::", Behavior: End.DT4, TPOS-L: 16, TPOS-O: 48}
        tag: [Label field, Attr 40 SID]
  - caption: Because attribute 40 is now identical for every VRF, pe2 can pack routes from many VRFs into the same UPDATE.
  - caption: pe1 takes 16 bits from the label field and splices them in at bit offset 48, rebuilding fc00:0:3:1::, and installs the route for encapsulation.
    ports: {pe1:p1: {text: "SID fc00:0:3:1::", tone: ok}}
```

```quiz
question: "Why does transposition reduce the number of BGP UPDATE messages?"
choices:
  - text: "With the per-VRF function moved into the NLRI label field, routes from different VRFs share identical path attributes and can be packed together"
    correct: true
    why: "BGP packs prefixes into one UPDATE only when all their attributes match; the full 128-bit SID in attribute 40 would differ per VRF."
  - text: "It compresses the SID to 16 bits on the wire"
    why: "The full SID is rebuilt on the receiver; the saving comes from sharing attributes."
  - text: "It removes the Route Target"
    why: "RTs are untouched; transposition only splits the SID."
```

## Service decapsulation behaviors (RFC 8986 §4)

When an encapsulated packet arrives at the egress PE (or gateway host), the local SID's behavior decides how it is decapsulated and forwarded:

| Behavior | RFC 8986 | Inner packet check | Action after stripping outer IPv6 (+ SRH) | Typical use |
|---|---|---|---|---|
| **`End.DX4`** | §4.5 | `Next Header == 4` (IPv4) | Forward straight to one fixed IPv4 next hop (no lookup of the inner destination) | Dedicated per-Customer Edge (CE) or per-appliance cross-connect |
| **`End.DT4`** | §4.7 | `Next Header == 4` (IPv4) | Look up inner IPv4 destination in a specific VRF IPv4 table | Per-VRF IPv4 L3VPN |
| **`End.DT6`** | §4.6 | `Next Header == 41` (IPv6) | Look up inner IPv6 destination in a specific VRF IPv6 table | Per-VRF IPv6 L3VPN or unrouted IPv6 overlay |
| **`End.DT46`** | §4.8 | `Next Header == 4` or `41` | Dispatch on that next header (`4` → VRF IPv4 table, `41` → VRF IPv6 table) | Single SID per dual-stack VRF (halves SID state) |

All four behaviors first verify that **`Segments Left == 0`** (if an SRH is present) and that the inner `Next Header` matches the behavior. If an IPv4 packet (`Next Header = 4`) arrives at an `End.DT6` SID, the router does not decapsulate it: RFC 8986 §4.6 sends any other next header to the `End` rule of §4.1.1, which processes it locally only if configuration allows that type and otherwise drops it with an Internet Control Message Protocol for IPv6 (ICMPv6) Parameter Problem, code 4. It never misreads IPv4 bytes as an IPv6 header.

```mermaid
flowchart TD
  A["Packet hits egress PE<br/>dst = End.DT46 SID"] --> B{"SL == 0?"}
  B -->|No| X["Drop (ICMPv6 Param Problem)"]
  B -->|Yes| C["Strip outer IPv6 (+ SRH)"]
  C --> D{"Inner IP version?"}
  D -->|4| E["Lookup in VRF IPv4 table"]
  D -->|6| F["Lookup in VRF IPv6 table"]
  E --> G["Forward to CE"]
  F --> G
```

Step through `End.DT46` dispatching by inner IP version, and an `End.DT6` SID refusing IPv4.

```show
title: The behavior checks the inner packet
text: Step through IPv4 and IPv6 packets reaching an End.DT46 SID, then IPv4 reaching an End.DT6 SID.
simplifies: SIDs are example values on pe2; no SRH, so Segments Left is not involved.
stage:
  nodes:
    ca1: {at: [40, 60], kind: host, label: cust-a}
    cb1: {at: [40, 220], kind: host, label: cust-b}
    pe1: {at: [220, 140], label: "fc00:0:1::/48"}
    p1: {at: [420, 140], label: IPv6 only}
    pe2: {at: [620, 140], label: "fc00:0:3::/48"}
    ca2: {at: [800, 60], kind: host, label: cust-a}
    cb2: {at: [800, 220], kind: host, label: cust-b}
  links: [ca1-pe1, cb1-pe1, pe1-p1, p1-pe2, pe2-ca2, pe2-cb2]
tables:
  "pe2 local SIDs":
    columns: [SID, behavior, VRF]
    rows:
      - ["fc00:0:3:46::", End.DT46, cust-a]
      - ["fc00:0:3:6::", End.DT6, cust-a]
simulate:
  - caption: An IPv4 packet (Next Header 4) arrives for the End.DT46 SID. pe2 strips the outer header, sees version 4, and looks in cust-a's IPv4 table.
    send: [{path: [pe1, p1, pe2, ca2], label: "IPv4, End.DT46", color: "#2b8a3e", pdu: {proto: IPv6 + IPv4, Outer Dst: "fc00:0:3:46::", Next Header: 4 (IPv4)}, tag: [Outer Dst, Next Header]}]
  - caption: An IPv6 packet (Next Header 41) for the same SID goes to cust-a's IPv6 table. One SID serves both families.
    send: [{path: [pe1, p1, pe2, ca2], label: "IPv6, End.DT46", color: "#2b8a3e", pdu: {proto: IPv6 + IPv6, Outer Dst: "fc00:0:3:46::", Next Header: 41 (IPv6)}, tag: [Outer Dst, Next Header]}]
  - caption: An IPv4 packet sent to the End.DT6 SID fails the Next Header check, so pe2 drops it rather than read IPv4 bytes as IPv6.
    send: [{path: [pe1, p1, pe2], label: "IPv4, End.DT6", color: "#c92a2a", drop: "wrong inner type", pdu: {proto: IPv6 + IPv4, Outer Dst: "fc00:0:3:6::", Next Header: 4 (IPv4)}, tag: [Outer Dst, Next Header]}]
```

```quiz
question: "What does End.DT46 save compared with End.DT4 plus End.DT6?"
choices:
  - text: "One SID per dual-stack VRF instead of two, dispatching by the inner IP version"
    correct: true
    why: "The behavior reads the version nibble after decapsulation and picks the VRF's IPv4 or IPv6 table."
  - text: "The outer IPv6 header"
    why: "Every behavior still needs the outer header to reach the PE."
  - text: "The VRF lookup"
    why: "DT46 still looks up a VRF table; DX4 is the one that skips the lookup."
```

## VRF isolation on Linux and FRR

On a Linux-backed router such as FRRouting (FRR), each VRF is a Linux VRF device tied to a dedicated kernel routing table (for example, `vrftable 100` for `cust-a`). Two kernel details matter whenever you run SRv6 L3VPNs on Linux:

- **Strict VRF mode:** Linux refuses to install `End.DT4`, `End.DT6`, or `End.DT46` bound to a `vrftable` unless `net.vrf.strict_mode` is enabled. That guarantees a strict 1-to-1 mapping between VRF devices and kernel table IDs so two customers can never accidentally share one table.
- **Outer destination lookup:** when a customer packet arrives on a VRF-enslaved interface, Linux policy routing checks the VRF's table first. Because the *outer* SRv6 destination (`fc00:0:3:1::`) lives in the `main` (underlay) table rather than the customer VRF, an IPv6 policy rule matching the SRv6 locator block must direct outer lookups to `main` ahead of the VRF rule.

Step through the Linux policy-routing detail that makes the encapsulation work at all.

```show
title: The outer lookup must use the main table
text: Step through cust-a's packet on pe1 without, then with, a rule sending the locator block to main.
simplifies: Only pe1's lookups are shown. cust-a's VRF table holds only customer routes.
stage:
  nodes:
    ca1: {at: [40, 60], kind: host, label: cust-a}
    cb1: {at: [40, 220], kind: host, label: cust-b}
    pe1: {at: [220, 140], label: "fc00:0:1::/48"}
    p1: {at: [420, 140], label: IPv6 only}
    pe2: {at: [620, 140], label: "fc00:0:3::/48"}
    ca2: {at: [800, 60], kind: host, label: cust-a}
    cb2: {at: [800, 220], kind: host, label: cust-b}
  links: [ca1-pe1, cb1-pe1, pe1-p1, p1-pe2, pe2-ca2, pe2-cb2]
tables:
  "pe1: lookup for outer dst fc00:0:3:1::":
    columns: [rule, table, result]
    rows: []
simulate:
  - caption: cust-a's packet arrives on a VRF interface and is encapsulated. Linux looks up the outer destination in the VRF's table first, which has no fc00 route.
    send: [{path: [ca1, pe1], label: "IPv4 in cust-a", color: "#e8590c"}]
    tables: {"pe1: lookup for outer dst fc00:0:3:1::": {set: [[VRF rule, vrftable 100, no route]]}}
  - caption: Without a policy rule for the locator block the encapsulated packet goes nowhere.
    send: [{path: [pe1, p1], label: "outer to fc00:0:3:1::", color: "#2b8a3e", drop: "no route in VRF table"}]
  - caption: An IPv6 rule matching the SRv6 block, placed ahead of the VRF rule, sends outer lookups to main, where IS-IS installed fc00:0:3::/48.
    tables: {"pe1: lookup for outer dst fc00:0:3:1::": {set: [[locator rule first, main, "via p1"]]}}
    send: [{path: [pe1, p1, pe2], label: "outer to fc00:0:3:1::", color: "#2b8a3e"}]
```

```quiz
question: "Why does Linux need net.vrf.strict_mode before it installs End.DT4 into a vrftable?"
choices:
  - text: "It guarantees one VRF device per table ID, so two customers can't end up sharing a table"
    correct: true
    why: "The DT behaviors drop packets into a table; strict mode makes that table belong to exactly one VRF."
  - text: "It enables SRv6 on the interface"
    why: "That's seg6_enabled, a different setting."
  - text: "It speeds up VRF lookups"
    why: "It's a consistency guarantee, not a performance setting."
```

## Seen in a running lab

In `srv6-l3vpn-end-dt46`, `pe2` has given VRF `cust-a` one `End.DT46` SID from its locator, next to
the `End` and `End.X` SIDs that IS-IS allocated:

```text
pe2# show segment-routing srv6 sid
 SID           Behavior    Context             Daemon/Instance    Locator    AllocationType
 ------------------------  ------------------  -----------------  ---------  ----------------
 fc00:0:3::    End         -                   isis(0)            MAIN       dynamic
 fc00:0:3:1::  End.DT46    VRF 'cust-a'        bgp(0)             MAIN       dynamic
 fc00:0:3:2::  End.X       Interface 'eth1'    isis(0)            MAIN       dynamic

pe2$ ip -6 route show | grep seg6local
...
fc00:0:3:1:: nhid 29  encap seg6local action End.DT46 vrftable 100 dev cust-a proto bgp metric 20 pref medium
...
```

The SID `fc00:0:3:1::` is the locator `fc00:0:3::/48` plus function `1`. In the kernel it is a route
whose action is `End.DT46` with `vrftable 100`: decapsulate, then look the inner packet up in
`cust-a`'s table, IPv4 or IPv6 alike.

On `pe1`, the VPNv4 route for `h2`'s subnet arrives with the SID split in two, as transposition
allows:

```text
pe1# show bgp ipv4 vpn 192.168.2.0/24
BGP routing table entry for 10.255.0.3:100:192.168.2.0/24, version 1
...
  65102
    0.0.0.0 (metric 20) from 2001:db8:ffff::3 (10.255.0.3)
      Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
      Extended Community: RT:65000:100
      Remote label: 16
      Remote SID: fc00:0:3::
...
pe1$ ip route show vrf cust-a
...
192.168.2.0/24 nhid 44  encap seg6 mode encap segs 1 [ fc00:0:3:1:: ] via inet6 fe80::a8c1:abff:fe9d:e865 dev eth1 proto bgp metric 20
```

`10.255.0.3:100` is the Route Distinguisher that keeps the prefix unique among VRFs, and
`RT:65000:100` is the Route Target that imports it into `cust-a`. `Remote SID` holds only the
locator part; `Remote label: 16` is the NLRI's label field, which here carries the transposed
function bits instead of an MPLS label. The kernel route shows the result: `pe1` rebuilt the full
SID `fc00:0:3:1::` and encapsulates (`mode encap`, H.Encaps) with it as the only segment. The IPv6 route `2001:db8:2::/64` uses the same SID, the saving `End.DT46` brings.

## What goes wrong and how you'd see it

- **Missing MP-BGP locator binding:** `pe1` and `pe2` establish iBGP and exchange VPN prefixes, yet no SRv6 SID is attached because BGP was never pointed at Zebra's locator. Customer routes appear in BGP without an SRv6 SID and cannot be installed for encapsulation.
- **Route Target mismatch:** `pe2` advertises `192.168.2.0/24` with an `End.DT4` SID into `VPNv4`, and `pe1` receives it in the global VPN table, but `pe1`'s VRF `cust-a` never imports it because its import RT differs.
- **Wrong decapsulation behavior:** a sender wraps an IPv4 packet toward a SID programmed as `End.DT6` instead of `End.DT4` or `End.DX4`. The core forwards the outer IPv6 packet cleanly to the egress node's ingress interface, and nothing leaves the customer-facing interface.
- **Unfiltered service SIDs at the edge:** because `End.DT4`, `End.DT6`, and `End.DT46` inject decapsulated packets straight into a customer VRF, failing to filter the SRv6 locator block on customer-facing and external interfaces lets an attacker bypass VRF isolation entirely.

Step through two of the failures, as the routers would show them.

```show
title: An RT mismatch, and an unfiltered service SID
text: Step through cust-a's route that never reaches its VRF, then an outside packet aimed at a service SID.
simplifies: In the second step cb1 stands in for an untrusted outside source; pe1 is the edge that should filter.
stage:
  nodes:
    ca1: {at: [40, 60], kind: host, label: cust-a}
    cb1: {at: [40, 220], kind: host, label: cust-b}
    pe1: {at: [220, 140], label: "fc00:0:1::/48"}
    p1: {at: [420, 140], label: IPv6 only}
    pe2: {at: [620, 140], label: "fc00:0:3::/48"}
    ca2: {at: [800, 60], kind: host, label: cust-a}
    cb2: {at: [800, 220], kind: host, label: cust-b}
  links: [ca1-pe1, cb1-pe1, pe1-p1, p1-pe2, pe2-ca2, pe2-cb2]
tables:
  "pe1":
    columns: [table, 192.168.2.0/24]
    rows: []
simulate:
  - caption: pe2 advertises 192.168.2.0/24 with RT 65000:100 and its End.DT4 SID. pe1 receives it into the global VPN table.
    send: [{path: [pe2, p1, pe1], label: "UPDATE RT 65000:100", color: "#1c7ed6"}]
    tables: {"pe1": {set: [[BGP VPNv4, received], [VRF cust-a, "missing (imports 65000:111)"]]}}
  - caption: cust-a's VRF imports a different RT, so the route never lands there, and cust-a's traffic has no route.
    send: [{path: [ca1, pe1], label: "IPv4 to 192.168.2.10", color: "#e8590c", drop: "no route in VRF"}]
  - caption: "Separately, a packet from outside addressed to fc00:0:3:1:: would be decapsulated by pe2 straight into cust-a's VRF. The edge must filter the SID block on untrusted interfaces."
    ports: {pe1:cb1: {text: filter SID block, tone: bad}}
    send: [{path: [cb1, pe1], label: "dst fc00:0:3:1::", color: "#c92a2a", drop: "filtered at edge"}]
```

```quiz
question: "pe1 shows the VPNv4 route from pe2, but cust-a's VRF has no 192.168.2.0/24. What is the likely cause?"
choices:
  - text: "cust-a's import Route Target doesn't match the RT pe2 exported"
    correct: true
    why: "Receiving a route into BGP and importing it into a VRF are separate steps; the RT decides the second."
  - text: "pe2's locator isn't advertised in IS-IS"
    why: "That would stop forwarding, but the route would still be imported into the VRF."
  - text: "The Route Distinguishers differ"
    why: "RDs only keep prefixes unique; they don't control import."
```

## Check your understanding

1. In an SRv6 L3VPN across `pe1–p1–pe2`, what routing state does core router `p1` need in order to forward Customer A's IPv4 traffic?

   <details class="deeper"><summary>Answer</summary>

   Only plain IPv6 routes to `pe1`'s and `pe2`'s `/48` locators (from IS-IS). `p1` needs no MPLS, no IPv4, no BGP, and no customer routes.

   </details>

2. How does RFC 9252 Transposition keep BGP from sending separate `UPDATE` messages for every customer VRF on a PE?

   <details class="deeper"><summary>Answer</summary>

   It puts only the shared Locator prefix in the BGP Prefix-SID attribute (with Function bits zeroed) and carries each VRF's unique 16-bit Function inside the existing VPN NLRI label field, so routes from different VRFs share identical path attributes and pack into the same `UPDATE`.

   </details>

3. What happens if an IPv4 packet (`Next Header = 4`) is encapsulated toward a SID whose local behavior is `End.DT6`?

   <details class="deeper"><summary>Answer</summary>

   The egress node checks the inner Next Header, sees IPv4 instead of IPv6, and drops the packet instead of forwarding it into the IPv6 table.

   </details>

4. Why does `End.DT46` cut service SID state in half compared to `End.DT4` + `End.DT6`, and when might you still prefer `End.DX4`?

   <details class="deeper"><summary>Answer</summary>

   A dual-stack VRF needs only one `End.DT46` SID instead of separate IPv4 and IPv6 SIDs because `End.DT46` inspects the inner IP version nibble to pick the right table. You would still choose `End.DX4` when you need a dedicated cross-connect straight to one fixed IPv4 next hop (such as a specific CE or appliance) without a VRF FIB lookup.

   </details>

## Where you'll see this

- `srv6-host-steering-h-encaps-dt6`: `H.Encaps` and `End.DT6` for unrouted IPv6 subnets.
- `srv6-host-steering-h-encaps-dx4`: `H.Encaps` and `End.DX4` for IPv4 across an IPv6-only core.
- `srv6-l3vpn-mpbgp-locator`: IPv6 MP-BGP carrying VPNv4/VPNv6 and binding BGP to Zebra's locator.
- `srv6-l3vpn-end-dt4-dt6`: per-address-family `End.DT4` and `End.DT6` service SIDs with zero SRH.
- `srv6-l3vpn-end-dt46`: consolidating both address families onto a single `End.DT46` SID per VRF.
- `srv6-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 9252 §4](https://www.rfc-editor.org/rfc/rfc9252#section-4): encoding SRv6 SID information in BGP, packing and the Transposition Scheme
- [RFC 8986 §4.5–§4.8](https://www.rfc-editor.org/rfc/rfc8986#section-4.5): `End.DX4`, `End.DT6`, `End.DT4`, `End.DT46`
- [RFC 8986 §4.1.1](https://www.rfc-editor.org/rfc/rfc8986#section-4.1.1): an upper-layer header that local configuration doesn't allow gets ICMPv6 Parameter Problem, code 4
