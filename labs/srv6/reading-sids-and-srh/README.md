# SRv6 SIDs, IS-IS TLVs, and the Segment Routing Header

The primer introduced Segment Routing over IPv6 (SRv6) in broad strokes. Routers write forwarding instructions as 128-bit Internet Protocol version 6 (IPv6) addresses and chain them inside an extension header. Before you configure locators and watch packets cross the backbone, this lesson goes deeper into the exact machinery:

- how a Segment Identifier (SID) is sliced up;
- how Intermediate System to Intermediate System (IS-IS) floods those pieces;
- what every byte of the Segment Routing Header (SRH) means;
- how a headend puts packets into an SRv6 path.

## Anatomy of a 128-bit SRv6 SID

A traditional IPv6 address names a single interface on a single host. An SRv6 SID names an **instruction** on a specific router. Think of a street address with a delivery note. The postal network reads only the street and building, to carry the envelope to the right front door. Only the person at that door reads the delivery note.

Request for Comments (RFC) 8986 §3.1 divides every 128-bit SID into three logical fields, with the Locator split further into Block and Node:

```figure
type: address
title: "r2's SID fc00:0:2:1:: split into its fields"
note: "SID format from RFC 8986 §3.1; this lab's structure is 32/16/16/0."
address: "fc00:0:2:1::"
parts:
  - {name: Block, bits: 32, group: Locator, about: "Locator Block: fc00:0000, shared across the SRv6 domain"}
  - {name: Node, bits: 16, group: Locator, about: "Locator Node: 0002, unique to r2"}
  - {name: Function, bits: 16, highlight: true, about: "0001: a local opcode meaningful only on r2"}
  - {name: "No argument: all zero", bits: 64, about: "0 argument bits here; RFC 8986 §3.1: bits after locator, function and argument must be zero"}
```

Take a concrete SID on router `r2`: **`fc00:0:2:1::`**.

- **Locator (`fc00:0:2::/48`, 48 bits):** the routable prefix that belongs to `r2`. It has two parts: a 32-bit **Locator Block** (`fc00:0000`) shared across the whole SRv6 domain, and a 16-bit **Locator Node** (`0002`) unique to `r2`. Every router in the network installs one `/48` IPv6 route pointing toward `r2`. Even a router that has never heard of SRv6 can forward `fc00:0:2:1::`, by ordinary IPv6 Longest-Prefix Match (LPM).
- **Function (`0001`, 16 bits):** a local opcode, meaningful only on `r2`. Function `0000` (`fc00:0:2::`) is `r2`'s node endpoint (`End`). Function `0001` (`fc00:0:2:1::`) might be a cross-connect out of one specific neighbor link (`End.X`), or a Virtual Private Network (VPN) table lookup (`End.DT4`).
- **Argument (`0` bits in classic SRv6):** optional per-packet data carried in the trailing bits. Classic `End` and `End.X` leave these bits zero. Micro-SIDs (covered in a later lesson) reuse them to pack in more instructions.

Any router or host that can reach the Locator Block can invoke a router's internal instructions. So operators allocate all locators from one contiguous prefix, and drop packets aimed at that block at every untrusted domain border (RFC 8754 §5.1). Labs commonly use `fc00::/7` Unique Local IPv6 Unicast Addresses (ULAs), defined in RFC 4193. For production networks, RFC 9602 reserves a dedicated **`5f00::/16`** prefix just for SRv6 SIDs. Border filters for it then never collide with ordinary ULA or global unicast space.

Step through r2's SIDs from the outside in: the locator gets a packet to r2, the function picks the instruction, and the border keeps outsiders away from both.

```show
title: Locator, function, and a border filter
text: Step through packets for r2's End SID and End.X SID, then one from outside the domain.
simplifies: Function 1 is shown as r2's End.X toward r4. h1 stands in for an untrusted outside source in the last step, with r1 as the border router.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
tables:
  "r2's local SIDs":
    columns: [SID, function, behavior]
    rows:
      - ["fc00:0:2::", "0000", "End"]
      - ["fc00:0:2:1::", "0001", "End.X toward r4"]
simulate:
  - caption: "r1 forwards a packet for fc00:0:2:1:: by longest-prefix match on fc00:0:2::/48, like any IPv6 packet. It doesn't read the function."
    send: [{path: [r1, r2], label: "dst fc00:0:2:1::", color: "#e8590c"}]
  - caption: r2 owns the locator, finds function 0001 in its local SID table and runs End.X, sending the packet out its link facing r4.
    ports: {r2:r4: {text: End.X, tone: info}}
    send: [{path: [r2, r4], label: "End.X", color: "#e8590c"}]
  - caption: Anyone who can reach the block could invoke r2's instructions. So the border router drops packets from outside whose destination is inside the SID block, fc00:0::/32 here.
    ports: {r1:h1: {text: drop SID block, tone: bad}}
    send: [{path: [h1, r1], label: "dst fc00:0:2:1::", color: "#c92a2a", drop: "SID block filtered"}]
```

```quiz
question: "In fc00:0:2:1::, which bits does a transit router like r1 use to forward the packet?"
choices:
  - text: "The 48-bit locator, fc00:0:2::/48, by ordinary longest-prefix match"
    correct: true
    why: "The locator is a routable prefix. Only r2, which owns it, looks at the function bits."
  - text: "All 128 bits, as a host route"
    why: "Nobody installs per-SID host routes; one /48 per router covers all its SIDs."
  - text: "Only the function, 0001"
    why: "The function means nothing outside r2."
```

```quiz
question: "Why should border routers drop outside packets addressed into the SID block?"
choices:
  - text: "Any packet that reaches a router's SID runs that router's instruction, so outsiders could steer or inject traffic"
    correct: true
    why: "SIDs are reachable addresses. Filtering the whole block at untrusted borders (RFC 8754 §5.1) keeps instructions internal."
  - text: "Because SID addresses are private and not routable"
    why: "They are routable inside the domain; that's exactly why outsiders must be filtered."
  - text: "To save bandwidth"
    why: "It's a security control, not a bandwidth one."
```

## How IS-IS advertises SRv6 (RFC 9352)

IS-IS carries an ordinary IPv6 prefix in the IPv6 Reachability Type-Length-Value (TLV) record, TLV 236. That tells neighbors only that a subnet lives on a router. It cannot tell them three things an SRv6 network needs:

- that the prefix is an SRv6 locator;
- how its 128 bits divide into Block, Node, and Function;
- what hardware limits the router has when it parses extension headers.

RFC 9352 adds four pieces to each router's Link-State Packet (LSP):

| Advertisement | Where it sits | RFC 9352 | What it tells the domain |
|---|---|---|---|
| **SRv6 Capabilities** | Sub-TLV 25 in Router Capability TLV 242 | §2 | Router supports SRv6, plus capability flags such as the Operations, Administration, and Maintenance (OAM) O-bit |
| **SRv6 Node Maximum SID Depth (MSD)** | Sub-TLV 23 in TLV 242 (RFC 8491) | §4 | Hardware/software parser limits: types 41 (`SRH Max SL`), 42 (`SRH Max End Pop`), 44 (`SRH Max H.Encaps`), and 45 (`SRH Max End D`) |
| **SRv6 Locator** | Top-level TLV 27 | §7 | The router's `/48` locator, metric, and algorithm (`0` = Shortest Path First (SPF)), carrying nested **SRv6 End SID** (sub-TLV 5) and **SID Structure** (sub-sub-TLV 1) |
| **SRv6 End.X SID** | Sub-TLV 43 in Extended IS Reachability TLV 22 | §8.1 | One adjacency SID per active neighbor link, with flags (`B` Backup, `S` Set, `P` Persistent), algorithm, weight, and SID Structure |

Every router also advertises its locator prefix in the standard **IPv6 Reachability TLV 236**. RFC 9352 §5 says locators for algorithms 0 and 1 SHOULD be advertised there, and Flex-Algo locators SHOULD NOT be. When the same prefix arrives in both TLVs, RFC 9352 §5 makes TLV 236 win for the forwarding entry. So SRv6-capable and legacy routers forward it the same way.

That dual advertisement lets a network migrate step by step. Legacy IPv6 routers ignore TLV 27 and install the `/48` from TLV 236. They still forward SRv6 packets across the core toward the router that owns the locator.

The **MSD** values matter because each router tells the domain how deep it can read and process an SRH. The numbers depend on the platform and software, so read them from the advertisement rather than assuming. Suppose a headend or controller pushes an SRH with 8 segments toward a router advertising `SRH Max SL = 5`. That router has said it can't handle it. Depending on the platform, the packet may be dropped or handled on a slower path, so a controller should never build such a path.

<details class="deeper"><summary>Going deeper: r2's SRv6 Locator TLV, byte by byte</summary>

The locator TLV is built like a prefix advertisement with SIDs hanging off it. For r2's locator
`fc00:0:2::/48` with its `End` SID `fc00:0:2::` and a 32/16/16/0 structure, the fields are
(RFC 9352 §7.1, §7.2, §9):

| Field | Size | r2's value | Meaning |
|---|---|---|---|
| Type, Length | 1 + 1 | 27, variable | SRv6 Locator TLV |
| Reserved + topology | 2 | 0 | Multi-Topology Identifier 0, the default topology |
| Metric | 4 | e.g. 0 | added to the SPF distance to r2, like a prefix metric |
| Flags | 1 | 0 | only the D (down) bit is defined, set when a prefix is leaked downward between levels |
| Algorithm | 1 | 0 | plain SPF; 128–255 would be a Flex-Algo locator |
| Loc-Size | 1 | 48 | locator length in bits |
| Locator | 6 | `fc 00 00 00 00 02` | only as many bytes as the length needs |
| Sub-TLV-len | 1 | variable | |
| End SID sub-TLV 5 | 1 + 1 + 1 + 2 + 16 + ... | flags 0, behavior `0x0001`, SID `fc00:0:2::` | |
| SID Structure sub-sub-TLV 1 | 1 + 1 + 4 | `20 10 10 00` | Block 32, Node 16, Function 16, Argument 0 bits |

The **Endpoint Behavior** field is a 2-byte code from the registry in RFC 8986 §10.2:
1 = `End`, 2 = `End` with Penultimate Segment Pop (PSP), 5 = `End.X`, 17 = `End.DX4`, 18 = `End.DT6`, 19 = `End.DT4`,
20 = `End.DT46`. That number is how `show isis database detail` knows to print a behavior name.

**Two rules that surprise people.** First, RFC 9352 §5 says SIDs received from other routers are
*not* installed as routes: only the locator is. A router forwards `fc00:0:2:1::` because of the
`/48`, not because it learned the SID. Second, the `End.X` SID is not in TLV 27 at all; it rides
in the neighbor's entry in TLV 22 (sub-TLV 43), because it belongs to a link, not to the router.

</details>

Step through r2's LSP as a real run printed it, and how a router that ignores the SRv6 parts still forwards.

```show
title: r2 advertises its locator twice
text: "A throwaway run of srv6-locators-sids-isis-sids with the solutions in: r2's own LSP, show isis database detail r2.00-00, as the nesting it describes."
scene:
  type: tree
  from: "throwaway run of srv6-locators-sids-isis-sids solved, r2: show isis database detail r2.00-00"
  nodes:
    - {id: lsp, label: "r2's LSP (r2.00-00)"}
    - {id: cap, parent: lsp, label: "Router Capability (242)"}
    - {id: srv6, parent: cap, label: "SRv6 capability, O:0"}
    - {id: n1, parent: lsp, label: "link to r1 (TLV 22)"}
    - {id: x1, parent: n1, label: "End.X fc00:0:2:2::"}
    - {id: n4, parent: lsp, label: "link to r4 (TLV 22)"}
    - {id: x4, parent: n4, label: "End.X fc00:0:2:1::"}
    - {id: n3, parent: lsp, label: "link to r3 (TLV 22)"}
    - {id: x3, parent: n3, label: "End.X fc00:0:2:3::"}
    - {id: r236, parent: lsp, label: "fc00:0:2::/48 (TLV 236)"}
    - {id: loc, parent: lsp, label: "fc00:0:2::/48 (TLV 27)"}
    - {id: end, parent: loc, label: "End SID fc00:0:2::"}
    - {id: st, parent: end, label: "structure 32/16/16/0"}
simplifies: "Hostname, area, other IPv6 prefixes and the SID structure under each End.X are left out. TLV numbers are the standard ones (RFC 9352, RFC 5308); FRR prints names, not numbers."
simulate:
  - caption: "The Router Capability says r2 does SRv6. O:0 means r2 does not claim support for the SRH O-flag, the OAM marking of RFC 9259."
    mark: {srv6: info}
  - caption: "Each neighbor entry carries an End.X SID: one function per link. fc00:0:2:2:: means 'leave r2 towards r1'."
    mark: {x1: info, x4: info, x3: info}
  - caption: "The same /48 appears twice. TLV 27 is the SRv6 Locator, with r2's End SID and its structure (block 32, node 16, function 16, argument 0) underneath."
    mark: {loc: ok, end: ok}
  - caption: "TLV 236 is the ordinary IPv6 reachability entry, metric 0. A router that does not understand TLV 27 still installs this route, so it can forward SRv6 packets towards r2 without knowing they are SRv6."
    mark: {r236: ok}
```

```quiz
question: "Why does every SRv6 router advertise its locator in TLV 236 as well as TLV 27?"
choices:
  - text: "So legacy IPv6 routers that ignore TLV 27 still install a route to the locator and forward SRv6 traffic"
    correct: true
    why: "The dual advertisement allows incremental migration: transit routers need only IPv6."
  - text: "Because TLV 27 can't carry a prefix"
    why: "TLV 27 does carry the locator prefix, with its SID structure; TLV 236 is for routers that don't understand it."
  - text: "To advertise two different locators"
    why: "It's the same /48 in both TLVs."
```

```quiz
question: "r4 advertises SRH Max SL = 5. A controller wants to send it packets with an 8-segment SRH. What's the risk?"
choices:
  - text: "r4's hardware may not process that many segments at line rate"
    correct: true
    why: "MSD values advertise parser limits so headends and controllers can build paths every router can handle."
  - text: "r4 will rewrite the SRH to 5 segments"
    why: "Routers don't truncate SRHs; they process what they can or drop."
  - text: "None: MSD only applies to Multiprotocol Label Switching (MPLS)"
    why: "RFC 9352 defines SRv6 MSD types (41, 42, 44, 45) exactly for SRH limits."
```

## Endpoint behaviors: End and End.X

When a router receives an IPv6 packet whose destination address matches one of its own local SIDs, it executes the behavior bound to that SID instead of doing a plain destination lookup:

- **`End` (Endpoint, RFC 8986 §4.1):** the SRv6 equivalent of a Node-SID.
  - If `Segments Left > 0`, the router decrements `Segments Left` by 1 and copies `Segment List[Segments Left]` into the IPv6 destination address. Then it forwards the packet using its normal IPv6 Forwarding Information Base (FIB).
  - If `Segments Left == 0`, it stops processing the SRH and hands the next header to local processing. RFC 8986 §4.1.1 accepts only the types local configuration allows. That is typically Internet Control Message Protocol for IPv6 (ICMPv6), so a SID can be pinged. Anything else gets an ICMPv6 Parameter Problem, code 4 (SR Upper-layer Header Error).
- **`End.X` (Endpoint with Layer 3 cross-connect, RFC 8986 §4.2):** the SRv6 equivalent of an Adjacency-SID. It does the same `Segments Left` decrement and destination-address update. Then it forwards the packet **directly out of one specific neighbor interface**, bypassing the IPv6 FIB completely. That lets a sender force traffic across a high-metric link that shortest-path routing would never choose.

<details class="deeper"><summary>Going deeper: the End pseudocode, check by check</summary>

RFC 8986 §4.1 spells `End` out as numbered lines, and the order matters: every check runs before
anything in the packet changes.

1. Segments Left is 0: stop reading the SRH and process the next header (see §4.1.1 above).
2. Hop Limit is 1 or less: drop, send ICMPv6 Time Exceeded (code 0) to the source.
3. Compute `max_LE = Hdr Ext Len / 2 − 1`. If Last Entry is larger than `max_LE`, or Segments Left
   is larger than Last Entry + 1, the header is inconsistent: drop, send ICMPv6 Parameter Problem
   (code 0) pointing at the Segments Left field.
4. Decrement Hop Limit and Segments Left, copy Segment List[Segments Left] into the destination
   address, and look the new destination up in the *same* routing table the packet arrived in.

`End.X` (§4.2) runs the same lines but replaces step 4's lookup with "send it to this Layer 3
neighbor", so the path it takes is pinned to one link rather than chosen by the routing table.

</details>

Step through the same SRH arriving at r2 twice: once with r2's End SID active, once with its End.X SID.

```show
title: End follows the FIB, End.X follows one link
text: Step through End and End.X on r2 for a packet whose next segment is r4's End SID.
simplifies: The r2–r4 link has a high metric in this example, so r2's FIB route to r4 runs via r3.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
tables:
  "At r2":
    columns: [active SID, Segments Left, next destination, egress]
    rows: []
simulate:
  - caption: With End active, r2 decrements Segments Left, copies r4's SID into the destination and looks it up in its FIB. The shortest path to r4 goes via r3.
    tables: {"At r2": {set: [["End fc00:0:2::", "1 → 0", "fc00:0:4::", "FIB: via r3"]]}}
    send:
      - {path: [r1, r2], label: "dst fc00:0:2::", color: "#e8590c"}
      - {path: [r2, r3, r4], label: "dst fc00:0:4::", color: "#e8590c", at: 0.8}
  - caption: With End.X active, r2 does the same decrement and copy, then skips the FIB and sends the packet out its link facing r4.
    tables: {"At r2": {set: [["End.X fc00:0:2:1::", "1 → 0", "fc00:0:4::", "r2–r4 link"]]}}
    ports: {r2:r4: {text: End.X, tone: info}}
    send:
      - {path: [r1, r2], label: "dst fc00:0:2:1::", color: "#2b8a3e"}
      - {path: [r2, r4], label: "dst fc00:0:4::", color: "#2b8a3e", at: 0.8}
```

```quiz
question: "When would a headend use r2's End.X SID instead of its End SID?"
choices:
  - text: "To force traffic across one specific link from r2, even one shortest-path routing would never choose"
    correct: true
    why: "End.X bypasses the FIB and sends the packet out its bound interface, like an Adjacency-SID."
  - text: "To make r2 deliver the packet locally"
    why: "Neither End nor End.X delivers locally while segments are left; they both move on."
  - text: "To save a segment"
    why: "Both use one segment; the difference is how r2 forwards afterwards."
```

## Inside the Segment Routing Header (RFC 8754)

An IPv6 header holds only one 128-bit destination address. To carry an explicit multi-hop path, RFC 8754 defines the **Segment Routing Header (SRH)** as an IPv6 Routing Extension Header (`Next Header = 43` in the preceding IPv6 header, `Routing Type = 4`).

### Why IPv6 source routing had to start again

The IPv6 specification, RFC 2460, included source routing: its Type 0 Routing Header (RH0) let a sender list addresses for its packet to visit. In April 2007, at the CanSecWest security conference in Vancouver, Biondi and Ebalard presented "IPv6 Routing Header Security", which brought RH0's risks wide attention. One packet could be built to bounce back and forth many times between two routers that processed RH0, loading the whole path between them. RFC 5095 reports an 88-fold amplification. In December 2007 RFC 5095 deprecated RH0: a node must no longer act on it.

When segment routing came to IPv6 it got a new routing type, 4, and a fence around it. RFC 8754 (March 2020) makes the decision: **a segment list is trusted only inside an SR domain. Nodes outside the domain can't use its SIDs, and the domain's edges filter packets aimed at them.** The optional HMAC TLV in the figure below goes further: a router can check that the segment list wasn't changed after it was written. RFC 8754 says that implementing its protections in full blocks the attacks RFC 5095 documents.

```show
title: "From a bouncing packet to a fenced domain"
text: Step through the RH0 amplification of 2007, then the same trick against an SR domain with RFC 8754's filtering.
simplifies: "Four nodes; the real attack listed the two routers many times over in one header. Addresses, the ICMP error and the HMAC check are not shown."
stage:
  nodes:
    x: {at: [40, 130], kind: host, label: "outside host"}
    e: {at: [240, 130], label: "edge"}
    a: {at: [440, 40], label: "router A"}
    b: {at: [440, 220], label: "router B"}
  links: [x-e, e-a, e-b, a-b]
simulate:
  - caption: "2007: the outside host sends one packet with an RH0 that lists A, B, A, B and so on."
    send: [{path: [x, e, a], label: "RH0: A, B, A, B…", color: "#e8590c"}]
  - caption: "Each router that processes RH0 sends it on to the next address in the list, so the packet crosses the A–B link again and again. RFC 5095 measured 88 times the traffic sent."
    send:
      - {path: [a, b], label: "bounce", color: "#c92a2a"}
      - {path: [b, a], label: "bounce", color: "#c92a2a", at: 0.3}
      - {path: [a, b], label: "bounce", color: "#c92a2a", at: 0.6}
    ports: {a:b: {text: "amplified", tone: bad}}
  - caption: "December 2007: RFC 5095 deprecates RH0. Routers stop acting on it."
    ports: {a:b: {text: "RH0 not processed", tone: muted}}
  - caption: "RFC 8754, 2020: the SRH is trusted only inside the SR domain. The edge drops outside packets aimed at the domain's SIDs, so in the end only routers inside can write a segment list."
    send: [{path: [x, e], label: "SRH to a domain SID", color: "#c92a2a", drop: "filtered at the edge"}]
    ports: {x:e: {text: "outside the SR domain", tone: ok}}
```

```figure
type: header
title: Segment Routing Header with a segment list and optional TLVs
note: "Layout from RFC 8754 §2."
fields:
  - {name: Next Header, bits: 8, about: "Type of the header that follows the SRH"}
  - {name: Hdr Ext Len, short: HEL, bits: 8, about: "SRH length in 8-byte units, not counting the first 8 bytes"}
  - {name: Routing Type, bits: 8, value: 4, about: "4 means Segment Routing Header"}
  - {name: Segments Left, short: SL, bits: 8, highlight: true, about: "Index of the active segment; counts down toward 0"}
  - {name: Last Entry, bits: 8, about: "Index of the last list entry, which holds the path's first segment"}
  - {name: Flags, bits: 8, about: "No flags defined yet; sent as 0, ignored on receipt"}
  - {name: Tag, bits: 16, about: "Optional label grouping packets that share a property"}
  - {name: "Segment List [0]", bits: 128, about: "The final segment of the path (the list is stored in reverse order)"}
  - {name: "Segment List [1]", bits: 128, about: "The segment before the final one"}
  - {name: "Segment List [n]", bits: 128, about: "The first segment of the path, at index Last Entry"}
  - {name: Optional TLVs, bits: var, about: "Type-Length-Value extras, such as the Hash-based Message Authentication Code (HMAC) TLV"}
```

Every field in the 8-byte fixed header plus segment list has an exact job:

- **Next Header (8 bits):** identifies the header immediately following the SRH — `58` for ICMPv6, `6` for Transmission Control Protocol (TCP), `41` for an encapsulated inner IPv6 packet, or `4` for an encapsulated inner IPv4 packet.
- **Hdr Ext Len (8 bits):** length of the SRH in **8-octet units, excluding the first 8 octets**. Because each 128-bit SID is 16 bytes (two 8-octet units), an SRH with *k* segments and no optional TLVs has `Hdr Ext Len = 2 × k`. A 2-SID SRH has `Hdr Ext Len = 4` (total 40 bytes); a 3-SID SRH has `Hdr Ext Len = 6` (total 56 bytes).
- **Routing Type (8 bits):** always **`4`** for SRv6. (Routing Type 0 was deprecated by RFC 5095 because of source-routing amplification attacks.)
- **Segments Left (8 bits):** index of the **currently active segment** in `Segment List[]`, counting down toward `0` as the packet progresses.
- **Last Entry (8 bits):** index of the **first** segment in the path (zero-based, so `k - 1` for *k* segments). Because `Segment List[]` is stored in **reverse order**, `Segment List[0]` is always the final segment and `Segment List[Last Entry]` is the first.
- **Flags (8 bits):** currently unused (must be zero on transmit and ignored on receipt).
- **Tag (16 bits):** optional class marker grouping packets that share properties (such as a traffic-engineering policy class).
- **Optional TLVs:** variable-length metadata after the segment list, such as the **Hash-based Message Authentication Code (HMAC) TLV (Type 5, RFC 8754 §2.1.2)** that cryptographically signs the SRH so border routers can verify who inserted it.

## Tracing a packet hop by hop

Suppose host `h1` (`2001:db8:1::10`) sends an ICMPv6 echo to `h2` (`2001:db8:2::10`) through two waypoints: `r3`'s `End` SID (`fc00:0:3::`) and `r4`'s `End` SID (`fc00:0:4::`). The reversed segment list has 3 entries:

- `[0] = 2001:db8:2::10`, the final destination;
- `[1] = fc00:0:4::`;
- `[2] = fc00:0:3::`, the first segment.

So `Last Entry = 2` and `Hdr Ext Len = 6` (56 bytes total).

```mermaid
sequenceDiagram
  participant h1
  participant r1 as r1 (transit)
  participant r3 as r3 (End)
  participant r4 as r4 (End)
  participant h2
  h1->>r1: DA=fc00:0:3:: · SL=2
  Note over r1: Not local SID, LPM fc00:0:3::/48<br/>SRH untouched
  r1->>r3: DA=fc00:0:3:: · SL=2
  Note over r3: End: SL 2→1, DA=List[1]
  r3->>r4: DA=fc00:0:4:: · SL=1
  Note over r4: End: SL 1→0, DA=List[0]
  r4->>h2: DA=2001:db8:2::10 · SL=0
```

Notice three subtle rules in that sequence:

1. **Transit routers never inspect the SRH (RFC 8754 §4.2).** On `r1`, `fc00:0:3::` is not a local SID, so `r1` forwards purely on `fc00:0:3::/48` in its IPv6 FIB without parsing extension headers.
2. **Final hosts ignore an SRH with `Segments Left = 0` (RFC 8200 §4.4).** `h2` may know nothing about SRv6. That's fine: RFC 8200 requires every IPv6 stack to skip any Routing Header whose `Segments Left` is `0`, and deliver the inner payload normally.
3. **Return paths are independent.** Unless `h2` also has an SRv6 policy, its echo replies follow normal shortest-path IPv6 routing back to `h1`, producing an asymmetric path.

Step through the lesson's trace with the SRH fields at every hop.

```show
title: h1 to h2 via r3's End and r4's End
text: Step through Segments Left and the destination address as the packet crosses r1, r3 and r4.
simplifies: The SRH is inserted by h1 itself; the reply is not shown until the last step.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
tables:
  "SRH (Last Entry 2, Hdr Ext Len 6)":
    columns: [field, value]
    rows:
      - ["List [2]", "fc00:0:3::"]
      - ["List [1]", "fc00:0:4::"]
      - ["List [0]", "2001:db8:2::10"]
simulate:
  - caption: h1 sends with Segments Left 2, so List [2], r3's End SID, is the destination.
    tables: {"SRH (Last Entry 2, Hdr Ext Len 6)": {set: [[Segments Left, "2"], [destination, "fc00:0:3::"]]}}
    send: [{path: [h1, r1], label: "dst fc00:0:3:: SL 2", color: "#e8590c"}]
  - caption: "fc00:0:3:: isn't one of r1's SIDs, so r1 forwards on its /48 route without parsing the SRH."
    send: [{path: [r1, r3], label: "dst fc00:0:3:: SL 2", color: "#e8590c"}]
  - caption: r3 runs End. Segments Left becomes 1 and List [1], r4's End SID, becomes the destination.
    tables: {"SRH (Last Entry 2, Hdr Ext Len 6)": {set: [[Segments Left, "1"], [destination, "fc00:0:4::"]]}}
    send: [{path: [r3, r4], label: "dst fc00:0:4:: SL 1", color: "#e8590c"}]
  - caption: r4 runs End. Segments Left becomes 0 and h2's own address is the destination. h2 skips a Routing Header with Segments Left 0 and reads the echo.
    tables: {"SRH (Last Entry 2, Hdr Ext Len 6)": {set: [[Segments Left, "0"], [destination, "2001:db8:2::10"]]}}
    send: [{path: [r4, h2], label: "dst h2 SL 0", color: "#e8590c"}]
  - caption: h2 has no SRv6 policy, so its reply follows plain shortest-path IPv6 back, a different path.
    send: [{path: [h2, r4, r2, r1, h1], label: "echo reply", color: "#c2255c"}]
```

```quiz
question: "An SRH carries 4 segments and no TLVs. What are Hdr Ext Len and Last Entry?"
choices:
  - text: "Hdr Ext Len 8 and Last Entry 3"
    correct: true
    why: "Each 16-byte SID is two 8-octet units, so 2 × 4 = 8; Last Entry is the zero-based index of the first segment, 4 − 1 = 3."
  - text: "Hdr Ext Len 4 and Last Entry 4"
    why: "Hdr Ext Len counts 8-octet units, two per SID, and Last Entry is zero-based."
  - text: "Hdr Ext Len 72 and Last Entry 0"
    why: "Hdr Ext Len isn't in bytes, and entry 0 is the last segment, not the first."
```

```quiz
question: "h2 knows nothing about SRv6 but receives a packet with an SRH and Segments Left 0. What does it do?"
choices:
  - text: "Skips the Routing Header and processes the payload normally"
    correct: true
    why: "RFC 8200 makes every IPv6 stack ignore a Routing Header whose Segments Left is 0."
  - text: "Drops it with an ICMPv6 Parameter Problem"
    why: "That happens for an unknown Routing Type with Segments Left above 0, not at 0."
  - text: "Sends it back to r4"
    why: "Hosts don't return packets to the last router; it is delivered."
```

## Endpoint flavors: popping and decapsulating the SRH

In the trace above, `h2` still received a 56-byte SRH with `Segments Left = 0`. That causes two problems. Some firewalls drop IPv6 Routing Headers. And leaking internal router SIDs out to customer hosts exposes the topology. RFC 8986 §4.16 defines three optional **flavors** for `End` and `End.X` SIDs that control when the SRH or outer header is removed:

- **Penultimate Segment Pop (PSP):** the second-to-last segment decrements `Segments Left` from `1` to `0`, then strips the SRH just before forwarding to the final destination. It is the SRv6 analogue of Penultimate Hop Popping (PHP) in Multiprotocol Label Switching (MPLS).
- **Ultimate Segment Pop (USP):** the final segment itself strips the SRH when `Segments Left == 0` before continuing to process the next header.
- **Ultimate Segment Decapsulation (USD):** the final segment strips both the outer IPv6 header and its SRH, then looks up the inner IP packet (similar to decapsulation behaviors like `End.DT6`).

Step through the last hop of the same trace with no flavor, then PSP.

```show
title: Who removes the SRH?
text: Step through r4, the penultimate segment, without and with Penultimate Segment Pop.
simplifies: Same trace as above; only the r4–h2 hop is compared.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
tables:
  "What h2 receives":
    columns: [flavor on r4's End SID, SRH on r4–h2]
    rows: []
simulate:
  - caption: Without a flavor, r4 sets Segments Left to 0 and forwards with the SRH still attached. h2 sees all three SIDs, including internal router SIDs.
    tables: {"What h2 receives": {set: [[none, "56-byte SRH, SL 0"]]}}
    send: [{path: [r4, h2], label: "IPv6 + SRH SL 0", color: "#e8590c"}]
  - caption: With PSP, r4 takes Segments Left from 1 to 0 and strips the SRH before forwarding. h2 gets a plain IPv6 packet, and no SIDs leak.
    tables: {"What h2 receives": {set: [[PSP, none]]}}
    send: [{path: [r4, h2], label: "plain IPv6", color: "#2b8a3e"}]
```

```quiz
question: "Which flavor is the SRv6 counterpart of MPLS Penultimate Hop Popping?"
choices:
  - text: "PSP: the penultimate segment strips the SRH when Segments Left reaches 0"
    correct: true
    why: "As with PHP, the router before the end does the removal so the last node gets a simpler packet."
  - text: "USP: the ultimate segment strips the SRH"
    why: "USP happens at the final segment, the counterpart of the egress popping its own label."
  - text: "USD: the final segment decapsulates"
    why: "USD removes the whole outer header at the end; it's about decapsulation, not penultimate popping."
```

## Headend behaviors: H.Insert, H.Encaps, and H.Encaps.Red

The **headend** is the node — a router or a Linux host — that steers a packet into an SRv6 path. RFC 8986 §5 defines two main families:

```mermaid
block-beta
  columns 4
  A1["H.Insert:"]:1 B1["Original IPv6<br/>dst=SID 1"]:1 C1["SRH<br/>NH=58/6/17"]:1 D1["Original Payload"]:1
  A2["H.Encaps:"]:1 B2["Outer IPv6<br/>dst=SID 1"]:1 C2["SRH<br/>NH=41 or 4"]:1 D2["Full Inner IPv6/IPv4"]:1
  A3["H.Encaps.Red (1 SID):"]:1 B3["Outer IPv6<br/>dst=SID 1 · NH=41/4"]:1 C3["(No SRH)"]:1 D3["Full Inner IPv6/IPv4"]:1
```

- **`H.Insert` (inline insertion):** splices an SRH directly into the original IPv6 packet. It saves 40 bytes and needs no decapsulation SID at the destination. But it works **only for IPv6** packets whose final destination is already routable in the core. And RFC 8200 §4 forbids *transit* routers from inserting extension headers into packets they did not originate. Doing so breaks Path Maximum Transmission Unit (MTU) Discovery and IP Security (IPsec) integrity. So `H.Insert` is valid only at the originating source host (RFC 8754 §4.1).
- **`H.Encaps` (outer encapsulation, RFC 8986 §5.1):** wraps the entire original packet, IPv4 or IPv6, inside a new 40-byte outer IPv6 header plus an SRH. The outer `Next Header` is `41` for IPv6-in-IPv6 or `4` for IPv4-in-IPv6 (RFC 2473). The core never needs routes to the inner addresses. The inner Hop Limit (Time to Live (TTL) in IPv4) is untouched across the core.
- **`H.Encaps.Red` (reduced encapsulation, RFC 8986 §5.2):** an optimization of `H.Encaps` that leaves the first SID out of the SRH and puts it only in the outer IPv6 destination address. When a policy has **only one SID**, `H.Encaps.Red` omits the SRH completely, cutting overhead to a flat 40 bytes.

Compare the three headend behaviors by what they add to h1's packet on r1.

```show
title: H.Insert, H.Encaps and H.Encaps.Red on the wire
text: Step through bytes added for a two-SID policy, then for a one-SID policy.
simplifies: r1 acts as the headend except for H.Insert, which only the originating host may do (h1 here).
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
tables:
  "Bytes added":
    columns: [behavior, SIDs, headers added, bytes]
    rows: []
simulate:
  - caption: H.Insert at the source host h1 adds only an SRH to h1's own IPv6 packet. With 2 SIDs that is 8 + 32 bytes, IPv6 only.
    tables: {"Bytes added": {set: [[H.Insert, "2", SRH, "40"]]}}
    send: [{path: [h1, r1, r2], label: "IPv6 + SRH", color: "#1c7ed6"}]
  - caption: H.Encaps at r1 wraps the whole packet, IPv4 or IPv6, in a 40-byte outer header plus the 40-byte SRH.
    tables: {"Bytes added": {set: [[H.Encaps, "2", "outer IPv6 + SRH", "80"]]}}
    send: [{path: [r1, r2, r4], label: "outer · SRH · inner", color: "#2b8a3e"}]
  - caption: With a one-SID policy, H.Encaps.Red leaves the SRH out completely; the SID rides in the outer destination address.
    tables: {"Bytes added": {set: [[H.Encaps.Red, "1", outer IPv6 only, "40"]]}}
    send: [{path: [r1, r2, r4], label: "outer dst = SID", color: "#2b8a3e"}]
```

```quiz
question: "Why may r1, a transit router, not use H.Insert on h1's packets?"
choices:
  - text: "RFC 8200 forbids inserting extension headers into packets a node didn't originate; it breaks Path MTU Discovery and IPsec"
    correct: true
    why: "H.Insert is valid only at the source. A router must encapsulate (H.Encaps) instead."
  - text: "Because r1 has no SRv6 locator"
    why: "r1 has a locator; the restriction is about modifying someone else's packet."
  - text: "Because H.Insert only works for IPv4"
    why: "It's the reverse: H.Insert only works for IPv6."
```

## Seen in a running lab

In `srv6-locators-sids-srh-forwarding`, `h1` sends a ping with the segment list `fc00:0:3::`,
`fc00:0:4::`. `tcpdump -ni any -c 4 ip6 proto 43` on `r3` (43 is the IPv6 Routing header) caught
the same packet arriving and leaving:

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:3::: RT6 (len=6, type=4, segleft=2, last-entry=2, tag=0, [0]2001:db8:2::10, [1]fc00:0:4::, [2]fc00:0:3::) ICMP6, echo request
eth2 Out IP6 2001:db8:1::10 > fc00:0:4::: RT6 (len=6, type=4, segleft=1, last-entry=2, tag=0, [0]2001:db8:2::10, [1]fc00:0:4::, [2]fc00:0:3::) ICMP6, echo request
```

Read it against the header:

- `type=4` is the SRH's Routing Type.
- `len=6` is Hdr Ext Len: 6 units of 8 bytes after the first 8, so 8 + 48 = 56 bytes. That is the
  8-byte fixed part plus three 16-byte SIDs.
- `last-entry=2` is the index of the last element.
- The list is stored backwards (`[0]` is the final destination).

On the way through `r3`, its `End` behavior decremented `segleft` from 2 to 1
and copied `[1]` into the destination address. Nothing else in the SRH changed.

## How Linux holds a SID

The routers in these labs run FRRouting (FRR) on Linux, so the SIDs end up in the Linux kernel. The kernel's model is simple: **a local SID is a route**. Each SID is a `/128` (or longer prefix) in the IPv6 routing table. Its encapsulation is `seg6local`, with an action naming the behavior.

- `r3`'s `End` SID is a route for `fc00:0:3::` with `encap seg6local action End`.
- An `End.X` SID adds the neighbor to send to (`action End.X nh6 <address>`).
- The decapsulating behaviors add a table or next hop (`End.DT6 table`, `End.DX4 nh4`).

A packet whose destination matches that route runs the action instead of an ordinary forward (ip-route(8), "seg6local"). That is also why the locator `/48` and the SIDs inside it coexist. On the router that owns the SID, the longest match picks the SID. Everywhere else it picks the `/48`.

```show
title: The longest match finds the SID
text: "Step through r3's own routes, then the lesson's packet for fc00:0:3:: arriving at r3 and leaving."
simplifies: "Real output from two labs (each step says which): three of r3's routes, and the two tcpdump lines above, wrapped to fit. r1, a transit router, matches only r3's /48."
scene: {type: terminal, host: "r3 (shell)", prompt: "#", from: "srv6-locators-sids-isis-sids and -srh-forwarding, on r3 (each step's from)"}
simulate:
  - caption: "r3's kernel holds its own End SID as a single-address route (/128) with an action (encap seg6local action End), next to r4's whole locator (/48), an ordinary route. Every other router only has r3's /48, so it simply forwards."
    run:
      cmd: ip -6 route | grep fc00
      out: |
        fc00:0:3:: nhid 31  encap seg6local action End dev lo proto isis metric 20 pref medium
        fc00:0:4::/48 nhid 25 via fe80::... dev eth2 proto isis metric 20 pref medium
      hl: {"fc00:0:3:: nhid 31  encap seg6local action End": ok}
      from: "srv6-locators-sids-isis-sids, ip -6 route on r3 after Task 1"
  - caption: "The lesson's packet arrives for fc00:0:3::. The longest match on r3 is the SID itself, so r3 runs End: Segments Left (segleft) 2 becomes 1, and the next SID, fc00:0:4::, becomes the destination."
    run:
      cmd: tcpdump -ni any -c 4 ip6 proto 43
      out: |
        eth1 In  IP6 2001:db8:1::10 > fc00:0:3:::
          RT6 (len=6, type=4, segleft=2, last-entry=2, tag=0,
            [0]2001:db8:2::10, [1]fc00:0:4::, [2]fc00:0:3::)
          ICMP6, echo request
        eth2 Out IP6 2001:db8:1::10 > fc00:0:4:::
          RT6 (len=6, type=4, segleft=1, last-entry=2, tag=0,
            [0]2001:db8:2::10, [1]fc00:0:4::, [2]fc00:0:3::)
          ICMP6, echo request
      hl: {"segleft=2": info, "segleft=1": ok, "> fc00:0:4:::": ok}
      from: "srv6-locators-sids-srh-forwarding, tcpdump on r3"
  - caption: "The rewritten packet is looked up again. Now the best match is r4's locator, fc00:0:4::/48, an ordinary route out eth2, so the packet leaves toward r4."
    run:
      cmd: ""
      out: "fc00:0:4::/48 nhid 25 via fe80::... dev eth2 proto isis metric 20 pref medium"
      hl: {"fc00:0:4::/48": ok}
      from: "srv6-locators-sids-isis-sids, ip -6 route on r3 after Task 1"
```

The kernel's `End` differs from RFC 8986 in one detail worth knowing. The RFC's `End` with
`Segments Left` 0 hands the upper-layer header to the router itself. The router may accept it (an
ICMPv6 echo, so the SID can be pinged), or answer with a Parameter Problem, code 4 (§4.1.1). The ip-route
manual says the Linux `End` action "only accepts packets with a non-zero Segments Left value",
and other matching packets are dropped. Pinging an `End` SID on a Linux router is therefore not a
reliable liveness test.

Two more Linux details come from the same manual page. First, the **flavors** are options on the
action. `flavors psp` is supported, on `End` only, while `usp` and `usd` are listed as "not yet
supported in kernel". Second, the optional `count` keyword gives an action three counters, shown
with `ip -s -6 route`: packets processed, bytes processed, and packets that caused a processing
error (such as a missing or wrong SID list). A climbing error counter on an `End` SID is the kernel
saying the SRH it received didn't make sense.

Before any of this runs, the ingress interface must accept SRH packets at all. The setting is
`seg6_enabled`, which governs packets with an SRH addressed to the router itself. It is off by
default (kernel documentation, seg6-sysctl). The lab images turn it on with
`net.ipv6.conf.default.seg6_enabled=1`.

### ICMP errors from inside a segment list

When a router in the middle of an SR path drops a packet, the ICMPv6 error it sends quotes the
packet as it was at that moment. At that moment the destination address was an intermediate
SID, not `h2`. RFC 8754 §5.4 tells the source how to match such an error to its socket. It walks
the quoted packet's extension headers to the SRH, and uses `Segment List[0]`, the final
destination, as the destination the application used. A source that doesn't do that sees an error "for"
`fc00:0:4::` while it was talking to `2001:db8:2::10`, and ignores it. That is the mechanism behind
the traceroute stars in the list below. For a packet that was encapsulated rather than given an
inline SRH, the error goes to the encapsulating router and is handled as for any IPv6 tunnel
(RFC 2473).

## What goes wrong and how you'd see it

- **Locator defined locally but not advertised in the Interior Gateway Protocol (IGP):** the router shows its own locator `Up`, yet remote routers have no `/48` route for it. Packets destined to that router's SIDs drop at the first transit hop with ICMPv6 Destination Unreachable.
- **Missing local `seg6local` entry in the kernel FIB:** remote routers route the `/48` to the right router, so packets arrive on its ingress link. But the router has no local `End` instruction to decrement `Segments Left`, so packets loop or drop silently.
- **`seg6_enabled = 0` on a Linux interface:** Linux disables SRH processing on every interface by default as a security measure. Packets carrying `Next Header = 43` arrive in a packet capture on ingress and vanish with no outgoing packet.
- **MTU black hole:** a 40-byte outer IPv6 header plus a 2-SID 40-byte SRH adds **80 bytes** to every packet. A 1500-byte inner packet with Don't Fragment (DF) set swells to 1580 bytes. Suppose an underlay link has a 1500-byte MTU, and ICMPv6 Packet Too Big is blocked or untranslated. Then small pings succeed while large transfers stall.
- **Traceroute showing `*` at transit hops:** the Hop Limit can expire while the packet's active destination is an intermediate SID, not the final host. Some `traceroute` clients then ignore the ICMPv6 Time Exceeded reply, because the quoted destination doesn't match the target being probed.

Step through the MTU black hole: small pings pass, large transfers stall.

```show
title: 80 bytes of SRv6 overhead meet a 1500-byte link
text: Step through a small ping and a full-size packet with Don't Fragment set crossing a 1500-byte link.
simplifies: H.Encaps with a 2-SID SRH (80 bytes). The r2–r4 link has a 1500-byte MTU and ICMPv6 Packet Too Big is filtered.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
start:
  ports: {r2:r4: {text: MTU 1500, tone: warn}}
simulate:
  - caption: A 100-byte ping becomes 180 bytes after encapsulation and crosses every link.
    send: [{path: [h1, r1, r2, r4, h2], label: "180 bytes", color: "#e8590c"}]
  - caption: A 1500-byte inner packet becomes 1580 bytes. r2 can't send it out the 1500-byte link, and its Packet Too Big message is filtered, so the sender never learns why.
    send: [{path: [h1, r1, r2, r4], label: "1580 bytes", color: "#e8590c", drop: "too big, no PTB"}]
```

```quiz
question: "Packets arrive at r3 with Next Header 43 in a capture, but nothing leaves r3. Its routes and local SIDs look fine. What is the likely cause?"
choices:
  - text: "seg6_enabled is 0 on r3's ingress interface, so Linux drops packets carrying an SRH"
    correct: true
    why: "Linux disables SRH processing per interface by default; the packet arrives and silently vanishes."
  - text: "r3's locator isn't advertised in IS-IS"
    why: "Then packets wouldn't reach r3 at all; they'd drop at the first transit hop."
  - text: "The MTU is too small"
    why: "An MTU drop happens at the egress of the router before the small link, and small packets would still pass."
```

## Check your understanding

1. A router owns locator `fc00:0:4::/48` with a 32/16/16/0 bit split. In the SID `fc00:0:4:2::`, which bits identify the domain, the router, and the local instruction?

   <details class="deeper"><summary>Answer</summary>

   `fc00:0000` (32 bits) is the Locator Block shared by the domain, `0004` (16 bits) is the Locator Node identifying `r4`, and `0002` (16 bits) is the Function opcode meaningful only on `r4`.

   </details>

2. Why does RFC 9352 advertise each SRv6 locator in standard IPv6 Reachability TLV 236 in addition to SRv6 Locator TLV 27?

   <details class="deeper"><summary>Answer</summary>

   So legacy IPv6-only routers in the core that do not understand TLV 27 still install the `/48` locator route and forward SRv6 packets toward the owning router by normal IPv6 longest-prefix match.

   </details>

3. An SRH carries 3 segments and no optional TLVs. What are its `Hdr Ext Len`, `Last Entry`, and total byte length?

   <details class="deeper"><summary>Answer</summary>

   `Hdr Ext Len = 6` (three 16-byte SIDs = 48 bytes = six 8-octet units, excluding the first 8 bytes), `Last Entry = 2` (zero-based index of the first segment), and total length = `8 + 48 = 56` bytes.

   </details>

4. Why does RFC 8200 allow `H.Insert` on an originating Linux host but forbid transit routers from using it?

   <details class="deeper"><summary>Answer</summary>

   RFC 8200 §4 prohibits intermediate nodes from inserting extension headers into packets they did not originate, because growing a packet mid-flight breaks Path MTU Discovery (ICMPv6 Packet Too Big returns to the original sender) and invalidates end-to-end IPsec Authentication Headers.

   </details>

## Where you'll see this

- `srv6-locators-sids-locator`: configuring 32/16/16/0 locators in FRR's zebra daemon.
- `srv6-locators-sids-isis-sids`: inspecting RFC 9352 TLV 27, sub-TLV 43, `End`, and `End.X` in IS-IS and Linux.
- `srv6-locators-sids-srh-forwarding`: capturing the SRH on the wire as `Segments Left` counts down `2 → 1 → 0`.
- `srv6-host-steering-h-insert`: symmetric `H.Insert` from Linux hosts.
- `srv6-host-steering-h-encaps-dt6` and `srv6-host-steering-h-encaps-dx4`: `H.Encaps` wrapping unrouted IPv6 and IPv4 packets.
- `srv6-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 8754 §5.1, §7.1](https://www.rfc-editor.org/rfc/rfc8754#section-5.1): March 2020: nodes outside the SR domain are not trusted and can't use its SIDs, ingress filtering at the domain edges, full implementation blocks the attacks documented in RFC 5095; the HMAC TLV ensures the segment list isn't modified after generation (§2.1.2)
- [RFC 8754 §2, §4.1, §4.2, §5.1](https://www.rfc-editor.org/rfc/rfc8754#section-2): SRH fields, Last Entry and Flags; only the source inserts an SRH; transit nodes don't inspect it; filtering the SID block at domain borders
- [RFC 9352 §4, §5](https://www.rfc-editor.org/rfc/rfc9352#section-5): SRv6 MSD types; locators in TLV 236, which copy wins, and remote SIDs not installed
- [RFC 9352 §7.1, §7.2, §8.1, §8.2, §9](https://www.rfc-editor.org/rfc/rfc9352#section-7.1): the Locator TLV 27, End SID sub-TLV 5, End.X sub-TLVs 43 and 44, SID Structure sub-sub-TLV
- [RFC 8986 §4.1, §4.1.1, §4.2](https://www.rfc-editor.org/rfc/rfc8986#section-4.1): `End` and `End.X` pseudocode, upper-layer header handling (Parameter Problem code 4)
- [RFC 8986 §10.2](https://www.rfc-editor.org/rfc/rfc8986#section-10.2): Endpoint Behavior codepoints
- [ip-route(8), iproute2](https://man7.org/linux/man-pages/man8/ip-route.8.html): `encap seg6local action End|End.X nh6|End.DT6|End.DX4`, End accepts only non-zero Segments Left, `flavors psp` (End only; usp and usd not yet supported), `count` and its three counters
- [Linux kernel, Documentation/networking/seg6-sysctl.rst](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_enabled` (default 0) for SRH packets addressed to the node
- [RFC 8754 §4.3.1.2, §5.4](https://www.rfc-editor.org/rfc/rfc8754#section-5.4): Parameter Problem code 4; ICMP errors matched with Segment List[0]; encapsulated packets per RFC 2473
- [RFC 8200 §4, §4.4](https://www.rfc-editor.org/rfc/rfc8200#section-4.4): extension headers are not inserted along the path; a Routing header with Segments Left 0 is ignored
- [RFC 9602](https://www.rfc-editor.org/rfc/rfc9602): the `5f00::/16` prefix for SRv6 SIDs
- [RFC 4193](https://www.rfc-editor.org/rfc/rfc4193): Unique Local IPv6 Unicast Addresses (`fc00::/7`)
- [RFC 5095](https://www.rfc-editor.org/rfc/rfc5095): Routing Header Type 0 deprecated, December 2007; a packet oscillating between two RH0-processing nodes, an 88-fold amplification, the risk publicized by Biondi and Ebalard, "IPv6 Routing Header Security", CanSecWest, Vancouver, April 2007
- [RFC 2473](https://www.rfc-editor.org/rfc/rfc2473): generic packet tunneling in IPv6
