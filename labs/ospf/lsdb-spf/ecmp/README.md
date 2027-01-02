<!-- only: srl -->
# Equal-Cost Multi-Path (ECMP) across SR Linux and FRR
<!-- /only -->
<!-- only: frr -->
# Equal-Cost Multi-Path (ECMP) and maximum-paths
<!-- /only -->

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: every router
holds the same map of the network and runs Shortest Path First (SPF) on it to find the cheapest path
to every destination. The first lab of this series, `ospf-lsdb-spf-lsa-flooding`, shows how that map
is built, and `ospf-adjacencies-hellos` tells OSPF's story.

**The problem: two paths, one used.** Sometimes two paths cost exactly the same. SPF finds both, but
whether the router actually sends traffic over both is a separate, local setting. Using both is
Equal-Cost Multi-Path (ECMP), which spreads the traffic over the paths that tie.

**Equal paths in early OSPF.** OSPF has found equal paths since its early days: a 1991 report says working networks already had equal-cost, redundant paths (Request for Comments (RFC) 1246, [§6.4](https://www.rfc-editor.org/rfc/rfc1246.html#section-6.4)).

**Where this lab fits.** This is the last of three labs in the Link-State Database (LSDB) and SPF
series. It keeps the diamond from `spf-costs`, where the north and south paths tie. After it,
`ospf-reading-areas-external-and-stubs` and the `ospf-multi-area-*` labs split the map into areas.

## Before you start

<!-- only: srl -->
- `ospf-lsdb-spf-spf-costs`: why both ends of a link need the same cost, and how to work out Dijkstra's Shortest Path First (SPF) calculation by hand, including what happens when two paths tie.
<!-- /only -->
<!-- only: frr -->
- `ospf-lsdb-spf-spf-costs-frr`: why both ends of a link need the same cost, and how to work out Dijkstra's Shortest Path First (SPF) calculation by hand, including what happens when two paths tie.
<!-- /only -->

## Scenario

<!-- only: srl -->
In the last lab you aligned Open Shortest Path First (OSPF) costs across the Area 0 diamond so both north (`r1–r2–r4`) and south (`r1–r3–r4`) paths have exact cost **`30`**. FRRouting (FRR) on `r4` immediately installed both equal-cost next hops to `r1`, while Nokia SR Linux on `r1` installed only one. In this lab you enable Equal-Cost Multi-Path (ECMP) on SR Linux so both vendors load-balance symmetrically across the diamond.
<!-- /only -->
<!-- only: frr -->
In the last lab you aligned Open Shortest Path First (OSPF) costs across the Area 0 diamond so both north (`r1–r2–r4`) and south (`r1–r3–r4`) paths have exact cost **`30`**. `r4` installed both equal-cost next hops to `r1`, while `r1` installed only one. All four routers run FRRouting (FRR); the difference is one line that a cautious template put on `r1` and `r3`: `maximum-paths 1`. In this lab you raise it so every router load-balances across the diamond.
<!-- /only -->

<!-- only: srl -->
| Node | Platform | Default ECMP | Target `max-ecmp-paths` | Equal-Cost Next Hops |
|------|----------|--------------|-------------------------|----------------------|
| `r1` | SR Linux | `1` | `2` | `10.0.1.1` (`e1-1.0`), `10.0.2.1` (`e1-2.0`) → `r4` |
| `r3` | SR Linux | `1` | `2` | none: no destination ties from `r3` in this diamond |
| `r4` | FRR | `64` | default (`64`) | `10.0.3.0` (`eth1`), `10.0.4.1` (`eth2`) → `r1` |
<!-- /only -->
<!-- only: frr -->
| Node | Platform | `maximum-paths` now | Target | Equal-Cost Next Hops |
|------|----------|---------------------|--------|----------------------|
| `r1` | FRR | `1` | `2` | `10.0.1.1` (`eth1`), `10.0.2.1` (`eth2`) → `r4` |
| `r3` | FRR | `1` | `2` | none: nothing ties from `r3` in this diamond |
| `r4` | FRR | default (`64`) | default | `10.0.3.0` (`eth1`), `10.0.4.1` (`eth2`) → `r1` |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
In `ospf-lsdb-spf-spf-costs` you aligned link costs so north (`r1–r2–r4`) and south (`r1–r3–r4`) tie at cost `30`. For the full Dijkstra walkthrough, read `ospf-reading-lsas-lsdb-and-spf`. This lab explains:
<!-- /only -->
<!-- only: frr -->
In `ospf-lsdb-spf-spf-costs-frr` you aligned link costs so north (`r1–r2–r4`) and south (`r1–r3–r4`) tie at cost `30`. For the full Dijkstra walkthrough, read `ospf-reading-lsas-lsdb-and-spf`. This lab explains:
<!-- /only -->

<!-- only: srl -->
- how **ECMP** paths get from Shortest Path First (SPF) into the **Forwarding Information Base (FIB)**;
<!-- /only -->
<!-- only: frr -->
- how **Equal-Cost Multi-Path (ECMP)** paths get from Shortest Path First (SPF) into the **Forwarding Information Base (FIB)**;
<!-- /only -->
- how hashing each flow onto one path protects Transmission Control Protocol (TCP) connections;
<!-- only: srl -->
- why SR Linux and FRR default differently.
<!-- /only -->
<!-- only: frr -->
- why one `maximum-paths` line decides how many paths get used.
<!-- /only -->

### SPF parent tracking vs FIB programming

The plain idea: SPF may find two equally cheap ways to a destination. Whether the router then *uses* both is a separate, local decision.

<!-- only: srl -->
In Request for Comments (RFC) 2328's SPF algorithm (§16.1, step 2(d)), a second path may reach a vertex at exactly the same total cost as the first. Then the new path's next hops "should be added" to the ones already recorded. So a tie doesn't pick a winner: it grows the set.
<!-- /only -->
<!-- only: frr -->
Request for Comments (RFC) 2328 §16.1 has SPF record **every** equal-cost parent next hop when two paths tie on total cost. But SPF only builds OSPF's internal Routing Information Base (RIB). How many of those parallel next hops go into the router's **FIB** is a local implementation limit:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
- **FRR 10.4** installs up to `64` equal-cost OSPF next hops by default (`maximum-paths`, 1–64, under `router ospf`), so `r4` immediately forwarded across both `eth1` and `eth2`.
- **`maximum-paths 1`** (on `r1` and `r3` here) installs only one of the tied next hops: `10.0.1.1` on `r1`. The equal-cost south path (`10.0.2.1`) sits idle until you raise the cap. Some platforms ship with a single path as their default (Nokia SR Linux uses `max-ecmp-paths 1`).
<!-- /only -->

Step through where the second path goes missing on `r1` today:

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```show
title: SPF finds two paths; the FIB keeps what the cap allows
text: SPF on both routers finds the same two equal-cost parents. r4 keeps both; r1, at maximum-paths 1, keeps one.
simplifies: Shows the state at the start of this lab; one packet per path stands in for a stream of flows.
tables:
  "Next hops, cost 30":
    columns: [router, SPF found, kept and installed]
    rows:
      - [r1, "10.0.1.1, 10.0.2.1", "-"]
      - [r4, "10.0.3.0, 10.0.4.1", "-"]
simulate:
  - caption: Both SPF runs find two equal-cost parents, because both north and south cost 30. That part is the same on both routers.
  - caption: r4 has the default maximum-paths (up to 64), so both go into its FIB and r4's flows towards r1 use both eth1 and eth2.
    send:
      - {path: [r4, r2, r1], label: "flow · eth1", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "flow · eth2", color: "#c2255c", at: 0.3}
    tables: {"Next hops, cost 30": {set: [[r4, "10.0.3.0, 10.0.4.1", "both"]]}}
  - caption: r1 has maximum-paths 1. ospfd's own route table still lists both, but it hands only 10.0.1.1 to zebra, so only that reaches the FIB. Every flow r1 sends towards r4 leaves on eth1, and eth2 carries none.
    send:
      - {path: [r1, r2, r4], label: "flow A · eth1", color: "#e8590c"}
      - {path: [r1, r2, r4], label: "flow B · eth1", color: "#e8590c", at: 0.4}
    ports: {r1:eth2: {text: idle, tone: muted}}
    tables: {"Next hops, cost 30": {set: [[r1, "10.0.1.1, 10.0.2.1", "10.0.1.1 only"]]}}
```
<!-- /only -->

The whole pipeline, from database to forwarding:

<!-- only: srl -->
```mermaid
flowchart LR
  LSDB["Synchronized LSDB"] --> SPF["Dijkstra SPF<br/>(2 equal-cost paths)"]
  SPF --> Gate["max-ecmp-paths cap<br/>(SR Linux: 1 -> 2)"]
  Gate --> FIB["FIB 5-tuple hash<br/>(per-flow load balance)"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  LSDB["Synchronized LSDB"] --> SPF["Dijkstra SPF<br/>(2 equal-cost paths)"]
  SPF --> Gate["maximum-paths cap<br/>(r1, r3: 1 -> 2)"]
  Gate --> FIB["FIB 5-tuple hash<br/>(per-flow load balance)"]
```
<!-- /only -->

**The RFC leaves the limit to the router.** RFC 2328 doesn't require a router to keep every equal path. An implementation may store a fixed number per destination, and the RFC says this doesn't affect its algorithms ([RFC 2328 §16.8](https://www.rfc-editor.org/rfc/rfc2328.html#section-16)). That is why two routers can run the same SPF and still install different numbers of next hops.

### Why routers hash per flow, not per packet

Once two equal-cost next hops sit in the FIB, the forwarding engine must pick one for each packet. Sending packets round-robin (packet 1 north, packet 2 south) would look balanced. But say the south path is just 2 milliseconds slower. Then packets of a single TCP connection arrive out of order. RFC 2991 says reordering makes TCP believe that loss has taken place, so it enters fast retransmit and retransmits packets unnecessarily, which can hurt throughput ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)).

Instead, routers hash the **5-tuple** into a bucket that maps to one next hop. The 5-tuple is the source Internet Protocol (IP) address, destination IP address, IP protocol, source port and destination port. A web session from `10.1.1.1:50000` to `10.2.2.2:443` might hash to the north path, and a second connection from source port `50001` to the south path. Whichever it is, every packet of one connection gets the same answer. So every flow stays in order, while traffic as a whole spreads across both paths.

<!-- only: srl -->
Which fields go into the hash is a forwarding-plane setting, and the defaults differ. On `r4`, the Linux kernel does the forwarding for FRR. By default it hashes IPv4 on **source and destination address only**: `sysctl net.ipv4.fib_multipath_hash_policy` on `r4` reads `0`. Policy `1` adds protocol and ports.
<!-- /only -->
<!-- only: frr -->
Which fields go into the hash is a forwarding-plane setting, not an OSPF one. FRR hands the equal next hops to zebra, which installs them in the Linux kernel. The kernel does the hashing. Its IPv4 default is **source and destination address only** (`net.ipv4.fib_multipath_hash_policy = 0`). Policy `1` adds protocol and ports, the 5-tuple in the example above. So on these routers, two TCP connections between the same pair of hosts take the same path unless the policy is changed. Connections from different hosts spread out.
<!-- /only -->

<!-- only: srl -->
You can ask the kernel which way it would send a packet with `ip route get`. We did, on `r4`:
<!-- /only -->
<!-- only: frr -->
We asked `r1`'s kernel with `ip route get` after Task 1 (`sysctl net.ipv4.fib_multipath_hash_policy` reads `0`), then sent real pings:
<!-- /only -->

<!-- only: srl -->
| `ip route get` test on `r4` | Hash policy | To `eth1` | To `eth2` |
<!-- /only -->
<!-- only: frr -->
| Test on `r1` | Hash policy | Via `eth1` | Via `eth2` |
<!-- /only -->
|---|---|---|---|
<!-- only: srl -->
| 16 made-up sources, `10.9.9.1` to `10.9.9.16`, as if arriving on `eth2` | `0` | 10 | 6 |
| 8 TCP connections from `r4`'s own loopback, source ports `40001` to `40008` | `0` | 0 | 8 |
| The same 8 connections, with the policy set to `1` for a moment (two runs) | `1` | 6, then 4 | 2, then 4 |
<!-- /only -->
<!-- only: frr -->
| `ip route get` to both of `r4`'s loopbacks, `10.255.0.4` and `10.255.104.4`, from source `10.255.0.1` | `0` | neither | both |
| `ip route get` for 8 TCP connections to `10.255.0.4` port 443, source ports `40001` to `40008` | `0` | 0 | 8 |
| The same 8 connections, with the policy set to `1` for a moment | `1` | 6 | 2 |
| 20 pings to each loopback from `10.255.0.1` (transmit counters) | `0` | no change | +20 each time |
<!-- /only -->

<!-- only: srl -->
Under policy `0` the ports don't count, so all eight connections took one path. Neither split is even: a hash spreads flows well only when there are many of them.

SR Linux hashes with its own options. `info from state system load-balancing` on `r1` shows the defaults. These are all `true`: source and destination address, protocol, source and destination port, virtual LAN (VLAN) tag and Multiprotocol Label Switching (MPLS) label stack. The IPv6 flow label is `false`, and `hash-seed` is `0`. OSPF has no say in any of this: it only hands the FIB a set of equal next hops.
<!-- /only -->
<!-- only: frr -->
Under policy `0` the ports don't count. So in this lab, the Tests panel's ping and anything else from `r1`'s loopback goes south. It takes other sources, or policy `1`, to see the north path used. A hash spreads traffic well only when there are many flows.
<!-- /only -->

Compare spraying packets with hashing flows:

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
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
  - caption: "Per-flow hashing instead: r1 hashes the 5-tuple (Linux needs hash policy 1 for that; see below). Source port 50000 with destination 10.2.2.2 port 443 always lands on the north bucket, so every packet of that connection takes the same path, in order."
    ports: {r4:eth2: null}
    send:
      - {path: [r1, r2, r4], label: "sport 50000 · pkt 1", color: "#e8590c"}
      - {path: [r1, r2, r4], label: "sport 50000 · pkt 2", color: "#e8590c", at: 0.3}
  - caption: A second connection with source port 50001 hashes to the south bucket. Each flow stays in order, and the two flows together spread across both paths.
    send:
      - {path: [r1, r3, r4], label: "sport 50001 · pkt 1", color: "#2b8a3e"}
      - {path: [r1, r3, r4], label: "sport 50001 · pkt 2", color: "#2b8a3e", at: 0.3}
```
<!-- /only -->

<!-- only: srl -->
### Reading SR Linux and FRR multipath route output
<!-- /only -->
<!-- only: frr -->
### Reading FRR multipath route output
<!-- /only -->

<!-- only: srl -->
In SR Linux `show network-instance default route-table ipv4-unicast prefix 10.255.0.4/32`:
<!-- /only -->
<!-- only: frr -->
In `show ip route 10.255.0.4/32` on `r1`:
<!-- /only -->

<!-- only: srl -->
- `ospfv2` is the protocol.
- `True` means the route is active in the FIB.
- `30` is the OSPF metric.
- `10` is SR Linux's OSPF route preference (`preference 10` in the OSPF instance state).
- The `Next-hop` column lists every active ECMP next hop, each followed by `(direct)`. The `Next-hop Interface` column lists their interfaces in the same order: `10.0.1.1` on `ethernet-1/1.0`, `10.0.2.1` on `ethernet-1/2.0`.
<!-- /only -->
<!-- only: frr -->
- `Known via "ospf"` is the source protocol.
- `distance 110` is OSPF's administrative distance.
- `metric 30` is the SPF cost.
- `best` means this route won the RIB selection.
- Each line below is one next hop: the next-hop address, then `via <interface>`. A leading **`*`** means it is installed in the FIB.
<!-- /only -->

<!-- only: srl -->
On FRR, `show ip route 10.255.0.1/32` marks each installed next hop with a leading `*`, as in `* 10.0.3.0, via eth1`.
<!-- /only -->
<!-- only: frr -->
Two `*` lines (`10.0.1.1, via eth1` and `10.0.2.1, via eth2`) mean ECMP is active.

FRR applies the `maximum-paths` cap only when `ospfd` sends a route to zebra (`ospf_zebra.c` stops adding next hops once it has `max_multipath` of them). Its own OSPF route table keeps the whole tie. Before Task 1, `show ip ospf route` on `r1` lists `10.255.0.4/32 [30]` with two lines, `via 10.0.1.1, eth1` and `via 10.0.2.1, eth2`; `show ip route` shows one. So `show ip ospf route` is where to spot a tie that the cap hides. `show ip ospf` tells you the cap: `Maximum multiple paths(ECMP) supported 1`.
<!-- /only -->

<details class="deeper"><summary>Going deeper: how the hash picks a path, and what breaks in production</summary>

**From hash to next hop.** The router computes a hash of the chosen header fields and maps it to one
of the N next hops. The naive mapping is *modulo-N*: `hash mod N`. Its weakness shows when a path
<!-- only: srl -->
fails: N changes, almost every flow is remapped, and even flows on the healthy paths move (and may
reorder briefly).
<!-- /only -->
<!-- only: frr -->
fails: N changes and (N-1)/N of all flows are remapped (RFC 2992 §3), including flows on the healthy
paths, which may reorder briefly.
<!-- /only -->

<!-- only: srl -->
RFC 2992 works out the numbers: modulo-N moves (N-1)/N of all flows when a next
hop is added or removed. Its alternative, **hash-threshold**, cuts the hash space into N equal
regions, one per next hop; when one goes, the others grow and shift to fill the space, which moves
between 1/4 and 1/2 of the flows depending on which region was removed.
<!-- /only -->
<!-- only: frr -->
RFC 2992 analyses a widely used alternative, **hash-threshold**:
the hash space is cut into N equal regions, one per next hop. When one goes, the others grow and
shift to fill its space, which moves its flows plus a slice of the others': 3/10 of all flows when
the middle of five regions goes, and between 1/4 and 1/2 in general (RFC 2992 §2.2, §3).
<!-- /only -->

<!-- only: srl -->
Newer hardware and Linux
"resilient" next-hop groups go further, with a fixed table of buckets so only the failed path's
flows move.
<!-- /only -->
<!-- only: frr -->
Newer hardware and Linux "resilient" next-hop groups go
further, with a fixed table of buckets so only the failed path's flows move.
<!-- /only -->

**Polarization.** If every router in a chain uses the same hash function on the same fields, the
second router receives only flows that already hashed one way, and hashes them all the same way
<!-- only: srl -->
again: half its paths sit idle. Vendors add a per-router seed to the hash to break this; on SR
Linux it is `system load-balancing hash-options hash-seed`, `0` on every router in this lab.
<!-- /only -->
<!-- only: frr -->
again: half its paths sit idle. Vendors add a per-router seed to the hash to break this.
<!-- /only -->

**Elephant flows.** Per-flow hashing balances *flows*, not bytes. One backup job of 8 Gbit/s on a
pair of 10 Gbit/s links leaves one link nearly full and the other light, whatever the cap says.

**Gray failures.** With several paths, a link that drops 1% of packets hurts only the flows hashed
onto it, so pings from one source may all succeed while a customer's application fails. Testing
every path means varying the hashed fields (for example the source port of a probe).

**The cap in OSPF terms.** RFC 2328 §16.1 adds every equal-cost next hop it finds, and §16.8 lets an
<!-- only: srl -->
implementation keep only a fixed number; the RFC says nothing about how to split traffic between them.
`max-ecmp-paths` (SR Linux) and `maximum-paths` (FRR, capped by the compile-time `MULTIPATH_NUM`,
reported as `ECMP Maximum` by `show zebra`: 64 in the FRR container image these labs build on, 16 if
FRR is built without `--enable-multipath`) limit how many of them are installed.
<!-- /only -->
<!-- only: frr -->
implementation "keep only a fixed number of routes"; the RFC says nothing about how to split traffic. `max-ecmp-paths` (SR Linux) and `maximum-paths` (FRR, capped by the
compile-time `MULTIPATH_NUM`: 64 in the official FRR container image these labs build on, 16 if FRR is
built without `--enable-multipath`) only limit how many of them are installed.
<!-- /only -->

</details>

<!-- only: srl -->
## Equal-Cost Multi-Path (ECMP) across SR Linux and FRR
<!-- /only -->
<!-- only: frr -->
## Equal-Cost Multi-Path (ECMP) and `maximum-paths`
<!-- /only -->

<!-- only: srl -->
**Predict.** When you raise `max-ecmp-paths` from `1` to `2` on `r1` and `r3`, will `r1` flood any new Link-State Advertisements (LSAs) to `r2` and `r3`, or is ECMP purely a local forwarding decision?
<!-- /only -->
<!-- only: frr -->
**Predict.** When you raise `maximum-paths` from `1` to `2` on `r1` and `r3`, will `r1` flood any new Link-State Advertisements (LSAs) to `r2` and `r3`, or is ECMP purely a local forwarding decision?
<!-- /only -->

<!-- only: srl -->
**Task 1.** Enable ECMP (`max-ecmp-paths 2`) on SR Linux routers `r1` and `r3`:
<!-- /only -->
<!-- only: frr -->
**Task 1.** Enable ECMP (`maximum-paths 2`) on `r1` and `r3`:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols ospf instance main max-ecmp-paths 2
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router ospf
 maximum-paths 2
exit
end
```
<!-- /only -->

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

<!-- only: srl -->
```on:r3
enter candidate
set / network-instance default protocols ospf instance main max-ecmp-paths 2
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
router ospf
 maximum-paths 2
exit
end
```
<!-- /only -->

Verify both next hops on `r1` and `r4`, and run **Ping r1 → r4 secondary loopback (10.255.104.4)** in the **Tests** panel:

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 10.255.0.4/32
show network-instance default route-table ipv4-unicast prefix 10.255.104.4/32
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 10.255.0.4/32
show ip route 10.255.104.4/32
```
<!-- /only -->

```on:r4
show ip route 10.255.0.1/32
```

<!-- only: srl -->
`r1` now installs **both** equal-cost next hops (`10.0.1.1` on `ethernet-1/1.0` and `10.0.2.1` on `ethernet-1/2.0`) at metric `30`. In the table, read the next hops down their own column; the interfaces are listed in theirs, in the same order:
<!-- /only -->
<!-- only: frr -->
`r1` now installs **both** equal-cost next hops (`10.0.1.1` on `eth1` and `10.0.2.1` on `eth2`) at `metric 30`:
<!-- /only -->

<!-- only: srl -->
```text
| 10.255.0.4/32  | 0 | ospfv2 | ospf_mgr | True | default | 30 | 10 | 10.0.1.1  | ethernet-1/1.0 |
|                |   |        |          |      |         |    |    | (direct)  | ethernet-1/2.0 |
|                |   |        |          |      |         |    |    | 10.0.2.1  |                |
|                |   |        |          |      |         |    |    | (direct)  |                |
```
<!-- /only -->
<!-- only: frr -->
```text
Routing entry for 10.255.0.4/32
  Known via "ospf", distance 110, metric 30, best
  Last update 00:00:05 ago
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1
```
<!-- /only -->

<!-- only: srl -->
The route table summary (`show network-instance default route-table ipv4-unicast summary`) counts them: `IPv4 prefixes with active ECMP routes: 2` on `r1`, for `10.255.0.4/32` and `10.255.104.4/32`. On `r3` it stays `0` even with the cap at `2`: from `r3` nothing ties. Its best way to `r2` costs 25 through `r1`, against 35 through `r4`.
<!-- /only -->
<!-- only: frr -->
In `r1`'s Linux shell, `ip route show 10.255.0.4` shows the same pair as one kernel route with two `nexthop` lines (`nexthop via 10.0.1.1 dev eth1 weight 1`, `nexthop via 10.0.2.1 dev eth2 weight 1`). The kernel hashes each flow onto one of them. The `metric 20` on that route isn't the OSPF cost: zebra installs every route into the kernel with metric 20 (`ROUTE_INSTALLATION_METRIC` in `zebra/rt.h`).
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
`r4` had both next hops from the start, but not from the first second. We polled `show ip route 10.255.0.1/32` on `r4` every 3 seconds after the lab started. There was no route for 12 seconds, then one next hop (`10.0.3.0`, north). The second, `10.0.4.1`, came about 47 seconds after the start. The south path crosses the `r3`–`r4` broadcast segment. On a broadcast network a router waits before electing a Designated Router (DR). `show ip ospf interface eth2` on `r4` shows that wait, `Wait 40s`, which is RouterDeadInterval (RFC 2328 §9).
<!-- /only -->

### What happened

<!-- only: srl -->
Raising `max-ecmp-paths` from `1` to `2` caused zero LSA flooding and zero Link-State Database (LSDB) changes. That is because ECMP only changes how many equal-cost next hops `r1` installs locally.
<!-- /only -->
<!-- only: frr -->
Raising `maximum-paths` from `1` to `2` caused zero LSA flooding and zero Link-State Database (LSDB) changes. That is because ECMP only changes how many already-computed SPF next hops are installed locally. `r1`'s SPF had already found both equal-cost parents, and its OSPF route table already listed both. Raising the cap let `ospfd` hand both to zebra, which programmed them into the kernel FIB, matching `r4`.
<!-- /only -->

<!-- only: srl -->
We compared `show ip ospf database` on `r2` before and after both commits. Every LSA had the same sequence number and checksum; only the ages had grown. (`r1`'s Router-LSA stayed at `0x8000000a` in one run and `0x8000000d` in another. The value depends on how often `r1` re-originated since boot.)
<!-- /only -->
<!-- only: frr -->
We checked. `show ip ospf database` on `r2` before and after the commits: the same five LSAs with the same sequence numbers and checksums (`r1`'s Router-LSA `0x80000005`, `0x98e1`), only older. A capture on all of `r1`'s interfaces for seven seconds around the commit, Hellos filtered out, caught no OSPF packet at all.
<!-- /only -->

<!-- only: srl -->
On `r1` itself, the counter `new-lsas-originated` stayed the same (`2`). But `spf full-spf-runs` went up by exactly one (`7` to `8` in one run, `20` to `21` in another). SR Linux reran SPF on its own database to apply the new cap, and programmed both next hops into its FIB, matching FRR.
<!-- /only -->
<!-- only: frr -->
`show ip ospf` on `r1` did change: `SPF algorithm executed 9 times` became 10, and `Maximum multiple paths(ECMP) supported` went from 1 to 2. In FRR's source, setting `maximum-paths` withdraws `ospfd`'s routes from zebra and reruns SPF on the unchanged database to re-send them (`ospf_maxpath_set()` calls `ospf_restart_spf()` in `ospf_vty.c`).

```show
title: r1's south path
text: Live. Keep this card active and run the Tests panel ping to 10.255.104.4; from r1's loopback it hashes onto eth2, towards r3.
live:
  link: r1:eth2
  filter: icmp
  label: ICMP
  color: "#2b8a3e"
```
<!-- /only -->

Step through two flows crossing the diamond before and after Task 1:

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```show
title: "Symmetric ECMP forwarding across north (r2) and south (r3) paths"
text: "Two flows between r1 and r4, both paths at cost 30. Watch which half of the diamond each one takes as r1's maximum-paths goes from 1 to 2."
simulate:
  - caption: "Before Task 1. r1 has maximum-paths 1, so only next hop 10.0.1.1 (eth1, north via r2) is in its FIB. Flow A and flow B both go north, and the south path sits idle."
    send:
      - {path: [r1, r2, r4], label: "Flow A (north, cost 30)", color: "#e8590c"}
      - {path: [r1, r2, r4], label: "Flow B (north, cost 30)", color: "#e8590c", at: 0.4}
  - caption: "r4 keeps FRR's default of up to 64 paths, so it installs both equal-cost next hops. Its replies are already split, A via r2 and B via r3, so before Task 1 traffic is lopsided: one direction uses both halves, the other only one."
    send:
      - {path: [r4, r2, r1], label: "Reply A (cost 30)", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "Reply B (cost 30)", color: "#c2255c", at: 0.4}
  - caption: "After Task 1, r1 installs both next hops, 10.0.1.1 on eth1 and 10.0.2.1 on eth2. It hashes each flow's header fields (addresses, and ports where the hash includes them) to pick one: flow A goes north, flow B south. All of one flow's packets stay on its path, so they arrive in order."
    send:
      - {path: [r1, r2, r4], label: "Flow A (north, cost 30)", color: "#e8590c"}
      - {path: [r1, r3, r4], label: "Flow B (south, cost 30)", color: "#e8590c", at: 0.4}
  - caption: "r4 keeps splitting its replies the same way. Nothing was flooded to make this happen: the LSDB is unchanged, and only r1's own FIB grew a second next hop. r4 hashes on its own, so in general a reply may use the other half from its request."
    send:
      - {path: [r4, r2, r1], label: "Reply A (cost 30)", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "Reply B (cost 30)", color: "#c2255c", at: 0.4}
```
<!-- /only -->

> **Think about it:** On `r1`, `10.0.3.0/31` (the `r2–r4` link) is reached at cost `30` via `r2` **only**, even though `r4` also advertises `10.0.3.0/31` as a stub link! Check `cost(r1→r2) + 20` versus `cost(r1→r4) + 20` to see why.

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Before Task 1, `r1`'s SPF had two equal-cost next hops for `10.255.0.4/32`. Why did it forward on only one?"
choices:
  - text: "The south path wasn't really equal; it cost more"
    why: "Both cost exactly 30 after the previous lab. SPF kept both next hops."
  - text: "`maximum-paths 1` on `r1` let only one next hop through"
    correct: true
    why: "SPF finds every equal-cost parent; how many next hops are kept and installed is a local cap, set to 1 on r1 here."
  - text: "`r3` hadn't flooded its Router-LSA yet"
    why: "If r3's LSA were missing, SPF wouldn't have found the south path at all. It did, so the database was complete."
```
<!-- /only -->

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

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After you raised `maximum-paths` on `r1`, what did `r2` and `r3` see change in their LSDBs?"
choices:
  - text: "A new Router-LSA from r1 with a higher sequence number"
    why: "r1's links and costs didn't change, so it had nothing new to describe. The cap is a local forwarding setting."
  - text: "Nothing"
    correct: true
    why: "ECMP only changes how many already-computed next hops r1 installs. No LSA is flooded and every LSDB stays the same."
  - text: "A Network-LSA for the new ECMP group"
    why: "Network-LSAs only describe transit broadcast and NBMA networks, originated by their DR (RFC 2328 §12.4.2). ECMP never creates LSAs."
```

## Explore: r1's SPF tree, step by step

So far you have seen only the result of `r1`'s SPF, in `show ip ospf route`. The viewer's **Routing** tab shows the calculation itself. It reads `r1`'s own LSDB: the Router-LSAs and Network-LSAs that `show ip ospf database` lists. It runs Dijkstra's algorithm on it in your browser, draws the tree on the map, and replays it one vertex at a time. Beside each router it puts `r1`'s real route to that router's loopback, so you can see whether the routing table agrees with the tree.

**What you will watch.** RFC 2328 §16.1 builds the tree from a **candidate list**. It starts with the root (`r1`) alone in the tree.

Each round it looks at the vertex just added. For every link in that vertex's LSA, it checks that the vertex at the other end lists a link **back**. A link only one side reports is skipped (step 2b). Reachable vertices go on the candidate list with their total cost. The cheapest candidate moves into the tree, and the rounds repeat until the list is empty. Two details matter in this diamond:

- The `r3–r4` link is a broadcast segment, so it appears as a **transit network** vertex, `net 10.0.4.0/30`, described by the Network-LSA its DR (`r3` in our runs) originates. A router's link into a network costs the interface cost (15 here); the network's links out to its routers cost **0** (RFC 2328 §2.1.2: "arcs leading from networks to routers always have cost 0"). So south to `r4` is 15 + 15 + 0 = 30, and north is 10 + 20 = 30.
- When a network and a router tie for cheapest, the network goes into the tree first, "in order to necessarily find all equal-cost paths" (RFC 2328 §16.1 step 3). If `r4` went in first, at 30 via `r2`, the path through the network would arrive after `r4` was finished.

Step through the five rounds the viewer replays, and then the lever you will pull:

```show
title: How r1's SPF reaches r4 twice, and what maximum-paths does to it
text: The rounds of RFC 2328 §16.1 on this lab's database, as the Routing tab replays them, then maximum-paths 1 on r1. The chips on r1 say which destinations use each next hop.
simplifies: Only the tree of routers and the transit network; stub networks such as the loopbacks are added after the tree is built and aren't shown. Nothing is sent on the wire.
tables:
  "r1's SPF tree":
    columns: [vertex, cost, next hop]
    rows:
      - [r1, "0", "—"]
  "Candidate List":
    columns: [vertex, cost, next hop]
    rows:
      - [r2, "10", r2]
      - [r3, "15", r3]
simulate:
  - caption: r1 puts itself in the tree at cost 0. Its Router-LSA lists links to r2 (cost 10) and r3 (cost 15), and each of them lists r1 back, so both go on the Candidate List.
  - caption: r2 is the cheapest candidate and moves into the tree at 10. Its link to r4 costs 20, so r4 goes on the list at 30, next hop r2.
    ports: {r1:eth1: {text: "r2", tone: ok}}
    tables: {"r1's SPF tree": {set: [[r2, "10", r2]]}, "Candidate List": {del: [r2], set: [[r4, "30", r2]]}}
  - caption: r3 moves in at 15. Its link into the r3–r4 segment costs 15, so the transit network goes on the list at 30, next hop r3. Now two candidates tie at 30.
    ports: {r1:eth2: {text: "r3", tone: ok}}
    tables: {"r1's SPF tree": {set: [[r3, "15", r3]]}, "Candidate List": {del: [r3], set: [[net 10.0.4.0/30, "30", r3]]}}
  - caption: At a tie the network goes first (RFC 2328 §16.1 step 3). Its link out to r4 costs 0, so r4 is also 30 through it. Same cost, new next hop, so r4 keeps both, r2 and r3. That's ECMP.
    tables: {"r1's SPF tree": {set: [[net 10.0.4.0/30, "30", r3]]}, "Candidate List": {del: [net 10.0.4.0/30], set: [[r4, "30", "r2, r3"]]}}
  - caption: r4 moves in at 30 with two next hops, and the list is empty. With maximum-paths 2, r1's routing table agrees, so the viewer marks r4's row with a ✓.
    ports: {r1:eth1: {text: "r2, r4", tone: ok}, r1:eth2: {text: "r3, r4", tone: ok}}
    tables: {"r1's SPF tree": {set: [[r4, "30", "r2, r3"]]}, "Candidate List": {del: [r4]}}
  - caption: Set maximum-paths 1 on r1. The database and the tree don't change at all, but ospfd now hands zebra only one next hop. The routing table has r4 at 30 via r2 only, so the viewer marks the row "differs".
    ports: {r1:eth2: {text: "r3 only", tone: warn}}
```

**Predict.** In step 6 you will pull the `r2–r4` cable. Will `r4`'s cost from `r1` change, and will its row still match `r1`'s routing table?

1. On the lab page, click **⛶ Open the viewer**, then pick its **Routing** tab and **SPF tree**. Leave **Rooted at** on `r1`; the label beside it says `area 0.0.0.0`. The map turns green along the tree, and each vertex gets a badge with its cost: `r2` 10, `r3` 15, `r4` 30. The transit network is drawn as a small diamond on the `r3–r4` link. The summary above the table should read `✓ 3 routes in r1's routing table match this tree.`

2. Read the table. In our runs it had five rows, in the order SPF reached them: `r1` 0, `r2` 10 via `r2`, `r3` 15 via `r3`, `◇ net 10.0.4.0/30` 30 via `r3`, and `r4` 30 via `r2, r3`. The last column, **r1's route for its loopback**, checks each router against `r1`'s real route to that router's loopback: `✓ 10.255.0.4/32` for `r4`. The ✓ means the routing table has the same cost (plus the loopback's own cost, 0 here) and the same next-hop routers as the tree. It compares routers, not interfaces.

3. Click **|◀** (back to the start) and then **▶** one round at a time. While you step, a second table, **Candidate List**, shows what is waiting and marks the cheapest candidate `← cheapest`. On the map, candidates are dashed and the cheapest one is drawn in orange.

   At step 4 of 5 the caption says that `r4 also costs 30: a transit network goes before a router at the same cost, so no equal-cost path is missed`, and that `r4` keeps both next hops. That is the moment the second path appears. Click **▶|** to return to the finished tree.

4. Now pull the lever. Lower the cap on `r1`:

   ```on:r1
   configure terminal
   router ospf
    maximum-paths 1
   exit
   end
   show ip route 10.255.0.4/32
   ```

   `show ip route` lists a single `*` next hop, `10.0.1.1, via eth1`, at `metric 30`. The viewer reads the database again every 4 s. The tree stays exactly the same, but `r4`'s last cell turns orange: `routing table: 10.255.0.4/32 30 via r2; SPF gives 30 via r2, r3`. The summary now ends `; 1 differs.`

5. Put the cap back. Task 1's check needs it:

   ```on:r1
   configure terminal
   router ospf
    maximum-paths 2
   exit
   end
   ```

   `r4`'s row goes back to `✓ 10.255.0.4/32` and the summary back to 3 matching routes.

6. Now change the database instead of the cap. Click the `r2–r4` link on the map and choose **✂ Pull this cable** (`r2 eth2 ⇄ r4 eth1`). The tab says `The database changed: the tree was computed again.` In our runs the new tree was there within 5 s. `r4` was still at 30, but via `r3` only, through the transit network. Its row was still `✓`, because `r1`'s routing table had dropped `r2` as well.

   Step through again: `r2` now adds nothing, because its only remaining link leads back to `r1`. Then click **Reconnect** in the cable's menu (or **Restore** on the **Faults** bar). Within 5 s of the restore, `r4` was back at 30 via `r2, r3`.

### What happened

The tab showed you two different kinds of change. Lowering `maximum-paths` changed nothing in the database, so the tree, which is computed only from the database, stayed exactly as it was, with two next hops for `r4`. The routing table changed, because FRR applies the cap only when `ospfd` passes the route to zebra (see the Concepts above).

That is why the check column exists: it is where a local decision taken *after* SPF becomes visible. FRR's documentation describes `maximum-paths` this way: it "control[s] the maximum number of equal cost paths to reach a specific destination", with a default of `MULTIPATH_NUM` (64). It says nothing about the LSDB, and our capture in Task 1 confirmed that nothing is flooded.

Pulling the cable was the opposite case. When an interface goes down, its router originates a new Router-LSA (RFC 2328 §12.4, event 2), so `r2` and `r4` each flooded one without the `r2–r4` link. The two-way check in RFC 2328 §16.1 step 2b would ignore a link that only one side still lists, so even a router that hears one side's update first never uses a half-withdrawn link. The tree lost the north branch, and the routing table followed it, so the two still agreed.

> **Think about it:** With the cable pulled, `r4` is still at cost 30. Which link costs would you change so that losing `r2–r4` made `r4` *more* expensive, and what would the tree look like then?

```quiz
question: "With `maximum-paths 1` on r1, the Routing tab still draws r4 with two next hops but marks its row \"differs\". Why?"
choices:
  - text: "The tree comes from the LSDB, which didn't change; the cap only limits what ospfd installs"
    correct: true
    why: "SPF still finds both equal-cost parents. maximum-paths is applied when ospfd hands the route to zebra, so only the routing table loses a next hop."
  - text: "The viewer hadn't refreshed yet"
    why: "It reads the database again every few seconds. The tree really is unchanged: no LSA changed."
  - text: "r1 flooded a new Router-LSA without the r3 link"
    why: "r1's links and costs are the same, so its Router-LSA is the same. The cap is local to r1."
```

```quiz
question: "At cost 30 both the transit network and r4 are on the Candidate List. Why does the network go into the tree first?"
choices:
  - text: "So that r4 can still pick up the equal-cost path through the network before it is finished"
    correct: true
    why: "RFC 2328 §16.1 step 3: at a tie, network vertices go before routers \"in order to necessarily find all equal-cost paths\"."
  - text: "Because networks always cost less than routers"
    why: "Both cost exactly 30 here. It's a tie-break rule, not a cost difference."
  - text: "Because r3 is the network's DR"
    why: "Which router is DR decides who originates the Network-LSA, not the order SPF adds vertices in."
```
<!-- /only -->

## Summary

- When two paths tie on total cost, SPF keeps the next hops of both. How many of them reach the forwarding table is a
  local limit.
<!-- only: srl -->
- FRR installs up to 64 equal paths by default, and SR Linux installs one.
<!-- /only -->
<!-- only: frr -->
- FRR installs up to 64 equal paths by default. A limit of 1 leaves the other paths unused.
<!-- /only -->
- Raising the limit changes no LSA and floods nothing.
- A router hashes header fields to choose a next hop, so all packets of one flow take one path and arrive in order.
  Alternating packets between paths would reorder them, which TCP takes for loss.
- Which fields are hashed is a forwarding-plane setting, not an OSPF one. Linux uses only the source and destination
  address by default.
- Hashing balances flows, not bytes. The split is even only when there are many flows.
- You raised the limit to 2 on r1 and r3. r1 now installs both next hops toward r4 at metric 30. r3 has no tie, so
  nothing changed there.
<!-- only: frr -->
- With the limit back at 1, r1's SPF tree still showed two next hops for r4 and its routing table only one.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Equal-Cost Multi-Path (ECMP) | Using several next hops whose paths have the same total cost | SPF parent tracking vs FIB programming |
| Forwarding Information Base (FIB) | The table the forwarding engine reads | SPF parent tracking vs FIB programming |
| Path limit | The local setting for how many equal next hops are installed | SPF parent tracking vs FIB programming |
| 5-tuple | Source and destination address, protocol, source port and destination port | Why routers hash per flow, not per packet |
| Per-flow hashing | Choosing the next hop from a hash of header fields, so that a flow stays on one path | Why routers hash per flow, not per packet |
| Hash policy | The Linux setting that decides which header fields are hashed | Why routers hash per flow, not per packet |
<!-- only: srl -->
| Modulo-N | Hash mapping that moves almost every flow when a next hop is added or removed | Reading SR Linux and FRR multipath route output |
| Hash-threshold | Hash mapping by equal regions, which moves between 1/4 and 1/2 of the flows | Reading SR Linux and FRR multipath route output |
| Polarization | Routers in a chain that hash alike, so half the paths of the later ones sit idle | Reading SR Linux and FRR multipath route output |
<!-- /only -->
<!-- only: frr -->
| Modulo-N | Hash mapping that moves almost every flow when a next hop is added or removed | Reading FRR multipath route output |
| Hash-threshold | Hash mapping by equal regions, which moves between 1/4 and 1/2 of the flows | Reading FRR multipath route output |
| Polarization | Routers in a chain that hash alike, so half the paths of the later ones sit idle | Reading FRR multipath route output |
| Candidate list | The vertices SPF can reach but has not yet added to the tree | Explore: r1's SPF tree, step by step |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-lsdb-spf-ecmp
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-lsdb-spf-ecmp-frr
```
<!-- /only -->

## Security lens

- Asymmetric ECMP, or unexpected parallel paths, can split a flow across two paths. Then a stateful firewall or intrusion detection sensor on one leg sees only half of a TCP session, and drops it or misses malicious traffic.
<!-- only: srl -->
- Notice it: `show network-instance default route-table ipv4-unicast prefix 10.255.0.4/32` (SR Linux) or `show ip route 10.255.0.1/32` (FRR) lists every active ECMP next hop.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show ip route 10.255.0.4/32` lists every active ECMP next hop (and `ip route show 10.255.0.4` in the shell shows the kernel's `nexthop` lines).
<!-- /only -->
- Stop it: place stateful security appliances behind a single choke point or synchronize session state across active/active nodes, and verify ECMP symmetry across all routers in the fabric.

## Further consideration

1. Why do modern routers hash per-flow (5-tuple) rather than round-robin per-packet across ECMP paths, and what happens to TCP if you switch to per-packet load balancing?
2. If you have 4 parallel links in a spine-leaf fabric and one link develops silent packet loss (a "gray failure"), how does ECMP affect troubleshooting compared to a single path?

## Reference

<!-- only: srl -->
- [RFC 2328 §16.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): equal-cost next hops added in step 2(d); [§16.8](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): no requirement to keep them all; §9: the Wait Timer
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): r4's next hops and `show zebra`, `ip route get` splits under hash policy 0 and 1, r1's hash options, LSDB sequence numbers before and after, SPF and LSA counters, ECMP route counts, and the ping counters per interface
<!-- /only -->
- [FRR installation guide, `--enable-multipath`](https://docs.frrouting.org/en/stable-10.4/installation.html) and [FRR `alpine/APKBUILD.in`](https://github.com/FRRouting/frr/blob/stable/10.4/alpine/APKBUILD.in): ECMP width fixed at build time (16 by default, 64 in the container build)
<!-- only: srl -->
- [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2) (TCP and reordering) and [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992.html): multipath issues, per-flow hashing, and (RFC 2992 §2.2, §3) the disruption of hash-threshold and modulo-N
<!-- /only -->
<!-- only: frr -->
- [Nokia SR Linux 25.10 YANG, srl_nokia-ospf.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): max-ecmp-paths default 1
- [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2) (TCP and reordering) and [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992.html): multipath issues, per-flow hashing and the hash-threshold method
<!-- /only -->
- [Linux kernel ip-sysctl, `fib_multipath_hash_policy`](https://docs.kernel.org/networking/ip-sysctl.html): default Layer 3 hash for IPv4 multipath routes
<!-- only: srl -->
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `max-ecmp-paths`
- [Nokia SR Linux 25.10 YANG, `srl_nokia-ospf.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): `max-ecmp-paths` default `1`
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): maximum-paths (1-64) limits equal-cost paths; the default is the compile-time MULTIPATH_NUM (64)
<!-- /only -->
<!-- only: frr -->
- [RFC 2328 §16.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): equal-cost parent tracking in Dijkstra's SPF, step 2b (the link back) and step 3 (networks before routers at a tie, Explore); [§16.8](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): an implementation may keep a fixed number of routes; §9: the Wait Timer
- [FRR 10.4 source, ospfd/ospf_zebra.c and ospf_vty.c](https://github.com/FRRouting/frr/tree/stable/10.4/ospfd): next hops cut at `max_multipath` when sent to zebra; `ospf_maxpath_set()` restarts SPF
- [FRR 10.4 source, zebra/rt.h](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt.h): `ROUTE_INSTALLATION_METRIC 20`
- Live output from this lab (FRR 10.4.1, Linux 6.8): `show ip ospf route` with both next hops at `maximum-paths 1`, `r4`'s next hops over the first minute, LSDB and SPF counters before and after, the capture, `ip route get` under hash policy 0 and 1, and the per-interface packet counters
- [FRRouting 10.4 OSPFv2 documentation, `maximum-paths (1-64)`](https://docs.frrouting.org/en/stable-10.4/ospfd.html#clicmd-ospfd-maximum-paths-1-64): the cap on equal-cost paths, default `MULTIPATH_NUM` (64), and FRR's default OSPF multipath behavior (Concepts, Explore)
- [RFC 2328 §2.1.2](https://www.rfc-editor.org/rfc/rfc2328.html#section-2): links from a network to its routers cost 0; [§12.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-12): a new Router-LSA when an interface changes state (Explore)
- Live output from the viewer's **Routing** tab on this lab: the tree, the check column with `maximum-paths` 2 and 1, and the tree with `r2–r4` pulled and restored (Explore)
<!-- /only -->
- J. Moy (editor), ["Experience with the OSPF Protocol"](https://www.rfc-editor.org/rfc/rfc1246.html), RFC 1246, July 1991: equal-cost paths in working networks (§6.4) (Introduction)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2328.html), RFC 2328, April 1998: no requirement to keep every equal-cost route (§16.8)
