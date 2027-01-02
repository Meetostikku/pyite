# AI cluster fabric design

## Introduction

**What this lab is about.** An Artificial Intelligence (AI) training cluster puts one job on many
Graphics Processing Units (GPUs), and every step waits for the slowest transfer between them. The
network that joins the servers has to keep that worst transfer fast. This lab builds the basic shape
of such a network in miniature: two servers, each on two separate networks, and a back-end fabric
of rails, leaves and spines.

**The problem it solves.** Three things stand in the way of a working training fabric.
A server with two networks sends everything out of one of them, so GPU traffic can end up on the
network meant for storage and management. Traffic between rails has to climb to a spine and come down again, and
that only works once every leaf peers with every spine and announces its own GPU subnets. And a fabric that uses only one of its uplinks is a bottleneck however many spines
it has. Each of the lab's three Parts fixes one of them.

**Where it came from.** The module's first lesson, `ai-primer`, tells where these pieces came from,
and `ai-reading-collectives-and-rails` adds the detail: the ring all-reduce from parallel computing,
the leaf-and-spine shape from the telephone network, and rails and separate networks from the
training clusters of recent years. The routing design you finish here is the one RFC 7938, a
Request for Comments from 2016, describes for large data centers: External Border Gateway Protocol
(eBGP) between every leaf and spine ([RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html)).

**Where it's used today.** Meta keeps the front-end and back-end networks of its training clusters
apart ([Gangidi et al., 2024, §3.4](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf)). Alibaba's HPN, a rail-optimized training network,
had been in wide use in Alibaba Cloud for over eight months when its paper appeared
([Qian et al., 2024, §5.2 and §12](https://ennanzhai.github.io/pub/sigcomm24-hpn.pdf)).

**Where this lab fits.** This is the first hands-on lab of the AI cluster networking module. It
follows the readings `ai-primer` and `ai-reading-collectives-and-rails`, and it ends where the next
pair begins: the fabric is non-blocking, but two flows can still hash onto the same uplink.
`ai-reading-ecmp-and-load-balancing` and the lab `ai-ecmp-elephant-flows` take that up.

## Before you start

- `ai-primer`: why training jobs wait for their slowest transfer, and the roles of rails and collectives.
- `ai-reading-collectives-and-rails`: ring all-reduce step by step, scale-up vs scale-out, rail geometry, and Request for Comments (RFC) 7938 eBGP Clos design.
- `dc-leaf-spine-underlay`: leaf-spine topologies, External Border Gateway Protocol (eBGP) underlays, and Equal-Cost Multi-Path (ECMP).
- Linux networking basics: interfaces, a routing table with a default gateway, and what ping and traceroute show.

## Scenario

You are bringing up a two-server Artificial Intelligence (AI) training cluster. Each server (`srv1` and `srv2`) carries two Graphics Processing Units (GPUs). In this lab, each GPU is modeled by its own back-end interface. Each server also has a separate front-end interface, for management and for loading training datasets from `storage`.

Right now the front-end network (`fe1`) works: `srv1` and `srv2` can reach `storage`. The back-end fabric is half done:

- All cables and Internet Protocol (IP) addresses are in place.
- `spine1`, `spine2` and `leaf2` run Border Gateway Protocol (BGP) between their Autonomous Systems (ASes).
- `leaf1` peers only with `spine1`, and it doesn't advertise its GPU subnets.

Your job has three steps. Keep GPU traffic on the back-end rails. Bring up cross-rail eBGP across both spines. Then enable ECMP so the fabric is non-blocking.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `storage` | Dataset server (host) | — | eth1 `192.168.10.10/24` → `fe1` |
| `fe1` | Front-end router (AS 65200) | `10.255.0.200/32` | eth1 `192.168.10.1/24` → `storage`; eth2 `192.168.11.1/24` → `srv1`; eth3 `192.168.12.1/24` → `srv2` |
| `spine1` | Back-end spine (AS 65100) | `10.255.0.101/32` | eth1 `10.0.1.1/31` → `leaf1`; eth2 `10.0.3.1/31` → `leaf2` |
| `spine2` | Back-end spine (AS 65100) | `10.255.0.102/32` | eth1 `10.0.2.1/31` → `leaf1`; eth2 `10.0.4.1/31` → `leaf2` |
| `leaf1` | Rail 0 leaf (AS 65001) | `10.255.0.1/32` | eth1 `10.0.1.0/31` → `spine1`; eth2 `10.0.2.0/31` → `spine2`; eth3 `192.168.1.1/24` → `srv1` GPU 0; eth4 `192.168.2.1/24` → `srv2` GPU 0 |
| `leaf2` | Rail 1 leaf (AS 65002) | `10.255.0.2/32` | eth1 `10.0.3.0/31` → `spine1`; eth2 `10.0.4.0/31` → `spine2`; eth3 `192.168.3.1/24` → `srv1` GPU 1; eth4 `192.168.4.1/24` → `srv2` GPU 1 |
| `srv1` | GPU server 1 (host) | — | eth1 `192.168.11.10/24` (front end); eth2 `192.168.1.10/24` (GPU 0, Rail 0); eth3 `192.168.3.10/24` (GPU 1, Rail 1) |
| `srv2` | GPU server 2 (host) | — | eth1 `192.168.12.10/24` (front end); eth2 `192.168.2.10/24` (GPU 0, Rail 0); eth3 `192.168.4.10/24` (GPU 1, Rail 1) |

## Concepts for this lab

This section teaches every mechanism the tasks use so you can complete the lab even if you skipped the reading lessons. For deeper background on collectives and fabric geometry, see `ai-reading-collectives-and-rails`.

**Why training jobs stall on one slow link (all-reduce collectives).** In distributed Machine Learning (ML) training, every GPU works on its own share of the data and computes gradients. Then all GPUs take part in a synchronized **collective** so that each one ends the step with the same summed result. The one this lab has in mind is the **ring all-reduce**. It splits each GPU's data into *N* slices and passes them around a ring in two phases: scatter-reduce, which adds the slices up, then all-gather, which hands out the finished sums.

No GPU can start the next step until every transfer finishes. So one congested link stalls the entire cluster.

Why a ring? The obvious alternative, one central GPU that adds everything up, puts all the traffic on that GPU's link, so it gets slower with every GPU you add ([Gibiansky, 2017](https://andrew.gibiansky.com/blog/machine-learning/baidu-allreduce/)). In a ring each link carries the same small share. The price is patience: a ring needs more rounds as it grows, and the slowest link in it sets the pace for all. That's why this lab cares so much about where each flow goes.

**Front-end vs back-end separation and Linux Policy-Based Routing (PBR).** A GPU server connects to two physically separate networks:

- The **front-end network** (`fe1`) carries management, job scheduling, and dataset reads from `storage`.
- The **back-end network** (the scale-out fabric) has one dedicated Network Interface Card (NIC) per GPU.

Keeping them apart means a big dataset copy can't add queuing delay to a synchronized collective.

That isn't the only reason to buy two networks. Meta's engineers say they split theirs mostly because they expected the two to **evolve independently**. The back end carries traffic with very different, often conflicting needs, and a private network let them change it faster ([Gangidi et al., 2024](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf)). 

The cost shows up on the server. It now has a foot in each network, and it must choose the right one for every packet it sends. Linux doesn't do that by itself.

On Linux, every host starts with one `main` routing table and one default gateway. On `srv1` that is `192.168.11.1` via `eth1` to `fe1`. The kernel picks which routing table to consult with its **Routing Policy Database (RPDB)**, which you see with `ip rule`. It reads the rules from the lowest priority number to the highest:

| Priority | Rule | Meaning |
|---|---|---|
| `0` | `from all lookup local` | Local interface and broadcast addresses (kernel-managed). |
| `32764` | `from 192.168.3.10 lookup 101` | Custom rule: packets sourced from GPU 1 consult table `101` (`eth3` → `leaf2`). |
| `32765` | `from 192.168.1.10 lookup 100` | Custom rule: packets sourced from GPU 0 consult table `100` (`eth2` → `leaf1`). |
| `32766` | `from all lookup main` | Standard routing table; default route sends front-end traffic out `eth1` to `fe1`. |
| `32767` | `from all lookup default` | Empty fallback table. |

Without rules `32764` and `32765`, a packet from `192.168.1.10` (GPU 0) to `192.168.2.10` falls through to `main`. It leaves by `eth1` toward `fe1`, which is the wrong network.

Why match on the *source*? Ordinary routing asks only "where is this going?", and for a machine with one exit that is enough. The Linux manual describes policy routing as the tool for cases where other packet fields should count too ([ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html)). Here the destination really can't decide: both GPU NICs belong to the same cluster and could reach much of it. The source address can, because each one belongs to exactly one NIC, and so to exactly one rail.

The price is upkeep. Every server needs one table and one rule per GPU, and a missing one produces no error message, only packets in the wrong network.

<details class="deeper"><summary>Going deeper: how the kernel walks the rules, and where a rule's number comes from</summary>

For every packet it routes, Linux reads the rule list from the lowest priority number up. A rule
has a selector (here `from <address>`, the packet's source address) and an action
(`lookup <table>`). If the selector matches, the kernel looks the destination up in that table. A table
with no matching route doesn't end the search: the kernel goes on to the next rule. That's why
table `100` only needs a default route; anything it can't answer would fall through to `main`.

When `ip rule add` is given no priority, the kernel picks one itself: one below the priority of
the second rule in the list, the rule right after `0: from all lookup local`
(`fib_default_rule_pref()` in `net/core/fib_rules.c`). With the stock list that's `32766 - 1 =
32765`; after that rule exists, the next is `32765 - 1 = 32764`. 

In production you'd set explicit
priorities with `pref`, so the order doesn't depend on the order commands were typed. The ip-rule
manual page asks for exactly that: every rule should have its own explicit, unique priority. In this
lab the automatic numbers do no harm, because no packet can match both GPU rules at once.

</details>

```show
title: The kernel walks its rule list until one table has a route
text: srv1's rule list and routing tables before and after Task 1, from a run of this lab. The arrows point from each rule to the table it looks in.
simplifies: The local and default tables, and main's connected routes, are left out; each table shows only its default route.
scene:
  type: table
  from: "ai-cluster-fabrics, ip rule, ip route show table and ip route get on srv1"
  refs: {"srv1: ip rule, before Task 1": {table: "srv1: routing tables"}, "srv1: ip rule, after Task 1": {table: "srv1: routing tables"}}
tables:
  "srv1: ip rule, before Task 1":
    columns: [priority, match, table]
    rows:
      - ["0", from all, local]
      - ["32766", from all, main]
      - ["32767", from all, default]
  "srv1: ip rule, after Task 1":
    columns: [priority, match, table]
    rows: []
  "srv1: routing tables":
    columns: [table, route, via, device]
    rows:
      - [main, default, 192.168.11.1, eth1]
simulate:
  - caption: "Before Task 1 every packet ends up in main. ip route get for source 192.168.1.10 (GPU 0) and destination 192.168.2.10 answers \"via 192.168.11.1 dev eth1\": the front end. The ping times out, 100% packet loss."
    mark: {"srv1: ip rule, before Task 1": {"32766": info}, "srv1: routing tables": {main: bad}}
  - caption: "Task 1 adds two tables, each with one default route out a back-end NIC, and two rules that match on source address. Added without a priority, they get 32765 and then 32764, ahead of main."
    tables:
      "srv1: ip rule, after Task 1": {set: [["0", from all, local], ["32764", from 192.168.3.10, "101"], ["32765", from 192.168.1.10, "100"], ["32766", from all, main], ["32767", from all, default]]}
      "srv1: routing tables": {set: [["100", default, 192.168.1.1, eth2], ["101", default, 192.168.3.1, eth3]]}
    mark: {"srv1: ip rule, after Task 1": {"32764": {priority: ok}, "32765": {priority: ok}}}
  - caption: "The same lookup now stops at rule 32765, because the source is 192.168.1.10. Table 100 has a route, so the kernel looks no further: \"via 192.168.1.1 dev eth2 table 100\"."
    mark: {"srv1: ip rule, after Task 1": {"32765": ok}, "srv1: routing tables": {"100": ok, main: null}}
  - caption: "traceroute from 192.168.1.10 shows two lines, leaf1 (192.168.1.1) and then srv2 (192.168.2.10): one switch on Rail 0, no spine. GPU 1's address matches rule 32764 and table 101, out eth3, and its ping to 192.168.4.10 gets 2 of 2 replies."
    mark: {"srv1: ip rule, after Task 1": {"32764": ok}, "srv1: routing tables": {"101": ok}}
```

**Rail-optimized topology.** In a standard data center, all ports of a server plug into one top-of-rack switch. A **rail-optimized** AI fabric is cabled by GPU number instead. GPU 0 of every server plugs into `leaf1` (**Rail 0**), GPU 1 of every server plugs into `leaf2` (**Rail 1**), and so on.

Collectives pair GPUs with the same number (rank) across servers. So `srv1` GPU 0 (`192.168.1.10`) reaches `srv2` GPU 0 (`192.168.2.10`) in **one switch hop** through `leaf1`, and never climbs to a spine. Only cross-rail traffic crosses the spine tier, in 3 switch hops: leaf → spine → leaf. Examples are GPU 0 talking to GPU 1 on another server, and all-to-all exchanges, where every GPU sends to every other GPU.

Engineers at Alibaba, whose own clusters use rails, explain the design by a difference in speed: the links *inside* a server are several times faster than its NICs. So let the server do the hop between GPUs, and let the network do only the hop between servers. That puts more GPUs one switch apart and keeps traffic away from the spines, where flows can collide. 

It costs simple cabling. Each server now fans out to many leaves, and Alibaba's team reports many wiring mistakes while they built theirs ([Qian et al., 2024](https://ennanzhai.github.io/pub/sigcomm24-hpn.pdf)). Nor is it the only design: Meta's published training fabric uses ordinary rack switches as its leaves.

**Why BGP inside a data center?** BGP is the protocol that joins separate organizations on the Internet, so it looks like an odd choice between switches in one room. RFC 7938, by engineers who ran very large data centers, gives their reasons ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)):

- BGP is simpler inside than the usual alternative, a link-state protocol, where every router floods every change to all the others.
- A BGP router passes on only its best path, so a failure that has a way around it stays a local affair.
- You can see exactly what each neighbor sent and received. You'll need this in Part 2.

 The cost is configuration: each session and each AS number is typed in, or generated by a script.

**eBGP Clos underlay (RFC 7938) and non-blocking ECMP.** RFC 7938 §5.2.1 gives every top-of-rack switch (here, every leaf) its own Autonomous System Number (ASN): `65001` on `leaf1`, `65002` on `leaf2`. All spines, which the RFC calls Tier 1, share one ASN (`65100`). Sharing AS `65100` on both spines does two things at once:

- BGP's `AS_PATH` loop check stops a route learned from `spine1` from bouncing back up to `spine2`.
- Each leaf receives two routes to a remote rail with the identical `AS_PATH` (`65100 65002`).

<details class="deeper"><summary>Going deeper: the AS_PATH loop check, as the RFC words it</summary>

RFC 4271 §9.1.2 says a route whose `AS_PATH` "contains an AS loop" is excluded from the
decision process, and defines the test: scan the whole path and check the router's own AS number
doesn't appear in it. Nothing else is needed: no hop count, no timers. Every eBGP router prepends
its own AS when it passes a route on, so the path is a record of every AS the route has crossed.

With one shared spine AS, any route that went leaf → spine → leaf and is offered back up to a
spine already contains `65100`, and the spine discards it. That gives the fabric "up-down"
routing for free: a path may climb to the spines once and come down once, never bounce.

The rule has a flip side, and it follows from the same test. Suppose spine 1 loses its link to
leaf 2. A longer way still exists on paper: down to leaf 1, up to spine 2, down to leaf 2. But
spine 1 will never learn it, because that path contains its own AS. It simply has no route to Rail 1 and withdraws it, and leaf 1 sends everything through spine 2.

That is a choice, not an accident.
RFC 7938 §5.1 counts it as a benefit that long, unwanted paths are ignored. A packet that zigzags
between leaves would use up capacity on links meant for other flows.

</details>

```show
title: The shared spine ASN blocks a bounce back up the fabric
text: Simulated. leaf2 advertises Rail 1's 192.168.4.0/24 and the route spreads.
tables:
  "leaf1: 192.168.4.0/24":
    columns: [via, AS_PATH]
    rows: []
simulate:
  - caption: leaf2 (AS 65002) advertises 192.168.4.0/24. spine1 prepends 65100 and passes it on.
    send:
      - path: [leaf2, spine1, leaf1]
        label: UPDATE 192.168.4.0/24
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE, NLRI: 192.168.4.0/24, AS_PATH: 65100 65002, Next hop: 10.0.1.1}
        tag: [NLRI, AS_PATH]
    tables: {"leaf1: 192.168.4.0/24": {set: [[10.0.1.1 (spine1), 65100 65002]]}}
  - caption: leaf1 re-advertises the route with 65001 prepended. spine2 sees its own AS 65100 already in the AS_PATH and drops it, so the route can't bounce back up.
    send:
      - path: [leaf1, spine2]
        label: UPDATE 192.168.4.0/24
        color: "#c92a2a"
        drop: "own AS 65100 in AS_PATH"
        pdu: {proto: BGP UPDATE, NLRI: 192.168.4.0/24, AS_PATH: 65001 65100 65002}
        new: [AS_PATH]
  - caption: spine2's own copy reaches leaf1 with the identical AS_PATH 65100 65002, so the two paths are equal and ready for ECMP.
    send:
      - path: [leaf2, spine2, leaf1]
        label: UPDATE 192.168.4.0/24
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE, NLRI: 192.168.4.0/24, AS_PATH: 65100 65002, Next hop: 10.0.2.1}
        tag: [NLRI, AS_PATH]
    tables: {"leaf1: 192.168.4.0/24": {set: [[10.0.2.1 (spine2), 65100 65002]]}}
```

The **oversubscription ratio** is a leaf's total downlink capacity divided by its total active uplink capacity. RFC 7938 §3.2.3 says oversubscription is usually introduced at the top-of-rack tier, to fit more servers in. Our reading: the bet is that servers rarely burst together. All-reduce makes every GPU transmit at the same time, so AI fabrics are built **1:1 non-blocking**: a leaf with two GPU downlinks needs two active spine uplinks.

Counting links like this assumes every downlink and uplink runs at the same speed, as in this lab. With mixed speeds, compare total bandwidth instead. For example, four 100 Gb/s downlinks and one 400 Gb/s uplink are also 1:1.

Be careful with the word "non-blocking". It says there is *room* for everyone, not that everyone gets a clear lane. Nobody assigns lanes in this fabric: each leaf picks an uplink from a hash of the packet's addresses, without looking at the load. Two flows can still share one uplink while the other sits idle.

The paper that proposed this kind of fabric for data centers says it carefully: some set of paths would fill every link, but reaching 1:1 in practice may be difficult ([Al-Fares et al., 2008](http://ccr.sigcomm.org/online/files/p63-alfares.pdf)). This lab gives you the room. The next lab, on elephant flows, is about the lanes.

BGP's decision process picks one best route per destination (RFC 4271 §9.1.2). Unless multipath is allowed, that one route is all it installs in the Forwarding Information Base (FIB). Raising `maximum-paths` to `2` installs both spines, so cross-rail traffic can use both uplinks.

Notice what doesn't change: the leaf still *advertises* only its single best path. BGP was built to agree on one route per destination and tell the neighbors about that one. Multipath is a local decision about forwarding, made by each router for itself. That's why you must raise the limit on *both* leaves: each controls only the direction it sends in.

```mermaid
flowchart TB
  subgraph BE["Back-end GPU fabric: eBGP Clos (RFC 7938)"]
    S1["spine1 · AS65100"]
    S2["spine2 · AS65100"]
    L1["leaf1 · AS65001 · Rail 0"]
    L2["leaf2 · AS65002 · Rail 1"]
    L1 --- S1
    L1 --- S2
    L2 --- S1
    L2 --- S2
  end
  subgraph FE["Front-end network"]
    FE1["fe1 · AS65200"]
    ST["storage · datasets"]
    FE1 --- ST
  end
  SRV1["srv1 · GPU 0 and GPU 1"]
  SRV2["srv2 · GPU 0 and GPU 1"]
  L1 ---|"GPU 0"| SRV1
  L1 ---|"GPU 0"| SRV2
  L2 ---|"GPU 1"| SRV1
  L2 ---|"GPU 1"| SRV2
  FE1 --- SRV1
  FE1 --- SRV2
```

<details class="deeper"><summary>Going deeper: scale-up vs scale-out and Remote Direct Memory Access (RDMA)</summary>

Inside a single GPU server, GPUs talk to each other over a high-speed internal interconnect, such as NVLink or UALink. That is the **scale-up** domain. The Ethernet leaf-spine fabric you build in this lab is the **scale-out** domain: it connects GPUs in different servers. In production AI clusters, scale-out traffic uses RDMA over Converged Ethernet (RoCE), so NICs write straight into remote GPU memory. Here we use Transmission Control Protocol (TCP) and Internet Control Message Protocol (ICMP) flows over Linux instead. The routing, rail locality, and ECMP behavior you observe are the same.

</details>

## Part 1 — Separating front-end and back-end traffic

### Why one default route breaks a multi-NIC GPU server

A Linux host has one `main` routing table and one default gateway. On `srv1`, the default gateway is `fe1` (`192.168.11.1` on `eth1`), which lets `srv1` reach `storage` (`192.168.10.10`).

Now GPU 0 (`192.168.1.10` on `eth2`) sends a packet to `srv2` GPU 0 (`192.168.2.10`). The kernel looks up `192.168.2.10` in the `main` table and finds no specific route. So it sends the packet out `eth1` to `fe1`, the wrong network. `fe1` has no route to `192.168.2.0/24`, and no route back to `192.168.1.0/24` either. It drops the packet silently.

Real GPU servers keep each GPU pinned to its own rail NIC. They install a separate routing table per back-end NIC and match outbound packets by **source IP address** (`ip rule add from <gpu-ip> table <N>`):

- Table `100` sends GPU 0 out `eth2` to `leaf1`.
- Table `101` sends GPU 1 out `eth3` to `leaf2`.
- Traffic from `eth1`, or without a GPU source address, still uses the `main` table via `fe1`.

```mermaid
flowchart TD
  P["Packet leaves srv1"] --> R{"Source IP?"}
  R -->|"192.168.1.10 (GPU 0)"| T100["table 100 → eth2 (leaf1)"]
  R -->|"192.168.3.10 (GPU 1)"| T101["table 101 → eth3 (leaf2)"]
  R -->|"192.168.11.10 (front end)"| M["main table → eth1 (fe1)"]
```

Run **Front-end trace: srv1 → storage** in **Tests** to confirm the front end works. Then, before changing anything, ping `srv2` GPU 0 from `srv1` GPU 0. You'll see `100% packet loss`:

```bash on:srv1
ping -c2 -W1 -I 192.168.1.10 192.168.2.10
```

**Predict:** Once table 100 is configured on both servers, how many lines will `traceroute -n -s 192.168.1.10 192.168.2.10` print, which address will the first line show, and will any spine address appear?

**Task 1.** Configure source-based routing tables `100` (Rail 0) and `101` (Rail 1) on `srv1` and `srv2` so each GPU NIC routes through its own rail leaf.

```bash on:srv1
ip route replace default via 192.168.1.1 dev eth2 table 100
ip route replace default via 192.168.3.1 dev eth3 table 101
ip rule add from 192.168.1.10 table 100
ip rule add from 192.168.3.10 table 101
ip rule show
```

```bash on:srv2
ip route replace default via 192.168.2.1 dev eth2 table 100
ip route replace default via 192.168.4.1 dev eth3 table 101
ip rule add from 192.168.2.10 table 100
ip rule add from 192.168.4.10 table 101
ip rule show
```

On `srv1`, `ip rule show` prints the RPDB in priority order:

```text
0:	from all lookup local
32764:	from 192.168.3.10 lookup 101
32765:	from 192.168.1.10 lookup 100
32766:	from all lookup main
32767:	from all lookup default
```

A rule added without an explicit priority gets a number one below the second rule in the list. With the stock rules that is `32765`, one below `main`, and the next one gets `32764`. So both GPU rules are checked **before** `main`, and the one added last is checked first. Now run **Rail 0 trace: srv1 GPU 0 → srv2 GPU 0** in **Tests**, and verify Rail 1 directly:

```bash on:srv1
traceroute -n -q1 -w1 -s 192.168.1.10 192.168.2.10
ping -c3 -W1 -I 192.168.3.10 192.168.4.10
```

Expected traceroute on Rail 0:

```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.062 ms
 2  192.168.2.10  0.059 ms
```

### What happened

Before Task 1, `192.168.1.10` followed `srv1`'s `main` default route out `eth1` to `fe1`. `fe1` knows nothing about `192.168.2.0/24`. It also has no route back to `192.168.1.0/24`, so it can't even deliver an ICMP unreachable message. That is why `ping` timed out with `100% packet loss`.

Task 1's `ip rule` entries match each GPU's source address to table `100` or `101`. Now `srv1` sends Rail 0 packets out `eth2` to `leaf1` (`192.168.1.1`). `leaf1` forwards them straight out `eth4` to `srv2` (`192.168.2.10`), in a single router hop. Neither `spine1` nor `spine2` sees a single packet: that is the payoff of rail-optimized cabling. Meanwhile, **Front-end trace: srv1 → storage** still goes only via `fe1`.

Step through both kinds of traffic leaving `srv1` once Task 1 is in place:

```show
title: Front-end vs Rail 0 traffic paths
text: "After Task 1, run Synchronized all-reduce burst (6 s) in Tests to watch the real Rail 0 flow on srv1's port to leaf1; the dataset copy never crosses it. Or step through both paths."
live: {link: "leaf1:eth3", filter: "tcp port 5201", label: "Rail 0 · iperf3", color: "#2b8a3e"}
start:
  ports:
    leaf1:eth3: {text: "Rail 0 · GPU 0", tone: info}
    fe1:eth2: {text: "front end", tone: muted}
simulate:
  - caption: srv1 fetches a dataset from storage using its front-end NIC (eth1) through fe1.
    send:
      - {path: [srv1, fe1, storage], label: "dataset read", color: "#1c7ed6"}
  - caption: At the same time, srv1 GPU 0 sends to srv2 GPU 0 on Rail 0 via table 100.
    send:
      - {path: [srv1, leaf1, srv2], label: "Rail 0 · 1 hop", color: "#2b8a3e"}
    ports:
      leaf1:eth3: {text: "1-hop local", tone: ok}
  - caption: Neither spines nor fe1 see the Rail 0 collective traffic.
    send:
      - {path: [srv2, leaf1, srv1], label: "Rail 0 reply", color: "#c2255c"}
```

> **Think about it:** What would happen if `srv1` had `net.ipv4.conf.all.rp_filter=1` (strict reverse-path filtering) enabled without table 100?

```quiz
question: "Before Task 1, srv1 pings 192.168.2.10 with source 192.168.1.10. Which router gets the echo request?"
choices:
  - text: "fe1, because the main table's default route points out eth1"
    correct: true
    why: "With no source rule, the kernel only sees the destination, and main's default wins."
  - text: "leaf1, because 192.168.1.10 sits on eth2"
    why: "The source address alone doesn't pick the egress interface; that's what the ip rule adds."
  - text: "Nobody; the kernel refuses to send it"
    why: "There is a matching route, the default, so the packet leaves; it is fe1 that drops it."
```

```quiz
question: "After Task 1, why does srv1 GPU 0's traffic to srv2 GPU 0 never touch a spine?"
choices:
  - text: "Both GPU 0 NICs plug into leaf1 (Rail 0), so leaf1 forwards it in one hop"
    correct: true
    why: "Rail-optimized cabling puts same-rank GPUs on the same leaf."
  - text: "Table 100 has a route straight to srv2"
    why: "Table 100 points at leaf1; the reason it stays local is where srv2's GPU 0 is cabled."
  - text: "The spines have no BGP sessions yet"
    why: "Even with every session up, rail-local traffic would never need a spine."
```

## Part 2 — Cross-rail routing with eBGP

### Why a rail-optimized fabric still needs spines

Rail-local collectives stay inside `leaf1` or `leaf2`, but not every GPU flow stays on one rail. Two kinds must cross from Rail 0 (`leaf1`) to Rail 1 (`leaf2`) through the spine tier: all-to-all exchanges, common in Mixture-of-Experts models, and traffic rerouted around a failed rail link.

Following RFC 7938 §5.2.1, each leaf runs eBGP in its own ASN (`leaf1` = AS `65001`, `leaf2` = AS `65002`). It peers with every spine, and the spines share one ASN (`65100`). Right now, `leaf2` peers with both spines and advertises `192.168.3.0/24` and `192.168.4.0/24`. So `leaf1` learns the Rail 1 routes from `spine1`. Check `leaf1`'s BGP summary and BGP table:

```on:leaf1
show bgp ipv4 unicast summary
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
eos:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

Before Task 2, `leaf1` prints:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65100         4         5        2    0    0 00:00:18            2        2 N/A
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.3.0/24   10.0.1.1                               0 65100 65002 i
 *>  192.168.4.0/24   10.0.1.1                               0 65100 65002 i
```

Reading the fields:
- `Neighbor` / `AS`: `10.0.1.1` (`spine1`) in AS `65100`. `spine2` (`10.0.2.1`) is missing completely.
- `State/PfxRcd`: a number (`2`) instead of a state name (`Active` or `Connect`) means the session is **Established**. It has received 2 prefixes, `192.168.3.0/24` and `192.168.4.0/24`.
- `*>`: `*` means the route is **valid** (its next hop is reachable), and `>` means BGP selected it as the **best path**.
- `Path`: `65100 65002 i` is the `AS_PATH`. The route started in `leaf2` (AS `65002`) and passed through `spine1` (AS `65100`). The origin code `i` means it was advertised with a `network` statement.

**Predict:** `leaf1` already sees `192.168.4.0/24` in its Routing Information Base (RIB) from `spine1`. Why does `ping -I 192.168.1.10 192.168.4.10` still fail before Task 2?

**Task 2.** On `leaf1`, peer with `spine2` (`10.0.2.1`, AS `65100`) and advertise the Rail 0 subnets (`192.168.1.0/24` and `192.168.2.0/24`) into BGP.

```on:leaf1
configure terminal
router bgp 65001
 neighbor 10.0.2.1 remote-as 65100
 address-family ipv4 unicast
  network 192.168.1.0/24
  network 192.168.2.0/24
 exit-address-family
end
show bgp ipv4 unicast summary
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     neighbor 10.0.2.1 remote-as 65100
     address-family ipv4 unicast
      network 192.168.1.0 mask 255.255.255.0
      network 192.168.2.0 mask 255.255.255.0
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-neighbor-0.html
eos:
  cmd: |
    router bgp 65001
     neighbor 10.0.2.1 remote-as 65100
     network 192.168.1.0/24
     network 192.168.2.0/24
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

Run **Cross-rail trace: srv1 GPU 0 → srv2 GPU 1** in **Tests** and verify with `show bgp ipv4 unicast 192.168.4.0/24` on `leaf1`.

### What happened

Before Task 2, `leaf1` could forward packets toward `192.168.4.10`. But `leaf1` had never advertised Rail 0, so `leaf2` had no route back to `192.168.1.0/24`. Traffic got there but replies were lost: an asymmetric black hole.

BGP saw nothing wrong, and by its own rules nothing was. A session that is Established only means that two routers can talk. Each advertisement covers one direction: "send packets for this subnet to me." BGP never asks whether the other direction exists, because on the Internet the two directions are often different anyway. So make a habit of asking both questions at each end. What did I learn, and what did I advertise? A leaf that learns everything and advertises nothing looks perfectly healthy from its own command line.

Advertising `192.168.1.0/24` and `192.168.2.0/24` gave both spines and `leaf2` the return paths. Adding `10.0.2.1` brought up the second spine uplink. Notice that `show bgp ipv4 unicast 192.168.4.0/24` on `leaf1` now shows **two** valid paths, `10.0.1.1` via `spine1` and `10.0.2.1` via `spine2`. Both have `AS_PATH 65100 65002`.

Step through the black hole and its fix:

```show
title: An asymmetric black hole, then the fix
text: "srv1 GPU 0 (192.168.1.10) pings srv2 GPU 1 (192.168.4.10) before and after Task 2. Run Cross-rail ping: srv1 GPU 0 → srv2 GPU 1 to watch the real pings at srv2's Rail 1 port: before Task 2 the replies leave srv2 and never come back."
live: {link: "srv2:eth3", filter: "ICMP", match: "request|reply"}
tables:
  "leaf2: 192.168.1.0/24":
    columns: [via]
    rows: []
start:
  ports: {leaf1:eth2: {text: no BGP peer, tone: warn}}
simulate:
  - caption: leaf1 has a route for 192.168.4.0/24 through spine1, so the echo request crosses the spines and arrives.
    send: [{path: [srv1, leaf1, spine1, leaf2, srv2], label: echo request, color: "#e8590c"}]
  - caption: srv2 replies with destination 192.168.1.10. leaf1 never advertised Rail 0, so leaf2 has no route and drops the reply.
    send: [{path: [srv2, leaf2], label: echo reply, color: "#c2255c", drop: "no route to 192.168.1.0/24"}]
  - caption: Task 2 advertises Rail 0 and brings up spine2. Both spines pass 192.168.1.0/24 on with AS_PATH 65100 65001.
    send:
      - path: [leaf1, spine1, leaf2]
        label: UPDATE 192.168.1.0/24
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE, NLRI: "192.168.1.0/24, 192.168.2.0/24", AS_PATH: 65100 65001}
        tag: [NLRI]
      - {path: [leaf1, spine2, leaf2], label: UPDATE 192.168.1.0/24, color: "#1c7ed6", at: 0.2}
    ports: {leaf1:eth2: {text: Established, tone: ok}}
    tables: {"leaf2: 192.168.1.0/24": {set: [[spine1], [spine2]]}}
  - caption: The reply now has a route, and the ping succeeds.
    send: [{path: [srv2, leaf2, spine2, leaf1, srv1], label: echo reply, color: "#c2255c"}]
```

Then watch the second spine join, from the view of the routes `leaf2` learns:

```show
title: eBGP advertisement across both spines
text: "Once leaf1 peers with spine2 and advertises Rail 0, leaf2 learns two equal-length paths. Start the card, then do Task 2 to watch the real OPEN and UPDATEs on leaf1's link to spine2."
live: {link: "leaf1:eth2", filter: "BGP", match: "OPEN|UPDATE", color: "#2b8a3e"}
start:
  ports:
    leaf1:eth2: {text: "no BGP peer", tone: warn}
simulate:
  - caption: leaf1 brings up eBGP with spine2 (AS 65100) and advertises Rail 0 prefixes to both spines.
    send:
      - {from: leaf1, to: spine1, label: "UPDATE 192.168.1.0/24", color: "#1c7ed6"}
      - {from: leaf1, to: spine2, label: "UPDATE 192.168.1.0/24", color: "#1c7ed6"}
    ports:
      leaf1:eth2: {text: "Established", tone: ok}
  - caption: Both spines re-advertise Rail 0 to leaf2 with identical AS_PATH 65100 65001.
    send:
      - {from: spine1, to: leaf2, label: "AS 65100 65001", color: "#2b8a3e"}
      - {from: spine2, to: leaf2, label: "AS 65100 65001", color: "#2b8a3e"}
  - caption: Cross-rail traffic from srv1 GPU 0 can now reach srv2 GPU 1 through the spine tier.
    send:
      - {path: [srv1, leaf1, spine1, leaf2, srv2], label: "cross-rail", color: "#e8590c"}
```

> **Think about it:** Why did `spine1` and `spine2` both use AS `65100` instead of two different ASNs? What extra BGP knob would `leaf1` need if `spine1` were AS `65101` and `spine2` were AS `65102`?

```quiz
question: "Before Task 2, leaf1 has a route to 192.168.4.0/24 but the ping still fails. Why?"
choices:
  - text: "leaf2 has no route back to 192.168.1.0/24, because leaf1 never advertised Rail 0"
    correct: true
    why: "Routing has to work in both directions; the request arrives and the reply is dropped."
  - text: "The spine2 session is down, so no traffic can cross the spines"
    why: "spine1's session is up and carries the request; one uplink is enough to reach Rail 1."
  - text: "srv2's GPU 1 rejects pings from another rail"
    why: "Nothing filters by rail; the reply is lost at leaf2 for lack of a route."
```

```quiz
question: "Why do leaf1's two paths to 192.168.4.0/24 qualify for ECMP without any relax setting?"
choices:
  - text: "Both spines share AS 65100, so both paths carry the identical AS_PATH 65100 65002"
    correct: true
    why: "FRR's default eBGP multipath requires the same neighboring AS, which a shared spine ASN gives."
  - text: "Both paths have the same next hop"
    why: "They have different next hops, 10.0.1.1 and 10.0.2.1; that's what makes them two paths."
  - text: "eBGP always installs every path it learns"
    why: "By default BGP installs one best path; ECMP still needs maximum-paths raised."
```

## Part 3 — Non-blocking capacity and all-reduce traffic

### Why one active spine cuts uplink capacity in half

Inspect `leaf1`'s FIB for `192.168.4.0/24`:

```on:leaf1
show ip route 192.168.4.0/24
```

BGP knows two equal paths, through `spine1` and `spine2`. Yet only **one** next hop is installed in the FIB: one `*>` in BGP, one `*` entry in `show ip route`. The reason is that both leaves are configured with `maximum-paths 1`.

That turns a leaf with 2 downlinks and 2 uplinks (1:1 non-blocking) into a 2:1 oversubscribed leaf. When `srv1` GPU 0 and `srv2` GPU 0 both send off-rail at once, both streams collide on a single spine uplink. The second spine sits completely idle.

```mermaid
flowchart LR
  subgraph L1["leaf1 (Rail 0)"]
    D1["eth3: srv1 GPU 0"]
    D2["eth4: srv2 GPU 0"]
    U1["eth1 → spine1"]
    U2["eth2 → spine2"]
  end
  D1 --> U1
  D2 --> U1
  D2 -. "Task 3: ECMP" .-> U2
```

**Predict:** After raising `maximum-paths` to `2` on `leaf1` and `leaf2`, how many active nexthops will `show ip route 192.168.4.0/24` display on `leaf1`, and will Rail 0 intra-rail traffic (`srv1` GPU 0 → `srv2` GPU 0) start using the spines?

**Task 3.** Enable ECMP (`maximum-paths 2`) under `address-family ipv4 unicast` on both `leaf1` and `leaf2`.

```on:leaf1
configure terminal
router bgp 65001
 address-family ipv4 unicast
  maximum-paths 2
 exit-address-family
end
show ip route 192.168.4.0/24
```

```on:leaf2
configure terminal
router bgp 65002
 address-family ipv4 unicast
  maximum-paths 2
 exit-address-family
end
show ip route 192.168.1.0/24
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     address-family ipv4 unicast
      maximum-paths 2
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-neighbor-0.html
eos:
  cmd: |
    router bgp 65001
     maximum-paths 2
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

`show ip route 192.168.4.0/24` on `leaf1` now prints:

```text
Routing entry for 192.168.4.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:41 ago
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1
```

Reading the fields:
- `distance 20`: the default administrative distance in FRRouting (FRR) for eBGP routes. Internal Border Gateway Protocol (iBGP) routes get `200`. A lower distance wins when two protocols offer the same prefix.
- `* 10.0.1.1, via eth1, weight 1` and `* 10.0.2.1, via eth2, weight 1`: the leading `*` on **both** lines confirms both next hops are active in the FIB, with equal ECMP weight (`1`).

Now run **Synchronized all-reduce burst (6 s)** and **Dataset copy on front end (6 s)** together in **Tests**, and inspect the Linux kernel FIB on `leaf1`:

```bash on:leaf1
ip route show 192.168.4.0/24
```

Expected kernel FIB output:

```text
192.168.4.0/24 nhid 33 proto bgp metric 20 
	nexthop via 10.0.1.1 dev eth1 weight 1 
	nexthop via 10.0.2.1 dev eth2 weight 1 
```

Here `nhid` is the ID of a Linux kernel nexthop group. FRR's `zebra` daemon, which writes routes into the kernel, programmed it, binding both spine uplinks into one equal-weight multipath group.

<details class="deeper"><summary>Going deeper: how the kernel chooses one next hop per packet</summary>

The FIB lists two next hops, but each packet leaves by only one. Linux hashes fields of the packet
and compares the hash with an upper bound stored for each next hop in the group, taking the first
next hop whose bound is not below the hash (`nexthop_select_path_hthr()` in
`net/ipv4/nexthop.c`). That is the **hash-threshold** method of RFC 2992: the hash space is cut
into one contiguous slice per next hop, sized by weight.

Which fields go into the hash is set by `net.ipv4.fib_multipath_hash_policy`, which defaults to
`0`, source and destination address only. Every packet between one pair of GPU addresses therefore
takes the same spine, whichever ports they use. `ai-ecmp-elephant-flows` makes that the problem to
solve.

With policy `0` the hash reads just two fields of each IPv4 header. For a packet from `srv1` GPU 0
to a Rail 1 GPU on `srv2`, crossing `leaf1`:

```figure
type: header
title: IPv4 header of a packet from srv1 GPU 0 to Rail 1, the two fields leaf1's hash reads
note: "Layout from RFC 791 §3.1; hashed fields from fib_multipath_hash() in Linux net/ipv4/route.c, policy 0."
fields:
  - {name: Version, short: Ver, bits: 4, value: 4}
  - {name: Internet Header Length, short: IHL, bits: 4, value: 5}
  - {name: Type of Service, short: ToS, bits: 8}
  - {name: Total Length, bits: 16}
  - {name: Identification, bits: 16}
  - {name: Flags, bits: 3}
  - {name: Fragment Offset, bits: 13}
  - {name: Time to Live, short: TTL, bits: 8}
  - {name: Protocol, short: Proto, bits: 8, about: "not hashed under policy 0; policy 1 adds it and the ports"}
  - {name: Header Checksum, bits: 16}
  - {name: Source Address, bits: 32, value: 192.168.1.10, highlight: true, about: "hashed"}
  - {name: Destination Address, bits: 32, value: 192.168.4.10, highlight: true, about: "hashed"}
```

**A worked example of the thresholds.** The kernel keeps the hash to 31 bits (`fib_multipath_hash()`
returns it shifted right by one) and gives each next hop an upper bound of
`round(cumulative weight × 2³¹ / total weight) − 1` (`nh_hthr_group_rebalance()`). For `leaf1`'s
two next hops, both weight 1:

| Next hop | Cumulative weight | Upper bound | Takes hashes |
|---|---|---|---|
| `10.0.1.1` (spine1) | 1 of 2 | 2³⁰ − 1 = 1,073,741,823 | 0 to 1,073,741,823 |
| `10.0.2.1` (spine2) | 2 of 2 | 2³¹ − 1 = 2,147,483,647 | 1,073,741,824 to 2,147,483,647 |

The selector walks the list and takes the first next hop whose bound is not below the hash, so each
spine owns one half of the hash space. A weight of 2 on spine1 would move its bound to two thirds of
the space. The walk also skips a next hop that is down (`nexthop_is_good_nh()`): flows that hashed
to it move to the next good next hop in the list, or to the first good one if none follows, while
flows already on the other spine stay where they were.

</details>

### What happened

`show ip route 192.168.4.0/24` on `leaf1` now lists two active equal-cost next hops: `10.0.1.1` via `eth1` (`spine1`) and `10.0.2.1` via `eth2` (`spine2`). So does `192.168.1.0/24` on `leaf2`. In the kernel FIB, `ip route show` prints a `nexthop` group with both uplinks. Two active uplinks now match the two GPU downlinks: a 1:1 non-blocking ratio for cross-rail traffic.

Meanwhile, the synchronized all-reduce burst stayed on Rail 0 (`leaf1`) and Rail 1 (`leaf2`), at 1 hop each. The front-end dataset transfer ran at the same time on `fe1` and never shared a link with it.

What did the second spine really buy? For one flow, nothing: a single flow still uses a single uplink. For many flows, twice the room.

And there is a second gain that doesn't show in a speed test. With both next hops already installed, the leaf has somewhere to send traffic the moment one spine goes away, although at half the capacity. The module's failover lab is about exactly that.

Step through the same two cross-rail flows before and after Task 3:

```show
title: Non-blocking ECMP across both spines
text: Simulated. With maximum-paths 2, both spines carry cross-rail traffic at 1:1 capacity.
start:
  ports:
    leaf1:eth1: {text: "active", tone: ok}
    leaf1:eth2: {text: "idle (max-paths 1)", tone: warn}
simulate:
  - caption: With maximum-paths 1, both cross-rail flows from leaf1 are forced onto spine1 while spine2 sits idle.
    send:
      - {path: [srv1, leaf1, spine1, leaf2, srv2], label: "flow 1", color: "#e8590c"}
      - {path: [srv2, leaf1, spine1, leaf2, srv1], label: "flow 2", color: "#c92a2a", at: 0.2}
  - caption: Raising maximum-paths to 2 installs both spine1 and spine2 in the FIB.
    ports:
      leaf1:eth2: {text: "active (ECMP)", tone: ok}
    send:
      - {path: [srv1, leaf1, spine1, leaf2, srv2], label: "flow 1 → spine1", color: "#2b8a3e"}
      - {path: [srv2, leaf1, spine2, leaf2, srv1], label: "flow 2 → spine2", color: "#1c7ed6", at: 0.2}
```

```show
title: Three traffic types at once, each on its own path
text: "The state after Task 3. Run Dataset copy on front end (6 s) and Synchronized all-reduce burst (6 s) together to watch srv1's front-end link to fe1: only the dataset read crosses it."
live: {link: "fe1:eth2", filter: "tcp port 5201", label: "dataset", color: "#e8590c"}
start:
  ports: {leaf1:eth1: {text: ECMP, tone: ok}, leaf1:eth2: {text: ECMP, tone: ok}}
simulate:
  - caption: The dataset read uses the front end only.
    send: [{path: [storage, fe1, srv1], label: dataset, color: "#1c7ed6"}]
  - caption: The Rail 0 all-reduce stays inside leaf1, one hop.
    send: [{path: [srv1, leaf1, srv2], label: Rail 0 ring, color: "#e8590c"}]
  - caption: Two cross-rail flows can hash onto different spines, matching two GPU downlinks with two uplinks, 1:1.
    send:
      - {path: [srv1, leaf1, spine1, leaf2, srv2], label: cross-rail 1, color: "#c2255c"}
      - {path: [srv2, leaf1, spine2, leaf2, srv1], label: cross-rail 2, color: "#c2255c", at: 0.2}
```

```quiz
question: "BGP on leaf1 shows two valid paths to 192.168.4.0/24 but the FIB has one next hop. Why?"
choices:
  - text: "maximum-paths is 1, so BGP installs only its single best path"
    correct: true
    why: "Knowing two paths and using them are separate; maximum-paths 2 lets both into the FIB."
  - text: "spine2's session is not Established"
    why: "Then BGP would know only one path; here it knows two."
  - text: "The kernel can't hold two next hops for one prefix"
    why: "After Task 3 the kernel shows a nexthop group with both uplinks."
```

```quiz
question: "Does raising maximum-paths move Rail 0 intra-rail traffic onto the spines?"
choices:
  - text: "No; srv1 GPU 0 and srv2 GPU 0 are both on leaf1, which delivers directly"
    correct: true
    why: "ECMP only spreads traffic over paths to remote prefixes; a connected destination never needs a spine."
  - text: "Yes; ECMP spreads every flow over both spines"
    why: "ECMP chooses among equal paths to a destination; 192.168.2.0/24 is connected on leaf1."
  - text: "Yes, but only half of the flows"
    why: "None of them; connected routes beat anything learned through BGP."
```

## Implementation notes

- **FRR eBGP policy default (RFC 8212).** With `frr defaults traditional`, which these configs use, FRRouting 10.4 enables `bgp ebgp-requires-policy`. Without an inbound policy, no routes are accepted from an eBGP peer; without an outbound policy, none are announced. The `datacenter` profile turns it off. The starting configs include `no bgp ebgp-requires-policy`, so you can focus on Clos fabric design rather than policy boilerplate. The safe default is silence. In the Internet's early days operators shared routes freely, so sending and accepting everything was a sensible default. In today's crowded Internet, one misconfigured router can harm many others ([RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html)).
- **FRR `maximum-paths` default.** FRRouting's default `maximum-paths` is the build's compile-time limit, `MULTIPATH_NUM`, or a lower number given to `bgpd`, FRR's BGP daemon, with its `-e`/`--ecmp` option.
  - FRR's source defaults it to 16, but packages usually set it with `--enable-multipath=N`.
  - FRR's own Alpine package, the base of this lab's `quay.io/frrouting/frr:10.4.1` image, is built with 64, so `bgpd` here accepts `maximum-paths` 1 to 64. FRR's Debian package uses 256.

  In other words, an unconfigured FRR leaf already does ECMP. This lab sets `maximum-paths 1` in the starting leaf configs on purpose, to show the single-uplink bottleneck before Task 3.
- **Shared spine ASN vs unique spine ASNs.** `spine1` and `spine2` share AS `65100`, so both paths have the identical `AS_PATH` and need only `maximum-paths 2`. (FRR's actual test for eBGP paths of equal length is that they come from the same neighboring AS.) If each spine used its own ASN, BGP would also need `bgp bestpath as-path multipath-relax` (RFC 7938 §6.2).
- **Hardware vs container data plane.** Real AI clusters run Remote Direct Memory Access (RDMA) over Converged Ethernet (RoCE) on 400-gigabit NICs, with RDMA queues offloaded to hardware. This lab uses Linux Transmission Control Protocol (TCP) and Internet Control Message Protocol (ICMP) flows instead, to make the same rail locality, front-end isolation, and ECMP FIB state observable.

## Summary

- One congested link stalls a whole training job, because no GPU starts the next step until every transfer of the collective finishes.
- Linux uses one main routing table and one default gateway unless told otherwise, so a GPU's packets leave by the front end. You fixed that with one table and one source-address rule per GPU.
- On a rail, the same GPU number of every server shares a leaf. Your trace from GPU 0 to GPU 0 crossed only that leaf.
- Cross-rail traffic climbs to a spine and comes down: three switch hops.
- An Established session proves only that two routers can talk. The cross-rail ping failed until leaf1 advertised its own subnets, because the replies had no route back.
- The spines share one AS number. That blocks a route from bouncing back up, and gives each leaf two paths from the same neighboring AS.
- BGP installs one best path unless multipath is allowed. Raising the limit to 2 on both leaves put both uplinks to work and made the fabric 1:1 non-blocking.
- Non-blocking means there is room for every flow. Two flows can still hash onto the same uplink.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Ring all-reduce | The collective that sums every GPU's data by passing slices around a ring | Concepts for this lab |
| Front-end network | The network for management, job scheduling and dataset reads | Concepts for this lab |
| Back-end network | The scale-out fabric, with one dedicated network card per GPU | Concepts for this lab |
| Policy-Based Routing (PBR) | Choosing a routing table by more than the destination, here by source address | Concepts for this lab; Part 1 |
| Routing Policy Database (RPDB) | The kernel's ordered list of rules that says which routing table to consult | Concepts for this lab; Part 1 |
| Rail | One leaf and the same-numbered GPU of every server plugged into it | Concepts for this lab |
| Asymmetric black hole | Traffic arrives one way, but replies are lost because no route leads back | Part 2 |
| AS_PATH loop check | A router rejects a route whose AS_PATH already contains its own AS number | Concepts for this lab |
| Oversubscription ratio | A leaf's downlink capacity divided by its active uplink capacity | Concepts for this lab |
| Non-blocking (1:1) | As much active uplink capacity as downlink capacity | Concepts for this lab; Part 3 |
| Equal-Cost Multi-Path (ECMP) | Installing several equal next hops so flows can spread over them | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ai-cluster-fabrics
```

## Further consideration

1. Suppose `srv1` and `srv2` each had 8 GPUs instead of 2. How many rail leaves would a single-tier rail-optimized pod require, and how many spine uplinks would each leaf need to remain 1:1 non-blocking with 32 servers?
2. If `spine2` fails in a 2-spine non-blocking fabric, the fabric suddenly becomes 2:1 oversubscribed. How does adding more spines (say, 8 spines instead of 2) change the capacity loss from a single spine failure?
3. Why do AI training clusters still pay for a full spine tier if rail-optimized collectives keep most traffic inside a single leaf? Name two traffic patterns that require the spines.
4. In Part 1, you configured `ip rule` per GPU NIC on the host. What happens if a training framework forgets to bind its socket to a specific GPU IP address and lets the kernel pick the source address?

## Reference

- [RFC 791 §3.1](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1): IPv4 header layout (Going deeper: next hop per packet)
- Andrew Gibiansky, ["Bringing HPC Techniques to Deep Learning"](https://andrew.gibiansky.com/blog/machine-learning/baidu-allreduce/) (HPC, high-performance computing), written for the Baidu Research blog, February 21, 2017: the central reducer, the ring and its slowest link (Concepts)
- Pitch Patarasuk and Xin Yuan, ["Bandwidth Optimal All-reduce Algorithms for Clusters of Workstations"](https://www.cs.fsu.edu/~xyuan/paper/09jpdc.pdf), §1: the ring's number of rounds grows with the number of processes (Concepts)
- Adithya Gangidi and others, ["RDMA over Ethernet for Distributed AI Training at Meta Scale"](https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf), 2024, §3.3 and §3.4: rack switches as leaves, why front end and back end are separate (Introduction, Concepts)
- Kun Qian and others, ["Alibaba HPN: A Data Center Network for Large Language Model Training"](https://ennanzhai.github.io/pub/sigcomm24-hpn.pdf), 2024 (HPN is Alibaba's name for the network), §5.2, §12 and the closing discussion: the rail-optimized idea and its wiring, over eight months in wide use (Introduction, Concepts)
- Mohammad Al-Fares, Alexander Loukissas and Amin Vahdat, ["A Scalable, Commodity Data Center Network Architecture"](http://ccr.sigcomm.org/online/files/p63-alfares.pdf), 2008, §2.2: rearrangeably non-blocking, and why 1:1 is hard in practice (Concepts)
- [ip-rule(8) Linux manual page](https://man7.org/linux/man-pages/man8/ip-rule.8.html): why policy routing exists, explicit unique priorities (Concepts)
- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html), "Use of BGP for Routing in Large-Scale Data Centers", August 2016 (Introduction)
- [RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1): why the authors chose eBGP, and unwanted paths ignored through the AS path (Concepts)
- [FRR 10.4 source, bgpd/bgp_route.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_route.c): the function bgp_path_info_cmp, "equal via same remote-as" (Implementation notes)
- [Linux `net/ipv4/route.c`, `fib_multipath_hash()`](https://github.com/torvalds/linux/blob/master/net/ipv4/route.c): policy 0 hashes source and destination address; the hash is shifted to 31 bits (Going deeper: next hop per packet)
- [Linux `net/ipv4/nexthop.c`, `nh_hthr_group_rebalance()` and `nexthop_select_path_hthr()`](https://github.com/torvalds/linux/blob/master/net/ipv4/nexthop.c): hash-threshold selection inside a nexthop group; upper bounds from cumulative weights, first good next hop at or above the hash (Going deeper: next hop per packet)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy`, default 0 (Layer 3) (Going deeper: next hop per packet)
- [RFC 7938 §5.2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1): ASN allocation in a BGP Clos data center (Parts 2–3)
- [RFC 7938 §3.2.3, §6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2): oversubscription at the top-of-rack tier; ECMP over multiple ASNs ("multipath relax") (Concepts, Implementation notes)
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): Phase 2 of the decision process chooses the best route for each destination, and excludes routes with an AS loop (Concepts, Part 3)
- [RFC 2992 §1](https://www.rfc-editor.org/rfc/rfc2992.html): the hash-threshold algorithm (Part 3 fold)
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): Default eBGP route propagation behavior without policies, and why the old default changed (Implementation notes)
- [FRRouting BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `maximum-paths`, "Require policy on EBGP" and the multipath check (Parts 2–3)
- [FRR source 10.4: bgpd/bgp_vty.c, configure.ac, zebra/zebra_rib.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `ebgp-requires-policy` default per profile, `MULTIPATH_NUM` default of 16 and the `--enable-multipath` override, `bgpd -e`, iBGP distance 200 (Implementation notes)
- [FRR 10.4.1 packaging: alpine/APKBUILD.in](https://github.com/FRRouting/frr/blob/frr-10.4.1/alpine/APKBUILD.in) and [debian/rules](https://github.com/FRRouting/frr/blob/frr-10.4.1/debian/rules): `--enable-multipath=64` for the Alpine package (the lab image's `bgpd` offers `maximum-paths (1-64)`), 256 for Debian (Implementation notes)
- [Linux net/core/fib_rules.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/core/fib_rules.c): `fib_default_rule_pref()`, the priority an `ip rule` gets when none is given (Part 1)
- [Cisco IOS XE (Internetwork Operating System XE) BGP Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html): `show bgp ipv4 unicast summary` (Part 2)
- [Juniper Junos BGP Documentation](https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html): `show bgp summary` (Part 2)
- [Arista EOS (Extensible Operating System) BGP User Manual](https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp): `show bgp ipv4 unicast summary`, `maximum-paths` (Parts 2–3)
