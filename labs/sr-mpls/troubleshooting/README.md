# SR-MPLS troubleshooting

## Introduction

**The story so far.** `srmpls-primer` tells why segment routing exists, and the lessons after it
built a Segment Routing over Multiprotocol Label Switching (SR-MPLS) backbone layer by layer: label
blocks and global labels in Intermediate System to Intermediate System (IS-IS), fast reroute, and
traffic engineering with policies and color.

**The problem this lab poses.** Each of those layers depends on the one beneath it, and a labeled
packet that a router can't forward is usually dropped without a word to anyone. So when customer
traffic stops, the evidence is inside the core, in the routers' tables and on the links, and you
have to know where to look.

**Where this lab fits.** This is the last lab of the segment routing module. It gives you no new
mechanism: you use the show commands and packet captures from the labs before it, starting with
`srmpls-segment-routing-srgb-adj-sids`, to find and repair what is wrong yourself.

## Before you start

- `srmpls-reading-sids-and-igp`: Segment Routing Global Block (SRGB) label arithmetic, Prefix Segment Identifier (Prefix-SID) indexes, and how each router turns them into labels.
- `srmpls-reading-policies-and-flex-algo`: Segment Routing (SR) Policy validation, Binding SIDs, and Border Gateway Protocol (BGP) Color Extended Community steering.
- `srmpls-traffic-engineering-color-steering`: Intermediate System to Intermediate System (IS-IS) SR Type-Length-Value (TLV) encodings, Multiprotocol Label Switching (MPLS) Label Forwarding Information Bases (LFIBs), BGP color extended communities, and FRRouting (FRR) `pathd` Segment Routing Traffic Engineering (SR-TE) policy state.

## Scenario

An overnight maintenance window has gone wrong. The network is a six-router Segment Routing over MPLS (SR-MPLS) backbone with two planes, and both customer services are down. IS-IS adjacencies are up. The `r1 ↔ r5` internal BGP (iBGP) session in Autonomous System (AS) 65000 is `Established`. Yet client **`h1`** (`192.168.1.10`) reports **100% packet loss** to both **`h2`** (`192.168.2.10`, Bulk) and **`h3`** (`192.168.3.10`, Gold).

Here is how the backbone is meant to work:

- **Underlay SR-MPLS:** All six routers (`r1`–`r6`) run IS-IS Level 2 with the same **SRGB**, `16000–23999`. Each has a unique **Node Segment Identifier (Node-SID)** index `i` (`1`–`6`) bound to `10.255.0.<i>/32`, giving labels `16001`–`16006`. Core routers `r2`, `r3`, `r4`, and `r6` form a **BGP-free core**.
- **Bulk service (`192.168.2.0/24`, `h2`):** an uncolored BGP prefix from `r5` (`10.255.0.5`). From `r1` it must cross the **north plane** (`r1–r2–r3–r5`, metric `10` per link), leaving `r1:eth1` with the single MPLS label `16005`.
- **Gold service (`192.168.3.0/24`, `h3`):** tagged by `r5` with BGP Color `00:100`. Headend `r1` must steer it into an active **SR-TE** policy for `<color 100, endpoint 10.255.0.5>`, with **Binding SID (BSID)** `24001`. Gold crosses the **south plane** (`r1–r4–r6–r5`, metric `20` per link), leaving `r1:eth2` with MPLS label stack `[16006, 16005]`.

There are **three independent faults** hidden in the network. Diagnose all three with show commands and packet captures, and repair each one cleanly. Then verify that both Bulk and Gold work as designed.

| Node | Role | Loopback | Intended Node-SID | Interfaces |
|------|------|----------|-------------------|------------|
| `h1` | Client host | — | — | `eth1` 192.168.1.10/24 → `r1` |
| `r1` | Provider Edge (PE) · Headend (AS 65000) | 10.255.0.1/32 | `1` (`16001`) | `eth1` 10.0.1.0/31 → `r2` (10), `eth2` 10.0.2.0/31 → `r4` (20), `eth3` 192.168.1.1/24 → `h1` |
| `r2` | Core (P) · North transit | 10.255.0.2/32 | `2` (`16002`) | `eth1` 10.0.1.1/31 → `r1` (10), `eth2` 10.0.3.0/31 → `r3` (10) |
| `r3` | Core (P) · North transit | 10.255.0.3/32 | `3` (`16003`) | `eth1` 10.0.3.1/31 → `r2` (10), `eth2` 10.0.4.0/31 → `r5` (10) |
| `r4` | Core (P) · South transit | 10.255.0.4/32 | `4` (`16004`) | `eth1` 10.0.2.1/31 → `r1` (20), `eth2` 10.0.5.0/31 → `r6` (20) |
| `r6` | Core (P) · South transit | 10.255.0.6/32 | `6` (`16006`) | `eth1` 10.0.5.1/31 → `r4` (20), `eth2` 10.0.6.0/31 → `r5` (20) |
| `r5` | PE · Tailend (AS 65000) | 10.255.0.5/32 | `5` (`16005`) | `eth1` 10.0.4.1/31 → `r3` (10), `eth2` 10.0.6.1/31 → `r6` (20), `eth3` 192.168.2.1/24 → `h2`, `eth4` 192.168.3.1/24 → `h3` |
| `h2` | Bulk service | — | — | `eth1` 192.168.2.10/24 → `r5` |
| `h3` | Gold service | — | — | `eth1` 192.168.3.10/24 → `r5` |

## Concepts for this lab

**Why iBGP can stay up while customer traffic drops.** The plain idea: in this backbone, the customer routes and the labels that carry them are two separate layers, and either can break alone. The underlay is IS-IS loopbacks and MPLS labels. The overlay is the iBGP customer prefixes.

Core (`P`) routers never run BGP. They hold no routes to `192.168.1.0/24`, `192.168.2.0/24` or `192.168.3.0/24`. They forward customer packets only by switching the outer MPLS label toward the egress PE's loopback.

So PE-to-PE loopback pings (`10.255.0.1` ↔ `10.255.0.5`) and the Transmission Control Protocol (TCP) iBGP session can stay healthy over bare Internet Protocol (IP). Meanwhile customer traffic blackholes the moment MPLS encapsulation breaks on any hop along the path.

**Why nobody gets an error message.** A lost letter with no return address never comes back, and a labeled packet is much the same. When a router receives a label it has no entry for, it must discard the packet. The MPLS architecture explains why it may not simply take the label off and forward the rest as IP: the packet could loop, or the label may have stood for something the IP header doesn't say ([Request for Comments (RFC) 3031 §3.18](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.18)). Telling the sender is hard too. A core router without BGP routes doesn't know the way back to a customer's address, so it can't just address an error message to it ([RFC 3032 §2.3.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.3.1)). From the outside you may see nothing but silence. The evidence is inside the core, in the tables and on the links.

**Bottom-up fault isolation.** Troubleshoot an SR-MPLS backbone **bottom up**, because each layer's forwarding state depends on the layer beneath it. Checking SR-TE policies or BGP routes first wastes time when a lower layer is broken:

```mermaid
flowchart TD
  L1["1. IGP reachability (IS-IS L2)"] --> L2["2. SR-Capabilities & SRGB (TLV 242)"]
  L2 --> L3["3. Prefix-SIDs & LFIB (TLV 135)"]
  L3 --> L4["4. BGP routes & Color (0x030b)"]
  L4 --> L5["5. SR-TE policy & recursive FIB"]
```

**Why the order works.** It's like a dark room: you check the fuse before you replace the lamp. A layer uses what the layer below produced, so trouble travels up and never down.

If you start at the top, you see a symptom and can't tell whether that layer is broken or was handed nothing to work with. If you start at the bottom, the first layer that doesn't match the design had sound input from below, so that is where to look closer. The cost is patience: you spend a few commands on layers that turn out to be fine. One passed check also covers only what you looked at, one router and one label at a time.

**Three steps behind every label.** In a distributed segment routing network like this one, the segments are allocated and signaled by the Interior Gateway Protocol (IGP) (IS-IS, Open Shortest Path First (OSPF) or BGP; here IS-IS) ([RFC 8402 §1](https://www.rfc-editor.org/rfc/rfc8402.html#section-1)). The Label Distribution Protocol (LDP) and the Resource Reservation Protocol (RSVP) assign labels hop by hop, but segment identifiers need not be assigned that way ([RFC 8287 §1](https://www.rfc-editor.org/rfc/rfc8287.html#section-1)).

A Prefix-SID goes through three steps instead:

1. Its owner *announces* it. Look in the IS-IS database.
2. Every other router *computes* what that means for itself. Look in the Prefix-SID view.
3. Each of them *installs* the result for forwarding. Look in the label table.

A capture then shows what really left the router. Comparing neighboring steps tells you between which two the story changes.

What each layer does, and what it depends on:

- **Layer 1, Interior Gateway Protocol (IGP) reachability (IS-IS Level 2, RFC 5305).** Every router must bring up adjacencies, synchronize the Link-State Database (LSDB), and compute Shortest Path First (SPF) routes to all `/32` loopbacks (`10.255.0.1/32–10.255.0.6/32`). Without an IGP route to a loopback, neither MPLS labels nor recursive iBGP next hops can resolve.
- **Layer 2, SR-Capabilities and SRGB bounds (RFC 8667 §3.1; RFC 8660 §2.4).** Each router advertises its SRGB (`Base` and `Range`) inside the IS-IS Router Capability TLV 242. Router `R` computes an outgoing label toward next hop `NH` for Prefix-SID index `idx`. It first checks `idx < SRGB_range(NH)`, then programs `SRGB_base(NH) + idx`.
- **Layer 3, Prefix-SIDs, Penultimate Hop Popping (PHP) and the LFIB (RFC 8667 §2.1; RFC 8660 §2.5–§2.7).** Every `/32` loopback carries a unique Prefix-SID index in Extended IP Reachability TLV 135. Each router turns it into an LFIB entry: a `Swap` for distant nodes, or a PHP entry (`Pop` / `implicit-null`) for directly connected neighbors. Two different prefixes should never map to the same incoming label. If they do, the default tie-breaker in RFC 8660 §2.5.1 applies (an implementation may use another, so operators must run the same rules everywhere): lowest administrative distance of the SID assignment, then Forwarding Equivalence Class (FEC) type, then address family, then the numerically smallest encoded FEC value. The winning FEC is installed, and the losing one gets no label.
- **Layer 4, BGP service routes and Color Extended Communities (RFC 9012 §4.3).** Egress PEs advertise customer prefixes with their loopback as `NEXT_HOP`. They may attach an 8-byte Color Extended Community (`0x030b`, written `Color:00:100` in FRR) to signal transport intent, with no per-prefix tunnel config on ingress routers.
- **Layer 5, SR-TE policy and automated steering (RFC 9256 §2, §5.1, §6, §8.4).** The headend validates each `<color, endpoint>` policy by resolving its first segment in Zebra's LFIB. (An adjacent first hop is stripped by first-segment PHP reduction.) It installs the BSID in `show mpls table`, and binds colored BGP prefixes to the active policy's label stack.

**Signs of trouble, and what they can mean.** Each row is a real way an SR-MPLS network can break. Some of them are in this lab, others are not; the table is a menu of things to rule in or out, in no particular order.

| Where you look | What you see | What it can mean |
|---|---|---|
| `show mpls table` on the penultimate router | label `0` (explicit-null) toward the egress instead of a pop | the owner set the P and E flags on its Prefix-SID (RFC 8667 §2.1; `srmpls-segment-routing-php-flags`) |
| `show sr-te policy` | the policy is `Inactive` | no candidate path's first segment resolves on the headend (RFC 9256 §5.1) |
| `show isis route prefix-sid` | the SID index is shown, but `Label Op.` is `no-op.` | the index is outside the next hop's advertised SRGB range, so no outgoing label can be computed (RFC 8660 §2.4) |
| `show ip route isis` | a loopback is missing | no adjacency or LSDB path to that router, so nothing above Layer 1 can resolve |
| `show bgp ipv4 unicast <prefix>` on the headend | no `Color:` extended community | the egress PE never attached it, or something on the way stripped it (RFC 9012 §4.3) |
| `show isis route prefix-sid` and `show mpls table` | `-` in both the `SID` and `Label Op.` columns, and no LFIB entry | the Prefix-SID is unresolved, or two prefixes claimed the same label and this one lost the tie-break (RFC 8660 §2.5.1) |
| `show ip route <prefix>` | a colored route resolves over the plain IGP path, not the policy | FRR's inbound route-map has no `set sr-te color` (`srmpls-traffic-engineering-color-steering`), or there is no `Active` policy for that color and endpoint, so `CO=00` falls back to the IGP (RFC 9256 §8.8.1) |
| a capture on each hop | the label value changes from hop to hop | routers use different SRGB bases: legal, but RFC 8402 §2 strongly recommends one SRGB everywhere |
| a capture on the next link | labeled packets go in but never come out, though the tables look right | Linux discards MPLS packets on an interface whose `net.mpls.conf.<interface>.input` is `0` ([Linux MPLS sysctl](https://docs.kernel.org/networking/mpls-sysctl.html)) |

**Pair control-plane tables with data-plane proof.** Verify every repair at both planes. First confirm clean state in `show isis segment-routing node`, `show isis route prefix-sid`, `show mpls table` and `show sr-te policy detail`. Then confirm the recursive label stack in `show ip route <prefix>`, test host-to-host reachability, and inspect the MPLS shim headers (label values and Bottom-of-Stack `S` bit) in packet captures.

Sometimes every control-plane table looks healthy, yet packets still drop in transit. The designers of Label-Switched Path (LSP) Ping started from that case: when a path fails to deliver user traffic, the MPLS control plane can't always detect it ([RFC 8029 §2](https://www.rfc-editor.org/rfc/rfc8029.html#section-2)). MPLS LSP Ping and Traceroute for Segment Routing (RFC 8287) can then help find the bad hop. See `srmpls-reading-sids-and-igp` and `srmpls-reading-policies-and-flex-algo` for deeper background.

<details class="deeper"><summary>Going deeper: reading an MPLS label in a capture</summary>

Every label on a packet is a 4-byte shim header between the Ethernet header and the IP packet,
with EtherType `0x8847` (RFC 3032 §2.1, §5). It has four fields:

| Field | Bits | What it tells you |
|---|---|---|
| Label | 20 | the value the next router looks up, 0–1048575; 0–15 are reserved |
| Traffic Class (TC) | 3 | the quality-of-service marking, often copied from the IP Differentiated Services Code Point (DSCP) |
| Bottom of Stack (S) | 1 | 1 on the last label before the IP header, 0 on every other |
| Time to Live (TTL) | 8 | decremented by each label-switching router, like the IP TTL |

`tcpdump` prints each shim on one line, outermost first, for example
`MPLS (label 16005, tc 0, [S], ttl 63)`: `[S]` appears only on the bottom label. A two-label stack
prints two `MPLS (...)` groups, and only the second has `[S]`. Comparing a capture on each link of
a path with the table on the router before it answers the most useful question in MPLS
troubleshooting: did this router push, swap or pop what its table says it should? A missing shim
means the packet left as plain IP; in a BGP-free core the next router then looks up a customer
destination it has no route for.

</details>

<details class="deeper"><summary>Going deeper: how LSP Ping tests a label path without trusting the control plane</summary>

The plain idea: send a probe that is forwarded *only* by its labels, and have every router that
touches it report what it thinks the label means. RFC 8029 defines the MPLS echo request: a User
Datagram Protocol (UDP) packet to port 3503, carried under the same label stack as real traffic.
Its IPv4 destination is in 127/8 and its IP TTL is 1 (RFC 8029 §2.1, §4.3), so if the label path
ends early the probe can never be routed onward as ordinary IP.

Inside, a Target FEC Stack TLV says what the sender believes the labels stand for. RFC 8287 §5
adds Segment Routing entries: type 34 (IPv4 IGP-Prefix SID), 35 (IPv6 IGP-Prefix SID) and 36
(IGP-Adjacency SID). The router that receives the probe checks that entry against its own
control plane and answers with a return code (RFC 8029 §3.1), for example 3 ("egress for the FEC")
or 8 ("label switched"). In traceroute mode the sender sets the MPLS TTL to 1, 2, 3 and so on, so
each hop in turn expires the probe and reports. A hop whose answer disagrees with the probe's FEC
is where control plane and data plane part company. This lab uses captures and tables instead.

**Where it came from.** K. Kompella of Juniper Networks and G. Swallow of Cisco published the first version as [RFC 4379](https://www.rfc-editor.org/rfc/rfc4379.html) in February 2006. RFC 8029 replaced it in March 2017, and RFC 8287 added segment routing that December. They modeled it on ordinary ping and traceroute: ping checks whether the path works, traceroute finds where it stops.

**Why an address in 127/8?** The authors wanted a probe that is never forwarded as IP and never reaches a customer, even when the path is broken in unknown ways. They rejected private addresses, because customer networks often use them. A 127 address is discarded by hosts and not forwarded by routers by default, and the range is large enough to vary the address and so test every equal-cost path ([RFC 8029 §2.1](https://www.rfc-editor.org/rfc/rfc8029.html#section-2.1)).

**What it can miss.** A probe can arrive although the packet took the wrong road. RFC 8287 gives the example of an Adjacency-SID programmed toward the wrong neighbor: the next label may still bring the packet to its destination. Traceroute may show that detour, but may not help when the packet only used the wrong one of two parallel links ([RFC 8287 §4.1](https://www.rfc-editor.org/rfc/rfc8287.html#section-4.1)).

</details>

Connect with `labctl connect srmpls-troubleshooting r1`, or click any node in the topology.

## Part 1 — Bottom-up SR-MPLS fault isolation and Bulk path recovery

When traffic blackholes across a BGP-free SR-MPLS core, reading configs at random wastes time. An SR-MPLS forwarding path depends on a strict five-layer chain. A break at any lower layer breaks every layer above it. Here is the chain again, with the command to check each layer:

| Layer | Mechanism | RFC | Diagnostic command on FRR |
|-------|-----------|----------------------------|---------------------------|
| 1. IGP reachability | L2 adjacencies and loopback SPF | RFC 5305 | `show isis neighbor`, `show ip route isis` |
| 2. SR-Capabilities | TLV 242 SRGB `[Base, Range]` per node | RFC 8667 §3.1, RFC 8660 §2.4 | `show isis segment-routing node` |
| 3. Prefix-SIDs & LFIB | TLV 135 Prefix-SID → MPLS label programming | RFC 8667 §2.1, RFC 8660 §2.5 | `show isis route prefix-sid`, `show mpls table` |
| 4. BGP service routes | Next hop and Color Extended Community | RFC 9012 §4.3 | `show bgp ipv4 unicast <prefix>` |
| 5. SR-TE policy & Forwarding Information Base (FIB) | `<color, endpoint>` policy, BSID, recursive FIB | RFC 9256 §2, §5.1, §6, §8 | `show sr-te policy detail`, `show ip route <prefix>` |

Work up the table one layer at a time. Stop at the first layer whose state differs from the design in **Scenario**: that layer is where to look closer. Compare what each router advertises with what the routers around it program, not just what one router shows.

```show
title: Bottom-up SR-MPLS diagnostic sweep from r1
text: Check the lower layers (IS-IS, SR state, LFIB) hop by hop before touching BGP or SR-TE. Live mode captures MPLS frames on r1–r2 once north-plane forwarding recovers.
live: {link: "r1:eth1", filter: "mpls", match: "Echo", label: "MPLS on r1–r2", color: "#e8590c"}
simulate:
  - {from: h1, to: r1, label: "1. Ping Bulk (192.168.2.10)", at: 0, color: "#e8590c"}
  - {from: r1, to: r2, label: "2. Check this hop's tables", at: 0.9, color: "#1c7ed6"}
  - {from: r2, to: r3, label: "3. Check this hop's tables", at: 1.8, color: "#1c7ed6"}
  - {from: r3, to: r5, label: "4. Check the last hop → h2", at: 2.7, color: "#2b8a3e"}
```

```show
title: "The sweep as an order: one layer, one command"
text: Step through the five layers from the bottom up. Run each command on r1, then on the routers along the path, and compare with the design in Scenario.
simplifies: "The method only: which layer, in which order, with which command (the table above). No output is shown; what you find is yours to read."
scene:
  type: lanes
  from: "srmpls-troubleshooting, the five-layer table in Part 1 (commands only, no output)"
  lanes: [{igp: "1 IS-IS reach"}, {srgb: "2 label blocks"}, {sid: "3 SIDs, labels"}, {bgp: "4 BGP routes"}, {te: "5 SR-TE policy"}]
  slots: [{a: "first"}, {b: "then"}, {c: "then"}, {d: "then"}, {e: "last"}]
  items:
    - {id: i1, lane: igp, at: a, text: "neighbors, loopbacks", hidden: true}
    - {id: i2, lane: srgb, at: b, text: "label block per router", hidden: true}
    - {id: i3, lane: sid, at: c, text: "SIDs in label tables", hidden: true}
    - {id: i4, lane: bgp, at: d, text: "next hop and color", hidden: true}
    - {id: i5, lane: te, at: e, text: "policy active? route?", hidden: true}
simulate:
  - caption: "Layer 1, can the routers reach each other's loopbacks? IS-IS neighbors up, loopback routes there: show isis neighbor, show ip route isis."
    pins: {now: a}
    add: [i1]
  - caption: "Layer 2, does every router advertise its label block (SRGB, in IS-IS TLV 242)? show isis segment-routing node."
    pins: {now: b}
    add: [i2]
  - caption: "Layer 3, do the routers' own labels (Prefix-SIDs) turn into label table entries, hop by hop? show isis route prefix-sid, show mpls table."
    pins: {now: c}
    add: [i3]
  - caption: "Layer 4, do the customer routes from BGP have the right next hop and color? show bgp ipv4 unicast <prefix>."
    pins: {now: d}
    add: [i4]
  - caption: "Layer 5, is the color-steered policy active, and where does the route really go? show sr-te policy detail, show ip route <prefix>. Stop at the first layer that differs from the design."
    pins: {now: e}
    add: [i5]
```

Start by confirming the outage from `h1` and running the Layer 1–3 audit on `r1`:

```bash on:h1
ping -c 2 -W 1 192.168.2.10
ping -c 2 -W 1 192.168.3.10
```

```on:r1
show isis neighbor
show isis segment-routing node
show isis route prefix-sid
show ip route 192.168.2.0/24
```

```vendors
ios-xr:
  cmd: |
    show isis neighbors
    show isis segment-routing label table
    show isis database verbose
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
```

**Predict:** Going bottom up on `r1`, at which layer does the state for the path to `10.255.0.5` first stop matching the design? Why can a break there stop `h1 → h2` even though `r1` can ping `10.255.0.5` directly?

**Task 1.** `h1` cannot reach Bulk service `h2` (`192.168.2.10`). Find the fault and fix it, so that Bulk forwarding matches the design in **Scenario**.

After your fix, compare `show isis segment-routing node` and `show isis route prefix-sid` on `r1` with the design table again. Then run **Ping Bulk (h1 → h2)** from **Tests**: it should show 0% loss.

### What happened

With the fault fixed, `r1` programs label `16005` into its LFIB. `192.168.2.0/24` resolves with `encap mpls 16005` again across the BGP-free core. Before moving on, write down in your own words what was wrong, and which router's link-state packet first showed the difference.

> **Think about it:** Why could `r1` still reach `10.255.0.5` over IP while `h1` could not reach `192.168.2.10`?

## Part 2 — Auditing the label-switching state across the core

Bulk working again proves only the labels the north path uses. An engineered path across the south plane (`r1–r4–r6–r5`) needs a label for every segment it lists. So audit the whole domain, not just one path. Here is a general way to audit one label from end to end:

```mermaid
flowchart TD
  A["List the labels the design expects (Scenario table)"] --> B{"Each one in show mpls table?"}
  B -- yes --> F["Next label"]
  B -- no --> C["show isis route prefix-sid: SID and Label Op. for that prefix"]
  C --> D["show isis database detail: what the owning router advertises"]
  D --> E["Compare with the design and with the other routers' advertisements"]
```

```show
title: From an advertised Node-SID to an LFIB entry on r1
text: Step through how one router's Node-SID becomes labels in r1's Label Forwarding Information Base (LFIB), and what to compare for each label. Simulated.
tables:
  "r1: show mpls table (excerpt)":
    columns: [in label, out label, next hop]
    rows: []
  "Audit one label":
    columns: [check, where]
    rows: []
simulate:
  - caption: "r2 floods its Link State PDU (LSP). Its Router Capability TLV (242) carries the Segment Routing Global Block (SRGB) 16000–23999, and its TLV 135 entry for 10.255.0.2/32 carries a Prefix-SID sub-TLV with index 2 (RFC 8667 §2.1, §3.1)."
    send:
      - path: [r2, r1]
        label: r2's LSP
        color: "#2b8a3e"
        pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, SRGB: "16000–23999", Prefix: 10.255.0.2/32, SID index: 2}
    tables:
      "Audit one label": {set: [["the owner advertises the design index", "show isis database detail"]]}
  - caption: "r1 turns the index into a label: the SRGB base plus the index, 16000 + 2 = 16002 (RFC 8660 §2.4). r2 is r1's direct neighbor, so r1 pops the label before sending to r2: Penultimate Hop Popping (PHP), shown as implicit-null."
    tables:
      "r1: show mpls table (excerpt)": {set: [["16002", implicit-null, 10.0.1.1]]}
      "Audit one label": {set: [["each router maps it to a label", "show isis route prefix-sid"]]}
  - caption: "A Node-SID further away is swapped, not popped. r1's shortest path to r3 (10.255.0.3, index 3) runs through r2, so r1 sends 16003 to r2 unchanged (the SRGB is the same everywhere), and r2, the penultimate hop, pops it toward r3."
    send:
      - {path: [r1, r2], label: "MPLS 16003", color: "#e8590c"}
      - {path: [r2, r3], label: "no label (PHP)", color: "#e8590c", at: 0.9}
    tables:
      "r1: show mpls table (excerpt)": {set: [["16003", "16003", 10.0.1.1]]}
      "Audit one label": {set: [["the LFIB has it, with Pop or Swap", "show mpls table"]]}
  - caption: "Repeat these three checks for every label the Scenario table lists, 16001 to 16006, on r1 and on r4. A label that is advertised but missing from an LFIB, or shown as - or no-op., is the one to trace: who should advertise it, and what the LSPs actually carry."
```

Run a full Layer 3 audit across `r1`, `r4`, and the IS-IS LSDB:

```on:r1
show isis route prefix-sid
show mpls table
show isis database detail
```

```vendors
ios-xr:
  cmd: |
    show isis segment-routing label table
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
```

```on:r4
show mpls table
```

**Predict:** Are all the labels the design expects (`16001`–`16006`) present in `show mpls table` on `r1` and `r4`? For any that is missing, what would happen to a packet that carries it? And what do the routers' Link State Protocol Data Units (LSPs, `r1.00-00` through `r6.00-00`) say about it?

**Task 2.** The core's label-switching state is incomplete. Find the fault and fix it, so that `r1` and `r4` program every remote Node-SID in their LFIBs.

Verify with `show isis route prefix-sid` and `show mpls table` on `r1` and `r4`. Every remote loopback should show its design SID index and a valid `Pop` or `Swap` operation. There should be no `-` or `no-op.` entries at all.

### What happened

With the fault fixed, every router installs every remote Node-SID, and the south plane has complete end-to-end label-switching state. Write down which label was missing, which LSP explained why, and what the routers did with the information they were given.

> **Think about it:** A label can be missing from an LFIB for several reasons. IS-IS may have no route to the prefix. Nobody may have advertised a SID for it. The index may fall outside a neighbor's SRGB. Or two prefixes may have claimed the same label. Which outputs tell these cases apart?

## Part 3 — Restoring color-steered Gold forwarding on the south plane

Now move up to Layers 4 and 5. Check how `192.168.3.0/24` (Gold) arrives on `r1` through BGP. Then check how `r1` resolves its `(next-hop, color)` pair against `pathd`.

Look at BGP, the Routing Information Base (RIB), the running SR-TE config and the `pathd` state on `r1`. Compare with `r5` if you need to:

```on:r1
show bgp ipv4 unicast 192.168.3.0/24
show ip route 192.168.3.0/24
show sr-te policy detail
show running-config
```

```vendors
ios-xr:
  cmd: |
    show bgp ipv4 unicast 192.168.3.0/24
    show segment-routing traffic-eng policy detail
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

```show
title: Target dual-plane forwarding after all three faults are resolved
text: Once Task 3 is complete, run Steady dual-path ping in Tests and click Live to confirm Gold MPLS frames cross r1–r4 while Bulk crosses r1–r2.
live: {link: "r1:eth2", filter: "mpls", match: "Echo", label: "Gold on r1–r4", color: "#2b8a3e"}
simulate:
  - {path: [h1, r1, r2, r3, r5, h2], label: "Bulk: [16005] (north)", at: 0, color: "#e8590c"}
  - {path: [h1, r1, r4, r6, r5, h3], label: "Gold: [16006, 16005] (south)", at: 0.4, color: "#2b8a3e"}
```

**Predict:** Look at `show bgp ipv4 unicast 192.168.3.0/24`, `show ip route 192.168.3.0/24` and `show sr-te policy detail` on `r1`. Which link and label stack does Gold use now, and how does that compare with the design?

<!-- leak-ok: binding-sid candidate-path 24001 (Task 3's spec: the checks grade this policy) -->
**Task 3.** Gold reaches `h3`, but not the way the design says. Find the fault and fix it, so that three things hold:

- Gold (`192.168.3.0/24`) is steered as **Scenario** describes: an `Active` `<color 100, endpoint 10.255.0.5>` policy with BSID `24001`, out `eth2` with label stack `[16006, 16005]` across the south plane.
- Bulk (`192.168.2.0/24`) stays on the north plane (`eth1`, `[16005]`).
- **Ping Gold (h1 → h3)** passes with `0%` packet loss.

Verify on `r1` and `h1`. Then run **Steady dual-path ping (h1 → h2 & h3, 30 s)** in **Tests**, and confirm the two paths in **Flows** and **Capture** (preset **MPLS** on `r1–r2` vs `r1–r4`):

```on:r1
show sr-te policy detail
show mpls table
show ip route 192.168.3.0/24
show ip route 192.168.2.0/24
```

### What happened

With every layer intact, Bulk traffic (`192.168.2.0/24`) crosses `r1–r2–r3–r5` under the single label `16005`. Gold traffic (`192.168.3.0/24`) crosses `r1–r4–r6–r5` under the stacked labels `[16006, 16005]`. Write down which layer the last fault sat at, and which output showed it first.

## Implementation notes

- **FRR 10.4 `show isis route prefix-sid` diagnostics:** FRR shows two SR-MPLS problems differently here. An out-of-range downstream SRGB shows the prefix's SID index with `Label Op.: no-op.`. An unresolved or colliding Prefix-SID shows `-` in both the `SID` and `Label Op.` columns. (Both are rows in the signs table in Concepts.)
- **FRR 10.4 `pathd` policy `name` caveat:** As noted in `srmpls-traffic-engineering-sr-policies`, leave out the optional `name <WORD>` line directly under `policy color ... endpoint ...` in FRR 10.4. (A candidate-path `name PRIMARY` works cleanly both interactively and in batch mode.)
- **Config ordering in `frr.conf`:** In FRR integrated configs (`vtysh -b`), `segment-routing` / `traffic-eng` blocks must come after the `router bgp` and `route-map` stanzas. Otherwise their nested `exit` statements end configuration mode too early for other daemons.

## Summary

- Customer routes and the labels that carry them are separate layers. The iBGP session and loopback pings can stay up while customer traffic is lost.
- A core router discards a packet whose label it doesn't know, and often can't tell the sender. The evidence is in the tables and on the links.
- Work from the bottom up: IS-IS reachability, label blocks, Prefix-SIDs and the label table, BGP routes and colors, then the SR-TE policy.
- Stop at the first layer that doesn't match the design. The layers below it gave it sound input.
- A Prefix-SID is announced by its owner, computed by every other router, and installed for forwarding. Comparing neighboring steps shows where the story changes.
- One passed check covers only what you looked at: one router and one label at a time.
- Prove each repair in both planes: the tables first, then a ping and a capture on each link.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | The IS-IS loopbacks and MPLS labels that carry everything else | Concepts for this lab |
| Overlay | The iBGP customer prefixes that ride on the underlay | Concepts for this lab |
| BGP-free core | Core routers that forward customer packets by label only and hold no customer routes | Concepts for this lab |
| Segment Routing Global Block (SRGB) | The label range, a base and a range, that a router advertises for global labels | Concepts for this lab |
| Prefix-SID index | The number a router advertises for its loopback; adding an SRGB base gives the label | Concepts for this lab |
| Label Forwarding Information Base (LFIB) | The table that maps an incoming label to a swap or a pop | Concepts for this lab |
| Penultimate Hop Popping (PHP) | The router next to the destination router pops the label before sending | Concepts for this lab |
| Color Extended Community | The BGP tag that signals which kind of transport a route asks for | Concepts for this lab |
| Binding SID (BSID) | The label in the headend's table that stands for the whole policy | Concepts for this lab |
| LSP Ping | A probe forwarded only by its labels, used to find a hop where tables and forwarding disagree | Going deeper: how LSP Ping tests a label path without trusting the control plane |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-troubleshooting
```

## Further consideration

1. **Silent blackholes in SR-MPLS:** A label that fails to program can leave loopback pings and iBGP working over bare IP while customer traffic blackholes (Concepts). How would you monitor for unprogrammed Prefix-SIDs in production telemetry before customers notice?
2. **Preventing SR configuration errors at scale:** Many SR-MPLS mistakes are routine manual ones: block bounds, index assignment, PHP flags, BSID ranges, color communities, route-maps, policy provisioning. What mix of IP Address Management (IPAM)-driven automation, Yet Another Next Generation (YANG) validation and pre-commit checks would keep them from ever reaching a production router?
3. **Blast radius of a duplicate Prefix-SID (RFC 8660 §2.5):** Under RFC 8660 §2.5.1, every router is meant to run the same default tie-breaker when two prefixes advertise the same SID index. Why is a *deterministic* loss of one prefix still far better than routers each installing a different winner? (Trace what happens if `r1` installs prefix A for a label while `r4` installs prefix B for the same label.)
4. **Isolating data-plane vs control-plane MPLS drops (RFC 8287):** Suppose every control-plane table (`show isis`, `show mpls table`, `show sr-te policy`) looked 100% clean, yet Gold traffic still dropped in the core. How would LSP Ping and Traceroute for Segment Routing (RFC 8287) find a silent Application-Specific Integrated Circuit (ASIC) or FIB corruption along a stacked SR-TE path?

## Reference

- [RFC 3031 §3.18](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.18): MPLS Architecture, January 2001; why a packet with an unknown label is discarded (Concepts)
- [RFC 3032 §2.3.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.3.1): why a core router may not be able to send an error message back to the source (Concepts)
- [RFC 8402 §1](https://www.rfc-editor.org/rfc/rfc8402.html#section-1): segments allocated and signaled by the IGP (Concepts)
- [RFC 8287 §1, §4.1](https://www.rfc-editor.org/rfc/rfc8287.html#section-4.1): how SID assignment differs from LDP and RSVP; what path tests can miss (Concepts)
- [RFC 8029 §2, §2.1](https://www.rfc-editor.org/rfc/rfc8029.html#section-2): why the control plane can't detect every failure; the choice of 127/8 (Concepts)
- [RFC 4379](https://www.rfc-editor.org/rfc/rfc4379.html): the first LSP Ping specification, February 2006 (Concepts)
- [RFC 8660 §2.4–§2.6](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.4): SR-MPLS SID-to-label mapping, out-of-range SRGB handling, incoming label collision tie-breaking, and outgoing label programming
- [RFC 8667 §2.1, §3.1](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1): IS-IS Prefix-SID sub-TLV 3 and SR-Capabilities sub-TLV 2 (Parts 1–2)
- [RFC 9256 §2, §5.1, §6, §8](https://www.rfc-editor.org/rfc/rfc9256.html#section-2): SR Policy `<headend, color, endpoint>`, segment-list validity, BSID, and BGP color steering (Part 3)
- [RFC 9012 §4.3](https://www.rfc-editor.org/rfc/rfc9012.html#section-4.3): BGP Color Extended Community (`0x030b`) (Part 3)
- [RFC 8667 §2.1](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1) and `srmpls-segment-routing-php-flags`: the P and E flags and explicit-null (signs table)
- [RFC 9256 §8.8.1](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.8.1): `CO=00` fallback to the IGP path (signs table)
- [RFC 8402 §2](https://www.rfc-editor.org/rfc/rfc8402.html#section-2): one SRGB everywhere strongly recommended (signs table)
- [Linux kernel MPLS sysctl](https://docs.kernel.org/networking/mpls-sysctl.html): `net.mpls.conf.<interface>.input` (signs table)
- [RFC 3032 §2.1, §5](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): the MPLS shim header fields and EtherType `0x8847` (Concepts)
- [RFC 8287, §5](https://www.rfc-editor.org/rfc/rfc8287.html#section-5): Label Switched Path (LSP) Ping/Traceroute for Segment Routing IGP-Prefix and IGP-Adjacency SIDs, and the SR sub-TLVs 34–36 in the Target FEC Stack (§5) (Concepts, Further consideration)
- [RFC 8029 §2.1, §3.1, §4.3](https://www.rfc-editor.org/rfc/rfc8029.html#section-4.3): MPLS echo request, 127/8 destination and return codes (Concepts)
- [FRR IS-IS and `pathd` documentation](https://docs.frrouting.org/en/latest/pathd.html): `show isis segment-routing node`, `show isis route prefix-sid`, `show mpls table`, and `show sr-te policy detail` (Parts 1–3)
