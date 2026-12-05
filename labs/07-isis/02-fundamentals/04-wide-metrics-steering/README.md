# Wide metrics and symmetric path steering

## Scenario

All four routers now share a synchronized Level 2 Intermediate System to Intermediate System (IS-IS) Link-State Database (LSDB), and `r1` and `r4` can ping each other's loopbacks across both halves of the diamond. Because every transit link carries the default metric `10`, traffic can take either the north path (`r1–r2–r4`) or the south path (`r1–r3–r4`). In this lab you use wide metrics to steer `r1 ↔ r4` traffic symmetrically onto the south path.

| Node | Platform | Loopback | North / south transit link |
|------|----------|----------|----------------------------|
| `r1` | Nokia Service Router Linux (SR Linux) | `10.255.0.1/32` | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3 |
| `r2` | FRRouting (FRR) | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| `r3` | SR Linux | `10.255.0.3/32` | `e1-1` `10.0.2.1/31` → r1, `e1-2` `10.0.4.0/31` → r4 |
| `r4` | FRR | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3 |

## Concepts for this lab

In the previous lab (`isis-fundamentals-lsps-flooding-spf`, and reading lesson `isis-reading-framing-adjacencies-lsps`), every router converged on the same four Link State Protocol Data Units (LSPs) carrying Type-Length-Value (TLV) 22 neighbor links and TLV 135 prefixes. This lab focuses on **wide metrics** and **directional Shortest Path First (SPF) cost math**.

**Narrow vs wide metrics (RFC 5305).** Original IS-IS encoded neighbor links in TLV 2 and Internet Protocol (IP) prefixes in TLV 128/130 with a **6-bit** link metric (`1–63`) and a **10-bit** total path cap (`1023`). On a modern backbone mixing 1G, 10G, 100G, and 400G links, 63 steps cannot even express the speed ratio between the slowest and fastest links, and a 20-hop path hits the ceiling. **Request for Comments (RFC) 5305** replaced those limits with **wide metrics**: TLV 22 (*Extended IS Reachability*) carries a **24-bit** link metric (`0–16,777,215`), and TLV 135 (*Extended IP Reachability*) carries a **32-bit** prefix metric.

One wide-metric value has special meaning: setting a TLV 22 link metric to the maximum **`16,777,215` (`0xffffff`)** tells every router's SPF not to use that link for normal transit traffic (RFC 5305 §3), while keeping the adjacency alive for testing. Unlike Open Shortest Path First (OSPF) — which calculates a default cost from interface bandwidth — IS-IS assigns every transit interface a flat default metric of **`10`** on both SR Linux and FRR, so operators set link metrics deliberately to reflect latency, bandwidth, or traffic-engineering policy.

**Outbound-only cost and symmetric steering.** Each router advertises only its **outbound** cost in TLV 22; it never tells neighbors what cost to charge coming back. Dijkstra's SPF sums those outbound edges strictly in the direction packets travel:
- **Forward (`r1 → r4`):** `metric(r1→r2) + metric(r2→r4) + lo(r4)`.
- **Return (`r4 → r1`):** `metric(r4→r2) + metric(r2→r1) + system0(r1)`.

Consider what happens if you raise only `r1`'s side of `r1–r2` from `10` to `50` and forget `r2`. Forward traffic from `r1` sees north at `50 + 10 + 10 = 70` vs south at `10 + 10 + 10 = 30`, so `r1` sends packets south via `r3`. Return traffic from `r4` still sees north at `10 + 10 + 0 = 20` and south at `10 + 10 + 0 = 20`, so `r4` keeps sending half its packets north through `r2`. Asymmetric paths confuse troubleshooting and break stateful firewalls that expect both halves of a flow. Raising **both** ends triggers two LSP sequence-number increments (`r1.00-00` and `r2.00-00`), floods the new TLV 22 values across the domain, and causes every router to rerun SPF — visible in `show isis database detail` (new TLV 22 metric `50`) and `show ip route` (single best next hop over the south path).

```figure
type: header
title: "TLV 22 Extended IS Reachability (RFC 5305 §3), one neighbor entry"
fields:
  - {name: "Type", bits: 8, value: "22"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; the neighbor entry below can repeat"}
  - {name: "Neighbor System ID", bits: 48, about: "The router at the far end of the link"}
  - {name: "Pseudonode ID", bits: 8, about: "0 for a router, non-zero when the neighbor is a LAN pseudonode"}
  - {name: "Default Metric", bits: 24, highlight: true, about: "Cost of the link, outbound from the advertising router"}
  - {name: "Sub-TLVs Length", bits: 8, about: "Bytes of sub-TLVs that follow"}
  - {name: "Sub-TLVs", bytes: "0-244", about: "Optional extra attributes of this neighbor"}
```

```mermaid
flowchart LR
  r1["r1 (lo m0)"] <-->|"m50 both ends"| r2["r2 (lo m10)"]
  r2 <-->|"m10"| r4["r4 (lo m10)"]
  r1 <-->|"m10"| r3["r3 (lo m0)"]
  r3 <-->|"m10"| r4
```

## Before you start

- `isis-reading-framing-adjacencies-lsps`: wide metrics (RFC 5305) and Dijkstra's SPF over outbound edges.
- `isis-fundamentals-lsps-flooding-spf`: LSPs, TLV 22 and 135, and SPF.

## Steering traffic symmetrically onto the south path

```show
title: Symmetric traffic steered over the south path (r1–r3–r4)
text: After Task 1 raises r1–r2 to metric 50 on both ends, forward and return traffic both cross r3.
simulate:
  - {path: [r1, r3, r4], label: "ICMP echo (metric 30)", color: "#e8590c", every: 3}
  - {path: [r4, r3, r1], label: "echo reply (metric 20)", color: "#c2255c", every: 3, at: 1.4}
```

**Predict.** Before applying Task 1, predict what north vs south path costs `r1` and `r4` will compute once both ends of `r1–r2` are `50` — and which way `r2` itself will route to `10.255.0.1/32`.

**Task 1.** Raise the Level 2 IS-IS metric on `r1–r2` from `10` to `50` on **both** `r1` (`ethernet-1/1.0`) and `r2` (`eth1`), steering `r1 ↔ r4` traffic symmetrically onto the south path (`r1–r3–r4`):

```on:r1
enter candidate
set / network-instance default protocols isis instance core interface ethernet-1/1.0 level 2 metric 50
commit now
```

```on:r2
configure terminal
interface eth1
 isis metric 50
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1
     isis metric 50 level-2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/iri-cr-book/iri_i1.html
eos:
  cmd: |
    interface Ethernet1
     isis metric 50 level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Inspect the updated routes on `r1`, `r4`, and `r2`:

```on:r1
show network-instance default route-table ipv4-unicast prefix 10.255.0.4/32
```

```on:r4
show ip route 10.255.0.1/32
```

```on:r2
show ip route 10.255.0.1/32
```

```text
Routing entry for 10.255.0.1/32
  Known via "isis", distance 115, metric 20, best
  * 10.0.4.0, via eth2, weight 1
```

In FRR's `show ip route 10.255.0.1/32` on `r4`, `distance 115` is FRR's Administrative Distance (AD) for IS-IS, `metric 20` is `10 (r4→r3) + 10 (r3→r1) + 0 (r1 system0)`, `best` and `*` confirm this entry is installed in the Forwarding Information Base (FIB), and `10.0.4.0, via eth2` is `r3` on the south path.

From **Tests**, run **Traceroute r1 → r4 (loopback)** and **Traceroute r4 → r1 (loopback)** — both highlight `r1–r3–r4`. Start **Steady ping r1 → r4 (30 s)** and open **Flows** to watch Internet Control Message Protocol (ICMP) traffic follow the south path.

### What happened

Raising `r1–r2` to `50` on both ends caused `r1` and `r2` to increment their LSP sequence numbers and flood the new TLV 22 cost. North now costs `70` (`r1 → r4`) and `60` (`r4 → r1`), cleanly losing to south (`30` and `20`).

Now look at `r2`'s route to `10.255.0.1/32`: going directly across `eth1` costs `50`, while going the long way around `r2 → r4 → r3 → r1` costs `10 + 10 + 10 + 0 = 30`. SPF optimizes the whole graph globally, so `r2` now routes to its own neighbor around the back of the ring.

> **Think about it:** Suppose you need to take `r2` down for maintenance without losing Secure Shell (SSH) access to `r2`'s loopback. Why is the IS-IS **overload bit** cleaner than manually raising metrics on every interface of `r2`?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-fundamentals-wide-metrics-steering
```

## Security lens

- An attacker who gains control of one router or injects a spoofed LSP can advertise artificially low TLV 22 metrics to pull backbone traffic through a node they control for eavesdropping (man-in-the-middle).
- Asymmetric metric tampering on one end of a link can also steer one direction of a flow around a stateful firewall, breaking inspection or causing silent drops.
- Notice it: `show isis database detail` on FRR or `show network-instance default protocols isis database` on SR Linux shows unexpected TLV 22 metrics on transit links, and bidirectional traceroutes follow different paths.
- Stop it: protect LSPs with cryptographic authentication (RFC 5304) and audit IS-IS interface metrics with automated configuration checks.

## Further consideration

1. Setting the overload bit in a router's LSP tells peers not to transit it while keeping its loopback reachable. How does `overload on-boot` interact with Border Gateway Protocol (BGP) convergence to prevent transit blackholes after a reload?
2. Why does raising a link's metric on only one end create asymmetric routing in IS-IS, and when (if ever) is asymmetric Interior Gateway Protocol (IGP) routing acceptable in a production backbone?

## Reference

- [RFC 5305 §3–§4](https://www.rfc-editor.org/rfc/rfc5305#section-3): Wide metrics — Extended IS Reachability TLV 22 (24-bit link metric) and Extended IP Reachability TLV 135 (32-bit prefix metric)
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): Per-level interface metrics
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis metric` and `metric-style wide`
