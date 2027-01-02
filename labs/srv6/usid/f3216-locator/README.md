# Why 128-bit SIDs are costly, and how F3216 NEXT-C-SID packs them

## Introduction

**Where the module stands.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet
Protocol version 6 (IPv6) addresses called Segment Identifiers (SIDs); `srv6-primer` tells its full
story. Every lab so far used classic SIDs, one full 128-bit address per instruction.

**The problem this series solves.** Those 16 bytes per instruction add up. A path with several
waypoints makes every packet much bigger, and a long header can push the inner headers out of reach
of the chips that read them. "Why 128-bit SIDs strain packet size and hardware parsers" below puts
numbers on both. Micro-SIDs (uSIDs) write the part that every SID repeats once, and pack several
short instructions into a single IPv6 address.

**Where it came from.** The micro-SID was proposed in a July 2019 draft and became a standard,
Request for Comments (RFC) 9800, in June 2025. `srv6-reading-usid-compression` tells how it got
there, through rival proposals and a merger.

**Where this lab fits.** This is the first of three labs in the `srv6-usid` series. Here you give all
five routers micro-SID locators and watch the addresses shift. `srv6-usid-udt6-decap` then adds a
decapsulation micro-SID, and `srv6-usid-shift-and-forward` sends traffic through both.

## Before you start

- `srv6-locators-sids-srh-forwarding`: classic 128-bit Segment Routing over IPv6 (SRv6) locators, `End` Segment Identifiers (SIDs), and the IPv6 Segment Routing Header (SRH).
- `srv6-l3vpn-end-dt46`: SRv6 service SIDs (`End.DT46`, where DT stands for decapsulation followed by a table lookup).
- Ordinary IPv6 forwarding by longest-prefix match. Intermediate System to Intermediate System (IS-IS) is taken as given: it already runs here.

## Scenario

Five FRRouting (FRR) routers connect `h1` (`2001:db8:1::10`) to `h2` (`2001:db8:2::10`). Their backbone runs Intermediate System to Intermediate System (IS-IS) over Internet Protocol version 6 (IPv6). The south path (`r1–r4–r5`, metric 10) is shortest. The north path (`r1–r2–r3–r5`, metric 30) is a three-hop traffic-engineering path.

No SRv6 is configured yet. In this lab you deploy **micro-SIDs (uSIDs)** on all five routers. They use the **NEXT Compressed SID (NEXT-C-SID)** flavor in the **Format 32-bit Block / 16-bit uSID (F3216)** format: a 32-bit block, then 16-bit uSIDs. A flavor is a variant of a SID's basic behavior.

| Node | Role | Loopback | uSID locator (`F3216`) | Node uSID |
|------|------|----------|------------------------|-----------|
| `r1` | West edge | `2001:db8:ffff::1/128` | `fc00:0:1::/48` | `0001` |
| `r2` | North hop 1 | `2001:db8:ffff::2/128` | `fc00:0:2::/48` | `0002` |
| `r3` | North hop 2 | `2001:db8:ffff::3/128` | `fc00:0:3::/48` | `0003` |
| `r4` | South hop (metric-5 links) | `2001:db8:ffff::4/128` | `fc00:0:4::/48` | `0004` |
| `r5` | East edge | `2001:db8:ffff::5/128` | `fc00:0:5::/48` | `0005` |

## Concepts for this lab

This section teaches everything this first lab of the series needs. For the full story of SRv6 compression, Global versus Local ID Blocks and multi-carrier chaining, read `srv6-reading-usid-compression`. The next lab explains the two ID blocks as well.

### Why 128-bit SIDs strain packet size and hardware parsers

**Bytes on the wire.** In classic SRv6, every waypoint takes a full 128-bit (16-byte) IPv6 address inside the SRH. Take a 3-hop path (`r2`, `r3`, `r5`) with `H.Encaps`, which adds a new outer IPv6 header and an SRH:

| Part | Bytes |
|---|---|
| outer IPv6 header | 40 |
| SRH: 8 fixed + 3 × 16 | 56 |
| **total overhead** | **96** |

A 6-hop Traffic Engineering (TE) path costs 144 bytes. On small packets, such as voice or Transmission Control Protocol (TCP) acknowledgments, that is a big share of the link. It also eats into the Maximum Transmission Unit (MTU) headroom.

**Bytes the hardware can read.** Some switching chips, or Application-Specific Integrated Circuits (ASICs), read only a limited number of bytes from the start of each packet, and the limit depends on the chip. A long SRH can push the inner IP and TCP or User Datagram Protocol (UDP) headers beyond it. Then Equal-Cost Multi-Path (ECMP) hashing and port-based access lists stop seeing them. RFC 8754 §5.5 acknowledges the first part: it mentions transit nodes "incapable of computing a 5-tuple beyond the SRH" ([RFC 8754 §5.5](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.5)). A 5-tuple is the two addresses, the two ports and the protocol, which together identify a flow. The rest is the lesson's own reasoning.

**Wasted bits.** Worse, classic SIDs repeat themselves. Every 128-bit SID in this domain repeats the same 32-bit Locator Block (`fc00:0000`), and the bits after the locator and function are zero padding, 64 to 80 bits of it here. Request for Comments (RFC) 9800 §3 names both costs: repeated Locator-Blocks and padding bits.

That repetition is the opening. Compression doesn't squeeze the instructions themselves. It stops repeating the block and cuts down the padding ([RFC 9800 §3](https://www.rfc-editor.org/rfc/rfc9800.html#section-3)).

There is a price for it. A 16-bit number is a small number. All the routers under one block share 65,536 values, and every router's links and services need numbers too. A classic SID never has this worry. So a uSID network needs a numbering plan before the first router is configured. This lab's plan is as simple as it gets: router 1 is 0001, router 2 is 0002, and so on.

Step through the same north path written both ways on this lab's routers.

```show
title: 96 bytes versus 40 bytes on the north path
text: Step through r1 steering h1's packet over r2 and r3 to r5, first with classic SIDs, then with one uSID carrier.
tables:
  "Header bytes r1 adds":
    columns: [encoding, outer IPv6, SRH, total]
    rows: []
simulate:
  - caption: Classic SRv6. r1 adds a 40-byte outer IPv6 header and a 56-byte SRH listing three full SIDs; each repeats the block fc00:0000 and at least 64 zero bits.
    tables: {"Header bytes r1 adds": {set: [[classic H.Encaps, "40", "56", "96"]]}}
    send:
      - path: [r1, r2]
        label: "outer + SRH, 3 SIDs"
        color: "#e8590c"
        pdu: {proto: IPv6 + SRH, Src: "2001:db8:ffff::1", Dst: "fc00:0:2::", Segments Left: 2, "List [2]": "fc00:0:2::", "List [1]": "fc00:0:3::", "List [0]": "fc00:0:5:fe06::", Overhead: 96 bytes}
        tag: [Dst, Overhead]
  - caption: F3216 uSID. The block is written once and the three instructions plus the decap function fit in one destination address. No SRH is needed.
    tables: {"Header bytes r1 adds": {set: [[uSID carrier, "40", none, "40"]]}}
    send:
      - path: [r1, r2]
        label: "dst fc00:0:2:3:5:fe06::"
        color: "#2b8a3e"
        pdu: {proto: IPv6 (no SRH), Dst: "fc00:0:2:3:5:fe06::", Next Header: 41 (IPv6), Overhead: 40 bytes}
        tag: [Dst, Overhead]
```

### F3216 uSID carriers and shift-and-forward (RFC 9800)

**The idea.** Write the shared block once, then pack short instructions after it. **RFC 9800** (**Compressed SRv6 Segment List Encoding**) does this. In the **F3216** format, a single 128-bit IPv6 address holds:

- the shared 32-bit Block (`fc00:0000`), once;
- then up to **six** 16-bit micro-instructions (uSIDs).

That address is called a **uSID carrier**. RFC 9800 also calls it a Compressed SID (C-SID) container. The uSID right after the block is the **active** one: its owner acts on the packet next.

```mermaid
block-beta
  columns 7
  B["Block (32 b)<br/>fc00:0000"]:1
  U1["uSID 1 (16 b)<br/>0002 (r2)"]:1
  U2["uSID 2 (16 b)<br/>0003 (r3)"]:1
  U3["uSID 3 (16 b)<br/>0005 (r5)"]:1
  U4["uSID 4 (16 b)<br/>fe06 (uDT6)"]:1
  U5["uSID 5<br/>0000"]:1
  U6["uSID 6<br/>0000"]:1
```

Written in standard IPv6 hexadecimal notation, that entire four-instruction program is one IPv6 address: **`fc00:0:2:3:5:fe06::`**.

**Why the block comes first and never moves.** The following is the lesson's own reasoning. The block is the part every router already has routes for. If the shift disturbed it, the next lookup would fail. With the block fixed and the next uSID moved right up against it, the shifted address is once again something plain routing understands. The forward order of uSIDs, against an SRH that lists its segments backwards, is explained by the RFC itself: it says the forward order is there to make use of longest-prefix matching ([RFC 9800 §4.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.1)).

**Who fixed the sizes.** The two numbers in F3216 are the one combination every implementation must support, and any other is optional (same section). The RFC doesn't say why it settled on those two. The name F3216 isn't in the RFC. It's how implementations such as FRR label the format.

**The node uSID.** Each router advertises its `/48` locator (`fc00:0:2::/48` on `r2`) with an `End` SID that has the **NEXT-C-SID** flavor. It is called **`uN`** (micro-Node). RFC 9800 names it `End with NEXT-CSID` (the RFC writes CSID where this lesson writes C-SID), behavior code 43.

**Shift-and-forward.** When a packet addressed to `fc00:0:2:3:5:fe06::` arrives at `r2`, `r2` runs **shift-and-forward** (RFC 9800 §4.1.1):

1. It checks that something follows its own uSID. The bits after `0002` are the SID's **argument** (bits 48–127). Here they are `0003:0005:fe06:0000:0000`, not zero.
2. It keeps the 32-bit Locator Block (`fc00:0000`) intact. It moves the argument 16 bits to the left, over `0002`, and zero-fills the last 16 bits. The destination becomes **`fc00:0:3:5:fe06::`**.
3. It decrements the outer Hop Limit by 1, like any router. If the Hop Limit was 1, it drops the packet with an Internet Control Message Protocol for IPv6 (ICMPv6) Time Exceeded.
4. It looks up `fc00:0:3:5:fe06::` in its ordinary IPv6 Forwarding Information Base (FIB). That matches `fc00:0:3::/48`, so it forwards the packet toward `r3`.

Think of a uSID carrier as a stack of sticky notes, peeled off one at a time from the same address field. No SRH is needed for up to 6 micro-SIDs.

**Longer paths.** If a path needs more than 6, the headend (the router that writes the carrier) puts the next carriers in an SRH. The router whose uSID is the last one in the carrier receives an address with nothing but zeros after its own uSID. That is the **end of the container**. With nothing to shift, it runs plain `End`: it decrements `Segments Left` and copies the next carrier from the SRH into the destination address.

**Why there are two sets of names.** Implementations didn't wait for the standard, so older names such as "carrier" and "uSID" live on in command lines and output (see the fold below).

<details class="deeper"><summary>Going deeper: the first micro-SID draft</summary>

The micro-SID was proposed in July 2019, in a draft edited by Clarence Filsfils and Pablo Camarillo of Cisco ([first uSID draft](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-00.txt)). Its description of the micro-node is almost the pseudocode of shift-and-forward: if the next slot isn't zero, copy the rest forward, fill the end with zeros, and forward. The standard, RFC 9800, took until June 2025.

</details>

Step through the carrier as it crosses the north path, one shift per router.

```show
title: Shift-and-forward on r2, r3 and r5
text: "Step through fc00:0:2:3:5:fe06:: losing its leading uSID at each router that owns it."
tables:
  "Destination address":
    columns: [egress router, address]
    rows: []
simulate:
  - caption: r1 is not in the program. It matches fc00:0:2::/48 by ordinary longest-prefix match and sends the packet out eth1 toward r2.
    ports: {r1:eth1: {text: "LPM fc00:0:2::/48", tone: ok}}
    send: [{path: [h1, r1, r2], label: "fc00:0:2:3:5:fe06::", color: "#2b8a3e", pdu: {proto: IPv6, Dst: "fc00:0:2:3:5:fe06::", Active uSID: "0002"}, tag: [Dst]}]
    tables: {"Destination address": {set: [[r1, "fc00:0:2:3:5:fe06::"]]}}
  - caption: r2 matches its own /48 uN route. It keeps fc00:0000, shifts the other 96 bits left by 16, zero-fills the last slot and looks up the new address.
    ports: {r2:eth2: {text: "uN shift", tone: ok}}
    send: [{path: [r2, r3], label: "fc00:0:3:5:fe06::", color: "#2b8a3e", pdu: {proto: IPv6, Dst: "fc00:0:3:5:fe06::", Active uSID: "0003"}, new: [Dst, Active uSID], tag: [Dst]}]
    tables: {"Destination address": {set: [[r2, "fc00:0:3:5:fe06::"]]}}
  - caption: r3 does the same. The address now leads with r5's uSID, so it goes out eth2 toward r5.
    ports: {r3:eth2: {text: "uN shift", tone: ok}}
    send: [{path: [r3, r5], label: "fc00:0:5:fe06::", color: "#2b8a3e", pdu: {proto: IPv6, Dst: "fc00:0:5:fe06::", Active uSID: "0005"}, new: [Dst, Active uSID], tag: [Dst]}]
    tables: {"Destination address": {set: [[r3, "fc00:0:5:fe06::"]]}}
  - caption: At r5 the next uSID, fe06, is a decapsulation function. The next lab programs it; for now the point is that two routers each peeled one 16-bit note off the same address.
```

### How IS-IS advertises a uSID locator

**What you configure.** Task 1 sets `format usid-f3216` and `behavior usid` on the locator in Zebra. It also binds `locator MAIN` under `router isis core`.

**What IS-IS floods.** `r2` then puts `fc00:0:2::/48` in its Link State Protocol Data Unit (LSP), in three nested records:

| Record | Type | Carries |
|---|---|---|
| **SRv6 Locator Type-Length-Value (TLV)** | 27 (RFC 9352 §7.1) | the locator `fc00:0:2::/48` |
| **SRv6 End SID sub-TLV** | 5 (RFC 9352 §7.2) | the SID and its endpoint behavior, `uN` |
| **SID Structure sub-sub-TLV** (optional in IS-IS generally, required for uSIDs by RFC 9800 §8) | 1 (RFC 9352 §9) | the bit lengths. FRR copies them from the locator configuration: `32/16/16/0` |

So every other router learns two things: how to reach `r2`'s `/48`, and that `r2` performs 16-bit shifts on arriving carriers.

**Why send the lengths at all?** Look at the address of a uSID with fresh eyes. Nothing in it shows where the block ends and the node begins. A router that only forwards doesn't care, because it matches the /48. But a headend that wants to *build* a carrier has to cut SIDs apart and glue the pieces together. If it cuts at the wrong bit, the packet goes somewhere else. So the owner of the SID announces the lengths, and RFC 9800 makes that a requirement for every SID that can be compressed ([RFC 9800 §8](https://www.rfc-editor.org/rfc/rfc9800.html#section-8)).

**Who installs what.** RFC 9352 §5 adds one rule that explains the routing tables you'll read. A router MUST NOT install another node's SIDs in its forwarding plane. It installs only the locator, as a normal route to `fc00:0:2::/48`. It reaches every SID of `r2` through that covering prefix. Only `r2` itself installs the `seg6local` route that performs the shift. So a transit router not in the carrier (like `r1`) forwards `fc00:0:2:3:5:fe06::` by ordinary Longest-Prefix Match (LPM). It doesn't even need to support uSID.

Step through r2's locator flooding through the IS-IS backbone.

```show
title: r2 advertises its uN locator in IS-IS
text: Step through r2's Link State Protocol Data Unit (LSP) carrying Locator TLV 27, and what every other router installs.
tables:
  "Route to fc00:0:2::/48":
    columns: [router, installed as]
    rows: []
simulate:
  - caption: r2 floods an LSP with Locator TLV 27 for fc00:0:2::/48, flagged with the NEXT-C-SID uN behavior and the 32/16/16/0 structure.
    send:
      - path: [r2, r1]
        label: "LSP r2 · locator"
        color: "#1971c2"
        pdu: {proto: IS-IS LSP, LSP ID: r2.00-00, TLV: 27 SRv6 Locator, Locator: "fc00:0:2::/48", Behavior: uN (NEXT-C-SID), Structure: 32/16/16/0}
        tag: [Locator, Behavior]
      - path: [r2, r3]
        label: "LSP r2 · locator"
        color: "#1971c2"
    tables: {"Route to fc00:0:2::/48": {set: [[r2, "seg6local End next-csid (local)"]]}}
  - caption: r1 and r3 pass the LSP on, so r4 and r5 learn it too. Each one installs an ordinary /48 route toward r2.
    send:
      - {path: [r1, r4], label: "LSP r2", color: "#1971c2"}
      - {path: [r3, r5], label: "LSP r2", color: "#1971c2"}
    tables: {"Route to fc00:0:2::/48": {set: [[r1, "via r2 (eth1)"], [r3, "via r2 (eth1)"], [r4, "via r1"], [r5, "via r3 or r4 (equal cost)"]]}}
```
```show
title: "r2's LSP, as a real run printed it"
text: "This lab's run with the solutions in: show isis database detail r2.00-00, as the nesting it describes."
scene:
  type: tree
  from: "srv6-usid-f3216-locator solved, r2: show isis database detail r2.00-00"
  nodes:
    - {id: lsp, label: "r2's LSP (r2.00-00)"}
    - {id: n1, parent: lsp, label: "link to r1 (TLV 22)"}
    - {id: a1, parent: n1, label: "uA fc00:0:2:e000::"}
    - {id: n3, parent: lsp, label: "link to r3 (TLV 22)"}
    - {id: a3, parent: n3, label: "uA fc00:0:2:e001::"}
    - {id: r236, parent: lsp, label: "fc00:0:2::/48 (TLV 236)"}
    - {id: loc, parent: lsp, label: "fc00:0:2::/48 (TLV 27)"}
    - {id: un, parent: loc, label: "uN fc00:0:2::"}
    - {id: st, parent: un, label: "structure 32/16/16/0"}
simplifies: "Router Capability, hostname, area and other prefixes are left out, and so is the SID structure printed under each uA."
simulate:
  - caption: "The locator, TLV 27, carries r2's End SID with behavior uN: End with the NEXT-C-SID flavor. Under it, the structure: block 32, node 16, function 16, argument 0."
    mark: {un: ok, st: info}
  - caption: "Each link carries a uA SID: an End.X with the same flavor, one per neighbor. Their function values, e000 and e001, only mean something on r2."
    mark: {a1: info, a3: info}
  - caption: "The /48 is also an ordinary IPv6 prefix, TLV 236, metric 0. That is the route r5's kernel showed: fc00:0:2::/48 proto isis."
    mark: {r236: ok}
```


### Reading `ip -6 route show`

On `r2`, `ip -6 route show fc00:0:2::/48` prints `encap seg6local action End flavors next-csid lblen 32 nflen 16 dev sr0 proto isis`. Read it piece by piece:

| Piece | Meaning |
|---|---|
| `flavors next-csid` | turns on RFC 9800 shift-and-forward |
| `lblen 32` | pins the 32-bit Locator Block (`fc00:0000`), which stays fixed during every shift |
| `nflen 16` | sets the 16-bit Node/Function uSID width shifted out at each hop |

These two lengths, not the route's prefix length, decide what the shift does. The route picks the packet, and then the kernel moves bytes according to the two numbers. If they disagree with the numbering plan, the route still matches and still looks healthy, but the rewritten address is wrong. So when a carrier goes astray after a certain router, read that router's two lengths first.

They're also a point where Linux is narrower than the standard. RFC 9800 counts in bits. The kernel accepts only lengths that are whole bytes, and falls back to 32 and 16 when you give none ([kernel commit, September 2022](https://github.com/torvalds/linux/commit/848f3c0d47694924536e2894cb349613201321c6)).

<details class="deeper"><summary>Going deeper: NEXT-C-SID vs REPLACE Compressed SID (REPLACE-C-SID)</summary>

RFC 9800 standardizes two compression flavors:

- **NEXT-C-SID** (uSID), deployed here: shift-and-forward inside the IPv6 destination address. It needs no SRH for up to 6 uSIDs in F3216.
- **REPLACE-C-SID**: the following C-SIDs sit in the SRH without the block, and the argument holds the index of the current one, which each router counts down to find the next.

This lab's Linux kernel (6.8) runs NEXT-C-SID as the `next-csid` flavor (`flavors next-csid lblen 32 nflen 16`; `ip-route(8)` gives 32 and 16 as the defaults). FRR 10.4 configures it with `format usid-f3216` + `behavior usid`.

**What the IS-IS records look like.** The three records hold these fields, in order (RFC 9352 §7.1, §7.2, §9):

- **SRv6 Locator TLV (27):** a 4-byte metric; a flags byte (the D-flag marks a prefix leaked down from Level 2 to Level 1); an algorithm byte (0 = shortest path first); a locator-size byte (48 here); the locator itself; then sub-TLVs.
- **End SID sub-TLV (5):** a flags byte, a 2-byte endpoint behavior and the 16-byte SID.
- **SID Structure sub-sub-TLV (1):** four 1-byte lengths: block, node, function, argument.

RFC 9352 §5 also says locators for algorithms 0 and 1 SHOULD be advertised in the ordinary IPv6 reachability TLV 236, so that routers without SRv6 support still install a route to them.

**Why FRR's structure says 16 function bits.** RFC 9800 views a NEXT-C-SID SID differently: block 32, node and function together 16, and the rest (80 bits) is argument. FRR 10.4.1 advertises the lengths configured on the locator instead, and always sets the argument length to 0.

The address is the same, but the two descriptions are not equal. The RFC says the lengths must match the SID's format. It counts a structure as valid for compression only if the argument is 128 minus the other three, and a headend must treat any other structure as unknown ([RFC 9800 §6.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-6.1)). By that test, FRR's four numbers fail, and a strict headend would send these SIDs uncompressed. Nothing in this lab compresses a list, so you won't see a failure here. The RFC's view explains why `r2` must accept any value in bits 48–127.

**Which uN is this?** RFC 9800 registers eight versions of End with NEXT-C-SID, codes 43 to 50. They differ in what happens at the end of the list. FRR's plain uN is 43. The [uSID drafts](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-16.txt) use the same short name for a version with two extras. One of them, Ultimate Segment Decapsulation (USD), lets a node remove the outer header when it's the last stop ([RFC 8986 §4.16.3](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.16.3)). So "uN" on two vendors' screens may not mean the same thing. Compare the code numbers.

</details>

## Packing six instructions into one IPv6 address

**Predict.** In the classic SRv6 series, `r2`'s local `End` route in Linux was a `/128` (`fc00:0:2::/128`). Why must `r2`'s **`uN`** route in Linux be a **`/48`** (`fc00:0:2::/48`) instead of a `/128`?

**Task 1.** Configure F3216 uSID locators (`prefix fc00:0:<i>::/48 block-len 32 node-len 16 func-bits 16`, `format usid-f3216`, `behavior usid`) and enable IS-IS SRv6 (`locator MAIN`, `interface sr0`) on all five routers (`r1`–`r5`).

```on:r1
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::1
  exit
  locators
   locator MAIN
    prefix fc00:0:1::/48 block-len 32 node-len 16 func-bits 16
    format usid-f3216
    behavior usid
   exit
  exit
 exit
exit
router isis core
 segment-routing srv6
  locator MAIN
  interface sr0
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    segment-routing srv6
     encapsulation source-address 2001:db8:ffff::1
     locators
      locator MAIN
       micro-segment behavior unode psp-usd
       prefix fc00:0:1::/48
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
eos:
  cmd: |
    # EOS SRv6 locators are uSID (F3216): a 32-bit block plus a 16-bit uSID
    router srv6
     vrf default
      micro-segment domain srv6_1
       block fc00:0::/32
      exit
      locator MAIN
       prefix micro-segment domain srv6_1 end usid 1
  doc: https://www.arista.com/en/um-eos/eos-segment-routing-over-ipv6-srv6
```

Apply the mirror image on `r2`, `r3`, `r4`, and `r5`, substituting each router's number (`2`, `3`, `4`, `5`) in `source-address` and `prefix`:

```on:r2
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::2
  exit
  locators
   locator MAIN
    prefix fc00:0:2::/48 block-len 32 node-len 16 func-bits 16
    format usid-f3216
    behavior usid
   exit
  exit
 exit
exit
router isis core
 segment-routing srv6
  locator MAIN
  interface sr0
 exit
exit
end
```

```on:r3
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::3
  exit
  locators
   locator MAIN
    prefix fc00:0:3::/48 block-len 32 node-len 16 func-bits 16
    format usid-f3216
    behavior usid
   exit
  exit
 exit
exit
router isis core
 segment-routing srv6
  locator MAIN
  interface sr0
 exit
exit
end
```

```on:r4
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::4
  exit
  locators
   locator MAIN
    prefix fc00:0:4::/48 block-len 32 node-len 16 func-bits 16
    format usid-f3216
    behavior usid
   exit
  exit
 exit
exit
router isis core
 segment-routing srv6
  locator MAIN
  interface sr0
 exit
exit
end
```

```on:r5
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::5
  exit
  locators
   locator MAIN
    prefix fc00:0:5::/48 block-len 32 node-len 16 func-bits 16
    format usid-f3216
    behavior usid
   exit
  exit
 exit
exit
router isis core
 segment-routing srv6
  locator MAIN
  interface sr0
 exit
exit
end
```

Inspect `r2`'s locator detail and Linux kernel `seg6local` route:

```on:r2
show segment-routing srv6 locator MAIN detail
```

```bash on:r2
ip -6 route show fc00:0:2::/48
```

```text
fc00:0:2::/48 nhid 28 encap seg6local action End flavors next-csid lblen 32 nflen 16 dev sr0 proto isis metric 20 pref medium
```

### What happened

In classic SRv6, `r2`'s local `End` route was a `/128` (`fc00:0:2::/128`) because bits 48–127 were always zero. With uSID, bits 48–127 carry the *remaining* micro-instructions (`0003:0005:fe06::`). A `/128` match would fail on `fc00:0:2:3:5:fe06::`. So `r2` must program its `uN` route as a **`/48`** (`fc00:0:2::/48`). That matches *any* uSID carrier whose active 16-bit slot is `0002`. The match triggers `flavors next-csid lblen 32 nflen 16`, which shifts the address left by 16 bits and forwards it on.

**What IS-IS now carries (measured).** Read on `r1`, `show isis database detail r2.00-00` grew from 168 to 286 bytes once `r2`'s new LSP arrived (sequence `0x00000003`). It now holds:

- `SRv6 Locator: fc00:0:2::/48 (Metric: 0)`;
- an End SID sub-TLV, `Endpoint Behavior: uN, SID value: fc00:0:2::`;
- the structure `Locator Block length: 32, Locator Node length: 16, Function length: 16, Argument length: 0`.

The same `/48` also appears as an ordinary `IPv6 Reachability: fc00:0:2::/48 (Metric: 0)` entry (TLV 236). RFC 9352 §5 recommends this so that routers without SRv6 still route toward it.

The same entries as a tree, the way they nest inside the LSP:

```show
title: "Inside r2's LSP: the uN locator"
text: Step through what r2.00-00 holds after Task 1, read on r1.
simplifies: "Only the SRv6 entries and the plain IPv6 copy; r2's links and other prefixes are left out. One run (this README)."
scene:
  type: tree
  from: "srv6-usid-f3216-locator, show isis database detail r2.00-00 on r1 after Task 1 (this README)"
  nodes:
    - {id: lsp, label: "r2's LSP (r2.00-00)"}
    - {id: loc, parent: lsp, label: "locator (TLV 27)"}
    - {id: pfx, parent: loc, label: "fc00:0:2::/48, metric 0"}
    - {id: end, parent: loc, label: "End SID: uN, fc00:0:2::", hidden: true}
    - {id: st, parent: end, label: "block 32, node 16, fn 16", hidden: true}
    - {id: v6, parent: lsp, label: "plain IPv6 (TLV 236)", hidden: true}
    - {id: v6p, parent: v6, label: "fc00:0:2::/48, metric 0", hidden: true}
simulate:
  - caption: "r2's new LSP (sequence 0x00000003) carries its locator in an SRv6 Locator entry (TLV 27): fc00:0:2::/48, metric 0."
    mark: {loc: info}
  - caption: "Inside it, the End SID with the micro-SID node behavior (uN): fc00:0:2::. A router whose 16-bit slot this is shifts the address and forwards."
    add: [end]
    mark: {end: ok}
  - caption: "The SID's layout (SID Structure): 32 bits of block, 16 of node, 16 of function, 0 of argument: the F3216 format."
    add: [st]
  - caption: "The same /48 again as an ordinary IPv6 prefix (TLV 236), so routers without SRv6 still route toward r2 (RFC 9352 §5). The LSP grew from 168 to 286 bytes."
    add: [v6, v6p]
    mark: {v6: info}
```

There is also something Task 1 didn't ask for: two `SRv6 End.X SID` entries, `fc00:0:2:e000::` and `fc00:0:2:e001::`, behavior `uA`. FRR gave each of `r2`'s two IS-IS adjacencies a micro-adjacency SID: End.X with NEXT-C-SID, meaning "leave through this particular link". They are numbered from the Local ID Block that starts at `0xE000`.

Every router does this for its own adjacencies and installs them as `/64` routes on itself. On `r1`, `ip -6 route` lists its own `fc00:0:1:e000::/64 ... action End.X nh6 fe80::… flavors next-csid lblen 32 nflen 16 dev eth2` and the same for `e001` on `eth1`.

Look closely at that route, though. It matches 64 bits, which is block, node and link number together. But the shift length printed on it is 16. RFC 9800 would have the router remove node and link number in one go, 32 bits. With 16, the kernel source moves only the node number out, which leaves the link number in the active slot for a neighbor that has no route to it.

FRR corrected this on its 10.4 branch in September 2026, after the version used here ([commit f7a095e53](https://github.com/FRRouting/frr/commit/f7a095e53)). This is from reading the source: the series never sends traffic through these adjacency SIDs, and we haven't tested it.

Meanwhile `r1` installs `r2`'s locator as a plain route, `fc00:0:2::/48 nhid 25 via fe80::a8c1:abff:fe91:7573 dev eth1 proto isis metric 20`: no `seg6local`, exactly the RFC 9352 §5 rule.

**The shift on the wire (measured).** No router sends traffic to a uSID carrier yet; the next lab builds that. To watch the shift now, we did this once:

1. added a temporary route on `r1` for `h2` alone: `ip -6 route add 2001:db8:2::10/128 encap seg6 mode encap.red segs fc00:0:2:3:5:: dev eth1` (`encap.red` omits the SRH when there is a single segment);
2. pinged `h2` from `h1` and captured one echo on four links;
3. deleted the route again.

| Captured on | Outer destination | Outer Hop Limit | Outer next header |
|---|---|---|---|
| `r1` `eth1` (leaving `r1`) | `fc00:0:2:3:5::` | 63 | 41 (IPv6), no SRH |
| `r2` `eth2` (leaving `r2`) | `fc00:0:3:5::` | 62 | 41 |
| `r3` `eth2` (leaving `r3`) | `fc00:0:5::` | 61 | 41 |
| `r5` `eth1` (arriving) | `fc00:0:5::` | 61 | 41 |

Each owner of the active uSID shifted it away and decremented the Hop Limit. The outer source stayed `2001:db8:ffff::1`. The payload length stayed 104 bytes: the 40-byte inner header plus the 64-byte echo.

The packet also took the north path, although `h2`'s ordinary route on `r1` goes south through `r4` (metric 10 against 30). The carrier, not the Interior Gateway Protocol (IGP) route, chose the path. At `r5` the carrier ends with nothing after `0005`. No function there decapsulates it yet, so the echo went no further. The next lab adds the `fe06` decapsulation uSID.

<details class="deeper"><summary>Going deeper: why the echo stopped at r5</summary>

The packet did reach the router it was sent to. The outer destination names r5, and nothing follows. That's the end of the container, so r5 falls back to plain End and looks for an SRH with more to do. There is no SRH.

RFC 8986 says what happens next. The router looks at what sits behind the outer header, and handles it only if local configuration allows that kind. Otherwise it drops the packet and reports the error to the source ([RFC 8986 §4.1.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.1.1)). A node with the USD extra would have removed the outer header instead.

Linux has its own version. In the [6.8 source](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c), End with no SRH left simply drops the packet, and iproute2's manual lists USD as not yet supported by the kernel. That fits the capture, though we read it in the source and didn't trace the drop itself. So on Linux a carrier has to finish with something that can decapsulate. That's one practical reason why the path in this series ends with a separate function, and not with r5's own number.

</details>

```show
title: r2's locator LSP reaching r1
text: Live. Keep this card active while you configure Task 1. r2's LSP with Locator TLV 27 and its uA SIDs crosses here, along with Hellos and Complete Sequence Number PDUs (CSNPs).
live:
  link: r1:eth1
  filter: isis
  label: IS-IS
  color: "#1971c2"
```

```quiz
question: "A packet with destination fc00:0:2:3:5:fe06:: leaves r2. What is its new destination address?"
choices:
  - text: "fc00:0:3:5:fe06::"
    correct: true
    why: "r2 keeps the 32-bit block, shifts the rest left by 16 bits and zero-fills the last slot, so 0003 becomes the active uSID."
  - text: "fc00:0:2:3:5:fe06:: (unchanged)"
    why: "That's how a plain transit router like r1 treats it; r2 owns 0002, so r2 shifts."
  - text: "fc00:0:3:: with the rest moved into a new SRH"
    why: "NEXT-C-SID never writes an SRH; the rest of the program stays in the destination address."
```

```quiz
question: "r4 is on the south path and is not named in the north carrier. What would it need to forward fc00:0:3:5:fe06:: if traffic ever reached it?"
choices:
  - text: "Only an ordinary IPv6 route covering fc00:0:3::/48, learned via IS-IS"
    correct: true
    why: "Routers outside the program use plain longest-prefix match; only the owner of the active uSID shifts."
  - text: "Its own uN route for fc00:0:3::/48"
    why: "A uN route belongs on the router whose ID it is (r3); r4 only needs to reach it."
  - text: "An SRH-aware data plane, because the address holds several SIDs"
    why: "No SRH is present, and the address is just an IPv6 destination to r4."
```

```quiz
question: "In `seg6local action End flavors next-csid lblen 32 nflen 16`, what does `lblen 32` protect?"
choices:
  - text: "The 32-bit Locator Block fc00:0000, which stays fixed while the bits after it shift"
    correct: true
    why: "Without the fixed block, the shift would destroy the prefix every router uses to reach the next uSID."
  - text: "The first 32 bits of the inner packet"
    why: "The shift works only on the outer destination address."
  - text: "A 32-bit TTL budget for the carrier"
    why: "There is no such field; hop limit is the ordinary IPv6 Hop Limit."
```

## Summary

- Classic SRv6 spends 16 bytes on every waypoint, so a 3-hop path costs 96 bytes of overhead. Each SID repeats the same block and carries padding.
- The F3216 format writes the 32-bit block once and packs up to six 16-bit uSIDs after it. That single IPv6 address is a uSID carrier.
- The router that owns the active uSID keeps the block, moves the rest 16 bits to the left, fills the end with zeros and looks up the new address.
- A router that isn't in the carrier forwards it by ordinary longest-prefix match and doesn't need to support uSID.
- A router with only zeros after its own uSID has reached the end of the container. It runs plain End and takes the next carrier from an SRH.
- You gave all five routers a uSID locator. IS-IS floods each /48 with its uN behavior and the bit lengths, and the other routers install only a plain route to the /48.
- r2's own uN route is a /48 and not a /128, because bits 48–127 hold the instructions that are still to come.
- The price is a numbering plan: all the routers under one block share 65,536 values.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Micro-SID (uSID) | A short 16-bit instruction packed with others into one IPv6 address | F3216 uSID carriers and shift-and-forward (RFC 9800) |
| F3216 | The format with a 32-bit block followed by 16-bit uSIDs | F3216 uSID carriers and shift-and-forward (RFC 9800) |
| uSID carrier | One 128-bit IPv6 address with the block once and up to six uSIDs; RFC 9800 says C-SID container | F3216 uSID carriers and shift-and-forward (RFC 9800) |
| Active uSID | The uSID right after the block, whose owner acts on the packet next | F3216 uSID carriers and shift-and-forward (RFC 9800) |
| uN | A router's End SID with the NEXT-C-SID flavor, behavior code 43 | F3216 uSID carriers and shift-and-forward (RFC 9800) |
| Argument | The bits after a router's own uSID (48–127), which hold the rest of the path | F3216 uSID carriers and shift-and-forward (RFC 9800) |
| Shift-and-forward | Keep the block, move the argument 16 bits left over the used uSID, and look up the new address | F3216 uSID carriers and shift-and-forward (RFC 9800) |
| End of the container | Nothing but zeros after a router's own uSID, so it runs plain End | F3216 uSID carriers and shift-and-forward (RFC 9800) |
| SID Structure | The bit lengths of a SID's parts, announced so that a headend can cut and join SIDs correctly | How IS-IS advertises a uSID locator |
| REPLACE-C-SID | The other compression flavor: the following C-SIDs sit in the SRH without the block | Reading ip -6 route show |
| uA | A micro-adjacency SID: leave through this particular link | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-usid-f3216-locator
```

## Security lens

- A `/48` `uN` route matches *any* trailing 80 bits and shifts them into the active node slot. So an attacker who can send packets to `fc00:0:2::/48` can chain up to six internal hops in a single IPv6 address. There is no SRH for simple `proto 43` filters to catch.
- Notice it: `ip -6 route show | grep next-csid` lists every active shift-and-forward prefix on a router, and `tcpdump -ni eth3 'dst net fc00:0::/32'` on edge routers catches external traffic entering the uSID block.
- Stop it: drop all packets destined to the uSID block (`fc00:0::/32` or `5f00::/16`) at every untrusted border interface (RFC 8754 §5.1). Once uSIDs are deployed, filtering only IPv6 Routing Header Type 4 is no longer enough.

## Further consideration

1. A 16-bit Node ID with a Global ID Block of `0x0001–0xDFFF` allows up to 57,343 routers in one `fc00:0::/32` block, if every value from 0x0001 up to just below FRR's default Local ID Block start (0xE000) is a global ID (0 is reserved, RFC 9800 §5), and one 128-bit carrier packs 6 uSIDs. How many uSIDs fit per carrier if an operator chooses 32-bit Node IDs (`F3232`) or a 48-bit global block (`F4816`) instead?
2. Can a transit router running classic uncompressed 128-bit SRv6 forward a uSID carrier `fc00:0:2:3:5:fe06::` toward `r2` without upgrading? Why?

## Reference

- [RFC 9800 §3, §4.1, §4.1.1, §4.2](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.1): C-SID containers, NEXT-C-SID and REPLACE-C-SID, the End with NEXT-CSID pseudocode; behavior code 43 in §12.1
- [RFC 9602](https://www.rfc-editor.org/rfc/rfc9602.html): the SID block 5f00::/16
- [RFC 8754 §5.1, §5.5](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.5): filtering SID space at the border; transit nodes that cannot hash past the SRH
- [RFC 9800 §5, §5.3](https://www.rfc-editor.org/rfc/rfc9800.html#section-5.3): install C-SIDs with prefix length block + node + function so any argument matches
- [RFC 9352 §5, §7.1, §7.2, §9](https://www.rfc-editor.org/rfc/rfc9352.html#section-7.1): IS-IS SRv6 Locator TLV 27, End SID sub-TLV 5, SID Structure sub-sub-TLV 1; remote SIDs are not installed
- [FRRouting 10.4 Zebra SRv6 uSID Documentation](https://docs.frrouting.org/en/latest/zebra.html#segment-routing-ipv6): `format usid-f3216` and `behavior usid`
- [FRR 10.4 source, `isisd/isis_srv6.c`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_srv6.c): SID Structure lengths copied from the locator
- [FRRouting 10.4 GIB and LIB defaults, `zebra/zebra_srv6.h`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_srv6.h): `usid-f3216` Local ID Block starts at `0xE000`
- [ip-route(8)](https://github.com/iproute2/iproute2/blob/main/man/man8/ip-route.8.in): `seg6local action End flavors next-csid lblen nflen` and their defaults; `encap seg6 mode encap.red`
- Live output from this lab (FRR 10.4.1, Linux 6.8): `show isis database detail r2.00-00` on `r1` before and after Task 1, `ip -6 route` on `r1` and `r2`, and captures of one echo on `r1`, `r2`, `r3` and `r5` with a temporary `encap.red` route on `r1`
- [RFC 9800 §6.1, §8](https://www.rfc-editor.org/rfc/rfc9800.html#section-6.1): when a SID structure is valid for compression; signaling the structure is required, and the lengths must match the SID
- [RFC 8986 §4.1.1, §4.16.3](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.1.1): upper-layer processing at an End SID, and the Ultimate Segment Decapsulation flavor
- [draft-filsfils-spring-net-pgm-extension-srv6-usid-00](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-00.txt), July 2019, editors Filsfils and Camarillo (Cisco): the first micro-SID draft (Introduction; the fold in F3216 uSID carriers and shift-and-forward); [version 16](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-16.txt) §4.1.1: uN as End with NEXT-C-SID plus two more flavors
- [Linux v6.8 source, net/ipv6/seg6_local.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c): the shift uses the configured lengths; End without an SRH drops
- [Linux commit 848f3c0d4769](https://github.com/torvalds/linux/commit/848f3c0d47694924536e2894cb349613201321c6), Andrea Mayer, September 2022: NEXT-C-SID for End, byte-aligned lengths, defaults 32 and 16
- [FRR 10.4.1 source, isisd/isis_zebra.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_zebra.c) and [commit f7a095e53](https://github.com/FRRouting/frr/commit/f7a095e53): the shift length of combined uA SIDs, and its later fix
- [RFC 9800](https://www.rfc-editor.org/rfc/rfc9800.html): Compressed SRv6 Segment List Encoding, June 2025 (Introduction)
