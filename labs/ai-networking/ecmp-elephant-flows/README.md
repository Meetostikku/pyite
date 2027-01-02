# ECMP and elephant flows

## Introduction

**What this lab is about.** A leaf switch with several equal uplinks spreads traffic over them with
Equal-Cost Multi-Path (ECMP) routing: it hashes fields of each packet's header and sends every
packet of one flow up the same uplink. That keeps packets in order, and with many small flows it
spreads the load well. Artificial Intelligence (AI) training sends the opposite: a few huge,
long-lived **elephant flows**. This lab shows what a hash does with them, and how far better hash
inputs and a wider ECMP group can take you.

**A recap.** The module's first lesson, `ai-primer`, explains why a training job waits for its
slowest flow, and `ai-reading-ecmp-and-load-balancing` tells the history of per-flow hashing and of
the schemes that tried to beat it. In short: RFC 2991, a Request for Comments from November 2000,
wrote the hashing rules down. Its two authors, Dave Thaler and Christian Hopps, were open about the
price of hashing: it suits routers that carry many flows
([RFC 2991 §5](https://www.rfc-editor.org/rfc/rfc2991.html#section-5)). RFC 7424, which lists when
hashing balances well, is from January 2015
([RFC 7424 §3](https://www.rfc-editor.org/rfc/rfc7424.html#section-3)). Central scheduling came with
Hedera, a 2010 design from the University of California San Diego and Williams College
([Al-Fares et al., 2010](https://www.usenix.org/legacy/event/nsdi10/tech/full_papers/al-fares.pdf)),
and decisions in the switch with CONGA in 2014
([Alizadeh et al., 2014](https://people.csail.mit.edu/alizadeh/papers/conga-sigcomm14.pdf)).

**Where it's used today.** Meta's engineers described hashing on the Queue Pair, the Remote Direct Memory Access (RDMA) card's
equivalent of a connection, in their 2024 paper on Meta's training network
([Gangidi et al., 2024](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf)); a fold in the Concepts section explains why.

**Where this lab fits.** This is the module's second hands-on lab. It follows `ai-cluster-fabrics`,
which ended with a non-blocking fabric whose flows could still share an uplink, and the reading
`ai-reading-ecmp-and-load-balancing`. After it, the module turns from where flows go to what
happens when they fill a queue: `ai-reading-lossless-ethernet-ecn-dcqcn` and `ai-congestion-ecn`.

## Before you start

- `ai-cluster-fabrics`: leaf-spine topology, External Border Gateway Protocol (eBGP) underlays, and non-blocking uplink ratios.
- `ai-reading-ecmp-and-load-balancing`: birthday-paradox collision math, Remote Direct Memory Access (RDMA) over Converged Ethernet (RoCE) version 2 entropy, hash polarization, flowlets, Dynamic Load Balancing (DLB), and packet spraying.
- `ai-primer`: why Artificial Intelligence (AI) collectives generate a few huge, synchronized **elephant flows**.
- Border Gateway Protocol (BGP) basics: neighbors in different autonomous systems exchange routes, each route carries the list of systems it crossed, and a router compares the candidates step by step to find the best path.

## Scenario

Two Graphics Processing Unit (GPU) servers (`gpu1` and `gpu2`) sit on separate leaves (`leaf1` and `leaf2`). Four equal-cost spines (`spine1`–`spine4`) connect the leaves. Each leaf-to-spine uplink is shaped to 10 megabits per second (Mbit/s), so the fabric has 40 Mbit/s of total capacity between the two leaves.

Right now every eBGP session is up and `gpu1` can reach `gpu2`. Yet two parallel 8 Mbit/s transfers deliver only about 10 Mbit/s combined, barely a quarter of the fabric's capacity. Your job:

1. Find out why the leaves put both flows on one uplink.
2. Switch the leaves to 5-tuple hashing.
3. Widen Equal-Cost Multi-Path (ECMP) across all four spines.
4. See what static hashing still can't solve.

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

**Per-flow hashing and Linux hash policies.** A router with several equal-cost uplinks doesn't spray packets round-robin across them. Each spine has a slightly different queuing delay, so packets of one Transmission Control Protocol (TCP) or RDMA stream would arrive out of order. Both suffer:

- Out-of-order TCP segments trigger duplicate acknowledgments and false fast retransmits.
- Out-of-order RoCE version 2 packets trigger expensive go-back-N resends: everything from the missing packet onward is sent again.

Instead, the router hashes selected header fields, so every packet of one flow takes the same uplink. Request for Comments (RFC) 2991 §3 states the goal: packets of the same flow always use the same path.

The method has a price. A hash looks at *who* is talking, never at *how much* they say or how busy a link is. The RFC adds that common hash functions only spread evenly when they get many inputs, so the method suits routers that carry many flows ([RFC 2991 §5](https://www.rfc-editor.org/rfc/rfc2991.html#section-5)). This lab is what happens when that condition fails.

Follow one forwarded packet into `leaf1` on `eth5`:

1. The kernel looks up the destination prefix in the Forwarding Information Base (FIB) and finds the ECMP nexthop group.
2. It computes a hash over the configured header fields.
3. It maps that hash to one egress uplink.

For step 3, Linux uses the hash-threshold algorithm, not simple modulo arithmetic. It gives each next hop one continuous range of hash values (RFC 2992 §1; `nexthop_select_path_hthr()` in the kernel's `net/ipv4/nexthop.c`).

Hash-threshold limits how many flows move when a spine fails. RFC 2992 §2.2 puts the share between 1/4 and 1/2, against `(N − 1)/N` for modulo-N, which takes the remainder of the hash divided by the number of next hops (RFC 2991 §4). Why so wide a range? The slices lie side by side on a line, so losing the one at either end pushes every boundary the same way and moves the most flows. Losing one in the middle moves the fewest. The card below loses the last of four, the worst case.

The sysctl `net.ipv4.fib_multipath_hash_policy` controls which fields go into the hash:

| Policy | Fields hashed | Effect on parallel flows between `gpu1` and `gpu2` |
|---|---|---|
| `0` (Linux default) | Layer 3 only (source Internet Protocol (IP) address, destination IP address) | Zero port entropy: every stream hashes to the exact same spine. |
| `1` | Layer 4 **5-tuple** (source and destination IP, protocol, source and destination TCP or User Datagram Protocol (UDP) port) | Different TCP or UDP source ports can hash to different spines. |
| `2` | Layer 3 of the outer header, or of the inner header for encapsulated packets | Useful for IP-in-IP or Generic Routing Encapsulation (GRE) tunnels, where the Layer 4 ports aren't visible. |
| `3` | Custom bitmask in `fib_multipath_hash_fields` | The operator picks exact outer and inner fields (for example IP, ports and flow label). |

If the 5-tuple spreads better, why isn't it the default? The kernel documentation doesn't say. But ports have a weakness that addresses don't: they are not in every packet. When a large packet is cut into fragments, only the first fragment carries the ports, so one flow could be split over two paths. RFC 2991 §3 warns about exactly this.

Tunnels are the opposite problem. They hide many conversations behind one pair of outer addresses, which is what policies 2 and 3 are for. Every choice of fields is a guess about your traffic. In a GPU fabric you know your traffic, so you can choose well.

<details class="deeper"><summary>Going deeper: the custom field mask and the hash seed</summary>

Policy `3` reads its field list from `net.ipv4.fib_multipath_hash_fields`, a bitmask: `0x0001`
source address, `0x0002` destination address, `0x0004` IP protocol, `0x0010` source port, `0x0020`
destination port, and `0x0040` to `0x0800` the same fields of an inner, tunneled header. Its
default is `0x0007`, addresses and protocol. A 5-tuple equivalent to policy `1` is `0x0037`.

A second sysctl, `fib_multipath_hash_seed`, mixes a seed into the hash. Its default, `0`, means a
random seed chosen by the kernel, and the kernel documentation warns that the algorithm itself
isn't specified and may change between kernel versions. The sysctl first appears in the
documentation of kernel 6.11. Older kernels also use a random seed, but give you no way to set it.

The random seed belongs to the *running kernel*, and that has two consequences in this lab:

- The exact split of source ports over spines can change when the machine under the lab restarts, but
  not merely because you deploy the lab again.
- All the routers here are containers on one kernel, so they share one seed. Given the same packet and
  the same number of next hops, two of them in a row would make the *same* choice.

This fabric is only two tiers high, so the shared seed does no harm. In a
three-tier lab it would show up as hash polarization (see `ai-reading-ecmp-and-load-balancing`).
Separate physical routers each run their own kernel and draw their own seed.

</details>

```show
title: Hash-threshold moves fewer flows when a spine fails
text: Simulated. leaf1 splits the hash space into one contiguous range per next hop (RFC 2992).
tables:
  "leaf1: hash range → next hop":
    columns: [next hop, hash range]
    rows:
      - [spine1 (10.0.1.1), "0–24%"]
      - [spine2 (10.0.2.1), "25–49%"]
      - [spine3 (10.0.3.1), "50–74%"]
      - [spine4 (10.0.4.1), "75–99%"]
simulate:
  - caption: Each flow's hash falls in one range. Flow A hashes to 10% and uses spine1; flow B hashes to 60% and uses spine3.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "flow A · 10%", color: "#e8590c"}
      - {path: [gpu1, leaf1, spine3, leaf2, gpu2], label: "flow B · 60%", color: "#c2255c", at: 0.2}
  - caption: spine4 fails. The three survivors share the space in thirds, and only the boundaries slide. Flow A stays on spine1; flow B now falls in spine2's range and moves.
    links: {leaf1:eth4: down}
    tables: {"leaf1: hash range → next hop": {set: [[spine1 (10.0.1.1), "0–33%"], [spine2 (10.0.2.1), "34–66%"], [spine3 (10.0.3.1), "67–99%"]], del: [spine4 (10.0.4.1)]}}
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "flow A · 10%", color: "#e8590c"}
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: "flow B · 60%", color: "#c2255c", at: 0.2}
  - caption: About half the flows moved, including the quarter that had to leave spine4. Simple modulo arithmetic (hash mod 3 instead of mod 4) would have moved about three quarters, reordering packets in flight on each.
```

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

A concrete example: `gpu1` (`192.168.1.10`) opens two parallel TCP streams to `gpu2` (`192.168.2.10`) on destination port `5201`. They use ephemeral source ports `41001` and `41002`.

- Under policy `0`, both streams give the hash the identical input `(192.168.1.10, 192.168.2.10)`. So `ip route get` prints the same `via 10.0.1.1 dev eth1` for every port.
- Under policy `1`, the different source ports give different hash results. So `ip route get` can route port `41001` via `10.0.1.1` (`spine1`) and port `41002` via `10.0.2.1` (`spine2`).

Notice the two different views. `show ip route` lists the candidate ECMP next hops installed in the FIB. `ip route get` shows which single next hop the hash actually picks for one given flow.

**Entropy and the birthday-paradox collision trap.** A hash spreads traffic only as well as the variety in its inputs, its **entropy**. Web and enterprise networks carry thousands of short "mice" flows. Their random hash placements average out smoothly across uplinks. AI collective operations such as all-reduce and all-to-all behave the opposite way. They generate a handful of synchronized, multi-gigabit **elephant flows** that all end at a global barrier, a point every GPU must reach before any of them goes on.

RFC 7424 spells out when hashing balances well: many flows, each much smaller than a link, and none far larger than the others ([RFC 7424 §3](https://www.rfc-editor.org/rfc/rfc7424.html#section-3)). Nothing is wrong with the hash when it fails here. We are asking a method built on averages to work without a crowd.

With *N* elephant flows hashed uniformly across *N* spines, the probability that every flow lands on its own spine with zero collisions is `N! / N^N`:

- 2 flows across 2 spines: `2 / 4` = **50.0%** collision-free.
- 4 flows across 4 spines: `24 / 256` = **9.4%** collision-free (over **90%** of runs collide!).
- 8 flows across 8 spines: `40,320 / 16,777,216` = **0.24%** collision-free.

Now apply that to this lab's 10 Mbit/s uplinks. Say four 8 Mbit/s elephant flows run across four spines, and two collide on `spine1`. Those two streams share 10 Mbit/s, about 5 Mbit/s each, and one spine carries no traffic at all. Aggregate fabric throughput is still 26 Mbit/s. But every GPU waits at the barrier for that slowest pair, so the collective step stretches by `8 / 5 = 1.6×`.

**BGP multipath across different spine Autonomous System Numbers (ASNs).** Before Border Gateway Protocol (BGP) installs several paths into the FIB, the candidate routes must tie on every earlier step of the best-path comparison. Those steps include `AS_PATH` length, origin and Multi-Exit Discriminator (MED); only the final tie-breakers may differ.

By default, FRRouting (FRR) *also* requires eBGP paths to come from the same neighboring AS, the first ASN in the `AS_PATH`. (Its documentation of the knob states a stricter rule, that the entire path must match, but the 10.4 source compares only the neighbors' ASNs.) RFC 7938 §6.2 says this feature is sometimes known as "multipath relax".

In this lab, `spine1` and `spine2` belong to AS `65100`, while `spine3` and `spine4` belong to AS `65101`. Part 2 shows what that does to the ECMP group.

The default is cautious for a reason you can work out. On the Internet, two neighboring ASNs are two different organizations, and sharing traffic between them is a business decision. (That is our reasoning; the documentation doesn't explain itself.) Inside one fabric both spine ASNs are yours, so the caution only costs you links. RFC 7938 avoids the question by giving all top-tier switches one ASN. This lab uses two, so that you can see the fault that follows when someone does it differently.

**Hash polarization, flowlets, DLB, and packet spraying.** A fabric with more than two tiers of switches has another trap. Suppose leaf and spine switches run the exact same hash function and seed on the same packet headers. Then the spine repeats the leaf's decision and leaves some of its uplinks to the next tier, the super-spines, idle. That is **hash polarization**. Switches break the link between their decisions with a unique hash seed per switch.

Cisco's tech note on Cisco Express Forwarding (CEF) polarization describes its "universal" algorithm as adding a router-specific 32-bit value to the hash. Linux picks one random seed per running kernel by default, which separates real routers but not containers that share a kernel.

To get around static elephant collisions, researchers first tried the direct way: a central controller that sees every big flow and places it by hand. A design called Hedera did that ([Al-Fares et al., 2010](https://www.usenix.org/legacy/event/nsdi10/tech/full_papers/al-fares.pdf)). It sees everything, but it needs time to look and decide.

CONGA, a published Cisco design, puts the decision in the switches instead. Its authors argue that data center traffic is too bursty for a central scheduler, and note that Hedera's ran every 5 seconds ([Alizadeh et al., 2014 §2.2](https://people.csail.mit.edu/alizadeh/papers/conga-sigcomm14.pdf)).

Today's fabrics add three dynamic techniques. Each switch or network-card vendor implements them differently:

- **Flowlet switching:** the switch records when each flow's last packet arrived. Suppose the flow goes idle for longer than the biggest latency difference between the paths. Then the previous burst has already arrived, so the switch can safely re-hash the next burst (a **flowlet**) onto a different spine without reordering packets. CONGA's authors measured this. A 500-microsecond gap, which it calls quite large and of little reordering risk, still splits data center traffic into far smaller pieces.
- **Dynamic Load Balancing (DLB):** combines flowlet detection with real-time telemetry, egress queue depth and link utilization. Each new flowlet goes to the least-loaded spine rather than to a random hash bucket.
- **Packet spraying:** spreads individual packets across all spines regardless of flow, so that every link fills evenly on average. Packets then arrive out of order. So packet spraying needs a Network Interface Card (NIC) or transport that copes with out-of-order RDMA packets, such as Ultra Ethernet Transport (UET).

One trap is worth knowing before you trust "least loaded". A leaf sees its *own* uplinks, not what lies beyond the spine. If the link behind one spine is slow, TCP sends less that way, so the uplink toward it looks pleasantly empty and attracts still more traffic. CONGA's authors show a case where such a local scheme does worse than plain ECMP. That is why their design has the far leaf report back how congested each path really is.

<details class="deeper"><summary>Going deeper: RoCEv2 entropy and UDP source ports</summary>

In RoCEv2, every packet travels inside UDP with destination port `4791`. Because the destination port never varies, switches rely on the **UDP source port** for 5-tuple entropy. RDMA NICs either assign a different UDP source port to each Queue Pair (QP) or rotate the source port across sub-flows so switches can spread traffic across all spines.

More Queue Pairs mean more variety, so why not use hundreds? Meta's engineers, writing about their
own training fabric, give two answers. Queue Pairs use scarce resources on the NIC. And more of them did
not always help: in some corner cases different Queue Pairs carried the *same* UDP source port, so the
switches still saw one flow. Meta's cure was to have switches hash on the RDMA destination Queue Pair
number as well ([Gangidi et al., 2024](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf)). The lesson for any fabric: count the distinct flows a switch *sees*, not the ones you
asked for.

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
- `192.168.2.10 from 192.168.1.10`: the destination and source IP addresses passed into the kernel's FIB lookup.
- `via 10.0.1.1 dev eth1`: the next-hop spine (`spine1`) and egress uplink the hash chose.
- `iif eth5`: the ingress interface (`gpu1` faces `eth5`). It tells the kernel to simulate a **forwarded** packet rather than one `leaf1` sends itself.

Every lookup returns the same next hop, even though all four TCP source ports differ. In the run above it is `via 10.0.1.1`; yours may name `spine2` instead, as the hash depends on the kernel's hash seed. `net.ipv4.fib_multipath_hash_policy` is `0`, so the kernel ignores Layer 4 ports and hashes only `(192.168.1.10, 192.168.2.10)`. Both 8 Mbit/s elephant flows share a single 10 Mbit/s spine uplink, about 5 Mbit/s each, while the other uplinks carry nothing.

```mermaid
flowchart TD
  P["Packet: 192.168.1.10 → 192.168.2.10"] --> H{"Hash policy?"}
  H -->|"0 (Layer 3 only)"| L3["Hash(src IP, dst IP)<br/>same spine for every port"]
  H -->|"1 (Layer 4 5-tuple)"| L4["Hash(src/dst IP, proto, sport, dport)<br/>different ports spread across spines"]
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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipswitch/command/isw-cr-book/isw-i1.html
```

Re-run **Two elephant flows, 8 Mbit/s each (6 s)** in **Tests** and inspect **leaf1 spine uplink byte counters**.

### What happened

With `fib_multipath_hash_policy=1`, the kernel included `sport` and `dport` in the hash. Flows with different source ports stopped pinning to the same spine. Notice, though, that every lookup still returned only `10.0.1.1` (`spine1`) or `10.0.2.1` (`spine2`). `spine3` and `spine4` received zero packets. Entropy only spreads traffic across next hops that are actually installed in the FIB.

Two different things can therefore make an uplink idle, and they look the same on a byte counter. Either the hash never picks it, or it was never a candidate. Keep the two questions apart when you troubleshoot. The route table tells you who is in the group. A route lookup for one flow tells you who was picked.

Step through the same two flows under each hash policy:

```show
title: Layer 3 hashing vs 5-tuple hashing on leaf1
text: "Policy 0 pins both flows to one spine; policy 1 lets the TCP ports split them. Run Two elephant flows, 8 Mbit/s each (6 s) before and after Task 1 and watch leaf1's uplink to spine2: which flows cross it depends on the hash, so yours may differ."
live: {link: "leaf1:eth2", filter: "tcp port 5201", label: "elephant flow", color: "#1c7ed6"}
start:
  ports:
    leaf1:eth1: {text: "10 Mbit/s", tone: info}
    leaf1:eth2: {text: "10 Mbit/s", tone: info}
simulate:
  - caption: With policy 0 (Layer 3 only), both 8 Mbit/s flows between gpu1 and gpu2 hash to spine1 and collide.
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

> **Think about it:** Why did we also change `fib_multipath_hash_policy=1` on `leaf2` when `gpu1` is the sender?

```quiz
question: "With fib_multipath_hash_policy=0, four TCP streams from gpu1 to gpu2 use source ports 41001–41004. How many spines do they use?"
choices:
  - text: "One, because policy 0 hashes only the source and destination addresses"
    correct: true
    why: "All four streams share 192.168.1.10 and 192.168.2.10, so they share one hash."
  - text: "Four, one per source port"
    why: "That needs policy 1, which adds the ports to the hash."
  - text: "Two, because only two spines are in the FIB"
    why: "Two are installed, but with no port entropy all four streams pick the same one."
```

```quiz
question: "After Task 1, why did ip route get never return spine3 or spine4?"
choices:
  - text: "The hash can only choose among next hops installed in the FIB, and only spine1 and spine2 were installed"
    correct: true
    why: "Entropy spreads traffic over the ECMP group; it can't add members to it."
  - text: "spine3 and spine4 can't carry TCP"
    why: "They're ordinary routers; they simply aren't in leaf1's ECMP group yet."
  - text: "Policy 1 only hashes the source port, which has too little range"
    why: "Policy 1 hashes all five fields; the limit is the size of the group."
```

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 192.168.2.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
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

Look closely at the flags on each path. `10.0.1.1` and `10.0.2.1` (AS `65100`) carry **`multipath`**. `10.0.3.1` and `10.0.4.1` (AS `65101`) are `valid, external` but **not** `multipath`. Two separate limits hold back `spine3` and `spine4`:

1. `maximum-paths 2` caps the ECMP group at two next hops.
2. `spine1` and `spine2` belong to AS `65100`, while `spine3` and `spine4` belong to AS `65101`. FRR's multipath requires the same neighboring AS, the first number in the `AS_PATH`, unless `bgp bestpath as-path multipath-relax` is enabled.

With only two active spines, four 8 Mbit/s elephant flows are *guaranteed* to collide: four flows into two buckets. Widening the ECMP group to all four spines doubles the total capacity between the two leaves from 20 Mbit/s to 40 Mbit/s, and makes collisions less severe.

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
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-neighbor-0.html
eos:
  cmd: |
    router bgp 65001
     bgp bestpath as-path multipath-relax
     maximum-paths 4
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

`show ip route 192.168.2.0/24` on `leaf1` now shows all four spines active. BGP takes a moment to recompute, though. In our run, pasted as one block, the `show` at the end ran too early and still listed two next hops; half a second later it listed all four. Run it again if you see two:

```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:08 ago
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1
  * 10.0.3.1, via eth3, weight 1
  * 10.0.4.1, via eth4, weight 1
```

Each `*` marks an active next hop programmed into the Linux FIB. `distance 20` is FRRouting's default eBGP administrative distance. `weight 1` on every line confirms equal-cost load sharing across all four spines.

Verify that `ip route get` across twelve TCP source ports now hits three or four distinct spines:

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

Without relaxation, `show bgp ipv4 unicast` marks the AS `65101` routes `valid, external` without the `multipath` flag. So raising `maximum-paths 4` alone still installs only two next hops. Enabling `bgp bestpath as-path multipath-relax` relaxes the check to equal `AS_PATH` length, whatever the ASNs. That adds `multipath` to all four routes and installs all four `*` next hops in `show ip route`.

With both `multipath-relax` and `maximum-paths 4`, BGP accepted the equal-length `AS_PATH` routes from AS `65101` alongside AS `65100`. It installed all four spines into the Linux FIB. Running twelve source ports through `ip route get` shows packets spreading across `10.0.1.1` through `10.0.4.1`. Yet notice how uneven the split can be: `6` ports on `spine3` against `1` port on `spine4` in the run above (yours will differ). That statistical skew is the core weakness of static hashing with few flows.

Notice, too, how quiet this fault was. All four sessions were Established from the start, all four routes were valid, and pings worked. Half the fabric was missing, and nothing reported an error, because from BGP's point of view nothing was wrong: it had been told to use two paths and it used two. Capacity faults rarely announce themselves. You find them by comparing the number of next hops with the number of cables.

Step through what each limit held back, and what Task 2 released:

```show
title: Multipath-relax unlocks all four spines
text: "Without multipath-relax, AS 65101 spines stay out of the FIB even at maximum-paths 4. Run Four elephant flows, 8 Mbit/s each (6 s) before and after Task 2 and watch leaf1's uplink to spine3: no flow before, and after only if the hash picks it."
live: {link: "leaf1:eth3", filter: "tcp port 5201", label: "flow → spine3", color: "#1c7ed6"}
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

```show
title: Twelve ports over four spines is still uneven
text: Simulated. The split the text describes for twelve source ports after Task 2.
tables:
  "leaf1: ports per spine":
    columns: [next hop, ports]
    rows: []
start:
  ports: {leaf1:eth3: {text: ECMP, tone: ok}, leaf1:eth4: {text: ECMP, tone: ok}}
simulate:
  - caption: With multipath-relax and maximum-paths 4, all four spines are in the group, and the hash can reach each of them.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: sport A, color: "#e8590c"}
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: sport B, color: "#e8590c", at: 0.1}
      - {path: [gpu1, leaf1, spine3, leaf2, gpu2], label: sport C, color: "#e8590c", at: 0.2}
      - {path: [gpu1, leaf1, spine4, leaf2, gpu2], label: sport D, color: "#e8590c", at: 0.3}
  - caption: Twelve ports don't split three, three, three, three. spine3 gets six and spine4 gets one; the rest share the other two. Random placement is only even for large numbers of flows.
    tables: {"leaf1: ports per spine": {set: [[10.0.3.1 (spine3), "6"], [10.0.4.1 (spine4), "1"], ["10.0.1.1, 10.0.2.1", "5 between them"]]}}
    ports: {leaf1:eth3: {text: "6 ports · busy", tone: warn}, leaf1:eth4: {text: "1 port", tone: muted}}
```

```quiz
question: "With only maximum-paths 4 and no multipath-relax, how many next hops does leaf1 install for 192.168.2.0/24?"
choices:
  - text: "Two, because only the AS 65100 paths share the best path's neighboring AS"
    correct: true
    why: "Paths through AS 65101 have the same length but come from a different neighboring AS, so they aren't multipath without relax."
  - text: "Four, because maximum-paths allows four"
    why: "maximum-paths is the cap; the neighboring-AS check still keeps the AS 65101 paths out."
  - text: "One, because the spines are in different ASNs"
    why: "The two AS 65100 spines still match each other and are installed together."
```

```quiz
question: "What does bgp bestpath as-path multipath-relax change?"
choices:
  - text: "Paths with the same AS_PATH length but different ASNs can join the ECMP group"
    correct: true
    why: "That lets AS 65100 and AS 65101 spines carry traffic together."
  - text: "It raises the number of paths BGP may install"
    why: "That's maximum-paths; relax changes which paths count as equal."
  - text: "It ignores AS_PATH length entirely"
    why: "Length still must match; only the ASN contents are relaxed."
```

## Part 3 — What static ECMP still cannot fix: flowlets and DLB

### Watching elephant collisions and the single-flow ceiling

Even with 5-tuple hashing and all four spines active, static ECMP has two basic limits on an AI fabric:

1. **Single-flow ceiling.** Run **Single elephant flow, 12 Mbit/s (6 s)** in **Tests**. The fabric has 40 Mbit/s of spine capacity, yet one TCP flow gets at most about 10 Mbit/s. Every packet of the flow has the same 5-tuple, so it stays pinned to one spine.
2. **Elephant collisions.** Run **Four elephant flows, 8 Mbit/s each (6 s)** in **Tests** twice in a row, and watch the per-stream receiver rates. Four flows choose randomly among four spines. So two flows often land on the same 10 Mbit/s uplink, about 5 Mbit/s each, while another spine sits unused. In an all-reduce step, the entire cluster waits for that congested pair.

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

**Predict:** Before you run **Four elephant flows, 8 Mbit/s each (6 s)** twice, guess: how many of the four streams will fall well below 8 Mbit/s, and will the second run give the same per-stream rates as the first?

### What happened

The single 12 Mbit/s flow hit the 10 Mbit/s wall of one spine, because static hashing never splits a single 5-tuple. In the 4-flow test, aggregate throughput jumped well above 10 Mbit/s, which proves 4-way 5-tuple ECMP works. Yet individual streams still varied whenever two random source ports hashed to the same uplink. That is why real AI fabrics combine two things:

- **multi-pathing at the NIC**, splitting one collective across many source ports, and
- **flowlet/DLB or packet spraying** in switch silicon.

Each half covers a gap in the other. Splitting gives the hash more dice to roll, but it is still rolling dice: more flows make a bad result milder, never impossible. Switch-side balancing sees the load, but a flowlet scheme can only act when a flow pauses. Spraying needs neither luck nor pauses, and it asks the most of the receiver.

The authors of the Ultra Ethernet design argue that the time for that has come. RDMA's strict ordering dates from more than 25 years ago, when computing power in the endpoints was scarce, and today's NICs have plenty ([Hoefler et al., 2025](https://arxiv.org/html/2508.08906v1)). They also warn that spraying gets harder when it shares links with flows that must stay in order.

```show
title: One flow hits one uplink's ceiling; four flows gamble
text: "The two Part 3 tests, with every uplink shaped to 10 Mbit/s. Run Four elephant flows, 8 Mbit/s each (6 s) and watch leaf1's uplink to spine1: the source ports on the dots show which streams share it."
live: {link: "leaf1:eth1", filter: "tcp port 5201", label: "flow → spine1", color: "#1c7ed6"}
start:
  ports: {leaf1:eth1: {text: 10 Mbit/s, tone: info}, leaf1:eth2: {text: 10 Mbit/s, tone: info}, leaf1:eth3: {text: 10 Mbit/s, tone: info}, leaf1:eth4: {text: 10 Mbit/s, tone: info}}
simulate:
  - caption: One 12 Mbit/s flow has one 5-tuple, so it takes one spine and tops out near 10 Mbit/s, while 30 Mbit/s of capacity sits unused.
    send: [{path: [gpu1, leaf1, spine2, leaf2, gpu2], label: "12M offered · ~10M", color: "#e8590c"}]
    ports: {leaf1:eth2: {text: "full · 10M", tone: bad}}
  - caption: Four 8 Mbit/s flows. Two hash to spine1 and share it at about 5 Mbit/s each; spine4 gets nothing.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "flow 1 · ~5M", color: "#c92a2a"}
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "flow 2 · ~5M", color: "#c92a2a", at: 0.15}
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: "flow 3 · 8M", color: "#e8590c"}
      - {path: [gpu1, leaf1, spine3, leaf2, gpu2], label: "flow 4 · 8M", color: "#e8590c"}
    ports: {leaf1:eth1: {text: "2 flows · congested", tone: bad}, leaf1:eth2: {text: "8M", tone: ok}, leaf1:eth4: {text: idle, tone: muted}}
  - caption: Total throughput is about 26 Mbit/s, far above one uplink, but the collective waits for the slowest pair at 5 Mbit/s, 1.6 times longer than it should take.
```

```quiz
question: "When two of four 8 Mbit/s elephants collide on one 10 Mbit/s uplink, what limits the all-reduce step?"
choices:
  - text: "The colliding pair at about 5 Mbit/s each, because every GPU waits for the slowest flow"
    correct: true
    why: "Aggregate throughput stays high, but the barrier is set by the slowest stream."
  - text: "The total throughput of about 26 Mbit/s"
    why: "The total looks healthy; it hides the slow pair everyone waits for."
  - text: "The idle spine, which slows the others"
    why: "An idle spine wastes capacity but doesn't slow anyone; the shared uplink does."
```

```quiz
question: "Why can't static 5-tuple ECMP give one 12 Mbit/s flow more than about 10 Mbit/s here?"
choices:
  - text: "Every packet of the flow has the same 5-tuple, so all of them take one 10 Mbit/s uplink"
    correct: true
    why: "Only splitting the flow, across source ports at the NIC or by packet spraying, can beat one link's speed."
  - text: "TCP can't send faster than 10 Mbit/s"
    why: "TCP would happily fill a faster path; the uplink is the limit."
  - text: "Flowlet switching is moving it between spines too often"
    why: "Linux runs no flowlet switching here; the flow stays pinned to one spine."
```

## Implementation notes

- **Linux default hash policy.** Linux defaults `net.ipv4.fib_multipath_hash_policy` to `0` (Layer 3 only). Wherever the Linux kernel itself forwards the traffic, as FRR on plain Linux does here, you must set policy `1` to get Layer 4 entropy, or `3` with a custom `fib_multipath_hash_fields` bitmask. Switches that forward in hardware have their own hash settings, each with its own default. Check the platform's documentation rather than assuming.
- **No hardware DLB in Linux containers.** Standard Linux routing tables do static hashing only. Hardware DLB, flowlet tables, and adaptive routing live in switch Application-Specific Integrated Circuits (ASICs), and each vendor's feature works differently.
- **Traffic shaping stand-in.** Each leaf uplink is shaped to 10 Mbit/s with `tc tbf`. The hosts' Maximum Transmission Unit (MTU) is set to 1,500 bytes, so segments fit the shaper's token bucket cleanly. That makes elephant collisions visible at safe lab traffic rates, without starving the shared virtual machine.

## Summary

- With the default Layer 3 hash policy, every flow between two hosts takes the same uplink. You proved it with route lookups that ignored the source port.
- Hashing on the 5-tuple lets flows with different ports use different uplinks, but only among the next hops installed in the forwarding table.
- Two limits kept half the spines out of the group: the cap on the number of paths, and FRR's rule that equal paths must come from the same neighboring AS. You lifted both, and all four spines became active.
- A missing uplink raised no alarm. Compare the number of next hops with the number of cables to find this kind of fault.
- Even over four uplinks, a few flows spread unevenly: four flows on four spines avoid a collision in only 9.4% of cases.
- A single flow never gets more than one uplink's speed, because all its packets have the same 5-tuple.
- A collective waits for its slowest flow, so one collision slows the whole step even when total throughput looks healthy.
- Flowlet switching, DLB and packet spraying go beyond static hashing. They live in switch chips and NICs, so this lab only describes them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hash policy | The Linux setting that picks which header fields go into the multipath hash | Concepts for this lab |
| 5-tuple | Source and destination address, protocol, source and destination port | Concepts for this lab |
| Hash-threshold | Linux's method of giving each next hop one continuous range of hash values | Concepts for this lab |
| Entropy | The variety in a hash's inputs | Concepts for this lab |
| Elephant flow | One of a few huge flows, as AI collectives produce | Concepts for this lab |
| Multipath relax | The BGP setting that lets paths of equal length through different neighboring ASNs share traffic | Part 2 |
| Hash polarization | Uplinks left idle because one tier of switches repeats the previous tier's hash choice | Concepts for this lab |
| Flowlet | A burst of a flow that follows a pause long enough to move it safely | Concepts for this lab |
| Dynamic Load Balancing (DLB) | Sending each new flowlet to the least-loaded spine | Concepts for this lab |
| Packet spraying | Spreading individual packets over all spines, regardless of flow | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ai-ecmp-elephant-flows
```

## Further consideration

1. Suppose a training job runs 8 parallel flows between two leaves across 8 equal-cost spines under static 5-tuple hashing. Why does doubling the number of flows per GPU (using 16 or 32 Queue Pairs with distinct UDP source ports) improve balance even without DLB?
2. Flowlet switching waits for an idle gap longer than the latency skew between paths before moving a flow. What happens to flowlet switching when an elephant flow transmits back-to-back packets with *no* idle gaps?
3. Packet spraying spreads every packet of a single flow across all spines, so the links fill evenly on average. Why can standard TCP struggle with packet spraying, and what does an RDMA NIC need to support it cleanly?
4. In a 3-tier Clos fabric (leaf → spine → super-spine), how would you detect hash polarization using only interface counters?

## Reference

- [RFC 2991 §3–4](https://www.rfc-editor.org/rfc/rfc2991.html): the same-path-per-flow goal; modulo-N, hash-threshold and highest random weight (HRW) compared (Concepts)
- [RFC 2992 §1, §2.2](https://www.rfc-editor.org/rfc/rfc2992.html): the hash-threshold algorithm and the share of flows that move, 1/4 to 1/2 (Concepts)
- [Linux net/ipv4/nexthop.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/nexthop.c): `nexthop_select_path_hthr()` (Concepts)
- [Cisco tech note 116376, "How to avoid CEF (Cisco Express Forwarding) polarization", July 2013](https://www.cisco.com/c/en/us/support/docs/ip/express-forwarding-cef/116376-technote-cef-00.html): the universal algorithm adds a router-specific 32-bit value to the hash (Concepts)
- [Alizadeh et al., CONGA, SIGCOMM (Association for Computing Machinery Special Interest Group on Data Communication conference) 2014](https://people.csail.mit.edu/alizadeh/papers/conga-sigcomm14.pdf) §2.2: Hedera's 5-second schedule against bursty traffic; §2.4: a local scheme worse than ECMP; §2.6: the flowlet gap rule and the 500 µs measurement (Introduction, Concepts)
- [Hoefler et al., "Ultra Ethernet's Design Principles and Architectural Innovations", 2025](https://arxiv.org/html/2508.08906v1): packet spraying with per-packet entropy values (Concepts)
- [RFC 2991 §5](https://www.rfc-editor.org/rfc/rfc2991.html#section-5): hashing suits routers that carry many flows (Introduction, Concepts)
- [RFC 7424 §3](https://www.rfc-editor.org/rfc/rfc7424.html#section-3): the conditions for good hash-based balancing (Introduction, Concepts)
- [Linux v6.8 net/core/flow_dissector.c](https://github.com/torvalds/linux/blob/v6.8/net/core/flow_dissector.c) and [v6.12 net/ipv4/sysctl_net_ipv4.c](https://github.com/torvalds/linux/blob/v6.12/net/ipv4/sysctl_net_ipv4.c): one random hash seed per running kernel, shared by all network namespaces (hash seed fold)
- [FRR 10.4 source, bgpd/bgp_route.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_route.c): the function bgp_path_info_cmp, "equal via same remote-as" (Concepts, Part 2)
- Mohammad Al-Fares and others, ["Hedera: Dynamic Flow Scheduling for Data Center Networks"](https://www.usenix.org/legacy/event/nsdi10/tech/full_papers/al-fares.pdf), 2010: a central scheduler for large flows (Introduction, Concepts)
- Adithya Gangidi and others, ["RDMA over Ethernet for Distributed AI Training at Meta Scale"](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf), 2024, §4.2: identical source ports, hashing on the Queue Pair, scarce Queue Pairs (Introduction, RoCEv2 entropy fold)
- [RFC 7938 §5.2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1): one ASN for all top-tier switches (Concepts)
- [RFC 7938 §6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2): BGP ECMP over multiple ASNs, "multipath relax" (Part 2)
- [Linux Kernel IP Sysctl Documentation](https://www.kernel.org/doc/html/latest/networking/ip-sysctl.html): `fib_multipath_hash_policy`, `fib_multipath_hash_fields` and `fib_multipath_hash_seed` (Part 1)
- [FRRouting BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `maximum-paths` and `bgp bestpath as-path multipath-relax` (Part 2)
- [Cisco IOS XE (Internetwork Operating System XE) CEF Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipswitch/command/isw-cr-book/isw-i1.html): `ip cef load-sharing algorithm` (Part 1)
- [Cisco IOS XE BGP Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html): `show bgp ipv4 unicast` (Part 2)
- [Juniper Junos Route Command Reference](https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html): `show route` (Part 2)
- [Arista EOS (Extensible Operating System) BGP User Manual](https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp): `maximum-paths` and `multipath-relax` (Part 2)
