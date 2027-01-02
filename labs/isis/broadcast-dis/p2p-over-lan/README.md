# Why point-to-point beats broadcast on two-router links

## Introduction

**Recap.** On a broadcast link, Intermediate System to Intermediate System (IS-IS) elects a
Designated Intermediate System (DIS), which speaks for the link as a pseudonode and keeps everyone in
sync with periodic summaries (`isis-reading-broadcast-dis`). The first three labs of this series,
`lan-dis-pseudonode`, `dis-election-preemption` and `dis-csnp-sync`, showed that machinery on a shared
Local Area Network (LAN) of three routers.

**The problem this lab is about.** Much Ethernet has only two routers on it: a long-haul link between
two routers, a physical LAN with only two routers attached, or a virtual LAN with only two. A
link-state protocol treats all three as broadcast, and pays the cost of a LAN without getting its
benefits. In October 2008, Request for Comments (RFC) 5309, edited by Naiming Shen and Alex Zinin, described how to run such
links as point-to-point instead ([RFC 5309 §2](https://www.rfc-editor.org/rfc/rfc5309.html#section-2)).

**Where this lab fits.** This is the last of four labs in the broadcast series. It leaves the shared
LAN alone and converts the direct cable between `r1` and `r3`. The levels reading,
`isis-reading-levels-hierarchy`, comes next.

## Before you start

- `isis-reading-broadcast-dis`: what two-router Ethernet links gain from point-to-point mode, described in Request for Comments (RFC) 5309.
<!-- only: srl -->
- `isis-broadcast-dis-dis-csnp-sync`: DIS-driven periodic Complete Sequence Numbers PDUs (CSNPs) on broadcast Local Area Networks (LANs).
<!-- /only -->
<!-- only: frr -->
- `isis-broadcast-dis-dis-csnp-sync-frr`: DIS-driven periodic Complete Sequence Numbers PDUs (CSNPs) on broadcast Local Area Networks (LANs).
<!-- /only -->
- From the fundamentals series: interface metrics, and the three-way handshake on a point-to-point link.

## Scenario

<!-- only: srl -->
The shared three-router LAN `10.0.10.0/24` is now managed by `r2` as Designated Intermediate System (DIS), with a 5-second CSNP roll call. But the direct Ethernet cable between `r1` (`e1-2`) and `r3` (`eth2`, `10.0.2.0/31`, metric `20`) still runs in the default broadcast mode, so it has a second pseudonode it doesn't need. In this lab you convert `r1–r3` to point-to-point (P2P). Then you check that its pseudonode is gone and that `h1` and `h2` still reach each other.
<!-- /only -->
<!-- only: frr -->
The shared three-router LAN `10.0.10.0/24` is now managed by `r2` as Designated Intermediate System (DIS), with a 5-second CSNP roll call. But the direct Ethernet cable between `r1` (`eth2`) and `r3` (`eth2`, `10.0.2.0/31`, metric `20`) still runs in the default `broadcast` mode, so it has a second pseudonode it doesn't need. In this lab you convert `r1–r3` to point-to-point (P2P). Then you check that its pseudonode is gone and that `h1` and `h2` still reach each other.
<!-- /only -->

| Node | Platform | Direct link (`r1–r3`) | Host access LAN |
|------|----------|-----------------------|-----------------|
<!-- only: srl -->
| `r1` | Nokia Service Router Linux (SR Linux) | `e1-2` `10.0.2.0/31` (metric `20`) | `e1-3` `192.168.1.1/24` → `h1` (`.10`) |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRRouting (FRR) | `eth2` `10.0.2.0/31` (metric `20`) | `eth3` `192.168.1.1/24` → `h1` (`.10`) |
<!-- /only -->
| `r3` | FRRouting (FRR) | `eth2` `10.0.2.1/31` (metric `20`) | `eth3` `192.168.2.1/24` → `h2` (`.10`) |

## Concepts for this lab

<!-- only: srl -->
In the first three labs of this series (`isis-broadcast-dis-dis-csnp-sync`, and reading lesson `isis-reading-broadcast-dis`), you saw how broadcast mode models a multi-router switch with a DIS, a pseudonode Link State Protocol Data Unit (LSP), and periodic CSNPs. This final lab explains why operators turn broadcast mode **off** on every two-router Ethernet link.
<!-- /only -->
<!-- only: frr -->
In the first three labs of this series (`isis-broadcast-dis-dis-csnp-sync-frr`, and reading lesson `isis-reading-broadcast-dis`), you saw how broadcast mode models a multi-router switch with a DIS, a pseudonode Link State Protocol Data Unit (LSP), and periodic CSNPs. This final lab explains why operators turn broadcast mode **off** on every two-router Ethernet link.
<!-- /only -->

<!-- only: srl -->
**Point-to-point over Ethernet (RFC 5309).** FRR's network type is `broadcast` unless you configure otherwise ([FRR docs](https://docs.frrouting.org/en/latest/isisd.html)), and in this lab SR Linux's Ethernet interface also started as `broadcast`. An Ethernet Network Interface Card (NIC) can't tell whether it is plugged into a multi-router switch or a single fiber to one neighbor. On the two-router `r1–r3` cable, that default made Intermediate System to Intermediate System (IS-IS) elect a second DIS. That DIS originates a **second pseudonode LSP** (`r3.<cid>-00`) just for one `/31` cable.
<!-- /only -->
<!-- only: frr -->
**Point-to-point over Ethernet (RFC 5309).** FRR's network type is `broadcast` unless you configure otherwise ([FRR docs](https://docs.frrouting.org/en/latest/isisd.html)). An Ethernet Network Interface Card (NIC) can't tell whether it is plugged into a multi-router switch or a single cable to one neighbor. On the two-router `r1–r3` cable, that default made Intermediate System to Intermediate System (IS-IS) elect a second DIS. That DIS originates a **second pseudonode LSP** (`r1.93-00` in this lab's runs; the circuit ID changes from run to run) just for one `/31` cable.
<!-- /only -->

**RFC 5309** describes how to use `point-to-point` on a two-router Ethernet link. It names the savings: no DIS election, flooding done as on point-to-point links instead of with periodic CSNPs, and less topology to carry ([§2](https://www.rfc-editor.org/rfc/rfc5309.html#section-2)). Three effects show up in this lab:
<!-- only: srl -->
- **Smaller Link-State Database (LSDB) and faster Shortest Path First (SPF).** The fake pseudonode vertex goes, and so does one LSP. Before conversion, `r1.00-00` points to `r3.<cid>-00`, which points to `r3.00-00`. After conversion, `r1.00-00` lists `0000.0000.0003.00` directly at metric `20`, and the extra pseudonode LSP is purged. (SR Linux `r1` lists the purged copy with checksum `0`.)
<!-- /only -->
<!-- only: frr -->
- **Smaller Link-State Database (LSDB) and faster Shortest Path First (SPF).** The fake pseudonode vertex goes, and so does one LSP. Before conversion, `r1.00-00` points to the pseudonode, which points to `r3.00-00`. After conversion, `r1.00-00` lists `0000.0000.0003.00` directly at metric `20`, and the extra pseudonode LSP is purged.
<!-- /only -->
- **Acknowledged flooding.** Periodic DIS CSNPs (up to `10 s` to notice a dropped frame) give way to a Partial Sequence Numbers PDU (PSNP) acknowledgment for each LSP. The PSNP goes out at the next PSNP interval (2 s by default in the standard and in FRR, [RFC 1142 §7.3.15.4](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.15.4)), and an LSP that stays unacknowledged is sent again every minimum LSP transmission interval (5 s by default, [§7.3.15.5](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.15.5)).
- **No DIS churn, and RFC 5303 protection.** Point-to-point trunks have no pre-emption and no pseudonode purges. They also get back the RFC 5303 three-way handshake, Type-Length-Value (TLV) 240, which catches one-way fiber cuts.

Here is what the conversion does to the map of the `r1–r3` cable:

<!-- only: srl -->
```show
title: The r1–r3 cable in the LSDB, before and after
text: The table is how SPF walks from r1 to r3 across the cable.
simplifies: Only the r1–r3 cable's entries are shown; circuit IDs written as cid.
tables:
  "SPF's walk across the r1–r3 cable":
    columns: [step, from LSP, edge, metric]
    rows:
      - ["1", r1.00-00, "→ r3.cid (pseudonode)", "20"]
      - ["2", r3.cid-00, "→ r3.00", "0"]
simulate:
  - caption: In broadcast mode the cable has a DIS (r3) and a pseudonode, so SPF needs two hops to cross one cable, and r3 keeps an extra LSP alive.
    ports: {r1:e1-2: "broadcast", r3:eth2: {text: "broadcast · DIS", tone: warn}}
  - caption: After conversion both ends exchange point-to-point Hellos with TLV 240. r1's LSP now lists 0000.0000.0003.00 directly at metric 20, and r3's lists r1.
    ports: {r1:e1-2: {text: p2p, tone: ok}, r3:eth2: {text: p2p, tone: ok}}
    send:
      - {from: r1, to: r3, label: "P2P IIH TLV 240", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}
      - {from: r3, to: r1, label: "P2P IIH TLV 240", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0003", "Holding Time": "30 s"}}
    tables: {"SPF's walk across the r1–r3 cable": {set: [["1", r1.00-00, "→ r3.00 (direct)", "20"]], del: ["2"]}}
  - caption: r3 no longer owns a pseudonode for the cable, so it purges r3.cid-00, sending the header with Remaining Lifetime 0 and no TLVs. One LSP and one SPF vertex fewer; lost LSPs on the cable are now resent after a missing PSNP instead of waiting for a CSNP.
    send: [{from: r3, to: r1, label: "r3.cid-00 lifetime 0", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.cid-00", Lifetime: "0 s", TLVs: "none (header only)"}}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: The r1–r3 cable in the LSDB, before and after
text: The table is how SPF walks from r1 to r3 across the cable.
simplifies: Only the r1–r3 cable's entries are shown; the circuit ID 93 is the one from this lab's runs.
tables:
  "SPF's walk across the r1–r3 cable":
    columns: [step, from LSP, edge, metric]
    rows:
      - ["1", r1.00-00, "→ r1.93 (pseudonode)", "20"]
      - ["2", r1.93-00, "→ r3.00", "0"]
simulate:
  - caption: In broadcast mode the cable has a DIS (r1, the higher MAC address in this lab's runs) and a pseudonode, so SPF needs two hops to cross one cable, and r1 keeps an extra LSP alive.
    ports: {r1:eth2: {text: "broadcast · DIS", tone: warn}, r3:eth2: "broadcast"}
  - caption: After conversion both ends exchange point-to-point Hellos with TLV 240. r1's LSP now lists 0000.0000.0003.00 directly at metric 20, and r3's lists r1.
    ports: {r1:eth2: {text: p2p, tone: ok}, r3:eth2: {text: p2p, tone: ok}}
    send:
      - {from: r1, to: r3, label: "P2P IIH TLV 240", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, PDU type: "17", Dest MAC: "09:00:2b:00:00:05", "3-way state": Up}}
      - {from: r3, to: r1, label: "P2P IIH TLV 240", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, PDU type: "17", Dest MAC: "09:00:2b:00:00:05", "3-way state": Up}}
    tables: {"SPF's walk across the r1–r3 cable": {set: [["1", r1.00-00, "→ r3.00 (direct)", "20"]], del: ["2"]}}
  - caption: r1 no longer owns a pseudonode for the cable, so it purges r1.93-00. FRR keeps the empty header with a countdown for a while. One LSP and one SPF vertex fewer; lost LSPs on the cable are now resent after a missing PSNP instead of waiting for a CSNP.
    send: [{from: r1, to: r3, label: "r1.93-00 lifetime 0", color: "#c92a2a", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.93-00, Lifetime: 0 s, TLVs: none}, tag: [LSP ID, Lifetime]}]
```
<!-- /only -->

**It can help on a shared switch too.** RFC 5309 notes that a provider may split a LAN with several routers into several virtual LANs (VLANs), so that each neighbor can have its own cost. Where a VLAN ends up with just two routers, IS-IS can treat it as a point-to-point link. The RFC gives a second benefit: such links can go without an Internet Protocol (IP) address of their own, borrowing one from another interface, which saves scarce addresses ([RFC 5309 §2](https://www.rfc-editor.org/rfc/rfc5309.html#section-2)).

**Both ends must match on the wire.** The two modes send different Hellos:

- A `broadcast` interface sends Level 2 LAN Hellos (PDU Type 16) to `01:80:c2:00:00:15`. They carry TLV 6, the neighbors' Media Access Control (MAC) addresses, and a `LAN ID`.
- A `point-to-point` interface sends P2P Hellos (PDU Type 17) to `09:00:2b:00:00:05`. They carry the RFC 5303 TLV 240 three-way state and no `LAN ID`.

<!-- only: srl -->
A broadcast circuit discards P2P Hellos, and a P2P circuit discards LAN Hellos (RFC 5309 §4.5 requires both). So converting only one end tears the adjacency down until the far end matches. The end you changed drops it at once. The other end drops it when a last Hello with a Holding Time of 0 arrives, as in this lab, or else when the Holding Time runs out.
<!-- /only -->
<!-- only: frr -->
A broadcast circuit discards P2P Hellos, and a P2P circuit discards LAN Hellos (RFC 5309 §4.5 requires both). So converting only one end tears down the adjacency until the far end matches.
<!-- /only -->

Step through the gap between converting `r1` and converting `r3`:

<!-- only: srl -->
```show
title: Halfway through the conversion
text: r1's end is point-to-point already; r3's end is still broadcast.
simplifies: The few seconds between the two commits stretched into steps.
start:
  ports:
    r1:e1-2: {text: p2p, tone: warn}
    r3:eth2: broadcast
simulate:
  - caption: r1 sends a point-to-point Hello (PDU type 17) to 09:00:2b:00:00:05. r3's broadcast circuit only accepts LAN Hellos, so it drops it.
    send: [{from: r1, to: r3, label: "P2P IIH", color: "#c92a2a", drop: "not a LAN Hello", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}]
  - caption: r3 sends a Level 2 LAN Hello (PDU type 16) to 01:80:c2:00:00:15. r1's point-to-point circuit drops that too. Neither router accepts the other's Hellos, so the adjacency goes down and stays down until both ends match.
    send: [{from: r3, to: r1, label: "L2 LAN IIH", color: "#c92a2a", drop: "not a P2P Hello", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0003", "Holding Time": "30 s"}}]
    ports: {r1:e1-2: {text: "p2p · Down", tone: bad}, r3:eth2: {text: "broadcast · Down", tone: bad}}
  - caption: Converting r3 as well puts both ends on the same Hello type, and the TLV 240 handshake brings the adjacency back Up.
    send:
      - {from: r3, to: r1, label: "P2P IIH: Init", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0003", "Holding Time": "30 s", "3-way state": "Init"}}
      - {from: r1, to: r3, label: "P2P IIH: Up", color: "#2b8a3e", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s", "3-way state": "Up"}}
    ports: {r1:e1-2: {text: "p2p · Up", tone: ok}, r3:eth2: {text: "p2p · Up", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Halfway through the conversion
text: r1's end is point-to-point already; r3's end is still broadcast.
simplifies: The few seconds between the two commits stretched into steps.
start:
  ports:
    r1:eth2: {text: p2p, tone: warn}
    r3:eth2: broadcast
simulate:
  - caption: r1 sends a point-to-point Hello (PDU type 17) to 09:00:2b:00:00:05. r3's broadcast circuit only accepts LAN Hellos, so it drops it.
    send: [{from: r1, to: r3, label: "P2P IIH", color: "#c92a2a", drop: "not a LAN Hello", pdu: {proto: IS-IS P2P IIH, PDU type: "17", Dest MAC: "09:00:2b:00:00:05"}}]
  - caption: r3 sends a Level 2 LAN Hello (PDU type 16) to 01:80:c2:00:00:15. r1's point-to-point circuit drops that too. Neither router accepts the other's Hellos, so the adjacency goes down and stays down until both ends match.
    send: [{from: r3, to: r1, label: "L2 LAN IIH", color: "#c92a2a", drop: "not a P2P Hello", pdu: {proto: IS-IS L2 LAN IIH, PDU type: "16", Dest MAC: "01:80:c2:00:00:15", LAN ID: 0000.0000.0001.93}}]
    ports: {r1:eth2: {text: "p2p · Down", tone: bad}, r3:eth2: {text: "broadcast · Down", tone: bad}}
  - caption: Converting r3 as well puts both ends on the same Hello type, and the TLV 240 handshake brings the adjacency back Up.
    send:
      - {from: r3, to: r1, label: "P2P IIH: Init", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, "3-way state": Initializing, Neighbor SysID: 0000.0000.0001}}
      - {from: r1, to: r3, label: "P2P IIH: Up", color: "#2b8a3e", pdu: {proto: IS-IS P2P IIH, "3-way state": Up, Neighbor SysID: 0000.0000.0003}, new: ["3-way state"]}
    ports: {r1:eth2: {text: "p2p · Up", tone: ok}, r3:eth2: {text: "p2p · Up", tone: ok}}
```
<!-- /only -->

**Never use P2P on a multi-router switch.** RFC 5303 TLV 240 only tracks one neighbor's System ID and Extended Local Circuit ID per interface. Suppose you configured `point-to-point` by mistake on a real three-router LAN like `sw1`. `r1` and `r3` would both reply to `r2` on the same interface. `r2`'s single P2P adjacency slot would bounce back and forth between them without end.

Here is that mistake played out on `sw1` (a "what if": this lab never configures it):

<!-- only: srl -->
```show
title: Point-to-point on a three-router switch
text: Suppose all three routers' sw1 interfaces were set to point-to-point.
simplifies: A what-if on the lab topology; only r2's single adjacency slot is tracked.
tables:
  "r2's one point-to-point neighbor on eth1":
    columns: [field, value]
    rows:
      - [neighbor, none]
simulate:
  - caption: r1's point-to-point Hello reaches r2 through sw1. r2 fills its one neighbor slot with r1 and echoes r1 in TLV 240.
    send: [{path: [r1, sw1, r2], label: "P2P IIH from r1", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}]
    tables: {"r2's one point-to-point neighbor on eth1": {set: [[neighbor, "r1"]]}}
  - caption: r3's Hello arrives on the same interface. TLV 240 has room for only one neighbor, so r2 swaps r1 out for r3, and r1 stops seeing itself echoed.
    send: [{path: [r3, sw1, r2], label: "P2P IIH from r3", color: "#c92a2a", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0003", "Holding Time": "30 s"}}]
    tables: {"r2's one point-to-point neighbor on eth1": {set: [[neighbor, "r3 (r1 lost)"]]}}
    ports: {r2:eth1: {text: flapping, tone: bad}}
  - caption: Then r1's next Hello swaps it back. The adjacency bounces between the two for as long as the setting stays, and routes over the LAN flap with it. A link with three or more routers needs broadcast mode.
    send: [{path: [r1, sw1, r2], label: "P2P IIH from r1", color: "#c92a2a", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}]
    tables: {"r2's one point-to-point neighbor on eth1": {set: [[neighbor, "r1 (r3 lost)"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Point-to-point on a three-router switch
text: Suppose all three routers' sw1 interfaces were set to point-to-point.
simplifies: A what-if on the lab topology; only r2's single adjacency slot is tracked.
tables:
  "r2's one point-to-point neighbor on eth1":
    columns: [field, value]
    rows:
      - [neighbor, none]
simulate:
  - caption: r1's point-to-point Hello reaches r2 through sw1. r2 fills its one neighbor slot with r1 and echoes r1 in TLV 240.
    send: [{path: [r1, sw1, r2], label: "P2P IIH from r1", color: "#1c7ed6"}]
    tables: {"r2's one point-to-point neighbor on eth1": {set: [[neighbor, "r1"]]}}
  - caption: r3's Hello arrives on the same interface. TLV 240 has room for only one neighbor, so r2 swaps r1 out for r3, and r1 stops seeing itself echoed.
    send: [{path: [r3, sw1, r2], label: "P2P IIH from r3", color: "#c92a2a"}]
    tables: {"r2's one point-to-point neighbor on eth1": {set: [[neighbor, "r3 (r1 lost)"]]}}
    ports: {r2:eth1: {text: flapping, tone: bad}}
  - caption: Then r1's next Hello swaps it back. The adjacency bounces between the two for as long as the setting stays, and routes over the LAN flap with it. A link with three or more routers needs broadcast mode.
    send: [{path: [r1, sw1, r2], label: "P2P IIH from r1", color: "#c92a2a"}]
    tables: {"r2's one point-to-point neighbor on eth1": {set: [[neighbor, "r1 (r3 lost)"]]}}
```
<!-- /only -->

```mermaid
flowchart TD
  E["Ethernet link between IS-IS routers"] --> Q{"How many routers on the link?"}
  Q -->|2| P["Point-to-point<br/>no DIS<br/>TLV 240 handshake<br/>PSNP acknowledges each LSP"]
  Q -->|"3 or more"| L["Broadcast<br/>DIS elected<br/>pseudonode LSP<br/>periodic CSNP"]
```

<details class="deeper"><summary>Going deeper: what RFC 5309 changes, and the one case it makes worse</summary>

RFC 5309 doesn't add a new message. It says: on a LAN that you *know* has exactly two routers, run
the point-to-point procedures over the Ethernet framing (§3–4). Concretely, after the change:

| | Broadcast | Point-to-point over Ethernet |
|---|---|---|
| Hello | LAN Hello, PDU 16 for Level 2, with TLV 6 | P2P Hello, PDU 17, with TLV 240 |
| Destination MAC address | `01:80:c2:00:00:15` (Level 2) | `09:00:2b:00:00:05` (AllISs recommended, §4.1) |
| DIS and pseudonode | elected, one extra LSP | none |
| LSP acknowledgment | none; DIS CSNP every 10 s | PSNP for every LSP, resend after 5 s |
| Adjacency proof | own MAC in the neighbor's TLV 6 | own System ID in the neighbor's TLV 240 |
| Link in SPF | router → pseudonode → router | router → router |

The `/31` subnet itself is unaffected: each router still advertises it in its own TLV 135.

**When the change bites.** Point-to-point assumes there is exactly one neighbor. If a provider's
Layer 2 service or a misplug ever puts a third router on the segment, the procedure has no way to
represent it: the routers fight over one adjacency, as the card above shows. And when two routers
connect *through* a switch rather than directly, losing the far router doesn't drop the local port,
so detection waits for the Holding Time either way; pair such links with Bidirectional Forwarding
Detection (`isis-operations-convergence-bfd-for-isis`).

<!-- only: srl -->
**During the change.** The end you reconfigure resets its own adjacency at once. In this lab the
far end let go at once too: as `r1` (SR Linux) switched, it sent one last LAN Hello with
`holding time: 0s`, and `r3` removed the adjacency in the same second (measured below). A router that
didn't send such a Hello would leave its neighbor holding the old adjacency until the last Holding
Time it received ran out.

So converting a live link costs one short outage per link. Operators do it one link at a time with traffic drained,
<!-- /only -->
<!-- only: frr -->
**During the change.** The end you reconfigure resets its own adjacency at once; the far end keeps
its old adjacency until the Holding Time it last received runs out, then drops it. So converting a
live link costs one short outage per link. Operators do it one link at a time with traffic drained,
<!-- /only -->
for example with the overload bit (`isis-operations-convergence-overload-bit`).

</details>

<details class="deeper"><summary>Going deeper: the two Hellos byte by byte, and the three-way handshake</summary>

Both Hellos start with the same 8-byte IS-IS common header; only the PDU Type in it differs (16 for
a Level 2 LAN Hello, 17 for a point-to-point Hello). What follows that header is where broadcast
and point-to-point really part ways. A LAN Hello carries the election: a priority and the LAN ID,
the name of the elected DIS.

```figure
type: header
title: Level 2 LAN Hello, the part after the 8-byte common header
note: "Layout from RFC 1142 §9.6 (ISO 10589 Level 2 LAN IIH)."
fields:
  - {name: Circuit Type, bits: 8, about: "1 Level 1, 2 Level 2 only, 3 both"}
  - {name: Source ID, bytes: 6, about: "the sender's System ID"}
  - {name: Holding Time, bits: 16, about: "seconds the receiver keeps the adjacency without another Hello"}
  - {name: PDU Length, bits: 16}
  - {name: R, bits: 1, about: reserved}
  - {name: Priority, bits: 7, highlight: true, about: "DIS election priority, higher wins"}
  - {name: LAN ID, bytes: 7, highlight: true, about: "the DIS's System ID plus its circuit ID"}
  - {name: TLVs, bytes: var, about: "TLV 6 lists the MAC addresses heard on the LAN"}
```

A point-to-point Hello drops both election fields. In their place is one byte, the Local Circuit ID,
the sender's own number for this interface:

```figure
type: header
title: Point-to-point Hello, the part after the 8-byte common header
note: "Layout from RFC 1142 §9.7 (ISO 10589 point-to-point IIH)."
fields:
  - {name: Circuit Type, bits: 8}
  - {name: Source ID, bytes: 6, about: "the sender's System ID"}
  - {name: Holding Time, bits: 16}
  - {name: PDU Length, bits: 16}
  - {name: Local Circuit ID, short: Circuit ID, bits: 8, highlight: true, about: "the sender's own one-byte number for this interface"}
  - {name: TLVs, bytes: var, about: "TLV 240 carries the three-way handshake"}
```

The original point-to-point Hello has a weakness: it says who *sent* it, but not who the sender has
*heard*. Each side declares the other reachable as soon as it hears a Hello. If one fiber of a pair
breaks, only the router that stops hearing Hellos notices; the other keeps its adjacency Up. Two
parallel links between the same routers make that dangerous: SPF still finds a path through the
healthy link, and the router that missed the failure keeps sending traffic down the broken
direction (RFC 5303 §1).

RFC 5303 fixes this with TLV 240, the Point-to-Point Three-Way Adjacency
option:

```figure
type: header
title: TLV 240, three-way adjacency, as r1 sends it once it has heard r3
note: "Layout from RFC 5303 §3.1."
fields:
  - {name: Type, bits: 8, value: 240}
  - {name: Length, bits: 8, about: "1 to 17 bytes of value"}
  - {name: Adjacency Three-Way State, short: State, bits: 8, value: "0 (Up)", highlight: true, about: "0 Up, 1 Initializing, 2 Down"}
  - {name: Extended Local Circuit ID, short: Ext Circuit ID, bits: 32, about: "r1's own 4-byte number for this interface"}
  - {name: Neighbor System ID, bytes: 6, value: 0000.0000.0003, highlight: true, about: "who r1 has heard"}
  - {name: Neighbor Extended Local Circuit ID, short: Nbr Ext Circuit ID, bits: 32, about: "r3's number for its end of the link"}
```

The handshake is a small table (RFC 5303 §3.2). Each router keeps a three-way state for the
adjacency and reacts to the state the neighbor reports:

| My state ↓ / neighbor reports → | Down | Initializing | Up |
|---|---|---|---|
| Down | go to Initializing | go Up | go Down (the neighbor restarted) |
| Initializing | stay Initializing | go Up | go Up |
| Up | go to Initializing | stay Up | stay Up |

On `r1–r3` after Task 1, that plays out in three Hellos:

1. `r1` has heard nothing yet, so it sends TLV 240 with state **Down** and no neighbor fields.
2. `r3` receives it. `r3` is Down and hears Down, so it moves to **Initializing** and sends its
   next Hello with state Initializing and Neighbor System ID `0000.0000.0001`.
3. `r1` receives that. `r1` checks the Neighbor System ID is its own (a Hello naming anyone else is
   thrown away), sees Initializing, and goes **Up**. Its next Hello says Up and names
   `0000.0000.0003`, and `r3` goes Up too.

The Neighbor System ID check is what catches a one-way fiber and a misplug: a router only goes Up
when the neighbor's Hello names it. It is also why a point-to-point interface on a three-router LAN
flaps, as the card above showed: TLV 240 has room for exactly one neighbor. The extended circuit ID
is 4 bytes because the 1-byte Local Circuit ID in the header runs out at 256 interfaces (RFC 5303
§2.2).

</details>

## Converting r1–r3 to point-to-point

**Predict.** Concepts showed that the cable's pseudonode goes away. After the change, the cable is one direct hop at metric `20`. Before switching `r1–r3` to `point-to-point`, predict which path `h1 → h2` will take: the shared LAN (`sw1`) or the direct `r1–r3` cable. Add up the cost of each to decide.

<!-- only: srl -->
**Task 1.** Convert the direct `r1–r3` link to `point-to-point` on **both** `r1` (`ethernet-1/2.0`) and `r3` (`eth2`):
<!-- /only -->
<!-- only: frr -->
**Task 1.** Convert the direct `r1–r3` link to `point-to-point` on **both** `r1` and `r3` (`eth2` on each):
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols isis instance core interface ethernet-1/2.0 circuit-type point-to-point
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
interface eth2
 isis network point-to-point
exit
end
```
<!-- /only -->

```on:r3
configure terminal
interface eth2
 isis network point-to-point
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     isis network point-to-point
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
eos:
  cmd: |
    interface Ethernet2
     isis network point-to-point
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Inspect the LSDB on `r2` and `r1`, and test reachability and path selection from `h1`:

```on:r2
show isis database detail
```

<!-- only: srl -->
```on:r1
show network-instance default protocols isis database
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show isis database
show ip route 192.168.2.0/24
```
<!-- /only -->

```bash on:h1
ping -c 3 10.255.0.2
traceroute -n -q1 -w1 192.168.2.10
```

<!-- only: srl -->
```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.609 ms
 2  10.0.10.3  0.406 ms
 3  192.168.2.10  0.428 ms
```
<!-- /only -->
<!-- only: frr -->
On `r1`, the old `r1–r3` pseudonode is now a purged 27-byte header, and only the LAN's pseudonode is active:

```text
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00             *    119   0x00000004  0xbb0d    1172    0/0/0
r1.03-00             *     27   0x00000001  0xe314   (1145)   0/0/0
r2.00-00                   91   0x00000004  0xf0d0    1088    0/0/0
r2.02-00                   62   0x00000001  0xdfda    1096    0/0/0
r3.00-00                  119   0x00000004  0x2994    1173    0/0/0
    5 LSPs
```

The circuit IDs (`03`, `02`) are picked per run. If you came here from the earlier labs in this series, you may also see older purged pseudonode headers from those labs' DIS changes until their lifetime runs out.

`r1` now reaches `r3` over two adjacencies of different kinds, and `show isis neighbor` shows both:

```text
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 r3                  eth1        2  Up            27       aac1.abf3.8854
 r2                  eth1        2  Up            28       aac1.ab66.c262
 r3                  eth2        2  Up            27       2020.2020.2020
```

On the LAN (`eth1`) `r3` is listed by its MAC address; on the converted cable (`eth2`) by the point-to-point placeholder `2020.2020.2020`. The route to `h2`'s subnet picks the LAN:

```text
Routing entry for 192.168.2.0/24
  Known via "isis", distance 115, metric 20, best
  Last update 00:01:04 ago
  * 10.0.10.3, via eth1, weight 1
```

```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.038 ms
 2  10.0.10.3  0.095 ms
 3  192.168.2.10  0.037 ms
```
<!-- /only -->

Run **Traceroute h1 → h2** from **Tests** and open **Capture** on `r1–r3` with the **IS-IS** preset: frames on `r1–r3` are now `P2P HELLO` (`09:00:2b:00:00:05`) instead of `L2 HELLO` (`01:80:c2:00:00:15`).

<!-- only: frr -->
Step through what changed on the `r1–r3` cable, and where `h1`'s traffic goes now:

```show
title: Converting r1–r3 from broadcast to point-to-point
text: After Task 1, Live mode shows P2P Hellos (09:00:2b:00:00:05) replacing L2 LAN Hellos (01:80:c2:00:00:15) on r1–r3.
live: {link: "r1:eth2", filter: "isis", match: "P2P HELLO", label: "P2P HELLO", color: "#1c7ed6"}
start:
  ports:
    r1:eth2: {text: p2p, tone: info}
    r3:eth2: {text: p2p, tone: info}
simulate:
  - caption: Both ends of the cable now send point-to-point Hellos to 09:00:2b:00:00:05 instead of LAN Hellos. TLV 240 says Up and names the other router, so the adjacency comes back Up with no DIS election.
    send:
      - {from: r1, to: r3, label: "P2P IIH (TLV 240: Up)", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, 3-way state: Up, Neighbor ID: 0000.0000.0003}, tag: [3-way state]}
      - {from: r3, to: r1, label: "P2P IIH (TLV 240: Up)", color: "#1c7ed6", at: 0.6, pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0003, 3-way state: Up, Neighbor ID: 0000.0000.0001}, tag: [3-way state]}
  - caption: With no DIS on the cable, r1 purges the pseudonode it ran for r1–r3 (r1.93-00 in this lab's runs, r1.03-00 in the output above) and now lists r3 directly in its own LSP. Only sw1's pseudonode is left active.
    send:
      - {from: r1, to: r3, label: "Purge r1–r3 pseudonode", color: "#c92a2a", pdu: {proto: IS-IS L2 LSP (purge), LSP ID: r1.93-00, Remaining life: 0 s}, tag: [LSP ID, Remaining life]}
  - caption: h1's traffic for 192.168.2.10 still crosses sw1. Across the LAN r1 pays 10 into the pseudonode and 0 out to r3; the direct cable costs 20. The prefix's own 10 is added either way, so the LAN wins.
    send:
      - {path: [h1, r1, sw1, r3, h2], label: "h1 → h2 via LAN (metric 20)", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}}
```

<!-- /only -->
### What happened

<!-- only: srl -->
Converting `r1–r3` to `point-to-point` purged its redundant pseudonode LSP (`r1` shows the purged copy with checksum `0`) and replaced it with a direct TLV 22 neighbor link (`0000.0000.0001.00 ↔ 0000.0000.0003.00`, metric `20`). Only one active pseudonode LSP remains — `r2.<cid>-00` for the true three-router LAN.

#### Measured: the conversion, one end at a time

We converted the link one end at a time with a capture on `r3:eth2`. Before Task 1, `r1`'s Level 2 database held five LSPs, two of them pseudonodes: `0000.0000.0002.6C-00` (the `sw1` LAN, `r2` is DIS) and `0000.0000.0003.6E-00` (this cable, `r3` is DIS; `show isis interface eth2` on `r3` said `Type: lan`, `is DIS`, `Circuit Id: 0x6e`).

**`r1` first.** The moment `r1` committed, it sent a last LAN Hello to `01:80:c2:00:00:15` with `holding time: 0s`. `r3` dropped the adjacency within the same second. From then on the two ends talked past each other:

- `r3` kept sending LAN Hellos to `01:80:c2:00:00:15` every 3 s.
- `r1` sent P2P Hellos to `09:00:2b:00:00:05` every 9 s (`holding time: 27s`), each carrying TLV 240 with `Adjacency State: Down`.

Neither accepts the other's Hello type, so the link stayed down for as long as the ends disagreed, 80 s in our run. Traffic was unaffected only because the `sw1` LAN carries it anyway.

**Then `r3`.** The three-way handshake (RFC 5303) finished in 50 ms:

```text
22:14:29.850737 r3 > 09:00:2b:00:00:05  P2P Hello  Adjacency State: Down (2)
22:14:29.852451 r1 > 09:00:2b:00:00:05  P2P Hello  Adjacency State: Initializing (1), Neighbor System-ID: 0000.0000.0003
22:14:29.897571 r3 > 09:00:2b:00:00:05  P2P Hello  Adjacency State: Up (0), Neighbor System-ID: 0000.0000.0001
22:14:29.899582 r1 > 09:00:2b:00:00:05  P2P Hello  Adjacency State: Up (0), Neighbor System-ID: 0000.0000.0003
```

Each end says `Initializing` once it sees the other's Hello. It says `Up` once it sees itself named in the other's TLV 240: proof that both directions work. Right away each end sent the other a complete CSNP listing all five LSPs. So the two databases were compared at once, without waiting for any timer. In those CSNPs `0000.0000.0003.6e-00` already had `lifetime: 0s`. `r3`, no longer DIS of anything on this cable, had purged its pseudonode.

After Task 1, `r1`'s LSP (`show isis database detail 0000.0000.0001.00-00` on `r2`) has two IS neighbors, `0000.0000.0002.6c` (the LAN pseudonode, metric 10) and `0000.0000.0003.00` (`r3` directly, metric 20), instead of a second pseudonode. `r1`'s database still lists `0000.0000.0003.6E-00`, but with checksum `0`: the purged copy, no longer used by SPF.

Step through the conversion on the wire:

```show
title: Converting r1–r3 from broadcast to point-to-point
text: After Task 1, Live mode shows P2P Hellos (09:00:2b:00:00:05) replacing L2 LAN Hellos (01:80:c2:00:00:15) on r1–r3. Simulate steps through the new handshake, the purge, and where h1's traffic goes.
live: {link: "r1:e1-2", filter: "isis", match: "P2P HELLO", label: "P2P HELLO", color: "#1c7ed6"}
simulate:
  - caption: "With both ends point-to-point, r1 and r3 stop sending LAN Hellos to 01:80:c2:00:00:15 and send point-to-point Hellos to 09:00:2b:00:00:05 instead. TLV 240's three-way handshake brings the adjacency Up; no DIS is elected on this link any more."
    send:
      - {from: r1, to: r3, label: "P2P IIH (TLV 240: Up)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Dst MAC": "09:00:2b:00:00:05", "Source ID": "0000.0000.0001", "Holding Time": "27 s", "3-way state": "Up"}, tag: ["Dst MAC", "3-way state"]}
      - {from: r3, to: r1, label: "P2P IIH (TLV 240: Up)", color: "#1c7ed6", at: 0.6, pdu: {proto: "IS-IS L2 P2P IIH", "Dst MAC": "09:00:2b:00:00:05", "Source ID": "0000.0000.0003", "Holding Time": "30 s", "3-way state": "Up"}, tag: ["Dst MAC", "3-way state"]}
  - caption: "r3 had been DIS for the r1–r3 link, so it purges that link's pseudonode LSP: the header with Remaining Lifetime 0 and no TLVs. r1 and r3 now list each other directly in TLV 22, at metric 20."
    send:
      - {from: r3, to: r1, label: "Purge r1–r3 pseudonode", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.<cid>-00", Lifetime: "0 s", TLVs: "none (header only)"}, tag: ["LSP ID", Lifetime]}
  - caption: "h1's traffic with destination address 192.168.2.10 still crosses the shared LAN: r1 pays 10 to the sw1 pseudonode, 0 from it to r3, and 10 for 192.168.2.0/24, a total of 20, against 30 over the direct cable."
    send:
      - {path: [h1, r1, sw1, r3, h2], label: "h1 → h2 via LAN (metric 20)", color: "#e8590c", pdu: {proto: ICMP Echo request, Dst address: 192.168.2.10}}
```
<!-- /only -->
<!-- only: frr -->
Converting `r1–r3` to `point-to-point` purged its extra pseudonode LSP (the `r1.03-00` header with a countdown in the output above) and replaced it with a direct TLV 22 neighbor link (`0000.0000.0001.00 ↔ 0000.0000.0003.00`, metric `20`). Only one active pseudonode LSP remains — `r2.<cid>-00` for the true three-router LAN.
<!-- /only -->

`h1 → h2` still crossed the shared LAN (`10.0.10.3`, metric `20`). `r1` pays `10` to reach the pseudonode, `0` from the pseudonode to `r3`, and `10` for `192.168.2.0/24`. That totals `20`, which beats the direct `r1–r3` link (`20 + 10 = 30`). Live forwarding proves the pseudonode's zero-cost return edge.

Step through `r1`'s choice for traffic with destination address `192.168.2.10`:

<!-- only: srl -->
```show
title: Why h1's traffic for h2 crosses sw1
text: r1 compares the LAN and the direct cable for 192.168.2.0/24.
simplifies: Only r1's two candidate paths are shown; r2's own links are left out.
start:
  ports:
    r1:e1-1: "10"
    r1:e1-2: "20"
tables:
  "r1's paths to 192.168.2.0/24":
    columns: [path, cost]
    rows:
      - [via sw1 pseudonode, "10 + 0 + 10 = 20"]
      - [via direct r1–r3 cable, "20 + 10 = 30"]
simulate:
  - caption: Across the LAN, r1 pays its own metric 10 into the pseudonode, 0 out to r3, then the 10 r3 advertises for 192.168.2.0/24.
  - caption: The direct cable costs 20 by itself, plus the same 10 for the prefix, 30 in all. The LAN wins.
  - caption: So h1's traffic for h2 leaves r1 on e1-1 into sw1, and r3 forwards it to h2. Had the pseudonode charged 10 on the way out, the LAN would cost 30 and tie with the cable.
    send: [{path: [h1, r1, sw1, r3, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Why h1's traffic for h2 crosses sw1
text: r1 compares the LAN and the direct cable for 192.168.2.0/24.
simplifies: Only r1's two candidate paths are shown; r2's own links are left out.
start:
  ports:
    r1:eth1: "10"
    r1:eth2: "20"
tables:
  "r1's paths to 192.168.2.0/24":
    columns: [path, cost]
    rows:
      - [via sw1 pseudonode, "10 + 0 + 10 = 20"]
      - [via direct r1–r3 cable, "20 + 10 = 30"]
simulate:
  - caption: Across the LAN, r1 pays its own metric 10 into the pseudonode, 0 out to r3, then the 10 r3 advertises for 192.168.2.0/24.
  - caption: The direct cable costs 20 by itself, plus the same 10 for the prefix, 30 in all. The LAN wins.
  - caption: So h1's traffic for h2 leaves r1 on eth1 into sw1, and r3 forwards it to h2. Had the pseudonode charged 10 on the way out, the LAN would cost 30 and tie with the cable.
    send: [{path: [h1, r1, sw1, r3, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
```
<!-- /only -->

<!-- only: srl -->
> **Think about it:** What would happen if you accidentally configured `circuit-type point-to-point` on a real three-router broadcast switch (`sw1`)? How would RFC 5303's TLV 240 react when two different neighbors reply on the same interface?
<!-- /only -->
<!-- only: frr -->
> **Think about it:** What would happen if you accidentally configured `isis network point-to-point` on a real three-router broadcast switch (`sw1`)? How would RFC 5303's TLV 240 react when two different neighbors reply on the same interface?
<!-- /only -->

```quiz
question: "After Task 1, why does h1's traffic for 192.168.2.10 still cross sw1 rather than the direct r1–r3 cable?"
choices:
  - text: "Across sw1 it costs 10 + 0 + 10 = 20; the cable costs 20 + 10 = 30"
    correct: true
    why: "The cable's metric is 20, while the LAN costs r1's metric 10 plus the pseudonode's 0. The prefix's own 10 is the same either way."
  - text: "Point-to-point links are always less preferred than broadcast ones"
    why: "The circuit type doesn't affect preference; only the metrics do. Lower the cable to 5 and it would win."
  - text: "The direct cable is down after the conversion"
    why: "Both ends were converted, so the adjacency came back Up. The cable is simply more expensive."
```

```quiz
question: "You convert r1's end of r1–r3 to point-to-point and get pulled away before doing r3. What happens?"
choices:
  - text: "The adjacency drops: each end throws away the other's type of Hello"
    correct: true
    why: "r1 now sends and accepts only point-to-point Hellos, r3 only LAN Hellos. Neither hears the other until both match."
  - text: "Nothing: r3 detects the change and switches automatically"
    why: "There's no negotiation of circuit type. Each end does exactly what it is configured to do."
  - text: "The adjacency stays Up but without a DIS"
    why: "An adjacency needs both routers to accept each other's Hellos, which they no longer do."
```

```quiz
question: "Why must a link with three routers on it stay in broadcast mode?"
choices:
  - text: "A point-to-point interface tracks one neighbor in TLV 240, so a second one makes it flap"
    correct: true
    why: "Point-to-point means exactly one neighbor. With two answering on the same interface, the one slot keeps swapping between them."
  - text: "Point-to-point Hellos can't cross a switch"
    why: "They cross a switch fine; 09:00:2b:00:00:05 is just a multicast address. The problem is having more than one neighbor."
  - text: "Broadcast mode gives lower metrics on shared links"
    why: "Metrics are set per interface either way. The reason is the number of neighbors, not cost."
```

## Summary

- Ethernet interfaces start in broadcast mode, so even a cable with two routers on it elects a DIS and gets a
  pseudonode LSP.
- RFC 5309 describes running such a link as point-to-point. That removes the DIS, the pseudonode and the periodic
  CSNPs that a LAN depends on.
- Each LSP is then acknowledged with a PSNP and sent again if no receipt comes. The three-way handshake in TLV 240
  also catches a fiber that works in only one direction.
- The two modes send different Hellos to different multicast addresses, and each discards the other's. Both ends
  must match, or the adjacency stays down.
- Point-to-point mode must not be used on a switch with three or more routers, because TLV 240 has room for only
  one neighbor.
- You converted both ends of the cable between r1 and r3. Its pseudonode LSP was purged, and r1's LSP now lists r3
  directly at metric 20.
- Traffic from h1 to h2 still crossed the shared LAN, which costs 20 in all against 30 over the cable.
<!-- only: srl -->
- In the measured run the link stayed down for as long as the two ends disagreed. Once r3 was converted too, the
  handshake finished in 50 ms.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Broadcast mode | The Ethernet default: LAN Hellos, a DIS and a pseudonode | Concepts for this lab |
| Point-to-point over LAN | Running a two-router Ethernet link with point-to-point procedures (RFC 5309) | Concepts for this lab |
| LAN Hello | PDU type 16 at Level 2; it carries TLV 6 and a LAN ID | Concepts for this lab |
| P2P Hello | PDU type 17; it carries TLV 240 and no LAN ID | Concepts for this lab |
| Partial Sequence Numbers PDU (PSNP) | The receipt for each LSP on a point-to-point link | Concepts for this lab |
| Three-way handshake (TLV 240) | Each router goes Up only when the neighbor's Hello names it | Concepts for this lab |
| Extended Local Circuit ID | The sender's 4-byte number for the interface, carried in TLV 240 | Concepts for this lab |
| Holding Time | How long a neighbor keeps the adjacency without hearing another Hello | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-broadcast-dis-p2p-over-lan
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-broadcast-dis-p2p-over-lan-frr
```
<!-- /only -->

## Security lens

- Leaving two-router Ethernet links in `broadcast` mode exposes them to DIS hijacking if an unauthorized tap or switch port is ever inserted on the segment, and disables RFC 5303's three-way protection against unidirectional link attacks.
- Conversely, misconfiguring one end as `point-to-point` while the other stays `broadcast` tears down the adjacency because P2P Hellos (`09:00:2b:00:00:05`) and L2 LAN Hellos (`01:80:c2:00:00:15`) never interoperate.
<!-- only: srl -->
- Notice it: `show network-instance default protocols isis interface` on SR Linux or `show isis interface` on FRR shows `broadcast` on a `/31` transit link or an unexpected extra pseudonode LSP in the LSDB.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show isis interface` shows `broadcast` on a `/31` transit link or an unexpected extra pseudonode LSP in the LSDB.
<!-- /only -->
- Stop it: enforce `point-to-point` via configuration templates on every two-router transit link and verify zero unexpected pseudonode LSPs in monitoring.

## Further consideration

1. Almost every inter-router optical link is physically point-to-point, yet Ethernet defaults to `broadcast`. What LSDB, SPF, and convergence penalties hit a 200-router backbone if `point-to-point` is forgotten on 300 transit links?
2. Why does a circuit-type mismatch (`point-to-point` vs `broadcast`) prevent an IS-IS adjacency from forming at all, even though both routers are on the same Ethernet cable and Internet Protocol (IP) subnet?

## Reference

- [RFC 5309 §2–§5](https://www.rfc-editor.org/rfc/rfc5309.html#section-3): Point-to-point operation over LAN — eliminating DIS and pseudonode LSPs; splitting a LAN into VLANs for per-neighbor costs, and unnumbered links (§2); the three kinds of two-router LAN, and the cost of treating them as broadcast (§2); edited by Naiming Shen and Alex Zinin, October 2008 (Introduction)
- [RFC 5303 §1, §2.2, §3](https://www.rfc-editor.org/rfc/rfc5303.html#section-3): why a two-way Hello misses one-way failures, TLV 240 format and the three-way state table
- [RFC 1142 §7.3.15.4, §7.3.15.5, §9.6, §9.7](https://www.rfc-editor.org/rfc/rfc1142.html): PSNP interval and LSP retransmission on point-to-point links; LAN and point-to-point IS-IS Hello layouts (the ISO 10589 text as published by the IETF)
<!-- only: srl -->
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `circuit-type point-to-point`
- Live output from this lab (Dec 2026): IS-IS Hellos, CSNPs, LSPs and PSNPs captured on `r3:eth2` while each end was converted; SR Linux and FRR LSDBs and `show isis interface eth2` on `r3` before and after
<!-- /only -->
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis network point-to-point`
