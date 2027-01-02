# Why a shared LAN needs a DIS and a pseudonode

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol
(`isis-primer`), and until now every IS-IS link in this module joined exactly two routers. The link-state
routing IS-IS was modeled on had only such point-to-point lines, while IS-IS was designed for networks
where many routers share one Local Area Network (LAN); `isis-reading-broadcast-dis` tells that story.

**The problem: a switch full of routers.** Picture ten routers plugged into one Ethernet switch. Each one can reach the other nine directly. If every router advertised a link to each of the nine, the Link-State Database (LSDB) would hold `10 × 9 = 90` links for one switch. The count grows as `N × (N − 1)`, so it climbs fast as routers join.

**Where this lab fits.** This is the first lab in the broadcast LAN and Designated Intermediate System (DIS) series. Everything you need is taught below; the reading lesson `isis-reading-broadcast-dis` goes further. It is the first of four labs on one shared LAN: here
`r2` joins the LAN and you read the pseudonode that stands for it. `dis-election-preemption` then
moves the DIS role to another router, `dis-csnp-sync` tunes how the
DIS keeps the LAN in sync, and `p2p-over-lan` runs a two-router link as point-to-point.

## Before you start

- `isis-reading-broadcast-dis`: pseudonodes, the Hellos routers send on a Local Area Network (LAN) with their Type-Length-Value (TLV) 6 neighbor list, Designated Intermediate System (DIS) election, and periodic Complete Sequence Numbers PDUs (CSNPs).
<!-- only: srl -->
- `isis-fundamentals-wide-metrics-steering`: Level 2, the backbone level of Intermediate System to Intermediate System (IS-IS); Network Entity Titles (NETs), which carry a router's System ID; Link State Protocol Data Units (LSPs) and their TLV 22 neighbor entries; wide metrics; and disabling hello padding on FRR.
<!-- /only -->
<!-- only: frr -->
- `isis-fundamentals-wide-metrics-steering-frr`: Level 2, the backbone level of Intermediate System to Intermediate System (IS-IS); Network Entity Titles (NETs), which carry a router's System ID; Link State Protocol Data Units (LSPs) and their TLV 22 neighbor entries; wide metrics; and hello padding.
<!-- /only -->

## Scenario

<!-- only: srl -->
Three Level 2 routers share one Ethernet LAN, `10.0.10.0/24`, through a Layer 2 bridge (`sw1`). `r1` runs Nokia Service Router Linux (SR Linux); `r2` and `r3` run FRRouting (FRR). At startup, `r1` and `r3` already run Intermediate System to Intermediate System (IS-IS) on two links: the LAN and a direct cable (`10.0.2.0/31`). Both links are still at the Ethernet default, `broadcast`. `r2` has an Internet Protocol (IP) address on the LAN but does not run IS-IS yet.
<!-- /only -->
<!-- only: frr -->
Three Level 2 routers share one Ethernet LAN, `10.0.10.0/24`, through a Layer 2 bridge (`sw1`). All three run FRRouting (FRR). At startup, `r1` and `r3` already run Intermediate System to Intermediate System (IS-IS) on two links: the LAN and a direct cable (`10.0.2.0/31`). Both links are still at the Ethernet default, `broadcast`. `r2` has an Internet Protocol (IP) address on the LAN but does not run IS-IS yet.
<!-- /only -->

In this lab you join `r2` to the LAN, then look at the adjacencies it forms and at the pseudonode that stands for the LAN.

| Node | Platform | Loopback | Network Entity Title (NET) | Shared LAN interface |
|------|----------|----------|-----|----------------------|
<!-- only: srl -->
| `r1` | SR Linux | `10.255.0.1/32` (`system0`) | `49.0001.0000.0000.0001.00` | `e1-1` `10.0.10.1/24` → sw1 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | `10.255.0.1/32` (`lo`) | `49.0001.0000.0000.0001.00` | `eth1` `10.0.10.1/24` → sw1 |
<!-- /only -->
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.10.2/24` → sw1 |
| `r3` | FRR | `10.255.0.3/32` (`lo`) | `49.0001.0000.0000.0003.00` | `eth1` `10.0.10.3/24` → sw1 |
| `sw1` | Host (bridge) | — | — | `br0` bridging `eth1` (r1), `eth2` (r2), `eth3` (r3) |

## Concepts for this lab

**The fix: pretend the switch is a router.** IS-IS treats the switch itself as a virtual router, called a **pseudonode** (Request for Comments (RFC) 1142 §3.6.7). Each real router advertises one link, into the pseudonode. The pseudonode advertises one link back out to each router. That is `2N` links: `20` instead of `90` for ten routers.

<!-- only: srl -->
**Who speaks for the switch.** A switch sends nothing, so one real router on the LAN speaks for it. That router is the **DIS** (§3.6.6). It originates the **pseudonode LSP**, the map entry that lists the routers on the LAN. Its name is `<DIS-SysID>.<Circuit-ID>-00`. A non-zero middle byte, such as `.93`, marks a pseudonode; `.00` is always a real router's own LSP.
<!-- /only -->
<!-- only: frr -->
**Who speaks for the switch.** A switch sends nothing, so one real router on the LAN speaks for it. That router is the **DIS** (§3.6.6). It originates the **pseudonode LSP**, the map entry that lists the routers on the LAN. Its name is `<DIS-SysID>.<Circuit-ID>-00`. A non-zero middle byte, such as `.91`, marks a pseudonode; `.00` is always a real router's own LSP.
<!-- /only -->

**Why crossing the LAN costs one hop.** Each real router advertises its interface cost (`10`) *into* the pseudonode. The pseudonode lists every attached router at **metric `0`** on the way *out*. So crossing from `r1` to `r3` costs `10 + 0 = 10`, not `20`.

**The two-way check.** Shortest Path First (SPF) uses an edge only if **both** sides list each other. `r1.00-00` must point to the pseudonode, *and* the pseudonode LSP must list `r1.00`.

Here is the LAN at the start of this lab, before `r2` runs IS-IS, as SPF sees it:

<!-- only: srl -->
```show
title: The sw1 pseudonode and the two-way check
text: r1 and r3 run IS-IS on the shared LAN; r3 is its DIS. The chips are the metrics each side advertises.
simplifies: sw1 stands in for the pseudonode; the direct r1–r3 cable and r2 are left out of the picture.
tables:
  "Edges SPF can use on the LAN":
    columns: [edge, listed by, used]
    rows:
      - [r1 → pseudonode, "-", "-"]
      - [pseudonode → r1, "-", "-"]
simulate:
  - caption: r3, the DIS, floods the LAN's pseudonode LSP. It lists r1 and r3 at metric 0.
    send:
      - {from: r3, to: sw1, label: "pseudonode LSP", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.<cid>-00"}}
      - {from: sw1, to: r1, label: "pseudonode LSP", color: "#2b8a3e"}
    ports: {sw1:eth1: {text: "0", tone: ok}, sw1:eth3: {text: "0", tone: ok}}
    tables: {"Edges SPF can use on the LAN": {set: [[pseudonode → r1, pseudonode LSP, "-"]]}}
  - caption: r1's own LSP lists the pseudonode at r1's interface metric, 10. Now both sides list each other, so SPF uses the edge in both directions.
    ports: {r1:e1-1: "10", r3:eth1: "10"}
    tables: {"Edges SPF can use on the LAN": {set: [[r1 → pseudonode, r1.00-00, "yes (both list it)"], [pseudonode → r1, pseudonode LSP, "yes (both list it)"]]}}
  - caption: Suppose r1's LSP pointed at the pseudonode but the pseudonode LSP did not list r1, as happens for a moment while a router joins. SPF would ignore that edge until both sides agree.
    tables: {"Edges SPF can use on the LAN": {set: [[r1 → pseudonode, r1.00-00, "only if the pseudonode lists r1"]]}}
  - caption: With both sides in place, crossing the LAN from r1 to r3 costs 10 + 0 = 10, the same as one real hop.
    send: [{path: [r1, sw1, r3], label: "cost 10 + 0", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: The sw1 pseudonode and the two-way check
text: r1 and r3 run IS-IS on the shared LAN; r3 is its DIS (its starting configuration gives it priority 80, above r1's default 64). The chips are the metrics each side advertises.
simplifies: sw1 stands in for the pseudonode; the direct r1–r3 cable and r2 are left out of the picture.
tables:
  "Edges SPF can use on the LAN":
    columns: [edge, listed by, used]
    rows:
      - [r1 → pseudonode, "-", "-"]
      - [pseudonode → r1, "-", "-"]
simulate:
  - caption: r3, the DIS, floods the LAN's pseudonode LSP. It lists r1 and r3 at metric 0.
    send:
      - {path: [r3, sw1, r1], label: "pseudonode LSP", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.<cid>-00, IS Reach: "r1 0, r3 0"}, tag: [LSP ID]}
    ports: {sw1:eth1: {text: "0", tone: ok}, sw1:eth3: {text: "0", tone: ok}}
    tables: {"Edges SPF can use on the LAN": {set: [[pseudonode → r1, pseudonode LSP, "-"]]}}
  - caption: r1's own LSP lists the pseudonode at r1's interface metric, 10. Now both sides list each other, so SPF uses the edge in both directions.
    ports: {r1:eth1: "10", r3:eth1: "10"}
    tables: {"Edges SPF can use on the LAN": {set: [[r1 → pseudonode, r1.00-00, "yes (both list it)"], [pseudonode → r1, pseudonode LSP, "yes (both list it)"]]}}
  - caption: Suppose r1's LSP pointed at the pseudonode but the pseudonode LSP did not list r1, as happens for a moment while a router joins. SPF would ignore that edge until both sides agree.
    tables: {"Edges SPF can use on the LAN": {set: [[r1 → pseudonode, r1.00-00, "only if the pseudonode lists r1"]]}}
  - caption: With both sides in place, crossing the LAN from r1 to r3 costs 10 + 0 = 10, the same as one real hop.
    send: [{path: [r1, sw1, r3], label: "cost 10 + 0", color: "#e8590c"}]
```
<!-- /only -->

**The DIS vouches for the list.** On an ordinary link, a faulty router might claim a neighbor that isn't really there, and checking both ends catches it. On a LAN, the standard gives that job to the DIS. It has to work out which routers can all communicate with each other, and put those routers, and no others, in the pseudonode LSP ([RFC 1142 §7.2.4](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.2.4)).

**How routers meet on a LAN.** A broadcast LAN has its own kind of Hello. Routers there don't send point-to-point (P2P) Hellos or RFC 5303 TLV 240. Instead they multicast **LAN Intermediate System Hellos (LAN IIHs)**. Level 1 Hellos are PDU Type 15, sent to `01:80:c2:00:00:14` (*AllL1IS*). Level 2 Hellos are PDU Type 16, sent to `01:80:c2:00:00:15` (*AllL2IS*).

Every LAN IIH carries two key fields:

- `LAN ID`: the `<DIS-SysID>.<Circuit-ID>` of the router the sender believes is DIS.
- **TLV 6 (*IS Neighbors*)**: the 6-byte Media Access Control (MAC) address of every neighbor the sender has heard. IS-IS calls that address the **Subnetwork Point of Attachment (SNPA)**.

A router comes up on the LAN in three quick states. `r2` starts in `Down`. It moves to `Initializing` when it hears `r1` and `r3`. It goes `Up` with each one as soon as it sees its own MAC address in that peer's TLV 6.

Step through those three states on `sw1`. The bridge just forwards the multicast frames to every port:

<!-- only: srl -->
```show
title: TLV 6 brings r2 Up on the LAN
text: The chip at r2's port is r2's state; the table is each router's TLV 6 list.
simplifies: MAC addresses shortened to the router's name; only the Hellos that change something are shown.
start:
  ports:
    r2:eth1: {text: Down, tone: muted}
tables:
  "TLV 6 (MACs heard)":
    columns: [router, lists]
    rows:
      - [r1, "r3"]
      - [r2, "-"]
      - [r3, "r1"]
simulate:
  - caption: r1 and r3 multicast their Level 2 LAN Hellos to 01:80:c2:00:00:15. sw1 floods them to every port, so r2 hears both.
    send:
      - {path: [r1, sw1, r2], label: "L2 LAN IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}
      - {path: [r3, sw1, r2], label: "L2 LAN IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0003", "Holding Time": "30 s"}}
  - caption: r2 now hears r1 and r3 but isn't listed by either, so it moves to Initializing and lists their MACs in its own TLV 6.
    send: [{path: [r2, sw1, r1], label: "IIH TLV 6: r1, r3", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s", "IS Neighbors": "r1, r3"}}]
    ports: {r2:eth1: {text: Initializing, tone: warn}}
    tables: {"TLV 6 (MACs heard)": {set: [[r2, "r1, r3"]]}}
  - caption: r1 and r3 have heard r2, so their next Hellos list r2's MAC address too.
    send:
      - {path: [r1, sw1, r2], label: "TLV 6: r3, r2", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s", "IS Neighbors": "r3, r2"}}
      - {path: [r3, sw1, r2], label: "TLV 6: r1, r2", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0003", "Holding Time": "30 s", "IS Neighbors": "r1, r2"}}
    tables: {"TLV 6 (MACs heard)": {set: [[r1, "r3, r2"], [r3, "r1, r2"]]}}
  - caption: r2 sees its own MAC address echoed by each peer and brings each adjacency Up. r1 and r3, seeing r2 list them, do the same.
    ports: {r2:eth1: {text: Up, tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: TLV 6 brings r2 Up on the LAN
text: The chip at r2's port is r2's state; the table is each router's TLV 6 list.
simplifies: MAC addresses shortened to the router's name; only the Hellos that change something are shown.
start:
  ports:
    r2:eth1: {text: Down, tone: muted}
tables:
  "TLV 6 (MACs heard)":
    columns: [router, lists]
    rows:
      - [r1, "r3"]
      - [r2, "-"]
      - [r3, "r1"]
simulate:
  - caption: r1 and r3 multicast their Level 2 LAN Hellos to 01:80:c2:00:00:15. sw1 floods them to every port, so r2 hears both.
    send:
      - {path: [r1, sw1, r2], label: "L2 LAN IIH", color: "#1c7ed6", pdu: {proto: IS-IS L2 LAN IIH, Priority: "64", Holding Time: 30 s, IS Neighbors: r3}}
      - {path: [r3, sw1, r2], label: "L2 LAN IIH", color: "#1c7ed6", pdu: {proto: IS-IS L2 LAN IIH, Priority: "80", Holding Time: 30 s, IS Neighbors: r1}}
  - caption: r2 now hears r1 and r3 but isn't listed by either, so it moves to Initializing and lists their MACs in its own TLV 6.
    send: [{path: [r2, sw1, r1], label: "IIH TLV 6: r1, r3", color: "#1c7ed6", pdu: {proto: IS-IS L2 LAN IIH, Source: r2, Priority: "64", IS Neighbors: "r1, r3"}, new: [IS Neighbors]}]
    ports: {r2:eth1: {text: Initializing, tone: warn}}
    tables: {"TLV 6 (MACs heard)": {set: [[r2, "r1, r3"]]}}
  - caption: r1 and r3 have heard r2, so their next Hellos list r2's MAC address too.
    send:
      - {path: [r1, sw1, r2], label: "TLV 6: r3, r2", color: "#2b8a3e", pdu: {proto: IS-IS L2 LAN IIH, Source: r1, IS Neighbors: "r3, r2"}, new: [IS Neighbors]}
      - {path: [r3, sw1, r2], label: "TLV 6: r1, r2", color: "#2b8a3e", pdu: {proto: IS-IS L2 LAN IIH, Source: r3, IS Neighbors: "r1, r2"}, new: [IS Neighbors]}
    tables: {"TLV 6 (MACs heard)": {set: [[r1, "r3, r2"], [r3, "r1, r2"]]}}
  - caption: r2 sees its own MAC address echoed by each peer and brings each adjacency Up. r1 and r3, seeing r2 list them, do the same.
    ports: {r2:eth1: {text: Up, tone: ok}}
```
<!-- /only -->

```figure
type: header
title: "Level 2 LAN Hello (IIH), carrying TLV 6"
fields:
  - {name: "Common Header", bytes: 8, about: "The 8 fixed bytes that start every IS-IS PDU: protocol discriminator 0x83, version, ID length, PDU type"}
  - {name: "Reserved", bits: 6, value: 0, about: "Unused, sent as zero"}
  - {name: "Circuit Type", bits: 2, about: "Levels the sender runs on this link: 1 Level 1, 2 Level 2, 3 both"}
  - {name: "Source ID", bits: 48, about: "System ID of the router sending this Hello"}
  - {name: "Holding Time", bits: 16, about: "Seconds a neighbor waits for the next Hello before declaring this router down"}
  - {name: "PDU Length", bits: 16, about: "Size of the whole PDU in bytes"}
  - {name: "Reserved ", bits: 1, value: 0, about: "Unused, sent as zero"}
  - {name: "Priority", bits: 7, about: "DIS election priority, 0 to 127; highest wins"}
  - {name: "LAN ID", bits: 56, highlight: true, about: "System ID of the DIS plus its circuit ID byte, as the sender sees it"}
  - {name: "TLVs", bytes: var, about: "Includes TLV 6, IS Neighbors: the MAC addresses this router has heard"}
```

**How the DIS election differs from OSPF.** Open Shortest Path First (OSPF) also elects one router to speak for a LAN: the Designated Router (DR), with a Backup Designated Router (BDR). IS-IS makes two different choices:

- **No backup DIS.** Every router on an IS-IS LAN goes `Up` with every other router: a **full mesh of `Up` adjacencies**. OSPF routers stop at `2-Way` with everyone except the DR and BDR. If the DIS dies, the other IS-IS routers are already `Up` with each other. They elect a new DIS once the old one's Holding Time runs out.
- **Pre-emptive.** The router with the highest priority takes over at once. Priority is a 7-bit number, `0–127`, default `64`. A tie goes to the highest MAC address (SNPA). Even `priority 0` can win if no router has a higher one.

<!-- only: srl -->
You can see both in `show` output. `show isis neighbor` lists every LAN peer as `Up`, with its MAC address under `SNPA`. `show isis database detail` shows the pseudonode LSP with every attached router at `Metric: 0`.
<!-- /only -->
<!-- only: frr -->
You can see all of this in `show` output. `show isis neighbor` lists every LAN peer as `Up`, with its MAC address under `SNPA`. `show isis interface` says whether this router `is DIS` on the LAN. `show isis database detail` shows the pseudonode LSP with every attached router at `Metric: 0`.
<!-- /only -->

<!-- only: srl -->
**Why even a two-router cable starts in broadcast mode.** FRR's network type is `broadcast` unless you configure otherwise ([FRR docs](https://docs.frrouting.org/en/latest/isisd.html)), and in this lab SR Linux's interfaces also start as broadcast. An Ethernet port can't tell whether a switch or a single fiber is on the other end.

So at startup `r3` holds *two* pseudonode LSPs. One is for the three-router switch `sw1` (`10.0.10.0/24`). The other, not needed, is for the direct `r1–r3` cable (`10.0.2.0/31`). In this lab you watch `r2` join the switch; the last lab in the series converts the cable to point-to-point.
<!-- /only -->
<!-- only: frr -->
**Why even a two-router cable starts in broadcast mode.** FRR's network type is `broadcast` unless you configure otherwise ([FRR docs](https://docs.frrouting.org/en/latest/isisd.html)). An Ethernet port can't tell whether a switch or a single cable is on the other end. So at startup the LSDB holds *two* pseudonode LSPs. One is for the three-router switch `sw1` (`10.0.10.0/24`). The other, not needed, is for the direct `r1–r3` cable (`10.0.2.0/31`). In this lab you watch `r2` join the switch; the last lab in the series converts the cable to point-to-point.
<!-- /only -->

Step through why the direct cable gets a pseudonode of its own:

<!-- only: srl -->
```show
title: Two pseudonodes at startup
text: Both of r3's IS-IS interfaces are still broadcast, so each gets its own DIS and pseudonode.
simplifies: Circuit IDs left out; Hellos and the election are squeezed into one step per link.
tables:
  "Pseudonode LSPs held by r3":
    columns: [link, pseudonode LSP]
    rows:
      - [sw1 LAN 10.0.10.0/24, "-"]
      - [r1–r3 cable 10.0.2.0/31, "-"]
simulate:
  - caption: On the sw1 LAN, r1 and r3 exchange LAN Hellos and elect a DIS. r3 wins, because its starting configuration gives it priority 80 on eth1, above r1's default 64. It originates a pseudonode LSP for the LAN, listing r1 and r3 at metric 0.
    send:
      - {path: [r1, sw1, r3], label: "L2 LAN IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}
      - {path: [r3, sw1, r1], label: "L2 LAN IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0003", "Holding Time": "30 s"}}
    ports: {r3:eth1: {text: DIS, tone: ok}}
    tables: {"Pseudonode LSPs held by r3": {set: [[sw1 LAN 10.0.10.0/24, "r3.<cid1>-00"]]}}
  - caption: The r1–r3 cable is Ethernet too, and nothing tells the ports that only one router sits at the other end. They also send LAN Hellos and elect a DIS.
    send:
      - {from: r1, to: r3, label: "L2 LAN IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}
      - {from: r3, to: r1, label: "L2 LAN IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0003", "Holding Time": "30 s"}}
    ports: {r3:eth2: {text: DIS, tone: warn}}
  - caption: So r3 originates a second pseudonode LSP for a "LAN" of exactly two routers. It adds an LSP and an SPF vertex for nothing; the last lab in this series removes it with point-to-point mode.
    tables: {"Pseudonode LSPs held by r3": {set: [[r1–r3 cable 10.0.2.0/31, "r3.<cid2>-00 (not needed)"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Two pseudonodes at startup
text: Both of r1's IS-IS interfaces are still broadcast, so each gets its own DIS and pseudonode.
simplifies: Circuit IDs left out; Hellos and the election are squeezed into one step per link.
tables:
  "Pseudonode LSPs in the LSDB":
    columns: [link, pseudonode LSP]
    rows:
      - [sw1 LAN 10.0.10.0/24, "-"]
      - [r1–r3 cable 10.0.2.0/31, "-"]
simulate:
  - caption: On the sw1 LAN, r1 and r3 exchange LAN Hellos and elect a DIS. r3 wins on priority (80 against 64) and originates a pseudonode LSP for the LAN, listing r1 and r3 at metric 0.
    send:
      - {path: [r1, sw1, r3], label: "L2 LAN IIH", color: "#1c7ed6"}
      - {path: [r3, sw1, r1], label: "L2 LAN IIH", color: "#1c7ed6"}
    ports: {r3:eth1: {text: DIS, tone: ok}}
    tables: {"Pseudonode LSPs in the LSDB": {set: [[sw1 LAN 10.0.10.0/24, "r3.<cid1>-00"]]}}
  - caption: The r1–r3 cable is Ethernet too, and nothing tells the ports that only one router sits at the other end. They also send LAN Hellos and elect a DIS. Both are at 64 there, so the higher MAC address wins; r1 in our run.
    send:
      - {from: r1, to: r3, label: "L2 LAN IIH", color: "#1c7ed6"}
      - {from: r3, to: r1, label: "L2 LAN IIH", color: "#1c7ed6"}
    ports: {r1:eth2: {text: DIS, tone: warn}}
  - caption: So r1 originates a second pseudonode LSP for a "LAN" of exactly two routers. It adds an LSP and an SPF vertex for nothing; the last lab in this series removes it with point-to-point mode.
    tables: {"Pseudonode LSPs in the LSDB": {set: [[r1–r3 cable 10.0.2.0/31, "r1.<cid2>-00 (not needed)"]]}}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: what SPF does at a pseudonode, and what a dead DIS leaves behind</summary>

<!-- only: srl -->
**SPF through a pseudonode, step by step.** On `r1`, SPF starts at `r1` (cost 0) and follows
`r1.00-00`'s TLV 22 edge to the pseudonode `r3.93` (cost 10). Before using it, it checks the other
direction: does `r3.93-00` list `r1`? It does, at metric 0. From the pseudonode it adds every listed
router at 10 + 0 = 10, again only if each of those routers' own LSPs lists `r3.93` back.
<!-- /only -->
<!-- only: frr -->
**SPF through a pseudonode, step by step.** On `r2`, SPF starts at `r2` (cost 0) and follows
`r2.00-00`'s TLV 22 edge to the pseudonode `r3.37` (cost 10). Before using it, it checks the other
direction: does `r3.37-00` list `r2`? It does, at metric 0. From the pseudonode it adds every listed
router at 10 + 0 = 10, again only if each of those routers' own LSPs lists `r3.37` back.
<!-- /only -->

A pseudonode
is a vertex like any other, except that it never has prefixes of its own and SPF never uses it as a
next hop: the next hop for a router reached across the LAN is that router's own address on the LAN,
learned from its Hello (TLV 132).

<!-- only: srl -->
**When the DIS dies.** Suppose `r3` loses power. It can't purge its own pseudonode LSP `r3.93-00`, so the survivors clean up:
<!-- /only -->
<!-- only: frr -->
**When the DIS dies.** Suppose `r3` loses power. It can't purge its own pseudonode LSP `r3.37-00`, so the survivors clean up:
<!-- /only -->

1. `r1` and `r2` stop hearing `r3`. The standard has a DIS send Hellos three times as often so it is missed sooner; SR Linux does, but FRR 10.4 keeps its usual 3 s Hellos and 30 s Holding Time even as DIS, so here the survivors wait up to 30 s.
2. When the hold runs out, each drops its adjacency with `r3`, reruns the election among the
   survivors, and the winner originates a new pseudonode LSP under its own System ID and purges the dead DIS's one (International Organization for Standardization (ISO) standard ISO/IEC 10589 §8.4.4; FRR does this as it becomes DIS).
3. Each survivor reissues its own LSP pointing at the new pseudonode.
<!-- only: srl -->
4. Until that purge reaches everyone, the old `r3.93-00` does no harm: no live router lists it any more, so the two-way check keeps SPF away.
<!-- /only -->
<!-- only: frr -->
4. Until that purge reaches everyone, the old `r3.37-00` does no harm: no live router lists it any more, so the two-way check keeps SPF away.
<!-- /only -->

During steps 1–3, `r1` and `r2` still forward to each other directly, because their own adjacency
never went down: the full mesh of LAN adjacencies is what makes losing the DIS cheap.

**What the Linux bridge contributes.** `sw1` is a plain learning bridge: it floods the IS-IS
multicasts to every port and plays no part in IS-IS. A real switch that snoops multicast, or a
provider service that filters `01:80:c2:00:00:14/15`, breaks the LAN in ways that look like a
one-way link: some routers see each other and some don't.

</details>

## Joining the shared LAN and inspecting the pseudonode

```mermaid
flowchart TD
  r1 -->|metric 10| PN(("Pseudonode<br/>DIS.XX-00"))
  r2 -->|metric 10| PN
  r3 -->|metric 10| PN
  PN -.->|metric 0| r1
  PN -.->|metric 0| r2
  PN -.->|metric 0| r3
```

Look at `r3`'s starting LSDB before touching `r2`:

```on:r3
show isis database detail
```

<!-- only: srl -->
Even with only `r1` and `r3` running IS-IS, you see **two** pseudonode LSPs (`r3.<cid1>-00` for `10.0.10.0/24` and `r3.<cid2>-00` for `10.0.2.0/31`) because both links are currently `broadcast`. Each lists `r1` and `r3` at `Metric: 0`:
<!-- /only -->
<!-- only: frr -->
Even with only `r1` and `r3` running IS-IS, you see **two** pseudonode LSPs, one for `10.0.10.0/24` and one for `10.0.2.0/31`. Both links are still `broadcast`, so each has a DIS. Each pseudonode LSP is named after the router that won DIS on that link, plus a circuit ID byte:
<!-- /only -->

<!-- only: srl -->
```text
r3.93-00             *     51   0x00000001  0x7db7    1122    0/0/0
  Extended Reachability: 0000.0000.0003.00 (Metric: 0)
  Extended Reachability: 0000.0000.0001.00 (Metric: 0)
```
<!-- /only -->
<!-- only: frr -->
- On the sw1 LAN the DIS is always `r3`. Its starting configuration gives it `isis priority 80 level-2` on `eth1`, above `r1`'s default `64`.
- On the `r1–r3` cable both are at `64`, so the higher MAC address wins (`r1` in this run).
<!-- /only -->

<!-- only: srl -->
Read that header from left to right:
<!-- /only -->
<!-- only: frr -->
Each lists `r1` and `r3` at `Metric: 0`. The circuit ID byte is chosen per run, so your pseudonode LSPs may be named differently (another run had `r1.03-00` and `r3.02-00`):
<!-- /only -->

<!-- only: srl -->
- `r3.93-00` is a **pseudonode** because its middle byte, `93`, is non-zero. (`00` would be `r3`'s own router LSP.) `93` is `r3`'s local Circuit ID for that interface. FRR picks it for each interface when the lab starts, so yours may read `7e` or another value.
- `*` marks `r3` as the originator.
- `51` is the PDU length in bytes, `0x00000001` the sequence number and `0x7db7` the checksum.
- `1122` is the remaining lifetime, counting down from `1200 s`.
<!-- /only -->
<!-- only: frr -->
```text
r1.38-00                   51   0x00000001  0x236f    1116    0/0/0
  Extended Reachability: 0000.0000.0001.00 (Metric: 0)
  Extended Reachability: 0000.0000.0003.00 (Metric: 0)
r3.37-00             *     51   0x00000001  0x048d    1151    0/0/0
  Extended Reachability: 0000.0000.0003.00 (Metric: 0)
  Extended Reachability: 0000.0000.0001.00 (Metric: 0)
```

Read the `r3.37-00` header from left to right:

- `r3.37-00` is a **pseudonode** because its middle byte, `37`, is non-zero. (`00` would be `r3`'s own router LSP.) `37` is the DIS's local Circuit ID for that interface: `show isis interface` on `r3` lists `eth1` with `CircId 0x37`.
- `*` marks an LSP this router, `r3`, originated. `r1.38-00`, the cable's pseudonode, has none.
- `51` is the PDU length in bytes, `0x00000001` the sequence number and `0x048d` the checksum.
- `1151` is the remaining lifetime, counting down from `1200 s`.
<!-- /only -->
- `0/0/0` is `ATT/P/OL`.

<!-- only: srl -->
Each `Extended Reachability` line is a TLV 22 return edge at `Metric: 0`.
<!-- /only -->
<!-- only: frr -->
Each `Extended Reachability` line is a TLV 22 return edge at `Metric: 0`. Containerlab draws random MAC addresses at deploy time, so the cable's DIS may differ in your run too.
<!-- /only -->

<details class="deeper"><summary>Going deeper: OSPF DR/BDR vs IS-IS DIS and Linux bridge forwarding</summary>

| Property | OSPF DR / BDR | IS-IS DIS |
|---|---|---|
| **Backup coordinator** | Yes (BDR) | None |
| **Pre-emption** | Non-preemptive | Preemptive |
| **Priority 0** | Ineligible | Still eligible |
| **Tie-breaker** | Highest IPv4 Router ID | Highest MAC address (SNPA) |
| **Non-DR/DIS peering** | Stops at `2-Way` | Full mesh of `Up` adjacencies |
| **Network representation** | Type 2 Network Link State Advertisement (LSA) | Pseudonode LSP `<DIS>.<cid>-00` |

The Institute of Electrical and Electronics Engineers (IEEE) lists `01:80:c2:00:00:00–0f` as reserved addresses for bridge protocols, and 01:80:c2:00:00:14–1d as assigned to the ISO/IEC joint technical committee's subcommittee on intermediate systems ([IEEE group MAC address listing](https://standards.ieee.org/products-services/regauth/grpmac/public/)). The IS-IS LAN multicast addresses (`01:80:c2:00:00:14` for L1 and `01:80:c2:00:00:15` for L2) sit in the second block, and `sw1` floods their frames like any multicast, as the adjacencies in this lab show.

</details>

<!-- only: srl -->
**Predict.** Before you configure `r2`, make three guesses from Concepts, then check them below. Which routers will `show isis neighbor` on `r2` list as `Up` on `eth1`? Which line will be new in the shared LAN's pseudonode LSP? And can `r2`, at the default priority `64`, take the DIS role from `r3` (priority `80`)?
<!-- /only -->
<!-- only: frr -->
**Predict.** Before you configure `r2`, make three guesses from Concepts, then check them below. Which routers will `show isis neighbor` on `r2` list as `Up` on `eth1`? Which line will be new in the shared LAN's pseudonode LSP? And what decides whether `r2`, at the default priority `64`, wins the DIS role?
<!-- /only -->

**Task 1.** On `r2` (FRR), enable IS-IS Level 2 (`router isis core`) with NET `49.0001.0000.0000.0002.00`, `is-type level-2-only`, `metric-style wide`, passive `lo`, and `eth1` left at its default **broadcast** type with `no isis hello padding`:

```on:r2
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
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

Inspect `r2`'s neighbors, `eth1` state, and the updated pseudonode LSP:

```on:r2
show isis neighbor
show isis interface eth1
show isis database detail
```

```vendors
ios-xe:
  cmd: |
    show isis neighbors
    show isis database detail
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-l1.html
junos:
  cmd: show isis database detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-isis-database.html
eos:
  cmd: |
    show isis neighbors
    show isis interface Ethernet1
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

<!-- only: srl -->
`show isis neighbor` lists **both** `r1` and `r3` in state `Up` on `eth1` with each router's MAC address (`SNPA`). In `show isis database detail`, the shared LAN's pseudonode LSP now lists all three routers (`0000.0000.0001.00`, `0000.0000.0002.00`, `0000.0000.0003.00`) at `Metric: 0`.
<!-- /only -->
<!-- only: frr -->
```text
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 r1                  eth1        2  Up            28       aac1.abd6.f64b
 r3                  eth1        2  Up            28       aac1.abae.2977
```

`show isis neighbor` lists **both** `r1` and `r3` in state `Up` on `eth1`. On a broadcast circuit the `SNPA` column is the neighbor's real MAC address (`aac1.abd6.f64b`), learned from the source of its LAN Hellos: compare the `2020.2020.2020` placeholder FRR prints on point-to-point links. In `show isis database detail`, the shared LAN's pseudonode LSP now lists all three routers at `Metric: 0`:

```text
r3.37-00                   62   0x00000002  0x6122    1166    0/0/0
  Extended Reachability: 0000.0000.0003.00 (Metric: 0)
  Extended Reachability: 0000.0000.0001.00 (Metric: 0)
  Extended Reachability: 0000.0000.0002.00 (Metric: 0)
```

`show isis interface eth1` on `r2` ends its Level 2 block with `LAN Priority: 64, is not DIS`: `r2`'s 64 loses to `r3`'s 80 before MAC addresses are compared.
<!-- /only -->

### What happened

`eth1` stayed in `broadcast` mode, so `r2` sent L2 LAN IIHs to `01:80:c2:00:00:15`. Both `r1` and `r3` echoed `r2`'s MAC address in TLV 6. That built a full mesh of `Up` adjacencies across all three routers. The DIS then updated (or originated) the LAN's pseudonode LSP. SPF now sees a clean star: three `metric 10` edges into the pseudonode and three `metric 0` edges back out.

Step through `r2` joining the LAN in Task 1, one round of Hellos at a time:

<!-- only: srl -->
```show
title: LAN L2 Hellos across the shared broadcast segment (sw1)
text: After Task 1, Live mode animates real L2 LAN Hellos on r2–sw1. Simulate steps through r2 joining the LAN and forming Up adjacencies with both r1 and r3.
live: {link: "r2:eth1", filter: "isis", match: "L2 HELLO", label: "L2 LAN IIH", color: "#1c7ed6"}
simulate:
  - caption: "r2's eth1 is broadcast, so it sends Level 2 LAN Hellos to destination MAC 01:80:c2:00:00:15 with priority 64. sw1 copies the frame to every port, so r1 and r3 both hear r2. r2 has heard nobody yet, so its IS Neighbors list (TLV 6) is empty."
    send:
      - {path: [r2, sw1, r1], label: "L2 LAN IIH (prio 64)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Dst MAC": "01:80:c2:00:00:15", "Source ID": "0000.0000.0002", Priority: "64", "Holding Time": "30 s", "IS Neighbors": none}, tag: [Priority, "IS Neighbors"]}
      - {path: [r2, sw1, r3], label: "L2 LAN IIH (prio 64)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Dst MAC": "01:80:c2:00:00:15", "Source ID": "0000.0000.0002", Priority: "64", "Holding Time": "30 s", "IS Neighbors": none}, tag: [Priority, "IS Neighbors"]}
  - caption: "r1 and r3 put r2's MAC address into TLV 6 of their next Hellos. On a LAN the two-way check uses MAC addresses, not System IDs: r2 finds its own MAC in both lists and brings both adjacencies Up."
    send:
      - {path: [r1, sw1, r2], label: "L2 LAN IIH (TLV 6: r2 MAC)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s", "IS Neighbors": "r2 MAC, r3 MAC"}, new: ["IS Neighbors"], tag: ["IS Neighbors"]}
      - {path: [r3, sw1, r2], label: "L2 LAN IIH (TLV 6: r2 MAC)", color: "#2b8a3e", at: 0.1, pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0003", "Holding Time": "30 s", "IS Neighbors": "r1 MAC, r2 MAC"}, new: ["IS Neighbors"], tag: ["IS Neighbors"]}
    ports: {r2:eth1: {text: "Up: r1, r3", tone: ok}}
  - caption: "r2's next Hello lists the MACs of r1 and r3, so they go Up with r2 too. All three routers are now Up with each other on the LAN, and the DIS adds r2 to the LAN's pseudonode LSP."
    send:
      - {path: [r2, sw1, r1], label: "L2 LAN IIH (TLV 6: r1, r3)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002", Priority: "64", "IS Neighbors": "r1 MAC, r3 MAC"}, new: ["IS Neighbors"], tag: ["IS Neighbors"]}
      - {path: [r2, sw1, r3], label: "L2 LAN IIH (TLV 6: r1, r3)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002", Priority: "64", "IS Neighbors": "r1 MAC, r3 MAC"}, new: ["IS Neighbors"], tag: ["IS Neighbors"]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: LAN L2 Hellos across the shared broadcast segment (sw1)
text: After Task 1, Live mode animates real L2 LAN Hellos on r2–sw1. Simulate shows r2 joining the LAN and forming Up adjacencies with both r1 and r3.
live: {link: "r2:eth1", filter: "isis", match: "L2 HELLO", label: "L2 LAN IIH", color: "#1c7ed6"}
start:
  ports:
    r2:eth1: {text: Down, tone: muted}
simulate:
  - caption: r2 multicasts a Level 2 LAN Hello out eth1 to 01:80:c2:00:00:15 at the default priority 64. It has heard nobody yet, so its TLV 6 is empty. sw1 is a plain bridge and floods the frame to r1 and r3.
    send:
      - {path: [r2, sw1, r1], label: "L2 LAN IIH (prio 64)", color: "#1c7ed6", pdu: {proto: IS-IS L2 LAN IIH, Source ID: 0000.0000.0002, Priority: "64", Holding Time: 30 s, IS Neighbors: none}}
      - {path: [r2, sw1, r3], label: "L2 LAN IIH (prio 64)", color: "#1c7ed6", pdu: {proto: IS-IS L2 LAN IIH, Source ID: 0000.0000.0002, Priority: "64", Holding Time: 30 s, IS Neighbors: none}}
  - caption: r1 and r3 have heard r2, so their next Hellos list r2's MAC address in TLV 6. r2 finds itself listed by both and goes Up with each. On a LAN every router is Up with every other, not only with the DIS.
    send:
      - {path: [r1, sw1, r2], label: "L2 LAN IIH (TLV 6: r2 MAC)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LAN IIH, Source ID: 0000.0000.0001, Priority: "64", IS Neighbors: "r3, r2"}, new: [IS Neighbors]}
      - {path: [r3, sw1, r2], label: "L2 LAN IIH (TLV 6: r2 MAC)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LAN IIH, Source ID: 0000.0000.0003, Priority: "80", IS Neighbors: "r1, r2"}, new: [IS Neighbors]}
    ports: {r2:eth1: {text: "Up · Up", tone: ok}}
```
<!-- /only -->

Here is that star after Task 1, and what SPF does with it:

<!-- only: srl -->
```show
title: Three Up adjacencies, one star in the map
text: After Task 1 every router on sw1 is Up with both others, and the pseudonode lists all three.
simplifies: Whichever router is DIS, the map looks the same, so the DIS isn't marked; the direct r1–r3 cable is left out.
start:
  ports:
    r1:e1-1: "Up: r2, r3"
    r2:eth1: "Up: r1, r3"
    r3:eth1: "Up: r1, r2"
tables:
  "Pseudonode LSP for sw1":
    columns: [lists, metric]
    rows:
      - [r1, "0"]
      - [r3, "0"]
simulate:
  - caption: The DIS, r3, floods the updated pseudonode LSP, which now lists r2 as well. r2's priority 64 doesn't beat r3's 80, so the DIS doesn't change; the next lab raises r2 above it.
    send:
      - {path: [r3, sw1, r1], label: "pseudonode LSP", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.<cid>-00"}}
      - {path: [r3, sw1, r2], label: "pseudonode LSP", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.<cid>-00"}}
    tables: {"Pseudonode LSP for sw1": {set: [[r2, "0"]]}}
  - caption: r2's own LSP lists the pseudonode at metric 10, so the two-way check passes and SPF can use r2's edge.
    send: [{path: [r2, sw1, r1], label: "LSP r2.00-00", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00"}}]
  - caption: r2 now reaches r1's and r3's loopbacks across the LAN for 10 + 0 plus the loopback's own metric.
    send:
      - {path: [r2, sw1, r1], label: "dst 10.255.0.1", color: "#e8590c"}
      - {path: [r2, sw1, r3], label: "dst 10.255.0.3", color: "#e8590c"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Three Up adjacencies, one star in the map
text: After Task 1 every router on sw1 is Up with both others, and the pseudonode lists all three.
simplifies: Whichever router is DIS, the map looks the same, so the DIS isn't marked; the direct r1–r3 cable is left out.
start:
  ports:
    r1:eth1: "Up: r2, r3"
    r2:eth1: "Up: r1, r3"
    r3:eth1: "Up: r1, r2"
tables:
  "Pseudonode LSP for sw1":
    columns: [lists, metric]
    rows:
      - [r1, "0"]
      - [r3, "0"]
simulate:
  - caption: The DIS floods the updated pseudonode LSP, which now lists r2 as well.
    send:
      - {path: [r3, sw1, r1], label: "pseudonode LSP", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.<cid>-00, IS Reach: "r1 0, r2 0, r3 0"}, new: [IS Reach], tag: [LSP ID, IS Reach]}
      - {path: [r3, sw1, r2], label: "pseudonode LSP", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.<cid>-00, IS Reach: "r1 0, r2 0, r3 0"}, new: [IS Reach], tag: [LSP ID, IS Reach]}
    tables: {"Pseudonode LSP for sw1": {set: [[r2, "0"]]}}
  - caption: r2's own LSP lists the pseudonode at metric 10, so the two-way check passes and SPF can use r2's edge.
    send: [{path: [r2, sw1, r1], label: "LSP r2.00-00", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, IS Reach: "r3.<cid> (pseudonode) 10", IP Reach: "10.255.0.2/32 m10"}}]
  - caption: r2 now reaches r1's and r3's loopbacks across the LAN for 10 + 0 plus the loopback's own metric.
    send:
      - {path: [r2, sw1, r1], label: "dst 10.255.0.1", color: "#e8590c"}
      - {path: [r2, sw1, r3], label: "dst 10.255.0.3", color: "#e8590c"}
```
<!-- /only -->

The same star in a real run, read from the LSDB before and after Task 1 (FRR chose circuit
<!-- only: srl -->
`0x02` for `r3`'s LAN port in this run):
<!-- /only -->
<!-- only: frr -->
`0xdc` for `r3`'s LAN port in this run):
<!-- /only -->

<!-- only: srl -->
```show
title: The pseudonode LSP before and after r2 joins
text: r3 is DIS on sw1. Its pseudonode LSP, r3.02-00, read on r3 before Task 1 and on r2 after.
simplifies: Only the pseudonode LSP and the two LAN neighbors; the router LSPs and the r1–r3 cable's own pseudonode (r3.03-00) are left out.
scene: {type: terminal, host: "r3, then r2 (FRR 10.4)", prompt: "#", from: "isis-broadcast-dis-lan-dis-pseudonode, show isis database detail, FRR 10.4.1"}
simulate:
  - caption: Before Task 1, on r3. The LAN's pseudonode LSP is 51 bytes, sequence 1, and lists two routers, r3 and r1, each at metric 0.
    run:
      cmd: show isis database detail r3.02-00
      out: |
        r3.02-00             *     51   0x00000001  0x784e    1125    0/0/0
          Extended Reachability: 0000.0000.0003.00 (Metric: 0)
          Extended Reachability: 0000.0000.0001.00 (Metric: 0)
      hl: {"0x00000001": info}
  - caption: After Task 1, on r2. r2 is Up with both r1 and r3 on eth1, each listed with its MAC address.
    run:
      cmd: show isis neighbor
      out: |
         System Id           Interface   L  State         Holdtime SNPA
         r1                  eth1        2  Up            21       1aac.02ff.0001
         r3                  eth1        2  Up            29       aac1.ab05.7cd3
      hl: {"Up": ok}
  - caption: r3, still DIS, has rebuilt the pseudonode LSP. Sequence 2, 62 bytes, and a third Extended Reachability line for r2. The star now has three edges back out, all at metric 0.
    run:
      cmd: show isis database detail r3.02-00
      out: |
        r3.02-00                   62   0x00000002  0xd5e2    1112    0/0/0
          Extended Reachability: 0000.0000.0003.00 (Metric: 0)
          Extended Reachability: 0000.0000.0001.00 (Metric: 0)
          Extended Reachability: 0000.0000.0002.00 (Metric: 0)
      hl: {"0000.0000.0002.00 (Metric: 0)": ok, "0x00000002": info}
  - caption: r2's own LSP has one edge into the star, to the pseudonode 0000.0000.0003.02 at metric 10, so the two-way check passes and SPF can use it.
    run:
      cmd: show isis database detail r2.00-00
      out: |
        r2.00-00             *     91   0x00000002  0x18aa    1181    0/0/0
          Extended Reachability: 0000.0000.0003.02 (Metric: 10)
      hl: {"0000.0000.0003.02 (Metric: 10)": ok}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The pseudonode LSP before and after r2 joins
text: r3 is DIS on sw1. Its pseudonode LSP, r3.dc-00, read on r3 before Task 1 and on r2 after.
simplifies: Only the pseudonode LSP and the two LAN neighbors; the router LSPs and the r1–r3 cable's own pseudonode (r3.e0-00) are left out.
scene: {type: terminal, host: "r3, then r2 (FRR)", prompt: "#", from: "isis-broadcast-dis-lan-dis-pseudonode-frr, show isis database detail, pyite/frr image"}
simulate:
  - caption: Before Task 1, on r3. The LAN's pseudonode LSP is 51 bytes, sequence 1, and lists two routers, r3 and r1, each at metric 0.
    run:
      cmd: show isis database detail r3.dc-00
      out: |
        r3.dc-00             *     51   0x00000001  0x7c6f    1151    0/0/0
          Extended Reachability: 0000.0000.0003.00 (Metric: 0)
          Extended Reachability: 0000.0000.0001.00 (Metric: 0)
      hl: {"0x00000001": info}
  - caption: 42 s after Task 1, on r2. r2 is Up with both r1 and r3 on eth1, each listed with its MAC address.
    run:
      cmd: show isis neighbor
      out: |
         System Id           Interface   L  State         Holdtime SNPA
         r1                  eth1        2  Up            28       aac1.ab3d.86d1
         r3                  eth1        2  Up            27       aac1.ab07.5007
      hl: {"Up": ok}
  - caption: r3, still DIS, has rebuilt the pseudonode LSP. Sequence 2, 62 bytes, and a third Extended Reachability line for r2. The star now has three edges back out, all at metric 0.
    run:
      cmd: show isis database detail r3.dc-00
      out: |
        r3.dc-00                   62   0x00000002  0xd904    1145    0/0/0
          Extended Reachability: 0000.0000.0003.00 (Metric: 0)
          Extended Reachability: 0000.0000.0001.00 (Metric: 0)
          Extended Reachability: 0000.0000.0002.00 (Metric: 0)
      hl: {"0000.0000.0002.00 (Metric: 0)": ok, "0x00000002": info}
  - caption: r2's own LSP has one edge into the star, to the pseudonode 0000.0000.0003.dc at metric 10, so the two-way check passes and SPF can use it.
    run:
      cmd: show isis database detail r2.00-00
      out: |
        r2.00-00             *     91   0x00000002  0xde09    1149    0/0/0
          Extended Reachability: 0000.0000.0003.dc (Metric: 10)
      hl: {"0000.0000.0003.dc (Metric: 10)": ok}
```
<!-- /only -->

> **Think about it:** Because IS-IS already maintains a full mesh of `Up` adjacencies on a LAN, what happens to `r1–r2` peering if the DIS (`r3`) suddenly crashes?

```quiz
question: "After Task 1, how many Up adjacencies does r2 have on eth1?"
choices:
  - text: "Two: one with r1 and one with r3"
    correct: true
    why: "On an IS-IS LAN every router becomes Up with every other one, so r2 peers with both r1 and r3."
  - text: "One: only with the DIS"
    why: "That's closer to OSPF, where routers go Full only with the DR and BDR. IS-IS builds a full mesh."
  - text: "Three: one with each router and one with the pseudonode"
    why: "The pseudonode is a map entry, not a router; nothing sends Hellos for it, so there's no adjacency to it."
```

```quiz
question: "If the DIS on sw1 crashes, what happens to the adjacency between the two surviving routers?"
choices:
  - text: "It stays Up; they elect a new DIS, which originates a new pseudonode LSP"
    correct: true
    why: "The survivors were already Up with each other. Once the old DIS's Holding Time runs out they pick a new DIS, and the map is rebuilt around its pseudonode."
  - text: "It drops until a new DIS is elected"
    why: "Adjacencies on an IS-IS LAN don't depend on the DIS; only the pseudonode LSP does."
  - text: "The backup DIS takes over instantly"
    why: "IS-IS has no backup DIS. It doesn't need one, because the remaining routers are already adjacent."
```

```quiz
question: "Crossing the sw1 LAN from r1 to r3, what does SPF add up?"
choices:
  - text: "r1's metric into the pseudonode (10) plus the pseudonode's metric out to r3 (0): 10"
    correct: true
    why: "The pseudonode lists every router at 0, so the LAN costs one interface metric, as one real hop should."
  - text: "Both routers' interface metrics: 10 + 10 = 20"
    why: "r3's metric of 10 is for r3 sending into the LAN, not for traffic arriving at r3. The 0 on the way out keeps it from being counted twice."
  - text: "Nothing: the LAN is free because sw1 is only a bridge"
    why: "The sender's interface metric still applies, so the LAN costs 10."
```
<!-- only: frr -->

## Explore: the pseudonodes in r1's SPF tree

The diagrams above draw the pseudonode as a bubble. The viewer's **Routing** tab draws the real ones. It reads `r1`'s LSDB (the LSPs `show isis database detail` prints) and runs SPF on it in your browser. It draws the tree on the map, replays it one vertex at a time, and checks the result against `r1`'s own routes.

**What you will watch.** IS-IS SPF keeps two lists (ISO/IEC 10589 Annex C.2, reprinted in RFC 1142):

- **`PATHS`**: the finished tree.
- **`TENT`**: the tentative candidates.

Each round, the cheapest `TENT` entry moves into `PATHS`, and its LSP's neighbors are added to `TENT`. A pseudonode is a vertex like a router. A router's link into it costs the router's interface metric (TLV 22, RFC 5305 §3). Its links out cost 0 (RFC 1142 §7.2.3). And a link is used only if both ends report it (§7.2.8.2, the two-way check): the router's LSP must list the pseudonode, and the pseudonode's LSP must list the router.

```show
title: r1's SPF through two pseudonodes, and what a resigning DIS breaks
text: The rounds of r1's SPF as the Routing tab replays them, then r3's cable to sw1 pulled. Chips on sw1 are the pseudonode's metric out; the chip on r1 says what r1 reaches across the LAN.
simplifies: The sw1 pseudonode is drawn at sw1 and called "sw1 PN", the cable's one "cable PN"; their real names (DIS System ID plus circuit ID) change from run to run. Loopbacks are added after the tree and aren't shown.
tables:
  "r1's PATHS":
    columns: [vertex, cost, next hop]
    rows:
      - [r1, "0", "—"]
  "TENT":
    columns: [vertex, cost, next hop]
    rows:
      - [sw1 PN, "10", direct]
      - [cable PN, "20", direct]
simulate:
  - caption: r1 puts itself in PATHS at cost 0. Its LSP lists two pseudonodes, sw1's at metric 10 and the r1–r3 cable's at 20, and each lists r1 back, so both go on TENT.
  - caption: The sw1 pseudonode is cheapest and moves into PATHS at 10. Its links out cost 0, and r2 and r3 both list it back, so both join TENT at 10 + 0 = 10.
    ports: {sw1:eth2: {text: "0", tone: ok}, sw1:eth3: {text: "0", tone: ok}}
    tables: {"r1's PATHS": {set: [[sw1 PN, "10", direct]]}, "TENT": {del: [sw1 PN], set: [[r2, "10", r2], [r3, "10", r3]]}}
  - caption: r2 and r3 move in at 10. Through r3 the cable's pseudonode would cost 10 + 20 = 30, more than its 20, so nothing changes.
    ports: {r1:eth1: {text: "r2, r3", tone: ok}}
    tables: {"r1's PATHS": {set: [[r2, "10", r2], [r3, "10", r3]]}, "TENT": {del: [r2, r3]}}
  - caption: The cable's pseudonode moves in at 20 and TENT is empty. Each loopback is advertised at metric 10, so r1's routes to them cost 20, and the Routing tab marks both with a ✓.
    tables: {"r1's PATHS": {set: [[cable PN, "20", direct]]}, "TENT": {del: [cable PN]}}
  - caption: r3's cable to sw1 is pulled. r3 resigns as DIS and purges the sw1 pseudonode's LSP, so it lists nobody. r1 and r2 still list it, which fails the two-way check. r2 drops out of the tree, and r3 is reached only over the cable, at 20.
    links: {r3:eth1: down}
    ports: {sw1:eth2: null, sw1:eth3: null, r1:eth1: {text: "nothing", tone: bad}}
    tables: {"r1's PATHS": {del: [sw1 PN, r2], set: [[r3, "20", r3]]}}
  - caption: About 30 s later r1 and r2 give up on r3 and elect a new DIS between them. Its new pseudonode lists both, and r2 is back at 10.
    ports: {sw1:eth2: {text: "0", tone: ok}, r1:eth1: {text: "r2", tone: ok}}
    tables: {"r1's PATHS": {set: [[new sw1 PN, "10", direct], [r2, "10", r2]]}}
```

**Predict.** Before you pull the cable, predict what `show ip route 10.255.0.2/32` on `r1` prints just after. And what happens when you plug it back in and `r3`, at priority 80, returns?

1. On the lab page, click **⛶ Open the viewer**, then pick its **Routing** tab and **SPF tree**, **Rooted at** `r1`. Beside it the tab says `level-2 (area tag core)`. Each pseudonode is drawn as a diamond: the sw1 LAN's sits on `sw1` itself, behind its icon (its cost badge, 10, is beside `sw1`), and the cable's is on the `r1–r3` cable, with badge 20.

   Their names in the table match `show isis database`: the sw1 LAN's was named after `r3` in every run (`r3.02`), and the cable's after whichever router won there (`r3.03` in one run, `r1.03` in another).

2. Read the table: `r1` 0, the sw1 pseudonode 10 `direct`, `r2` 10 via `r2`, `r3` 10 via `r3`, and the cable's pseudonode 20 `direct`. A pseudonode is never a next hop: `r1` is attached to both, and the next hop for `r2` is `r2`'s own address on the LAN. The last column says `✓ 10.255.0.2/32` and `✓ 10.255.0.3/32`; hover over a ✓ to see `10.255.0.2/32: 20 via r2`, the tree's 10 plus the loopback's metric 10. The summary reads `✓ 2 routes in r1's routing table match this tree.`

3. Click **|◀**, then **▶** through the 5 steps, with **`TENT`** below the table. At step 4 the caption reads `Through r3, r3.03 would cost 30, more than its 20: no change.` (with your run's name for the cable's pseudonode).

4. Click the `r3–sw1` link on the map and choose **✂ Pull this cable** (`r3 eth1 ⇄ sw1 eth3`). Within a few seconds the tab says `The database changed: the tree was computed again.`

   In our three runs, three things changed. `r3` was at 20 via `r3`, over the cable, its route ✓ at 30. `r2` was gone, listed under `Never reached`. And the sw1 pseudonode's diamond was gone from the map. A note below the table explains why: `r3.02's LSP was purged (its DIS resigned), so SPF leaves it out; routers that still list it fail the two-way check until they update`. Check on `r1`:

   ```on:r1
   show ip route 10.255.0.2/32
   show isis database
   ```

   `% Network not in table`, for about 30 s each time. Then a new sw1 pseudonode appeared (named after `r1` in our runs), listing `r1` and `r2`, and `r2` was back at 10.

5. Click **Reconnect** in the cable's menu. `r3`'s priority 80 takes the DIS role back, and in our runs `r1` lost its route to `r2` again, for 15 to 30 s, before the tree was back to two pseudonodes. The emptied one stays on the map as an unconnected diamond for a while. The check compares next-hop routers, not interfaces: after the reconnect, two of our runs showed `r3`'s route ✓ at 20 while `show ip route 10.255.0.3/32` said `10.0.2.1, via eth2`, the cable.

### What happened

When `r3`'s `eth1` went down, `r3` resigned as DIS on that LAN. A resigning DIS purges its pseudonode LSP (RFC 1142 §7.2.3). A purged LSP keeps only its header (§7.3.16.4): `show isis database` showed `r3.02-00` at 27 bytes, its holdtime in parentheses.

`r1` and `r2` still listed `r3.02` in their own LSPs. They learn that `r3` is gone only when its Hellos have stopped for the 30 s Holding Time. Meanwhile the two-way check failed on both their links. They share a switch, but on a LAN the only edges in the map run through the pseudonode, so SPF had no path between them.

When the Holding Time ran out, they elected a new DIS. Both were at priority 64, so the higher MAC address won (§8.4.4). The new DIS originated a fresh pseudonode LSP.

Compare the dead DIS in the fold above. A dead DIS can't purge anything, so its old pseudonode LSP still lists everyone, the two-way check still passes, and SPF keeps using it. A live DIS that loses its LAN port empties the pseudonode at once, and the others notice only when the Holding Time runs out.

```quiz
question: "After r3's sw1 cable is pulled, why can't r1 reach r2 for about 30 seconds, although both are still on sw1?"
choices:
  - text: "The pseudonode LSP lists nobody, but r1 and r2 still point at it, so the two-way check fails"
    correct: true
    why: "r3 purged its pseudonode LSP when it resigned. Until the Holding Time expires and a new DIS is elected, the only edges between r1 and r2 run through a pseudonode that doesn't list them."
  - text: "sw1 stops forwarding frames when one port goes down"
    why: "sw1 is a plain bridge, and only r3's port on it went down; it still carries r1's and r2's frames to each other."
  - text: "r1 and r2 need a DIS to form an adjacency"
    why: "IS-IS LAN adjacencies don't depend on the DIS. What depends on it is the pseudonode LSP that SPF uses."
```
<!-- /only -->

## Summary

- If every router on a switch advertised a link to every other, ten routers would need 90 links. IS-IS treats the
  switch as a virtual router, the pseudonode, and needs only 20.
- One real router, the DIS, speaks for the switch. It originates the pseudonode LSP, which lists every router on
  the LAN.
- A router's link into the pseudonode costs its interface metric, and the link back out costs 0. So crossing the
  LAN costs 10, not 20.
- SPF uses a link only if both ends list each other: the router's LSP must name the pseudonode, and the
  pseudonode's LSP must name the router.
- LAN Hellos carry TLV 6, the MAC addresses the sender has heard. A router goes Up with a neighbor once it sees its
  own address there.
- The highest priority wins the DIS election, and the highest MAC address breaks a tie. A better candidate takes
  over at once, and there is no backup DIS.
- You enabled IS-IS on r2. It went Up with both r1 and r3, and the LAN's pseudonode LSP then listed all three
  routers at metric 0. r3, at priority 80, stayed DIS.
<!-- only: srl -->
- The two-router cable between r1 and r3 is also in broadcast mode, so it has a pseudonode it doesn't need.
<!-- /only -->
<!-- only: frr -->
- The two-router cable between r1 and r3 is also in broadcast mode, so it has a pseudonode it doesn't need. When
  you pulled r3's LAN cable, r3 purged its pseudonode LSP, and r1 lost its route to r2 for about 30 seconds.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Pseudonode | The virtual router that stands for a shared LAN in the IS-IS map | Concepts for this lab |
| Designated Intermediate System (DIS) | The router elected to speak for a LAN and originate its pseudonode LSP | Concepts for this lab |
| Pseudonode LSP | The LSP that lists every router on a LAN at metric 0; its middle byte is not zero | Concepts for this lab |
| Two-way check | SPF uses a link only if both ends list each other | Concepts for this lab |
| LAN Hello (LAN IIH) | The multicast Hello of a broadcast LAN, with a priority, a LAN ID and TLV 6 | Concepts for this lab |
| LAN ID | The System ID and circuit ID of the router the sender believes is DIS | Concepts for this lab |
| TLV 6 (IS Neighbors) | The MAC address of every neighbor the sender has heard | Concepts for this lab |
| Subnetwork Point of Attachment (SNPA) | The IS-IS name for a neighbor's Layer 2 address, here its MAC address | Concepts for this lab |
| Priority | A 7-bit number, 64 by default; the highest on the LAN wins the DIS election | Concepts for this lab |
| Circuit ID | The DIS's own number for the interface, used as the pseudonode's byte in the LSP ID | Joining the shared LAN and inspecting the pseudonode |
<!-- only: frr -->
| PATHS and TENT | The two lists SPF keeps: the finished tree and the tentative candidates | Explore: the pseudonodes in r1's SPF tree |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-broadcast-dis-lan-dis-pseudonode
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-broadcast-dis-lan-dis-pseudonode-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

- On a shared broadcast LAN, any host plugged into the switch can send unauthenticated L2 LAN IIHs to `01:80:c2:00:00:15` and join the IS-IS full mesh without needing an IP address.
- Because `priority 127` pre-empts immediately, a rogue device can hijack the DIS role and originate a malicious pseudonode LSP that drops legitimate neighbors from the LAN graph.
- Notice it: `show isis neighbor` or `show isis database detail` shows an unknown System ID or unexpected MAC address (`SNPA`) in the pseudonode LSP.
- Stop it: authenticate IS-IS Hellos and LSPs (RFC 5304), isolate router-to-router Virtual LANs (VLANs) from host ports, and use point-to-point links wherever only two routers meet.

## Further consideration

1. IS-IS chose a single pre-emptive DIS with no backup, whereas OSPF chose a non-preemptive DR plus a standby BDR. Compare failure recovery and transient churn when (a) the current DIS/DR crashes, and (b) a higher-priority router boots back up.
2. In OSPF, `priority 0` disqualifies a router from ever becoming DR, whereas in IS-IS `priority 0` still wins if every neighbor is down or also `priority 0`. How do operators keep an edge router from becoming DIS on a shared Internet Exchange Point (IXP) VLAN?

## Reference

- Radia Perlman, Ross Callon and Michael Shand, ["Routing Architecture"](https://www.zx.net.nz/mirror/digital/DTJ/www.hpl.hp.com/hpjournal/dtj/vol5num1/vol5num1art5.pdf), Digital Technical Journal vol. 5 no. 1, 1993: the ARPANET link-state routing IS-IS was modeled on assumed point-to-point lines; IS-IS was designed for DECnet Phase V, where many routers share a LAN (§5, §7) (Introduction)
- [IEEE group MAC address listing](https://standards.ieee.org/products-services/regauth/grpmac/public/): 01-80-C2-00-00-00 to 0F reserved for bridge protocols; 14 to 1D assigned to ISO/IEC JTC1/SC6 (intermediate systems)
- [RFC 1142 §3.6.6–§3.6.7](https://www.rfc-editor.org/rfc/rfc1142.html#section-3.6): Definitions of Designated Intermediate System (DIS) and Pseudonode
- [RFC 1142 §8.4](https://www.rfc-editor.org/rfc/rfc1142.html#section-8.4): Broadcast LAN IIH procedures and TLV 6 neighbor verification
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): Broadcast circuit defaults and `show isis interface`
<!-- only: srl -->
- [RFC 1142 §8.4.4](https://www.rfc-editor.org/rfc/rfc1142.html): a new DIS purges the pseudonode LSPs of the previous one; the DIS lists only the routers that can all communicate (§7.2.4)
<!-- /only -->
- [FRR isisd source, isis_pdu.c and isis_dr.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_dr.c): FRR keeps its configured Hello interval and Holding Time while DIS, and a new DIS purges the previous DIS's pseudonode LSP
<!-- only: srl -->
- [SR Linux 25.10.1 YANG, srl_nokia-isis.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang): defaults: Hello interval 9 s (3 s while DIS), multiplier 3, route preference L1/L2 internal 15/18 and external 160/165, LSP refresh = half the 1200 s lifetime (600 s), Hello padding disabled
<!-- /only -->
<!-- only: frr -->
- [RFC 1142 §8.4.4, §7.2.3, §7.2.8.2, §7.3.16.4, Annex C.2](https://www.rfc-editor.org/rfc/rfc1142.html): §8.4.4: a new DIS purges the pseudonode LSPs of the previous one; §7.2.3: pseudonode links out at metric 0, and a resigning DIS purges its pseudonode LSP; §7.2.8.2: the two-way connectivity check; §7.3.16.4: a purged LSP keeps only its header; Annex C.2: the `PATHS` and `TENT` lists, pseudonodes before routers at a tie (Explore); the DIS lists only the routers that can all communicate (§7.2.4)
- [RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305.html#section-3): the Extended IS Reachability TLV (22) carrying each router's metric into the pseudonode (Explore)
- Live output from the viewer's **Routing** tab and `show ip route` / `show isis database` on this lab: the tree with two pseudonodes, and three pulls and reconnects of `r3`'s cable to `sw1` (Explore)
<!-- /only -->
