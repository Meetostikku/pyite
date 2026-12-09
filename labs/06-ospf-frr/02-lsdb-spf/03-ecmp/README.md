# Equal-Cost Multi-Path (ECMP) and maximum-paths

## Scenario

In the last lab you aligned Open Shortest Path First (OSPF) costs across the Area 0 diamond so both north (`r1–r2–r4`) and south (`r1–r3–r4`) paths have exact cost **`30`**. `r4` installed both equal-cost next hops to `r1`, while `r1` installed only one. All four routers run FRRouting (FRR); the difference is one line that a cautious template put on `r1` and `r3`: `maximum-paths 1`. In this lab you raise it so every router load-balances across the diamond.

| Node | Platform | `maximum-paths` now | Target | Equal-Cost Next Hops |
|------|----------|---------------------|--------|----------------------|
| `r1` | FRR | `1` | `2` | `10.0.1.1` (`eth1`), `10.0.2.1` (`eth2`) → `r4` |
| `r3` | FRR | `1` | `2` | none: nothing ties from `r3` in this diamond |
| `r4` | FRR | default (`64`) | default | `10.0.3.0` (`eth1`), `10.0.4.1` (`eth2`) → `r1` |

## Concepts for this lab

In `ospf-lsdb-spf-spf-costs-frr` you aligned link costs so both north (`r1–r2–r4`) and south (`r1–r3–r4`) tie at cost `30`; for the full Dijkstra walkthrough, read `ospf-reading-lsas-lsdb-and-spf`. This lab explains how **Equal-Cost Multi-Path (ECMP)** moves from Shortest Path First (SPF) into the **Forwarding Information Base (FIB)**, how flow hashing protects Transmission Control Protocol (TCP), and why one `maximum-paths` line decides how many paths get used.

### SPF parent tracking vs FIB programming

Request for Comments (RFC) 2328 §16.1 requires SPF to record **every** equal-cost parent next hop when two paths tie on total cost. However, SPF only builds OSPF's internal Routing Information Base (RIB); how many of those parallel next hops are programmed into the router's **Forwarding Information Base (FIB)** is a local implementation limit:

- **FRR 10.4** installs up to `64` equal-cost OSPF next hops by default (`maximum-paths`, 1–64, under `router ospf`), so `r4` immediately forwarded across both `eth1` and `eth2`.
- **`maximum-paths 1`** (on `r1` and `r3` here) installs only one of the tied next hops (`10.0.1.1` on `r1`) and leaves the equal-cost south path (`10.0.2.1`) idle until you raise the cap. Some platforms ship with a single path as their default (Nokia SR Linux uses `max-ecmp-paths 1`), and operators set it on purpose when a stateful device such as a firewall must see both directions of every flow.

Step through where the second path goes missing on `r1` today:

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

Because ECMP only changes how many already-computed SPF next hops are installed locally, raising `maximum-paths` floods **zero** Link-State Advertisements (LSAs) and leaves the Link-State Database (LSDB) untouched.

```mermaid
flowchart LR
  LSDB["Synchronized LSDB"] --> SPF["Dijkstra SPF<br/>(2 equal-cost paths)"]
  SPF --> Gate["maximum-paths cap<br/>(r1, r3: 1 -> 2)"]
  Gate --> FIB["FIB 5-tuple hash<br/>(per-flow load balance)"]
```

### Why routers hash per flow, not per packet

Once two equal-cost next hops sit in the FIB, the forwarding engine must pick one for each packet. Sending packets round-robin (packet 1 north, packet 2 south) would look balanced, but if the south path is even 2 milliseconds slower, packets of a single TCP connection arrive out of order — triggering duplicate acknowledgments, false fast-retransmits, and a collapse in throughput.

Instead, routers hash the **5-tuple** — Source Internet Protocol (IP) address, Destination IP address, IP Protocol, Source Port, and Destination Port — into a bucket that maps to one next hop. For example, a web session from `10.1.1.1:50000 → 10.2.2.2:443` might hash to the north path and a second connection from source port `50001` to the south path; whichever it is, every packet of one connection gets the same answer. Every flow stays strictly in order, while aggregate traffic spreads across both paths.

Which fields go into the hash is a forwarding-plane setting, not an OSPF one. FRR hands the equal next hops to zebra, which installs them in the Linux kernel, and the kernel does the hashing. Its IPv4 default is **source and destination address only** (`net.ipv4.fib_multipath_hash_policy = 0`); policy `1` adds protocol and ports, the 5-tuple in the example above. So on these routers two TCP connections between the same pair of hosts take the same path unless the policy is changed, while connections from different hosts spread out.

We asked `r1`'s kernel with `ip route get` after Task 1 (`sysctl net.ipv4.fib_multipath_hash_policy` reads `0`). Both of `r4`'s loopbacks, `10.255.0.4` and `10.255.104.4`, from source `10.255.0.1`: `dev eth2` for both. Eight TCP connections to `10.255.0.4` port 443 from source ports `40001` to `40008`: all eight `eth2`, because under policy `0` the ports don't count. With the policy set to `1` for a moment, the same eight split 6 to `eth1` and 2 to `eth2`. Real traffic agreed: 20 pings to each loopback from `10.255.0.1` raised `eth2`'s transmit counter by 20 each time and left `eth1`'s where it was. So in this lab, the Tests panel's ping and anything else from `r1`'s loopback goes south; it takes other sources, or policy `1`, to see the north path used. A hash spreads traffic well only when there are many flows.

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

### Reading FRR multipath route output

In `show ip route 10.255.0.4/32` on `r1`, `Known via "ospf"` is the source protocol, `distance 110` is OSPF's administrative distance, `metric 30` is the SPF cost, and `best` means this route won the Routing Information Base (RIB) selection. Each line below it is one next hop: the leading **`*`** means it is installed in the FIB, followed by the next-hop address and `via <interface>`. Two `*` lines (`10.0.1.1, via eth1` and `10.0.2.1, via eth2`) mean ECMP is active.

FRR applies the `maximum-paths` cap only when `ospfd` sends a route to zebra (`ospf_zebra.c` stops adding next hops once it has `max_multipath` of them). Its own OSPF route table keeps the whole tie: before Task 1, `show ip ospf route` on `r1` lists `10.255.0.4/32 [30]` with two lines, `via 10.0.1.1, eth1` and `via 10.0.2.1, eth2`, while `show ip route` shows one. So `show ip ospf route` is where to spot a tie that the cap hides, and `show ip ospf` tells you the cap: `Maximum multiple paths(ECMP) supported 1`.

<details class="deeper"><summary>Going deeper: how the hash picks a path, and what breaks in production</summary>

**From hash to next hop.** The router computes a hash of the chosen header fields and maps it to one
of the N next hops. The naive mapping is *modulo-N*: `hash mod N`. Its weakness shows when a path
fails: N changes and (N-1)/N of all flows are remapped (RFC 2992 §3), including flows on the healthy
paths, which may reorder briefly. RFC 2992 analyses a widely used alternative, **hash-threshold**:
the hash space is cut into N equal regions, one per next hop. When one goes, the others grow and
shift to fill its space, which moves its flows plus a slice of the others': 3/10 of all flows when
the middle of five regions goes, and between 1/4 and 1/2 in general (RFC 2992 §2.2, §3). Newer hardware and Linux "resilient" next-hop groups go
further, with a fixed table of buckets so only the failed path's flows move.

**Polarization.** If every router in a chain uses the same hash function on the same fields, the
second router receives only flows that already hashed one way, and hashes them all the same way
again: half its paths sit idle. Vendors add a per-router seed to the hash to break this.

**Elephant flows.** Per-flow hashing balances *flows*, not bytes. One backup job of 8 Gbit/s on a
pair of 10 Gbit/s links leaves one link nearly full and the other light, whatever the cap says.

**Gray failures.** With several paths, a link that drops 1% of packets hurts only the flows hashed
onto it, so pings from one source may all succeed while a customer's application fails. Testing
every path means varying the hashed fields (for example the source port of a probe).

**The cap in OSPF terms.** RFC 2328 §16.1 adds every equal-cost next hop it finds, and §16.8 lets an
implementation "keep only a fixed number of routes"; the RFC says nothing about how to split traffic. `max-ecmp-paths` (SR Linux) and `maximum-paths` (FRR, capped by the
compile-time `MULTIPATH_NUM`: 64 in the official FRR container image these labs build on, 16 if FRR is
built without `--enable-multipath`) only limit how many of them are installed.

</details>

## Before you start

- `ospf-lsdb-spf-spf-costs-frr`: symmetric OSPF link costs and Dijkstra's SPF calculation.

## Equal-Cost Multi-Path (ECMP) and `maximum-paths`

**Predict.** When you raise `maximum-paths` from `1` to `2` on `r1` and `r3`, will `r1` flood any new Link-State Advertisements (LSAs) to `r2` and `r3`, or is ECMP purely a local forwarding decision?

**Task 1.** Enable ECMP (`maximum-paths 2`) on `r1` and `r3`:

```on:r1
configure terminal
router ospf
 maximum-paths 2
exit
end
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
configure terminal
router ospf
 maximum-paths 2
exit
end
```

Verify both next hops on `r1` and `r4`, and run **Ping r1 → r4 secondary loopback (10.255.104.4)** in the **Tests** panel:

```on:r1
show ip route 10.255.0.4/32
show ip route 10.255.104.4/32
```

```on:r4
show ip route 10.255.0.1/32
```

`r1` now installs **both** equal-cost next hops (`10.0.1.1` on `eth1` and `10.0.2.1` on `eth2`) at `metric 30`:

```text
Routing entry for 10.255.0.4/32
  Known via "ospf", distance 110, metric 30, best
  Last update 00:00:05 ago
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1
```

In `r1`'s Linux shell, `ip route show 10.255.0.4` shows the same pair as one kernel route with two `nexthop` lines (`nexthop via 10.0.1.1 dev eth1 weight 1`, `nexthop via 10.0.2.1 dev eth2 weight 1`); the kernel hashes each flow onto one of them. The `metric 20` on that route isn't the OSPF cost: zebra installs every route into the kernel with metric 20 (`ROUTE_INSTALLATION_METRIC` in `zebra/rt.h`).

`r4` had both next hops from the start, but not from the first second. Polling `show ip route 10.255.0.1/32` on `r4` every 3 seconds after the lab started: no route for 12 seconds, one next hop (`10.0.3.0`, north) from then on, and the second, `10.0.4.1`, about 47 seconds after the start. The south path crosses the `r3`–`r4` broadcast segment, and on a broadcast network a router waits before electing a Designated Router (DR); `show ip ospf interface eth2` on `r4` shows that `Wait 40s`, which is RouterDeadInterval (RFC 2328 §9).

### What happened

Raising `maximum-paths` from `1` to `2` caused zero LSA flooding and zero Link-State Database (LSDB) changes. `r1`'s SPF had already found both equal-cost parents, and its OSPF route table already listed both; raising the cap let `ospfd` hand both to zebra, which programmed them into the kernel FIB, matching `r4`.

We checked. `show ip ospf database` on `r2` before and after the commits: the same five LSAs with the same sequence numbers and checksums (`r1`'s Router-LSA `0x80000005`, `0x98e1`), only older. A capture on all of `r1`'s interfaces for seven seconds around the commit, Hellos filtered out, caught no OSPF packet at all. `show ip ospf` on `r1` did change: `SPF algorithm executed 9 times` became 10, and `Maximum multiple paths(ECMP) supported` went from 1 to 2. In FRR's source, setting `maximum-paths` withdraws `ospfd`'s routes from zebra and reruns SPF on the unchanged database to re-send them (`ospf_maxpath_set()` calls `ospf_restart_spf()` in `ospf_vty.c`).

```show
title: r1's south path
text: Live. Keep this card active and run the Tests panel ping to 10.255.104.4; from r1's loopback it hashes onto eth2, towards r3.
live:
  link: r1:eth2
  filter: icmp
  label: ICMP
  color: "#2b8a3e"
```

Step through two flows crossing the diamond before and after Task 1:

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

> **Think about it:** On `r1`, `10.0.3.0/31` (the `r2–r4` link) is reached at cost `30` via `r2` **only**, even though `r4` also advertises `10.0.3.0/31` as a stub link! Check `cost(r1→r2) + 20` versus `cost(r1→r4) + 20` to see why.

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
question: "After you raised `maximum-paths` on `r1`, what did `r2` and `r3` see change in their LSDBs?"
choices:
  - text: "A new Router-LSA from r1 with a higher sequence number"
    why: "r1's links and costs didn't change, so it had nothing new to describe. The cap is a local forwarding setting."
  - text: "Nothing"
    correct: true
    why: "ECMP only changes how many already-computed next hops r1 installs. No LSA is flooded and every LSDB stays the same."
  - text: "A Network-LSA for the new ECMP group"
    why: "Network-LSAs only describe broadcast LANs, originated by their DR. ECMP never creates LSAs."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-lsdb-spf-ecmp-frr
```

## Security lens

- Asymmetric ECMP or unexpected parallel paths can split a flow across two paths so a stateful firewall or intrusion detection sensor on one leg only sees half of a Transmission Control Protocol (TCP) session and drops or misses malicious traffic.
- Notice it: `show ip route 10.255.0.4/32` lists every active ECMP next hop (and `ip route show 10.255.0.4` in the shell shows the kernel's `nexthop` lines).
- Stop it: place stateful security appliances behind a single choke point or synchronize session state across active/active nodes, and verify ECMP symmetry across all routers in the fabric.

## Further consideration

1. Why do modern routers hash per-flow (5-tuple) rather than round-robin per-packet across ECMP paths, and what happens to TCP if you switch to per-packet load balancing?
2. If you have 4 parallel links in a spine-leaf fabric and one link develops silent packet loss (a "gray failure"), how does ECMP affect troubleshooting compared to a single path?

## Reference

- [FRR installation guide, `--enable-multipath`](https://docs.frrouting.org/en/latest/installation.html) and [FRR `alpine/APKBUILD.in`](https://github.com/FRRouting/frr/blob/stable/10.4/alpine/APKBUILD.in): ECMP width fixed at build time (16 by default, 64 in the container build)
- [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991) and [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992): multipath issues, per-flow hashing and the hash-threshold method
- [Linux kernel ip-sysctl, `fib_multipath_hash_policy`](https://docs.kernel.org/networking/ip-sysctl.html): default Layer 3 hash for IPv4 multipath routes
- [RFC 2328 §16.1](https://www.rfc-editor.org/rfc/rfc2328#section-16.1): Equal-cost parent tracking in Dijkstra's SPF; [§16.8](https://www.rfc-editor.org/rfc/rfc2328#section-16.8): an implementation may keep a fixed number of routes; §9: the Wait Timer
- [FRR 10.4 source, ospfd/ospf_zebra.c and ospf_vty.c](https://github.com/FRRouting/frr/tree/stable/10.4/ospfd): next hops cut at `max_multipath` when sent to zebra; `ospf_maxpath_set()` restarts SPF
- [FRR 10.4 source, zebra/rt.h](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt.h): `ROUTE_INSTALLATION_METRIC 20`
- Live output from this lab (FRR 10.4.1, Linux 6.8): `show ip ospf route` with both next hops at `maximum-paths 1`, `r4`'s next hops over the first minute, LSDB and SPF counters before and after, the capture, `ip route get` under hash policy 0 and 1, and the per-interface packet counters
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `maximum-paths` and FRR's default OSPF multipath behavior
