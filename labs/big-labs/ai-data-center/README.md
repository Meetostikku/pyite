# An AI data center

## Introduction

**What it is, and the problem it solves.** Training an artificial intelligence (AI) model splits the
work over many graphics processing units (GPUs) in many servers. At every training step they have to
exchange what they learned, and none of them can go on until the exchange is done. So the network
between the GPUs sets the pace of the whole job: one slow, crowded or lossy port leaves every GPU
waiting. This lab is about a network built for that one job, and why it looks so different from an
ordinary data center network.

**Where it came from: Clos networks.** In 2008 three researchers at the University of California San
Diego argued for building big data center networks from many small, ordinary switches. They pointed
out that telephone engineers had been there before: more than fifty years earlier, similar trends led
Charles Clos to his design
([Al-Fares et al., 2008](https://cseweb.ucsd.edu/~vahdat/papers/sigcomm08.pdf)). His paper appeared in
the Bell System Technical Journal in March 1953.

**Where it came from: hashing and routing in the fabric.** Request for Comments (RFC) 2991, on the
trouble with splitting a flow over several paths, is from November 2000. RFC 7938, on routing large
data centers with the Border Gateway Protocol (BGP), is from August 2016, by authors from Facebook and
Arista Networks, with an editor. BGP is the protocol every switch in this lab runs.

**Where it's used today.** Both ideas shape clusters built today. Meta gives its training clusters a
dedicated backend network
([Gangidi et al., 2024](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf)),
and NVIDIA's DGX B200 SuperPOD reference architecture builds its compute fabric as a rail-optimized
InfiniBand network
([NVIDIA](https://docs.nvidia.com/dgx-superpod/reference-architecture-scalable-infrastructure-b200/latest/dgx-superpod-components.html)).

**Where this lab fits.** This is one of three big labs in the module "Big labs: the life of a packet",
and each one stands on its own. `big-the-internet`, first in the module, tells how BGP began as the
protocol between networks; this lab uses it inside one building. `big-three-data-centers` joins three
ordinary data center fabrics across the Internet.

## Before you start

This lab puts a whole cluster's network together and teaches none of its pieces from the start. If
one is new to you, work through its module first:

- `ai-networking`: collectives, rails, hashing over equal paths, elephant flows and congestion
  signaling.
- `datacenter`: Clos fabrics (small switches joined in layers) and the routed underlay.
- `bgp`: the routing protocol every switch here runs. You should know what a session, an autonomous
  system number, an AS path and a next hop are.
- `tcp-queues-ecn-ecn`: congestion marks instead of drops.

## Scenario

You've joined the network team of a research lab that trains its own artificial intelligence (AI)
models. The lab owns one graphics processing unit (GPU) cluster: 20 servers, each with eight GPUs
and nine network cards (network interface cards, NICs).

- One card connects the server to everything ordinary: the job scheduler, the storage servers and
  the people who use the cluster.
- The other eight, one per GPU, connect to a separate network. It exists only so the GPUs can talk to
  each other while they train a model.

That second network is the expensive one, and it's the one this lab is about. The lab calls it the
**back-end** network, and the ordinary one the **front-end** network.

Training a model is a team effort among GPUs. Each GPU works on its own slice of the data. At every
training step, all of them have to agree on what they learned. Each one sends its share to the
others and waits until everyone has heard from everyone. That exchange is called a **collective**.
The whole job moves only as fast as its slowest exchange. One slow port, one switch that spreads
traffic badly, or one dropped packet that the Transmission Control Protocol (TCP) has to resend, and
every GPU in the job sits idle, waiting.

This is a big lab: 80 switches (FRRouting (FRR) routers playing switches) and 26 servers, deployed on
your laptop. The switches route with the Border Gateway Protocol (BGP). There's no step-by-step.
First you **watch** the cluster work, then you **investigate** why it's built the way it is. For now
the lab is informational: it starts healthy, and hands-on challenges come in a later release.

> Start it with `labctl start big-ai-data-center`. It needs about a minute after the deploy to
> converge: 220 BGP sessions come up, then the training job finds its partners and starts stepping.
> `labctl check big-ai-data-center --wait 120` waits for the baseline checks.

### What this lab can and can't show

Large AI fabrics move GPU data with remote direct memory access (RDMA): the network cards copy GPU
memory straight into each other, with no TCP. NVIDIA's DGX B200 SuperPOD reference architecture, for
example, builds its compute fabric from 400 Gbit/s InfiniBand. On Ethernet, RDMA can run as RDMA over
Converged Ethernet (RoCE). There, Priority Flow Control (PFC) lets a switch pause its neighbor per
traffic class. PFC is Institute of Electrical and Electronics Engineers (IEEE) standard 802.1Qbb, and
the standard says it is intended to eliminate frame loss due to congestion.

**None of that exists here.** The links are Linux virtual Ethernet pairs, which have no PFC, no RDMA
and no RoCE. The "GPUs" are Linux servers sending TCP.

What is real (Concepts, below, explains each term):

- **The topology**: rails, pods and planes.
- **BGP as Request for Comments (RFC) 7938 describes it for large data centers**: one autonomous
  system (AS) per leaf, one per pod's set of spines, one for all super-spines, and unnumbered links.
- **Equal-cost multipath (ECMP) hashing.**
- **The queueing**: Random Early Detection (RED) and Explicit Congestion Notification (ECN), which
  Ethernet fabrics can combine with PFC.
- **Traffic with the shape of a training job**: a ring collective on every rail, checkpoint bursts to
  storage, and a large transfer.

Every rate is scaled down by thousands of times. A rail port is 100 Mbit/s here, against 400 Gbit/s in
the NVIDIA design above (4000 times more). A storage port is 50 Mbit/s. The behavior you'll see
comes from the same mechanisms as at full speed, though the timings differ: queues building, marks,
ECMP imbalance, and one slow port slowing a whole ring.

## Concepts for this lab

**A network of its own.** The servers already have a network card and a network. Why build a second
network, bigger than the first? Engineers at Meta answered this in a 2024 paper about their own
training clusters. They gave training a dedicated "backend" network so they could evolve, operate
and scale it independently of the rest of the data center
([Gangidi et al., 2024](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf)).

The same paper describes what makes training traffic hard to carry. There are few flows, and they
look alike. They come in bursts that last milliseconds. In each burst a single flow can fill its
network card. Ordinary data center traffic has far more flows, and more varied ones.

The cost of a separate network is plain to see in this lab: 68 of its 80 switches serve only the
GPUs.

**Why a ring.** The training job here passes data around a ring: each server sends only to the next
one. The ring suits **all-reduce**, the collective that combines everyone's values and gives everyone
the result. In a ring, each member sends the least data the job allows, and on a network with tree
connectivity no two transfers compete for a link
([Patarasuk and Yuan](https://www.cs.fsu.edu/~xyuan/paper/09jpdc.pdf)).

The price is patience. The number of rounds grows with the number of members, so a ring pays off
when the data is large ([Patarasuk and Yuan](https://www.cs.fsu.edu/~xyuan/paper/09jpdc.pdf)). It also
explains the lab's fragile side: every member waits for a neighbor, so one slow port holds up the whole
ring.

<details class="deeper"><summary>Going deeper: where the ring comes from</summary>

**The ring.** Pitch Patarasuk and Xin Yuan of Florida State University studied the ring pattern for
all-reduce ([Patarasuk and Yuan](https://www.cs.fsu.edu/~xyuan/paper/09jpdc.pdf)).

</details>

**Rails.** Two words first. A **leaf** is a switch that servers plug into, and a **spine** is a switch
that joins leaves.

Inside a GPU server, each GPU has its own network card. A rail-optimized network wires
card 1 of every server in a group to one switch (the rail-1 leaf), card 2 to another (the rail-2
leaf), and so on: eight rails, eight leaves per group. NVIDIA describes the design this way ("NIC-0
from each DGX system is connected to the same leaf switch"). It says the design helps all-reduce
performance while minimizing interference between flows.

The gain is easy to picture. When GPU 1 of one server talks to GPU 1 of another in its pod, the data
crosses a single switch and meets no traffic from the other seven rails.

The price is that rails don't meet at the leaf. Within a pod, a packet from rail 1 to rail 2 has to
climb to a spine and come back down. Each server also needs a cable to eight different switches, not
eight cables to one. (This is the lesson's own reasoning, not NVIDIA's.)

What if data must reach a GPU on another rail? The NVIDIA Collective Communication Library (NCCL)
has a feature for that from version 2.12: PCI × NVLink (PXN), named after Peripheral Component
Interconnect (PCI) and NVLink. NCCL first moves the data inside the server, over NVLink, to a GPU on
the destination's rail. Then it sends it without crossing rails. In this lab the ring collective
stays on one rail.

That detour isn't free either. NVIDIA's engineers note that handing the data to another GPU can make
the synchronization between GPU and processor a little slower
([NVIDIA, 2022](https://developer.nvidia.com/blog/doubling-all2all-performance-with-nvidia-collective-communication-library-2-12/)).
In the lesson's own summary, they trade a small delay inside the server for a clean path outside it.

**Pods and planes.** A pod (NVIDIA calls it a scalable unit) is a group of servers that share one set
of rail leaves. Here a pod is 4 servers and 8 rail leaves. In NVIDIA's DGX B200 SuperPOD reference
architecture a scalable unit is 32 systems; other generations differ.

Why so many small switches, and not one big one? One answer is price. Large, specialized switches can
cost so much more that it pays to build a big network from many small, ordinary ones
([Al-Fares et al., 2008](https://cseweb.ucsd.edu/~vahdat/papers/sigcomm08.pdf)). A design that joins
small switches into one that serves many endpoints is called a **Clos network**, after Charles Clos.
This fabric is one. The Introduction tells where the idea comes from.

The lesson's own reasoning: the trade is complexity for cost. A single big switch has nothing to
route. A Clos network has hundreds of cables, and it only delivers its capacity if traffic really
uses all of them. That is the job of the next two mechanisms.

Above the leaves, each pod has 4 spines, and every rail leaf connects to all 4. To join the 5 pods,
spine 1 of every pod connects to the two **super-spines** of plane 1, spine 2 of every pod to plane 2,
and so on. That makes 4 planes, each with its own super-spines. Losing a super-spine costs one plane
half its capacity, nothing more.

**ECMP and the hash.** Between any two pods there are many equal paths: 4 spines up, 2 super-spines in
each plane. ECMP lets a switch use all of them. But it never splits one TCP connection across paths,
because the packets would arrive out of order. Instead it **hashes** each packet's header fields to a
number and uses that number to pick a path. Same fields, same path, so every packet of a connection
goes the same way.

What goes into the hash matters: hash only the
addresses, and all connections between two servers take one path; add the ports, and they spread.
On Linux this is `net.ipv4.fib_multipath_hash_policy` (0: addresses only; 1: addresses and ports;
3: the fields listed in `fib_multipath_hash_fields`).

Why not send each packet down whichever path is free? RFC 2991 lists what goes wrong. Paths differ
in delay, so packets overtake each other. TCP then takes the late ones for lost, and resends data
that had already arrived ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)).
Hashing by flow avoids that.

It pays with blindness: the hash sees who is talking, never how much they say. With thousands of
small flows that hardly matters. With a few huge ones, called **elephant flows**, it does. Meta
reported that ECMP performed poorly for training because the flows offered it so little variety
([Meta engineering blog, 2024](https://engineering.fb.com/2024/08/05/data-center-engineering/roce-network-distributed-ai-training-at-scale/)).

The hash has a trap. If two switches in a row compute the same hash, the second one's choice follows
from the first one's: **hash polarization**. Here every switch is a container on one Linux kernel,
with one hash key for all of them. A key per network namespace (`fib_multipath_hash_seed`) came in
Linux 6.11, and the PYITE virtual machine runs 6.8. With the same fields everywhere, each spine sent
every flow one leaf gave it to the same super-spine. We measured it: of 64 flows from `p1-gpu4` to
pod 2, each spine's other super-spine link carried none.

So each tier hashes a different set of fields (policy 3). The rail leaves hash addresses, protocol and
ports (`0x0037`), the spines leave out the protocol (`0x0033`), the super-spines the destination
address (`0x0035`). All keep the ports, so flows still spread, and a different input gives an
unrelated hash. Measured the same way after the change, over three starts and two destination pods,
every spine-to-super-spine link carried between 3 and 15 of the 64 flows.

**BGP unnumbered.** This fabric follows the design in RFC 7938: BGP is the only routing protocol, with
one AS number per leaf. There is no interior gateway protocol such as Open Shortest Path First (OSPF) or
Intermediate System to Intermediate System (IS-IS). That is a choice, not a law: the RFC itself calls it
common to rely on an interior protocol in a data center.

So why use BGP, a protocol made for the Internet, inside one building? RFC 7938 summarizes
operational experience with very large data centers, with an emphasis on operational simplicity and
network stability. Among its reasons for BGP are two:

- **Less machinery.** BGP leaves reliable delivery to TCP, where a link-state protocol such as OSPF
  implements its own adjacency handling and flow control.
- **Less noise.** A link-state protocol tells every router in the area about every failure. A BGP router
  passes on only its best path, so a failure is hidden as soon as another path exists
  ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)).

The RFC is open about BGP's reputation too: it was seen as slow, and as needing a lot of configuration
with no way to discover its neighbors. The second complaint is the one that unnumbered links answer.

Giving each of the 200-odd switch-to-switch links its own IPv4 subnet is tedious and error-prone, so
these links have **no IPv4 addresses at all**. That is what **unnumbered** means here. Every
interface has an IPv6 link-local address of its own. Each switch does three things:

1. It learns its neighbor's link-local address from IPv6 router advertisements.
2. It opens a BGP session to that address.
3. It advertises IPv4 routes with an IPv6 next hop (RFC 8950, formerly RFC 5549).

In FRR a neighbor is named by its interface: `neighbor eth1 interface`.

RFC 8950's introduction describes the case the encoding was written for: carriers that must
join islands of IPv4 across a core that runs only IPv6
([RFC 8950 §1](https://www.rfc-editor.org/rfc/rfc8950.html#section-1)). A fabric without IPv4 on its
links is, in the lesson's own comparison, the same problem in miniature.

The cost is in daily work. A link-local next hop tells you nothing about which switch it belongs to,
so you read the interface name instead.

<details class="deeper"><summary>Going deeper: an IPv4 route with an IPv6 next hop</summary>

Three pieces make an unnumbered session work, all visible in this lab:

1. **Finding the neighbor.** FRR's `neighbor eth1 interface` sets up an unnumbered peer: the session
   runs between the two IPv6 link-local addresses, and the FRR documentation notes that it is meant
   for point-to-point links. To learn the far end's link-local address, `bgpd` asks `zebra` to send
   IPv6 router advertisements on the interface (FRR's `bgp ipv6-auto-ra`, on by default).
2. **Agreeing on the encoding.** In the `OPEN` message each side sends the Extended Next Hop Encoding
   capability (capability code 5, RFC 8950 §4), saying "I accept IPv4 routes with IPv6 next hops".
   FRR turns it on automatically when peering over a link-local address.
3. **Sending the route.** An IPv4 route then travels in `MP_REACH_NLRI`, the BGP attribute that holds
   prefixes (Network Layer Reachability Information, NLRI) together with their next hop. Here that
   next hop is 16 or 32 bytes long: a global IPv6 address, or a global plus a link-local one
   (RFC 8950 §3).

The result is what Investigate question 1 shows: IPv4 prefixes whose next hop is a neighbor's
`fe80::` address, and no IPv4 subnet on any fabric link.

</details>

**Incast, RED and ECN.** Say 5 servers each send a 2 megabyte (MB) checkpoint to one storage server
at the same instant. All five bursts meet at the storage server's switch port. The port can send only
so fast, so a queue builds. Many senders converging on one port like this is called **incast**.

- **A plain queue** fills up and drops packets. TCP notices the loss, by duplicate acknowledgments or
  a retransmission timeout, and resends. That wait is what stalls a job.
- **RED** starts acting before the queue is full.
- **ECN** changes what that action is. Instead of dropping a packet, the switch sets two bits in its
  Internet Protocol (IP) header to "Congestion Experienced". The receiver echoes the mark back. The
  sender slows down as it would for a dropped packet (RFC 3168 §5), without losing one.

A study of storage networks shows how bad it can get. When many storage servers answered one client at
once, the switch buffer overflowed and whole windows of packets were lost. TCP sat out timeouts of
hundreds of milliseconds on a network whose transfers take far less
([Phanishayee et al., 2008](https://www.usenix.org/legacy/event/fast08/tech/full_papers/phanishayee/phanishayee_html/index.html)).
Here the direction is reversed, many writers and one storage server, but the crowded port is the
same.

RED is the older half of the answer. Two of its ideas matter here. It watches the *average* queue, so
a short burst passes unpunished. And it picks packets at random, so that connections don't all slow
down, and speed up again, in step. The paper that introduced RED already said a router could set a
bit in the header instead of dropping
([Floyd and Jacobson, 1993](https://www.cs.princeton.edu/courses/archive/fall06/cos561/papers/red.pdf)).

ECN gave that bit a standard place in IP. Its reasoning: once a router notices congestion before the
queue is full, it no longer has to drop a packet to say so
([RFC 3168 §1](https://www.rfc-editor.org/rfc/rfc3168.html#section-1)). ECN isn't a guarantee,
though. A packet that arrives at a full queue is still dropped
([RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5)).

The catch with RED is tuning. Good thresholds depend on the traffic and are hard to predict. For that
reason the Internet Engineering Task Force (IETF) no longer recommends RED as the default, though it
still recommends active queue management in general
([RFC 7567 §1.2](https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2)).

<details class="deeper"><summary>Going deeper: where incast and RED come from</summary>

**Incast.** The name comes from storage. The 2008 study of the problem credits it to Nagle and
colleagues, who saw throughput collapse when many storage servers answered one client at once
([Phanishayee et al., 2008](https://www.usenix.org/legacy/event/fast08/tech/full_papers/phanishayee/phanishayee_html/index.html)).

**RED.** Sally Floyd and Van Jacobson published it in 1993, at Lawrence Berkeley Laboratory
([Floyd and Jacobson, 1993](https://www.cs.princeton.edu/courses/archive/fall06/cos561/papers/red.pdf)).
The IETF stopped recommending it as the default in 2015
([RFC 7567 §1.2](https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2)).

</details>

Both ends have to support ECN (here `net.ipv4.tcp_ecn=1`), and the queue has to be set to mark.

## The network

```mermaid
flowchart TB
  corp["Company network · AS64600<br/>researcher"]
  B["2 borders · AS65401-65402<br/>summary 172.16.0.0/12"]
  subgraph fe["Front-end and storage fabric"]
    FS["2 front-end spines · AS65300"]
    FL["5 front-end leaves, one per pod"]
    SL["2 storage leaves<br/>4 storage servers + scheduler"]
  end
  subgraph be["Back-end GPU fabric (rails)"]
    SS["8 super-spines · 4 planes × 2 · AS65000"]
    SP["20 spines · 4 per pod · AS6510P"]
    RL["40 rail leaves · 8 per pod · AS65201-65240"]
  end
  G["20 GPU servers · 5 pods × 4<br/>NIC 1 front-end, NICs 2-9 rails 1-8"]
  corp --- B --- FS
  FS --- FL & SL
  SS --- SP --- RL
  FL --- G
  RL --- G
```

| Part | Switches | AS numbers | Links |
|---|---|---|---|
| Back-end super-spines | `ss11`, `ss12` (plane 1) … `ss41`, `ss42` (plane 4) | 65000 | to spine *k* of every pod, *k* = plane |
| Back-end spines | `p1-spine1` … `p5-spine4` | 65101-65105 (one per pod) | to all 8 rail leaves of the pod |
| Rail leaves | `p1-rail1` … `p5-rail8` | 65201-65240 | to the pod's 4 spines; one port per GPU server |
| Front-end | `fe-spine1`, `fe-spine2`; `fe-leaf1` … `fe-leaf5`; `storage-leaf1`, `-2` | 65300; 65301-65305; 65311-65312 | leaves to both spines |
| Edge | `border1`, `border2`; `corp` | 65401-65402; 64600 | borders to both front-end spines, and to `corp` |

All fabric links are unnumbered. Only the two links from the borders to `corp` have addresses
(10.250.0.0/31 and 10.250.0.2/31).

### Addresses

| Prefix | What |
|---|---|
| `10.R.P.0/24` | rail *R* in pod *P*; gateway `.1` on the rail leaf; GPU server *S* is `.1S` (`p2-gpu3` on rail 5 is `10.5.2.13`) |
| `172.16.P.0/24` | pod *P*'s front-end; GPU server *S* is `.1S` |
| `172.17.1.0/24` | storage leaf 1: `storage1` `.10`, `storage2` `.11` |
| `172.17.2.0/24` | storage leaf 2: `storage3` `.10`, `storage4` `.11`, `scheduler` `.100` |
| `192.168.100.0/24` | the company's users: `researcher` `.10` |
| `10.255.0.0/24`, `10.254.0.0/24`, `10.253.0.0/24` | loopbacks: back-end, front-end, edge |

Each GPU server has a route per rail (`10.R.0.0/16` via that rail's NIC) and a policy rule per rail
address, so anything sent from the rail-*R* address leaves on the rail-*R* card. Its default route
is the front-end.

### The applications

| Server | Runs |
|---|---|
| `p1-gpu1` … `p5-gpu4` | the training job (`nf-collective`): a ring on every rail. Every 4 s each server sends 128 kilobytes (KB) to the next server in the ring on that rail and waits for a 1-byte acknowledgment. Step times per rail in `/run/collective.json`. |
| every GPU server | a checkpoint every 30 s: 2 MB to its storage server on TCP 9200, all servers at the same instant (`/var/log/checkpoint.log`) |
| `p1-gpu1` | a large transfer to `p3-gpu1` on rail 1: iperf3, eight TCP streams |
| `storage1` … `storage4` | take checkpoints on TCP 9200 (5 GPU servers each) |
| `scheduler` | the job scheduler's web page on port 80 |
| `researcher` | opens the scheduler's page every 5 s |

The rings run in order `p1-gpu1` → `p1-gpu2` → … → `p5-gpu4` → `p1-gpu1`, the same order on every rail.

## Watch

The lab carries six flows (`lab.yaml`, `flows:`), each the life of one packet:

| Flow | What it shows |
|---|---|
| `rail-in-pod` | one ring step inside a pod: one switch, bridged |
| `rail-cross-pod` | the step where the ring leaves pod 1: five switches, two hashes |
| `cross-rail` | rail 1 to rail 2: the path collectives avoid |
| `checkpoint-incast` | twenty servers writing at once, and the storage port's queue |
| `elephant-ecmp` | eight streams spread over four planes |
| `researcher-scheduler` | a user, a border summary and the front-end |

A good first look is a ring step as it leaves the pod:

```bash node=p1-gpu4
traceroute -n -q 1 -w 1 -T -p 9100 --sport=40000 -s 10.1.1.14 10.1.2.11
```

Five routers: the rail leaf, a spine, a super-spine, pod 2's spine, then pod 2's rail leaf, and
then the server. `-T` sends TCP probes to the ring's port, all from one source port (`--sport=`), so
every probe hashes like one connection and the hops form one path. Run it again with other source
ports (40001, 40002, ...) and the middle hops change: that's the hash. A plain `traceroute` changes
the port with every probe, so each hop it prints may come from a different path.

Then look at the training job from one server:

```bash node=p1-gpu1
python3 -m json.tool /run/collective.json
```

## Investigate

Answer each from the live network. The command is a starting point, not the whole answer.

1. **What is the next hop of a route in this fabric?** `show ip route 10.1.2.0/24` on `p1-rail1`.
   Where did those addresses come from, and why is there no IPv4 address on `eth1`?
   (`show bgp neighbors eth1`, `show interface eth1`)
2. **How many equal paths does `p1-rail1` have to pod 3's rail-1 subnet, and how many does
   `p1-spine1` have?** Multiply them: how many distinct paths are there from `p1-gpu1` to `p3-gpu1`?
3. **Why do all spines of a pod share one AS number, and all super-spines another?** What would
   happen to a route that went up from pod 1 to a super-spine and came back down into pod 1?
   (`show bgp ipv4 unicast 10.1.1.0/24` on `p1-spine1`)
4. **Why does `p1-gpu1` use its rail-1 card to reach `10.1.3.11` but its front-end card to reach
   `172.17.1.10`?** `ip route`, `ip rule` and `ip route show table 101` on `p1-gpu1`.
5. **What does the company router know about the cluster?** `show ip route` on `corp`. Why does it
   see one route, and what does each border know?
6. **What happens on a storage port during a checkpoint?** Run `tc -s qdisc show dev eth3` on
   `storage-leaf2` a few times across a half-minute boundary. What do *marked* and *early* count?

## Summary

- A GPU cluster has two networks here: a front-end for storage, users and the scheduler, and a back-end
  that only the GPUs use. The back-end takes 68 of the lab's 80 switches.
- In a ring all-reduce each server sends only to the next one. Every member waits for a neighbor, so
  one slow port holds up the whole ring.
- Rails keep same-numbered GPUs of a pod one switch apart. The price is that traffic between rails has
  to climb to a spine, or change rails inside the server first.
- ECMP keeps each connection on one path by hashing header fields. The hash knows nothing about how much
  a flow sends, so a few elephant flows can crowd one link.
- If two tiers compute the same hash, part of the links stay empty. This fabric avoids that by hashing a
  different set of fields at each tier.
- The fabric runs BGP alone, on links with no IPv4 addresses. Each IPv4 route points to a neighbor's
  IPv6 link-local address.
- When checkpoints collide on a storage port, RED acts before the queue is full and ECN marks packets
  instead of dropping them. A packet that finds the queue full is still dropped.
- You traced a ring step between pods through five routers, and read the job's step times and the
  storage port's queue counters on the live network.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Collective | An exchange in which every GPU of a job shares its data with the others and waits for theirs | Scenario |
| All-reduce | The collective that combines everyone's values and gives everyone the result | Concepts: Why a ring |
| Rail | The network cards with the same number, one per server, wired to the same leaf | Concepts: Rails |
| Pod | A group of servers that share one set of rail leaves; 4 servers and 8 leaves here | Concepts: Pods and planes |
| Plane | One spine from every pod plus the two super-spines that join them | Concepts: Pods and planes |
| Clos network | Many small switches joined into one network that serves many endpoints | Concepts: Pods and planes |
| Equal-cost multipath (ECMP) | Using several equal paths at once, with a hash of header fields choosing one per connection | Concepts: ECMP and the hash |
| Hash polarization | A second switch's choice follows from the first one's, because both compute the same hash | Concepts: ECMP and the hash |
| BGP unnumbered | BGP sessions between IPv6 link-local addresses, on links with no IPv4 subnet | Concepts: BGP unnumbered |
| Incast | Many senders converging on one switch port at the same time | Concepts: Incast, RED and ECN |
| Random Early Detection (RED) | Acting on randomly picked packets, based on the average queue, before the queue is full | Concepts: Incast, RED and ECN |
| Explicit Congestion Notification (ECN) | Marking a packet's IP header to signal congestion instead of dropping the packet | Concepts: Incast, RED and ECN |

## Verify

```bash
labctl check big-ai-data-center
```

This lab is informational for now: the network starts healthy and stays that way until you change
it. The checks are baselines that pass once it has converged. Hands-on challenges come in a later
release.

## Further consideration

- **PFC and lossless Ethernet.** With Priority Flow Control a full queue pauses the sender instead
  of dropping. What could go wrong when pauses spread from switch to switch, and why would you want
  ECN to act before PFC does?
- **Losing a spine.** Pull one of pod 1's spines (`labctl link`) and watch the step times. How much of
  the pod's capacity went with it, and how long did BGP take to move the traffic? What would
  Bidirectional Forwarding Detection (BFD) change?
- **Hashing is not balancing.** Eight streams over four paths spread only roughly evenly, and a
  collective of a few huge flows can still collide on one link. What would it take to spread the
  packets of one flow over all paths, and who would then have to put them back in order?
- **Why not one big network?** Suppose training ran on the front-end network too. What would the
  checkpoint bursts do to the collectives if they shared ports?
- **Scale.** NVIDIA's DGX B200 reference architecture uses scalable units of 32 systems (256 GPUs).
  Count the ports and switches for 1024 servers in this design.

## Reference

- RFC 7938, Use of BGP for Routing in Large-Scale Data Centers, §5.2.1 (ASN allocation per tier): https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1
- RFC 8950, Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop, §3–4 (next-hop length and the Extended Next Hop Encoding capability): https://www.rfc-editor.org/rfc/rfc8950.html#section-4
- RFC 3168, The Addition of Explicit Congestion Notification (ECN) to IP, §5 (response to a CE mark): https://www.rfc-editor.org/rfc/rfc3168.html#section-5
- RFC 2309 and RFC 7567, recommendations on queue management (RED)
- RFC 2992, Analysis of an Equal-Cost Multi-Path Algorithm
- RFC 5681 §3.2 (fast retransmit after duplicate acknowledgments) and RFC 6298 (retransmission timeout): https://www.rfc-editor.org/rfc/rfc5681.html#section-3.2
- NVIDIA, DGX SuperPOD B200 reference architecture, Key Components: scalable units of 32 DGX B200 systems, rail-optimized NDR400 InfiniBand compute fabric: https://docs.nvidia.com/dgx-superpod/reference-architecture-scalable-infrastructure-b200/latest/dgx-superpod-components.html
- NVIDIA developer blog, "Doubling all2all Performance with NVIDIA Collective Communication Library 2.12" (rail-optimized topology, PXN): https://developer.nvidia.com/blog/doubling-all2all-performance-with-nvidia-collective-communication-library-2-12/
- IEEE 802.1Qbb, Priority-based Flow Control (scope and purpose): https://1.ieee802.org/dcb/802-1qbb/
- Linux kernel ip-sysctl documentation, `fib_multipath_hash_policy`, `fib_multipath_hash_fields` (the field bits) and `fib_multipath_hash_seed`: https://docs.kernel.org/networking/ip-sysctl.html
- Linux 6.11 release notes, a per-namespace `fib_multipath_hash_seed`: https://kernelnewbies.org/Linux_6.11
- FRR BGP documentation: unnumbered peers (`neighbor PEER interface`), `capability extended-nexthop`, `bgp ipv6-auto-ra`, `maximum-paths`, `aggregate-address`: https://docs.frrouting.org/en/latest/bgp.html
- Linux `tc-red(8)`
- Adithya Gangidi et al. (Meta), "RDMA over Ethernet for Distributed AI Training at Meta Scale", ACM SIGCOMM 2024 (a dedicated backend network; few, bursty, large flows): https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf
- Meta engineering blog, "RoCE networks for distributed AI training at scale", August 5, 2024 (ECMP with low flow entropy): https://engineering.fb.com/2024/08/05/data-center-engineering/roce-network-distributed-ai-training-at-scale/
- Pitch Patarasuk and Xin Yuan, "Bandwidth Optimal All-reduce Algorithms for Clusters of Workstations", Journal of Parallel and Distributed Computing 69(2), February 2009, pp. 117-124, DOI 10.1016/j.jpdc.2008.09.002 (ring all-reduce and its limits): https://www.cs.fsu.edu/~xyuan/paper/09jpdc.pdf
- Mohammad Al-Fares, Alexander Loukissas and Amin Vahdat, "A Scalable, Commodity Data Center Network Architecture", ACM SIGCOMM 2008 (many small switches; Charles Clos): https://cseweb.ucsd.edu/~vahdat/papers/sigcomm08.pdf
- Charles Clos, "A Study of Non-Blocking Switching Networks", Bell System Technical Journal 32(2), March 1953, pp. 406-424 (also cited in RFC 7938; the Internet Archive lists the issue): https://archive.org/details/bstj32-2-406
- RFC 2991, Multipath Issues in Unicast and Multicast Next-Hop Selection, §2 (why packets of one flow should share a path): https://www.rfc-editor.org/rfc/rfc2991.html#section-2
- RFC 7938 §5.1 (why BGP is the only routing protocol in that design; the abstract states the simplicity and stability emphasis): https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1
- RFC 8950 §1 (IPv4 islands across an IPv6 core): https://www.rfc-editor.org/rfc/rfc8950.html#section-1
- Amar Phanishayee et al., "Measurement and Analysis of TCP Throughput Collapse in Cluster-based Storage Systems", USENIX FAST 2008 (incast and its name): https://www.usenix.org/legacy/event/fast08/tech/full_papers/phanishayee/phanishayee_html/index.html
- Sally Floyd and Van Jacobson, "Random Early Detection Gateways for Congestion Avoidance", IEEE/ACM Transactions on Networking, August 1993: https://www.cs.princeton.edu/courses/archive/fall06/cos561/papers/red.pdf
- RFC 3168 §1 (marking instead of dropping): https://www.rfc-editor.org/rfc/rfc3168.html#section-1
- RFC 7567 §1.2 (RED no longer recommended as the default): https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2
