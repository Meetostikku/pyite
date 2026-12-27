# Collectives, rails, and non-blocking fabrics

When thousands of Graphics Processing Units (GPUs) train one Artificial Intelligence (AI) model together, they do not work independently. At the end of every training step, each GPU must exchange its results with the rest of the cluster. Only then can the next step begin.

This lesson explains the traffic those exchanges create and why AI clusters wire servers into **rails**. It also explains why the back-end fabric is built **1:1 non-blocking**, and how the Border Gateway Protocol (BGP) routes it.

## Why one slow transfer stalls the entire cluster

An ordinary data center serves thousands of unrelated users. If one web request takes 50 milliseconds instead of 5, one user notices and everyone else is unaffected. An AI training job is the opposite: it is a single synchronized team.

In data-parallel Machine Learning (ML) training, every GPU holds a copy of the model and processes a different batch of training data. At the end of each step, every GPU has computed a list of updates called **gradients**. Before the next step starts, every GPU must sum everyone's gradients so all GPUs keep the exact same model weights. That synchronized exchange is a **collective**.

No GPU can start step *N*+1 until the collective finishes. So the step time is set by the **straggler**, the single slowest transfer in the whole cluster. Engineers call this **tail latency**: what matters is the slowest result, not the average. Take made-up numbers: 999 links finish in 10 milliseconds and one congested link takes 40. Then 999 GPUs sit idle for 30 milliseconds, burning power and compute time while they wait on one cable.

```show
title: The straggler sets the step time
text: Three transfers of one collective finish at different times; the next step starts only after the last.
simplifies: Three transfers stand in for the 1,000 in the text; times are the text's 10 and 40 milliseconds.
stage:
  nodes:
    spine1: {at: [500, 40], kind: switch}
    leaf0: {at: [250, 200], kind: switch}
    leaf1: {at: [750, 200], kind: switch}
    gpuA: {at: [150, 360], kind: host, label: server 1 GPU 0}
    gpuB: {at: [350, 360], kind: host, label: server 2 GPU 0}
    gpuC: {at: [750, 360], kind: host, label: server 1 GPU 1}
  links: [spine1-leaf0, spine1-leaf1, leaf0-gpuA, leaf0-gpuB, leaf1-gpuC]
tables:
  "collective":
    columns: [transfer, finished at]
    rows: []
start:
  ports: {spine1:leaf1: {text: congested, tone: bad}}
simulate:
  - caption: Every GPU sends its gradients at the end of step N.
    send:
      - {path: [gpuA, leaf0, gpuB], label: gradients, color: "#e8590c"}
      - {path: [gpuB, leaf0, spine1, leaf1, gpuC], label: gradients, color: "#e8590c", speed: 0.4}
  - caption: The transfer inside leaf0 is done at 10 milliseconds. The one crossing the congested spine link is still going.
    tables: {"collective": {set: [[gpuA–gpuB, 10 ms]]}}
    ports: {gpuA:leaf0: {text: idle, tone: muted}}
  - caption: It finishes at 40 milliseconds. Only now can step N+1 begin, so gpuA spent 30 milliseconds doing nothing.
    tables: {"collective": {set: [[gpuB–gpuC, 40 ms (straggler)]]}}
    ports: {gpuA:leaf0: {text: step N+1, tone: ok}, gpuC:leaf1: {text: step N+1, tone: ok}}
```

```quiz
question: "999 transfers finish in 10 ms and one takes 40 ms. How long is the collective?"
choices:
  - text: "40 ms, because no GPU starts the next step until the slowest transfer is done"
    correct: true
    why: "The step time is set by the straggler, so the tail, not the average, is what matters."
  - text: "About 10 ms, the average of all transfers"
    why: "Averages describe independent users; a collective waits for everyone."
  - text: "10 ms for most GPUs and 40 ms only for the two GPUs on the slow link"
    why: "Every GPU needs every other GPU's gradients before step N+1, so all of them wait."
```

## Ring all-reduce step by step

The most common collective in distributed training is **all-reduce**: every GPU starts with its own array of numbers, and every GPU must end up with the element-by-element sum of all arrays.

### Why one reducer stopped scaling

Picture several GPUs that each hand their whole gradient array to one of them, the **reducer**,
which averages them and sends the average back to all. It is the most direct way to do it. In
February 2017 Andrew Gibiansky, writing for Baidu Research, put numbers on it. A model with
300 million parameters has about 1.2 GB of gradients. Over a 1 GB/s link the exchange adds 1.2
seconds to every step with two GPUs, and 10.8 seconds with ten. The reducer's link carries everyone's
data, so the cost grows in step with the number of GPUs.

The answer already existed in high-performance computing: the bandwidth-optimal all-reduce for
workstation clusters described by Patarasuk and Yuan. **Baidu's decision was to drop the central
reducer and pass slices around a ring, so every link carries the same small share and no link
carries everyone's data.** It published the code as `baidu-allreduce`, a C library for programs
that use the Message Passing Interface. On 40 GPUs, 5 servers of 8 joined by InfiniBand (a
network built for supercomputers), the post reports throughput growing in proportion to the number of
GPUs. Today's libraries use the same ring, step by step as below.

```show
title: One reducer against a ring
text: Four GPUs on one switch exchange gradients, first through a reducer, then around a ring.
simplifies: Four GPUs and one switch; the times are the post's example for a 1.2 GB gradient over 1 GB/s links, not measured here.
stage:
  nodes:
    sw: {at: [500, 200], kind: switch}
    gpu0: {at: [500, 40], kind: host, label: reducer}
    gpu1: {at: [820, 200], kind: host}
    gpu2: {at: [500, 370], kind: host}
    gpu3: {at: [180, 200], kind: host}
  links: [gpu0-sw, gpu1-sw, gpu2-sw, gpu3-sw]
tables:
  "time the exchange adds per step":
    columns: [GPUs, added time]
    rows: []
simulate:
  - caption: Each GPU sends its whole gradient array, about 1.2 GB, to gpu0, the reducer. All of it arrives over gpu0's one link.
    send:
      - {path: [gpu1, sw, gpu0], label: whole array, color: "#e8590c"}
      - {path: [gpu2, sw, gpu0], label: whole array, color: "#e8590c", at: 0.2}
      - {path: [gpu3, sw, gpu0], label: whole array, color: "#e8590c", at: 0.4}
    ports: {sw:gpu0: {text: every array, tone: bad}}
  - caption: gpu0 averages them and sends the result back to every GPU, again over its one link.
    send:
      - {path: [gpu0, sw, gpu1], label: average, color: "#1c7ed6"}
      - {path: [gpu0, sw, gpu2], label: average, color: "#1c7ed6", at: 0.2}
      - {path: [gpu0, sw, gpu3], label: average, color: "#1c7ed6", at: 0.4}
  - caption: Because one link carries everyone's data, the time grows with the number of GPUs, 1.2 seconds per step with 2 and 10.8 with 10.
    tables: {"time the exchange adds per step": {set: [[2, 1.2 s], [10, 10.8 s]]}}
  - caption: "In the end, Baidu's ring (2017): each GPU sends one slice to its neighbor at a time, every link carries the same share, and throughput grew in proportion to the GPUs, up to the 40 tested."
    ports: {sw:gpu0: null}
    send:
      - {path: [gpu0, sw, gpu1], label: slice, color: "#2b8a3e"}
      - {path: [gpu1, sw, gpu2], label: slice, color: "#2b8a3e"}
      - {path: [gpu2, sw, gpu3], label: slice, color: "#2b8a3e"}
      - {path: [gpu3, sw, gpu0], label: slice, color: "#2b8a3e"}
```

Training software today uses a **ring all-reduce**. It splits each GPU's array into *N* equal slices (for *N* GPUs) and passes slices around a logical ring in two phases:

1. **Scatter-reduce (*N* − 1 steps):** Each GPU sends one slice to its clockwise neighbor. At the same time it receives a different slice from its other neighbor and adds it to its own copy. After *N* − 1 steps, each GPU holds the complete, final sum for *one* slice.
2. **All-gather (*N* − 1 steps):** Each GPU sends its completed slice around the ring. Nobody adds anything now; each GPU just copies the incoming completed slices into place. After *N* − 1 more steps, every GPU holds all *N* completed slices.

```mermaid
flowchart LR
  G0["GPU 0<br/>slice A"] -->|"send A"| G1["GPU 1<br/>adds A"]
  G1 -->|"send A+B"| G2["GPU 2<br/>adds A+B"]
  G2 -->|"send A+B+C"| G3["GPU 3<br/>final sum"]
  G3 -->|"all-gather"| G0
```

**Worked example.** Suppose four GPUs each hold a 1-gigabyte (GB) gradient array. Each GPU splits its array into four 250-megabyte (MB) slices. In scatter-reduce, each GPU sends 3 slices (`3 × 250 MB = 750 MB`). In all-gather, it sends 3 more (`750 MB`). Each GPU transmits `1.5 GB` in total, which is `2 × (N − 1) / N × size`.

That amount barely changes as the ring grows. With 8 GPUs it is 1.75 GB, and however large *N* gets, it never exceeds `2 × size`. So adding GPUs doesn't add load to any one link. The catch is that every step waits for the slowest link in the ring.

<details class="deeper"><summary>Going deeper: algorithm bandwidth vs bus bandwidth</summary>

When you benchmark a collective with `nccl-tests`, the test suite for the NVIDIA Collective Communications Library (NCCL), it prints two speeds, and the
difference is the ring arithmetic above. **Algorithm bandwidth** is the plain one: data size
divided by time (`algbw = S / t`). **Bus bandwidth** corrects it for how much each GPU really had
to send, so it can be compared with the link speed: for all-reduce, `busbw = algbw × 2(n − 1)/n`.

Worked example with made-up round numbers: 8 GPUs all-reduce a 1 GB buffer in 50 ms. Algorithm
bandwidth is 1 GB / 0.05 s = 20 GB/s. Each GPU really sent `2 × 7/8 = 1.75` times the buffer, so
bus bandwidth is 20 × 1.75 = 35 GB/s, and that is the number to hold against what one network card can
carry. For all-gather and reduce-scatter the factor is `(n − 1)/n`, one phase instead of two.

The same document derives the factor without rings: each element needs `n − 1` additions and `n`
copies, which costs `2(n − 1)` transfers spread over `n` links.

</details>

```show
title: Ring all-reduce in two phases
text: Four GPUs, each array cut into four slices A–D. Follow slice A.
simplifies: One slice is followed; in each real step all four slices move at once, one per link.
stage:
  nodes:
    gpu0: {at: [250, 60], kind: host}
    gpu1: {at: [750, 60], kind: host}
    gpu2: {at: [750, 340], kind: host}
    gpu3: {at: [250, 340], kind: host}
  links: [gpu0-gpu1, gpu1-gpu2, gpu2-gpu3, gpu3-gpu0]
tables:
  "slice A on each GPU":
    columns: [GPU, holds]
    rows:
      - [gpu0, own part]
      - [gpu1, own part]
      - [gpu2, own part]
      - [gpu3, own part]
simulate:
  - caption: "Scatter-reduce, step 1: gpu0 sends its part of slice A clockwise. gpu1 adds its own part."
    send: [{from: gpu0, to: gpu1, label: "A: 1 part", color: "#e8590c"}]
    tables: {"slice A on each GPU": {set: [[gpu1, sum of 2]]}}
  - caption: "Steps 2 and 3: the running sum moves on. After N−1 = 3 steps gpu3 holds the final sum for slice A. Each other GPU now owns the final sum of a different slice."
    send: [{path: [gpu1, gpu2, gpu3], label: "A: partial sum", color: "#e8590c"}]
    tables: {"slice A on each GPU": {set: [[gpu3, FINAL sum]]}}
  - caption: "All-gather: gpu3 sends the finished slice A around the ring with no more adding. Each GPU simply copies it into place."
    send: [{path: [gpu3, gpu0, gpu1, gpu2], label: "A: final", color: "#2b8a3e"}]
    tables: {"slice A on each GPU": {set: [[gpu0, FINAL sum], [gpu1, FINAL sum], [gpu2, FINAL sum]]}}
  - caption: Each GPU sent 3 slices in each phase, 2 × (N−1)/N of its array. Every link carried the same load, so one slow link would slow every step.
```

Not every collective is a tidy ring. Mixture-of-Experts (MoE) models use **all-to-all** exchanges: every GPU sends a different chunk of data to every other GPU at the same time. That traffic can't stay on neighbor links. It spreads across the spine tier and creates sudden many-to-one bursts called **incast**.

```show
title: All-to-all creates incast
text: A Mixture-of-Experts exchange, where every GPU sends a different chunk to every other GPU.
simplifies: Three senders and one receiver shown; in all-to-all every GPU is a receiver at the same moment.
stage:
  nodes:
    spine1: {at: [500, 40], kind: switch}
    leaf0: {at: [250, 200], kind: switch}
    leaf1: {at: [750, 200], kind: switch}
    gpuA: {at: [150, 360], kind: host}
    gpuB: {at: [350, 360], kind: host}
    gpuC: {at: [750, 360], kind: host}
  links: [spine1-leaf0, spine1-leaf1, leaf0-gpuA, leaf0-gpuB, leaf1-gpuC]
simulate:
  - caption: Unlike a ring, all-to-all can't stay on neighbor links. Chunks for gpuC leave gpuA and gpuB together and climb to the spine.
    send:
      - {path: [gpuA, leaf0, spine1, leaf1, gpuC], label: chunk, color: "#e8590c"}
      - {path: [gpuB, leaf0, spine1, leaf1, gpuC], label: chunk, color: "#e8590c", at: 0.1}
  - caption: Many senders, one destination port. leaf1's egress queue toward gpuC fills in a burst, which is incast.
    ports: {leaf1:gpuC: {text: incast · queue full, tone: bad}}
```

```quiz
question: "Why does a ring all-reduce beat sending every array to one central server?"
choices:
  - text: "Every link carries an equal share, so no single link becomes the bottleneck"
    correct: true
    why: "Each GPU sends 2 × (N−1)/N of its array whatever N is; a central server would have to receive N arrays on one link."
  - text: "It sends less data in total than the central approach"
    why: "The win is spreading the load evenly, not shrinking it; each GPU still sends nearly twice its array."
  - text: "It needs no network at all"
    why: "Ring traffic between servers crosses the scale-out network on every step."
```

```quiz
question: "What happens in the all-gather phase?"
choices:
  - text: "Finished slices travel around the ring and each GPU copies them in without adding"
    correct: true
    why: "Scatter-reduce did the sums; all-gather only distributes the results."
  - text: "Each GPU adds every incoming slice to its own copy"
    why: "That's scatter-reduce; adding again would double-count."
  - text: "Every GPU sends its whole array to every other GPU"
    why: "That's closer to all-to-all, which causes incast; the ring moves one slice per step."
```

## Three separate networks in one GPU server

A modern AI server with eight GPUs does not plug all its traffic into one shared switch. It splits traffic into three separate networks, so heavy background jobs never get in the way of the collectives:

| Network domain | What it carries | Typical interconnect | Scope |
|---|---|---|---|
| **Scale-up** | GPU-to-GPU memory traffic *inside* one server (or a tight rack) | NVIDIA's NVLink, or the open Ultra Accelerator Link (UALink) specification | 8 GPUs in a typical server; 72 in an NVIDIA GB200 NVL72 rack; UALink 1.0 allows up to 1,024 accelerators |
| **Scale-out (back-end)** | GPU-to-GPU collectives *between* servers | One Ethernet or InfiniBand network card per GPU (up to 400 gigabits per second (Gbit/s) on NVIDIA's DGX H100) | Hundreds to tens of thousands of GPUs |
| **Front-end** | User logins, job scheduling, dataset reads, checkpoint writes | A few Ethernet ports, separate from the back end (two dual-port cards of up to 400 Gbit/s on the DGX H100) | Cluster-wide management and storage |

Picture a Linux GPU server with one front-end Network Interface Card (NIC) and eight back-end NICs. Its routing needs care. Out of the box, Linux routes from one `main` table with one default gateway, usually on the front-end network. A packet sent from a back-end GPU address would match that default route and leak out the front-end NIC, and the front-end router has no path to the GPU fabric.

The fix is **Policy-Based Routing (PBR)**: routing that looks at more than the destination. Each GPU NIC gets its own routing table, plus a rule that says "packets from this source address use this table". That pins each GPU's traffic to its own back-end leaf.

<details class="deeper"><summary>Going deeper: how Linux picks a routing table</summary>

Linux keeps several routing tables and a list of **rules** that says which table to read, the
Routing Policy Database. Out of the box there are three rules: priority 0 reads table `local`
(the box's own addresses), 32766 reads `main` (the table `ip route` shows) and 32767 reads
`default` (normally empty). The kernel walks the rules from the lowest number up and stops at the
first table with a matching route.

A rule added without a priority gets a number just below the second rule in the list. With the
stock rules that is 32765 (one below `main`), and the next one added gets 32764. The kernel source
does exactly this (`fib_default_rule_pref()` in `net/core/fib_rules.c`), which is why the GPU
rules in `ai-cluster-fabrics` land in front of `main` without any priority being typed.

</details>

```show
title: Without policy routing, back-end packets leak out the front end
text: One GPU server with a front-end NIC and a back-end NIC, sending a packet sourced from its GPU address.
simplifies: One back-end NIC instead of eight; addresses left out.
stage:
  nodes:
    fegw: {at: [200, 60], kind: router, label: front-end gateway}
    leaf0: {at: [800, 60], kind: switch, label: rail 0 leaf}
    srv1: {at: [500, 220], kind: host, label: server 1}
    srv2: {at: [800, 360], kind: host, label: server 2 GPU 0}
  links: [fegw-srv1, leaf0-srv1, leaf0-srv2]
simulate:
  - caption: Without PBR, the kernel has one main table whose default route points at the front end. A packet with source address GPU 0 and destination server 2's GPU 0 matches that default.
    send: [{from: srv1, to: fegw, label: "src GPU 0", color: "#e8590c", drop: "front end has no path to the GPU fabric"}]
  - caption: Add a rule, "source GPU 0's address, use table rail0", and a table whose route points at leaf0.
    ports: {srv1:leaf0: {text: "rule: src → table rail0", tone: info}}
  - caption: The same packet now leaves by egress interface rail 0 and reaches server 2 in one leaf hop.
    send: [{path: [srv1, leaf0, srv2], label: "src GPU 0", color: "#e8590c"}]
```

Here is the same leak and its fix on a real two-NIC server, srv1 in `ai-cluster-fabrics`:

```show
title: One main table, then a rule and a table per GPU NIC
text: srv1's routing for a packet from GPU 0 (192.168.1.10) to server 2's GPU 0 (192.168.2.10), with only the main table and then with policy routing.
simplifies: main's connected routes and the kernel's local and default tables are left out. srv1 has two back-end NICs, not eight.
scene:
  type: table
  from: "throwaway run of ai-cluster-fabrics: ip rule, ip route and ip route get on srv1"
  refs: {"srv1: rules": {table: "srv1: tables"}}
tables:
  "srv1: tables":
    columns: [table, route, via, device]
    rows:
      - [main, default, 192.168.11.1, eth1 (front end)]
  "srv1: rules":
    columns: [priority, match, table]
    rows:
      - ["32766", from all, main]
  "srv1: route lookup for GPU 0":
    columns: [ip route get answers, table]
    rows: []
simulate:
  - caption: "With one main table, the kernel ignores the source address. ip route get 192.168.2.10 from 192.168.1.10 answers \"via 192.168.11.1 dev eth1\", the front-end gateway, which has no path to the GPU fabric: the ping gets no reply at all."
    tables: {"srv1: route lookup for GPU 0": {set: [[via 192.168.11.1 dev eth1, main]]}}
    mark: {"srv1: route lookup for GPU 0": {via 192.168.11.1 dev eth1: bad}}
  - caption: "Policy routing adds a table per back-end NIC with one default route each, and a rule per GPU address that picks it. The kernel numbers them 32765 and 32764, below main's 32766, and the lowest number is checked first."
    tables:
      "srv1: tables": {set: [["100", default, 192.168.1.1, eth2 (rail 0)], ["101", default, 192.168.3.1, eth3 (rail 1)]]}
      "srv1: rules": {set: [["32765", from 192.168.1.10, "100"], ["32764", from 192.168.3.10, "101"]]}
  - caption: "Now the same question gets a different answer: \"via 192.168.1.1 dev eth2 table 100\". The packet leaves by the rail 0 NIC and reaches server 2 through one leaf; traceroute shows just 192.168.1.1, then 192.168.2.10."
    tables: {"srv1: route lookup for GPU 0": {set: [[via 192.168.1.1 dev eth2, "100"]]}}
    mark: {"srv1: route lookup for GPU 0": {via 192.168.1.1 dev eth2: ok}, "srv1: rules": {"32765": ok}, "srv1: tables": {"100": ok}}
```

```quiz
question: "A GPU server has no per-NIC policy routing. Where does a packet with source address on a back-end NIC go?"
choices:
  - text: "Out the front-end NIC, following the main table's default route"
    correct: true
    why: "The kernel picks a route by destination in the one main table, and its default gateway is on the front end."
  - text: "Out the back-end NIC, because the kernel matches source addresses automatically"
    why: "Plain routing ignores the source address; that's what the source-address rule adds."
  - text: "Over the scale-up bus"
    why: "The scale-up bus links GPUs inside a server; it isn't an IP route."
```

## Rail-optimized Clos fabrics

The back end is a **Clos** fabric: the leaf-and-spine design, named after Charles Clos, where every leaf connects to every spine (RFC 7938 §3.2 describes it).

In an enterprise data center, all cables from Server 1 plug into Top-of-Rack Switch 1, and all cables from Server 2 plug into Switch 2. If you wire an AI cluster that way, every cross-server GPU transfer has to climb from Switch 1 up to the spines and back down to Switch 2.

AI clusters flip that wiring on its head with a **rail-optimized** design. Each GPU inside a server has a local index called its **rank** (GPU 0 through GPU 7):

- GPU 0 of *every* server plugs into **Leaf 0** (called **Rail 0**).
- GPU 1 of *every* server plugs into **Leaf 1** (called **Rail 1**).
- GPU *k* of *every* server plugs into **Leaf *k*** (called **Rail *k***).

```mermaid
flowchart TD
  S1["Spine 1"] --- L0["Leaf 0 (Rail 0)"]
  S1 --- L1["Leaf 1 (Rail 1)"]
  S2["Spine 2"] --- L0
  S2 --- L1
  L0 --- A0["Server 1 · GPU 0"]
  L0 --- B0["Server 2 · GPU 0"]
  L1 --- A1["Server 1 · GPU 1"]
  L1 --- B1["Server 2 · GPU 1"]
```

Why does this pay off? Collective libraries arrange rings so that GPU 0 on Server 1 talks to GPU 0 on Server 2, GPU 1 to GPU 1, and so on. All GPU 0 ports sit on Leaf 0, so that whole ring crosses **one switch hop** inside Leaf 0 and never climbs to a spine. GPUs *inside* Server 1 talk to each other over the internal scale-up bus. Only cross-rail traffic climbs to the spine tier: an all-to-all exchange, say, or traffic rerouted around a failed rail link.

<details class="deeper"><summary>Going deeper: keeping all-to-all on a rail (NCCL's PCI × NVLink, PXN)</summary>

PCI × NVLink (PXN) is named for the two links it uses: NVLink between GPUs, and Peripheral Component Interconnect (PCI) to the network card.

NVIDIA's description of the same wiring is: NIC 0 of every server on the same leaf, called
rail-optimized, which helps all-reduce and lets the links between rails be lighter. All-to-all is
the awkward case: GPU 0 in one server needs to reach GPU 3 in another, and on the network that
means leaf, spine, leaf, three switch hops.

Since version 2.12, NCCL can avoid that with **PXN**: it first copies
the data inside the sending server, over the NVLink switch, to the local GPU that sits on the
destination's rail, and only then sends it out that GPU's NIC. The data now crosses one rail leaf
instead of climbing to the spines. The scale-up bus does the "rail change" for free, which is a
neat example of the two networks working together.

</details>

```show
title: Same-rank rings stay inside one leaf
text: Two servers wired rail by rail, as in the diagram above.
simplifies: Two rails and two spines; servers drawn as their GPUs.
stage:
  nodes:
    spine1: {at: [300, 40], kind: switch}
    spine2: {at: [700, 40], kind: switch}
    leaf0: {at: [250, 200], kind: switch, label: Rail 0}
    leaf1: {at: [750, 200], kind: switch, label: Rail 1}
    s1g0: {at: [150, 360], kind: host, label: server 1 GPU 0}
    s2g0: {at: [350, 360], kind: host, label: server 2 GPU 0}
  links: [spine1-leaf0, spine1-leaf1, spine2-leaf0, spine2-leaf1, leaf0-s1g0, leaf0-s2g0]
simulate:
  - caption: The collective library pairs GPU 0 with GPU 0. Both sit on leaf0, so the ring crosses one switch hop.
    send: [{path: [s1g0, leaf0, s2g0], label: ring · rank 0, color: "#e8590c"}]
  - caption: The spine links stay quiet for this traffic. Their capacity is kept for cross-rail exchanges like all-to-all.
    ports: {leaf0:spine1: {text: idle, tone: muted}, leaf0:spine2: {text: idle, tone: muted}}
  - caption: An all-to-all chunk for a GPU 1 must leave the rail and climb to a spine.
    send: [{path: [s1g0, leaf0, spine2, leaf1], label: cross-rail, color: "#c2255c"}]
```

```quiz
question: "In a rail-optimized fabric, which exchange climbs to the spines?"
choices:
  - text: "An all-to-all chunk between GPU 0 of one server and GPU 1 of another"
    correct: true
    why: "Different ranks sit on different rail leaves, so the traffic has to cross a spine."
  - text: "A ring between GPU 0 of server 1 and GPU 0 of server 2"
    why: "Both are on Rail 0's leaf, one switch hop apart."
  - text: "Traffic between GPU 0 and GPU 1 inside server 1"
    why: "GPUs inside a server use the scale-up bus, not the Ethernet fabric."
```

## Non-blocking capacity and oversubscription

Even with rails, some collectives do cross the spines: cross-rail exchanges, and rings that span more than one group of rails. When they do, every GPU transmits at the same moment. So AI fabric designers watch the **oversubscription ratio**:

> **Oversubscription ratio** = (Total downlink bandwidth to servers) ÷ (Total uplink bandwidth to spines)

Suppose a leaf switch has 32 ports of 400 Gbit/s facing GPUs (`12.8 Tbit/s`, terabits per second, in total).

- **3:1 oversubscribed (an example for an ordinary data center leaf):** 10 or 11 uplinks of 400 Gbit/s (`~4.2 Tbit/s`). This works when servers take turns bursting, because average use is low.
- **1:1 non-blocking (AI back-end fabric):** 32 uplinks of 400 Gbit/s (`12.8 Tbit/s`), matching the downlinks port for port. Every GPU on the leaf can send off-rail at full line rate at once, and the uplinks are never the bottleneck.

Now suppose half of those uplinks sit idle. Maybe a cable failed. Maybe the routing protocol put fewer paths into the switch's **Forwarding Information Base (FIB)**, the table it actually forwards from, than there are equal-cost paths. Either way, the 1:1 leaf now behaves as **2:1 oversubscribed**, and every cross-rail collective runs at half speed.

```show
title: Half the uplinks idle turns 1:1 into 2:1
text: A leaf with two GPU ports and two uplinks, before and after it loses half its paths.
simplifies: Two of each instead of 32; the ratio is what counts.
stage:
  nodes:
    spine1: {at: [300, 40], kind: switch}
    spine2: {at: [700, 40], kind: switch}
    leaf0: {at: [500, 200], kind: switch}
    gpuA: {at: [300, 360], kind: host}
    gpuB: {at: [700, 360], kind: host}
  links: [spine1-leaf0, spine2-leaf0, leaf0-gpuA, leaf0-gpuB]
tables:
  "leaf0: FIB next hops":
    columns: [destination, next hops]
    rows:
      - [Rail 1 subnet, "spine1, spine2"]
simulate:
  - caption: 1:1 non-blocking. Both GPUs send off-rail at line rate, one flow per uplink.
    send: [{path: [gpuA, leaf0, spine1], label: line rate, color: "#e8590c"}, {path: [gpuB, leaf0, spine2], label: line rate, color: "#e8590c"}]
  - caption: Both BGP sessions stay Established, but maximum-paths is 1, so the Forwarding Information Base (FIB) holds only one next hop. Nothing looks broken.
    tables: {"leaf0: FIB next hops": {set: [[Rail 1 subnet, spine1 only]]}}
    ports: {leaf0:spine2: {text: "up · 0 packets", tone: muted}}
  - caption: Every cross-rail flow now squeezes into one uplink. The leaf behaves as 2:1 oversubscribed and each collective runs at half speed.
    send: [{path: [gpuA, leaf0, spine1], label: half speed, color: "#e8590c"}, {path: [gpuB, leaf0, spine1], label: half speed, color: "#e8590c"}]
    ports: {leaf0:spine1: {text: congested, tone: bad}}
```

```quiz
question: "A leaf has 32 × 400 Gbit/s downlinks and 32 × 400 Gbit/s uplinks, but BGP installs only 16 paths. What is the effective ratio?"
choices:
  - text: "2:1 oversubscribed"
    correct: true
    why: "Only 16 uplinks carry traffic, half the downlink capacity."
  - text: "1:1, because 32 cables are plugged in"
    why: "Capacity the FIB doesn't use carries nothing; cables alone don't make a fabric non-blocking."
  - text: "1:2, because there are more uplinks than used paths"
    why: "The ratio is downlink over usable uplink bandwidth: 12.8 ÷ 6.4 = 2."
```

## eBGP Clos underlay design (RFC 7938)

A common routing design for large Ethernet fabrics is **External BGP (eBGP)**: BGP between different **Autonomous Systems**, each a group of routers under one routing policy. Request for Comments (RFC) 7938 describes this design, and its §5.2.1 gives the numbering plan:

- **Every leaf gets its own Autonomous System Number (ASN)** — for example, AS 65001 on Leaf 0 and AS 65002 on Leaf 1.
- **All spines in a tier share one ASN** — for example, AS 65100 on every spine. (RFC 7938 calls the spines Tier 1 and the leaves, top-of-rack switches, Tier 3.)

Why this layout? Every BGP route carries an `AS_PATH`, the list of ASNs it has passed through. BGP prevents routing loops by rejecting any route whose `AS_PATH` already contains the router's own ASN. Follow one route. Leaf 0 (AS 65001) advertises a GPU subnet to Spine 1 (AS 65100). Spine 1 prepends `65100` and advertises it to Leaf 1 (AS 65002). If Leaf 1 passes it back up to Spine 2 (also AS 65100), Spine 2 sees `65100` in the `AS_PATH` and drops it. Traffic can't bounce up and down between spines.

Sharing one spine ASN has a second benefit. Leaf 0 learns Leaf 1's subnets from Spine 1 and Spine 2 with the **exact same `AS_PATH`** (`65100 65002`). Equal `AS_PATH`s can both be used, **Equal-Cost Multi-Path (ECMP)** forwarding, once the router's maximum-paths limit is raised above 1.

Spines don't always share an ASN. If they use different ones (say AS 65100 and AS 65101), BGP's default rule refuses to use both paths together. You have to turn on **multipath relaxation** (`multipath-relax`) explicitly. RFC 7938 §6.2 notes that vendors call it "multipath relax" or "multipath multiple-AS".

<details class="deeper"><summary>Going deeper: what "equal" means to FRR's multipath</summary>

BGP's best-path process compares candidate routes attribute by attribute until one wins. With
multipath on, FRRouting (FRR), the routing software on this module's lab switches, stops before the final tie-breakers and asks whether the remaining routes may be
considered equal. Its documentation spells out the default: for routes learned over eBGP, only
routes from neighbors in the same AS count as equal, and "without the knob, the entire AS_PATH must
match".

`bgp bestpath as-path multipath-relax` drops that AS_PATH-contents test, so paths of the same
length through AS 65100 and AS 65101 join one ECMP group. `maximum-paths` then caps how many paths
go into the forwarding table. Other vendors have the same idea under different names; RFC 7938
§6.2 lists "multipath relax" and "multipath multiple-AS".

</details>

```show
title: One spine ASN stops loops and allows ECMP
text: Leaf 0 (AS 65001) advertises a GPU subnet; both spines are AS 65100; Leaf 1 is AS 65002.
simplifies: One prefix and two spines; keepalives and the other leaf's routes are not shown.
stage:
  nodes:
    spine1: {at: [500, 40], kind: router, label: AS 65100}
    spine2: {at: [500, 360], kind: router, label: AS 65100}
    leaf0: {at: [150, 200], kind: router, label: AS 65001}
    leaf1: {at: [850, 200], kind: router, label: AS 65002}
  links: [leaf0-spine1, leaf0-spine2, leaf1-spine1, leaf1-spine2]
tables:
  "leaf1: rail 0 subnet":
    columns: [via, AS_PATH]
    rows: []
simulate:
  - caption: Leaf 0 advertises its GPU subnet. spine1 prepends 65100 and passes it on.
    send:
      - path: [leaf0, spine1, leaf1]
        label: UPDATE
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE, NLRI: rail 0 subnet, AS_PATH: 65100 65001}
        tag: [NLRI, AS_PATH]
    tables: {"leaf1: rail 0 subnet": {set: [[spine1, 65100 65001]]}}
  - caption: spine2 sends the same route with the same AS_PATH. Equal paths, so with maximum-paths above 1 Leaf 1 installs both for ECMP.
    send:
      - path: [leaf0, spine2, leaf1]
        label: UPDATE
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE, NLRI: rail 0 subnet, AS_PATH: 65100 65001}
        tag: [NLRI, AS_PATH]
    tables: {"leaf1: rail 0 subnet": {set: [[spine2, 65100 65001]]}}
  - caption: Leaf 1 re-advertises the route, prepending 65002. spine2 finds its own ASN, 65100, already in the AS_PATH and drops it, so traffic can't bounce between spines.
    send:
      - path: [leaf1, spine2]
        label: UPDATE
        color: "#c92a2a"
        drop: "own AS 65100 in AS_PATH"
        pdu: {proto: BGP UPDATE, NLRI: rail 0 subnet, AS_PATH: 65002 65100 65001}
        new: [AS_PATH]
```

```quiz
question: "Why does spine2 reject the route Leaf 1 re-advertises?"
choices:
  - text: "Its own ASN, 65100, is already in the AS_PATH, so accepting it would form a loop"
    correct: true
    why: "eBGP loop prevention; all spines sharing 65100 makes every leaf-spine-leaf-spine bounce look like a loop."
  - text: "Leaf 1 isn't allowed to advertise routes it didn't originate"
    why: "eBGP routers re-advertise learned routes all the time; the AS_PATH check is what stops this one."
  - text: "The AS_PATH is too long"
    why: "Length decides best path, not acceptance; a route with your own ASN is rejected outright."
```

```quiz
question: "Spine 1 is AS 65100 and spine 2 is AS 65101. What happens to ECMP on a leaf without multipath-relax?"
choices:
  - text: "Only one path is installed, because the AS_PATHs differ even though they are the same length"
    correct: true
    why: "Default BGP multipath needs identical AS_PATHs; multipath-relax accepts equal length."
  - text: "Both paths are installed as long as maximum-paths is above 1"
    why: "maximum-paths is necessary but not enough when the AS_PATHs differ."
  - text: "The leaf rejects both routes as loops"
    why: "Neither path contains the leaf's own ASN, so both are valid; only one is used."
```

## Seen in a running lab

In `ai-cluster-fabrics`, once all three tasks are done, compare a same-rail and a cross-rail path
from `srv1`'s GPU 0 (`192.168.1.10`, Rail 0):

```text
srv1$ traceroute -n -s 192.168.1.10 192.168.2.10
...
 1  192.168.1.1  0.044 ms  0.014 ms  0.036 ms
 2  192.168.2.10  0.033 ms  0.012 ms  0.017 ms
srv1$ traceroute -n -q 1 -z 1.1 -s 192.168.1.10 192.168.4.10
...
 1  192.168.1.1  0.053 ms
 2  10.0.2.1  0.066 ms
 3  10.0.4.0  0.089 ms
 4  192.168.4.10  0.107 ms
```

GPU 0 to GPU 0 on `srv2` stays on Rail 0's leaf, as the rail design intends. GPU 0 to `srv2`'s
GPU 1 (Rail 1) climbs to a spine (`10.0.2.1`, `spine2`) and comes down through `leaf2`
(`10.0.4.0`): two extra switch hops.

Why the odd options on the second trace? It sends one probe per hop (`-q 1`), 1.1 s apart
(`-z 1.1`). In a plain run, with many probes in flight at once, several hops showed `*`. Linux
rate-limits the Internet Control Message Protocol (ICMP) replies traceroute relies on: Time
Exceeded from each hop, and Destination Unreachable from the destination. Both types are in the
default `net.ipv4.icmp_ratemask` (6168), and `net.ipv4.icmp_ratelimit` is 1000 (milliseconds).
Those are the kernel defaults, and the lab nodes keep them.

Here the probe went via `spine2`. Another flow may hash to `spine1`, because `leaf1` holds both:

```text
leaf1# show bgp ipv4 unicast 192.168.4.0/24
BGP routing table entry for 192.168.4.0/24, version 6
Paths: (2 available, best #1, table default)
...
  65100 65002
    10.0.1.1 from 10.0.1.1 (10.255.0.101)
      Origin IGP, valid, external, multipath, best (Older Path)
...
  65100 65002
    10.0.2.1 from 10.0.2.1 (10.255.0.102)
      Origin IGP, valid, external, multipath
...
leaf1# show ip route 192.168.4.0/24
Routing entry for 192.168.4.0/24
  Known via "bgp", distance 20, metric 0, best
...
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1
```

Both spines share AS 65100, so the two paths have the identical `AS_PATH` `65100 65002` and are
both marked `multipath` with no relax knob needed. `best (Older Path)` only names the path BGP would
pick alone; the route table installs both spines as equal next hops.

## What goes wrong and how you'd see it

- **Front-end route leakage:** A GPU server without per-NIC policy routing sends back-end packets to its front-end default gateway. Pings sourced from a GPU address time out silently, because the front-end router has no route to the GPU subnet. Traces show the front-end router instead of the rail leaf.
- **Asymmetric black hole:** One leaf learns remote GPU subnets from the spines but never advertises its own. Requests cross the spines, but the replies are dropped, because nobody has a route back.
- **Hidden 2:1 oversubscription:** All BGP sessions are Established, yet the leaf's BGP multipath limit is left at `1`, or `multipath-relax` is missing across different spine ASNs. Only one spine uplink appears as a next hop in the FIB. Cross-rail capacity is cut in half, and the other spines carry zero packets.

```show
title: An asymmetric black hole
text: leaf1 learns Rail 0's subnet but never advertises its own.
simplifies: Two leaves and one spine; ping shown as one request and its lost reply.
stage:
  nodes:
    spine1: {at: [500, 40], kind: router}
    leaf0: {at: [250, 200], kind: router}
    leaf1: {at: [750, 200], kind: router}
    gpuA: {at: [250, 360], kind: host}
    gpuC: {at: [750, 360], kind: host}
  links: [spine1-leaf0, spine1-leaf1, leaf0-gpuA, leaf1-gpuC]
simulate:
  - caption: gpuC pings gpuA. leaf1 has a route for Rail 0's subnet, so the request crosses the spine and arrives.
    send: [{path: [gpuC, leaf1, spine1, leaf0, gpuA], label: echo request, color: "#e8590c"}]
  - caption: gpuA replies with destination gpuC. Nobody ever advertised gpuC's subnet, so the spine has no route and drops it.
    send: [{path: [gpuA, leaf0, spine1], label: echo reply, color: "#c2255c", drop: "no route to gpuC's subnet"}]
  - caption: Every BGP session is Established and one direction works, which is why this fault hides. Check what each leaf advertises, not just what it learns.
```

```quiz
question: "All BGP sessions on a leaf are Established, yet only one spine uplink ever carries traffic. What is the likely cause?"
choices:
  - text: "maximum-paths left at 1, or multipath-relax missing across different spine ASNs"
    correct: true
    why: "Sessions being up says nothing about how many paths the FIB uses."
  - text: "A missing source-address rule on the GPU server"
    why: "That leaks traffic out the front end; it doesn't change which uplink the leaf uses."
  - text: "The other spines' links are physically down"
    why: "Then their BGP sessions wouldn't be Established."
```

## Check your understanding

1. In a ring all-reduce across 8 GPUs where each GPU holds 1 GB of gradients, how much data does each GPU transmit in total across both phases?

   <details class="deeper"><summary>Answer</summary>

   Each GPU splits its 1 GB into 8 slices of 125 MB. It sends 7 slices during scatter-reduce (875 MB) and 7 slices during all-gather (875 MB), for 1.75 GB total (`2 × (7/8) × 1 GB`).

   </details>

2. Why does a rail-optimized fabric plug GPU 0 from every server into the same leaf switch instead of plugging all 8 GPUs of Server 1 into one top-of-rack switch?

   <details class="deeper"><summary>Answer</summary>

   Distributed training collectives mostly communicate between same-rank GPUs across different servers (GPU 0 to GPU 0, GPU 1 to GPU 1). Putting all GPU 0 ports on one leaf keeps those exchanges 1 hop apart inside that leaf, avoiding spine bandwidth and latency.

   </details>

3. A leaf switch has 16 downlinks of 400 Gbit/s to GPUs and 16 uplinks of 400 Gbit/s to spines, but BGP `maximum-paths` is set to `8`. What is the effective oversubscription ratio for cross-rail traffic?

   <details class="deeper"><summary>Answer</summary>

   2:1 oversubscribed. Even though 16 physical uplinks exist, BGP installs only 8 active paths in the FIB, leaving half the uplink capacity idle.

   </details>

4. Why do spines in an RFC 7938 Clos fabric often share a single ASN, and what extra setting is needed if different spines use different ASNs?

   <details class="deeper"><summary>Answer</summary>

   Sharing one spine ASN prevents routes from looping back through another spine (AS_PATH loop detection) and gives leaves identical AS_PATHs across all spines so standard ECMP works. If spines use different ASNs, leaves must enable `multipath-relax` so BGP accepts equal-length paths with different AS numbers into the ECMP group.

   </details>

## Where you'll see this

- `ai-cluster-fabrics`: build front-end/back-end isolation with host policy routing, bring up an eBGP rail-optimized Clos fabric, and unlock 1:1 non-blocking ECMP.
- `ai-ecmp-elephant-flows`: see how `multipath-relax` unlocks a 4-spine fabric with two spine ASNs, and why static hashing still collides flows.
- `ai-fabric-failover`: see what happens to cross-rail capacity when a spine link fails mid-collective.
- `ai-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Andrew Gibiansky, ["Bringing HPC Techniques to Deep Learning"](https://andrew.gibiansky.com/blog/machine-learning/baidu-allreduce/), written for the Baidu Research blog, February 21, 2017: the single reducer whose cost grows linearly with GPUs, the 300M-parameter / 1.2 GB / 1 GB/s example (1.2 s with two GPUs, 10.8 s with ten), ring allreduce from Patarasuk and Yuan, `baidu-allreduce`, linear scaling on 40 GPUs over InfiniBand (Why one reducer stopped scaling)
- [NCCL tests, PERFORMANCE.md](https://github.com/NVIDIA/nccl-tests/blob/master/doc/PERFORMANCE.md): algorithm and bus bandwidth, the 2(n−1)/n all-reduce factor and (n−1)/n for all-gather and reduce-scatter (ring all-reduce)
- [NVIDIA blog, "Doubling all2all performance with NCCL 2.12"](https://developer.nvidia.com/blog/doubling-all2all-performance-with-nvidia-collective-communication-library-2-12/): rail-optimized wiring and PXN (rails)
- [NVIDIA DGX SuperPOD reference architecture (DGX B200), network fabrics](https://docs.nvidia.com/dgx-superpod/reference-architecture-scalable-infrastructure-b200/latest/network-fabrics.html): traffic per rail one hop away inside a scalable unit; traffic between rails crosses the spine layer (rails)
- [NVIDIA DGX H100/H200 user guide, Introduction](https://docs.nvidia.com/dgx/dgxh100-user-guide/introduction-to-dgxh100.html): eight compute ConnectX-7 NICs up to 400 Gbit/s, two dual-port storage and in-band cards (three networks)
- [NVIDIA GB200 NVL72](https://www.nvidia.com/en-us/data-center/gb200-nvl72/): a 72-GPU NVLink domain (three networks)
- [UALink (Wikipedia)](https://en.wikipedia.org/wiki/UALink): an open specification, up to 1,024 accelerators per pod (three networks)
- [UALink Consortium, "UALink Consortium Releases the Ultra Accelerator Link 200G 1.0 Specification" (press release, 8 April 2025)](https://www.businesswire.com/news/home/20250408050548/en/UALink-Consortium-Releases-the-Ultra-Accelerator-Link-200G-1.0-Specification): version 1.0 and its 1,024-accelerator pod (three networks)
- [Linux kernel ip-sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `icmp_ratelimit` and `icmp_ratemask` (traceroute in Seen in a running lab)
- [Linux net/core/fib_rules.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/core/fib_rules.c): `fib_default_rule_pref()`, the priority given to a rule added without one (policy routing fold)
- [RFC 1930 §3](https://www.rfc-editor.org/rfc/rfc1930#section-3): an Autonomous System as a group of routers with one routing policy (eBGP Clos)
- [RFC 7938 §3.2](https://www.rfc-editor.org/rfc/rfc7938#section-3.2): the Clos topology and its tiers (rail-optimized Clos fabrics)
- [RFC 7938 §5.2.1, §6.2](https://www.rfc-editor.org/rfc/rfc7938#section-5.2.1): ASN plan for a Clos fabric; ECMP over multiple ASNs, "multipath relax" (eBGP Clos)
- [RFC 7938 §3.2.2–3.2.3](https://www.rfc-editor.org/rfc/rfc7938#section-3.2.2): oversubscription as downlinks over uplinks (non-blocking capacity)
- [FRR BGP documentation, Route Selection](https://docs.frrouting.org/en/latest/bgp.html): multipath check, `bgp bestpath as-path multipath-relax`, `maximum-paths` (eBGP Clos)
