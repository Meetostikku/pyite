# Prefix-SIDs, Node-SIDs, and global label switching

## Introduction

**The story so far.** `srmpls-primer` tells why segment routing exists: the routing protocol hands
out the Multiprotocol Label Switching (MPLS) labels, so the Label Distribution Protocol (LDP) can go.
In `srmpls-segment-routing-srgb-adj-sids`, Intermediate System to Intermediate System (IS-IS) gave
every router a Segment Routing Global Block (SRGB) and local Adjacency Segment Identifiers
(Adj-SIDs). But an Adj-SID only crosses one link.

**The problem this lab solves.** To carry customer traffic end to end, every router needs one label
for each destination that they all agree on: a **Prefix Segment Identifier (Prefix-SID)**, taken
from the SRGB by index. The Concepts section explains how it works.

**Where it came from.** That one label replaces a lot of work. With the Label Distribution Protocol (LDP), a router collects a label for the prefix from every neighbor. With Resource Reservation Protocol - Traffic Engineering (RSVP-TE), one tunnel follows one path, so using several equal paths takes several tunnels. The people behind segment routing listed both as reasons for it ([March 2013 draft §2.1–§2.2](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt)). What you give up is choice: a Prefix-SID goes where the shortest path goes, and nowhere else.

**Where this lab fits.** This is the second of three labs in the segment routing series, after
`srmpls-segment-routing-srgb-adj-sids`. Here every loopback gets a global index and customer
traffic crosses the core. The next lab, `srmpls-segment-routing-php-flags`, controls how the last
label is removed.

## Before you start

- `srmpls-reading-sids-and-igp`: the Segment Routing reading lesson. It covers Prefix-SID flags, label arithmetic with uniform and non-uniform label blocks, and the Multiprotocol Label Switching (MPLS) header.
- `srmpls-segment-routing-srgb-adj-sids`: the previous lab. There Intermediate System to Intermediate System (IS-IS) got its Segment Routing Global Block (SRGB) `16000–23999` and automatic Adjacency Segment Identifiers (Adj-SIDs), and you read the label table, the Label Forwarding Information Base (LFIB).

## Scenario

All five routers now run IS-IS Segment Routing over MPLS (SR-MPLS). They share a uniform SRGB of `16000–23999`, and each has local Adj-SIDs. Site A (`h1`) still cannot reach Site B (`h2`), because no router has advertised a global label for its loopback yet.

In this lab you give each router a global Node-SID index. Traffic then crosses the core, which runs no Border Gateway Protocol (BGP). It takes the north shortest path, `r1–r2–r3–r5` (metric 30), instead of the south path `r1–r4–r5` (metric 40).

| Node | Role | Loopback | Node-SID | Resulting label |
|------|------|----------|----------|-----------------|
| `r1` | Provider Edge (PE) | 10.255.0.1/32 | index `1` | `16001` |
| `r2` | Core (P) | 10.255.0.2/32 | index `2` | `16002` |
| `r3` | Core (P) | 10.255.0.3/32 | index `3` | `16003` |
| `r4` | Core (P) | 10.255.0.4/32 | index `4` | `16004` |
| `r5` | Provider Edge (PE) | 10.255.0.5/32 | index `5` | `16005` |

## Concepts for this lab

In the previous lab you turned on IS-IS Segment Routing. Every router got the same SRGB (`16000–23999`) and local Adj-SIDs (`15000`, `15001`). But an Adj-SID only crosses one link. To carry customer traffic end to end across the BGP-free core, routers need **global Prefix-SIDs**. (For the full reference, see `srmpls-reading-sids-and-igp`.)

### Prefix-SIDs and Node-SIDs

A Prefix-SID is a label for a destination that every router agrees on (Request for Comments (RFC) 8402 §3.1–§3.2). It gives an Internet Protocol (IP) prefix a globally unique index. Every router in the domain then forwards packets with that label along the shortest path to the prefix. That path may spread over several equal-cost links: it is Equal-Cost Multi-Path (ECMP) aware.

Put a Prefix-SID on a router's unique `/32` loopback, set the `N` (Node) flag, and it becomes a **Node-SID**: a label that means "this router".

Someone has to make sure that no index is used twice. RFC 8402 says a Prefix-SID is allocated by a process similar to IP address allocation, typically by policy of the operator or a network management system, and that it very rarely changes ([RFC 8402 §3.1.2](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.2)). So you plan the indexes like an address plan.

In IS-IS, the Prefix-SID travels in the originator's Link State Protocol Data Unit (LSP). It sits in **Prefix-SID sub-TLV 3**, inside Extended IP Reachability Type-Length-Value (TLV) 135 (RFC 8667 §2.1). It carries these flags and fields:

| Field | Meaning |
|---|---|
| `R` | Re-advertised: the prefix was leaked or redistributed |
| `N` | Node: the SID names the router itself |
| `P` | No-PHP: the hop before the originator must not pop the label |
| `E` | Explicit-Null: ask for an explicit-null label instead of a pop |
| `V` | Value: `0` means the SID is an index |
| `L` | Local: `0` means global |
| `Algorithm` | 8 bits; `0` is the standard Shortest Path First (SPF) of the Interior Gateway Protocol (IGP) |
| Index | 32 bits |

Penultimate Hop Popping (PHP) is the pop at the second-to-last hop. You will see it in this lab, and control it with the `P` and `E` flags in the next one.

### Label arithmetic: why the next hop's SRGB matters

A router never advertises a ready-made label in sub-TLV 3. It advertises an *index*. The October 2013 draft gives this reason: a global segment is an index, and the absolute label value is managed by each router's local allocation, as with other MPLS signaling protocols ([October 2013 draft §2](https://www.ietf.org/archive/id/draft-filsfils-spring-segment-routing-mpls-00.txt)). So the index can be the same everywhere while each router's label block is its own. Every router then works out its own labels from that index and each neighbor's SRGB (RFC 8660 §2.4):

```text
Incoming label on router R   = SRGB_base(R)  + index
Outgoing label toward NH     = SRGB_base(NH) + index   (or implicit-null if NH is the prefix originator)
```

With our uniform SRGB (`16000–23999`), `r5`'s index `5` becomes label **`16005`** on every hop.

Forwarding still works if the SRGBs differ. Say `r2` used `30000–37999`. Then `r1` computes its outgoing label from `r2`'s SRGB: `30000 + 5 = 30005`. `r2` swaps `30005 → 16005` toward `r3`.

Every router must check that the index fits inside its next hop's SRGB range. If it falls outside, the router cannot push a valid label for that next hop. The standard then has it try another kind of label for the same next hop, such as one from LDP, or another next hop. If there is none, it drops the packet ([RFC 8660 §2.10.1](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.10.1)). The standard doesn't say why it refuses; this lesson's reading is that a label outside the neighbor's block could belong to something else on that router.

Here is the label arithmetic for r5's index as the routers do it. Notice that each router can work out the labels alone from its link-state database, with nothing exchanged between neighbors.

```show
title: One index, a label on every router
text: Step through r5 advertising index 5 and each router computing its labels for it.
simplifies: The flood of r5's LSP is shown in one step. Uniform SRGB 16000–23999 on every router.
tables:
  "Labels for 10.255.0.5/32 (index 5)":
    columns: [router, incoming label, outgoing label]
    rows: []
simulate:
  - caption: r5 advertises 10.255.0.5/32 with Prefix-SID index 5 and the N flag in its LSP, and IS-IS floods it.
    send:
      - {from: r5, to: r3, label: "LSP: idx 5 N", color: "#1c7ed6"}
      - {from: r5, to: r4, label: "LSP: idx 5 N", color: "#1c7ed6"}
  - caption: r2's next hop toward r5 is r3, which is not the originator. r2 installs incoming 16000 + 5 and outgoing r3's base + 5, both 16005.
    tables: {"Labels for 10.255.0.5/32 (index 5)": {set: [[r2, "16005", "16005 (via r3)"]]}}
  - caption: r3's next hop is r5 itself, the originator, and the flags ask for PHP. So r3's outgoing action is implicit-null, a pop.
    tables: {"Labels for 10.255.0.5/32 (index 5)": {set: [[r3, "16005", "implicit-null"]]}}
  - caption: r1 is the ingress. Its next hop is r2, so it will push r2's base + 5 = 16005 on traffic resolved through 10.255.0.5.
    tables: {"Labels for 10.255.0.5/32 (index 5)": {set: [[r1, "16005", "16005 (via r2)"]]}}
```

### A BGP-free core and recursive resolution

Core routers `r2`, `r3`, and `r4` run no BGP. They hold no route to `192.168.1.0/24` or `192.168.2.0/24`. So the ingress router resolves the customer route once, and labels the packet for the core.

This split is what keeps the core small. The edge knows customers, the core knows only the edge. A new customer prefix changes nothing on a core router. The cost is that the core can't help when a label is missing: a packet that arrives without one has nowhere to go.

On ingress `r1`, internal BGP (iBGP) learns `192.168.2.0/24` with next hop `10.255.0.5`. In FRRouting (FRR), the `zebra` daemon then looks up `10.255.0.5` in IS-IS: a recursive lookup. That IS-IS route carries `r5`'s Node-SID (`16005`). So `zebra` programs `encap mpls 16005` into the Linux kernel's Forwarding Information Base (FIB). In `show ip route 192.168.2.0/24` you see this as `10.255.0.5 (recursive)` resolving to `* 10.0.1.1, via eth1, label 16005`.

```mermaid
flowchart LR
  H1["h1 -> 192.168.2.10<br/>IPv4 TTL 64"] --> R1["r1 (PUSH)<br/>BGP -> 10.255.0.5<br/>push 16005, TTL 63"]
  R1 --> R2["r2 (CONTINUE)<br/>swap 16005->16005<br/>TTL 62"]
  R2 --> R3["r3 (NEXT / PHP)<br/>pop 16005<br/>TTL 61"]
  R3 --> R5["r5 (Egress)<br/>IP lookup -> h2<br/>TTL 60"]
```

Step through the recursive lookup that puts a label on a customer packet. The core never sees the BGP route.

```show
title: A BGP route inherits r5's Node-SID
text: Step through r1 resolving 192.168.2.0/24 through IS-IS and pushing 16005.
simplifies: The iBGP session between r1 and r5 is drawn as one UPDATE; its TCP packets cross the core as plain IP between loopbacks.
tables:
  "r1: resolving 192.168.2.0/24":
    columns: [step, result]
    rows: []
simulate:
  - caption: r5 advertises 192.168.2.0/24 over iBGP with next hop 10.255.0.5, its loopback.
    send: [{path: [r5, r3, r2, r1], label: "BGP UPDATE 192.168.2.0/24", color: "#1c7ed6"}]
    tables: {"r1: resolving 192.168.2.0/24": {set: [["BGP next hop", "10.255.0.5"]]}}
  - caption: r1 looks up 10.255.0.5 in IS-IS. The best path is via r2 (10.0.1.1, out eth1), and the route carries r5's Prefix-SID label 16005.
    tables: {"r1: resolving 192.168.2.0/24": {set: [["IS-IS route", "via 10.0.1.1 eth1"], ["inherited label", "16005"]]}}
  - caption: zebra programs the customer route with encap mpls 16005. h1's packet now leaves r1 labeled, and r2 only needs 16005 in its LFIB.
    send: [{path: [h1, r1, r2], label: "16005 + IP", color: "#e8590c"}]
    tables: {"r1: resolving 192.168.2.0/24": {set: [["kernel route", "encap mpls 16005"]]}}
```

Once `r1` pushes `16005`, transit router `r2` switches on the outer label alone (`CONTINUE`: swap `16005 → 16005`). The penultimate router, `r3`, strips it (`NEXT`: `implicit-null` pop) and hands bare IPv4 to `r5`. Each hop decrements the 8-bit MPLS Time to Live (TTL): `63` on `r1–r2` and `62` on `r2–r3`. After `r3` pops, the `r3–r5` link carries bare IPv4 with IP TTL `61`.

```figure
type: header
title: "IS-IS Prefix-SID sub-TLV 3, r5's Node-SID, index 5 (label 16005)"
note: "Layout from RFC 8667 §2.1."
fields:
  - {name: Type, bits: 8, value: 3, about: "3 means Prefix-SID"}
  - {name: Length, bits: 8, about: "Length of the rest in bytes"}
  - {name: Re-advertisement, short: R, bits: 1, about: "Set when the prefix was leaked or redistributed"}
  - {name: Node-SID, short: N, bits: 1, value: 1, highlight: true, about: "Set when the SID identifies the router itself"}
  - {name: No-PHP, short: P, bits: 1, about: "Set to ask the penultimate hop not to pop the label"}
  - {name: Explicit-Null, short: E, bits: 1, about: "Set to ask for an explicit-null label instead of a pop"}
  - {name: Value, short: V, bits: 1, about: "Set when the SID is a value, not an index"}
  - {name: Local, short: L, bits: 1, about: "Set when the SID has local meaning only"}
  - {name: Reserved flags, short: Rsv, bits: 2, about: "Sent as zero"}
  - {name: Algorithm, bits: 8, value: 0, about: "0 means plain shortest path first"}
  - {name: SID/Index, bits: 32, value: 5, highlight: true, about: "With V and L clear, an index added to the SRGB base (a 3-byte label otherwise)"}
```

## Global labels from one index

RFC 8660 §2.7 maps the three Segment Routing operations directly onto standard MPLS forwarding:

- **Push (ingress `r1`):** `r1`'s iBGP route `192.168.2.0/24` resolves via `10.255.0.5`. `r1` pushes `16005` onto every IPv4 packet from `h1`.
- **Continue (transit `r2`):** `r2` swaps `16005 → 16005` toward `r3` (`10.0.3.1`). `r2` and `r3` share the same SRGB, so the label value never changes across the core.
- **Next (penultimate hop `r3`):** `r3` is directly connected to the originator, `r5`, which uses the default PHP flags (`P=0, E=0`). So `r3` pops (`implicit-null`) and hands bare IPv4 to `r5`.

Step through one echo request and its reply with the operation each router performs.

```show
title: Global Node-SID 16005 forwarding across the BGP-free core
text: Step through PUSH on r1, CONTINUE on r2 and NEXT (PHP) on r3, then the reply on 16001. After Task 1, start Steady ping h1 → h2 in Tests and use Live on r2–r3.
live: {link: "r2:eth2", filter: "mpls", match: "Echo", label: "MPLS 16005/16001", color: "#e8590c"}
simulate:
  - caption: h1 sends an echo request for h2 to its gateway r1. It is plain IPv4; hosts know nothing about labels.
    send:
      - {from: h1, to: r1, label: "IPv4 192.168.2.10", color: "#e8590c", pdu: {proto: ICMP echo request, source: 192.168.1.10, destination: 192.168.2.10, TTL: "64"}}
  - caption: Push. r1's BGP route for 192.168.2.0/24 has next hop 10.255.0.5, which IS-IS reaches via r2 with r5's Node-SID. r1 pushes 16005 (16000 + index 5) and sends it out eth1.
    send:
      - {from: r1, to: r2, label: "PUSH 16005 | IPv4", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "16005, S=1", TTL: "63", destination: 192.168.2.10}, tag: [label]}
  - caption: Continue. r2 has no BGP and no route for 192.168.2.0/24; it only looks at the label. r3 uses the same SRGB, so r2 swaps 16005 for 16005 and sends it out eth2.
    send:
      - {from: r2, to: r3, label: "SWAP 16005→16005", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "16005, S=1", TTL: "62", destination: 192.168.2.10}, new: [TTL], tag: [label]}
  - caption: Next. r3 is the hop before r5 and r5 asked for normal PHP (P=0, E=0), so r3 pops the label and the r3–r5 link carries bare IPv4. r5 routes it on to h2.
    send:
      - {from: r3, to: r5, label: "POP (PHP) | IPv4", color: "#e8590c", pdu: {proto: ICMP echo request, source: 192.168.1.10, destination: 192.168.2.10, TTL: "61"}, tag: [destination, TTL]}
      - {from: r5, to: h2, label: "IPv4 192.168.2.10", color: "#e8590c", at: 0.7}
  - caption: The reply does the same in reverse with r1's Node-SID. r5 pushes 16001, r3 swaps it unchanged, and r2, the hop before r1, pops it so r1 receives plain IPv4 for h1.
    send:
      - {path: [h2, r5, r3, r2, r1, h1], label: "Reply (label 16001)", color: "#c2255c", pdu: {proto: MPLS + IPv4, label: "16001, S=1", destination: 192.168.1.10}, tag: [label]}
```

**Predict.** The card follows one flow to `r5`. Once every router advertises Node-SID index `i` for `10.255.0.<i>/32`, `r2` holds a Node-SID entry for each of the other four routers (`16001`, `16003`, `16004`, `16005`). Which of them will `r2` swap to the same label, and which will it pop (`implicit-null`)? Write it down before you run `show mpls table` on `r2`.

**Task 1.** Assign Node-SID indexes `1` through `5` to each router's loopback prefix on `r1` through `r5`:

```on:r1
configure terminal
router isis core
 segment-routing prefix 10.255.0.1/32 index 1
exit
end
```

```vendors
ios-xr:
  cmd: |
    router isis core
     interface Loopback0
      address-family ipv4 unicast
       prefix-sid index 1
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
junos:
  cmd: |
    set protocols isis source-packet-routing node-segment ipv4-index 1
  doc: https://apps.juniper.net/cli-explorer/info/source-packet-routing-edit-protocols-isis
sros:
  cmd: |
    configure router isis 0 interface "system" ipv4-node-sid index 1
  doc: https://documentation.nokia.com/acg/26-3-3/books/segment-routing-and-pce-classic/c086-acg-mpls-segment-routing-isis-control-plane.html
```

Configure the remaining four routers with indexes `2` through `5`:

```on:r2
configure terminal
router isis core
 segment-routing prefix 10.255.0.2/32 index 2
exit
end
```

```on:r3
configure terminal
router isis core
 segment-routing prefix 10.255.0.3/32 index 3
exit
end
```

```on:r4
configure terminal
router isis core
 segment-routing prefix 10.255.0.4/32 index 4
exit
end
```

```on:r5
configure terminal
router isis core
 segment-routing prefix 10.255.0.5/32 index 5
exit
end
```

Inspect `r1`'s BGP route and the Label Forwarding Information Bases (LFIBs) on `r2` and `r3`:

```on:r1
show ip route 192.168.2.0/24
show mpls table
```

```vendors
ios-xr:
  cmd: |
    show isis segment-routing label table
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
```

```on:r2
show mpls table
```

```on:r3
show mpls table
```

Compare `16005` on `r2` (transit) and `r3` (penultimate hop):

```text
--- r2 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 15000          SR (IS-IS)  10.0.1.0  implicit-null
 15001          SR (IS-IS)  10.0.3.1  implicit-null
 16001          SR (IS-IS)  10.0.1.0  implicit-null
 16003          SR (IS-IS)  10.0.3.1  implicit-null
 16004          SR (IS-IS)  10.0.1.0  16004
 16005          SR (IS-IS)  10.0.3.1  16005

--- r3 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 15000          SR (IS-IS)  10.0.3.0  implicit-null
 15001          SR (IS-IS)  10.0.4.1  implicit-null
 16001          SR (IS-IS)  10.0.3.0  16001
 16002          SR (IS-IS)  10.0.3.0  implicit-null
 16004          SR (IS-IS)  10.0.4.1  16004
 16005          SR (IS-IS)  10.0.4.1  implicit-null
```

Now run **Ping h1 → h2 across SR-MPLS core** from **Tests**, or paste the command below on `h1`. Then run **Steady ping h1 → h2 (30 s)** and, while it runs, open **Capture** with the **MPLS** preset on `r1–r2`, `r2–r3`, and `r3–r5`:

```bash on:h1
ping -c 3 -W 1 192.168.2.10
```

For the echo request you will see `MPLS Label: 16005` on `r1–r2` (TTL 63) and on `r2–r3` (TTL 62). On `r3–r5` there is **no MPLS header**, because `r3` popped it. In the return direction (`h2 → h1`), `r5` pushes `16001`, `r3` swaps `16001 → 16001`, and `r2` pops `16001`.

### What happened

Each router advertised Prefix-SID sub-TLV 3 (`Flags: NODE PHP`) in TLV 135. From that, every router computed its full LFIB straight from the IS-IS Link-State Database (LSDB), without a single Label Distribution Protocol (LDP) message.

Look at `r2`'s `show mpls table`. Labels `16001` (`r1`) and `16003` (`r3`) have **`Outbound Label: implicit-null`**. `r2` is directly connected to `r1` and `r3`, so it is their penultimate hop. Labels `16004` (`r4`) and `16005` (`r5`) swap to themselves, because those routers are two hops away.

Step through both directions of the ping you captured, with the label and TTL at every link.

```show
title: The echo request and its reply across the core
text: Step through h1's echo request on 16005 and h2's reply on 16001.
simplifies: The traceroute and the MPLS TTL details beyond the first label are not shown.
tables:
  "On the wire":
    columns: [link, request (to h2), reply (to h1)]
    rows: []
simulate:
  - caption: r1 pushes 16005 with TTL 63. r2 swaps 16005 for 16005 (continue) and the TTL drops to 62.
    send: [{path: [h1, r1, r2, r3], label: "16005", color: "#e8590c"}]
    tables: {"On the wire": {set: [["r1–r2", "16005, TTL 63", ""], ["r2–r3", "16005, TTL 62", ""]]}}
  - caption: r3 is the penultimate hop for r5, so it pops (implicit-null). The r3–r5 link carries bare IPv4, and r5 routes it to h2.
    send: [{path: [r3, r5, h2], label: "IP", color: "#e8590c"}]
    tables: {"On the wire": {set: [["r3–r5", "no MPLS", ""]]}}
  - caption: For the reply, r5 resolves 192.168.1.0/24 through r1's loopback and pushes 16001. r3 swaps 16001 for 16001.
    send: [{path: [h2, r5, r3, r2], label: "16001", color: "#c2255c"}]
    tables: {"On the wire": {set: [["r3–r5", "no MPLS", "16001"], ["r2–r3", "16005, TTL 62", "16001"]]}}
  - caption: r2 is now the penultimate hop, for r1, so it pops. The reply crosses r2–r1 as bare IPv4, the mirror image of the request.
    send: [{path: [r2, r1, h1], label: "IP", color: "#c2255c"}]
    tables: {"On the wire": {set: [["r1–r2", "16005, TTL 63", "no MPLS"]]}}
```

On `r1`, `show ip route 192.168.2.0/24` shows `10.255.0.5 (recursive)` resolving to `* 10.0.1.1, via eth1, label 16005`. `zebra` inherited the IS-IS Node-SID and programmed `encap mpls 16005` into the Linux FIB. `r2` and `r3` switch on `16005` alone, so they carry Site A ↔ Site B traffic without holding either Local Area Network (LAN) route.

Notice also the TTL, hop by hop:

| Where | TTL |
|---|---|
| `h1` sends | `64` |
| `r1` decrements and pushes `16005` | `63` |
| `r2` decrements | `62` |
| `r3` pops and decrements | `61` |
| `r5` decrements; `h2` receives | `60` |

Replies arrive back at `h1` with `ttl=60`.

| Property | LDP (`mpls-ldp`) | SR-MPLS (this lab) |
|----------|---------------------|--------------------|
| Label distribution | Separate LDP sessions on every link | Carried inside IS-IS LSPs |
| IGP–label sync race | Possible after link up | Eliminated — reachability and SID share one LSP |
| Label value across hops | Each router picks its own local label, so the value changes at every hop | Uniform global label (`SRGB_base + index`) |
| Core LFIB size | One entry per Forwarding Equivalence Class (FEC) | `N - 1` Node-SIDs + local Adj-SIDs (6 on `r2`) |
| Path steering | Shortest path only | Any path via Node-SID + Adj-SID stacks |

> **Think about it:** Run **Traceroute h1 → h2** from **Tests**. Why do hops 2 and 3 (`r2` and `r3`) print `*` while hop 4 (`r5`, `10.0.4.1`) replies?

<details class="deeper"><summary>Going deeper: Linux traceroute behavior and FRR BGP resolution</summary>

- **BGP-free core traceroute on Linux (`mpls_router`):** the standard and this lab's kernel differ here.
  - **The standard.** RFC 3032 §2.3.2 describes how a Label Switching Router (LSR) that can't route back to the traceroute source can still answer. It copies the label stack onto its Internet Control Message Protocol (ICMP) Time Exceeded message. It sends that *forward* along the label-switched path to the egress Label Edge Router (LER), which routes it back to the source.
  - **The kernel.** The Linux kernel's MPLS forwarding (`mpls_forward()` in `net/mpls/af_mpls.c`) does not generate ICMP at all: a labeled packet that arrives with TTL 1 is simply dropped.
  - **What you see.** Hops 2 and 3 (`r2`, `r3`) print `*` whatever routes they hold. Hop 4 answers because `r3` popped the label: `r5` received a plain IP packet whose TTL ran out, and IP (not MPLS) generates the Time Exceeded message.
- **Automatic BGP recursive SR-MPLS resolution in FRR:** Some Network Operating Systems (NOS) may need extra configuration, such as a route policy or a `bgp label-unicast` setting, to resolve IPv4 unicast BGP next hops onto SR-MPLS tunnels; check each vendor's documentation. In this lab FRR's `zebra` needs no extra configuration: it inherits the IS-IS Prefix-SID label (`encap mpls 16005`) automatically whenever an iBGP next hop matches an SR-MPLS-labeled IGP route.

</details>

<details class="deeper"><summary>Going deeper: equal-cost paths, the kernel's tables, and the Algorithm byte</summary>

**ECMP on a Prefix-SID.** A Prefix-SID follows the ECMP-aware shortest path (RFC 8402 §3.1). If
`r1` had two equal-cost paths to `r5`, `show mpls table` would list two rows for `16005`, one per
next hop, and the kernel would hash each flow onto one of them. Keeping a flow on one path avoids
packets arriving out of order.

What goes into the hash depends on the router. In the Linux kernel's v6.8 source, a labeled packet is hashed
on its labels (the reserved ones are skipped), the inner IP addresses and the IP protocol number, but not the ports
([the MPLS forwarding code](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c)). At the ingress, where the packet is still
IP, the default is the addresses only ([IP sysctls](https://docs.kernel.org/networking/ip-sysctl.html)).
So two connections between the same two hosts would share one path. That's read from source and
documentation, not measured here.

When a transit router can't see past the stack, an ingress can add an **entropy label** (RFC 6790): reserved label 7 (the Entropy Label
Indicator) followed by a label whose value is a hash of the flow, so transit routers hash on
labels alone. In this lab the north path costs 30 and the south 40, so there is one next hop.

**Where FRR's labels land.** FRR's `zebra` writes two kernel tables. The IP route for
`192.168.2.0/24` carries a lightweight-tunnel `encap mpls 16005`, which pushes the label as the
packet leaves `r1`. The MPLS table (on the Linux shell, `ip -f mpls route`) holds one entry per
incoming label with a swap (`as to 16005`) or pop action and a next hop. `show mpls table` in
`vtysh` is FRR's view of the second table.

**The Algorithm byte.** Every Prefix-SID names the algorithm its path follows. `0` is plain SPF;
`1` is Strict SPF, which tells routers not to let any local policy shortcut the path (RFC 8402
§3.1.1; IS-IS carries the byte in the Prefix-SID sub-TLV, RFC 8667 §2.1). `128–255` are Flexible Algorithms, which
the flex-algo labs use: one router then advertises several Prefix-SIDs for the same loopback, one
per algorithm, each with its own index.

</details>

```quiz
question: "An echo request for h2 crosses r2–r3 with label 16005. What label does it carry on r3–r5, and why?"
choices:
  - text: "None: r3 is the penultimate hop for r5 and pops the label (PHP)"
    correct: true
    why: "r5 advertised its Node-SID with default flags (P=0), so r3's LFIB has implicit-null for 16005 and sends bare IPv4."
  - text: "16005, because the label is global"
    why: "The value is global, but the last hop still pops it by default. You'd see 16005 on r3–r5 only with the no-PHP flag."
  - text: "16003, r3's own Node-SID"
    why: "r3 never pushes its own SID onto transit traffic; it acts on the incoming 16005."
```

```quiz
question: "r2 holds no route for 192.168.2.0/24. How does it forward h1's traffic for h2?"
choices:
  - text: "It switches on the top label, 16005, using the entry IS-IS built for r5's Node-SID"
    correct: true
    why: "In a BGP-free core, transit routers only need labels for the PE loopbacks. The customer prefix is resolved once, at r1."
  - text: "It asks r1 for the route over iBGP"
    why: "r2 runs no BGP at all; it never needs customer routes."
  - text: "It forwards by a default route"
    why: "There is no default route in this core; without the label r2 would drop the packet, as it did before Task 1."
```

```quiz
question: "If r2's SRGB were 30000–37999 while everyone else kept 16000–23999, which label would r1 push for r5?"
choices:
  - text: "30005: the outgoing label uses the next hop's SRGB base"
    correct: true
    why: "r1's next hop is r2, so r1 computes 30000 + 5. r2 would then swap 30005 for 16005 toward r3."
  - text: "16005: r1 always uses its own base"
    why: "A router's own base sets its incoming labels; the outgoing label must be what the next hop expects."
  - text: "No label: non-uniform SRGBs break SR"
    why: "Non-uniform SRGBs work, as long as each index fits its next hop's range; they're only harder to read."
```

## Summary

- A Prefix-SID is a label for a destination that every router agrees on. On a router's own loopback, with the N flag set, it is a Node-SID and means "this router".
- A router advertises an index, not a finished label. The operator plans the indexes like an address plan, so that none is used twice.
- The incoming label is the router's own SRGB base plus the index. The outgoing label is the next hop's SRGB base plus the index, or a pop if the next hop is the originator.
- Different SRGBs still work, as long as the index fits inside the next hop's range.
- In a BGP-free core, only the edge routers know customer prefixes. The ingress resolves the BGP next hop through IS-IS and inherits the egress router's label.
- The three operations are push at the ingress, continue (a swap) in transit, and next (a pop) at the hop before the egress.
- You gave each router an index and followed a ping: label 16005 on the r1–r2 and r2–r3 links, and no label on r3–r5.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Prefix-SID | A global label for an IP prefix, followed along the shortest path to that prefix | Prefix-SIDs and Node-SIDs |
| Node-SID | A Prefix-SID on a router's unique loopback, with the N flag set | Prefix-SIDs and Node-SIDs |
| SID index | The number a router advertises; each router adds an SRGB base to get a label | Label arithmetic: why the next hop's SRGB matters |
| Penultimate Hop Popping (PHP) | The pop at the second-to-last hop | Prefix-SIDs and Node-SIDs |
| BGP-free core | Core routers that run no BGP and hold no customer routes | A BGP-free core and recursive resolution |
| Recursive lookup | Looking up a BGP route's next hop in IS-IS, which also supplies the label | A BGP-free core and recursive resolution |
| Push, continue, next | The three segment routing operations: add a label, swap it, or pop it | Global labels from one index |
| Equal-Cost Multi-Path (ECMP) | Several paths of the same cost; a Prefix-SID may use them all | Prefix-SIDs and Node-SIDs |
| Entropy label | A label whose value is a hash of the flow, so transit routers can spread load on labels alone | Going deeper: equal-cost paths, the kernel's tables, and the Algorithm byte |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-segment-routing-prefix-node-sids
```

## Security lens

- A compromised or misconfigured router can advertise the same Node-SID index as `r5` (a Prefix-SID collision), hijacking or blackholing traffic bound for `10.255.0.5/32`.
- Core routers forward on the outer MPLS label alone and never route on the inner IP header (a Linux router may still read it to pick among equal paths). So an attacker who can inject labeled packets at the edge can reach internal loopbacks or bypass IP access lists.
- Notice it: `show isis database detail` shows two LSPs claiming the same Prefix-SID index, or `show mpls table` points `16005` at an unexpected next hop.
- Stop it: enforce IS-IS authentication, and filter MPLS frames on all customer-facing interfaces, so only trusted provider links accept labeled packets.

## Further consideration

1. **Prefix-SID collision and out-of-range SRGB (RFC 8660 §2.4–§2.5):** What happens if two routers accidentally advertise the same Node-SID index `5`, or if one core router has a smaller SRGB (`16000–16003`) that cannot fit index `5`? How does RFC 8660 prevent forwarding loops during a SID conflict?
2. **Anycast-SIDs (`n-flag-clear`) vs Node-SIDs:** Suppose two redundant border routers both advertise loopback `10.255.0.100/32` with Prefix-SID index `100`. Why MUST both routers clear the `N`-flag (`n-flag-clear` in FRR)? What breaks in Topology-Independent Loop-Free Alternate (TI-LFA) or Segment Routing Traffic Engineering (SR-TE) path computation if the `N`-flag is left set on an anycast prefix?
3. **LFIB growth:** `r2`'s LFIB holds one Node-SID per other router, plus its own Adj-SIDs. How does that grow as you add routers, and as you add customer prefixes behind `r1` and `r5`?

## Reference

- [draft-previdi-filsfils-isis-segment-routing-00 §2.1–§2.2](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt): March 2013: the case against per-neighbor LDP labels and one RSVP-TE tunnel per path
- [draft-filsfils-spring-segment-routing-mpls-00 §2](https://www.ietf.org/archive/id/draft-filsfils-spring-segment-routing-mpls-00.txt): October 2013: why an indexed segment fits MPLS
- [RFC 8402 §3.1.2](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.2): SIDs allocated by policy, much like IP addresses, and rarely changed
- [RFC 8660 §2.10.1](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.10.1): what to do when the next hop's SRGB doesn't cover the index
- [Linux IP sysctls](https://docs.kernel.org/networking/ip-sysctl.html): multipath hash policy, Layer 3 by default
- [RFC 8402 §3.1–§3.2](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1): IGP-Prefix Segment (§3.1) and Node-SID (§3.2)
- [RFC 8660 §2.4, §2.7](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.4): SR-MPLS label calculation and PUSH/CONTINUE/NEXT operations
- [RFC 8667 §2.1](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1): IS-IS Prefix-SID sub-TLV 3 in TLV 135
- [RFC 3032 §2.3.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.3.2): forwarding ICMP Time Exceeded along the LSP
- [RFC 6790 §4](https://www.rfc-editor.org/rfc/rfc6790.html#section-4): entropy labels for load balancing
- [Linux `net/mpls/af_mpls.c`](https://github.com/torvalds/linux/blob/master/net/mpls/af_mpls.c): `mpls_forward()` drops labeled packets whose TTL expires, without ICMP; the multipath hash for labeled packets ([v6.8](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c))
- [FRR IS-IS Segment Routing documentation](https://docs.frrouting.org/en/latest/isisd.html#segment-routing): `segment-routing prefix ... index`
