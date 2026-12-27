# SRv6 micro-SIDs (uSID) and NEXT-C-SID compression

Classic Segment Routing over IPv6 (SRv6) removes Multiprotocol Label Switching (MPLS) state from the core. But it charges a steep tax on every packet: each Segment Identifier (SID) is a full 128-bit Internet Protocol version 6 (IPv6) address. This lesson explains three things:

- why that 16-byte-per-hop overhead hurts real networks;
- how Request for Comments (RFC) 9800 packs six instructions, as micro-SIDs (uSIDs), into a single IPv6 address;
- how routers then run shift-and-forward without a Segment Routing Header (SRH).

## The cost of 128-bit SIDs

Compare the header bytes added to a customer packet across three forwarding planes for a Traffic Engineering (TE) path with *N* hops:

| Path depth | MPLS (4 B/label) | Classic SRv6 (`H.Encaps`, 40 B + 8 B SRH + 16 B/SID) | Format 32-bit Block / 16-bit uSID (F3216) (`H.Encaps.Red`, 1 carrier ≤ 6 uSIDs) |
|---|---|---|---|
| 1 hop (Virtual Private Network (VPN) only) | 8 bytes (2 labels) | 40 bytes (`H.Encaps.Red`, no SRH) | 40 bytes (no SRH) |
| 3 hops | 12 bytes | 96 bytes (`40 + 8 + 48`) | 40 bytes (saves 56 bytes) |
| 6 hops | 24 bytes | 144 bytes (`40 + 8 + 96`) | 40 bytes (saves 104 bytes) |
| 8 hops | 32 bytes | 176 bytes (`40 + 8 + 128`) | 64 bytes (`40 + 8 + 16`: carrier 2 in an SRH); 80 bytes (`40 + 8 + 2 × 16`) with plain `H.Encaps` |

Look closely at three entries of a classic SRH, and at what they repeat:

```text
Segment List[5] = fc00:0000:0002:0000:0000:0000:0000:0000
Segment List[4] = fc00:0000:0003:0000:0000:0000:0000:0000
Segment List[3] = fc00:0000:0005:fe06:0000:0000:0000:0000
```

Every 128-bit entry repeats the same 32-bit domain Locator Block (`fc00:0000`) and 64 bits of trailing zeros. That repetition creates two problems in production:

1. **Maximum Transmission Unit (MTU) erosion:** every byte of outer header is a byte less for the customer packet. Encapsulation shares the MTU rules of any IPv6 tunnel (RFC 8754 §5.3). So either the core must carry bigger frames than the edge, or customers must send smaller packets. That means a lower Transmission Control Protocol (TCP) Maximum Segment Size (MSS), or fragmentation.
2. **Hardware parser limits:** forwarding chips, Application-Specific Integrated Circuits (ASICs), read only a limited number of bytes from the start of each packet. They use those bytes to hash flows for Equal-Cost Multi-Path (ECMP) routing and to match Access Control Lists (ACLs). How many bytes depends on the chip and vendor. If a long SRH pushes the inner TCP or User Datagram Protocol (UDP) ports beyond that depth, load balancing and port-based filters stop working for those packets.

Step through the same three-instruction path, written as classic SIDs and as one micro-SID carrier.

```show
title: 96 bytes or 40 bytes for the same path
text: Step through r1 encapsulating h1's packet for the path r2, r3, then r5's decapsulation, both ways.
simplifies: Classic SIDs are r2's and r3's End SIDs and r5's End.DT6 SID; the uSID version is the F3216 carrier this lesson builds.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: [180, 140]
    r2: {at: [340, 50], label: "uN 0002"}
    r3: {at: [500, 50], label: "uN 0003"}
    r4: [420, 240]
    r5: {at: [660, 140], label: "uN 0005, uDT6 fe06"}
    h2: {at: [820, 140], kind: host}
  links: [h1-r1, r1-r2, r2-r3, r3-r5, r1-r4, r4-r5, r5-h2]
tables:
  "Header bytes added":
    columns: [encoding, outer IPv6, SRH, total]
    rows: []
simulate:
  - caption: Classic SRv6. r1 adds a 40-byte outer header and an SRH with three 16-byte SIDs, each repeating the same block fc00:0000 and 64 zero bits.
    tables: {"Header bytes added": {set: [[classic, "40", "8 + 48", "96"]]}}
    send:
      - path: [h1, r1, r2]
        label: "outer + SRH (3 SIDs)"
        color: "#e8590c"
        pdu: {proto: IPv6 + SRH, Dst: "fc00:0:2::", Segments Left: 2, "List [2]": "fc00:0:2::", "List [1]": "fc00:0:3::", "List [0]": "fc00:0:5:fe06::", Overhead: 96 bytes}
        tag: [Dst, Overhead]
  - caption: Micro-SIDs. The block appears once and the three instructions sit in 16-bit slots of a single address, so there is no SRH at all.
    tables: {"Header bytes added": {set: [[F3216 uSID, "40", none, "40"]]}}
    send:
      - path: [h1, r1, r2]
        label: "dst fc00:0:2:3:5:fe06::"
        color: "#2b8a3e"
        pdu: {proto: IPv6 (H.Encaps.Red), Dst: "fc00:0:2:3:5:fe06::", SRH: none, Next Header: 41 (IPv6), Overhead: 40 bytes}
        tag: [Dst, Overhead]
```

```quiz
question: "Why can an uncompressed SRH break ECMP load balancing on some hardware?"
choices:
  - text: "The ASIC parses only a fixed header depth, so a deep SRH pushes the inner TCP or UDP ports out of reach for hashing"
    correct: true
    why: "Without the ports, flows can't be spread across equal-cost paths, and ACLs on ports stop matching."
  - text: "Because ECMP is not allowed with SRv6"
    why: "ECMP works with SRv6; the problem is how deep the hardware can look."
  - text: "Because the SRH changes the destination address"
    why: "The destination changing is normal; ECMP hashes would still work if the ports were in reach."
```

### How one compression scheme was chosen

The standards makers knew this cost. The Internet Engineering Task Force (IETF) working group for segment routing observed that some uses, such as strict-path traffic engineering, need long SRv6 SID lists. It formed a design team to set requirements for compressing them and to compare the proposals; the requirements draft's authors came from two Chinese operators and five vendors. By April 2023 the team's analysis covered four rival proposals. On header size its verdict was that all four met the requirement, and the differences between them were negligible.

One of the four was already a merger. A May 2020 draft, edited by Weiqiang Cheng of China Mobile and Francois Clad of Cisco, combined two earlier drafts. In one, a compressed SID was called a micro-SID (uSID); it became the NEXT-C-SID flavor this lesson teaches. In the other it was called a G-SID; it became REPLACE-C-SID.

The standard, RFC 9800 of June 2025, has the same title and the same two editors, and standardizes the same two flavors. The decision you'll see in the rest of this lesson is the uSID one: **write the domain's shared Locator Block once, and pack several short instructions behind it in a single 128-bit address that each router shifts along.**

```show
title: "From long SID lists to RFC 9800"
text: Step through the problem the working group saw on paths like this one, the rival fixes, and the standard that came out.
simplifies: "The path and byte counts are the ones in the table above; only the documents named in this section are shown. The four proposals had many revisions, and the working group's discussion is left out."
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: [180, 140]
    r2: [340, 50]
    r3: [500, 50]
    r4: [420, 240]
    r5: [660, 140]
    h2: {at: [820, 140], kind: host}
  links: [h1-r1, r1-r2, r2-r3, r3-r5, r1-r4, r4-r5, r5-h2]
tables:
  "Compressing SRv6 SID lists":
    columns: [stage, document, outcome]
    rows: []
simulate:
  - caption: "The problem: strict-path traffic engineering can need a long list of 16-byte SIDs (requirements draft). Even this three-SID path from r1 through r2, r3 and r5 adds 96 bytes."
    send:
      - {path: [h1, r1, r2, r3, r5], label: "outer + SRH: 96 B", color: "#e8590c"}
    ports: {r1:r2: {text: 96 B added, tone: bad}}
    tables: {"Compressing SRv6 SID lists": {set: [["problem", "requirements draft", "long SID lists"]]}}
  - caption: "May 2020: the uSID and G-SID drafts are merged into one proposal with two flavors, NEXT-C-SID and REPLACE-C-SID, edited by Cheng and Clad."
    tables: {"Compressing SRv6 SID lists": {set: [["merger", "filsfilscheng draft", "uSID + G-SID"]]}}
  - caption: "April 2023: the working group's design team compares four proposals. All reduce the header enough, and the differences between them are negligible (analysis draft)."
    tables: {"Compressing SRv6 SID lists": {set: [["comparison", "analysis draft", "4 proposals, all meet it"]]}}
  - caption: "In the end, June 2025: RFC 9800, with the merged draft's title and editors, standardizes both flavors. With uSIDs the same path is one 40-byte outer header and no SRH."
    send:
      - {path: [h1, r1, r2, r3, r5], label: "dst fc00:0:2:3:5:fe06::", color: "#2b8a3e"}
    ports: {r1:r2: {text: 40 B added, tone: ok}}
    tables: {"Compressing SRv6 SID lists": {set: [["standard", "RFC 9800", "both flavors standardized"]]}}
```

## Packing six instructions into one address: F3216

RFC 9800 (**Compressed SRv6 Segment List Encoding**) removes the repetition. It packs several short **Compressed SIDs (C-SIDs)** into one standard 128-bit IPv6 address called a **container**. A C-SID is just the Node and Function bits of a normal SID, with the shared Block left off. The names differ by source, and you will meet all of them. The table lists them for the RFC, for Linux and the Internet Engineering Task Force (IETF) drafts, and for FRRouting (FRR):

| RFC 9800 | Linux and the IETF drafts | FRR |
|---|---|---|
| `CSID` | C-SID | micro-SID, uSID |
| `CSID` container | container | uSID carrier |
| `NEXT-CSID` flavor | `next-csid` flavor | `uN`, `behavior usid` |
| `REPLACE-CSID` flavor | REPLACE Compressed SID (REPLACE-C-SID) | not offered by Linux's `ip route` flavors or FRR 10.4 |

The most widely deployed layout is **Format 32-bit Block / 16-bit uSID (F3216)**:

```mermaid
block-beta
  columns 7
  B["Block (32 b)<br/>fc00:0000"]:1
  U1["Slot 1 (16 b)<br/>0002 (r2)"]:1
  U2["Slot 2 (16 b)<br/>0003 (r3)"]:1
  U3["Slot 3 (16 b)<br/>0005 (r5)"]:1
  U4["Slot 4 (16 b)<br/>fe06 (uDT6)"]:1
  U5["Slot 5<br/>0000"]:1
  U6["Slot 6<br/>0000"]:1
```

The 32-bit Locator Block (`fc00:0000`) appears **once**, leaving 96 bits for **six** 16-bit uSID slots. RFC 9800 §4.1 gives the general rule: a container holds K = floor((128 − block length) / C-SID length) C-SIDs. Here that is (128 − 32) / 16 = 6. The same section makes this pair of sizes mandatory. Every implementation of the NEXT Compressed SID (NEXT-C-SID) flavor MUST support a 32-bit block with 16-bit C-SIDs, so F3216 is the one size every implementation handles.

Take the four-instruction program "go to `r2`, then `r3`, then `r5`, then decapsulate into table `main`". In standard IPv6 notation it is one ordinary IPv6 address: **`fc00:0:2:3:5:fe06::`**. The unused slots are zero, and RFC 9800 §5 reserves C-SID value 0 to mean "end of container".

The entire program fits inside one 128-bit address. So the headend uses **reduced encapsulation (`H.Encaps.Red`, RFC 8986 §5.2)** and transmits **no SRH at all**. The packet gets just a 40-byte outer IPv6 header (`Next Header = 41` for IPv6 or `4` for IPv4) wrapped around the inner packet.

Step through the carrier `h1` really used in `srv6-usid-shift-and-forward`, split into its fields.

```show
title: "fc00:0:2:3:5:fe06:: split into F3216 fields"
text: "The carrier from h1's route in srv6-usid-shift-and-forward, cut at the F3216 boundaries by a python3 run. One row per field."
scene:
  type: table
  from: "h1 route in srv6-usid-shift-and-forward; bits split by python3 ipaddress; r2 lblen 32 nflen 16"
simplifies: "Leading zeros are written out in the value column; IPv6 notation drops them, which is why the address reads 0:2:3:5."
tables:
  "fc00:0:2:3:5:fe06::":
    columns: [field, bits, value, means]
    rows:
      - [block, "0–31", "fc00:0000", "the shared Locator Block"]
      - [uSID 1, "32–47", "0002", "uN on r2"]
      - [uSID 2, "48–63", "0003", "uN on r3"]
      - [uSID 3, "64–79", "0005", "uN on r5"]
      - [uSID 4, "80–95", "fe06", "uDT6 on r5"]
      - [uSID 5, "96–111", "0000", "end of container"]
      - [uSID 6, "112–127", "0000", "end of container"]
simulate:
  - caption: "The block is written once. (128 − 32) / 16 = 6 slots remain, the K of RFC 9800 §4.1."
    mark: {"fc00:0:2:3:5:fe06::": {block: info}}
  - caption: "r2 owns fc00:0:2::/48, so the packet reaches it by plain longest match. r2's route has flavor next-csid with lblen 32 and nflen 16: it removes 0002 and shifts the rest left by 16 bits. Result fc00:0:3:5:fe06::, the same address the capture on r2 shows going out."
    mark: {"fc00:0:2:3:5:fe06::": {uSID 1: ok}}
  - caption: "r3 does the same with 0003. r5 receives fc00:0:5:fe06::, which its /64 uDT6 route matches."
    mark: {"fc00:0:2:3:5:fe06::": {uSID 2: ok, uSID 4: ok}}
  - caption: "Slots 5 and 6 are zero. RFC 9800 reserves C-SID value 0 to mean end of container, so there is room for two more instructions in this address."
    mark: {"fc00:0:2:3:5:fe06::": {uSID 5: warn, uSID 6: warn}}
```

```quiz
question: "How many 16-bit uSIDs fit in one F3216 carrier, and why?"
choices:
  - text: "Six: 128 bits minus the 32-bit block leaves 96 bits, six slots of 16"
    correct: true
    why: "The block is written once; the rest of the address is slots."
  - text: "Eight: 128 / 16"
    why: "That forgets the 32-bit block that takes the first two slots' worth of bits."
  - text: "Four, one per hop in the example"
    why: "The example uses four slots; two more are free (zero)."
```

## Shift-and-forward: the NEXT-C-SID algorithm (RFC 9800 §4.1)

RFC 9800 standardizes two compression flavors:

- **NEXT-C-SID (uSID):** every container is a complete SID: the block, the active C-SID, then the rest of the program as the SID's **argument**. Each router consumes its own 16-bit uSID from Slot 1, moves the remaining 80 bits left by 16 bits, and zero-fills Slot 6. It needs **no SRH** for up to six uSIDs. It is the flavor the Linux kernel (`flavors next-csid`) and FRR implement.
- **REPLACE Compressed SID (REPLACE-C-SID):** only the first SID is a complete address. The following C-SIDs are packed into SRH entries without the block. The destination address's argument holds an index saying which one is next, and each router copies the next C-SID into the destination address in place. A single SID needs no SRH, but a path of two or more C-SIDs does. RFC 9800 §4.2 uses 32-bit C-SIDs in its examples.

Trace **`fc00:0:2:3:5:fe06::`** across `r1 → r2 → r3 → r5` under NEXT-C-SID. Every router advertises its `/48` locator (`fc00:0:2::/48` on `r2`) in Intermediate System to Intermediate System (IS-IS) with the **micro-Node (`uN`)** behavior (`End` with the NEXT-C-SID flavor):

```mermaid
sequenceDiagram
  participant h1
  participant r1 as r1 (transit)
  participant r2 as r2 (uN /48)
  participant r3 as r3 (uN /48)
  participant r5 as r5 (uDT6 /64)
  h1->>r1: dst = fc00:0:2:3:5:fe06:: (no SRH)
  Note over r1: LPM fc00:0:2::/48 → forward to r2
  r1->>r2: dst = fc00:0:2:3:5:fe06::
  Note over r2: uN shift left 16 b → fc00:0:3:5:fe06::
  r2->>r3: dst = fc00:0:3:5:fe06::
  Note over r3: uN shift left 16 b → fc00:0:5:fe06::
  r3->>r5: dst = fc00:0:5:fe06::
  Note over r5: /64 uDT6 beats /48 uN → decap to h2
```

Think of a uSID carrier as a stack of sticky notes on the front of an envelope. Each router peels off the top note (`0002`, then `0003`), which exposes the next router's address underneath. Then it forwards the envelope using ordinary IPv6 Longest-Prefix Match (LPM). Notice two critical details:

1. **Why `uN` is a `/48` route, not a `/128`:** in classic SRv6, `r2`'s local `End` SID is an exact `/128` (`fc00:0:2::/128`). In uSID, the bottom 80 bits of an arriving packet carry the *remaining* uSIDs (`:3:5:fe06::`), which vary from packet to packet. Only a `/48` local route (`fc00:0:2::/48`) matches every carrier whose Slot 1 is `0002`. RFC 9800 §5.3 states the rule: install the SID's Forwarding Information Base (FIB) entry with prefix length block + node + function, so that any argument value matches. RFC 9800 §4.1 adds that the node MUST accept any argument value.
2. **Legacy IPv6 routers work unmodified:** `r1` is not in the uSID list, so it matches `fc00:0:2::/48` in its plain IPv6 FIB and forwards to `r2` without ever knowing the address is a compressed program.

<details class="deeper"><summary>Going deeper: the uN algorithm line by line (RFC 9800 §4.1.1)</summary>

The shift is easier to remember as a short program. RFC 9800 inserts these lines into the normal `End` processing of RFC 8986 §4.1. `DA.Argument` means the bits after the active C-SID: bits 48–127 of the destination address in F3216.

| Line | What `r2` does with `fc00:0:2:3:5:fe06::` |
|---|---|
| `N01` | Is `DA.Argument` non-zero? Yes: `0003:0005:fe06:0000:0000` |
| `N02–N04` | If the Hop Limit is 1 or less, send an Internet Control Message Protocol for IPv6 (ICMPv6) Time Exceeded and drop |
| `N05` | Copy the 80-bit `DA.Argument` into bits 32–111, right after the block: they now read `0003:0005:fe06:0000:0000` |
| `N06` | Set bits 112–127 to zero; the destination is now `fc00:0:3:5:fe06::` |
| `N07` | Decrement the outer Hop Limit by 1 |
| `N08` | Look the new destination up in the FIB and forward |

Two consequences are worth knowing. First, if there is an SRH, its `Segments Left` is **not** touched while the argument is non-zero, so an SRH can sit in the packet unread across a whole container. Second, when `DA.Argument` is zero, none of these lines run and the router falls back to the ordinary `End` steps: decrement `Segments Left` and copy the next SRH entry into the destination address. That fallback is how a path continues into a second container.

**Pinging a uSID.** RFC 9800 §9.3 notes that an ordinary `ping` to a NEXT-C-SID SID works if the argument is zero: the destination `fc00:0:2::` tells `r2` it is the final destination. Checksums of TCP, UDP or ICMPv6 inside a compressed path are computed with the *final* destination address, the one the last router will see (RFC 9800 §6.5).

</details>

Step through the trace above, with the destination address at every hop.

```show
title: Shift-and-forward from r1 to r5
text: "Step through fc00:0:2:3:5:fe06:: losing one uSID at each router."
simplifies: No SRH and no other headers are shown; r4 is not on this path.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: [180, 140]
    r2: {at: [340, 50], label: "uN 0002"}
    r3: {at: [500, 50], label: "uN 0003"}
    r4: [420, 240]
    r5: {at: [660, 140], label: "uN 0005, uDT6 fe06"}
    h2: {at: [820, 140], kind: host}
  links: [h1-r1, r1-r2, r2-r3, r3-r5, r1-r4, r4-r5, r5-h2]
tables:
  "Destination address":
    columns: [leaving, address]
    rows: []
simulate:
  - caption: r1 is not in the program. It matches fc00:0:2::/48 in its ordinary FIB and forwards to r2.
    send: [{path: [h1, r1, r2], label: "fc00:0:2:3:5:fe06::", color: "#2b8a3e", pdu: {proto: IPv6, Dst: "fc00:0:2:3:5:fe06::", Slot 1: "0002"}, tag: [Dst]}]
    tables: {"Destination address": {set: [[r1, "fc00:0:2:3:5:fe06::"]]}}
  - caption: r2's /48 uN route matches, whatever follows. r2 shifts the remaining 80 bits left by 16 and zero-fills the last slot.
    send: [{path: [r2, r3], label: "fc00:0:3:5:fe06::", color: "#2b8a3e", pdu: {proto: IPv6, Dst: "fc00:0:3:5:fe06::", Slot 1: "0003"}, new: [Dst, Slot 1], tag: [Dst]}]
    tables: {"Destination address": {set: [[r2, "fc00:0:3:5:fe06::"]]}}
  - caption: r3 does the same, and the address now leads with r5's uSID.
    send: [{path: [r3, r5], label: "fc00:0:5:fe06::", color: "#2b8a3e", pdu: {proto: IPv6, Dst: "fc00:0:5:fe06::", Slot 1: "0005"}, new: [Dst, Slot 1], tag: [Dst]}]
    tables: {"Destination address": {set: [[r3, "fc00:0:5:fe06::"]]}}
  - caption: At r5 the /64 uDT6 route beats the /48 uN route, so r5 decapsulates and delivers the inner packet to h2.
    send: [{path: [r5, h2], label: "inner IPv6", color: "#e8590c"}]
    tables: {"Destination address": {set: [[r5, "decapsulated (uDT6)"]]}}
```

```quiz
question: "Why is r2's uN instruction installed as a /48 route rather than a /128?"
choices:
  - text: "The bits after r2's uSID carry the rest of the program and differ per packet; only a /48 matches all of them"
    correct: true
    why: "Any carrier whose first slot is 0002 must hit r2's uN, whatever follows."
  - text: "Because /128 routes aren't allowed in IS-IS"
    why: "Classic End SIDs are /128s; uSID needs the shorter match for the varying tail."
  - text: "To save memory"
    why: "It's about matching every possible carrier, not memory."
```

```quiz
question: "r1 has never heard of micro-SIDs. Can it forward fc00:0:2:3:5:fe06::?"
choices:
  - text: "Yes: it matches fc00:0:2::/48 with ordinary IPv6 longest-prefix match"
    correct: true
    why: "Transit routers see a normal IPv6 address; only the uSID owners read the program."
  - text: "No: it needs a uSID license or feature"
    why: "Routers not named in the program need nothing beyond IPv6 routing."
  - text: "Only if an SRH is present"
    why: "There's no SRH; the destination address alone is enough."
```

## How /64 local functions beat /48 uN, and Global vs Local ID Blocks

When `fc00:0:5:fe06::` arrives at `r5`, two routes on `r5` overlap it:

- `fc00:0:5::/48` — `r5`'s `uN` shift-and-forward route;
- **`fc00:0:5:fe06::/64`** — `r5`'s **`uDT6`** decapsulation route.

By standard IPv6 LPM, `/64` beats `/48`. So `r5` does not shift `fe06` into Slot 1, which would produce `fc00:0:fe06::` and drop. Instead it executes `uDT6`. It strips the 40-byte outer IPv6 header and looks up the inner IPv6 destination in the target Virtual Routing and Forwarding (VRF) or `main` table.

RFC 9800 §5.3 describes this kind of route for NEXT-C-SID SIDs. FRR's `uDT6` static SID uses the same idea. A uSID program can end with "go to node 5, then run *its* local function `fe06`": two C-SIDs, one global and one local. A node may install a combined **Global + Local** entry that matches both in one lookup, here `fc00:0:5:fe06::/64` (block 32 + node 16 + function 16). Without it, `r5` would need two steps: shift, then look up `fc00:0:fe06::`.

**Two kinds of uSID value.** A **global** C-SID means the same thing on every router in the block: `0005` is always `r5`. A **local** C-SID means something only on the router that just consumed the previous uSID. `fe06` is `r5`'s decapsulation function, and another router may use `fe06` for something else (RFC 9800 §5.1–§5.2).

RFC 9800 §5 lets a deployment split the 16-bit space into a **Global ID Block (GIB)** and a **Local ID Block (LIB)**, so the two kinds never collide. For NEXT-C-SID, §9.2 recommends the GIB for `End` (node) SIDs and the LIB for everything else: adjacencies (`End.X`), VPN decapsulation (`End.DT4/6/46`), cross-connects. The RFC doesn't fix the boundaries. FRR's `usid-f3216` format sets these defaults (`zebra/zebra_srv6.h`):

| Range | FRR name | Used for |
|---|---|---|
| `0x0001–0xDFFF` | GIB | node `uN` IDs, one per router (`0001`–`0005` here): up to 57,343 nodes |
| `0xE000–0xFDFF` | LIB, dynamic part | SIDs FRR daemons allocate on their own: IS-IS `uA` adjacencies, Border Gateway Protocol (BGP) `uDT4`/`uDT6`/`uDT46` |
| `0xFE00–0xFEFF` | Explicit LIB | SIDs an operator configures by value, such as `fe06` |
| `0xFFF0–0xFFF7` | Wide LIB (W-LIB) | functions that need more than 16 bits |

FRR lets an operator move these boundaries under `segment-routing` → `srv6` → `formats` → `format usid-f3216` → `compressed usid`.

Step through the longest-prefix match at r5, then what happens if its /64 is missing.

```show
title: /64 uDT6 beats /48 uN at r5
text: "Step through fc00:0:5:fe06:: arriving at r5 with and without the decapsulation route."
simplifies: Only r5's two overlapping local routes are shown.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: [180, 140]
    r2: {at: [340, 50], label: "uN 0002"}
    r3: {at: [500, 50], label: "uN 0003"}
    r4: [420, 240]
    r5: {at: [660, 140], label: "uN 0005, uDT6 fe06"}
    h2: {at: [820, 140], kind: host}
  links: [h1-r1, r1-r2, r2-r3, r3-r5, r1-r4, r4-r5, r5-h2]
tables:
  "r5 local routes":
    columns: [prefix, behavior]
    rows:
      - ["fc00:0:5::/48", "uN (shift)"]
      - ["fc00:0:5:fe06::/64", "uDT6 (decap, main)"]
simulate:
  - caption: The /64 is the longer match, so r5 runs uDT6 instead of shifting fe06 into the first slot. h2 gets the inner packet.
    send: [{path: [r3, r5, h2], label: "fc00:0:5:fe06::", color: "#2b8a3e"}]
  - caption: Now suppose the /64 was never configured. Only the /48 uN route matches, so r5 shifts and the address becomes fc00:0:fe06::.
    tables: {"r5 local routes": {del: ["fc00:0:5:fe06::/64"]}}
    send: [{path: [r3, r5], label: "fc00:0:5:fe06::", color: "#e8590c"}]
  - caption: Nobody owns fc00:0:fe06::/48, because fe06 is a Local ID, so r5 has no route and drops the packet.
    send: [{path: [r5, h2], label: "fc00:0:fe06::", color: "#e8590c", drop: "no route"}]
```

```quiz
question: "Why are node uSIDs taken from 0x0001–0xDFFF and local functions like fe06 from 0xE000 and up?"
choices:
  - text: "So a local function can never be mistaken for another router's node ID inside the same block"
    correct: true
    why: "If fe06 were also a node ID, fc00:0:fe06::/48 would be routable and a mistake would quietly send traffic to that router."
  - text: "Because local functions need more bits"
    why: "Both are 16-bit uSIDs; the split is about which values mean what."
  - text: "Because hardware can only parse values below 0xE000"
    why: "Any 16-bit value parses; the ranges avoid collisions."
```

## Paths longer than six uSIDs: multi-carrier chaining

What if a TE path needs **8** micro-SIDs, more than the 6 slots in one F3216 carrier? The headend builds **two** carriers:

- Carrier 1 holds uSIDs 1–6 and goes in the destination address.
- Carrier 2 holds uSIDs 7–8 and goes in an SRH as `Segment List[0]`, with `Segments Left = 1`.

With plain `H.Encaps` the SRH also repeats Carrier 1 as `Segment List[1]` (`Last Entry = 1`). With `H.Encaps.Red` it holds only Carrier 2 (`Last Entry = 0`, RFC 8754 §4.1.1).

At each of hops 1–5, the arriving destination still has non-zero bits after the active uSID (`DA.Argument`, bits 48–127). So `uN` shifts and forwards without touching the SRH. Hop 6 receives `fc00:0:6::`: its own uSID followed by nothing but zeros. This is the **end of the container** (RFC 9800 §5 reserves C-SID 0 for it). With `DA.Argument` zero there is nothing to shift, so hop 6 runs classic `End`: it decrements `Segments Left` (`1 → 0`), copies Carrier 2 (`Segment List[0]`) into the destination address and forwards to hop 7.

Step through an 8-uSID path that needs two carriers.

```show
title: End-of-Container hands over to the next carrier
text: Step through a path of eight uSIDs, six in carrier 1 and two in carrier 2.
simplifies: A chain of eight routers n1 to n8 with uSIDs 0001 to 0008; n8's decapsulation uSID is left out to keep it short. Shifts at n2 to n5 are shown in one step.
stage:
  nodes:
    hd: {at: [40, 120], label: headend}
    n1: [150, 120]
    n2: [250, 120]
    n3: [350, 120]
    n4: [450, 120]
    n5: [550, 120]
    n6: [650, 120]
    n7: [750, 120]
    n8: [850, 120]
  links: [hd-n1, n1-n2, n2-n3, n3-n4, n4-n5, n5-n6, n6-n7, n7-n8]
tables:
  "Packet":
    columns: [field, value]
    rows:
      - [destination, "fc00:0:1:2:3:4:5:6"]
      - [Segments Left, "1"]
      - ["List [0] (carrier 2)", "fc00:0:7:8::"]
simulate:
  - caption: The headend puts carrier 1 in the destination and carrier 2 in an SRH with Segments Left 1.
    send: [{path: [hd, n1], label: "carrier 1", color: "#2b8a3e"}]
  - caption: n1 to n5 each find non-zero bits after their slot, so they just shift and forward, never touching the SRH.
    send: [{path: [n1, n2, n3, n4, n5, n6], label: "shift, shift…", color: "#2b8a3e"}]
    tables: {"Packet": {set: [[destination, "fc00:0:6::"]]}}
  - caption: At n6, after its uSID, every remaining slot is zero, End-of-Container. n6 falls back to End, sets Segments Left to 0 and copies carrier 2 into the destination.
    tables: {"Packet": {set: [[destination, "fc00:0:7:8::"], [Segments Left, "0"]]}}
    send: [{path: [n6, n7], label: "carrier 2", color: "#2b8a3e"}]
  - caption: n7 shifts as usual and n8 receives the last instruction.
    send: [{path: [n7, n8], label: "fc00:0:8::", color: "#2b8a3e"}]
```

```quiz
question: "An 8-uSID path is carried in two carriers with plain H.Encaps. How many header bytes does it add?"
choices:
  - text: "80: 40 outer IPv6 + 8 SRH header + 2 × 16 carriers"
    correct: true
    why: "That is plain H.Encaps, where the SRH lists both carriers (8 + 2 × 16). With H.Encaps.Red the SRH holds only carrier 2, for 64 bytes."
  - text: "40, the same as one carrier"
    why: "More than six uSIDs needs an SRH for the second carrier."
  - text: "176, the same as classic SRv6"
    why: "Classic SRv6 would need eight full SIDs; two carriers are much smaller."
```

## How the headend knows the sizes: the SID structure

A headend can only pack C-SIDs into a container if it knows where each SID's block, node, function
and argument start and end; nothing in the 128 bits says so. So RFC 9800 §8 makes advertising the
**SRv6 SID Structure** REQUIRED for every compressible SID. In IS-IS it is a sub-sub-TLV of the SID's
own advertisement, 4 bytes of payload, one length in bits each (RFC 9352 §9):

```figure
type: header
title: "IS-IS SRv6 SID Structure sub-sub-TLV for r5's uDT6 SID fc00:0:5:fe06::"
note: "Layout from RFC 9352 §9; lengths per RFC 9800 §8 for a combined global and local SID."
fields:
  - {name: Type, bits: 8, value: 1}
  - {name: Length, bits: 8, value: 4, about: "Four one-byte lengths follow"}
  - {name: LB Length, bits: 8, value: 32, highlight: true, about: "Locator Block: fc00:0000"}
  - {name: LN Length, bits: 8, value: 16, highlight: true, about: "Locator Node: 0005, r5's global C-SID"}
  - {name: Fun. Length, bits: 8, value: 16, highlight: true, about: "Function: fe06, r5's local C-SID"}
  - {name: Arg. Length, bits: 8, value: 64, about: "128 − 32 − 16 − 16: room for the rest of the program"}
```

r5's plain `uN` SID, `fc00:0:5::`, is advertised with lengths 32, 16, 0 and 80. A combined
Global + Local SID, such as the `uDT6` above, is advertised this way: the global C-SID as its node,
the local C-SID as its function, and an argument of 128 minus the rest. The argument bits
themselves are always advertised as 0 (RFC 9800 §8).

Before compressing, the headend checks each structure. The block and the node-plus-function
lengths must be non-zero, and the argument length must equal 128 minus the other three. A SID that fails is treated as unknown and simply isn't compressed
(RFC 9800 §6.1).

### uA: a micro-SID for one link

A `uN` sends the packet on along the shortest path to whatever the next C-SID names. Traffic
engineering sometimes needs more: "leave `r2` over *this* link". That is **End.X with the NEXT-C-SID
flavor**, which FRR calls **uA** (micro-adjacency). It runs exactly the `uN` steps: the check, the
shift and the Hop Limit decrement. There is one change. Instead of a FIB lookup of the new
destination, the packet is sent to the neighbor of the adjacency the SID belongs to. That is
RFC 9800 §4.1.2, which replaces line `N08`.

Take a uA on `r2` for its link to `r3`. Suppose, as an example, that its local C-SID is `e001`,
advertised combined with `r2`'s node C-SID as `fc00:0:2:e001::`, a `/64`. The carrier for "leave
`r2` towards `r3` over that link, then go to `r5` and decapsulate" is `fc00:0:2:e001:5:fe06::`.

At `r2` the `/64` matches. The node and function, 32 bits together, are shifted out at once,
leaving `fc00:0:5:fe06::`. The packet leaves on the link to `r3`, whatever `r2`'s own shortest
path to `r5` is. From there, ordinary longest-prefix match on `fc00:0:5::/48`
carries it to `r5`.

```show
title: "uA at r2: shift once, leave on a chosen link"
text: "Step through the carrier fc00:0:2:e001:5:fe06:: crossing r2, whose shortest path to r5 is via r4, not r3."
simplifies: "A stage of its own, not the lesson's lab topology: here r2 also links to r4, and its shortest path to r5 runs via r4. The uA's local C-SID e001 is an example value."
stage:
  nodes:
    r1: {at: [40, 140], kind: router, label: r1}
    r2: {at: [260, 140], kind: router, label: r2}
    r3: {at: [480, 50], kind: router, label: r3}
    r4: {at: [480, 230], kind: router, label: r4}
    r5: {at: [700, 140], kind: router, label: r5}
  links: [r1-r2, r2-r3, r2-r4, r3-r5, r4-r5]
tables:
  "destination address":
    columns: [where, DA, matched]
    rows: []
simulate:
  - caption: r1 forwards by plain longest-prefix match on fc00:0:2::/48. It knows nothing about micro-SIDs.
    send:
      - {path: [r1, r2], label: "fc00:0:2:e001:5:fe06::", color: "#1c7ed6", pdu: {proto: IPv6, DA: "fc00:0:2:e001:5:fe06::", SRH: none}}
    tables: {"destination address": {set: [[r1, "fc00:0:2:e001:5:fe06::", "fc00:0:2::/48 route"]]}}
  - caption: At r2 the /64 uA entry fc00:0:2:e001::/64 beats the /48 uN. r2 shifts out 32 bits, 0002 and e001 together, and decrements the Hop Limit.
    tables: {"destination address": {set: [[r2, "fc00:0:5:fe06::", "fc00:0:2:e001::/64 uA"]]}}
    ports: {r2:r3: {text: "uA: out this link", tone: info}}
  - caption: "Instead of looking up fc00:0:5:fe06:: (which would choose r4), r2 sends the packet to the uA's neighbor, r3."
    send:
      - {path: [r2, r3], label: "fc00:0:5:fe06::", color: "#2b8a3e", pdu: {proto: IPv6, DA: "fc00:0:5:fe06::"}, new: [DA]}
  - caption: r3 isn't in the program. It matches fc00:0:5::/48 like any route and forwards to r5, where the /64 uDT6 decapsulates.
    send:
      - {path: [r3, r5], label: "fc00:0:5:fe06::", color: "#2b8a3e"}
    tables: {"destination address": {set: [[r5, "fc00:0:5:fe06::", "fc00:0:5:fe06::/64 uDT6"]]}}
```

```quiz
question: "How does a uA (End.X with NEXT-C-SID) differ from a uN (End with NEXT-C-SID)?"
choices:
  - text: "It shifts the container the same way, but sends the packet to the adjacency's neighbor instead of looking up the new destination"
    correct: true
    why: "RFC 9800 §4.1.2 changes only the last forwarding step of the uN pseudocode."
  - text: "It doesn't shift; it adds a new SID"
    why: "Every NEXT-C-SID behavior consumes its own C-SID by shifting."
  - text: "It needs an SRH to name the link"
    why: "The link is named by the uA's own C-SID inside the container."
```

<details class="deeper"><summary>Going deeper: ICMP errors and crossing into another block</summary>

**ICMP errors.** A router that drops a packet sends an ICMPv6 error back to the source with a copy
of the packet. With a compressed path, the copy's destination address is only the program *as it
stood* when the error happened, not the packet's real destination. RFC 9800 §9.4 tells the headend
how to recover it: as long as the destination matches a known SID, apply that SID's behavior to
the copy, and repeat until the next step would be the upper-layer header. The headend built the
list, so it can replay it. This is also why the shift itself checks the Hop Limit first and sends
ICMP Time Exceeded if it is 1 or less (RFC 9800 §4.1.1, lines `N02`–`N03`).

**Different blocks.** All C-SIDs in one container share one Locator Block. A path that crosses into
another domain using a different block would need a new container, so RFC 9800 §7 adds two
behaviors for the border: `End.LBS` (Locator-Block Swap) and `End.XLBS` (with a Layer 3
cross-connect), which change the block for the next C-SID in the sequence so one container can
cover both domains.

</details>

## Seen in a running lab

In `srv6-usid-shift-and-forward`, `h1` encapsulates traffic for `h2` with a single uSID carrier and
`encap.red`, so no SRH is added:

```text
h1$ ip -6 route show 2001:db8:2::10
2001:db8:2::10  encap seg6 mode encap.red segs 1 [ fc00:0:2:3:5:fe06:: ] dev eth1 metric 1024 pref medium
```

`r2`'s micro-node SID is a `/48` with the `next-csid` flavor and the F3216 sizes (32-bit block,
16-bit node), and `r5`'s `uDT6` is a `/64`:

```text
r2$ ip -6 route show | grep seg6local
...
fc00:0:2::/48 nhid 14  encap seg6local action End flavors next-csid lblen 32 nflen 16 dev lo proto isis metric 20 pref medium

r5# show segment-routing srv6 sid
 SID              Behavior    Context             Daemon/Instance    Locator    AllocationType
 ---------------------------  ------------------  -----------------  ---------  ----------------
 fc00:0:5::       uN          -                   isis(0)            MAIN       dynamic
 fc00:0:5:fe06::  uDT6        VRF 'default'       static(0)          MAIN       explicit
...
```

One ping from `h1`, captured on `r2` and on `r3` at the same time:

```text
r2$ tcpdump -ni any -c 2 ip6 proto 41
...
04:26:48.048362 eth1  In  IP6 2001:db8:1::10 > fc00:0:2:3:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, id 5234, seq 1, length 64
04:26:48.048404 eth2  Out IP6 2001:db8:1::10 > fc00:0:3:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, id 5234, seq 1, length 64

r3$ tcpdump -ni any -c 2 ip6 proto 41
...
04:26:48.048405 eth1  In  IP6 2001:db8:1::10 > fc00:0:3:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, id 5234, seq 1, length 64
04:26:48.048444 eth2  Out IP6 2001:db8:1::10 > fc00:0:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, id 5234, seq 1, length 64
```

Each line shows the outer header first, then the inner packet. Only the outer destination
changes. `r2` removes its own `0002` and shifts the rest left by 16 bits, and `r3` does the same
with `0003`. Then `r5` receives `fc00:0:5:fe06::`, which its `/64` uDT6 route matches before the
`/48` uN route. The capture matched `ip6 proto 41` (IPv6 directly inside IPv6). With `-v`, the outer header read
`next-header IPv6 (41) payload length: 104`. That is the 40-byte inner header plus 64 bytes of
Internet Control Message Protocol for IPv6 (ICMPv6), with no SRH in between.

## What goes wrong and how you'd see it

- **Missing `/64` local decapsulation SID on the egress router:** the packet arrives at `r5` as `fc00:0:5:fe06::`, matches `fc00:0:5::/48` (`uN`) instead, shifts to `fc00:0:fe06::`, finds no route for `fc00:0:fe06::/48`, and drops.
- **Using standard `H.Encaps` instead of `H.Encaps.Red`:** even with a single uSID carrier, standard `H.Encaps` still appends a 24-byte SRH (`Next Header = 43`), throwing away part of the header savings.
- **GIB/LIB collision:** suppose a router in the same `/32` block gets a node ID from the LIB range (`fe06`). Then `fc00:0:fe06::/48` becomes routable, and a misconfigured `uDT6` would silently forward packets to the wrong router instead of dropping them.
- **Blind perimeter firewalls:** a single-carrier uSID packet sent with `H.Encaps.Red` carries **no SRH**. Its outer Next Header is `41` or `4`, not `43` (RFC 8986 §5.2). So border filters that only block IPv6 Routing Header Type 4 let external attackers inject arbitrary 6-hop uSID paths into your core. RFC 8754 §5.1 already requires the defense that works. Every external interface of the segment routing (SR) domain drops any packet whose destination is inside the domain's SID block (`fc00:0::/32` in these labs). RFC 9602 reserves `5f00::/16` as a block for SRv6 SIDs, partly to make that filter easy to write.

Step through a perimeter filter that only looks for Routing Headers.

```show
title: No SRH, so an RH4 filter sees nothing
text: Step through an outside packet carrying a uSID program, and a border ACL that drops only Routing Header Type 4 (RH4).
simplifies: h1 stands in for an outside attacker and r1 for the border router.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: [180, 140]
    r2: {at: [340, 50], label: "uN 0002"}
    r3: {at: [500, 50], label: "uN 0003"}
    r4: [420, 240]
    r5: {at: [660, 140], label: "uN 0005, uDT6 fe06"}
    h2: {at: [820, 140], kind: host}
  links: [h1-r1, r1-r2, r2-r3, r3-r5, r1-r4, r4-r5, r5-h2]
start:
  ports: {r1:h1: {text: "ACL: drop RH4", tone: warn}}
simulate:
  - caption: A classic SRv6 packet from outside carries an SRH (Next Header 43). The border ACL catches it.
    send: [{path: [h1, r1], label: "IPv6 + SRH", color: "#c92a2a", drop: "RH4 dropped"}]
  - caption: A uSID packet has no SRH at all, only a destination in the uSID block. The ACL lets it through and it runs a six-hop program inside the core.
    send: [{path: [h1, r1, r2, r3, r5], label: "dst fc00:0:2:3:5:fe06::", color: "#c92a2a"}]
  - caption: The fix is to drop everything addressed into the whole uSID block, fc00:0::/32, at the border.
    ports: {r1:h1: {text: "ACL: drop fc00:0::/32", tone: ok}}
```

```quiz
question: "An operator uses H.Encaps instead of H.Encaps.Red with a single uSID carrier. What changes?"
choices:
  - text: "A 24-byte SRH holding the one carrier is added, wasting part of the saving"
    correct: true
    why: "Plain H.Encaps always writes an SRH (8 + 16 bytes here); the reduced form puts the carrier only in the destination."
  - text: "Nothing: uSID never uses an SRH"
    why: "It uses one with plain H.Encaps or with multiple carriers."
  - text: "The packet is dropped at the first uN router"
    why: "It still forwards; it's just bigger than it needs to be."
```

## Check your understanding

1. A 3-hop TE path uses classic `H.Encaps` versus F3216 uSID with `H.Encaps.Red`. How many bytes of outer header does each add, and how many bytes does uSID save?

   <details class="deeper"><summary>Answer</summary>

   Classic `H.Encaps` adds `40 + 8 + 3 × 16 = 96` bytes. F3216 uSID with `H.Encaps.Red` fits all 3 hops plus the decap function in one 128-bit address with no SRH, adding only 40 bytes — saving **56 bytes** per packet.

   </details>

2. Why must `r2`'s `uN` route in the forwarding table be a `/48` (`fc00:0:2::/48`) rather than a `/128`?

   <details class="deeper"><summary>Answer</summary>

   Because bits 48–127 of an arriving uSID carrier hold the remaining downstream uSIDs (such as `:3:5:fe06::`), which change per path. A `/128` would never match; a `/48` matches any carrier whose active Slot 1 is `0002`.

   </details>

3. When `fc00:0:5:fe06::` arrives at `r5`, why does `r5` decapsulate the packet instead of shifting `fe06` into Slot 1?

   <details class="deeper"><summary>Answer</summary>

   `r5` has a more-specific `/64` route (`fc00:0:5:fe06::/64`) programmed as `uDT6`. By IPv6 longest-prefix match, `/64` beats `r5`'s `/48` `uN` route, so `r5` decapsulates instead of shifting.

   </details>

4. Why is blocking `Next Header = 43` (Routing Header) at the network edge no longer sufficient once uSIDs are deployed?

   <details class="deeper"><summary>Answer</summary>

   A single-carrier uSID path of up to 6 hops, sent with `H.Encaps.Red`, carries no SRH at all: its outer IPv6 `Next Header` is `41` or `4`. An attacker can still source-route across your core unless the border blocks the entire uSID Locator Block (`fc00:0::/32` or `5f00::/16`).

   </details>

## Where you'll see this

- `srv6-usid-f3216-locator`: configuring F3216 locators, IS-IS advertisement, and `/48` `uN` shift-and-forward routes.
- `srv6-usid-udt6-decap`: installing a `/64` `uDT6` static micro-SID on `r5` to override `/48` `uN`.
- `srv6-usid-shift-and-forward`: watching `fc00:0:2:3:5:fe06::` shift left on the wire across `r2` and `r3` with zero SRH bytes.

## Reference

- [draft-ietf-spring-compression-requirement-03](https://datatracker.ietf.org/doc/html/draft-ietf-spring-compression-requirement), April 2023, authors from China Mobile, China Telecom, Juniper, Cisco, Huawei, ZTE and Nokia: the working group formed a design team to define requirements and analyze compression proposals; strict path TE may require long SRv6 SID lists
- [draft-ietf-spring-compression-analysis-03](https://datatracker.ietf.org/doc/html/draft-ietf-spring-compression-analysis), April 2023: four proposals (CSID, CRH, VSID, UIDSR) analyzed; all meet the requirement to reduce the encapsulation size, variances negligible (§6)
- [draft-filsfilscheng-spring-srv6-srh-comp-sl-enc-00](https://datatracker.ietf.org/doc/html/draft-filsfilscheng-spring-srv6-srh-comp-sl-enc-00), May 2020, editors Cheng (China Mobile) and Clad (Cisco): NEXT-C-SID previously the uSID draft's SHIFT flavor, REPLACE-C-SID previously the G-SRv6 draft's COC flavor (§4)
- [RFC 9800 page on the IETF datatracker](https://datatracker.ietf.org/doc/rfc9800/): "Compressed SRv6 Segment List Encoding", June 2025, Proposed Standard, editors Cheng and Clad, from draft-ietf-spring-srv6-srh-compression; the flavors are named NEXT-CSID and REPLACE-CSID
- [RFC 9800 §1–§4.1.1](https://www.rfc-editor.org/rfc/rfc9800#section-4.1): CSID terms, NEXT-CSID container layout, K = floor((128 − LBL)/LNFL), the mandatory 32-bit block with 16-bit CSIDs, the End with NEXT-CSID pseudocode (N01–N09)
- [RFC 9800 §4.1.2](https://www.rfc-editor.org/rfc/rfc9800#section-4.1.2): End.X with NEXT-CSID (uA): line N08 replaced by transmission via the adjacency
- [RFC 9800 §4.2](https://www.rfc-editor.org/rfc/rfc9800#section-4.2): REPLACE-CSID flavor
- [RFC 9800 §5–§5.3](https://www.rfc-editor.org/rfc/rfc9800#section-5): CSID 0 reserved as end of container, GIB and LIB, recommended FIB entry length, combined Global + Local entries
- [RFC 9800 §6.5, §9.2, §9.3](https://www.rfc-editor.org/rfc/rfc9800#section-9.2): checksums use the final destination, GIB/LIB usage recommendations, pinging a CSID
- [RFC 8754 §2, §4.1.1, §5.1, §5.3](https://www.rfc-editor.org/rfc/rfc8754#section-5.1): SRH format, reduced SRH, SR domain ingress filtering, MTU considerations
- [RFC 8986 §5.1, §5.2](https://www.rfc-editor.org/rfc/rfc8986#section-5.1): `H.Encaps` and `H.Encaps.Red`
- [RFC 9602](https://www.rfc-editor.org/rfc/rfc9602): the `5f00::/16` prefix for SRv6 SIDs
- [FRR 10.4 source, `zebra/zebra_srv6.h` and `zebra/zebra_srv6.c`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_srv6.h): `usid-f3216` defaults (LIB from `0xE000`, ELIB `0xFE00–0xFEFF`, W-LIB `0xFFF0–0xFFF7`); explicit SIDs must fall in the ELIB
- [FRRouting 10.4 Zebra documentation, SRv6](https://docs.frrouting.org/en/latest/zebra.html#segment-routing-ipv6): `format usid-f3216`, `behavior usid`, `compressed usid` and the `local-id-block` commands
- [ip-route(8)](https://github.com/iproute2/iproute2/blob/main/man/man8/ip-route.8.in): Linux `flavors next-csid` with `lblen` / `nflen`
- [RFC 9800 §6.1, §8](https://www.rfc-editor.org/rfc/rfc9800#section-8): SID structure validation before compression; the SID Structure is REQUIRED; argument advertised as 0; combined global and local SID advertisement
- [RFC 9352 §9](https://www.rfc-editor.org/rfc/rfc9352#section-9): the IS-IS SRv6 SID Structure sub-sub-TLV (LB, LN, Function and Argument lengths)
- [RFC 9800 §7, §9.4](https://www.rfc-editor.org/rfc/rfc9800#section-9.4): `End.LBS` and `End.XLBS` for different Locator-Blocks; finding the ultimate destination of an ICMP error's invoking packet
