# SRv6 SIDs, IS-IS TLVs, and the Segment Routing Header

## Introduction

**What this lesson covers.** The primer introduced Segment Routing over IPv6 (SRv6) in broad strokes. Routers write forwarding instructions as 128-bit Internet Protocol version 6 (IPv6) addresses and chain them inside an extension header. Before you configure locators and watch packets cross the backbone, this lesson goes deeper into the exact machinery:

- how a Segment Identifier (SID) is sliced up;
- how Intermediate System to Intermediate System (IS-IS) floods those pieces;
- what every byte of the Segment Routing Header (SRH) means;
- how a headend puts packets into an SRv6 path.

**Where the pieces came from.** `srv6-primer` tells SRv6's story: the segment routing requirements
of Request for Comments (RFC) 7855, and the architecture, header and instruction set that followed. This lesson's header
started as an Internet-Draft in March 2014
([draft-previdi-6man-segment-routing-header-00](https://www.ietf.org/archive/id/draft-previdi-6man-segment-routing-header-00.txt))
and became RFC 8754 in March 2020. It is a routing header, and IPv6 had one before that went wrong:
the section on the SRH tells why the old Type 0 header was banned, and how the SRH avoids its fate.

Peter Psenak of Cisco edited RFC 9352, the IS-IS extensions, with co-authors from Cisco, Orange and Huawei. RFC 9602, which reserves the SID prefix, was written by Suresh Krishnan of Cisco and published in October 2024.

**Where this lesson fits.** It is the second reading in the SRv6 module, after `srv6-primer`. The
`srv6-locators-sids-*` labs that follow configure what it describes: `srv6-locators-sids-locator`
the SID's fields, `srv6-locators-sids-isis-sids` the IS-IS advertisements, and
`srv6-locators-sids-srh-forwarding` the header on the wire.

## Before you start

- The SRv6 primer: a SID as an IPv6 address, the locator and the function, the End and End.X behaviors, and the two ways to get a packet into a path.
- IPv6 basics: how to read prefixes and shortened addresses, longest-prefix matching, and the idea of an extension header between the IPv6 header and the payload.
- IS-IS basics: every router floods a link-state packet, which is built from typed records, and computes shortest paths from all of them.

## Anatomy of a 128-bit SRv6 SID

A traditional IPv6 address names a single interface on a single host. An SRv6 SID names an **instruction** on a specific router. Think of a street address with a delivery note. The postal network reads only the street and building, to carry the envelope to the right front door. Only the person at that door reads the delivery note.

RFC 8986 §3.1 divides every 128-bit SID into three logical fields, with the Locator split further into Block and Node:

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
- **Function (`0001`, 16 bits):** a local opcode, meaningful only on `r2`. Function `0000` (`fc00:0:2::`) is `r2`'s node endpoint (`End`). Function `0001` (`fc00:0:2:1::`) might be a cross-connect out of one specific neighbor link (`End.X`), or a Virtual Private Network (VPN) table lookup (`End.DT4`, short for Endpoint with Decapsulation and Specific IPv4 Table Lookup).
- **Argument (`0` bits in classic SRv6):** optional per-packet data carried in the trailing bits. Classic `End` and `End.X` leave these bits zero. Micro-SIDs (covered in a later lesson) reuse them to pack in more instructions.

### What the split buys, and what it costs

**One route covers every instruction.** Suppose r2's locator hides a thousand instructions on r2. A distant router still needs one route. The architecture document says it directly: forwarding to a SID doesn't need an entry for that SID in everyone else's table, because a shorter prefix can cover it ([RFC 8402 §3.1.3](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.3)). It also means a router that knows nothing about segment routing can still carry the packet.

**The function number means nothing by itself.** Nobody outside r2 can look at a function number and tell whether it's a link or a customer table. RFC 8986 calls the function "opaque", so a router has to advertise each SID together with a code that names its behavior ([§3.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.2)). That code is the Endpoint Behavior field you'll meet in the IS-IS section below.

**The lengths are yours to choose.** The RFC only asks that locator, function and argument fit in 128 bits together. Its own example gives each router a /64, not the /48 used here. Freedom has a price: routers and controllers can't guess the split, so it has to be advertised too.

**What it costs.** Each SID in a list takes 16 bytes, where an MPLS label takes 4. And these are odd IPv6 addresses. RFC 9602 says plainly that the SID format doesn't comply with the IPv6 addressing architecture, RFC 4291. It accepts that because SIDs aren't meant for interfaces on end hosts, and transit routers only use them as prefixes to forward on ([§3](https://www.rfc-editor.org/rfc/rfc9602.html#section-3)).

**How a mistake shows up.** The function works only if the locator gets the packet there. If r2 holds a SID that no advertised prefix covers, RFC 8986 calls it *non-routed*. Sent straight at it from far away, a packet never reaches r2. It can still be used, but only right after a routed SID of the same router, or after a link SID that leads there ([§3.3](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.3)).

### Which prefix to use, and why SIDs got their own

Any router or host that can reach the Locator Block can invoke a router's internal instructions. So operators allocate all locators from one contiguous prefix, and drop packets aimed at that block at every untrusted domain border (RFC 8754 §5.1). These labs use `fc00::/7`, the range of Unique Local IPv6 Unicast Addresses (ULAs) defined in RFC 4193.

There's a dedicated choice too: **`5f00::/16`**, reserved for SRv6 SIDs. RFC 9602 gives the reason. A range that openly says "these are SIDs" makes them easy to recognize and filter, so it's simpler for a domain to *fail closed*: if something is forgotten, the packet is dropped, not let in ([§5](https://www.rfc-editor.org/rfc/rfc9602.html#section-5)). With any other prefix, the RFC asks for extra care at the borders, in both directions.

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

The extensions that fix this came out in February 2023 as RFC 9352. It calls a locator "a form of summary address" for the SIDs on a node ([§1](https://www.rfc-editor.org/rfc/rfc9352.html#section-1)). That's a good way to think of the whole design: flood one summary for reachability, and hang the details underneath it.

RFC 9352 adds four pieces to each router's Link-State Packet (LSP):

| Advertisement | Where it sits | RFC 9352 | What it tells the domain |
|---|---|---|---|
| **SRv6 Capabilities** | Sub-TLV 25 in Router Capability TLV 242 | §2 | Router can act as a segment endpoint, plus capability flags such as the Operations, Administration, and Maintenance (OAM) O-bit |
| **SRv6 Node Maximum SID Depth (MSD)** | Sub-TLV 23 in TLV 242 (RFC 8491) | §4 | Hardware/software parser limits: types 41 (`SRH Max SL`), 42 (`SRH Max End Pop`), 44 (`SRH Max H.Encaps`), and 45 (`SRH Max End D`) |
| **SRv6 Locator** | Top-level TLV 27 | §7 | The router's `/48` locator, metric, and algorithm (`0` = Shortest Path First (SPF)), carrying nested **SRv6 End SID** (sub-TLV 5) and **SID Structure** (sub-sub-TLV 1) |
| **SRv6 End.X SID** | Sub-TLV 43 in Extended IS Reachability TLV 22 | §8.1 | One adjacency SID per active neighbor link, with flags (`B` Backup, `S` Set, `P` Persistent), algorithm, weight, and SID Structure |

Every router also advertises its locator prefix in the standard **IPv6 Reachability TLV 236**. RFC 9352 §5 says locators for algorithms 0 and 1 SHOULD be advertised there, and Flexible Algorithm (Flex-Algo) locators SHOULD NOT be. (A Flex-Algo is a second way to compute paths; the next section returns to it.)

When the same prefix arrives in both TLVs, RFC 9352 §5 makes TLV 236 win for the forwarding entry. So SRv6-capable and legacy routers forward it the same way.

That dual advertisement lets a network migrate step by step. Legacy IPv6 routers ignore TLV 27 and install the `/48` from TLV 236. They still forward SRv6 packets across the core toward the router that owns the locator.

### Why the locator travels twice, and when it must not

It looks wasteful to send the same prefix in two records. Each half of the rule has a reason in the RFC ([§5](https://www.rfc-editor.org/rfc/rfc9352.html#section-5)):

- **Why the old record is sent as well.** A router without SRv6 support ignores TLV 27. If that were the only copy, it would install no route to the locator, and SRv6 traffic crossing it would have nothing to match.
- **Why the old record wins.** Old routers can only follow TLV 236. If the new routers trusted TLV 27 and the two copies ever disagreed, neighbors would forward the same packet by different rules. Preferring TLV 236 everywhere prevents that. The rest of TLV 27, such as the SIDs, is still used.
- **Why Flex-Algo locators stay out of it.** A Flex-Algo computes its own paths, for example by lowest delay. Advertised in TLV 236, its locator would be forwarded along the ordinary algorithm 0 path, and the special path would be lost.

An SRv6 router that doesn't take part in an algorithm therefore has no route for that algorithm's locator, and the packet is dropped. The RFC wants that, and adds a warning: it only works if no default or summary route covers the locator. With one, the packet leaves by the wrong path and nothing reports an error.

**What must line up.** The RFC sets three conditions. A SID that fails either of the first two is ignored, and the third decides where its packets go:

- An End SID has to come from the locator it's advertised under ([§7.2](https://www.rfc-editor.org/rfc/rfc9352.html#section-7.2)).
- An End.X SID has to sit inside a locator of the same router, with the same topology and algorithm. That guarantees there's a computed path to the SID ([§8](https://www.rfc-editor.org/rfc/rfc9352.html#section-8)).
- The locator must be the longest match for its SIDs. If some other advertised prefix is longer, packets follow that one instead.

So "the SID is in the database but traffic never gets there" is a routing question first. Look at which prefix covers the SID before you look at the SID.

The **MSD** values matter because each router tells the domain how deep it can read and process an SRH. The idea is older than SRv6: RFC 8491 (November 2018) added it to IS-IS because a central controller has to know how many SIDs a node can handle before it computes a path ([§1](https://www.rfc-editor.org/rfc/rfc8491.html#section-1)). The numbers depend on the platform and software, so read them from the advertisement rather than assuming.

Suppose a headend or controller pushes an SRH with 8 segments toward a router advertising `SRH Max SL = 5`. That router has said it can't handle it. The advertisement doesn't say what the router then does (depending on the platform, the packet might be dropped or handled on a slower path), so a controller should not build such a path.

Silence counts as an answer here. A router that advertises no value for the maximum Segments Left is treated as supporting 0. With no value for H.Encaps, a headend can only use one-segment policies that need no SRH ([RFC 9352 §4](https://www.rfc-editor.org/rfc/rfc9352.html#section-4)). So a missing advertisement can rule a router out of longer paths even when nothing is broken.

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

**The structure is a label, not a forwarding rule.** The SID Structure tells humans and controllers how the
bits divide. RFC 9352 §9 says a transit router must not use it to forward. It gives two example uses: checking
that SIDs follow the operator's addressing plan, and generating the border filters automatically. A
structure whose four lengths add up to more than 128 makes the receiver ignore the whole SID.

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
  - text: "r4 has said it can't handle a list that deep, so it may drop the packets or handle them on a slower path"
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
  - If `Segments Left == 0`, it stops processing the SRH and hands the next header to local processing. RFC 8986 §4.1.1 accepts only the types local configuration allows. An operator might allow Internet Control Message Protocol for IPv6 (ICMPv6), for example, so a SID can be pinged. Anything else gets an ICMPv6 Parameter Problem, code 4 (SR Upper-layer Header Error).
- **`End.X` (Endpoint with Layer 3 cross-connect, RFC 8986 §4.2):** the SRv6 equivalent of an Adjacency-SID. It does the same `Segments Left` decrement and destination-address update. Then it forwards the packet **directly out of one specific neighbor interface**, bypassing the IPv6 FIB completely. That lets a sender force traffic across a high-metric link that shortest-path routing would never choose.

**Why both exist.** Apart from the RFC's own statement of End.X's use, this is the lesson's reasoning. End lets the network keep choosing the way: if a link fails, routing converges and the packet still gets to the waypoint. It's cheap too, one SID per router.

End.X takes that choice away from routing. RFC 8986 says its main use is traffic engineering ([§4.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.2)). The price is more state on the router. The RFC's own example is a router with 30 neighbors and 30 End.X SIDs, one each, with more if you also want one per member of a bundled link.

**How a wrong choice shows up.** Picking the wrong one produces no error message. Use the End SID where you meant End.X and the packet still arrives, but over the ordinary path, and the link you wanted stays empty. To help you see it, the RFC asks routers to count packets and bytes for each local SID ([§6](https://www.rfc-editor.org/rfc/rfc8986.html#section-6)). A SID whose counters don't move isn't being used.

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

The IPv6 specification, RFC 2460, included source routing: its Type 0 Routing Header (RH0) let a sender list addresses for its packet to visit. One packet could be built to bounce back and forth many times between two routers that processed RH0, loading the whole path between them. RFC 5095 reports an 88-fold amplification. In December 2007 RFC 5095 deprecated RH0: a node must no longer act on it.

Two things made it dangerous:

- **It hit bystanders.** The bouncing traffic loaded every link between the two routers, not just the routers themselves. IPv4 has a source route option as well, but RH0 had room for many more addresses, which made the abuse worse.
- **It walked around filters.** A packet could be addressed to a public web server and carry a forbidden address inside the routing header. A filter that reads only the destination passes it, and the server then forwards it to the forbidden place ([RFC 4942 §2.1.1](https://www.rfc-editor.org/rfc/rfc4942.html#section-2.1.1)).

Good uses of RH0 were lost as well, and the RFC says so. But it banned one *type*, not the idea. It says firewalls must not simply block every routing header, because then IPv6 could never have another one ([§4.2](https://www.rfc-editor.org/rfc/rfc5095.html#section-4.2)). It even expects future routing headers to bring the useful cases back. The SRH is one of them.

<details class="deeper"><summary>Going deeper: who made RH0 famous</summary>

**The Type 0 Routing Header.** In April 2007, at the CanSecWest security conference in Vancouver, Philippe Biondi and Arnaud Ebalard presented "IPv6 Routing Header Security", which brought RH0's risks wide attention. The talk made the problem famous, but it wasn't new. RFC 5095 traces it back to 2001, and cites early work by Pekka Savola, who later co-wrote the RFC with Joe Abley and George Neville-Neil ([RFC 5095 §1](https://www.rfc-editor.org/rfc/rfc5095.html#section-1)).

</details>

When segment routing came to IPv6 it got a new routing type, 4, and a fence around it. RFC 8754 (March 2020) makes the decision: **a segment list is trusted only inside an SR domain. Nodes outside the domain can't use its SIDs, and the domain's edges filter packets aimed at them.** The optional Hash-based Message Authentication Code (HMAC) TLV in the figure below goes further: a router can check that the segment list wasn't changed after it was written. RFC 8754 says that implementing its protections in full blocks the attacks RFC 5095 documents, when they come from outside the domain.

### The same risk, and the three fences around it

The SRH did not make source routing safe by itself. A segment list can still name the same two routers over and over. What changed is who is allowed to write one. Picture a building where any room can be reached through the back corridors. The corridors stay; the locks go on the outside doors.

1. **The outside door.** Every external interface of every edge router drops packets whose destination is in the SID block. This is why all SIDs should come from one block: one short rule covers them. The RFC is blunt about skipping it: the domain is then open to the source-routing attacks of RFC 5095 ([§5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1)).
2. **The door of each room.** Every router also drops packets for its own SIDs when the *source* address isn't one of the domain's. If one edge router is misconfigured, this second check still stands. It relies on nobody being able to fake an inside address, so the borders must block spoofed sources too.
3. **A seal on the list.** The HMAC TLV is optional. It's a keyed checksum that shows an authorized party chose this list.

**When is the third one worth it?** The RFC's example is a server that adds its own SRH, connected to a top-of-rack switch the operator trusts more. A controller gives the server a ready-made SRH with its HMAC, but not the key. The switch has the key and checks it. The server can use the paths it was given and can't invent others ([RFC 8754 §5.2](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.2)).

The cost, in this lesson's reading, is keys to distribute and roll over, and a hash to compute wherever it's checked.

**What's left.** All of this trusts the inside. RFC 8754 says a compromised router in the domain can still mount these attacks ([§7.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-7.1)). And the list isn't encrypted, so anyone who can capture a packet inside the domain can read part of its topology. If the fence has a hole, no counter says so. You'd notice packets for your SID block arriving on an outside interface, which is what a filter with a hit counter, or a capture there, would show.

<details class="deeper"><summary>Going deeper: what the HMAC covers, and what it doesn't</summary>

The checksum is computed over the IPv6 source address, Last Entry, Flags, the 16 bits after the HMAC
TLV's length, the key identifier, and every address in the segment list
([RFC 8754 §2.1.2.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-2.1.2.1)). Two fields you might expect are missing:

- **Segments Left** isn't covered. It has to change at every endpoint.
- **The destination address** isn't covered either, for the same reason. The check handles it separately: the destination must equal the list entry that Segments Left points to.

The payload isn't covered. The HMAC proves who chose the *path*, not that the data is intact. The key
identifier names a key and an algorithm together, and any implementation must support SHA-256, a hash
from the Secure Hash Algorithm 2 family. Having two identifiers valid at once is how keys are rolled
over without an outage. When the check fails, the RFC wants the packet dropped and logged, with a
rate-limited ICMPv6 error.

</details>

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
  - caption: "Each router that processes RH0 sends it on to the next address in the list, so the packet crosses the A–B link again and again. RFC 5095 reports an 88-fold amplification."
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
  - {name: Flags, bits: 8, about: "One flag is defined, the O-flag for monitoring (RFC 9259); the other bits are sent as 0 and ignored on receipt"}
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
- **Flags (8 bits):** RFC 8754 left all eight unused. RFC 9259 (June 2022) has since defined one, the O-flag, for OAM. It tells a segment endpoint, if its configuration allows, to send a timestamped copy of the packet to its monitoring process ([§2.1](https://www.rfc-editor.org/rfc/rfc9259.html#section-2.1)). Support is optional, and a router without it ignores the flag. The other seven bits are sent as zero and ignored on receipt.
- **Tag (16 bits):** optional class marker grouping packets that share properties (such as a traffic-engineering policy class).
- **Optional TLVs:** variable-length metadata after the segment list, such as the **Hash-based Message Authentication Code (HMAC) TLV (Type 5, RFC 8754 §2.1.2)**, a keyed checksum that lets a router verify an authorized party chose the segment list.

### Why the list is stored backwards

It looks like a mistake the first time you see it in a capture: the first hop is at the bottom. RFC 8754 says the list is encoded starting from the last segment ([§2](https://www.rfc-editor.org/rfc/rfc8754.html#section-2)), but it doesn't say why.

It's tempting to answer "because Segments Left counts down". That isn't enough. The old Type 0 header counted down too, and it kept its addresses in travel order. A router there had to work out how many addresses the header held and subtract Segments Left to find the next one ([RFC 2460 §4.4](https://www.rfc-editor.org/rfc/rfc2460.html#section-4.4)). With the reversed list, Segments Left *is* the index of the active entry.

One more difference from RH0 helps when you read captures. RH0 swapped addresses between the list and the destination field, so the list changed at every stop. An endpoint running End only *copies* from the SRH's list. The list you capture on the last link is the list the source wrote, first hop included.

<details class="deeper"><summary>Going deeper: the list once counted up</summary>

**The order of the segment list.** The reversed order wasn't there from the start. In the first draft, from March 2014, the field was renamed Next Segment and counted *up* through a list that began with the path's second stop ([draft-previdi-6man-segment-routing-header-00](https://www.ietf.org/archive/id/draft-previdi-6man-segment-routing-header-00.txt)). Version 05 (January 2015) went back to the name Segments Left and turned the list around. It notes that Segments Left now serves as the index into the list, but it doesn't say that was the reason for the change ([draft 05](https://www.ietf.org/archive/id/draft-previdi-6man-segment-routing-header-05.txt)).

</details>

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
2. **Final hosts ignore an SRH with `Segments Left = 0` (RFC 8200 §4.4).** `h2` may know nothing about SRv6. That's fine: RFC 8200 §4.4 tells a node to ignore a Routing Header of a type it doesn't recognize when `Segments Left` is `0`, and RFC 8754 §4.3.2 says the same for an SRH sent to a node's own interface address. The payload is then delivered normally. Real stacks can be stricter: Linux has a switch for this, covered under "How Linux holds a SID" below.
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

In the trace above, `h2` still received a 56-byte SRH with `Segments Left = 0`. By then the header has done its job, but it still takes up space and has to be stepped over. It also shows the customer's host the addresses of internal routers, and RFC 8402 says routing information like this must not leak out of the domain by default ([§8.2](https://www.rfc-editor.org/rfc/rfc8402.html#section-8.2)). RFC 8986 §4.16 defines three optional **flavors** for `End` and `End.X` SIDs that control when the SRH or outer header is removed:

- **Penultimate Segment Pop (PSP):** the second-to-last segment decrements `Segments Left` from `1` to `0`, then strips the SRH just before forwarding to the final destination. It is the SRv6 analog of Penultimate Hop Popping (PHP) in Multiprotocol Label Switching (MPLS).
- **Ultimate Segment Pop (USP):** the final segment itself strips the SRH when `Segments Left == 0` before continuing to process the next header.
- **Ultimate Segment Decapsulation (USD):** the final segment strips both the outer IPv6 header and its SRH, then looks up the inner IP packet (similar to decapsulation behaviors like `End.DT6`).

**Who decides.** The sender does. A router that offers both kinds advertises two different SIDs, one with PSP and one without, each with its own behavior code. The sender picks the one it wants ([§4.16.1.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.16.1.1)). So "why is the SRH still there?" is answered at the headend: look at which SID it wrote.

**What each one is for.** RFC 8986 gives a use for each:

- **PSP** helps the router at the end of the path. That router often has to remove the outer headers and look up a customer's address inside. With the SRH already gone there are fewer bytes to parse, and the inner header is more likely to fall within the part of the packet that the forwarding chip can reach ([§4.16.1.3](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.16.1.3)).
- **USP** suits a server whose smart network card understands SRv6. The card strips the used-up SRH before the application sees the packet.
- **USD** serves fast repair, where a router near a failure wraps packets to steer them around it. The last router of the detour unwraps them and lets them continue.

### The argument about PSP

PSP is a small feature that caused a large dispute. RFC 8200 says no router along the path may insert or delete extension headers "until the packet reaches the node" in the destination address ([§4](https://www.rfc-editor.org/rfc/rfc8200.html#section-4)). PSP deletes one at the second-to-last stop. Is that allowed?

A formal appeal in 2020 argued that it isn't. The Internet Engineering Steering Group (IESG), which approves standards, found that a strict literal reading of RFC 8200 doesn't forbid it (see the fold below).

The published RFC carries that reading: when a PSP router removes the header, the packet's destination is that router's own address, so it *has* reached the node named there ([§4.16.1.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.16.1.2)). It also notes that the packet only gets smaller, so path Maximum Transmission Unit (MTU) discovery isn't affected.

The cost is lost evidence. After PSP, a capture on the last link shows a plain IPv6 packet, and nothing in it tells you which waypoints it was sent through.

<details class="deeper"><summary>Going deeper: the appeal, and the answer</summary>

**The appeal about PSP.** In April 2020 Fernando Gont, Andrew Alston and Sander Steffann filed a formal appeal with the IESG. They argued that the *intent* of RFC 8200 was to forbid removal on the way, and that nobody had shown why PSP was needed ([appeal](https://datatracker.ietf.org/group/iesg/appeals/artifact/46)). The IESG answered in June. It called this "clearly the most significant issue presented", but found that a strict literal reading of RFC 8200 doesn't forbid it, and did not send the document back. It did ask for a better justification in the text ([response](https://datatracker.ietf.org/group/iesg/appeals/artifact/47)).

</details>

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

The **headend** is the node — a router or a Linux host — that steers a packet into an SRv6 path. There are two ways to do it. You can wrap the packet in a new IPv6 header, which RFC 8986 §5 standardizes, or slip an SRH into the packet that's already there, which it doesn't:

```mermaid
block-beta
  columns 4
  A1["H.Insert:"]:1 B1["Original IPv6<br/>dst=SID 1"]:1 C1["SRH<br/>NH=58/6/17"]:1 D1["Original Payload"]:1
  A2["H.Encaps:"]:1 B2["Outer IPv6<br/>dst=SID 1"]:1 C2["SRH<br/>NH=41 or 4"]:1 D2["Full Inner IPv6/IPv4"]:1
  A3["H.Encaps.Red (1 SID):"]:1 B3["Outer IPv6<br/>dst=SID 1 · NH=41/4"]:1 C3["(SRH may be<br/>left out)"]:1 D3["Full Inner IPv6/IPv4"]:1
```

- **`H.Insert` (inline insertion):** splices an SRH directly into the original IPv6 packet. It saves 40 bytes and needs no decapsulation SID at the destination. It has limits:
  - It works **only for IPv6** packets, and the original destination must be routable from the last waypoint, which forwards on it with an ordinary lookup (RFC 8986 §4.1).
  - RFC 8200 §4 forbids *transit* routers from inserting extension headers into packets they did not originate. So in these labs only the source host does it, on its own packets, which is an ordinary SR source node under RFC 8754 §4.1.
  - RFC 8986 doesn't define it. The name `H.Insert` comes from a separate draft, now expired, that proposed it for packets in transit inside an SR domain ([draft-filsfils-spring-srv6-net-pgm-insertion §3.1](https://www.ietf.org/archive/id/draft-filsfils-spring-srv6-net-pgm-insertion-09.txt)).
- **`H.Encaps` (outer encapsulation, RFC 8986 §5.1):** wraps the entire original packet, IPv4 or IPv6, inside a new 40-byte outer IPv6 header plus an SRH. The outer `Next Header` is `41` for IPv6-in-IPv6 or `4` for IPv4-in-IPv6 (RFC 2473). The core never needs routes to the inner addresses. The inner Hop Limit (Time to Live (TTL) in IPv4) is untouched across the core.
- **`H.Encaps.Red` (reduced encapsulation, RFC 8986 §5.2):** an optimization of `H.Encaps` that leaves the first SID out of the SRH and puts it only in the outer IPv6 destination address. When a policy has **only one SID** and needs no flag, tag or TLV, `H.Encaps.Red` may omit the SRH completely, cutting overhead to a flat 40 bytes. RFC 8986 §5.1 allows plain H.Encaps to do the same.

**Why the standard wraps and doesn't insert.** RFC 8200 states the ban on insertion without giving a reason, but critics of insertion have listed the damage. Two items on the critics' list matter here. Its headings name both harms, but the text under them is still empty ([draft-smith-6man-in-flight-eh-insertion-harmful §7](https://www.ietf.org/archive/id/draft-smith-6man-in-flight-eh-insertion-harmful-02.txt)), so the explanations below are this lesson's own:

- **It breaks Path MTU Discovery.** The packet grows somewhere in the middle. A "too big" error goes back to a sender whose own packet was fine, and which doesn't know anything was added.
- **It breaks IP Security (IPsec).** The Authentication Header protects the packet's payload length and next-header fields ([RFC 4302 §3.3.3.1.2.1](https://www.rfc-editor.org/rfc/rfc4302.html#section-3.3.3.1.2.1)). Inserting a header changes both.

Wrapping avoids both, by the same reasoning. The outer packet belongs to the headend, so errors come back to the router that added the bytes, and the customer's packet stays as it was, except for one step off its Hop Limit (RFC 8986 §5.1). The price is 40 bytes more per packet. Supporters of insertion argue that a domain which already wraps customer traffic can safely add an SRH to its *own* outer header, if its links have room to spare. They listed six operators doing so ([draft-voyer-6man-extension-header-insertion §1, §2](https://www.ietf.org/archive/id/draft-voyer-6man-extension-header-insertion-10.txt)). That draft expired as well.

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
  - caption: With a one-SID policy, H.Encaps.Red may leave the SRH out completely (RFC 8986 §5.2). The SID then rides only in the outer destination address.
    tables: {"Bytes added": {set: [[H.Encaps.Red, "1", outer IPv6 only, "40"]]}}
    send: [{path: [r1, r2, r4], label: "outer dst = SID", color: "#2b8a3e"}]
```

```quiz
question: "Why may r1, a transit router, not use H.Insert on h1's packets?"
choices:
  - text: "RFC 8200 forbids inserting extension headers into packets a node didn't originate"
    correct: true
    why: "H.Insert is valid only at the source. A router must encapsulate (H.Encaps) instead. RFC 8200 gives no reason; critics say insertion can break Path MTU Discovery and IPsec."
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

### The seg6 switches and their defaults

Linux ships with SRv6 reception closed. Three settings control it, and each protects against something
different ([kernel documentation, seg6-sysctl](https://docs.kernel.org/networking/seg6-sysctl.html)):

- **May this interface accept an SRH at all?** The setting is `seg6_enabled`. It governs packets with an SRH addressed to one of the node's own interface addresses, and the default is 0, off. The lab images turn it on, for example with `net.ipv6.conf.default.seg6_enabled=1`.
- **Must the SRH carry an HMAC?** This one is seg6_require_hmac, also per interface. The default, 0, accepts an SRH without an HMAC but checks one that's there. Set to 1, it drops any SRH without one. Set to -1, it doesn't look.
- **What flow label goes on the outer header?** That's seg6_flowlabel, one setting for the node, default 0. It copies the inner IPv6 packet's label, and writes 0 when the inner packet is IPv4. A label of 0 gives core routers less to spread traffic by. Set to 1, the kernel computes a label from the packet.

The first switch has two traps. We read both in the kernel source (version 6.8) and did not test them:

- **It needs two values.** The kernel takes the lower of the "all" value and the receiving interface's value ([exthdrs.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/exthdrs.c)). Turning on only one of them changes nothing.
- **It doesn't guard SIDs.** A packet that matches a SID route goes straight to the SRv6 code, which never reads the switch ([seg6_local.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c)). The switch matters where the destination is an ordinary address of the node. An example is the last host, when the SRH is still attached. With the switch off, Linux drops that packet silently, even with Segments Left at 0, where RFC 8200 says to skip the header.

So don't count on this switch to protect a router's SIDs. That job belongs to the filters at the domain's
edge. The HMAC setting is different: the same source checks it for End and End.X too, when the kernel
was built with HMAC support.

Local segment processing needs Linux 4.14 or later, and the ip-route manual lists the seg6local actions as "Linux 4.14+ only".

<details class="deeper"><summary>Going deeper: who wrote the kernel code</summary>

**The Linux code.** SRv6 has been in the kernel for a while. The source files name David Lebrun of UCLouvain, a university
in Belgium, as author. Linux 4.14 added local segment processing
([Linux 4.14 changes](https://kernelnewbies.org/Linux_4.14)).

</details>

### ICMP errors from inside a segment list

When a router in the middle of an SR path drops a packet, the ICMPv6 error it sends quotes the
packet as it was then, with an intermediate SID as the destination, not `h2`. RFC 8754 §5.4 describes how the source can match such an error to its socket. It walks
the quoted packet's extension headers to the SRH, and may use `Segment List[0]`, the final
destination, as the destination the application used.

In this lesson's reasoning, a source that doesn't do that sees an error "for"
`fc00:0:4::` while it was talking to `2001:db8:2::10`, and may ignore it. That would explain
the traceroute stars in the list below, but the RFC doesn't say so.

For a packet that was encapsulated rather than given an
inline SRH, the error goes to the encapsulating router and is handled as for any IPv6 tunnel
(RFC 2473).

## What goes wrong and how you'd see it

- **Locator defined locally but not advertised in the Interior Gateway Protocol (IGP):** the router shows its own locator `Up`, yet remote routers have no `/48` route for it. Packets destined to that router's SIDs drop at the first transit hop with ICMPv6 Destination Unreachable.
- **Missing local `seg6local` entry in the kernel FIB:** remote routers route the `/48` to the right router, so packets arrive on its ingress link. But the router has no local `End` instruction to decrement `Segments Left`. The packet is then handled by whatever other route matches the address, or dropped if none does, and Segments Left never changes in a capture.
- **`seg6_enabled = 0` on a Linux host or interface:** the default. Packets carrying `Next Header = 43` and addressed to one of the node's own interface addresses arrive in a packet capture on ingress and vanish, with no reply and no error. Check both the "all" value and the interface's own. SIDs installed as routes don't depend on it, so on a waypoint look for a missing SID route first.
- **MTU black hole:** a 40-byte outer IPv6 header plus a 2-SID 40-byte SRH adds **80 bytes** to every packet. A 1500-byte inner packet with Don't Fragment (DF) set swells to 1580 bytes. Suppose an underlay link has a 1500-byte MTU, and ICMPv6 Packet Too Big is blocked or untranslated. Then small pings succeed while large transfers stall.
- **Traceroute showing `*` at transit hops:** the Hop Limit can expire while the packet's active destination is an intermediate SID, not the final host. The ICMPv6 Time Exceeded reply quotes the waypoint as the destination, not the target being probed, so a `traceroute` client that doesn't map it back (RFC 8754 §5.4) may ignore it. That is this lesson's reasoning, and it depends on the client.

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
question: "h2 answers a plain ping. A ping steered with an SRH reaches h2 in a capture, with h2's own address as the destination and Segments Left 0, but h2 never answers. What is the likely cause?"
choices:
  - text: "seg6_enabled is 0 on h2, for all interfaces or for the receiving one, so Linux drops packets carrying an SRH"
    correct: true
    why: "The switch is off by default and covers packets addressed to the node's own addresses. The packet arrives and silently vanishes, even with Segments Left 0."
  - text: "The seg6local route for r4's End SID is missing"
    why: "Then r4 would never have set Segments Left to 0 and written h2's address into the destination, and the packet wouldn't have reached h2."
  - text: "The MTU is too small"
    why: "An MTU drop happens at the router before the small link, so the packet wouldn't appear in a capture on h2."
```

## Summary

- A SID splits into a locator, a function and an argument. One route to the locator covers every instruction on that router, and the function means nothing to anyone else.
- Because the function is opaque and the lengths are free to choose, a router advertises each SID with a behavior code and its structure.
- IS-IS sends the locator twice: in its own record for SRv6 routers, and as an ordinary IPv6 prefix for the rest. The ordinary copy wins, so every router forwards the same way. Remote routers install only the locator route, never the SIDs.
- End moves to the next segment and lets routing choose the way. End.X does the same but sends the packet to one specific neighbor.
- The SRH list is stored in reverse and Segments Left is the index of the active entry. Routers that don't own the active SID never read the SRH.
- A segment list is trusted only inside the SR domain, so the edges must drop outside packets aimed at the SID block.
- H.Encaps wraps the packet and leaves it unmodified except for one step off its Hop Limit. H.Insert is only for the host that wrote the packet.
- On Linux a local SID is a route with an action, and the seg6 switch matters only for packets sent to the node's own addresses.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Locator Block | the leading bits that all locators in the SRv6 domain share | Anatomy of a 128-bit SRv6 SID |
| Locator Node | the bits after the block that are unique to one router | Anatomy of a 128-bit SRv6 SID |
| Endpoint Behavior | the 2-byte code that says what a SID does | How IS-IS advertises SRv6 (RFC 9352) |
| SRv6 Locator TLV (27) | the IS-IS record that carries the locator and the End SIDs under it | How IS-IS advertises SRv6 (RFC 9352) |
| Maximum SID Depth (MSD) | how deep a segment list a router says it can handle | How IS-IS advertises SRv6 (RFC 9352) |
| End.X | the endpoint behavior that sends the packet out to one specific neighbor | Endpoint behaviors: End and End.X |
| Segments Left | the index of the active entry in the segment list | Inside the Segment Routing Header (RFC 8754) |
| Last Entry | the index of the first segment of the path, counted from zero | Inside the Segment Routing Header (RFC 8754) |
| HMAC TLV | an optional keyed checksum that shows an authorized party chose the list | The same risk, and the three fences around it |
| Penultimate Segment Pop (PSP) | a flavor: the second-to-last segment removes the SRH | Endpoint flavors: popping and decapsulating the SRH |
| H.Encaps.Red | encapsulation that puts the first SID only in the outer destination address | Headend behaviors: H.Insert, H.Encaps, and H.Encaps.Red |
| seg6local | the Linux route type that binds a SID to an action | How Linux holds a SID |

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

   RFC 8200 §4 prohibits intermediate nodes from inserting extension headers into packets they did not originate. A source host writes its own packet, so the rule doesn't touch it. The RFC doesn't give its reason. Critics of insertion list Path MTU Discovery and IPsec Authentication Headers among the harms, and the lesson's reasoning is that a packet growing mid-flight can trigger a Packet Too Big error the original sender can't explain, and changes fields the Authentication Header protects.

   </details>

## Where you'll see this

- `srv6-locators-sids-locator`: configuring 32/16/16/0 locators in FRR's zebra daemon.
- `srv6-locators-sids-isis-sids`: inspecting RFC 9352 TLV 27, sub-TLV 43, `End`, and `End.X` in IS-IS and Linux.
- `srv6-locators-sids-srh-forwarding`: capturing the SRH on the wire as `Segments Left` counts down `2 → 1 → 0`.
- `srv6-host-steering-h-insert`: symmetric `H.Insert` from Linux hosts.
- `srv6-host-steering-h-encaps-dt6` and `srv6-host-steering-h-encaps-dx4`: `H.Encaps` wrapping unrouted IPv6 and IPv4 packets.
- `srv6-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 8754 §5.1, §7.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1): March 2020: nodes outside the SR domain are not trusted and can't use its SIDs, ingress filtering at the domain edges, full implementation blocks the attacks documented in RFC 5095; the HMAC TLV ensures the segment list isn't modified after generation (§2.1.2)
- [RFC 8754 §2, §4.1, §4.2, §5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-2): SRH fields, Last Entry and Flags; only the source inserts an SRH; transit nodes don't inspect it; filtering the SID block at domain borders
- [RFC 9352 §4, §5](https://www.rfc-editor.org/rfc/rfc9352.html#section-5): SRv6 MSD types; locators in TLV 236, which copy wins, and remote SIDs not installed
- [RFC 9352 §7.1, §7.2, §8.1, §8.2, §9](https://www.rfc-editor.org/rfc/rfc9352.html#section-7.1): the Locator TLV 27, End SID sub-TLV 5, End.X sub-TLVs 43 and 44, SID Structure sub-sub-TLV
- [RFC 8986 §4.1, §4.1.1, §4.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.1): `End` and `End.X` pseudocode, upper-layer header handling (Parameter Problem code 4)
- [RFC 8986 §10.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-10.2): Endpoint Behavior codepoints
- [ip-route(8), iproute2](https://man7.org/linux/man-pages/man8/ip-route.8.html): `encap seg6local action End|End.X nh6|End.DT6|End.DX4`, End accepts only non-zero Segments Left, `flavors psp` (End only; usp and usd not yet supported), `count` and its three counters
- [Linux kernel, Documentation/networking/seg6-sysctl.rst](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_enabled` (default 0) for SRH packets addressed to the node, and the HMAC and flow label settings with their defaults
- [RFC 8754 §4.3.1.2, §4.3.2, §5.4](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.4): Parameter Problem code 4; Segments Left 0 at a node's own interface address is ignored; ICMP errors matched with Segment List[0]; encapsulated packets per RFC 2473
- [RFC 8200 §4, §4.4](https://www.rfc-editor.org/rfc/rfc8200.html#section-4.4): extension headers are not inserted along the path; a Routing header with Segments Left 0 is ignored
- [RFC 9602](https://www.rfc-editor.org/rfc/rfc9602.html): the `5f00::/16` prefix for SRv6 SIDs
- [RFC 4193](https://www.rfc-editor.org/rfc/rfc4193.html): Unique Local IPv6 Unicast Addresses (`fc00::/7`)
- [RFC 5095](https://www.rfc-editor.org/rfc/rfc5095.html): Routing Header Type 0 deprecated, December 2007; a packet oscillating between two RH0-processing nodes, an 88-fold amplification, the risk publicized by Biondi and Ebalard, "IPv6 Routing Header Security", CanSecWest, Vancouver, April 2007
- [RFC 2473](https://www.rfc-editor.org/rfc/rfc2473.html): generic packet tunneling in IPv6
- [RFC 8402 §3.1.3, §8.2](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.3): a shorter prefix covers a node's SIDs; segment routing information must not leak out of the domain by default
- [RFC 8986 §3.2, §3.3, §4.2, §6](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.2): function values are opaque and advertised with a behavior code; routed and non-routed SIDs; End.X use and the 30-neighbor example; per-SID counters
- [RFC 8986 §4.16, §5](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.16): PSP, USP and USD, their use cases and the RFC 8200 reading; the list of headend behaviors
- [RFC 9602 §3, §5, §7](https://www.rfc-editor.org/rfc/rfc9602.html#section-3): Suresh Krishnan, October 2024: SIDs and RFC 4291, why a dedicated prefix, extra care without it
- [RFC 9352 §1, §7.2, §8, §9](https://www.rfc-editor.org/rfc/rfc9352.html#section-8): February 2023, authors; locator as a summary address; SIDs that must match their locator; what the SID Structure is for
- [RFC 8491 §1](https://www.rfc-editor.org/rfc/rfc8491.html#section-1): November 2018: why controllers need each node's Maximum SID Depth
- [RFC 5095 §1, §4.2](https://www.rfc-editor.org/rfc/rfc5095.html#section-1): the history of the RH0 problem since 2001; firewalls must not block all routing headers
- [RFC 4942 §2.1.1](https://www.rfc-editor.org/rfc/rfc4942.html#section-2.1.1): September 2007: a routing header used to evade destination filters
- [RFC 2460 §4.4](https://www.rfc-editor.org/rfc/rfc2460.html#section-4.4): the Type 0 header: addresses in travel order, Segments Left counting down, addresses swapped at each stop
- [RFC 8754 §2.1.2, §5.2, §7.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-2.1.2): what the HMAC covers and how it's verified; the server and top-of-rack switch example; attacks from compromised inside nodes
- [RFC 9259 §2.1](https://www.rfc-editor.org/rfc/rfc9259.html#section-2.1): June 2022: the O-flag in the SRH Flags field
- [RFC 4302 §3.3.3.1.2.1](https://www.rfc-editor.org/rfc/rfc4302.html#section-3.3.3.1.2.1): IPv6 header fields the IPsec Authentication Header protects
- [draft-previdi-6man-segment-routing-header-00](https://www.ietf.org/archive/id/draft-previdi-6man-segment-routing-header-00.txt) (March 2014) and [-05](https://www.ietf.org/archive/id/draft-previdi-6man-segment-routing-header-05.txt): early SRH drafts, first with Next Segment counting up, then with Segments Left and a reversed list
- [Appeal to the IESG on draft-ietf-spring-srv6-network-programming](https://datatracker.ietf.org/group/iesg/appeals/artifact/46), Gont, Alston and Steffann, April 2020, and the [IESG response](https://datatracker.ietf.org/group/iesg/appeals/artifact/47), June 2020
- [draft-filsfils-spring-srv6-net-pgm-insertion-09](https://www.ietf.org/archive/id/draft-filsfils-spring-srv6-net-pgm-insertion-09.txt): where the H.Insert name is defined (expired)
- [draft-smith-6man-in-flight-eh-insertion-harmful-02](https://www.ietf.org/archive/id/draft-smith-6man-in-flight-eh-insertion-harmful-02.txt), May 2020 (expired): the case against inserting headers in flight
- [draft-voyer-6man-extension-header-insertion-10](https://www.ietf.org/archive/id/draft-voyer-6man-extension-header-insertion-10.txt), November 2020 (expired): the case for insertion inside an SR domain, and the operators listed
- [Linux v6.8, net/ipv6/exthdrs.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/exthdrs.c) and [net/ipv6/seg6_local.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c): where the seg6 switch and the HMAC setting are read, and the author line (read, not run)
- [Linux 4.14 changes, Kernel Newbies](https://kernelnewbies.org/Linux_4.14): local segment processing added (the ip-route(8) manual dates the seg6local actions to Linux 4.14)
