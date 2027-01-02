# IS-IS troubleshooting

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol that
runs directly on Ethernet, forms adjacencies with Hellos, floods Link State Protocol Data Units (LSPs)
and computes its paths with Shortest Path First (SPF). `isis-primer` tells where it came from, and the
five readings and five series of this module took each of those pieces apart.

**What this lab is about.** Knowing how a protocol works is one skill; finding out why it doesn't is
another. Here a network of several areas has six independent faults, and your job is to find and
repair each one from the evidence the routers give you: state tables, counters and packet captures.
Concepts gives you a method that walks the protocol from the wire up, so that each ticket takes a
few targeted commands instead of a read through every configuration.

**Where this lab fits.** This is the last lab of the IS-IS module. It follows the operations series,
ending with `isis-operations-convergence-hmac-md5-auth`, and uses everything before it.

## Before you start

<!-- only: srl -->
Finish `isis-operations-convergence-hmac-md5-auth` first. You should be comfortable diagnosing Intermediate System to Intermediate System (IS-IS) adjacencies, Link State Protocol Data Units (LSPs), multi-area levels and operational controls. You need them on both Nokia Service Router Linux (SR Linux) and FRRouting (FRR).
<!-- /only -->
<!-- only: frr -->
Finish `isis-operations-convergence-hmac-md5-auth-frr` first. You should be comfortable diagnosing Intermediate System to Intermediate System (IS-IS) adjacencies, Link State Protocol Data Units (LSPs), multi-area levels and operational controls on FRRouting (FRR).
<!-- /only -->

You should already know:

- how IS-IS frames travel on Ethernet, and how two routers form an adjacency with Hellos;
- what an LSP carries, how LSPs are flooded, and how the Shortest Path First (SPF) calculation uses them;
- what Level 1 and Level 2 are, and how a Level 1 router reaches other areas;
- how to read IS-IS show output and a packet capture.

## Scenario

An overnight maintenance window left a six-router multi-area IS-IS network badly broken. Users on `h1` (`192.168.1.10/24`) cannot reach the server on `h2` (`192.168.2.10/24`) or the branch loopback on `r6` (`10.255.0.6/32`).

All Internet Protocol (IP) addresses and physical links are up. So directly connected neighbors can ping each other across every point-to-point `/31`. Six independent IS-IS faults remain hidden across the routers. Your job is to investigate each ticket from live state, counters and packet captures, and find the root cause yourself. Then repair the network without changing the intended topology or link metrics.

<!-- only: srl -->
| Node | Platform | Role | Loopback | Intended Area | Interfaces |
|------|----------|------|----------|---------------|------------|
| `h1` | Host | Access client | — | — | `eth1` `192.168.1.10/24` (gw `192.168.1.1`) |
| `r1` | SR Linux | Level 1 (L1) access | `10.255.0.1/32` (`system0`) | `49.0001` | `e1-1` `10.0.1.0/31` → `r2`, `e1-2` `192.168.1.1/24` → `h1` |
| `r2` | SR Linux | L1/L2 border | `10.255.0.2/32` (`system0`) | `49.0001` | `e1-1` `10.0.1.1/31` → `r1` (L1), `e1-2` `10.0.2.0/31` → `r3` (L2, m10), `e1-3` `10.0.3.0/31` → `r4` (L2, m40) |
| `r3` | FRR | North L2 primary | `10.255.0.3/32` (`lo`) | `49.0002` | `eth1` `10.0.2.1/31` → `r2` (m10), `eth2` `10.0.4.0/31` → `r5` (m10) |
| `r4` | FRR | South L2 backup | `10.255.0.4/32` (`lo`) | `49.0002` | `eth1` `10.0.3.1/31` → `r2` (m40), `eth2` `10.0.5.0/31` → `r5` (m10), `eth3` `10.0.6.0/31` → `r6` (m10) |
| `r5` | FRR | East L2 edge | `10.255.0.5/32` (`lo`) | `49.0002` | `eth1` `10.0.4.1/31` → `r3` (m10), `eth2` `10.0.5.1/31` → `r4` (m10), `eth3` `192.168.2.1/24` → `h2` |
| `r6` | FRR | Branch L2 router | `10.255.0.6/32` (`lo`) | `49.0002` | `eth1` `10.0.6.1/31` → `r4` (m10) |
| `h2` | Host | Server | — | — | `eth1` `192.168.2.10/24` (gw `192.168.2.1`) |
<!-- /only -->
<!-- only: frr -->
| Node | Role | Loopback | Intended Area | Interfaces |
|------|------|----------|---------------|------------|
| `h1` | Access client | — | — | `eth1` `192.168.1.10/24` (gw `192.168.1.1`) |
| `r1` | Level 1 (L1) access | `10.255.0.1/32` | `49.0001` | `eth1` `10.0.1.0/31` → `r2`, `eth2` `192.168.1.1/24` → `h1` |
| `r2` | L1/L2 border | `10.255.0.2/32` | `49.0001` | `eth1` `10.0.1.1/31` → `r1` (L1), `eth2` `10.0.2.0/31` → `r3` (L2, m10), `eth3` `10.0.3.0/31` → `r4` (L2, m40) |
| `r3` | North L2 primary | `10.255.0.3/32` | `49.0002` | `eth1` `10.0.2.1/31` → `r2` (m10), `eth2` `10.0.4.0/31` → `r5` (m10) |
| `r4` | South L2 backup | `10.255.0.4/32` | `49.0002` | `eth1` `10.0.3.1/31` → `r2` (m40), `eth2` `10.0.5.0/31` → `r5` (m10), `eth3` `10.0.6.0/31` → `r6` (m10) |
| `r5` | East L2 edge | `10.255.0.5/32` | `49.0002` | `eth1` `10.0.4.1/31` → `r3` (m10), `eth2` `10.0.5.1/31` → `r4` (m10), `eth3` `192.168.2.1/24` → `h2` |
| `r6` | Branch L2 router | `10.255.0.6/32` | `49.0002` | `eth1` `10.0.6.1/31` → `r4` (m10) |
| `h2` | Server | — | — | `eth1` `192.168.2.10/24` (gw `192.168.2.1`) |
<!-- /only -->

<!-- only: srl -->
Connect with `labctl connect isis-troubleshooting r1`, or click any node in the topology.
<!-- /only -->
<!-- only: frr -->
All routers run FRR, and every loopback is `lo`. Area `49.0001` reaches the backbone the way you built it in `isis-levels-area-summarization-frr`. `r2` announces the whole area into Level 2 as `192.168.0.0/23`, a static discard route redistributed with metric `20`. That part of the design is intended.

Connect with `labctl connect isis-troubleshooting-frr r1`, or click any node in the topology.
<!-- /only -->

## Concepts for this lab

Troubleshooting IS-IS goes fastest when you walk the protocol's four stages in order, from the Ethernet wire up to the Forwarding Information Base (FIB). Don't start by scanning configuration files on six routers. Reading configs first invites confirmation bias, and it misses drops that happen before a frame reaches the IS-IS process. Each stage depends strictly on the one before it. So walking bottom-up isolates any fault in two or three targeted commands.

For full background, see the five module reading lessons: `isis-reading-framing-adjacencies-lsps`, `isis-reading-broadcast-dis`, `isis-reading-levels-hierarchy`, `isis-reading-ipv6-multi-topology` and `isis-reading-operations-security`.

**Stage 1: Layer 2 framing and ingress.** IS-IS doesn't ride on IP. It runs directly inside Institute of Electrical and Electronics Engineers (IEEE) 802.3 Ethernet frames. Each frame has a 3-byte Logical Link Control (LLC) header (`DSAP 0xfe`, `SSAP 0xfe`, `Control 0x03`) and Network Layer Protocol Identifier (NLPID) `0x83`. Frames go to Layer 2 multicast Media Access Control (MAC) addresses, not IP addresses: `09:00:2b:00:00:05` for point-to-point, `01:80:c2:00:00:14`/`15` for L1/L2 broadcast.

<!-- only: srl -->
So IS-IS frames differ from IPv4 Internet Control Message Protocol (ICMP) pings in both encapsulation and frame size (including Type-Length-Value (TLV) 8 padding). That means frames can be dropped at the port hardware before the IS-IS daemon ever counts them, even while small `/31` pings succeed. Always compare the physical port's ingress error counters with the IS-IS protocol PDU counters, on **both** ends of a link.
<!-- /only -->
<!-- only: frr -->
So IS-IS frames differ from IPv4 Internet Control Message Protocol (ICMP) pings in both encapsulation and frame size (including Type-Length-Value (TLV) 8 padding). That means frames can be dropped at the interface before the IS-IS daemon ever counts them, even while small `/31` pings succeed. Always compare the Linux interface counters (`ip -s link show`) with the IS-IS PDU counters (`show isis summary`), on **both** ends of a link.
<!-- /only -->

**Stage 2: Adjacency formation.** Once frames reach the IS-IS daemon, two neighbors reach `Up` only when their Hello parameters agree. Those are the circuit type (`point-to-point` vs `broadcast`) and at least one compatible level (L1 with L1, or L2 with L2). On Level 1 links they also need a shared Area Address; Level 2 ignores Area Addresses. And any configured authentication (TLV 10) must agree. Hello and hold timers do *not* need to match. Each peer counts down from the Holding Time stamped in its neighbor's Hello.

<!-- only: srl -->
On point-to-point links, Request for Comments (RFC) 5303 TLV 240 runs a three-way handshake: `Down (2) → Initializing (1) → Up (0)`. Each side moves on by echoing its neighbor's 6-byte System ID. `Initializing` on one router and zero neighbors on the other is the signature of Hellos getting through in one direction only.
<!-- /only -->
<!-- only: frr -->
On point-to-point links, Request for Comments (RFC) 5303 TLV 240 runs a three-way handshake: `Down (2) → Initializing (1) → Up (0)`. Each side moves on by echoing its neighbor's 6-byte System ID. `Initializing` on one router and no neighbor on the other is the signature of Hellos getting through in one direction only.
<!-- /only -->

On broadcast Local Area Networks (LANs), TLV 6 echoes neighbor MAC addresses instead (the Subnetwork Point of Attachment, SNPA). Routers there elect a Designated Intermediate System (DIS), and the election is pre-emptive.

<!-- only: srl -->
**Stage 3: Link-State Database (LSDB) synchronization and stability.** Once adjacencies are `Up`, routers synchronize their LSPs. They use Complete Sequence Numbers Protocol Data Units (CSNPs) and Partial Sequence Numbers PDUs (PSNPs). Each LSP is named `<System-ID>.<Pseudonode>-<Fragment>`, where `.00` is a router LSP and non-zero values are pseudonodes. Every router in the domain needs a unique System ID (6 bytes in this lab), so its LSPs don't collide with another router's.
<!-- /only -->
<!-- only: frr -->
**Stage 3: Link-State Database (LSDB) synchronization and stability.** Once adjacencies are `Up`, routers synchronize their LSPs. They use Complete Sequence Numbers PDUs (CSNPs) and Partial Sequence Numbers PDUs (PSNPs). Each LSP is named `<System-ID>.<Pseudonode>-<Fragment>`, where `.00` is a router LSP and non-zero values are pseudonodes. Every router in the domain needs a unique System ID (6 bytes in this lab), so its LSPs don't collide with another router's.
<!-- /only -->

Every LSP header carries four diagnostic signals:

- The 32-bit `SeqNumber` is a version number: higher wins, and it should stay steady on a quiet network.
- The 16-bit `Holdtime` counts down toward `0`.
- The 16-bit Fletcher `Chksum` protects the content.
- The header flags `ATT/P/OL` stand for Attached, Partition Repair and Overload.

<!-- only: srl -->
A purged LSP has a remaining lifetime of `0`. It is held for the 60-second `ZeroAgeLifetime`, then deleted. Compare `show isis database` (FRR) or `show network-instance default protocols isis database` (SR Linux) across routers. That shows at once whether the map is complete and calm.
<!-- /only -->
<!-- only: frr -->
A purged LSP shows up in FRR as a 27-byte header, with its 60-second `ZeroAgeLifetime` countdown in parentheses. Compare `show isis database` across routers. That shows at once whether the map is complete and calm.
<!-- /only -->

<details class="deeper"><summary>Going deeper: what a calm LSP header looks like over time</summary>

A healthy database still moves slowly, so learn the normal rhythm before you call anything a fault.

- **Sequence number.** The owner adds one each time it rebuilds its LSP: on any change, and on every refresh (`lsp-refresh-interval`, 900 s by default in FRR). On a quiet network a router's number therefore rises about once every 15 minutes. The International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.3.16 says the copy with the higher number wins everywhere in the area.
- **Remaining lifetime.** Each new copy starts at MaxAge (1200 s by default) and counts down on every router that holds it. The refresh resets it well before zero.
- **Checksum.** A Fletcher checksum over the LSP from the LSP ID onward, leaving out the lifetime (§7.3.11). It changes only when the content or sequence number changes.
- **Purge.** A copy that reaches lifetime 0, or that its owner withdraws, is flooded as a header with lifetime 0 and kept for ZeroAgeLifetime (60 s) so every router hears about it before it is deleted.
- **Flags.** `ATT` is set by a Level 1/Level 2 router whose Level 2 Shortest Path First (SPF) reaches another area; `OL` (overload) tells other routers not to use this router for transit (RFC 3787 §4); `P` says the router supports the optional partition repair function (ISO/IEC 10589 §7.2.10).

</details>

<!-- only: srl -->
**Stage 4: SPF and forwarding.** Every router runs Dijkstra's Shortest Path First (SPF) algorithm on its own. It works over the outbound TLV 22 neighbor metrics, and hangs TLV 135 prefixes as leaves off each router vertex. At L1/L2 borders, L1 prefixes go up into L2 automatically. L1 routers reach remote areas through the Attached (ATT) bit default route (`0.0.0.0/0`), or through RFC 5302 leaked prefixes carrying the Up/Down bit.
<!-- /only -->
<!-- only: frr -->
**Stage 4: SPF and forwarding.** Every router runs Dijkstra's Shortest Path First (SPF) algorithm on its own. It works over the outbound TLV 22 neighbor metrics, and hangs TLV 135 prefixes as leaves off each router vertex. At L1/L2 borders, L1 routers reach remote areas through the Attached (ATT) bit default route (`0.0.0.0/0`). FRR 10.4 does not copy Level 1 prefixes into Level 2 on its own.
<!-- /only -->

<!-- only: srl -->
Finally, SPF winners compete in the Routing Information Base (RIB) by Administrative Distance (AD), also called route preference: `115` on FRR, `15`/`18` on SR Linux. Only the winner enters the FIB. So a route present in the LSDB can still lose to a lower-distance route, or be excluded by an LSP header flag.
<!-- /only -->
<!-- only: frr -->
Finally, SPF winners compete in the Routing Information Base (RIB) by Administrative Distance (AD), `115` for IS-IS on FRR. Only the winner enters the FIB. So a route present in the LSDB can still lose to a lower-distance route, or be excluded by an LSP header flag.
<!-- /only -->

## Part 1 — A disciplined IS-IS diagnostic workflow

### How to isolate any IS-IS fault without guessing

Reading full configs at random wastes time when a network has several broken links. Instead, treat IS-IS as a four-stage pipeline. Frames arrive at the interface. Hellos build an adjacency. Flooding builds an identical LSDB on every router. And SPF fills the routing table.

When something is broken, find the **earliest stage** that disagrees with what you expect. Fixing a later stage never helps if an earlier stage is failing.

```mermaid
flowchart TD
  S["Symptom on a link or route"] --> L1{"Are frames reaching<br/>the IS-IS process?"}
  L1 -->|No| F1["Check port error counters<br/>and raw link capture"]
  L1 -->|Yes| L2{"Is the adjacency<br/>Up at the right level?"}
  L2 -->|No| F2["Compare Hello fields,<br/>drop counters, and config"]
  L2 -->|Yes| L3{"Is the LSDB complete<br/>and stable?"}
  L3 -->|No| F3["Inspect LSP IDs, flags,<br/>sequence numbers, TLVs"]
  L3 -->|Yes| L4["Inspect SPF route choice<br/>and forwarding table"]
```

**Predict:** Before running any commands, decide which single command on `r4` will tell you whether the `r4–r5` link is already healthy at Stage 2 (adjacency) and Stage 3 (LSDB), and how many neighbors you expect to see on `r4` at startup.

Start with one concrete example of what a healthy adjacency looks like on a working link (the `r4–r5` adjacency is already `Up` at startup so you can compare against it). On `r4`, check its current adjacencies and database:

```on:r4
show isis neighbor
show isis database
```

`r4` already has an `Up` Level 2 adjacency to `r5` (`eth2`). In `show isis neighbor`, read these columns:

<!-- only: srl -->
- `System Id` and `Interface`.
- `L`: the level, `1`, `2` or `12`.
<!-- /only -->
<!-- only: frr -->
- `System Id`: a hostname once the neighbor's LSP has arrived, a raw System ID before.
- `Interface`.
- `L`: the adjacency level.
<!-- /only -->
- `State`: `Up` or `Initializing`.
- `Holdtime`: counting down from the peer's advertised Holding Time.
<!-- only: srl -->
- `SNPA`: FRR 10.4 prints the placeholder `2020.2020.2020` on these point-to-point links, not a real MAC address.
<!-- /only -->
<!-- only: frr -->
- `SNPA`: `2020.2020.2020` on point-to-point links, the neighbor's MAC address on broadcast ones.
<!-- /only -->

In `show isis database`, learn the columns:

- `LSP ID`: `*` marks the local router.
- `SeqNumber`: stable, not racing upward.
<!-- only: srl -->
- `Chksum`: non-zero for active LSPs.
<!-- /only -->
<!-- only: frr -->
- `Chksum`.
<!-- /only -->
- `Holdtime`: counting down.
- `ATT/P/OL`: the flags byte.

The database is not yet a clean baseline. With most backbone links down, `r4` holds only a few LSPs, and they may not all look calm. Note what you see, and come back to it in Part 3. Every broken link and route in this lab differs from a healthy state in a specific, observable way.

```show
title: The four stages on the healthy r4–r5 link
text: Step through how r4 and r5 got from first Hello to routes, and which view shows each stage. Simulated.
tables:
  "Triage by stage":
    columns: [stage, healthy sign, where to look]
    rows: []
  "r5: IS-IS neighbors":
    columns: [neighbor, interface, level, state]
    rows: []
simulate:
  - caption: "Stage 1, frames. r4 sends a point-to-point IS-IS Hello (IIH) on eth2. It is an Ethernet frame to the multicast MAC 09:00:2b:00:00:05, not an IP packet, so a working ping proves nothing about it. Its 3-way state is Down: r4 has not heard r5 yet."
    send:
      - path: [r4, r5]
        label: "P2P IIH, Down"
        color: "#1c7ed6"
        pdu: {proto: IS-IS P2P IIH, Dst MAC: "09:00:2b:00:00:05", Circuit type: L2, Source ID: 0000.0000.0004, 3-way state: Down}
    tables:
      "Triage by stage": {set: [["1 · frames", "both ends count IIHs in", "interface counters and IS-IS PDU counters, both ends"]]}
  - caption: "Stage 2, adjacency. r5 accepts the Hello, lists r4 as Initializing, and answers in that state, naming r4's System ID as its neighbor (RFC 5303 TLV 240)."
    send:
      - path: [r5, r4]
        label: "P2P IIH, Init"
        color: "#1c7ed6"
        pdu: {proto: IS-IS P2P IIH, Dst MAC: "09:00:2b:00:00:05", Circuit type: L2, Source ID: 0000.0000.0005, 3-way state: Initializing, Neighbor ID: 0000.0000.0004}
        new: [3-way state, Neighbor ID]
    tables:
      "r5: IS-IS neighbors": {set: [[r4, eth2, "2", Initializing]]}
  - caption: "r4 sees its own System ID echoed and goes Up; its next Hello says Up and names r5, and r5 goes Up too. One side at Initializing and the other with no neighbor at all means Hellos are getting through in one direction only."
    send:
      - path: [r4, r5]
        label: "P2P IIH, Up"
        color: "#2b8a3e"
        pdu: {proto: IS-IS P2P IIH, Dst MAC: "09:00:2b:00:00:05", Circuit type: L2, Source ID: 0000.0000.0004, 3-way state: Up, Neighbor ID: 0000.0000.0005}
        new: [3-way state, Neighbor ID]
    tables:
      "r5: IS-IS neighbors": {set: [[r4, eth2, "2", Up]]}
      "Triage by stage": {set: [["2 · adjacency", "Up at the intended level", "show isis neighbor, both ends"]]}
  - caption: "Stage 3, database. Both send a Complete Sequence Numbers PDU (CSNP) listing every LSP they hold; each sends the Link State PDUs (LSPs) the other lacks, which are acknowledged with Partial Sequence Numbers PDUs (PSNPs). r4's own LSP lists its neighbors and their metrics (TLV 22)."
    send:
      - {path: [r4, r5], label: CSNP, color: "#1c7ed6"}
      - {path: [r5, r4], label: CSNP, color: "#1c7ed6", at: 0.3}
      - path: [r4, r5]
        label: LSP
        color: "#2b8a3e"
        at: 1.2
        pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0004.00-00, IS reach: "r5 m10"}
      - {path: [r5, r4], label: PSNP, color: "#2b8a3e", at: 2.2}
    tables:
      "Triage by stage": {set: [["3 · LSDB", "same LSPs everywhere, headers calm", "show isis database on several routers"]]}
  - caption: "Stage 4, SPF and forwarding. r4 runs SPF over the LSPs it holds and installs r5's prefixes, such as 10.255.0.5/32 and 192.168.2.0/24, via r5. Check them in the routing table, then with a traceroute."
    tables:
      "Triage by stage": {set: [["4 · SPF & FIB", "routes via the expected next hop", "show ip route isis, traceroute"]]}
```

<!-- only: srl -->
```show
title: A healthy adjacency, as r5 shows it
text: r5 a minute after the lab starts. Its one Up adjacency, to r4 on eth2, is the reference to compare a broken link against.
simplifies: The output as printed; only the columns Part 1 names are highlighted.
scene: {type: terminal, host: "r5 (FRR 10.4)", prompt: "r5#", from: "isis-troubleshooting, at startup, FRR 10.4.1"}
simulate:
  - caption: "One line per neighbor. System Id shows r4 by name, because r4's LSP (with its hostname) has reached r5. L 2 is the level, State Up means the three-way handshake is done, and Holdtime counts down from the 30 s r4 stamps in its Hellos."
    run:
      cmd: show isis neighbor
      out: |
        Area core:
         System Id           Interface   L  State         Holdtime SNPA
         r4                  eth2        2  Up            29       2020.2020.2020
      hl: {"r4": info, "Up": ok, "29": info}
  - caption: "SNPA 2020.2020.2020 is FRR's placeholder on point-to-point links, not a MAC address. On a broken link, compare each column with this line: a missing line, Initializing instead of Up, or the wrong level each point at a different stage."
```
<!-- /only -->
<!-- only: frr -->
```show
title: A healthy adjacency, as r5 shows it
text: r5 with every ticket fixed. Its Up adjacency to r4 on eth2 is the reference to compare a broken link against.
simplifies: Trimmed to the header and r4's line; only the columns Part 1 names are highlighted.
scene: {type: terminal, host: "r5 (FRR)", prompt: "r5#", from: "isis-troubleshooting-frr, after all six tasks, pyite/frr image"}
simulate:
  - caption: "One line per neighbor. System Id shows r4 by name, because r4's LSP (with its hostname) has reached r5. L 2 is the level, State Up means the three-way handshake is done, and Holdtime counts down from the 30 s r4 stamps in its Hellos."
    run:
      cmd: show isis neighbor
      out: |
        Area core:
         System Id           Interface   L  State         Holdtime SNPA
         r4                  eth2        2  Up            28       2020.2020.2020
      hl: {"r4": info, "Up": ok, "28": info}
  - caption: "SNPA 2020.2020.2020 is FRR's placeholder on point-to-point links, not a MAC address. On a broken link, compare each column with this line: a missing line, Initializing instead of Up, or the wrong level each point at a different stage."
```
<!-- /only -->

```show
title: Live IS-IS PDUs on r4–r5
text: "One dot per real IS-IS Hello on r4–r5, an adjacency that is Up at startup. Use its Hellos as the reference, then open Capture with the IS-IS preset on a broken link and compare."
live: {link: "r4:eth2", filter: "isis", match: "Hello", label: IIH, color: "#1c7ed6"}
```

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: side-by-side diagnostic commands on SR Linux and FRR</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: FRR commands for each stage</summary>
<!-- /only -->

<!-- only: srl -->
| What to inspect | SR Linux | FRR |
|---|---|---|
| Instance summary & NET (Network Entity Title) | `show network-instance default protocols isis summary` | `show isis summary` |
| Neighbor / adjacency state | `show network-instance default protocols isis adjacency` | `show isis neighbor detail` |
| Interface settings & stats | `show network-instance default protocols isis interface <if> detail` | `show isis interface <if>` |
| Port ingress error counters | `info from state interface ethernet-1/X statistics` | `show interface <if>` |
| LSDB headers & flags | `show network-instance default protocols isis database` | `show isis database` |
| Full LSP TLVs (Type-Length-Values) | `info from state network-instance default protocols isis instance core level 2 link-state-database` | `show isis database detail` |
| Learned IS-IS routes | `show network-instance default route-table ipv4-unicast summary` | `show ip route isis` |
<!-- /only -->
<!-- only: frr -->
| What to inspect | FRR command |
|---|---|
| Instance summary, Network Entity Title (NET) and PDU counters | `show isis summary` |
| Neighbor and adjacency state | `show isis neighbor detail` |
| Interface settings | `show isis interface <if>` |
| Linux interface state and counters | `ip -s link show <if>` (in a shell) |
| LSDB headers and flags | `show isis database` |
| Full LSP Type-Length-Values (TLVs) | `show isis database detail` |
| Learned IS-IS routes | `show ip route isis` |
| Running IS-IS configuration | `show running-config isisd` |
<!-- /only -->

Remember that **Flows → History** records control-plane packets on every link from startup, and **Capture** lets you inspect live Protocol Data Units (PDUs) on any wire.

</details>

## Part 2 — Adjacency tickets (Tasks 1–4)

Four links have working Layer 3 connectivity: connected `/31` pings succeed. Yet they fail to form the required IS-IS adjacency. Work through each ticket the same way. Check neighbor state on **both** ends, and inspect PDU and interface drop counters. Open **Capture** if the tables alone don't explain what is being rejected.

```show
title: Healthy IS-IS control plane across the backbone
text: "Simulate shows the target topology once all six tickets are resolved: L1 on r1–r2, L2 across r2–r6, and h1 ↔ h2 taking the primary north path r2–r3–r5."
simulate:
  - {from: r1, to: r2, label: "L1 IIH (Area 49.0001)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r3, label: "L2 IIH (primary)", at: 0.8, color: "#2b8a3e"}
  - {from: r3, to: r5, label: "L2 IIH (primary)", at: 1.5, color: "#2b8a3e"}
  - {from: r2, to: r4, label: "L2 IIH (backup)", at: 2.0, color: "#1c7ed6"}
  - {from: r4, to: r6, label: "L2 IIH (branch)", at: 2.4, color: "#1c7ed6"}
  - {path: [h1, r1, r2, r3, r5, h2], label: "h1 → h2 via north path", at: 3.4, color: "#e8590c"}
```

**Predict:** Before inspecting the four down links, list at least four distinct reasons an IS-IS adjacency can fail even when `/31` IP pings work on the link, and predict which counter or table would reveal each one.

<!-- only: srl -->
**Task 1.** **Ticket 1 — West access link (`r1–r2`):** `h1` cannot reach anything beyond its gateway `r1`, and `r1` shows zero neighbors on `ethernet-1/1.0`. Investigate `r1` and `r2`, and find why the Level 1 adjacency will not form. Repair it so `r1` and `r2` reach `up` at Level 1.
<!-- /only -->
<!-- only: frr -->
**Task 1.** **Ticket 1 — West access link (`r1–r2`):** `h1` cannot reach anything beyond its gateway `r1`, and `r1` shows no IS-IS neighbor on `eth1`. Investigate `r1` and `r2`, and find why the Level 1 adjacency will not form. Repair it so `r1` and `r2` reach `Up` at Level 1.
<!-- /only -->

Start your investigation on both sides:

<!-- only: srl -->
```on:r1
show network-instance default protocols isis summary
show network-instance default protocols isis adjacency
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show isis summary
show isis neighbor
```
<!-- /only -->

<!-- only: srl -->
```on:r2
show network-instance default protocols isis summary
show network-instance default protocols isis adjacency
```
<!-- /only -->
<!-- only: frr -->
```on:r2
show isis summary
show isis neighbor
```
<!-- /only -->

<!-- only: srl -->
**Task 2.** **Ticket 2 — North-west backbone link (`r2–r3`):** `r2` (`e1-2`) and `r3` (`eth1`) should form a Level 2 backbone adjacency with metric `10`. But no neighbor appears on either side. Investigate `r2` and `r3`, and bring the Level 2 adjacency to `up`.
<!-- /only -->
<!-- only: frr -->
**Task 2.** **Ticket 2 — North-west backbone link (`r2–r3`):** `r2` (`eth2`) and `r3` (`eth1`) should form a Level 2 backbone adjacency with metric `10`. But no neighbor appears on either side. Investigate `r2` and `r3`, and bring the Level 2 adjacency to `Up`.
<!-- /only -->

<!-- only: srl -->
```on:r2
show network-instance default protocols isis interface ethernet-1/2.0 detail
```
<!-- /only -->
<!-- only: frr -->
```on:r2
show isis interface eth2
```
<!-- /only -->

<!-- only: srl -->
```on:r3
show isis summary
show running-config
```
<!-- /only -->
<!-- only: frr -->
```on:r3
show isis summary
show isis interface eth1
```
<!-- /only -->

<!-- only: srl -->
**Task 3.** **Ticket 3 — North-east backbone link (`r3–r5`):** Even once `r3` joins the Level 2 backbone, the link between `r3` (`eth2`) and `r5` (`eth1`) stays down, and PDU drop counters climb. Investigate `r3` and `r5`, and identify what is rejecting the control frames. Then restore the Level 2 adjacency.
<!-- /only -->
<!-- only: frr -->
**Task 3.** **Ticket 3 — North-east backbone link (`r3–r5`):** Even once `r3` joins the Level 2 backbone, the link between `r3` (`eth2`) and `r5` (`eth1`) stays down. Investigate `r3` and `r5`, find what is rejecting the control frames, and restore the Level 2 adjacency.
<!-- /only -->

<!-- only: srl -->
```on:r5
show isis summary
show isis neighbor
show running-config
```
<!-- /only -->
<!-- only: frr -->
```on:r5
show isis summary
show isis neighbor
```
<!-- /only -->

<!-- only: srl -->
**Task 4.** **Ticket 4 — South-west backbone link (`r2–r4`):** On `r2–r4` (`r2 e1-3` ↔ `r4 eth1`), the two routers disagree sharply about neighbor state. Inspect `r4`'s neighbor table and interface settings. Compare them with `r2`'s physical interface counters and a packet capture on `r2–r4`. Then fix the fault so `r2` and `r4` reach `up` at Level 2.
<!-- /only -->
<!-- only: frr -->
**Task 4.** **Ticket 4 — South-west backbone link (`r2–r4`):** On `r2–r4` (`r2 eth3` ↔ `r4 eth1`), the two routers disagree about neighbor state. Compare both ends, then open **Capture** on `r2–r4` and look at what each side actually sends. Fix the fault so `r2` and `r4` reach `Up` at Level 2.
<!-- /only -->

<!-- only: srl -->
```on:r2
show network-instance default protocols isis adjacency
info from state interface ethernet-1/3 statistics
```
<!-- /only -->
<!-- only: frr -->
```on:r2
show isis neighbor
show isis interface eth3
```
<!-- /only -->

```on:r4
show isis neighbor
show isis interface eth1
```

### What happened

<!-- only: srl -->
After Tasks 1–4, every point-to-point link in the topology should show an `Up` adjacency at its intended level: `L1` on `r1–r2`, `L2` on every link between `r2` and `r6`. Each of the four failures stopped the pipeline at a different place. Before moving on, write down for each ticket which stage failed and which command first showed you the difference.
<!-- /only -->
<!-- only: frr -->
After Tasks 1–4, every point-to-point link in the topology shows an `Up` adjacency at its intended level: `L1` on `r1–r2`, `L2` on every link between `r2` and `r6`. Each of the four failures stopped the pipeline at a different place. Before moving on, write down for each ticket which stage failed and which command first showed you the difference.
<!-- /only -->

## Part 3 — Path selection and database stability tickets (Tasks 5–6)

Having all adjacencies `Up` is only half the story. Two deeper problems still affect forwarding and database health across the Level 2 backbone.

```mermaid
flowchart LR
  r2["r2 (L1/L2)"] -->|"m10 (primary)"| r3["r3 (North L2)"]
  r3 -->|"m10"| r5["r5 (East L2)"]
  r2 -->|"m40 (backup)"| r4["r4 (South L2)"]
  r4 -->|"m10"| r5
  r4 -->|"m10"| r6["r6 (Branch L2)"]
```

<!-- only: srl -->
**Predict:** With all adjacencies up, calculate the expected north vs south Level 2 cost from `r2` to `192.168.2.0/24` behind `r5`, and predict how many non-pseudonode Level 2 LSPs `r2` should hold once the backbone database is clean.
<!-- /only -->
<!-- only: frr -->
**Predict:** With all adjacencies up, calculate the expected north and south Level 2 cost from `r2` to `192.168.2.0/24` behind `r5`, and predict how many non-pseudonode Level 2 LSPs `r2` should hold once the backbone database is clean.
<!-- /only -->

```show
title: From a flooded LSP to the path h1 → h2 takes
text: Step through how r4's LSP reaches r2, what a calm database looks like, and how to check the path SPF picked. Simulated.
tables:
  "Calm LSP header":
    columns: [field, what normal looks like]
    rows:
      - [SeqNumber, "rises about once every 15 minutes (refresh)"]
      - [Holdtime, "counts down from 1200 s; refresh resets it"]
      - [Chksum, "changes only when the LSP changes"]
simulate:
  - caption: "Every Level 2 router floods its own LSP across the backbone. r4's lists its neighbors with their metrics (TLV 22) and its prefixes (TLV 135), and reaches r2 both directly and around through r5 and r3. r2 stores the LSP under its LSP ID and acknowledges it."
    send:
      - path: [r4, r2]
        label: r4's LSP
        color: "#2b8a3e"
        pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0004.00-00, IS reach: ["r2 m40", "r5 m10", "r6 m10"], IP reach: "10.255.0.4/32 + 3 link /31s"}
      - {path: [r4, r5, r3, r2], label: r4's LSP, color: "#2b8a3e", at: 0.3}
  - caption: "r2 acknowledges with a Partial Sequence Numbers PDU (PSNP). To judge whether the database is calm, read the headers in the database listing twice, a minute apart, on more than one router: sequence number, remaining lifetime, checksum and the ATT/P/OL flags."
    send:
      - {path: [r2, r3], label: PSNP, color: "#1c7ed6"}
  - caption: "r2 runs SPF over every LSP it holds: each router is a vertex, its TLV 22 entries are edges with their metrics, and its TLV 135 prefixes hang off it as leaves. The lowest total cost to the router that owns 192.168.2.0/24 decides the first hop r2 installs."
  - caption: "Check the result in the data plane. Run the traceroutes in Tests and compare the hop list with the path the design intends (r1, r2, r3, r5). Where the hop list turns away from it, read that router's routing table and the LSPs it used."
    send:
      - {path: [h1, r1, r2, r3, r5, h2], label: traceroute probe, color: "#e8590c"}
      - {path: [h2, r5, r3, r2, r1, h1], label: return traffic, color: "#c2255c", at: 2.5}
```

<!-- only: srl -->
```show
title: A calm database, read twice
text: r2 (SR Linux) with every ticket fixed, its database read twice, 63 s apart. This is the calm baseline to compare a ticket router's database against.
simplifies: Three of the seven LSP rows, the same rows in both readings; the banner lines, table borders and the empty Attributes column are left out.
scene: {type: terminal, host: "r2 (SR Linux 25.10.1)", prompt: "A:r2#", from: "isis-troubleshooting, after all six tasks, SR Linux 25.10.1"}
simulate:
  - caption: "First reading. Each row is one LSP: its level, LSP ID, sequence number, checksum and remaining lifetime."
    run:
      cmd: show network-instance default protocols isis database
      out: |
        | Level Number |        Lsp Id        | Sequence | Checksum | Lifetime |
        | 1            | 0000.0000.0001.00-00 | 2        | 31247    | 1076     |
        | 2            | 0000.0000.0002.00-00 | 6        | 6445     | 1078     |
        | 2            | 0000.0000.0003.00-00 | 3        | 55944    | 1055     |
      hl: {"1076": info, "1078": info, "1055": info}
  - caption: "63 s later. Every sequence number and checksum is the same, and each lifetime is 63 lower. That is what calm looks like: the LSPs only age until their owners refresh them."
    run:
      cmd: show network-instance default protocols isis database
      out: |
        | Level Number |        Lsp Id        | Sequence | Checksum | Lifetime |
        | 1            | 0000.0000.0001.00-00 | 2        | 31247    | 1013     |
        | 2            | 0000.0000.0002.00-00 | 6        | 6445     | 1015     |
        | 2            | 0000.0000.0003.00-00 | 3        | 55944    | 992      |
      hl: {"| 2        |": ok, "| 6        |": ok, "| 3        |": ok, "1013": info, "1015": info, "992": info}
  - caption: "On a ticket router, read the same columns twice the same way. A sequence number that rises between two readings a minute apart, or a checksum that changes while nothing was configured, is the place to start."
```
**Task 5.** **Ticket 5 — Unexpected path to `h2`:** The north backbone (`r2–r3–r5`, total link cost `10 + 10 = 20`) is designed to carry primary traffic. The south path (`r2–r4–r5`, cost `40 + 10 = 50`) is backup only. Yet `r2` is not routing `192.168.2.0/24` via `r3` (`10.0.2.1`). Inspect the Level 2 LSDB headers on `r2` and the configuration on `r3`. Find why SPF is avoiding `r3` for transit, and restore primary north-path forwarding.
<!-- /only -->
<!-- only: frr -->
```show
title: A calm database, read twice
text: r2 with every ticket fixed, its database read twice, 62 s apart. This is the calm baseline to compare a ticket router's database against.
simplifies: Three of the seven LSP rows, the same rows in both readings; the banner lines and LSP counts are left out.
scene: {type: terminal, host: "r2 (FRR)", prompt: "r2#", from: "isis-troubleshooting-frr, after all six tasks, pyite/frr image"}
simulate:
  - caption: "First reading. Each row is one LSP: its ID, length, sequence number, checksum and remaining lifetime (Holdtime). r1's LSP sits in the Level 1 table, r2's and r3's in the Level 2 table."
    run:
      cmd: show isis database
      out: |
        LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
        r1.00-00                  100   0x00000004  0x3305    1094    0/0/0
        r2.00-00             *    129   0x00000004  0xe073    1049    0/0/0
        r3.00-00                  112   0x00000003  0xda88    1095    0/0/0
      hl: {"1094": info, "1049": info, "1095": info}
  - caption: "62 s later. Every sequence number and checksum is the same, and each Holdtime is 62 lower. That is what calm looks like: the LSPs only age until their owners refresh them."
    run:
      cmd: show isis database
      out: |
        LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
        r1.00-00                  100   0x00000004  0x3305    1032    0/0/0
        r2.00-00             *    129   0x00000004  0xe073     987    0/0/0
        r3.00-00                  112   0x00000003  0xda88    1033    0/0/0
      hl: {"0x00000004  0x3305": ok, "0x00000004  0xe073": ok, "0x00000003  0xda88": ok, "1032": info, " 987": info, "1033": info}
  - caption: "On a ticket router, read the same columns twice the same way. A sequence number that rises between two readings a minute apart, or a checksum that changes while nothing was configured, is the place to start."
```
<!-- /only -->

<!-- only: srl -->
```on:r2
show network-instance default protocols isis database
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
**Task 5.** **Ticket 5 — Unexpected path to `h2`:** The north backbone (`r2–r3–r5`, total link cost `10 + 10 = 20`) is designed to carry primary traffic. The south path (`r2–r4–r5`, cost `40 + 10 = 50`) is backup only. Yet `r2` is not routing `192.168.2.0/24` via `r3` (`10.0.2.1`), even though the `r2–r3` adjacency is `Up`. Find why SPF on `r2` does not use the north path, and restore primary north-path forwarding.
<!-- /only -->

<!-- only: srl -->
On SR Linux 25.10 the `Attributes` column of that database table can stay blank even when an LSP carries a flag. To read the header flags themselves, list the full Level 2 LSPs and look at each one's `flags`:
<!-- /only -->
<!-- only: frr -->
```on:r2
show isis database
show ip route 192.168.2.0/24
```
<!-- /only -->

<!-- only: srl -->
```on:r2
info from state network-instance default protocols isis instance core level 2 link-state-database
```
<!-- /only -->
<!-- only: frr -->
**Task 6.** **Ticket 6 — Unstable backbone database and unreachable branch (`r6`):** Check the Level 2 LSDB on `r2` and try pinging `h2` (`192.168.2.10`) and `r6` (`10.255.0.6`) from `h1`. Even with `r4–r6` up, `r2` does not hold five clean, stable Level 2 LSPs for `r2` to `r6`. Run the database command a few times and compare. Diagnose the problem, fix it, and confirm end-to-end reachability from `h1` to both `h2` and `r6`.
<!-- /only -->

<!-- only: srl -->
**Task 6.** **Ticket 6 — Unstable backbone database and unreachable branch (`r6`):** Check the Level 2 LSDB on `r2`, and try pinging `h2` (`192.168.2.10`) and `r6` (`10.255.0.6`) from `h1`. Even with `r4–r6` physically up, `r2` does not hold five clean, stable Level 2 LSPs for `r2`–`r6`. And one LSP's sequence number keeps climbing rapidly. Diagnose the conflict between the affected routers and fix it. Then confirm end-to-end reachability from `h1` to both `h2` and `r6`.

```on:r2
show network-instance default protocols isis database
```
<!-- /only -->
<!-- only: frr -->
```on:r2
show isis database
```
<!-- /only -->

```on:r6
show isis summary
show isis database
```

```bash on:h1
ping -c 2 -W 1 192.168.2.10
ping -c 2 -W 1 10.255.0.6
traceroute -n -q1 -w1 192.168.2.10
traceroute -n -q1 -w1 10.255.0.6
```

Run **Traceroute h1 → h2**, **Traceroute h2 → h1** and **Traceroute h1 → r6 loopback** from the **Tests** panel. Traffic between `h1` and `h2` should cross `r1–r2–r3–r5` in both directions. `h1 → r6` should reach `10.255.0.6` with zero packet loss.

### What happened

Every stage of the four-step diagnostic pipeline is now clean:

- Frames enter every interface without ingress errors.
- All six adjacencies are `Up` at their intended levels.
<!-- only: srl -->
- The Level 2 LSDB holds five distinct, stable non-pseudonode LSPs (`0000.0000.0002.00-00` through `0000.0000.0006.00-00`).
<!-- /only -->
<!-- only: frr -->
- The Level 2 LSDB holds five distinct, stable non-pseudonode LSPs (`r2.00-00` through `r6.00-00`).
<!-- /only -->
- SPF routes `h1 ↔ h2` symmetrically over the primary north path, and reaches `r6` via `r4`.

## Implementation notes

<!-- only: srl -->
- **SR Linux on `r1` and `r2` (L1 / L1-L2 boundary):** `r1` runs SR Linux so its `default` routing table has no container management `0.0.0.0/0` shadowing the Level 1 default route. `r2` also runs SR Linux, because SR Linux 25.10 implements RFC 1195 §3.2 automatic L1→L2 prefix propagation natively. FRR 10.4 `isisd` sets the L1 Attached bit on `level-1-2` routers, but doesn't propagate L1 prefixes into Level 2 LSPs.
- **Reading counters across vendors:** When an adjacency fails on a mixed SR Linux ↔ FRR link, always compare *both* kinds of counter. One is the protocol PDU counters (`show isis summary` on FRR, `show network-instance default protocols isis summary` on SR Linux). The other is the physical interface counters (`info from state interface ethernet-1/X statistics`). A drop below the routing daemon leaves protocol drop counters at zero.
- **Per-task solutions:** If you get stuck on one ticket and want to see how it behaves once repaired, `labctl solve isis-troubleshooting --task N` applies the fix for Ticket `N` alone without solving the rest of the lab.
<!-- /only -->
<!-- only: frr -->
- **All FRR.** The original version of this lab runs `r1` and `r2` on another vendor, because that vendor carries Level 1 prefixes into Level 2 by itself. FRR 10.4.1 does not: it has no `leak` or `summary-address` command for IS-IS. So `r2` announces the area with a static discard summary redistributed into Level 2. The backbone sees `192.168.0.0/23`, not `192.168.1.0/24`.
- **Management default route.** The container management network gives every FRR router a default route through `eth0`. The lab removes it on `r1` at start, so `r1` uses the Level 1 default toward `r2`.
- **Per-task solutions:** If you get stuck on one ticket and want to see how it behaves once repaired, `labctl solve isis-troubleshooting-frr --task N` applies the fix for Ticket `N` alone without solving the rest of the lab.
<!-- /only -->

## Summary

- IS-IS works in four stages: frames reach the process, Hellos build an adjacency, flooding builds the database, and SPF
  fills the routing table.
- Find the earliest stage that disagrees with what you expect. Fixing a later stage doesn't help while an earlier one
  is failing.
- Learn what healthy looks like first, from a working adjacency and a calm database. Then look for the difference.
- SPF and the routing table are the last stage: only the routes that win there reach the forwarding table.
- You worked six tickets from symptom to root cause, and confirmed the result with traceroutes in both directions.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Four-stage pipeline | Checking IS-IS in order: frames, adjacency, database, then SPF and forwarding | Concepts for this lab |
| Adjacency | The relationship two neighbors build with Hellos, which must be Up before they synchronize | Concepts for this lab |
| Three-way handshake | Down, Initializing, Up: each side proves it hears the other on a point-to-point link | Concepts for this lab |
| Link State PDU (LSP) | A router's description of its neighbors and prefixes, flooded to the others | Concepts for this lab |
| Link-State Database (LSDB) | The LSPs a router holds, which should be identical across a level | Concepts for this lab |
| Complete Sequence Numbers PDU (CSNP) | A list of every LSP a router holds | How to isolate any IS-IS fault without guessing |
| Partial Sequence Numbers PDU (PSNP) | The packet that acknowledges LSPs | How to isolate any IS-IS fault without guessing |
| Shortest Path First (SPF) | Dijkstra's algorithm, which each router runs on its own over the LSPs | Concepts for this lab |
| Routing Information Base (RIB) | Where the winners of SPF compete with routes from other sources | Concepts for this lab |
| Forwarding Information Base (FIB) | The table that holds only the winning routes | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-troubleshooting
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-troubleshooting-frr
```
<!-- /only -->

## Further consideration

1. **Triage order during a multi-fault outage:** When six things break at once in a real network, fixing them in the wrong order can hide root causes or trigger transient blackholes. Which of the four diagnostic layers (physical/ingress, adjacency, LSDB, forwarding) should you stabilize first, and why?
<!-- only: srl -->
2. **Detecting silent LSDB conflicts before customers notice:** Which telemetry metrics (such as LSP regeneration rate, sequence-number delta per minute, or unexpected LSP header flags) would you alert on in a production backbone to catch database instability within seconds?
3. **Why ping succeeding on a `/31` does not clear Layer 2:** You saw at least one link where IPv4 ping across the `/31` worked fine while IS-IS failed to form an adjacency. Why can small Internet Control Message Protocol (ICMP) echo packets cross a link cleanly while IS-IS control frames fail at Layer 2?
<!-- /only -->
<!-- only: frr -->
2. **Detecting silent LSDB conflicts before customers notice:** Which telemetry metrics would you alert on in a production backbone to catch database instability within seconds?
3. **Why a working ping is not enough:** You saw links where IPv4 ping across the `/31` worked fine while IS-IS failed to form an adjacency. Why is a successful Internet Control Message Protocol (ICMP) echo not proof that IS-IS can run on a link?
<!-- /only -->
4. **Preventing maintenance leftovers:** A maintenance window can leave Interior Gateway Protocol (IGP) faults behind, as it did here. What automated pre-check and post-check workflow (comparing live operational state against intended topology, flags, and primary paths) would catch every failure class in this lab before closing a change ticket?

## Reference

- [RFC 1142](https://www.rfc-editor.org/rfc/rfc1142.html) (ISO/IEC 10589), including [§7.2.9.2 and §7.2.10](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.2.9.2): IS-IS framing, LSP headers, broadcast LANs, setting the Attached (ATT) flag, and the optional partition repair function (P bit)
- [RFC 1195](https://www.rfc-editor.org/rfc/rfc1195.html): Integrated IS-IS for IP, NET format, L1/L2 hierarchy, and area matching
- [RFC 3787 §4–§5](https://www.rfc-editor.org/rfc/rfc3787.html#section-4): IS-IS operational recommendations: the overload bit and moving from narrow to wide metrics
<!-- only: srl -->
- [RFC 5302](https://www.rfc-editor.org/rfc/rfc5302.html): Domain-wide prefix distribution (L2→L1 route leaking and Up/Down bit)
<!-- /only -->
- [RFC 5303](https://www.rfc-editor.org/rfc/rfc5303.html): Point-to-point three-way handshake (TLV 240)
- [RFC 5304](https://www.rfc-editor.org/rfc/rfc5304.html): IS-IS cryptographic authentication (HMAC-MD5, TLV 10)
- [RFC 5305](https://www.rfc-editor.org/rfc/rfc5305.html): Wide metrics — Extended IS Reachability (TLV 22) and Extended IP Reachability (TLV 135)
- [RFC 5309](https://www.rfc-editor.org/rfc/rfc5309.html): Point-to-point operation over LAN
<!-- only: srl -->
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux IS-IS operational state, interface statistics, and LSDB commands
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/stable-10.4/isisd.html): FRR `show isis summary`, `show isis neighbor`, `show isis interface`, and `show isis database`; the attached-bit send option sets the attached bit on a Level 1/Level 2 router; no command copies Level 1 prefixes into Level 2
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/stable-10.4/isisd.html): `show isis summary`, `show isis neighbor`, `show isis interface`, and `show isis database`; the attached-bit send option sets the attached bit on a Level 1/Level 2 router; no command copies Level 1 prefixes into Level 2
<!-- /only -->
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip): §7.3.11 LSP checksum, §7.3.16 sequence numbers, lifetime and purges
- [FRR isisd source, isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): FRR defaults: MaxAge 1200 s, ZeroAgeLifetime 60 s, LSP refresh 900 s
<!-- only: srl -->
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): route preferences L1 internal 15, L2 internal 18; LSP lifetime 1200 s and refresh 600 s defaults
- [SR Linux 25.10.1 YANG, srl_nokia-isis.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang): defaults: Hello interval 9 s (3 s while DIS), multiplier 3, route preference L1/L2 internal 15/18 and external 160/165, LSP refresh = half the 1200 s lifetime (600 s), Hello padding disabled
<!-- /only -->
