# ECMP and elephant flows

## Before you start

- `ai-cluster-fabrics`: leaf-spine topology, External Border Gateway Protocol (eBGP) underlays, and non-blocking uplink ratios.
- `ai-reading-ecmp-and-load-balancing`: birthday-paradox collision math, Remote Direct Memory Access (RDMA) over Converged Ethernet (RoCE) version 2 entropy, hash polarization, flowlets, Dynamic Load Balancing (DLB), and packet spraying.
- `ai-primer`: why Artificial Intelligence (AI) collectives generate a few huge, synchronized **elephant flows**.

## Scenario

Two Graphics Processing Unit (GPU) servers (`gpu1` and `gpu2`) sit on separate leaves (`leaf1` and `leaf2`) connected by four equal-cost spines (`spine1`–`spine4`). Each leaf-to-spine uplink is shaped to 10 megabits per second (Mbit/s), giving 40 Mbit/s of total fabric capacity between the two leaves.

Right now every eBGP session is up and `gpu1` can reach `gpu2`, yet running two 8 Mbit/s parallel transfers delivers only ~10 Mbit/s combined — barely a quarter of the fabric's capacity. Your job is to diagnose why the leaves are colliding flows onto one uplink, switch the leaves to 5-tuple hashing, widen Equal-Cost Multi-Path (ECMP) across all four spines, and examine what static hashing still cannot solve.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `spine1` | Spine 1 (Autonomous System (AS) 65100) | `10.255.0.101/32` | eth1 `10.0.1.1/31` → `leaf1`; eth2 `10.0.5.1/31` → `leaf2` |
| `spine2` | Spine 2 (AS 65100) | `10.255.0.102/32` | eth1 `10.0.2.1/31` → `leaf1`; eth2 `10.0.6.1/31` → `leaf2` |
| `spine3` | Spine 3 (AS 65101) | `10.255.0.103/32` | eth1 `10.0.3.1/31` → `leaf1`; eth2 `10.0.7.1/31` → `leaf2` |
| `spine4` | Spine 4 (AS 65101) | `10.255.0.104/32` | eth1 `10.0.4.1/31` → `leaf1`; eth2 `10.0.8.1/31` → `leaf2` |
| `leaf1` | Rail 0 leaf (AS 65001) | `10.255.0.1/32` | eth1–eth4 `10.0.1.0/31`–`10.0.4.0/31` → `spine1`–`spine4` (10 Mbit/s each); eth5 `192.168.1.1/24` → `gpu1` |
| `leaf2` | Rail 1 leaf (AS 65002) | `10.255.0.2/32` | eth1–eth4 `10.0.5.0/31`–`10.0.8.0/31` → `spine1`–`spine4` (10 Mbit/s each); eth5 `192.168.2.1/24` → `gpu2` |
| `gpu1` | GPU sender (host) | — | eth1 `192.168.1.10/24` → `leaf1` |
| `gpu2` | GPU receiver (host) | — | eth1 `192.168.2.10/24` → `leaf2` |

## Concepts for this lab

This section teaches every mechanism the tasks use so you can work through the lab even if you skipped the reading lessons. For deeper background, see `ai-reading-ecmp-and-load-balancing`.

**Per-flow hashing (Request for Comments (RFC) 2991) and Linux hash policies.** A router with several equal-cost uplinks does not spray packets round-robin across them, because different spines have slightly different queuing delays and packets of one Transmission Control Protocol (TCP) or Remote Direct Memory Access (RDMA) stream would arrive out of order. Out-of-order TCP segments trigger duplicate acknowledgements and false fast retransmits; out-of-order RDMA over Converged Ethernet (RoCE) version 2 packets trigger expensive go-back-N resends. Instead, RFC 2991 §2 hashes selected packet header fields so every packet of one flow takes the same uplink.

When a forwarded packet enters `leaf1` on `eth5`, the kernel looks up the destination prefix in the Forwarding Information Base (FIB), finds the Equal-Cost Multi-Path (ECMP) nexthop group, and computes a hash over the configured header fields. Linux maps that hash to an egress uplink using a hash-threshold algorithm (RFC 2992 §2) rather than simple modulo arithmetic, which limits how many flows move if a spine fails. The sysctl `net.ipv4.fib_multipath_hash_policy` controls which fields enter the hash:

| Policy | Fields hashed | Effect on parallel flows between `gpu1` and `gpu2` |
|---|---|---|
| `0` (Linux default) | Layer 3 only (source Internet Protocol (IP), destination IP) | Zero port entropy — every stream hashes to the exact same spine. |
| `1` | Layer 4 **5-tuple** (src/dst IP, protocol, src/dst Transmission Control Protocol (TCP) or User Datagram Protocol (UDP) port) | Different TCP/UDP source ports hash to different spines. |
| `2` | L3 outer, or inner L3 for encapsulated packets | Useful for IP-in-IP or Generic Routing Encapsulation (GRE) tunnels without L4 port visibility. |
| `3` | Custom bitmask in `fib_multipath_hash_fields` | Operator selects exact outer/inner fields (e.g., IP + ports + flow label). |

```figure
type: header
title: The 5-tuple a Layer 4 ECMP hash reads, taken from the IPv4 and TCP or UDP headers for one gpu1 to gpu2 stream
fields:
  - {name: Source IP Address, short: Src IP, bits: 32, value: "192.168.1.10", about: "From the IPv4 header"}
  - {name: Destination IP Address, short: Dst IP, bits: 32, value: "192.168.2.10", about: "From the IPv4 header"}
  - {name: Protocol, bits: 8, value: 6, about: "From the IPv4 header: 6 TCP, 17 UDP"}
  - {name: Source Port, bits: 16, value: 41001, highlight: true, about: "Ephemeral and different for each connection: the entropy layer 3 hashing ignores"}
  - {name: Destination Port, bits: 16, value: 5201, about: "The service's port"}
```

Consider a concrete example: `gpu1` (`192.168.1.10`) opens two parallel TCP streams to `gpu2` (`192.168.2.10`) on destination port `5201`, using ephemeral source ports `41001` and `41002`. Under policy `0`, both streams present the identical input `(192.168.1.10, 192.168.2.10)`, so `ip route get` prints the exact same `via 10.0.1.1 dev eth1` for every port. Under policy `1`, the differing source ports produce different hash digests, so `ip route get` can route port `41001` via `10.0.1.1` (`spine1`) and port `41002` via `10.0.2.1` (`spine2`). Notice the distinction between tables: `show ip route` lists the candidate ECMP nexthops installed in the FIB, while `ip route get` reveals which single nexthop the hash actually picks for a given flow.

**Entropy and the birthday-paradox collision trap.** A hash spreads traffic only as well as the variety in its inputs — its **entropy**. Web and enterprise networks carry thousands of short "mice" flows whose random hash placements average out smoothly across uplinks. Artificial Intelligence (AI) collective operations such as all-reduce and all-to-all behave the opposite way: they generate a handful of synchronized, multi-gigabit **elephant flows** that all end at a global barrier.

With *N* elephant flows hashed uniformly across *N* spines, the probability that every flow lands on its own spine with zero collisions is `N! / N^N`:

- 2 flows across 2 spines: `2 / 4` = **50.0%** collision-free.
- 4 flows across 4 spines: `24 / 256` = **9.4%** collision-free (over **90%** of runs collide!).
- 8 flows across 8 spines: `40,320 / 16,777,216` = **0.24%** collision-free.

In this lab's 10 megabits per second (Mbit/s) topology, if four 8 Mbit/s elephant flows run across four spines and two collide on `spine1`, those two streams share 10 Mbit/s (~5 Mbit/s each) while one spine carries zero traffic. Even though aggregate fabric throughput is 26 Mbit/s, the collective step stretches by `8 / 5 = 1.6×` because every GPU waits at the barrier for that slowest pair.

**BGP multipath across different spine ASNs (RFC 7938 §5.2.3).** Before Border Gateway Protocol (BGP) installs multiple paths into the FIB, its best-path algorithm requires candidate routes to tie on Local Preference, `AS_PATH` length, Origin, and Multi-Exit Discriminator (MED). By default, BGP *also* requires the exact same sequence of Autonomous System Numbers (ASNs) in `AS_PATH`. Here `spine1` and `spine2` belong to AS `65100`, while `spine3` and `spine4` belong to AS `65101`. Without relaxation, `show bgp ipv4 unicast` marks the AS `65101` routes `valid, external` without the `multipath` flag, so raising `maximum-paths 4` alone still installs only two nexthops. Enabling `bgp bestpath as-path multipath-relax` relaxes the check to equal `AS_PATH` length regardless of ASN, adding `multipath` to all four routes and installing all four `*` nexthops in `show ip route`.

**Hash polarization (RFC 2992), flowlets, DLB, and packet spraying.** In a multi-tier Clos fabric, if leaf and spine switches run the exact same hash function and seed on the same packet headers, the spine repeats the leaf's decision and leaves a subset of super-spine uplinks idle (**hash polarization**); switches break this correlation with unique per-switch hash seeds. To overcome static elephant collisions, modern AI switch silicon adds three dynamic techniques:

- **Flowlet switching:** the switch records the arrival time of each flow's last packet. If an idle gap exceeds the maximum latency skew between spines (tens of microseconds in a cluster), the previous burst has already drained, so the switch can safely re-hash the next burst (**flowlet**) onto a different spine without reordering packets.
- **Dynamic Load Balancing (DLB):** combines flowlet detection with real-time telemetry (egress queue depth and link utilization) so each new flowlet is steered onto the least-loaded spine rather than a random hash bucket.
- **Packet spraying:** spreads individual packets across all spines regardless of flow, reaching near-100% link utilization. Because packets arrive out of order, packet spraying requires an out-of-order-capable RDMA Network Interface Card (NIC) or transport (such as Ultra Ethernet Transport (UET)) to reassemble streams cleanly.

<details class="deeper"><summary>Going deeper: RoCEv2 entropy and UDP source ports</summary>

In RoCEv2, every packet travels inside User Datagram Protocol (UDP) with destination port `4791`. Because the destination port never varies, switches rely on the **UDP source port** for 5-tuple entropy. RDMA NICs either assign a different UDP source port to each Queue Pair (QP) or rotate the source port across sub-flows so switches can spread traffic across all spines.

</details>

## Part 1 — Layer 3 hashing vs 5-tuple entropy

### Why parallel GPU flows collide under default Linux hashing

Run **Two elephant flows, 8 Mbit/s each (6 s)** in **Tests**, then check **leaf1 spine uplink byte counters** (or run `ip route get` on `leaf1`):

```bash on:leaf1
sysctl net.ipv4.fib_multipath_hash_policy
for p in 41001 41002 41003 41004; do
  ip route get 192.168.2.10 from 192.168.1.10 iif eth5 ipproto tcp sport $p dport 5201
done
```

Before Task 1, `leaf1` prints:

```text
net.ipv4.fib_multipath_hash_policy = 0
192.168.2.10 from 192.168.1.10 via 10.0.1.1 dev eth1 
    cache iif eth5 
192.168.2.10 from 192.168.1.10 via 10.0.1.1 dev eth1 
    cache iif eth5 
192.168.2.10 from 192.168.1.10 via 10.0.1.1 dev eth1 
    cache iif eth5 
192.168.2.10 from 192.168.1.10 via 10.0.1.1 dev eth1 
    cache iif eth5 
```

Reading the fields:
- `192.168.2.10 from 192.168.1.10`: destination and source IP passed into the kernel's Forwarding Information Base (FIB) lookup.
- `via 10.0.1.1 dev eth1`: the exact next-hop spine (`spine1`) and egress uplink chosen by the hash.
- `iif eth5`: the ingress interface (`gpu1` faces `eth5`), telling the kernel to simulate a **forwarded** packet rather than a locally originated one.

Every single lookup returns the exact same `via 10.0.1.1`, even though all four TCP source ports differ. Because `net.ipv4.fib_multipath_hash_policy` is `0`, the Linux kernel ignores Layer 4 ports and hashes only `(192.168.1.10, 192.168.2.10)`. Both 8 Mbit/s elephant flows share a single 10 Mbit/s spine uplink (~5 Mbit/s each) while the other uplinks carry nothing.

```mermaid
flowchart TD
  P["Packet: 192.168.1.10 → 192.168.2.10"] --> H{"Hash policy?"}
  H -->|"0 (L3 only)"| L3["Hash(src IP, dst IP)<br/>same spine for every port"]
  H -->|"1 (L4 5-tuple)"| L4["Hash(src/dst IP, proto, sport, dport)<br/>different ports spread across spines"]
```

```show
title: L3 hashing vs 5-tuple hashing on leaf1
text: Simulated. Policy 0 pins both flows to spine1; policy 1 uses TCP ports to split them.
start:
  ports:
    leaf1:eth1: {text: "10 Mbit/s", tone: info}
    leaf1:eth2: {text: "10 Mbit/s", tone: info}
simulate:
  - caption: With policy 0 (L3 only), both 8 Mbit/s flows between gpu1 and gpu2 hash to spine1 and collide.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "flow 1 · port 41001", color: "#e8590c"}
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "flow 2 · port 41002", color: "#c92a2a", at: 0.2}
    ports:
      leaf1:eth1: {text: "congested", tone: bad}
      leaf1:eth2: {text: "idle", tone: muted}
  - caption: Switching to policy 1 adds source and destination ports to the hash.
    ports:
      leaf1:eth1: {text: "flow 1 · 8M", tone: ok}
      leaf1:eth2: {text: "flow 2 · 8M", tone: ok}
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "flow 1 → spine1", color: "#2b8a3e"}
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: "flow 2 → spine2", color: "#1c7ed6", at: 0.2}
```

**Predict:** Once you set `net.ipv4.fib_multipath_hash_policy=1` on `leaf1` and `leaf2`, which spines can those four `ip route get` lookups pick right now — all four (`spine1`–`spine4`), or only two? Check `show ip route 192.168.2.0/24` on `leaf1` before guessing.

**Task 1.** Enable Layer 4 (5-tuple) ECMP hashing on both `leaf1` and `leaf2`.

```bash on:leaf1
sysctl -w net.ipv4.fib_multipath_hash_policy=1
for p in 41001 41002 41003 41004; do
  ip route get 192.168.2.10 from 192.168.1.10 iif eth5 ipproto tcp sport $p dport 5201
done
```

```bash on:leaf2
sysctl -w net.ipv4.fib_multipath_hash_policy=1
```

```vendors
ios-xe:
  cmd: ip cef load-sharing algorithm include-ports source destination
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipswitch_cef/command/isw-cef-cr-book/isw-cef-cr-book_chapter_01.html
```

Re-run **Two elephant flows, 8 Mbit/s each (6 s)** in **Tests** and inspect **leaf1 spine uplink byte counters**.

### What happened

With `fib_multipath_hash_policy=1`, the kernel included `sport` and `dport` in the hash, so flows with different source ports stopped pinning to the same spine. Notice, however, that every lookup still returned only `10.0.1.1` (`spine1`) or `10.0.2.1` (`spine2`) — `spine3` and `spine4` received zero packets. Entropy only spreads traffic across nexthops that are actually installed in the Forwarding Information Base (FIB).

> **Think about it:** Why did we also change `fib_multipath_hash_policy=1` on `leaf2` when `gpu1` is the sender?

## Part 2 — Widening the ECMP group across all four spines

### Why two spines are missing from the FIB

Inspect `leaf1`'s BGP table and IP routing table for `192.168.2.0/24`:

```on:leaf1
show bgp ipv4 unicast 192.168.2.0/24
show ip route 192.168.2.0/24
```

```vendors
ios-xe:
  cmd: |
    show bgp ipv4 unicast 192.168.2.0/24
    show ip route 192.168.2.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route 192.168.2.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
eos:
  cmd: show ip route 192.168.2.0/24
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

Before Task 2, `show bgp ipv4 unicast 192.168.2.0/24` prints:

```text
BGP routing table entry for 192.168.2.0/24, version 2
Paths: (4 available, best #1, table default)
  65100 65002
    10.0.1.1 from 10.0.1.1 (10.255.0.101)
      Origin IGP, valid, external, multipath, best (Router ID)
  65100 65002
    10.0.2.1 from 10.0.2.1 (10.255.0.102)
      Origin IGP, valid, external, multipath
  65101 65002
    10.0.3.1 from 10.0.3.1 (10.255.0.103)
      Origin IGP, valid, external
  65101 65002
    10.0.4.1 from 10.0.4.1 (10.255.0.104)
      Origin IGP, valid, external
```

Look closely at the flags on each path: `10.0.1.1` and `10.0.2.1` (AS `65100`) carry **`multipath`**, while `10.0.3.1` and `10.0.4.1` (AS `65101`) are `valid, external` but **not** `multipath`. Two separate limits are holding back `spine3` and `spine4`:

1. `maximum-paths 2` caps the ECMP group at two nexthops.
2. `spine1` and `spine2` belong to AS `65100`, while `spine3` and `spine4` belong to AS `65101`. Standard BGP multipath requires identical `AS_PATH` contents unless `bgp bestpath as-path multipath-relax` is enabled (RFC 7938 §5.2.3).

With only two active spines, four 8 Mbit/s elephant flows are *guaranteed* to collide (four flows into two buckets). Widening the ECMP group to all four spines doubles total bisection capacity from 20 Mbit/s to 40 Mbit/s and reduces collision severity.

```show
title: Multipath-relax unlocks all four spines
text: Simulated. Without multipath-relax, AS 65101 spines stay out of the FIB even at maximum-paths 4.
start:
  ports:
    leaf1:eth3: {text: "AS65101 · unused", tone: warn}
    leaf1:eth4: {text: "AS65101 · unused", tone: warn}
simulate:
  - caption: leaf1 learns 192.168.2.0/24 via AS 65100 (spine1, spine2) and AS 65101 (spine3, spine4).
    send:
      - {from: spine1, to: leaf1, label: "AS 65100 65002", color: "#2b8a3e"}
      - {from: spine3, to: leaf1, label: "AS 65101 65002", color: "#e8590c"}
  - caption: Enabling multipath-relax and maximum-paths 4 installs all four spines in the FIB.
    ports:
      leaf1:eth3: {text: "ECMP active", tone: ok}
      leaf1:eth4: {text: "ECMP active", tone: ok}
    send:
      - {path: [gpu1, leaf1, spine3, leaf2, gpu2], label: "flow → spine3", color: "#1c7ed6"}
      - {path: [gpu1, leaf1, spine4, leaf2, gpu2], label: "flow → spine4", color: "#2b8a3e", at: 0.2}
```

**Predict:** If you only raised `maximum-paths 4` on `leaf1` *without* `bgp bestpath as-path multipath-relax`, how many active nexthops would `show ip route 192.168.2.0/24` show?

**Task 2.** On both `leaf1` and `leaf2`, enable `bgp bestpath as-path multipath-relax` and set `maximum-paths 4` under `address-family ipv4 unicast`.

```on:leaf1
configure terminal
router bgp 65001
 bgp bestpath as-path multipath-relax
 address-family ipv4 unicast
  maximum-paths 4
 exit-address-family
end
show ip route 192.168.2.0/24
```

```on:leaf2
configure terminal
router bgp 65002
 bgp bestpath as-path multipath-relax
 address-family ipv4 unicast
  maximum-paths 4
 exit-address-family
end
show ip route 192.168.1.0/24
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     bgp bestpath as-path multipath-relax
     address-family ipv4 unicast
      maximum-paths 4
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
eos:
  cmd: |
    router bgp 65001
     bgp bestpath as-path multipath-relax
     maximum-paths 4
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

`show ip route 192.168.2.0/24` on `leaf1` now shows all four spines active:

```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:08 ago
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1
  * 10.0.3.1, via eth3, weight 1
  * 10.0.4.1, via eth4, weight 1
```

Each `*` marks an active nexthop programmed into the Linux FIB, `distance 20` is FRRouting's default eBGP administrative distance, and `weight 1` confirms equal-cost load sharing across all four spines.

Verify that `ip route get` across twelve TCP source ports now hits at least three or four distinct spines:

```bash on:leaf1
for p in 41001 41002 41003 41004 41005 41006 41007 41008 41009 41010 41011 41012; do
  ip route get 192.168.2.10 from 192.168.1.10 iif eth5 ipproto tcp sport $p dport 5201
done | awk '{for(i=1;i<=NF;i++) if($i=="via") print $(i+1)}' | sort | uniq -c
```

A typical output looks like this (exact counts vary by kernel hash seed):

```text
      2 10.0.1.1
      3 10.0.2.1
      6 10.0.3.1
      1 10.0.4.1
```

### What happened

With both `multipath-relax` and `maximum-paths 4`, BGP accepted the equal-length `AS_PATH` routes from AS `65101` alongside AS `65100` and installed all four spines into the Linux FIB. Running twelve source ports through `ip route get` shows packets spreading across `10.0.1.1` through `10.0.4.1` — yet notice how uneven the split is (`6` ports on `spine3` vs `1` port on `spine4`!). That statistical skew is the core weakness of static hashing on small flow counts.

## Part 3 — What static ECMP still cannot fix: flowlets and DLB

### Watching elephant collisions and the single-flow ceiling

Even with 5-tuple hashing and all four spines active, static ECMP has two fundamental limits on an AI fabric:

1. **Single-flow ceiling.** Run **Single elephant flow, 12 Mbit/s (6 s)** in **Tests**. Although the fabric has 40 Mbit/s of spine capacity, one TCP flow gets at most ~10 Mbit/s because every packet shares the same 5-tuple and stays pinned to one spine.
2. **Elephant collisions.** Run **Four elephant flows, 8 Mbit/s each (6 s)** in **Tests** twice in a row and watch the per-stream receiver rates. Because four flows choose randomly among four spines, two flows frequently land on the same 10 Mbit/s uplink (~5 Mbit/s each) while another spine sits unused. In an all-reduce step, the entire cluster waits for that congested pair.

```mermaid
flowchart TD
  F["Elephant flow arrives"] --> S{"Static ECMP or DLB?"}
  S -->|"Static 5-tuple"| H["Fixed hash → one spine<br/>stays even if congested"]
  S -->|"Flowlet / DLB"| G{"Idle gap > path skew?"}
  G -->|no| K["Keep current spine<br/>(in-order)"]
  G -->|yes| Q["Pick least-loaded spine<br/>from live queue depth"]
```

```show
title: Flowlet switching and DLB avoiding a collision
text: Simulated. Linux cannot run hardware DLB; a DLB switch moves the next flowlet off a busy spine.
start:
  ports:
    leaf1:eth1: {text: "queue 85% · busy", tone: bad}
    leaf1:eth3: {text: "queue 5% · quiet", tone: ok}
simulate:
  - caption: Two elephant flows hash to spine1. Its uplink queue fills while spine3 sits nearly idle.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "flow 1", color: "#e8590c"}
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "flow 2", color: "#c92a2a", at: 0.2}
  - caption: Flow 2 pauses briefly between bursts (an inter-packet gap longer than the fabric latency skew).
    ports:
      leaf1:eth1: {text: "flowlet gap", tone: warn}
  - caption: DLB reads live port load and assigns flow 2's next flowlet to quiet spine3 without reordering packets.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "flow 1 → spine1", color: "#2b8a3e"}
      - {path: [gpu1, leaf1, spine3, leaf2, gpu2], label: "flow 2 → spine3", color: "#1c7ed6", at: 0.2}
    ports:
      leaf1:eth1: {text: "queue 40%", tone: ok}
      leaf1:eth3: {text: "queue 40%", tone: ok}
```

**Predict:** Look at the per-stream output of **Four elephant flows, 8 Mbit/s each (6 s)**. When two flows collide on one spine, what happens to the total throughput and to the slowest individual flow?

### What happened

The single 12 Mbit/s flow hit the 10 Mbit/s wall of one spine because static hashing never splits a single 5-tuple. In the 4-flow test, aggregate throughput jumped well above 10 Mbit/s — proving 4-way 5-tuple ECMP works — yet individual streams still varied whenever two random source ports hashed to the same uplink. That is why real AI fabrics combine **multi-pathing at the NIC** (splitting one collective across many source ports) with **flowlet/DLB or packet spraying** in switch silicon.

## Implementation notes

- **Linux default hash policy.** Linux defaults `net.ipv4.fib_multipath_hash_policy` to `0` (Layer 3 only), whereas most data center switch operating systems default to Layer 4 5-tuple hashing. On Linux-based routers (FRR, Cumulus, SONiC host kernel), you must explicitly set policy `1` (or `3` with a custom `fib_multipath_hash_fields` bitmask) to get L4 entropy.
- **No hardware DLB in Linux containers.** Standard Linux routing tables perform static hashing only; hardware DLB, flowlet tables, and adaptive routing live in switch Application-Specific Integrated Circuits (ASICs) such as Broadcom Tomahawk or Nvidia Spectrum-X.
- **Traffic shaping stand-in.** Each leaf uplink is shaped to 10 Mbit/s with `tc tbf` (with host Maximum Transmission Unit (MTU) set to 1,500 bytes so segments fit the shaper's token bucket cleanly) so elephant collisions become visible at safe lab traffic rates without starving the shared virtual machine.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ai-ecmp-elephant-flows
```

## Further consideration

1. Suppose a training job runs 8 parallel flows between two leaves across 8 equal-cost spines under static 5-tuple hashing. Why does doubling the number of flows per GPU (using 16 or 32 Queue Pairs with distinct UDP source ports) improve balance even without DLB?
2. Flowlet switching waits for an idle gap longer than the latency skew between paths before moving a flow. What happens to flowlet switching when an elephant flow transmits back-to-back packets with *no* idle gaps?
3. Packet spraying spreads every packet of a single flow across all spines, achieving near-100% link utilization. Why can standard TCP struggle with packet spraying, and what does an RDMA NIC need to support it cleanly?
4. In a 3-tier Clos fabric (leaf → spine → super-spine), how would you detect hash polarization using only interface counters?

## Reference

- [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991): Multipath issues in unicast next-hop selection and per-flow hashing (Part 1)
- [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992): Analysis of an Equal-Cost Multi-Path algorithm and hash threshold behaviour (Parts 1–2)
- [RFC 7938 §5.2.3](https://www.rfc-editor.org/rfc/rfc7938#section-5.2.3): BGP multipath relaxation across distinct spine ASNs (Part 2)
- [Linux Kernel IP Sysctl Documentation](https://www.kernel.org/doc/html/latest/networking/ip-sysctl.html): `fib_multipath_hash_policy` and `fib_multipath_hash_fields` (Part 1)
- [FRRouting BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `maximum-paths` and `bgp bestpath as-path multipath-relax` (Part 2)
- [Cisco IOS-XE CEF Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipswitch_cef/command/isw-cef-cr-book/isw-cef-cr-book_chapter_01.html): `ip cef load-sharing algorithm` (Part 1)
- [Cisco IOS-XE BGP Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html): `show bgp ipv4 unicast` (Part 2)
- [Juniper Junos Route Command Reference](https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html): `show route` (Part 2)
- [Arista EOS BGP User Manual](https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp): `maximum-paths` and `multipath-relax` (Part 2)
