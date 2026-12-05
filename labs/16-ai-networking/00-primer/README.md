# AI cluster network basics

Training a large artificial intelligence (AI) model takes thousands of processors working on one
job for weeks, and they spend a large share of that time talking to each other. The network that
carries that talk decides how fast the whole job runs. This module builds and breaks such a network.
This lesson comes first: the ideas the labs then show you live, with no commands.

## A training job is a team that waits for its slowest member

Machine learning (ML) training runs on **Graphics Processing Units (GPUs)**, processors built to do
huge numbers of sums at once. One GPU is far too slow for a large model, so the work is split across
many, often eight per server and hundreds or thousands of servers.

The job runs in steps. Each GPU computes on its own share of the data, then all of them **exchange
results** so that every GPU ends the step with the same updated model. Only then can the next step
start. That exchange is a **collective**: everyone takes part, and nobody can move on until it's
finished.

So the job runs at the pace of the **slowest** transfer in each exchange. If one link is congested
and one GPU's data arrives late, thousands of GPUs sit idle waiting for it. An ordinary data center
cares about average performance across many unrelated users; an AI cluster cares about the worst
case, every step, because one slow path stalls everyone.

Think of a relay team where the next leg can't start until every runner of this leg has finished.
Making most runners faster helps nothing if one is held up.

## All-reduce: what the exchange looks like

The most common collective is **all-reduce**: every GPU holds a list of numbers, and every GPU must
end up with the sum of all the lists. A simple way to do it is a **ring**. Each GPU sends a slice to
its neighbour, which adds its own and passes it on, round and round, until every slice has visited
every GPU.

```mermaid
flowchart TD
  G0["GPU 0"] --> G1["GPU 1"]
  G1 --> G2["GPU 2"]
  G2 --> G3["GPU 3"]
  G3 --> G0
```

For the network, that traffic is unusual in three ways:

- **Big**: each exchange moves gigabytes, so each connection is a long, fast stream, an **elephant
  flow**, rather than millions of small ones.
- **Few**: a handful of connections per GPU, which matters for load balancing below.
- **Synchronised**: every GPU starts sending at the same moment, so the whole fabric goes from quiet
  to full in microseconds.

## Two networks: front end and back end

A GPU server usually connects to two separate networks:

- The **front-end network** is an ordinary data center network: users, storage, management,
  loading the training data. One or two network cards per server.
- The **back-end network** carries only GPU-to-GPU traffic. Each GPU gets its own network
  interface card (NIC), commonly 400 gigabits per second, so a server with eight GPUs has eight
  back-end ports.

Inside a server, GPUs also talk over a fast internal link that never touches Ethernet. This module
is about the back-end network between servers, sometimes called the **scale-out** network.

Keeping the two apart means a large data copy on the front end can never slow a collective on the
back end, and the back end can be built for one kind of traffic.

## Rails and non-blocking fabrics

The back end is usually a leaf-and-spine fabric like the data center module's, with one twist. GPU 0
in every server plugs into the same leaf, GPU 1 in every server into the next leaf, and so on. Each
of those leaves, with the GPUs on it, is a **rail**. Training software arranges the work so most
exchanges are between GPUs with the same number in different servers, so that traffic crosses one
leaf and never climbs to the spines. This is a **rail-optimized** design.

```mermaid
flowchart TD
  L0["leaf: rail 0"] --- A0["server 1, GPU 0"]
  L0 --- B0["server 2, GPU 0"]
  L1["leaf: rail 1"] --- A1["server 1, GPU 1"]
  L1 --- B1["server 2, GPU 1"]
  L0 --- S["spines"]
  L1 --- S
```

Traffic that does leave a rail climbs to the spines, and there the fabric must not be the
bottleneck. A **non-blocking** fabric gives every leaf as much capacity up to the spines as down to
its GPUs: a leaf with 32 ports of 400 gigabits per second to GPUs has 32 ports of 400 to spines. An
ordinary data center often has three times more capacity down than up, betting that not everyone
sends at once. A training job is exactly everyone sending at once.

## Spreading the load: ECMP and elephants

Between two leaves there are many equal paths, one through each spine. Routers spread traffic over
them with **Equal-Cost Multi-Path (ECMP)**: they compute a hash, a scrambled number, from each
packet's **5-tuple**, the source and destination addresses, the protocol and the two ports. Every
packet of one connection gets the same hash, so it takes the same path and arrives in order.

That works beautifully for millions of small flows: they average out. It works badly for a few
elephants. With four uplinks and four big flows, the chance that the hash puts each flow on its own
uplink is only about one in eleven. Usually two flows share one link and each gets half its speed,
while another link sits idle, and the collective waits for the slow pair.

Two related troubles:

- **Polarization**: if every tier of the fabric uses the same hash, the choice made at the leaf
  repeats at the spine, and some paths are never used at all.
- **Low entropy**: the hash needs variety in its inputs, its **entropy**. Few flows between few
  addresses give it little to work with. Changing the source port per flow adds some.

Fabrics go further with ideas the labs explain: moving a flow to another path during a pause in
it, a **flowlet**, without reordering it; **dynamic load balancing**, where the switch picks the
least busy link rather than a fixed hash; and **packet spraying**, spreading every packet of a flow
across all paths and letting the receiver reorder them.

## Lossless transport: pausing and marking

GPUs exchange data with **Remote Direct Memory Access (RDMA)**: the network card writes straight into
the other machine's memory, with no operating system in the way. On Ethernet this runs as **RDMA over
Converged Ethernet (RoCE)**, whose version 2 rides in User Datagram Protocol (UDP) packets to port
4791.

RoCE's weak spot is loss. Its usual recovery resends everything from the lost packet onward, so a
single drop can cost a burst of resends and a stalled collective. AI fabrics therefore try hard to
never drop a packet because of congestion. Two tools do it, and the labs weigh one against the other.

**Priority Flow Control (PFC)** lets a switch whose buffer is nearly full send a **pause** frame to the
port feeding it: "stop sending this class for a moment". No buffer overflows, so nothing is dropped.
But the pause also stops innocent traffic queued behind it, it can spread backwards from switch to
switch, a **pause storm**, and in rare loops it can freeze traffic for good, a **deadlock**.

**Explicit Congestion Notification (ECN)** acts earlier and more gently. When a switch's queue passes
a threshold, it marks packets Congestion Experienced (`CE`) in two bits of the Internet Protocol (IP) header instead of
dropping them. The receiving card sends a small **congestion notification packet** back to the
sender, which slows down, then speeds up again when the marks stop. The usual scheme for doing this
on RoCE is **Data Center Quantized Congestion Notification (DCQCN)**.

```mermaid
sequenceDiagram
  participant S as sender GPU
  participant SW as switch
  participant R as receiver GPU
  S->>SW: data, marked ECN-capable
  Note over SW: queue passes threshold
  SW->>R: data, marked congestion experienced
  R->>S: congestion notification packet
  Note over S: slows down, then recovers
```

The usual design uses both: ECN to slow senders down early and often, and PFC as a last-resort
safety net that should rarely fire.

**A note on the lab.** PYITE's routers run in containers on ordinary Linux. They carry real
Ethernet and IP traffic, but have no RDMA cards, no RoCE and no PFC. The labs build the fabric
design, the hashing and the ECN marking for real, show PFC and RDMA as diagrams, and say where real
hardware behaves differently.

## Failures and fast failover

In a cluster of thousands of links, some link is always about to fail. When one does, every flow
on it stops, and with it every collective those flows belong to, so the whole job stalls until
traffic moves to another path. Speed of detection is everything.

Two pieces of the design help:

- **BGP unnumbered**: the Border Gateway Protocol (BGP) is the routing protocol most large fabrics
  use. Unnumbered sessions run over each link's IPv6 link-local address, which every interface
  creates for itself, and carry IPv4 routes with an IPv6 next hop. No address plan per link, so
  thousands of links are easy to build, and easy to rebuild the same way.
- **Bidirectional Forwarding Detection (BFD)**: a tiny hello exchanged every few milliseconds, so a
  dead link is noticed in a fraction of a second rather than the seconds a routing protocol would
  take on its own.

## Check your understanding

1. A training job runs on 1,000 GPUs, and one leaf-to-spine link is running at half speed. Why can
   that slow the whole job, not just the GPUs using that link?

   <details class="deeper"><summary>Answer</summary>

   Every step ends with a collective that waits for all its transfers. The flows on the slow link
   finish last, and every other GPU waits for them before the next step starts.

   </details>

2. A leaf has 32 ports of 400 gigabits per second to GPUs and 16 to the spines. Is it non-blocking?
   What does that mean for a training job?

   <details class="deeper"><summary>Answer</summary>

   No: it has half as much capacity up as down. When every GPU on the leaf sends off the rail at
   once, as a collective does, they get at most half their speed.

   </details>

3. Why does ECMP hashing that works well for web traffic work badly for all-reduce traffic?

   <details class="deeper"><summary>Answer</summary>

   Web traffic is millions of small flows that average out over the paths. All-reduce is a few huge
   flows, and a hash puts some of them on the same link while others stay idle.

   </details>

4. Both PFC and ECN respond to a filling buffer. What does each do, and why is PFC kept as a last
   resort?

   <details class="deeper"><summary>Answer</summary>

   PFC pauses the sending port; ECN marks packets so the sender slows down. A pause also stops
   unrelated traffic and can spread through the fabric, so it's better if ECN keeps queues short
   enough that PFC rarely fires.

   </details>

## Where you'll see this

- `ai-reading-collectives-and-rails`: ring all-reduce step by step, scale-up vs scale-out, rail geometry, and eBGP Clos design.
- `ai-cluster-fabrics`: front end and back end, rails, non-blocking capacity and all-reduce traffic.
- `ai-reading-ecmp-and-load-balancing`: birthday-paradox collision math, RoCEv2 entropy, hash polarization, flowlets, DLB, and packet spraying.
- `ai-ecmp-elephant-flows`: 5-tuple hashing, polarization, entropy, flowlets and elephant flows.
- `ai-reading-lossless-ethernet-ecn-dcqcn`: IP ECN codepoints, congestion feedback, early detection marking curves, DCQCN, and PFC trade-offs.
- `ai-congestion-ecn`: ECN marking thresholds, DCQCN and what PFC trades away.
- `ai-fabric-failover`: BGP unnumbered, BFD and what a failed link does to a collective.
- `ai-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
