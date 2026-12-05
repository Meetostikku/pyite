# An AI data center

## Scenario

You've joined the network team of a research lab that trains its own artificial intelligence (AI) models. The lab owns one GPU
cluster: 20 servers, each with eight GPUs (graphics processing units) and nine network cards. One card
(network interface card, NIC) connects the server to everything ordinary: the job scheduler, the storage servers and the people who
use the cluster. The other eight, one per GPU, connect to a separate network that exists only so the
GPUs can talk to each other while they train a model. That second network is the expensive one, and
it's the one this lab is about.

Training a model is a team effort among GPUs. Each GPU works on its own slice of the data, and every
couple of seconds all of them have to agree on what they learned: each one sends its share to the
others and waits until everyone has heard from everyone. That exchange is called a **collective**, and
the whole job moves only as fast as its slowest exchange. One slow port, one switch that spreads
traffic badly, one dropped packet that TCP (Transmission Control Protocol) has to resend, and thousands of GPUs sit idle waiting. In a
real cluster that idle time costs more than the network did.

This is a big lab: 80 switches (FRRouting routers playing switches) and 26 servers, deployed on your
laptop. The switches route with BGP (Border Gateway Protocol). There's no step-by-step. First you **watch** the cluster work, then you **investigate** why
it's built the way it is. For now the lab is informational: it starts healthy, and hands-on
challenges come in a later release.

> Start it with `labctl start big-ai-data-center`. It needs about a minute after the deploy to
> converge: 200 BGP sessions come up, then the training job finds its partners and starts stepping.
> `labctl check big-ai-data-center --wait 120` waits for the baseline checks.

### What this lab can and can't show

Real AI fabrics run at 400 Gbit/s per port and use remote direct memory access (RDMA) over Converged Ethernet (RoCE): the network
cards copy GPU memory straight into each other, with no TCP. To make that work without losses they
use Priority Flow Control (PFC), which lets a switch tell its neighbour to pause sending. **None of
that exists here.** The links are Linux virtual Ethernet pairs, which have no PFC, no RDMA and no
RoCE, and the "GPUs" are Linux servers sending TCP.

What is real: the topology (rails, pods, planes), BGP exactly as these fabrics run it (one autonomous system, or AS, per
switch, unnumbered links), equal-cost multipath (ECMP) hashing, the Random Early Detection (RED) and
Explicit Congestion Notification (ECN) queueing that real fabrics use alongside PFC,
and traffic with the shape of a training job: a ring collective on every rail, checkpoint bursts to
storage, and a large transfer. Every rate is scaled down about 1000 times, so a rail port is
100 Mbit/s and a storage port 50 Mbit/s. The behaviour you'll see (queues building, marks, ECMP
imbalance, one slow port slowing a whole ring) happens the same way at full speed.

## Concepts

**Rails.** Inside a GPU server, GPU 1 sits next to network card 1, GPU 2 next to card 2, and so on.
A rail-optimized network wires card 1 of every server in a group to one switch (the rail-1 leaf),
card 2 to another (the rail-2 leaf), and so on: eight rails, eight leaves per group. Collective
libraries (the NVIDIA Collective Communications Library, NCCL, on NVIDIA GPUs) pair GPU 1 with GPU 1 on other servers, GPU 2 with GPU 2, so almost all
traffic stays on one rail. When GPU 1 does need to reach GPU 2 on another server, the library first
moves the data inside the server, over the GPUs' own links, to the card on the right rail. So the
network rarely carries traffic from one rail to another.

**Pods and planes.** A pod (NVIDIA calls it a scalable unit) is a group of servers that share one set
of rail leaves. Here a pod is 4 servers and 8 rail leaves (real ones are 32 servers). Above the leaves,
each pod has 4 spines, and every rail leaf connects to all 4. To join the 5 pods, spine 1 of every pod
connects to the two **super-spines** of plane 1, spine 2 of every pod to plane 2, and so on: 4 planes,
each with its own super-spines. Losing a super-spine costs one plane half its capacity, nothing more.

**ECMP and the hash.** Between any two pods there are many equal paths: 4 spines up, 2 super-spines in
each plane. ECMP lets a switch use all of them, but it never splits one TCP
connection across paths, because the packets would arrive out of order. Instead it **hashes** each
packet's header fields to a number and uses that number to pick a path. Same fields, same path, so
every packet of a connection goes the same way. What goes into the hash matters: hash only the
addresses, and all connections between two servers take one path; add the ports, and they spread.
On Linux this is `net.ipv4.fib_multipath_hash_policy` (0: addresses only; 1: addresses and ports).

**BGP unnumbered.** Large fabrics run BGP, not an interior gateway protocol such as Open Shortest Path First (OSPF) or
IS-IS (Intermediate System to Intermediate System), with one AS number per
leaf (Request for Comments, RFC, 7938). Giving each of 400 links its own IPv4 subnet is tedious and error-prone, so these links
have **no IPv4 addresses at all**. Every interface has an IPv6 link-local address of its own. Each switch
learns its neighbour's link-local address from IPv6 router advertisements, opens a BGP session to it,
and advertises IPv4 routes with an IPv6 next hop (RFC 8950, formerly RFC 5549). In FRR the whole
neighbour configuration is `neighbor eth1 interface`.

**Incast, RED and ECN.** When 5 servers each send a 2 megabyte (MB) checkpoint to one storage server at the same
instant, all five bursts meet at the storage server's switch port. The port can send only so fast,
so a queue builds. A plain queue fills up and drops packets; TCP notices the loss after a timeout
and resends, and that wait is what stalls a job. RED starts acting before the queue
is full. ECN changes what that action is: instead of dropping a
packet, the switch sets two bits in its Internet Protocol (IP) header to "Congestion Experienced". The receiver echoes
the mark back, and the sender slows down as if a packet had been lost, without losing one. Both ends
have to support ECN (here `net.ipv4.tcp_ecn=1`) and the queue has to be set to mark.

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
| `p1-gpu1` … `p5-gpu4` | the training job (`nf-collective`): a ring on every rail. Every 4 s each server sends 128 kilobytes (KB) to the next server in the ring on that rail and waits for a 1-byte acknowledgement. Step times per rail in `/run/collective.json`. |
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
traceroute -n -q 1 -w 1 -s 10.1.1.14 10.1.2.11
```

Four routed hops: the rail leaf, a spine, a super-spine, pod 2's spine, then pod 2's rail leaf and the
server. Run it twice with different source ports (`-p`) and the middle hops may change: that's the hash.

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

## Verify

```bash
labctl check big-ai-data-center
```

This lab is informational for now: the network starts healthy and stays that way until you change
it. The checks are baselines that pass once it has converged. Hands-on challenges come in a later
release.

## Further consideration

- **PFC and lossless Ethernet.** RoCE fabrics add Priority Flow Control so a full queue pauses the
  sender instead of dropping. ECN then keeps pauses rare. Read about PFC deadlock and why operators
  tune ECN to act long before PFC would.
- **Losing a spine.** Pull one of pod 1's spines (`labctl link`) and watch the step times. How much of
  the pod's capacity went with it, and how long did BGP take to move the traffic? What would Bidirectional Forwarding Detection (BFD) change?
- **Hashing is not balancing.** Eight streams over four paths spread only roughly evenly, and a
  collective of a few huge flows can still collide on one link. Newer fabrics spray packets of one flow
  over all paths (adaptive routing, the Ultra Ethernet Consortium's packet spraying) and fix the order
  in the network card.
- **Why not one big network?** Some clusters run training on the front-end network too. What would the
  checkpoint bursts do to the collectives if they shared ports?
- **Scale.** A real scalable unit is 32 servers and 256 GPUs; the largest clusters join dozens of them.
  Count the ports and switches for 1024 servers in this design.

## Reference

- RFC 7938, Use of BGP for Routing in Large-Scale Data Centers
- RFC 8950, Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop
- RFC 3168, The Addition of Explicit Congestion Notification (ECN) to IP
- RFC 2309 and RFC 7567, recommendations on queue management (RED)
- RFC 2992, Analysis of an Equal-Cost Multi-Path Algorithm
- NVIDIA, "DGX SuperPOD reference architecture" (rail-optimized compute fabric)
- FRRouting documentation: BGP (unnumbered, `maximum-paths`, `aggregate-address`); Linux `tc-red(8)`
