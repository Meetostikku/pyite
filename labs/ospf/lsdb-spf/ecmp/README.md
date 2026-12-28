# Equal-Cost Multi-Path (ECMP) across SR Linux and FRR

## Before you start

- `ospf-lsdb-spf-spf-costs`: why both ends of a link need the same cost, and how to work out Dijkstra's Shortest Path First (SPF) calculation by hand, including what happens when two paths tie.

## Scenario

In the last lab you aligned Open Shortest Path First (OSPF) costs across the Area 0 diamond so both north (`r1–r2–r4`) and south (`r1–r3–r4`) paths have exact cost **`30`**. FRRouting (FRR) on `r4` immediately installed both equal-cost next hops to `r1`, while Nokia SR Linux on `r1` installed only one. In this lab you enable Equal-Cost Multi-Path (ECMP) on SR Linux so both vendors load-balance symmetrically across the diamond.

| Node | Platform | Default ECMP | Target `max-ecmp-paths` | Equal-Cost Next Hops |
|------|----------|--------------|-------------------------|----------------------|
| `r1` | SR Linux | `1` | `2` | `10.0.1.1` (`e1-1.0`), `10.0.2.1` (`e1-2.0`) → `r4` |
| `r3` | SR Linux | `1` | `2` | none: no destination ties from `r3` in this diamond |
| `r4` | FRR | `64` | default (`64`) | `10.0.3.0` (`eth1`), `10.0.4.1` (`eth2`) → `r1` |

## Concepts for this lab

In `ospf-lsdb-spf-spf-costs` you aligned link costs so north (`r1–r2–r4`) and south (`r1–r3–r4`) tie at cost `30`. For the full Dijkstra walkthrough, read `ospf-reading-lsas-lsdb-and-spf`. This lab explains:

- how **ECMP** paths get from Shortest Path First (SPF) into the **Forwarding Information Base (FIB)**;
- how hashing each flow onto one path protects Transmission Control Protocol (TCP) connections;
- why SR Linux and FRR default differently.

### SPF parent tracking vs FIB programming

The plain idea: SPF may find two equally cheap ways to a destination. Whether the router then *uses* both is a separate, local decision.

In Request for Comments (RFC) 2328's SPF algorithm (§16.1, step 2(d)), a second path may reach a vertex at exactly the same total cost as the first. Then the new path's next hops "should be added" to the ones already recorded. So a tie doesn't pick a winner: it grows the set.

RFC 2328 §16.8 then leaves the size of that set to the implementation: "There is no requirement that a router running OSPF keep track of all possible equal-cost routes", and a router "may choose to keep only a fixed number". How many go into the router's **FIB**, the table the forwarding engine reads, is a local limit:

- **FRR 10.4** installs equal-cost OSPF next hops without any configuration. `show zebra` on `r4` reports `ECMP Maximum 64`, the most this build can install for one route.
- **SR Linux 25.10** defaults to **`max-ecmp-paths 1`**: `info from state network-instance default protocols ospf instance main max-ecmp-paths` on `r1` reads `1` at the start. So `r1` installs a single next hop (`10.0.1.1`). The equal-cost south path (`10.0.2.1`) sits idle until you raise the cap.

At the start of this lab, `r4` shows both next hops:

```text
Routing entry for 10.255.0.1/32
  Known via "ospf", distance 110, metric 30, best
  * 10.0.3.0, via eth1, weight 1
  * 10.0.4.1, via eth2, weight 1
```

If you look within the first minute, `r4` shows only `10.0.3.0`. The south path crosses the `r3`–`r4` broadcast segment. On a broadcast network a router waits before electing a Designated Router (DR). That Wait Timer is RouterDeadInterval long (RFC 2328 §9), 40 seconds here. So the adjacency on `eth2` reaches `Full`, and the second path appears, about 50 seconds after the lab starts. `r1` and `r4` reach each other at cost 30 both ways: north is 10 + 20 (`r1`–`r2`, then `r2`–`r4`), south is 15 + 15 (`r1`–`r3`, then `r3`–`r4`).

Step through where the second path goes missing on `r1` today:

```show
title: SPF finds two paths; the FIB keeps what the cap allows
text: Both routers compute the same two equal-cost paths. FRR installs both; SR Linux, at max-ecmp-paths 1, installs one.
simplifies: Shows the state at the start of this lab; one packet per path stands in for a stream of flows.
tables:
  "Next hops, cost 30":
    columns: [router, SPF computed, installed in FIB]
    rows:
      - [r1, "10.0.1.1, 10.0.2.1", "-"]
      - [r4, "10.0.3.0, 10.0.4.1", "-"]
simulate:
  - caption: Both SPF runs end with two equal-cost next hops, because both north and south cost 30. That part is identical on both vendors.
  - caption: r4 runs FRR, which installs up to 64 equal-cost paths, so both go into its FIB and r4's flows towards r1 use both eth1 and eth2.
    send:
      - {path: [r4, r2, r1], label: "flow · eth1", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "flow · eth2", color: "#c2255c", at: 0.3}
    tables: {"Next hops, cost 30": {set: [[r4, "10.0.3.0, 10.0.4.1", "both"]]}}
  - caption: r1 runs SR Linux with max-ecmp-paths 1, so only 10.0.1.1 goes into its FIB. Every flow r1 sends towards r4 leaves on e1-1, and e1-2 carries none.
    send:
      - {path: [r1, r2, r4], label: "flow A · e1-1", color: "#e8590c"}
      - {path: [r1, r2, r4], label: "flow B · e1-1", color: "#e8590c", at: 0.4}
    ports: {r1:e1-2: {text: idle, tone: muted}}
    tables: {"Next hops, cost 30": {set: [[r1, "10.0.1.1, 10.0.2.1", "10.0.1.1 only"]]}}
```

The whole pipeline, from database to forwarding:

```mermaid
flowchart LR
  LSDB["Synchronized LSDB"] --> SPF["Dijkstra SPF<br/>(2 equal-cost paths)"]
  SPF --> Gate["max-ecmp-paths cap<br/>(SR Linux: 1 -> 2)"]
  Gate --> FIB["FIB 5-tuple hash<br/>(per-flow load balance)"]
```

**The RFC leaves the limit to the router.** RFC 2328 doesn't require a router to keep every equal path. An implementation may store a fixed number per destination, and the RFC says this doesn't affect its algorithms ([RFC 2328 §16.8](https://www.rfc-editor.org/rfc/rfc2328.html#section-16)). That is why two routers can run the same SPF and still install different numbers of next hops.

### Why routers hash per flow, not per packet

Once two equal-cost next hops sit in the FIB, the forwarding engine must pick one for each packet. Sending packets round-robin (packet 1 north, packet 2 south) would look balanced. But say the south path is just 2 milliseconds slower. Then packets of a single TCP connection arrive out of order. RFC 2991 says reordering makes TCP believe that loss has taken place, so it enters fast retransmit and retransmits packets unnecessarily, which can hurt throughput ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)).

Instead, routers hash the **5-tuple** into a bucket that maps to one next hop. The 5-tuple is the source Internet Protocol (IP) address, destination IP address, IP protocol, source port and destination port. A web session from `10.1.1.1:50000` to `10.2.2.2:443` might hash to the north path, and a second connection from source port `50001` to the south path. Whichever it is, every packet of one connection gets the same answer. So every flow stays in order, while traffic as a whole spreads across both paths.

Which fields go into the hash is a forwarding-plane setting, and the defaults differ. On `r4`, the Linux kernel does the forwarding for FRR. By default it hashes IPv4 on **source and destination address only**: `sysctl net.ipv4.fib_multipath_hash_policy` on `r4` reads `0`. Policy `1` adds protocol and ports.

You can ask the kernel which way it would send a packet with `ip route get`. We did, on `r4`:

| `ip route get` test on `r4` | Hash policy | To `eth1` | To `eth2` |
|---|---|---|---|
| 16 made-up sources, `10.9.9.1` to `10.9.9.16`, as if arriving on `eth2` | `0` | 10 | 6 |
| 8 TCP connections from `r4`'s own loopback, source ports `40001` to `40008` | `0` | 0 | 8 |
| The same 8 connections, with the policy set to `1` for a moment (two runs) | `1` | 6, then 4 | 2, then 4 |

Under policy `0` the ports don't count, so all eight connections took one path. Neither split is even: a hash spreads flows well only when there are many of them.

SR Linux hashes with its own options. `info from state system load-balancing` on `r1` shows the defaults. These are all `true`: source and destination address, protocol, source and destination port, virtual LAN (VLAN) tag and Multiprotocol Label Switching (MPLS) label stack. The IPv6 flow label is `false`, and `hash-seed` is `0`. OSPF has no say in any of this: it only hands the FIB a set of equal next hops.

Compare spraying packets with hashing flows:

```show
title: Per-packet spraying versus per-flow hashing
text: Two equal-cost paths, one slightly slower. Watch what happens to the order of one TCP connection's packets.
simplifies: The south path is drawn as slower to make reordering visible; the 5-tuple hash is shown as its result only.
simulate:
  - caption: "Per-packet, round-robin: packet 1 of one TCP connection goes north, packet 2 south. South is 2 ms slower."
    send:
      - {path: [r1, r2, r4], label: "conn 1 · pkt 1", color: "#e8590c", speed: 500}
      - {path: [r1, r3, r4], label: "conn 1 · pkt 2", color: "#e8590c", speed: 900}
      - {path: [r1, r2, r4], label: "conn 1 · pkt 3", color: "#e8590c", speed: 500, at: 0.2}
  - caption: r4 receives packet 3 before packet 2. To TCP that looks like loss, so the receiver sends duplicate acknowledgments and the sender cuts its speed.
    ports: {r4:eth2: {text: out of order, tone: bad}}
  - caption: "Per-flow hashing instead: r1 hashes the 5-tuple. Source port 50000 with destination 10.2.2.2 port 443 always lands on the north bucket, so every packet of that connection takes the same path, in order."
    ports: {r4:eth2: null}
    send:
      - {path: [r1, r2, r4], label: "sport 50000 · pkt 1", color: "#e8590c"}
      - {path: [r1, r2, r4], label: "sport 50000 · pkt 2", color: "#e8590c", at: 0.3}
  - caption: A second connection with source port 50001 hashes to the south bucket. Each flow stays in order, and the two flows together spread across both paths.
    send:
      - {path: [r1, r3, r4], label: "sport 50001 · pkt 1", color: "#2b8a3e"}
      - {path: [r1, r3, r4], label: "sport 50001 · pkt 2", color: "#2b8a3e", at: 0.3}
```

### Reading SR Linux and FRR multipath route output

In SR Linux `show network-instance default route-table ipv4-unicast prefix 10.255.0.4/32`:

- `ospfv2` is the protocol.
- `True` means the route is active in the FIB.
- `30` is the OSPF metric.
- `10` is SR Linux's OSPF route preference (`preference 10` in the OSPF instance state).
- The `Next-hop` column lists every active ECMP next hop, each followed by `(direct)`. The `Next-hop Interface` column lists their interfaces in the same order: `10.0.1.1` on `ethernet-1/1.0`, `10.0.2.1` on `ethernet-1/2.0`.

On FRR, `show ip route 10.255.0.1/32` marks each installed next hop with a leading `*`, as in `* 10.0.3.0, via eth1`.

<details class="deeper"><summary>Going deeper: how the hash picks a path, and what breaks in production</summary>

**From hash to next hop.** The router computes a hash of the chosen header fields and maps it to one
of the N next hops. The naive mapping is *modulo-N*: `hash mod N`. Its weakness shows when a path
fails: N changes, almost every flow is remapped, and even flows on the healthy paths move (and may
reorder briefly).

RFC 2992 works out the numbers: modulo-N moves (N-1)/N of all flows when a next
hop is added or removed. Its alternative, **hash-threshold**, cuts the hash space into N equal
regions, one per next hop; when one goes, the others grow and shift to fill the space, which moves
between 1/4 and 1/2 of the flows depending on which region was removed.

Newer hardware and Linux
"resilient" next-hop groups go further, with a fixed table of buckets so only the failed path's
flows move.

**Polarization.** If every router in a chain uses the same hash function on the same fields, the
second router receives only flows that already hashed one way, and hashes them all the same way
again: half its paths sit idle. Vendors add a per-router seed to the hash to break this; on SR
Linux it is `system load-balancing hash-options hash-seed`, `0` on every router in this lab.

**Elephant flows.** Per-flow hashing balances *flows*, not bytes. One backup job of 8 Gbit/s on a
pair of 10 Gbit/s links leaves one link nearly full and the other light, whatever the cap says.

**Gray failures.** With several paths, a link that drops 1% of packets hurts only the flows hashed
onto it, so pings from one source may all succeed while a customer's application fails. Testing
every path means varying the hashed fields (for example the source port of a probe).

**The cap in OSPF terms.** RFC 2328 §16.1 adds every equal-cost next hop it finds, and §16.8 lets an
implementation keep only a fixed number; the RFC says nothing about how to split traffic between them.
`max-ecmp-paths` (SR Linux) and `maximum-paths` (FRR, capped by the compile-time `MULTIPATH_NUM`,
reported as `ECMP Maximum` by `show zebra`: 64 in the FRR container image these labs build on, 16 if
FRR is built without `--enable-multipath`) limit how many of them are installed.

</details>

## Equal-Cost Multi-Path (ECMP) across SR Linux and FRR

**Predict.** When you raise `max-ecmp-paths` from `1` to `2` on `r1` and `r3`, will `r1` flood any new Link-State Advertisements (LSAs) to `r2` and `r3`, or is ECMP purely a local forwarding decision?

**Task 1.** Enable ECMP (`max-ecmp-paths 2`) on SR Linux routers `r1` and `r3`:

```on:r1
enter candidate
set / network-instance default protocols ospf instance main max-ecmp-paths 2
commit now
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     maximum-paths 2
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: /configure router "Base" ecmp 2
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r3
enter candidate
set / network-instance default protocols ospf instance main max-ecmp-paths 2
commit now
```

Verify both next hops on `r1` and `r4`, and run **Ping r1 → r4 secondary loopback (10.255.104.4)** in the **Tests** panel:

```on:r1
show network-instance default route-table ipv4-unicast prefix 10.255.0.4/32
show network-instance default route-table ipv4-unicast prefix 10.255.104.4/32
```

```on:r4
show ip route 10.255.0.1/32
```

`r1` now installs **both** equal-cost next hops (`10.0.1.1` on `ethernet-1/1.0` and `10.0.2.1` on `ethernet-1/2.0`) at metric `30`. In the table, read the next hops down their own column; the interfaces are listed in theirs, in the same order:

```text
| 10.255.0.4/32  | 0 | ospfv2 | ospf_mgr | True | default | 30 | 10 | 10.0.1.1  | ethernet-1/1.0 |
|                |   |        |          |      |         |    |    | (direct)  | ethernet-1/2.0 |
|                |   |        |          |      |         |    |    | 10.0.2.1  |                |
|                |   |        |          |      |         |    |    | (direct)  |                |
```

The route table summary (`show network-instance default route-table ipv4-unicast summary`) counts them: `IPv4 prefixes with active ECMP routes: 2` on `r1`, for `10.255.0.4/32` and `10.255.104.4/32`. On `r3` it stays `0` even with the cap at `2`: from `r3` nothing ties. Its best way to `r2` costs 25 through `r1`, against 35 through `r4`.

Which path does a flow take? We pinged each of `r4`'s loopbacks 20 times from `r1` and read `out-unicast-packets` on both interfaces before and after. The pings to `10.255.0.4` all left on `ethernet-1/1` (north). Those to `10.255.104.4` all left on `ethernet-1/2` (south). That is two flows with different destinations, one per path, each kept together. Ten more of each with the Tests panel's command, sourced from `10.255.0.1`, split the same way.

```show
title: r1's south path
text: Live. Keep this card active and run the Tests panel ping to 10.255.104.4; its echo requests cross r1's e1-2 to r3. Pings to 10.255.0.4 don't, because they hash north.
live:
  link: r1:e1-2
  filter: icmp
  label: ICMP
  color: "#2b8a3e"
```

Step through the same two routers as tables: what SPF found, the cap each one applies, and what ends up in the FIB, before and after Task 1:

```show
title: Found by SPF, capped, then installed
text: r1 (SR Linux) and r4 (FRR), each looking at the other's loopback, at the start of this lab and after Task 1.
simplifies: One route per router; r3 and r1's second loopback, 10.255.104.4/32, which behaves the same, are left out.
scene:
  type: table
  from: "ospf-lsdb-spf-ecmp, r1 and r4 before and after Task 1 (README output)"
  refs: {"SPF: equal paths, cost 30": {router: "the cap on each router"}, "FIB: next hops in use": {router: "the cap on each router"}}
tables:
  "SPF: equal paths, cost 30":
    columns: [route, router, next hops found]
    rows:
      - [to r4 10.255.0.4/32, r1, "10.0.1.1, 10.0.2.1"]
      - [to r1 10.255.0.1/32, r4, "10.0.3.0, 10.0.4.1"]
  "the cap on each router":
    columns: [router, software, most paths in the FIB]
    rows:
      - [r1, SR Linux 25.10.1, "1 (max-ecmp-paths)"]
      - [r4, FRR 10.4.1, "64 (ECMP Maximum)"]
  "FIB: next hops in use":
    columns: [route, router, next hops installed]
    rows: []
simulate:
  - caption: "Both SPF runs end the same way: north and south both cost 30, so each router finds two next hops of equal cost. Up to here the two vendors agree."
    mark: {"SPF: equal paths, cost 30": {to r4 10.255.0.4/32: info, to r1 10.255.0.1/32: info}}
  - caption: "r4 runs FRR, whose cap is 64 (show zebra: ECMP Maximum 64), so both next hops go into its FIB: show ip route lists 10.0.3.0 via eth1 and 10.0.4.1 via eth2."
    tables: {"FIB: next hops in use": {set: [[to r1 10.255.0.1/32, r4, "10.0.3.0 (eth1), 10.0.4.1 (eth2)"]]}}
    mark: {"the cap on each router": {r4: ok}, "FIB: next hops in use": {to r1 10.255.0.1/32: ok}}
  - caption: "r1 runs SR Linux, whose max-ecmp-paths starts at 1, so it installs only 10.0.1.1. The south path, 10.0.2.1, is found and then left unused."
    tables: {"FIB: next hops in use": {set: [[to r4 10.255.0.4/32, r1, "10.0.1.1 (e1-1) only"]]}}
    mark: {"the cap on each router": {r1: warn}, "FIB: next hops in use": {to r4 10.255.0.4/32: warn}}
  - caption: "Task 1 raises the cap to 2. No LSA changes anywhere; r1 reruns SPF once (full-spf-runs 7 to 8) and installs both next hops at metric 30."
    tables:
      "the cap on each router": {set: [[r1, SR Linux 25.10.1, "2 (max-ecmp-paths)"]]}
      "FIB: next hops in use": {set: [[to r4 10.255.0.4/32, r1, "10.0.1.1 (e1-1), 10.0.2.1 (e1-2)"]]}
    mark: {"the cap on each router": {r1: ok}, "FIB: next hops in use": {to r4 10.255.0.4/32: ok}}
  - caption: "Each flow still takes one path. 20 pings from r1 to 10.255.0.4 all left north on e1-1, and 20 to 10.255.104.4 all left south on e1-2."
    mark: {"FIB: next hops in use": {to r4 10.255.0.4/32: {next hops installed: info}}}
```

### What happened

Raising `max-ecmp-paths` from `1` to `2` caused zero LSA flooding and zero Link-State Database (LSDB) changes. That is because ECMP only changes how many equal-cost next hops `r1` installs locally.

We compared `show ip ospf database` on `r2` before and after both commits. Every LSA had the same sequence number and checksum; only the ages had grown. (`r1`'s Router-LSA stayed at `0x8000000a` in one run and `0x8000000d` in another. The value depends on how often `r1` re-originated since boot.)

On `r1` itself, the counter `new-lsas-originated` stayed the same (`2`). But `spf full-spf-runs` went up by exactly one (`7` to `8` in one run, `20` to `21` in another). SR Linux reran SPF on its own database to apply the new cap, and programmed both next hops into its FIB, matching FRR.

Step through two flows crossing the diamond before and after Task 1:

```show
title: "Symmetric ECMP forwarding across north (r2) and south (r3) paths"
text: "Two flows between r1 and r4, both paths at cost 30. Watch which half of the diamond each one takes as SR Linux's cap goes from 1 to 2."
simulate:
  - caption: "Before Task 1. r1 runs SR Linux at max-ecmp-paths 1, so only next hop 10.0.1.1 (e1-1, north via r2) is in its FIB. Flow A and flow B both go north, and the south path sits idle."
    send:
      - {path: [r1, r2, r4], label: "Flow A (north, cost 30)", color: "#e8590c"}
      - {path: [r1, r2, r4], label: "Flow B (north, cost 30)", color: "#e8590c", at: 0.4}
  - caption: "r4 runs FRR, which installs both equal-cost next hops on its own. Its replies are already split, A via r2 and B via r3, so before Task 1 traffic is lopsided: one direction uses both halves, the other only one."
    send:
      - {path: [r4, r2, r1], label: "Reply A (cost 30)", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "Reply B (cost 30)", color: "#c2255c", at: 0.4}
  - caption: "After Task 1, r1 installs both next hops, 10.0.1.1 on e1-1 and 10.0.2.1 on e1-2. It hashes each flow's header fields (addresses, and ports where the hash includes them) to pick one: flow A goes north, flow B south. All of one flow's packets stay on its path, so they arrive in order."
    send:
      - {path: [r1, r2, r4], label: "Flow A (north, cost 30)", color: "#e8590c"}
      - {path: [r1, r3, r4], label: "Flow B (south, cost 30)", color: "#e8590c", at: 0.4}
  - caption: "r4 keeps splitting its replies the same way. Nothing was flooded to make this happen: the LSDB is unchanged, and only r1's own FIB grew a second next hop. r4 hashes on its own, so in general a reply may use the other half from its request."
    send:
      - {path: [r4, r2, r1], label: "Reply A (cost 30)", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "Reply B (cost 30)", color: "#c2255c", at: 0.4}
```

> **Think about it:** On `r1`, `10.0.3.0/31` (the `r2–r4` link) is reached at cost `30` via `r2` **only**, even though `r4` also advertises `10.0.3.0/31` as a stub link! Check `cost(r1→r2) + 20` versus `cost(r1→r4) + 20` to see why.

```quiz
question: "Before Task 1, `r1`'s SPF had two equal-cost next hops for `10.255.0.4/32`. Why did it forward on only one?"
choices:
  - text: "The south path wasn't really equal; it cost more"
    why: "Both cost exactly 30 after the previous lab: 10 + 20 north, 15 + 15 south."
  - text: "SR Linux's `max-ecmp-paths 1` let only one next hop into the FIB"
    correct: true
    why: "Both paths are in the database at the same cost; how many next hops are installed for forwarding is a local cap, 1 by default on SR Linux."
  - text: "`r3` hadn't flooded its Router-LSA yet"
    why: "If r3's LSA were missing, SPF wouldn't have found the south path at all. It did, so the database was complete."
```

```quiz
question: "Why does `r1` hash each flow onto one path instead of alternating packets between north and south?"
choices:
  - text: "Alternating would overload one path"
    why: "Alternating would actually balance load evenly. The problem is order, not load."
  - text: "So packets of one TCP connection never overtake each other on paths of different delay"
    correct: true
    why: "Reordered packets look like loss to TCP, causing duplicate acknowledgments and slowdowns. Hashing the 5-tuple keeps each flow on one path."
  - text: "OSPF only allows one path per destination at a time"
    why: "OSPF happily installs several equal-cost paths; hashing decides which one each flow uses."
```

```quiz
question: "After you raised `max-ecmp-paths` on `r1`, what did `r2` and `r3` see change in their LSDBs?"
choices:
  - text: "A new Router-LSA from r1 with a higher sequence number"
    why: "r1's links and costs didn't change, so it had nothing new to describe. The cap is a local forwarding setting."
  - text: "Nothing"
    correct: true
    why: "ECMP only changes how many already-computed next hops r1 installs. No LSA is flooded and every LSDB stays the same."
  - text: "A Network-LSA for the new ECMP group"
    why: "Network-LSAs only describe transit broadcast and NBMA networks, originated by their DR (RFC 2328 §12.4.2). ECMP never creates LSAs."
```

## Summary

- When two paths tie on total cost, SPF keeps the next hops of both. How many of them reach the forwarding table is a
  local limit.
- FRR installs up to 64 equal paths by default, and SR Linux installs one.
- Raising the limit changes no LSA and floods nothing.
- A router hashes header fields to choose a next hop, so all packets of one flow take one path and arrive in order.
  Alternating packets between paths would reorder them, which TCP takes for loss.
- Which fields are hashed is a forwarding-plane setting, not an OSPF one. Linux uses only the source and destination
  address by default.
- Hashing balances flows, not bytes. The split is even only when there are many flows.
- You raised the limit to 2 on r1 and r3. r1 now installs both next hops toward r4 at metric 30. r3 has no tie, so
  nothing changed there.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Equal-Cost Multi-Path (ECMP) | Using several next hops whose paths have the same total cost | SPF parent tracking vs FIB programming |
| Forwarding Information Base (FIB) | The table the forwarding engine reads | SPF parent tracking vs FIB programming |
| Path limit | The local setting for how many equal next hops are installed | SPF parent tracking vs FIB programming |
| 5-tuple | Source and destination address, protocol, source port and destination port | Why routers hash per flow, not per packet |
| Per-flow hashing | Choosing the next hop from a hash of header fields, so that a flow stays on one path | Why routers hash per flow, not per packet |
| Hash policy | The Linux setting that decides which header fields are hashed | Why routers hash per flow, not per packet |
| Modulo-N | Hash mapping that moves almost every flow when a next hop is added or removed | Reading SR Linux and FRR multipath route output |
| Hash-threshold | Hash mapping by equal regions, which moves between 1/4 and 1/2 of the flows | Reading SR Linux and FRR multipath route output |
| Polarization | Routers in a chain that hash alike, so half the paths of the later ones sit idle | Reading SR Linux and FRR multipath route output |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-lsdb-spf-ecmp
```

## Security lens

- Asymmetric ECMP, or unexpected parallel paths, can split a flow across two paths. Then a stateful firewall or intrusion detection sensor on one leg sees only half of a TCP session, and drops it or misses malicious traffic.
- Notice it: `show network-instance default route-table ipv4-unicast prefix 10.255.0.4/32` (SR Linux) or `show ip route 10.255.0.1/32` (FRR) lists every active ECMP next hop.
- Stop it: place stateful security appliances behind a single choke point or synchronize session state across active/active nodes, and verify ECMP symmetry across all routers in the fabric.

## Further consideration

1. Why do modern routers hash per-flow (5-tuple) rather than round-robin per-packet across ECMP paths, and what happens to TCP if you switch to per-packet load balancing?
2. If you have 4 parallel links in a spine-leaf fabric and one link develops silent packet loss (a "gray failure"), how does ECMP affect troubleshooting compared to a single path?

## Background

**Equal paths in early OSPF.** OSPF has found equal paths since its early days: a 1991 report says working networks already had equal-cost, redundant paths ([RFC 1246 §6.4](https://www.rfc-editor.org/rfc/rfc1246.html#section-6.4)).

## Reference

- [RFC 2328 §16.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): equal-cost next hops added in step 2(d); [§16.8](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): no requirement to keep them all; §9: the Wait Timer
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): r4's next hops and `show zebra`, `ip route get` splits under hash policy 0 and 1, r1's hash options, LSDB sequence numbers before and after, SPF and LSA counters, ECMP route counts, and the ping counters per interface
- [FRR installation guide, `--enable-multipath`](https://docs.frrouting.org/en/stable-10.4/installation.html) and [FRR `alpine/APKBUILD.in`](https://github.com/FRRouting/frr/blob/stable/10.4/alpine/APKBUILD.in): ECMP width fixed at build time (16 by default, 64 in the container build)
- [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2) (TCP and reordering) and [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992.html): multipath issues, per-flow hashing, and (RFC 2992 §2.2, §3) the disruption of hash-threshold and modulo-N
- [Linux kernel ip-sysctl, `fib_multipath_hash_policy`](https://docs.kernel.org/networking/ip-sysctl.html): default Layer 3 hash for IPv4 multipath routes
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `max-ecmp-paths`
- [Nokia SR Linux 25.10 YANG, `srl_nokia-ospf.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): `max-ecmp-paths` default `1`
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): maximum-paths (1-64) limits equal-cost paths; the default is the compile-time MULTIPATH_NUM (64)
- J. Moy (editor), ["Experience with the OSPF Protocol"](https://www.rfc-editor.org/rfc/rfc1246.html), RFC 1246, July 1991: equal-cost paths in working networks (§6.4)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2328.html), RFC 2328, April 1998: no requirement to keep every equal-cost route (§16.8)
