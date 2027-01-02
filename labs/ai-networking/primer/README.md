# AI cluster network basics

## Introduction

**What this module is about.** Training a large artificial intelligence (AI) model takes thousands of processors working on one
job for weeks, and they spend a large share of that time talking to each other. The network that
carries that talk decides how fast the whole job runs. This module builds and breaks such a network.
This lesson comes first: the ideas the labs then show you live, with no commands.

**The problem it solves.** An ordinary data center network serves many unrelated users and is
judged on its average. A training cluster is one job, and every processor in it waits at the end of
each step until the last piece of data has arrived. So the network has to be good in its worst case,
every step, not just on average. The first section below explains why, and the rest of the lesson
is the set of designs built around that one demand.

**Where it came from.** Most of the pieces are older than the AI boom, and each was first built for
another problem. The ring all-reduce, the usual way the processors swap results, came from parallel
computing: Pitch Patarasuk and Xin Yuan of Florida State University worked the ring out for
clusters of workstations ([Patarasuk and Yuan](https://www.cs.fsu.edu/~xyuan/paper/09jpdc.pdf)). Andrew Gibiansky, writing for Baidu Research in 2017, brought it to a
deep learning audience; the same post explains why he left asynchronous training aside
([Gibiansky, 2017](https://andrew.gibiansky.com/blog/machine-learning/baidu-allreduce/)). Uber soon built the ring into a tool called Horovod, named after a Russian folk dance in which
people link arms in a circle ([Sergeev and Del Balso, 2018](https://arxiv.org/abs/1802.05799)).

The leaf-and-spine shape is older still. In 1953 Charles Clos, writing in the Bell System's technical journal, asked how
to connect any idle caller to any idle line with fewer crosspoints than one big square switch needs. His
answer was several stages of small switches with enough ways through the middle ([Clos, 1953](https://archive.org/details/bstj32-2-406)). In 2008 three
researchers at the University of California San Diego applied the same thought to data centers
([Al-Fares et al., 2008](http://ccr.sigcomm.org/online/files/p63-alfares.pdf)). That is the design in this module, and cost was the aim both times.

The two ideas that make a training network different came later. Alibaba's paper credits NVIDIA with the
rail-optimized idea, which wires the same-numbered processor of every server to the same switch
([Qian et al., 2024](https://ennanzhai.github.io/pub/sigcomm24-hpn.pdf)). Meta's engineers described their reasons for two separate networks, one for
the training traffic and one for everything else, in 2024
([Gangidi et al., 2024](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf)).

**Where it's used today.** Meta says its AI networks connect tens of thousands of Graphics
Processing Units (GPUs), the processors that do the training, and that they trained large models such as
Llama 3.1 405B. It runs most of its AI capacity on Ethernet, with the Remote Direct Memory Access
(RDMA) transport this module meets later ([Gangidi and Zeng, 2024](https://engineering.fb.com/2024/08/05/data-center-engineering/roce-network-distributed-ai-training-at-scale/)). Alibaba's training network
joins 15,000 GPUs in two tiers of switches and had been in wide use in its cloud for over eight
months when its paper appeared. The same paper puts the clusters that other large providers offer
at 10,000 to 30,000 GPUs each ([Qian et al., 2024, §2.4 and §12](https://ennanzhai.github.io/pub/sigcomm24-hpn.pdf)).

**Where this lesson fits.** This is the first lesson of the AI cluster networking module, and it
needs no commands. It gives the whole picture once: the collective, the two networks, rails, load
balancing, lossless transport and fast failover. Each idea then gets a reading lesson and a lab of
its own, starting with `ai-reading-collectives-and-rails` and `ai-cluster-fabrics`; the list at the
end, "Where you'll see this", names them all.

## Before you start

- **General networking:** IP addresses, switches and routers, and what the Transmission Control Protocol (TCP)
  and User Datagram Protocol (UDP) ports are for.
- **Leaf-and-spine fabrics:** the data center module's basic picture, where every **leaf** switch, which servers
  plug into, connects to every **spine** switch, which joins the leaves.
- **Routing in outline:** a routing protocol tells routers which paths exist. You don't need to know the Border
  Gateway Protocol (BGP) in detail.
- You need no background in machine learning or GPUs. The terms are explained as they come up.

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

You could drop the rule that everyone waits. People have tried: in **asynchronous** training each GPU
uses whatever updates have arrived and carries on. Such training can be hard to debug, and some models
end up worse for it ([Gibiansky, 2017](https://andrew.gibiansky.com/blog/machine-learning/baidu-allreduce/)).

So the usual bargain is to keep the training simple and ask the network for something hard: not
a good average, but a good worst case.

```show
title: One slow link stalls every GPU
text: Step through the end of one training step, when every GPU must finish its exchange.
simplifies: Three GPUs and one spine; a real job has thousands of GPUs and the exchange is a collective, shown next.
stage:
  nodes:
    spine1: {at: [500, 40], kind: switch}
    leaf1: {at: [250, 200], kind: switch}
    leaf2: {at: [750, 200], kind: switch}
    gpu0: {at: [150, 360], kind: host}
    gpu1: {at: [350, 360], kind: host}
    gpu2: {at: [750, 360], kind: host}
  links: [spine1-leaf1, spine1-leaf2, leaf1-gpu0, leaf1-gpu1, leaf2-gpu2]
start:
  ports: {spine1:leaf2: {text: half speed, tone: warn}}
simulate:
  - caption: Every GPU finishes computing on its share of the data at about the same moment and starts sending its results.
    send:
      - {path: [gpu0, leaf1, gpu1], label: results, color: "#e8590c"}
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: results, color: "#e8590c", speed: 0.5}
  - caption: gpu0's transfer finishes quickly inside one leaf. gpu1's crosses the half-speed link and is still arriving.
    ports: {gpu0:leaf1: {text: "done · waiting", tone: muted}, gpu1:leaf1: {text: sending, tone: warn}}
  - caption: Nobody can start the next step until every transfer is done, so gpu0 and gpu2 sit idle as well. One slow path sets the pace for the whole job.
    ports: {gpu2:leaf2: {text: "waiting", tone: muted}}
```

```quiz
question: "Why does an AI cluster care about the worst-case path rather than the average?"
choices:
  - text: "Every step ends with an exchange that all GPUs must finish, so the slowest transfer delays everyone"
    correct: true
    why: "The collective is a barrier: no GPU moves on until the last transfer arrives."
  - text: "Training traffic is small, so averages are meaningless"
    why: "It's the opposite, huge transfers; the issue is that they're synchronized, not small."
  - text: "Each GPU belongs to a different user, so fairness matters"
    why: "All the GPUs work on one job; that's exactly why one slow one holds the rest back."
```

### When a cloud network met a training job

Alibaba Cloud's data centers were built for general cloud computing: millions of flows, each steady
and using under 20% of its network card. In 2024 its engineers described what happened when they
trained large language models on that design, and the network they built instead. The figures in this
section are theirs (Qian et al. 2024, §1 and §2.2, see Reference).

Each GPU in a training host opens only a few dozen to a few hundred connections. In each step's
exchange they burst to the full 400 Gbit/s of its network card for seconds at a time. **Equal-Cost Multi-Path (ECMP)**
routing, which hashes each flow onto one of several equal links, balances millions of small flows
well but not a handful of huge ones, and Alibaba saw repeated load imbalance from it.

Training was also more fragile. Because every GPU waits for every other, the worst damage came from the failure of
a single top-of-rack (ToR) switch, and a fault cost the company 20 times more in training than in
general cloud computing.

**Alibaba's decision was a network designed for training: each server wired to two ToR switches
instead of one, and a two-tier, dual-plane fabric for 15,000 GPUs that leaves hashing far fewer
choices to get wrong.** After more than eight months in production it reported no ToR-related
single-point failure, and training throughput 14.9% higher than on its traditional network (§1). The
rest of this lesson takes those ideas in turn: the exchange, the separate networks, rails, load
sharing, lossless transport and failover.

```show
title: A cloud network under a training job
text: Step through what Alibaba saw on its traditional design, then what it changed.
simplifies: One server, two top-of-rack switches and two uplinks stand for a cluster of thousands of GPUs; the dual-plane fabric above the racks is not drawn.
stage:
  nodes:
    agg1: {at: [300, 40], kind: switch}
    agg2: {at: [700, 40], kind: switch}
    tor1: {at: [300, 200], kind: switch, label: ToR}
    tor2: {at: [700, 200], kind: switch, label: second ToR}
    gpu: {at: [500, 370], kind: host, label: 8-GPU server}
  links: [tor1-agg1, tor1-agg2, tor2-agg1, tor2-agg2, gpu-tor1, gpu-tor2]
start:
  links: {gpu:tor2: down}
  ports: {tor2:gpu: {text: not cabled, tone: muted}}
simulate:
  - caption: General cloud traffic is millions of small, steady flows. Hashing spreads them evenly over tor1's two uplinks.
    send:
      - {path: [gpu, tor1, agg1], label: many small flows, color: "#868e96"}
      - {path: [gpu, tor1, agg2], label: many small flows, color: "#868e96"}
  - caption: A training step instead sends a few flows, each bursting to 400 Gbit/s. Two hash onto the same uplink, which is overloaded, while the other carries little.
    send:
      - {path: [gpu, tor1, agg1], label: "400G flow", color: "#e8590c"}
      - {path: [gpu, tor1, agg1], label: "400G flow", color: "#c92a2a", at: 0.3}
    ports: {tor1:agg1: {text: overloaded, tone: bad}, tor1:agg2: {text: idle, tone: muted}}
  - caption: tor1 fails. Every GPU behind it is cut off, and because all GPUs wait for each other, the whole job stops.
    links: {gpu:tor1: down}
    ports: {tor1:agg1: null, tor1:agg2: null, gpu:tor1: {text: ToR failed, tone: bad}}
  - caption: "In the end, Alibaba's new network: each server has a cable to two ToRs, so one failure no longer stops it. Alibaba reported 14.9% higher training throughput."
    links: {gpu:tor2: up}
    ports: {tor2:gpu: {text: still up, tone: ok}}
    send:
      - {path: [gpu, tor2, agg2], label: training traffic, color: "#2b8a3e"}
```

## All-reduce: what the exchange looks like

The collective behind that step is **all-reduce**: every GPU holds a list of numbers, and every GPU must
end up with the sum of all the lists. A simple way to do it is a **ring**. Each GPU sends a slice to
its neighbor, which adds its own and passes it on, round and round, until every slice has visited
every GPU.

```mermaid
flowchart TD
  G0["GPU 0"] --> G1["GPU 1"]
  G1 --> G2["GPU 2"]
  G2 --> G3["GPU 3"]
  G3 --> G0
```

Why bother with a ring? The obvious way is to send every list to one GPU, add them up there, and send
the answer back. But then one GPU's link carries everybody's data, and each GPU you add makes it
slower. In a ring no link carries more than its share, however many GPUs join.

The idea is older than the AI boom: it was first worked out for clusters of workstations (see Introduction).

The ring has a weakness as well. The more GPUs, the more rounds it takes, and every round costs a
little waiting ([Patarasuk and Yuan, §1](https://www.cs.fsu.edu/~xyuan/paper/09jpdc.pdf)).

A **tree**, where sums flow up to a root and back down, is the other common shape. Meta's engineers
note that the training software's communication library chooses between ring and tree from factors
like the number of GPUs and the message size, so don't be surprised if the pattern on the wire
changes when the job does ([Gangidi et al., 2024](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf)).

For the network, that traffic is unusual in three ways:

- **Big**: each exchange moves gigabytes, so each connection is a long, fast stream, an **elephant
  flow**, rather than millions of small ones.
- **Few**: a handful of connections per GPU, which matters for load balancing below.
- **Synchronized**: every GPU starts sending at the same moment, so the whole fabric goes from quiet
  to full in microseconds.

```show
title: A ring all-reduce, one hop at a time
text: Four GPUs each hold a list of numbers; at the end every GPU must hold the sum.
simplifies: Four GPUs and one slice in flight per step; a real ring cuts the list into as many slices as GPUs and moves them all at once.
stage:
  nodes:
    gpu0: {at: [250, 60], kind: host}
    gpu1: {at: [750, 60], kind: host}
    gpu2: {at: [750, 340], kind: host}
    gpu3: {at: [250, 340], kind: host}
  links: [gpu0-gpu1, gpu1-gpu2, gpu2-gpu3, gpu3-gpu0]
tables:
  "slice A":
    columns: [held by, contains]
    rows:
      - [gpu0, "a0"]
simulate:
  - caption: gpu0 sends its part of slice A to its neighbor gpu1, which adds its own part.
    send: [{from: gpu0, to: gpu1, label: "slice A · a0", color: "#e8590c"}]
    tables: {"slice A": {set: [[gpu1, "a0+a1"]]}}
  - caption: gpu1 passes the running sum on, and gpu2 adds its part. Every GPU is doing the same with a different slice at the same moment.
    send: [{from: gpu1, to: gpu2, label: "slice A · a0+a1", color: "#e8590c"}]
    tables: {"slice A": {set: [[gpu2, "a0+a1+a2"]]}}
  - caption: gpu3 adds the last part. Slice A is now the full sum, and it keeps going round so every GPU gets a copy.
    send: [{from: gpu2, to: gpu3, label: "slice A · sum of 3", color: "#e8590c"}]
    tables: {"slice A": {set: [[gpu3, "a0+a1+a2+a3 (done)"]]}}
  - caption: For the network this means a few long, fat streams per GPU, all starting together. The links go from idle to full in microseconds.
    ports: {gpu0:gpu1: {text: full, tone: warn}, gpu1:gpu2: {text: full, tone: warn}, gpu2:gpu3: {text: full, tone: warn}, gpu3:gpu0: {text: full, tone: warn}}
```

```quiz
question: "Which describes all-reduce traffic on the network?"
choices:
  - text: "A few very large flows per GPU that all start at the same moment"
    correct: true
    why: "Big, few and synchronized: exactly the pattern that's hard to load-balance and quick to congest."
  - text: "Millions of small flows that average out over time"
    why: "That's ordinary web or data center traffic; all-reduce is a handful of elephants."
  - text: "One flow per job, between a GPU and a central server"
    why: "A ring all-reduce has no central server; each GPU only talks to its neighbors."
```

## Two networks: front end and back end

A GPU server usually connects to two separate networks:

- The **front-end network** is an ordinary data center network: users, storage, management,
  loading the training data. One or two network cards per server.
- The **back-end network** carries only GPU-to-GPU traffic. Each GPU gets its own network
  interface card (NIC), so a server with eight GPUs has eight back-end ports. One example: NVIDIA's
  own eight-GPU training server has eight single-port ConnectX-7 cards for this network, each up to
  400 gigabits per second (see Reference).

Inside a server, GPUs also talk over a fast internal link that never touches Ethernet. This module
is about the back-end network between servers, sometimes called the **scale-out** network.

Keeping the two apart means a large data copy on the front end can never slow a collective on the
back end, and the back end can be built for one kind of traffic.

Two networks cost more than one, so it is fair to ask why anyone pays for both. Meta's engineers
say their split was mostly driven by expecting the two networks to **evolve
independently**. The two kinds
of traffic also have very different, often conflicting requirements ([Gangidi et al., 2024](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf)). 

The price is a new problem inside each server. It is now connected to two networks, and for every packet it must choose the right one. You'll
meet that problem, and its fix, in the first lab.

```show
title: Two networks, two kinds of traffic
text: One GPU server attached to both networks.
simplifies: One server with one back-end port shown; a real server has eight back-end ports, one per GPU.
stage:
  nodes:
    fe: {at: [250, 60], kind: switch, label: front-end switch}
    be: {at: [750, 60], kind: switch, label: back-end leaf}
    srv1: {at: [500, 220], kind: host, label: GPU server 1}
    storage: {at: [150, 360], kind: host}
    srv2: {at: [850, 360], kind: host, label: GPU server 2}
  links: [fe-srv1, be-srv1, fe-storage, be-srv2]
simulate:
  - caption: Training data arrives over the front end, an ordinary data center network shared with users and storage.
    send: [{path: [storage, fe, srv1], label: training data, color: "#1c7ed6"}]
  - caption: The GPU's results leave on its own back-end card, at 400 gigabits per second, on a network that carries only GPU-to-GPU traffic.
    send: [{path: [srv1, be, srv2], label: all-reduce, color: "#e8590c"}]
  - caption: A huge storage copy fills the front end, and the collective on the back end doesn't notice.
    send: [{path: [storage, fe, srv1], label: big copy, color: "#1c7ed6"}, {path: [srv1, be, srv2], label: all-reduce, color: "#e8590c"}]
    ports: {fe:srv1: {text: busy, tone: warn}, be:srv1: {text: unaffected, tone: ok}}
```

```quiz
question: "Why does a GPU cluster keep the back-end network separate from the front end?"
choices:
  - text: "So bulk front-end traffic like storage copies can never slow a collective, and the back end can be built for one traffic pattern"
    correct: true
    why: "Isolation protects the job's worst case, and a single-purpose network can be tuned for elephant flows."
  - text: "Because GPUs can't use ordinary Ethernet"
    why: "The back end in this module is Ethernet; the separation is about traffic, not technology."
  - text: "To save cost by using slower back-end links"
    why: "Back-end links are the fastest in the building, typically 400 gigabits per second per GPU."
```

## Rails and non-blocking fabrics

The back end is usually a leaf-and-spine fabric like the data center module's, with one twist. GPU 0
in every server plugs into the same leaf, GPU 1 in every server into the next leaf, and so on. Each
of those leaves, with the GPUs on it, is a **rail**. Training software arranges the work so most
exchanges are between GPUs with the same number in different servers, so that traffic crosses one
leaf and never climbs to the spines. This is a **rail-optimized** design.

Why does it work? Alibaba's paper explains. Inside a server, GPUs are joined
by links several times faster than their network cards. So a rail design lets the server do the hop from
one GPU number to another, and uses the network only for the hop from one server to another.

The price is cabling. Each server's cables now fan out to many leaves, and Alibaba reports that its staff made a lot of
wiring mistakes at first ([Qian et al., 2024](https://ennanzhai.github.io/pub/sigcomm24-hpn.pdf)). 

Rails aren't the only good answer, either. Meta's published design instead uses one rack switch as
the leaf for the GPUs in each rack ([Gangidi et al., 2024, §3.3](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf)).

```show
title: Same-numbered GPUs share a leaf, so most traffic never climbs
text: Two servers, two GPUs each, wired rail by rail.
simplifies: Two rails and one spine; a real cluster has eight rails and many spines.
stage:
  nodes:
    spine1: {at: [500, 40], kind: switch}
    rail0: {at: [250, 200], kind: switch, label: "leaf: rail 0"}
    rail1: {at: [750, 200], kind: switch, label: "leaf: rail 1"}
    s1g0: {at: [150, 360], kind: host, label: server 1 GPU 0}
    s2g0: {at: [350, 360], kind: host, label: server 2 GPU 0}
    s1g1: {at: [750, 360], kind: host, label: server 1 GPU 1}
  links: [spine1-rail0, spine1-rail1, rail0-s1g0, rail0-s2g0, rail1-s1g1]
simulate:
  - caption: GPU 0 in server 1 and GPU 0 in server 2 plug into the same leaf, rail 0. Their exchange crosses one switch and never reaches the spine.
    send: [{path: [s1g0, rail0, s2g0], label: same rail, color: "#e8590c"}]
  - caption: Only traffic between different rails climbs to the spine. Training software arranges the work so this is the exception.
    send: [{path: [s1g0, rail0, spine1, rail1, s1g1], label: cross rail, color: "#c2255c"}]
    ports: {spine1:rail0: {text: off-rail only, tone: info}}
```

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
ordinary data center usually gives its top-of-rack switches more capacity down than up, three times
more in the data center module's example, betting that not everyone sends at once. A training job is exactly
everyone sending at once.

### Where the design comes from

The leaf-and-spine shape was designed in 1953 to build telephone exchanges from many small switches, because one
big switch was too expensive. Data centers took it up for the same reason: many small, cheap, identical
switches instead of a few huge, expensive ones. It is often called a **Clos** fabric, after its inventor (see Introduction).

One word in the design is easy to misread. *Non-blocking* means there is enough room for everyone. It does not
mean traffic can't collide. Somebody still has to decide which path each flow takes, and in an
Ethernet fabric that somebody is a simple calculation that knows nothing about load. The next section
is about that calculation.

```show
title: Non-blocking versus oversubscribed, when everyone sends
text: A leaf with two GPU ports down and either two or one spine ports up.
simplifies: Port counts cut down to two GPUs; the ratio is what matters, 32 down and 32 up on a real leaf.
stage:
  nodes:
    spine1: {at: [300, 40], kind: switch}
    spine2: {at: [700, 40], kind: switch}
    leaf1: {at: [500, 200], kind: switch}
    gpu0: {at: [300, 360], kind: host}
    gpu1: {at: [700, 360], kind: host}
  links: [spine1-leaf1, spine2-leaf1, leaf1-gpu0, leaf1-gpu1]
simulate:
  - caption: Non-blocking. Two ports down, two ports up. Both GPUs send off the rail at once and each gets a full uplink.
    send: [{path: [gpu0, leaf1, spine1], label: full speed, color: "#e8590c"}, {path: [gpu1, leaf1, spine2], label: full speed, color: "#e8590c"}]
  - caption: Now one uplink is gone, a 2-to-1 oversubscribed leaf. Fine for web traffic, where not everyone sends at once.
    links: {leaf1:spine2: down}
  - caption: A collective makes everyone send together. Both flows squeeze into one uplink, each at half speed, and the whole job waits for them.
    send: [{path: [gpu0, leaf1, spine1], label: half speed, color: "#e8590c"}, {path: [gpu1, leaf1, spine1], label: half speed, color: "#e8590c"}]
    ports: {leaf1:spine1: {text: congested, tone: bad}}
```

```quiz
question: "In a rail-optimized fabric, which traffic stays below the spines?"
choices:
  - text: "Traffic between GPUs with the same number in different servers"
    correct: true
    why: "All GPU 0s share the rail 0 leaf, so their exchange crosses only that leaf."
  - text: "Traffic between GPUs in the same server"
    why: "That uses the server's internal GPU link and never touches the Ethernet back end at all."
  - text: "All traffic, because rails have no uplinks"
    why: "Rail leaves have uplinks to the spines for the cross-rail traffic that remains."
```

```quiz
question: "Why does an ordinary data center get away with three times more capacity down than up, while a training cluster doesn't?"
choices:
  - text: "Ordinary users rarely all send at once; a collective makes every GPU send at the same moment"
    correct: true
    why: "Oversubscription is a bet on statistics, and synchronized training traffic loses that bet every step."
  - text: "GPUs use bigger packets"
    why: "Packet size doesn't change how many bits per second the uplinks must carry."
  - text: "Training clusters have no spines"
    why: "They do; the non-blocking rule is about leaf-to-spine capacity."
```

## Spreading the load: ECMP and elephants

Between two leaves there are many equal paths, one through each spine. Routers spread traffic over
them with **Equal-Cost Multi-Path (ECMP)**: they compute a hash, a scrambled number, from each
packet's **5-tuple**, the source and destination addresses, the protocol and the two ports. Every
packet of one connection gets the same hash, so it takes the same path and arrives in order.

Why not simply take turns, one packet per path? Some routers did, and packets overtook each other, so the
receiver mistook a late packet for a lost one. The source is a Request for Comments (RFC), one of the
Internet's technical documents ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)). So the designers chose order over
balance. The same document notes the catch. Hashing only spreads evenly when there are many
flows to spread.

That works beautifully for millions of small flows: they average out. It works badly for a few
elephants. With four uplinks and four big flows, the chance that the hash puts each flow on its own
uplink is only about one in eleven (24 good outcomes out of 256, worked out below). Usually two
flows share one link and each gets half its speed, while another link sits idle, and the
collective waits for the slow pair.

<details class="deeper"><summary>Going deeper: where "one in eleven" comes from</summary>

Treat the hash as a fair four-sided die that each flow rolls once. The first flow can land
anywhere. The second must miss the first flow's uplink, a 3 in 4 chance; the third must miss two
taken uplinks, 2 in 4; the fourth gets the last free one, 1 in 4. Multiply:
`4/4 × 3/4 × 2/4 × 1/4 = 24/256`, about 9.4%, or one run in 10.7.

The same sum for N flows on N uplinks is `N!/N^N`. For 8 flows on 8 uplinks it is about 0.24%, so
a collision-free placement almost never happens. This is the "birthday paradox": collisions get
likely much sooner than intuition expects. The lesson `ai-reading-ecmp-and-load-balancing` works
through the table, and `ai-ecmp-elephant-flows` lets you watch it happen.

</details>

```show
title: Four elephants, four uplinks, and a hash that collides
text: Leaf1 hashes each flow's 5-tuple to pick one of four spines.
simplifies: Four spines and four flows; the hash is shown as its result only.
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
  "leaf1: hash results":
    columns: [flow, source port, spine]
    rows: []
simulate:
  - caption: Flows A and B hash to spine1 and spine2. So far, so good.
    send: [{path: [leaf1, spine1, leaf2], label: A, color: "#e8590c"}, {path: [leaf1, spine2, leaf2], label: B, color: "#e8590c"}]
    tables: {"leaf1: hash results": {set: [[A, "50001", spine1], [B, "50002", spine2]]}}
  - caption: Flow C's 5-tuple happens to hash to spine2 as well, and flow D lands on spine3. Nothing chose spine4.
    send: [{path: [leaf1, spine2, leaf2], label: C, color: "#c2255c"}, {path: [leaf1, spine3, leaf2], label: D, color: "#e8590c"}]
    tables: {"leaf1: hash results": {set: [[C, "50003", spine2], [D, "50004", spine3]]}}
  - caption: B and C share spine2 at half speed each while spine4 sits idle. The collective waits for B and C. With four flows and four links this is the usual outcome, not bad luck.
    ports: {leaf1:spine2: {text: "2 flows · congested", tone: bad}, leaf1:spine4: {text: idle, tone: muted}}
```

Two related troubles:

- **Polarization**: if every tier of the fabric uses the same hash, the choice made at the leaf
  repeats at the spine, and some paths are never used at all.
- **Low entropy**: the hash needs variety in its inputs, its **entropy**. Few flows between few
  addresses give it little to work with. Changing the source port per flow adds some.

Fabrics go further with ideas the labs explain: moving a flow to another path during a pause in
it, a **flowlet**, without reordering it; **dynamic load balancing**, where the switch picks the
least busy link rather than a fixed hash; and **packet spraying**, spreading every packet of a flow
across all paths and letting the receiver cope with the mixed-up order.

These ideas differ in who does the hard work. The flowlet uses a gap in the old rule: after a long
enough pause, a flow can change paths and still arrive in order ([Sinha et al., 2004](http://conferences.sigcomm.org/hotnets/2004/HotNets-III%20Proceedings/sinha.pdf)). Spraying drops the rule and
asks the receiving network card to deal with packets in any order. Every option moves the burden
somewhere. None makes it vanish.

<details class="deeper"><summary>Going deeper: from hashing to spraying</summary>

RFC 2991, on what goes wrong when packets take turns, dates from November 2000
([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)). The flowlet came from three researchers at the Massachusetts Institute of Technology in
2004 ([Sinha et al., 2004](http://conferences.sigcomm.org/hotnets/2004/HotNets-III%20Proceedings/sinha.pdf)). The designers of the Ultra Ethernet standard, which allows spraying, point out that
network designers now have more than a thousand times more computation per bit moved than when InfiniBand
was designed ([Hoefler et al., 2025](https://arxiv.org/html/2508.08906v1)).

</details>

```show
title: Three ways to beat the hash
text: The same leaf, one elephant flow, three smarter strategies.
simplifies: Two spines only; real switches measure queue depth and link load in hardware.
stage:
  nodes:
    leaf1: {at: [100, 200], kind: switch}
    spine1: {at: [500, 60], kind: switch}
    spine2: {at: [500, 340], kind: switch}
    leaf2: {at: [900, 200], kind: switch}
  links: [leaf1-spine1, leaf1-spine2, spine1-leaf2, spine2-leaf2]
simulate:
  - caption: "Flowlet: the flow pauses for longer than the path delay difference, so leaf1 can move its next burst to spine2 without any packet overtaking another."
    send: [{path: [leaf1, spine1, leaf2], label: burst 1, color: "#e8590c"}, {path: [leaf1, spine2, leaf2], label: burst 2, color: "#e8590c", at: 0.6}]
  - caption: "Dynamic load balancing: spine1's link is busy, so leaf1 picks the less busy link for the next flowlet instead of the fixed hash result."
    ports: {leaf1:spine1: {text: busy, tone: warn}, leaf1:spine2: {text: chosen, tone: ok}}
    send: [{path: [leaf1, spine2, leaf2], label: next flowlet, color: "#e8590c"}]
  - caption: "Packet spraying: every packet of the flow takes a different path. Both links fill evenly, and the receiving card accepts them in any order."
    send: [{path: [leaf1, spine1, leaf2], label: pkt 1, color: "#e8590c"}, {path: [leaf1, spine2, leaf2], label: pkt 2, color: "#e8590c", at: 0.2}, {path: [leaf1, spine1, leaf2], label: pkt 3, color: "#e8590c", at: 0.4}]
```

```quiz
question: "Why does ECMP keep every packet of one flow on the same path?"
choices:
  - text: "The hash of the 5-tuple is the same for every packet of the flow, so packets arrive in order"
    correct: true
    why: "Same inputs, same hash, same uplink; that's how ECMP avoids reordering."
  - text: "The first packet reserves the path for the rest"
    why: "ECMP keeps no reservations; each packet is hashed independently and simply gets the same answer."
  - text: "Spines refuse packets of a flow they haven't seen"
    why: "Spines forward any packet by destination; they don't track flows."
```

```quiz
question: "Four equal elephant flows hash over four uplinks. What usually happens?"
choices:
  - text: "At least two flows share an uplink while another sits idle"
    correct: true
    why: "The chance that four flows land on four different links is only about one in eleven."
  - text: "Each flow gets its own uplink, because the hash spreads evenly"
    why: "A hash spreads evenly only over many flows; with four, collisions are the norm."
  - text: "All four flows take the same uplink"
    why: "That's possible but rare; the usual case is one collision."
```

## Lossless transport: pausing and marking

GPUs exchange data with **Remote Direct Memory Access (RDMA)**: the network card writes straight into
the other machine's memory, with no operating system in the way. On Ethernet this runs as **RDMA over
Converged Ethernet (RoCE)**, whose version 2 rides in User Datagram Protocol (UDP) packets to port
4791.

RoCE borrows its transport almost unchanged from **InfiniBand**, a separate kind of network for
high-performance computing. Why put it on Ethernet at all? Meta gives three reasons: training software already
spoke RDMA, its teams could keep their Ethernet designs and tools, and several vendors build to the same
open standards ([Gangidi et al., 2024](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf)).

But the borrowed transport brought along an old expectation, that the network
delivers everything, in order. Ordinary Ethernet never promised that.

RoCE's weak spot is loss. The receiving card notices a gap in the packet sequence numbers and asks
the sender to start again from the missing packet, a scheme called **go-back-N**: every packet
already sent after the lost one is sent a second time. Microsoft, running RoCE across its data
centers, measured throughput falling off rapidly once the loss rate passed about 0.1% on its
cards (Zhu et al. 2015, see Reference). AI fabrics therefore try hard to never drop a packet
because of congestion. Two tools do it, and the labs weigh one against the other.

<details class="deeper"><summary>Going deeper: go-back-0, go-back-N and a real livelock</summary>

The plain idea: the cheaper the card's recovery, the more one loss costs. Microsoft's RoCE
deployment report (Guo et al. 2016) describes an early NIC's RDMA transport that, on a lost packet,
restarted the whole message from packet 0 ("go-back-0"). With a link that dropped one packet in 256
and 4-megabyte (MB) messages of about 4,000 packets, almost every attempt hit a loss before finishing, so the
link ran at full speed while the application made no progress at all: a **livelock**.

Their fix was go-back-N: restart from the first missing packet, not from 0. That still wastes up
to one round trip's worth of data per loss (round-trip time × link speed), which is why RoCE
fabrics still try never to drop. Newer transports such as the Ultra Ethernet Transport add
selective acknowledgments, so only the missing packets are resent.

</details>

**Priority Flow Control (PFC)** lets a switch whose buffer is nearly full send a **pause** frame to the
port feeding it: "stop sending this class for a moment". No buffer overflows, so nothing is dropped.
The pause has a price. It also stops innocent traffic queued behind it. It can spread backwards
from switch to switch, a **pause storm**. And when pauses form a cycle of switches, each waiting on
the next, traffic can freeze for good: a **deadlock**.

<details class="deeper"><summary>Going deeper: what a pause frame carries</summary>

A PFC frame is a tiny Ethernet control frame sent to the reserved multicast address
`01-80-C2-00-00-01` with EtherType `0x8808` and opcode `0x0101` (the older Ethernet pause from the 802.3x standard uses
opcode `0x0001` and stops the whole link). Its body is a 2-byte **priority-enable vector**, one bit for
each of the eight priorities, then eight 2-byte **time** fields, one per priority (as in the 2008 task group
proposal that became Institute of Electrical and Electronics Engineers (IEEE) standard 802.1Qbb, §3
and §4; see Reference).

Each time value counts **pause quanta**: the time it takes to send 512 bits at the link's speed, so
0 to 65,535 quanta. At 400 gigabits per second one quantum is 512 ÷ 400×10⁹ s = 1.28 nanoseconds,
so even the largest value pauses for under 0.1 milliseconds. A pause runs out by itself, so a switch
that still needs relief has to send another before it does, and it sends a time of 0 to release the
sender early (IEEE task group proposal §4.4, see Reference).

Which priority does RoCE use? It's a configuration choice, not a standard. NVIDIA's Cumulus Linux,
for example, defaults RoCE to switch priority 3 (Differentiated Services Code Point (DSCP) 26) and the congestion notification packets
to priority 6 (DSCP 48).

</details>

```show
title: A pause frame saves the packet and stops the innocent
text: Priority Flow Control (PFC) on a switch whose buffer toward the receiver is nearly full.
simplifies: One switch and one traffic class; real PFC pauses one of eight classes per port, and the pause lasts microseconds.
stage:
  nodes:
    gpu0: {at: [100, 100], kind: host, label: sender}
    other: {at: [100, 320], kind: host, label: innocent sender}
    leaf1: {at: [500, 200], kind: switch}
    gpu1: {at: [900, 200], kind: host, label: receiver}
  links: [gpu0-leaf1, other-leaf1, leaf1-gpu1]
simulate:
  - caption: gpu0 floods leaf1 with data. leaf1's egress queue toward gpu1 is nearly full.
    send: [{path: [gpu0, leaf1, gpu1], label: RoCE data, color: "#e8590c"}]
    ports: {leaf1:gpu1: {text: queue 90%, tone: warn}}
  - caption: leaf1 sends a pause frame back on the ingress port that feeds it. gpu0 stops sending that class, and the queue drains with no drop.
    send: [{from: leaf1, to: gpu0, label: PAUSE, color: "#1c7ed6"}]
    ports: {gpu0:leaf1: {text: paused, tone: warn}}
  - caption: Pausing is per port and class, not per flow. A packet from the innocent sender in the same class, sharing a paused upstream link in a bigger fabric, would wait too. That spread is how a pause storm starts.
    ports: {leaf1:gpu1: {text: queue draining, tone: ok}}
```

**Explicit Congestion Notification (ECN)** acts earlier and more gently. When a switch's queue passes
a threshold, it marks packets Congestion Experienced (`CE`) in two bits of the Internet Protocol (IP) header instead of
dropping them. The receiving card sends a small **congestion notification packet** back to the
sender, which slows down, then speeds up again when the marks stop. The usual scheme for doing this
on RoCE is **Data Center Quantized Congestion Notification (DCQCN)**.

```show
title: ECN slows the sender before anything needs pausing
text: Explicit Congestion Notification (ECN) on the same switch, acting earlier.
simplifies: One switch and one flow; DCQCN's rate steps are shown as words, not numbers.
stage:
  nodes:
    gpu0: {at: [100, 200], kind: host, label: sender}
    leaf1: {at: [500, 200], kind: switch}
    gpu1: {at: [900, 200], kind: host, label: receiver}
  links: [gpu0-leaf1, leaf1-gpu1]
simulate:
  - caption: gpu0 marks its packets ECN-capable. leaf1's queue passes its marking threshold, well before it is full.
    send:
      - path: [gpu0, leaf1]
        label: data · ECT
        color: "#e8590c"
        pdu: {proto: IPv4 + UDP, ECN: "ECT (capable)", Dst port: 4791}
    ports: {leaf1:gpu1: {text: past threshold, tone: warn}}
  - caption: Instead of dropping, leaf1 rewrites the two ECN bits to Congestion Experienced and forwards the packet.
    send:
      - path: [leaf1, gpu1]
        label: data · CE
        color: "#e8590c"
        pdu: {proto: IPv4 + UDP, ECN: CE (congestion), Dst port: 4791}
        new: [ECN]
  - caption: gpu1's card sees CE and returns a small congestion notification packet. gpu0 cuts its sending rate, the queue shrinks, and later the rate climbs back.
    send: [{path: [gpu1, leaf1, gpu0], label: congestion notification, color: "#c2255c"}]
    ports: {leaf1:gpu1: {text: queue short, tone: ok}, gpu0:leaf1: {text: rate reduced, tone: info}}
```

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
safety net that should rarely fire. The DCQCN paper describes exactly that split: the blunt, fast
pause prevents losses just in time, and the slower end-to-end rate control keeps the pause from
firing persistently.

**A note on the lab.** PYITE's routers run in containers on ordinary Linux. They carry real
Ethernet and IP traffic, but have no RDMA cards, no RoCE and no PFC. The labs build the fabric
design, the hashing and the ECN marking for real, show PFC and RDMA as diagrams, and say where real
hardware behaves differently.

```quiz
question: "Why do AI fabrics work so hard to avoid even one dropped RoCE packet?"
choices:
  - text: "RoCE's usual recovery resends everything from the lost packet onward, so one drop costs a burst of resends and stalls the collective"
    correct: true
    why: "Go-back recovery turns a single loss into many retransmissions, and the whole job waits for them."
  - text: "RDMA cards can't detect loss at all"
    why: "They detect it; the problem is how expensive their recovery is."
  - text: "Dropped packets corrupt the GPU's memory"
    why: "A dropped packet never reaches memory; it causes resends, not corruption."
```

```quiz
question: "ECN and PFC both react to a filling buffer. Why is ECN the first line and PFC the safety net?"
choices:
  - text: "ECN slows only the flows causing congestion; a PFC pause stops everything in that class on the port and can spread backwards"
    correct: true
    why: "Marking is targeted and gentle; pausing is blunt and risks pause storms and deadlocks."
  - text: "ECN drops packets earlier, which is cheaper"
    why: "ECN marks instead of dropping; avoiding drops is the point."
  - text: "PFC only works on the spines"
    why: "PFC works on any port; the concern is its side effects, not where it runs."
```

## Failures and fast failover

In a cluster of thousands of links, some link is always about to fail. When one does, every flow
on it stops, and with it every collective those flows belong to, so the whole job stalls until
traffic moves to another path. Speed of detection is everything.

A cut cable is the easy case, because the port loses its signal, and RFC 7938 says that on data center
fiber this is often noticed within milliseconds ([RFC 7938 §7.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.1)). The hard case is a link that
looks fine and delivers nothing. The document that defines the second tool below, BFD, notes that Ethernet does not
give the failure alarms that older links such as Synchronous Optical Network (SONET) do, and that the hello
messages routing protocols use are no faster than about a second ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

Two pieces of the design help:

- **BGP unnumbered**: the Border Gateway Protocol (BGP) is the routing protocol that RFC 7938 describes for
  large data centers. Unnumbered sessions run over each link's IPv6 link-local address, which every interface
  creates for itself, and carry IPv4 routes with an IPv6 next hop. No address plan per link, so
  thousands of links are easy to build, and easy to rebuild the same way.
- **Bidirectional Forwarding Detection (BFD)**: a tiny hello exchanged many times a second (every
  100 milliseconds in this module's lab), so a dead link is noticed in a fraction of a second. On its
  own, BGP notices a silent failure only when its hold timer runs out. With the defaults of
  FRRouting (FRR), the routing software in this module's labs, that is 180 seconds in its
  traditional profile and 9 seconds in its datacenter profile.

<details class="deeper"><summary>Going deeper: how BFD turns "no hellos" into "link down"</summary>

Each side sends small UDP packets to port 3784 (RFC 5881 §4). Every packet
says what the sender wants: its desired transmit interval, the fastest rate it can receive, and a
**detect multiplier**. Each side transmits at the slower of its own wish and its neighbor's
receive limit, jittered up to 25% faster so packets don't synchronize (RFC 5880 §6.8.7).

The **detection time** is the neighbor's multiplier times the agreed interval (RFC 5880 §6.8.4).
With 100 ms and a multiplier of 3, as in `ai-fabric-failover`, three silent intervals, 300 ms,
mean "down". FRR's defaults are 300 ms and 3, so 900 ms. Single-hop BFD packets are sent with a
Time to Live (TTL) of 255 and, when no authentication is used, any other value is discarded, so a
packet from further away can't fake a neighbor (RFC 5881 §5).

</details>

```show
title: BFD notices a dead link before BGP would
text: Two leaves with sessions to one spine, then a link fails.
simplifies: Timers shown as words; BFD hellos every 100 milliseconds in this module's lab versus BGP keepalives every 60 seconds with FRR's traditional defaults.
stage:
  nodes:
    spine1: {at: [500, 40], kind: switch}
    leaf1: {at: [250, 220], kind: switch}
    leaf2: {at: [750, 220], kind: switch}
    spine2: {at: [500, 360], kind: switch}
  links: [spine1-leaf1, spine1-leaf2, spine2-leaf1, spine2-leaf2]
simulate:
  - caption: Every link runs a BGP unnumbered session over its IPv6 link-local addresses, with no per-link address plan, plus a BFD session exchanging tiny hellos every 100 milliseconds.
    send: [{from: leaf1, to: spine1, label: BFD hello, color: "#1c7ed6"}, {from: spine1, to: leaf1, label: BFD hello, color: "#1c7ed6"}]
  - caption: The leaf1–spine1 link silently stops passing traffic. After three missed hellos, a fraction of a second, BFD declares it down and tells BGP.
    links: {leaf1:spine1: down}
    ports: {leaf1:spine1: {text: BFD down, tone: bad}}
  - caption: BGP withdraws the routes through spine1 at once, and leaf1's flows move to spine2. The collective stalls for a fraction of a second, not the seconds or minutes BGP's own hold timer would take.
    send: [{path: [leaf1, spine2, leaf2], label: flows rerouted, color: "#e8590c"}]
```

```quiz
question: "What does BFD add to a fabric that already runs BGP?"
choices:
  - text: "Detection of a dead link in a fraction of a second, so BGP can reroute before the collective stalls for long"
    correct: true
    why: "BGP's own keepalives and hold timer take seconds; BFD's hellos take milliseconds."
  - text: "The IPv6 link-local addresses for the sessions"
    why: "Every interface creates its own link-local address; BFD only watches the link."
  - text: "A second path when the first fails"
    why: "The paths are there already thanks to ECMP; BFD only makes the switch notice the failure sooner."
```

```quiz
question: "Why do large AI fabrics like BGP unnumbered?"
choices:
  - text: "Sessions run over each link's own IPv6 link-local address, so thousands of links need no per-link address plan"
    correct: true
    why: "Every link is configured the same way, which makes the fabric easy to build and rebuild."
  - text: "It removes the need for any IP addresses on the routers"
    why: "Routers still have loopbacks and carry IPv4 routes; only the per-link addresses go away."
  - text: "It detects link failures faster than BFD"
    why: "Unnumbered is about addressing; fast detection is BFD's job."
```

## Seen in a running lab

In `ai-cluster-fabrics`, `srv1` has one front-end NIC and two back-end NICs, one per rail (the
container's management interface trimmed):

```text
srv1$ ip -br addr
...
eth3@if39141     UP             192.168.3.10/24 fe80::a8c1:abff:fe74:2edd/64
eth1@if39142     UP             192.168.11.10/24 fe80::a8c1:abff:fee0:18e2/64
eth2@if39150     UP             192.168.1.10/24 fe80::a8c1:abff:feab:20b8/64
srv1$ ip rule show
0:	from all lookup local
32764:	from 192.168.3.10 lookup 101
32765:	from 192.168.1.10 lookup 100
32766:	from all lookup main
32767:	from all lookup default
srv1$ ip route show table 100
default via 192.168.1.1 dev eth2
```

`eth1` is the front end (`192.168.11.0/24`, towards `fe1`), `eth2` is GPU 0 on Rail 0 and `eth3`
is GPU 1 on Rail 1. The main table's default route points at the front end, so the two rules keep
back-end traffic on its own NIC: a packet from GPU 0's address uses table 100, whose default
route is Rail 0's leaf. The two networks never meet:

```text
srv1$ traceroute -n 192.168.12.10
...
 1  192.168.11.1  0.111 ms  0.012 ms  0.019 ms
 2  192.168.12.10  0.047 ms  0.007 ms  0.027 ms
srv1$ traceroute -n -s 192.168.1.10 192.168.2.10
...
 1  192.168.1.1  0.044 ms  0.014 ms  0.036 ms
 2  192.168.2.10  0.033 ms  0.012 ms  0.017 ms
```

Storage and management traffic to `srv2`'s front-end address goes through `fe1` (`192.168.11.1`).
GPU 0 to GPU 0 on the other server crosses only `leaf1` (`192.168.1.1`), the Rail 0 leaf: one
switch hop, no spine.

## Summary

- A training step ends with a collective that every GPU must finish, so the slowest transfer sets the pace of the
  whole job.
- All-reduce gives every GPU the sum of all the lists. Its traffic is a few very large flows that all start at the
  same moment.
- The front-end network carries users, storage and management. The back-end network carries only GPU-to-GPU traffic,
  so neither can slow the other.
- In a rail-optimized fabric, same-numbered GPUs share a leaf, and most exchanges never climb to the spines.
- A non-blocking leaf has as much capacity up as down. That gives room for everyone, but flows can still collide.
- ECMP keeps each flow on one path by hashing its 5-tuple. Four equal flows get four separate uplinks only about one
  time in eleven.
- RoCE recovers badly from loss. ECN slows senders early, and PFC pauses them as a last resort.
- BGP unnumbered makes thousands of links easy to configure. BFD notices a dead one in a fraction of a second.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Collective | An exchange that every GPU takes part in and must finish before anyone moves on | A training job is a team that waits for its slowest member |
| All-reduce | The collective that leaves every GPU with the sum of all the lists | All-reduce: what the exchange looks like |
| Elephant flow | One long, fast stream that carries a very large amount of data | All-reduce: what the exchange looks like |
| Back-end network | The network that carries only GPU-to-GPU traffic between servers | Two networks: front end and back end |
| Rail | One leaf together with the same-numbered GPUs of every server on it | Rails and non-blocking fabrics |
| Non-blocking | As much capacity from a leaf up to the spines as down to its GPUs | Rails and non-blocking fabrics |
| Equal-Cost Multi-Path (ECMP) | Spreading flows over equal paths by a hash of each packet's 5-tuple | Spreading the load: ECMP and elephants |
| Flowlet | A burst of a flow that follows a pause and can safely take another path | Spreading the load: ECMP and elephants |
| Go-back-N | Recovery that resends the lost packet and everything sent after it | Lossless transport: pausing and marking |
| Priority Flow Control (PFC) | A pause frame that stops one traffic class on the port feeding a full buffer | Lossless transport: pausing and marking |
| Explicit Congestion Notification (ECN) | Marking packets, instead of dropping them, when a queue passes a threshold | Lossless transport: pausing and marking |
| Bidirectional Forwarding Detection (BFD) | Tiny hellos, many times a second, that reveal a dead link quickly | Failures and fast failover |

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

- `ai-reading-collectives-and-rails`: ring all-reduce step by step, scale-up vs scale-out, rail geometry, and external BGP (eBGP) leaf-and-spine design.
- `ai-cluster-fabrics`: front end and back end, rails, non-blocking capacity and all-reduce traffic.
- `ai-reading-ecmp-and-load-balancing`: birthday-paradox collision math, RoCEv2 entropy, hash polarization, flowlets, dynamic load balancing, and packet spraying.
- `ai-ecmp-elephant-flows`: 5-tuple hashing, polarization, entropy, flowlets and elephant flows.
- `ai-reading-lossless-ethernet-ecn-dcqcn`: the ECN bits in the IP header, congestion feedback, early-detection marking curves, DCQCN, and PFC trade-offs.
- `ai-congestion-ecn`: ECN marking thresholds, DCQCN and what PFC trades away.
- `ai-fabric-failover`: BGP unnumbered, BFD and what a failed link does to a collective.
- `ai-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Qian et al., ["Alibaba HPN: A Data Center Network for Large Language Model Training"](https://ennanzhai.github.io/pub/sigcomm24-hpn.pdf) (HPN, High Performance Network), Association for Computing Machinery (ACM) Special Interest Group on Data Communication (SIGCOMM) conference 2024, §1, §2.2, §5.2, §10: cloud traffic under 20% of the NIC with millions of flows, training GPUs with a few dozen to hundreds of connections bursting to 400 Gbit/s, NVIDIA credited with rail-optimized networks, wiring mistakes, ECMP imbalance, ToR single-point failures as the worst impact, 20× fault cost, dual-ToR and 2-tier dual-plane design for 15K GPUs, eight months in production, 14.9% higher throughput; §2.4: other providers' clusters of 10K–30K GPUs (Introduction, When a cloud network met a training job)
- Adi Gangidi and James Hongyi Zeng, ["RoCE networks for distributed AI training at scale"](https://engineering.fb.com/2024/08/05/data-center-engineering/roce-network-distributed-ai-training-at-scale/), Engineering at Meta, August 5, 2024: networks joining tens of thousands of GPUs, Llama 3.1 405B, RoCEv2 for the majority of Meta's AI capacity (Introduction)
- Andrew Gibiansky, ["Bringing HPC Techniques to Deep Learning"](https://andrew.gibiansky.com/blog/machine-learning/baidu-allreduce/) (HPC, high-performance computing), written for the Baidu Research blog, February 21, 2017: asynchronous training set aside, one reducer against a ring (Introduction, a training job, all-reduce)
- Pitch Patarasuk and Xin Yuan, ["Bandwidth Optimal All-reduce Algorithms for Clusters of Workstations"](https://www.cs.fsu.edu/~xyuan/paper/09jpdc.pdf), §1: the ring and its growing number of rounds (Introduction, all-reduce)
- Alexander Sergeev and Mike Del Balso, ["Horovod: fast and easy distributed deep learning in TensorFlow"](https://arxiv.org/abs/1802.05799), 2018, §3 and §4: Baidu's ring at Uber, and the name (Introduction)
- Adithya Gangidi and others, ["RDMA over Ethernet for Distributed AI Training at Meta Scale"](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf), 2024, §1, §2.2, §3.3, §3.4 and §6.1: why RoCE, ring or tree, rack-based leaves, separate networks (Introduction, all-reduce, two networks, rails, lossless transport)
- Charles Clos, ["A Study of Non-Blocking Switching Networks"](https://archive.org/details/bstj32-2-406), Bell System Technical Journal, March 1953 (Introduction)
- Mohammad Al-Fares, Alexander Loukissas and Amin Vahdat, ["A Scalable, Commodity Data Center Network Architecture"](http://ccr.sigcomm.org/online/files/p63-alfares.pdf), 2008, §2.2 (Introduction)
- [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2) and [§5](https://www.rfc-editor.org/rfc/rfc2991.html#section-5): what goes wrong with round-robin; hashing suits many flows (spreading the load, hashing-to-spraying fold)
- Shan Sinha, Srikanth Kandula and Dina Katabi, ["Harnessing TCP's Burstiness with Flowlet Switching"](http://conferences.sigcomm.org/hotnets/2004/HotNets-III%20Proceedings/sinha.pdf) (TCP, the Transmission Control Protocol), 2004: the flowlet (spreading the load, hashing-to-spraying fold)
- [RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1): why BFD exists, Ethernet lacking SONET-style alarms, hellos no better than about a second (failover)
- [RFC 7938 §7.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.1): physical failures on data center fiber often detected in milliseconds (failover)
- [NVIDIA Collective Communication Library (NCCL) tests, PERFORMANCE.md](https://github.com/NVIDIA/nccl-tests/blob/master/doc/PERFORMANCE.md): all-reduce moves 2(n−1)/n of the data per GPU (all-reduce)
- [NVIDIA DGX H100/H200 user guide, Introduction](https://docs.nvidia.com/dgx/dgxh100-user-guide/introduction-to-dgxh100.html): eight single-port ConnectX-7 compute NICs up to 400 Gbit/s per system (two networks)
- [NVIDIA blog, "Doubling all2all performance with NCCL 2.12"](https://developer.nvidia.com/blog/doubling-all2all-performance-with-nvidia-collective-communication-library-2-12/): NIC-0 of every system on the same leaf, called rail-optimized (rails)
- [RFC 7938 §3.2.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-3.2.3): oversubscription is typically introduced at the top-of-rack tier (rails and non-blocking)
- [Zhu et al., "Congestion Control for Large-Scale RDMA Deployments", SIGCOMM 2015](https://conferences.sigcomm.org/sigcomm/2015/pdf/papers/p523.pdf): DCQCN; go-back-N on the tested cards and throughput falling past about 0.1% loss; PFC kept as the fast safety net (lossless transport)
- [Guo et al., "RDMA over Commodity Ethernet at Scale", SIGCOMM 2016](https://courses.grainger.illinois.edu/cs598hpn/fa2019/papers/microsoftrdma.pdf) §4.1: go-back-0 livelock and the go-back-N fix (lossless transport)
- IEEE 802.1 Data Center Bridging task group, ["Proposal for Priority Based Flow Control"](https://www.ieee802.org/1/files/public/docs2008/bb-pelissier-pfc-proposal-0508.pdf), May 2008, §3.1, §3.2, §4.2 and §4.4: destination address 01-80-C2-00-00-01, EtherType 88-08, opcode 01-01, priority enable vector, eight time fields defined as in 802.3x, a time of zero stops the timer (PFC fold). The published standard IEEE 802.1Qbb-2011 is not freely available, so the details were checked against this earlier public proposal
- Victor Lama, ["An Introduction to Priority-based Flow Control"](https://community.cisco.com/legacyfs/online/legacy/4/7/8/47874-Priority%20Flow%20Control%20White%20Paper.pdf), Cisco, February 28, 2011: 802.3x ratified in 1997, one pause quantum is the time to send 512 bits, PFC applies to traffic classes (PFC fold)
- [Ethernet flow control (Wikipedia)](https://en.wikipedia.org/wiki/Ethernet_flow_control): destination 01-80-C2-00-00-01, EtherType 0x8808, opcodes 0x0001 and 0x0101 (PFC fold)
- [NVIDIA Cumulus Linux, RDMA over Converged Ethernet](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux/Layer-1-and-Switch-Ports/Quality-of-Service/RDMA-over-Converged-Ethernet-RoCE): default RoCE priority 3 / DSCP 26, CNP priority 6 / DSCP 48 (PFC fold)
- [Linux include/rdma/ib_pack.h](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/rdma/ib_pack.h): `ROCE_V2_UDP_DPORT` 4791, the RoCE version 2 UDP port (lossless transport)
- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5): the ECN field and the CE codepoint (ECN)
- [Ultra Ethernet's Design Principles and Architectural Innovations (Hoefler et al., 2025)](https://arxiv.org/html/2508.08906v1): selective acknowledgment bitmap and packet spraying in the Ultra Ethernet Transport; more than 1,000 times more computation per moved bit than when InfiniBand was designed (§1); RoCE's transport taken from InfiniBand (go-back-N fold, spreading the load, hashing-to-spraying fold, lossless transport)
- [RFC 5880 §6.8.4, §6.8.7](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8.4) and [RFC 5881 §4–5](https://www.rfc-editor.org/rfc/rfc5881.html#section-4): BFD detection time, jitter, UDP port 3784, TTL 255 (failover)
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): defaults of 300 ms and multiplier 3 (failover)
- [FRR source, bgpd/bgp_vty.h and bgpd.h (10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.h): BGP keepalive/hold 60/180 s traditional, 3/9 s datacenter profile (failover)
