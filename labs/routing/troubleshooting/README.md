# Routing troubleshooting

## Introduction

**What this lab is about.** Troubleshooting is the everyday half of running a network: a user
reports a symptom, and you find the cause and fix it without breaking anything else. This lab brings together the routing mechanisms of this module. The method is to **follow the
packet**: go hop by hop, and at each router look at what it is really doing, not at what its
configuration asks for.

**Where the tools came from.** The method leans on a few small tools that every Internet Protocol
(IP) host has, above all `ping` and `traceroute`, which shows each router a packet crosses. The
`traceroute` most systems run was implemented by Van Jacobson from a suggestion by Steve Deering
(FreeBSD's traceroute(8) manual).

**Where this lab fits.** This is the routing module's last lab. It doesn't teach a new mechanism:
it gives you four tickets on one network built from the module's earlier labs, from `routing-static`
to `routing-tunnels`, and asks you to find each cause yourself.

## Before you start

The tickets can draw on anything in the routing module, so do its labs first. You should be able to
configure and read:

<!-- only: srl -->
- `routing-static`: static routes, and how a router looks up a packet's destination;
- `routing-ipv6-nd`: how Internet Protocol version 6 (IPv6) finds a neighbor on the same link;
<!-- /only -->
<!-- only: frr -->
- `routing-static-frr`: static routes, and how a router looks up a packet's destination;
- `routing-ipv6-nd-frr`: how Internet Protocol version 6 (IPv6) finds a neighbor on the same link;
<!-- /only -->
- `routing-ipv6-mtu`: IPv6 headers, packet sizes and fragmentation;
- `routing-vrrp`: two routers that share one gateway address;
<!-- only: srl -->
- `routing-route-selection`: how a router chooses between routes from different sources;
- `routing-redistribution`: copying routes from one routing protocol into another;
- `routing-vrf-lite`: several separate routing tables in one router;
<!-- /only -->
<!-- only: frr -->
- `routing-route-selection-frr`: how a router chooses between routes from different sources;
- `routing-redistribution-frr`: copying routes from one routing protocol into another;
- `routing-vrf-lite-frr`: several separate routing tables in one router;
<!-- /only -->
- `routing-tunnels`: carrying whole packets inside other packets.

## Scenario

You look after the routers of a company with a head office and one branch. At the head office,
PCs such as `h1` sit on one Local Area Network (LAN) with two gateways, `r1` and `r2`, sharing the
address `192.168.1.1` with the Virtual Router Redundancy Protocol (VRRP). They connect to the core
router `r3`, which serves the server LAN (`h2`), and to the internet edge `r4`. The branch (`h3`,
behind `r6`) reaches the head office through a Generic Routing Encapsulation (GRE) tunnel from `r4`
to `r6`, across an Internet Service Provider (ISP) router, `r5`.

Inside the head office, the routers run Open Shortest Path First (OSPF). Four tickets are waiting:

1. **Ticket 1, the network monitor:** "Both head office gateways report themselves as master. The
   switch logs the gateway's Media Access Control (MAC) address moving between two ports."
2. **Ticket 2, head office users:** "Since last week's change, everything to the server has an
   extra hop in traceroute."
3. **Ticket 3, the branch manager:** "Since the internet edge router was replaced, nobody at the
   head office can reach us, and we can't reach them."
4. **Ticket 4, the branch manager, later:** "The server's home page loads, but downloading a file
   from it just hangs."

You manage `r1`, `r2`, `r3`, `r4` and `r6`. `r5` belongs to the ISP: you can read it, but the ISP
won't change it for you. One fault may hide another, so you may not see a ticket clearly until an
earlier one is fixed.

| Node | Role | Addresses |
|---|---|---|
| `h1` | head office PC | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | gateway A, FRRouting (FRR) | eth1 `192.168.1.2/24`, eth2 `10.0.13.0/31` → r3 |
| `r2` | gateway B, FRR | eth1 `192.168.1.3/24`, eth2 `10.0.23.0/31` → r3 |
<!-- only: srl -->
| `r3` | core, Nokia SR Linux | e1-1 `10.0.13.1/31`, e1-2 `10.0.23.1/31`, e1-3 `10.0.34.0/31` → r4, e1-4 `192.168.2.1/24` |
<!-- /only -->
<!-- only: frr -->
| `r3` | core, FRR | eth1 `10.0.13.1/31`, eth2 `10.0.23.1/31`, eth3 `10.0.34.0/31` → r4, eth4 `192.168.2.1/24` |
<!-- /only -->
| `h2` | server | `192.168.2.10/24`, a small home page and the file `/big` (200 kB) on port 80 |
| `r4` | internet edge, FRR | eth1 `10.0.34.1/31`, eth2 `10.0.45.0/31` (public), gre1 `10.0.100.0/31` |
| `r5` | ISP, FRR (not yours) | eth1 `10.0.45.1/31`, eth2 `10.0.56.0/31` |
| `r6` | branch router, FRR | eth1 `10.0.56.1/31` (public), eth2 `192.168.3.1/24`, gre1 `10.0.100.1/31` |
| `h3` | branch PC | `192.168.3.10/24`, gateway `.1` |

The design: `r1` is the preferred gateway (VRRP priority 200, `r2` 100). `r1` keeps a backup route
to the server LAN across the LAN through `r2`, for when its own uplink fails. `r4` reaches the
branch's public address through the ISP, and the branch LAN through the tunnel.

## Concepts for this lab

### 1. A method for any ticket

Configuration is what someone asked for. Operational state is what the router is actually doing:
`show` output, the kernel's tables and packet captures. Trust the second. A reliable loop has five
steps:

1. **Reproduce it from the user's host.** Run the user's own test (`ping`, `traceroute`, `curl`).
   Note whether every packet fails, or only some sizes or one direction.
2. **Check the first hop.** Which default gateway does the host use, and which MAC address has it
   learned for it (`ip neigh`)? Check this before looking at any router further away.
3. **Go hop by hop through each router's tables.** A router keeps two tables. The **Routing
   Information Base (RIB)** holds every route it knows. The **Forwarding Information Base (FIB)**
   holds only the winners, the routes it forwards with. At each router, find the route that is
<!-- only: srl -->
   actually in use: marked `best` and `*` in FRR, and `Active: True` in SR Linux. A line in `show running-config` proves
<!-- /only -->
<!-- only: frr -->
   actually in use: marked `best` and `*` in FRR's `show ip route`. A line in `show running-config` proves
<!-- /only -->
   nothing on its own.
4. **Check both directions.** IP routers decide each packet on its own, hop by
   hop, with no memory of a connection. A working path out still fails if the replies are dropped
   or take a detour on the way back.
5. **Change one thing, then test again.** Make a guess a test can prove wrong. Apply one targeted
   change. Re-run the test from the user's host to see the symptom clear.

<details class="deeper"><summary>Going deeper: how strong is each piece of evidence?</summary>

Not all evidence is equal. From weakest to strongest:

1. **Configuration** says what someone asked for. It can be correct and still not be in effect: the router may have rejected part of it, or be waiting for something it depends on.
2. **Control-plane state** (`show` commands) says what the router has decided: which neighbors it has, which routes it chose. It's what the routing software believes.
3. **Forwarding state** (`ip route`, `ip neigh`, the FIB) says what the forwarding plane will actually do with the next packet. On FRR this is the Linux kernel, and it usually agrees with `show ip route`, but not always.
4. **Packets** (`tcpdump`, counters) show what really happened on the wire. A capture on the ingress and egress interfaces of one router settles any argument about that router.

Two habits make the method faster. **Split the path in half**: if a test from the middle of the path works, the fault is in the other half, so a long path takes a few tests rather than one per hop. **Write down each test and its result** before changing anything: when one fault hides another, the log shows which symptom belonged to which fault. And after a fix, rerun the original test from the user's host, not only the check that led you to the fault.

</details>

### 2. Two gateways, one address: VRRP

**The problem.** A PC knows one gateway address. It learns that gateway's MAC address with the
Address Resolution Protocol (ARP) and caches it. If that one router fails, the PC is stuck.

**The fix.** VRRP (Request for Comments (RFC) 9568) lets two or more routers on a LAN share one
virtual gateway address. They also share a virtual MAC address, built from the group number, the
Virtual Router ID (VRID): `00:00:5e:00:01:{VRID}` for IPv4 (RFC 9568 §7.3).

**How they agree.** One router is the **Master** (RFC 9568 now calls it the Active Router). It
answers ARP for the virtual address and forwards the PCs' traffic. It also sends an advertisement
at a regular interval:

| Advertisement field | Value |
|---|---|
| Destination | multicast `224.0.0.18` |
| IP protocol | `112` |
| Time to Live (TTL) | `255` |
| Priority | `1–254`, default `100` |

The other routers stay **Backup** while advertisements keep arriving from a Master with an equal
or higher priority. If they stop for the Master_Down_Interval (`3 × Master_Adver_Interval +
Skew_Time`), a Backup becomes Master. It then sends a gratuitous ARP, so the LAN switches move the
virtual MAC address to its port (RFC 9568 §6.4.2). RFC 9568 names the timers Active_Adver_Interval and
Active_Down_Interval; FRR and RFC 5798 say Master.

### 3. Which route wins: RIB, FIB and next hops

A router may know several routes to the same place: from its connected interfaces, from static
configuration and from routing protocols. It picks one winner for the FIB, in this order (RFC 1812
§5.2.4.3 describes the longest match; §5.2.4.4 suggests administrative preference as one vendor policy
for choosing between sources):

1. **Longest-Prefix Match (LPM).** The most specific route wins, whatever its source. A `/24`
   beats a `/16` for an address inside both.
2. **Administrative Distance (AD), or route preference.** This only breaks ties between different
   sources for the **exact same prefix and mask**. The lowest wins.
   - On FRR the defaults are connected `0`, static `1`, external Border Gateway Protocol (eBGP) `20`, OSPF `110`, Intermediate System to Intermediate System (IS-IS) `115` and internal BGP (iBGP) `200`.
<!-- only: srl -->
   - On SR Linux they are directly attached `0`, static `5`, OSPF internal `10`, OSPF external `150` and BGP `170`.
<!-- /only -->
3. **Protocol metric.** This breaks ties within one source. Routes with an equal cost are all
   installed together, as Equal-Cost Multi-Path (ECMP).

**A route needs a usable next hop.** Before a static or dynamic route can enter the FIB, the
router must be able to reach its next hop. FRR's static route daemon registers each configured next hop
with `zebra`, which tracks it (**Next-Hop Tracking (NHT)**, `show ip nht`). A route whose next hop
is unreachable is not installed, even though it is in `show running-config`.

### 4. Tunnels and packet size

**Two layers.** A Generic Routing Encapsulation (GRE) tunnel (RFC 2784) carries packets inside
other packets. The **overlay** is the inner packet, the user's own, which a route sends into the
`gre` interface. The **underlay** is the outer IPv4 packet (protocol `47`) that crosses the
transit network between the tunnel ends. Both layers need a route: one into the tunnel, and one to
the far end's public address.

**The cost.** Wrapping adds **24 bytes** to every packet: a 20-byte outer IPv4 header and a 4-byte
GRE header. So the largest inner packet the path can carry, its Maximum Transmission Unit (MTU),
shrinks.

**How a sender learns the size.** Under Path MTU Discovery (PMTUD) (RFC 1191), a sender sets the
Don't Fragment (DF) bit on its packets. A router whose next link can't fit a packet drops it. It
then sends back an Internet Control Message Protocol (ICMP) message, Type 3 Code 4
(*Fragmentation Needed*), that carries the smaller MTU. A Transmission Control Protocol (TCP)
sender then lowers its Maximum Segment Size (MSS) and sends smaller segments.

**When the feedback is lost.** If that ICMP message never reaches the sender, small packets still
work: the TCP handshake and short replies. Full-size data transfers stall. This is a **PMTUD black
hole** (RFC 2923).

## How to work a ticket

Start where the user is and follow the packet one router at a time. At each router, ask what it
believes, not what it was told:

```mermaid
flowchart TD
  A["Does traffic leave the user's PC<br/>to the right gateway?"] -->|no| A1["gateway (VRRP)"]
  A -->|yes| B["At each router: is there<br/>a route, and is it the one in use?"]
  B -->|no route| B1["configured but not in the table?<br/>check its next hop"]
  B -->|wrong one| B2["compare distances"]
  B -->|yes| C["Do small packets work<br/>but large ones don't?"]
  C -->|yes| C1["packet size on the path"]
```

| Question | Command | Where |
|---|---|---|
| Who is the gateway, and do the gateways agree? | `show vrrp`, `show vrrp summary` | `r1`, `r2` |
| Which MAC answers for the gateway? | `ip neigh` | `h1` |
<!-- only: srl -->
| Which route is used, and which are only known? | `show ip route <prefix>` | FRR routers |
| | `show network-instance default route-table ipv4-unicast prefix <prefix>` | `r3` |
| Is what I configured actually in the table? | `show running-config` against `show ip route` | FRR routers |
| Can the router reach each static route's next hop? | `show ip nht` | FRR routers |
<!-- /only -->
<!-- only: frr -->
| Which route is used, and which are only known? | `show ip route <prefix>` | any router |
| Is what I configured actually in the table? | `show running-config` against `show ip route` | any router |
| Can the router reach each static route's next hop? | `show ip nht` | any router |
<!-- /only -->
| Where does the path stop? | `traceroute -n -q1 -w1 <address>` | any host |
| What's the biggest packet that gets through? | `ping -c2 -W1 -M do -s <size> <address>` | any host |
<!-- only: srl -->
| What size is each link and tunnel? | `ip link show` | FRR routers, in their Linux shell |
<!-- /only -->
<!-- only: frr -->
| What size is each link and tunnel? | `ip link show` | any router, in its Linux shell |
<!-- /only -->

### What healthy output looks like

You can only spot a bad answer if you know a good one. Here is a healthy VRRP pair on another LAN,
group 7:

```text
gw-a# show vrrp summary
 Interface   VRID   Priority   IPv4   IPv6   State (v4)   State (v6)
 eth1        7      150        1      0      Master       ...
gw-b# show vrrp summary
 eth1        7      100        1      0      Backup       ...
```

A route that is known but not used has no `best` and no `*`. FRR lists every source for a prefix,
and the lowest distance wins:

```text
Routing entry for 172.16.5.0/24
  Known via "ospf", distance 110, metric 20, best
  * 10.9.9.1, via eth2, weight 1
Routing entry for 172.16.5.0/24
  Known via "static", distance 200, metric 0
    10.9.8.1, via eth1, weight 1
```

And a healthy next-hop check, where every static route's next hop is reachable:

```text
r9# show ip nht
10.9.8.1
 resolved via connected, prefix 10.9.8.0/31
```

| You see | It means |
|---|---|
| `show ip route` has no entry at all for a prefix | nothing offers a route to it: check the routing protocol's neighbors and what they advertise |
| `unresolved` in `show ip nht` | no route to that next hop |
| an OSPF neighbor stuck in `ExStart` or `Exchange` | the two ends' interface MTUs differ: a router rejects a Database Description packet whose advertised MTU is larger than it can accept (RFC 2328 §10.6) |
| `ping -s 500` works, `ping -M do -s 1400` gets no answer and no error | a large packet is dropped somewhere, and nobody says so |
| traceroute repeats the same two addresses until it gives up | a routing loop: each of two routers sends the prefix to the other; check each one's route for it |
| both gateways `Master` for one group | each is missing the other's adverts: check what each one sends and receives |
| a backup route marked `best` while the main route is listed | compare the distance of every source for that prefix |
| a gateway stuck in `Initialize` | its interface is down, or VRRP is shut down on it: a router leaves `Initialize` only on a startup event (RFC 9568 §6.4.1) |
| a route in `show running-config` that `show ip route` doesn't list | its next hop is unreachable, so it was never installed |

Change one thing at a time, then test again from the user's PC.

## Part 1 — Ticket 1: two masters

```mermaid
flowchart TD
  H["h1"] --> S["sw1"]
  S --> A["r1: priority 200"]
  S --> B["r2: priority 100"]
```

```show
title: A healthy VRRP pair, one master and one backup
text: "Simulated. What group 1 looks like as designed: r1 advertises, r2 listens, and only the master answers for the gateway. Compare it with what both gateways report."
tables:
  "show vrrp summary":
    columns: [router, VRID, priority, state]
    rows:
      - [r1, 1, 200, "—"]
      - [r2, 1, 100, "—"]
simulate:
  - caption: "r1, the master, sends a VRRP advertisement every second to the VRRP multicast group 224.0.0.18. The switch floods it to every port, so r2 receives it."
    send:
      - path: [r1, sw1, r2]
        label: VRRP advert
        color: "#1c7ed6"
        pdu: {proto: VRRP Advertisement, Source address: 192.168.1.2, Destination: 224.0.0.18, TTL: 255, Protocol: 112, VRID: 1, Priority: 200, Address: 192.168.1.1}
        tag: [VRID, Priority]
    ports: {r1:eth1: {text: Master, tone: ok}}
    tables: {"show vrrp summary": {set: [[r1, 1, 200, Master]]}}
  - caption: "r2 accepts the advertisement: the same group, and a priority (200) above its own (100). So r2 stays Backup and sends no advertisements of its own while they keep arriving."
    ports: {r2:eth1: {text: Backup, tone: info}}
    tables: {"show vrrp summary": {set: [[r2, 1, 100, Backup]]}}
  - caption: "h1 asks who has its gateway, 192.168.1.1. The Address Resolution Protocol (ARP) request reaches both routers, but only the master answers, with the virtual MAC address."
    send:
      - {path: [h1, sw1, r1], label: "ARP who-has .1", color: "#1c7ed6", pdu: {proto: ARP Request, Sender IP: 192.168.1.10, Target IP: 192.168.1.1}}
      - {path: [h1, sw1, r2], label: "ARP who-has .1", color: "#1c7ed6"}
      - {path: [r1, sw1, h1], label: "ARP is-at virtual MAC", color: "#c2255c", at: 1.6, pdu: {proto: ARP Reply, Sender MAC: "00:00:5e:00:01:01", Sender IP: 192.168.1.1, Target IP: 192.168.1.10}}
```

```on:r1
show vrrp
```

```on:r2
show vrrp
```

```bash on:h1
ip neigh show 192.168.1.1
```

**Predict:** two routers in one VRRP group each send an advert every second. If both are master,
are their adverts reaching each other? If they are, why would a router ignore them?

**Task 1.** Make the head office have exactly one master gateway, as designed.

## Part 2 — Ticket 2: the extra hop

```mermaid
flowchart TD
  H["h1"] --> G["gateway 192.168.1.1"] --> C["r3 core"] --> S["h2 server"]
```

```show
title: How traceroute finds each hop, on the designed path
text: "Simulated. The design's path from h1 to the server: the gateway r1, then the core r3. Run the traceroute below and compare its hops with this one."
tables:
  "traceroute to 192.168.2.10":
    columns: [hop, answered by]
    rows: []
simulate:
  - caption: "traceroute sends its first probe with a Time to Live (TTL) of 1. The gateway, r1, decrements it to 0, drops the probe and answers with ICMP Time Exceeded: that is hop 1."
    send:
      - {path: [h1, sw1, r1], label: "probe TTL 1", color: "#e8590c", pdu: {proto: UDP probe, Source address: 192.168.1.10, Destination: 192.168.2.10, TTL: 1}}
      - {path: [r1, sw1, h1], label: "Time Exceeded", color: "#c2255c", at: 1.6, pdu: {proto: ICMP Time Exceeded, Type: 11, Code: 0}}
    tables: {"traceroute to 192.168.2.10": {set: [[1, "r1, gateway A"]]}}
  - caption: "The next probe carries TTL 2. r1 forwards it by the route it selected for 192.168.2.0/24; in the design that is its own uplink, so the core r3 is where TTL runs out: hop 2. r3's Time Exceeded goes back to h1 by r3's own route to the office LAN."
    send:
      - {path: [h1, sw1, r1, r3], label: "probe TTL 2", color: "#e8590c", pdu: {proto: UDP probe, Source address: 192.168.1.10, Destination: 192.168.2.10, TTL: 2}}
    tables: {"traceroute to 192.168.2.10": {set: [[2, "r3, core"]]}}
  - caption: "TTL 3 reaches the server. h2 has nothing listening on the probe's port, so it sends ICMP Port Unreachable back towards h1, and traceroute stops: three hops."
    send:
      - {path: [h1, sw1, r1, r3, h2], label: "probe TTL 3", color: "#e8590c"}
      - {path: [h2, r3], label: "Port Unreachable", color: "#c2255c", at: 2.8, pdu: {proto: ICMP Dest Unreachable, Type: 3, Code: 3}}
    tables: {"traceroute to 192.168.2.10": {set: [[3, "h2, server"]]}}
  - caption: "When a hop differs from the design, go to the router just before it and ask which route it used: show ip route lists every route it knows for the prefix, and only the entry marked best and * forwards."
```

<!-- only: srl -->
```show
title: A healthy traceroute, line by line
text: "What the designed path prints, from a run with all four tickets fixed. Compare your own traceroute with it, line by line."
simplifies: "One traceroute from h1; the hop times are left out."
scene: {type: terminal, host: "h1", prompt: "#", from: "routing-troubleshooting, all tasks solved, traceroute on h1 (pyite/host)"}
simulate:
  - caption: "The header: traceroute sends probes to 192.168.2.10, at most 30 hops, 60-byte packets. -q1 sends one probe per hop and -w1 waits 1 s for each answer."
    run:
      cmd: traceroute -n -q1 -w1 192.168.2.10
      out: "traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets"
      hl: {"30 hops max": info}
  - caption: "Hop 1 is the first router the probe meets: the head office gateway answers from its LAN address, 192.168.1.2. If this line names another router, start at the gateway."
    run:
      out: " 1  192.168.1.2"
      hl: {"192.168.1.2": ok}
  - caption: "Hop 2 is the router the gateway handed the probe to: the core, answering from 10.0.13.1. If hop 2 is a head office address instead, ask the gateway which route it used."
    run:
      out: " 2  10.0.13.1"
      hl: {"10.0.13.1": ok}
  - caption: "Hop 3 is the server itself, and the trace stops: three hops in all. In the run, the very first traceroute after the lab started showed * for hops 3 to 8 and the server at hop 9, while h2 had no entry for its gateway yet; the next one was clean, as here."
    run:
      out: " 3  192.168.2.10"
      hl: {"192.168.2.10": ok}
```

<!-- /only -->
```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

```on:r1
show ip route 192.168.2.0/24
```

**Predict:** hop 2 of the traceroute is a head office address. Which router is that, and why would
`r1` hand the packet to it instead of to the core?

**Task 2.** Make `r1` send traffic for the server straight to `r3`, while keeping its backup route
for when the uplink fails.

## Part 3 — Ticket 3: no way to the branch

```mermaid
flowchart TD
  H["h1"] --> C["r3"] --> E["r4"]
  E -->|"gre1, inside"| B["r6"]
  E -->|"eth2, outside"| I["r5 (ISP)"] --> B
  B --> P["h3"]
```

```show
title: A packet to the branch rides in two layers
text: "Simulated. How h1's packet crosses a working GRE tunnel: an inner packet for the branch inside an outer packet between the tunnel ends. Compare each step with what the lab's routers show."
simulate:
  - caption: "h1 sends a ping to h3. Inside the head office it is an ordinary packet: the gateway and the core route it to the internet edge, r4."
    send:
      - path: [h1, sw1, r1, r3, r4]
        label: ICMP echo → h3
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source address: 192.168.1.10, Destination: 192.168.3.10}
  - caption: "r4 routes the branch LAN into the tunnel, gre1. It wraps the packet in a GRE header and an outer IPv4 header and sends it across the ISP. r5 only ever sees the outer addresses."
    send:
      - path: [r4, r5, r6]
        label: GRE · outer packet
        color: "#e8590c"
        pdu: {proto: GRE over IPv4, Source address: 10.0.45.0, Destination: 10.0.56.1, Protocol: 47, TTL: 64, Inner source: 192.168.1.10, Inner dest: 192.168.3.10}
        tag: [Source address, Destination, Protocol]
  - caption: "r6 is the far tunnel end: it removes the outer headers and routes the inner packet onto the branch LAN."
    send:
      - {path: [r6, h3], label: ICMP echo → h3, color: "#e8590c"}
  - caption: "The reply makes the same trip the other way: r6 wraps it towards 10.0.45.0, r4 unwraps it and routes it back into the head office."
    send:
      - {path: [h3, r6], label: ICMP echo reply, color: "#c2255c"}
      - {path: [r6, r5, r4], label: GRE · outer packet, color: "#c2255c", at: 0.9, pdu: {proto: GRE over IPv4, Source address: 10.0.56.1, Destination: 10.0.45.0, Protocol: 47, TTL: 64, Inner source: 192.168.3.10, Inner dest: 192.168.1.10}}
      - {path: [r4, r3], label: ICMP echo reply, color: "#c2255c", at: 2.4}
```

```bash on:h1
traceroute -n -q1 -w1 -m8 192.168.3.10
```

```on:r4
show ip route 192.168.3.0/24
show running-config
```

**Predict:** the traceroute stops at `r4`, and `r4` has a route to the branch LAN through the
tunnel. What does the tunnel itself need, outside the tunnel, to carry anything?

**Task 3.** Make `h1` reach `h3`.

## Part 4 — Ticket 4: small works, large hangs

```mermaid
flowchart TD
  S["h2 server"] --> C["r3"] --> E["r4: into the tunnel"] --> I["r5 (ISP)"] --> B["r6: out of the tunnel"] --> P["h3"]
```

```show
title: Path MTU Discovery when it works
text: "Step through how a sender learns that its packets are too big for a link further on. Then measure each direction of the lab's path with ping -M do."
simplifies: "A sender, two routers and a receiver, with one link smaller than the rest; one TCP flow, without its window or retransmission timers."
stage:
  nodes:
    sender: {at: [40, 120], kind: host}
    ra: [280, 120]
    rb: [520, 120]
    receiver: {at: [760, 120], kind: host}
  links:
    - sender-ra
    - {ra-rb: smaller MTU}
    - rb-receiver
tables:
  "sender: what it knows":
    columns: [destination, path MTU]
    rows:
      - [receiver, its own link's MTU]
simulate:
  - caption: "The TCP handshake uses small packets, so it fits every link: the connection opens, and a small page would load too."
    send:
      - {path: [sender, ra, rb, receiver], label: SYN, color: "#e8590c"}
      - {path: [receiver, rb, ra, sender], label: SYN-ACK, color: "#c2255c", at: 2.4}
  - caption: "Now a full-size segment, with Don't Fragment (DF) set as TCP does under Path MTU Discovery (PMTUD). ra can't fit it into the smaller link and may not fragment it, so it drops it."
    send:
      - path: [sender, ra, rb]
        label: full-size segment
        color: "#e8590c"
        drop: too big, DF set
        pdu: {proto: IPv4 · TCP data, DF: set, Total length: full size for sender's link}
  - caption: "ra tells the sender why: ICMP Destination Unreachable, Fragmentation Needed, carrying the MTU of the link that was too small."
    send:
      - path: [ra, sender]
        label: Fragmentation Needed
        color: "#c92a2a"
        pdu: {proto: ICMP Dest Unreachable, Type: 3, Code: 4 (frag needed), Next-hop MTU: "m (the ra–rb link's MTU)"}
    tables: {"sender: what it knows": {set: [[receiver, m]]}}
  - caption: "The sender lowers its path MTU for that destination and resends in smaller segments, which fit every link. The download continues."
    send:
      - {path: [sender, ra, rb, receiver], label: segment ≤ m, color: "#e8590c"}
      - {path: [receiver, rb, ra, sender], label: ACK, color: "#c2255c", at: 2.4}
  - caption: "Everything rests on step 3. If that message is never sent, or never reaches the sender, the sender keeps resending the big segment: small packets work and large ones vanish without an error (RFC 2923). So ask, for each direction: which router should send it, and does it arrive?"
```

Run **h3: small page from the server** and **h3: 200 kB download from the server** in the
**Tests** panel. Then find the largest packet that gets through, in each direction:

```bash on:h3
ping -c2 -W1 -M do -s 1300 192.168.2.10
ping -c2 -W1 -M do -s 1400 192.168.2.10
```

```bash on:h2
ping -c2 -W1 -M do -s 1300 192.168.3.10
ping -c2 -W1 -M do -s 1400 192.168.3.10
```

```bash on:r4
ip link show gre1
```

```bash on:r6
ip link show gre1
```

**Predict:** a download sends full-size packets from `h2` towards `h3`. Which router should tell
`h2` "that's too big", and does `h2` ever hear it?

**Task 4.** Make the branch able to download the whole file, using only the routers you manage.

**Close the tickets:** for each one, write a sentence for the user and a sentence for the team:
what was wrong, on which router, and what check would have caught it before a user did.

## Implementation notes

<!-- only: srl -->
- `r1`, `r2`, `r4`, `r5` and `r6` are FRR: `configure terminal` … `end`. Their Linux shell (`bash
  on:` blocks, or `labctl exec --shell`) has `ip`, `ping` and `tcpdump`. `r3` is SR Linux:
  `enter candidate`, your changes, `commit now`.
<!-- /only -->
<!-- only: frr -->
- Every router is FRR: `configure terminal` … `end`. Their Linux shell (`bash on:` blocks, or
  `labctl exec --shell`) has `ip`, `ping` and `tcpdump`.
<!-- /only -->
- FRR's VRRP needs a macvlan interface per group (`vrrp4-1`), made when the lab starts, as in
  `routing-vrrp`.
<!-- only: srl -->
- On the FRR routers, the management network's default route is removed at boot, so a route can
<!-- /only -->
<!-- only: frr -->
- On every router, the management network's default route is removed at boot, so a route can
<!-- /only -->
  only use the lab's own links.
- After a size change, a host may remember the old path size for a few minutes. If a test still
  fails after your fix, try again; `ip route flush cache` on the host clears its memory.

## Summary

- Configuration is what someone asked for. Operational state is what the router is actually doing, and that is the one to trust.
- The method has five steps: reproduce the problem from the user's host, check the first hop, go hop by hop through each router's tables, check both directions, then change one thing and test again.
- Evidence has an order of strength. Configuration is the weakest, then control-plane state, then forwarding state, and packets on the wire are the strongest.
- A test from the middle of the path tells you which half holds the fault, so a long path takes a few tests rather than one per hop.
- A router keeps two tables. The RIB holds every route it knows, and the FIB holds only the ones it forwards with.
- IP routers decide each packet on its own, with no memory of a connection, so the way out and the way back are separate questions.
- You worked four tickets from the user's symptom to the router behind it, and confirmed each fix from the user's point of view.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Operational state | what the router is actually doing, seen in show output, the kernel's tables and packet captures | 1. A method for any ticket |
| Control-plane state | what the routing software has decided: its neighbors and the routes it chose | 1. A method for any ticket |
| Forwarding state | what the forwarding plane will do with the next packet | 1. A method for any ticket |
| Routing Information Base (RIB) | the table of every route the router knows | 1. A method for any ticket |
| Forwarding Information Base (FIB) | the table of only the winning routes, the ones the router forwards with | 1. A method for any ticket |
| Longest-Prefix Match (LPM) | the rule that the most specific route wins, whatever its source | 3. Which route wins: RIB, FIB and next hops |
| Equal-Cost Multi-Path (ECMP) | installing routes with an equal cost together | 3. Which route wins: RIB, FIB and next hops |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check routing-troubleshooting
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check routing-troubleshooting-frr
```
<!-- /only -->

## Further consideration

1. Ticket 1 had no user complaint. Which alarm would catch two masters, and which would catch a
   gateway that is master but can't reach the core?
2. Ticket 3 came from a router replacement. Write the three checks you'd run on a replaced edge
   router before you hand it back to the users.
3. In Ticket 4 you fixed the size on your own router. What else could have fixed it, on the hosts
   or on the traffic itself, and which would you pick for a branch with a hundred PCs?
4. Which of these four faults would a monitoring system that only pings every router have caught?

## Reference

- [FreeBSD traceroute(8) manual](https://man.freebsd.org/cgi/man.cgi?query=traceroute&sektion=8), Authors: implemented by Van Jacobson from a suggestion by Steve Deering (Introduction)
- [RFC 9568](https://www.rfc-editor.org/rfc/rfc9568.html): VRRPv3, advertisements, Active Router election, the virtual MAC address (§7.3), the timers (§6.1, named Active_Adver_Interval and Active_Down_Interval there) and the Initialize state (§6.4.1)
- [RFC 1812 §5.2.4.3–5.2.4.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4.3): longest match and pruning (§5.2.4.3); administrative preference between sources (§5.2.4.4)
- [FRR: static routes](https://docs.frrouting.org/en/latest/static.html): static routes, administrative distance, and next hops
- [FRR: zebra](https://docs.frrouting.org/en/latest/zebra.html): `show ip nht` and next-hop tracking
- [RFC 2784](https://www.rfc-editor.org/rfc/rfc2784.html): Generic Routing Encapsulation (GRE)
- [RFC 2328 §10.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): a Database Description packet is rejected if its Interface MTU exceeds what the receiver can accept (the checklist table)
- [RFC 1191 §§3–4](https://www.rfc-editor.org/rfc/rfc1191.html#section-3): Path MTU Discovery, the DF bit and "fragmentation needed" and its next-hop MTU field
- [RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html#section-2.1): PMTUD black-hole detection when "fragmentation needed" never arrives
<!-- only: srl -->
- [SR Linux 25.7: network instances, route preferences](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html): default preferences (direct 0, static 5, OSPF internal 10, OSPF external 150, BGP 170)
<!-- /only -->
- [FRR: zebra, administrative distance](https://docs.frrouting.org/en/latest/zebra.html#administrative-distance): default distances (connected 0, static 1, eBGP 20, OSPF 110, IS-IS 115, iBGP 200)
