<!-- only: srl -->
# Multi-Topology IS-IS (RFC 5120) on SR Linux and FRR
<!-- /only -->
<!-- only: frr -->
# Multi-Topology IS-IS (RFC 5120) on FRR
<!-- /only -->

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) can carry Internet Protocol version 6
(IPv6) in the same process as Internet Protocol version 4 (IPv4), but in single topology both share
one map (`isis-reading-ipv6-multi-topology`). In `single-topology-blackhole` that broke IPv6 the
moment one router on the best path couldn't forward it.

**The plain idea.** Give each address family its own map. One IS-IS process keeps a separate link graph per topology and runs a separate Shortest Path First (SPF) calculation on each. A link that can't carry IPv6 simply isn't drawn on the IPv6 map, so IPv6 SPF never picks it.

**Where it came from.** Tony Przygienda, Naiming Shen and Nischal Sheth described Multi-Topology
IS-IS in Request for Comments (RFC) 5120, in February 2008. Its abstract calls it an optional
mechanism "used today by many ISPs" (Internet Service Providers) inside their networks, and lists
separate routing for IPv6 islands within a backbone among its uses ([RFC 5120, Abstract](https://www.rfc-editor.org/rfc/rfc5120.html)).

**Where this lab fits.** This is the second of three labs in the IPv6 and Multi-Topology series. It
fixes the broken diamond from `single-topology-blackhole`, and `independent-ipv6-metrics` comes next,
giving IPv6 costs of its own on the same links.

## Before you start

<!-- only: srl -->
- `isis-reading-ipv6-multi-topology`: Request for Comments (RFC) 5120 Multi-Topology IDs (MT-IDs) 0 and 2, Type-Length-Value (TLV) blocks 229, 222 and 237, and transition mode.
- `isis-ipv6-multi-topology-single-topology-blackhole`: single-topology IPv6 Intermediate System to Intermediate System (IS-IS) (RFC 5308) and the congruent-topology blackhole.
<!-- /only -->
<!-- only: frr -->
- `isis-reading-ipv6-multi-topology`: Multi-Topology Intermediate System to Intermediate System (IS-IS), Multi-Topology IDs (MT-IDs), and Type-Length-Value (TLV) blocks 229, 222 and 237.
- `isis-ipv6-multi-topology-single-topology-blackhole-frr`: single-topology IPv6 IS-IS from Request for Comments (RFC) 5308, and the congruent-topology failure.
<!-- /only -->

## Scenario

<!-- only: srl -->
Single-topology Internet Protocol version 6 (IPv6) IS-IS now runs on `r1`, `r3` and `r4`. `r2` is still Internet Protocol version 4 (IPv4) only. IPv4 and IPv6 share one Shortest Path First (SPF) tree, so `r1` blackholes `2001:db8:2::/64` over `r2`. In this lab you move `r1`, `r3` and `r4` to Multi-Topology (MT) IS-IS. IPv4 then stays on the cheap north path through `r2`, and IPv6 takes the dual-stack south path through `r3`.
<!-- /only -->
<!-- only: frr -->
Single-topology Internet Protocol version 6 (IPv6) IS-IS now runs on `r1`, `r3` and `r4`. `r2`'s links are still Internet Protocol version 4 (IPv4) only. IPv4 and IPv6 share one Shortest Path First (SPF) tree, so IPv6 replies to `h1` loop between `r3` and `r4`. In this lab you move `r1`, `r3` and `r4` to Multi-Topology (MT) IS-IS. IPv4 then stays on the cheap north path through `r2`, and IPv6 takes the dual-stack south path through `r3`.
<!-- /only -->

| Node | Platform | MT topologies after this lab | Active transit path |
|------|----------|------------------------------|---------------------|
<!-- only: srl -->
| `r1` | Nokia Service Router Linux (SR Linux) | MT-ID 0 (IPv4) + MT-ID 2 (IPv6) | IPv4 → `r2`, IPv6 → `r3` |
| `r2` | FRRouting (FRR) | MT-ID 0 (IPv4 only) | IPv4 north transit |
| `r3` | SR Linux | MT-ID 0 (IPv4) + MT-ID 2 (IPv6) | IPv6 south transit |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRRouting (FRR) | MT-ID 0 (IPv4) + MT-ID 2 (IPv6) | IPv4 → `r2`, IPv6 → `r3` |
| `r2` | FRR | MT-ID 0 (IPv4 links) | IPv4 north transit |
| `r3` | FRR | MT-ID 0 (IPv4) + MT-ID 2 (IPv6) | IPv6 south transit |
<!-- /only -->
| `r4` | FRR | MT-ID 0 (IPv4) + MT-ID 2 (IPv6) | IPv4 → `r2`, IPv6 → `r3` |

## Concepts for this lab

<!-- only: srl -->
In the previous lab (`isis-ipv6-multi-topology-single-topology-blackhole`), single-topology RFC 5308 blackholed IPv6 at `r1`. IPv4 and IPv6 shared one graph built from TLV 22, and that graph preferred IPv4-only `r2`. The reading lesson `isis-reading-ipv6-multi-topology` covers the background. This lab separates the two families with **RFC 5120 Multi-Topology IS-IS**.
<!-- /only -->
<!-- only: frr -->
In the previous lab (`isis-ipv6-multi-topology-single-topology-blackhole-frr`), single-topology RFC 5308 broke IPv6. IPv4 and IPv6 shared one graph built from TLV 22, and that graph preferred `r2`, whose links are IPv4-only. The reading lesson `isis-reading-ipv6-multi-topology` covers the background. This lab separates the two families with **RFC 5120 Multi-Topology IS-IS**.
<!-- /only -->

**Topologies have numbers.** Each topology has a 12-bit MT-ID (`0–4095`). RFC 5120 §7.5 reserves standard values so every vendor agrees:

<!-- only: srl -->
- **MT-ID 0** is the standard IPv4 unicast topology. It keeps the classic TLV 22 (links) and TLV 135 (IPv4 prefixes), and it includes all four routers. Legacy IPv4-only routers like `r2` need **no configuration changes**. They keep speaking TLV 22 and 135 and ignore the MT TLVs they don't know. So IPv4 stays on the cheaper north path through `r2` (cost `30`).
<!-- /only -->
<!-- only: frr -->
- **MT-ID 0** is the standard IPv4 unicast topology. It keeps the classic TLV 22 (links) and TLV 135 (IPv4 prefixes), and it includes all four routers. IPv4-only routers like `r2` need **no configuration changes**. They keep speaking TLV 22 and 135 and ignore the MT TLVs they don't know. So IPv4 stays on the cheaper north path through `r2` (cost `30`).
<!-- /only -->
- **MT-ID 2** is the IPv6 unicast topology. It builds its own graph from three new TLVs, each tagged with the MT-ID.

**The three MT TLVs.** Each does one job:

| TLV | Name (RFC 5120) | Sent in | Job | In `show isis database detail` |
|-----|-----------------|---------|-----|--------------------------------|
| 229 | Multi-Topology (§7.1) | Intermediate System Hellos (IIHs), and Link State Protocol Data Unit (LSP) fragment 0 | Lists the topologies the router runs | `MT Router Info: ipv4-unicast, ipv6-unicast` |
<!-- only: srl -->
| 222 | MT Intermediate Systems (§7.2) | LSPs | The router's links in one topology, each with its own 24-bit metric | `MT Reachability: 0000.0000.0003.00 (Metric: 10) ipv6-unicast` |
<!-- /only -->
<!-- only: frr -->
| 222 | MT Intermediate Systems (§7.2) | LSPs | The router's links in one topology, each with its own 24-bit metric | `MT Reachability: 0000.0000.0003.00 (Metric: 50) ipv6-unicast` |
<!-- /only -->
| 237 | MT IPv6 Reachability (§7.4) | LSPs | IPv6 prefixes in one topology; replaces TLV 236 | `MT IPv6 Reachability: 2001:db8:2::/64 (Metric: 10) ipv6-unicast` |

**How a link joins MT-ID 2.** The Hellos decide. A link joins MT-ID 2 only when **both** ends list `MT-ID 2` in TLV 229. `r2` never sends TLV 229, so neither `r1` nor `r4` ever puts `r2` in its IPv6 graph. Their TLV 222 then describes an `r1–r3–r4` graph without `r2`.

Step through how each link decides whether it belongs to topology 2:

<!-- only: srl -->
```show
title: TLV 229 in the Hellos decides each link's topologies
text: After Tasks 1 and 2, r1, r3 and r4 announce MT-ID 0 and MT-ID 2; r2 announces nothing new.
simplifies: One Hello per link end; real Hellos repeat every few seconds.
tables:
  "Links in each topology":
    columns: [link, MT-ID 0 (TLV 22), MT-ID 2 (TLV 222)]
    rows:
      - [r1–r2, "-", "-"]
      - [r1–r3, "-", "-"]
      - [r2–r4, "-", "-"]
      - [r3–r4, "-", "-"]
simulate:
  - caption: r1 and r3 both list MT 0 and MT 2 in TLV 229, so r1–r3 is in both topologies. The same happens on r3–r4.
    send:
      - {from: r1, to: r3, label: "IIH: TLV 229 MT 0, 2", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s", "Multi-Topology": "MT 0 IPv4, MT 2 IPv6"}}
      - {from: r3, to: r1, label: "IIH: TLV 229 MT 0, 2", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0003", "Holding Time": "27 s", "Multi-Topology": "MT 0 IPv4, MT 2 IPv6"}}
      - {from: r4, to: r3, label: "IIH: TLV 229 MT 0, 2", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0004", "Holding Time": "30 s", "Multi-Topology": "MT 0 IPv4, MT 2 IPv6"}}
    tables: {"Links in each topology": {set: [[r1–r3, "yes", "yes"], [r3–r4, "yes", "yes"]]}}
  - caption: r2 sends no TLV 229. r1 and r4 still keep r2 as an ordinary IPv4 neighbor, but neither lists r2 in TLV 222.
    send:
      - {from: r2, to: r1, label: "IIH: no TLV 229", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s", "Multi-Topology": "none (MT 0 only)"}}
      - {from: r2, to: r4, label: "IIH: no TLV 229", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s", "Multi-Topology": "none (MT 0 only)"}}
    ports: {r1:e1-1: {text: MT 0 only, tone: info}, r4:eth1: {text: MT 0 only, tone: info}}
    tables: {"Links in each topology": {set: [[r1–r2, "yes", "no"], [r2–r4, "yes", "no"]]}}
  - caption: Topology 2 is just the path r1–r3–r4; r2 isn't in it at all. Topology 0 still has all four links.
```
<!-- /only -->
<!-- only: frr -->
```show
title: TLV 229 in the Hellos decides each link's topologies
text: After Tasks 1 and 2, r1, r3 and r4 announce MT-ID 0 and MT-ID 2; r2 announces nothing new.
simplifies: One Hello per link end; real Hellos repeat every few seconds.
tables:
  "Links in each topology":
    columns: [link, MT-ID 0 (TLV 22), MT-ID 2 (TLV 222)]
    rows:
      - [r1–r2, "-", "-"]
      - [r1–r3, "-", "-"]
      - [r2–r4, "-", "-"]
      - [r3–r4, "-", "-"]
simulate:
  - caption: r1 and r3 both list MT 0 and MT 2 in TLV 229, so r1–r3 is in both topologies. The same happens on r3–r4.
    send:
      - {from: r1, to: r3, label: "IIH: TLV 229 MT 0, 2", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Multi-Topology: "MT 0 IPv4, MT 2 IPv6", IPv6 If Addr: "fe80:: (link-local)"}, tag: [Multi-Topology]}
      - {from: r3, to: r1, label: "IIH: TLV 229 MT 0, 2", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Multi-Topology: "MT 0 IPv4, MT 2 IPv6", IPv6 If Addr: "fe80:: (link-local)"}, tag: [Multi-Topology]}
      - {from: r4, to: r3, label: "IIH: TLV 229 MT 0, 2", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Multi-Topology: "MT 0 IPv4, MT 2 IPv6", IPv6 If Addr: "fe80:: (link-local)"}, tag: [Multi-Topology]}
    tables: {"Links in each topology": {set: [[r1–r3, "yes", "yes"], [r3–r4, "yes", "yes"]]}}
  - caption: r2 sends no TLV 229. r1 and r4 still keep r2 as an ordinary IPv4 neighbor, but neither lists r2 in TLV 222.
    send:
      - {from: r2, to: r1, label: "IIH: no TLV 229", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Multi-Topology: none (MT 0 only)}, tag: [Multi-Topology]}
      - {from: r2, to: r4, label: "IIH: no TLV 229", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Multi-Topology: none (MT 0 only)}, tag: [Multi-Topology]}
    ports: {r1:eth1: {text: MT 0 only, tone: info}, r4:eth1: {text: MT 0 only, tone: info}}
    tables: {"Links in each topology": {set: [[r1–r2, "yes", "no"], [r2–r4, "yes", "no"]]}}
  - caption: Topology 2 is just the path r1–r3–r4; r2 isn't in it at all, and the IPv6 prefix r2's loopback still sends in single-topology TLV 236 is ignored by the Multi-Topology routers. Topology 0 still has all four links.
```
<!-- /only -->

```figure
type: header
title: "TLV 222 MT Intermediate Systems, one neighbor entry"
note: "Layout from RFC 5120 §7.2."
fields:
  - {name: "Type", bits: 8, value: "222"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; the neighbor entry below can repeat"}
  - {name: "Reserved", bits: 4, value: 0, about: "Unused, sent as zero"}
  - {name: "MT ID", short: "MT-ID", bits: 12, value: 2, highlight: true, about: "Multi-Topology ID: which topology these metrics belong to"}
  - {name: "Neighbor System ID", bits: 48, about: "The router at the far end of the link"}
  - {name: "Pseudonode ID", bits: 8, about: "0 for a router, non-zero when the neighbor is a LAN pseudonode"}
  - {name: "Default Metric", bits: 24, about: "Cost of the link in this topology, outbound from the advertising router"}
  - {name: "Sub-TLVs Length", bits: 8, about: "Bytes of sub-TLVs that follow"}
  - {name: "Sub-TLVs", bytes: "0-244", about: "Optional extra attributes of this neighbor"}
```

**One spokesperson per shared link.** A Local Area Network (LAN) has one Designated Intermediate System (DIS). A separate DIS for each topology might seem natural. RFC 5120 rules it out, because nothing stops a router that doesn't understand Multi-Topology from becoming the DIS and writing the pseudonode LSP. So the pseudonode LSP doesn't change: it lists every router on the LAN, whatever topologies they run ([RFC 5120 §3](https://www.rfc-editor.org/rfc/rfc5120.html#section-3)).

**The next hop doesn't change.** MT-ID 2 still takes its IPv6 next hop from TLV 232 in the neighbor's Hello, the link-local address you met in the previous lab.

<!-- only: srl -->
**Move together.** TLV 237 and TLV 236 are different TLVs. A Multi-Topology router reads IPv6 prefixes only from TLV 237, and a single-topology router only from TLV 236. So all the IPv6 routers in the domain (`r1`, `r3` and `r4`) must switch to MT-ID 2 together. The alternative is a vendor transition mode that advertises both TLVs during a live migration; RFC 5120 itself defines none.
<!-- /only -->
<!-- only: frr -->
**Move together.** In FRR, `topology ipv6-unicast` under `router isis` turns MT-ID 2 on. TLV 237 and TLV 236 are different TLVs. A Multi-Topology router reads IPv6 prefixes only from TLV 237, and a single-topology router only from TLV 236. So all the IPv6 routers in the domain (`r1`, `r3` and `r4`) must switch to MT-ID 2 together. The alternative is a vendor transition mode that advertises both TLVs during a live migration; RFC 5120 itself defines none.
<!-- /only -->

<details class="deeper"><summary>Going deeper: how RFC 5120 forms adjacencies and where the per-topology flags live</summary>

**Adjacencies.** On a point-to-point link (RFC 5120 §2.1), each router lists the MT-IDs it runs on
that interface in TLV 229 in its Hello. The adjacency forms as usual, but a neighbor goes into a
topology's TLV 222 only if *both* Hellos listed that MT-ID; routers SHOULD NOT form an adjacency at
all if they share no topology.

On a broadcast Local Area Network (LAN) (§2.2) the rule is different: routers always form
the adjacency, even with no topology in common, so every router agrees on the same Designated Intermediate System (DIS). Topology
membership then only decides what goes into each router's LSP.

**No TLV 229 means MT 0 only.** A router that sends no TLV 229 is treated as running the standard
topology alone (§7.1). That is what keeps old IPv4-only routers like `r2` working unchanged.

The TLV itself is small. Each topology is a 2-byte entry, and a router that sends TLV 229 at all must list **every** topology it runs, MT 0 included. This is what `r1` puts in its Hellos once it runs both topologies:

```figure
type: header
title: TLV 229 in r1's Hello, listing MT 0 and MT 2
note: "Layout from RFC 5120 §7.1; the two topologies are the ones this lab's Hellos list."
fields:
  - {name: Type, bits: 8, value: 229}
  - {name: Length, bits: 8, value: 4, about: "2 bytes per topology"}
  - {name: Overload, short: O, bits: 1, value: 0, about: "per-topology overload; meaningful only in LSP fragment 0"}
  - {name: Attach, short: A, bits: 1, value: 0, about: "per-topology attached bit; meaningful only in LSP fragment 0"}
  - {name: Reserved, short: R R, bits: 2, value: 0}
  - {name: MT ID, bits: 12, value: "0 (standard)"}
  - {name: Overload, short: O, bits: 1, value: 0}
  - {name: Attach, short: A, bits: 1, value: 0}
  - {name: Reserved, short: R R, bits: 2, value: 0}
  - {name: MT ID, bits: 12, value: "2 (IPv6 unicast)", highlight: true}
```

The bytes are `E5 04 00 00 00 02`. In a Hello the O and A bits are set to 0 and ignored (RFC 5120 §7.1); they carry meaning only in a router's LSP fragment 0, and only for topologies other than MT 0 (whose overload and attached bits stay in the LSP header).

One TLV holds up to 127 topologies; if a router sends several TLV 229s in one PDU, the receiver takes the union. TLV 229 anywhere other than a Hello or LSP fragment 0 is ignored.

**The MT-ID field** is 12 bits inside a 2-byte field. RFC 5120 §7.5 reserves the first few values:

| MT-ID | Topology |
|---|---|
| 0 | standard (IPv4 unicast) |
| 1 | IPv4 in-band management |
| 2 | IPv6 unicast |
| 3 | IPv4 multicast |
| 4 | IPv6 multicast |
| 5 | IPv6 in-band management |

**Per-topology Overload and Attached.** The Overload and ATT bits in the LSP header describe MT 0
only (§4). Each other topology gets its own **O** (overload) and **A** (attached) bits next to its
MT-ID in TLV 229, valid only in LSP fragment 0. So a router can be overloaded for IPv6 but not for
IPv4, and attached to Level 2 in one topology but not another (§4). Partition
repair is not supported per topology.

**Cost.** Each topology is a full SPF of its own. Each topology runs its own SPF instance (§6), and each
new topology adds its own TLV 222 and TLV 237 entries to every LSP.

</details>

## Migrating to Multi-Topology IPv6 (MT-ID 2)

<details class="deeper"><summary>Going deeper: RFC 5308 vs RFC 5120 TLV recap and migration rule</summary>

| Function | Single-Topology (RFC 5308) | Multi-Topology MT-ID 2 (RFC 5120) |
|---|---|---|
| Capability | TLV 129 (Network Layer Protocol Identifier, NLPID `0x8e`) | TLV 229 (`M-Topologies`: MT 0, MT 2) |
| Neighbor graph | Shared TLV 22 | Separate TLV 222 (`MT-ISN`) |
| IPv6 prefixes | TLV 236 | TLV 237 (`MT IPv6 Reachability`) |
| Next-hop link-local | TLV 232 (in IIH) | TLV 232 (in IIH) |

Because TLV 237 and TLV 236 are distinct TLVs, an MT-only router will not exchange IPv6 routes with a single-topology-only router. Every IPv6 router in the domain must switch to MT-ID 2 together (or use a vendor transition mode that advertises both TLVs; RFC 5120 itself defines none).

</details>

**Predict.** Before you switch `r1`, `r3` and `r4` to Multi-Topology IPv6, decide what you expect:

- Which TLV will replace TLV 236 in `show isis database detail`?
- Will `r1`'s IPv6 next hop be link-local (`fe80::`) or global (`2001:db8:...`)?
- Which router will the IPv4 traceroute cross, and which the IPv6 one?

<!-- only: srl -->
**Task 1.** On **both** `r1` and `r3` (SR Linux), enable Multi-Topology IPv6 (`multi-topology true`):
<!-- /only -->
<!-- only: frr -->
**Task 1.** On **both** `r1` and `r3`, enable Multi-Topology IPv6 (`topology ipv6-unicast`):
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols isis instance core ipv6-unicast multi-topology true
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router isis core
 topology ipv6-unicast
exit
end
```
<!-- /only -->

<!-- only: srl -->
```on:r3
enter candidate
set / network-instance default protocols isis instance core ipv6-unicast multi-topology true
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
router isis core
 topology ipv6-unicast
exit
end
```
<!-- /only -->

<!-- only: srl -->
`r1` and `r3` now run Multi-Topology, but `r4` doesn't yet. Step through what that gap means before you do Task 2:
<!-- /only -->
<!-- only: frr -->
```on:r1
show isis database detail r1.00-00
```
<!-- /only -->

<!-- only: srl -->
```show
title: Between Task 1 and Task 2
text: r1 and r3 are Multi-Topology now; r4 is still single-topology for a moment.
simplifies: Only IPv6 prefix TLVs are drawn; the gap lasts as long as you take between the two tasks.
tables:
  "IPv6 routes to h2's 2001:db8:2::/64":
    columns: [router, reads, route]
    rows:
      - [r3, TLV 237, "-"]
      - [r1, TLV 237, "-"]
simulate:
  - caption: r4 still advertises h2's subnet in TLV 236. r3 is now Multi-Topology and reads IPv6 prefixes only from TLV 237, so it ignores it.
    send: [{from: r4, to: r3, label: "LSP r4: TLV 236 only", color: "#c92a2a", drop: "r3 reads TLV 237", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r4.00-00", TLVs: "TLV 236 only"}}]
    tables: {"IPv6 routes to h2's 2001:db8:2::/64": {set: [[r3, TLV 237, none], [r1, TLV 237, none]]}}
  - caption: Task 2 moves r4 to Multi-Topology. Its LSP now carries TLV 222 toward r3 and TLV 237 with 2001:db8:2::/64.
    send: [{path: [r4, r3, r1], label: "LSP r4: TLV 222, 237", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r4.00-00", TLVs: "TLV 222, 237"}}]
  - caption: r1's MT-ID 2 SPF finds r1–r3–r4 at 50 + 10 + 10 = 70 and installs the route with r3's link-local address as next hop. IPv6 now flows south while IPv4 stays north.
    tables: {"IPv6 routes to h2's 2001:db8:2::/64": {set: [[r3, TLV 237, "via r4"], [r1, TLV 237, "via r3 fe80::, cost 70"]]}}
    send:
      - {path: [h1, r1, r3, r4, h2], label: "dst 2001:db8:2::10", color: "#2b8a3e"}
      - {path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c", at: 0.4}
```
<!-- /only -->
<!-- only: frr -->
`r1`'s LSP now carries `MT Router Info: ipv6-unicast` (TLV 229), `MT Reachability: 0000.0000.0003.00 (Metric: 50) ipv6-unicast` (TLV 222) and `MT IPv6 Reachability` (TLV 237). TLV 236 is gone. `h1`'s IPv6 still fails: `r4` speaks only single-topology IPv6, so it can't follow `r1` and `r3` into MT-ID 2 yet.
<!-- /only -->

<!-- only: srl -->
**Task 2.** On `r4` (FRR), enable Multi-Topology IPv6 (`topology ipv6-unicast`):
<!-- /only -->
<!-- only: frr -->
Step through what that gap means before you do Task 2:

```show
title: Between Task 1 and Task 2
text: r1 and r3 are Multi-Topology now; r4 is still single-topology for a moment.
simplifies: Only IPv6 prefix TLVs are drawn; the gap lasts as long as you take between the two tasks.
tables:
  "IPv6 routes to h2's 2001:db8:2::/64":
    columns: [router, reads, route]
    rows:
      - [r3, TLV 237, "-"]
      - [r1, TLV 237, "-"]
simulate:
  - caption: r4 still advertises h2's subnet in TLV 236. r3 is now Multi-Topology and reads IPv6 prefixes only from TLV 237, so it ignores it.
    send: [{from: r4, to: r3, label: "LSP r4: TLV 236 only", color: "#c92a2a", drop: "r3 reads TLV 237", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, IPv6 Reach: "2001:db8:2::/64 (TLV 236)"}}]
    tables: {"IPv6 routes to h2's 2001:db8:2::/64": {set: [[r3, TLV 237, none], [r1, TLV 237, none]]}}
  - caption: Task 2 moves r4 to Multi-Topology. Its LSP now carries TLV 222 toward r3 and TLV 237 with 2001:db8:2::/64.
    send: [{path: [r4, r3, r1], label: "LSP r4: TLV 222, 237", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, MT Router Info: "ipv4-unicast, ipv6-unicast", MT IS Reach: "r3 10 (MT 2)", MT IPv6 Reach: "2001:db8:2::/64 m10 (MT 2)"}, new: [MT Router Info, MT IS Reach, MT IPv6 Reach]}]
  - caption: r1's MT-ID 2 SPF finds r1–r3–r4 at 50 + 10 + 10 = 70 and installs the route with r3's link-local address as next hop. IPv6 now flows south while IPv4 stays north.
    tables: {"IPv6 routes to h2's 2001:db8:2::/64": {set: [[r3, TLV 237, "via r4"], [r1, TLV 237, "via r3 fe80::, cost 70"]]}}
    send:
      - {path: [h1, r1, r3, r4, h2], label: "dst 2001:db8:2::10", color: "#2b8a3e"}
      - {path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c", at: 0.4}
```

**Task 2.** On `r4`, enable Multi-Topology IPv6 (`topology ipv6-unicast`):
<!-- /only -->

```on:r4
configure terminal
router isis core
 topology ipv6-unicast
exit
end
```

```vendors
ios-xe:
  cmd: |
    router isis core
     address-family ipv6
      multi-topology
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_ip6-route-mult-isis-xe.html
eos:
  cmd: |
    router isis core
     address-family ipv6 unicast
      multi-topology
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

<!-- only: srl -->
Wait about 10 seconds for `r3`'s next point-to-point (P2P) Hello, carrying TLV 229, to reach `r4`. Then look at the Link-State Database (LSDB) and IPv6 routes on `r4`, the IPv4 and IPv6 routes to `h2` on `r1`, and both pings and traceroutes from `h1`:
<!-- /only -->
<!-- only: frr -->
**Wait about 40 seconds before you look.** `r3`'s next point-to-point (P2P) Hello, carrying TLV 229, reaches `r4` within a few seconds. The routes take longer. FRR rebuilds a router's LSP at most once per `lsp-gen-interval` (30 seconds by default). So the LSPs that carry the new topology follow about 30 seconds after your change, and only then does SPF find the path.

When we measured it, in two runs, `h1` reached `h2` over both IPv4 and IPv6 35 seconds after `r4`'s configuration. The lab's checks wait that long for you, so **Check** passes even if you click it straight away.

Then look at the Link-State Database (LSDB) and IPv6 routes on `r4`, the routes to `h2` on `r1`, and both pings and traceroutes from `h1`:
<!-- /only -->

```on:r4
show isis database detail
show ipv6 route isis
```

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
show network-instance default route-table ipv6-unicast summary
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 192.168.2.0/24
show ipv6 route isis
```
<!-- /only -->

```bash on:h1
ping -c 2 192.168.2.10 && ping -6 -c 2 2001:db8:2::10
traceroute -n -q1 -w1 192.168.2.10
traceroute -6 -n -q1 -w1 2001:db8:2::10
```

Open **Capture** on `r3–r4` with the **IS-IS** preset. Pick a `P2P HELLO` and find TLV 229 (`Multi Topology: IPv6 unicast 0x002`) and TLV 232 (`fe80::...`).

### What happened

Enabling MT-ID 2 split SPF into two independent graphs inside one IS-IS instance.

<!-- only: srl -->
- **The LSDB.** On `r4`, `r1.00-00`, `r3.00-00` and `r4.00-00` now carry TLV 229, TLV 222 (for `r1–r3` and `r3–r4` only) and TLV 237. `r2.00-00` has no MT TLVs at all; it carries only MT-ID 0 TLVs.
<!-- /only -->
<!-- only: frr -->
- **The LSDB.** On `r4`, `r1.00-00`, `r3.00-00` and `r4.00-00` now carry TLV 229, TLV 222 (for `r1–r3` and `r3–r4` only) and TLV 237. `r2.00-00` has no MT TLVs at all.
- **`r2`'s loopback.** Its TLV 236 is single-topology, and the MT routers ignore it. So `2001:db8:ffff::2` is now unreachable over IPv6. That is honest: `r2` has no IPv6 links.
<!-- /only -->
- **IPv4 (MT-ID 0).** It kept `r2` as the shortest path: `r1`'s next hop for `192.168.2.0/24` is `10.0.1.1`.
<!-- only: srl -->
- **IPv6 (MT-ID 2).** `r1` ran MT-ID 2 SPF over TLV 222 alone. It installed `2001:db8:2::/64` south via `r3`'s link-local `fe80::...` (still learned from TLV 232 in `r3`'s Hello), at metric `70` (`50 + 10 + 10`).
- **The capture.** Every P2P Hello on `r3–r4` carries TLV 229 (`0x002`).
<!-- /only -->
<!-- only: frr -->
- **IPv6 (MT-ID 2).** It routed `2001:db8:2::/64` south via `r3`'s link-local `fe80::...`, at metric `70` (`50 + 10 + 10`).
<!-- /only -->

<!-- only: srl -->
Step through the two topologies and the traffic each one carries:
<!-- /only -->
<!-- only: frr -->
Step through the two topologies carrying the two families:
<!-- /only -->

<!-- only: srl -->
```show
title: Incongruent forwarding under RFC 5120 Multi-Topology IS-IS
text: After Tasks 1 and 2, Live mode animates MT-ID 2 Hellos (TLV 229) on r3–r4. Simulate steps through the two topologies, IPv4 (MT 0) crossing r2 while IPv6 (MT 2) crosses r3.
live: {link: "r3:e1-2", filter: "isis", match: "HELLO", label: "P2P IIH (TLV 229)", color: "#1c7ed6"}
simulate:
  - caption: "r1, r3 and r4 now list MT-ID 2 in TLV 229 of their Hellos and LSPs. Their IPv6 links go into TLV 222 and their IPv6 prefixes into TLV 237, both tagged MT-ID 2. r2 sends neither, so topology 2 has only the r1–r3 and r3–r4 links."
    send:
      - {from: r3, to: r4, label: "P2P IIH (TLV 229: MT 0, 2)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0003", "TLV 229": "MT-ID 0, MT-ID 2"}, tag: ["TLV 229"]}
  - caption: "MT-ID 0, the IPv4 topology, still includes r2, so IPv4 SPF keeps the short path via r2. h1's IPv4 traffic with destination address 192.168.2.10 crosses r2 as before."
    send:
      - {path: [h1, r1, r2, r4, h2], label: "IPv4 (MT 0) via r2", color: "#e8590c", pdu: {proto: ICMP Echo request, Dst address: 192.168.2.10}}
  - caption: "MT-ID 2 runs its own SPF over its own links. Its only path is south via r3, at metric 70 (50 + 10 + 10), with r3's fe80:: link-local address as next hop. h1's IPv6 traffic now reaches h2: same instance, two different paths."
    send:
      - {path: [h1, r1, r3, r4, h2], label: "IPv6 (MT 2) via r3", color: "#2b8a3e", pdu: {proto: ICMPv6 Echo request, Dst address: "2001:db8:2::10"}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Incongruent forwarding under RFC 5120 Multi-Topology IS-IS
text: After Tasks 1 and 2, Live mode animates MT-ID 2 Hellos (TLV 229) on r3–r4. Simulate shows IPv4 (MT 0) crossing r2 while IPv6 (MT 2) crosses r3.
live: {link: "r3:eth2", filter: "isis", match: "HELLO", label: "P2P IIH (TLV 229)", color: "#1c7ed6"}
simulate:
  - caption: r3 and r4 list MT 0 and MT 2 in TLV 229 of every Hello, so r3–r4 joins both topologies (r1–r3 does the same). r2 sends no TLV 229, so its links stay in MT 0 only.
    send:
      - {from: r3, to: r4, label: "P2P IIH (TLV 229)", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0003, TLV 229: "MT 0, MT 2", TLV 232: "fe80::..."}, tag: [TLV 229]}
      - {from: r4, to: r3, label: "P2P IIH (TLV 229)", color: "#1c7ed6", at: 0.5, pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0004, TLV 229: "MT 0, MT 2", TLV 232: "fe80::..."}, tag: [TLV 229]}
    ports:
      r3:eth2: {text: MT 0 + MT 2, tone: ok}
      r4:eth2: {text: MT 0 + MT 2, tone: ok}
      r1:eth1: {text: MT 0 only, tone: muted}
      r4:eth1: {text: MT 0 only, tone: muted}
  - caption: IPv4 uses the MT 0 tree, which still holds all four routers. The north path through r2 costs 10 + 10 + 10 = 30, so IPv4 to 192.168.2.10 crosses r2 as before.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "IPv4 (MT 0) via r2", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}}
  - caption: IPv6 uses the MT 2 tree, which has no r2 in it. The only path is south at 50 + 10 + 10 = 70, with r3's link-local address as r1's next hop, and the reply comes back the same way. Different paths per family is fine, because each one is complete.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "IPv6 (MT 2) via r3", color: "#2b8a3e", pdu: {proto: ICMPv6 Echo Request, Source IP: "2001:db8:1::10", Destination IP: "2001:db8:2::10"}}
      - {path: [h2, r4, r3, r1, h1], label: "IPv6 reply via r3", color: "#c2255c", at: 1.2, pdu: {proto: ICMPv6 Echo Reply, Source IP: "2001:db8:2::10", Destination IP: "2001:db8:1::10"}}
```
<!-- /only -->

> **Think about it:** Why did `r1` install `r3`'s **link-local** address (`fe80::...`) as its IPv6 next hop instead of `2001:db8:0:2::1`? How does that help operators who want to run unnumbered global IPv6 core links?

```quiz
question: "After Tasks 1 and 2, which routers do h1's IPv4 and IPv6 traceroutes to h2 cross?"
choices:
  - text: "IPv4 crosses r2; IPv6 crosses r3"
    correct: true
    why: "MT-ID 0 still has all four routers and picks the cheaper north path. MT-ID 2 has no r2 in it, so IPv6 takes r1–r3–r4."
  - text: "Both cross r3 now"
    why: "Multi-Topology leaves MT-ID 0 alone, so IPv4 keeps its cheap path through r2."
  - text: "Both cross r2, and IPv6 still fails"
    why: "That was single topology. With MT-ID 2, r1 has an IPv6 tree that avoids r2 entirely."
```

```quiz
question: "What did r2 need to change for Multi-Topology to work around it?"
choices:
  - text: "Nothing: it keeps sending TLV 22 and 135 and simply never joins MT-ID 2"
    correct: true
    why: "Routers that don't announce MT-ID 2 are left out of that topology by their neighbors. Legacy IPv4 routers keep working unchanged."
  - text: "It had to announce MT-ID 0 in TLV 229"
    why: "MT-ID 0 is the standard topology. A router that sends no TLV 229 at all is treated as MT-ID 0 only."
  - text: "It had to be upgraded to dual-stack"
    why: "Avoiding that upgrade is exactly why Multi-Topology exists during a phased rollout."
```

```quiz
question: "Why does r1 use r3's link-local address as its IPv6 next hop?"
choices:
  - text: "It learns it from TLV 232 in r3's Hello, and link-local works even if the link has no global IPv6 address"
    correct: true
    why: "Every IPv6 interface has a link-local address, so the core can run unnumbered and IS-IS still has a next hop to install."
  - text: "Because MT-ID 2 forbids global next hops"
    why: "Nothing forbids them; link-local simply comes from the Hello for free and needs no addressing plan."
  - text: "Because r3's global address is in MT-ID 0"
    why: "Addresses aren't assigned to topologies. The next hop is just the address the neighbor gave in its Hello."
```

## Summary

- Multi-Topology IS-IS gives each address family its own map. One process keeps a link graph per topology and runs
  SPF on each.
- MT-ID 0 is the standard IPv4 topology, and MT-ID 2 is IPv6 unicast. A router that sends no TLV 229 is in MT-ID 0
  only, so r2 needed no change.
- TLV 229 lists a router's topologies, TLV 222 its links in one topology, and TLV 237 the IPv6 prefixes in one
  topology.
- A link joins MT-ID 2 only if the Hellos from both ends list it.
- A LAN still has one DIS and one unchanged pseudonode LSP, whatever topologies its routers run.
- All the IPv6 routers must move together, because a Multi-Topology router reads IPv6 prefixes only from TLV 237
  and a single-topology router only from TLV 236.
- You moved r1, r3 and r4 to MT-ID 2. IPv4 kept its path through r2, and IPv6 now reaches h2 through r3 at metric
  70.
<!-- only: frr -->
- r2's loopback lost its IPv6 reachability, because the Multi-Topology routers ignore the single-topology TLV that
  carries it.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Multi-Topology IS-IS | One IS-IS process that keeps a separate link graph for each topology (RFC 5120) | Concepts for this lab |
| Multi-Topology ID (MT-ID) | The 12-bit number of a topology | Concepts for this lab |
| MT-ID 0 | The standard IPv4 unicast topology, still in TLVs 22 and 135 | Concepts for this lab |
| MT-ID 2 | The IPv6 unicast topology | Concepts for this lab |
| Multi-Topology (TLV 229) | The list of topologies a router runs, sent in Hellos and LSP fragment 0 | Concepts for this lab |
| MT Intermediate Systems (TLV 222) | A router's links in one topology, each with its own metric | Concepts for this lab |
| MT IPv6 Reachability (TLV 237) | IPv6 prefixes in one topology; it replaces TLV 236 | Concepts for this lab |
| Transition mode | A vendor feature that advertises both TLV 236 and TLV 237 during a migration | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-ipv6-multi-topology-multi-topology-mt2
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-ipv6-multi-topology-multi-topology-mt2-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

- Incongruent IPv4 and IPv6 paths mean IPv4 and IPv6 traffic between the same two hosts traverse different routers — potentially bypassing an IPv4-only firewall or packet-inspection appliance sitting on `r2`.
- Dropping or stripping TLV 229 in Hellos on a single link tears down only the MT-ID 2 IPv6 topology while leaving IPv4 completely green.
- Notice it: `show isis database detail` shows missing `MT Reachability` (TLV 222) on a dual-stack link, and `traceroute` vs `traceroute -6` follow different hops.
- Stop it: enforce identical security policies on both IPv4 and IPv6 transit paths and authenticate all IS-IS PDUs (RFC 5304).

## Further consideration

1. Switching a live dual-stack network from single-topology (TLV 236) to multi-topology (TLVs 222/237) is a flag day unless staged carefully. RFC 5120 defines no transition procedure, and vendors add a "transition mode" that advertises both TLV 236 and TLV 237. How would you stage a production core migration with it without dropping IPv6 traffic?
2. RFC 5120 defines up to 4096 MT-IDs, while IS-IS Flexible Algorithm (RFC 9350) can compute low-latency and other constrained paths inside one topology without a new MT-ID per intent. What operational overhead makes Flex-Algo scale better than one Multi-Topology per service level agreement (SLA)?

## Reference

- [RFC 5120 §2, §4–§7.5](https://www.rfc-editor.org/rfc/rfc5120.html#section-7.1): Multi-Topology IS-IS — MT adjacencies, MT-ID 2 independent SPF, TLV 229 (2-byte entries with O and A bits, all MTs including MT 0, up to 127, union of occurrences), TLV 222, TLV 237, reserved MT-IDs; why there is one DIS and an unchanged pseudonode LSP (§3); February 2008, by Tony Przygienda, Naiming Shen and Nischal Sheth; "used today by many ISPs", with IPv6 islands among its uses (Abstract; Introduction)
<!-- only: srl -->
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `ipv6-unicast multi-topology true`
<!-- /only -->
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `topology ipv6-unicast`
<!-- only: frr -->
- [FRR isisd source, isis_constants.h and isis_lsp.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `DEFAULT_MIN_LSP_GEN_INTERVAL 30`, and `_lsp_regenerate_schedule()` waiting out that interval since the last generation
- Live output from this lab (FRR 10.4.1, Dec 11 2026): checks polled every second after Task 2, a minute after Task 1, in two runs (`h1` reaches `h2` over IPv4 and IPv6 after 35 s)
<!-- /only -->
