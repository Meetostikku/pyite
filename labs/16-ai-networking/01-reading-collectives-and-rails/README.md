# Collectives, rails, and non-blocking fabrics

When thousands of Graphics Processing Units (GPUs) train one Artificial Intelligence (AI) model together, they do not work independently. Every few hundred milliseconds, every GPU finishes a computation step and must exchange its results with the rest of the cluster before the next step can begin. This lesson explains the traffic patterns those exchanges create, why AI clusters wire servers into **rails**, and why the back-end fabric is built **1:1 non-blocking** with External Border Gateway Protocol (eBGP).

## Why one slow transfer stalls the entire cluster

An ordinary data center serves thousands of unrelated users. If one web request takes 50 milliseconds instead of 5, one user notices and everyone else is unaffected. An AI training job is the opposite: it is a single synchronized team.

In data-parallel Machine Learning (ML) training, every GPU holds a copy of the model and processes a different batch of training data. At the end of each step, every GPU has computed a list of updates called **gradients**. Before the next step starts, every GPU must sum everyone's gradients so all GPUs keep the exact same model weights. That synchronized exchange is a **collective**.

Because no GPU can start step *N*+1 until the collective finishes, the step time is set by the **straggler** — the single slowest transfer in the whole cluster. Economists call this tail latency. If 999 links finish in 10 milliseconds and one congested link takes 40 milliseconds, 999 GPUs sit completely idle for 30 milliseconds, burning power and expensive compute time waiting on one cable.

## Ring all-reduce step by step

The most common collective in distributed training is **all-reduce**: every GPU starts with its own array of numbers, and every GPU must end up with the element-by-element sum of all arrays.

A naive approach would send every GPU's array to one central server, add them up, and send the result back. That central server's link would immediately become a massive bottleneck. Instead, frameworks use a **ring all-reduce**, which splits each GPU's array into *N* equal slices (for *N* GPUs) and passes slices around a logical ring in two phases:

1. **Scatter-reduce (*N* − 1 steps):** Each GPU sends one slice to its clockwise neighbor and receives a different slice from its counter-clockwise neighbor, adding the incoming slice to its own copy. After *N* − 1 steps, each GPU holds the complete, final sum for *one* slice of the model.
2. **All-gather (*N* − 1 steps):** Each GPU sends its completed slice around the ring without adding anything, simply copying incoming completed slices into place. After *N* − 1 more steps, every GPU holds all *N* completed slices.

```mermaid
flowchart LR
  G0["GPU 0<br/>slice A"] -->|"send A"| G1["GPU 1<br/>adds A"]
  G1 -->|"send A+B"| G2["GPU 2<br/>adds A+B"]
  G2 -->|"send A+B+C"| G3["GPU 3<br/>final sum"]
  G3 -->|"all-gather"| G0
```

**Worked example.** Suppose four GPUs each hold a 1-gigabyte (GB) gradient array. Each GPU splits its array into four 250-megabyte (MB) slices. In scatter-reduce, each GPU sends 3 slices (`3 × 250 MB = 750 MB`). In all-gather, each GPU sends 3 more slices (`750 MB`). Each GPU transmits `1.5 GB` total (`2 × (N − 1) / N × size`), regardless of how many GPUs join the ring! As *N* grows from 4 to 1,024, the data per GPU approaches `2 × model size` — bandwidth-optimal, as long as every link in the ring runs at the same full speed.

Not every collective is a tidy ring. Mixture-of-Experts (MoE) models use **all-to-all** exchanges, where every GPU sends a distinct chunk of data to every other GPU at the same time. All-to-all traffic cannot stay on one neighbor link; it floods across the spine tier, creating sudden many-to-one bursts called **incast**.

## Three separate networks in one GPU server

A modern AI server with eight GPUs does not plug all traffic into one shared switch. It separates traffic into three distinct domains so heavy background jobs never interfere with synchronized collectives:

| Network domain | What it carries | Typical interconnect | Scope |
|---|---|---|---|
| **Scale-up** | GPU-to-GPU memory traffic *inside* one server (or a tight rack) | Proprietary high-speed bus (e.g., NVLink, UALink) | 8–72 GPUs |
| **Scale-out (back-end)** | GPU-to-GPU collectives *between* servers | Dedicated 400 Gbit/s Ethernet or InfiniBand NIC per GPU | Hundreds to tens of thousands of GPUs |
| **Front-end** | User logins, job scheduling, dataset reads, checkpoint writes | 1–2 standard Ethernet NICs (25–100 Gbit/s) | Cluster-wide management and storage |

On a Linux GPU server with one front-end Network Interface Card (NIC) and eight back-end NICs, routing needs special care. A Linux kernel has only one `main` routing table and one default gateway (usually pointing to the front-end network). Without **Policy-Based Routing (PBR)**, packets originating from a back-end GPU address would match the default route and leak out the front-end NIC, where the front-end router has no path to the GPU fabric. Each GPU NIC therefore gets its own routing table and a source-address rule pinning its traffic strictly to its own back-end leaf.

## Rail-optimized Clos fabrics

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

Why does this pay off? Collective libraries arrange rings so that GPU 0 on Server 1 talks to GPU 0 on Server 2, GPU 1 talks to GPU 1, and so on. Because all GPU 0 ports sit on Leaf 0, that entire ring crosses **one switch hop** inside Leaf 0 and never climbs to a spine. Meanwhile, GPUs *inside* Server 1 talk to each other over the internal scale-up bus. Only cross-rail traffic (such as an all-to-all exchange, or traffic rerouting around a failed rail link) climbs to the spine tier.

## Non-blocking capacity and oversubscription

Even with rails, cross-rail collectives and multi-pod rings do cross the spines, and when they do, every GPU transmits at the exact same moment. That is why AI fabrics measure **oversubscription ratio**:

> **Oversubscription ratio** = (Total downlink bandwidth to servers) ÷ (Total uplink bandwidth to spines)

Suppose a leaf switch has 32 ports of 400 gigabits per second (Gbit/s) facing GPUs (`12.8 Tbit/s` total).

- **3:1 oversubscribed (enterprise data center):** 10 or 11 uplinks of 400 Gbit/s (`~4.2 Tbit/s`). Works well when servers take turns bursting, because average utilization is low.
- **1:1 non-blocking (AI back-end fabric):** 32 uplinks of 400 Gbit/s (`12.8 Tbit/s`), matching downlink capacity port for port. Every GPU on the leaf can send off-rail at line rate simultaneously without the leaf's uplinks becoming a bottleneck.

If half of those uplinks sit idle — whether because a cable failed or because the routing protocol installed only one path instead of all equal-cost paths — a 1:1 non-blocking leaf instantly degrades into a **2:1 oversubscribed** bottleneck. Every cross-rail collective immediately slows down to half speed.

## eBGP Clos underlay design (RFC 7938)

Most large Ethernet AI fabrics use **eBGP** (Border Gateway Protocol between different Autonomous Systems) as the underlay routing protocol, following Request for Comments (RFC) 7938:

- **Every leaf gets its own Autonomous System Number (ASN)** — for example, AS 65001 on Leaf 0 and AS 65002 on Leaf 1.
- **All spines in a tier share one ASN** — for example, AS 65100 on every spine.

Why this specific ASN layout? BGP prevents routing loops by rejecting any route whose `AS_PATH` already contains the router's own ASN. When Leaf 0 (AS 65001) advertises a GPU subnet to Spine 1 (AS 65100), Spine 1 prepends `65100` and advertises it to Leaf 1 (AS 65002). If Leaf 1 echoes it back to Spine 2 (also AS 65100), Spine 2 sees `65100` in the `AS_PATH` and drops it, stopping traffic from bouncing up and down between spines.

Sharing one spine ASN has a second benefit: Leaf 0 learns Leaf 1's subnets from Spine 1 and Spine 2 with the **exact same `AS_PATH`** (`65100 65002`). Equal `AS_PATH`s are eligible for **Equal-Cost Multi-Path (ECMP)** forwarding once the router's maximum-paths limit is raised above 1. If spines use different ASNs (for example, AS 65100 and AS 65101 across spine planes), BGP's default best-path rule refuses to install both paths together unless **multipath relaxation** (`multipath-relax`, RFC 7938 §5.2.3) is explicitly enabled.

## What goes wrong and how you'd see it

- **Front-end route leakage:** A GPU server missing per-NIC policy routing sends back-end packets to its front-end default gateway. Pings sourced from a GPU address time out silently (the front-end router has no return route to the GPU subnet), and traces show the front-end router instead of the rail leaf.
- **Asymmetric black hole:** One leaf learns remote GPU subnets from the spines but forgets to advertise its own subnets. Forward packets cross the spines, but the remote leaf drops replies because it has no return route.
- **Hidden 2:1 oversubscription:** All BGP sessions are Established, yet the leaf's BGP multipath limit is left at `1` (or `multipath-relax` is missing across different spine ASNs). Only one spine uplink appears as an active nexthop in the Forwarding Information Base (FIB), cutting cross-rail bisection bandwidth in half while the other spines carry zero packets.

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
- `ai-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
