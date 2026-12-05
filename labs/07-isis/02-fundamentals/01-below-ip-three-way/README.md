# Running below IP, router names, and the three-way handshake

## Scenario

Four core routers form a diamond backbone: `r1` and `r3` run Nokia Service Router Linux (SR Linux), while `r2` and `r4` run FRRouting (FRR). Every `/31` link and `/32` loopback is already up, so neighbors can ping each other directly, but no routing protocol is running yet. In this lab you enable Level 2 Intermediate System to Intermediate System (IS-IS) on the two SR Linux routers (`r1` and `r3`) and watch their three-way handshake bring up the first adjacency.

| Node | Platform | Loopback | NET (Network Entity Title) | Transit interfaces |
|------|----------|----------|-----|--------------------|
| `r1` | SR Linux | `10.255.0.1/32` (`system0`) | `49.0001.0000.0000.0001.00` | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3 |
| `r3` | SR Linux | `10.255.0.3/32` (`system0`) | `49.0001.0000.0000.0003.00` | `e1-1` `10.0.2.1/31` → r1, `e1-2` `10.0.4.0/31` → r4 |

## Concepts for this lab

This is the first lab in the IS-IS fundamentals series. For a full walkthrough of framing, addressing, and flooding, see the reading lesson `isis-reading-framing-adjacencies-lsps`; everything you need for this lab is taught below.

**Why IS-IS runs below Internet Protocol (IP).** Open Shortest Path First (OSPF) wraps its messages inside IP packets, which ties the routing protocol to one IP version. IS-IS was built for the Open Systems Interconnection (OSI) Connectionless Network Service (CLNS) under International Organization for Standardization (ISO) standard ISO/IEC 10589 and extended for IP in Request for Comments (RFC) 1195. Its Protocol Data Units (PDUs) sit directly inside Institute of Electrical and Electronics Engineers (IEEE) 802.3 Ethernet frames with a 3-byte Logical Link Control (LLC) header (`DSAP 0xfe`, `SSAP 0xfe`, `Control 0x03`) and Network Layer Protocol Identifier (NLPID) `0x83`. Because there is no IP header, off-link IP hosts cannot reach or spoof IS-IS, and new address families plug in as new data blocks instead of a new protocol.

```figure
type: header
title: "Ethernet 802.3 + Logical Link Control (LLC) + IS-IS common header"
fields:
  - {name: "Destination MAC address", bits: 48, value: "09:00:2b:00:00:05", about: "Media Access Control address: the all-IS-IS-routers multicast"}
  - {name: "Source MAC address", bits: 48, about: "Media Access Control address of the sending port"}
  - {name: "Length", bits: 16, about: "Size of the payload after this field (802.3 length, not an EtherType)"}
  - {name: "Destination Service Access Point", short: "DSAP", bits: 8, value: "0xfe", about: "Logical Link Control destination: 0xfe means OSI network layer"}
  - {name: "Source Service Access Point", short: "SSAP", bits: 8, value: "0xfe", about: "Logical Link Control source: 0xfe means OSI network layer"}
  - {name: "Control", bits: 8, value: "0x03", about: "Unnumbered Information frame: no acknowledgements at this layer"}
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

**The Network Entity Title (NET).** Because IS-IS talks below IP, routers cannot use an IPv4 Router ID as their core identity. Every router uses a **NET** — an OSI Network Service Access Point (NSAP) address with four parts (RFC 1195 §5). Here is `r1`'s NET:

```text
49 . 0001 . 0000.0000.0001 . 00
│    │      │                 └─ NSAP Selector (NSEL): always 00 for a router
│    │      └─────────────────── System ID (6 bytes, unique across the domain)
│    └────────────────────────── Area ID (groups local routers; 0001 here)
└─────────────────────────────── Authority and Format Identifier (AFI): 49 = private
```

Every router in an IS-IS domain must have a unique 6-byte System ID; if two routers share one, their Link State PDUs (LSPs) overwrite each other and corrupt the map. In production, operators often derive the System ID from the router's loopback by zero-padding each octet to three digits and regrouping into three 4-digit blocks — for example, `10.255.0.1` becomes `010.255.000.001`, written as `0102.5500.0001`. In this lab we use sequential IDs (`0000.0000.0001` through `0000.0000.0004`) so you can spot each router at a glance in captures and `show` output.

**Levels, circuit types, and passive interfaces.** IS-IS splits routing into **Level 1 (L1)** for inside an area and **Level 2 (L2)** for the inter-area backbone. Most modern backbones run flat **Level 2 only** so every router shares one map. On two-router Ethernet cables we set point-to-point (P2P) circuit type to skip broadcast election overhead and send frames to Layer 2 multicast Media Access Control (MAC) address `09:00:2b:00:00:05` (*AllIntermediateSystems*, ISO/IEC 9542). We mark loopbacks `passive` so their `/32` prefix is advertised into LSPs without transmitting hellos into a dead end.

**The RFC 5303 three-way handshake (TLV 240).** A fiber cable can fail in one direction. If `r1` still hears `r3`'s hellos while `r3` hears nothing from `r1`, original ISO/IEC 10589 brought the adjacency up on `r1` anyway and blackholed traffic. **RFC 5303** fixed this by adding **Type-Length-Value (TLV) 240 (*Point-to-Point Three-Way Adjacency*)** to every Point-to-Point Intermediate System Hello (P2P IIH, PDU Type 17). Like a radio check where you wait for the other operator to repeat your callsign before sending traffic, each router echoes its neighbor's 6-byte System ID and 4-byte Extended Local Circuit ID (which distinguishes parallel links between the same two routers).

Inside TLV 240, the 1-byte state code counts *down* as the link gets healthier: `2 = Down`, `1 = Initializing`, `0 = Up`. The handshake takes three frames:

1. `r1` starts in `Down (2)` and sends a 5-byte TLV 240 containing only its state and local circuit ID.
2. `r3` receives it, moves to `Initializing (1)`, and replies with a 15-byte TLV 240 that echoes `r1`'s System ID and circuit ID.
3. `r1` sees its own System ID echoed back, moves to `Up (0)`, and echoes `r3`'s IDs in its next Hello; `r3` sees `Up (0)` with its own System ID and moves to `Up (0)` as well.

```figure
type: header
title: "TLV 240, point-to-point three-way adjacency (RFC 5303 §3.2)"
fields:
  - {name: "Type", bits: 8, value: "240"}
  - {name: "Length", bits: 8, value: "15", about: "Bytes of value that follow: 1 + 4 + 6 + 4"}
  - {name: "Adjacency Three-Way State", short: "State", bits: 8, highlight: true, about: "2 Down, 1 Initializing, 0 Up"}
  - {name: "Extended Local Circuit ID", short: "Local Circuit ID", bits: 32, about: "The sender's own number for this link"}
  - {name: "Neighbor System ID", bits: 48, about: "The neighbor's System ID, echoed back"}
  - {name: "Neighbor Extended Local Circuit ID", short: "Neighbor Circuit ID", bits: 32, about: "The neighbor's circuit number, echoed back"}
```

**Adjacency first, database sync second.** Unlike OSPF — which holds neighbors in `ExStart`, `Exchange`, and `Loading` until databases match — IS-IS declares the adjacency `Up` the moment the three-way Hello finishes. Both routers immediately exchange Complete Sequence Numbers PDUs (CSNPs) listing their full Link-State Database (LSDB), fetch any missing LSPs, and acknowledge them with Partial Sequence Numbers PDUs (PSNPs). In `show network-instance default protocols isis adjacency`, a healthy neighbor reports `State: up` and a `Remaining holdtime` that counts down from `27 s` and resets every `9 s` when the next Hello arrives.

## Before you start

- `isis-reading-framing-adjacencies-lsps`: IS-IS Layer 2 framing, NET structure, three-way handshake, and LSP flooding.
- `ospf-lsdb-spf-ecmp`: link-state databases, Dijkstra's shortest-path calculation, and `/31` point-to-point addressing.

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

P2P frames go to Layer 2 multicast MAC `09:00:2b:00:00:05` (*AllIntermediateSystems*). Broadcast Local Area Network (LAN) circuits use `01:80:c2:00:00:14` (L1) and `01:80:c2:00:00:15` (L2), covered in the `isis-broadcast-dis` series.

Inside TLV 240, the 4-byte `Extended Local Circuit ID` distinguishes multiple parallel P2P links between the same pair of routers. When `r1` is in `Down`, TLV 240 is 5 bytes long (State + local circuit ID only); once it hears `r3`, TLV 240 expands to 15 bytes to include `r3`'s 6-byte System ID and 4-byte circuit ID.

</details>

```show
title: P2P Hello three-way handshake and LSDB sync on r1–r3
text: Live mode animates real IS-IS P2P Hellos on r1–r3 after Tasks 1 and 2. Simulate shows RFC 5303 bring-up and initial database sync.
live: {link: "r1:e1-2", filter: "isis", match: HELLO, label: "P2P HELLO", color: "#1c7ed6"}
simulate:
  - {from: r1, to: r3, label: "P2P IIH (TLV 240: Down)", at: 0, color: "#1c7ed6"}
  - {from: r3, to: r1, label: "P2P IIH (TLV 240: Init)", at: 0.9, color: "#1c7ed6"}
  - {from: r1, to: r3, label: "P2P IIH (TLV 240: Up)", at: 1.8, color: "#1c7ed6"}
  - {from: r1, to: r3, label: "L2 CSNP", at: 2.8, color: "#2b8a3e"}
  - {from: r3, to: r1, label: "L2 CSNP", at: 3.1, color: "#2b8a3e"}
  - {from: r1, to: r3, label: "L2 LSP r1.00-00", at: 4.1, color: "#2b8a3e"}
  - {from: r3, to: r1, label: "L2 LSP r3.00-00", at: 4.4, color: "#2b8a3e"}
  - {from: r1, to: r3, label: "L2 PSNP (Ack)", at: 5.4, color: "#1c7ed6"}
```

**Predict.** Before configuring `r1` and `r3`, predict what Layer 2 destination address will appear in **Capture** on `r1–r3`, which prefixes `r1` will learn from `r3`, and why `10.255.0.3/32` and `10.0.4.0/31` will have different costs on `r1`.

**Task 1.** On `r1` (SR Linux), configure IS-IS Level 2 instance `core` with NET `49.0001.0000.0000.0001.00`, IPv4 unicast enabled, `system0.0` passive, and both transit interfaces set to `point-to-point`:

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/configuration/xe-16/isis-xe-16-book.html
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

**Task 2.** Configure the mirror image on `r3` (SR Linux) with NET `49.0001.0000.0000.0003.00`:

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

Check the `r1–r3` adjacency and learned routes on `r1`:

```on:r1
show network-instance default protocols isis adjacency
show network-instance default route-table ipv4-unicast summary
```

```vendors
ios-xe:
  cmd: show isis neighbors
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-book/irs_s1.html
eos:
  cmd: show isis neighbors
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

```text
+----------------+--------------------+-----------------+------------+--------------+-------+--------------------------+--------------------+
| Interface Name | Neighbor System Id | Adjacency Level | Ip Address | Ipv6 Address | State |     Last transition      | Remaining holdtime |
+================+====================+=================+============+==============+=======+==========================+====================+
| ethernet-1/2.0 | 0000.0000.0003     | L2              | 10.0.2.1   | ::           | up    | 2026-11-23T06:28:18.700Z | 27                 |
+----------------+--------------------+-----------------+------------+--------------+-------+--------------------------+--------------------+
Adjacency Count: 1
```

How to read each column in `show network-instance default protocols isis adjacency`:
- **`Interface Name`:** the local subinterface (`ethernet-1/2.0`) facing the neighbor.
- **`Neighbor System Id`:** the 6-byte System ID from `r3`'s NET (`0000.0000.0003`).
- **`Adjacency Level`:** `L2` because both routers are configured `level-capability L2`.
- **`Ip Address` / `Ipv6 Address`:** the neighbor's interface IPv4 address carried in TLV 132 inside its Hello (`10.0.2.1`, used as the forwarding next hop); `::` means IPv6 is not enabled.
- **`State`:** `up` confirms the RFC 5303 three-way handshake succeeded.
- **`Last transition`:** timestamp of the last state change — if this keeps resetting, the adjacency is flapping.
- **`Remaining holdtime`:** seconds left before `r1` declares `r3` dead if no Hello arrives; resets to `27` every `9 s` when `r3`'s next Hello arrives.

Open **Capture** on `r1–r3` with the **IS-IS** preset and click a `P2P HELLO`: you will see destination MAC `09:00:2b:00:00:05`, no IP header, and TLV 240 reporting `Adjacency State: Up (0)`.

### What happened

As soon as `r3` committed, both routers echoed each other's System ID in TLV 240 and reached `up` in under a second. They then swapped L2 database summaries and LSPs, so `r1` learned `10.255.0.3/32` at metric `10` and `10.0.4.0/31` at metric `20`. SR Linux advertises passive `system0.0` at metric `0` and transit links at metric `10`, so `r1` added `10 + 0 = 10` for `r3`'s loopback and `10 + 10 = 20` for `r3`'s east link.

> **Think about it:** Suppose `r3` were configured with Area ID `49.0002` instead of `49.0001`. Would the Level 2 adjacency between `r1` and `r3` still come up? What if they were Level 1 routers?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-fundamentals-below-ip-three-way
```

Then continue with **Next lab ▶**.

## Security lens

- Running below IP keeps off-link attackers from reaching IS-IS, but any device on the same Layer 2 segment can send unauthenticated P2P Hellos and form a rogue adjacency or inject fake LSPs.
- An attacker on the segment can also send a Hello with a mismatched TLV 240 state (`Down`) to repeatedly tear down a real neighbor.
- Notice it: `show network-instance default protocols isis adjacency` shows an unexpected System ID or a rapidly resetting `Last transition` timestamp.
- Stop it: mark every non-transit interface `passive` and enable cryptographic authentication on transit links (covered in the `isis-operations-convergence` series).

## Further consideration

1. Most modern carrier backbones run a single flat Level 2 domain across hundreds of routers rather than splitting into L1 areas. What actually limits flat L2 scaling, and why do operators stay flat as long as possible?
2. Beyond running below IP, how does IS-IS's single-LSP TLV architecture make adding IPv6, Segment Routing, and Flex-Algo cleaner than OSPF's fixed Link State Advertisement (LSA) types?

## Reference

- [RFC 1195 §5](https://www.rfc-editor.org/rfc/rfc1195#section-5): IS-IS PDU structure and NET format
- [RFC 5303 §2–§3](https://www.rfc-editor.org/rfc/rfc5303#section-2): Three-way handshake motivation, TLV 240 syntax, and P2P state machine
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux IS-IS instance configuration and passive loopback metric 0
