# Running below IP, router names, and the three-way handshake

## Introduction

**What IS-IS is.** Intermediate System to Intermediate System (IS-IS) is a link-state Interior
Gateway Protocol (IGP): every router floods a description of its own links to every other router, and
each one runs Shortest Path First (SPF) over the shared map. `isis-primer` tells where it came from,
and `isis-reading-framing-adjacencies-lsps` walks through the pieces this lab puts on a real link.

**Why it runs below the Internet Protocol (IP).** Open Shortest Path First (OSPF) wraps its messages inside IP packets. That ties it to one IP version. IS-IS was not built for IP at all. It was built for the Open Systems Interconnection (OSI) Connectionless Network Service (CLNS), in International Organization for Standardization (ISO) standard ISO/IEC 10589. Request for Comments (RFC) 1195 later extended it to carry IP routes.

**Where it's used today.** RFC 6232, in 2011, described IS-IS as widely used in large-scale IP
networks because of its strong scalability and fast convergence ([RFC 6232 §1](https://www.rfc-editor.org/rfc/rfc6232.html#section-1)).
New routing features are still defined for it: RFC 8667 added Segment Routing to IS-IS in 2019
([RFC 8667](https://www.rfc-editor.org/rfc/rfc8667.html)). In this course it also runs under the
`mpls-isis-rlfa-*` and `srv6-locators-sids-isis-sids` labs.

**Where this lab fits.** This is the first hands-on IS-IS lab, and the first of four in the IS-IS
fundamentals series. Two routers name themselves, find each other below IP, and agree that their link
works in both directions. Everything you need for this lab is taught below; for a fuller walk-through
of framing, addressing and flooding, see the reading lesson `isis-reading-framing-adjacencies-lsps`.
The next labs keep the same diamond: `interop-padding-timers` solves a Hello padding and port Maximum Transmission Unit (MTU) trap
and checks that unequal Hello timers still work, `lsps-flooding-spf` closes the diamond and traces flooding and SPF, and
`wide-metrics-steering` moves traffic with wide metrics.

## Before you start

- `isis-reading-framing-adjacencies-lsps`: how Intermediate System to Intermediate System (IS-IS) is framed at Layer 2, how a Network Entity Title (NET) is built, the three-way handshake, and how Link State Protocol Data Units (LSPs) flood.
<!-- only: srl -->
- `ospf-lsdb-spf-ecmp`: link-state databases, Dijkstra's shortest-path calculation, and `/31` point-to-point addressing.
<!-- /only -->
<!-- only: frr -->
- `ospf-lsdb-spf-ecmp-frr`: link-state databases, Dijkstra's shortest-path calculation, and `/31` point-to-point addressing.
<!-- /only -->

## Scenario

<!-- only: srl -->
Four core routers form a diamond backbone: `r1` and `r3` run Nokia Service Router Linux (SR Linux), while `r2` and `r4` run FRRouting (FRR). Every `/31` link and `/32` loopback is already up, so neighbors can ping each other directly, but no routing protocol is running yet. In this lab you enable IS-IS at Level 2 (the backbone level, explained in Concepts) on the two SR Linux routers (`r1` and `r3`) and watch their three-way handshake bring up the first adjacency.
<!-- /only -->
<!-- only: frr -->
Four core routers form a diamond backbone, all running FRRouting (FRR). Every `/31` link and `/32` loopback is already up, so neighbors can ping each other directly, but no routing protocol is running yet. In this lab you enable IS-IS at Level 2 (the backbone level, explained in Concepts) on the two west and south routers (`r1` and `r3`) and watch their three-way handshake bring up the first adjacency.
<!-- /only -->

| Node | Platform | Loopback | NET (Network Entity Title) | Transit interfaces |
|------|----------|----------|-----|--------------------|
<!-- only: srl -->
| `r1` | SR Linux | `10.255.0.1/32` (`system0`) | `49.0001.0000.0000.0001.00` | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3 |
| `r3` | SR Linux | `10.255.0.3/32` (`system0`) | `49.0001.0000.0000.0003.00` | `e1-1` `10.0.2.1/31` → r1, `e1-2` `10.0.4.0/31` → r4 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | `10.255.0.1/32` (`lo`) | `49.0001.0000.0000.0001.00` | `eth1` `10.0.1.0/31` → r2, `eth2` `10.0.2.0/31` → r3 |
| `r3` | FRR | `10.255.0.3/32` (`lo`) | `49.0001.0000.0000.0003.00` | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.0/31` → r4 |
<!-- /only -->

## Concepts for this lab

IS-IS messages, called Protocol Data Units (PDUs), go straight into Institute of Electrical and Electronics Engineers (IEEE) 802.3 Ethernet frames. First comes a 3-byte Logical Link Control (LLC) header (`DSAP 0xfe`, `SSAP 0xfe`, `Control 0x03`). Then comes the Network Layer Protocol Identifier (NLPID) `0x83`, which says "this is IS-IS".

There is no IP header, and that has two effects. IP hosts beyond the link have no IP address to send IS-IS PDUs to, which is why America Online counted running directly on Layer 2 as a security gain (see the fold below). And IS-IS can carry a new address family as new Type-Length-Value (TLV) blocks of data instead of a new protocol (RFC 5308 defines the IPv6 ones).

<details class="deeper"><summary>Going deeper: one operator's view of running on Layer 2</summary>

When America Online moved from OSPF to IS-IS, security was one of its stated reasons. The slides Vijay Gill and Jon Mitchell showed in January 2004 say that IS-IS "Runs directly on L2" and is harder to spoof or attack. They add that this was less of a worry for America Online, which had packet filters on most of its line cards, and then note that most is not all ([Gill and Mitchell](https://ripe47.ripe.net/presentations/ripe47-eof-ospf.pdf)).

</details>

Here is what "no IP header" means on this lab's diamond:

<!-- only: srl -->
```show
title: One IS-IS frame, one link
text: Follow r1's Hello on the r1–r3 cable, and an IS-IS PDU that would need to cross r3 to reach r1.
simplifies: Only the r1–r3 and r3–r4 links are used; the 802.3, LLC and IS-IS headers are squeezed into the labels.
simulate:
  - caption: r1 sends a Hello out e1-2 in an 802.3 frame with destination Media Access Control (MAC) address 09:00:2b:00:00:05, then Logical Link Control (LLC) FE FE 03 and NLPID 0x83. There is no IP header between Ethernet and IS-IS.
    send: [{from: r1, to: r3, label: "802.3 · LLC · 0x83 IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}]
  - caption: r3 hands the frame to its IS-IS process on e1-1 and that is the end of it. With no IP destination address to look up, r3 never forwards an IS-IS frame toward r4 or anyone else.
    ports: {r3:e1-1: {text: consumed here, tone: ok}}
  - caption: For the same reason, a device beyond r3 can't aim an IS-IS PDU at r1. There is no IP address or port where r1's IS-IS listens, so r3 has nothing to route it on.
    send: [{path: [r4, r3, r1], label: "IS-IS PDU for r1", color: "#c92a2a", drop: "not routable"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: One IS-IS frame, one link
text: Follow r1's Hello on the r1–r3 cable, and an IS-IS PDU that would need to cross r3 to reach r1.
simplifies: Only the r1–r3 and r3–r4 links are used; the 802.3, LLC and IS-IS headers are squeezed into the labels.
simulate:
  - caption: r1 sends a Hello out eth2 in an 802.3 frame with destination Media Access Control (MAC) address 09:00:2b:00:00:05, then Logical Link Control (LLC) FE FE 03 and NLPID 0x83. There is no IP header between Ethernet and IS-IS.
    send: [{from: r1, to: r3, label: "802.3 · LLC · 0x83 IIH", color: "#1c7ed6"}]
  - caption: r3 hands the frame to its IS-IS process on eth1 and that is the end of it. With no IP destination address to look up, r3 never forwards an IS-IS frame toward r4 or anyone else.
    ports: {r3:eth1: {text: consumed here, tone: ok}}
  - caption: For the same reason, a device beyond r3 can't aim an IS-IS PDU at r1. There is no IP address or port where r1's IS-IS listens, so r3 has nothing to route it on.
    send: [{path: [r4, r3, r1], label: "IS-IS PDU for r1", color: "#c92a2a", drop: "not routable"}]
```
<!-- /only -->

```figure
type: header
title: "Ethernet 802.3 + Logical Link Control (LLC) + IS-IS common header"
fields:
  - {name: "Destination MAC address", bits: 48, value: "09:00:2b:00:00:05", about: "Media Access Control address: the all-IS-IS-routers multicast"}
  - {name: "Source MAC address", bits: 48, about: "Media Access Control address of the sending port"}
  - {name: "Length", bits: 16, about: "Size of the payload after this field (802.3 length, not an EtherType)"}
  - {name: "Destination Service Access Point", short: "DSAP", bits: 8, value: "0xfe", about: "Logical Link Control destination: 0xfe means OSI network layer"}
  - {name: "Source Service Access Point", short: "SSAP", bits: 8, value: "0xfe", about: "Logical Link Control source: 0xfe means OSI network layer"}
  - {name: "Control", bits: 8, value: "0x03", about: "Unnumbered Information frame: no acknowledgments at this layer"}
  - {name: "Intradomain Routing Protocol Discriminator", short: "NLPID", bits: 8, value: "0x83", highlight: true, about: "Network Layer Protocol Identifier: 0x83 means IS-IS, where IP would put its own number"}
  - {name: "Length Indicator", short: "Length", bits: 8, about: "Length of this PDU's fixed header in bytes"}
  - {name: "Version/Protocol ID Extension", short: "Version", bits: 8, value: 1, about: "IS-IS version, always 1"}
  - {name: "ID Length", bits: 8, about: "Size of System IDs in this domain; 0 means the default of 6 bytes"}
  - {name: "Reserved", bits: 3, value: 0, about: "Unused, sent as zero"}
  - {name: "PDU Type", bits: 5, about: "Which kind of PDU follows: Hello, LSP, CSNP or PSNP"}
  - {name: "Version", bits: 8, value: 1, about: "PDU version, always 1"}
  - {name: "Reserved ", bits: 8, value: 0, about: "Unused, sent as zero"}
  - {name: "Maximum Area Addresses", short: "Max Areas", bits: 8, about: "How many area addresses are allowed; 0 means the default of 3"}
```

**Router names: the NET.** IS-IS talks below IP, so a router can't use an IPv4 Router ID as its identity. Instead, every router gets a **NET**. A NET is an OSI Network Service Access Point (NSAP) address (ISO/IEC 8348) whose last byte, the selector, is `00`. (The selector value comes from ISO/IEC 10589 Table 2, IntradomainRouteingSelector; RFC 1195 §1.2 describes the parts.) A NET has four parts. Here is `r1`'s NET:

```text
49 . 0001 . 0000.0000.0001 . 00
│    │      │                 └─ NSAP Selector (NSEL): always 00 for a router
│    │      └─────────────────── System ID (6 bytes, unique across the domain)
│    └────────────────────────── Area ID (groups local routers; 0001 here)
└─────────────────────────────── Authority and Format Identifier (AFI): 49 in these labs
```

Every router in an IS-IS domain must have its own 6-byte System ID. If two routers share one, their LSPs overwrite each other and corrupt the map.

One convention is to build the System ID from the router's loopback address. They pad each octet to three digits with zeros, then regroup the twelve digits into three blocks of four. For example, `10.255.0.1` becomes `010.255.000.001`, written as `0102.5500.0001`. This lab uses sequential IDs instead (`0000.0000.0001` through `0000.0000.0004`), so you can spot each router at a glance in captures and `show` output.

The NET travels in every Hello. The System ID names the sender. The area, `49.0001`, rides in the Area Addresses Type-Length-Value (TLV) block. (A TLV is a tagged field: a type number, a length, then the value.) That is how the neighbor table gets its names:

<!-- only: srl -->
```show
title: Each Hello names its sender
text: r1 and r3 each learn the other's System ID from the Hellos on the r1–r3 link.
simplifies: One Hello each way, slowed down; the handshake states are covered by the next cards.
tables:
  "Neighbor System IDs":
    columns: [router, interface, neighbor System ID]
    rows:
      - [r1, e1-2, "-"]
      - [r3, e1-1, "-"]
simulate:
  - caption: r1's Hello carries source System ID 0000.0000.0001 and area 49.0001. r3 records the System ID against its interface e1-1.
    send: [{from: r1, to: r3, label: "IIH src 0000.0000.0001", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}]
    tables: {"Neighbor System IDs": {set: [[r3, e1-1, "0000.0000.0001"]]}}
  - caption: r3's Hello carries 0000.0000.0003, and r1 records it against e1-2. These are the names you'll see in the adjacency table and, once LSPs flow, in every router's map.
    send: [{from: r3, to: r1, label: "IIH src 0000.0000.0003", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0003", "Holding Time": "27 s"}}]
    tables: {"Neighbor System IDs": {set: [[r1, e1-2, "0000.0000.0003"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Each Hello names its sender
text: r1 and r3 each learn the other's System ID from the Hellos on the r1–r3 link.
simplifies: One Hello each way, slowed down; the handshake states are covered by the next cards.
tables:
  "Neighbor System IDs":
    columns: [router, interface, neighbor System ID]
    rows:
      - [r1, eth2, "-"]
      - [r3, eth1, "-"]
simulate:
  - caption: r1's Hello carries source System ID 0000.0000.0001 and area 49.0001. r3 records the System ID against its interface eth1.
    send: [{from: r1, to: r3, label: "IIH src 0000.0000.0001", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, Area: 49.0001, Circuit type: L2}, tag: [Source ID, Area]}]
    tables: {"Neighbor System IDs": {set: [[r3, eth1, "0000.0000.0001"]]}}
  - caption: r3's Hello carries 0000.0000.0003, and r1 records it against eth2. These are the names you'll see in the adjacency table and, once LSPs flow, in every router's map.
    send: [{from: r3, to: r1, label: "IIH src 0000.0000.0003", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0003, Area: 49.0001, Circuit type: L2}, tag: [Source ID, Area]}]
    tables: {"Neighbor System IDs": {set: [[r1, eth2, "0000.0000.0003"]]}}
```
<!-- /only -->

<!-- only: srl -->
**Levels, circuit types, and passive interfaces.** IS-IS splits routing into two levels. **Level 1 (L1)** routes inside an area. **Level 2 (L2)** is the backbone between areas. A backbone can run flat, **Level 2 only**, so every router shares one map.
<!-- /only -->
<!-- only: frr -->
**Levels, circuit types, and passive interfaces.** IS-IS splits routing into two levels. **Level 1 (L1)** routes inside an area. **Level 2 (L2)** is the backbone between areas. A backbone can run flat, **Level 2 only**, so every router shares one map. In FRR that is `is-type level-2-only`.
<!-- /only -->

<!-- only: srl -->
Each of our links is an Ethernet cable with just two routers on it. So we set the circuit type to point-to-point (P2P), which skips the election a broadcast link needs. P2P Hellos go to the Layer 2 multicast Media Access Control (MAC) address `09:00:2b:00:00:05` (*AllIntermediateSystems*, ISO/IEC 9542). Last, we mark the loopbacks `passive`. A passive interface sends no Hellos into a dead end, but its `/32` prefix still goes into the router's LSP.
<!-- /only -->
<!-- only: frr -->
Each of our links is an Ethernet cable with just two routers on it. So we set the circuit type to point-to-point (P2P) with `isis network point-to-point`, which skips the election a broadcast link needs. P2P Hellos go to the Layer 2 multicast Media Access Control (MAC) address `09:00:2b:00:00:05` (*AllIntermediateSystems*, ISO/IEC 9542). Last, we mark the loopbacks `isis passive`. A passive interface sends no Hellos into a dead end, but its `/32` prefix still goes into the router's LSP.
<!-- /only -->

Here is what those three settings do on `r1` once Task 1 is in:

<!-- only: srl -->
```show
title: Level 2, point-to-point, and a passive loopback on r1
text: r1 right after Task 1, before r3 runs IS-IS.
simplifies: Two of r1's show commands, trimmed to the columns and lines this lab sets.
scene: {type: terminal, host: "r1 (SR Linux 25.10.1)", prompt: "A:r1#", from: "isis-fundamentals-below-ip-three-way, after Task 1, SR Linux 25.10.1"}
simulate:
  - caption: Both transit interfaces run Level 2 as point-to-point circuits at metric 10. system0.0, the loopback, is in IS-IS too, at metric 0.
    run:
      cmd: show network-instance default protocols isis interface
      out: |
        | Interface Name | Oper State | Level | Circuit id |  Circuit type  | Ipv4 Metric L1/L2 |
        | ethernet-1/1.0 | up         | L2    | 2          | point-to-point | 10/10             |
        | ethernet-1/2.0 | up         | L2    | 3          | point-to-point | 10/10             |
        | system0.0      | up         | L2    | 3          | broadcast      | 0/0               |
      hl: {point-to-point: info, "0/0": ok}
  - caption: The detail view shows the difference. A transit interface is point-to-point and not passive, with a Hello every 9 s and a multiplier of 3, so its Hellos carry Holding Time 27 s. It has no adjacency yet.
    run:
      cmd: show network-instance default protocols isis interface detail
      out: |
        Interface-Name                     : ethernet-1/2.0
        Circuit                            : id 3 is point-to-point and not passive
        Hello Padding                      : disable
        Adjacencies                        : 0
        Hello Interval                     : 9
        Hello Multiplier                   : 3
      hl: {"point-to-point and not passive": info, "Hello Interval                     : 9": info, "Adjacencies                        : 0": muted}
  - caption: system0.0 is passive. No neighbor can be behind a loopback, so r1 sends no Hellos there, but its 10.255.0.1/32 still goes into r1's LSP at metric 0.
    run:
      cmd: ""
      out: |
        Interface-Name                     : system0.0
        Circuit                            : id 3 is broadcast and passive
        Ipv4 Metric                        : 0
      hl: {"broadcast and passive": ok}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Level 2, point-to-point, and a passive loopback on r1
text: r1 right after Task 1, before r3 runs IS-IS.
simplifies: Two of r1's show commands, trimmed to the lines this lab sets; the IPv6 link-local lines are left out.
scene: {type: terminal, host: "r1 (FRR)", prompt: "r1#", from: "isis-fundamentals-below-ip-three-way-frr, after Task 1, pyite/frr image"}
simulate:
  - caption: Both transit interfaces run Level 2 as point-to-point circuits. lo is in IS-IS too, as a loopback.
    run:
      cmd: show isis interface
      out: |
        Area core:
          Interface   CircId   State    Type     Level
          eth1        0x0      Up       p2p      L2
          lo          0x0      Up       loopback L2
          eth2        0x0      Up       p2p      L2
      hl: {p2p: info, loopback: ok}
  - caption: The detail view shows the difference. A transit interface is Active, with a Hello every 3 s and a hold count of 10, so its Hellos carry Holding Time 30 s. It pads its Hellos, and it has no neighbor yet.
    run:
      cmd: show isis interface detail
      out: |
        Interface: eth2, State: Up, Active, Circuit Id: 0x0
          Type: p2p, Level: L2
            Metric: 10, Active neighbors: 0
            Hello interval: 3, Holddown count: 10, Padding: yes
          IP Prefix(es):
            10.0.2.0/31
      hl: {Active: info, "Hello interval: 3, Holddown count: 10": info, "Active neighbors: 0": muted}
  - caption: lo is Passive. No neighbor can be behind a loopback, so r1 sends no Hellos there, but its 10.255.0.1/32 still goes into r1's LSP. FRR gives it metric 10, where SR Linux gives its loopback 0.
    run:
      cmd: ""
      out: |
        Interface: lo, State: Up, Passive, Circuit Id: 0x0
          Type: loopback, Level: L2
            Metric: 10
          IP Prefix(es):
            10.255.0.1/32
      hl: {Passive: ok}
```
<!-- /only -->

**The RFC 5303 three-way handshake (TLV 240).** A fiber cable can fail in one direction only. Picture `r1` still hearing `r3`'s Hellos while `r3` hears nothing from `r1`. The original ISO/IEC 10589 brought the adjacency up on `r1` anyway, and traffic sent into the dead direction was lost (blackholed). **RFC 5303** fixed this. It adds **TLV 240 (*Point-to-Point Three-Way Adjacency*)** to every Point-to-Point Intermediate System Hello (P2P IIH, PDU Type 17).

Think of a radio check: you wait for the other operator to repeat your callsign before you send traffic. In the same way, each router echoes back its neighbor's 6-byte System ID and 4-byte Extended Local Circuit ID. (The circuit ID tells apart parallel links between the same two routers.)

Inside TLV 240, a 1-byte state code counts *down* as the link gets healthier: `2 = Down`, `1 = Initializing`, `0 = Up`. The handshake takes three frames:

1. `r1` starts in `Down (2)` and sends a 5-byte TLV 240 containing only its state and local circuit ID.
2. `r3` receives it, moves to `Initializing (1)`, and replies with a 15-byte TLV 240 that echoes `r1`'s System ID and circuit ID.
3. `r1` sees its own System ID echoed back, moves to `Up (0)`, and echoes `r3`'s IDs in its next Hello. `r3` sees `Up (0)` with its own System ID, and moves to `Up (0)` as well.

Step through those three frames on the real link, watching the TLV grow from 5 to 15 bytes:

<!-- only: srl -->
```show
title: TLV 240 on the r1–r3 link
text: One real bring-up, captured on r1 e1-2 while Task 2 was committed on r3. Each router's chip is its state for the other.
simplifies: Only the Hellos that change a state; their area, protocols and address TLVs are left out. The four Hellos after r3's commit took 16 ms.
scene:
  type: ladder
  from: "isis-fundamentals-below-ip-three-way, capture on r1 e1-2, SR Linux 25.10.1"
  parties: [{r1: "r1 (SR Linux)"}, {r3: "r3 (SR Linux)"}]
start: {mark: {r1: {text: "hears no one (2)", tone: muted}, r3: {text: no IS-IS yet, tone: muted}}}
simulate:
  - caption: After Task 1, r1 sends a Hello every 9 s. Its TLV 240 is 5 bytes, State Down (2) and r1's own circuit ID, with no neighbor fields. r3 isn't running IS-IS yet, so nobody answers.
    send: [{from: r1, to: r3, label: "Hello: down, no neighbor (TLV 240, 5 B)", pdu: {proto: IS-IS L2 P2P IIH, Source ID: 0000.0000.0001, Holding Time: 27 s, TLV 240 length: 5 bytes, 3-way state: Down (2)}, tag: [3-way state]}]
  - caption: r3 commits Task 2 and sends its first Hello, also 5 bytes and Down. It hasn't heard r1 yet.
    send: [{from: r3, to: r1, label: "Hello: down, no neighbor (TLV 240, 5 B)", pdu: {proto: IS-IS L2 P2P IIH, Source ID: 0000.0000.0003, Holding Time: 27 s, TLV 240 length: 5 bytes, 3-way state: Down (2)}, tag: [3-way state]}]
    mark: {r3: {text: "hears no one (2)", tone: muted}}
  - caption: 8 ms later r1 answers. It hears r3, so it moves to Initializing, and its TLV 240 grows to 15 bytes, echoing r3's System ID and r3's circuit ID 0x00000002.
    send: [{from: r1, to: r3, label: "Hello: init, I hear 0003 (15 B)", pdu: {proto: IS-IS L2 P2P IIH, Source ID: 0000.0000.0001, TLV 240 length: 15 bytes, 3-way state: Initializing (1), Neighbor ID: 0000.0000.0003, Nbr circuit ID: "0x00000002"}, new: [3-way state, Neighbor ID, Nbr circuit ID], tag: [3-way state, Neighbor ID]}]
    mark: {r1: {text: "init: hears r3 (1)", tone: warn}}
  - caption: r3 finds its own System ID in r1's Hello. RFC 5303 takes a router that is Down and receives Initializing straight to Up, so r3 skips Initializing and echoes r1's IDs.
    send: [{from: r3, to: r1, label: "Hello: up, I hear 0001 (15 B)", pdu: {proto: IS-IS L2 P2P IIH, Source ID: 0000.0000.0003, TLV 240 length: 15 bytes, 3-way state: Up (0), Neighbor ID: 0000.0000.0001, Nbr circuit ID: "0x00000003"}, new: [3-way state, Neighbor ID], tag: [3-way state, Neighbor ID]}]
    mark: {r3: {text: "up: both hear (0)", tone: ok}}
  - caption: r1 sees Up with its own System ID, goes Up and says so. Both directions of the cable are proven, 16 ms after r3's first Hello. r1's adjacency table shows the same moment as Last transition 18:06:51.700Z.
    send: [{from: r1, to: r3, label: "Hello: up, I hear 0003 (15 B)", pdu: {proto: IS-IS L2 P2P IIH, Source ID: 0000.0000.0001, TLV 240 length: 15 bytes, 3-way state: Up (0), Neighbor ID: 0000.0000.0003}, new: [3-way state], tag: [3-way state]}]
    mark: {r1: {text: "up: both hear (0)", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: TLV 240 on the r1–r3 link
text: One real bring-up, captured on r1 eth2 while Task 2 was applied on r3. Each router's chip is its state for the other.
simplifies: Only the Hellos that change a state; their area, protocols, address and padding TLVs are left out. The four Hellos after r3's first took 150 ms.
scene:
  type: ladder
  from: "isis-fundamentals-below-ip-three-way-frr, capture on r1 eth2, pyite/frr image"
  parties: [{r1: "r1 (FRR)"}, {r3: "r3 (FRR)"}]
start: {mark: {r1: {text: "hears no one (2)", tone: muted}, r3: {text: no IS-IS yet, tone: muted}}}
simulate:
  - caption: After Task 1, r1 sends a Hello about every 3 s. Its TLV 240 is 5 bytes, State Down (2) and r1's own circuit ID, with no neighbor fields. r3 isn't running IS-IS yet, so nobody answers.
    send: [{from: r1, to: r3, label: "Hello: down, no neighbor (TLV 240, 5 B)", pdu: {proto: IS-IS L2 P2P IIH, Source ID: 0000.0000.0001, Holding Time: 30 s, TLV 240 length: 5 bytes, 3-way state: Down (2)}, tag: [3-way state]}]
  - caption: Task 2 lands on r3 and it sends its first Hello, also 5 bytes and Down. It hasn't heard r1 yet.
    send: [{from: r3, to: r1, label: "Hello: down, no neighbor (TLV 240, 5 B)", pdu: {proto: IS-IS L2 P2P IIH, Source ID: 0000.0000.0003, Holding Time: 30 s, TLV 240 length: 5 bytes, 3-way state: Down (2)}, tag: [3-way state]}]
    mark: {r3: {text: "hears no one (2)", tone: muted}}
  - caption: 49 ms later r1 answers. It hears r3, so it moves to Initializing, and its TLV 240 grows to 15 bytes, echoing r3's System ID. r1's own circuit ID is 0x00000002.
    send: [{from: r1, to: r3, label: "Hello: init, I hear 0003 (15 B)", pdu: {proto: IS-IS L2 P2P IIH, Source ID: 0000.0000.0001, TLV 240 length: 15 bytes, 3-way state: Initializing (1), Neighbor ID: 0000.0000.0003, Local circuit ID: "0x00000002"}, new: [3-way state, Neighbor ID], tag: [3-way state, Neighbor ID]}]
    mark: {r1: {text: "init: hears r3 (1)", tone: warn}}
  - caption: r3 finds its own System ID in r1's Hello. RFC 5303 takes a router that is Down and receives Initializing straight to Up, so r3 skips Initializing and echoes r1's System ID 49 ms later.
    send: [{from: r3, to: r1, label: "Hello: up, I hear 0001 (15 B)", pdu: {proto: IS-IS L2 P2P IIH, Source ID: 0000.0000.0003, TLV 240 length: 15 bytes, 3-way state: Up (0), Neighbor ID: 0000.0000.0001}, new: [3-way state, Neighbor ID], tag: [3-way state, Neighbor ID]}]
    mark: {r3: {text: "up: both hear (0)", tone: ok}}
  - caption: r1 sees Up with its own System ID, goes Up and says so in its next Hello, 52 ms later. Both directions of the cable are proven.
    send: [{from: r1, to: r3, label: "Hello: up, I hear 0003 (15 B)", pdu: {proto: IS-IS L2 P2P IIH, Source ID: 0000.0000.0001, TLV 240 length: 15 bytes, 3-way state: Up (0), Neighbor ID: 0000.0000.0003}, new: [3-way state], tag: [3-way state]}]
    mark: {r1: {text: "up: both hear (0)", tone: ok}}
```
<!-- /only -->

If one direction of the cable fails, TLV 240 keeps the adjacency from coming up:

<!-- only: srl -->
```show
title: One-way failure on r1–r3
text: Frames sent by r1 out e1-2 are lost; frames sent by r3 out e1-1 still arrive.
simplifies: One failure shown with Hellos slowed down; in reality r1 keeps re-sending every 9 s with the same result.
start:
  ports:
    r1:e1-2: {text: Down (2), tone: muted}
    r3:e1-1: {text: Down (2), tone: muted}
simulate:
  - caption: r1's Hello is lost on the broken direction of the cable, so r3 never hears r1 and stays Down.
    send: [{from: r1, to: r3, label: "TLV240: Down", color: "#c92a2a", drop: "one-way fault", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s", "3-way state": "Down"}}]
  - caption: r3's Hello still reaches r1. It says State Down and lists no neighbor, because r3 hears nobody. r1 hears r3, so r1 moves to Initializing.
    send: [{from: r3, to: r1, label: "TLV240: Down", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0003", "Holding Time": "27 s", "3-way state": "Down"}}]
    ports: {r1:e1-2: {text: Init (1), tone: warn}}
  - caption: r1 needs to see its own System ID in r3's Hello before going Up, and that never happens. r1 stays in Initializing and never sends traffic into the dead direction. Without TLV 240, r1 would have gone Up here.
    send: [{from: r3, to: r1, label: "TLV240: Down", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0003", "Holding Time": "27 s", "3-way state": "Down"}}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: One-way failure on r1–r3
text: Frames sent by r1 out eth2 are lost; frames sent by r3 out eth1 still arrive.
simplifies: One failure shown with Hellos slowed down; in reality r1 keeps re-sending every 3 s with the same result.
start:
  ports:
    r1:eth2: {text: Down (2), tone: muted}
    r3:eth1: {text: Down (2), tone: muted}
simulate:
  - caption: r1's Hello is lost on the broken direction of the cable, so r3 never hears r1 and stays Down.
    send: [{from: r1, to: r3, label: "TLV240: Down", color: "#c92a2a", drop: "one-way fault", pdu: {proto: IS-IS P2P IIH, 3-way state: Down (2), Neighbor: none}, tag: [3-way state, Neighbor]}]
  - caption: r3's Hello still reaches r1. It says State Down and lists no neighbor, because r3 hears nobody. r1 hears r3, so r1 moves to Initializing.
    send: [{from: r3, to: r1, label: "TLV240: Down", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, 3-way state: Down (2), Neighbor: none}, tag: [3-way state, Neighbor]}]
    ports: {r1:eth2: {text: Init (1), tone: warn}}
  - caption: r1 needs to see its own System ID in r3's Hello before going Up, and that never happens. r1 stays in Initializing and never sends traffic into the dead direction. Without TLV 240, r1 would have gone Up here.
    send: [{from: r3, to: r1, label: "TLV240: Down", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, 3-way state: Down (2), Neighbor: none}, tag: [3-way state, Neighbor]}]
```
<!-- /only -->

```figure
type: header
title: "TLV 240, point-to-point three-way adjacency"
note: "Layout from RFC 5303 §3.1."
fields:
  - {name: "Type", bits: 8, value: "240"}
  - {name: "Length", bits: 8, value: "15", about: "Bytes of value that follow: 1 + 4 + 6 + 4"}
  - {name: "Adjacency Three-Way State", short: "State", bits: 8, highlight: true, about: "2 Down, 1 Initializing, 0 Up"}
  - {name: "Extended Local Circuit ID", short: "Local Circuit ID", bits: 32, about: "The sender's own number for this link"}
  - {name: "Neighbor System ID", bits: 48, about: "The neighbor's System ID, echoed back"}
  - {name: "Neighbor Extended Local Circuit ID", short: "Neighbor Circuit ID", bits: 32, about: "The neighbor's circuit number, echoed back"}
```

<details class="deeper"><summary>Going deeper: a point-to-point Hello, field by field, and what the receiver checks</summary>

A point-to-point Hello (PDU Type 17) is the 8-byte common header, a 12-byte fixed part and a list
of TLVs (ISO/IEC 10589 §9.7, RFC 1195 §5):

| Field | Size | What `r1` puts in it on `r1–r3` |
|---|---|---|
| Circuit Type | 1 byte (2 bits used) | `2`: Level 2 only (1 = L1, 3 = both) |
| Source ID | 6 bytes | `0000.0000.0001` |
| Holding Time | 2 bytes | how long `r3` should wait for the next Hello |
| PDU Length | 2 bytes | the whole PDU, padding included |
| Local Circuit ID | 1 byte | the old 8-bit link number |
| TLV 1, Area Addresses | 2 + 4 bytes | `49.0001`: a 1-byte address length (`3`), then the 3-byte area |
| TLV 129, Protocols Supported | 2 + 1 byte | `0xcc`: "I route IPv4" (`0x8e` adds IPv6) |
| TLV 132, IP Interface Address | 2 + 4 bytes | `10.0.2.0`, the address `r3` will use as next hop |
| TLV 240, three-way adjacency | 2 + 5 or 15 bytes | state, circuit IDs, the neighbor once heard |
<!-- only: srl -->
| TLV 8, Padding | 2 + up to 255 bytes, repeated | nothing: SR Linux doesn't pad its Hellos by default (`hello-padding disable`); FRR pads to the Maximum Transmission Unit (MTU), next lab |
<!-- /only -->
<!-- only: frr -->
| TLV 8, Padding | 2 + up to 255 bytes, repeated | fills the frame to the Maximum Transmission Unit (MTU), next lab |
<!-- /only -->

Before a Hello touches the adjacency, the receiver runs a short list of checks, and a failure on
any one drops the Hello, so the neighbor never appears.

1. **ID Length and Maximum Area Addresses** in the common header match its own (in the captures in this series both read 0, which tcpdump decodes as 6 and 3).
2. **Authentication**, if configured, passes (`isis-operations-convergence-hmac-md5-auth`).
3. **Levels overlap**: an L2-only Hello is useless to an L1-only interface.
4. **Area**: for a Level 1 adjacency, at least one area address in TLV 1 matches. Level 2 skips this.
5. **TLV 240**: if it names a neighbor, the name must be this router (RFC 5303 §3.2).

Only then does the state table run. RFC 5303 §3.2 gives it in full:

- From Down, a Hello saying Down moves you to Initializing.
- From Down, a Hello saying Initializing moves you straight to Up.
- From Up, a Hello saying Down drops you to Initializing at once.

The odd cell is Down receiving Up: you stay Down. The neighbor is remembering an adjacency you no
longer have (you just restarted), and your Down Hellos make it start over.

</details>

**Adjacency first, database sync second.** OSPF holds a new neighbor in `ExStart`, `Exchange` and `Loading` until both databases match. IS-IS doesn't wait: it declares the adjacency `Up` the moment the three-way Hello finishes. Then the two routers sync their maps:

- Each sends Complete Sequence Numbers PDUs (CSNPs) listing its whole Link-State Database (LSDB).
- Each fetches any LSP it is missing.
- Each acknowledges the LSPs it receives with Partial Sequence Numbers PDUs (PSNPs).

<!-- only: srl -->
In `show network-instance default protocols isis adjacency`, a healthy neighbor reports `State: up`. Its `Remaining holdtime` counts down from `27 s` and resets every `9 s`, when the next Hello arrives.
<!-- /only -->
<!-- only: frr -->
In FRR's `show isis neighbor`, a healthy neighbor reports `State` `Up`. Its `Holdtime` counts down from `30` and jumps back up every `3 s`, when the next Hello arrives. FRR's defaults are a Hello every `3 s` and a multiplier of `10`. You can read them in `show isis interface` as `Hello interval: 3, Holddown count: 10`.
<!-- /only -->

Step through the sync that follows Up, and the hold timer that keeps the adjacency alive:

<!-- only: srl -->
```show
title: Up first, then CSNP, LSP and PSNP
text: The same capture on r1 e1-2, in the first four seconds after both routers went Up.
simplifies: Hellos after Up are left out; each PDU shows only the LSP entries it carries.
scene:
  type: ladder
  from: "isis-fundamentals-below-ip-three-way, capture on r1 e1-2, SR Linux 25.10.1"
  parties: [{r1: "r1 (SR Linux)"}, {r3: "r3 (SR Linux)"}]
start: {mark: {r1: {text: "up · map: r1", tone: ok}, r3: {text: "up · map: r3", tone: ok}}}
simulate:
  - caption: The adjacency is already Up. r3 at once sends its own LSP, sequence 1, and a CSNP listing the one LSP it holds. r1 sends its CSNP too, listing only r1.00-00.
    send:
      - {from: r3, to: r1, label: "r3's map (LSP r3.00-00 seq 1)", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0003.00-00, Sequence: "0x00000001", Lifetime: 1200 s}}
      - {from: r3, to: r1, label: "what I hold (CSNP): r3 seq 1", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0003.00, Entries: r3.00-00 seq 1}}
      - {from: r1, to: r3, label: "what I hold (CSNP): r1 seq 2", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0001.00, Entries: r1.00-00 seq 2}}
  - caption: Now r1 has a neighbor to advertise, so 54 ms after Up it floods a new LSP, sequence 3, whose TLV 22 lists r3 at metric 10.
    send: [{from: r1, to: r3, label: "r1's new map (LSP r1.00-00 seq 3)", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0001.00-00, Sequence: "0x00000003", IS Neighbor: 0000.0000.0003.00 m10}, new: [IS Neighbor]}]
    mark: {r3: {text: "maps: r1, r3", tone: ok}}
  - caption: r1 acknowledges r3's LSP with a PSNP. r3 sends that LSP again, and about a second after Up floods sequence 2, which now lists r1 as its neighbor.
    send:
      - {from: r1, to: r3, label: "got it (PSNP ack): r3.00-00", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0001.00, Acknowledges: r3.00-00}}
      - {from: r3, to: r1, label: "r3's map again (LSP seq 1)"}
      - {from: r3, to: r1, label: "r3's new map (LSP r3.00-00 seq 2)", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0003.00-00, Sequence: "0x00000002", IS Neighbor: 0000.0000.0001.00 m10}, new: [Sequence, IS Neighbor]}
    mark: {r1: {text: "maps: r1, r3", tone: ok}}
  - caption: Each acknowledges the other's newest LSP with a PSNP, r3 for r1 seq 3 and r1 for r3 seq 2.
    send:
      - {from: r3, to: r1, label: "got it (PSNP ack): r1 seq 3", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0003.00, Acknowledges: r1.00-00 seq 3}}
      - {from: r1, to: r3, label: "got it (PSNP ack): r3 seq 2", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0001.00, Acknowledges: r3.00-00 seq 2}}
  - caption: About 4 s after Up, r1's next CSNP lists both LSPs, r1 seq 3 and r3 seq 2, with lifetime 1197 s. The two databases match; each router runs SPF.
    send: [{from: r1, to: r3, label: "what I hold (CSNP): r1 3, r3 2", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0001.00, Entries: "r1 seq 3, r3 seq 2", Lifetime: 1197 s}}]
  - caption: The Hellos keep the adjacency alive. In r1's adjacency table, read every few seconds afterwards, Remaining holdtime showed 27 or 22 and never got near 0.
    mark: {r1: {text: "hold timer 22–27 s", tone: info}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Up first, then CSNP, LSP and PSNP
text: The same capture on r1 eth2, from the moment both routers went Up.
simplifies: Hellos after Up are left out; each PDU shows only the LSP entries it carries.
scene:
  type: ladder
  from: "isis-fundamentals-below-ip-three-way-frr, capture on r1 eth2, pyite/frr image"
  parties: [{r1: "r1 (FRR)"}, {r3: "r3 (FRR)"}]
start: {mark: {r1: {text: "up · map: r1", tone: ok}, r3: {text: "up · map: r3", tone: ok}}}
simulate:
  - caption: r3 went Up the moment r1's Initializing Hello arrived, and at once sent a CSNP listing the one LSP it holds, r3.00-00 sequence 1. r1, Up 49 ms later, sends its CSNP. It lists r1.00-00, and r3.00-00 at sequence 0, which means "I know of it but don't have it".
    send:
      - {from: r3, to: r1, label: "what I hold (CSNP): r3 seq 1", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0003, Entries: r3.00-00 seq 1}}
      - {from: r1, to: r3, label: "what I hold (CSNP): r1 1, r3 0", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0001, Entries: "r1 seq 1, r3 seq 0"}, tag: [Entries]}
  - caption: r3 sends its LSP, sequence 1, with the hostname r3. r1 acknowledges it with a PSNP 144 ms later.
    send:
      - {from: r3, to: r1, label: "r3's map (LSP r3.00-00 seq 1)", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0003.00-00, Sequence: "0x00000001", Hostname: r3, Lifetime: 1158 s}}
      - {from: r1, to: r3, label: "got it (PSNP ack): r3 seq 1", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0001, Acknowledges: r3.00-00 seq 1}}
    mark: {r1: {text: "maps: r1, r3", tone: ok}}
  - caption: About a second after Up, r3 asks for r1's LSP with a PSNP that lists it at sequence 0. r1 sends it 0.4 ms later, and r3 acknowledges it a second after that.
    send:
      - {from: r3, to: r1, label: "send me r1 (PSNP, seq 0)", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0003, Entries: r1.00-00 seq 0}}
      - {from: r1, to: r3, label: "r1's map (LSP r1.00-00 seq 1)", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0001.00-00, Sequence: "0x00000001", Hostname: r1}}
      - {from: r3, to: r1, label: "got it (PSNP ack): r1 seq 1"}
    mark: {r3: {text: "maps: r1, r3", tone: ok}}
  - caption: Both databases now hold both LSPs, and the CSNPs every 9 s agree. But neither LSP names a neighbor yet, so SPF can't use them. 32 s after Task 1, r1 floods sequence 2, whose TLV 22 lists r3; r3 acknowledges it.
    send:
      - {from: r1, to: r3, label: "r1's new map (LSP seq 2)", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0001.00-00, Sequence: "0x00000002", IS Neighbor: 0000.0000.0003.00}, new: [Sequence, IS Neighbor]}
      - {from: r3, to: r1, label: "got it (PSNP ack): r1 seq 2"}
  - caption: 32 s after Task 2, r3 does the same, with r1 in its TLV 22, and r1 acknowledges. The next CSNPs list r1 seq 2 and r3 seq 2.
    send:
      - {from: r3, to: r1, label: "r3's new map (LSP seq 2)", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0003.00-00, Sequence: "0x00000002", IS Neighbor: 0000.0000.0001.00}, new: [Sequence, IS Neighbor]}
      - {from: r1, to: r3, label: "got it (PSNP ack): r3 seq 2"}
      - {from: r1, to: r3, label: "what I hold (CSNP): r1 2, r3 2", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0001, Entries: "r1 seq 2, r3 seq 2"}}
  - caption: The Hellos keep the adjacency alive. r1's show isis neighbor for r3, read 6 s apart afterwards, showed Holdtime 30 and then 29.
    mark: {r1: {text: "hold timer 29–30 s", tone: info}}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: what a broken adjacency looks like, cause by cause</summary>

Each check above fails in its own way, and the neighbor table on each side tells you which:

| Cause | This side shows | Far side shows |
|---|---|---|
| Healthy | Up | Up |
| One-way link (fiber cut one way, unidirectional MTU drop) | Initializing | nothing, or Down |
| Level mismatch (L1-only facing L2-only) | nothing | nothing |
| Area mismatch on a Level 1 adjacency | nothing | nothing |
| One end point-to-point, the other broadcast | nothing (each ignores the other's Hello type) | nothing |
| Authentication key mismatch | nothing | nothing |
| Duplicate System ID on the two ends | nothing: FRR discards a Hello carrying its own System ID and logs `Received IIH with own sysid` | nothing |

"Nothing on both sides" is the most common case and the least informative, so look at counters and
logs next: FRR's `show isis neighbor detail` and `debug isis adj-packets`, SR Linux's per-interface
IS-IS statistics, and a capture showing whether Hellos arrive at all.

A duplicate System ID on two routers that are *not* neighbors is worse. Every adjacency comes up,
and the damage shows only in the database. The two routers keep overwriting each other's LSP, so
the shared LSP ID's sequence number keeps climbing and routes flap across the whole domain. Deriving System IDs
from unique loopbacks, as described above, is one guard.

</details>

## Bringing up the first Level 2 adjacency

Watch the three-frame RFC 5303 handshake between `r1` and `r3` before you configure either router:

```mermaid
sequenceDiagram
  participant r1
  participant r3
  r1->>r3: P2P IIH (TLV 240: Down — I hear nobody)
  r3->>r1: P2P IIH (TLV 240: Initializing — I hear r1)
  Note over r1: Sees own System ID → Up
  r1->>r3: P2P IIH (TLV 240: Up — I hear r3)
  Note over r3: Sees own System ID + Up → Up
```

<details class="deeper"><summary>Going deeper: broadcast vs P2P multicast MACs and TLV 240 fields</summary>

<!-- only: srl -->
P2P frames go to Layer 2 multicast MAC `09:00:2b:00:00:05` (*AllIntermediateSystems*). Broadcast Local Area Network (LAN) circuits use `01:80:c2:00:00:14` (L1) and `01:80:c2:00:00:15` (L2), covered in the `isis-broadcast-dis` series.
<!-- /only -->
<!-- only: frr -->
P2P frames go to Layer 2 multicast MAC `09:00:2b:00:00:05` (*AllIntermediateSystems*). Broadcast Local Area Network (LAN) circuits use `01:80:c2:00:00:14` (L1) and `01:80:c2:00:00:15` (L2), covered in the `isis-broadcast-dis-frr` series.
<!-- /only -->

Inside TLV 240, the 4-byte `Extended Local Circuit ID` distinguishes multiple parallel P2P links between the same pair of routers. When `r1` is in `Down`, TLV 240 is 5 bytes long (State + local circuit ID only); once it hears `r3`, TLV 240 expands to 15 bytes to include `r3`'s 6-byte System ID and 4-byte circuit ID.

</details>

<!-- only: srl -->
**Predict.** Before configuring `r1` and `r3`, predict three things. What Layer 2 destination address will appear in **Capture** on `r1–r3`? Which prefixes will `r1` learn from `r3`? And why `10.255.0.3/32` and `10.0.4.0/31` will have different costs on `r1`.
<!-- /only -->
<!-- only: frr -->
Step through the handshake on the `r1–r3` link, and the database sync that follows it:
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `r1` (SR Linux), configure IS-IS Level 2 instance `core` with NET `49.0001.0000.0000.0001.00`, IPv4 unicast enabled, `system0.0` passive, and both transit interfaces set to `point-to-point`:
<!-- /only -->
<!-- only: frr -->
```show
title: P2P Hello three-way handshake and LSDB sync on r1–r3
text: Live mode animates real IS-IS P2P Hellos on r1–r3 after Tasks 1 and 2. Simulate shows RFC 5303 bring-up and initial database sync.
live: {link: "r1:eth2", filter: "isis", match: HELLO, label: "P2P HELLO", color: "#1c7ed6"}
simulate:
  - caption: r1 sends a point-to-point Hello out eth2. Its TLV 240 says Down, because r1 has heard nobody on this link yet.
    send:
      - {from: r1, to: r3, label: "P2P IIH (TLV 240: Down)", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, Circuit type: L2, 3-way state: Down, Neighbor ID: none}, tag: [3-way state]}
    ports: {r3:eth1: {text: Initializing, tone: warn}}
  - caption: r3 heard r1, so it moves to Initializing and replies with r1's System ID in TLV 240. That echo tells r1 "I can hear you".
    send:
      - {from: r3, to: r1, label: "P2P IIH (TLV 240: Init)", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0003, Circuit type: L2, 3-way state: Initializing, Neighbor ID: 0000.0000.0001}, new: [3-way state, Neighbor ID], tag: [3-way state, Neighbor ID]}
    ports: {r1:eth2: {text: Up, tone: ok}}
  - caption: r1 sees its own System ID echoed, so the link works both ways and r1 goes Up. Its next Hello says Up and names r3, which brings r3 Up too.
    send:
      - {from: r1, to: r3, label: "P2P IIH (TLV 240: Up)", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, Circuit type: L2, 3-way state: Up, Neighbor ID: 0000.0000.0003}, new: [3-way state, Neighbor ID], tag: [3-way state, Neighbor ID]}
    ports: {r3:eth1: {text: Up, tone: ok}}
  - caption: With the adjacency Up, each router sends a CSNP listing the LSP headers it holds. So far that is only its own LSP.
    send:
      - {from: r1, to: r3, label: "L2 CSNP", color: "#2b8a3e", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0001, LSP entries: r1.00-00}}
      - {from: r3, to: r1, label: "L2 CSNP", color: "#2b8a3e", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0003, LSP entries: r3.00-00}}
  - caption: Each finds an LSP in the other's list that it lacks, so each sends its own LSP across.
    send:
      - {from: r1, to: r3, label: "L2 LSP r1.00-00", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, Hostname: r1, Prefix: 10.255.0.1/32}}
      - {from: r3, to: r1, label: "L2 LSP r3.00-00", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, Hostname: r3, Prefix: 10.255.0.3/32}}
  - caption: r1 acknowledges r3's LSP with a PSNP (r3 does the same for r1's). Both databases now match, and each router runs SPF.
    send:
      - {from: r1, to: r3, label: "L2 PSNP (Ack)", color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0001, Acks: r3.00-00}}
```
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols isis instance core admin-state enable
set / network-instance default protocols isis instance core level-capability L2
set / network-instance default protocols isis instance core net [ 49.0001.0000.0000.0001.00 ]
set / network-instance default protocols isis instance core ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface system0.0 passive true
set / network-instance default protocols isis instance core interface system0.0 ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/1.0 circuit-type point-to-point
set / network-instance default protocols isis instance core interface ethernet-1/1.0 ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/2.0 circuit-type point-to-point
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast admin-state enable
commit now
```
<!-- /only -->
<!-- only: frr -->
**Predict.** Before configuring `r1` and `r3`, predict three things. What Layer 2 destination address will appear in **Capture** on `r1–r3`? Which prefixes will `r1` learn from `r3`? And what total cost `r1` will show for `10.255.0.3/32` and for `10.0.4.0/31`.

**Task 1.** On `r1`, configure IS-IS Level 2 instance `core` with NET `49.0001.0000.0000.0001.00`, `lo` passive, and both transit interfaces set to `point-to-point`:

```on:r1
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis network point-to-point
exit
interface eth2
 ip router isis core
 isis network point-to-point
exit
router isis core
 net 49.0001.0000.0000.0001.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
exit
end
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0001.00
     is-type level-2-only
     passive-interface Loopback0
    interface GigabitEthernet1
     ip router isis core
     isis network point-to-point
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irs-ovrvw-cf.html
eos:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0001.00
     is-type level-2
    interface Ethernet1
     isis enable core
     isis network point-to-point
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

<!-- only: srl -->
**Task 2.** Configure the mirror image on `r3` (SR Linux) with NET `49.0001.0000.0000.0003.00`:
<!-- /only -->
<!-- only: frr -->
**Task 2.** Configure the mirror image on `r3` with NET `49.0001.0000.0000.0003.00`:
<!-- /only -->

<!-- only: srl -->
```on:r3
enter candidate
set / network-instance default protocols isis instance core admin-state enable
set / network-instance default protocols isis instance core level-capability L2
set / network-instance default protocols isis instance core net [ 49.0001.0000.0000.0003.00 ]
set / network-instance default protocols isis instance core ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface system0.0 passive true
set / network-instance default protocols isis instance core interface system0.0 ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/1.0 circuit-type point-to-point
set / network-instance default protocols isis instance core interface ethernet-1/1.0 ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/2.0 circuit-type point-to-point
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast admin-state enable
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis network point-to-point
exit
interface eth2
 ip router isis core
 isis network point-to-point
exit
router isis core
 net 49.0001.0000.0000.0003.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
exit
end
```
<!-- /only -->

Check the `r1–r3` adjacency and learned routes on `r1`:

<!-- only: srl -->
```on:r1
show network-instance default protocols isis adjacency
show network-instance default route-table ipv4-unicast summary
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show isis neighbor
show ip route isis
```
<!-- /only -->

```vendors
ios-xe:
  cmd: show isis neighbors
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-l1.html
eos:
  cmd: show isis neighbors
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

<!-- only: srl -->
```text
+----------------+--------------------+-----------------+------------+--------------+-------+--------------------------+--------------------+
| Interface Name | Neighbor System Id | Adjacency Level | Ip Address | Ipv6 Address | State |     Last transition      | Remaining holdtime |
+================+====================+=================+============+==============+=======+==========================+====================+
| ethernet-1/2.0 | 0000.0000.0003     | L2              | 10.0.2.1   | ::           | up    | 2026-11-23T06:28:18.700Z | 27                 |
+----------------+--------------------+-----------------+------------+--------------+-------+--------------------------+--------------------+
Adjacency Count: 1
```
<!-- /only -->
<!-- only: frr -->
```text
r1# show isis neighbor
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 r3                  eth2        2  Up            28       2020.2020.2020
r1# show ip route isis
IPv4 unicast VRF default:
I   10.0.2.0/31 [115/20] via 10.0.2.1, eth2 inactive, weight 1, 00:02:35
I>* 10.0.4.0/31 [115/20] via 10.0.2.1, eth2, weight 1, 00:02:35
I>* 10.255.0.3/32 [115/20] via 10.0.2.1, eth2, weight 1, 00:02:35
```
<!-- /only -->

<!-- only: srl -->
How to read each column in `show network-instance default protocols isis adjacency`:
- **`Interface Name`:** the local subinterface (`ethernet-1/2.0`) facing the neighbor.
- **`Neighbor System Id`:** the 6-byte System ID from `r3`'s NET (`0000.0000.0003`).
- **`Adjacency Level`:** `L2` because both routers are configured `level-capability L2`.
- **`Ip Address` / `Ipv6 Address`:** the neighbor's interface IPv4 address carried in TLV 132 inside its Hello (`10.0.2.1`, used as the forwarding next hop); `::` means IPv6 is not enabled.
- **`State`:** `up` confirms the RFC 5303 three-way handshake succeeded.
- **`Last transition`:** timestamp of the last state change — if this keeps resetting, the adjacency is flapping.
- **`Remaining holdtime`:** seconds left before `r1` declares `r3` dead if no Hello arrives; resets to `27` every `9 s` when `r3`'s next Hello arrives.
<!-- /only -->
<!-- only: frr -->
How to read each column in `show isis neighbor`:
- **`System Id`:** the neighbor. FRR prints the hostname (`r3`) once it has `r3`'s LSP with the Dynamic Hostname TLV 137; until then it prints the raw System ID from the NET (`0000.0000.0003`).
- **`Interface`:** the local interface facing the neighbor (`eth2`).
- **`L`:** the adjacency level, `2` because both routers are `is-type level-2-only`.
- **`State`:** `Up` confirms the RFC 5303 three-way handshake succeeded; `Initializing` means the neighbor's Hellos arrive but do not yet echo our System ID.
- **`Holdtime`:** seconds left before `r1` declares `r3` dead if no Hello arrives. It counts down from the `30 s` that `r3` stamped in its Hello and jumps back up every `3 s`.
- **`SNPA`:** the Subnetwork Point of Attachment, the neighbor's Layer 2 address. On point-to-point circuits FRR does not track the MAC address and prints the placeholder `2020.2020.2020`.
<!-- /only -->

<!-- only: srl -->
Open **Capture** on `r1–r3` with the **IS-IS** preset and click a `P2P HELLO`: you will see destination MAC `09:00:2b:00:00:05`, no IP header, and TLV 240 reporting `Adjacency State: Up (0)`.
<!-- /only -->
<!-- only: frr -->
`show isis neighbor detail` adds what the Hello carried:

- the neighbor's area (`49.0001`);
- its interface IPv4 address from TLV 132 (`10.0.2.1`), which becomes the next hop for every route through `r3`;
- `Adjacency flaps`, which counts how often this adjacency has come up. A number that keeps rising means the link is flapping.

In `show ip route isis`, `I` marks an IS-IS route, `>` the selected route and `*` the one installed in the kernel. `[115/20]` is the Administrative Distance (AD) FRR gives IS-IS (`115`) and the total IS-IS metric (`20`). The `10.0.2.0/31` entry is `inactive` because the connected route to the same link wins.

If `show ip route isis` is still empty, wait and run it again: the routes take about 30 seconds. Here is why. Each router's first LSP (sequence `1`) was built before the adjacency came up, so it names no neighbor. Shortest Path First (SPF) can't reach anything through it. FRR rebuilds an LSP at most once per `lsp-gen-interval`, 30 seconds by default. So the version that lists the neighbor (sequence `2`) follows about 30 seconds after you configured IS-IS.

When we measured it in this lab, the adjacency was `Up` 3 seconds after the configuration and the routes appeared 30 to 32 seconds after it.

Open **Capture** on `r1–r3` with the **IS-IS** preset and click a `P2P HELLO`. You will see:

- destination MAC `09:00:2b:00:00:05`, and no IP header;
- TLV 240 reporting `Adjacency State: Up (0)`;
- a run of `Padding TLV #8` blocks that fill the frame to the 1500-byte link Maximum Transmission Unit (MTU). The next lab explains why.
<!-- /only -->

### What happened

<!-- only: srl -->
As soon as `r3` committed, both routers echoed each other's System ID in TLV 240 and reached `up` in under a second. Then they swapped L2 database summaries and LSPs. That is how `r1` learned `10.255.0.3/32` at metric `10` and `10.0.4.0/31` at metric `20`. SR Linux advertises passive `system0.0` at metric `0` and transit links at metric `10`. So `r1` added `10 + 0 = 10` for `r3`'s loopback, and `10 + 10 = 20` for `r3`'s east link.

Step through the bring-up you just ran on `r1`–`r3`, from the first Hello to matching databases:

```show
title: P2P Hello three-way handshake and LSDB sync on r1–r3
text: Live mode animates real IS-IS P2P Hellos on r1–r3 after Tasks 1 and 2. Simulate steps through the RFC 5303 three-way handshake and the first database sync.
live: {link: "r1:e1-2", filter: "isis", match: HELLO, label: "P2P HELLO", color: "#1c7ed6"}
start:
  ports:
    r1:e1-2: {text: "r3: down", tone: muted}
    r3:e1-1: {text: "r1: down", tone: muted}
simulate:
  - caption: "r1 has been sending Hellos every 9 s since Task 1, unanswered. When you commit Task 2, r3 sends its first point-to-point Hello (IIH) at once, straight in an Ethernet frame to destination MAC 09:00:2b:00:00:05, no IP header. Its TLV 240 says Down: r3 hasn't heard r1 yet, so the TLV is only 5 bytes."
    send:
      - {from: r3, to: r1, label: "P2P IIH (TLV 240: Down)", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Dst MAC: "09:00:2b:00:00:05", Source ID: 0000.0000.0003, Circuit type: L2, Holding time: 27 s, 3-way state: Down, Neighbor: none yet}, tag: [Source ID, 3-way state, Holding time]}
  - caption: "r1 hears r3 and answers within milliseconds: its Hello says Initializing and names r3's System ID, 0000.0000.0003, in TLV 240 (now 15 bytes). r1 doesn't yet know whether r3 hears it."
    send:
      - {from: r1, to: r3, label: "P2P IIH (TLV 240: Init)", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, Circuit type: L2, Holding time: 27 s, 3-way state: Init, Neighbor: 0000.0000.0003}, new: [3-way state, Neighbor], tag: [3-way state, Neighbor]}
    ports: {r1:e1-2: {text: "r3: init", tone: info}}
  - caption: "r3 sees its own System ID in a Hello that says Initializing, so it goes straight from Down to Up and names r1 in its next Hello. r1 sees its own ID in a Hello that says Up, and goes Up too. In our capture the whole exchange took under 10 ms."
    send:
      - {from: r3, to: r1, label: "P2P IIH (TLV 240: Up)", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0003, Circuit type: L2, Holding time: 27 s, 3-way state: Up, Neighbor: 0000.0000.0001}, new: [3-way state, Neighbor], tag: [3-way state, Neighbor]}
    ports: {r1:e1-2: {text: "r3: up", tone: ok}, r3:e1-1: {text: "r1: up", tone: ok}}
  - caption: "Now the databases sync. Each router sends a Complete Sequence Numbers PDU (CSNP) listing every LSP header it holds, which so far is just its own."
    send:
      - {from: r1, to: r3, label: "L2 CSNP", color: "#2b8a3e", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0001, LSP entries: 1, Lists: 0000.0000.0001.00-00}, tag: [LSP entries, Lists]}
      - {from: r3, to: r1, label: "L2 CSNP", color: "#2b8a3e", at: 0.3, pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0003, LSP entries: 1, Lists: 0000.0000.0003.00-00}, tag: [LSP entries, Lists]}
  - caption: "Each sees an LSP in the other's list that it lacks, so each sends its own LSP: its hostname, its neighbor, and its prefixes."
    send:
      - {from: r1, to: r3, label: "L2 LSP r1.00-00", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0001.00-00, Hostname: r1, Neighbor: 0000.0000.0003, Prefixes: [10.255.0.1/32, 10.0.1.0/31, 10.0.2.0/31]}, tag: [LSP ID, Prefixes]}
      - {from: r3, to: r1, label: "L2 LSP r3.00-00", color: "#2b8a3e", at: 0.3, pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0003.00-00, Hostname: r3, Neighbor: 0000.0000.0001, Prefixes: [10.255.0.3/32, 10.0.2.0/31, 10.0.4.0/31]}, tag: [LSP ID, Prefixes]}
  - caption: "On a point-to-point link every LSP is acknowledged with a Partial Sequence Numbers PDU (PSNP). r1 runs SPF and installs 10.255.0.3/32 at 10 (link 10 + loopback 0) and 10.0.4.0/31 at 20 (link 10 + link 10)."
    send:
      - {from: r1, to: r3, label: "L2 PSNP (Ack)", color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0001, Acks: 0000.0000.0003.00-00}, tag: [Acks]}
      - {from: r3, to: r1, label: "L2 PSNP (Ack)", color: "#1c7ed6", at: 0.3, pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0003, Acks: 0000.0000.0001.00-00}, tag: [Acks]}
```
<!-- /only -->
<!-- only: frr -->
As soon as `r3` was configured, both routers echoed each other's System ID in TLV 240 and reached `Up` within a few seconds. Then they swapped L2 database summaries and LSPs. That is how `r1` learned `10.255.0.3/32` and `10.0.4.0/31`. FRR advertises every interface, the passive `lo` included, at metric `10`. So `r1` adds its own link cost to `r3` (`10`) to what `r3` advertises (`10`): both prefixes cost `20`.
<!-- /only -->

> **Think about it:** Suppose `r3` were configured with Area ID `49.0002` instead of `49.0001`. Would the Level 2 adjacency between `r1` and `r3` still come up? What if they were Level 1 routers?

<!-- only: srl -->
```quiz
question: "After Task 2, why does r1 learn `10.255.0.3/32` at metric 10 but `10.0.4.0/31` at metric 20?"
choices:
  - text: "r3 advertises its passive loopback at metric 0 and its transit link at metric 10, and r1 adds 10 for its own link to r3"
    correct: true
    why: "SPF adds r1's outbound link metric (10) to the prefix metric r3 advertises: 10 + 0 for the loopback, 10 + 10 for r3's east link."
  - text: "The /31 is two addresses and the /32 is one, so it costs twice as much"
    why: "Prefix length has nothing to do with metric. The difference comes from what r3 advertises for each prefix."
  - text: "10.0.4.0/31 is reached through r4, one hop further away"
    why: "r4 isn't running IS-IS yet in this lab. r1 learns 10.0.4.0/31 from r3's LSP, as a prefix attached to r3."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After Task 2, why does r1 show both `10.255.0.3/32` and `10.0.4.0/31` at metric 20?"
choices:
  - text: "FRR advertises every interface, the passive `lo` included, at metric 10, and r1 adds 10 for its own link to r3"
    correct: true
    why: "SPF adds r1's outbound link metric (10) to the prefix metric r3 advertises (10 for both), so both come to 20."
  - text: "The loopback is one hop further away than r3's link"
    why: "Both prefixes hang off r3 in its LSP; neither is further away. The equal totals come from the equal prefix metrics."
  - text: "IS-IS always adds 20 for any remote prefix"
    why: "There's no fixed charge: the total is r1's link metric plus whatever r3 advertises for the prefix."
```
<!-- /only -->

```quiz
question: "r3 is given Area ID `49.0002` while r1 keeps `49.0001`. Both stay Level 2 only. Does the r1–r3 adjacency still come up?"
choices:
  - text: "Yes: Level 2 neighbors don't need a common area"
    correct: true
    why: "Level 2 is the backbone that joins areas, so it accepts Hellos from any area. Only Level 1 needs a shared Area Address."
  - text: "No: the area is part of the NET, so the NETs no longer match"
    why: "NETs never match between two routers; their System IDs always differ. Only Level 1 compares areas."
  - text: "No: the different area changes r3's System ID"
    why: "The System ID is the separate 6-byte part, 0000.0000.0003; changing the area leaves it alone."
```

```quiz
question: "In a capture on r1–r3 you see a Hello with destination MAC address `09:00:2b:00:00:05`. What does that tell you?"
choices:
  - text: "It's a point-to-point Hello, sent to every IS-IS router on this one link"
    correct: true
    why: "09:00:2b:00:00:05 is AllIntermediateSystems, used for point-to-point IS-IS over Ethernet. Broadcast LAN Hellos use 01:80:c2:00:00:14 or 15 instead."
  - text: "It's a Level 2 LAN Hello that will be flooded across the whole backbone"
    why: "Level 2 LAN Hellos go to 01:80:c2:00:00:15. And no IS-IS frame crosses more than one link."
  - text: "It's addressed to r3's MAC address"
    why: "It's a multicast address, not r3's own MAC. Any IS-IS router on the link would accept it."
```

## Summary

- IS-IS messages go straight into Ethernet frames, with no IP header. A new address family needs only new TLVs, not
  a new protocol.
- A router's name is its NET: the area, a 6-byte System ID and a last byte of 00. The System ID must be unique, or
  two routers overwrite each other's LSPs.
- Level 1 routes inside an area, and Level 2 is the backbone between areas. This lab runs Level 2 only.
- A passive interface sends no Hellos, but its prefix still goes into the router's LSP.
- The three-way handshake in TLV 240 brings an adjacency Up only when each router has seen its own System ID in the
  other's Hello. That catches a link that works in only one direction.
- IS-IS declares the adjacency Up first, then syncs the databases with CSNPs, LSPs and PSNPs.
<!-- only: srl -->
- You configured r1 and r3, and they reached Up in under a second.
- r1 learned r3's loopback at metric 10 and r3's east link at metric 20, because SR Linux advertises its passive
  loopback at metric 0.
<!-- /only -->
<!-- only: frr -->
- You configured r1 and r3, and they reached Up within a few seconds.
- r1 learned r3's loopback and r3's east link, both at metric 20, because FRR advertises every interface at metric
  10. The routes took about 30 seconds, because FRR rebuilds an LSP at most once every 30 seconds.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Protocol Data Unit (PDU) | An IS-IS message, carried directly in an Ethernet frame | Concepts for this lab |
| Network Entity Title (NET) | A router's IS-IS name: area, System ID, and a selector byte of 00 | Concepts for this lab |
| System ID | The 6 bytes of the NET that name one router and must be unique | Concepts for this lab |
| Level 1 | Routing inside an area | Concepts for this lab |
| Level 2 | The backbone between areas | Concepts for this lab |
| Type-Length-Value (TLV) | A tagged field: a type number, a length, then the value | Concepts for this lab |
| Passive interface | An interface that sends no Hellos but whose prefix is still advertised | Concepts for this lab |
| Three-way handshake (TLV 240) | The exchange in which each router echoes the other's System ID before going Up | Concepts for this lab |
| Initializing | This router hears the neighbor, but has not yet seen itself named in the neighbor's Hello | Concepts for this lab |
| Holding Time | How long a router waits for the next Hello before it drops the neighbor | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-fundamentals-below-ip-three-way
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-fundamentals-below-ip-three-way-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

- Running below IP keeps off-link attackers from reaching IS-IS. But any device on the same Layer 2 segment can send unauthenticated P2P Hellos, form a rogue adjacency, or inject fake LSPs.
- An attacker on the segment can also send a Hello with a mismatched TLV 240 state (`Down`) to repeatedly tear down a real neighbor.
<!-- only: srl -->
- Notice it: `show network-instance default protocols isis adjacency` shows an unexpected System ID or a rapidly resetting `Last transition` timestamp.
- Stop it: mark every non-transit interface `passive` and enable cryptographic authentication on transit links (covered in the `isis-operations-convergence` series).
<!-- /only -->
<!-- only: frr -->
- Notice it: `show isis neighbor` shows an unexpected System ID, or `show isis neighbor detail` shows an adjacency whose uptime keeps resetting.
- Stop it: mark every non-transit interface `passive` and enable cryptographic authentication on transit links (covered in the `isis-operations-convergence-frr` series).
<!-- /only -->

## Further consideration

1. A carrier backbone can run a single flat Level 2 domain across hundreds of routers instead of splitting into L1 areas. What actually limits flat L2 scaling?
2. Beyond running below IP, IS-IS carries everything as TLVs inside one LSP. How does that compare with OSPF's separate Link State Advertisement (LSA) types when adding IPv6, Segment Routing and Flexible Algorithm (Flex-Algo)?

## Reference

<!-- only: srl -->
- Live capture from this lab (SR Linux 25.10.1, Dec 9 2026) on `r1:e1-2` while committing Task 2: `r3`'s first Hello with TLV 240 Down (length 5), `r1`'s Initializing reply and `r3`'s Up within 10 ms; `r1`'s Hellos are unpadded 70-byte frames (`hello-padding disable`)
<!-- /only -->
- [RFC 1195 §5](https://www.rfc-editor.org/rfc/rfc1195.html#section-5): IS-IS PDU structure and NET format
- [RFC 5303 §2–§3](https://www.rfc-editor.org/rfc/rfc5303.html#section-2): Three-way handshake motivation, TLV 240 syntax, and P2P state machine
<!-- only: srl -->
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux IS-IS instance configuration and passive loopback metric 0
<!-- /only -->
<!-- only: frr -->
- [FRRouting IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `router isis`, `net`, `is-type`, `isis network point-to-point`, `isis passive`
<!-- /only -->
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip) §9.7: the point-to-point Hello and its fixed header
- [RFC 6232 §1](https://www.rfc-editor.org/rfc/rfc6232.html#section-1): IS-IS widely used in large-scale IP networks for its scalability and fast convergence (Introduction)
- [RFC 8667](https://www.rfc-editor.org/rfc/rfc8667.html): IS-IS Extensions for Segment Routing, December 2019 (Introduction)
- [RFC 5308](https://www.rfc-editor.org/rfc/rfc5308.html): IPv6 carried in new TLVs (232 and 236), as an example of a new address family added as TLVs
- [RFC 5309 §4.1](https://www.rfc-editor.org/rfc/rfc5309.html#section-4.1): AllISs as the destination MAC address on point-to-point Ethernet
- [FRR isisd source, isis_pdu.c](https://github.com/FRRouting/frr/blob/master/isisd/isis_pdu.c): a Hello carrying the router's own System ID is discarded and logged (`Received IIH with own sysid`)
<!-- only: srl -->
- Live capture from `isis-fundamentals-below-ip-three-way-frr` (FRR 10.4.1, Dec 2026): `Area address(es) TLV #1, length: 4`, an address length byte `3` and the area `49.0001`
<!-- /only -->
<!-- only: frr -->
- [FRR isisd source, isis_constants.h and isis_lsp.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `DEFAULT_MIN_LSP_GEN_INTERVAL 30`, and `_lsp_regenerate_schedule()` waiting out that interval since the last generation
- Live output from this lab (FRR 10.4.1, Dec 2026): a capture on `r1:eth2` during Tasks 1 and 2 (TLV 1 `length: 4`, sequence-1 LSPs without TLV 22) and `show isis neighbor` / `show ip route isis` polled every 2 s
<!-- /only -->
- Vijay Gill and Jon Mitchell, ["OSPF to ISIS"](https://ripe47.ripe.net/presentations/ripe47-eof-ospf.pdf), slides for the RIPE 47 meeting, January 2004: running on Layer 2 as a security reason to choose IS-IS (Concepts, fold)
