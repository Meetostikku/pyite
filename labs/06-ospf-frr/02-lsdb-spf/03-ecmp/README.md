# Equal-Cost Multi-Path (ECMP) and maximum-paths

## Scenario

In the last lab you aligned Open Shortest Path First (OSPF) costs across the Area 0 diamond so both north (`r1–r2–r4`) and south (`r1–r3–r4`) paths have exact cost **`30`**. `r4` immediately installed both equal-cost next hops to `r1`, while `r1` installed only one. All four routers run FRRouting (FRR); the difference is one line that a cautious template put on `r1` and `r3`: `maximum-paths 1`. In this lab you raise it so every router load-balances across the diamond.

| Node | Platform | `maximum-paths` now | Target | Equal-Cost Next Hops |
|------|----------|---------------------|--------|----------------------|
| `r1` | FRR | `1` | `2` | `10.0.1.1` (`eth1`), `10.0.2.1` (`eth2`) → `r4` |
| `r3` | FRR | `1` | `2` | parallel paths when tied |
| `r4` | FRR | default (`64`) | default | `10.0.3.0` (`eth1`), `10.0.4.1` (`eth2`) → `r1` |

## Concepts for this lab

In `ospf-lsdb-spf-spf-costs-frr` you aligned link costs so both north (`r1–r2–r4`) and south (`r1–r3–r4`) tie at cost `30`; for the full Dijkstra walkthrough, read `ospf-reading-lsas-lsdb-and-spf`. This lab explains how **Equal-Cost Multi-Path (ECMP)** moves from Shortest Path First (SPF) into the **Forwarding Information Base (FIB)**, how flow hashing protects Transmission Control Protocol (TCP), and why one `maximum-paths` line decides how many paths get used.

### SPF parent tracking vs FIB programming

Request for Comments (RFC) 2328 §16.1 requires SPF to record **every** equal-cost parent next hop when two paths tie on total cost. However, SPF only builds OSPF's internal Routing Information Base (RIB); how many of those parallel next hops are programmed into the router's **Forwarding Information Base (FIB)** is a local implementation limit:

- **FRR 10.4** installs up to `64` equal-cost OSPF next hops by default (`maximum-paths`, 1–64, under `router ospf`), so `r4` immediately forwarded across both `eth1` and `eth2`.
- **`maximum-paths 1`** (on `r1` and `r3` here) keeps only one of the tied next hops (`10.0.1.1` on `r1`) and leaves the equal-cost south path (`10.0.2.1`) idle until you raise the cap. Some platforms ship with a single path as their default (Nokia SR Linux uses `max-ecmp-paths 1`), and operators set it on purpose when a stateful device such as a firewall must see both directions of every flow.

Because ECMP only changes how many already-computed SPF next hops are installed locally, raising `maximum-paths` floods **zero** Link-State Advertisements (LSAs) and leaves the Link-State Database (LSDB) untouched.

```mermaid
flowchart LR
  LSDB["Synchronized LSDB"] --> SPF["Dijkstra SPF<br/>(2 equal-cost paths)"]
  SPF --> Gate["maximum-paths cap<br/>(r1, r3: 1 -> 2)"]
  Gate --> FIB["FIB 5-tuple hash<br/>(per-flow load balance)"]
```

### Why routers hash per flow, not per packet

Once two equal-cost next hops sit in the FIB, the forwarding engine must pick one for each packet. Sending packets round-robin (packet 1 north, packet 2 south) would look balanced, but if the south path is even 2 milliseconds slower, packets of a single TCP connection arrive out of order — triggering duplicate acknowledgments, false fast-retransmits, and a collapse in throughput.

Instead, routers hash the **5-tuple** — Source Internet Protocol (IP) address, Destination IP address, IP Protocol, Source Port, and Destination Port — into a bucket that maps to one next hop. For example, a web session from `10.1.1.1:50000 → 10.2.2.2:443` always hashes to the north path, while a second connection from `10.1.1.1:50001 → 10.2.2.2:443` hashes to the south path. Every flow stays strictly in order, while aggregate traffic spreads across both paths.

### Reading FRR multipath route output

In `show ip route 10.255.0.4/32` on `r1`, `Known via "ospf"` is the source protocol, `distance 110` is OSPF's administrative distance, `metric 30` is the SPF cost, and `best` means this route won the Routing Information Base (RIB) selection. Each line below it is one next hop: the leading **`*`** means it is installed in the FIB, followed by the next-hop address and `via <interface>`. Two `*` lines (`10.0.1.1, via eth1` and `10.0.2.1, via eth2`) mean ECMP is active. FRR applies the `maximum-paths` cap while it builds its OSPF route table, so with `maximum-paths 1` even `show ip ospf route` lists a single `via` line for `10.255.0.4/32` (cost `30`, via `10.0.1.1` only): the cap hides the tie everywhere, which is why the hand calculation in the previous lab is the best way to spot it.

## Before you start

- `ospf-lsdb-spf-spf-costs-frr`: symmetric OSPF link costs and Dijkstra's SPF calculation.

## Equal-Cost Multi-Path (ECMP) and `maximum-paths`

```show
title: "Symmetric ECMP forwarding across north (r2) and south (r3) paths"
text: "After Task 1 raises maximum-paths to 2 on r1 and r3, both r1 and r4 load-balance equal-cost (cost 30) flows across both halves of the diamond."
simulate:
  - {path: [r1, r2, r4], label: "Flow A (north, cost 30)", at: 0, every: 3, color: "#e8590c"}
  - {path: [r1, r3, r4], label: "Flow B (south, cost 30)", at: 0.4, every: 3, color: "#e8590c"}
  - {path: [r4, r2, r1], label: "Reply A (cost 30)", at: 1.5, every: 3, color: "#c2255c"}
  - {path: [r4, r3, r1], label: "Reply B (cost 30)", at: 1.9, every: 3, color: "#c2255c"}
```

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

In `r1`'s Linux shell, `ip route show 10.255.0.4` shows the same pair as one kernel route with two `nexthop` lines; the kernel hashes each flow onto one of them.

### What happened

Raising `maximum-paths` from `1` to `2` caused zero LSA flooding and zero Link-State Database (LSDB) changes. `r1`'s SPF had already found both equal-cost parents in the previous lab; raising the cap simply let `ospfd` keep both next hops in its route table and hand them to zebra, which programmed them into the kernel FIB, matching `r4`.

> **Think about it:** On `r1`, `10.0.3.0/31` (the `r2–r4` link) is reached at cost `30` via `r2` **only**, even though `r4` also advertises `10.0.3.0/31` as a stub link! Check `cost(r1→r2) + 20` versus `cost(r1→r4) + 20` to see why.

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

- [RFC 2328 §16.1](https://www.rfc-editor.org/rfc/rfc2328#section-16.1): Equal-cost parent tracking in Dijkstra's SPF
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `maximum-paths` and FRR's default OSPF multipath behavior
