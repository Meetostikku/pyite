# Proving topology-prefix decoupling

## Introduction

**OSPFv3 in brief.** Open Shortest Path First version 3 (OSPFv3) is OSPF redesigned for Internet
Protocol version 6 (IPv6). The first lab of this series, `ospf-ospfv3-link-local`, tells its story and
shows its neighbors talking over link-local addresses.

**The problem: a new address that changes the map.** In OSPF version 2, a router's prefixes sit inside
the same advertisement that describes its links. Add a subnet, and every router in the area receives
a new copy of that description of the router's links, although no link has changed.

**Where it came from.** OSPFv3 took the prefixes out of the advertisements that describe the topology,
so that those no longer depend on the network protocol (Request for Comments (RFC) 5340 §2.8). A new
prefix now changes only a separate advertisement that lists prefixes.

**Where this lab fits.** This is the second of three labs in the OSPFv3 series. It keeps the network
from `link-local` and adds one prefix to `r1`. The last lab of the series, `instance-id`, looks at a
broadcast segment.

## Before you start

- `ospf-ospfv3-link-local-frr`: how Open Shortest Path First version 3 (OSPFv3) neighbors talk over link-local addresses, and
  the jobs of the Link-State Advertisement (LSA) types used here: Router (`0x2001`), Intra-Area-Prefix (`0x2009`) and
  Inter-Area-Prefix (`0x2003`).

## Scenario

In the last lab you brought up multi-area OSPFv3 on `r2`, connecting Area 1 (`r1–r2`) to Area 0 (`r2–r3`). In this lab you add a new Internet Protocol version 6 (IPv6) stub prefix, `2001:db8:100::/64`, on `r1`. You will prove that OSPFv3 updates only the **Intra-Area-Prefix-LSA**. `r1`'s Router-LSA stays untouched, and the other routers don't rerun the full Shortest Path First (SPF) calculation.

| Node | Platform | Role | New Stub Prefix |
|------|----------|------|-----------------|
| `r1` | FRRouting (FRR) | Area 1 internal router | `lo0` `2001:db8:100::1/64` (passive) |
| `r2` | FRR | Area Border Router (ABR) (Area 1 ↔ Area 0) | translates to Inter-Area-Prefix-LSA |
| `r3` | FRR | Area 0 router | installs `2001:db8:100::/64` |

## Concepts for this lab

In `ospf-ospfv3-link-local-frr` you saw that a `Router-LSA` (`0x2001`) carries no IPv6 prefixes at all. (For the full OSPFv3 redesign, read `ospf-reading-ospfv3`.) This lab proves that topology and prefixes really are separate: the **topology-prefix decoupling**. It looks inside the **`Intra-Area-Prefix-LSA` (`0x2009`)** and explains the **Partial Route Calculation (PRC)** that the split makes possible.

### Road map vs phone book: why prefixes moved out of Router-LSAs

**The problem.** In Open Shortest Path First version 2 (OSPFv2) (`ospf-lsdb-spf-lsa-flooding-frr`), stub subnets live inside each router's **Type 1 Router-LSA**. Say a customer interface or a passive loopback flaps. The router must rebuild and re-flood its entire Router-LSA. Every router in the area then re-reads the topology graph and re-runs SPF, though not a single router-to-router cable changed.

**The fix.** Think of a road map versus a phone book. If a new business opens on Main Street, you update the phone book; you don't redraw the street map. OSPFv3 splits the road map (`Router-LSA` `0x2001` and `Network-LSA` `0x2002`) from the phone book (`Intra-Area-Prefix-LSA` `0x2009`, Request for Comments (RFC) 5340 §4.4.3.9). Where the analogy stops: each phone-book entry still says which spot on the map it belongs to, as the next section shows.

**What the RFC gives as the point.** RFC 5340 says that Router-LSAs and Network-LSAs now describe the topology "in a network-protocol-independent manner", with addresses moved to new LSAs ([RFC 5340 §2.8](https://www.rfc-editor.org/rfc/rfc5340.html#section-2.8)). In other words, the road map no longer cares what kind of address you look up. That section doesn't mention smaller updates or less recalculation; those are what you get from the split, and what this lab lets you see.

### How `Intra-Area-Prefix-LSA` (`0x2009`) attaches to the SPF tree

An `Intra-Area-Prefix-LSA` has to say whose prefixes these are. So it begins with three reference fields that point at a vertex (a point) of the topology graph:

- **`Referenced LS Type`**: `0x2001` for a router's own stub and loopback prefixes, or `0x2002` for a broadcast segment, described by its Designated Router (DR).
- **`Referenced Link State ID`** and **`Referenced Advertising Router`**: which LSA of that type, exactly.

After them comes a compact list of prefixes. Each has its own length, options and metric.

```figure
type: header
title: OSPFv3 Intra-Area-Prefix-LSA body, after the 20-byte LSA header
note: "Layout from RFC 5340 Appendix A.4.10."
fields:
  - {name: Number of Prefixes, short: Count, bits: 16, about: "How many prefixes follow"}
  - {name: Referenced LS Type, short: Ref. LS Type, bits: 16, highlight: true, about: "LSA type the prefixes attach to: 0x2001 router or 0x2002 network"}
  - {name: Referenced Link State ID, short: Ref. LS ID, bits: 32, highlight: true, about: "Link State ID of the referenced LSA"}
  - {name: Referenced Advertising Router, short: Ref. Adv. Router, bits: 32, about: "Router that originated the referenced LSA"}
  - {name: Prefixes, bits: var, about: "Each has a prefix length, options, metric and address prefix"}
```

Step through how `r2` hangs `r1`'s prefixes on its SPF tree today:

```show
title: Prefix LSAs point at a vertex in the tree
text: r2's view of Area 1. r1's Router-LSA makes r1 a vertex; r1's Intra-Area-Prefix-LSA says which prefixes hang off it.
simplifies: Shows the LSAs r1 already has before Task 1; their sequence numbers are left out.
tables:
  "r2: Area 1 routes":
    columns: [prefix, attached to, cost]
    rows: []
simulate:
  - caption: r1's Router-LSA (0x2001, Link State ID 0.0.0.0, Advertising Router 10.255.0.1) lists its point-to-point neighbor r2. SPF puts r1 in r2's tree at cost 10. No prefixes yet.
    send: [{from: r1, to: r2, label: "0x2001 · neighbors only", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.1, LSA: Router-LSA (0x2001), Link State ID: 0.0.0.0, Adv Router: 10.255.0.1, Links: p2p to 10.255.0.2, Prefixes: none}, tag: [Links, Prefixes], color: "#1c7ed6"}]
  - caption: r1's Intra-Area-Prefix-LSA (0x2009) starts with a reference, type 0x2001, ID 0.0.0.0, router 10.255.0.1. It means "these prefixes belong to r1's router vertex".
    send: [{from: r1, to: r2, label: "0x2009 · ref r1 · prefixes", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.1, LSA: Intra-Area-Prefix (0x2009), Ref LS Type: 0x2001, Ref LS ID: 0.0.0.0, Ref Adv Router: 10.255.0.1, Prefixes: "2001:db8:1::/64, …ffff::1/128"}, tag: [Ref LS Type, Prefixes], color: "#2b8a3e"}]
  - caption: r2 attaches each listed prefix as a leaf under r1, at r1's cost plus the prefix's metric, with r1's link-local next hop.
    tables: {"r2: Area 1 routes": {set: [["2001:db8:1::/64", r1, "10 + metric"], ["2001:db8:ffff::1/128", r1, "10 + metric"]]}}
```

**What the split buys.** Picture an edge router hosting 200 customer subnets, which adds or loses one `/64`. Only its `Intra-Area-Prefix-LSA` (`0x2009`) gets a new sequence number and floods. Receivers see that its `Router-LSA` (`0x2001`) did **not** change. So they can skip the Dijkstra phase and run a PRC: they update only the leaf prefixes hanging off a vertex they have already computed. How much time that saves depends on the area's size, the router's processor and the implementation.

FRR's `ospf6d` takes the shortcut. A changed Intra-Area-Prefix-LSA goes to `ospf6_intra_prefix_lsa_add()`, which recomputes just that LSA's prefixes. Only Router-, Network- and Link-LSA changes schedule SPF. You will measure what that means for each router below.

Across area borders, the ABR translates each new `0x2009` prefix into an **`Inter-Area-Prefix-LSA` (`0x2003`)** for Area 0. No Area 0 Router-LSA changes either.

<details class="deeper"><summary>Going deeper: which change re-floods which LSA, and what receivers must recompute</summary>

The split only pays off if you know which events touch which LSA. RFC 5340 §4.4.3 sets the rules:

| Event on `r1` | LSA re-originated | Topology changed? | Receivers need |
|---------------|-------------------|-------------------|----------------|
| Add or remove a stub prefix (this lab) | its Intra-Area-Prefix-LSA referencing `0x2001` | no | prefix update only |
| Change the cost of a passive interface's prefix | the same Intra-Area-Prefix-LSA (the prefix carries its own metric) | no | prefix update only |
| Change the cost of a transit link, or a neighbor goes `Full` or down | Router-LSA `0x2001` | yes | full SPF |
| Change a prefix on a Local Area Network (LAN) | its Link-LSA; then the DR's Intra-Area-Prefix-LSA referencing `0x2002` | no | prefix update only |
| A prefix appears in another area | the ABR's Inter-Area-Prefix-LSA `0x2003` | no | inter-area update only (RFC 2328 §16.5 style) |

A router may split its prefixes across several Intra-Area-Prefix-LSAs, told apart by Link State ID, so that one LSA never outgrows a packet. Every one of them carries the same three reference fields that tie it to a vertex.

Whether a receiver really skips Dijkstra is the implementation's choice: the RFC makes it possible by keeping the Router-LSA unchanged, and a router that runs a full SPF anyway still computes the right answer. OSPFv2 has no such split; an implementation can only get the same saving by comparing old and new Router-LSAs to see that just a stub link changed. RFC 8362 (Extended LSAs) keeps the split and makes every LSA extensible with Type-Length-Value (TLV) fields.

</details>

### Reading `show ipv6 ospf6 database` before and after a stub change

In `show ipv6 ospf6 database self-originated` on `r1`, compare the `SeqNum` and `Age` columns of the `Rtr` row (`Router-LSA`) and the `INP` rows (`Intra-Area-Prefix-LSA`). FRR prints one `INP` row per prefix the LSA carries. The rows share one `LSId` and one `SeqNum`, because they are a single LSA.

| Column | Changed LSA | Untouched LSA |
|--------|-------------|---------------|
| `SeqNum` | goes up | stays the same |
| `Age` | resets | keeps climbing |

If the `INP` rows changed and the `Rtr` row didn't, the topology graph was never touched. On FRR `r3`, `show ipv6 ospf6 database inter-prefix` confirms ABR `r2` translated the new `/64` into Area 0 as an `Inter-Area-Prefix-LSA`.

## Add a prefix and watch which LSA moves

```mermaid
flowchart LR
  S["Add stub prefix<br/>2001:db8:100::/64"] --> INP["Intra-Area-Prefix-LSA<br/>Seq +1 → prefix update (PRC)"]
  S -. "unchanged!" .-> RTR["Router-LSA (0x2001)<br/>Seq same → neighbors run no SPF"]
```

Before making any change, record the `SeqNum` of `r1`'s own `Rtr` (Router-LSA) and `INP` (Intra-Area-Prefix-LSA) entries in Area `0.0.0.1`:

```on:r1
show ipv6 ospf6 database self-originated
```

**Predict.** You will add `2001:db8:100::1/64` on the passive interface `lo0` on `r1`. The diagram above says which of `r1`'s two LSAs should get a new sequence number. The part it leaves open: will `r2` and `r3` run SPF? And will `r1` itself? (Concepts lists which LSA changes make `ospf6d` schedule SPF.)

**Task 1.** On `r1`, add `2001:db8:100::1/64` to `lo0` (a Linux dummy interface the lab created for stub prefixes) and put it in OSPFv3 Area `0.0.0.1` as passive:

```on:r1
configure terminal
interface lo0
 ipv6 address 2001:db8:100::1/64
 ipv6 ospf6 area 0.0.0.1
 ipv6 ospf6 passive
exit
end
```

```vendors
sros:
  cmd: |
    /configure router "Base" ospf3 0 area 0.0.0.1 interface "lo0" passive true
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

Re-check `r1`'s Link-State Database (LSDB) and confirm `r3` learned `2001:db8:100::/64`:

```on:r1
show ipv6 ospf6 database self-originated
```

```on:r3
show ipv6 ospf6 database inter-prefix
show ipv6 route 2001:db8:100::/64
```

Compare `r1`'s two LSAs before and after Task 1:

Before:

```text
        Area Scoped Link State Database (Area 0.0.0.1)

Type LSId           AdvRouter       Age   SeqNum                        Payload
Rtr  0.0.0.0        10.255.0.1        8 80000002           10.255.0.2/0.0.3.109
INP  0.0.0.0        10.255.0.1        8 80000004             2001:db8:0:1::/127
INP  0.0.0.0        10.255.0.1        8 80000004             2001:db8:0:1::/128
INP  0.0.0.0        10.255.0.1        8 80000004                2001:db8:1::/64
INP  0.0.0.0        10.255.0.1        8 80000004           2001:db8:ffff::1/128
```

After:

```text
        Area Scoped Link State Database (Area 0.0.0.1)

Type LSId           AdvRouter       Age   SeqNum                        Payload
Rtr  0.0.0.0        10.255.0.1       17 80000002           10.255.0.2/0.0.3.109
INP  0.0.0.0        10.255.0.1        9 80000005             2001:db8:0:1::/127
INP  0.0.0.0        10.255.0.1        9 80000005             2001:db8:0:1::/128
INP  0.0.0.0        10.255.0.1        9 80000005                2001:db8:1::/64
INP  0.0.0.0        10.255.0.1        9 80000005              2001:db8:100::/64
INP  0.0.0.0        10.255.0.1        9 80000005           2001:db8:ffff::1/128
```

### What happened

Adding `2001:db8:100::/64` bumped only `r1`'s `INP` (Intra-Area-Prefix-LSA) (`0x80000004 → 0x80000005`, age reset). `r1`'s `Rtr` (Router-LSA) stayed untouched: same sequence number `0x80000002`, and its age kept ticking from 8 to 17 instead of resetting. The new prefix shows up as one more line of the same `INP` LSA (`LSId 0.0.0.0`): FRR lists each prefix it carries on its own row.

ABR `r2` updated its Area 1 prefixes without running SPF, since no topology LSA changed. It injected a new `Inter-Area-Prefix-LSA` (`IAP`) into Area 0, and `r3` installed `2001:db8:100::/64` via `r2`'s link-local address, `metric 30`.

**What crossed the wire.** A capture on `r2`'s `eth1` (the link to `r1`) during Task 1 caught one LS Update from `r1`. It held the Intra-Area-Prefix LSA: LSA-ID `0.0.0.0`, sequence `0x80000005`, 96 bytes, now listing five prefixes. About three seconds later `r2` acknowledged it with an LS Acknowledgment, a delayed acknowledgment (RFC 2328 §13.5). No Router-LSA crossed. The body of `r1`'s new LSA:

```figure
type: header
title: "r1's Intra-Area-Prefix-LSA body, sequence 0x80000005, with the new prefix entry"
note: "Layout from RFC 5340 Appendix A.4.10."
fields:
  - {name: Number of Prefixes, short: Count, bits: 16, value: 5, highlight: true, about: "Was 4"}
  - {name: Referenced LS Type, short: Ref. LS Type, bits: 16, value: "0x2001 (Router-LSA)", about: "The prefixes hang off r1's router vertex"}
  - {name: Referenced Link State ID, short: Ref. LS ID, bits: 32, value: 0.0.0.0}
  - {name: Referenced Advertising Router, short: Ref. Adv. Router, bits: 32, value: 10.255.0.1}
  - {name: "… four unchanged prefix entries …", bits: var}
  - {name: PrefixLength, bits: 8, value: 64, highlight: true}
  - {name: PrefixOptions, bits: 8, value: 0, about: "No LA bit: a subnet, not one of r1's own /128 addresses"}
  - {name: Metric, bits: 16, value: 10, about: "lo0's OSPFv3 cost"}
  - {name: Address Prefix, bits: 64, value: "2001:db8:100::", highlight: true, about: "Only the 64 prefix bits are sent"}
```

At the same moment a capture on `r3`'s `eth1` caught `r2`'s LS Update into Area 0, 180 bytes. It carried two things:

- the new Inter-Area-Prefix LSA: LSA-ID `0.0.0.6`, sequence `0x80000001`, metric `20` (the prefix's `10` plus `r2`'s link to `r1`);
- `r2`'s three existing Inter-Area-Prefix LSAs for `r1`'s other prefixes, freshly re-originated (age 1 s, sequence `0x80000002`) with unchanged contents.

`r3`'s route metric `30` adds its own link to `r2`.

**Measured: who ran SPF.** FRR prints when SPF last ran and why (`show ipv6 ospf6`, `SPF algorithm last executed … ago, reason …`). We read it on all four routers before and after Task 1. Then we removed `lo0` from OSPFv3 and added it back:

| Change on `r1` | `r1`'s Router-LSA | `r1` | `r2`, `r3`, `r4` |
|---|---|---|---|
| Task 1, add `lo0` | `0x80000002`, unchanged | ran SPF, reason `L+` | no SPF run |
| remove `lo0` from OSPFv3 | unchanged | ran SPF, reason `L-` | no SPF run |
| add it back | unchanged (`Intra-Area-Prefix` now `0x80000007`) | ran SPF, reason `L+` | no SPF run |

`r2` and `r3` never ran SPF: they took the partial path every time. (`r4` has no adjacency with `r3` until the next lab, so it never received these updates; for `r4`, "no SPF run" only means nothing reached it.)

`r1` itself did run SPF, and the reason code says why. `L+` and `L-` mean a Link-LSA (`0x0008`) was added or removed (`ospf6_spf.c`). Putting `lo0` into OSPFv3 makes `r1` originate a Link-LSA for that interface: `show ipv6 ospf6 database link` lists a new `Lnk` with LSId `0.0.0.2`. And `ospf6d` schedules SPF for every Link-LSA change (`ospf6_interface.c`). That LSA has link-local scope and `lo0` has no neighbors, so nobody else ever sees it.

The SR Linux version of this lab measures the opposite trade-off: there the ABR runs a full SPF in both areas on every prefix change.

```show
title: r1's LSAs crossing to r2
text: Live. Keep this card active while you configure Task 1 on r1; the Intra-Area-Prefix LS Update and r2's acknowledgment cross here, along with Hellos every 10 seconds.
live:
  link: r2:eth1
  filter: ip6 proto 89
  label: OSPFv3
  color: "#2b8a3e"
```

> **Think about it:** On an access router hosting 500 customer IPv6 subnets, how does decoupling prefixes from Router-LSAs change Central Processing Unit (CPU) load when a single access Virtual LAN (VLAN) flaps?

Step through what Task 1 changed, LSA by LSA:

```show
title: A new /64 on r1 moves the phone book, not the road map
text: r1 adds 2001:db8:100::1/64 on passive lo0. The sequence numbers are the ones from the output above.
simplifies: The flood and the ABR's work are slowed down; acknowledgments are left out.
tables:
  "r1's LSAs (Adv Rtr 10.255.0.1)":
    columns: [LSA, sequence]
    rows:
      - [0x2001 Router-LSA (Rtr), "0x80000002"]
      - [0x2009 Intra-Area-Prefix (INP), "0x80000004"]
simulate:
  - caption: The new prefix has no neighbor behind it, so r1's links didn't change. Its Router-LSA keeps sequence 0x80000002; only its age keeps climbing.
    ports: {r1:eth2: {text: 0x2001 unchanged, tone: ok}}
  - caption: r1 re-originates its Intra-Area-Prefix-LSA with the new /64, sequence 0x80000005, and floods it into Area 1.
    send: [{from: r1, to: r2, label: "0x2009 seq 0x…05", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.1, LSA: Intra-Area-Prefix (0x2009), Seq: "0x80000005", Added prefix: "2001:db8:100::/64"}, tag: [Seq, Added prefix], new: [Seq, Added prefix], color: "#2b8a3e"}]
    tables: {"r1's LSAs (Adv Rtr 10.255.0.1)": {set: [[0x2009 Intra-Area-Prefix (INP), "0x80000005"]]}}
  - caption: r2 sees the topology LSAs are unchanged, so it runs no SPF and only recomputes r1's prefixes, adding one leaf under r1 (show ipv6 ospf6's last-SPF time doesn't move).
    ports: {r2:eth1: {text: no SPF · prefixes only, tone: ok}}
  - caption: As ABR, r2 originates an Inter-Area-Prefix-LSA (0x2003) for 2001:db8:100::/64 into Area 0. r3 installs the route without running SPF either. (r4 is not adjacent to r3 until the next lab.)
    send: [{path: [r2, r3], label: "0x2003 · 2001:db8:100::/64", pdu: {proto: OSPFv3 LS Update, LSA: Inter-Area-Prefix (0x2003), Adv Router: 10.255.0.2, Area: 0.0.0.0, Prefix: "2001:db8:100::/64"}, tag: [LSA, Prefix], color: "#2b8a3e"}]
```

```quiz
question: "After Task 1, `r1`'s `Rtr` LSA kept sequence `0x80000002`. Why didn't it change?"
choices:
  - text: "FRR waits 30 minutes before refreshing Router-LSAs"
    why: "Refresh timing isn't the reason. The Router-LSA had nothing new to say, because it carries no prefixes."
  - text: "A new prefix isn't a new neighbor, and OSPFv3 Router-LSAs list only neighbors"
    correct: true
    why: "The prefix went into the Intra-Area-Prefix-LSA. The road map of router-to-router links stayed the same."
  - text: "Passive interfaces are never advertised"
    why: "Passive only stops Hellos. The /64 is advertised, as r3's route to it shows, just in a different LSA."
```

```quiz
question: "What did `r2` have to recompute when `r1`'s Intra-Area-Prefix-LSA changed?"
choices:
  - text: "A full SPF over Area 1, then over Area 0"
    why: "A full SPF is only needed when topology LSAs (0x2001 or 0x2002) change. Here none did."
  - text: "Only the prefixes attached to r1's vertex (a Partial Route Calculation)"
    correct: true
    why: "The tree of paths to r1 is unchanged, so r2 only adds the new leaf and re-advertises it into Area 0 as a 0x2003. Measured: FRR r2 and r3 ran no SPF at all. Taking the shortcut is optional; SR Linux, in the other version of this lab, runs a full SPF anyway."
  - text: "Nothing, until r1's Router-LSA also changes"
    why: "r2 did install the new /64 and advertised it into Area 0; it just did it cheaply."
```

## Summary

- In OSPFv2 a router's stub subnets sit inside its Router-LSA, so one flapping subnet makes the router flood the whole
  LSA again.
- OSPFv3 keeps the map apart from the addresses. Router-LSAs and Network-LSAs describe the topology, and
  Intra-Area-Prefix-LSAs carry the prefixes.
- Three reference fields in an Intra-Area-Prefix-LSA say which router or broadcast segment its prefixes belong to.
- When only a prefix changes, a receiver may skip Dijkstra's calculation and update just that prefix. The protocol
  makes this possible; the implementation decides whether to do it.
- An Area Border Router turns each new prefix into an Inter-Area-Prefix-LSA for the next area.
- You added a prefix on r1. The sequence number of its Intra-Area-Prefix-LSA went up, and its Router-LSA did not
  change.
- r2 and r3 took the shortcut and ran no full calculation. r1 did run one, because putting the new interface into
  OSPFv3 also gave it a new Link-LSA.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Topology-prefix decoupling | Topology and prefixes travel in separate LSAs | Road map vs phone book: why prefixes moved out of Router-LSAs |
| Router-LSA (OSPFv3) | Part of the road map: a router's links to other routers, with no prefixes | Road map vs phone book: why prefixes moved out of Router-LSAs |
| Intra-Area-Prefix-LSA | The phone book: prefixes, with a reference to the router or segment they belong to | Road map vs phone book: why prefixes moved out of Router-LSAs |
| Vertex | A point of the topology graph, to which prefixes attach | How Intra-Area-Prefix-LSA (0x2009) attaches to the SPF tree |
| Referenced LS Type | The field that says whether the prefixes belong to a router or to a broadcast segment | How Intra-Area-Prefix-LSA (0x2009) attaches to the SPF tree |
| Partial Route Calculation (PRC) | Updating only the prefixes that hang off an already computed vertex | How Intra-Area-Prefix-LSA (0x2009) attaches to the SPF tree |
| Inter-Area-Prefix-LSA | The LSA an Area Border Router uses to pass a prefix into another area | How Intra-Area-Prefix-LSA (0x2009) attaches to the SPF tree |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-ospfv3-prefix-decoupling-frr
```

## Security lens

- With prefixes out of Router-LSAs, an implementation that takes the shortcut (FRR here) runs no SPF on other routers when a stub subnet flaps. That makes it harder for an attacker on a customer access link to cause a full-SPF Denial of Service across the core. Flooding thousands of forged `Intra-Area-Prefix-LSAs` can still exhaust routing table memory.
- Notice it: `show ipv6 ospf6 database intra-prefix` shows every router's originated prefixes and sequence churn.
- Stop it: summarize prefixes at ABR boundaries, cap the database where the implementation offers a limit, and keep customer-facing interfaces passive.

## Further consideration

1. Even RFC 5340's fixed-format LSAs hit limits when Segment Routing and Traffic Engineering arrived. How does RFC 8362 replace fixed LSA layouts with Type-Length-Value (TLV) `E-Router` and `E-Intra-Area-Prefix` LSAs?
2. Why does OSPFv2 not enjoy the same clean separation between topology and stub prefixes without external extensions?

## Reference

- [RFC 5340 §4.4.3.9](https://www.rfc-editor.org/rfc/rfc5340.html#section-4.4.3.9): Intra-Area-Prefix-LSA (`0x2009`)
- [RFC 5340 Appendix A.4.1.1, A.4.10](https://www.rfc-editor.org/rfc/rfc5340.html#appendix-A.4.10): prefix options (LA bit) and the Intra-Area-Prefix-LSA layout (the figure)
- [RFC 2328 §13.5](https://www.rfc-editor.org/rfc/rfc2328.html#section-13): delayed acknowledgments
- [FRR `ospf6d` source](https://github.com/FRRouting/frr/tree/stable/10.4/ospf6d): `ospf6_area.c` (`ospf6_area_lsdb_hook_add()`: only Router- and Network-LSAs schedule SPF; Intra-Area-Prefix-LSAs go to `ospf6_intra_prefix_lsa_add()`), `ospf6_interface.c` (a Link-LSA change schedules SPF), `ospf6_spf.c` (reason codes `R+`, `L+`, `L-`)
- Live output from this lab (FRR 10.4.1): LS Update captures on `r2` `eth1` and `r3` `eth1`, `SPF algorithm last executed` on `r1`–`r4` across three changes, `show ipv6 ospf6 database link` on `r1`
- [RFC 8362](https://www.rfc-editor.org/rfc/rfc8362.html): OSPFv3 Link State Advertisement Extendibility
- [FRRouting 10.4 OSPFv3 (`ospf6d`) Documentation](https://docs.frrouting.org/en/latest/ospf6d.html): `show ipv6 ospf6 database inter-prefix`
- R. Coltun, D. Ferguson, J. Moy and A. Lindem, ["OSPF for IPv6"](https://www.rfc-editor.org/rfc/rfc5340.html), RFC 5340, July 2008: topology LSAs that no longer depend on the network protocol (§2.8) (Introduction)

