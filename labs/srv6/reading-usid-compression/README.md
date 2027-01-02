# SRv6 micro-SIDs (uSID) and NEXT-C-SID compression

## Introduction

**What this lesson covers.** Classic Segment Routing over IPv6 (SRv6) removes Multiprotocol Label Switching (MPLS) state from the core. But it charges a steep tax on every packet: each Segment Identifier (SID) is a full 128-bit Internet Protocol version 6 (IPv6) address. This lesson explains three things:

- why that 16-byte-per-hop overhead hurts real networks;
- how Request for Comments (RFC) 9800 packs six instructions, as micro-SIDs (uSIDs), into a single IPv6 address;
- how routers then run shift-and-forward without a Segment Routing Header (SRH).

**Where it came from.** `srv6-primer` tells SRv6's own story. Compression has one of its own: rival
drafts from 2019 and 2020, a design team that compared four proposals, and one standard, RFC 9800
of June 2025. "How one compression scheme was chosen", at the end of the first section, tells it and
steps through it.

**Where this lesson fits.** It is the last reading in the SRv6 module, after the `srv6-l3vpn-*`
labs. The `srv6-usid-*` labs that follow build what it describes: `srv6-usid-f3216-locator` the
micro-SID locators, `srv6-usid-udt6-decap` a decapsulation micro-SID, and
`srv6-usid-shift-and-forward` the traffic that uses them.

## Before you start

- The SRv6 primer and the reading on SIDs and the Segment Routing Header: locator and function, the End behavior, Segments Left, and encapsulation with and without that header.
- Longest-prefix matching in IPv6: when two routes cover an address, the longer prefix wins. Most of this lesson rests on it.
- Hexadecimal and bit counting: four hexadecimal digits are 16 bits.

## The cost of 128-bit SIDs

Compare the header bytes added to a customer packet across three forwarding planes for a Traffic Engineering (TE) path with *N* hops:

| Path depth | MPLS (4 bytes (B) per label) | Classic SRv6 (`H.Encaps`, 40 B + 8 B SRH + 16 B/SID) | Format 32-bit Block / 16-bit uSID (F3216) (`H.Encaps.Red`, 1 carrier ≤ 6 uSIDs) |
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
2. **Hardware parser limits:** forwarding chips, Application-Specific Integrated Circuits (ASICs), read only a limited number of bytes from the start of each packet. They use those bytes to hash flows for Equal-Cost Multi-Path (ECMP) routing and to match Access Control Lists (ACLs). How many bytes depends on the chip and vendor.
   - If a long SRH pushes the inner TCP or User Datagram Protocol (UDP) ports beyond that depth, load balancing and port-based filters stop working for those packets.
   - RFC 8754 itself allows for transit nodes "incapable of computing a 5-tuple beyond the SRH", the 5-tuple being the addresses, the protocol and the ports ([§5.5](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.5)).

Why pay 16 bytes per instruction in the first place? Because a SID that is a complete IPv6 address needs no help from the routers in between. They see an ordinary destination and forward it by its longest matching prefix, without knowing it's an instruction ([RFC 9602 §3](https://www.rfc-editor.org/rfc/rfc9602.html#section-3)).

MPLS labels are far smaller, but every router on the way has to understand them. Any compression scheme worth having must shrink the list *without* losing that property. Keep this in mind, because it explains most of the design below.

The load-sharing half of the parser problem has a second remedy. When traffic enters the segment routing domain, the router that adds the outer header must set its Flow Label from the inner packet, and the routers in the middle must use that label when they hash ([RFC 8754 §5.5](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.5)). Then nobody needs to dig for the ports.

If a core router ignores the label, the same section warns, it would likely send everything between two edge routers down one link. A port-based access list has no such shortcut: it needs the ports themselves.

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

The standards makers knew this cost. The Internet Engineering Task Force (IETF) working group for segment routing observed that some uses, such as strict-path traffic engineering, need long SRv6 SID lists. It formed a design team to set requirements for compressing them and to compare the proposals. The team's analysis covered four rival proposals. On header size its verdict was that all four met the requirement, and the differences between them were negligible.

That comparison was only partly about bytes. The team also asked what each proposal would cost the routers and the standards. The compressed-SID proposal parsed the fewest headers overall, and it was the one that needed no updates to the existing SRv6 standards. One of the rivals, the Compact Routing Header (CRH), carries short numbers that each router looks up in its own table. The team's summary was that this moves per-segment state from the packet into the forwarding table ([analysis draft §2.3](https://datatracker.ietf.org/doc/html/draft-ietf-spring-compression-analysis)).

The standard is RFC 9800 of June 2025. It has two flavors, and each began as a proposal of its own. The NEXT Compressed SID (NEXT-C-SID) flavor, which this lesson teaches, grew out of the micro-SID (uSID) draft. The REPLACE Compressed SID (REPLACE-C-SID) flavor grew out of a design that called its short values G-SIDs. The story of how the two were merged follows.

**The design team.** The requirements draft's authors came from two Chinese operators and five vendors. The team's analysis of the four proposals is dated April 2023.

**The merger.** One of the four proposals was already a merger. A May 2020 draft, edited by Weiqiang Cheng of China Mobile and Francois Clad of Cisco, combined two earlier drafts. In one, a compressed SID was called a micro-SID (uSID); it became the NEXT Compressed SID (NEXT-C-SID) flavor this lesson teaches. In the other it was called a G-SID; it became the REPLACE Compressed SID (REPLACE-C-SID) flavor.

The two parents show two groups of engineers attacking the same waste from different ends:

- **Micro-SID, July 2019.** Clarence Filsfils and Pablo Camarillo of Cisco edited the first draft, with co-authors from operators such as Alibaba, Bell Canada, Deutsche Telekom, LinkedIn and SoftBank. Its pitch to hardware builders was that forwarding chips already know how to shift, and that no extra mapping table has to be looked up ([first uSID draft §6](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-00.txt)). The block in its examples was 16 bits, so a carrier held seven uSIDs.
- **Generalized SRv6, May 2020.** Weiqiang Cheng of China Mobile led a draft with authors from companies including Huawei, Cisco, China Telecom and Broadcom. It kept the SRH as the place for the list, and packed four 32-bit G-SIDs into each 16-byte entry ([G-SRv6 draft §3](https://www.ietf.org/archive/id/draft-cl-spring-generalized-srv6-for-cmpr-00.txt)).

The merged draft is dated one day after the G-SRv6 one. It also had a third flavor that combined both tricks. Its own text said this gave the smallest header, but was more complex ([merged draft §4](https://www.ietf.org/archive/id/draft-filsfilscheng-spring-srv6-srh-comp-sl-enc-00.txt)). RFC 9800 has only the two.

The flavors were tested together early. In November 2020 China Mobile ran paths through Huawei and Cisco routers, including one path that used REPLACE-C-SID on the first routers and NEXT-C-SID on the later ones ([July 2024 working group draft §10.14](https://www.ietf.org/archive/id/draft-ietf-spring-srv6-srh-compression-18.txt)).

RFC 9800, of June 2025, keeps the same two editors as the merged draft.

```show
title: "From long SID lists to RFC 9800"
text: Step through the problem the working group saw on paths like this one, the rival fixes, and the standard that came out.
simplifies: "The path and byte counts are the ones in the lesson's first table; the documents are the ones named in this lesson. The four proposals had many revisions, and the working group's discussion is left out."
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
  - caption: "May 2020: the uSID and G-SID drafts are merged into one proposal, edited by Cheng and Clad. Its flavors include NEXT-C-SID and REPLACE-C-SID, the two that RFC 9800 keeps."
    tables: {"Compressing SRv6 SID lists": {set: [["merger", "filsfilscheng draft", "uSID + G-SID"]]}}
  - caption: "April 2023: the working group's design team compares four proposals. All reduce the header enough, and the differences between them are negligible (analysis draft)."
    tables: {"Compressing SRv6 SID lists": {set: [["comparison", "analysis draft", "4 proposals, all meet it"]]}}
  - caption: "In the end, June 2025: RFC 9800, with the merged draft's editors, standardizes both flavors. With uSIDs the same path is one 40-byte outer header and no SRH."
    send:
      - {path: [h1, r1, r2, r3, r5], label: "dst fc00:0:2:3:5:fe06::", color: "#2b8a3e"}
    ports: {r1:r2: {text: 40 B added, tone: ok}}
    tables: {"Compressing SRv6 SID lists": {set: [["standard", "RFC 9800", "both flavors standardized"]]}}
```

The decision you'll see in the rest of this lesson is the uSID one: **write the domain's shared Locator Block once, and pack several short instructions behind it in a single 128-bit address that each router shifts along.**

A note on spelling: the published RFC writes CSID and NEXT-CSID, without the inner hyphen. The early drafts wrote C-SID, and these lessons do too. The meaning is the same.

## Packing six instructions into one address: F3216

RFC 9800 (**Compressed SRv6 Segment List Encoding**) removes the repetition. It packs several short **Compressed SIDs (C-SIDs)** into one standard 128-bit IPv6 address called a **container**. A C-SID is just the Node and Function bits of a normal SID, with the shared Block left off. The names differ by source, and you will meet all of them. The table lists them for the RFC, for Linux and the Internet Engineering Task Force (IETF) drafts, and for FRRouting (FRR):

| RFC 9800 | Linux and the IETF drafts | FRR |
|---|---|---|
| `CSID` | C-SID | micro-SID, uSID |
| `CSID` container | container | uSID carrier |
| `NEXT-CSID` flavor | `next-csid` flavor | `uN`, `behavior usid` |
| `REPLACE-CSID` flavor | REPLACE Compressed SID (REPLACE-C-SID) | not offered by Linux's `ip route` flavors or FRR 10.4 |

The layout these labs use is **Format 32-bit Block / 16-bit uSID (F3216)**:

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

The 32-bit Locator Block (`fc00:0000`) appears **once**, leaving 96 bits for **six** 16-bit uSID slots.

RFC 9800 §4.1 gives the general rule: a container holds K = floor((128 − block length) / C-SID length) C-SIDs. Here that is (128 − 32) / 16 = 6. The same section makes this pair of sizes mandatory. Every implementation of the NEXT Compressed SID (NEXT-C-SID) flavor MUST support a 32-bit block with 16-bit C-SIDs, so F3216 is the one size every implementation handles.

**Who decides the sizes?** The operator does, within limits, and each size is a trade:

- **A shorter C-SID** fits more instructions into an address, but there are fewer numbers to hand out. Sixteen bits give 65,536 values for the whole block. RFC 9800 puts it plainly: longer C-SIDs suit networks that need many numbers, and shorter ones compress better ([RFC 9800 §9.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-9.1)).
- **A shorter block** leaves more slots, but it asks for a bigger piece of address space. A 32-bit block means dedicating a whole /32. RFC 9800's own NEXT-C-SID examples use a 48-bit block, which leaves five slots instead of six ([RFC 9800 §4.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.1)).
- **Mixed sizes** are allowed, but RFC 9800 advises one block length and one C-SID length throughout a routing domain, because a mixture can compress less well.

F3216 is a nickname, not an RFC term. The RFC only gives the two lengths, 32 and 16, that every NEXT-C-SID implementation has to support. It doesn't say why those two were picked.

Take the four-instruction program "go to `r2`, then `r3`, then `r5`, then decapsulate into table `main`". In standard IPv6 notation it is one ordinary IPv6 address: **`fc00:0:2:3:5:fe06::`**. The unused slots are zero, and RFC 9800 §5 reserves C-SID value 0 to mean "end of container".

Notice that the uSIDs read left to right, in the order they'll be used. An SRH lists its segments backwards, last one first. RFC 9800 explains the difference: C-SIDs go in forward order so that ordinary longest-prefix matching works on the container ([RFC 9800 §4.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.1)). The active uSID must sit right behind the block, because that's where a router's prefix match looks.

The entire program fits inside one 128-bit address. So the headend, the router or host that adds the outer header, uses **reduced encapsulation (`H.Encaps.Red`, RFC 8986 §5.2)** and transmits **no SRH at all**. The packet gets just a 40-byte outer IPv6 header (`Next Header = 41` for IPv6 or `4` for IPv4) wrapped around the inner packet.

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

### Is this still an IPv6 address?

On the wire, yes. Every router that isn't named in the program treats a carrier as a destination and nothing else. But it breaks the usual rules for what an address *means*, and the IETF had to say so.

IPv6's addressing rules expect an address to identify an interface, with a 64-bit interface part at the end. A carrier identifies no interface, and its last bits are a to-do list. RFC 9602 admits that SIDs don't comply with those rules, and explains why that does no harm. SIDs aren't meant to be put on an end host's interface, and in the middle of the network the address is only used to forward, never to deliver ([RFC 9602 §3](https://www.rfc-editor.org/rfc/rfc9602.html#section-3)). Compression changes nothing for those middle routers, because the shift never touches the block at the front and only happens on routers that know about SIDs ([RFC 9602 §4](https://www.rfc-editor.org/rfc/rfc9602.html#section-4)).

That leaves the question of *which* addresses to use. RFC 9602 set aside a range for SIDs, the one starting with 5f00, and says why: it's useful to have space that openly signals that normal addressing rules don't apply, so that border filters are simpler and a mistake fails closed ([RFC 9602 §5](https://www.rfc-editor.org/rfc/rfc9602.html#section-5)). Using it is optional. RFC 9800 works with a block from that range or from the operator's own global space ([RFC 9800 §9.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-9.1)).

<details class="deeper"><summary>Going deeper: the block these labs use, and why a real network should choose with care</summary>

These labs, FRR's documentation examples and the first uSID draft all draw their blocks from the range starting with fc00. That range belongs to the Unique Local Addresses (ULA), IPv6's private space. It has a catch. ULA is split in two halves by one bit. The half starting with fd is for prefixes you assign yourself, using 40 random bits. The half starting with fc has that bit set to 0, which RFC 4193 left for some later definition ([RFC 4193 §3.1](https://www.rfc-editor.org/rfc/rfc4193.html#section-3.1)). It's fine for a lab. In a real network it's one more reason to use your own global space or the SRv6 range.

The SRv6 range has rules of its own. The registry marks it as forwardable but not globally reachable, so it isn't meant to work across the public Internet. RFC 9602 also says that, at the time of writing, the public Domain Name System (DNS) should not refer to addresses in it ([RFC 9602 §5 and §6](https://www.rfc-editor.org/rfc/rfc9602.html#section-6)).

A block costs more than its first use suggests. All C-SIDs in one container share one block, so two domains with two blocks need two containers, or the border behaviors described near the end of this lesson.

</details>

## Shift-and-forward: the NEXT-C-SID algorithm (RFC 9800 §4.1)

RFC 9800 standardizes two compression flavors:

- **NEXT-C-SID (uSID):** every container is a complete SID: the block, the active C-SID, then the rest of the program as the SID's **argument**. Each router consumes its own 16-bit uSID from Slot 1, called the active uSID, moves the remaining 80 bits left by 16 bits, and zero-fills Slot 6. It needs **no SRH** for up to six uSIDs. It is the flavor the Linux kernel (`flavors next-csid`) and FRR implement.
- **REPLACE Compressed SID (REPLACE-C-SID):** only the first SID is a complete address. The following C-SIDs are packed into SRH entries without the block. The destination address's argument holds the index of the current C-SID in its entry. Each router counts that index down and copies the C-SID it now points at into the destination address, in place of its own. A single SID needs no SRH, but a path of two or more C-SIDs does. RFC 9800 defines it for 16-bit and 32-bit C-SIDs, and an implementation must support the 32-bit size ([RFC 9800 §4.2](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.2)).

So the two flavors make opposite choices about where the list lives:

| | NEXT-C-SID | REPLACE-C-SID |
|---|---|---|
| The rest of the list is | in the destination address | in the SRH |
| What the argument holds | the next C-SIDs themselves | a small counter |
| Block repeated | once per container | once for the whole sequence |
| Size every implementation must support | 32-bit block, 16-bit C-SID | 32-bit C-SID |

Why keep both? The RFC's answer is that networks differ. Each flavor fits a different kind of environment, and having two lets the encoding adapt to a range of needs ([RFC 9800 §9.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-9.1)). They can even meet in one segment list. But the RFC advises against mixing them inside one routing domain or block, because their recommended lengths and numbering differ.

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

1. **Why `uN` is a `/48` route, not a `/128`:** in classic SRv6, `r2`'s local `End` SID is an exact `/128` (`fc00:0:2::/128`). In uSID, the bottom 80 bits of an arriving packet carry the *remaining* uSIDs (`:3:5:fe06::`), which vary from packet to packet. Only a `/48` local route (`fc00:0:2::/48`) matches every carrier whose Slot 1 is `0002`. RFC 9800 §5.3 gives the recommendation: install the SID's Forwarding Information Base (FIB) entry with prefix length block + node + function, so that any argument value matches. RFC 9800 §4.1 adds that the node MUST accept any argument value.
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

**The Linux version does the steps in another order.** In the [kernel source (version 6.8)](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c), the shift function moves the bits and hands the packet to the ordinary forwarding path. That path checks and decrements the Hop Limit. So the packet is dropped at the same router as in the RFC's version. But the copy inside the ICMPv6 error should already show the *shifted* address. We read this in the source and haven't captured it.

**Pinging a uSID.** RFC 9800 §9.3 notes that an ordinary `ping` to a NEXT-C-SID SID works if the argument is zero: the destination `fc00:0:2::` tells `r2` it is the final destination. The router must also be willing to answer. RFC 8986 leaves that to local configuration, and names pinging a SID as a reason to allow it ([RFC 8986 §4.1.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.1.1)). Linux 6.8 looks stricter in the source: with a zero argument it goes straight to the SRH, and with no SRH it drops the packet. So on these labs, don't read an unanswered ping to a uSID as a broken uSID.

**Checksums.** Checksums of TCP, UDP or ICMPv6 inside a compressed path are computed with the *final* destination address, the one the last router will see (RFC 9800 §6.5). TCP, UDP and ICMPv6 checksums cover the destination address as well as the data ([RFC 8200 §8.1](https://www.rfc-editor.org/rfc/rfc8200.html#section-8.1)). If the sender used the address it writes in the packet, the sum would be wrong as soon as the first router shifted it. The rule holds with or without an SRH.

This matters only when the sender's own TCP, UDP or ICMPv6 sits directly behind the compressed address. In the labs it doesn't: the inner packet has its own addresses, which nobody rewrites. A device in the middle that checks sums can still be fooled. An earlier draft of the RFC reported packet sniffers and one software router that did so, and warned of dropped packets ([July 2024 draft §9.3](https://www.ietf.org/archive/id/draft-ietf-spring-srv6-srh-compression-18.txt)).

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
- **`fc00:0:5:fe06::/64`** — `r5`'s **`uDT6`** decapsulation route (the micro-SID form of End.DT6: Decapsulation and Table lookup, here for IPv6).

By standard IPv6 LPM, `/64` beats `/48`. So `r5` does not shift `fe06` into Slot 1, which would produce `fc00:0:fe06::` and drop.

Instead it executes `uDT6`. It strips the 40-byte outer IPv6 header and looks up the inner IPv6 destination in the target Virtual Routing and Forwarding (VRF) or `main` table.

RFC 9800 §5.3 describes this kind of route for NEXT-C-SID SIDs. FRR's `uDT6` static SID uses the same idea. A uSID program can end with "go to node 5, then run *its* local function `fe06`": two C-SIDs, one global and one local.

A node may, but doesn't have to, install a combined **Global + Local** entry that matches both in one lookup, here `fc00:0:5:fe06::/64` (block 32 + node 16 + function 16). Without it, `r5` would need two steps: shift, then look up `fc00:0:fe06::`.

**Two kinds of uSID value.** A **global** C-SID means the same thing on every router in the block: `0005` is always `r5`. A **local** C-SID means something only on the router that just consumed the previous uSID. `fe06` is `r5`'s decapsulation function, and another router may use `fe06` for something else (RFC 9800 §5.1–§5.2).

RFC 9800 §5 lets a deployment split the 16-bit space into a **Global ID Block (GIB)** and a **Local ID Block (LIB)**, so the two kinds never collide. For NEXT-C-SID, §9.2 recommends the GIB for `End` (node) SIDs and the LIB for everything else: adjacencies (`End.X`), VPN decapsulation (`End.DT4/6/46`), cross-connects. The RFC doesn't fix the boundaries. It calls the split a local decision and gives no hexadecimal ranges at all.

Why split at all, when it means two pools to manage? Because the two kinds of number run out in different ways.

The global pool is shared by every router under the block, so each number used anywhere is gone for everyone. The local pool exists again on every router: r2 and r5 can both use all of it. So the RFC saves the scarce pool for nodes, and sends services, links and cross-connects, which can be numerous, to the local one ([RFC 9800 §9.2](https://www.rfc-editor.org/rfc/rfc9800.html#section-9.2)). The shorter the C-SID, the more this helps ([RFC 9800 §5](https://www.rfc-editor.org/rfc/rfc9800.html#section-5)).

The familiar boundary, where local values begin with the digit E or F, comes from the uSID draft. There it was only an illustration. The draft worked out that it leaves about 57,000 global uSIDs for the domain and about 8,000 local ones for each router ([uSID draft §3.1.3](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-16.txt)). FRR starts its local block at the same place. Its `usid-f3216` format sets these defaults (`zebra/zebra_srv6.h`):

| Range | FRR name | Used for |
|---|---|---|
| `0x0001–0xDFFF` | GIB | node `uN` IDs, one per router (`0001`–`0005` here): up to 57,343 nodes |
| `0xE000–0xFDFF` | LIB, dynamic part | SIDs FRR daemons allocate on their own: IS-IS `uA` adjacencies, Border Gateway Protocol (BGP) `uDT4`/`uDT6`/`uDT46` |
| `0xFE00–0xFEFF` | Explicit LIB | SIDs an operator configures by value, such as `fe06` |
| `0xFFF0–0xFFF7` | Wide LIB (W-LIB) | functions that need more than 16 bits |

FRR lets an operator move these boundaries under `segment-routing` → `srv6` → `formats` → `format usid-f3216` → `compressed usid`.

Two things in that table are easy to misread:

- **The global range is implied, not enforced.** FRR has settings for the local, explicit and wide blocks, and none for the global one. It is simply what's left below the local block. In the [10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srv6_vty.c), configuring a locator checks the prefix length against the format, and we found no check on the node number itself. So nothing we found stops someone from numbering a router fe06. Your numbering plan has to.
- **The dynamic range can run out.** It holds 7,680 values. When it's used up, the source logs "SRv6 Dynamic LIB is depleted" and refuses the next request. The explicit range holds 256, and Zebra refuses a static SID outside the explicit ranges.

A wide function is an escape hatch in FRR's format: when the 16-bit value falls in the wide block, the source reads the next 16 bits as part of the function too. RFC 9800 doesn't define a wide block.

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
question: "In FRR's default ranges, why are node uSIDs taken from 0x0001–0xDFFF and local functions like fe06 from 0xE000 and up?"
choices:
  - text: "So a local function can never be mistaken for another router's node ID inside the same block"
    correct: true
    why: "If fe06 were also a node ID, fc00:0:fe06::/48 would be routable and a mistake would quietly send traffic to that router."
  - text: "Because local functions need more bits"
    why: "Both are 16-bit uSIDs; the split is about which values mean what."
  - text: "Because hardware can only parse values below 0xE000"
    why: "Any 16-bit value parses; the ranges avoid collisions. RFC 9800 names no ranges, so these are FRR's defaults, which follow the uSID draft's illustration."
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
title: "Example: the SRv6 SID Structure sub-sub-TLV for a SID like r5's uDT6, fc00:0:5:fe06::"
note: "Layout from RFC 9352 §9; lengths per RFC 9800 §8 for a combined global and local SID. The labs' FRR 10.4.1 doesn't send this: its IS-IS advertises only its End and End.X SIDs, with argument length 0."
fields:
  - {name: Type, bits: 8, value: 1}
  - {name: Length, bits: 8, value: 4, about: "Four one-byte lengths follow"}
  - {name: LB Length, bits: 8, value: 32, highlight: true, about: "Locator Block: fc00:0000"}
  - {name: LN Length, bits: 8, value: 16, highlight: true, about: "Locator Node: 0005, r5's global C-SID"}
  - {name: Fun. Length, bits: 8, value: 16, highlight: true, about: "Function: fe06, r5's local C-SID"}
  - {name: Arg. Length, bits: 8, value: 64, about: "128 − 32 − 16 − 16: room for the rest of the program"}
```

By the RFC's rules, r5's plain `uN` SID, `fc00:0:5::`, should be advertised with lengths 32, 16, 0 and 80. A combined
Global + Local SID, such as the `uDT6` above, is advertised this way: the global C-SID as its node,
the local C-SID as its function, and an argument of 128 minus the rest. The argument bits
themselves are always advertised as 0 (RFC 9800 §8).

Before compressing, the headend checks each structure. The block and the node-plus-function
lengths must be non-zero, and the argument length must equal 128 minus the other three. A SID that fails is treated as unknown and simply isn't compressed
(RFC 9800 §6.1).

Why so strict about four small numbers? Think of the headend as someone cutting words out of a page with scissors. If it's told the wrong place to cut, it doesn't get a shorter sentence. It gets a different one. The RFC warns that a list compressed against its rules may be dropped or misrouted ([RFC 9800 §6.2](https://www.rfc-editor.org/rfc/rfc9800.html#section-6.2)), so a SID with doubtful lengths is carried whole, at 16 bytes, rather than guessed at.

**FRR 10.4.1 doesn't meet that test.** It [copies the four lengths](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_srv6.c) from the locator's configuration, and the argument length is always 0 there. So the micro-node SID in these labs goes out as 32, 16, 16 and 0, as the locator lab shows. The RFC needs the last number to be 128 minus the rest. A headend that applied the check to the letter would call the structure unknown and leave the SID uncompressed. The labs don't trip over this, because h1's carrier is typed in by hand and no router compresses a list.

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

The two pieces are advertised together for a routing reason. A local C-SID on its own isn't reachable: no other router has a route to it. IS-IS also insists that a SID sits inside a locator from the same router. Joining it to the node's global C-SID solves both ([RFC 9800 §8](https://www.rfc-editor.org/rfc/rfc9800.html#section-8)).

```show
title: "uA at r2: shift once, leave on a chosen link"
text: "Step through the carrier fc00:0:2:e001:5:fe06:: crossing r2, whose shortest path to r5 is via r4, not r3."
simplifies: "A stage of its own, not the lesson's lab topology: here r2 also links to r4, and its shortest path to r5 runs via r4. The uA's local C-SID e001 is an example value. This is the RFC's behavior; by its source, FRR 10.4.1 shifts only 16 bits here (see the fold below)."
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

<details class="deeper"><summary>Going deeper: the uA routes FRR 10.4.1 installs shift only 16 bits</summary>

The walk above follows the RFC. The FRR version in these labs does something else. In the [10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_zebra.c), IS-IS installs a uA as a /64 route, but tells the kernel that the C-SID is only 16 bits long. You can see it in the route listing of the uDT6 lab, where the uA routes print a length of 16.

The kernel shifts by the length it was given, whatever the route's prefix is. So a carrier holding node 0002 and link e001 would lose only 0002. The packet would leave on the right link, but with e001 in the active slot, and the neighbor has no route for that value. That's our reading of the two sources. The uSID labs don't send traffic through a uA, and we haven't run it.

FRR's developers fixed this on the 10.4 branch in September 2026, quoting RFC 9800's definition of the C-SID length: node plus function. The change takes the length from 16 to 32 ([FRR commit f7a095e53](https://github.com/FRRouting/frr/commit/f7a095e53)). It's a good example of why the lengths matter: every address and every prefix was right, and one number in the shift was not.

</details>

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
cover both domains. The aim is efficiency: without them, each domain needs its own container. The cost
is one more thing to know. The headend has to learn which new block a border SID will write, and the RFC
leaves how to configuration or a controller ([RFC 9800 §7.2](https://www.rfc-editor.org/rfc/rfc9800.html#section-7.2)).

</details>

## What is the RFC's, and what is FRR's or Linux's

When you move between vendors, or read a capture from someone else's network, it helps to know which of these details are the standard's and which are one implementation's habit. The RFC leaves a surprising amount open.

| Detail | Who decided it |
|---|---|
| Value 0 ends a container | RFC 9800 §5 |
| 32-bit block with 16-bit C-SID must work | RFC 9800 §4.1; other sizes are optional |
| Any argument value must be accepted | RFC 9800 §4.1 |
| Global and local pools | RFC 9800 §5 allows them; it names no ranges |
| Local values from 0xE000, explicit from 0xFE00, wide from 0xFFF0 | FRR's defaults |
| The names uN and uA | the uSID draft, used by FRR |
| Combined /64 entry for node plus function | RFC 9800 §5.3 allows it; FRR installs it |
| Argument length 0 in the SID structure | FRR 10.4.1; not what RFC 9800 §6.1 requires |
| C-SID and block lengths in whole bytes only | Linux |
| 32 and 16 when no lengths are given | Linux's defaults |
| No SRH for a single carrier | RFC 8986 §5.2 allows it; Linux's reduced mode does it |

Even the behavior codes have two sources. The plain micro-node code, 43, belongs to RFC 9800. The uDT6 code, 62, is registered with the Internet Assigned Numbers Authority (IANA) against the uSID draft instead ([IANA registry](https://www.iana.org/assignments/segment-routing/segment-routing.xhtml)). RFC 9800 defines no separate decapsulation behavior with the NEXT-CSID flavor. It lets the last CSID in a sequence be bound to any ordinary SRv6 behavior, so an ordinary decapsulation SID can end a container ([RFC 9800 §4.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.1)). The RFC doesn't say why uDT6 was left out.

<details class="deeper"><summary>Going deeper: Linux came to this early</summary>

Linux came to this early. Andrea Mayer's patch for the shift in the End behavior is dated September 2022, almost three years before the RFC, and names the same 32 and 16 as defaults ([kernel commit](https://github.com/torvalds/linux/commit/848f3c0d47694924536e2894cb349613201321c6)). The version for End.X followed in August 2023 ([kernel commit](https://github.com/torvalds/linux/commit/7458575a07f1c6768e46b8eac6e09a358804c9f6)).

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
- **Shift lengths that don't match the numbering plan:** the router cuts in the wrong place and builds an address nobody planned. The route's prefix still looks right, so compare the two lengths printed on the route itself (r2's are 32 and 16) with the plan.
- **Blind perimeter firewalls:** a single-carrier uSID packet sent with `H.Encaps.Red` carries **no SRH**. Its outer Next Header is `41` or `4`, not `43` (RFC 8986 §5.2).
  - The risk: border filters that only block IPv6 Routing Header Type 4 let external attackers inject arbitrary 6-hop uSID paths into your core.
  - The defense that works is already required by RFC 8754 §5.1. Every external interface of the segment routing (SR) domain drops any packet whose destination is inside the domain's SID block (`fc00:0::/32` in these labs).
  - RFC 9602 reserves `5f00::/16` as a block for SRv6 SIDs, partly to make that filter easy to write.

The history behind that last point is worth knowing. IPv6's first Routing Header, Type 0, let a sender list waypoints freely. It was deprecated in December 2007 after a demonstration in which packets bounced between two routers and multiplied the traffic 88 times ([RFC 5095 §1](https://www.rfc-editor.org/rfc/rfc5095.html#section-1)). It would be natural to conclude "block all routing headers". The document says not to, because it would stop any future use of them ([RFC 5095 §4.2](https://www.rfc-editor.org/rfc/rfc5095.html#section-4.2)).

SRv6 took the other way: only trusted routers may use the SIDs, and the border enforces it. RFC 8754 says that failing to filter exposes the domain to the very attacks described for Type 0 ([RFC 8754 §5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1)). Compression doesn't change the threat. RFC 9800 states that a compressed list can only express paths an uncompressed one could ([RFC 9800 §11](https://www.rfc-editor.org/rfc/rfc9800.html#section-11)). What it changes is the evidence, since there may be no routing header left to look for.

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

## Summary

- A classic SID costs 16 bytes, and most of it repeats: the same block at the front and zeros at the back.
- A long segment list shrinks the room left for the customer's packet, and it can push the inner ports out of reach of a forwarding chip.
- F3216 writes a 32-bit block once and puts up to six 16-bit uSIDs behind it, so a whole path fits in one destination address with no SRH.
- Under NEXT-C-SID each router named in the program removes its own uSID and shifts the rest left by 16 bits. Routers that aren't named just forward by longest-prefix match.
- A uN is a /48 route because the bits behind the active uSID differ from packet to packet. A /64 local function on the same router wins over it by longest match.
- Global uSIDs mean the same router everywhere in the block. Local ones mean something only on the router that just consumed the previous uSID.
- A path of more than six uSIDs needs a second carrier in an SRH, and the router that finds only zeros behind its uSID copies it into the destination address.
- With a single carrier there may be no routing header to look for, so the border must filter the whole SID block.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Compressed SID (C-SID), micro-SID (uSID) | the node and function bits of a SID, with the shared block left off | Packing six instructions into one address: F3216 |
| Container, carrier | one 128-bit address that holds the block and several C-SIDs | Packing six instructions into one address: F3216 |
| F3216 | the layout with a 32-bit block and 16-bit uSIDs, six per address | Packing six instructions into one address: F3216 |
| NEXT-C-SID | the flavor in which the rest of the list travels in the destination address and is shifted | Shift-and-forward: the NEXT-C-SID algorithm (RFC 9800 §4.1) |
| REPLACE-C-SID | the flavor in which the rest of the list stays in the SRH and a counter picks the next entry | Shift-and-forward: the NEXT-C-SID algorithm (RFC 9800 §4.1) |
| uN | the micro-node SID: shift, then forward by an ordinary lookup | Shift-and-forward: the NEXT-C-SID algorithm (RFC 9800 §4.1) |
| uDT6 | the micro-SID form of End.DT6: remove the outer header and look up the inner IPv6 packet | How /64 local functions beat /48 uN, and Global vs Local ID Blocks |
| Global ID Block (GIB) | the values that mean the same thing on every router in the block | How /64 local functions beat /48 uN, and Global vs Local ID Blocks |
| Local ID Block (LIB) | the values that each router can use for its own functions | How /64 local functions beat /48 uN, and Global vs Local ID Blocks |
| End of container | C-SID value 0: nothing is left to shift in this address | Paths longer than six uSIDs: multi-carrier chaining |
| SID structure | the advertised lengths of block, node, function and argument, which a headend needs to compress | How the headend knows the sizes: the SID structure |
| uA | the micro-adjacency SID: shift, then send to one specific neighbor | uA: a micro-SID for one link |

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
- [RFC 9800 §1–§4.1.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.1): CSID terms, NEXT-CSID container layout, K = floor((128 − LBL)/LNFL), the mandatory 32-bit block with 16-bit CSIDs, the End with NEXT-CSID pseudocode (N01–N09)
- [RFC 9800 §4.1.2](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.1.2): End.X with NEXT-CSID (uA): line N08 replaced by transmission via the adjacency
- [RFC 9800 §4.2](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.2): REPLACE-CSID flavor
- [RFC 9800 §5–§5.3](https://www.rfc-editor.org/rfc/rfc9800.html#section-5): CSID 0 reserved as end of container, GIB and LIB, recommended FIB entry length, combined Global + Local entries
- [RFC 9800 §6.5, §9.2, §9.3](https://www.rfc-editor.org/rfc/rfc9800.html#section-9.2): checksums use the final destination, GIB/LIB usage recommendations, pinging a CSID
- [RFC 8754 §2, §4.1.1, §5.1, §5.3](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1): SRH format, reduced SRH, SR domain ingress filtering, MTU considerations
- [RFC 8986 §5.1, §5.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-5.1): `H.Encaps` and `H.Encaps.Red`
- [RFC 9602](https://www.rfc-editor.org/rfc/rfc9602.html): the `5f00::/16` prefix for SRv6 SIDs
- [FRR 10.4 source, `zebra/zebra_srv6.h` and `zebra/zebra_srv6.c`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_srv6.h): `usid-f3216` defaults (LIB from `0xE000`, ELIB `0xFE00–0xFEFF`, W-LIB `0xFFF0–0xFFF7`); explicit SIDs must fall in the ELIB
- [FRRouting 10.4 Zebra documentation, SRv6](https://docs.frrouting.org/en/latest/zebra.html#segment-routing-ipv6): `format usid-f3216`, `behavior usid`, `compressed usid` and the `local-id-block` commands
- [ip-route(8)](https://github.com/iproute2/iproute2/blob/main/man/man8/ip-route.8.in): Linux `flavors next-csid` with `lblen` / `nflen`
- [RFC 9800 §6.1, §8](https://www.rfc-editor.org/rfc/rfc9800.html#section-8): SID structure validation before compression; the SID Structure is REQUIRED; argument advertised as 0; combined global and local SID advertisement
- [RFC 9352 §9](https://www.rfc-editor.org/rfc/rfc9352.html#section-9): the IS-IS SRv6 SID Structure sub-sub-TLV (LB, LN, Function and Argument lengths)
- [RFC 9800 §7, §9.4](https://www.rfc-editor.org/rfc/rfc9800.html#section-9.4): `End.LBS` and `End.XLBS` for different Locator-Blocks; finding the ultimate destination of an ICMP error's invoking packet
- [RFC 9800 §3, §6.2, §7.2, §9.1, §11](https://www.rfc-editor.org/rfc/rfc9800.html#section-9.1): what compression removes, rules for compressed lists, learning the target block, choosing flavor and lengths, unchanged security considerations
- [RFC 9602 §3–§6](https://www.rfc-editor.org/rfc/rfc9602.html#section-3): SIDs and the IPv6 addressing architecture, compressed SIDs on transit routers, reasons for and registration of the SRv6 SID range
- [RFC 4193 §3.1](https://www.rfc-editor.org/rfc/rfc4193.html#section-3.1): Unique Local Addresses, the locally assigned bit
- [RFC 8200 §8.1](https://www.rfc-editor.org/rfc/rfc8200.html#section-8.1): upper-layer checksums cover the IPv6 destination address
- [RFC 8754 §5.5](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.5): Flow Label and load balancing in a segment routing domain
- [RFC 8986 §4.1.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.1.1): upper-layer header processing at an End SID, and pinging a SID
- [RFC 5095 §1, §4.2](https://www.rfc-editor.org/rfc/rfc5095.html#section-1): deprecation of the Type 0 Routing Header, December 2007
- [draft-filsfils-spring-net-pgm-extension-srv6-usid-00](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-00.txt), July 2019, editors Filsfils and Camarillo (Cisco): the first micro-SID draft; [version 16](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-16.txt), December 2023: the illustrated global and local ranges (§3.1.3)
- [draft-cl-spring-generalized-srv6-for-cmpr-00](https://www.ietf.org/archive/id/draft-cl-spring-generalized-srv6-for-cmpr-00.txt), May 2020, Cheng and others: G-SRv6, G-SID containers
- [draft-ietf-spring-srv6-srh-compression-18](https://www.ietf.org/archive/id/draft-ietf-spring-srv6-srh-compression-18.txt), July 2024: checksum considerations (§9.3), implementation status and interoperability reports (§10)
- [IANA Segment Routing registries, SRv6 Endpoint Behaviors](https://www.iana.org/assignments/segment-routing/segment-routing.xhtml): codes 43 and 62 and their references
- [Linux v6.8 source, net/ipv6/seg6_local.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c) and [net/ipv6/ip6_output.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/ip6_output.c): the shift, the zero-argument case, byte-aligned lengths and defaults, the Hop Limit check when forwarding
- Linux commits [848f3c0d4769](https://github.com/torvalds/linux/commit/848f3c0d47694924536e2894cb349613201321c6) (End, September 2022) and [7458575a07f1](https://github.com/torvalds/linux/commit/7458575a07f1c6768e46b8eac6e09a358804c9f6) (End.X, August 2023), Andrea Mayer: NEXT-C-SID support
- [FRR 10.4.1 source, isisd/isis_srv6.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_srv6.c), [isisd/isis_zebra.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_zebra.c) and [zebra/zebra_srv6_vty.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srv6_vty.c): SID structure lengths, the uA shift length, locator checks; [commit f7a095e53](https://github.com/FRRouting/frr/commit/f7a095e53): the later uA fix
