# ECMP hashing, elephant flows, and adaptive load balancing

A non-blocking leaf-spine fabric gives every leaf plenty of equal-cost paths up to the spines. Having four uplinks in the Forwarding Information Base (FIB), however, does not guarantee traffic spreads evenly across them. This lesson explains how switches actually pick an uplink for each packet, why Artificial Intelligence (AI) **elephant flows** defeat ordinary Equal-Cost Multi-Path (ECMP) hashing, and how modern AI fabrics use **flowlets**, **Dynamic Load Balancing (DLB)**, and **packet spraying** to fight back.

## Why switches hash per flow instead of round-robin

Suppose a leaf has four equal-cost uplinks to four spines. The simplest way to spread traffic would be **per-packet round-robin**: packet 1 to Spine 1, packet 2 to Spine 2, packet 3 to Spine 3, packet 4 to Spine 4. That would use every uplink at 100% capacity.

So why do routers almost never do it? Because two different spines never have the exact same queue depth at the same microsecond. If Spine 1 has a tiny queue and Spine 2 is empty, packet 2 arrives at the receiver *before* packet 1.

Both Transmission Control Protocol (TCP) and standard Remote Direct Memory Access (RDMA) over Converged Ethernet (RoCE) version 2 expect packets of one stream to arrive **in order**. Out-of-order TCP segments trigger duplicate acknowledgements and false fast retransmits, slashing the sender's rate. Standard RoCEv2 Network Interface Cards (NICs) are even stricter: an out-of-order packet looks like a dropped packet and triggers a **go-back-N** retransmission of everything in flight.

To keep every packet of one conversation on the same path, Request for Comments (RFC) 2991 specifies **per-flow hashing**. The switch feeds selected fields from each packet's header into a deterministic hash function and maps the result to one uplink. Because every packet of the same flow has the same header fields, every packet takes the same spine and arrives in order.

## Layer 3 hashing vs 5-tuple entropy

A hash function can only produce different answers if its inputs vary. That variety in the inputs is called **entropy**.

- **Layer 3 (L3) hashing** hashes only the source and destination Internet Protocol (IP) addresses. If Graphics Processing Unit (GPU) 1 (`192.168.1.10`) opens four parallel TCP connections to GPU 2 (`192.168.2.10`), all four connections have the exact same source and destination IP addresses. L3 hashing gives all four flows the exact same hash and pins 100% of them to one spine while the other three spines sit idle.
- **Layer 4 (5-tuple) hashing** adds the IP protocol number plus the source and destination TCP or User Datagram Protocol (UDP) ports: `(src IP, dst IP, protocol, src port, dst port)`. Because each parallel connection uses a different ephemeral source port, the 5-tuple changes per connection and the hash can place them on different spines.

```figure
type: header
title: The 5-tuple a Layer 4 ECMP hash reads, taken from the IPv4 and TCP or UDP headers
fields:
  - {name: Source IP Address, short: Src IP, bits: 32, about: "From the IPv4 header"}
  - {name: Destination IP Address, short: Dst IP, bits: 32, about: "From the IPv4 header"}
  - {name: Protocol, bits: 8, about: "From the IPv4 header: 6 TCP, 17 UDP"}
  - {name: Source Port, bits: 16, highlight: true, about: "Ephemeral and different for each connection: the entropy layer 3 hashing ignores"}
  - {name: Destination Port, bits: 16, about: "The service's port"}
```

```mermaid
flowchart TD
  P["4 parallel flows: gpu1 → gpu2"] --> H{"Hash inputs?"}
  H -->|"L3 only (src/dst IP)"| C["Zero port entropy:<br/>all 4 flows → Spine 1"]
  H -->|"L4 5-tuple (+ ports)"| S["Distinct src ports:<br/>flows spread across spines"]
```

In RoCEv2, every packet travels inside UDP with destination port **4791**. The source IP, destination IP, protocol (UDP = 17), and destination port (4791) are all fixed for a pair of GPUs. That leaves the **UDP source port** as the sole source of 5-tuple entropy! AI NICs therefore hash each RDMA Queue Pair (QP) — or even split one collective across multiple QPs — onto distinct UDP source ports so leaf switches have entropy to work with.

## The elephant-flow collision problem

In a web data center, a leaf switch carries tens of thousands of tiny, short-lived **mice flows**. By the law of large numbers, randomly hashing 10,000 flows across four uplinks puts roughly 2,500 on each link — near-perfect balance.

An AI training collective is the opposite: a handful of huge, long-lived **elephant flows**, each trying to saturate a 400-gigabit link. With small numbers of flows, random hashing runs straight into the **birthday paradox**.

**Worked example.** Suppose a leaf has *N* equal-cost spines and *N* elephant flows arrive with distinct 5-tuples. What is the probability that every single flow lands on its own spine with **zero collisions**?

- First flow: any of the *N* spines works (`N / N`).
- Second flow: must avoid the first (`(N − 1) / N`).
- All *N* flows distinct: `N! / N^N`.

| Spines (*N*) | Flows (*N*) | Zero-collision probability (`N! / N^N`) | Collision probability (`1 − N! / N^N`) |
|---|---|---|---|
| 2 | 2 | `2 / 4` = **50.0%** | 50.0% |
| 4 | 4 | `24 / 256` = **9.4%** | 90.6% |
| 8 | 8 | `40,320 / 16,777,216` = **0.24%** | 99.76% |

With four spines and four elephants, **over 90% of runs** suffer a collision: at least two elephants land on the same spine and split its bandwidth in half, while another spine carries nothing. With eight spines and eight elephants, a collision is virtually guaranteed (99.76%). Because static hashing never checks link load, those two colliding elephants stay stuck on the congested spine for the entire collective, stalling the whole cluster.

Static ECMP has a second ceiling too: **no single 5-tuple can ever exceed the speed of one uplink**, no matter how many idle spines exist.

## Hash polarization in multi-tier fabrics

Suppose you build a 3-tier Clos fabric (leaf → spine → super-spine) and every switch runs the exact same hash algorithm with the exact same **hash seed**.

1. At the leaf, all flows whose hash ends in `00` go to Spine 1; flows ending in `01` go to Spine 2.
2. When Spine 1 receives those flows, *every single one* already has a hash ending in `00`. If Spine 1 runs the exact same hash function to pick a super-spine, it sends 100% of them to Super-Spine 1 and **zero** to Super-Spine 2!

That phenomenon is **hash polarization** (analyzed in RFC 2992). Entire tiers of uplinks sit empty even though the routing tables list them all as active. Production switches defeat polarization by configuring a unique hardware **hash seed** (or rotating the hash polynomial) on every switch, so Spine 1's hash is statistically independent of Leaf 1's hash.

## Beyond static hashing: flowlets, DLB, and packet spraying

Because static 5-tuple hashing is blind to congestion, modern AI switch silicon adds three progressively more dynamic techniques:

1. **Flowlet switching:** Even a busy TCP or RDMA flow has tiny microsecond gaps between bursts (a **flowlet** is one burst of packets). If the idle gap between two packets is longer than the maximum latency difference (**path skew**) between the fastest and slowest spine, the switch can safely move the next burst to a different spine without any packet overtaking an earlier one.
2. **Dynamic Load Balancing (DLB):** Hardware Application-Specific Integrated Circuits (ASICs) track the real-time egress queue depth and link utilization of every uplink. When a flowlet gap occurs — or when a new flow starts — DLB picks the **least-loaded** spine instead of a blind hash. If an elephant flow sends completely back-to-back with no gaps, however, pure flowlet switching cannot move it until a pause appears.
3. **Packet spraying (adaptive routing):** Instead of keeping a flow on one spine, the switch sprays individual packets (or tiny cells) across *all* spines, picking the quietest link packet by packet. That breaks both the single-flow ceiling and the birthday-paradox collision trap, reaching near-100% fabric utilization. The catch is that packets arrive out of order, so packet spraying requires **out-of-order-tolerant NICs** (modern RDMA hardware with reorder buffers, or Ultra Ethernet transport) to reassemble them cleanly.

```mermaid
flowchart TD
  F["Packet arrives at leaf"] --> M{"Load-balancing mode?"}
  M -->|"Static 5-tuple"| S["Fixed hash → same spine<br/>in-order, collisions stick"]
  M -->|"Flowlet / DLB"| G{"Gap > path skew?"}
  G -->|no| K["Keep current spine"]
  G -->|yes| Q["Move to least-loaded spine"]
  M -->|"Packet spraying"| P["Pick quietest spine per packet<br/>NIC reorders at receiver"]
```

## What goes wrong and how you'd see it

- **L3-only hashing left enabled:** Parallel streams between the same pair of GPU IPs all hit a single spine uplink. Route-lookup probes with varying TCP source ports all return the exact same `via` nexthop, and one spine uplink counter climbs while the others stay at zero.
- **Missing multipath-relax across spine Autonomous System Numbers (ASNs):** All spine Border Gateway Protocol (BGP) sessions are Established, yet the FIB installs only the spines sharing the lowest-tie-break Autonomous System (AS) path. Half the spines carry zero traffic regardless of hash entropy.
- **Hash polarization:** In a 3-tier fabric, leaf uplinks look balanced, yet super-spine uplinks show stark all-or-nothing counter skew because two tiers share the same hash seed.

## Check your understanding

1. Why do switches avoid naive per-packet round-robin load balancing for standard TCP and RoCEv2 traffic?

   <details class="deeper"><summary>Answer</summary>

   Different spine paths have slightly different queuing delays, so round-robin delivers packets out of order. TCP mistakes reordering for loss (triggering duplicate ACKs and congestion backoff), and standard RoCEv2 triggers expensive go-back-N retransmissions.

   </details>

2. Two GPU servers run four parallel RoCEv2 flows between `192.168.1.10` and `192.168.2.10`. Which field in the 5-tuple actually provides entropy for leaf ECMP hashing?

   <details class="deeper"><summary>Answer</summary>

   The UDP source port. Source IP, destination IP, protocol (UDP = 17), and destination port (4791 for RoCEv2) are identical across all four flows.

   </details>

3. What is the probability that 4 elephant flows collide on at least one uplink when statically hashed across 4 spines?

   <details class="deeper"><summary>Answer</summary>

   About 90.6% (`1 − 4! / 4^4 = 1 − 24/256 = 232/256`).

   </details>

4. When does flowlet switching fail to rebalance a colliding elephant flow, and how does packet spraying solve that?

   <details class="deeper"><summary>Answer</summary>

   Flowlet switching needs an inter-packet idle gap longer than the fabric's path latency skew. A completely continuous, back-to-back elephant flow has no gap, so it stays pinned. Packet spraying ignores gaps and spreads individual packets across all spines, relying on the receiving NIC to reorder them.

   </details>

## Where you'll see this

- `ai-ecmp-elephant-flows`: watch L3 hashing collapse parallel GPU flows onto one spine, enable 5-tuple hashing, unlock 4 spines with `multipath-relax`, and observe real elephant collisions.
- `ai-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
