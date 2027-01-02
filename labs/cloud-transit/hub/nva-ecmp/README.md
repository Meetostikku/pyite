# Two NVAs behind one route: ECMP, a stateful firewall and the reply that goes the other way

## Introduction

**What this lab is about.** One appliance in a hub is one point of failure. On Azure, the hub of the last lab
sends every spoke's traffic through one network virtual appliance (NVA), a virtual machine (VM) that forwards
(`cloud-transit-primer` tells the hub's story). Microsoft recommends at least two NVAs with Route Server (Microsoft Learn, *Azure Route
Server frequently asked questions (FAQ)*), and both can carry traffic.
A router that has two equally good next hops for one destination can use both: **equal-cost multipath
(ECMP)**. The catch comes when the NVAs are firewalls that track each Transmission Control Protocol (TCP) connection, because such a firewall
forwards only what belongs to a connection it saw start. Concepts explains both halves.

**Why routers hash flows, and what it costs when the set of paths changes.** Request for Comments (RFC) 2992
analyzes flow hashing. Its starting point: "Protocols such as TCP
perform better if the path they flow along does not change while the stream is connected." Round-robin, a
new next hop for each packet, changes paths all the time; a hash over the fields that identify a flow keeps
one flow on one next hop for as long as the set of next hops stays the same.

When a next hop is added or
removed, some flows move anyway. The RFC measures that disruption: (N−1)/N of the flows for the simple
modulo-N hash, between 1/4 and 1/2 for the hash-threshold method it analyzes, and 1/N for highest random
weight ([RFC 2992 §2.2, §3](https://www.rfc-editor.org/rfc/rfc2992.html#section-3)).

For this lab that is a warning, not a formula. Azure's documentation doesn't describe its hash (see below), so the fractions don't carry
over. What carries over is the shape: adding or removing an NVA from Route Server's set can move live flows,
and a moved flow lands on a stateful NVA that never saw its start.

**Who wrote it.** RFC 2992 is from November 2000; its author is Christian Hopps of NextHop Technologies
([RFC 2992](https://www.rfc-editor.org/rfc/rfc2992.html)).

**Where this lab fits.** This is the fourth lab of the series `cloud-transit-hub`, right after
`cloud-transit-hub-hub-vnet-nva`, and the last on the Azure side. Next, `cloud-transit-hub-centralized-egress`
goes back to the Amazon Web Services (AWS) hub.

## Before you start

- `cloud-transit-hub-hub-vnet-nva`: the hub VNet, the two Internet Protocol (IP) forwarding switches, Route Server's routes in the spokes' tables, and `az-sdn`'s Virtual Routing and Forwarding (VRF) tables.
- `cloud-transit-primer`, Part 3: why Route Server is in the control plane only.
- The TCP three-way handshake (`tcp-primer`): synchronize (SYN), SYN-ACK, acknowledgment (ACK).

## Scenario

Pellmoor Freight's Azure hub from the last lab works: two spoke virtual networks (VNets) reach each other through a network virtual appliance (NVA), a virtual machine (VM) that forwards, with the routes a Border Gateway Protocol (BGP) speaker, Route Server, programs. But it hangs on one appliance: if `az-nva` stops, the spokes lose each other. Microsoft recommends peering "at least two NVA instances" with Route Server (Microsoft Learn, *Azure Route Server frequently asked questions (FAQ)*), and the network team has built the second one: `az-nva2`, a copy of the first, in the same subnet. The security team adds a requirement on the same day: the NVAs are firewalls, and a firewall forwards only what belongs to a connection it has seen start.

Your job: make `az-nva` stateful (it tracks each Transmission Control Protocol (TCP) connection: the client's synchronize (SYN), the server's SYN-ACK with its acknowledgment (ACK), and what follows), bring `az-nva2` into service so that both carry traffic, find out why about half of the connections between the spokes now fail, measure the ways to fix it, and fix it the way Microsoft documents for Route Server designs.

As in the last lab, **this lab's Azure side is built by hand in FRR and Linux: no mock answers Azure's application programming interface (API) here.** The Amazon Web Services (AWS) hub of the earlier labs, with its Virtual Private Clouds (VPCs), takes no part.

| Node | Stands for | Address | Autonomous system (AS) |
|---|---|---|---|
| `az-sdn` | Azure's software-defined network: one virtual routing and forwarding (VRF) table per VNet, the subnets' `.1`, the source and destination checks, and how a VM's host spreads flows over equal routes | `.1` in every subnet | 65515 inside |
| `az-nva` | the first NVA, in `vnet-hub`'s subnet `snet-nva`, behind `az-sdn`'s `eth3` | `10.30.1.4` | 65020 |
| `az-nva2` | the second NVA, same subnet, behind `az-sdn`'s `eth5`: forwarding on in its Linux, stateful rule loaded, no BGP and no Azure Internet Protocol (IP) forwarding yet | `10.30.1.5` | 65020 |
| `az-rs` | Route Server (stand-in), `RouteServerSubnet` | `10.30.2.4` | 65515 |
| `az-vm1`, `az-vm2` | a VM in `vnet-spoke1` and in `vnet-spoke2`, each serving a one-line page on port 80 | `10.31.1.4`, `10.32.1.4` | |

The lab starts where `cloud-transit-hub-hub-vnet-nva` ended: both spokes reach each other through `az-nva`, by the routes Route Server programs, and no user-defined routes (UDRs) are left.

## Concepts for this lab

**Equal-cost multipath (ECMP).** When a route table has two routes for the same prefix that are equally good, a router can use both.

It doesn't alternate packet by packet, which would reorder a connection's packets; it computes a hash over some header fields of each packet and maps the hash to one of the next hops, so every packet of one flow takes the same path. Which fields go into the hash decides which packets count as "one flow". Linux calls this the multipath hash policy: `0` hashes the addresses, `1` the addresses, the protocol and the ports (the 5-tuple), `3` the fields you list (Linux kernel documentation, *IP Sysctl*, `fib_multipath_hash_policy`).

**ECMP through Route Server.** Microsoft's FAQ: when Route Server receives the same route from more than one NVA with "the same AS path length", it "programs multiple copies of the route, each with a different next hop", and "the VM host uses Equal-Cost Multi-Path (ECMP) routing". If one NVA sends the route with a shorter AS path, Route Server programs only that NVA's route (Microsoft Learn, *Azure Route Server FAQ*). The hashing happens on the host of the VM that *sends*: the request is hashed on `az-vm1`'s host, the reply on `az-vm2`'s. Nothing makes the two choices agree.

**A stateful firewall needs both halves.** Linux's connection tracking (conntrack) follows every connection through its states. A connection starts with the client's SYN; the server's SYN-ACK is the reply that conntrack expects next. A firewall that forwards only what conntrack can place in a connection (`ct state invalid drop` in nftables) drops a SYN-ACK it never saw the SYN for: to it, that packet belongs to nothing (netfilter, *Matching connection tracking stateful metainformation*).

So when a request goes through `az-nva` and its reply through `az-nva2`, `az-nva2` drops the reply, and the client waits for an answer that never comes.

<details class="deeper"><summary>Going deeper: how this lab builds the hash</summary>

**How this lab builds the hash.** Azure doesn't publish how a VM's host hashes flows. The Azure Architecture Center says only that the VMs "use equal-cost multipath routing to choose one of the NVA instances for every traffic flow", and that you must use source NAT (SNAT) "if you require traffic symmetry" (Azure Architecture Center, *Deploy highly available NVAs*). `az-sdn` stands in for every VM's host with one Linux router, so it is set to behave like separate hosts: it hashes each packet on its **source address and source port only** (`fib_multipath_hash_policy=3`, `fib_multipath_hash_fields=0x0011`). A request and its reply have different sources, so they hash independently, as on two hosts. The Runs tab can switch it to the symmetric 5-tuple hash, for comparison.

</details>

Three fixes are documented; Part 3 measures two, Part 4 builds the third. SNAT rewrites the source address of what an NVA forwards; network address translation (NAT) in general rewrites addresses. An internal load balancer with high availability (HA) ports sends every port and protocol to the NVAs behind it.

| Fix | How it makes both directions agree | What it costs | Source |
|---|---|---|---|
| source NAT (SNAT) on each NVA | the server answers the NVA's own address, and a route to one address has one next hop | the server sees the NVA's address, not the client's | Azure Architecture Center: "Traffic symmetry requires SNAT in this solution" (Route Server) |
| one active NVA | one NVA announces a longer AS path; Route Server programs only the other | one NVA carries everything; the other waits | Azure Architecture Center: active/standby with a shorter AS path |
| one hash for both directions | the same device picks the NVA for the request and the reply | needs one device in the path both ways (an internal load balancer) | Azure Architecture Center: with an internal load balancer, "the load balancer selects the same NVA instance for both directions" |

## Part 1 — The NVA becomes a firewall

**Why.** An NVA that forwards everything is a router. Most NVAs in a hub are firewalls, and a firewall decides per connection: it lets the replies of a connection it allowed back in, and nothing else that looks like a reply. That decision is only as good as what the firewall sees.

**How.** One nftables rule on the forward path: `ct state invalid counter drop`. `ct state` is conntrack's verdict for the packet: `new` (the first packet of a connection, a SYN for TCP), `established` (part of one conntrack has seen both directions of), `related`, or `invalid` (it belongs to no connection conntrack can follow). `counter` counts what the rule drops, so you can read it.

```show
title: "What conntrack sees on one NVA"
text: "Step through one connection from az-vm1 to az-vm2 through az-nva, with the stateful rule in place."
simplifies: "The fabric is drawn as one node; the NVA's one interface is one link."
stage:
  nodes:
    vm1: {at: [60, 220], kind: host, label: "az-vm1"}
    sdn: {at: [450, 220], kind: cloud, label: "az-sdn · fabric"}
    nva: {at: [450, 40], kind: router, label: "az-nva"}
    vm2: {at: [840, 220], kind: host, label: "az-vm2"}
  links: [vm1-sdn, sdn-vm2, sdn-nva]
tables:
  "az-nva: conntrack":
    columns: [connection, state]
    rows: []
simulate:
  - caption: "az-vm1's SYN to port 80 reaches az-nva. conntrack has no entry for it: the state is new, the rule lets it through, and conntrack writes an entry."
    send: [{path: [vm1, sdn, nva, sdn, vm2], label: "SYN", color: "#e8590c"}]
    tables: {"az-nva: conntrack": {set: [["10.31.1.4:port → 10.32.1.4:80", "SYN_SENT"]]}}
  - caption: "az-vm2's SYN-ACK comes back through the same NVA. It is the reply conntrack expects for that entry: not invalid, forwarded."
    send: [{path: [vm2, sdn, nva, sdn, vm1], label: "SYN-ACK", color: "#c2255c"}]
    tables: {"az-nva: conntrack": {set: [["10.31.1.4:port → 10.32.1.4:80", "SYN_RECV"]]}}
  - caption: "az-vm1's ACK completes the handshake; the entry is ESTABLISHED, and the request and the page pass the same way."
    send: [{path: [vm1, sdn, nva, sdn, vm2], label: "ACK", color: "#e8590c"}]
    tables: {"az-nva: conntrack": {set: [["10.31.1.4:port → 10.32.1.4:80", "ESTABLISHED"]]}}
```

**Predict.** With one NVA, both directions of every connection pass `az-nva`. Will the rule drop anything when `az-vm1` fetches `az-vm2`'s page?

**Task 1.** On `az-nva`, load the stateful rule. `az-nva2` already runs the same table (`nft list table inet nva` there).

```bash on:az-nva
nft -f - <<'NFT'
table inet nva
delete table inet nva
table inet nva {
  chain forward {
    type filter hook forward priority filter; policy accept;
    ct state invalid counter drop comment "not part of a connection this NVA saw start"
  }
}
NFT
nft list table inet nva
```

`nft -f -` reads the rules from the lines that follow, up to `NFT`. The first two lines make sure the table exists and then delete it, so you can paste the block again without doubling the rule. `type filter hook forward priority filter` puts the chain on the path of packets the NVA forwards (not those addressed to it), and `policy accept` lets through everything the rule doesn't drop.

Now run **az-vm1 opens 20 connections to az-vm2** in **Tests**, then **What each NVA saw (az-nva)**.

```text
20 of 20 answered
```

```text
table inet nva {
	chain forward {
		type filter hook forward priority filter; policy accept;
		ct state invalid counter packets 0 bytes 0 drop comment "not part of a connection this NVA saw start"
	}
}
tcp      6 115 TIME_WAIT src=10.31.1.4 dst=10.32.1.4 sport=45332 dport=80 src=10.32.1.4 dst=10.31.1.4 sport=80 dport=45332 [ASSURED] mark=0 use=1
tcp      6 115 TIME_WAIT src=10.31.1.4 dst=10.32.1.4 sport=45354 dport=80 src=10.32.1.4 dst=10.31.1.4 sport=80 dport=45354 [ASSURED] mark=0 use=1
tcp      6 115 TIME_WAIT src=10.31.1.4 dst=10.32.1.4 sport=45232 dport=80 src=10.32.1.4 dst=10.31.1.4 sport=80 dport=45232 [ASSURED] mark=0 use=1
```

### What happened

All 20 connections were answered, and the drop counter is still `0`. Each conntrack line is one connection, written twice: first as az-nva saw it start (`src=10.31.1.4 dst=10.32.1.4 sport=45332 dport=80`), then the reply it expects (`src=10.32.1.4 ... sport=80 dport=45332`). `[ASSURED]` means it saw packets both ways, and `TIME_WAIT` that the connection has closed and conntrack keeps the entry for a while. With one NVA there is one path, so the firewall sees both halves of every connection.

```quiz
question: "The stateful rule drops a packet whose ct state is invalid. Which of these does az-nva see as invalid?"
choices:
  - text: "A SYN-ACK from az-vm2 for a SYN az-nva never forwarded"
    correct: true
    why: "conntrack has no entry for that connection, and a SYN-ACK can't start one: it is the reply to a SYN."
  - text: "The first SYN of a new connection"
    why: "A SYN is how a TCP connection starts: its state is new."
  - text: "The ACK that completes a handshake az-nva has seen"
    why: "That ACK belongs to an entry conntrack is following."
```

## Part 2 — Two NVAs, two routes, half the connections

**Why.** With a second NVA announcing the same ranges, Route Server can program both, and the spokes' traffic spreads over both appliances: twice the capacity, and no single appliance to lose. It also means that the two halves of one connection can be sent to different appliances.

**How.** Three things, the same three Azure needs: `az-nva2`'s network interface needs **Enable IP forwarding** (its port on the fabric is `eth5`), `az-nva2` needs a BGP session with Route Server announcing the same two ranges with the same AS path, and Route Server must keep both paths and program both. In FRR, Route Server's side is `maximum-paths 2` (use up to two equal external BGP paths) and `addpath-tx-all-paths` toward the fabric (send it every path, not just the best one), and the fabric's side is `maximum-paths ibgp 2` in each VNet's BGP instance (install up to two equal internal BGP paths) (FRR, *BGP*).

```show
title: "ECMP: two good routes, two independent choices"
text: "Simulated: after Task 2. Each direction is hashed on its own source, as on two separate VM hosts."
simplifies: "The fabric is drawn once; the two hash decisions happen on the sending VM's side of it."
stage:
  nodes:
    vm1: {at: [60, 220], kind: host, label: "az-vm1"}
    sdn: {at: [450, 220], kind: cloud, label: "az-sdn · fabric"}
    nva: {at: [300, 40], kind: router, label: "az-nva .4"}
    nva2: {at: [600, 40], kind: router, label: "az-nva2 .5"}
    vm2: {at: [840, 220], kind: host, label: "az-vm2"}
  links: [vm1-sdn, sdn-vm2, sdn-nva, sdn-nva2]
tables:
  "vnet-spoke1: 10.32.0.0/16":
    columns: [next hop, from]
    rows: [["10.30.1.4", "Route Server"], ["10.30.1.5", "Route Server"]]
simulate:
  - caption: "az-vm1 opens a connection. Its host hashes the SYN's source address and port and picks az-nva. az-nva writes a conntrack entry."
    send: [{path: [vm1, sdn, nva, sdn, vm2], label: "SYN", color: "#e8590c"}]
  - caption: "az-vm2's host hashes the SYN-ACK on its own source, 10.32.1.4 port 80, and picks az-nva2. az-nva2 has no entry for this connection: invalid, dropped."
    send: [{path: [vm2, sdn, nva2], label: "SYN-ACK", color: "#c2255c", drop: "ct state invalid"}]
  - caption: "az-vm1 never gets an answer. The next connection has a new source port; its SYN may hash to az-nva2, and then the two halves meet on one NVA and it works."
    send: [{path: [vm1, sdn, nva2, sdn, vm2], label: "SYN (new port)", color: "#e8590c"}, {path: [vm2, sdn, nva2, sdn, vm1], label: "SYN-ACK", color: "#c2255c"}]
```

**Predict.** After Task 2, each spoke has two equal routes to the other. The fabric hashes each packet on its source. `az-vm1` opens 20 connections, each from a new source port; all of `az-vm2`'s replies come from port 80. Roughly how many of the 20 are answered? On which NVA does the drop counter move?

**Task 2.** Bring `az-nva2` into service: IP forwarding on its Azure network interface, its BGP session with Route Server, and both paths kept and programmed.

```bash on:az-sdn
nft add element inet azsdn ip_forwarding '{ "eth5" }'
nft list set inet azsdn ip_forwarding
```

```on:az-nva2
configure terminal
router bgp 65020
 bgp router-id 10.30.1.5
 no bgp ebgp-requires-policy
 neighbor 10.30.2.4 remote-as 65515
 neighbor 10.30.2.4 ebgp-multihop 2
 neighbor 10.30.2.4 timers connect 5
 address-family ipv4 unicast
  network 10.31.0.0/16
  network 10.32.0.0/16
end
```

```on:az-rs
configure terminal
router bgp 65515
 neighbor 10.30.1.5 remote-as 65020
 neighbor 10.30.1.5 ebgp-multihop 2
 neighbor 10.30.1.5 timers connect 5
 address-family ipv4 unicast
  maximum-paths 2
  neighbor 10.30.2.1 addpath-tx-all-paths
end
```

```on:az-sdn
configure terminal
router bgp 65515 vrf vnet-hub
 address-family ipv4 unicast
  maximum-paths ibgp 2
 exit-address-family
exit
router bgp 65515 vrf vnet-spoke1
 address-family ipv4 unicast
  maximum-paths ibgp 2
 exit-address-family
exit
router bgp 65515 vrf vnet-spoke2
 address-family ipv4 unicast
  maximum-paths ibgp 2
end
```

`az-nva2`'s session is the same as `az-nva`'s in the last lab, from its own address. On `az-rs`, `maximum-paths 2` lets two external BGP paths with equal attributes (here: the same AS path, `65020`) both count as best, and `addpath-tx-all-paths` sends both to the fabric, whose session with Route Server would otherwise carry only one path per prefix. On `az-sdn`, `maximum-paths ibgp 2` installs both: its session with Route Server is internal BGP (both AS 65515).

Wait about 20 seconds, then read the spokes' tables and Route Server's view:

```bash on:az-sdn
for t in 31 32; do echo "== table $t"; ip route show table $t proto bgp; done
```

```text
== table 31
10.31.0.0/16 nhid 60 metric 20
	nexthop via 10.30.1.4 dev eth3 weight 1
	nexthop via 10.30.1.5 dev eth5 weight 1 onlink
10.32.0.0/16 nhid 60 metric 20
	nexthop via 10.30.1.4 dev eth3 weight 1
	nexthop via 10.30.1.5 dev eth5 weight 1 onlink
== table 32
10.31.0.0/16 nhid 60 metric 20
	nexthop via 10.30.1.4 dev eth3 weight 1
	nexthop via 10.30.1.5 dev eth5 weight 1 onlink
10.32.0.0/16 nhid 60 metric 20
	nexthop via 10.30.1.4 dev eth3 weight 1
	nexthop via 10.30.1.5 dev eth5 weight 1 onlink
```

Each spoke's range now has two `nexthop` lines with the same `weight 1`: one per NVA. **BGP on Route Server (az-rs)** shows where they come from, both paths marked `multipath`:

```text
BGP routing table entry for 10.32.0.0/16, version 6
Paths: (2 available, best #1, table default)
  65020
    10.30.1.4 from 10.30.1.4 (10.30.1.4)
      Origin IGP, metric 0, valid, external, multipath, best (Older Path)
  65020
    10.30.1.5 from 10.30.1.5 (10.30.1.5)
      Origin IGP, metric 0, valid, external, multipath
```

Run **az-vm1 opens 20 connections to az-vm2**, then **What each NVA saw (az-nva2)** and **Which NVA one connection's packets take (az-sdn)**.

```show
title: "The second NVA's half of the conversation, live"
text: "Live, after Task 2: press Live, then run the test \"az-vm1 opens 20 connections to az-vm2\". These are the web packets on az-nva2's link (az-sdn's eth5). Watch for connections whose SYN passes here with no SYN-ACK, or a SYN-ACK whose SYN went through az-nva: which ones depends on the hash."
live:
  link: az-sdn:eth5
  filter: HTTP
  label: HTTP
  color: "#c2255c"
  after: 2
```

```text
11 of 20 answered
```

**What each NVA saw (az-nva2)**:

```text
table inet nva {
	chain forward {
		type filter hook forward priority filter; policy accept;
		ct state invalid counter packets 414 bytes 24840 drop comment "not part of a connection this NVA saw start"
	}
}
tcp      6 78 SYN_SENT src=10.32.1.4 dst=10.31.1.4 sport=47034 dport=80 [UNREPLIED] src=10.31.1.4 dst=10.32.1.4 sport=80 dport=47034 mark=0 use=1
tcp      6 56 TIME_WAIT src=10.31.1.4 dst=10.32.1.4 sport=32998 dport=80 src=10.32.1.4 dst=10.31.1.4 sport=80 dport=32998 [ASSURED] mark=0 use=1
```

**Which NVA one connection's packets take (az-sdn)**:

```text
request from port 40001: via 10.30.1.5
  its reply: via 10.30.1.5
request from port 40002: via 10.30.1.4
  its reply: via 10.30.1.5
request from port 40003: via 10.30.1.4
  its reply: via 10.30.1.5
request from port 40004: via 10.30.1.4
  its reply: via 10.30.1.5
```

### What happened

Only 11 of the 20 connections were answered (in our capture; your count depends on the source ports your connections get). The last block shows why without sending a packet: the requests spread over both NVAs by their source port, but every reply from `az-vm2` comes from `10.32.1.4` port `80`, so all of them hash to `10.30.1.5`.

A connection whose request went through `az-nva2` works: its reply comes back the same way (port `40001`). A connection whose request went through `az-nva` doesn't: its SYN-ACK arrives at `az-nva2`, which never saw the SYN, and its drop counter climbs (`414` packets here, counting the client's retries and a run the other way).

`az-nva2`'s `[UNREPLIED]` entries are the other half of the story: connections from `az-vm2` whose SYN `az-nva2` forwarded, and whose reply went to `az-nva`. In the other direction, `az-vm2` to `az-vm1`, our capture answered 7 of 20.

```quiz
question: "In this lab's fabric, every reply from az-vm2 hashes to the same NVA. Why?"
choices:
  - text: "The hash uses only the source address and source port, and every reply comes from 10.32.1.4 port 80"
    correct: true
    why: "The requests differ by their source port, so they spread; the replies all have the same source, so they don't."
  - text: "Route Server sends replies to one NVA"
    why: "Route Server forwards no packets; the fabric picks a next hop from the routes it programmed."
  - text: "az-nva2 answers on behalf of az-nva"
    why: "Each NVA forwards only what reaches it; neither answers for the other."
```

## Part 3 — Measure it: one hash, or one active NVA

**Why.** Before you change the NVAs, measure the two fixes that don't touch them: make the fabric hash both directions alike, or make one NVA carry everything. Each fixes symmetry in a different place, and each has its own price.

**How.** Open **Experiments → Runs**. A run opens 20 connections from `az-vm1` to `az-vm2` and 20 the other way, at the same time, and reads the stateful rule's drop counter on both NVAs. Two levers:

- **How the fabric spreads flows**: *each direction on its own* (the lab's start, source address and port only) or *both directions alike* (Linux's 5-tuple hash, policy `1`). Linux sorts the two addresses and the two ports before it hashes them, so a request and its reply should get the same hash (Linux kernel, `__flow_hash_consistentify` in `net/core/flow_dissector.c`); in our captures a few connections still failed (see What happened). It stands for one device that sees both directions, like Azure's internal load balancer, which "selects the same NVA instance for both directions" when both directions of a flow traverse it (Azure Architecture Center, *Deploy highly available NVAs*).
- **az-nva2's announcement**: *same AS path* (active/active) or *one AS longer* (`set as-path prepend 65020` in a route map toward Route Server). With the longer path, Route Server programs only `az-nva`'s route, as the FAQ says.

```show
title: "Three runs to compare"
text: "Simulated: what each run's lever setting changes, for one connection whose request hashed to az-nva."
simplifies: "One connection; the tiles count 20 each way."
stage:
  nodes:
    vm1: {at: [60, 220], kind: host, label: "az-vm1"}
    sdn: {at: [450, 220], kind: cloud, label: "az-sdn · fabric"}
    nva: {at: [300, 40], kind: router, label: "az-nva"}
    nva2: {at: [600, 40], kind: router, label: "az-nva2"}
    vm2: {at: [840, 220], kind: host, label: "az-vm2"}
  links: [vm1-sdn, sdn-vm2, sdn-nva, sdn-nva2]
simulate:
  - caption: "As found: the reply hashes on its own source and may pick az-nva2, which drops it."
    send: [{path: [vm2, sdn, nva2], label: "SYN-ACK", color: "#c2255c", drop: "ct state invalid"}]
  - caption: "Both directions alike: the reply's hash should equal the request's, so it picks az-nva too. Both NVAs still carry traffic, each its own connections. (Measured: most connections, not all.)"
    send: [{path: [vm2, sdn, nva, sdn, vm1], label: "SYN-ACK", color: "#2b8a3e"}]
  - caption: "One AS longer on az-nva2: the spokes have one route, through az-nva. Everything works, and az-nva2 carries nothing until az-nva's session goes."
    links: {sdn:nva2: blocked}
    send: [{path: [vm2, sdn, nva, sdn, vm1], label: "SYN-ACK", color: "#2b8a3e"}]
```

**Predict.** Which lever setting answers all 40 connections, and in which one does `az-nva2` drop nothing because it sees nothing?

Run three times: as found (pin it), then *both directions alike*, then back to *each direction on its own* with *one AS longer*. Set both levers back to their defaults when you are done (**Reset** on the levers' strip).

Our capture made the same three settings by hand and ran the same 20 connections each way (the tests above, not the run):

| Setting | az-vm1 to az-vm2 | az-vm2 to az-vm1 |
|---|---|---|
| as found: each direction on its own | 11 of 20 | 7 of 20 |
| both directions alike (policy `1`) | 15 of 20 | 15 of 20 |
| one AS longer on `az-nva2` | 20 of 20 | (not measured) |

With one AS longer, Route Server keeps one path, and the spokes' tables have one next hop:

```text
  65020 65020
    10.30.1.5 from 10.30.1.5 (10.30.1.5)
      Origin IGP, metric 0, valid, external
```

```text
10.31.0.0/16 nhid 55 via 10.30.1.4 dev eth3 metric 20
10.32.0.0/16 nhid 55 via 10.30.1.4 dev eth3 metric 20
```

### What happened

One AS longer answered every connection: `az-nva2`'s path, `65020 65020`, is no longer `multipath`, and the spokes' tables have one route, via `10.30.1.4`. `az-nva2` drops nothing because nothing reaches it, and it would take over only when `az-nva`'s session goes down, as in the last lab's run.

<details class="deeper"><summary>Going deeper: the symmetric hash in our capture</summary>

The symmetric hash helped but didn't fix everything in our capture: 15 of 20 each way. A second capture opened 20 connections from fixed source ports `40001` to `40020` with policy `1`: 17 were answered, and ports `40004`, `40013` and `40016` failed. For every one of the 20 ports, `ip route get` on `az-sdn` named the same NVA for the request and its reply. Yet `az-nva` held a `SYN_RECV` entry for port `40013`, for which `ip route get` named `az-nva2`: the forwarded packets didn't always take the next hop that `ip route get` computes.

We don't know why from these captures, so the lab doesn't claim the lever makes Linux symmetric: read your run's drop counters. On Azure the point is moot: a VM's host hash is not yours to set, and the Azure Architecture Center's symmetric answer is a load balancer in front of the NVAs, not a hash setting.

</details>

```quiz
question: "On Azure, the spokes' routes through two NVAs come from Route Server. Which of the run's two fixes can you actually choose there?"
choices:
  - text: "One active NVA, by a longer AS path from the standby"
    correct: true
    why: "Route Server programs only the route with the shortest AS path. How a VM's host hashes is Azure's, not yours to set."
  - text: "Both: the hash is a setting on the spokes' subnets"
    why: "Azure doesn't offer a setting for the host's ECMP hash; the lab's lever stands for a load balancer in front of the NVAs, a different design."
  - text: "Neither: Route Server always uses one NVA"
    why: "With equal AS paths it programs both, which is the ECMP of Part 2."
```

## Part 4 — SNAT: each NVA answers for its own connections

**Why.** Microsoft's answer for Route Server designs with stateful NVAs is source NAT: "Traffic symmetry requires SNAT in this solution" (Azure Architecture Center, *Deploy highly available NVAs*). Each NVA rewrites the source of what it forwards to its own address, so the server answers the NVA, and a route to one NVA's address has exactly one next hop: the reply comes back to the appliance that holds the connection, whatever the hash does.

**How.** A NAT table on each NVA, with `masquerade` in the `postrouting` hook: the source becomes the address of the interface the packet leaves by, `eth1` (`10.30.1.4` or `10.30.1.5`), and conntrack remembers the rewrite so it can undo it on the reply (netfilter, *Performing Network Address Translation*). The fabric's route to each NVA's address (`10.30.1.4` in `snet-nva`, `10.30.1.5/32` out of `eth5`) is a system route, one next hop.

```show
title: "SNAT brings the reply back"
text: "Simulated: after Task 3, a connection whose request hashed to az-nva2."
simplifies: "The fabric is drawn once."
stage:
  nodes:
    vm1: {at: [60, 220], kind: host, label: "az-vm1"}
    sdn: {at: [450, 220], kind: cloud, label: "az-sdn · fabric"}
    nva: {at: [300, 40], kind: router, label: "az-nva .4"}
    nva2: {at: [600, 40], kind: router, label: "az-nva2 .5"}
    vm2: {at: [840, 220], kind: host, label: "az-vm2"}
  links: [vm1-sdn, sdn-vm2, sdn-nva, sdn-nva2]
tables:
  "az-nva2: conntrack":
    columns: [original, reply goes to]
    rows: []
simulate:
  - caption: "The SYN hashes to az-nva2. It rewrites the source from 10.31.1.4 to its own 10.30.1.5 and remembers the pair."
    send: [{path: [vm1, sdn, nva2], label: "src 10.31.1.4", color: "#e8590c"}, {path: [nva2, sdn, vm2], label: "src 10.30.1.5", color: "#e8590c"}]
    tables: {"az-nva2: conntrack": {set: [["10.31.1.4 → 10.32.1.4:80", "10.30.1.5"]]}}
  - caption: "az-vm2 answers 10.30.1.5. Its table has one route for that address: az-nva2. No hash is involved."
    send: [{path: [vm2, sdn, nva2], label: "dst 10.30.1.5", color: "#c2255c"}]
  - caption: "az-nva2 finds the entry, puts 10.31.1.4 back as the destination and forwards the SYN-ACK. The connection completes."
    send: [{path: [nva2, sdn, vm1], label: "dst 10.31.1.4", color: "#2b8a3e"}]
```

**Predict.** After Task 3, what source address does `az-vm2` see for a connection from `az-vm1`? Does that matter for anything `az-vm2` might do with it (logs, its own security rules)?

**Task 3.** On both NVAs, translate the source of traffic between the spokes.

```bash on:az-nva
nft -f - <<'NFT'
table ip nvanat
delete table ip nvanat
table ip nvanat {
  chain post {
    type nat hook postrouting priority srcnat; policy accept;
    ip saddr { 10.31.0.0/16, 10.32.0.0/16 } ip daddr { 10.31.0.0/16, 10.32.0.0/16 } counter masquerade
  }
}
NFT
```

```bash on:az-nva2
nft -f - <<'NFT'
table ip nvanat
delete table ip nvanat
table ip nvanat {
  chain post {
    type nat hook postrouting priority srcnat; policy accept;
    ip saddr { 10.31.0.0/16, 10.32.0.0/16 } ip daddr { 10.31.0.0/16, 10.32.0.0/16 } counter masquerade
  }
}
NFT
```

`type nat hook postrouting priority srcnat` is the place where Linux rewrites source addresses, after the routing decision. The rule matches only traffic from one spoke to the other (`{ … }` is a set of ranges), so the NVAs' own BGP session with Route Server is left alone. Run **az-vm1 opens 20 connections to az-vm2** again, then **What each NVA saw (az-nva2)**:

```text
20 of 20 answered
```

```text
table ip nvanat {
	chain post {
		type nat hook postrouting priority srcnat; policy accept;
		ip saddr { 10.31.0.0-10.32.255.255 } ip daddr { 10.31.0.0-10.32.255.255 } counter packets 29 bytes 1740 masquerade
	}
}
tcp      6 84 TIME_WAIT src=10.31.1.4 dst=10.32.1.4 sport=45610 dport=80 src=10.32.1.4 dst=10.30.1.5 sport=80 dport=45610 [ASSURED] mark=0 use=1
tcp      6 100 TIME_WAIT src=10.32.1.4 dst=10.31.1.4 sport=48844 dport=80 src=10.31.1.4 dst=10.30.1.5 sport=80 dport=48844 [ASSURED] mark=0 use=1
```

### What happened

Twenty of 20, and in our capture 20 of 20 the other way too, with both NVAs still in the ECMP route. Read the conntrack line: the request is `src=10.31.1.4 dst=10.32.1.4`, but the reply it expects is `src=10.32.1.4 dst=10.30.1.5`. `az-vm2` answered `az-nva2`'s own address, and the fabric's route to `10.30.1.5` has one next hop, so the reply came back to the NVA that holds the connection.

`nft` printed the two `/16` ranges as one range, `10.31.0.0-10.32.255.255`: they are adjacent, so it merged them. The price shows in the same line: `az-vm2` never learns that `10.31.1.4` connected.

```quiz
question: "After Task 3 the NVAs translate. A security team wants az-vm2's web log to show which VM in spoke 1 connected. What do they get?"
choices:
  - text: "The NVA's address (10.30.1.4 or 10.30.1.5): the client's address is only in the NVA's own records"
    correct: true
    why: "SNAT replaces the source; the original is in the NVA's conntrack entry and its logs, not in the packet az-vm2 receives."
  - text: "az-vm1's address, because SNAT changes only the port"
    why: "masquerade rewrites the source address to the outgoing interface's."
  - text: "Nothing: SNAT drops the connection's metadata"
    why: "The connection works; only the source address the server sees changes."
```

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| two appliances behind one route | Gateway Load Balancer endpoints, or a transit gateway with appliance mode for an inspection VPC | Route Server with two NVAs (ECMP), or an internal load balancer with HA ports in front of them | an internal passthrough Network Load Balancer as a route's next hop | two FRR NVAs announcing the same ranges to `az-rs` |
| who picks the appliance per flow | the load balancer, or the transit gateway (appliance mode: one zone for the flow's lifetime) | each VM's host (Route Server ECMP), or the load balancer | the load balancer | `az-sdn`'s multipath hash |
| keeping both directions together | Gateway Load Balancer keeps a flow on one appliance; appliance mode for the transit gateway | SNAT on the NVAs (Route Server); an internal load balancer for both directions; one active NVA | (not covered by this lab's sources) | SNAT (Task 3); the Runs tab's hash and AS path levers |

Sources: Azure Architecture Center, *Deploy highly available NVAs*; Microsoft Learn, *Azure Route Server FAQ*; AWS, *How AWS Transit Gateway works* (appliance mode); AWS, *What is a Gateway Load Balancer?*; Google Cloud, *Internal passthrough Network Load Balancers as next hops*.

## Summary

- With equal-cost multipath, the sending side hashes header fields and sends every packet of one flow to the same next hop.
- A stateful firewall forwards only packets it can place in a connection, so it drops a SYN-ACK whose SYN it never saw.
- With two appliances in service, a request and its reply are hashed separately, and in the lab's capture only 11 of 20 connections were answered.
- You read the drop counters and connection entries and found replies arriving at an appliance that had not seen the request.
- With one active appliance, chosen by a longer AS path on the other, all 20 connections tested were answered, but the standby carried nothing.
- The symmetric hash helped in the lab's capture but did not answer every connection.
- You added source NAT on both appliances, and every connection was answered because each reply went back to the appliance that held it.
- The price of source NAT is that the server sees the appliance's address, not the client's.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Equal-cost multipath (ECMP) | using several equally good routes for one prefix at the same time | Concepts for this lab |
| Flow | the packets that share the header fields used in the hash, and so take one path | Concepts for this lab |
| 5-tuple | the two addresses, the protocol and the two ports | Concepts for this lab |
| Connection tracking (conntrack) | Linux's record of each connection and its state | Concepts for this lab |
| Invalid state | the state of a packet that belongs to no connection conntrack can follow | Part 1 |
| Active/standby | one appliance carries all traffic and the other waits, by AS path length | Part 3 |
| Source NAT (SNAT) | rewrites the source address of what an appliance forwards | Part 4 |
| Masquerade | source NAT to the address of the interface the packet leaves by | Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-transit-hub-nva-ecmp
```

## Security lens

- **Asymmetry looks like an outage, and an outage invites a bypass.** Half the connections failing makes people turn the firewall's stateful rule off "for now". The fix is symmetry, not a weaker rule: the drops are the firewall doing its job with half the information.
- **SNAT hides the client.** After Task 3 the server sees only the NVA. Keep the NVAs' own connection logs (conntrack, flow logs on the VNets) if you need to know who connected, and write server-side rules against the NVAs' addresses knowing that every spoke-to-spoke client now shares them.
- **A standby that never carries traffic is untested.** In active/standby, the second NVA's rules and routes are only proved when the first one fails. Test the failover on purpose.

## Further consideration

1. Microsoft's FAQ asks you to peer each NVA with both instances of Route Server. With two NVAs and two instances, how many BGP sessions are there, and what does a VM's effective route list look like?
2. The lab's NVAs filter only by connection state. If both NVAs had to enforce the same allow list, how would you keep their rules identical, and what breaks if they drift?
3. With SNAT, both NVAs carry traffic and each reply returns to its own NVA. What happens to the connections an NVA holds when it fails, and how long until new connections avoid it (the run in `cloud-transit-hub-hub-vnet-nva` measured part of the answer)?

## Reference

- Microsoft Learn, [*Azure Route Server frequently asked questions*](https://learn.microsoft.com/en-us/azure/route-server/route-server-faq): at least two NVAs, peering with both instances, the same route from several NVAs programmed as several copies with ECMP on the VM host, the shorter AS path wins (Introduction, Scenario, Concepts, Part 3, Further consideration)
- Azure Architecture Center, [*Deploy highly available NVAs*](https://learn.microsoft.com/en-us/azure/architecture/networking/guide/network-virtual-appliance-high-availability): ECMP per flow and SNAT for symmetry with Route Server, active/standby by AS path length, an internal load balancer choosing the same NVA for both directions (Concepts, Parts 3 and 4, comparison)
- Linux kernel documentation, [*IP Sysctl*](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy` and `fib_multipath_hash_fields` (Concepts, Part 3)
- Linux kernel source, [`net/core/flow_dissector.c`](https://github.com/torvalds/linux/blob/master/net/core/flow_dissector.c): `__flow_hash_consistentify`, the address and port order that makes the hash the same both ways (Part 3)
- netfilter, [*Matching connection tracking stateful metainformation*](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): `ct state` new, established, related, invalid (Concepts, Part 1)
- netfilter, [*Performing Network Address Translation (NAT)*](https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)): `masquerade` in a `postrouting` NAT chain (Part 4)
- FRR, [*BGP*](https://docs.frrouting.org/en/latest/bgp.html): `maximum-paths`, `maximum-paths ibgp`, `addpath-tx-all-paths`, `set as-path prepend` (Parts 2 and 3)
- AWS, [*How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): appliance mode keeps a flow in one Availability Zone (comparison)
- AWS, [*What is a Gateway Load Balancer?*](https://docs.aws.amazon.com/elasticloadbalancing/latest/gateway/introduction.html): appliances behind a Gateway Load Balancer (comparison)
- Google Cloud, [*Internal passthrough Network Load Balancers as next hops*](https://docs.cloud.google.com/load-balancing/docs/internal/ilb-next-hop-overview): a load balancer as a route's next hop for appliances (comparison)
- RFC 2992, [*Analysis of an Equal-Cost Multi-Path Algorithm*](https://www.rfc-editor.org/rfc/rfc2992.html), C. Hopps, November 2000: TCP and stable paths, round-robin versus hashing, disruption of modulo-N, hash-threshold and highest random weight (Introduction)
