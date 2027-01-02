# SRv6 L3VPN, BGP Prefix-SID, and service decapsulation

## Introduction

**What this lesson covers.** Earlier labs steered packets across an Internet Protocol version 6 (IPv6) core, using `End` and `End.X` Segment Identifiers (SIDs) and host-side tunnels. In a service provider network, one of the main services that Segment Routing over IPv6 (SRv6) carries is **Layer 3 Virtual Private Networks (L3VPNs)**. An L3VPN carries isolated customer IPv4 and IPv6 routing tables across a shared backbone. With SRv6 it does that without running Multiprotocol Label Switching (MPLS) anywhere in the core. `srv6-primer` tells SRv6's own story; this lesson tells the
story of its VPN service.

**Where it came from.** Eric Rosen and Yakov Rekhter, both then at Cisco, described the two-label VPN in Request for Comments (RFC) 2547 in March 1999, and its standards-track successor, RFC 4364, followed in February 2006.

**The BGP draft.** The first draft ([the 2017 draft](https://datatracker.ietf.org/doc/html/draft-dawra-idr-srv6-vpn-00)) for carrying SRv6 VPNs in the Border Gateway Protocol (BGP) is dated March 13, 2017. Gaurav Dawra, then at Cisco, edited it, with co-authors from Comcast, Bell Canada, Steinberg Consulting, Bloomberg, Orange and SoftBank. It became RFC 9252 in July 2022.

**The first deployments.** In March 2019 Satoru Matsushima of SoftBank, with co-authors from Cisco and Huawei, published an Internet-Draft listing SRv6 deployments. It named two. As part of its 5G rollout, SoftBank had deployed a nationwide SRv6 network, and China Telecom's Sichuan branch had deployed a multi-city one. The features listed for both included the BGP VPN extensions for SRv6 and `End.DT4` (Endpoint with Decapsulation and Specific IPv4 Table Lookup), the behavior that decapsulates a packet into a customer's IPv4 VRF table: an L3VPN, as in this lesson.

**Where this lesson fits.** It is the third reading in the SRv6 module, after the
`srv6-host-steering-*` labs. The `srv6-l3vpn-*` labs that follow build what it describes:
`srv6-l3vpn-mpbgp-locator` the BGP sessions and the locator, `srv6-l3vpn-end-dt4-dt6` one service
SID per address family, and `srv6-l3vpn-end-dt46` one SID for both.

## Before you start

- The SRv6 primer and the reading on SIDs and the Segment Routing Header: locator and function, encapsulation at the headend, and Segments Left.
- MPLS Layer 3 VPNs: provider edge routers, a separate routing table per customer, and the two labels on each packet. The MPLS module teaches them.
- BGP basics: sessions, UPDATE messages, path attributes and next hops, and the difference between internal and external sessions.
- IPv6 tunnels: an outer header makes the packet bigger, and IPv6 routers don't fragment packets in transit.

## Two MPLS labels collapsed into one IPv6 address

In an MPLS L3VPN, every customer packet crossing the provider core carries a **two-label stack**:

- an **outer transport label** tells the core Provider (`P`) routers how to reach the egress Provider Edge (`PE`) router. It comes from the Label Distribution Protocol (LDP) or from Segment Routing over MPLS (SR-MPLS).
- an **inner Virtual Private Network (VPN) label** tells the egress PE which customer Virtual Routing and Forwarding (VRF) table to look the inner packet up in. It comes from Multiprotocol Border Gateway Protocol (MP-BGP).

SRv6 collapses both jobs into **one 128-bit IPv6 address**, as RFC 9252 §1 describes:

```mermaid
block-beta
  columns 3
  M1["MPLS L3VPN (8 B):"]:1 M2["Transport Label (20 b) + VPN Label (20 b)"]:1 M3["Customer IP Packet"]:1
  S1["SRv6 L3VPN (40 or 64 B):"]:1 S2["Outer IPv6 dst = fc00:0:3:1:: (Locator + VRF Func)"]:1 S3["Customer IP Packet"]:1
```

The top 48 bits (`fc00:0:3::/48`) are `pe2`'s **Locator**, advertised in Intermediate System to Intermediate System (IS-IS). The core router `p1` runs **no MPLS, no LDP, no IPv4, and no BGP**. It simply forwards the outer IPv6 packet toward `fc00:0:3::/48`, using its plain IPv6 Forwarding Information Base (FIB). The next 16 bits (`:1::`) are `pe2`'s **Service Function**. It replaces the MPLS VPN label and tells `pe2` exactly which customer VRF table to consult.

A best-effort L3VPN path needs only one SID, the egress PE's service SID. That one SID already sits in the outer destination address. So a **Segment Routing Header (SRH)**, the IPv6 extension header that lists segments, is optional.

RFC 8986 §5.1 and §5.2 let the ingress PE, the edge router where the customer's packet enters the core, leave it out when the policy has one segment and needs no flags, tag or Type-Length-Value (TLV) fields. Whether it does is an implementation choice.

With **reduced encapsulation** (`H.Encaps.Red`) and no SRH, every customer packet gets a bare 40-byte outer IPv6 header. Its `Next Header` is `4` for IPv4-in-IPv6 or `41` for IPv6-in-IPv6. The tunneling follows RFC 2473, and the numbers come from the protocol numbers registry of the Internet Assigned Numbers Authority (IANA), as RFC 8986 §4.5 notes.

FRRouting (FRR) 10.4's BGP uses plain `H.Encaps` unless `encap-behavior H_Encaps_Red` is configured, and by default "a segment-routing-header is added" (FRR documentation). The `srv6-l3vpn` labs keep that default. So their packets carry a one-SID SRH as well: 40 + 24 = 64 bytes, outer `Next Header` 43.

| Property | MPLS L3VPN | SRv6 L3VPN |
|---|---|---|
| Reach the egress PE | Outer transport label (LDP / SR-MPLS) | Locator prefix (`fc00:0:3::/48`) in IS-IS |
| Identify the customer VRF | Inner VPN label (20 bits) | Service Function (`:1::`, 16 bits) in the SID |
| Core router requirements | MPLS forwarding plane + Label Forwarding Information Base (LFIB) | Plain IPv6 forwarding only |
| Overhead (shortest path) | 8 bytes (two 4-byte labels) | 40 bytes with `H.Encaps.Red` (no SRH); 64 bytes with FRR's default `H.Encaps` (one-SID SRH), as in the labs |
| Traffic engineering | Push extra MPLS labels | Add an SRH (or pack micro-SIDs in the address) |

Step through the same customer packet in an MPLS L3VPN and in an SRv6 L3VPN.

```show
title: Two labels, or one address
text: Step through cust-a's IPv4 packet crossing the core both ways.
simplifies: "The MPLS case names the two labels by their job, not by value: no MPLS run backs this card. In the SRv6 case pe2's End.DT4 SID for cust-a is fc00:0:3:1::, sent with FRR's default H.Encaps and a one-SID SRH, as in a run of srv6-l3vpn-end-dt4-dt6."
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
        pdu: {proto: MPLS + IPv4, Transport label: "pe2's label", VPN label: "cust-a's label", Inner: "192.168.1.10 > 192.168.2.10", Overhead: 8 bytes}
        tag: [Transport label, VPN label]
  - caption: SRv6. pe1 wraps the packet in one outer IPv6 header whose destination is pe2's service SID. p1 just routes on fc00:0:3::/48.
    send:
      - path: [ca1, pe1, p1, pe2]
        label: "dst fc00:0:3:1::"
        color: "#2b8a3e"
        pdu: {proto: IPv6 + SRH + IPv4, Outer Dst: "fc00:0:3:1::", Next Header: 43 (SRH), SRH: "1 SID, SL 0, Next Header 4", Inner: "192.168.1.10 > 192.168.2.10", Overhead: 64 bytes}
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
question: "Why may a best-effort SRv6 L3VPN packet leave out the SRH?"
choices:
  - text: "It needs only one SID, pe2's service SID, which already sits in the outer destination address"
    correct: true
    why: "An SRH holds a list; with one segment the destination address is enough. RFC 8986 lets the headend omit it (H.Encaps.Red does), saving 24 bytes; FRR's default H.Encaps still writes it."
  - text: "Because p1 can't process an SRH"
    why: "p1 never reads an SRH anyway; the reason is that there's nothing to list."
  - text: "Because VPN traffic can't use an SRH"
    why: "Traffic-engineered VPN traffic does add an SRH (or micro-SIDs), and FRR's default H.Encaps adds a one-SID SRH even on the shortest path."
```

### What the trade buys, and what it costs

Think of a courier company. The old way puts two stickers on every parcel: one for the depot, and one that only the depot's staff can read. SRv6 prints both on one address label. The depot is the front of the address, the shelf is the back, and the drivers in between read only the front.

The two-sticker design is much older than SRv6; it dates from 1999 (see the Introduction). It keeps customer routes out of the core. But it presupposes that the labeled packet can be tunneled to the egress PE: "All that matters for the VPN architecture is that some such tunnel exists" ([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)). In an MPLS core, some protocol has to build and maintain that tunnel on every router.

SRv6 removes that separate job. The locator is an ordinary IPv6 prefix, so the routing protocol that already runs builds the "tunnel" by itself. A router in the middle that has never heard of SRv6 can still carry the packet, because the underlay "only needs to support plain IPv6 forwarding" ([RFC 9252 §1](https://www.rfc-editor.org/rfc/rfc9252.html#section-1)).

Two things get worse in return:

- **Every packet pays more.** The table above shows 40 or 64 bytes against 8. The smaller the customer's packets, the larger that share is.
- **The VPN identifier is now a routable address.** An MPLS label means something only on a link where a neighbor accepts labeled packets. A SID is an IPv6 address, and any host that can route to it can send to it. The section on keeping outsiders away, further down, is the price of that.

### What changes in BGP

The BGP side is standardized in RFC 9252 (July 2022). Its decision keeps the MPLS design's BGP VPN routes and changes what they carry: **the egress PE advertises a service SID that does the job of the MPLS VPN label, so the underlay between the PEs only needs plain IPv6 forwarding.**

The first draft, from 2017, stated the aim in its abstract: "to provide a migration path from MPLS-based VPNs to SRv6 based VPNs" ([the 2017 draft](https://datatracker.ietf.org/doc/html/draft-dawra-idr-srv6-vpn-00)). That explains the shape of the result. The routes, the Route Targets and the route reflectors stay as they were, and only the "how do I reach you" part changes.

```show
title: "A VPN route that carries a SID instead of a label"
text: Step through pe2 advertising cust-a's route with its service SID, and the packet that follows it.
simplifies: "The lesson's PEs and cust-a only; the BGP session is drawn along the data path, and the route's Route Distinguisher, Route Targets and the SID's encoding in BGP are left for the sections below."
stage:
  nodes:
    ca1: {at: [40, 140], kind: host, label: cust-a}
    pe1: {at: [220, 140], label: "fc00:0:1::/48"}
    p1: {at: [420, 140], label: IPv6 only}
    pe2: {at: [620, 140], label: "fc00:0:3::/48"}
    ca2: {at: [800, 140], kind: host, label: cust-a}
  links: [ca1-pe1, pe1-p1, p1-pe2, pe2-ca2]
simulate:
  - caption: "pe2 advertises cust-a's 192.168.2.0/24 in BGP, as in an MPLS L3VPN, but with a service SID, fc00:0:3:1::, where the VPN label would be. Its behavior, End.DT4, removes the outer header and looks the packet up in the customer's IPv4 table."
    send: [{path: [pe2, p1, pe1], label: "VPN route + SID fc00:0:3:1::", color: "#868e96"}]
  - caption: "pe1 sends cust-a's packet in an outer IPv6 header addressed to that SID. p1 has no BGP and no MPLS: a plain IPv6 route for fc00:0:3::/48 is enough."
    send: [{path: [ca1, pe1, p1, pe2], label: "dst fc00:0:3:1::", color: "#1c7ed6"}]
    ports: {p1:pe2: {text: "plain IPv6", tone: ok}}
  - caption: "pe2 runs End.DT4: it removes the outer header and looks the packet up in cust-a's VRF. In the end the route is the MPLS design's, and only the label has become a SID (RFC 9252)."
    send: [{path: [pe2, ca2], label: "IPv4 to 192.168.2.10", color: "#2b8a3e"}]
```

## What pe1 builds, step by step

The ingress PE's job has a name in RFC 8986: **`H.Encaps`**, "SR Headend with Encapsulation in an SR
Policy" (§5.1). The RFC writes it as six numbered steps, and each one maps onto a field you can see
in a capture. Take `h1`'s ping to `h2`: an IPv4 packet `192.168.1.10 > 192.168.2.10` that `ce1`
hands to `pe1` on the VRF `cust-a` interface.

1. **Push an IPv6 header with its own SRH** (`S01`). `pe1` found `192.168.2.0/24` in `cust-a`'s table
   with a segment list of one SID, `fc00:0:3:1::`, learned over BGP from `pe2`.
2. **Set the outer source and destination** (`S02`). The source is `pe1`'s own address,
   `2001:db8:ffff::1`; the destination is the first SID, `fc00:0:3:1::`.
3. **Set Payload Length, Traffic Class, Hop Limit and Flow Label** (`S03`), as RFC 2473 (generic IPv6
   tunneling) and RFC 6437 (the flow label) describe.
4. **Set the outer Next Header** (`S04`): 43, a Routing header, because an SRH follows. The SRH's own
   Next Header is 4, the inner IPv4 packet.
5. **Decrement the inner IPv4 Time to Live (TTL)** (`S05`), because `pe1` is a router forwarding the
   customer's packet. Apart from that, the customer packet travels unmodified.
   Linux, under FRR in these labs, skips this step. It encapsulates the packet as it arrives, before
   any forwarding code touches the inner header. In `srv6-l3vpn-end-dt46` we sent the ping with
   TTL 40. It reached `pe1` with 39 and crossed the core still at 39. `pe2` took one off when it
   forwarded the decapsulated packet to `ce2`.
   The outer Hop Limit doesn't come from the inner TTL. Linux uses the IPv6 default, 64, and `pe1`'s
   own forwarding of the outer packet makes it 63 on `pe1–p1`.
6. **Hand the packet to IPv6** (`S06`), which looks up `fc00:0:3:1::` in the main table and finds
   IS-IS's route to `pe2`'s locator `fc00:0:3::/48` through `p1`.

Why wrap the packet in a whole new header, when the customer's packet already has one? Because the customer's packet must come out as it went in. The RFC says the received packet "is encapsulated unmodified", with the TTL as the only exception, and that the behavior is valid for any kind of layer 3 traffic ([RFC 8986 §5.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-5.1)). So one mechanism carries IPv4 and IPv6 customers alike, and their addresses may overlap freely, since the core never looks at them.

The SRH itself is 8 bytes of fixed fields (Next Header, Hdr Ext Len, Routing Type 4, Segments Left,
Last Entry, Flags, Tag) plus 16 bytes per SID (RFC 8754 §2). With one SID that is 24 bytes, and
`Segments Left` is 0 from the start: the only segment is already the destination.

```figure
type: stack
title: h1's ping to h2 across the SRv6 L3VPN, hop by hop
note: "Encapsulation from RFC 8986 §5.1 and RFC 8754 §2, with FRR's default H.Encaps (one-SID SRH)."
layers:
  - {name: Outer IPv6, bytes: 40}
  - {name: SRH, bytes: 24}
  - {name: IPv4, bytes: 20, group: the customer's packet}
  - {name: ICMP, bytes: var, group: the customer's packet}
hops:
  - {at: "ce1 → pe1", values: {IPv4: "192.168.1.10 > .2.10", ICMP: echo request}, drop: [Outer IPv6, SRH]}
  - {at: "pe1 → p1", values: {Outer IPv6: "dst fc00:0:3:1::", SRH: "1 SID, SL 0", IPv4: "192.168.1.10 > .2.10", ICMP: echo request}}
  - {at: "p1 → pe2", values: {Outer IPv6: "dst fc00:0:3:1::", SRH: "1 SID, SL 0", IPv4: "192.168.1.10 > .2.10", ICMP: echo request}}
  - {at: "pe2 → ce2", values: {IPv4: "192.168.1.10 > .2.10", ICMP: echo request}, drop: [Outer IPv6, SRH]}
```

`p1` changes nothing but the outer Hop Limit. It is a **transit node**: it forwards on the
destination address and MUST NOT inspect the SRH. Only the node the destination address names may
do that (RFC 8754 §4.2). The outer destination is the same on both core links, so in a capture
`p1`'s ingress and egress copies of the packet look alike.

### The overhead and the core's maximum packet size

Every customer packet grows by 64 bytes here (40 with `H.Encaps.Red`). A 1,500-byte IPv4 packet
from `ce1` leaves `pe1` as a 1,564-byte IPv6 packet, so every core link has to carry at least that.
IPv6 routers never fragment a packet in transit: "fragmentation in IPv6 is performed only by source
nodes, not by routers" (RFC 8200 §4.5). If a core link is too small, the packet is dropped there.
RFC 8754 §5.3 therefore recommends running the core with a larger
Maximum Transmission Unit (MTU) than the customer-facing edges. And treat the encapsulation like
any IPv6 tunnel (RFC 2473) for MTU and fragmentation.

This failure is easy to misread, because it depends on packet size. A plain ping is small and works. A file transfer sends full-size packets and stalls. If a VPN passes pings but hangs on real traffic, repeat the ping with a large size and fragmentation forbidden, then compare the core links' MTU with the customer's MTU plus 64.

## MP-BGP over IPv6: VPNv4 and VPNv6

`pe1` and `pe2` peer across the IPv6-only core, over their IPv6 loopbacks (`2001:db8:ffff::1` ↔ `2001:db8:ffff::3`). That single Transmission Control Protocol (TCP) port 179 session carries **both** kinds of VPN route:

- IPv4 VPN (`VPNv4`): Address Family Identifier (AFI) 1, Subsequent Address Family Identifier (SAFI) 128;
- IPv6 VPN (`VPNv6`): AFI 2, SAFI 128.

MP-BGP (RFC 4760) separates the transport session from the Network Layer Reachability Information (NLRI) carried inside `MP_REACH_NLRI` updates. And RFC 8950 (Extended Next Hop) lets IPv4 routes carry an IPv6 next hop directly.

Both extensions exist because BGP was written for one kind of address. RFC 4760 counts only three pieces of BGP-4 that are specific to IPv4: the next hop, the aggregator and the prefixes themselves. It moves the next hop and the prefixes into two new attributes and labels them with an address family.

It also marks both attributes optional and non-transitive. That way a router that doesn't know them ignores them and doesn't pass them on, which is how the change stayed backward compatible ([RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1)).

That left one gap. The definitions for IPv4 and VPN-IPv4 routes assume a next hop of the same kind, and an IPv6 address does not fit an IPv4 next-hop field. RFC 8950, from November 2020, obsoletes an earlier specification, RFC 5549, and extends those definitions so that these routes can carry an IPv6 next hop. One of the situations it names is this lesson's network: "IPv4 islands across an IPv6 core" ([RFC 8950 §1](https://www.rfc-editor.org/rfc/rfc8950.html#section-1)).

Without the extension, the egress PE can only name an IPv4 next hop. In this core nothing routes that address, so the VPNv4 routes arrive and stay unusable.

Two classic L3VPN identifiers remain unchanged from MPLS:

- **Route Distinguisher (RD):** an 8-byte value (such as `10.255.0.3:100`) prepended to each customer prefix so two customers using overlapping private space (`192.168.1.0/24`) stay distinct in BGP.
- **Route Target (RT):** an 8-byte BGP extended community (such as `65000:100`) attached to exported routes. Each VRF imports routes whose RT matches its import policy, keeping customers isolated or building hub-and-spoke and extranet topologies.

Why two identifiers, when one looks like enough? They answer different questions. The RD answers "is this the same route?", and the RFC is strict that this is all it does. Its purpose is "solely to allow one to create distinct routes to a common IPv4 address prefix" ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)). The RT answers "who may have it?".

A route has one RD but can carry several RTs, so a shared service can be offered to many customers without copying it. Mixing the two up leads to an easy mistake: changing the RD in the hope of fixing an import problem, which leaves the import exactly as broken as before.

Step through two customers using the same private prefix, kept apart by RD and RT.

```show
title: Overlapping prefixes, one BGP session
text: Step through pe2 advertising 192.168.2.0/24 for two customers and pe1 importing each into the right VRF.
simplifies: "Values from a throwaway run of srv6-l3vpn-end-dt4-dt6 with a second VRF, cust-b (table 200), added by hand on both PEs. In that run IS-IS took function 1 first, so cust-a's End.DT4 SID was fc00:0:3:2:: and cust-b's fc00:0:3:4::. The session is drawn along the core."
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
        pdu: {proto: BGP UPDATE (VPNv4), "Route 1": "10.255.0.3:100:192.168.2.0/24", "RT 1": "65000:100", "Route 2": "10.255.0.3:200:192.168.2.0/24", "RT 2": "65000:200", Next hop: "2001:db8:ffff::3", Labels: "32 and 64"}
        tag: [Route 1, Route 2]
  - caption: "pe1's cust-a VRF imports RT 65000:100, and cust-b imports 65000:200. Each customer gets only its own route. Both arrived with SID fc00:0:3:: and labels 32 and 64, functions 2 and 4."
    tables: {"pe1: VRF tables": {set: [[cust-a, "192.168.2.0/24", "fc00:0:3:2::"], [cust-b, "192.168.2.0/24", "fc00:0:3:4::"]]}}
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

To attach an SRv6 service SID to a VPNv4 or VPNv6 route, RFC 9252 §3 uses the **BGP Prefix-SID Attribute** (Path Attribute Type 40, from RFC 8669). Inside it sits a nested hierarchy of TLV records:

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

Why nest three records instead of sending one bare address? The receiver has several questions, and each layer answers one. Does this neighbor speak SRv6 at all? What address do I send to, and what will happen there? How is the address put together? RFC 9252 gives the outer record a double purpose: it tells the ingress PE that the egress supports SRv6, so it must encapsulate, and it supplies the SID to use ([RFC 9252 §5](https://www.rfc-editor.org/rfc/rfc9252.html#section-5)).

Each layer carries specific facts:

- **SRv6 L3 Service TLV (Type 5):** marks the SID as belonging to an L3 overlay service (VPNv4, VPNv6, or global IPv4/IPv6).
- **SRv6 SID Information Sub-TLV (Type 1):** carries the 128-bit SID value and the 16-bit **Endpoint Behavior** codepoint. The codepoint comes from the Internet Assigned Numbers Authority (IANA) SRv6 Endpoint Behaviors registry, for example `End.DT4`, `End.DT6`, `End.DT46`, or `End.DX4`. In these names DT means decapsulation with a table lookup, and DX means decapsulation with a cross-connect to one next hop.
- **SRv6 SID Structure Sub-Sub-TLV (Type 1):** carries the bit lengths: Locator Block Length (`LBL`), Locator Node Length (`LNL`), Function Length (`FL`) and Argument Length (`AL`). It also carries two fields used by **Transposition**: Transposition Length (`TPOS-L`) and Transposition Offset (`TPOS-O`).

The behavior codepoint may look redundant, since the egress PE alone executes the SID. It is there because a function value is opaque: a source node "cannot infer the behavior" by looking at it ([RFC 8986 §3.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.2)). Two routers may use function 1 for entirely different things. An operator who doesn't want to reveal what a SID does can send the Opaque codepoint, 0xFFFF, instead.

A receiver must be relaxed about codepoints it doesn't know. An unrecognized behavior is not an error ([RFC 9252 §3.1](https://www.rfc-editor.org/rfc/rfc9252.html#section-3.1)). The RFC mentions new behaviors that may come later, and with this rule an old ingress PE can still send traffic to them. The exception is a SID that takes an argument, extra bits the sender must fill in. If the behavior is unknown and the argument length isn't 0, the receiver can't check it and must ignore the SID (RFC 9252 §3.2.1).

<details class="deeper"><summary>Going deeper: checking a SID structure by hand, and the sentence the RFC got wrong</summary>

The six numbers in the structure must agree with each other. The four lengths may add up to at most 128, the size of an address. The transposed piece must also lie inside the SID, so the offset plus the transposed length can't go past the end of the four parts.

Try it with this lesson's SID. Block 32, node 16, function 16 and argument 0 add up to 64. Offset 48 plus length 16 is also 64. That is allowed, because the function is the last part of the SID.

Read the original RFC text, though, and it is forbidden. Section 3.2.1 says the four lengths must be "greater than" offset plus length, which its own example a few lines later breaks. A verified erratum (number 7817, reported by the RFC's editor Ketan Talaulikar in February 2024) corrects this to "greater than or equal to" ([RFC 9252 errata](https://www.rfc-editor.org/errata/rfc9252)). It is a good reason to look for errata before you accuse a neighbor of sending bad values.

Arguments turned out harder. RFC 9819, July 2025, updates RFC 9252 because implementation and interoperability testing showed that the text on arguments left room for different readings ([RFC 9819 §1](https://www.rfc-editor.org/rfc/rfc9819.html#section-1)). The SIDs in this lesson have none, so their argument length is 0.

</details>

### Why Transposition exists (RFC 9252 §4)

RFC 9252 §4 starts from a simple observation. With per-VRF SIDs (`End.DT4`, `End.DT6`), every prefix of one VRF already shares one SID, so those routes pack well. The problem is services that need a different SID per route. The RFC's own example is Ethernet VPN Virtual Private Wire Service (EVPN VPWS), with one `End.DX2` SID per pseudowire. Another is one `End.DX4` SID per Customer Edge (CE) router. The scenario below shows the same arithmetic with many distinct SIDs on one PE.

BGP packs several prefixes into one `UPDATE` message only when they share identical path attributes ([RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3)). Suppose `pe2` gives each of 500 attached CE routers its own `End.DX4` SID and puts each full 128-bit SID straight into Path Attribute 40. Then no two of those routes have the same attributes, and each needs an `UPDATE` of its own, even when everything else about them matches.

**Transposition** (RFC 9252 §4) solves this neatly:

1. In the Prefix-SID attribute, `pe2` advertises only the shared **Locator** (`fc00:0:3::`, with the Function bits zeroed) and sets `TPOS-L = 16`, `TPOS-O = 48`.
2. `pe2` places each SID's 16-bit **Function** (`0x0001`, `0x0002`, …) into the 20-bit **MPLS Label** field that already exists inside every VPNv4/VPNv6 NLRI entry.
3. Path Attribute 40 is now the same for every SID under that Locator. So routes whose other attributes also match (the same Route Targets and next hop, for example) can share an `UPDATE`, even though their SIDs differ. On receipt, `pe1` reads `TPOS-O` and `TPOS-L`, extracts the 16-bit Function from the NLRI label field, and splices it back into `fc00:0:3::` at bit offset 48 to reconstruct `fc00:0:3:1::`.

**What it costs.** One address now sits in two places, and a reader of the BGP table has to put it together. The scheme has limits too:

- **Size.** The label value in a VPN route has 20 bits, so at most 20 bits can move ([RFC 9252 §5.1](https://www.rfc-editor.org/rfc/rfc9252.html#section-5.1)). A longer function has to leave part of itself in the attribute.
- **Only routes with a label field.** A global IPv6 route has none, so there the transposition length and offset must be 0 (RFC 9252 §7).
- **A shared field.** An older router may take the bits for a real MPLS label. That is why implementations MUST let the operator control, per neighbor and per service, where these routes are sent (RFC 9252 §3.2.1).
- **It only removes one difference.** Routes with different Route Targets still have different attributes, so they still can't share an UPDATE.

RFC 9252 recommends the scheme wherever the route type allows it, but also permits sending the whole SID in the attribute. In that case the label field says Implicit NULL.

<details class="deeper"><summary>Going deeper: which end of the label field, and what FRR does with it</summary>

A 16-bit function in a 20-bit field leaves 4 bits over. At which end? The working group's text said the high-order bits. The words were dropped in the last editing round before publication, readers reported the gap, and a verified erratum (number 7652) put them back ([RFC 9252 errata](https://www.rfc-editor.org/errata/rfc9252)). So function 1 becomes label 16, and function 2 becomes label 32: the value shifted left by 4 bits. A tool that expects label 1 for function 1 reads the field from the wrong end.

The rest is FRR's choice, read in the 10.4 source (bgpd/bgp_mplsvpn.c and bgpd/bgp_zebra.c). On export it always transposes the whole function. On receipt it skips a transposed route whose label is below 16, because those label values are reserved in MPLS. With a 16-bit function that never matters, since function 1 already gives 16.

The idea is younger than the rest of the design. The 2017 draft put the whole SID in the attribute, and so did its successor of March 2019. The structure record and transposition appear in [the July 2019 revision](https://datatracker.ietf.org/doc/html/draft-dawra-bess-srv6-services-01).

</details>

Step through transposition: how routes with different SIDs can share one set of path attributes.

```show
title: Transposition splits the SID across the UPDATE
text: Step through pe2 advertising cust-a's route with the function in the label field, and pe1 rebuilding the SID.
simplifies: One route shown; the point is that routes with different functions can share the same attribute 40 and pack into one UPDATE.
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
  - caption: pe2 puts only the shared locator in the Prefix-SID attribute, with the function bits zeroed and TPOS-L 16, TPOS-O 48. The function, 1, rides in the high-order 16 bits of the NLRI's 20-bit label field, so the label value reads 16.
    send:
      - path: [pe2, p1, pe1]
        label: "UPDATE (transposed)"
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE (VPNv4), NLRI: "10.255.0.3:100:192.168.2.0/24", Label field: "16 (function 1)", Attr 40 SID: "fc00:0:3::", Behavior: End.DT4, TPOS-L: 16, TPOS-O: 48}
        tag: [Label field, Attr 40 SID]
  - caption: Attribute 40 no longer carries anything route-specific, so routes with different functions but otherwise matching attributes can share one UPDATE.
  - caption: pe1 takes 16 bits from the label field and splices them in at bit offset 48, rebuilding fc00:0:3:1::, and installs the route for encapsulation.
    ports: {pe1:p1: {text: "SID fc00:0:3:1::", tone: ok}}
```
```show
title: "Transposition in pe1's BGP table"
text: "A throwaway run of srv6-l3vpn-end-dt4-dt6 with the solutions in: what pe1 stored for pe2's route, and the SID the kernel ended up with."
scene:
  type: terminal
  host: "pe1"
  prompt: "pe1#"
  from: "throwaway run of srv6-l3vpn-end-dt4-dt6 solved, pe1: show bgp ipv4 vpn, ip route show vrf cust-a"
simplifies: "Output trimmed to pe2's route. Which function number a SID gets depends on the order Zebra hands them out, so another run can show other numbers."
simulate:
  - caption: "The SID BGP stores is only the locator, fc00:0:3::, with the structure 32/16/16/0. The function travels in the label field: label=16."
    run:
      cmd: show bgp ipv4 vpn
      out: |
        Route Distinguisher: 10.255.0.3:100
         *>i 192.168.2.0/24   2001:db8:ffff::3
            UN=2001:db8:ffff::3 EC{65000:100} label=16 sid=fc00:0:3:: sid_structure=[32,16,16,0]
      hl: {"label=16": info, "sid=fc00:0:3::": info}
  - caption: "The 16 bits of function sit in the top of the 20-bit label, so label 16 is function 1 (16 = 1 × 16, checked with python3). Put back at bit 48 of the locator, that gives fc00:0:3:1::. The kernel route pe1 installed in the same run says exactly that: ip route show vrf cust-a printed encap seg6 mode encap segs 1 [ fc00:0:3:1:: ]."
```


```quiz
question: "Why does transposition reduce the number of BGP UPDATE messages?"
choices:
  - text: "With the variable Function moved into the NLRI label field, routes with different SIDs can share identical path attributes and be packed together"
    correct: true
    why: "BGP packs prefixes into one UPDATE only when all their attributes match; the full 128-bit SID in attribute 40 would differ for every SID."
  - text: "It compresses the SID to 16 bits on the wire"
    why: "The full SID is rebuilt on the receiver; the saving comes from sharing attributes."
  - text: "It removes the Route Target"
    why: "RTs are untouched; transposition only splits the SID."
```

## When the SID is bad: unreachable, malformed or invalid

A VPN route can arrive in perfect order and still be useless. The danger is a black hole: the customer's table shows a route, packets are sent, and nobody receives them. RFC 9252 separates three cases, and it helps to keep them apart when you troubleshoot.

**1. The SID is fine, but nothing leads there.** The ingress PE MUST check that the SID resolves before the route may take part in best-path selection ([RFC 9252 §5](https://www.rfc-editor.org/rfc/rfc9252.html#section-5)). Say IS-IS stops carrying the egress PE's locator. The BGP session can stay up, because the loopback it uses is a different prefix. A check on the session alone would miss the fault, and the check on the SID catches it. A local policy that steers traffic another way may override the rule.

**2. The record can't be read.** Its lengths don't add up, for example a SID Information record shorter than 21 bytes. The receiver MUST treat the route as withdrawn (RFC 9252 §7). The reason given is that the service needs the SID for forwarding, so a route without one is worth nothing. This is stricter than the older rule for the same attribute, which discards a malformed attribute and keeps the route (RFC 8669 §6). There the route still works without it.

**3. The record can be read, but its values make no sense.** An example is a transposition length greater than the label field. The SID is then invalid. If the route has no other valid SID, it stays in the table but is not eligible as best path.

An unknown type is none of these, and must not be treated as an error. If several SIDs arrive in one record, the ingress PE should use the first.

<details class="deeper"><summary>Going deeper: treat-as-withdraw, and what FRR 10.4 does instead</summary>

Classic BGP answered a malformed UPDATE by closing the session. RFC 7606, August 2015, calls that undesirable, because a reset hits not only the faulty route but every valid route on the session. An optional transitive attribute makes it worse. Routers that don't know it pass it on unchecked, so the session that breaks may be far from the router at fault ([RFC 7606 §1](https://www.rfc-editor.org/rfc/rfc7606.html#section-1)). The Prefix-SID attribute is of that kind. Treat-as-withdraw limits the damage to the routes in that one message.

FRR 10.4 doesn't follow this for the Prefix-SID attribute, according to its source (the function bgp_attr_malformed in [bgpd/bgp_attr.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_attr.c)). On an internal BGP session, which is what our PEs use, it sends a NOTIFICATION and the session closes. On an external session it normally skips the bad attribute and keeps the route. We read this and did not provoke it in a lab.

The same version copies the transposition length and offset without checking them. A check [was added in May 2026](https://github.com/FRRouting/frr/commit/5779228ef4fa), in a later version. For case 1, FRR rebuilds the SID from its two halves and tracks it as if it were a next hop. The route is valid only while the SID resolves (bgpd/bgp_nht.c).

</details>

## Service decapsulation behaviors (RFC 8986 §4)

When an encapsulated packet arrives at the egress PE (or gateway host), the local SID's behavior decides how it is decapsulated and forwarded:

| Behavior | RFC 8986 | Inner packet check | Action after stripping outer IPv6 (+ SRH) | Typical use |
|---|---|---|---|---|
| **`End.DX4`** | §4.5 | `Next Header == 4` (IPv4) | Forward straight to one fixed IPv4 next hop (no lookup of the inner destination) | Dedicated per-CE or per-appliance cross-connect |
| **`End.DT4`** | §4.7 | `Next Header == 4` (IPv4) | Look up inner IPv4 destination in a specific VRF IPv4 table | Per-VRF IPv4 L3VPN |
| **`End.DT6`** | §4.6 | `Next Header == 41` (IPv6) | Look up inner IPv6 destination in a specific VRF IPv6 table | Per-VRF IPv6 L3VPN or unrouted IPv6 overlay |
| **`End.DT46`** | §4.8 | `Next Header == 4` or `41` | Dispatch on that next header (`4` → VRF IPv4 table, `41` → VRF IPv6 table) | Single SID per dual-stack VRF (halves SID state) |

All four behaviors first check two things: that **`Segments Left == 0`** (if an SRH is present), and that the inner `Next Header` matches the behavior. Suppose an IPv4 packet (`Next Header = 4`) arrives at an `End.DT6` SID. The router does not decapsulate it.

RFC 8986 §4.6 sends any other next header to the `End` rule of §4.1.1. That rule processes it locally only if configuration allows that type. Otherwise it drops the packet with an Internet Control Message Protocol for IPv6 (ICMPv6) Parameter Problem, code 4. The router never misreads IPv4 bytes as an IPv6 header.

```mermaid
flowchart TD
  A["Packet hits egress PE<br/>dst = End.DT46 SID"] --> B{"SL == 0?"}
  B -->|No| X["Drop (ICMPv6 Param Problem)"]
  B -->|Yes| D{"Upper-layer header type?"}
  D -->|"4 (IPv4)"| E["Strip outer IPv6 (+ SRH)<br/>Lookup in VRF IPv4 table"]
  D -->|"41 (IPv6)"| F["Strip outer IPv6 (+ SRH)<br/>Lookup in VRF IPv6 table"]
  E --> G["Forward to CE"]
  F --> G
```

Step through `End.DT46` choosing a table by the upper-layer header type, and an `End.DT6` SID refusing IPv4.

```show
title: The behavior checks the inner packet
text: Step through IPv4 and IPv6 packets reaching an End.DT46 SID, then IPv4 reaching an End.DT6 SID.
simplifies: "Two real runs: srv6-l3vpn-end-dt46, and a throwaway run of srv6-l3vpn-end-dt4-dt6 where pe1's cust-a route was pointed by hand at the End.DT6 SID. Both labs gave their SID function 2. The one-SID SRH has Segments Left 0, so only the inner type matters."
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
    columns: [run, SID, behavior, VRF]
    rows:
      - [end-dt46, "fc00:0:3:2::", End.DT46, cust-a]
      - [end-dt4-dt6, "fc00:0:3:2::", End.DT6, cust-a]
simulate:
  - caption: In end-dt46, an IPv4 packet (SRH Next Header 4) arrives for the End.DT46 SID. pe2 sees upper-layer type 4, strips the outer headers, and looks in cust-a's IPv4 table.
    send: [{path: [pe1, p1, pe2, ca2], label: "IPv4, End.DT46", color: "#2b8a3e", pdu: {proto: IPv6 + SRH + IPv4, Outer Dst: "fc00:0:3:2::", SRH Next Header: 4 (IPv4)}, tag: [Outer Dst, SRH Next Header]}]
  - caption: An IPv6 packet (Next Header 41) for the same SID goes to cust-a's IPv6 table. One SID serves both families.
    send: [{path: [pe1, p1, pe2, ca2], label: "IPv6, End.DT46", color: "#2b8a3e", pdu: {proto: IPv6 + SRH + IPv6, Outer Dst: "fc00:0:3:2::", SRH Next Header: 41 (IPv6)}, tag: [Outer Dst, SRH Next Header]}]
  - caption: "In the end-dt4-dt6 run pe1 was made to send h1's IPv4 ping to the End.DT6 SID. tcpdump on pe2 eth1 saw all three echo requests arrive, and on eth2 nothing left: the inner type is wrong, so pe2 drops it rather than read IPv4 bytes as IPv6. h1 saw 100% loss."
    send: [{path: [pe1, p1, pe2], label: "IPv4, End.DT6", color: "#c92a2a", drop: "wrong inner type", pdu: {proto: IPv6 + SRH + IPv4, Outer Dst: "fc00:0:3:2::", SRH Next Header: 4 (IPv4)}, tag: [Outer Dst, SRH Next Header]}]
```

```quiz
question: "What does End.DT46 save compared with End.DT4 plus End.DT6?"
choices:
  - text: "One SID per dual-stack VRF instead of two, dispatching by the upper-layer header type"
    correct: true
    why: "Before it decapsulates, the behavior reads the upper-layer header type, 4 for IPv4 or 41 for IPv6, and that picks the VRF's IPv4 or IPv6 table (RFC 8986 §4.8)."
  - text: "The outer IPv6 header"
    why: "Every behavior still needs the outer header to reach the PE."
  - text: "The VRF lookup"
    why: "DT46 still looks up a VRF table; DX4 is the one that skips the lookup."
```

### One SID per customer, or one per customer router

The names follow a pattern. In DT, the T stands for a **table** lookup after decapsulation. In DX, the X stands for a **cross-connect**: the packet goes straight to a neighbor. RFC 9252 leaves the choice to the egress PE, which may allocate SIDs per VRF or per CE ([RFC 9252 §5](https://www.rfc-editor.org/rfc/rfc9252.html#section-5)). The same choice existed with MPLS labels, and RFC 4364 explains what each one means ([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)):

- **Per VRF (DT).** All routes of the VRF share one SID. The egress PE must then look up the inner destination to find the right CE.
- **Per CE (DX).** The SID already names the CE, so the lookup in the customer's table is avoided. Some lookup may still be needed for the link itself, such as an Address Resolution Protocol (ARP) lookup.

Put numbers on it. A PE with 100 customers and 20 CE routers each needs 100 SIDs per VRF, or 2,000 per CE, for each address family. Per-VRF SIDs also keep working when a prefix moves from one CE to another on the same PE: the table changes, and the SID the rest of the network uses does not. With per-CE SIDs the PE has to advertise the route again with another SID.

A DX SID gives something in return. It sends the packet where the SID says, whatever the customer's table contains, which suits a dedicated hand-off to a firewall or a single router. It isn't limited to one neighbor either: the RFC lets a SID be bound to several, and a hash of the packet's headers picks one ([RFC 8986 §4.5](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.5)).

In these labs the choice is made for you. The code in FRR 10.4 that requests VPN SIDs asks only for the three DT behaviors. The kernel itself can run DX behaviors, and the module's host-steering series configures one by hand.

### `End.DT4` step by step at pe2

RFC 8986 §4.7 writes `End.DT4` as two short pieces of pseudocode, one for the SRH and one for the
packet inside. Follow `h1`'s ping arriving at `pe2` with destination `fc00:0:3:1::`, assuming that
SID is `End.DT4` for `cust-a`.

- **The SRH first.** If an SRH is present and `Segments Left` is not 0, the SID was not the last
  segment, which an `End.DT4` SID must be. `pe2` sends an ICMP Parameter Problem, code 0
  (erroneous header field), to the packet's source with the pointer on the Segments Left field, and
  discards the packet. Here `Segments Left` is 0, so `pe2` moves on to the next header.
- **Then the upper-layer header.** If it is type 4, IPv4, `pe2` removes the outer IPv6 header with
  all its extension headers, the SRH included. It sets the packet's table to `cust-a`'s IPv4 table,
  and does an ordinary IPv4 lookup of `192.168.2.10` there. Anything else goes to the `End` rule of
  §4.1.1, as described above.

The RFC calls `End.DT4` "equivalent to the per-VRF VPN label in MPLS". That comparison explains the
lookup: like a per-VRF label, the SID names a table, not a next hop, so `pe2` must do a second, IPv4
lookup to find `ce2`. `End.DX4` is "equivalent to the per-CE VPN label" (RFC 8986 §4.5): it names
one CE next hop itself, so no lookup is needed.

<details class="deeper"><summary>Going deeper: endpoint behavior codepoints, and SID allocation in FRR</summary>

**Codepoints.** BGP doesn't send a behavior's name; the SRv6 SID Information sub-TLV carries a
16-bit **Endpoint Behavior** number from the IANA registry that RFC 8986 §10.2 created. The service
behaviors in this lesson are `End.DX6` 16 (`0x0010`), `End.DX4` 17 (`0x0011`), `End.DT6` 18
(`0x0012`), `End.DT4` 19 (`0x0013`) and `End.DT46` 20 (`0x0014`). The transport behaviors IS-IS
advertises are lower: `End` is 1 and `End.X` is 5, with further values for their flavors that remove
the SRH at the penultimate or the last segment (RFC 8986 §4.16). Values 32768 to 34815 are for private use.

**Per-VRF or per-family SIDs.** FRR allocates service SIDs per VRF. Two commands choose how:

- `sid vpn per-vrf export auto`, in the VRF's `router bgp`, gives the VRF one SID for both address
  families. Zebra installs it as `End.DT46` (the running-lab output below shows one).
- `sid vpn export auto`, inside one address family, gives that family its own SID, an `End.DT4` or
  `End.DT6`.

 `auto` takes the SID from the locator pool Zebra manages, and `explicit X:X::X:X` asks
Zebra for a given value. 
If Zebra can't allocate the SID, the documentation says the VRF's
route export is blocked (FRR documentation, "L3VPN SRv6"), so the symptom to expect on the other PE is a
missing route. We read the 10.4.1 export code (vpn_leak_from_vrf_update in bgpd/bgp_mplsvpn.c) and did not run it. It attaches a SID when the VRF has a locator bound, and we found no check there that stops the export when there is none. If you do meet a VPN route without
a SID, look at the SID allocation on the PE that sent it.

**Which numbers you get.** That is Zebra's business, not the RFC's. For a locator like the one in these labs,
the 10.4 source starts at function 1, counts up, and hands out released values again before new ones
(zebra/zebra_srv6.c). So the number says only who asked first. Never write a filter or a
script that assumes a certain VRF has function 1.

</details>

**Where Linux differs.** The RFC wants an ICMP error for a wrong Segments Left or a wrong inner type. The Linux kernel drops such packets without sending one (net/ipv6/seg6_local.c). So a sender that has the wrong SID gets silence, not a hint. Look at the egress PE: packets arrive on the core interface and nothing leaves toward the customer.

## VRF isolation on Linux and FRR

On a Linux router running FRR, each VRF is a Linux VRF device tied to its own kernel routing table (for example, `vrftable 100` for `cust-a`). Two kernel details matter whenever you run SRv6 L3VPNs on Linux:

- **Strict VRF mode:** Linux refuses to install `End.DT4`, `End.DT6`, or `End.DT46` bound to a `vrftable` unless `net.vrf.strict_mode` is enabled. Strict mode guarantees a 1-to-1 mapping between VRF devices and kernel table IDs. So two customers can never share one table by accident.
- **Outer destination lookup:** when a customer packet arrives on a VRF-enslaved interface, Linux policy routing checks the VRF's table first. But the *outer* SRv6 destination (`fc00:0:3:1::`) lives in the `main` (underlay) table, not in the customer VRF. So an IPv6 policy rule matching the SRv6 locator block must send outer lookups to `main`, ahead of the VRF rule.

None of this comes from the RFC, which speaks only of "an IPv4 FIB table T" and leaves the rest to the implementation. The reasons are in the kernel's own history.

End.DT4 is built on the VRF device, which already forces a lookup into one table. Linux allows several VRF devices on one table by default, though, and then the kernel couldn't tell which VRF a packet belongs to. So the table must be bound to "one and only one VRF" ([the End.DT4 commit](https://github.com/torvalds/linux/commit/664d6f86868b)). The [strict-mode setting](https://github.com/torvalds/linux/commit/33306f1aaf82) enforces that.

<details class="deeper"><summary>Going deeper: kernel versions, and the two kinds of End.DT6</summary>

Which kernel you run decides which of these SIDs you can have. We compared the source of the releases:

| Kernel | What it adds |
|---|---|
| 5.9 | the strict-mode setting for VRFs |
| 5.11 | End.DT4, and End.DT6 bound to a VRF |
| 5.14 | [End.DT46](https://github.com/torvalds/linux/commit/8b532109bf88) |

On a kernel older than 5.14, the kernel has no code for a per-VRF End.DT46 SID, whatever FRR is configured to do. So check the kernel's route table and not only FRR.

End.DT6 comes in two forms. The older one names a plain routing table and needs no strict mode. The commit that added the second calls the first "legacy", because separating tenants with it takes extra routes and policy rules ([the End.DT6 commit](https://github.com/torvalds/linux/commit/20a081b7984c)). FRR 10.4 still installs the older form for End.DT6, and the VRF form for the other two. That is why the kernel prints the word table for one and vrftable for the others, and why only those two fail when strict mode is off.

Strict mode can't be switched on while two VRFs share a table: the kernel refuses with a "busy" error. Fix the shared table first.

**The Linux code.** The kernel's VRF decapsulation behaviors were written by Andrea Mayer of the University of Rome Tor Vergata. Linux could decapsulate into an IPv6 table (End.DT6) from kernel 4.14 on, but had no IPv4 counterpart. In December 2020 Mayer added the IPv4 one, End.DT4. The commit message says that a company had presented a multi-tenant data center built on SRv6 and reported that this behavior was missing ([the End.DT4 commit](https://github.com/torvalds/linux/commit/664d6f86868b)). Mayer had added the strict-mode setting a few months before ([the strict-mode commit](https://github.com/torvalds/linux/commit/33306f1aaf82)).

</details>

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
```show
title: "The rule, measured on pe1"
text: "A throwaway run of srv6-l3vpn-end-dt4-dt6 with the solutions in: pe1's IPv6 policy rules, the VRF setting, and where the outer destination resolves from inside cust-a."
scene:
  type: terminal
  host: pe1
  prompt: "pe1$"
  from: "throwaway run of srv6-l3vpn-end-dt4-dt6 solved, pe1: ip -6 rule, sysctl, ip -6 route get"
simplifies: "Output as printed, except pref medium cut from the end of the last line."
simulate:
  - caption: "Rules are tried from the lowest preference up. 999 sends anything in fc00::/32 to main, before rule 1000, the VRF (l3mdev) rule."
    run:
      cmd: ip -6 rule show
      out: |
        0:	from all lookup local
        999:	from all to fc00::/32 lookup main
        1000:	from all lookup [l3mdev-table]
        32766:	from all lookup main
      hl: {"999:	from all to fc00::/32 lookup main": ok}
  - caption: "Strict VRF mode is on, which Linux needs before it installs End.DT4, End.DT6 or End.DT46 bound to a VRF table."
    run:
      cmd: sysctl net.vrf.strict_mode
      out: |
        net.vrf.strict_mode = 1
      hl: {"= 1": ok}
  - caption: "Asked from inside cust-a, the outer destination still resolves through the IS-IS route in main, out eth1 towards p1."
    run:
      cmd: "ip -6 route get vrf cust-a fc00:0:3:1::"
      out: |
        fc00:0:3:1:: from :: via fe80::a8c1:abff:fe7a:7b6a dev eth1 proto isis src 2001:db8:0:1:: metric 20
      hl: {"proto isis": ok}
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

## Load sharing in the core: the flow label

Every packet between `pe1` and `pe2` has the same outer source and destination address, whatever
customer flow it carries. A core router that hashes only on the outer addresses would put all of
them on one link of an equal-cost group. IPv6 gives it something else to hash: the 20-bit **flow
label** in the fixed header, which the encapsulating node can fill with a value derived from the
inner packet's addresses and ports.

RFC 8754 §5.5 makes that the rule for SRv6. Take a packet that entered the domain from outside,
like a customer's packet arriving from `ce1`. The source node MUST set a flow label computed from
the inner packet, as RFC 6438 recommends for tunnel end points. Transit nodes MUST include the flow
label in their Equal-Cost Multi-Path (ECMP) hash. The RFC's reason: "if a flow label is not used,
the transit node would likely hash all packets between a pair of SR Edge nodes to the same link".

Linux gets this from a sysctl, `net.ipv6.seg6_flowlabel` (kernel documentation, seg6-sysctl). The
default, 0, copies the flow label of an inner IPv6 packet and sets 0 for an inner IPv4 packet; 1
computes a flow label from the inner packet; -1 always sets 0. On a Linux PE left at the default,
the IPv4 VPN traffic between two PEs therefore carries flow label 0, and a core that relies on the
flow label for its hash sees one flow. The lab's core has a single path, so nothing shows it there.

So Linux's default doesn't meet the RFC's MUST for IPv4 customers, and nothing warns you. The sign is a group of parallel core links where one is full and the others are nearly idle, although the customers' traffic is well mixed. Setting the value to 1 on the PEs is the fix.

## Keeping outsiders away from service SIDs

A service SID is a door into a customer's VRF: whatever arrives for `fc00:0:3:1::` is
decapsulated and routed inside `cust-a`. RFC 8754 §5.1 treats every SID as usable only inside the
**segment routing (SR) domain**, the set of routers run by one operator. It asks for two layers of
filters.

1. **At the edge.** Allocate all SIDs from one block and drop, on every external interface, any
   packet whose destination is in that block. In the labs every locator sits in `fc00:0::/32`
   (FRR's `block-len 32` on `fc00:0:3::/48`), so one entry matching `fc00:0::/32` on `pe1`'s and
   `pe2`'s customer-facing interfaces is enough. Without it, the RFC warns, the domain is open to
   the source-routing attacks RFC 5095 describes.
2. **On each node.** Inside the domain, drop packets addressed to a node's own SIDs unless their
   source is one of the domain's own interface addresses.

Why two layers, if the edge filter already keeps outsiders out? Because one forgotten interface is enough to undo it. The edge rule has to be right on every external interface of every edge router. The rule on each node still holds when one of them is missed, as long as nobody can fake an inside source address. So the RFC also asks for source address filtering at the edge ([RFC 8754 §7](https://www.rfc-editor.org/rfc/rfc8754.html#section-7)).

This isn't optional advice. RFC 9252 says an operator deploying SRv6 services MUST follow these considerations ([RFC 9252 §9.3](https://www.rfc-editor.org/rfc/rfc9252.html#section-9.3)). In MPLS the risk was smaller by nature, because a customer's plain IP packet can't carry a VPN label. Here it can carry the VPN's address. RFC 8754 calls the result **service theft**: someone outside uses a service without being authorized (RFC 8754 §7.2). For an L3VPN that means packets placed directly into another customer's network.

The filter is one line only if the addresses were planned for it. RFC 9602, October 2024, goes a step further and sets aside a block for SRv6 SIDs, 5f00::/16. Its stated reason is to make filtering at the domain's edge simpler, so that the domain can more easily "fail closed" ([RFC 9602 §5](https://www.rfc-editor.org/rfc/rfc9602.html#section-5)). The labs use a private block instead, and then the operator has to write the filter for that block.

Don't forget BGP. SIDs that leak to an outside peer tell an attacker exactly where to aim. RFC 9252 §9.2 therefore wants the usual filters on BGP attributes and internal prefixes at the border. It adds that a leak alone does little harm as long as the packet filters above hold.

The SRH also has an optional Hash-based Message Authentication Code (HMAC) TLV for when the source
of a segment list can't be trusted, such as a host (RFC 8754 §2.1.2, §5.2). Linux controls it per
interface with `seg6_require_hmac`, which by default accepts packets without one and checks those
that have one.

The HMAC doesn't replace the filters. It protects a segment list, and a best-effort VPN packet may have no SRH at all, so there is nothing to sign or check. And with Linux's default, an attacker simply leaves it out.

## Seen in a running lab

The pieces of an SRv6 L3VPN go in one on top of the other, and each needs the one before it. This is the order they appear in `pe1`'s running configuration at the end of `srv6-l3vpn-end-dt4-dt6`.

```show
title: Four layers, in the order pe1 needs them
text: "From pe1's show running-config in a throwaway run of srv6-l3vpn-end-dt4-dt6 with the solutions in. One lane per layer; each slot is a configuration line from that run."
scene:
  type: lanes
  lanes: [locator, IS-IS, BGP, cust-a]
  slots: [{cfg: "configured with"}, {gives: "gives"}]
  from: "throwaway run of srv6-l3vpn-end-dt4-dt6 solved: show running-config on pe1"
simplifies: "Interface, RD and RT lines are left out; the IPv6 address family of cust-a repeats the IPv4 lines."
simulate:
  - caption: "First the locator, in Zebra: a /48 carved as block 32 and node 16. Nothing is advertised yet."
    pins: {now: cfg}
    mark: {locator.cfg: {text: "prefix fc00:0:1::/48", tone: info}, locator.gives: {text: "a SID pool", tone: ok}}
  - caption: "IS-IS takes the locator. It advertises fc00:0:1::/48 so every router can reach it, and takes End and End.X SIDs from the pool."
    mark: {IS-IS.cfg: {text: "srv6 locator MAIN", tone: info}, IS-IS.gives: {text: "reachable /48", tone: ok}}
  - caption: "BGP in the default instance binds to the same locator and activates the VPNv4 and VPNv6 families towards pe2."
    mark: {BGP.cfg: {text: "srv6 locator MAIN", tone: info}, BGP.gives: {text: "VPN session to pe2", tone: ok}}
  - caption: "Last, the VRF exports its routes with sid vpn export auto. Only now does bgpd ask Zebra for End.DT4 and End.DT6 SIDs, and the routes leave with them."
    pins: {now: gives}
    mark: {cust-a.cfg: {text: "sid vpn export auto", tone: info}, cust-a.gives: {text: "service SIDs", tone: ok}}
```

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
SID `fc00:0:3:1::` and encapsulates (`mode encap`, H.Encaps) with it as the only segment. The IPv6
route `2001:db8:2::/64` uses the same SID: that is the saving `End.DT46` brings.

## What goes wrong and how you'd see it

- **Missing MP-BGP locator binding:** `pe1` and `pe2` establish internal BGP (iBGP) and exchange VPN prefixes. Yet no SRv6 SID exists for the VRF, because BGP was never pointed at Zebra's locator. FRR's documentation says the export is then blocked, so the customer routes are missing on the other PE. If they do appear, they carry no SID and can't be used for encapsulation. On the sending PE, the list of SRv6 SIDs shows no service SID.
- **Route Target mismatch:** `pe2` advertises `192.168.2.0/24` with an `End.DT4` SID into `VPNv4`, and `pe1` receives it in the global VPN table, but `pe1`'s VRF `cust-a` never imports it because its import RT differs.
- **Wrong decapsulation behavior:** a sender wraps an IPv4 packet toward a SID programmed as `End.DT6` instead of `End.DT4` or `End.DX4`. The core forwards the outer IPv6 packet cleanly to the egress node's ingress interface, and nothing leaves the customer-facing interface.
- **The locator has gone from the routing protocol:** the BGP session stays up and the VPN routes are still received, but the SID no longer resolves. The ingress PE drops the routes from its choice, and the customer's table loses them. Check the route to the locator before you touch BGP.
- **The core's MTU is too small:** small packets pass and full-size ones vanish. Allow at least 64 bytes above the customer's MTU with FRR's default encapsulation.
- **Unfiltered service SIDs at the edge:** `End.DT4`, `End.DT6`, and `End.DT46` inject decapsulated packets straight into a customer VRF. If the SRv6 locator block isn't filtered on customer-facing and external interfaces, an attacker can bypass VRF isolation entirely.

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
question: "pe1 shows the VPNv4 route from pe2 as valid and best, but cust-a's VRF has no 192.168.2.0/24. What is the likely cause?"
choices:
  - text: "cust-a's import Route Target doesn't match the RT pe2 exported"
    correct: true
    why: "Receiving a route into BGP and importing it into a VRF are separate steps; the RT decides the second."
  - text: "pe2's locator isn't advertised in IS-IS"
    why: "Then the SID wouldn't resolve, and unless a local policy steers traffic another way, the route could not be a valid best path on pe1 (RFC 9252 §5)."
  - text: "The Route Distinguishers differ"
    why: "RDs only keep prefixes unique; they don't control import."
```

## Summary

- One service SID replaces the two MPLS labels: the locator gets the packet to the egress PE, and the function names the customer's table.
- The core needs only plain IPv6 routes to the locators. The price is 40 bytes per packet without an SRH, or 64 with FRR's default, against 8 for two labels.
- The routes, Route Distinguishers and Route Targets stay as in MPLS VPNs. The RD keeps equal prefixes distinct, and the RT decides who imports a route.
- BGP carries the SID in the Prefix-SID attribute, together with its behavior and its structure. Transposition moves the function into the label field, so routes with different SIDs can share an UPDATE.
- The ingress PE must check that a SID resolves before the route may be used. A BGP session that stays up doesn't prove that the locator is reachable.
- The DT behaviors look the inner packet up in a table, one SID per VRF. The DX behaviors send it to a fixed next hop, one SID per customer router.
- On Linux the VRF behaviors need strict mode, and the outer destination has to be looked up in the main table, not in the customer's.
- A service SID is an address that others could send to, so the SID block must be filtered at every edge interface and again on each node.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Service SID | the egress PE's SID that does the job of the VPN label | Two MPLS labels collapsed into one IPv6 address |
| H.Encaps | the ingress behavior: push an outer IPv6 header with an SRH around the customer's packet | What pe1 builds, step by step |
| Route Distinguisher (RD) | 8 bytes put in front of a prefix so equal customer prefixes stay distinct in BGP | MP-BGP over IPv6: VPNv4 and VPNv6 |
| Route Target (RT) | a community on the route that decides which VRFs import it | MP-BGP over IPv6: VPNv4 and VPNv6 |
| BGP Prefix-SID attribute | path attribute 40, which carries the service SID and its details | How BGP advertises service SIDs (RFC 9252) |
| Transposition | moving the SID's function bits into the label field of the VPN route | Why Transposition exists (RFC 9252 §4) |
| Resolvability check | the ingress PE's test that something leads to the SID, before best-path selection | When the SID is bad: unreachable, malformed or invalid |
| End.DT4, End.DT6 | remove the outer headers and look the packet up in the VRF's IPv4 or IPv6 table | Service decapsulation behaviors (RFC 8986 §4) |
| End.DT46 | one SID for both families; the upper-layer header type, 4 or 41, picks the table | Service decapsulation behaviors (RFC 8986 §4) |
| End.DX4 | remove the outer headers and send the IPv4 packet to one fixed next hop | Service decapsulation behaviors (RFC 8986 §4) |
| Strict VRF mode | the Linux setting that allows only one VRF device per table | VRF isolation on Linux and FRR |
| Flow label | the IPv6 header field that core routers hash to spread flows over equal links | Load sharing in the core: the flow label |

## Check your understanding

1. In an SRv6 L3VPN across `pe1–p1–pe2`, what routing state does core router `p1` need in order to forward `cust-a`'s IPv4 traffic?

   <details class="deeper"><summary>Answer</summary>

   Only plain IPv6 routes to `pe1`'s and `pe2`'s `/48` locators (from IS-IS). `p1` needs no MPLS, no IPv4, no BGP, and no customer routes.

   </details>

2. How does RFC 9252 Transposition keep BGP from sending a separate `UPDATE` for every SID when a PE has many per-CE or per-pseudowire SIDs?

   <details class="deeper"><summary>Answer</summary>

   It puts only the shared Locator prefix in the BGP Prefix-SID attribute (with Function bits zeroed) and carries each SID's 16-bit Function inside the existing VPN NLRI label field. Routes with different SIDs then share the same Prefix-SID attribute, so those whose other attributes match pack into the same `UPDATE` (RFC 9252 §4).

   </details>

3. What happens if an IPv4 packet (`Next Header = 4`) is encapsulated toward a SID whose local behavior is `End.DT6`?

   <details class="deeper"><summary>Answer</summary>

   The egress node checks the upper-layer header type, sees IPv4 instead of IPv6, and doesn't decapsulate. RFC 8986 §4.6 hands it to the `End` rule of §4.1.1, which drops it (with an ICMPv6 Parameter Problem, code 4) unless local configuration allows that header type. It never reaches the IPv6 table.

   </details>

4. Why does `End.DT46` cut service SID state in half compared to `End.DT4` + `End.DT6`, and when might you still prefer `End.DX4`?

   <details class="deeper"><summary>Answer</summary>

   A dual-stack VRF needs only one `End.DT46` SID instead of separate IPv4 and IPv6 SIDs because `End.DT46` reads the upper-layer header type, 4 for IPv4 or 41 for IPv6, to pick the right table. You would still choose `End.DX4` when you need a dedicated cross-connect straight to one fixed IPv4 next hop (such as a specific CE or appliance) without a VRF FIB lookup.

   </details>

## Where you'll see this

- `srv6-host-steering-h-encaps-dt6`: `H.Encaps` and `End.DT6` for unrouted IPv6 subnets.
- `srv6-host-steering-h-encaps-dx4`: `H.Encaps` and `End.DX4` for IPv4 across an IPv6-only core.
- `srv6-l3vpn-mpbgp-locator`: IPv6 MP-BGP carrying VPNv4/VPNv6 and binding BGP to Zebra's locator.
- `srv6-l3vpn-end-dt4-dt6`: per-address-family `End.DT4` and `End.DT6` service SIDs, and the one-SID SRH FRR's default `H.Encaps` writes.
- `srv6-l3vpn-end-dt46`: consolidating both address families onto a single `End.DT46` SID per VRF.
- `srv6-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [draft-matsushima-spring-srv6-deployment-status-00](https://datatracker.ietf.org/doc/html/draft-matsushima-spring-srv6-deployment-status-00), March 2019, Matsushima (SoftBank) with authors from Cisco and Huawei: SoftBank's nationwide SRv6 network as part of its 5G rollout and China Telecom (Sichuan)'s multi-city network, both listing BGP VPN SRv6 extensions and END.DT4 (§2.1, §2.2)
- [RFC 9252 §1–§4](https://www.rfc-editor.org/rfc/rfc9252.html#section-4): July 2022; the underlay between the PEs only needs plain IPv6 forwarding (§1); one service SID in place of the VPN label, the SRv6 L3 Service TLV and its sub-TLVs, encoding SRv6 SID information in BGP, packing and the Transposition Scheme
- [RFC 9252 §5, §7, §9](https://www.rfc-editor.org/rfc/rfc9252.html#section-7): the two purposes of the service TLV, per-CE or per-VRF SIDs, the resolvability check (§5) and the 20-bit limit (§5.1); malformed and invalid SIDs (§7); security requirements for BGP services and the SRv6 data plane (§9.2, §9.3); behavior codepoints and unknown values (§3.1), SID structure rules (§3.2.1)
- [RFC 9252 errata](https://www.rfc-editor.org/errata/rfc9252): 7652 (transposed bits go in the high-order bits of the label field) and 7817 (the lengths may equal offset plus transposed length)
- [RFC 9819 §1](https://www.rfc-editor.org/rfc/rfc9819.html#section-1): July 2025, updates RFC 9252 on SIDs with arguments
- [draft-dawra-idr-srv6-vpn-00](https://datatracker.ietf.org/doc/html/draft-dawra-idr-srv6-vpn-00): March 13, 2017, the first draft for SRv6 VPNs in BGP, and its aim
- [draft-dawra-bess-srv6-services-01](https://datatracker.ietf.org/doc/html/draft-dawra-bess-srv6-services-01): July 3, 2019, the revision that adds the SID structure and transposition
- [RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html): BGP/MPLS VPNs, March 1999, Rosen and Rekhter, Cisco Systems
- [RFC 4364 §4.1, §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2): BGP/MPLS IP VPNs, February 2006; what the RD is for, one label per VRF or per attachment circuit, and the tunnel the design presupposes
- [RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3): routes with the same path attributes share one UPDATE
- [RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1): what was specific to IPv4 in BGP-4, and why the new attributes are optional and non-transitive
- [RFC 8950 §1](https://www.rfc-editor.org/rfc/rfc8950.html#section-1): IPv4 islands across an IPv6 core
- [RFC 7606 §1](https://www.rfc-editor.org/rfc/rfc7606.html#section-1): Revised Error Handling for BGP UPDATE Messages, August 2015; why a session reset is undesirable, treat-as-withdraw (§2)
- [RFC 8669 §6](https://www.rfc-editor.org/rfc/rfc8669.html#section-6): a malformed Prefix-SID attribute on a labeled unicast route is discarded and the route kept
- [RFC 8986 §3.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.2): a source can't infer the behavior from the function value; the Opaque codepoint (§8.3, §10.2)
- [RFC 8754 §7](https://www.rfc-editor.org/rfc/rfc8754.html#section-7): security considerations, source address filtering at the edge, service theft (§7.2)
- [RFC 9602 §5](https://www.rfc-editor.org/rfc/rfc9602.html#section-5): October 2024, the 5f00::/16 block for SRv6 SIDs and its reason
- [FRR 10.4 source, bgpd](https://github.com/FRRouting/frr/tree/stable/10.4/bgpd): bgp_attr.c (malformed Prefix-SID attributes), bgp_nht.c (tracking the rebuilt SID), bgp_mplsvpn.c and bgp_zebra.c (transposition, the DT behaviors BGP requests, the export path)
- [FRR 10.4 source, zebra](https://github.com/FRRouting/frr/tree/stable/10.4/zebra): zebra_srv6.c (order of function values), rt_netlink.c (table for End.DT6, vrftable for End.DT4 and End.DT46)
- [FRR commit 5779228ef4fa](https://github.com/FRRouting/frr/commit/5779228ef4fa): May 2026, checks the transposition values it receives
- Linux commits by Andrea Mayer: [VRF strict mode](https://github.com/torvalds/linux/commit/33306f1aaf82) (June 2020), [End.DT4](https://github.com/torvalds/linux/commit/664d6f86868b) and [End.DT6 with a VRF](https://github.com/torvalds/linux/commit/20a081b7984c) (December 2020), [End.DT46](https://github.com/torvalds/linux/commit/8b532109bf88) (June 2021)
- [Linux net/ipv6/seg6_local.c](https://github.com/torvalds/linux/blob/master/net/ipv6/seg6_local.c): the decapsulation behaviors drop without an ICMP error; releases 4.14 to 5.14 compared for the version table, with drivers/net/vrf.c in 5.8 and 5.9 for strict mode
- [RFC 8669](https://www.rfc-editor.org/rfc/rfc8669.html): the BGP Prefix-SID attribute (Path Attribute Type 40)
- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760.html): Multiprotocol Extensions for BGP, `MP_REACH_NLRI`
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950.html): IPv4 routes with an IPv6 next hop (Extended Next Hop)
- [RFC 8986 §4.1.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.1.1): an upper-layer header that local configuration doesn't allow gets ICMPv6 Parameter Problem, code 4
- [RFC 8986 §5.1, §5.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-5.1): `H.Encaps` steps S01–S06, `H.Encaps.Red`, the SRH that MAY be omitted for one segment
- [RFC 8986 §4.5–§4.8, §10.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.5): `End.DX4` (the per-CE label), `End.DT6`, `End.DT4` (pseudocode, ICMP Parameter Problem code 0 when Segments Left isn't 0), `End.DT46`; endpoint behavior codepoints
- [RFC 8754 §2, §4.2, §5.1, §5.3, §5.5](https://www.rfc-editor.org/rfc/rfc8754.html#section-5): SRH format, transit nodes don't inspect the SRH, securing the SR domain, MTU, flow label and ECMP
- [RFC 8200 §4.5](https://www.rfc-editor.org/rfc/rfc8200.html#section-4.5): only source nodes fragment
- [RFC 2473](https://www.rfc-editor.org/rfc/rfc2473.html): generic packet tunneling in IPv6, Next Header 4 and 41, tunnel MTU
- [RFC 6437](https://www.rfc-editor.org/rfc/rfc6437.html), [RFC 6438](https://www.rfc-editor.org/rfc/rfc6438.html): the IPv6 flow label, and using it for ECMP in tunnels
- [RFC 5095](https://www.rfc-editor.org/rfc/rfc5095.html): Routing Header Type 0 deprecated over source-routing attacks
- [FRR 10.4, BGP: SRv6 L3VPN](https://docs.frrouting.org/en/stable-10.4/bgp.html): `encap-behavior <H_Encaps|H_Encaps_Red>` (default adds an SRH), `sid vpn per-vrf export`, `sid vpn export`, export blocked without a SID
- [Linux kernel, Documentation/networking/seg6-sysctl.rst](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_flowlabel` (-1, 0 default, 1), `seg6_require_hmac`
- [Linux net/ipv6/seg6_iptunnel.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_iptunnel.c): `seg6_do_srh_encap()` copies the inner Hop Limit into the outer header (IPv6) or uses `ip6_dst_hoplimit()` (IPv4); `seg6_input()` encapsulates before forwarding
