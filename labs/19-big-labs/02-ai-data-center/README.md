# An AI data center

## Before you start

This lab puts a whole cluster's network together and teaches none of its pieces from the start. If
one is new to you, work through its module first:

- `16-ai-networking`: collectives, rails, hashing over equal paths, elephant flows and congestion
  signalling.
- `15-datacenter`: Clos fabrics and the routed underlay.
- `08-bgp`: the routing protocol every switch here runs. `tcp-queues-ecn-ecn`: congestion marks
  instead of drops.

## Scenario

You've joined the network team of a research lab that trains its own artificial intelligence (AI)
models. The lab owns one graphics processing unit (GPU) cluster: 20 servers, each with eight GPUs
and nine network cards (network interface cards, NICs).

- One card connects the server to everything ordinary: the job scheduler, the storage servers and
  the people who use the cluster.
- The other eight, one per GPU, connect to a separate network. It exists only so the GPUs can talk to
  each other while they train a model.

That second network is the expensive one, and it's the one this lab is about.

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
Converged Ethernet (RoCE). There, Priority Flow Control (PFC) lets a switch pause its neighbour per
traffic class. PFC is Institute of Electrical and Electronics Engineers (IEEE) standard 802.1Qbb, and
the standard says it is intended to eliminate frame loss due to congestion.

**None of that exists here.** The links are Linux virtual Ethernet pairs, which have no PFC, no RDMA
and no RoCE. The "GPUs" are Linux servers sending TCP.

What is real:

- **The topology**: rails, pods and planes.
- **BGP as Request for Comments (RFC) 7938 describes it for large data centers**: one autonomous
  system (AS) per leaf, one per pod's set of spines, one for all super-spines, and unnumbered links.
- **Equal-cost multipath (ECMP) hashing.**
- **The queueing**: Random Early Detection (RED) and Explicit Congestion Notification (ECN), which
  Ethernet fabrics can combine with PFC.
- **Traffic with the shape of a training job**: a ring collective on every rail, checkpoint bursts to
  storage, and a large transfer.

Every rate is scaled down by thousands of times. A rail port is 100 Mbit/s here, against 400 Gbit/s in
the NVIDIA design above (4000 times more). A storage port is 50 Mbit/s. The behaviour you'll see
comes from the same mechanisms as at full speed, though the timings differ: queues building, marks,
ECMP imbalance, and one slow port slowing a whole ring.

## Concepts for this lab

**Rails.** Inside a GPU server, each GPU has its own network card. A rail-optimized network wires
card 1 of every server in a group to one switch (the rail-1 leaf), card 2 to another (the rail-2
leaf), and so on: eight rails, eight leaves per group. NVIDIA describes the design this way ("NIC-0
from each DGX system is connected to the same leaf switch"). It says the design helps all-reduce
performance while minimizing interference between flows.

What if data must reach a GPU on another rail? The NVIDIA Collective Communications Library (NCCL)
has a feature for that from version 2.12: PCI × NVLink (PXN), named after Peripheral Component
Interconnect (PCI) and NVLink. NCCL first moves the data inside the server, over NVLink, to a GPU on
the destination's rail. Then it sends it without crossing rails. In this lab the ring collective
stays on one rail.

**Pods and planes.** A pod (NVIDIA calls it a scalable unit) is a group of servers that share one set
of rail leaves. Here a pod is 4 servers and 8 rail leaves. In NVIDIA's DGX B200 SuperPOD reference
architecture a scalable unit is 32 systems; other generations differ.

Above the leaves, each pod has 4 spines, and every rail leaf connects to all 4. To join the 5 pods,
spine 1 of every pod connects to the two **super-spines** of plane 1, spine 2 of every pod to plane 2,
and so on. That makes 4 planes, each with its own super-spines. Losing a super-spine costs one plane
half its capacity, nothing more.

**ECMP and the hash.** Between any two pods there are many equal paths: 4 spines up, 2 super-spines in
each plane. ECMP lets a switch use all of them. But it never splits one TCP connection across paths,
because the packets would arrive out of order. Instead it **hashes** each packet's header fields to a
number and uses that number to pick a path. Same fields, same path, so
every packet of a connection goes the same way. What goes into the hash matters: hash only the
addresses, and all connections between two servers take one path; add the ports, and they spread.
On Linux this is `net.ipv4.fib_multipath_hash_policy` (0: addresses only; 1: addresses and ports;
3: the fields listed in `fib_multipath_hash_fields`).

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

**BGP unnumbered.** Large fabrics run BGP with one AS number per leaf (RFC 7938). They don't run an
interior gateway protocol such as Open Shortest Path First (OSPF) or Intermediate System to
Intermediate System (IS-IS). Giving each of 400 links its own IPv4 subnet is tedious and error-prone,
so these links have **no IPv4 addresses at all**. Every interface has an IPv6 link-local address of
its own. Each switch does three things:

1. It learns its neighbour's link-local address from IPv6 router advertisements.
2. It opens a BGP session to that address.
3. It advertises IPv4 routes with an IPv6 next hop (RFC 8950, formerly RFC 5549).

In FRR the whole neighbour configuration is `neighbor eth1 interface`.

<details class="deeper"><summary>Going deeper: an IPv4 route with an IPv6 next hop</summary>

Three pieces make an unnumbered session work, all visible in this lab:

1. **Finding the neighbour.** FRR's `neighbor eth1 interface` sets up an unnumbered peer: the session
   runs between the two IPv6 link-local addresses, and the FRR documentation notes that it is meant
   for point-to-point links. To learn the far end's link-local address, `bgpd` asks `zebra` to send
   IPv6 router advertisements on the interface (FRR's `bgp ipv6-auto-ra`, on by default).
2. **Agreeing on the encoding.** In the `OPEN` message each side sends the Extended Next Hop Encoding
   capability (capability code 5, RFC 8950 §4), saying "I accept IPv4 routes with IPv6 next hops".
   FRR turns it on automatically when peering over a link-local address.
3. **Sending the route.** An IPv4 route then travels in `MP_REACH_NLRI` with a 16- or 32-byte next
   hop: a global IPv6 address, or a global plus a link-local one (RFC 8950 §3).

The result is what Investigate question 1 shows: IPv4 prefixes whose next hop is a neighbour's
`fe80::` address, and no IPv4 subnet on any fabric link.

</details>

**Incast, RED and ECN.** Say 5 servers each send a 2 megabyte (MB) checkpoint to one storage server
at the same instant. All five bursts meet at the storage server's switch port. The port can send only
so fast, so a queue builds.

- **A plain queue** fills up and drops packets. TCP notices the loss, by duplicate acknowledgements or
  a retransmission timeout, and resends. That wait is what stalls a job.
- **RED** starts acting before the queue is full.
- **ECN** changes what that action is. Instead of dropping a packet, the switch sets two bits in its
  Internet Protocol (IP) header to "Congestion Experienced". The receiver echoes the mark back. The
  sender slows down as it would for a dropped packet (RFC 3168 §5), without losing one.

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
  the pod's capacity went with it, and how long did BGP take to move the traffic? What would Bidirectional Forwarding Detection (BFD) change?
- **Hashing is not balancing.** Eight streams over four paths spread only roughly evenly, and a
  collective of a few huge flows can still collide on one link. What would it take to spread the packets of one flow
  over all paths, and who would then have to put them back in order?
- **Why not one big network?** Suppose training ran on the front-end network too. What would the
  checkpoint bursts do to the collectives if they shared ports?
- **Scale.** NVIDIA's DGX B200 reference architecture uses scalable units of 32 systems (256 GPUs).
  Count the ports and switches for 1024 servers in this design.

## Reference

- RFC 7938, Use of BGP for Routing in Large-Scale Data Centers, §5.2.1 (ASN allocation per tier): https://www.rfc-editor.org/rfc/rfc7938#section-5.2.1
- RFC 8950, Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop, §3–4 (next-hop length and the Extended Next Hop Encoding capability): https://www.rfc-editor.org/rfc/rfc8950#section-4
- RFC 3168, The Addition of Explicit Congestion Notification (ECN) to IP, §5 (response to a CE mark): https://www.rfc-editor.org/rfc/rfc3168#section-5
- RFC 2309 and RFC 7567, recommendations on queue management (RED)
- RFC 2992, Analysis of an Equal-Cost Multi-Path Algorithm
- RFC 5681 §3.2 (fast retransmit after duplicate acknowledgements) and RFC 6298 (retransmission timeout): https://www.rfc-editor.org/rfc/rfc5681#section-3.2
- NVIDIA, DGX SuperPOD B200 reference architecture, Key Components: scalable units of 32 DGX B200 systems, rail-optimized NDR400 InfiniBand compute fabric: https://docs.nvidia.com/dgx-superpod/reference-architecture-scalable-infrastructure-b200/latest/dgx-superpod-components.html
- NVIDIA developer blog, "Doubling all2all Performance with NVIDIA Collective Communication Library 2.12" (rail-optimized topology, PXN): https://developer.nvidia.com/blog/doubling-all2all-performance-with-nvidia-collective-communication-library-2-12/
- IEEE 802.1Qbb, Priority-based Flow Control (scope and purpose): https://1.ieee802.org/dcb/802-1qbb/
- Linux kernel ip-sysctl documentation, `fib_multipath_hash_policy`, `fib_multipath_hash_fields` (the field bits) and `fib_multipath_hash_seed`: https://docs.kernel.org/networking/ip-sysctl.html
- Linux 6.11 release notes, a per-namespace `fib_multipath_hash_seed`: https://kernelnewbies.org/Linux_6.11
- FRR BGP documentation: unnumbered peers (`neighbor PEER interface`), `capability extended-nexthop`, `bgp ipv6-auto-ra`, `maximum-paths`, `aggregate-address`: https://docs.frrouting.org/en/latest/bgp.html
- Linux `tc-red(8)`
