# The Backbone Rule and Virtual Links

## Introduction

**Areas in brief.** Open Shortest Path First (OSPF) splits a large network into areas around one
backbone, Area 0. Area Border Routers (ABRs) pass each area's prefixes across the backbone as
summaries. The first lab of this series, `ospf-multi-area-abr-summary`, shows that, and
`ospf-adjacencies-hellos` tells OSPF's story.

**The problem: an area with no door to the backbone.** Every area has to touch Area 0, because
routes between areas only travel through it. A merger, a new site or one failed link can leave an
area attached only to another ordinary area. Its routes then reach nobody. A **virtual link** is
OSPF's repair: a logical piece of the backbone, carried across an ordinary area, the transit area
(Request for Comments (RFC) 2328 §15).

**Virtual links in 1991.** In 1991, John Moy reported that virtual links had been proven only in interoperability tests, not yet in a working network (Request for Comments (RFC) 1246, [§6.5](https://www.rfc-editor.org/rfc/rfc1246.html#section-6.5)).

**Where this lab fits.** This is the last of three labs in the multi-area series, after
`abr-summary` and `summarization`. After it, the `ospf-external-stub-nssa-*` labs bring in routes from
outside OSPF.

## Before you start

<!-- only: srl -->
- `ospf-multi-area-summarization`: how an Area Border Router (ABR) joins areas and summarizes one into another, and why each
<!-- /only -->
<!-- only: frr -->
- `ospf-multi-area-summarization-frr`: how an Area Border Router (ABR) joins areas and summarizes one into another, and why each
<!-- /only -->
  area has its own Link-State Database (LSDB).

## Scenario

Area 1 and Area 2 now exchange summarized routes across Area 0. Yet host `h1` (`192.168.1.10`, in Area 1) still cannot reach host `h2` (`192.168.2.10`, in **Area 3**). `r4` connects Area 2 to Area 3 with no direct link to Area 0, so it refuses to relay Area 3's routes. In this lab you stretch Area 0 across transit Area 2 with an Open Shortest Path First (OSPF) **Virtual Link** between `r3` and `r4`. That restores end-to-end reachability.

| Node | Platform | Role | Loopback (Router ID) | Interfaces |
|------|----------|------|----------------------|------------|
| `h1` | Host | Area 1 client | — | `eth1` `192.168.1.10/24` (gw `192.168.1.1`) |
| `r3` | FRRouting (FRR) | ABR, Area 0 ↔ Area 2 | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r2 (Area 0), `eth2` `10.0.3.0/31` → r4 (Area 2) |
| `r4` | FRR | Area 2 ↔ Area 3 border | `10.255.0.4/32` (`lo`) | `eth1` `10.0.3.1/31` → r3 (Area 2), `eth2` `192.168.2.1/24` → h2 (Area 3) |
| `h2` | Host | Area 3 server | — | `eth1` `192.168.2.10/24` (gw `192.168.2.1`) |

## Concepts for this lab

<!-- only: srl -->
In `ospf-multi-area-abr-summary` and `ospf-multi-area-summarization` you saw how ABRs connect non-backbone areas through Area 0. For the full theory, read `ospf-reading-areas-external-and-stubs`. This lab adds the **Request for Comments (RFC) 3509 active-Area-0 ABR requirement** and **OSPF Virtual Links (RFC 2328 §15)**.
<!-- /only -->
<!-- only: frr -->
In `ospf-multi-area-abr-summary-frr` and `ospf-multi-area-summarization-frr` you saw how ABRs connect non-backbone areas through Area 0. For the full theory, read `ospf-reading-areas-external-and-stubs`. This lab adds the **Request for Comments (RFC) 3509 active-Area-0 ABR requirement** and **OSPF Virtual Links (RFC 2328 §15)**.
<!-- /only -->

### Why a router touching Area 2 and Area 3 is not an ABR

<!-- only: srl -->
**The problem.** Under RFC 3509, a router is only an active ABR if it has an **active attachment to Area `0.0.0.0`**. (RFC 3509 is the ABR model FRR uses by default, its `cisco` ABR type; `r3` and `r4` here are FRR.) `r4` sits on Area 2 and Area 3, but has no Area 0. So it refuses to originate Type 3 Summary Link-State Advertisements (Summary-LSAs) between them, and `h2`'s subnet (`192.168.2.0/24`) is stranded. The same rule bites if a backbone link fails and splits Area 0 into two islands.
<!-- /only -->
<!-- only: frr -->
**The problem.** Under RFC 3509, a router is only an active ABR if it has an **active attachment to Area `0.0.0.0`**. (RFC 3509 is the ABR model FRR uses by default, its cisco ABR type.) `r4` sits on Area 2 and Area 3, but has no Area 0. So it refuses to originate Type 3 Summary Link-State Advertisements (Summary-LSAs) between them, and `h2`'s subnet (`192.168.2.0/24`) is stranded. The same rule bites if a backbone link fails and splits Area 0 into two islands.
<!-- /only -->

Step through how `h2`'s subnet gets stuck at `r4` today:

```show
title: r4 touches two areas but isn't an ABR
text: r4 has eth1 in Area 2 and eth2 in Area 3, and no Area 0 link anywhere.
simplifies: Shows only 192.168.2.0/24; Hellos and the Area 2 Router-LSAs are left out.
start:
  ports:
    r4:eth1: {text: Area 2, tone: info}
    r4:eth2: {text: Area 3, tone: info}
tables:
  "Who knows 192.168.2.0/24":
    columns: [router, "knows it?"]
    rows:
      - [r4, "yes, intra-area (Area 3)"]
      - [r3, "no"]
      - [r1, "no"]
simulate:
  - caption: r4 learns 192.168.2.0/24 on eth2, which is in Area 3. It is an intra-area route there.
  - caption: To pass it into Area 2, r4 would have to originate a Type 3 Summary-LSA. Under RFC 3509, only a router with an active Area 0 attachment does that, and r4 has none.
    ports: {r4:eth1: {text: not an ABR, tone: bad}}
  - caption: So nothing about Area 3 crosses eth1. r3, r2 and r1 never learn 192.168.2.0/24, and a ping from h1 with destination 192.168.2.10 dies at the first router without a route.
    send: [{path: [h1, r1], label: "dst 192.168.2.10", color: "#e8590c", drop: no route}]
```

**Needed for repairs, extra work elsewhere.** RFC 3509 calls virtual links unavoidable when the backbone itself has split. For a router that merely lacks a backbone connection, it says they add "extra configuration headaches and system traffic overhead" ([RFC 3509 §1.2](https://www.rfc-editor.org/rfc/rfc3509.html#section-1.2)).

### How an OSPF Virtual Link works step by step

**The fix.** **RFC 2328 §15** lets two routers stretch Area 0 across a normal (non-stub) **transit area**, Area 2 here. They build an **OSPF Virtual Link**: a logical, unnumbered, point-to-point Area `0.0.0.0` interface (`VLINK0` in FRR). Think of it as a pretend Area 0 cable laid through Area 2. It comes up in three steps:

1. **Transit-area SPF lookup.** You configure only the peer's **Router ID** (`10.255.0.3` ↔ `10.255.0.4`) and the transit area (`0.0.0.2`). Each endpoint runs the normal Shortest Path First (SPF) calculation inside Area 2. That finds the peer's closest interface Internet Protocol (IP) address and the cumulative transit-area cost.
2. **Unicast Area 0 peering.** Using those addresses (`10.0.3.0 ↔ 10.0.3.1`), both routers exchange OSPF Hellos, Database Description (DD) packets, and LSAs. These carry **`Area ID = 0.0.0.0`** in the common header. They are sent **unicast**, not to multicast `224.0.0.5`, so normal IP forwarding routes them across any routers in between.
3. **Dynamic cost and LSA flags.** Nobody configures the virtual link's Area 0 metric. It always equals the transit-area SPF cost. Say two hops across transit Area 2 cost `10 + 15 = 25`. Then the virtual link appears in both routers' Area 0 Router-LSAs as a single **Link Type 4 (Virtual Link)** edge of cost `25`. Both endpoints also set the **`V`-bit** (`0x4`, `VL-endpoint`) in their transit-area Router-LSAs.

A V-bit anywhere in Area 2 marks the area as **transit-capable** (RFC 2328 §16.1). That lets the ABRs in it use Area 2's own summaries to find shorter paths for backbone traffic (§16.3). So data follows the real Area 2 shortest path, not necessarily the virtual link. Only OSPF's own packets are bound to it.

```mermaid
flowchart LR
  A1["Area 1"] --- A0["Area 0"]
  A0 --- R3["r3 (ABR)"]
  R3 -- "Area 2 (transit)" --- R4["r4 (ABR via VLINK0)"]
  R3 -. "VLINK0 (unicast Area 0)" .- R4
  R4 --- A3["Area 3 (h2)"]
```

Step through how a virtual link takes its cost and flags from the transit area:

```show
title: VLINK0's cost follows the transit area
text: Nobody configures a cost on a virtual link. r3 reads it off its own Area 2 SPF.
simplifies: The adjacency over VLINK0 is assumed up; one cost change shows the cost tracking it.
tables:
  "r3: VLINK0 to 10.255.0.4":
    columns: [item, value]
    rows:
      - [peer address (Area 2 SPF), 10.0.3.1]
      - [Area 0 metric, "10"]
simulate:
  - caption: r3's SPF over Area 2 finds r4 one hop away out eth2, at cost 10, reached at 10.0.3.1. That becomes VLINK0's peer address and its Area 0 metric.
    ports: {r3:eth2: {text: VLINK0 · 10, tone: ok}}
  - caption: r3 lists a virtual link (link type 4) to 10.255.0.4 with metric 10 in its Area 0 Router-LSA and floods it into Area 0, where r2 can now compute a path to r4.
    send: [{from: r3, to: r2, label: "Type 1 · Area 0 · VL 10", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.0, LSA: Router-LSA 10.255.0.3, New link: virtual 10.255.0.4, Link metric: 10}, tag: [New link, Link metric], color: "#1c7ed6"}]
  - caption: In its Area 2 Router-LSA, r3 sets the V-bit (VL-endpoint) next to the B-bit, telling Area 2 that backbone traffic crosses it.
    send: [{from: r3, to: r4, label: "Type 1 · Area 2 · B+V", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.2, LSA: Router-LSA 10.255.0.3, Flags: B (ABR) + V (VL endpoint)}, tag: [Flags], new: [Flags], color: "#1c7ed6"}]
  - caption: If eth2's cost were raised to 25, r3's Area 2 SPF would change, and VLINK0's Area 0 metric would follow to 25 by itself, re-flooded in a new Router-LSA.
    ports: {r3:eth2: {text: VLINK0 · 25, tone: warn}}
    tables: {"r3: VLINK0 to 10.255.0.4": {set: [[Area 0 metric, "25"]]}}
```

<details class="deeper"><summary>Going deeper: the virtual link's life cycle (RFC 2328 §15, §9.5)</summary>

A virtual link is an interface whose state is driven by the transit area's routing table, not by a
cable:

1. **Up.** After each SPF run in Area 2, the router looks up the other endpoint's Router ID. When a
   route to it exists, the virtual interface goes to `Point-to-point` and takes that route's cost
   as its Area 0 metric, the local address on that route as its source, and the peer's address from
   the peer's Area 2 Router-LSA as its destination.
2. **Hellos.** Unicast to the peer's address, Area ID `0.0.0.0`, with the Network Mask field set to
   `0.0.0.0` (there is no subnet). Hello and dead intervals must still match on both ends.
3. **Adjacency.** A normal database exchange, with the Interface Maximum Transmission Unit (MTU) field set to `0` in the DD packets, since the
   path's MTU is unknown. Then `Full`, and both endpoints list a type 4 link in their Area 0
   Router-LSAs.
4. **Down.** If Area 2's SPF loses the route to the peer, the virtual interface goes `Down` at
   once, without waiting for the dead interval, and the Area 0 link disappears.

Because the endpoints are named by Router ID, not address, the link survives renumbering in Area 2
and reroutes by itself when an Area 2 path fails. Because its packets cross several hops, they are
not protected by a Time to Live (TTL) of 1 like ordinary OSPF packets. That is why the Security lens asks for
authentication on it.

A virtual link can also heal a **partitioned backbone**. If a failure splits Area 0 in two, a
virtual link through a non-backbone area that touches both halves joins them again.

</details>

### Reading `show ip ospf database router` for Virtual Links

In `show ip ospf database router 10.255.0.3`, look at two sections:

| Section | Line | What it tells you |
|---|---|---|
| `Area 0.0.0.0` | `Link connected to: a Virtual Link` | the link's peer, `r4`'s Router ID (`10.255.0.4`); the outgoing IP interface address (`10.0.3.0`); and the dynamic transit-area SPF cost (`TOS 0 Metric: 10`) |
| `Area 0.0.0.2` | `Flags: 0x5 : ABR VL-endpoint` | both the `B`-bit (`0x1`) and the `V`-bit (`0x4`) are set |

In `show ip ospf interface VLINK0`, `State Point-To-Point` and `Area 0.0.0.0 (BACKBONE)` confirm the logical backbone adjacency.

## Stretch Area 0 to r4 with a virtual link

Inspect `r4` right now:

```on:r4
show ip ospf
show ip ospf database
```

`r4` sits on **two** areas (`Area 2` and `Area 3`). Yet it does **not** advertise `192.168.2.0/24` into Area 2, because it lacks an active Area `0.0.0.0` attachment. Now you bridge that gap with `VLINK0`.

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: DoNotAge LSAs, SR Linux interop, and FRR commands</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: DoNotAge LSAs, virtual links in practice, and FRR commands</summary>
<!-- /only -->

- **DoNotAge (DNA) LSAs (RFC 1793):** RFC 1793 §3.4 says a router that implements demand-circuit support always treats its virtual links as demand circuits. So LSAs sent over them can be marked `DoNotAge`, and aren't refreshed every 30 minutes across the transit area. Demand-circuit support is optional. Without it, RFC 2328 refreshes LSAs over a virtual link like any other. Virtual links cannot be configured through stub areas (RFC 2328 §3.6), and a Not-So-Stubby Area (NSSA) cannot be a transit area ([RFC 3101 §1.3](https://www.rfc-editor.org/rfc/rfc3101.html#section-1.3)), so the transit area must be a regular area.
<!-- only: srl -->
- **SR Linux 25.10 vs FRR 10.4:** SR Linux 25.10 cannot terminate a virtual link: its OSPF Yet Another Next Generation (YANG) data model (`srl_nokia-ospf.yang` in the 25.10.1 image this lab runs) has no virtual-link configuration at all. The word appears only as a Router-LSA link type it can decode and in a `bad-virtual-link` counter for packets that arrive for a virtual link that doesn't exist. That is why `r3` and `r4` are FRR.

  SR Linux's Area 0 SPF run on `r2` still uses the Type 4 Virtual Link records in their Router-LSAs: in our run `r2`'s route to `192.168.2.0/24` went via `10.0.2.1` at cost 30.
<!-- /only -->
<!-- only: frr -->
- **Virtual links in practice:** they are a repair, not a design. Some modern platforms do not terminate virtual links at all: Nokia SR Linux 25.10's OSPF Yet Another Next Generation (YANG) data model has no virtual-link configuration. The alternatives are to redesign Area 0 or run a Generic Routing Encapsulation (GRE) tunnel. A router that only sits in Area 0 (`r2` here) needs no support: its SPF run simply walks the Type 4 Virtual Link records in `r3`'s and `r4`'s Router-LSAs.
<!-- /only -->
- **FRR show commands:** FRR 10.4 has no `show ip ospf virtual-links`; inspect virtual links as `VLINK0` under `show ip ospf interface` and `show ip ospf neighbor`.

</details>

**Predict.** You configure `r3` first, then `r4`. Once both ends are configured, how soon will `VLINK0` reach `Full`: at once, after the next Hello (up to 10 s), or only after the 40 s dead interval? And what cost will `r1` install for `192.168.2.0/24`? (Each link on the way costs `10`, and so does `r4`'s link to `h2`.)

**Task 1.** Configure an OSPF virtual link across transit Area `0.0.0.2` between `r3` (`10.255.0.3`) and `r4` (`10.255.0.4`):

```on:r3
configure terminal
router ospf
 area 0.0.0.2 virtual-link 10.255.0.4
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     area 2 virtual-link 10.255.0.4
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: /configure router "Base" ospf 0 area 0.0.0.0 virtual-link 10.255.0.4 transit-area 0.0.0.2
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r4
configure terminal
router ospf
 area 0.0.0.2 virtual-link 10.255.0.3
exit
end
```

Now check three things: `VLINK0` itself, the Type 4 Virtual Link record in `r3`'s Router-LSA, and end-to-end reachability from `h1` to `h2`:

```on:r3
show ip ospf neighbor
show ip ospf interface VLINK0
show ip ospf database router 10.255.0.3
```

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 192.168.2.0/24
```
<!-- /only -->

```bash on:h1
ping -c 3 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```

In `show ip ospf database router 10.255.0.3`, find both the Area 0 Virtual Link entry and the Area 2 `VL-endpoint` (`V`-bit) flag:

```text
                Router Link States (Area 0.0.0.0)
  Flags: 0x1 : ABR
    Link connected to: a Virtual Link
     (Link ID) Neighboring Router ID: 10.255.0.4
     (Link Data) Router Interface address: 10.0.3.0
       TOS 0 Metric: 10

                Router Link States (Area 0.0.0.2)
  Flags: 0x5 : ABR VL-endpoint
```

Open **Capture** on `r3:eth2` with the **OSPF** preset. You'll see **unicast** `10.0.3.1 ↔ 10.0.3.0` OSPF Hellos carrying `Area ID: 0.0.0.0`, alongside the multicast `224.0.0.5` Area 2 Hellos. Then run **Ping h1 → h2 (Area 1 to Area 3)** in **Tests**.

### Measured: before and after the virtual link

In this lab's run (Dec 2026), before Task 1:

<!-- only: srl -->
- `r4`'s LSDB held its own and `r3`'s Router-LSAs in Area 2, `r3`'s Summary-LSAs for the rest of the network, and a lone Router-LSA in Area 3. `r4` originated **no** Summary-LSA in either area. It still used `r3`'s summaries for its own routing table (`192.168.1.0/24 [110/46] via 10.0.3.0`), which RFC 3509 allows a router with no backbone attachment.
- `traceroute -n -q1 -w1 192.168.2.10` on `h1` ended at its first hop: `1  192.168.1.1  2.189 ms !N`. `r1` had no route and sent back an Internet Control Message Protocol (ICMP) "network unreachable".
<!-- /only -->
<!-- only: frr -->
- `r4`'s LSDB held its own and `r3`'s Router-LSAs in Area 2, `r3`'s seven Summary-LSAs for the rest of the network, and a lone Router-LSA (its own) in Area 3. `r4` originated **no** Summary-LSA in either area, and `show ip ospf` on `r4` said `Number of full virtual adjacencies going through this area: 0`. It still used `r3`'s summaries for its own routing table (`192.168.1.0/24 [110/40] via 10.0.3.0`), which RFC 3509 allows a router with no backbone attachment.
- `traceroute -n -q1 -w1 192.168.2.10` on `h1` ended at its first hop: `1  192.168.1.1  0.445 ms !N`. `r1` had no route and sent back an Internet Control Message Protocol (ICMP) "network unreachable".
<!-- /only -->

<!-- only: srl -->
The first virtual-link Hello left `r3` 40 ms after the command, because Area 2's SPF already had a route to `10.255.0.4`. A capture on `r3:eth2`, leaving out the multicast Area 2 Hellos:
<!-- /only -->
<!-- only: frr -->
We configured `r3`, then `r4` 3 s later, with a capture on `r3:eth2` leaving out the multicast Area 2 Hellos:
<!-- /only -->

| Time | Packet |
|---|---|
<!-- only: srl -->
| 0 s | Hellos `10.0.3.0 → 10.0.3.1` and back, 44 bytes, no neighbor listed yet |
| +10.0 s | `r3`'s next Hello lists `10.255.0.4` (48 bytes); DD packets follow at once |
| +10.0 s | LS Updates, the first with 8 Area 0 LSAs |
<!-- /only -->
<!-- only: frr -->
| 0 s | `r3`'s first virtual-link Hello `10.0.3.0 → 10.0.3.1`, 48 ms after its command, 44 bytes, no neighbor listed |
| +3.1 s | `r4`'s first virtual-link Hello `10.0.3.1 → 10.0.3.0`, 48 ms after its command, 44 bytes, no neighbor listed |
| +10.0 s | `r3`'s next Hello lists `10.255.0.4` (48 bytes); DD packets follow within 1 ms, `r4` as Master (larger Router ID) |
| +10.0 s | LS Requests and LS Updates both ways, the first `r3` update 316 bytes |
| +11 s | LS Acknowledgments |
<!-- /only -->

<!-- only: srl -->
So the virtual link waited one Hello interval to see itself in the peer's Hello, as any point-to-point link does. `show ip ospf neighbor` on `r3` then listed `10.255.0.4` twice: `Full/-` on `eth2` (Area 2) and `Full/DROther` on `VLINK0`.

Step through `r3`'s own Router-LSAs in a run, before Task 1 and 30 s after:

```show
title: The VL link in r3's Router-LSA, before and after
text: "r3 (FRR) is the ABR between Area 0 and transit Area 2. Its Router-LSA in each area, read before and after the virtual link to r4."
simplifies: "Each LSA is cut to its header lines and the links the text reads; the LS age and Options lines and the neighbor table's three queue columns are left out."
scene: {type: terminal, host: "r3 (FRR 10.4.1)", prompt: "r3#", from: "ospf-multi-area-virtual-links, r3 before and 30 s after Task 1 (throwaway run, Dec 21)"}
simulate:
  - caption: "Before: in Area 0, r3's Router-LSA has 3 links, its loopback and its link to r2. Flags 0x1 is the B bit: r3 is an ABR."
    run:
      cmd: show ip ospf database router 10.255.0.3
      out: |2
                        Router Link States (Area 0.0.0.0)
          Flags: 0x1 : ABR
          LS Seq Number: 80000004
          Length: 60
           Number of Links: 3
      hl: {"Number of Links: 3": info}
  - caption: "After Task 1: a new copy, sequence 80000007, 12 bytes longer, with a fourth link. Its type is a Virtual Link to r4, sent from r3's eth2 address, at Area 2's cost to r4, 10."
    run:
      cmd: show ip ospf database router 10.255.0.3
      out: |2
                        Router Link States (Area 0.0.0.0)
          Flags: 0x1 : ABR
          LS Seq Number: 80000007
          Length: 72
           Number of Links: 4
            Link connected to: a Virtual Link
             (Link ID) Neighboring Router ID: 10.255.0.4
             (Link Data) Router Interface address: 10.0.3.0
               TOS 0 Metric: 10
      hl: {"a Virtual Link": ok, "Neighboring Router ID: 10.255.0.4": info, "TOS 0 Metric: 10": info}
  - caption: "In Area 2, the transit area, the link count stays at 2. What changes is the flags: 0x5 adds the V bit (0x4) to the B bit, so Area 2's routers know r3 ends a virtual link through their area."
    run:
      cmd: ""
      out: |2
                        Router Link States (Area 0.0.0.2)
          Flags: 0x5 : ABR VL-endpoint
          LS Seq Number: 80000004
          Length: 48
           Number of Links: 2
      hl: {"Flags: 0x5 : ABR VL-endpoint": ok}
  - caption: "The neighbor table shows the same r4 twice: Full on eth2 in Area 2, and Full on VLINK0, the virtual link, which belongs to Area 0."
    run:
      cmd: show ip ospf neighbor
      out: |
        Neighbor ID     Pri State           Up Time         Dead Time Address         Interface
        10.255.0.2        1 Full/-          1m24s             35.897s 10.0.2.0        eth1:10.0.2.1
        10.255.0.4        1 Full/-          1m34s             35.424s 10.0.3.1        eth2:10.0.3.0
        10.255.0.4        1 Full/DROther    24.584s           35.467s 10.0.3.1        VLINK0
      hl: {"VLINK0": ok}
```
<!-- /only -->
<!-- only: frr -->
So the virtual link waited for the next Hello to see itself listed, as any point-to-point link does. `show ip ospf neighbor` on `r3` then listed `10.255.0.4` twice: `Full/-` on `eth2` (Area 2) and `Full/DROther` on `VLINK0`.
<!-- /only -->

`r3`'s first virtual-link Hello, IPv4 header then OSPF header and Hello body:

<!-- only: srl -->
```text
IP (tos 0xc0, ttl 100, id 34580, offset 0, flags [none], proto OSPF (89), length 64)
    10.0.3.0 > 10.0.3.1: OSPFv2, Hello, length 44
0x0010:            0201 002c 0aff 0003 0000 0000
0x0020:  f09d 0000 0000 0000 0000 0000 0000 0000
0x0030:  000a 0201 0000 0028 0000 0000 0000 0000
```
<!-- /only -->
<!-- only: frr -->
```text
IP (tos 0xc0, ttl 100, id 36879, offset 0, flags [none], proto OSPF (89), length 64)
    10.0.3.0 > 10.0.3.1: OSPFv2, Hello, length 44
0x0010:            0201 002c 0aff 0003 0000 0000
0x0020:  f09d 0000 0000 0000 0000 0000 0000 0000
0x0030:  000a 0201 0000 0028 0000 0000 0000 0000
```
<!-- /only -->

```figure
type: header
title: "OSPF header and Hello body on VLINK0, r3 to r4 (44 bytes)"
fields:
  - {name: Version, bits: 8, value: 2}
  - {name: Type, bits: 8, value: 1, about: "Hello"}
  - {name: Packet Length, bits: 16, value: 44}
  - {name: Router ID, bits: 32, value: "10.255.0.3"}
  - {name: Area ID, bits: 32, value: "0.0.0.0", highlight: true, about: "Backbone, though the packet crosses Area 2"}
  - {name: Checksum, bits: 16, value: "0xf09d"}
  - {name: AuType, bits: 16, value: 0}
  - {name: Authentication, bits: 64, value: 0}
  - {name: Network Mask, bits: 32, value: "0.0.0.0", highlight: true, about: "Always 0 on a virtual link (RFC 2328 §9.5)"}
  - {name: HelloInterval, bits: 16, value: 10}
  - {name: Options, bits: 8, value: "0x02", about: "E-bit"}
  - {name: Rtr Pri, bits: 8, value: 1}
  - {name: RouterDeadInterval, bits: 32, value: 40}
  - {name: Designated Router, bits: 32, value: "0.0.0.0"}
  - {name: Backup Designated Router, bits: 32, value: "0.0.0.0"}
```

Two more details show in the capture. The IP Time to Live (TTL) is **100**, not 1: FRR sends every virtual-link packet with `OSPF_VL_IP_TTL` (100), so it can cross several routers. That is why the Security lens asks for authentication. And in the DD packets, the Interface Maximum Transmission Unit (MTU) field is `0000`, as RFC 2328 Appendix A.3.3 requires on a virtual link.

<!-- only: srl -->
After `Full`, `r4` originated Summary-LSAs in all three areas. Into Area 0 and Area 2 it sent `192.168.2.0/24` at metric 10 (plus `10.0.3.0` and its loopback into Area 0). Into Area 3 it sent nine summaries for the rest of the network, so `h2`'s side learned routes too.
<!-- /only -->
<!-- only: frr -->
`r4` did not wait for `Full` to act as an ABR. Its first DD packet already listed its own Summary-LSAs for Area 0 (`10.0.3.0`, `10.255.0.4`, `192.168.2.0`), aged 6 s: `r4` had originated them about a second after its own command, once its end of `VLINK0` came up. After `Full` it held Summary-LSAs in all three areas. Into Area 0 and Area 2 it sent `192.168.2.0/24` at metric 10 (plus `10.0.3.0` and its loopback into Area 0). Into Area 3 it sent nine summaries for the rest of the network, so `h2`'s side learned routes too.
<!-- /only -->

`r2`'s route to `192.168.2.0/24` showed metric 30 via `10.0.2.1`, and `r1`'s showed metric 40 via `10.0.1.1`. The traceroute from `h1` went `192.168.1.1`, `10.0.1.1`, `10.0.2.1`, `10.0.3.1`, `192.168.2.10`. That is through Area 2's real link, as the data path always is.

### What happened

Bringing up `VLINK0` gave `r4` an active Area `0.0.0.0` attachment. A virtual link counts as up once Area 2's SPF finds a route to `r3`, and this one then reached `Full` with `r3`. That made `r4` a true RFC 3509 ABR. `r4` at once originated a Type 3 Summary-LSA for Area 3 (`192.168.2.0/24`) into Area 0, over the virtual link.

<!-- only: srl -->
`r2` (SR Linux) received `r3`'s Type 4 Virtual Link record and `r4`'s Area 0 Router-LSA, and computed a path to `r4` across Area 0 (cost `20`). Then it injected `192.168.2.0/24` into Area 1, where `r1`'s total cost is `40`. Even though SR Linux cannot terminate virtual links itself, its Area 0 SPF traverses FRR's Type 4 Virtual Link seamlessly.
<!-- /only -->
<!-- only: frr -->
`r2` received `r3`'s Type 4 Virtual Link record and `r4`'s Area 0 Router-LSA, and computed a path to `r4` across Area 0 (cost `20`). Then it injected `192.168.2.0/24` into Area 1, where `r1`'s total cost is `40`. `r2` has no virtual link of its own: to its Area 0 SPF, the virtual link is just another point-to-point edge whose cost is the transit-area path cost.
<!-- /only -->

Step through what `VLINK0` carried, and how `h2`'s subnet reached `r1`:

```show
title: "Virtual link (Area 0) tunneling unicast OSPF across transit Area 2"
text: "After Task 1, Live mode captures the unicast VLINK0 packets on r3:eth2. Simulate steps through the virtual link coming up and 192.168.2.0/24 traveling to Area 1."
live: {link: "r3:eth2", filter: "proto 89 and host 10.0.3.0 and host 10.0.3.1", match: "Hello|LS Update", label: "VLINK0 (unicast)", color: "#2b8a3e"}
simulate:
  - caption: "r3 and r4 send VLINK0 Hellos as unicast between their Area 2 addresses, 10.0.3.0 and 10.0.3.1, routed across Area 2 like any packet. Inside, the Area ID is 0.0.0.0: these are Area 0 Hellos. They reach Full over VLINK0."
    send:
      - {from: r4, to: r3, label: "VLINK0 Hello (unicast, Area 0)", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Area: 0.0.0.0, Src address: 10.0.3.1, Dst address: 10.0.3.0 (unicast), Hello/Dead: 10/40 s}, tag: [Area, Dst address]}
      - {from: r3, to: r4, label: "VLINK0 Hello (unicast, Area 0)", color: "#1c7ed6", at: 0.6, pdu: {proto: OSPF Hello, Router ID: 10.255.0.3, Area: 0.0.0.0, Src address: 10.0.3.0, Dst address: 10.0.3.1 (unicast), Hello/Dead: 10/40 s}, tag: [Area, Dst address]}
  - caption: "r4 now has an active Area 0 adjacency, so under RFC 3509 it is an ABR. It originates a Type 3 Summary-LSA for Area 3's 192.168.2.0/24 into Area 0, sent to r3 over VLINK0."
    send:
      - {from: r4, to: r3, label: "Area 0 Type 3 (192.168.2.0/24)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, Area: 0.0.0.0 via VLINK0, LSA: Summary-LSA 192.168.2.0, Adv Router: 10.255.0.4}, tag: [Area, LSA]}
  - caption: "r3 floods it on through Area 0 to r2 unchanged, still with Advertising Router 10.255.0.4. r3's Area 0 Router-LSA lists the virtual link to r4, so r2 can find a path to r4 at cost 20."
    send:
      - {from: r3, to: r2, label: "Area 0 flood (192.168.2.0/24)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.0, LSA: Summary-LSA 192.168.2.0, Adv Router: 10.255.0.4}, tag: [LSA, Adv Router]}
  - caption: "r2, the ABR into Area 1, originates its own Type 3 for 192.168.2.0/24 with Advertising Router 10.255.0.2 and metric 30, its cost to r4 plus r4's summary metric. r1 adds its own 10 and installs the route at cost 40."
    send:
      - {from: r2, to: r1, label: "Area 1 Type 3 (Adv=r2, metric 30)", color: "#e8590c", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSA: Summary-LSA 192.168.2.0, Adv Router: 10.255.0.2, Metric: 30}, new: [Adv Router, Metric], tag: [Adv Router, Metric]}
  - caption: "h1's ping with destination address 192.168.2.10 now has a route all the way. The data packets are forwarded hop by hop through Area 2 as normal; only the OSPF control packets ride the virtual link."
    send:
      - {path: [h1, r1, r2, r3, r4, h2], label: "ICMP echo h1 → h2", color: "#e8590c", pdu: {proto: ICMP Echo request, Dst address: 192.168.2.10}}
```

> **Think about it:** Why can a virtual link never traverse a Stub area?

```quiz
question: "After Task 1, why does `r4` start advertising `192.168.2.0/24` into Area 0?"
choices:
  - text: "The virtual link copies Area 3's Router-LSAs into Area 0"
    why: "Router-LSAs never leave their area. r4 summarizes Area 3 into a Type 3, as any ABR does."
  - text: "VLINK0 gives r4 an active Area 0 adjacency, so it is now an ABR"
    correct: true
    why: "RFC 3509 makes a router an ABR only with an active Area 0 attachment. The virtual link is that attachment."
  - text: "r3 learns the prefix over the virtual link and advertises it for r4"
    why: "r4 originates the Type 3 itself; r3 only floods it on through Area 0 like any other LSA."
```

```quiz
question: "The virtual link's Hellos cross Area 2 on the `r3`–`r4` link. Which Area ID do they carry in the OSPF header?"
choices:
  - text: "0.0.0.2, because they travel through Area 2"
    why: "Area 2 is only the path. The virtual link itself is an Area 0 interface, so its packets say Area 0."
  - text: "0.0.0.0"
    correct: true
    why: "A virtual link is a logical Area 0 point-to-point link, so its Hellos, DD packets and LSAs all carry Area ID 0.0.0.0, sent unicast."
  - text: "0.0.0.3, the area being repaired"
    why: "Area 3 isn't on the virtual link at all; r4 joins Area 3 through eth2."
```

```quiz
question: "Area 2's cost between `r3` and `r4` rises from 10 to 25. What happens to the virtual link?"
choices:
  - text: "It keeps metric 10 until you reconfigure it"
    why: "A virtual link has no configured metric. It always takes the transit-area SPF cost."
  - text: "Its Area 0 metric becomes 25 automatically"
    correct: true
    why: "Each endpoint re-runs SPF in the transit area and re-originates its Area 0 Router-LSA with the new cost."
  - text: "It goes down, because the cost changed"
    why: "A cost change doesn't break the adjacency; only losing transit reachability would."
```

## Summary

- A router needs an active attachment to Area 0 to act as an Area Border Router (ABR). r4 joins only Areas 2 and 3,
  so it passes nothing about Area 3 on.
- A virtual link gives such a router its attachment. It is a logical, point-to-point Area 0 link carried across a
  transit area.
- You configure only the peer's Router ID and the transit area. The link takes its address and its cost from the
  transit area's own shortest-path calculation.
- Virtual-link packets are unicast and carry Area ID 0.0.0.0. Data does not have to follow the virtual link; it takes
  the shortest path through the transit area.
- The transit area cannot be a stub area or an NSSA.
- You built the link between r3 and r4. It reached Full about one Hello interval later, r4 began to advertise
  192.168.2.0/24, and h1 reached h2.
- Virtual-link packets cross several routers, so they lack the protection of a Time to Live (TTL) of 1 and need
  authentication.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Virtual link | A logical, unnumbered, point-to-point Area 0 interface between two routers | How an OSPF Virtual Link works step by step |
| Transit area | The normal, non-stub area that a virtual link crosses | How an OSPF Virtual Link works step by step |
| Link Type 4 | The Router-LSA record that describes a virtual link | How an OSPF Virtual Link works step by step |
| V-bit | The flag both endpoints set in their transit-area Router-LSAs | How an OSPF Virtual Link works step by step |
| Transit-capable area | An area whose own summaries backbone traffic may use, because it holds a V-bit | How an OSPF Virtual Link works step by step |
| Active attachment | The link to Area 0 that a router needs under RFC 3509 before it acts as an ABR | Why a router touching Area 2 and Area 3 is not an ABR |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-multi-area-virtual-links
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-multi-area-virtual-links-frr
```
<!-- /only -->

## Security lens

- Virtual-link packets are unicast IP protocol 89, routed across multiple hops of a transit area. So they do not have TTL 1 protection. An attacker anywhere in the transit area can spoof or intercept Area 0 packets unless they are authenticated.
- Notice it: `show ip ospf interface VLINK0` on `r3` or `r4` shows active virtual links and their peer IP addresses.
- Stop it: configure cryptographic authentication on the virtual link itself (`area 0.0.0.2 virtual-link ... authentication`). And treat virtual links as temporary repairs until Area 0 is physically extended.

## Further consideration

1. Why do RFC 2328 §15 and modern designs treat virtual links as temporary band-aids? Consider MTU, multi-hop transit failure modes, and RFC 2328 §16.3 transit shortcutting.
2. How does FRR's `ospf abr-type shortcut` mode relax the strict Backbone Rule, and what loop risk does it introduce?

## Reference

- [RFC 1793 §3.4](https://www.rfc-editor.org/rfc/rfc1793.html#section-3): Extending OSPF to Support Demand Circuits (`DNA` LSAs); demand-circuit support on virtual links
- [RFC 2328 §9.5](https://www.rfc-editor.org/rfc/rfc2328.html#section-9): Hellos on virtual links (unicast, Network Mask 0.0.0.0)
- [RFC 2328 §15 & §16.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-15): Virtual Links — unicast transport, Area 0 membership, Type 4 link, `V`-bit, and transit shortcutting
- [RFC 3509](https://www.rfc-editor.org/rfc/rfc3509.html): Alternative Implementations of OSPF Area Border Routers; when virtual links are needed and what they cost (§1.2)
- [RFC 2328 Appendix A.3.3](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): Interface MTU is 0 in DD packets sent over virtual links
- [FRR ospfd source, ospfd.h and ospf_packet.c](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_packet.c): `OSPF_VL_IP_TTL` (100) for virtual-link packets; DD Interface MTU written as 0 on a virtual link
<!-- only: srl -->
- Live output from this lab (Dec 2026): capture on `r3:eth2`, `show ip ospf` and `show ip ospf database` on `r3` and `r4`, route tables on `r1` and `r2`, traceroutes from `h1`
<!-- /only -->
- Nokia SR Linux 25.10.1 YANG models (`/opt/srlinux/models/srl_nokia/models/network-instance/srl_nokia-ospf.yang` and `srl_nokia-ospf-types.yang` in the `ghcr.io/nokia/srlinux:25.10.1` image): no virtual-link configuration node; `virtual-link` appears only as a Router-LSA link type and in a `bad-virtual-link` packet counter
<!-- only: srl -->
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `area virtual-link` and `VLINK0`; `ospf abr-type`, whose `cisco` ABR type (RFC 3509 behavior) is FRR's default
<!-- /only -->
<!-- only: frr -->
- Live output from this lab (Dec 2026): capture on `r3:eth2`, `show ip ospf`, `show ip ospf neighbor` and `show ip ospf database` on `r3` and `r4`, route tables on `r1` and `r2`, traceroutes from `h1`
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `area virtual-link` and `VLINK0`
<!-- /only -->
- J. Moy (editor), ["Experience with the OSPF Protocol"](https://www.rfc-editor.org/rfc/rfc1246.html), RFC 1246, July 1991: virtual links not yet used in a working network by 1991 (§6.5)
