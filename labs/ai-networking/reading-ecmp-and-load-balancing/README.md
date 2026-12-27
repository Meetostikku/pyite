# ECMP hashing, elephant flows, and adaptive load balancing

A non-blocking leaf-spine fabric gives every leaf plenty of equal-cost paths up to the spines. But having four uplinks in the Forwarding Information Base (FIB), the table a switch forwards from, doesn't mean traffic spreads evenly across them.

This lesson explains how switches pick an uplink for each packet. It shows why the huge, long-lived **elephant flows** of Artificial Intelligence (AI) training defeat ordinary Equal-Cost Multi-Path (ECMP) hashing. And it shows how AI fabrics fight back with **flowlets**, **Dynamic Load Balancing (DLB)** and **packet spraying**.

## Why switches hash per flow instead of round-robin

Suppose a leaf has four equal-cost uplinks to four spines. The simplest way to spread traffic would be **per-packet round-robin**: packet 1 to Spine 1, packet 2 to Spine 2, packet 3 to Spine 3, packet 4 to Spine 4. That would spread the load perfectly evenly.

So why do routers almost never do it? Because the queues on two spines are rarely exactly the same length at the same moment. If Spine 1 has a tiny queue and Spine 2 is empty, packet 2 arrives at the receiver *before* packet 1.

Two transports care. One is **Transmission Control Protocol (TCP)**. The other is RoCE: with Remote Direct Memory Access (RDMA), a network card writes straight into another machine's memory, and **RDMA over Converged Ethernet (RoCE) version 2** carries that over ordinary Ethernet. Both expect packets of one stream to arrive **in order**. Out-of-order TCP segments trigger duplicate acknowledgments and false fast retransmits, which cut the sender's rate.

Standard RoCEv2 Network Interface Cards (NICs) are even stricter. The receiving card spots a lost packet only as a break in the packet sequence numbers. So a packet that is merely late looks exactly like a lost one, and the card asks the sender to resend everything from the gap onward (**go-back-N**).

To keep every packet of one conversation on the same path, routers use **per-flow hashing**. Request for Comments (RFC) 2991, an informational document, states the goal plainly: packets of the same flow should always use the same path. The switch feeds selected fields from each packet's header into a deterministic hash function and maps the result to one uplink. Because every packet of the same flow has the same header fields, every packet takes the same spine and arrives in order.

<details class="deeper"><summary>Going deeper: three ways to turn a hash into a next hop</summary>

The hash gives a number; the router still has to map it to one of N next hops, and the choice
matters most when N changes because a link fails or comes back. RFC 2991 §4 compares three
methods.

- **Modulo-N**: next hop = hash mod N. Cheap, but when N changes, `(N − 1)/N` of all flows move
  to a different path. Going from 4 to 3 uplinks moves three flows in four.
- **Hash-threshold**: cut the hash space into N contiguous slices, one per next hop (RFC 2992
  §1). When a next hop goes, only flows near the slice boundaries move. RFC 2992 §2.2 shows the
  share that moves lies between 1/4 and 1/2. Linux uses this method for its multipath routes.
- **Highest Random Weight**: hash the flow together with each next hop's identity and pick the
  highest score. Only the 1/N of flows that used the lost next hop move, at about N times the
  cost of one hash.

Every flow that moves can deliver a few packets out of order while the old path drains, which is
why the amount of disruption, not only the balance, is part of the design.

</details>

```show
title: Round-robin reorders packets; a per-flow hash does not
text: One flow of three packets crossing two spines whose queues differ slightly.
simplifies: Two spines instead of four; the queue difference is a few microseconds, drawn as a slower hop.
stage:
  nodes:
    gpu1: {at: [60, 200], kind: host}
    leaf1: {at: [280, 200], kind: switch}
    spine1: {at: [520, 60], kind: switch}
    spine2: {at: [520, 340], kind: switch}
    leaf2: {at: [760, 200], kind: switch}
    gpu2: {at: [940, 200], kind: host}
  links: [gpu1-leaf1, leaf1-spine1, leaf1-spine2, spine1-leaf2, spine2-leaf2, leaf2-gpu2]
start:
  ports: {spine1:leaf2: {text: small queue, tone: warn}}
simulate:
  - caption: "Round-robin: packet 1 takes spine1, packet 2 takes spine2. spine1 has a tiny queue, so packet 2 overtakes packet 1."
    send:
      - {path: [leaf1, spine1, leaf2, gpu2], label: pkt 1, color: "#e8590c", speed: 0.5}
      - {path: [leaf1, spine2, leaf2, gpu2], label: pkt 2, color: "#e8590c", at: 0.1}
  - caption: gpu2 receives packet 2 before packet 1. A RoCEv2 NIC treats that as a loss and goes back to resend everything from packet 1.
    ports: {leaf2:gpu2: {text: out of order, tone: bad}}
  - caption: "Per-flow hash: every packet has the same 5-tuple, so every packet takes spine1. They queue together and arrive in order."
    send:
      - {path: [leaf1, spine1, leaf2, gpu2], label: pkt 1, color: "#e8590c"}
      - {path: [leaf1, spine1, leaf2, gpu2], label: pkt 2, color: "#e8590c", at: 0.2}
      - {path: [leaf1, spine1, leaf2, gpu2], label: pkt 3, color: "#e8590c", at: 0.4}
    ports: {leaf2:gpu2: {text: in order, tone: ok}}
```

```quiz
question: "Why don't switches spray packets round-robin over equal-cost uplinks by default?"
choices:
  - text: "Queues on different spines differ, so packets of one flow can arrive out of order, which TCP and RoCEv2 punish"
    correct: true
    why: "Reordering triggers duplicate acknowledgments in TCP and go-back-N resends in RoCEv2."
  - text: "Round-robin needs the switch to know each link's speed"
    why: "Equal-cost links already have the same speed; the issue is arrival order."
  - text: "Per-flow hashing uses the links more evenly than round-robin"
    why: "Round-robin would actually balance better; hashing wins only because it keeps order."
```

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

In RoCEv2, every packet travels inside UDP with destination port **4791**. The source IP, destination IP, protocol (UDP = 17), and destination port (4791) are all fixed for a pair of GPUs. That leaves the **UDP source port** as the only source of 5-tuple entropy. So the sending card picks a different UDP source port for each RDMA **Queue Pair (QP)**, the card's equivalent of a connection. Collective libraries can also spread one collective over several QPs, which gives leaf switches more distinct flows to work with.

<details class="deeper"><summary>Going deeper: how Linux RDMA drivers choose the RoCEv2 source port</summary>

The Linux kernel gives every RoCEv2 driver one rule for it, `rdma_flow_label_to_udp_sport()` in
`include/rdma/ib_verbs.h`, with the comment that all RoCE v2 drivers should use the same
convention. It takes the connection's 20-bit flow label, folds it into 14 bits and sets the top
two bits, so the source port always lands in 49152–65535 (`0xC000`–`0xFFFF`). Two QPs between the
same two GPUs differ only in those 14 bits, and that is all the entropy a 5-tuple hash gets.

The destination port, 4791, is fixed (`ROCE_V2_UDP_DPORT` in `include/rdma/ib_pack.h`). So a
switch that hashes only addresses, or that ignores UDP ports, sees every QP between two GPUs as
the same flow.

</details>

```show
title: Layer 3 hashing sees one flow where there are four
text: GPU 1 (192.168.1.10) opens four connections to GPU 2 (192.168.2.10).
simplifies: Hash results shown, not computed; four spines.
stage:
  nodes:
    leaf1: {at: [100, 200], kind: switch}
    spine1: {at: [500, 40], kind: switch}
    spine2: {at: [500, 150], kind: switch}
    spine3: {at: [500, 260], kind: switch}
    spine4: {at: [500, 370], kind: switch}
    leaf2: {at: [900, 200], kind: switch}
  links: [leaf1-spine1, leaf1-spine2, leaf1-spine3, leaf1-spine4, spine1-leaf2, spine2-leaf2, spine3-leaf2, spine4-leaf2]
tables:
  "leaf1: hash input → spine":
    columns: [flow, hash inputs, spine]
    rows: []
simulate:
  - caption: With layer 3 hashing, only the source and destination addresses count. All four flows share them, so all four get the same hash.
    send:
      - {path: [leaf1, spine1, leaf2], label: flow 1, color: "#e8590c"}
      - {path: [leaf1, spine1, leaf2], label: flow 2, color: "#e8590c", at: 0.15}
      - {path: [leaf1, spine1, leaf2], label: flow 3, color: "#e8590c", at: 0.3}
    tables: {"leaf1: hash input → spine": {set: [[flows 1–4, ".1.10, .2.10", spine1]]}}
    ports: {leaf1:spine1: {text: all 4 flows, tone: bad}, leaf1:spine2: {text: idle, tone: muted}}
  - caption: With 5-tuple hashing, each connection's different ephemeral source port changes the hash, so the flows can land on different spines.
    send:
      - {path: [leaf1, spine1, leaf2], label: sport 40001, color: "#e8590c"}
      - {path: [leaf1, spine2, leaf2], label: sport 40002, color: "#e8590c"}
      - {path: [leaf1, spine4, leaf2], label: sport 40003, color: "#e8590c"}
    ports: {leaf1:spine1: {text: 1 flow, tone: ok}, leaf1:spine2: {text: 1 flow, tone: ok}}
  - caption: In RoCEv2 every field but one is fixed for a GPU pair. Only the UDP source port varies, so the NIC picks a different one per queue pair.
    send:
      - path: [leaf1, spine3, leaf2]
        label: RoCEv2 QP 2
        color: "#e8590c"
        pdu: {proto: RoCEv2 (UDP), Src IP: 192.168.1.10, Dst IP: 192.168.2.10, Protocol: 17 (UDP), Src port: "49153 (per QP)", Dst port: "4791"}
        new: [Src port]
        tag: [Src port, Dst port]
```

```quiz
question: "In RoCEv2 traffic between two GPUs, which 5-tuple field gives the hash its entropy?"
choices:
  - text: "The UDP source port, which the NIC varies per queue pair"
    correct: true
    why: "Addresses, protocol 17 and destination port 4791 are all fixed for a GPU pair."
  - text: "The UDP destination port"
    why: "It's always 4791 for RoCEv2, so it never varies."
  - text: "The destination IP address"
    why: "It's the same for every flow between the same two GPUs."
```

```quiz
question: "A leaf hashes on source and destination IP only. GPU 1 opens four TCP connections to GPU 2. What happens?"
choices:
  - text: "All four flows take the same spine, because their hash inputs are identical"
    correct: true
    why: "Layer 3 hashing can't tell connections between the same pair of addresses apart."
  - text: "They spread evenly, because each connection has its own source port"
    why: "The ports differ, but layer 3 hashing ignores them."
  - text: "The leaf falls back to round-robin"
    why: "Hashing never falls back; it just gives the same answer for identical inputs."
```

### Choosing the hash fields on Linux

On a Linux router, including the leaves in this module's lab, one sysctl per address family picks
the fields: `net.ipv4.fib_multipath_hash_policy` and `net.ipv6.fib_multipath_hash_policy`
(kernel documentation, ip-sysctl). Both have four settings:

- **0, Layer 3** (the default): source and destination address. For IPv6 the flow label is added,
  so an IPv6 sender that sets a different flow label per connection gets spread even at policy 0.
- **1, Layer 4**: the standard 5-tuple. This is what the lab switches to.
- **2, Layer 3 or inner Layer 3**: for tunneled traffic, the addresses of the packet inside the
  tunnel, so many tunneled flows between the same two tunnel end points can still spread.
- **3, custom**: the fields come from a bitmask, `fib_multipath_hash_fields`. Source address is
  `0x0001`, destination `0x0002`, protocol `0x0004`, source port `0x0010`, destination port
  `0x0020`, and further bits pick the inner packet's fields. The 5-tuple is therefore `0x0037`.
  The default mask, `0x0007`, is the two addresses and the protocol.

The policy only chooses the inputs. The other input is a **seed**, `fib_multipath_hash_seed`. Left
at 0, each kernel uses its own randomly generated seed, which is why the lab warns that your run
will spread the twelve flows differently, and why two Linux routers don't polarize by default. The
kernel documentation adds that the hashing algorithm itself is unspecified, so the same seed may
give a different distribution on another kernel version.

## When a spine fails: how many flows move

ECMP has a second job besides spreading flows: absorbing a failure. When `spine3` goes down, the
flows that were on it must move, and ideally nothing else should. How many others move depends on
how the router maps a hash value to a next hop, the three methods in the fold above.

Work it through for a leaf with four uplinks using **hash-threshold**, the method Linux uses for
an ordinary multipath route (RFC 2992). Picture the hash space as a line from 0 to 1, cut into
four equal slices: `spine1` gets 0 to ¼, `spine2` ¼ to ½, `spine3` ½ to ¾, `spine4` ¾ to 1. When
`spine3` fails, the line is cut again into three slices of ⅓ each: `spine1` 0 to ⅓, `spine2` ⅓ to
⅔, `spine4` ⅔ to 1. The quarter that was on `spine3` must move. But flows between ¼ and ⅓, which
were on `spine2`, now land on `spine1`: they move too, even though `spine2` is fine. That is
1/12 of all flows disturbed for no reason, and ⅓ moved in all, inside the ¼ to ½ bound RFC 2992
§2.2 gives. With modulo-N, three flows in four would have moved.

A **resilient next-hop group** (Linux kernel documentation, "Resilient Next-hop Groups") removes the
collateral moves. It puts a table of **buckets** between the hash and the next hops: the hash picks
a bucket, and the bucket names a next hop. Because buckets can be assigned to next hops in any
order, a failed next hop's buckets are handed to the survivors and every other bucket stays where
it was. Only the flows that were on `spine3` move.

```show
title: Hash-threshold and resilient buckets when spine3 fails
text: Step through a leaf with four uplinks losing spine3, first with hash-threshold slices, then with eight resilient buckets.
simplifies: Eight buckets are far fewer than a real group uses (the kernel documentation calls 8 unusually low); the hash line is shown as fractions.
stage:
  nodes:
    leaf1: {at: [250, 230], label: leaf1}
    spine1: {at: [40, 40]}
    spine2: {at: [180, 40]}
    spine3: {at: [320, 40]}
    spine4: {at: [460, 40]}
  links: [leaf1-spine1, leaf1-spine2, leaf1-spine3, leaf1-spine4]
tables:
  "leaf1: hash-threshold slices":
    columns: [hash range, next hop]
    rows:
      - ["0 – 1/4", spine1]
      - ["1/4 – 1/2", spine2]
      - ["1/2 – 3/4", spine3]
      - ["3/4 – 1", spine4]
  "leaf1: resilient buckets":
    columns: [bucket, next hop]
    rows:
      - ["0, 1", spine1]
      - ["2, 3", spine2]
      - ["4, 5", spine3]
      - ["6, 7", spine4]
simulate:
  - caption: spine3 fails. Both methods must move the flows that were on it, a quarter of the hash space.
    links: {leaf1:spine3: down}
  - caption: "Hash-threshold recuts the line into three equal slices. Flows between 1/4 and 1/3 were on spine2 and now go to spine1: they move although spine2 never failed. A third of all flows moved."
    tables: {"leaf1: hash-threshold slices": {del: ["1/4 – 1/2", "1/2 – 3/4", "3/4 – 1"], set: [["0 – 1/4", spine1], ["1/4 – 1/3", "spine1 (moved)"], ["1/3 – 2/3", spine2], ["2/3 – 1", spine4]]}}
    ports: {leaf1:spine2: {text: lost 1/12, tone: warn}}
  - caption: Resilient buckets hand only spine3's two buckets to the survivors. Every other bucket keeps its next hop, so only the quarter that was on spine3 moves.
    tables: {"leaf1: resilient buckets": {del: ["4, 5"], set: [["4", "spine1 (was spine3)"], ["5", "spine2 (was spine3)"]]}}
    ports: {leaf1:spine2: {text: kept its flows, tone: ok}}
```

The real kernel does exactly this. Here is a resilient group of eight buckets built by hand on a Linux leaf with four uplinks, before and after the uplink to spine3 goes down:

```show
title: A real resilient group losing spine3
text: An 8-bucket resilient next-hop group on leaf1 of ai-ecmp-elephant-flows, read with ip nexthop bucket show before and after eth3 (to spine3) went down.
simplifies: The group was made by hand for this card; the lab's own routes use FRR's ordinary groups. idle_time columns are left out.
scene:
  type: table
  from: "throwaway run on ai-ecmp-elephant-flows leaf1: ip nexthop, iproute2 6.9, kernel 6.8"
  refs: {"leaf1: buckets of group 110": {next hop: "leaf1: next hops"}}
tables:
  "leaf1: next hops":
    columns: [id, via, uplink]
    rows:
      - ["101", 10.0.1.1, eth1 to spine1]
      - ["102", 10.0.2.1, eth2 to spine2]
      - ["103", 10.0.3.1, eth3 to spine3]
      - ["104", 10.0.4.1, eth4 to spine4]
  "leaf1: buckets of group 110":
    columns: [bucket, next hop]
    rows: []
simulate:
  - caption: "ip nexthop add id 110 group 101/102/103/104 type resilient buckets 8. The kernel spreads the eight buckets two per next hop. A flow's hash picks a bucket, and the bucket names the uplink."
    tables: {"leaf1: buckets of group 110": {set: [["0", "104"], ["1", "104"], ["2", "103"], ["3", "103"], ["4", "102"], ["5", "102"], ["6", "101"], ["7", "101"]]}}
  - caption: "eth3 goes down, so next hop 103 is gone and the group shrinks to 101/102/104."
    tables: {"leaf1: next hops": {del: ["103"]}}
  - caption: "Only buckets 2 and 3, spine3's, get a new next hop: 104 and 101. Their idle timers restart; the other six buckets keep their next hop and their timers. Only the flows that were on spine3 move."
    tables: {"leaf1: buckets of group 110": {set: [["2", "104"], ["3", "101"]]}}
    mark: {"leaf1: buckets of group 110": {"2": warn, "3": warn, "0": ok, "1": ok, "4": ok, "5": ok, "6": ok, "7": ok}}
```

The kernel documentation explains why this matters beyond tidiness. If the group load-balances
across servers, a flow that moves arrives at a server that doesn't know it, and its TCP connection
can be reset. If the group spreads paths to one destination, moved flows can be reordered. A
resilient group also has timers that decide when a busy bucket may be moved: a bucket counts as
**idle** after `idle_timer` seconds without traffic, and only idle buckets are migrated to rebalance,
unless the table has been out of balance for longer than `unbalanced_timer`.

## The elephant-flow collision problem

In a web data center, a leaf switch carries tens of thousands of tiny, short-lived **mice flows**. By the law of large numbers, randomly hashing 10,000 flows across four uplinks puts roughly 2,500 on each link — near-perfect balance.

An AI training collective is the opposite: a handful of huge, long-lived **elephant flows**, each trying to fill a 400 gigabits per second (Gbit/s) link, the speed of each GPU's network card on an NVIDIA DGX H100. With small numbers of flows, random hashing runs straight into the **birthday paradox**.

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

```show
title: The birthday paradox on four spines
text: Four elephant flows with distinct 5-tuples arrive at a leaf with four uplinks.
simplifies: One random outcome shown; the table in the text gives the odds, 9.4% for no collision.
stage:
  nodes:
    leaf1: {at: [100, 200], kind: switch}
    spine1: {at: [500, 40], kind: switch}
    spine2: {at: [500, 150], kind: switch}
    spine3: {at: [500, 260], kind: switch}
    spine4: {at: [500, 370], kind: switch}
    leaf2: {at: [900, 200], kind: switch}
  links: [leaf1-spine1, leaf1-spine2, leaf1-spine3, leaf1-spine4, spine1-leaf2, spine2-leaf2, spine3-leaf2, spine4-leaf2]
simulate:
  - caption: Elephants 1 and 2 hash to spine1 and spine3.
    send: [{path: [leaf1, spine1, leaf2], label: E1, color: "#e8590c"}, {path: [leaf1, spine3, leaf2], label: E2, color: "#e8590c"}]
  - caption: Elephant 3 also hashes to spine3, and elephant 4 to spine2. The hash never checks load.
    send: [{path: [leaf1, spine3, leaf2], label: E3, color: "#c2255c"}, {path: [leaf1, spine2, leaf2], label: E4, color: "#e8590c"}]
  - caption: E2 and E3 each get half of spine3's uplink for the whole collective, while spine4 carries nothing. And no single elephant could ever go faster than one uplink, however many are idle.
    ports: {leaf1:spine3: {text: "2 elephants · 50% each", tone: bad}, leaf1:spine4: {text: idle, tone: muted}}
```

```quiz
question: "Why does random hashing balance 10,000 web flows well but four elephant flows badly?"
choices:
  - text: "With many flows, collisions average out; with four, at least one collision happens in over 90% of cases and lasts the whole transfer"
    correct: true
    why: "The law of large numbers helps mice; the birthday paradox hurts elephants."
  - text: "Elephant flows use a different hash function"
    why: "The hash is the same; only the number and size of flows differ."
  - text: "Web flows are UDP, which hashes better"
    why: "Web traffic is mostly TCP; the protocol isn't what decides the balance."
```

```quiz
question: "A single elephant flow sits alone on an idle 400 Gbit/s uplink while three other uplinks are idle too. How fast can it go?"
choices:
  - text: "At most 400 Gbit/s, one uplink's speed"
    correct: true
    why: "Static ECMP keeps one 5-tuple on one path, so a single flow can never use more than one link."
  - text: "1.6 Tbit/s, the sum of four uplinks"
    why: "That would need its packets spread over all links, which is packet spraying, not static ECMP."
  - text: "200 Gbit/s, because ECMP halves every flow"
    why: "Nothing halves a flow that is alone on its link."
```

### What Meta saw in production

The birthday paradox is not only arithmetic. In August 2024, Meta engineers Adi Gangidi and James
Hongyi Zeng described load balancing on the separate training network Meta runs on RoCEv2. Plain
ECMP "rendered poor performance", they wrote, because training has so few distinct flows: low
entropy. Their first fix was **path pinning**: traffic was sent up a fixed uplink chosen by the
destination's position on the rack switch, which worked only while a whole rack ran one job and no
link failed.

Neither held for long. A rack shared between jobs loaded its uplinks unevenly and congested some of
them, and training ran up to more than 30% slower. A failed link pushed flows onto other spines,
where ECMP collided them with flows already there. As a stopgap Meta doubled the rack switches'
uplink capacity, a costly measure that needed twice the network capacity.

**The lasting fix was to give the hash more to work with: switches also hash on the RoCE packet's
destination Queue Pair (QP) number, and the collective library spreads each transfer over several
QPs.** Meta reports up to 40% better all-reduce performance from it. The authors still call the
hashing probabilistic, and tuning the number of QPs per workload added operational work: the problem
the adaptive schemes later in this lesson attack.

```show
title: Meta's path from ECMP to QP hashing
text: One rack switch with two uplinks, following the fixes Meta describes.
simplifies: Two uplinks and two jobs stand for Meta's clusters; "up to 40%" and "more than 30%" are the article's figures, not computed here.
stage:
  nodes:
    spine1: {at: [300, 40], kind: switch}
    spine2: {at: [700, 40], kind: switch}
    rack: {at: [500, 200], kind: switch, label: rack switch}
    jobA: {at: [300, 370], kind: host, label: job A}
    jobB: {at: [700, 370], kind: host, label: job B}
  links: [rack-spine1, rack-spine2, jobA-rack, jobB-rack]
simulate:
  - caption: Plain ECMP. Training has few flows, so two large flows hash onto the same uplink while the other carries little.
    send:
      - {path: [jobA, rack, spine1], label: flow 1, color: "#e8590c"}
      - {path: [jobB, rack, spine1], label: flow 2, color: "#c92a2a", at: 0.3}
    ports: {rack:spine1: {text: congested, tone: bad}, rack:spine2: {text: idle, tone: muted}}
  - caption: Path pinning. Each destination gets a fixed uplink. With the rack shared by two jobs, the load is still uneven, and training ran up to more than 30% slower.
    ports: {rack:spine1: {text: pinned · busy, tone: bad}, rack:spine2: {text: pinned · light, tone: warn}}
  - caption: The stopgap. Meta doubled the uplink capacity of its rack switches, which needed twice the network.
    ports: {rack:spine1: {text: 2× capacity, tone: warn}, rack:spine2: {text: 2× capacity, tone: warn}}
  - caption: "In the end, switches hash on the destination QP too, and each transfer uses several QPs. Meta reports up to 40% better all-reduce, though hashing stays probabilistic."
    ports: {rack:spine1: {text: QP hash, tone: ok}, rack:spine2: {text: QP hash, tone: ok}}
    send:
      - {path: [jobA, rack, spine1], label: QP 1, color: "#2b8a3e"}
      - {path: [jobA, rack, spine2], label: QP 2, color: "#2b8a3e"}
      - {path: [jobB, rack, spine1], label: QP 3, color: "#1c7ed6"}
      - {path: [jobB, rack, spine2], label: QP 4, color: "#1c7ed6"}
```

## Hash polarization in multi-tier fabrics

Suppose you build a 3-tier Clos fabric (leaf → spine → super-spine) and every switch runs the exact same hash algorithm with the exact same **hash seed**.

1. At the leaf, all flows whose hash ends in `00` go to Spine 1; flows ending in `01` go to Spine 2.
2. When Spine 1 receives those flows, *every single one* already has a hash ending in `00`. If Spine 1 runs the exact same hash function to pick a super-spine, it sends all of them to Super-Spine 1 and **none** to Super-Spine 2.

That is **hash polarization**. Cisco's documentation calls it Cisco Express Forwarding (CEF) polarization: redundant paths left completely unused. Whole tiers of uplinks sit empty, even though the routing tables list them all as active.

The usual cure is to mix a per-switch value, the **hash seed**, into the hash. Then Spine 1's hash no longer repeats Leaf 1's choice. Cisco's "universal" load-sharing algorithm, for example, adds a 32-bit value unique to each router.

<details class="deeper"><summary>Going deeper: why polarization happens, in two lines of arithmetic</summary>

Say the leaf picks a spine with `hash(flow) mod 2` and spine1 picks a super-spine with the same
function on the same fields. Every flow that reached spine1 had `hash mod 2 = 0`; spine1 computes
`hash mod 2` again and gets 0 for all of them. With a seed, spine1 computes `hash(flow, seed1) mod
2`, which is unrelated to the leaf's result, so its flows split again.

RFC 7938 §6.1 mentions the same risk ("flow polarization") for fabrics that hash twice in a row,
for example ECMP over a link bundle that also hashes. Cisco's tech note adds a platform caveat:
on some of its hardware the per-router ID doesn't help with an even number of paths, so check
your own platform's documentation.

</details>

```show
title: Hash polarization across two tiers
text: A leaf and its spine run the same hash with the same seed.
simplifies: Two spines and two super-spines; only flows ending in 00 are followed.
stage:
  nodes:
    leaf1: {at: [500, 360], kind: switch}
    spine1: {at: [250, 200], kind: switch}
    spine2: {at: [750, 200], kind: switch}
    ss1: {at: [250, 40], kind: switch, label: super-spine 1}
    ss2: {at: [750, 40], kind: switch, label: super-spine 2}
  links: [leaf1-spine1, leaf1-spine2, spine1-ss1, spine1-ss2, spine2-ss1, spine2-ss2]
simulate:
  - caption: leaf1 sends every flow whose hash ends in 00 to spine1. All of spine1's traffic now shares that ending.
    send: [{path: [leaf1, spine1], label: "hash …00", color: "#e8590c"}, {path: [leaf1, spine1], label: "hash …00", color: "#e8590c", at: 0.2}]
  - caption: spine1 runs the same hash with the same seed, gets …00 again for every flow, and sends all of them to super-spine 1. Super-spine 2's link from spine1 carries nothing.
    send: [{path: [spine1, ss1], label: "all …00", color: "#e8590c"}]
    ports: {spine1:ss1: {text: 100%, tone: bad}, spine1:ss2: {text: "0%", tone: muted}}
  - caption: With a different seed on spine1, its hash no longer echoes leaf1's choice, and the flows split across both super-spines.
    send: [{path: [spine1, ss1], label: flow A, color: "#e8590c"}, {path: [spine1, ss2], label: flow B, color: "#e8590c"}]
    ports: {spine1:ss1: {text: "50%", tone: ok}, spine1:ss2: {text: "50%", tone: ok}}
```

```quiz
question: "How do production switches avoid hash polarization?"
choices:
  - text: "Each switch uses a different hash seed, so one tier's choice doesn't repeat at the next"
    correct: true
    why: "Independent hashes at each tier spread the already-filtered flows again."
  - text: "Spines turn hashing off and forward everything on their first uplink"
    why: "That would make polarization total, not cure it."
  - text: "Leaves use layer 3 hashing and spines use 5-tuple"
    why: "Mixing inputs helps a little but layer 3 hashing loses entropy; the standard fix is a per-switch seed."
```

## Beyond static hashing: flowlets, DLB, and packet spraying

Static 5-tuple hashing is blind to congestion. So fabrics add three techniques, each more dynamic than the last. They live in switch chips or NICs, and each vendor builds its own variant:

1. **Flowlet switching:** Even a busy TCP or RDMA flow has short gaps between bursts. A **flowlet** is one such burst; the idea comes from Kandula et al. The paths through different spines differ slightly in delay, and the largest difference is the **path skew**. If the gap before a burst is longer than the path skew, the switch can move that burst to a different spine, and no packet can overtake an earlier one.
2. **Dynamic Load Balancing (DLB):** The switch chip, an Application-Specific Integrated Circuit (ASIC), keeps a measure of how loaded each uplink is. That is local queue depth and link use, or in designs such as CONGA, congestion fed back from across the fabric. When a flowlet gap occurs, or a new flow starts, DLB picks the **least-loaded** spine instead of a blind hash. An elephant that sends back-to-back with no gaps, though, can't be moved until a pause appears.
3. **Packet spraying (adaptive routing):** Instead of keeping a flow on one spine, the switch sprays individual packets (or tiny cells) across *all* spines, picking the quietest link packet by packet. That breaks both the single-flow ceiling and the birthday-paradox trap. The catch is that packets arrive out of order. Spraying needs **out-of-order-tolerant NICs**, or a transport designed for it such as the Ultra Ethernet Transport (UET).

<details class="deeper"><summary>Going deeper: flowlet timeouts and spraying without smart switches</summary>

**How big must a flowlet gap be?** It must be longer than the largest difference in delay between
the paths, so the earlier burst has fully arrived. CONGA, Cisco's published design, measured
production data center traffic and found that even a 500-microsecond gap, which it calls quite
large and of little reordering risk, cut the size of the transfers carrying most bytes by nearly
two orders of magnitude. Data center traffic is bursty at the scale of tens to hundreds of
microseconds, so gaps are common; a perfectly smooth elephant is the exception that defeats it.

**Spraying with plain ECMP switches.** Ultra Ethernet moves the work into the NIC. Each packet
carries an **entropy value** in a header field the switches hash on; the sender changes it from
packet to packet, so ordinary ECMP switches put consecutive packets on different paths. The Ultra Ethernet Consortium (UEC)
design paper says its switches are only required to support ECMP, and that changing the entropy
value per packet also avoids polarization. Its unordered delivery modes write packets into memory
as they arrive rather than reordering them, and acknowledgments carry a selective-acknowledgment
bitmap so only missing packets are resent.

</details>

```show
title: Flowlet, DLB and spraying on the same elephant
text: One elephant flow from leaf1, with spine1's uplink already busy.
simplifies: Two spines; path skew and queue depths drawn as words.
stage:
  nodes:
    leaf1: {at: [100, 200], kind: switch}
    spine1: {at: [500, 60], kind: switch}
    spine2: {at: [500, 340], kind: switch}
    leaf2: {at: [900, 200], kind: switch}
  links: [leaf1-spine1, leaf1-spine2, spine1-leaf2, spine2-leaf2]
start:
  ports: {leaf1:spine1: {text: busy, tone: warn}}
simulate:
  - caption: "Static hash: the elephant stays on spine1 for its whole life, busy or not."
    send: [{path: [leaf1, spine1, leaf2], label: burst 1, color: "#e8590c"}]
  - caption: "Flowlet with DLB: the flow pauses longer than the path skew. leaf1 sends the next burst on the least-loaded uplink, spine2, and nothing can overtake burst 1."
    send: [{path: [leaf1, spine2, leaf2], label: burst 2, color: "#e8590c"}]
    ports: {leaf1:spine2: {text: least loaded, tone: ok}}
  - caption: "No gap, no move: an elephant sending back-to-back gives flowlet switching nothing to work with."
    send: [{path: [leaf1, spine2, leaf2], label: burst 2 (no gap), color: "#e8590c"}]
  - caption: "Packet spraying: each packet takes the quietest spine, so one flow can use both uplinks. Packets arrive out of order, and the receiving NIC must reorder them."
    send:
      - {path: [leaf1, spine1, leaf2], label: pkt 1, color: "#e8590c"}
      - {path: [leaf1, spine2, leaf2], label: pkt 2, color: "#e8590c", at: 0.15}
      - {path: [leaf1, spine2, leaf2], label: pkt 3, color: "#e8590c", at: 0.3}
    ports: {leaf2:spine1: {text: reorder at NIC, tone: info}}
```

```mermaid
flowchart TD
  F["Packet arrives at leaf"] --> M{"Load-balancing mode?"}
  M -->|"Static 5-tuple"| S["Fixed hash → same spine<br/>in-order, collisions stick"]
  M -->|"Flowlet / DLB"| G{"Gap > path skew?"}
  G -->|no| K["Keep current spine"]
  G -->|yes| Q["Move to least-loaded spine"]
  M -->|"Packet spraying"| P["Pick quietest spine per packet<br/>NIC reorders at receiver"]
```

```quiz
question: "When can a flowlet switch move a flow to another spine without reordering it?"
choices:
  - text: "When the gap since the flow's last packet is longer than the path skew between spines"
    correct: true
    why: "The old burst has then fully arrived before the new one can, whichever path it takes."
  - text: "Whenever the new spine has a shorter queue"
    why: "That's DLB's choice of where to go; the gap decides whether moving is safe."
  - text: "At any time, because the receiver reorders packets"
    why: "That's packet spraying, which needs reorder-capable NICs; flowlets avoid reordering altogether."
```

```quiz
question: "What does packet spraying require that the other two techniques don't?"
choices:
  - text: "NICs that tolerate and reorder out-of-order packets"
    correct: true
    why: "Spraying deliberately sends packets of one flow over different paths."
  - text: "Gaps in the flow longer than the path skew"
    why: "That's flowlet switching's condition; spraying moves every packet regardless."
  - text: "A different hash seed on every switch"
    why: "That fixes polarization of static hashing; spraying doesn't rely on a hash."
```

## Seen in a running lab

The lab `ai-ecmp-elephant-flows` asks Linux which spine it would pick for four flows that differ
only in their TCP source port. `ip route get` runs the same lookup a forwarded packet would get
(`iif eth5` makes it a packet arriving from `gpu1`, not one `leaf1` sends itself). With the
kernel's default hash policy, `net.ipv4.fib_multipath_hash_policy = 0`, the ports are ignored:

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

Every flow lands on `spine1`: that is Layer 3 hashing. After switching to policy 1 (the 5-tuple)
and letting the Border Gateway Protocol (BGP) install all four spines, twelve source ports spread like this in one run:

```text
      2 10.0.1.1
      3 10.0.2.1
      6 10.0.3.1
      1 10.0.4.1
```

Twelve flows over four uplinks would be three each if hashing were perfectly even; the run gave
six to one spine and one to another. That is the elephant-flow problem in miniature: with few
flows, a fair hash still produces an unfair split. The exact counts change with the kernel's hash
seed, so your run will differ.

<details class="deeper"><summary>Going deeper: how many equal paths BGP hands to the forwarding table</summary>

Hashing can only spread flows over the paths that reach the FIB, and with BGP two separate limits
decide that. The first is which paths count as equal. FRRouting (FRR) is the routing software on
the lab's leaves. Without `bgp bestpath as-path multipath-relax`, it counts external BGP (eBGP)
paths as equal only if they came from neighbors in the same Autonomous System (AS), or if their
entire AS_PATH matches. With the knob, paths of equal AS_PATH length are enough. In a fabric where every spine has its own Autonomous System Number
(ASN), that knob decides whether `leaf1` sees one path or four (RFC 7938 §6.2 describes the same
issue).

The second is how many of the equal paths are installed: FRR's `maximum-paths (1-128)` for eBGP and
`maximum-paths ibgp (1-128)` for internal BGP (iBGP), which can also be set per address family. FRR's
documentation notes that the build or the `ecmp` setting can lower the 128. Check both limits
before blaming the hash: an uplink that never appears in `ip route show` can't carry traffic, however
good the hash.

</details>

## What goes wrong and how you'd see it

- **L3-only hashing left enabled:** Parallel streams between the same pair of GPU IPs all hit a single spine uplink. Route-lookup probes with varying TCP source ports all return the exact same `via` nexthop, and one spine uplink counter climbs while the others stay at zero.
- **Missing multipath-relax across spine Autonomous System Numbers (ASNs):** All spine BGP sessions are Established, yet the FIB installs only the spines whose AS path matches the best path's exactly. Half the spines carry zero traffic regardless of hash entropy.
- **Hash polarization:** In a 3-tier fabric, leaf uplinks look balanced, yet super-spine uplinks show stark all-or-nothing counter skew because two tiers share the same hash seed.

```quiz
question: "Route-lookup probes with many different TCP source ports all return the same via next hop on a leaf. What is the likely cause?"
choices:
  - text: "The leaf hashes on layer 3 only, so the ports don't affect the choice"
    correct: true
    why: "Varying the source port should vary the result under 5-tuple hashing."
  - text: "Hash polarization"
    why: "Polarization shows at the next tier; a single leaf ignoring ports is a hashing-fields problem."
  - text: "Packet spraying is enabled"
    why: "Spraying would spread packets across next hops, not pin them to one."
```

## Check your understanding

1. Why do switches avoid naive per-packet round-robin load balancing for standard TCP and RoCEv2 traffic?

   <details class="deeper"><summary>Answer</summary>

   Different spine paths have slightly different queuing delays, so round-robin delivers packets out of order. TCP mistakes reordering for loss (triggering duplicate acknowledgments and congestion backoff), and standard RoCEv2 triggers expensive go-back-N retransmissions.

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
- `ai-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Adi Gangidi and James Hongyi Zeng, ["RoCE networks for distributed AI training at scale"](https://engineering.fb.com/2024/08/05/data-center-engineering/roce-network-distributed-ai-training-at-scale/), Engineering at Meta, August 5, 2024, Routing section: ECMP poor from low flow entropy, path pinning by destination slice, more than 30% slowdown with fragmented placement, collisions after link failures, uplinks doubled as a stopgap, E-ECMP on the destination QP and QP scaling, up to 40% better AllReduce, hashing still probabilistic (What Meta saw in production)
- [RFC 2991 §2–4](https://www.rfc-editor.org/rfc/rfc2991): reordering and TCP, the same-path-per-flow goal, modulo-N, hash-threshold and HRW disruption (per-flow hashing)
- [RFC 2992 §1, §2.2](https://www.rfc-editor.org/rfc/rfc2992): the hash-threshold algorithm and its disruption bound of 1/4 to 1/2 (per-flow hashing fold)
- [Linux net/ipv4/nexthop.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/nexthop.c): `nexthop_select_path_hthr()`, hash-threshold in Linux nexthop groups (per-flow hashing fold)
- [Linux include/rdma/ib_verbs.h and ib_pack.h](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/rdma/ib_verbs.h): `rdma_flow_label_to_udp_sport()`, source ports 0xC000–0xFFFF, `ROCE_V2_UDP_DPORT` 4791 (RoCEv2 entropy)
- [Zhu et al., "Congestion Control for Large-Scale RDMA Deployments", SIGCOMM 2015](https://conferences.sigcomm.org/sigcomm/2015/pdf/papers/p523.pdf) §7: the receiver detects loss by a break in sequence numbers; go-back-N on the tested NICs (round-robin)
- [Cisco tech note 116376, "How to avoid CEF polarization"](https://www.cisco.com/c/en/us/support/docs/ip/express-forwarding-cef/116376-technote-cef-00.html): polarization, the universal algorithm's per-router 32-bit ID, the even-path caveat (hash polarization)
- [RFC 7938 §6.1, §6.2](https://www.rfc-editor.org/rfc/rfc7938#section-6.1): flow polarization with hierarchical hashing; ECMP over multiple ASNs (polarization, what goes wrong)
- [Alizadeh et al., "CONGA: Distributed Congestion-Aware Load Balancing for Datacenters", SIGCOMM 2014](https://people.csail.mit.edu/alizadeh/papers/conga-sigcomm14.pdf) §2.6: flowlets, the gap rule, 500 µs measurements (flowlets and DLB)
- [Hoefler et al., "Ultra Ethernet's Design Principles and Architectural Innovations", 2025](https://arxiv.org/html/2508.08906v1) §1, §2.1, §3.2: RoCE's need for in-order lossless delivery, entropy values and packet spraying, unordered delivery, SACK bitmap (packet spraying)
- [NVIDIA DGX H100/H200 user guide, Introduction](https://docs.nvidia.com/dgx/dgxh100-user-guide/introduction-to-dgxh100.html): eight single-port ConnectX-7 compute cards, up to 400 Gbit/s each (elephant flows)
- [FRR BGP documentation, Route Selection](https://docs.frrouting.org/en/latest/bgp.html): without multipath-relax the entire AS_PATH must match (what goes wrong)
- [Linux kernel, Documentation/networking/ip-sysctl.rst](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy` 0–3 for IPv4 and IPv6 (IPv6 policy 0 adds the flow label), `fib_multipath_hash_fields` bits and default `0x0007`, `fib_multipath_hash_seed` (0 = random; algorithm unspecified) (choosing the hash fields)
- [Linux kernel, Documentation/networking/nexthop-group-resilient.rst](https://docs.kernel.org/networking/nexthop-group-resilient.html): legacy groups use hash-threshold; buckets, idle and unbalanced timers; TCP resets and reordering when flows move (when a spine fails)
- [FRR 10.4 BGP documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html): `bgp bestpath as-path multipath-relax`, `maximum-paths (1-128)` and `maximum-paths ibgp` (how many equal paths fold)
