<!-- only: srl -->
# SR Linux ↔ FRR interoperability: padding, MTU, and timers
<!-- /only -->
<!-- only: frr -->
# Hello padding, MTU, and timers
<!-- /only -->

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol
that runs directly on Layer 2, below the Internet Protocol (IP); `isis-primer` tells its story. In the
previous lab, `below-ip-three-way`, two routers brought up the first adjacency of this diamond.

**The problem this lab is about.** A standard says what a router must do, but not always what every
router does. By 2004 the IS-IS that routers actually ran differed from the International
Organization for Standardization (ISO) standard, ISO/IEC 10589, in a number of ways. Request for
Comments (RFC) 3719, published in February 2004, wrote those differences down for the people
implementing, testing and deploying IS-IS. Two of them are this lab's topic: how long a router pads
its Hellos to the full frame size, and how many Hellos in a row a neighbor may miss before it gives
up ([RFC 3719 §2.2, §6](https://www.rfc-editor.org/rfc/rfc3719.html#section-6)). Both matter the
moment the two ends of a link are set up differently.

**Where this lab fits.** This is the second of four labs in the IS-IS fundamentals series. It adds a
third router to the diamond from `below-ip-three-way`, and `lsps-flooding-spf` comes next, closing
the diamond and reading the map it builds.

## Before you start

- `isis-reading-framing-adjacencies-lsps`: how Intermediate System to Intermediate System (IS-IS) is framed, Hello padding, and asymmetric holdtimes.
<!-- only: srl -->
- `isis-fundamentals-below-ip-three-way`: Network Entity Titles (NETs), point-to-point circuits, and the three-way handshake.
<!-- /only -->
<!-- only: frr -->
- `isis-fundamentals-below-ip-three-way-frr`: Network Entity Titles (NETs), point-to-point circuits, and the three-way handshake.
<!-- /only -->

## Scenario

<!-- only: srl -->
`r1` and `r3` (both Nokia Service Router Linux, SR Linux) now have a clean Level 2 IS-IS adjacency over `r1–r3`. Next you bring up `r2`, which runs FRRouting (FRR) and connects to `r1` on `r1–r2`. In this lab you solve the real interoperability trap between SR Linux and FRR: Hello padding against the port Maximum Transmission Unit (MTU). You also check that mismatched Hello timers still converge cleanly.
<!-- /only -->
<!-- only: frr -->
`r1` and `r3` now have a clean Level 2 IS-IS adjacency over `r1–r3`. Next you bring up `r2`, which connects to `r1` on `r1–r2`. All four routers run FRRouting (FRR), but the two ends of `r1–r2` were not set up the same way. `r1`'s `eth1` uses the standard 1500-byte Maximum Transmission Unit (MTU). `r2`'s `eth1` kept the container default of 9500 bytes.

In this lab you watch IS-IS Hello padding catch that mismatch, and you fix it. You also check that different Hello timers on the two ends still converge cleanly.
<!-- /only -->

| Node | Platform | Loopback | NET | Transit interfaces |
|------|----------|----------|-----|--------------------|
<!-- only: srl -->
| `r1` | SR Linux | `10.255.0.1/32` (`system0`) | `49.0001.0000.0000.0001.00` | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3 |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | `10.255.0.1/32` (`lo`) | `49.0001.0000.0000.0001.00` | `eth1` `10.0.1.0/31` → r2 (MTU 1500), `eth2` `10.0.2.0/31` → r3 |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.1.1/31` → r1 (MTU 9500), `eth2` `10.0.3.0/31` → r4 |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
In the previous lab, `isis-fundamentals-below-ip-three-way`, you saw IS-IS run directly over Layer 2 Ethernet. You met NETs, and the Request for Comments (RFC) 5303 three-way handshake carried in Type-Length-Value (TLV) block 240. (The reading lesson `isis-reading-framing-adjacencies-lsps` covers both.) This lab adds three mechanisms that matter the moment you connect routers from two different vendors.
<!-- /only -->
<!-- only: frr -->
In the previous lab, `isis-fundamentals-below-ip-three-way-frr`, you saw IS-IS run directly over Layer 2 Ethernet. You met NETs, and the Request for Comments (RFC) 5303 three-way handshake carried in Type-Length-Value (TLV) block 240. (The reading lesson `isis-reading-framing-adjacencies-lsps` covers both.) This lab adds three mechanisms that matter the moment two routers disagree about their links or their timers.
<!-- /only -->

**Hello padding as a live MTU test (TLV 8).** The MTU is the largest frame a link will carry. Open Shortest Path First (OSPF) catches an MTU mismatch by comparing a 2-byte `Interface MTU` number in its Database Description packets. IS-IS has no MTU field in its Hellos. Instead, it stuffs Hellos with zero-filled **Padding TLVs (TLV 8)** up to the full interface MTU. If the padded Hello gets through, frames that big cross the link.

When to pad depends on the standard and the vendor:

- International Organization for Standardization (ISO) standard ISO/IEC 10589 requires padding on every Local Area Network (LAN) Hello, but only on the first point-to-point Hello (§8.4.1, §8.2.3).
- RFC 3719 §6 recommends padding point-to-point Hellos until the adjacency is Up.
- FRR pads every Hello by default.

<!-- only: srl -->
Each TLV's 1-byte Length field holds at most `255` bytes. So the router appends as many 255-byte TLV 8 blocks as it needs to fill the frame. For example, padding a 52-byte Hello to `9500` bytes takes 37 Padding TLVs.
<!-- /only -->
<!-- only: frr -->
Each TLV's 1-byte Length field holds at most `255` bytes. So the router appends as many 255-byte TLV 8 blocks as it needs to fill the frame. Padding a Hello to a 1500-byte MTU takes five or six of them; padding it to `9500` bytes takes 37.
<!-- /only -->

Step through one padded Hello being built and crossing a link that can carry it:

<!-- only: srl -->
```show
title: Building a padded Hello
text: Two FRR routers whose links both carry 9500-byte frames.
simplifies: A stage of two routers, not the lab's SR Linux link; the padding is shown as one block of 37 TLVs.
stage:
  nodes:
    fa: {at: [80, 130], label: "FRR · MTU 9500"}
    fb: {at: [480, 130], label: "FRR · MTU 9500"}
  links: [fa-fb]
tables:
  "fa's Hello":
    columns: [part, bytes]
    rows:
      - [Hello fields and TLVs, "52"]
simulate:
  - caption: fa builds a normal point-to-point Hello. With its header and TLVs it is 52 bytes, tiny next to the 9500-byte MTU.
  - caption: fa appends Padding TLVs (TLV 8). Each can hold at most 255 bytes of zeros, so it takes 37 of them to bring the Hello up to the full MTU.
    tables: {"fa's Hello": {set: [["37 × TLV 8 (zeros)", "≈ 9445"], ["total Hello (PDU)", "9497"]]}}
  - caption: fa sends it. Over 1500 bytes the 802.3 Length field can't express the size, so the frame uses EtherType 0x8870 instead.
    send: [{from: fa, to: fb, label: "IIH 9514 B (0x8870)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "PDU length": "9497 bytes (9514-byte frame)"}}]
  - caption: The frame fits fb's 9500-byte MTU, so fb's IS-IS process receives it. That is proof that full-size frames cross this link in this direction, so big LSPs won't be lost later.
    ports: {fb:fa: {text: full size ok, tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Building a padded Hello
text: Two FRR routers whose links both carry 9500-byte frames.
simplifies: A stage of two routers, not the lab's SR Linux link; the padding is shown as one block of 37 TLVs.
stage:
  nodes:
    fa: {at: [80, 130], label: "FRR · MTU 9500"}
    fb: {at: [480, 130], label: "FRR · MTU 9500"}
  links: [fa-fb]
tables:
  "fa's Hello":
    columns: [part, bytes]
    rows:
      - [Hello fields and TLVs, "52"]
simulate:
  - caption: fa builds a normal point-to-point Hello. With its header and TLVs it is 52 bytes, tiny next to the 9500-byte MTU.
  - caption: fa appends Padding TLVs (TLV 8). Each can hold at most 255 bytes of zeros, so it takes 37 of them to bring the Hello up to the full MTU.
    tables: {"fa's Hello": {set: [["37 × TLV 8 (zeros)", "≈ 9445"], ["total Hello (PDU)", "9497"]]}}
  - caption: fa sends it. Over 1500 bytes the 802.3 Length field can't express the size, so the frame uses EtherType 0x8870 instead.
    send: [{from: fa, to: fb, label: "IIH 9514 B (0x8870)", color: "#1c7ed6"}]
  - caption: The frame fits fb's 9500-byte MTU, so fb's IS-IS process receives it. That is proof that full-size frames cross this link in this direction, so big LSPs won't be lost later.
    ports: {fb:fa: {text: full size ok, tone: ok}}
```
<!-- /only -->

<!-- only: srl -->
If the wire or the far end's port can't accept full-sized frames, the padded Hello is dropped at the physical interface. The IS-IS daemon never sees it. That is the point: no adjacency forms over a link that would later blackhole large Link State Protocol Data Units (LSPs) and user traffic.
<!-- /only -->
<!-- only: frr -->
If the wire or the far end's port can't accept full-sized frames, the padded Hello is dropped at the interface. The IS-IS daemon never sees it. That is the point: no adjacency forms over a link that would later blackhole large Link State Protocol Data Units (LSPs) and user traffic.
<!-- /only -->

<!-- only: srl -->
When only one side pads to a larger MTU, the failure is one-sided (asymmetric). The oversized sender still receives its peer's small Hellos, so it sits stuck in `Initializing`. The receiver sees zero neighbors, and its physical `in-error-packets` counter keeps climbing.
<!-- /only -->
<!-- only: frr -->
When only one side pads to a larger MTU, the failure is one-sided (asymmetric). The side with the small MTU still gets its Hellos through, so its peer hears it and sits in `Initializing`. The small-MTU side drops every oversized Hello and shows no neighbor at all.
<!-- /only -->

<!-- only: srl -->
```figure
type: stack
title: A padded point-to-point Hello from r2 (FRRouting) toward r1, padded to the 9500-byte link MTU
layers:
  - {name: Ethernet, bytes: 14, note: "802.3 length, or EtherType 0x8870 once over 1500 B", about: "Destination, source and length (or EtherType) fields"}
  - {name: LLC, bytes: 3, note: "FE FE 03", about: "Logical Link Control header: DSAP, SSAP and Control"}
  - {name: P2P IIH header, bytes: 20, note: "common header + Hello fields", about: "Point-to-Point Intermediate System Hello fixed fields"}
  - {name: TLV 240, bytes: var, note: "three-way state", about: "Point-to-point three-way adjacency, RFC 5303"}
  - {name: Other TLVs, bytes: var, note: "area, protocols, address", about: "Area addresses, supported protocols and interface address"}
  - {name: TLV 8 padding, bytes: var, highlight: true, note: "255-byte blocks of zeros", about: "Padding TLVs repeated until the frame fills the MTU"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: stack
title: A padded point-to-point Hello from r2 toward r1, padded to r2's 9500-byte interface MTU
layers:
  - {name: Ethernet, bytes: 14, note: "802.3 length, or EtherType 0x8870 once over 1500 B", about: "Destination, source and length (or EtherType) fields"}
  - {name: LLC, bytes: 3, note: "FE FE 03", about: "Logical Link Control header: DSAP, SSAP and Control"}
  - {name: P2P IIH header, bytes: 20, note: "common header + Hello fields", about: "Point-to-Point Intermediate System Hello fixed fields"}
  - {name: TLV 240, bytes: var, note: "three-way state", about: "Point-to-point three-way adjacency, RFC 5303"}
  - {name: Other TLVs, bytes: var, note: "area, protocols, address", about: "Area addresses, supported protocols and interface address"}
  - {name: TLV 8 padding, bytes: var, highlight: true, note: "255-byte blocks of zeros", about: "Padding TLVs repeated until the frame fills the MTU"}
```
<!-- /only -->

**Asymmetric Holding Times.** In OSPF, mismatched Hello or Dead intervals stop an adjacency from ever forming. **IS-IS Hello timers don't need to match.** Every Point-to-Point Intermediate System Hello (P2P IIH) carries the sender's own **Holding Time** in a 2-byte field of its fixed header. The sender works it out locally as `hello-interval × multiplier`. The neighbor simply counts down from whatever Holding Time it last received.

<!-- only: srl -->
In this lab, SR Linux sends a Hello every `9 s` with a `27 s` Holding Time (`9 × 3`). FRR sends one every `3 s` with a `30 s` Holding Time (`3 × 10`). So on FRR, `show isis neighbor` shows `Holdtime` ticking down from `27`. On SR Linux, `Remaining holdtime` ticks down from `30` and resets every three seconds.
<!-- /only -->
<!-- only: frr -->
FRR's default is a Hello every `3 s` with multiplier `10` (`30 s` hold), and that is what `r1` sends. In this lab the operator of `r2` chose slower Hellos on `eth1`: every `9 s` with multiplier `3` (`27 s` hold). So on `r2`, `show isis neighbor` shows `r1`'s `Holdtime` counting down from `30` and jumping back every three seconds. On `r1`, the `Holdtime` for `r2` counts down from `27` and jumps back only every nine.
<!-- /only -->

<!-- only: srl -->
Here are the two countdowns side by side:
<!-- /only -->
<!-- only: frr -->
Here are the two countdowns side by side, once the link is fixed:
<!-- /only -->

<!-- only: srl -->
```show
title: Each router counts down from its neighbor's Holding Time
text: The hold timers read on both routers every few seconds after Task 1. Each cell is the value a show command printed.
simplifies: Five pairs of readings over about a minute; each r2 reading was taken 5 to 13 s after the r1 reading in the same column.
scene:
  type: lanes
  from: "isis-fundamentals-interop-padding-timers, SR Linux adjacency + FRR show isis neighbor"
  lanes: [{r1: "r1, timer for r2"}, {r2: "r2, timer for r1"}]
  slots: [{stamp: "Hello stamps"}, {a: "+0 s"}, {b: "+15 s"}, {c: "+27 s"}, {d: "+44 s"}, {e: "+56 s"}]
simulate:
  - caption: Each router counts down from the Holding Time its neighbor stamps in its Hellos. r2 (FRR) stamps 30 s and sends every 3 s; r1 (SR Linux) stamps 27 s and sends every 9 s.
    pins: {now: stamp}
    mark: {r1.stamp: {text: "from r2: 30 s", tone: info}, r2.stamp: {text: "from r1: 27 s", tone: info}}
  - caption: First readings. r1's Remaining holdtime for r2 is 30, r2's Holdtime for r1 is 21.
    pins: {now: a}
    mark: {r1.a: {text: "30", tone: ok}, r2.a: {text: "21", tone: warn}}
  - caption: r1's reading is 30 again. r2's is back up to 27, because one of r1's Hellos had just arrived.
    pins: {now: b}
    mark: {r1.b: {text: "30", tone: ok}, r2.b: {text: "27", tone: ok}}
  - caption: r2's timer for r1 has counted down to 19. It never gets near 0, because r1's next Hello comes every 9 s.
    pins: {now: c}
    mark: {r1.c: {text: "30", tone: ok}, r2.c: {text: "19", tone: warn}}
  - caption: r1 reads 30 every time. r2's Hellos arrive about every 3 s, so r1's countdown from 30 is reset before the whole-second display drops much.
    pins: {now: e}
    mark: {r1.d: {text: "30", tone: ok}, r2.d: {text: "25", tone: ok}, r1.e: {text: "30", tone: ok}, r2.e: {text: "19", tone: warn}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Each router counts down from its neighbor's Holding Time
text: The hold timers read on both routers every 11 s after Task 1. Each cell is the value show isis neighbor printed.
simplifies: Six pairs of readings over about a minute; each r2 reading was taken about 2 s after the r1 reading in the same column.
scene:
  type: lanes
  from: "isis-fundamentals-interop-padding-timers-frr, show isis neighbor on r1 and r2, pyite/frr image"
  lanes: [{r1: "r1, timer for r2"}, {r2: "r2, timer for r1"}]
  slots: [{stamp: "Hello stamps"}, {a: "+0 s"}, {b: "+11 s"}, {c: "+21 s"}, {d: "+32 s"}, {e: "+43 s"}, {f: "+54 s"}]
simulate:
  - caption: Each router counts down from the Holding Time its neighbor stamps in its Hellos. r1 stamps 30 s and sends every 3 s; r2 stamps 27 s on eth1 and sends every 9 s. The capture on r1 eth1 shows both stamps.
    pins: {now: stamp}
    mark: {r1.stamp: {text: "from r2: 27 s", tone: info}, r2.stamp: {text: "from r1: 30 s", tone: info}}
  - caption: First readings, 8 s after Task 1. r1's Holdtime for r2 is 26, r2's Holdtime for r1 is 30.
    pins: {now: a}
    mark: {r1.a: {text: "26", tone: ok}, r2.a: {text: "30", tone: ok}}
  - caption: r1's timer for r2 keeps sliding, 23 then 21 then 19, because r2's Hellos come only every 9 s and each reading lands at a different point between them.
    pins: {now: d}
    mark: {r1.b: {text: "23", tone: ok}, r1.c: {text: "21", tone: warn}, r1.d: {text: "19", tone: warn}, r2.b: {text: "27", tone: ok}, r2.c: {text: "29", tone: ok}, r2.d: {text: "29", tone: ok}}
  - caption: Then r1 reads 26 again, just after one of r2's Hellos. r2's timer for r1 stays between 27 and 30 the whole minute, because r1's Hellos arrive about every 3 s. Neither ever gets near 0, though the two routers never agreed on a timer.
    pins: {now: f}
    mark: {r1.e: {text: "26", tone: ok}, r1.f: {text: "23", tone: ok}, r2.e: {text: "29", tone: ok}, r2.f: {text: "30", tone: ok}}
```
<!-- /only -->

**Why the multipliers differ.** The ISO standard sets the multiplier to 10, and RFC 3719 reports that most implementations default to 3. It also warns against going below 3, because adjacencies may then flap ([RFC 3719 §2.2](https://www.rfc-editor.org/rfc/rfc3719.html#section-2.2)). The fold below tells where the two numbers come from.

<details class="deeper"><summary>Going deeper: where the two multipliers come from</summary>

RFC 3719 reads the ISO standard as setting ISISHoldingMultiplier to 10, so a neighbor has to miss ten Hellos, and says that proved too large in practice. (RFC 1142's parameter list gives 10 for that multiplier and 3 for the separate point-to-point HoldingMultiplier.) DECnet Phase V, the network IS-IS was built for, used 3 on point-to-point links and 10 on LANs. RFC 3719 adds that most implementations then set the default to 3 for both circuit types ([RFC 3719 §2.2](https://www.rfc-editor.org/rfc/rfc3719.html#section-2.2)).

</details>

<!-- only: srl -->
**Dynamic Hostname (TLV 137) and Wide Metrics (RFC 5305).** Every router can put its hostname in **TLV 137** (RFC 5301 §3) inside its LSP. Then neighbors print `r1` instead of `0000.0000.0001` in `show` output. TLV 137 rides in the LSP, not the Hello, so the friendly name appears only once the databases start to sync.
<!-- /only -->
<!-- only: frr -->
**Dynamic Hostname (TLV 137) and Wide Metrics (RFC 5305).** Every router can put its hostname in **TLV 137** (RFC 5301 §3) inside its LSP. Then neighbors print `r1` instead of `0000.0000.0001` in `show` output. TLV 137 rides in the LSP, not the Hello, so the friendly name appears only once the databases start to sync. A neighbor stuck in `Initializing` is listed by its raw System ID.
<!-- /only -->

Both ends must also agree on **wide metrics** (RFC 5305, TLVs 22 and 135). A narrow-only router ignores wide TLVs when it runs Shortest Path First (SPF). The adjacency stays `Up`, but the routing table stays empty.

<!-- only: srl -->
SR Linux 25.10 and FRR 10.4 both default to wide. Writing `metric-style wide` explicitly still protects you against older narrow-metric defaults (RFC 3787 §5).
<!-- /only -->
<!-- only: frr -->
FRR 10.4 defaults to wide. Writing `metric-style wide` explicitly still protects you against older narrow-metric defaults (RFC 3787 §5).
<!-- /only -->

Step through where the name comes from, and what a narrow-only router would make of the same LSP:

<!-- only: srl -->
```show
title: The name arrives with the LSP
text: r1–r2 has just come Up. Watch r2's neighbor list and route table.
simplifies: One LSP from r1 shown; the last step is a "what if r2 were narrow-only", not what this lab does.
tables:
  "r2's view of r1":
    columns: [item, value]
    rows:
      - [neighbor shown as, "0000.0000.0001"]
      - [IS-IS routes, none yet]
simulate:
  - caption: The Hellos carry only System IDs, so at first r2 can only show r1 as 0000.0000.0001.
    ports: {r2:eth1: {text: Up, tone: ok}}
  - caption: Database sync starts and r1's LSP arrives. It carries TLV 137 with the hostname r1, plus wide TLVs 22 (neighbors) and 135 (prefixes).
    send: [{from: r1, to: r2, label: "LSP: TLV 137 r1, 22, 135", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r1.00-00", TLVs: "TLV 137 r1, 22, 135"}}]
    tables: {"r2's view of r1": {set: [[neighbor shown as, r1], [IS-IS routes, "from TLV 22 + 135"]]}}
  - caption: Suppose r2 spoke narrow metrics only. It would skip TLVs 22 and 135 as unknown, so SPF would find no links and no prefixes. The adjacency stays Up, but the route table stays empty. That's why the lab writes metric-style wide explicitly.
    ports: {r2:eth1: {text: "Up, but no routes", tone: warn}}
    tables: {"r2's view of r1": {set: [[IS-IS routes, "none (narrow-only)"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The name arrives with the LSP
text: r1–r2 has just come Up. Watch r2's neighbor list and route table.
simplifies: One LSP from r1 shown; the last step is a "what if r2 were narrow-only", not what this lab does.
tables:
  "r2's view of r1":
    columns: [item, value]
    rows:
      - [neighbor shown as, "0000.0000.0001"]
      - [IS-IS routes, none yet]
simulate:
  - caption: The Hellos carry only System IDs, so while r2 waits in Initializing, and just after Up, it can only show r1 as 0000.0000.0001.
    ports: {r2:eth1: {text: Up, tone: ok}}
  - caption: Database sync starts and r1's LSP arrives. It carries TLV 137 with the hostname r1, plus wide TLVs 22 (neighbors) and 135 (prefixes).
    send: [{from: r1, to: r2, label: "LSP: TLV 137 r1, 22, 135", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0001.00-00, Hostname (137): r1, IS Reach (22): "r2, r3", IP Reach (135): 10.255.0.1/32}, tag: [Hostname (137)]}]
    tables: {"r2's view of r1": {set: [[neighbor shown as, r1], [IS-IS routes, "from TLV 22 + 135"]]}}
  - caption: Suppose r2 spoke narrow metrics only. It would skip TLVs 22 and 135 as unknown, so SPF would find no links and no prefixes. The adjacency stays Up, but the route table stays empty. That's why the lab writes metric-style wide explicitly.
    ports: {r2:eth1: {text: "Up, but no routes", tone: warn}}
    tables: {"r2's view of r1": {set: [[IS-IS routes, "none (narrow-only)"]]}}
```
<!-- /only -->

<!-- only: srl -->
In a real run the name arrives within a few milliseconds of Up. Here is Task 1 in a capture on
`r1 e1-1`, read back with tcpdump, and `r2`'s neighbor table afterwards:
<!-- /only -->
<!-- only: frr -->
In a real run the name arrives less than a second after Up. Here is Task 1 in a capture on `r1 eth1`,
read back with tcpdump, and `r2`'s neighbor table afterwards:
<!-- /only -->

<!-- only: srl -->
```show
title: The name in r1's LSP, on the wire
text: Task 1 in this lab, captured on r1 e1-1 and read with tcpdump -vv; then r2's neighbor list.
simplifies: Four packets out of the first 100 ms, each trimmed to the lines that matter; times are the capture's own.
scene: {type: terminal, host: "pyite VM", prompt: "$", from: "isis-fundamentals-interop-padding-timers, capture on r1 e1-1, tcpdump 4.99.4"}
simulate:
  - caption: r2's first Hello names it only by System ID, 0000.0000.0002. Hellos carry no hostname.
    run:
      cmd: tcpdump -nn -tttt -vv -r r1-e11.pcap isis
      out: |
        2026-12-19 12:09:46.617980 IS-IS, length 42
        	p2p IIH, hlen: 20, v: 1, pdu-v: 1, sys-id-len: 6 (0), max-area: 3 (0)
        	  source-id: 0000.0000.0002, holding time: 30s, Flags: [Level 2 only]
      hl: {"source-id: 0000.0000.0002": info}
  - caption: 62 ms later r2's Hello says Up, naming r1 by System ID too. The adjacency is Up; the names aren't known yet.
    run:
      cmd: ""
      out: |
        2026-12-19 12:09:46.679862 IS-IS, length 52
        	      Adjacency State: Up (0)
        	      Neighbor System-ID: 0000.0000.0001
      hl: {"Up (0)": ok}
  - caption: 21 ms after that, r1's LSP crosses the link. TLV 137 maps System ID 0000.0000.0001 to the hostname r1.
    run:
      cmd: ""
      out: |
        2026-12-19 12:09:46.701240 IS-IS, length 109
        	L2 LSP, hlen: 27, v: 1, pdu-v: 1, sys-id-len: 6 (0), max-area: 3 (3)
        	  lsp-id: 0000.0000.0001.00-00, seq: 0x00000003, lifetime:  1026s
        	    Hostname TLV #137, length: 2
        	      Hostname: r1
      hl: {"Hostname: r1": ok}
  - caption: From then on, r2's neighbor table prints r1 instead of 0000.0000.0001.
    run:
      cmd: labctl exec isis-fundamentals-interop-padding-timers r2 "show isis neighbor"
      out: |
        Area core:
         System Id           Interface   L  State         Holdtime SNPA
         r1                  eth1        2  Up            22       2020.2020.2020
      hl: {" r1 ": ok}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The name in r1's LSP, on the wire
text: Task 1 in this lab, captured on r1 eth1 and read with tcpdump -vv; then r2's neighbor list.
simplifies: Three packets out of the first second, each trimmed to the lines that matter; times are the capture's own.
scene: {type: terminal, host: "pyite VM", prompt: "$", from: "isis-fundamentals-interop-padding-timers-frr, capture on r1 eth1, pyite/frr image"}
simulate:
  - caption: r2's first Hello after Task 1 names it only by System ID, 0000.0000.0002. Hellos carry no hostname.
    run:
      cmd: tcpdump -nn -tttt -vv -r r1-eth1.pcap isis
      out: |
        2026-12-21 13:39:22.565169 IS-IS, length 1497
        	p2p IIH, hlen: 20, v: 1, pdu-v: 1, sys-id-len: 6 (0), max-area: 3 (0)
        	  source-id: 0000.0000.0002, holding time: 27s, Flags: [Level 2 only]
      hl: {"source-id: 0000.0000.0002": info}
  - caption: 94 ms later r2's Hello says Up, naming r1 by System ID too. The adjacency is Up; the names aren't known yet.
    run:
      cmd: ""
      out: |
        2026-12-21 13:39:22.659621 IS-IS, length 1497
        	      Adjacency State: Up (0)
        	      Neighbor System-ID: 0000.0000.0001
      hl: {"Up (0)": ok}
  - caption: 858 ms after that, once r2 has asked for it, r1's LSP crosses the link. TLV 137 maps System ID 0000.0000.0001 to the hostname r1.
    run:
      cmd: ""
      out: |
        2026-12-21 13:39:23.517260 IS-IS, length 69
        	L2 LSP, hlen: 27, v: 1, pdu-v: 1, sys-id-len: 6 (0), max-area: 3 (0)
        	  lsp-id: 0000.0000.0001.00-00, seq: 0x00000001, lifetime:  1147s
        	    Hostname TLV #137, length: 2
        	      Hostname: r1
      hl: {"Hostname: r1": ok}
  - caption: From then on, r2's neighbor table prints r1 instead of 0000.0000.0001.
    run:
      cmd: labctl exec isis-fundamentals-interop-padding-timers-frr r2 "show isis neighbor"
      out: |
        Area core:
         System Id           Interface   L  State         Holdtime SNPA
         r1                  eth1        2  Up            30       2020.2020.2020
      hl: {" r1 ": ok}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: what padding costs, how the Holding Time is really used, and where they bite</summary>

**Padding is a test, not a measurement.** A padded Hello proves that frames of the padded size
cross the link in the direction it was sent, nothing more. It can't tell you the far end's MTU, and
it only tests the size the *sender* believes in. That is why both ends must pad: each direction is
tested by the Hellos flowing in it.

The rule comes from ISO/IEC 10589. It pads every Hello on a shared LAN (§8.4.1), but only the first point-to-point Hello (§8.2.3). It pads to the larger of the link MTU and the largest LSP the router may originate. RFC 3719 §6 points out that one padded Hello can be lost silently, so it recommends padding until the adjacency is Up. FRR, by default, pads them all.

**Padding has a cost.** At FRR's default 3 s Hello on a 9500-byte MTU, each direction carries about
25 kbit/s of zeros. That is nothing on a 10G core link, but real money on a slow or metered circuit.
So vendors offer a middle way: pad only while the adjacency forms (FRR
`isis hello padding during-adjacency-formation`), or pad only the first few Hellos.

The middle way has a risk. Say the MTU shrinks *after* the
adjacency is up, because a provider reroutes your circuit over a path with smaller frames. IS-IS no
longer catches it, and it shows up later as lost LSPs or lost large data packets.

**The Holding Time field.** It is 16 bits of seconds, so up to 65,535. The receiver restarts its
countdown from the *received* value on every valid Hello. When it reaches zero, the adjacency goes
Down. The router then floods a new LSP without that neighbor and reruns SPF.

ISO 10589 also asks every
router to **jitter** its Hello timer (send each Hello up to 25 % early) so routers that booted
together don't send in lockstep. That is why the gaps between Hellos in a capture are not exactly
equal.

**Choosing timers.** Detection time is the neighbor's Holding Time. With SR Linux's 27 s or
FRR's 30 s, a silently dead link (fine at Layer 1, but with a stuck forwarding chip) blackholes
traffic for up to half a minute. Cutting Hellos to 1 s helps, but costs processor time on every
adjacency, and still can't go below 1 s on FRR or SR Linux. Bidirectional Forwarding Detection (BFD) does sub-second detection instead
(`isis-operations-convergence-bfd-for-isis`).

</details>

## Padding, MTU, and asymmetric timers

<!-- only: srl -->
In this lab, containerlab creates every virtual Ethernet link with a Linux MTU of **9500 bytes**. So FRR pads its P2P IIHs to a **9514-byte Ethernet frame**: a 9497-byte Protocol Data Unit (PDU), plus a 3-byte Logical Link Control (LLC) header, plus 14 bytes of Ethernet header. SR Linux's `ethernet-1/1` physical port defaults to **9232 bytes**, and SR Linux turns Hello padding **off** by default.
<!-- /only -->
<!-- only: frr -->
The `r1–r2` link has a trap in it. `r1`'s `eth1` uses a 1500-byte MTU, but `r2`'s `eth1` was left at the container default of 9500 bytes. FRR pads its P2P IIHs to the interface MTU by default (`isis hello padding`):
<!-- /only -->

<!-- only: srl -->
Because `9514 > 9232`, SR Linux drops FRR's padded Hellos at the physical port, **before the IS-IS daemon even sees them**. On `r1`, `in-error-packets` climbs once every 3 seconds while `pdu IIH received` stays frozen. Meanwhile, `r1`'s small unpadded Hellos reach `r2` fine. (Each is a 43-byte PDU: TLV 240 stays at 5 bytes because `r1` hears nobody.) So `r2` is stuck in `Initializing`, waiting for `r1` to echo `0000.0000.0002` in TLV 240, while `r1` shows zero neighbors.
<!-- /only -->
<!-- only: frr -->
- `r1` pads to its 1500-byte MTU. A 1500-byte frame fits easily into `r2`'s 9500-byte interface, so `r2` hears `r1`.
- `r2` pads to its 9500-byte MTU. The Linux kernel drops that frame at `r1`'s 1500-byte interface **before `isisd` ever sees it**, so `r1` never hears `r2`.
<!-- /only -->

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant r1 as r1 (SR Linux, port MTU 9232)
  participant r2 as r2 (FRR, veth MTU 9500)
  r1->>r2: 43-byte unpadded P2P IIH (arrives!)
  Note over r2: Enters Initializing
  r2--xr1: 9514-byte padded P2P IIH (dropped at port: in-error-packets++)
  Note over r1: Never hears r2 (0 adjacencies)
```
<!-- /only -->
<!-- only: frr -->
`r2` sees `r1`'s Hello but never sees its own System ID echoed back in TLV 240. So `r2` sits in `Initializing`, while `r1` shows no neighbor at all.
<!-- /only -->

<!-- only: srl -->
There are two fixes. Lowering FRR's interface MTU below `9232` (to `9000` or `1500`, say) stops the drop. Disabling padding (`no isis hello padding`) stops it too, by shrinking FRR's Hello to 52 bytes. In this lab we disable padding on FRR, to match SR Linux's default. Both ends still require matching `point-to-point` circuit types and wide metrics.
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant r1 as r1 (eth1 MTU 1500)
  participant r2 as r2 (eth1 MTU 9500)
  r1->>r2: P2P IIH padded to 1500 (arrives)
  Note over r2: Initializing
  r2--xr1: P2P IIH padded to 9500 (dropped by r1's kernel)
  Note over r1: no neighbor
```
<!-- /only -->

<!-- only: srl -->
Step through the stuck state on `r1–r2` and the fix you are about to apply, with `r1`'s counters:
<!-- /only -->
<!-- only: frr -->
Step through the stuck state on `r1–r2` and the fix you are about to apply:
<!-- /only -->

<!-- only: srl -->
```show
title: Padding against SR Linux's 9232-byte port
text: r2 pads its Hellos to 9514 bytes on the wire; r1's ethernet-1/1 port accepts 9232.
simplifies: Three-second Hello rhythm squeezed into steps; the counters show the trend, not exact values.
start:
  ports:
    r1:e1-1: {text: no neighbor, tone: muted}
    r2:eth1: {text: Down, tone: muted}
tables:
  "r1 ethernet-1/1 counters":
    columns: [counter, value]
    rows:
      - [in-error-packets, "0"]
      - [pdu IIH received, "0"]
simulate:
  - caption: r1 sends its small, unpadded 43-byte Hello. It fits, so r2 hears r1 and moves to Initializing.
    send: [{from: r1, to: r2, label: IIH 43 B, color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "PDU length": "43 bytes"}}]
    ports: {r2:eth1: {text: Initializing, tone: warn}}
  - caption: r2's reply is padded to 9514 bytes. r1's port drops it in hardware, so in-error-packets rises and the IS-IS daemon's IIH counter doesn't move.
    send: [{from: r2, to: r1, label: IIH 9514 B, color: "#c92a2a", drop: "frame > MTU 9232", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "PDU length": "9497 bytes (9514-byte frame)"}}]
    ports: {r1:e1-1: {text: in-errors rising, tone: bad}}
    tables: {"r1 ethernet-1/1 counters": {set: [[in-error-packets, "1, 2, 3…"]]}}
  - caption: Every 3 seconds the same thing happens. r2 stays in Initializing waiting to see 0000.0000.0002 echoed, and r1 shows zero adjacencies.
    send: [{from: r2, to: r1, label: IIH 9514 B, color: "#c92a2a", drop: "frame > MTU 9232", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "PDU length": "9497 bytes (9514-byte frame)"}}]
  - caption: Task 1 turns padding off on r2. Its next Hello is a plain 52-byte frame, which passes r1's port and reaches the IS-IS daemon.
    send: [{from: r2, to: r1, label: IIH 52 B, color: "#2b8a3e", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "PDU length": "52 bytes"}}]
    tables: {"r1 ethernet-1/1 counters": {set: [[pdu IIH received, "rising"]]}}
  - caption: r1 echoes r2's System ID, r2 goes Up, and r1 follows. The error counter stops climbing.
    send: [{from: r1, to: r2, label: "IIH: Up, nbr 0002", color: "#2b8a3e", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "3-way state": "Up", Neighbor: "0002"}}]
    ports: {r1:e1-1: {text: Up, tone: ok}, r2:eth1: {text: Up, tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A 9500-byte Hello meets a 1500-byte interface
text: r1's eth1 has MTU 1500, r2's eth1 has 9500, and both pad their Hellos.
simplifies: The 3 s and 9 s Hello rhythm is squeezed into steps.
start:
  ports:
    r1:eth1: {text: "MTU 1500 · no nbr", tone: muted}
    r2:eth1: {text: "MTU 9500 · Down", tone: muted}
simulate:
  - caption: r1 pads its Hello to 1500 bytes. That fits easily into r2's 9500-byte interface, so r2 hears r1 and moves to Initializing.
    send: [{from: r1, to: r2, label: IIH padded 1500, color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, 3-way state: Down, Padding (TLV 8): to 1500 B}, tag: [Padding (TLV 8)]}]
    ports: {r2:eth1: {text: "MTU 9500 · Init", tone: warn}}
  - caption: r2 pads its reply to 9500 bytes. r1's kernel drops it at the 1500-byte interface, before isisd ever sees it.
    send: [{from: r2, to: r1, label: IIH padded 9500, color: "#c92a2a", drop: "frame > MTU 1500", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0002, 3-way state: Init, Neighbor: 0000.0000.0001, Padding (TLV 8): to 9500 B}, tag: [Padding (TLV 8)]}]
  - caption: r1 never hears r2, so it never echoes r2's System ID. r2 stays in Initializing and r1 shows no neighbor at all.
    send: [{from: r1, to: r2, label: IIH padded 1500, color: "#1c7ed6"}]
  - caption: You set r2's eth1 to 1500. Its next padded Hello is 1500 bytes and passes r1's interface.
    ports: {r2:eth1: {text: "MTU 1500 · Init", tone: warn}}
    send: [{from: r2, to: r1, label: IIH padded 1500, color: "#2b8a3e"}]
  - caption: r1 echoes r2's System ID in TLV 240 and both go Up. Padding stays on, so the link keeps proving it carries full-size frames.
    send: [{from: r1, to: r2, label: "IIH: Up, nbr 0002", color: "#2b8a3e", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, 3-way state: Up, Neighbor: 0000.0000.0002}, tag: [3-way state]}]
    ports: {r1:eth1: {text: "MTU 1500 · Up", tone: ok}, r2:eth1: {text: "MTU 1500 · Up", tone: ok}}
```
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: EtherType 0x8870, tcpdump filters, and vendor defaults</summary>
<!-- /only -->
<!-- only: frr -->
Here is the shortcut the lab does not take, and why:
<!-- /only -->

<!-- only: srl -->
Institute of Electrical and Electronics Engineers (IEEE) 802.3's 2-byte Length field can only encode payload lengths up to `1500` (`0x05dc`); values `≥ 1536` (`0x0600`) mean Ethernet II EtherType. When FRR pads a Hello to 9500 bytes, it writes EtherType **`0x8870`** (FRR's source calls it the extended-LLC EtherType) in bytes 12–13 of the Ethernet header.
<!-- /only -->
<!-- only: frr -->
```show
title: Turning padding off hides the mismatch
text: A what-if, with r2 still at MTU 9500 but padding disabled.
simplifies: One big data packet stands for any traffic over 1500 bytes.
simulate:
  - caption: With no padding, r2's Hello is a few dozen bytes. It fits r1's interface, so the adjacency comes Up.
    send: [{from: r2, to: r1, label: "IIH ~60 B", color: "#1c7ed6"}]
    ports: {r1:eth1: {text: "Up (looks fine)", tone: warn}}
  - caption: Later r2 forwards a 9000-byte packet toward r1. r1's 1500-byte interface drops it. Routing says the path is fine, but big packets vanish.
    send: [{from: r2, to: r1, label: 9000 B packet, color: "#c92a2a", drop: "frame > MTU 1500"}]
```
<!-- /only -->

<!-- only: srl -->
The `isis` capture filter of `tcpdump`/`tshark` only matches standard 802.3 frames (`length ≤ 1500`). So FRR's jumbo padded Hellos are invisible under the `isis` filter. To see them, capture by destination Media Access Control (MAC) address (`ether dst 09:00:2b:00:00:05`). Lowering `r2`'s `eth1` MTU to `9000` still sends `0x8870` frames, and SR Linux accepts every one. That proves the drop at `9500` comes from SR Linux's `9232`-byte port MTU, not from `0x8870`.
<!-- /only -->
<!-- only: frr -->
There are two ways out. Disabling padding (`no isis hello padding`) shrinks `r2`'s Hello to a few dozen bytes, so the adjacency comes up. But the MTU mismatch is still there: a 9000-byte packet from `r2` would still be dropped at `r1`. The real fix is to make both ends of the link agree. In this lab you set `r2`'s `eth1` to 1500, and padding stays on to guard the link.
<!-- /only -->

<!-- only: srl -->
| Behavior | Nokia SR Linux 25.10 | FRRouting 10.4 |
|---|---|---|
| **Hello padding & port MTU** | `hello-padding disable`; default port MTU `9232` bytes | `isis hello padding` enabled; pads to kernel MTU (`9500` on veths) |
| **Hello / hold timers** | `9 s` interval, multiplier `3` (`27 s` hold) | `3 s` interval, holddown `10` (`30 s` hold) |
| **Metric style default** | `wide` (TLVs 22 & 135) | `wide` (TLVs 22 & 135) |
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: EtherType 0x8870 and padding only while the adjacency forms</summary>

The Institute of Electrical and Electronics Engineers (IEEE) 802.3 Length field can only describe payloads up to `1500` bytes. Values of `1536` (`0x0600`) and above mean an Ethernet II EtherType instead. So a Hello padded beyond 1500 bytes (plus its 3-byte Logical Link Control (LLC) header) can't use the normal 802.3 length encoding. FRR writes EtherType **`0x8870`** (FRR's source calls it the extended-LLC EtherType) instead.

The `isis` capture filter only matches standard 802.3 frames, so jumbo padded Hellos are invisible under it. To see them, capture by destination Media Access Control (MAC) address (`ether dst 09:00:2b:00:00:05`). This lab keeps every link at 1500 bytes once it is fixed, so all Hellos stay visible in **Capture**.

FRR also offers `isis hello padding during-adjacency-formation`: pad only until the adjacency is up, then send small Hellos. The MTU is checked once at bring-up, and steady-state Hellos stay cheap.

| Behavior | FRR 10.4 default |
|---|---|
| Hello padding | `isis hello padding` (pad to the interface MTU) |
| Hello / hold timers | `isis hello-interval 3`, `isis hello-multiplier 10` (`30 s` hold) |
| Metric style | `metric-style wide` (TLVs 22 and 135) |
<!-- /only -->

</details>

<!-- only: srl -->
**Predict.** Before configuring `r2`, predict three things. Will `r1` and `r2` come up despite their `9 s` and `3 s` Hello intervals? What holdtime will each router show for the other? And what name will `r2` print instead of `0000.0000.0001`?
<!-- /only -->
<!-- only: frr -->
Task 1 also gives `r2`'s `eth1` slower Hellos than `r1`'s, and the two ends don't have to match. Step through the two timers once the adjacency is up:
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `r2` (FRR), enable IS-IS Level 2 (`router isis core`) with NET `49.0001.0000.0000.0002.00`, `is-type level-2-only`, `metric-style wide`, passive `lo`, and point-to-point transit links with `no isis hello padding`:
<!-- /only -->
<!-- only: frr -->
```show
title: Asymmetric P2P Hellos on r1–r2
text: After Task 1, Live mode shows r1 sending P2P Hellos every 3 s while r2 sends every 9 s.
live: {link: "r1:eth1", filter: "isis", match: HELLO, label: "P2P HELLO", color: "#1c7ed6"}
tables:
  "Hold timers on r1–r2":
    columns: [timer, seconds left]
    rows:
      - [r2's timer for r1, "-"]
      - [r1's timer for r2, "-"]
simulate:
  - caption: r1 sends its Hello out eth1 with Holding Time 30 (hello-interval 3 × multiplier 10, FRR's default). r2 starts its timer for r1 at 30.
    send:
      - {from: r1, to: r2, label: "P2P IIH (hold 30 s)", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, Holding time: 30 s, 3-way state: Up}, tag: [Holding time]}
    tables: {"Hold timers on r1–r2": {set: [[r2's timer for r1, "30"]]}}
  - caption: r2 sends its Hello out eth1 with Holding Time 27 (9 × 3, from Task 1). r1 starts its timer for r2 at 27. Each router counts down from the number its neighbor sent, not its own.
    send:
      - {from: r2, to: r1, label: "P2P IIH (hold 27 s)", color: "#2b8a3e", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0002, Holding time: 27 s, 3-way state: Up}, tag: [Holding time]}
    tables: {"Hold timers on r1–r2": {set: [[r1's timer for r2, "27"]]}}
  - caption: Every 3 s r1 sends another Hello, so r2's timer for r1 never falls below 27 before it is reset to 30.
    send:
      - {from: r1, to: r2, label: "P2P IIH (hold 30 s)", color: "#1c7ed6"}
      - {from: r1, to: r2, label: "P2P IIH (hold 30 s)", color: "#1c7ed6", at: 1.2}
    tables: {"Hold timers on r1–r2": {set: [[r2's timer for r1, "30"], [r1's timer for r2, "21"]]}}
  - caption: Meanwhile r1's timer for r2 runs down to 18 before r2's next Hello, 9 s after the last, resets it to 27. Neither timer reaches 0, so the adjacency stays Up with mismatched timers.
    send:
      - {from: r2, to: r1, label: "P2P IIH (hold 27 s)", color: "#2b8a3e"}
    tables: {"Hold timers on r1–r2": {set: [[r1's timer for r2, "27"]]}}
```
<!-- /only -->

<!-- only: srl -->
```on:r2
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis network point-to-point
 no isis hello padding
exit
interface eth2
 ip router isis core
 isis network point-to-point
 no isis hello padding
exit
router isis core
 net 49.0001.0000.0000.0002.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
exit
end
```
<!-- /only -->
<!-- only: frr -->
**Predict.** Before configuring `r2`, predict two things. Which router will show the other first, and in what state? And once the MTU is fixed, what holding time will each router show for the other?
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0002.00
     is-type level-2-only
     metric-style wide
    interface GigabitEthernet1
     ip router isis core
     isis network point-to-point
     no isis hello padding
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
eos:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0002.00
     is-type level-2
    interface Ethernet1
     isis enable core
     isis network point-to-point
     no isis hello padding
  doc: https://www.arista.com/en/um-eos/eos-is-is
```
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `r2`, enable IS-IS Level 2 (`router isis core`) with NET `49.0001.0000.0000.0002.00`, `is-type level-2-only`, `metric-style wide`, passive `lo`, point-to-point transit links, and slower Hellos on `eth1`:
<!-- /only -->

<!-- only: srl -->
Check both sides of `r1–r2`:
<!-- /only -->
<!-- only: frr -->
```on:r2
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis network point-to-point
 isis hello-interval 9
 isis hello-multiplier 3
exit
interface eth2
 ip router isis core
 isis network point-to-point
exit
router isis core
 net 49.0001.0000.0000.0002.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
exit
end
```

```vendors
ios-xe:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0002.00
     is-type level-2-only
     metric-style wide
    interface GigabitEthernet1
     ip router isis core
     isis network point-to-point
     isis hello-interval 9
     isis hello-multiplier 3
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
eos:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0002.00
     is-type level-2
    interface Ethernet1
     isis enable core
     isis network point-to-point
     isis hello-interval 9
     isis hello-multiplier 3
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Look at both ends of `r1–r2`:

```on:r2
show isis neighbor
```

```text
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 0000.0000.0001      eth1        2  Initializing  28       2020.2020.2020
```

```on:r1
show isis neighbor
```

```text
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 r3                  eth2        2  Up            28       2020.2020.2020
```

`r2` hears `r1` and waits in `Initializing`. It even shows the raw System ID, because it has not received `r1`'s LSP with the hostname yet. `r1` lists only `r3`. Compare the two interfaces (`mtu 1500` on `r1`, `mtu 9500` on `r2`):

```bash on:r1
ip link show eth1
```

```bash on:r2
ip link show eth1
```

Now fix the mismatch on `r2`, so both ends of the link use 1500 bytes:

```bash on:r2
ip link set eth1 mtu 1500
```

Check both sides again. Within a few seconds the adjacency is `Up`. Within about 30 seconds, `r2` installs IS-IS routes (distance `115`) to `10.255.0.1/32` and `10.255.0.3/32`. If `show ip route isis` is still empty, run it again: an FRR router that has just built its LSP waits before building the next one.
<!-- /only -->

```on:r2
show isis neighbor
show ip route isis
```

<!-- only: srl -->
```on:r1
show network-instance default protocols isis adjacency
```
<!-- /only -->
<!-- only: frr -->
```text
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 r1                  eth1        2  Up            30       2020.2020.2020

IPv4 unicast VRF default:
I   10.0.1.0/31 [115/20] via 10.0.1.0, eth1 inactive, weight 1, 00:00:22
I>* 10.0.2.0/31 [115/20] via 10.0.1.0, eth1, weight 1, 00:00:22
I>* 10.0.4.0/31 [115/30] via 10.0.1.0, eth1, weight 1, 00:00:22
I>* 10.255.0.1/32 [115/20] via 10.0.1.0, eth1, weight 1, 00:00:22
I>* 10.255.0.3/32 [115/30] via 10.0.1.0, eth1, weight 1, 00:00:22
```
<!-- /only -->

<!-- only: srl -->
On `r2`, `show isis neighbor` prints:
<!-- /only -->
<!-- only: frr -->
```on:r1
show isis neighbor detail
```
<!-- /only -->

<!-- only: srl -->
- `System Id`: `r1`, resolved from TLV 137;
- `Interface`: `eth1`;
- `L`: `2` for Level 2;
- `State`: `Up`;
- `Holdtime`: counting down from `27`, resetting every `9 s`;
- `SNPA`: the Subnetwork Point of Attachment, normally the neighbor's MAC address. On point-to-point circuits FRR doesn't track it and prints the placeholder `2020.2020.2020`.
<!-- /only -->
<!-- only: frr -->
```text
Area core:
 r2
    Interface: eth1, Level: 2, State: Up, Expires in 20s
    Adjacency flaps: 1, Last: 7s ago
    Circuit type: L2, Speaks: IPv4
    SNPA: 2020.2020.2020
    Area Address(es):
      49.0001
    IPv4 Address(es):
      10.0.1.1
```
<!-- /only -->

<!-- only: srl -->
Within about 30 seconds, `r2` installs IS-IS routes (`I>*`, Administrative Distance `115`): `10.255.0.1/32` at metric `10` and `10.255.0.3/32` at metric `20`. If `show ip route isis` is still empty, run it again: an FRR router that has just built its LSP waits before building the next one. On `r1`, `0000.0000.0002` shows `up`, with `Remaining holdtime` counting down from `30` and resetting every `3 s`. Open **Capture** on `r1–r2` with the **IS-IS** preset to watch `r2` send three `P2P HELLO` frames for every one from `r1`.
<!-- /only -->
<!-- only: frr -->
`show isis neighbor detail` on `r1` confirms the adjacency came up once (`Adjacency flaps: 1`) and that the Hello carried `r2`'s area and interface address. To see the timers and padding each side is sending, look at the interface itself on `r2`:

```on:r2
show isis interface eth1
```

```text
Area core:
  Interface: eth1, State: Up, Active, Circuit Id: 0x0
    Type: p2p, Level: L2
    Level-2 Information:
      Metric: 10, Active neighbors: 1
      Hello interval: 9, Holddown count: 3, Padding: yes
      CNSP interval: 10, PSNP interval: 2
    IP Prefix(es):
      10.0.1.1/31
```

How to read it:

- `Type: p2p` is the circuit type.
- `Hello interval: 9` and `Holddown count: 3` give the `27 s` Holding Time that `r2` stamps in its Hellos.
- `Padding: yes` means every Hello is still padded to the (now matching) 1500-byte MTU.
- `CNSP interval: 10` and `PSNP interval: 2` are the database-sync timers you meet in the next lab. (`CNSP` is FRR's spelling of CSNP, the Complete Sequence Numbers PDU; PSNP is the Partial Sequence Numbers PDU.)

Open **Capture** on `r1–r2` with the **IS-IS** preset to watch `r1` send three `P2P HELLO` frames for every one from `r2`.
<!-- /only -->

### What happened

<!-- only: srl -->
Disabling padding shrank `r2`'s Hello from a 9514-byte frame to a 52-byte Hello in an ordinary 802.3 frame. That passes `r1`'s 9232-byte port MTU and reaches `sr_isis_mgr` cleanly. Both sides completed the RFC 5303 handshake despite their different timers, because each tracks the `Holding Time` its peer sends. Notice that `r2` displayed the friendly name `r1` instead of `0000.0000.0001`. That comes from **Dynamic Hostname TLV 137** (RFC 5301 §3), carried in every router's LSP.
<!-- /only -->
<!-- only: frr -->
With both ends at 1500 bytes, `r2`'s padded Hello fits through `r1`'s interface. `r1` echoes `r2`'s System ID in TLV 240, and both sides finish the RFC 5303 handshake. The different timers did not matter, because each router counts down the `Holding Time` its peer sent: `r1` counts down from `27` for `r2`, and `r2` from `30` for `r1`. Notice that `show isis neighbor` prints the friendly name `r1` instead of `0000.0000.0001`. That comes from the **Dynamic Hostname TLV 137** (RFC 5301 §3), carried in every router's LSP.
<!-- /only -->

<!-- only: srl -->
Step through the two Hello rhythms now running on `r1`–`r2`:
<!-- /only -->
<!-- only: frr -->
> **Think about it:** If you had fixed this link with `no isis hello padding` instead, the adjacency would be `Up` too. What would break later, and which kind of traffic would find it first?
<!-- /only -->

<!-- only: srl -->
```show
title: Asymmetric P2P Hellos on r1–r2 (SR Linux ↔ FRR)
text: After Task 1, Live mode shows FRR sending P2P Hellos every 3 s while SR Linux sends every 9 s. Simulate steps through how each side keeps its own countdown.
live: {link: "r1:e1-1", filter: "isis", match: HELLO, label: "P2P HELLO", color: "#1c7ed6"}
tables:
  "Remaining holdtime":
    columns: [router, for neighbor, seconds]
    rows:
      - [r1, r2, "–"]
      - [r2, r1, "–"]
simulate:
  - caption: "r2 (FRR) sends a Hello with Holding Time 30 s: its 3-second interval times a holddown of 10. r1 starts counting down from r2's number, 30, not from its own."
    send:
      - {from: r2, to: r1, label: "P2P IIH (hold 30 s)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}, tag: ["Holding Time"]}
    tables: {"Remaining holdtime": {set: [[r1, r2, "30"]]}}
  - caption: "r1 (SR Linux) sends its Hello with Holding Time 27 s: 9 seconds times 3. r2 starts counting down from 27."
    send:
      - {from: r1, to: r2, label: "P2P IIH (hold 27 s)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}, tag: ["Holding Time"]}
    tables: {"Remaining holdtime": {set: [[r2, r1, "27"]]}}
  - caption: "Three seconds later r2's next Hello arrives and r1 resets r2's countdown to 30, so on r1 it never drops much below 27. r2's countdown for r1 is down to 24."
    send:
      - {from: r2, to: r1, label: "P2P IIH (hold 30 s)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}, tag: ["Holding Time"]}
    tables: {"Remaining holdtime": {set: [[r1, r2, "30"], [r2, r1, "24"]]}}
  - caption: "r1's Hellos come only every 9 seconds, so r2's countdown for r1 falls to about 18 before the next one resets it to 27. Neither ever reaches 0, so the adjacency stays Up. Unlike OSPF, IS-IS never requires the two timers to match."
    send:
      - {from: r1, to: r2, label: "P2P IIH (hold 27 s)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}, tag: ["Holding Time"]}
    tables: {"Remaining holdtime": {set: [[r2, r1, "27"]]}}
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Before the MTU fix, which router showed the other, and in which state?"
choices:
  - text: "r2 showed r1 in Initializing: r1's 1500-byte Hellos reached r2, but r2's 9500-byte ones never reached r1"
    correct: true
    why: "r2 heard r1 and waited to see its own System ID echoed. r1 dropped every one of r2's Hellos in the kernel, so it could never echo it."
  - text: "r1 showed r2 in Initializing, because r1 has the smaller MTU"
    why: "r1's kernel dropped r2's Hellos before isisd saw them, so r1 showed no neighbor at all."
  - text: "Neither showed anything, because the hello timers differ"
    why: "Timer differences never stop an IS-IS adjacency. r2 did hear r1."
```
<!-- /only -->

<!-- only: srl -->
> **Think about it:** On a production Wide Area Network (WAN) link where both routers have matching 9000-byte MTUs, what real-world failure does keeping hello padding enabled catch before user traffic breaks?
<!-- /only -->
<!-- only: frr -->
```quiz
question: "If you had fixed the link with no isis hello padding instead, what would break later?"
choices:
  - text: "Packets bigger than 1500 bytes from r2 toward r1 would be dropped, though the adjacency is Up"
    correct: true
    why: "Only the small Hellos get through; the mismatch is still there. Big packets, or large LSPs, are the first to find it."
  - text: "Nothing: once the adjacency is Up the MTU no longer matters"
    why: "The MTU applies to every frame, not just Hellos. Padding was the only thing testing it."
  - text: "The adjacency would flap every few seconds"
    why: "Small Hellos cross fine, so the adjacency stays Up. That's what makes the problem easy to miss."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Before Task 1, which router showed the other in `Initializing`, and why?"
choices:
  - text: "r2 showed r1 in Initializing: r1's small Hellos reached r2, but r2's padded ones never reached r1"
    correct: true
    why: "r2 heard r1, so it moved to Initializing and waited for r1 to echo its System ID. r1 never heard r2, so it could never echo it."
  - text: "r1 showed r2 in Initializing, because r1 is the one with the smaller MTU"
    why: "r1 dropped every one of r2's Hellos at the port, so r1's IS-IS never heard r2 at all and showed no neighbor."
  - text: "Both showed Initializing, because their hello timers differ"
    why: "Timer differences never stop an IS-IS adjacency. The stuck state comes from the dropped padded Hellos."
```

```quiz
question: "Both ends of a Wide Area Network link are set to MTU 9000, but a provider switch in the middle only carries 1500-byte frames. What does hello padding do here?"
choices:
  - text: "It stops the adjacency from forming, because the padded Hellos can't cross the switch"
    correct: true
    why: "A full-size Hello fails the same way a big LSP or a big user packet would. You find the problem at bring-up instead of when large traffic starts disappearing."
  - text: "Nothing: both routers agree on 9000, so the adjacency comes up"
    why: "Both routers' settings match, but the path between them doesn't. Only a real full-size frame can prove the path, which is what padding sends."
  - text: "It makes the routers negotiate down to 1500"
    why: "IS-IS never negotiates MTU; it has no MTU field to negotiate with. The padded Hello either arrives or it doesn't."
```

```quiz
question: "r1 sends Hellos every 9 s with Holding Time 27 s. How long can r1 go silent before r2 drops the adjacency?"
choices:
  - text: "27 s, the Holding Time r1 put in its own Hellos"
    correct: true
    why: "r2 counts down from the Holding Time each of r1's Hellos carries, so r1 decides how long r2 waits for it."
  - text: "30 s, r2's own Holding Time"
    why: "30 s is what r2 advertises, so it is how long r1 waits for r2, not the other way round."
  - text: "9 s, one missed Hello"
    why: "One lost Hello is normal. The adjacency survives until the whole Holding Time passes with no Hello."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After the fix, from what value does r1's Holdtime for r2 count down?"
choices:
  - text: "27, the Holding Time r2 stamps in its Hellos on eth1"
    correct: true
    why: "Each router uses the Holding Time its neighbor sends. r2 sends every 9 s with multiplier 3."
  - text: "30, r1's own Holding Time"
    why: "30 is what r1 sends, so it's what r2 uses for r1."
  - text: "9, one Hello interval"
    why: "The adjacency survives missed Hellos until the whole Holding Time passes."
```
<!-- /only -->

## Summary

- IS-IS Hellos have no MTU field. Instead a router can pad its Hellos with zeros up to the MTU, so a Hello that
  arrives proves that frames of that size cross the link.
- If only one direction drops the padded Hellos, the failure is one-sided. One router waits in Initializing, and
  the other shows no neighbor at all.
- Hello timers don't have to match. Each Hello carries the sender's Holding Time, and the neighbor counts down from
  that number.
- Hostnames travel in TLV 137 of the LSP, not in the Hello, so a neighbor's name appears only after the databases
  start to sync.
- Both ends must use wide metrics. A router that reads only narrow ones keeps the adjacency Up but installs no
  routes.
<!-- only: srl -->
- FRR pads to a 9514-byte frame in this lab, and SR Linux's port accepts only 9232 bytes. So the port drops the
  Hello before the IS-IS daemon sees it.
- You turned padding off on r2, and the adjacency came Up. r1 then counted down from 30 seconds and r2 from 27.
- Turning padding off also turns off the MTU test, so a later mismatch shows up as lost data instead of a missing
  neighbor.
<!-- /only -->
<!-- only: frr -->
- r2 padded its Hellos to 9500 bytes, and r1's 1500-byte interface dropped them before the IS-IS daemon saw them.
- You set r2's interface to 1500 bytes, and the adjacency came Up with padding still on. r1 then counted down from
  27 seconds and r2 from 30.
- Turning padding off would also have brought the adjacency Up, but large packets would still have been dropped.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Maximum Transmission Unit (MTU) | The largest frame a link will carry | Concepts for this lab |
| Hello padding | Zeros added to a Hello to fill it up to the MTU, as a test of the link | Concepts for this lab |
| Padding TLV (TLV 8) | One block of padding, at most 255 bytes long | Concepts for this lab |
| Initializing | The state of a router that hears its neighbor but isn't named in the neighbor's Hellos | Concepts for this lab |
| Holding Time | The Hello interval times the multiplier, sent in every Hello; the neighbor counts it down | Concepts for this lab |
| Hello multiplier | The number of Hello intervals that make up the Holding Time | Concepts for this lab |
| Dynamic Hostname (TLV 137) | The LSP field that maps a System ID to a router name | Concepts for this lab |
| Wide metrics | The metric format of TLVs 22 and 135, which both ends must use | Concepts for this lab |
| EtherType 0x8870 | The value FRR writes in place of a length when the payload is over 1500 bytes | Padding, MTU, and asymmetric timers |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-fundamentals-interop-padding-timers
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-fundamentals-interop-padding-timers-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

<!-- only: srl -->
- Disabling Hello padding hides MTU mismatches. An attacker or a misconfigured transit switch can exploit that: large data frames are silently dropped while tiny 52-byte Hellos keep the adjacency `Up`.
- IS-IS trusts whatever `Holding Time` a peer stamps in its Hello. So a spoofed Hello with a `1 s` holdtime can make a neighbor flap continuously.
- Notice it: `show isis neighbor` on FRR or `info from state interface ethernet-1/1 statistics` on SR Linux shows flapping holdtimes or rising `in-error-packets` on oversized frames.
- Stop it: align interface MTUs end to end so padding can stay enabled on production links, and authenticate Hellos (covered in `isis-operations-convergence`).
<!-- /only -->
<!-- only: frr -->
- Disabling Hello padding hides MTU mismatches. A misconfigured transit switch can then silently drop large data frames while tiny Hellos keep the adjacency `Up`.
- IS-IS trusts whatever `Holding Time` a peer stamps in its Hello. So a spoofed Hello with a `1 s` holding time can make a neighbor flap continuously.
- Notice it: `show isis neighbor` shows a neighbor stuck in `Initializing` or flapping, and `ip -s link show eth1` shows the link's counters.
- Stop it: align interface MTUs end to end so padding can stay enabled on production links, and authenticate Hellos (covered in `isis-operations-convergence-frr`).
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. FRR ran `3 s` hellos / `30 s` holdtime while SR Linux ran `9 s` / `27 s`. Why might an operator keep IS-IS Hello timers conservative and hand sub-second failure detection to Bidirectional Forwarding Detection (BFD) instead?
2. On a carrier link crossing a third-party Layer 2 circuit, would you keep `isis hello padding` enabled or disable it, and what trade-off are you accepting either way?
<!-- /only -->
<!-- only: frr -->
1. `r1` ran `3 s` Hellos / `30 s` hold while `r2` ran `9 s` / `27 s`. Why might an operator keep IS-IS Hello timers conservative and hand sub-second failure detection to Bidirectional Forwarding Detection (BFD) instead?
2. On a carrier link crossing a third-party Layer 2 circuit, would you keep `isis hello padding` on, use `during-adjacency-formation`, or turn it off, and what trade-off are you accepting each way?

## Implementation notes

- FRR pads Hellos to the interface MTU it learns from the kernel, and it follows an MTU change at run time. After `ip link set eth1 mtu 1500` on `r2`, its next Hello is a 1500-byte frame. (`show isis interface eth1` still says `Padding: yes`.)
- The drop happens in the receiving Linux kernel: the virtual Ethernet pair discards a frame longer than the receiver's MTU. So `isisd` on `r1` never sees the frame. The evidence is the neighbor stuck in `Initializing` on the other side.
<!-- /only -->

## Reference

<!-- only: srl -->
- Live capture from this lab (SR Linux 25.10.1, FRR 10.4.1, Dec 9 2026) on `r2:eth1` with `r2` padding: `r1`'s P2P IIH `length 43`, `r2`'s `length 9497`; `r1`'s `in-error-packets` 0 → 5 → 9 over 21 s
<!-- /only -->
- [RFC 3787 §5](https://www.rfc-editor.org/rfc/rfc3787.html#section-5): migrating from narrow to wide metrics
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip) §8.2.3, §8.4.1: Hello padding; §9.7: the point-to-point Hello
- [RFC 1142 §7.5.1](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.5.1): Table 2, architectural constants: ISISHoldingMultiplier 10 and HoldingMultiplier 3
- [RFC 5301 §3](https://www.rfc-editor.org/rfc/rfc5301.html#section-3): Dynamic Hostname TLV 137 mapping System IDs to hostnames
- [RFC 5303 §3](https://www.rfc-editor.org/rfc/rfc5303.html#section-3): P2P three-way handshake state transitions
<!-- only: srl -->
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis hello padding` and `metric-style wide`
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): Default port MTU (9232) and `hello-padding disable`
<!-- /only -->
<!-- only: frr -->
- [FRRouting IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis hello padding`, `isis hello-interval`, `isis hello-multiplier`, `metric-style wide`
<!-- /only -->
- [pcap-filter(7)](https://www.tcpdump.org/manpages/pcap-filter.7.html): the `isis` primitive (`iso proto isis`) matches OSI packets; [libpcap gencode.c](https://github.com/the-tcpdump-group/libpcap/blob/master/gencode.c) (`LLCSAP_ISONS`): on Ethernet it requires a length field of at most 1500 and the `FE FE` LLC header, so 0x8870 jumbo frames don't match
- [RFC 3719 §6](https://www.rfc-editor.org/rfc/rfc3719.html#section-6): ISO/IEC 10589 pads only the first point-to-point Hello; pad until the adjacency is Up; the holding multiplier: 10 in the standard, 3 in most implementations, unstable below 3 (§2.2); differences between ISO/IEC 10589 and the protocol as deployed, published February 2004 (Abstract; Introduction)
- [FRR 10.4.1 frr-isisd.yang](https://github.com/FRRouting/frr/blob/frr-10.4.1/yang/frr-isisd.yang): defaults: Hello padding `always`, LSP refresh 900 s, max-lsp-lifetime 1200 s and at least refresh + 300 s, lsp-gen-interval 30 s, spf-interval 1 s
- [FRR isisd source, isis_adjacency.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_adjacency.c): a point-to-point adjacency has no SNPA; FRR fills it with spaces, printed as `2020.2020.2020`
<!-- only: srl -->
- [SR Linux 25.10.1 YANG, srl_nokia-isis.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang): defaults: Hello interval 9 s (3 s while DIS), multiplier 3, route preference L1/L2 internal 15/18 and external 160/165, LSP refresh = half the 1200 s lifetime (600 s), Hello padding disabled
<!-- /only -->
