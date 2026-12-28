# Proving topology-prefix decoupling

## Before you start

- `ospf-ospfv3-link-local`: how Open Shortest Path First version 3 (OSPFv3) neighbors talk over link-local addresses, and
  the jobs of the Link-State Advertisement (LSA) types used here: Router (`0x2001`), Intra-Area-Prefix (`0x2009`) and
  Inter-Area-Prefix (`0x2003`).

## Scenario

In the last lab you brought up multi-area OSPFv3 on `r2`, connecting Area 1 (`r1–r2`) to Area 0 (`r2–r3`). In this lab you add a new Internet Protocol version 6 (IPv6) stub prefix, `2001:db8:100::/64`, on `r1`. You will prove that OSPFv3 updates only the **Intra-Area-Prefix-LSA**. `r1`'s Router-LSA stays untouched, so no router strictly needs a full Shortest Path First (SPF) tree recalculation.

| Node | Platform | Role | New Stub Prefix |
|------|----------|------|-----------------|
| `r1` | Nokia SR Linux | Area 1 internal router | `lo0.1` `2001:db8:100::1/64` (passive) |
| `r2` | Nokia SR Linux | Area Border Router (ABR) (Area 1 ↔ Area 0) | translates to Inter-Area-Prefix-LSA |
| `r3` | FRRouting (FRR) | Area 0 router | installs `2001:db8:100::/64` |

## Concepts for this lab

In `ospf-ospfv3-link-local` you saw that a `Router-LSA` (`0x2001`) carries no IPv6 prefixes at all. (For the full OSPFv3 redesign, read `ospf-reading-ospfv3`.) This lab proves that topology and prefixes really are separate: the **topology-prefix decoupling**. It looks inside the **`Intra-Area-Prefix-LSA` (`0x2009`)** and explains the **Partial Route Calculation (PRC)** that the split makes possible.

### Road map vs phone book: why prefixes moved out of Router-LSAs

**The problem.** In Open Shortest Path First version 2 (OSPFv2) (`ospf-lsdb-spf-lsa-flooding`), stub subnets live inside each router's **Type 1 Router-LSA**. Say a customer interface or a passive loopback flaps. The router must rebuild and re-flood its entire Router-LSA. Every router in the area then re-reads the topology graph and re-runs SPF, though not a single router-to-router cable changed.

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
text: r1's two LSAs in r2's Area 1 database before Task 1. The arrow is the reference the prefix LSA carries.
simplifies: Only r1's two LSAs; r2's own, and the LS Acknowledgments, are left out.
scene:
  type: table
  from: "ospf-ospfv3-prefix-decoupling before Task 1, database and capture on r2 e1-1 (README output)"
  refs: {"phone book: r1's prefixes (0x2009)": {hangs on: "road map: r1's links (0x2001)"}}
tables:
  "road map: r1's links (0x2001)":
    columns: [router, LS ID, Adv Router, sequence, lists]
    rows:
      - [r1, 0.0.0.0, 10.255.0.1, "0x80000001", "neighbors only"]
  "phone book: r1's prefixes (0x2009)":
    columns: [prefix, metric, hangs on]
    rows:
      - ["2001:db8:1::/64", "16", r1]
      - ["2001:db8:0:1::/127", "10", r1]
      - ["2001:db8:ffff::1/128", "r1's own address (LA)", r1]
simulate:
  - caption: "r1's Router-LSA (type 0x2001, ID 0.0.0.0, from 10.255.0.1) lists only who r1 is linked to: no addresses at all. SPF puts r1 into r2's tree from this LSA alone."
    mark: {"road map: r1's links (0x2001)": {r1: info}}
  - caption: "r1's Intra-Area-Prefix-LSA (0x2009, sequence 0x80000004) starts with a reference: type 0x2001, ID 0.0.0.0, router 10.255.0.1. That names exactly the LSA above: these prefixes belong to r1's vertex."
    mark: {"phone book: r1's prefixes (0x2009)": {"2001:db8:1::/64": {hangs on: warn}, "2001:db8:0:1::/127": {hangs on: warn}, "2001:db8:ffff::1/128": {hangs on: warn}}}
  - caption: "r2 hangs each prefix as a leaf under r1: r1's cost in the tree plus the prefix's own metric, with r1's link-local address as the next hop. The /128 is r1's own loopback address (the LA option)."
    mark: {"phone book: r1's prefixes (0x2009)": {"2001:db8:1::/64": ok, "2001:db8:0:1::/127": ok, "2001:db8:ffff::1/128": ok}}
```

**What the split buys.** Picture an edge router hosting 200 customer subnets, which adds or loses one `/64`. Only its `Intra-Area-Prefix-LSA` (`0x2009`) gets a new sequence number and floods. Receivers see that its `Router-LSA` (`0x2001`) did **not** change. So a receiver *may* skip the Dijkstra phase and run a lightweight PRC: it updates only the leaf prefixes hanging off a vertex it has already computed. Whether it does is up to the implementation; you will measure what each router here does. How much time the shortcut saves depends on the area's size, the router's processor and the implementation.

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

### Reading `show ... ospf database` before and after a stub change

In SR Linux's `show network-instance default protocols ospf database`, find the two rows with `Adv Rtr Id 10.255.0.1`: `ospfv3-intra-area-prefix-lsa` and `ospfv3-router-lsa`. Compare their `Sequence`, `Age` and `Cksum` columns:

| Column | Changed LSA | Untouched LSA |
|-----|-------------|---------------|
| `Sequence` | goes up | stays the same |
| `Cksum` | new value | identical |
| `Age` | resets | keeps climbing |

If the Intra-Area-Prefix-LSA changed and the Router-LSA didn't, the topology graph was never touched. On FRR `r3`, `show ipv6 ospf6 database inter-prefix` confirms that ABR `r2` translated the new `/64` into Area 0 as an `Inter-Area-Prefix-LSA`.

## Add a prefix and watch which LSA moves

```mermaid
flowchart LR
  S["Add stub prefix<br/>2001:db8:100::/64"] --> INP["Intra-Area-Prefix-LSA<br/>Seq +1 → PRC possible"]
  S -. "unchanged!" .-> RTR["Router-LSA (0x2001)<br/>Seq same → full SPF avoidable"]
```

Before making any change, record `r1`'s current `Sequence` numbers for both `ospfv3-router-lsa` and `ospfv3-intra-area-prefix-lsa` (`Adv Rtr Id 10.255.0.1`):

```on:r1
show network-instance default protocols ospf database
```

**Predict.** You will add `2001:db8:100::1/64` on a new passive loopback `lo0.1` on `r1`. The diagram above says which of `r1`'s two LSAs should get a new sequence number. The part it leaves open: will `r2` (SR Linux) take the shortcut and skip the full SPF? Will `r3` (FRR)?

**Task 1.** On `r1`, add passive loopback subinterface `lo0.1` with `2001:db8:100::1/64` into OSPFv3 Area `0.0.0.1`:

```on:r1
enter candidate
set / interface lo0 admin-state enable
set / interface lo0 subinterface 1 ipv6 admin-state enable
set / interface lo0 subinterface 1 ipv6 address 2001:db8:100::1/64
set / network-instance default interface lo0.1
set / network-instance default protocols ospf instance v3 area 0.0.0.1 interface lo0.1 passive true
commit now
```

```vendors
sros:
  cmd: |
    /configure router "Base" ospf3 0 area 0.0.0.1 interface "lo0" passive true
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

Re-check `r1`'s Link-State Database (LSDB) and confirm `r3` learned `2001:db8:100::/64`:

```on:r1
show network-instance default protocols ospf database
```

```on:r3
show ipv6 ospf6 database inter-prefix
show ipv6 route 2001:db8:100::/64
```

Compare `r1`'s two LSAs before and after Task 1:

```text
# BEFORE Task 1:
| ospfv3-intra-area-prefix-lsa   0.0.0.1   0.0.0.0   10.255.0.1   0x80000004   111  0x723d |
| ospfv3-router-lsa              0.0.0.1   0.0.0.0   10.255.0.1   0x80000001   60   0x9268 |

# AFTER Task 1:
| ospfv3-intra-area-prefix-lsa   0.0.0.1   0.0.0.0   10.255.0.1   0x80000006   15   0xf582 |
| ospfv3-router-lsa              0.0.0.1   0.0.0.0   10.255.0.1   0x80000001   83   0x9268 |
```

### What happened

Adding `2001:db8:100::/64` bumped only `r1`'s `ospfv3-intra-area-prefix-lsa`: a higher sequence number (`0x80000004 → 0x80000006` in this run, because `r1` re-originated it twice while `lo0.1` came up; the exact step can differ), a new checksum, and the age reset. `r1`'s `ospfv3-router-lsa` stayed completely untouched (`0x80000001`, identical checksum `0x9268`, age kept ticking from 60 to 83).

ABR `r2` updated its Area 1 prefixes and injected a new `Inter-Area-Prefix-LSA` (`IAP`) into Area 0, so `r3` installed `2001:db8:100::/64` via `r2`'s link-local address. No topology LSA changed, so a partial calculation would have been enough. Whether a router actually takes that shortcut is up to the implementation, and in this lab the two platforms differ (measured below).

**What crossed the wire.** A capture on `r2`'s `e1-1` (the link to `r1`) during Task 1 caught two LS Updates from `r1`. `r2` answered each with an LS Acknowledgment. No Router-LSA crossed at all.

| Update | Sequence | Prefixes |
|--------|----------|----------|
| first | `0x80000005` | the same three as before: `2001:db8:1::/64` metric 16, `2001:db8:0:1::/127` metric 10, `2001:db8:ffff::1/128` with the local-address option |
| second, six seconds later | `0x80000006` | those three plus `2001:db8:100::/64, metric 0` |

Why six seconds? SR Linux holds back the next origination of the same LSA for its `lsa-generate` `lsa-initial-wait`, `5000 ms` by default. The gap fits that. In the standard, RFC 2328's `MinLSInterval` (5 seconds, Appendix B, kept by OSPFv3) does the same job. A second run on the same lab gave the same 6.0 s. The body of the second update:

```figure
type: header
title: "r1's Intra-Area-Prefix-LSA body, sequence 0x80000006, with the new prefix entry"
note: "Layout from RFC 5340 Appendix A.4.10."
fields:
  - {name: Number of Prefixes, short: Count, bits: 16, value: 4, highlight: true, about: "Was 3"}
  - {name: Referenced LS Type, short: Ref. LS Type, bits: 16, value: "0x2001 (Router-LSA)", about: "The prefixes hang off r1's router vertex"}
  - {name: Referenced Link State ID, short: Ref. LS ID, bits: 32, value: 0.0.0.0}
  - {name: Referenced Advertising Router, short: Ref. Adv. Router, bits: 32, value: 10.255.0.1}
  - {name: "… three unchanged prefix entries …", bits: var}
  - {name: PrefixLength, bits: 8, value: 64, highlight: true}
  - {name: PrefixOptions, bits: 8, value: 0, about: "No LA bit: a subnet, not an interface address"}
  - {name: Metric, bits: 16, value: 0, about: "Passive loopback"}
  - {name: Address Prefix, bits: 64, value: "2001:db8:100::", highlight: true, about: "Only the 64 prefix bits are sent"}
```

Two seconds later a capture on `r3`'s `eth1` caught `r2`'s LS Update into Area 0. It held one `Inter-Area Prefix LSA`: Link State ID `0.0.0.4`, sequence `0x80000001`, metric 10, `2001:db8:100::/64`. `r3`'s route has metric 20: `r2`'s 10 plus the 10 of `r3`'s own link to `r2`.

**Measured: who ran SPF.** SR Linux counts its SPF runs per area (`info from state network-instance default protocols ospf instance v3`). FRR prints when SPF last ran (`show ipv6 ospf6`, `SPF algorithm last executed`). We read both before and after Task 1. Then we removed `lo0.1` from OSPFv3 and added it back:

| Change on `r1` | `r1`'s Router-LSA | `r2` (SR Linux), `full-spf-runs` Area 1 / Area 0 | `r3`, `r4` (FRR) |
|---|---|---|---|
| Task 1, add `lo0.1` | `0x80000001`, unchanged | 2 / 1 → 3 / 2 | no SPF run |
| remove `lo0.1` | unchanged | 3 / 2 → 4 / 3 | no SPF run |
| add it back | unchanged | 4 / 3 → 5 / 4 | no SPF run |

`r4` has no adjacency with `r3` until the next lab, so it never received these updates; for `r4`, "no SPF run" only means nothing reached it. `r3` is the FRR router that shows the shortcut.

The starting counts depend on how the lab came up (another run started at 2 / 2). What repeats is one more full run in each area per change. So the protocol made the shortcut possible, and FRR took it. SR Linux 25.10 ran a full SPF in both of its areas each time anyway, with `incremental-inter-spf-runs` staying at 0. Both give the right routes; only the work differs.

During Task 1 the counter went up once, not twice. It rose about a second after the second update arrived (`last-spf-run-time` 19:18:18.5, the update 19:18:17.6). The first update only repeated the old prefixes and didn't trigger a run.

```show
title: r1's LSAs crossing to r2
text: Live. Keep this card active while you commit Task 1 on r1; the two Intra-Area-Prefix LS Updates and r2's acknowledgments cross here, along with Hellos every 10 seconds.
live:
  link: r2:e1-1
  filter: ip6 proto 89
  label: OSPFv3
  color: "#2b8a3e"
```

> **Think about it:** On an access router hosting 500 customer IPv6 subnets, how does decoupling prefixes from Router-LSAs change Central Processing Unit (CPU) load when a single access Virtual LAN (VLAN) flaps?

Step through what Task 1 changed, LSA by LSA:

```show
title: A new /64 on r1 moves the phone book, not the road map
text: r1 adds 2001:db8:100::1/64 on passive lo0.1. The sequence numbers are the ones from the capture above.
simplifies: The flood and the ABR's work are slowed down; acknowledgments are left out.
tables:
  "r1's LSAs (Adv Rtr 10.255.0.1)":
    columns: [LSA, sequence, checksum]
    rows:
      - [0x2001 Router-LSA, "0x80000001", "0x9268"]
      - [0x2009 Intra-Area-Prefix, "0x80000004", "0x723d"]
simulate:
  - caption: The new prefix has no neighbor behind it, so r1's links didn't change. Its Router-LSA keeps sequence 0x80000001 and checksum 0x9268; only its age keeps climbing.
    ports: {r1:e1-2: {text: 0x2001 unchanged, tone: ok}}
  - caption: r1 re-originates its Intra-Area-Prefix-LSA with the new /64, sequence 0x80000006, and floods it into Area 1.
    send: [{from: r1, to: r2, label: "0x2009 seq 0x…06", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.1, LSA: Intra-Area-Prefix (0x2009), Seq: "0x80000006", Checksum: "0xf582", Added prefix: "2001:db8:100::/64"}, tag: [Seq, Added prefix], new: [Seq, Added prefix], color: "#2b8a3e"}]
    tables: {"r1's LSAs (Adv Rtr 10.255.0.1)": {set: [[0x2009 Intra-Area-Prefix, "0x80000006", "0xf582"]]}}
  - caption: The topology LSAs are unchanged, so adding one leaf under r1 would be enough. SR Linux r2 runs a full SPF anyway (full-spf-runs goes up by one in each area); the routes come out the same.
    ports: {r2:e1-1: {text: full SPF, tone: info}}
  - caption: As ABR, r2 originates an Inter-Area-Prefix-LSA (0x2003) for 2001:db8:100::/64 into Area 0. FRR r3 installs the route without running SPF at all. (r4 is not adjacent to r3 until the next lab.)
    send: [{path: [r2, r3], label: "0x2003 · 2001:db8:100::/64", pdu: {proto: OSPFv3 LS Update, LSA: Inter-Area-Prefix (0x2003), Adv Router: 10.255.0.2, Area: 0.0.0.0, Prefix: "2001:db8:100::/64"}, tag: [LSA, Prefix], color: "#2b8a3e"}]
```

The same change as database entries, as the routers listed them in one run:

```show
title: Only the phone book changes, entry by entry
text: r1 adds 2001:db8:100::/64 on passive lo0.1 (Task 1). Before and after, from r2's database, the captures and the SPF counters.
simplifies: The first update (0x80000005), which repeated the three old prefixes, is told in a caption; ages and r4 are left out.
scene:
  type: table
  from: "ospf-ospfv3-prefix-decoupling Task 1, database, captures and SPF counters (README output)"
tables:
  "Area 1: r1's LSAs":
    columns: [LSA, sequence, checksum, prefixes]
    rows:
      - [road map (Router-LSA), "0x80000001", "0x9268", "none: links only"]
      - [phone book (Intra-Prefix), "0x80000004", "0x723d", "3"]
  "Area 0: r2's Inter-Area-Prefix":
    columns: [prefix, LS ID, sequence, metric]
    rows: []
  "who ran a full SPF":
    columns: [router, after Task 1]
    rows:
      - [r2 (SR Linux), "-"]
      - [r3 (FRR), "-"]
simulate:
  - caption: "r1 commits the new /64. It has no neighbor behind it, so r1's links didn't change: the Router-LSA keeps sequence 0x80000001 and checksum 0x9268, and only its age keeps climbing (60 s, then 83 s)."
    mark: {"Area 1: r1's LSAs": {road map (Router-LSA): ok}}
  - caption: "The prefix LSA changes. A first update (0x80000005) still carried the old three; 6 s later, after SR Linux's 5 s wait between originations, 0x80000006 adds 2001:db8:100::/64."
    tables: {"Area 1: r1's LSAs": {set: [[phone book (Intra-Prefix), "0x80000006", "0xf582", "4: + 2001:db8:100::/64"]]}}
    mark: {"Area 1: r1's LSAs": {phone book (Intra-Prefix): warn}}
  - caption: "r2, the ABR, tells Area 0 about the new prefix in an Inter-Area-Prefix-LSA of its own, metric 10. No Router-LSA changes in Area 0 either. r3 installs the route at metric 20: r2's 10 plus its own link."
    tables: {"Area 0: r2's Inter-Area-Prefix": {set: [["2001:db8:100::/64", 0.0.0.4, "0x80000001", "10"]]}}
    mark: {"Area 0: r2's Inter-Area-Prefix": {"2001:db8:100::/64": ok}}
  - caption: "Only leaves changed, so no router had to rerun Dijkstra. FRR r3 didn't. SR Linux r2 did anyway, one full run in each area (2 / 1 became 3 / 2); the routes come out the same."
    tables: {"who ran a full SPF": {set: [[r2 (SR Linux), "yes: Area 1 and Area 0"], [r3 (FRR), "no"]]}}
    mark: {"who ran a full SPF": {r2 (SR Linux): warn, r3 (FRR): ok}}
```

```quiz
question: "After Task 1, `r1`'s `ospfv3-router-lsa` kept sequence `0x80000001`. Why didn't it change?"
choices:
  - text: "SR Linux waits 30 minutes before refreshing Router-LSAs"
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
    why: "A full SPF is only needed when topology LSAs (0x2001 or 0x2002) change. Here none did, though SR Linux r2 ran one anyway."
  - text: "Only the prefixes attached to r1's vertex (a Partial Route Calculation)"
    correct: true
    why: "The tree of paths to r1 is unchanged, so only the new leaf needs computing before r2 re-advertises it into Area 0 as a 0x2003. Taking that shortcut is optional: SR Linux r2 ran a full SPF here, FRR r3 and r4 none."
  - text: "Nothing, until r1's Router-LSA also changes"
    why: "r2 did install the new /64 and advertised it into Area 0 without any Router-LSA changing."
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
- FRR's r3 took the shortcut and ran no full calculation. SR Linux's r2 ran one in each of its areas every time. Both
  got the right routes.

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
labctl check ospf-ospfv3-prefix-decoupling
```

## Security lens

- With prefixes out of Router-LSAs, an implementation that takes the shortcut (FRR here, not SR Linux 25.10) runs no full SPF when a stub subnet flaps. That makes it harder for an attacker on a customer access link to cause a full-SPF Denial of Service across the core. Flooding thousands of forged `Intra-Area-Prefix-LSAs` can still exhaust routing table memory.
- Notice it: `show ipv6 ospf6 database intra-prefix` (FRR) or `show network-instance default protocols ospf database` (SR Linux) shows every router's originated prefixes and sequence churn.
- Stop it: summarize prefixes at ABR boundaries, cap the database where the implementation offers a limit, and keep customer-facing interfaces passive.

## Further consideration

1. Even RFC 5340's fixed-format LSAs hit limits when Segment Routing and Traffic Engineering arrived. How does RFC 8362 replace fixed LSA layouts with Type-Length-Value (TLV) `E-Router` and `E-Intra-Area-Prefix` LSAs?
2. Why does OSPFv2 not enjoy the same clean separation between topology and stub prefixes without external extensions?

## Reference

- [RFC 5340 §4.4.3.9](https://www.rfc-editor.org/rfc/rfc5340.html#section-4.4.3.9): Intra-Area-Prefix-LSA (`0x2009`)
- [RFC 5340 Appendix A.4.1.1, A.4.10](https://www.rfc-editor.org/rfc/rfc5340.html#appendix-A.4.10): prefix options (LA bit) and the Intra-Area-Prefix-LSA layout (the figure)
- [RFC 2328 Appendix B](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-B): `MinLSInterval`, 5 seconds
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): the LS Update captures on `r2` `e1-1` and `r3` `eth1`, SR Linux `full-spf-runs` and FRR `SPF algorithm last executed` across three prefix changes
- [Nokia SR Linux 25.10 YANG, `srl_nokia-ospf.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): `timers lsa-generate lsa-initial-wait`, default 5000 ms, the "first waiting period between" LSA originations
- [RFC 8362](https://www.rfc-editor.org/rfc/rfc8362.html): OSPFv3 Link State Advertisement Extendibility
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux OSPFv3 database output
- [FRRouting 10.4 OSPFv3 (`ospf6d`) Documentation](https://docs.frrouting.org/en/latest/ospf6d.html): `show ipv6 ospf6 database inter-prefix`
- R. Coltun, D. Ferguson, J. Moy and A. Lindem, ["OSPF for IPv6"](https://www.rfc-editor.org/rfc/rfc5340.html), RFC 5340, July 2008: topology LSAs that no longer depend on the network protocol (§2.8)

