# IP forwarding, ARP/ND and static routes

## Introduction

**What a static route is.** A router forwards each packet by looking up its destination in a routing table and handing the packet to the next hop. The simplest way to fill that table is by hand. A **static route** says: for this destination prefix, this is the next hop. The router requirements put it in one line: static routing "provides a means of explicitly defining the next hop" for a destination (Request for Comments (RFC) 1812 §7.4). Nothing is learned, and nothing is checked: the route stays until you remove it.

**Where it came from.** The module's first lesson, `routing-primer`, told how routing began: the 1974 gateway design in which each gateway picks only the next hop, and the 1995 router requirements that wrote it down. The reading `routing-reading-forwarding-and-liveness` told why today's lookup takes the longest matching prefix: Classless Inter-Domain Routing (CIDR), in 1993, when class B addresses were running out and routing tables were growing faster than anyone could manage (RFC 1519 §1).

**Where it's used today.** The static route you meet most often is a host's default route, typed in by hand or handed out by the Dynamic Host Configuration Protocol (DHCP). In 1998 the first Virtual Router Redundancy Protocol (VRRP) standard already called the statically configured default route "quite popular", supported by virtually every Internet Protocol (IP) implementation (RFC 2338 §1). The same lookup also splits traffic over equal paths: in the large data-center fabrics of RFC 7938, Equal-Cost Multi-Path (ECMP) is "the fundamental load-sharing mechanism" (§6.1), the rule Part 5 builds by hand.

**Where this lab fits.** This is the module's first hands-on lab. You build reachability across a four-router diamond one static route at a time, and watch each rule from the readings on a real router: a new frame on every link, longest match, recursive next hops, a floating backup and ECMP. The next lab, `routing-bfd`, asks the question a static route can't answer by itself: how does the router notice that its next hop has died?

## Before you start

This lab assumes the IPv4 addressing lab:

<!-- only: srl -->
- `basics-ipv4-addressing`: how a subnet and its mask are written, what a default gateway does, and how Address Resolution Protocol (ARP) works on a Local Area Network (LAN).
<!-- /only -->
<!-- only: frr -->
- `basics-ipv4-addressing-frr`: how a subnet and its mask are written, what a default gateway does, and how Address Resolution Protocol (ARP) works on a Local Area Network (LAN).
<!-- /only -->

## Scenario

<!-- only: srl -->
Two hosts sit across a four-router diamond: **h1** on the west LAN (`192.168.1.0/24` and `2001:db8:1::/64`) and **h2** on the east LAN (`192.168.2.0/24`). **r1** runs Nokia SR Linux at the west edge; **r2** (north transit), **r3** (south transit), and **r4** (east edge) run FRRouting (FRR).
<!-- /only -->
<!-- only: frr -->
Two hosts sit across a four-router diamond: **h1** on the west LAN (`192.168.1.0/24` and `2001:db8:1::/64`) and **h2** on the east LAN (`192.168.2.0/24`). All four routers run FRRouting (FRR): **r1** at the west edge, **r2** (north transit), **r3** (south transit), and **r4** at the east edge.
<!-- /only -->

All interfaces, `/31` transit links, loopbacks, and host default gateways are already up. Transit routers **r2** and **r3** already have static routes toward both LANs and loopbacks, so directly connected neighbors can ping each other.

However, **r1** and **r4** have no static routes yet, so `h1` cannot reach `h2` (`192.168.2.10`) or `r4`'s service prefix (`10.44.0.0/24`). You will build that reachability one step at a time. On the way you'll watch how a router forwards a packet, finds the next hop's address, chooses between routes, resolves a route through another route, fails over, and shares load across two paths.

| Node | Platform | Role | Loopback | Interfaces |
|------|----------|------|----------|------------|
| h1 | Alpine host | West client | — | `eth1` `192.168.1.10/24`, `2001:db8:1::10/64` → r1 |
<!-- only: srl -->
| r1 | SR Linux | West edge | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3, `e1-3` `192.168.1.1/24` & `2001:db8:1::1/64` → h1 |
<!-- /only -->
<!-- only: frr -->
| r1 | FRR | West edge | `10.255.0.1/32` (`lo`) | `eth1` `10.0.1.0/31` → r2, `eth2` `10.0.2.0/31` → r3, `eth3` `192.168.1.1/24` & `2001:db8:1::1/64` → h1 |
<!-- /only -->
| r2 | FRR | North transit | `10.255.0.2/32` (`lo`) | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| r3 | FRR | South transit | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.0/31` → r4 |
| r4 | FRR | East edge | `10.255.0.4/32`, `10.44.0.1/24` (`lo`) | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3, `eth3` `192.168.2.1/24` → h2 |
| h2 | Alpine host | East server | — | `eth1` `192.168.2.10/24` → r4 |

<!-- only: srl -->
Connect with `labctl connect routing-static r1`, or click any node in the topology.
<!-- /only -->
<!-- only: frr -->
Connect with `labctl connect routing-static-frr r1`, or click any node in the topology.
<!-- /only -->

## Concepts for this lab

The background reading `routing-reading-forwarding-and-liveness` goes further into forwarding pipelines, route lookup and Bidirectional Forwarding Detection (BFD). You don't need it first: everything this lab uses is taught here and in the Parts.

### One packet, a new frame on every link

A packet from `h1` to `h2` keeps the same source and destination Internet Protocol (IP) addresses the whole way. The Ethernet frame around it does not. Each router throws the old frame away and builds a new one for the next link (RFC 791 §3.1, RFC 1812 §5.2).

Think of a letter mailed across a country. The address on the envelope never changes. Each local delivery van only cares about reaching the next sorting depot.

At every hop, the router runs the same steps:

1. Strip the incoming Ethernet header and check the IPv4 header checksum.
2. Lower the **Time to Live (TTL)** by 1, so a routing loop can't spin a packet forever. If TTL reaches `0`, the router drops the packet and sends back an Internet Control Message Protocol (ICMP) Time Exceeded message (Type 11, Code 0, RFC 792).
3. Update the header checksum, because changing TTL changed the header. Routers do this incrementally, without re-reading every byte (RFC 1624).
4. Look up the destination IP in the forwarding table. That gives the exit interface and the next-hop IP.
5. Find the next hop's Media Access Control (MAC) address, write a fresh Ethernet header and send the frame.

Part 1 follows one real ping through these steps. The figure shows the two IPv4 header fields a router changes.

```figure
type: header
title: IPv4 header, the fields a router reads and changes
note: "Layout from RFC 791 §3.1."
fields:
  - {name: Version, bits: 4, value: 4, about: "IP version number"}
  - {name: IHL, bits: 4, about: "Internet Header Length: header size in 32-bit words (5 = 20 bytes)"}
  - {name: DSCP, bits: 6, about: "Differentiated Services Code Point: the packet's traffic class"}
  - {name: ECN, bits: 2, about: "Explicit Congestion Notification: lets routers signal congestion without dropping"}
  - {name: Total Length, short: Total Len, bits: 16, about: "Size of the whole packet in bytes, header included"}
  - {name: Identification, short: ID, bits: 16, about: "Same value on every fragment of one packet"}
  - {name: Reserved, short: Rsv, bits: 1, about: "Must be 0"}
  - {name: DF, bits: 1, about: "Don't Fragment: routers must not fragment this packet"}
  - {name: MF, bits: 1, about: "More Fragments: more fragments of this packet follow"}
  - {name: Fragment Offset, short: Frag Offset, bits: 13, about: "Where this fragment starts in the original packet, in 8-byte units"}
  - {name: Time to Live, short: TTL, bits: 8, highlight: true, about: "Each router subtracts 1; at 0 the packet is dropped"}
  - {name: Protocol, bits: 8, about: "What follows the header (1 ICMP, 6 TCP, 17 UDP)"}
  - {name: Header Checksum, short: Checksum, bits: 16, highlight: true, about: "Detects corruption of the header; each router recomputes it after changing TTL"}
  - {name: Source Address, short: Source IP, bits: 32, about: "Sender's IPv4 address"}
  - {name: Destination Address, short: Dest IP, bits: 32, about: "Receiver's IPv4 address; the field routers look up"}
  - {name: Options, bits: var, about: "Rarely used extras, padded to a 32-bit boundary (only when IHL is above 5)"}
```

### Finding the next hop's MAC address: ARP and ND

Step 5 needs a MAC address, and IPv4 and IPv6 ask for it in different ways.

- **IPv4 uses ARP** (RFC 826, EtherType `0x0806`). The sender broadcasts "who has this IP?" to `ff:ff:ff:ff:ff:ff`, which every host on the LAN has to read. The owner of the address sends back a unicast ARP Reply.
- **IPv6 uses Neighbor Discovery (ND)** (RFC 4861). It rides inside IPv6 as two ICMPv6 messages: Neighbor Solicitation (Type 135) and Neighbor Advertisement (Type 136). The question isn't broadcast. It goes to the target's **solicited-node multicast** address, built from the last 24 bits of the target's IPv6 address. Hosts that have not joined that group do not receive it. The exact address format is in the Part 1 fold.

In Part 1 you capture both on the same link and see the broadcast and the multicast side by side.

<details class="deeper"><summary>Going deeper: the ARP packet and the neighbor cache</summary>

An ARP message is 28 bytes inside an Ethernet frame of EtherType `0x0806` (RFC 826). It is the same
layout for the request and the reply; only the operation code and which fields are filled in change.

| Field | Size | Request from h1 | Reply from the gateway |
|---|---|---|---|
| Hardware type | 2 bytes | `1` (Ethernet) | `1` |
| Protocol type | 2 bytes | `0x0800` (IPv4) | `0x0800` |
| Hardware / protocol address length | 1 + 1 byte | `6`, `4` | `6`, `4` |
| Operation | 2 bytes | `1` (request) | `2` (reply) |
| Sender MAC, sender IP | 6 + 4 bytes | h1's MAC, `192.168.1.10` | gateway MAC, `192.168.1.1` |
| Target MAC, target IP | 6 + 4 bytes | `00:00:00:00:00:00`, `192.168.1.1` | h1's MAC, `192.168.1.10` |

The receiver of a request also learns the *sender's* mapping from it, so the gateway doesn't need
to ARP back for h1. A **gratuitous ARP** is a request or reply about the sender's own address,
broadcast unasked: it announces a new MAC after a failover (the Virtual Router Redundancy Protocol, VRRP, uses it).

Answers go into the **neighbor cache**. The Linux kernel, which forwards for every FRR router and
host in this lab, runs one state machine for ARP and IPv6 ND alike (the RFC 4861 §7.3.2 Neighbor
Unreachability Detection states):

| State | Meaning | Leaves when |
|---|---|---|
| `INCOMPLETE` | A request is out, no answer yet; packets wait in a short queue | Answer arrives (→ `REACHABLE`) or 3 tries fail (→ `FAILED`) |
| `REACHABLE` | Confirmed recently, used without checking | Reachable time passes, 30 s randomized to 15–45 s (→ `STALE`) |
| `STALE` | Still used, but not confirmed lately | A packet is sent to it (→ `DELAY`) |
| `DELAY` | Waiting 5 s for a hint from above, such as a Transmission Control Protocol (TCP) acknowledgment | Confirmed (→ `REACHABLE`) or not (→ `PROBE`) |
| `PROBE` | Sending unicast requests straight to the cached MAC | Answer (→ `REACHABLE`) or 3 misses (→ `FAILED`) |

`ip neigh show` prints these states. The neighbor cache never removes a route: a dead next hop
shows `FAILED` here while the route that points at it stays in the Forwarding Information Base (FIB), which is one reason static
routes need BFD.

</details>

### Two tables: the RIB decides, the FIB forwards

A router keeps routes in two tables, one for choosing and one for forwarding.

- The **Routing Information Base (RIB)** is the control plane's database. It holds every candidate route, from connected links, static configuration and dynamic protocols. It also keeps routes that lost (backups), each route's administrative score, and recursive next hops that don't resolve yet.
- The **Forwarding Information Base (FIB)** is the data plane's table. It is built from only the winning, fully resolved RIB entries. Each packet then needs one lookup, with no route selection.

### Picking a route: three rules, in order

Often more than one route covers a destination. The router then applies three rules, always in this order:

1. **Longest-Prefix Match (LPM).** The most specific prefix wins, meaning the one with the most matching bits: `/32` beats `/24` beats `/0`. This rule *always* comes first, whatever the protocol or score (Part 2).
<!-- only: srl -->
2. **Administrative Distance (AD), or route preference.** This breaks ties only between sources for the **exact same prefix and mask**. Lowest wins. On FRR, connected `0` beats static `1` beats Open Shortest Path First (OSPF) `110`. On SR Linux, local `0` beats static `5` beats OSPF `10`. A static route given a worse distance than the primary is a **floating static**. It waits in the RIB and enters the FIB only if the primary disappears (Part 4).
<!-- /only -->
<!-- only: frr -->
2. **Administrative Distance (AD), or route preference.** This breaks ties only between sources for the **exact same prefix and mask**. Lowest wins. On FRR, connected `0` beats static `1` beats Open Shortest Path First (OSPF) `110`. The numbers are local to each vendor: Nokia SR Linux and Juniper Junos call it *preference* and give static `5` and OSPF `10`. A static route given a worse distance than the primary is a **floating static**. It waits in the RIB and enters the FIB only if the primary disappears (Part 4).
<!-- /only -->
3. **Metric, then Equal-Cost Multi-Path (ECMP).** This breaks ties within one source. If two routes share prefix, distance and metric, the router installs both next hops in the FIB. It splits traffic **per flow** (RFC 2991 §4): it hashes each packet's flow fields, so every packet of one flow takes the same link. Sending packets alternately instead can reorder Transmission Control Protocol (TCP) segments (Part 5).

<details class="deeper"><summary>Going deeper: where the three rules come from</summary>

RFC 1812 §5.2.4.3 lists the same pruning rules: longest match, then best metric within one protocol, then "vendor policy". Administrative distance is the vendor policy its §5.2.4.4 suggests. That's why the numbers differ: each vendor picks its own.

</details>

**Worked example.** A router holds three routes that cover `198.51.100.42`:

| Route | Source | AD |
|---|---|---|
| `198.51.100.0/24` | static | `1` |
| `198.51.100.0/26` | OSPF | `110` |
| `198.51.100.0/26` | floating static | `50` |

First, LPM drops the `/24`. The `/26` routes match 26 bits and the `/24` only 24, so its AD of `1` doesn't help it. Then AD decides between the two `/26` routes: `50` beats `110`. The router installs the floating static `/26` in the FIB.

### Routes that point at other routes

A static route can name a next hop that isn't on any of the router's links, such as a remote router's loopback, `10.255.0.4`. The router can't ARP for that address. Instead, the RIB looks the next hop up in its own table, finds the real exit, and stores the flattened result in the FIB. This is **recursive resolution**. It happens once, in the control plane, never for each packet. Part 3 builds one and shows why it pays off.

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
<!-- only: srl -->
| `Active: True` / `False` (SR Linux) | Whether this RIB entry won selection and is installed in the FIB |
| `Pref` / `Metric` (SR Linux) | Route preference (default `5` for static) and protocol metric (Nokia's examples use `1`) |
| `Next-hop (Type)` (SR Linux) | Resolved next hop; `indirect/local` resolves on a connected link, `indirect/static` resolves recursively via another static route |
| `distance 1, metric 0, best` (FRR) | Administrative distance, metric, and `best` indicating the winning RIB candidate |
| `* 10.0.3.0, via eth1` (FRR) | Leading `*` marks a next hop programmed into the Linux kernel FIB |
<!-- /only -->
<!-- only: frr -->
| `Known via "static"` (`show ip route`) | Which source supplied this RIB candidate (`static`, `connected`, `ospf`, …) |
| `distance 1, metric 0, best` (`show ip route`) | Administrative distance, metric, and `best` marking the winning RIB candidate; a backup shows its distance with no `best` |
| `* 10.0.1.1, via eth1, weight 1` (`show ip route`) | Leading `*` marks a next hop programmed into the Linux kernel FIB; two `*` lines are ECMP |
| `10.255.0.4 (recursive)` then an indented `*   10.0.1.1, via eth1` (`show ip route`) | The configured next hop, and below it the connected next hop it resolved to, which is what the FIB got |
| `resolved via static, prefix 10.255.0.4/32` (`show ip nht`) | Next-Hop Tracking (NHT): which route `zebra` used to reach a next hop |
<!-- /only -->
| `proto 196` / `nhid` (Linux `ip route`) | `proto 196` identifies FRR `staticd` routes in the kernel FIB; `nhid` is the kernel next-hop object ID (holding multiple next hops for ECMP) |
<!-- only: srl -->

<details class="deeper"><summary>Going deeper: how SR Linux builds its route table</summary>

On SR Linux every protocol runs as its own application: `static_route_mgr` for static routes,
`ospf_mgr`, `bgp_mgr`, and so on. Each one offers its routes to the route table of the network
instance (`default` here). The route table keeps every offer and marks the lowest preference as
`Active: True`. The FIB manager, `fib_mgr`, then programs the active routes and their next hops into
the forwarding plane.

A static route never names a next-hop address directly. It names a **next-hop group**, and the group
holds one or more next hops, each with an optional `resolve` flag and the group with an optional
backup group. Many routes can share one group, so when a link fails the router changes the group once
instead of rewriting every route that uses it. This indirection is how the Linux kernel works too:
FRR's routes in `ip route` point at a numbered next-hop object, `nhid`, that several routes share.

</details>
<!-- /only -->

<details class="deeper"><summary>Going deeper: FRR's one-line route codes</summary>

<!-- only: srl -->
On the FRR routers, `show ip route` without a prefix prints one line per route, led by a code block. Take
<!-- /only -->
<!-- only: frr -->
`show ip route` without a prefix prints one line per route, led by a code block. Take
<!-- /only -->
`S>* 192.168.2.0/24 [1/0] via 10.0.1.1, eth1, weight 1, 00:00:05`:

- `S` is the source: `S` static, `C` connected, `L` local (the router's own address as a `/32`),
  `O` OSPF, `B` Border Gateway Protocol (BGP), `K` a route someone added to the kernel outside FRR.
- `>` means zebra **selected** this route as the best for the prefix.
- `*` means the route is **installed in the FIB** (the Linux kernel).
- `[1/0]` is `[distance/metric]`.
- `weight 1` is the next hop's share in an ECMP group; equal weights split flows evenly.
- `00:00:05` is how long the route has been in this state.

Other markers flag trouble: `q` queued (waiting to be written to the kernel), `r` rejected by the
kernel, and a route with no `>` lost selection, usually to a lower distance. A
route with `>` but no `*` was chosen by zebra but isn't in the kernel's table: look for `q` (still
queued) or `r` (the kernel refused it). A route whose next-hop interface is down isn't selected at
all, so it loses the `>` too.

</details>

## Part 1 — Hop-by-hop forwarding, ARP/ND, and RIB vs FIB

### The idea

Ethernet switches forward frames by 48-bit MAC addresses. Those addresses are flat: they say nothing about where a device is. To scale across networks, IP splits end-to-end delivery from delivery over one link. In the letter picture from Concepts, the envelope's address is the IP header and stays the same. The local van is the Ethernet header, rebuilt at every router hop.

<!-- only: srl -->
Inside each router, choosing and forwarding use two tables. The **RIB** holds *every* candidate route, including losing backups and their scores, like a full reference binder. The **FIB** is a slim index card built from only the winning, resolved RIB entries. Each packet needs just one lookup, with no decisions.
<!-- /only -->
<!-- only: frr -->
Inside each router, choosing and forwarding use two tables. The **RIB** holds *every* candidate route, including losing backups and their scores, like a full reference binder. The **FIB** is a slim index card built from only the winning, resolved RIB entries. Each packet needs just one lookup, with no decisions. On FRR the split is visible as two programs: `zebra` keeps the RIB, and the Linux kernel routing table is the FIB.
<!-- /only -->

### How it works

Before `h1` sends a packet off its LAN, it needs its gateway's MAC address (`192.168.1.1`). IPv4 uses **ARP** (RFC 826): `h1` broadcasts "who has `192.168.1.1`?" to every device on the LAN (`ff:ff:ff:ff:ff:ff`), and `r1` sends a unicast reply.

IPv6 replaces ARP with **ND** (RFC 4861). Instead of waking every Network Interface Card (NIC) on the LAN, `h1` sends an ICMPv6 Neighbor Solicitation to a targeted multicast address (`ff02::1:ff00:1`). Only `r1` listens to that group, and it replies with a unicast Neighbor Advertisement.

Once a frame reaches a router, every hop follows the same pipeline (RFC 791 §3.1, RFC 1812 §5.2):

```mermaid
flowchart TD
  A[Frame arrives on interface] --> B[Strip Ethernet header, verify IP checksum]
  B --> C[Decrement TTL by 1]
  C --> D{TTL == 0?}
  D -->|yes| E[Drop + send ICMP Time Exceeded]
  D -->|no| F[Lookup dst IP in FIB]
  F --> G[Write new Ethernet header for next-hop MAC]
```

Each router lowers the **TTL** by 1, so a routing loop can't spin a packet forever. When TTL hits `0`, the router drops the packet and returns ICMP Time Exceeded. That reply is how `traceroute` discovers each hop.

<!-- only: frr -->
Step through one ping from `h1` to `h2`: first the ARP exchange for the gateway's MAC, then the trip through the pipeline above at every router.

```show
title: End-to-end IP forwarding across r1–r2–r4
text: Simulate shows hop-by-hop L2 rewrites with TTL decrementing at each router. After Task 1, Live mode animates real ICMP traffic on h1–r1.
live: {link: "h1:eth1", filter: "icmp or icmp6", match: "request|reply", label: "ICMP", color: "#e8590c"}
simulate:
  - caption: h1 needs its gateway's MAC before it can send off its LAN. It broadcasts an ARP Request for 192.168.1.1, and r1 answers with a unicast ARP Reply carrying the MAC of its eth3.
    send:
      - {from: h1, to: r1, label: "ARP who-has 192.168.1.1", color: "#1c7ed6", pdu: {proto: ARP Request, Src MAC: h1 eth1, Dst MAC: "ff:ff:ff:ff:ff:ff", Sender IP: "192.168.1.10", Target IP: "192.168.1.1"}, tag: [Dst MAC, Target IP]}
      - {from: r1, to: h1, label: "ARP Reply (r1 MAC)", at: 0.7, color: "#1c7ed6", pdu: {proto: ARP Reply, Src MAC: r1 eth3, Dst MAC: h1 eth1, Sender IP: "192.168.1.1", Target IP: "192.168.1.10"}, tag: [Src MAC, Sender IP]}
  - caption: h1 sends the Echo Request with TTL 64. r1, r2 and r4 each strip the Ethernet header, lower the TTL by 1, look up 192.168.2.10 in their FIB and write a new Ethernet header for the next link. h2 receives it with TTL 61.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "Echo req (TTL 64→61)", color: "#e8590c", pdu: {proto: IPv4 + ICMP Echo Request, Source IP: "192.168.1.10", Destination IP: "192.168.2.10", TTL: "64 at h1, 61 at h2"}, tag: [Destination IP, TTL]}
  - caption: h2 answers. Its Echo Reply also starts at TTL 64 and crosses r4, r2 and r1 the same way, so h1 sees ttl=61. The IP addresses never changed; only the Ethernet headers did.
    send:
      - {path: [h2, r4, r2, r1, h1], label: "Echo reply (TTL 64→61)", color: "#c2255c", pdu: {proto: IPv4 + ICMP Echo Reply, Source IP: "192.168.2.10", Destination IP: "192.168.1.10", TTL: "64 at h2, 61 at h1"}, tag: [Destination IP, TTL]}
```

<!-- /only -->
<details class="deeper"><summary>Going deeper: ARP vs ND wire details and IPv4 checksum updates</summary>

<!-- only: srl -->
- **ARP vs ND:** ARP uses EtherType `0x0806` (`op = 1` Request, `op = 2` Reply). IPv6 ND rides inside IPv6 (`0x86dd`) as ICMPv6 Type 135 (Neighbor Solicitation) and Type 136 (Neighbor Advertisement), sent to the solicited-node multicast address (`ff02::1:ff00:0/104` plus the target's last 24 bits, mapped to Ethernet `33:33:ff:xx:xx:xx`). We unpack ND, Duplicate Address Detection (DAD), and Stateless Address Autoconfiguration (SLAAC) in `routing-ipv6-nd`.
<!-- /only -->
<!-- only: frr -->
- **ARP vs ND:** ARP uses EtherType `0x0806` (`op = 1` Request, `op = 2` Reply). IPv6 ND rides inside IPv6 (`0x86dd`) as ICMPv6 Type 135 (Neighbor Solicitation) and Type 136 (Neighbor Advertisement), sent to the solicited-node multicast address (`ff02::1:ff00:0/104` plus the target's last 24 bits, mapped to Ethernet `33:33:ff:xx:xx:xx`). We unpack ND, Duplicate Address Detection (DAD), and Stateless Address Autoconfiguration (SLAAC) in `routing-ipv6-nd-frr`.
<!-- /only -->
- **Incremental checksum:** Changing TTL changes the IPv4 header, so routers update the header checksum incrementally (RFC 1624) without re-scanning every byte. IPv6 drops the header checksum altogether.

</details>
<!-- only: srl -->

```show
title: End-to-end IP forwarding across r1–r2–r4
text: Simulate shows hop-by-hop L2 rewrites with TTL decrementing at each router. After Task 1, Live mode animates real ICMP traffic on h1–r1.
live: {link: "h1:eth1", filter: "icmp or icmp6", match: "request|reply", label: "ICMP", color: "#e8590c"}
simulate:
  - caption: "h1 wants 192.168.2.10, which isn't on its LAN, so the packet must go to its gateway, 192.168.1.1. h1 doesn't know the gateway's MAC yet, so it broadcasts an ARP request first."
    send:
      - from: h1
        to: r1
        label: "ARP who-has 192.168.1.1"
        color: "#1c7ed6"
        pdu: {proto: ARP Request, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.1.10, Target IP: 192.168.1.1}
        tag: [Target IP]
  - caption: "r1 owns 192.168.1.1 on e1-3 and answers with its MAC. h1 stores it in its ARP cache."
    send:
      - from: r1
        to: h1
        label: "ARP Reply (r1 MAC)"
        color: "#1c7ed6"
        pdu: {proto: ARP Reply, Sender IP: 192.168.1.1, Sender MAC: r1 e1-3's MAC, Target IP: 192.168.1.10}
        tag: [Sender MAC]
  - caption: "h1 sends the echo request to r1's MAC with TTL 64. r1 routes it out of e1-1 to r2, r2 out of eth2 to r4, and r4 out of eth3 to h2. Each router takes 1 off the TTL and builds a new Ethernet header; the IP addresses never change."
    send:
      - path: [h1, r1, r2, r4, h2]
        label: "Echo req (TTL 64→61)"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, TTL: "64 sent, 61 on arrival"}
        tag: [Destination IP, TTL]
  - caption: "h2's echo reply makes the same three hops back, r4 → r2 → r1. That only works because each router also has a route for 192.168.1.0/24. It reaches h1 with TTL 61."
    send:
      - path: [h2, r4, r2, r1, h1]
        label: "Echo reply (TTL 64→61)"
        color: "#c2255c"
        pdu: {proto: ICMP Echo Reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, TTL: "64 sent, 61 on arrival"}
        tag: [Destination IP, TTL]
```
<!-- /only -->

First, watch ARP and IPv6 ND side by side. Open **Capture** on `h1–r1` (filter `arp or icmp6`), then flush `h1`'s neighbor cache and send one IPv4 ping and one IPv6 ping to `r1`:

```bash on:h1
ip neigh flush dev eth1
ping -c1 -W1 192.168.1.1
ping -6 -c1 -W1 2001:db8:1::1
ip neigh show dev eth1
```

In the capture you see the architectural shift directly: broadcast (`ff:ff:ff:ff:ff:ff`) for ARP versus multicast (`33:33:ff:00:00:01`) for ND:

<!-- only: srl -->
```text
aa:c1:ab:c5:72:eb > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806): Request who-has 192.168.1.1 tell 192.168.1.10
1a:ee:02:ff:00:03 > aa:c1:ab:c5:72:eb, ethertype ARP (0x0806): Reply 192.168.1.1 is-at 1a:ee:02:ff:00:03
aa:c1:ab:c5:72:eb > 33:33:ff:00:00:01, ethertype IPv6 (0x86dd): 2001:db8:1::10 > ff02::1:ff00:1: ICMP6, neighbor solicitation, who has 2001:db8:1::1
1a:ee:02:ff:00:03 > aa:c1:ab:c5:72:eb, ethertype IPv6 (0x86dd): 2001:db8:1::1 > 2001:db8:1::10: ICMP6, neighbor advertisement, tgt is 2001:db8:1::1
```
<!-- /only -->
<!-- only: frr -->
```text
aa:c1:ab:4b:d9:f7 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.1.1 tell 192.168.1.10, length 28
aa:c1:ab:1e:ce:09 > aa:c1:ab:4b:d9:f7, ethertype ARP (0x0806), length 42: Reply 192.168.1.1 is-at aa:c1:ab:1e:ce:09, length 28
aa:c1:ab:4b:d9:f7 > 33:33:ff:00:00:01, ethertype IPv6 (0x86dd), length 86: 2001:db8:1::10 > ff02::1:ff00:1: ICMP6, neighbor solicitation, who has 2001:db8:1::1, length 32
aa:c1:ab:1e:ce:09 > aa:c1:ab:4b:d9:f7, ethertype IPv6 (0x86dd), length 86: 2001:db8:1::1 > 2001:db8:1::10: ICMP6, neighbor advertisement, tgt is 2001:db8:1::1, length 32
```
<!-- /only -->

<!-- only: srl -->
Inspect `r1`'s neighbor tables to see how SR Linux tracks ARP (simple expiry timer) versus IPv6 ND (Neighbor Unreachability Detection (NUD) state machine):
<!-- /only -->
<!-- only: frr -->
`h1`'s neighbor table now holds both answers, and marks the IPv6 one `router` (the Neighbor Advertisement carried the Router flag):
<!-- /only -->

<!-- only: srl -->
```on:r1
show arpnd arp-entries interface ethernet-1/3
show arpnd neighbors interface ethernet-1/3
```
<!-- /only -->
<!-- only: frr -->
```text
192.168.1.1 lladdr aa:c1:ab:1e:ce:09 REACHABLE
2001:db8:1::1 lladdr aa:c1:ab:1e:ce:09 router REACHABLE
```

FRR leaves neighbor resolution to the Linux kernel, so `r1`'s own tables are in its Linux shell. One state machine, Neighbor Unreachability Detection (NUD), tracks both families (`REACHABLE`, `STALE`, `DELAY`, `PROBE`):

```bash on:r1
ip neigh show dev eth3
ip -6 neigh show dev eth3
```
<!-- /only -->

**Predict:** Before adding static routes on `r1` and `r4`, what happens if `h1` pings `192.168.2.10` right now? And once static routes via `r2` are added on both ends, what TTL will `h1` see on replies from `h2` (Linux starts at TTL `64`)?

<!-- only: srl -->
**Task 1.** On `r1` (SR Linux), create next-hop-group `to-r2` pointing at `10.0.1.1` and install static route `192.168.2.0/24` using `to-r2`. On `r4` (FRR), install the return static route `192.168.1.0/24` via `10.0.3.0` (`r2`):
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `r1`, install static route `192.168.2.0/24` via `10.0.1.1` (`r2`). On `r4`, install the return static route `192.168.1.0/24` via `10.0.3.0` (`r2`):
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default next-hop-groups group to-r2 admin-state enable
set / network-instance default next-hop-groups group to-r2 nexthop 1 ip-address 10.0.1.1
set / network-instance default static-routes route 192.168.2.0/24 admin-state enable
set / network-instance default static-routes route 192.168.2.0/24 next-hop-group to-r2
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
ip route 192.168.2.0/24 10.0.1.1
end
```
<!-- /only -->

```on:r4
configure terminal
ip route 192.168.1.0/24 10.0.3.0
end
```

```vendors
ios-xe:
  cmd: ip route 192.168.1.0 255.255.255.0 10.0.3.0
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_iri-iprouting.html
junos:
  cmd: set routing-options static route 192.168.1.0/24 next-hop 10.0.3.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html
```

<!-- only: srl -->
Inspect the route tables on both routers, then ping `h2` from `h1`:
<!-- /only -->
<!-- only: frr -->
Inspect the route on `r1`, both in FRR's RIB and in the Linux FIB, then ping `h2` from `h1`:
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 192.168.2.0/24
```
<!-- /only -->

<!-- only: srl -->
```on:r4
show ip route 192.168.1.0/24
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip route 192.168.2.0
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_iri-iprouting.html
junos:
  cmd: show route 192.168.2.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show ip route 192.168.1.0
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_iri-iprouting.html
junos:
  cmd: show route 192.168.1.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
ip route show 192.168.2.0/24
```
<!-- /only -->

```bash on:h1
ping -c3 -W1 192.168.2.10
```

<!-- only: srl -->
You should see `0% packet loss` and `ttl=61` on every reply. On `r1`, the route shows `Active: True`, `Pref: 5`, `Metric: 1`, and egress `ethernet-1/1.0`. On `r4`, compare `show ip route 192.168.1.0/24` (FRR's RIB, `distance 1`, `*` for FIB) against `ip route show 192.168.1.0/24` in Linux (`proto 196` = FRR static route in the kernel FIB).
<!-- /only -->
<!-- only: frr -->
You should see `0% packet loss` and `ttl=61` on every reply. On `r1`, the RIB entry says the route is `best` and the `*` marks the next hop that is in the FIB:

```text
Routing entry for 192.168.2.0/24
  Known via "static", distance 1, metric 0, best
  Last update 00:00:01 ago
  * 10.0.1.1, via eth1, weight 1
```

The kernel holds the same route, tagged `proto 196` (the number `zebra` uses for static routes):

```text
192.168.2.0/24 nhid 42 via 10.0.1.1 dev eth1 proto 196 metric 20
```
<!-- /only -->

### What happened

<!-- only: srl -->
Before Task 1, `r1` had no route covering `192.168.2.10`, so it dropped the ping and returned ICMP Destination Net Unreachable. Adding the static route let `r1`'s `static_route_mgr` resolve `10.0.1.1` onto connected subnet `10.0.1.0/31` (`ethernet-1/1.0`) and push the entry to the FIB.
<!-- /only -->
<!-- only: frr -->
Before Task 1, `r1` had no route covering `192.168.2.10`, so the ping died at `r1`. Adding the static route let `staticd` (FRR's static-route daemon) hand the route to `zebra`, which found `10.0.1.1` on the connected subnet `10.0.1.0/31` (`eth1`) and programmed the entry into the kernel FIB. `r4` did the same for the return path.
<!-- /only -->

<!-- only: srl -->
On `r4`, `staticd` (FRR's static-route daemon) passed `192.168.1.0/24` to `zebra` (the daemon that holds FRR's RIB), which programmed it into the Linux kernel FIB. Each of the three routers along `h2 → r4 → r2 → r1 → h1` decremented TTL by 1 (`64 → 63 → 62 → 61`) and rewrote the Ethernet MAC header for the next link.
<!-- /only -->
<!-- only: frr -->
Each of the three routers along `h2 → r4 → r2 → r1 → h1` decremented TTL by 1 (`64 → 63 → 62 → 61`) and rewrote the Ethernet MAC header for the next link.
<!-- /only -->

<!-- only: srl -->
```show
title: The IP header rides through; the Ethernet header is rebuilt at every hop
text: One echo request after Task 1 (source h1, destination h2), checked at each link.
simulate:
  - caption: On the h1–r1 link the source MAC is h1's and the destination MAC is r1's e1-3, learned by ARP. Source IP 192.168.1.10, destination IP 192.168.2.10, TTL 64.
    send: [{from: h1, to: r1, label: "TTL 64", color: "#e8590c", pdu: {proto: Ethernet + IPv4 + ICMP Echo, Src MAC: "aa:c1:ab:c5:72:eb (h1)", Dst MAC: "1a:ee:02:ff:00:03 (r1)", Source IP: "192.168.1.10", Destination IP: "192.168.2.10", TTL: "64"}, tag: [Dst MAC, TTL]}]
  - caption: r1 strips the frame, lowers TTL to 63, finds 192.168.2.0/24 via 10.0.1.1 in its FIB and writes a new header with r2's MAC as the destination. The IP addresses don't change.
    send: [{from: r1, to: r2, label: "TTL 63", color: "#e8590c", pdu: {proto: Ethernet + IPv4 + ICMP Echo, Src MAC: r1 e1-1, Dst MAC: r2 eth1, Source IP: "192.168.1.10", Destination IP: "192.168.2.10", TTL: "63"}, new: [Src MAC, Dst MAC, TTL], tag: [Dst MAC, TTL]}]
  - caption: r2 and r4 do the same, so h2 receives TTL 61 with new MACs and the original IP addresses. The reply takes three hops back, which is why h1 sees ttl=61.
    send: [{path: [r2, r4, h2], label: "TTL 62, 61", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: The IP header rides through; the Ethernet header is rebuilt at every hop
text: One echo request from h1 to h2 after Task 1, checked at each link.
simulate:
  - caption: On the h1–r1 link the source MAC is h1's and the destination MAC is r1's eth3, learned by ARP. Source IP 192.168.1.10, destination IP 192.168.2.10, TTL 64.
    send: [{from: h1, to: r1, label: "TTL 64", color: "#e8590c", pdu: {proto: Ethernet + IPv4 + ICMP Echo, Src MAC: h1 eth1, Dst MAC: r1 eth3, Source IP: "192.168.1.10", Destination IP: "192.168.2.10", TTL: "64"}, tag: [Dst MAC, TTL]}]
  - caption: r1 strips the frame, lowers TTL to 63, finds 192.168.2.0/24 via 10.0.1.1 in its FIB and writes a new header with r2's MAC as the destination. The IP addresses don't change.
    send: [{from: r1, to: r2, label: "TTL 63", color: "#e8590c", pdu: {proto: Ethernet + IPv4 + ICMP Echo, Src MAC: r1 eth1, Dst MAC: r2 eth1, Source IP: "192.168.1.10", Destination IP: "192.168.2.10", TTL: "63"}, new: [Src MAC, Dst MAC, TTL], tag: [Dst MAC, TTL]}]
  - caption: r2 and r4 do the same, so h2 receives TTL 61 with new MACs and the original IP addresses. The reply takes three hops back, which is why h1 sees ttl=61.
    send: [{path: [r2, r4, h2], label: "TTL 62, 61", color: "#e8590c"}]
```
<!-- /only -->

<!-- only: srl -->
```show
title: No route, no forwarding
text: Before Task 1, r1 has connected routes only. h1 pings h2.
tables:
  "r1: FIB (before Task 1)":
    columns: [prefix, egress]
    rows: [["192.168.1.0/24", e1-3], ["10.0.1.0/31", e1-1], ["10.0.2.0/31", e1-2]]
simulate:
  - caption: r1 looks up destination IP 192.168.2.10. Nothing covers it, so it drops the packet and returns ICMP Destination Unreachable.
    send:
      - {from: h1, to: r1, label: "dst 192.168.2.10", color: "#c92a2a", drop: "no route"}
      - {from: r1, to: h1, label: Net Unreachable, color: "#1c7ed6", at: 0.7, pdu: {proto: ICMP Destination Unreachable, Type/Code: 3 / 0, Source IP: "192.168.1.1", Destination IP: "192.168.1.10"}, tag: [Type/Code]}
  - caption: Task 1 adds 192.168.2.0/24 via next-hop-group to-r2. The static route manager resolves 10.0.1.1 onto e1-1 and pushes the entry into the FIB.
    tables: {"r1: FIB (before Task 1)": {set: [["192.168.2.0/24", "e1-1 (via 10.0.1.1)"]]}}
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#2b8a3e"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: No route, no forwarding
text: Before Task 1, r1 has connected routes only. h1 pings h2.
tables:
  "r1: FIB (before Task 1)":
    columns: [prefix, egress]
    rows: [["192.168.1.0/24", eth3], ["10.0.1.0/31", eth1], ["10.0.2.0/31", eth2]]
simulate:
  - caption: r1 looks up destination IP 192.168.2.10. Nothing covers it, so it drops the packet and returns ICMP Destination Unreachable.
    send:
      - {from: h1, to: r1, label: "dst 192.168.2.10", color: "#c92a2a", drop: "no route"}
      - {from: r1, to: h1, label: Net Unreachable, color: "#1c7ed6", at: 0.7, pdu: {proto: ICMP Destination Unreachable, Type/Code: 3 / 0, Source IP: "192.168.1.1", Destination IP: "192.168.1.10"}, tag: [Type/Code]}
  - caption: Task 1 adds 192.168.2.0/24 via 10.0.1.1. staticd hands it to zebra, which finds 10.0.1.1 on eth1 and programs the kernel FIB.
    tables: {"r1: FIB (before Task 1)": {set: [["192.168.2.0/24", "eth1 (via 10.0.1.1)"]]}}
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#2b8a3e"}]
```
<!-- /only -->

<!-- only: srl -->
> **Think about it:** Why does SR Linux require every static route to reference a named `next-hop-group` instead of placing the next-hop IP inline like FRR does? What happens during a link failure when 10,000 routes share one `next-hop-group`?
<!-- /only -->
<!-- only: frr -->
> **Think about it:** The kernel route says `nhid 42`: it points at a separate next-hop object instead of holding the next hop itself. What does that buy when 10,000 routes share one next hop and its link fails?
<!-- /only -->

```quiz
question: "As h1's ping crosses r1, r2 and r4, which fields change at each router?"
choices:
  - text: "The source and destination MAC addresses and the TTL (plus the header checksum); the IP addresses stay the same"
    correct: true
    why: "Each router builds a new Ethernet header for the next link and lowers TTL by 1. The IP addresses are end to end."
  - text: "The destination IP address, which becomes the next router's address"
    why: "The next hop's address is only used to find its MAC. It is never written into the packet."
  - text: "Nothing: routers forward the frame unchanged"
    why: "That's what a switch does. A router always rewrites the Ethernet header and decrements TTL."
```

```quiz
question: "On r4, FRR's show ip route lists 192.168.1.0/24, and Linux's ip route shows it with proto 196. What's the difference between these two views?"
choices:
  - text: "show ip route is the RIB, with every candidate; the kernel table is the FIB, holding only the winners actually used to forward"
    correct: true
    why: "zebra picks the best routes from the RIB and programs them into the Linux kernel, which does the forwarding."
  - text: "They're two copies of the same table, kept for redundancy"
    why: "The RIB can hold losing routes, like the floating static in Part 4. The FIB holds only the winners."
  - text: "The kernel table is only for IPv6"
    why: "Linux's kernel FIB holds IPv4 and IPv6 routes; ip route shows IPv4 by default."
```

## Part 2 — Longest-prefix match (LPM)

### The idea

Before Classless Inter-Domain Routing (CIDR) (RFC 4632), networks came in fixed `/8`, `/16`, or `/24` sizes with no overlap. CIDR let routers bundle many subnets into one short prefix (say, one `/20` for sixteen `/24`s) while still carving out exceptions when one subnet moves to another path.

**Why the internet changed the rules.** RFC 1519, the first CIDR specification, dropped address classes and required that routing be done "on a longest-match basis" ([RFC 1519 §4.1](https://www.rfc-editor.org/rfc/rfc1519.html#section-4)). That rule is what lets one summary route carry exceptions.

When two routes both cover a destination address, the router always picks the **more specific** one. That is the **longest-prefix match (LPM)**. Think of mail directions: "all of California goes to hub A, except 123 Main Street goes to hub B." Even if hub A is preferred in general, the exact street address always wins for that house.

### How it works

RFC 1812 §5.2.4.3 defines a strict pruning order. Administrative scores only break ties between routes for the **exact same prefix and length**:

<!-- only: srl -->
```mermaid
flowchart TD
  A[Destination IP] --> B[Keep routes whose prefix covers IP]
  B --> C[Keep only longest prefix length /LPM]
  C --> D{Multiple routes for same prefix?}
  D -->|no| E[Forward using this route]
  D -->|yes| F[Lowest Administrative Distance / Preference]
  F --> G[Lowest Metric, else ECMP]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart TD
  A[Destination IP] --> B[Keep routes whose prefix covers IP]
  B --> C[Keep only longest prefix length /LPM]
  C --> D{Multiple routes for same prefix?}
  D -->|no| E[Forward using this route]
  D -->|yes| F[Lowest Administrative Distance]
  F --> G[Lowest Metric, else ECMP]
```
<!-- /only -->

<!-- only: srl -->
A common mistake is expecting a better preference (`5`) on a `/24` to override a worse preference (`20`) on a `/32`. It never does: `/32` has 32 matching bits versus 24, so LPM picks the `/32` before preference is ever checked.
<!-- /only -->
<!-- only: frr -->
A common mistake is expecting a better administrative distance (`1`) on a `/24` to override a worse one (`20`) on a `/32`. It never does: `/32` has 32 matching bits versus 24, so LPM picks the `/32` before distance is ever checked.
<!-- /only -->

<!-- only: srl -->
```show
title: Longest-prefix match splits 192.168.2.1 (/24) vs 192.168.2.10 (/32)
text: After Task 2, traffic to r4's LAN IP (192.168.2.1) matches /24 via r2, while traffic to h2 (192.168.2.10) matches /32 via r3 despite its worse preference.
simulate:
  - caption: "A packet for 192.168.2.1, r4's LAN address. On r1 only 192.168.2.0/24 (preference 5, via r2) matches it, so it goes north: r1 → r2 → r4."
    send:
      - path: [h1, r1, r2, r4]
        label: "192.168.2.1 (/24, pref 5)"
        color: "#1c7ed6"
        pdu: {proto: ICMP Echo Request, Destination IP: 192.168.2.1, Matched route: 192.168.2.0/24 via r2, Matching bits: 24}
        tag: [Matched route]
  - caption: "A packet for 192.168.2.10, h2. Both routes match it, but 192.168.2.10/32 matches 32 bits against 24, so longest-prefix match picks it before preference (20 against 5) is ever compared. It goes south: r1 → r3 → r4 → h2."
    send:
      - path: [h1, r1, r3, r4, h2]
        label: "192.168.2.10 (/32, pref 20)"
        color: "#2b8a3e"
        pdu: {proto: ICMP Echo Request, Destination IP: 192.168.2.10, Matched route: 192.168.2.10/32 via r3, Matching bits: 32}
        new: [Destination IP, Matched route, Matching bits]
        tag: [Matched route]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Longest-prefix match splits 192.168.2.1 (/24) vs 192.168.2.10 (/32)
text: After Task 2, traffic to r4's LAN IP (192.168.2.1) matches /24 via r2, while traffic to h2 (192.168.2.10) matches /32 via r3 despite its worse distance.
tables:
  "r1: routes covering 192.168.2.x (after Task 2)":
    columns: [prefix, distance, next hop]
    rows: [["192.168.2.0/24", "1", "10.0.1.1 (r2)"], ["192.168.2.10/32", "20", "10.0.2.1 (r3)"]]
simulate:
  - caption: A packet for 192.168.2.1, r4's LAN address, matches only the /24. r1 sends it north to r2, and r4 answers it.
    send: [{path: [h1, r1, r2, r4], label: "192.168.2.1 (/24, AD 1)", color: "#1c7ed6", pdu: {proto: IPv4 packet, Destination IP: "192.168.2.1", Match: "192.168.2.0/24 (24 bits)", Next hop: "10.0.1.1 (r2)"}, tag: [Destination IP, Match]}]
  - caption: A packet for 192.168.2.10, h2, matches both routes. The /32 matches 32 bits against the /24's 24, so it wins before distance is looked at, and r1 sends it south to r3 even though distance 20 is worse than 1.
    send: [{path: [h1, r1, r3, r4, h2], label: "192.168.2.10 (/32, AD 20)", color: "#2b8a3e", pdu: {proto: IPv4 packet, Destination IP: "192.168.2.10", Match: "192.168.2.10/32 (32 bits)", Next hop: "10.0.2.1 (r3)"}, tag: [Destination IP, Match]}]
```
<!-- /only -->

<!-- only: srl -->
**Predict:** If you add `192.168.2.10/32` on `r1` via `r3` (`10.0.2.1`) with `preference 20` (worse than `192.168.2.0/24`'s preference `5`), which transit router will `traceroute 192.168.2.1` use, which will `traceroute 192.168.2.10` use, and what IP will `r4` show at hop 3?
<!-- /only -->
<!-- only: frr -->
**Predict:** If you add `192.168.2.10/32` on `r1` via `r3` (`10.0.2.1`) with distance `20` (worse than `192.168.2.0/24`'s distance `1`), which transit router will `traceroute 192.168.2.1` use, which will `traceroute 192.168.2.10` use, and what IP will `r4` show at hop 3?
<!-- /only -->

<!-- only: srl -->
**Task 2.** On `r1` (SR Linux), create next-hop-group `to-r3` pointing at `10.0.2.1`, and add static route `192.168.2.10/32` using `to-r3` with `preference 20`:
<!-- /only -->
<!-- only: frr -->
**Task 2.** On `r1`, add static route `192.168.2.10/32` via `10.0.2.1` with administrative distance `20` (the last number on the line):
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default next-hop-groups group to-r3 admin-state enable
set / network-instance default next-hop-groups group to-r3 nexthop 1 ip-address 10.0.2.1
set / network-instance default static-routes route 192.168.2.10/32 admin-state enable
set / network-instance default static-routes route 192.168.2.10/32 preference 20
set / network-instance default static-routes route 192.168.2.10/32 next-hop-group to-r3
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
ip route 192.168.2.10/32 10.0.2.1 20
end
```
<!-- /only -->

Verify both prefixes on `r1`, then run both traceroutes from `h1`. You can also run **Traceroute h1 → r4 LAN (192.168.2.1, /24 match)** and **Traceroute h1 → h2 (192.168.2.10, /32 LPM)** in the **Tests** panel:

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast summary
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route static
```

```text
S>* 192.168.2.0/24 [1/0] via 10.0.1.1, eth1, weight 1, 00:00:05
S>* 192.168.2.10/32 [20/0] via 10.0.2.1, eth2, weight 1, 00:00:01
```

`[20/0]` is `[distance/metric]`; `>` means selected, `*` means in the FIB.
<!-- /only -->

```bash on:h1
traceroute -n -q1 -w1 192.168.2.1
traceroute -n -q1 -w1 192.168.2.10
```

You see two different paths across the diamond:

<!-- only: srl -->
```text
traceroute to 192.168.2.1 (192.168.2.1), 30 hops max, 60 byte packets
 1  192.168.1.1  1.010 ms
 2  10.0.1.1  0.392 ms
 3  192.168.2.1  0.410 ms

traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.505 ms
 2  10.0.2.1  0.366 ms
 3  10.0.3.1  0.414 ms
 4  192.168.2.10  0.411 ms
```
<!-- /only -->
<!-- only: frr -->
```text
traceroute to 192.168.2.1 (192.168.2.1), 30 hops max, 60 byte packets
 1  192.168.1.1  0.043 ms
 2  10.0.1.1  0.019 ms
 3  192.168.2.1  0.018 ms

traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.048 ms
 2  10.0.2.1  0.018 ms
 3  10.0.3.1  0.047 ms
 4  192.168.2.10  0.023 ms
```
<!-- /only -->

<!-- only: srl -->
If hop 3 of the second traceroute shows `*`, `r4` has just answered the first one. Linux spaces
the ICMP errors it sends to one host (`net.ipv4.icmp_ratelimit`, 1000 ms by default), so wait a
second and run the second traceroute again.
<!-- /only -->
<!-- only: frr -->
If hop 3 of the second trace shows `*`, run it again a second later: Linux rate-limits the ICMP errors it sends (`net.ipv4.icmp_ratelimit`, 1 per second per destination by default), and `r4` just answered the first trace.
<!-- /only -->

### What happened

<!-- only: srl -->
Both `192.168.2.0/24` (pref `5`) and `192.168.2.10/32` (pref `20`) stay active in `r1`'s FIB because they are distinct prefixes. For `192.168.2.1`, only the `/24` matches, sending packets north via `r2`. For `192.168.2.10`, both match, and LPM picks the `/32`, sending packets south via `r3`.
<!-- /only -->
<!-- only: frr -->
Both `192.168.2.0/24` (distance `1`) and `192.168.2.10/32` (distance `20`) stay in `r1`'s FIB because they are distinct prefixes. For `192.168.2.1`, only the `/24` matches, sending packets north via `r2`. For `192.168.2.10`, both match, and LPM picks the `/32`, sending packets south via `r3`.
<!-- /only -->

Look closely at hop 3 of the second traceroute: `10.0.3.1` is `r4`'s *north* interface (`eth1`), not `10.0.4.1` (`eth2`). Forward probes entered `r4` from `r3`, but `r4`'s return route to `h1` exits `eth1` via `r2`, and for traffic heading back toward `h1`, Linux by default sources ICMP errors from the address of the interface the message leaves on (icmp_errors_use_inbound_ifaddr is off by default).

```show
title: Why hop 3 shows r4's north interface
text: traceroute 192.168.2.10 goes south via r3, but r4 answers with 10.0.3.1, its north address.
simulate:
  - caption: The probe with TTL 3 follows the /32 south and expires on r4, arriving on eth2 (10.0.4.1).
    send: [{path: [h1, r1, r3, r4], label: "TTL 3 probe", color: "#e8590c"}]
  - caption: r4's route back to 192.168.1.0/24 egresses eth1 toward r2, so Linux sources the Time Exceeded with eth1's address, 10.0.3.1.
    send: [{path: [r4, r2, r1, h1], label: Time Exceeded, color: "#1c7ed6", pdu: {proto: ICMP Time Exceeded, Type/Code: 11 / 0, Source IP: "10.0.3.1", Destination IP: "192.168.1.10"}, tag: [Source IP]}]
```

<details class="deeper"><summary>Going deeper: longest match as a weapon, the 2008 YouTube outage</summary>

Longest-prefix match is applied by every router on the Internet, with no regard for who owns the
address. On 24 February 2008, Pakistan Telecom meant to block YouTube inside Pakistan by routing
`208.65.153.0/24` to nowhere. That `/24` sat inside YouTube's own announcement, `208.65.152.0/22`.
The route leaked beyond Pakistan Telecom's network. Every router that
learned both chose the `/24`, because it was more specific, and the event lasted about two hours ([Réseaux IP Européens (RIPE) Network Coordination Centre (NCC)](https://www.ripe.net/publications/news/industry-developments/youtube-hijacking-a-ripe-ncc-ris-case-study)).

YouTube fought back with the same rule: it announced two
/25s, which are longer still, before the routes were withdrawn.

The lesson for a static-route lab is the same one Task 2 shows: no preference, distance, or BGP
attribute can outvote a longer prefix. If a more specific route exists anywhere in a router's table,
it wins for the addresses it covers. A stray `/32` static route left over from a test can likewise pull one host's
traffic down a different path.

</details>

> **Think about it:** Suppose an enterprise advertises a `/24` via one Internet Service Provider (ISP) and accidentally leaks a `/25` via a second ISP. Even with a higher Border Gateway Protocol (BGP) Local Preference on the `/24`, where does traffic for the first half of the `/24` go?

<!-- only: srl -->
```quiz
question: "r1 has 192.168.2.0/24 with preference 5 and 192.168.2.10/32 with preference 20. Which route carries a packet with destination 192.168.2.10?"
choices:
  - text: "The /32 via r3, because longest prefix match is decided before preference"
    correct: true
    why: "Preference only breaks ties between routes for the exact same prefix length."
  - text: "The /24 via r2, because preference 5 beats 20"
    why: "Preference is never compared across different prefixes. The more specific route wins outright."
  - text: "Both, load-shared"
    why: "ECMP needs the same prefix, preference and metric. These are two different prefixes."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "r1 has 192.168.2.0/24 at distance 1 and 192.168.2.10/32 at distance 20. Which route carries a packet with destination 192.168.2.10?"
choices:
  - text: "The /32 via r3, because longest prefix match is decided before distance"
    correct: true
    why: "Distance only breaks ties between routes for the exact same prefix length."
  - text: "The /24 via r2, because distance 1 beats 20"
    why: "Distance is never compared across different prefixes. The more specific route wins outright."
  - text: "Both, load-shared"
    why: "ECMP needs the same prefix, distance and metric. These are two different prefixes."
```
<!-- /only -->

```quiz
question: "traceroute to 192.168.2.10 shows 10.0.3.1 at hop 3, although the probes went via r3. What does that tell you?"
choices:
  - text: "r4's reply left by a different interface (toward r2), so the path is asymmetric"
    correct: true
    why: "The Time Exceeded is sourced from the egress interface on the return route. A traceroute address doesn't prove which interface the probe came in on."
  - text: "The probes really went via r2"
    why: "Hop 2 shows 10.0.2.1, r3. Only the reply took the other path."
  - text: "r4 has a duplicate address"
    why: "10.0.3.1 is simply r4's eth1 address; nothing is duplicated."
```

## Part 3 — Recursive next-hop resolution

### The idea

Pointing hundreds of remote service routes at a physical link IP (`10.0.1.1`) ties every route to that single cable. If `r1–r2` fails, every route pointing at `10.0.1.1` breaks even though `r4` is still reachable via `r3`. Instead, point service routes at the remote router's **loopback address** (`10.255.0.4`), which stays up as long as *any* path to `r4` exists.

Because `10.255.0.4` is not directly connected to `r1`, the router cannot ARP for it. Instead, the RIB performs **recursive resolution**: it looks up `10.255.0.4` in its own route table to find the real outgoing interface and neighbor.

### How it works

Recursion happens once in the control plane (RIB), never per packet in the data plane (FIB). The FIB stores the flattened result so forwarding stays a single lookup:

<!-- only: srl -->
```mermaid
flowchart TD
  A["RIB: 10.44.0.0/24 -> next-hop 10.255.0.4"] --> B["Not directly connected: recurse"]
  B --> C["RIB: 10.255.0.4/32 -> next-hop 10.0.1.1"]
  C --> D["Directly connected on e1-1 (10.0.1.0/31)"]
  D --> E["FIB: 10.44.0.0/24 -> egress e1-1, MAC of 10.0.1.1"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart TD
  A["RIB: 10.44.0.0/24 -> next-hop 10.255.0.4"] --> B["Not directly connected: recurse"]
  B --> C["RIB: 10.255.0.4/32 -> next-hop 10.0.1.1"]
  C --> D["Directly connected on eth1 (10.0.1.0/31)"]
  D --> E["FIB: 10.44.0.0/24 -> egress eth1, MAC of 10.0.1.1"]
```
<!-- /only -->

<!-- only: srl -->
Whenever the resolving route (`10.255.0.4/32`) changes, the RIB automatically re-resolves every dependent route. On SR Linux, `resolve` set to `true` lets a `nexthop` resolve through any route in the FIB (this lab's example limits the depth to 2), while `resolve false` allows only a direct route (Nokia). On FRR, `zebra`'s Next-Hop Tracking (NHT) resolves static gateways recursively by default.
<!-- /only -->
<!-- only: frr -->
On FRR, `staticd` registers every gateway with `zebra`'s **NHT**: `zebra` resolves the address against the RIB and tells `staticd` whenever the answer changes, so every dependent route re-resolves automatically. `show ip nht` lists each tracked address and what currently resolves it.
<!-- /only -->

<!-- only: srl -->
```show
title: Recursive route 10.44.0.0/24 resolves via 10.255.0.4/32
text: Simulate shows r1 flattening 10.44.0.0/24 → 10.255.0.4 → 10.0.1.1 so packets forward to r4's service loopback.
simulate:
  - caption: "h1 sends a packet for 10.44.0.1, r4's service loopback. r1's route for 10.44.0.0/24 names next hop 10.255.0.4, which isn't on any of r1's links."
    send:
      - from: h1
        to: r1
        label: "to 10.44.0.1"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 10.44.0.1}
        tag: [Destination IP]
  - caption: "r1 looks up 10.255.0.4 itself and finds 10.255.0.4/32 via 10.0.1.1, r2. The RIB flattens the two lookups into one FIB entry: 10.44.0.0/24 out of e1-1 to 10.0.1.1."
    ports: {r1:e1-1: {text: "10.44/24 → r2", tone: info}}
  - caption: "So the packet goes north, r1 → r2 → r4, and r4 answers because it owns 10.44.0.1."
    send:
      - {path: [r1, r2, r4], label: "10.44.0.1 (via 10.255.0.4 → r2)", color: "#e8590c"}
  - caption: "r4's echo reply comes back to h1 via r2 and r1."
    send:
      - path: [r4, r2, r1, h1]
        label: "ICMP echo reply"
        color: "#c2255c"
        pdu: {proto: ICMP Echo Reply, Source IP: 10.44.0.1, Destination IP: 192.168.1.10}
        tag: [Source IP]
```
<!-- /only -->
<!-- only: frr -->
One switch matters here. `ip nht resolve-via-default` lets NHT resolve a gateway through the default route `0.0.0.0/0`. The FRR documentation says it is on by default in the traditional profile, and every container in this lab has a default route on its management interface `eth0`. A gateway with no real route would then "resolve" out of `eth0` and black-hole traffic. So all four routers start with `no ip nht resolve-via-default` in their configuration: a gateway resolves through a specific route or not at all.
<!-- /only -->

<!-- only: srl -->
**Predict:** What would `r1`'s route table show for `10.44.0.0/24` if you pointed it at `10.255.0.4` *without* a route to `10.255.0.4/32` (or with `resolve false`)?
<!-- /only -->
<!-- only: frr -->
```show
title: Recursive route 10.44.0.0/24 resolves via 10.255.0.4/32
text: Simulate shows r1 flattening 10.44.0.0/24 → 10.255.0.4 → 10.0.1.1 so packets forward to r4's service loopback.
simulate:
  - caption: In the control plane, r1 resolves 10.44.0.0/24 once. Its next hop 10.255.0.4 is not connected, so the RIB looks it up, finds 10.255.0.4/32 via 10.0.1.1 on eth1, and writes "egress eth1, MAC of 10.0.1.1" into the FIB.
  - caption: h1 pings 10.44.0.1. r1 makes a single FIB lookup and the request egresses eth1 toward r2, which forwards it to r4, the owner of the service network.
    send: [{path: [h1, r1, r2, r4], label: "10.44.0.1 (via 10.255.0.4 → r2)", color: "#e8590c", pdu: {proto: IPv4 + ICMP Echo Request, Source IP: "192.168.1.10", Destination IP: "10.44.0.1", r1 egress: "eth1, next hop 10.0.1.1"}, tag: [Destination IP, r1 egress]}]
  - caption: r4 answers. The reply comes back over r2 and r1 to h1. The packet never carried 10.255.0.4; that address only existed in r1's RIB.
    send: [{path: [r4, r2, r1, h1], label: "ICMP echo reply", color: "#c2255c", pdu: {proto: IPv4 + ICMP Echo Reply, Source IP: "10.44.0.1", Destination IP: "192.168.1.10"}, tag: [Source IP]}]
```
<!-- /only -->

<!-- only: srl -->
**Task 3.** On `r1` (SR Linux), add static route `10.255.0.4/32` via `to-r2`, create next-hop-group `to-r4-lo` pointing recursively at `10.255.0.4` (`resolve true`), and bind `10.44.0.0/24` to `to-r4-lo`:
<!-- /only -->
<!-- only: frr -->
**Predict:** What would `r1`'s route table show for `10.44.0.0/24` if you pointed it at `10.255.0.4` *before* adding a route to `10.255.0.4/32`?
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default static-routes route 10.255.0.4/32 admin-state enable
set / network-instance default static-routes route 10.255.0.4/32 next-hop-group to-r2
set / network-instance default next-hop-groups group to-r4-lo admin-state enable
set / network-instance default next-hop-groups group to-r4-lo nexthop 1 ip-address 10.255.0.4 resolve true
set / network-instance default static-routes route 10.44.0.0/24 admin-state enable
set / network-instance default static-routes route 10.44.0.0/24 next-hop-group to-r4-lo
commit now
```
<!-- /only -->
<!-- only: frr -->
**What if there is no route to the gateway?** Try it: add only the service route, then look.
<!-- /only -->

<!-- only: srl -->
Inspect `10.44.0.0/24` on `r1` and ping `10.44.0.1` from `h1`:
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
ip route 10.44.0.0/24 10.255.0.4
end
show ip route 10.44.0.0/24
show ip nht 10.255.0.4
```
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 10.44.0.0/24
```
<!-- /only -->
<!-- only: frr -->
```text
% Network not in table
VRF default:
 Resolve via default: off
10.255.0.4
 unresolved
 Client list: static(fd 70)
```

The route is configured, but `zebra` never received it: `staticd` holds it back until NHT reports the gateway reachable.

**Task 3.** On `r1`, add static route `10.255.0.4/32` via `10.0.1.1` (`r2`), and point `10.44.0.0/24` at `r4`'s loopback `10.255.0.4` (skip the second line if you did the experiment above):

```on:r1
configure terminal
ip route 10.255.0.4/32 10.0.1.1
ip route 10.44.0.0/24 10.255.0.4
end
```

Inspect `10.44.0.0/24` and the tracked next hop on `r1`, and ping `10.44.0.1` from `h1`:

```on:r1
show ip route 10.44.0.0/24
show ip nht 10.255.0.4
```

```text
Routing entry for 10.44.0.0/24
  Known via "static", distance 1, metric 0, best
  Last update 00:00:00 ago
    10.255.0.4 (recursive), weight 1
  *   10.0.1.1, via eth1, weight 1
```

```text
10.255.0.4
 resolved via static, prefix 10.255.0.4/32
 via 10.0.1.1, eth1 (vrf default), weight 1
 Client list: static(fd 70)
```
<!-- /only -->

```bash on:h1
ping -c3 -W1 10.44.0.1
```

<!-- only: srl -->
In `r1`'s output, `10.44.0.0/24` shows `Active: True`, `Next-hop (Type): 10.255.0.4/32 (indirect/static)`, and `Next-hop Interface: ethernet-1/1.0`.

**What if recursion is disabled?** Try setting `resolve false` on `to-r4-lo nexthop 1`, committing, and checking `10.44.0.0/24` — it vanishes from the active route table immediately because `10.255.0.4` is not directly connected. Set `resolve true` and commit again before continuing.

<!-- /only -->
### What happened

<!-- only: srl -->
`static_route_mgr` looked up `10.255.0.4`, matched active static route `10.255.0.4/32`, followed it to `10.0.1.0/31` on `ethernet-1/1.0`, and programmed the flattened FIB entry for `10.44.0.0/24`. SR Linux distinguishes `indirect/local` (resolved via a connected link) from `indirect/static` (resolved recursively via another static route).
<!-- /only -->
<!-- only: frr -->
NHT looked up `10.255.0.4`, matched static route `10.255.0.4/32`, followed it to `10.0.1.1` on `eth1`, and told `staticd` the gateway was reachable. `zebra` then installed `10.44.0.0/24` with two next-hop lines: the configured one, marked `(recursive)`, and the one it resolved to, indented and marked `*` because that is what went into the FIB. The kernel never sees `10.255.0.4`; it only gets `via 10.0.1.1 dev eth1`.
<!-- /only -->

<!-- only: srl -->
```show
title: Recursion is done once, in the RIB
text: Step through r1's route table after Task 3, then with resolve false, then with resolve true again.
simplifies: Two of r1's routes and four of the table's twelve columns; the other routes are left out.
scene:
  type: table
  refs: {"r1: route table": {next hop: "r1: route table"}}
  from: "routing-static Task 3, r1 show ... route-table ipv4-unicast, SR Linux 25.10.1"
tables:
  "r1: route table":
    columns: [prefix, next hop, how it is found, out of, in use (Active)]
    rows:
      - ["10.255.0.4/32", "10.0.1.0/31", "a link (indirect/local)", ethernet-1/1.0, "True"]
      - ["10.44.0.0/24", "10.255.0.4/32", "a route (indirect/static)", ethernet-1/1.0, "True"]
simulate:
  - caption: "r4's loopback 10.255.0.4/32 has a next hop on a link r1 is on, 10.0.1.0/31. One lookup finds the way out. SR Linux calls that indirect/local."
    mark: {"r1: route table": {"10.255.0.4/32": {how it is found: info}}}
  - caption: "The service route 10.44.0.0/24 names 10.255.0.4, which is on none of r1's links. So the RIB looks that address up in its own table, finds the /32, and borrows its exit. SR Linux calls this indirect/static."
    mark: {"r1: route table": {"10.44.0.0/24": {how it is found: info, out of: ok}}}
  - caption: "The lookup was done once, when the route was added. The result goes to the FIB already flattened, so h1's three pings to 10.44.0.1 all get replies."
    mark: {"r1: route table": {"10.44.0.0/24": ok}}
  - caption: "With resolve false, r1 may only use a next hop on a connected subnet. 10.255.0.4 isn't on one, so 10.44.0.0/24 leaves the table. h1's pings now get Destination Net Unreachable from 192.168.1.1."
    tables: {"r1: route table": {del: ["10.44.0.0/24"]}}
  - caption: "Set resolve true and commit, and the route is back, resolved through the /32 as before."
    tables: {"r1: route table": {set: [["10.44.0.0/24", "10.255.0.4/32", "a route (indirect/static)", ethernet-1/1.0, "True"]]}}
    mark: {"r1: route table": {"10.44.0.0/24": ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Recursion is done once, in the RIB
text: r1 resolves 10.44.0.0/24 after Task 3, and in the experiment before it.
tables:
  "r1: routes":
    columns: [prefix, next hop, egress, active]
    rows: [["10.255.0.4/32", "10.0.1.1", eth1, "yes"], ["10.44.0.0/24", "10.255.0.4", "eth1 (resolved)", "yes"]]
simulate:
  - caption: 10.255.0.4 isn't on a connected subnet, so the RIB looks it up, finds the /32 via 10.0.1.1 on eth1, and writes the flattened result into the FIB. Packets need only one lookup.
    send: [{path: [h1, r1, r2, r4], label: "dst 10.44.0.1", color: "#e8590c"}]
  - caption: Without the /32, Next-Hop Tracking reports 10.255.0.4 unresolved, so staticd never hands the route to zebra and the pings fail.
    tables: {"r1: routes": {set: [["10.44.0.0/24", "10.255.0.4", "unresolved", "no"]]}}
    send: [{from: h1, to: r1, label: "dst 10.44.0.1", color: "#c92a2a", drop: "no active route"}]
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: four kinds of static next hop, and how recursion goes wrong</summary>

A static route can say where to go in four ways, and each behaves differently when things change.

| Next hop given as | Example meaning | How it's resolved | Catch |
|---|---|---|---|
| An address on a connected subnet | "via 10.0.1.1" | One lookup finds the connected `/31` | Fails over only when that subnet goes away |
| An address further away | "via 10.255.0.4" | Recursive: a second lookup finds the real exit | Follows whatever route covers the address, which may not be the one you meant |
| An interface only | "out of eth1" | No lookup; the destination itself is ARPed for | On Ethernet the router ARPs for *every* destination, so it only works if the neighbor answers ARP for addresses it doesn't own (proxy ARP) |
| A discard | "blackhole" or "reject" | No next hop; the packet is dropped | `reject` sends ICMP Unreachable, `blackhole` is silent; used to anchor a summary and stop loops |

Recursion has three classic failure modes:

- **Resolving through the wrong route.** If the specific route to the next hop disappears, a
  broader one (a summary, or the default route) may still cover it. The static route stays up but
<!-- only: srl -->
  now points down an unexpected path. On FRR routers, `ip nht resolve-via-default` controls whether the
  default route may be used for this.
<!-- /only -->
<!-- only: frr -->
  now points down an unexpected path. FRR's `ip nht resolve-via-default` controls whether the
  default route may be used for this; Part 3 shows why this lab turns it off.
<!-- /only -->
- **Resolving through itself.** A route `10.0.0.0/8 via 10.1.1.1`, where only that `/8` covers
  `10.1.1.1`, would point at itself, so it has no usable next hop.
- **Hiding a failure.** A recursive route fails over only when its next hop becomes unreachable. If
  the next hop is still reachable by another path but no longer forwards your traffic correctly,
  the route stays up.

</details>

> **Think about it:** Why must a router guard against recursion loops? What happens if route A resolves via prefix B and route B resolves back via prefix A?

<!-- only: srl -->
```quiz
question: "Why point 10.44.0.0/24 at r4's loopback 10.255.0.4 rather than at 10.0.1.1?"
choices:
  - text: "The loopback stays reachable while any path to r4 exists, and changing the one /32 re-resolves every route that depends on it"
    correct: true
    why: "That's exactly what happens in Part 5: re-pointing 10.255.0.4/32 moves 10.44.0.0/24 onto ECMP without editing it."
  - text: "Loopback addresses forward packets faster"
    why: "Forwarding speed is the same; the FIB stores the flattened result either way."
  - text: "Because r1 can ARP for 10.255.0.4 directly"
    why: "It can't: 10.255.0.4 is not on a connected subnet, which is why recursion is needed."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why point 10.44.0.0/24 at r4's loopback 10.255.0.4 rather than at 10.0.1.1?"
choices:
  - text: "The loopback stays reachable while any path to r4 exists, and changing the one /32 re-resolves every route that depends on it"
    correct: true
    why: "That's exactly what happens in Part 5: adding a next hop to 10.255.0.4/32 moves 10.44.0.0/24 onto ECMP without editing it."
  - text: "Loopback addresses forward packets faster"
    why: "Forwarding speed is the same; the FIB stores the flattened result either way."
  - text: "Because r1 can ARP for 10.255.0.4 directly"
    why: "It can't: 10.255.0.4 is not on a connected subnet, which is why recursion is needed."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "When does r1 do the recursive lookup for 10.44.0.0/24?"
choices:
  - text: "In the control plane, when the route or the route it resolves through changes; the FIB holds the result"
    correct: true
    why: "Recursion per packet would be slow. The RIB flattens it once and updates it when 10.255.0.4/32 changes."
  - text: "For every packet, in the forwarding hardware"
    why: "The FIB stores the resolved egress and MAC, so forwarding is a single lookup."
  - text: "Only once, at boot"
    why: "The RIB re-resolves dependent routes whenever the resolving route changes."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "When does r1 do the recursive lookup for 10.44.0.0/24?"
choices:
  - text: "In the control plane, when the route or the route it resolves through changes; the FIB holds the result"
    correct: true
    why: "Recursion per packet would be slow. NHT tracks 10.255.0.4 and re-resolves the route when 10.255.0.4/32 changes."
  - text: "For every packet, in the forwarding hardware"
    why: "The FIB stores the resolved egress and MAC, so forwarding is a single lookup."
  - text: "Only once, at boot"
    why: "The RIB re-resolves dependent routes whenever the resolving route changes."
```
<!-- /only -->

<!-- only: srl -->
## Part 4 — Floating static routes and backup next-hop groups
<!-- /only -->
<!-- only: frr -->
## Part 4 — Floating static routes
<!-- /only -->

### The idea

<!-- only: srl -->
When two paths reach the **exact same prefix** — a primary link and a standby backup — only the primary should carry traffic while it is healthy. In routing (RFC 1812 §5.2.4.4), you rank competing routes for the same prefix by **administrative distance (AD)** (FRR) or **preference** (SR Linux). Lower numbers win.
<!-- /only -->
<!-- only: frr -->
When two paths reach the **exact same prefix** — a primary link and a standby backup — only the primary should carry traffic while it is healthy. In routing (RFC 1812 §5.2.4.4), you rank competing routes for the same prefix by **administrative distance (AD)**. Lower numbers win.
<!-- /only -->

### How it works

<!-- only: srl -->
SR Linux and FRR build static backup paths differently, though both keep the backup out of active forwarding until the primary fails:
<!-- /only -->
<!-- only: frr -->
FRR's `staticd` accepts several `ip route` lines for the same prefix with different distances (default `1`). `zebra` keeps all of them in the RIB, but only the lowest distance enters the kernel FIB. The higher-distance **floating static route** takes over when the primary's next hop stops resolving — for example when its interface goes down.
<!-- /only -->

```mermaid
flowchart TD
  A["Primary: 192.168.1.0/24 via r2 (AD 1)"] --> C[RIB holds both]
  B["Backup: 192.168.1.0/24 via r3 (AD 50)"] --> C
  C --> D["FIB installs primary only"]
  D -. "primary link down" .-> E["Promote backup via r3"]
```

<!-- only: srl -->
- **FRR (`staticd` + `zebra`):** Accepts multiple `ip route` lines for the same prefix with different distances (default `1`). Both live in the RIB, but only the lowest distance enters the kernel FIB; the higher-distance **floating static route** takes over if the primary drops.
- **SR Linux (`static_route_mgr`):** A static route such as `192.168.2.0/24` is configured by its `prefix` and must point at a next-hop group (Nokia). SR Linux's `preference` ranks routes for the same prefix across sources: `0` local, `5` static, `10` OSPF, `170` BGP. Here the lab uses a **`backup-next-hop-group`** attached to the primary `next-hop-group`, which the router uses only when all primary next hops are unusable.

```show
title: Floating static (FRR) and backup next-hop group (SR Linux)
text: Primary path stays in the FIB; backup waits in the RIB / backup next-hop group and takes over if the primary link fails.
simulate:
  - caption: "r4 has two static routes for 192.168.1.0/24: via r2 at distance 1 and via r3 at distance 50. The RIB keeps both, but only the best, via r2, goes into the FIB, so traffic for h1's LAN leaves north."
    send:
      - {path: [r4, r2, r1], label: "Primary: AD 1 via r2 (in FIB)", color: "#2b8a3e"}
    ports: {r4:eth1: {text: "FIB · AD 1", tone: ok}, r4:eth2: {text: "RIB only · AD 50", tone: muted}}
  - caption: "On SR Linux, r1 does the same job differently. It can't hold two static routes for one prefix, so it puts the r3 path in a backup next-hop group, programmed in advance but unused."
    ports: {r1:e1-2: {text: "backup group", tone: muted}}
  - caption: "If the r2–r4 link fails, r4 drops the distance-1 route and installs the floating one from the RIB. Traffic now leaves via r3."
    links: {r4:eth1: down}
    send:
      - {path: [r4, r3, r1], label: "Floating backup: AD 50 via r3", color: "#1c7ed6"}
    ports: {r4:eth1: {text: down, tone: bad}, r4:eth2: {text: "FIB · AD 50", tone: ok}}
```

```show
title: The waiting route, before and after the r2–r4 link fails
text: Step through r4's RIB and FIB, and r1's next-hop group, after Task 4.
simplifies: The routes for one prefix on each router, and three columns of each; timestamps are left out.
scene:
  type: table
  from: "routing-static Task 4, r4 show ip route and ip route (FRR 10.4), r1 route-table (SR Linux)"
tables:
  "r4: RIB for 192.168.1.0/24":
    columns: [next hop, distance, state]
    rows:
      - ["10.0.3.0 (r2), eth1", "1", "best, in the FIB (*)"]
      - ["10.0.4.0 (r3), eth2", "50", "waiting"]
  "r4: FIB (Linux ip route)":
    columns: [prefix, sent via]
    rows: [["192.168.1.0/24", "10.0.3.0 dev eth1"]]
  "r1: 192.168.2.0/24":
    columns: [path, next hop, out of]
    rows:
      - [primary, "10.0.1.0/31", ethernet-1/1.0]
      - [backup group, "10.0.2.0/31", ethernet-1/2.0]
simulate:
  - caption: "r4's RIB holds both static routes. Distance 1 is best, so only it is in the kernel's FIB. The distance-50 route waits."
    mark: {"r4: RIB for 192.168.1.0/24": {"10.0.3.0 (r2), eth1": ok, "10.0.4.0 (r3), eth2": muted}}
  - caption: "SR Linux can't hold two static routes for one prefix. r1 lists the r3 path in the Backup Next-hop columns of the same route instead."
    mark: {"r1: 192.168.2.0/24": {backup group: info}}
  - caption: "The r2–r4 link goes down. r4 removes the distance-1 route, the distance-50 route becomes best, and the FIB now sends via 10.0.4.0 dev eth2."
    tables:
      "r4: RIB for 192.168.1.0/24": {del: ["10.0.3.0 (r2), eth1"], set: [["10.0.4.0 (r3), eth2", "50", "best, in the FIB (*)"]]}
      "r4: FIB (Linux ip route)": {set: [["192.168.1.0/24", "10.0.4.0 dev eth2"]]}
    mark: {"r4: RIB for 192.168.1.0/24": {"10.0.4.0 (r3), eth2": ok}}
  - caption: "The link comes back. Distance 1 is best again, and the floating route goes back to waiting."
    tables:
      "r4: RIB for 192.168.1.0/24": {set: [["10.0.3.0 (r2), eth1", "1", "best, in the FIB (*)"], ["10.0.4.0 (r3), eth2", "50", "waiting"]]}
      "r4: FIB (Linux ip route)": {set: [["192.168.1.0/24", "10.0.3.0 dev eth1"]]}
    mark: {"r4: RIB for 192.168.1.0/24": {"10.0.3.0 (r2), eth1": ok, "10.0.4.0 (r3), eth2": muted}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Floating static route
text: Primary path stays in the FIB; the backup waits in the RIB and takes over if the primary link fails.
tables:
  "r4: 192.168.1.0/24 (after Task 4)":
    columns: [next hop, distance, in FIB]
    rows: [["10.0.3.0 (r2)", "1", "yes"], ["10.0.4.0 (r3)", "50", "no, RIB only"]]
simulate:
  - caption: While the r2 path is healthy, only the distance-1 route is in r4's FIB, so traffic for 192.168.1.0/24 egresses eth1 toward r2.
    send: [{path: [r4, r2, r1], label: "Primary: AD 1 via r2 (in FIB)", color: "#2b8a3e"}]
  - caption: The r2–r4 link fails. r4's next hop 10.0.3.0 stops resolving, the distance-1 route leaves the FIB, and the distance-50 route takes its place. Traffic now egresses eth2 toward r3.
    links: {r4:eth1: down}
    tables: {"r4: 192.168.1.0/24 (after Task 4)": {set: [["10.0.3.0 (r2)", "1", "no, unresolved"], ["10.0.4.0 (r3)", "50", "yes"]]}}
    send: [{path: [r4, r3, r1], label: "Floating backup: AD 50 via r3", color: "#1c7ed6"}]
```
<!-- /only -->

**Predict:** After adding `ip route 192.168.1.0/24 10.0.4.0 50` on `r4`, how many entries for `192.168.1.0/24` appear in FRR's `show ip route` (RIB) versus Linux's `ip route show` (FIB)?

<!-- only: srl -->
**Task 4.** On `r4` (FRR), add a floating static route for `192.168.1.0/24` via `r3` (`10.0.4.0`) with distance `50`. On `r1` (SR Linux), attach `backup-next-hop-group to-r3` to `to-r2`:
<!-- /only -->
<!-- only: frr -->
**Task 4.** On `r4`, add a floating static route for `192.168.1.0/24` via `r3` (`10.0.4.0`) with distance `50`. On `r1`, do the mirror image: a floating `192.168.2.0/24` via `r3` (`10.0.2.1`) with distance `50`:
<!-- /only -->

```on:r4
configure terminal
ip route 192.168.1.0/24 10.0.4.0 50
end
```

```vendors
ios-xe:
  cmd: ip route 192.168.1.0 255.255.255.0 10.0.4.0 50
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_iri-iprouting.html
junos:
  cmd: set routing-options static route 192.168.1.0/24 qualified-next-hop 10.0.4.0 preference 50
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html
```

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default next-hop-groups group to-r2 backup-next-hop-group to-r3
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
ip route 192.168.2.0/24 10.0.2.1 50
end
```
<!-- /only -->

<!-- only: srl -->
Compare `r4`'s RIB against its Linux FIB, and inspect `r1`'s route table:
<!-- /only -->
<!-- only: frr -->
Compare `r4`'s RIB against its Linux FIB:
<!-- /only -->

```on:r4
show ip route 192.168.1.0/24
```

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```bash on:r4
ip route show 192.168.1.0/24
```
<!-- /only -->

<!-- only: srl -->
On `r4`, the RIB holds **both** routes, with only distance `1` marked `best` and `*`:
<!-- /only -->
<!-- only: frr -->
The RIB holds **both** routes, with only distance `1` marked `best` and `*`:
<!-- /only -->

<!-- only: srl -->
```text
Routing entry for 192.168.1.0/24
  Known via "static", distance 1, metric 0, best
  * 10.0.3.0, via eth1, weight 1

Routing entry for 192.168.1.0/24
  Known via "static", distance 50, metric 0
    10.0.4.0, via eth2, weight 1
```
<!-- /only -->
<!-- only: frr -->
```text
Routing entry for 192.168.1.0/24
  Known via "static", distance 50, metric 0
  Last update 00:00:00 ago
    10.0.4.0, via eth2, weight 1

Routing entry for 192.168.1.0/24
  Known via "static", distance 1, metric 0, best
  Last update 00:00:11 ago
  * 10.0.3.0, via eth1, weight 1
```
<!-- /only -->

<!-- only: srl -->
In `r4`'s Linux shell (`ip route show 192.168.1.0/24`), only the winning FIB entry exists:
<!-- /only -->
<!-- only: frr -->
In the Linux FIB, only the winning entry exists:
<!-- /only -->

<!-- only: srl -->
```text
192.168.1.0/24 nhid 28 via 10.0.3.0 dev eth1 proto 196 metric 20
```
<!-- /only -->
<!-- only: frr -->
```text
192.168.1.0/24 nhid 25 via 10.0.3.0 dev eth1 proto 196 metric 20
```
<!-- /only -->

<!-- only: srl -->
On `r1`, the route table now fills in both the primary columns (`ethernet-1/1.0`) and the **Backup Next-hop** columns (`ethernet-1/2.0`).
<!-- /only -->
<!-- only: frr -->
**What if the primary link drops?** Right-click `r1–r2` in the topology and choose **Take link down** (or run `labctl link routing-static-frr r1:eth1 down`), then look at `r1` and trace from `h1`:
<!-- /only -->

<!-- only: srl -->
**What if the primary link drops?** Right-click `r1–r2` in the topology and choose **Take link down** (or run `labctl link routing-static r1:e1-1 down`). Then run `traceroute -n -q1 -w1 192.168.2.1` on `h1` and watch `r1` flip to `r3`: hop 2 becomes `10.0.2.1`.
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 192.168.2.0/24
```
<!-- /only -->

<!-- only: srl -->
The hops after it show `*`, because the return path is a separate decision. `r4` still sends traffic for `192.168.1.0/24` to `r2` (its own link to `r2` is up, so its distance-1 route stays best), and `r2` has lost its link to `r1`. `r4`'s floating route only takes over when `r4`'s own link to `r2` fails, as the card below shows. Bring `r1–r2` back up before continuing.
<!-- /only -->
<!-- only: frr -->
```bash on:h1
traceroute -n -q1 -w1 -m4 192.168.2.1
```

```text
Routing entry for 192.168.2.0/24
  Known via "static", distance 50, metric 0, best
  Last update 00:01:02 ago
  * 10.0.2.1, via eth2, weight 1
```

```text
traceroute to 192.168.2.1 (192.168.2.1), 4 hops max, 60 byte packets
 1  192.168.1.1  0.045 ms
 2  10.0.2.1  0.019 ms
 3  *
 4  *
```

`r1` flipped to `r3` (hop 2 is now `10.0.2.1`), so the outbound half works. Hop 3 stays silent: `r4` still answers via `r2`, its primary, because `r4`'s own link to `r2` never went down — and `r2` can no longer reach `r1`. Bring `r1–r2` back up before continuing (`labctl link routing-static-frr r1:eth1 up`).
<!-- /only -->

### What happened

<!-- only: srl -->
On `r4`, the RIB holds every candidate route (distance `1` and `50`), while the FIB holds only the best path (`10.0.3.0`). On `r1`, pre-programming `backup-next-hop-group to-r3` lets the router switch paths by flipping one pointer inside `to-r2`.
<!-- /only -->
<!-- only: frr -->
On both edges, the RIB holds every candidate route (distance `1` and `50`), while the FIB holds only the best path. When `eth1` went down on `r1`, NHT reported `10.0.1.1` unreachable, the distance-1 route left the FIB, and the distance-50 route took its place.
<!-- /only -->

<!-- only: srl -->
```show
title: The primary link fails and the backup takes over
text: After Task 4, r4 has 192.168.1.0/24 via r2 (distance 1) and via r3 (distance 50).
tables:
  "r4: 192.168.1.0/24":
    columns: [next hop, distance, in FIB]
    rows: [["10.0.3.0 (r2)", "1", "yes"], ["10.0.4.0 (r3)", "50", "no"]]
simulate:
  - caption: Return traffic for h1 egresses eth1 toward r2. The distance-50 route waits in the RIB.
    send: [{path: [h2, r4, r2, r1, h1], label: "dst 192.168.1.10", color: "#c2255c"}]
  - caption: The r2–r4 link goes down. eth1 loses carrier, the distance-1 route becomes unusable, and zebra installs the floating route.
    links: {r4:eth1: down}
    ports: {r4:eth1: {text: down, tone: bad}}
    tables: {"r4: 192.168.1.0/24": {set: [["10.0.3.0 (r2)", "1", "no (link down)"], ["10.0.4.0 (r3)", "50", "yes"]]}}
  - caption: Return traffic now egresses eth2 toward r3.
    send: [{path: [h2, r4, r3, r1, h1], label: "dst 192.168.1.10", color: "#2b8a3e"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: r1's primary link fails, and only half the path follows
text: After Task 4, r1 has 192.168.2.0/24 via r2 (distance 1) and via r3 (distance 50). The r1–r2 link goes down.
tables:
  "r1: 192.168.2.0/24":
    columns: [next hop, distance, in FIB]
    rows: [["10.0.1.1 (r2)", "1", "yes"], ["10.0.2.1 (r3)", "50", "no"]]
simulate:
  - caption: eth1 loses carrier. NHT reports 10.0.1.1 unreachable, the distance-1 route leaves the FIB, and zebra installs the floating route.
    links: {r1:eth1: down}
    tables: {"r1: 192.168.2.0/24": {set: [["10.0.1.1 (r2)", "1", "no (unreachable)"], ["10.0.2.1 (r3)", "50", "yes"]]}}
  - caption: h1's traffic now egresses eth2 toward r3, so traceroute hop 2 is 10.0.2.1.
    send: [{path: [h1, r1, r3, r4], label: "dst 192.168.2.1", color: "#2b8a3e"}]
  - caption: r4's own link to r2 never went down, so r4 still sends replies to r2, which can no longer reach r1. Hop 3 stays silent.
    send: [{path: [r4, r2], label: "dst 192.168.1.10", color: "#c92a2a", drop: "r2: r1 link down"}]
```
<!-- /only -->

<!-- only: srl -->
Static failover has one major blind spot. Suppose `r2` freezes, or loses its other link, while `r4 eth1` stays electrically up (for example across a switch). A plain floating static route then **never fails over**, because the local interface never drops. That is why `routing-bfd` pairs static routes with BFD.
<!-- /only -->
<!-- only: frr -->
The return path shows static failover's blind spot: a floating static route only reacts to what the local router can see. `r4`'s link to `r2` stayed up, so `r4` kept sending into a path that was broken one hop further on. The same happens if `r2` freezes while `r4 eth1` stays electrically up (for example across a switch). That is why `routing-bfd-frr` pairs static routes with BFD.
<!-- /only -->

```show
title: The blind spot - r2 hangs but r4's port stays up
text: Imagine a switch between r2 and r4. r2's software freezes; the switch keeps r4's eth1 up.
simulate:
  - caption: r4's eth1 still has carrier, so the distance-1 route stays in the FIB. Every return packet egresses eth1 toward a router that no longer forwards.
    ports: {r4:eth1: {text: "up (r2 frozen)", tone: warn}}
    send: [{path: [h2, r4, r2], label: "dst 192.168.1.10", color: "#c92a2a", drop: "r2 frozen"}]
  - caption: The floating route via r3 never takes over, because nothing told r4 the path was dead. Bidirectional Forwarding Detection (BFD) in the next lab closes this gap.
```

<details class="deeper"><summary>Going deeper: what makes a floating static fail over, and what doesn't</summary>

A floating static takes over only when the primary route leaves the RIB. For a static route, the
router removes it in exactly these cases:

1. The **egress interface goes down** (loss of carrier, or an administrative shutdown).
2. The **next hop stops resolving**: no route covers the next-hop address any more. For a next hop
   on a connected `/31`, that only happens when the interface itself goes down.
3. The route is **removed from the configuration**, or a liveness check attached to it (BFD, in the
   next lab) reports the path dead.

Nothing else removes it. A failed ARP or ND entry does not, an unanswered ping does not, and a
neighbor that has stopped forwarding while its port stays up does not. That's the blind spot the
show card above draws.

Three production details follow from the same rule:

- **Distance 255 means "never install".** RFC 1812 §5.2.4.4 reserves it, and FRR follows that: a
  static route with distance 255 is kept in the configuration but never used.
- **The backup must not depend on the primary.** If the floating route's next hop resolves through
  the same link that failed, it fails with it. Point it at a neighbor on a different link, as Task
  4 does.
- **Fail-back is immediate.** When the primary returns, the lower distance wins again at once. A
  flapping primary drags traffic back and forth with it; a static route has no damping of its own.

</details>

<!-- only: srl -->
> **Think about it:** Suppose `r4–r2` crosses an Ethernet switch and `r2`'s software hangs while the switch port stays up. What happens to traffic using `r4`'s floating static route?
<!-- /only -->
<!-- only: frr -->
> **Think about it:** Without `no ip nht resolve-via-default`, what would `r1` have done with `10.0.1.1` when `eth1` went down — and would the floating route ever have taken over?
<!-- /only -->

```quiz
question: "On r4, how many entries for 192.168.1.0/24 do the RIB (show ip route) and the kernel FIB (ip route show) hold after Task 4?"
choices:
  - text: "Two in the RIB, one in the FIB"
    correct: true
    why: "The RIB keeps the losing distance-50 route ready. Only the winner is programmed into the FIB."
  - text: "Two in both"
    why: "Two FIB entries would mean ECMP. Different distances mean only one wins."
  - text: "One in both; the backup is stored nowhere until it's needed"
    why: "The backup lives in the RIB so it can be promoted at once."
```

<!-- only: srl -->
```quiz
question: "Why can't SR Linux use two static routes for 192.168.2.0/24 with different preferences, as FRR does?"
choices:
  - text: "SR Linux keys each static route by its prefix, so it uses a backup-next-hop-group on the primary group instead"
    correct: true
    why: "One route per prefix; the failover sits inside the next-hop group, so the router swaps the primary group for the backup group."
  - text: "SR Linux has no way to fail over static routes"
    why: "It does, through backup-next-hop-group, as Task 4 shows."
  - text: "Because preference only applies to dynamic protocols"
    why: "Static routes have preference 5 on SR Linux. The limit is the one-route-per-prefix key."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "When r1's eth1 went down, what made the floating route take over?"
choices:
  - text: "NHT reported 10.0.1.1 unreachable, so the distance-1 route left the FIB and the distance-50 route was installed"
    correct: true
    why: "Floating statics react to what the local router can see: here, its own link going down."
  - text: "r2 sent r1 a message saying the path was down"
    why: "Static routes have no protocol; nothing is sent between the routers."
  - text: "An operator had to delete the primary route"
    why: "The RIB promotes the next candidate automatically."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "r2 freezes while r4's eth1 stays up across a switch. What does the floating static route on r4 do?"
choices:
  - text: "Nothing: the primary route stays installed because the interface never went down, so traffic is black-holed"
    correct: true
    why: "Static routes only react to local link state. BFD adds a real liveness check."
  - text: "It takes over within a few seconds"
    why: "Nothing triggers it. The primary route is still valid as far as r4 can tell."
  - text: "r4 sends ARP requests and fails over when they go unanswered"
    why: "ARP entries expire slowly and don't remove routes. Static routes don't track neighbor reachability."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "With r1–r2 down, why does traceroute hop 3 stay silent even though r1 failed over?"
choices:
  - text: "r4's link to r2 is still up, so r4 keeps its primary route and sends replies into r2, which can't reach r1"
    correct: true
    why: "Static routes only react to local link state. BFD in the next lab adds a real liveness check."
  - text: "r3 drops traceroute probes"
    why: "Hop 2 is r3 answering; probes pass it fine. The replies are what's lost."
  - text: "r4 has no route to h1 at all"
    why: "It has one, via r2; that's the problem."
```
<!-- /only -->

## Part 5 — Equal-Cost Multi-Path (ECMP) static routes

### The idea

When two routes to the same prefix tie on prefix length, administrative distance, and metric, RFC 1812 §5.2.4 lets the router install **both** in the FIB at once. That is **ECMP**: active/active bandwidth across parallel links (`r1–r2–r4` and `r1–r3–r4`) with instant resilience.

### How it works

Alternating packets 1-2-1-2 across links (per-packet round-robin) hurts TCP throughput. Paths with different latencies can deliver packets out of order, which RFC 2991 §2 lists as detrimental to performance.

Instead, routers use **per-flow hashing** (RFC 2991 §4). They hash a packet's flow fields: source and destination IP and, depending on the configuration, the protocol and the TCP or User Datagram Protocol (UDP) ports. Every packet of one flow then stays on one link, while different flows spread across all the links.

Per-packet splitting has more problems than reordering, and RFC 2991 lists them. Parallel paths may have different Maximum Transmission Units (MTUs), so the path MTU "can change on a packet-by-packet basis, negating the usefulness of path MTU discovery".

And debugging tools such as ping and traceroute become "much less reliable in the presence of multiple paths and may even present completely wrong results" ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)). Keeping each flow on one link gives each flow one steady path MTU.

<!-- only: srl -->
- **SR Linux:** Adding multiple `nexthop` entries to one `next-hop-group` creates an ECMP group. Any recursive route resolving through it inherits all ECMP paths automatically.
- **FRR:** Adding two `ip route` lines for the same prefix with the same distance and metric merges them into one multipath route in `zebra` and the Linux FIB.
<!-- /only -->
<!-- only: frr -->
On FRR, two `ip route` lines for the same prefix with the same distance merge into one multipath route in `zebra`. `zebra` hands the kernel a **next-hop group**: one object (`nhid`) holding both next hops, which every route using that pair shares. A recursive route that resolves through a multipath route inherits all its paths.

```show
title: Active/active ECMP across north (r2) and south (r3)
text: After Task 5, loopback prefixes 10.255.0.4/32 and 10.255.0.1/32 — plus recursive 10.44.0.0/24 — carry two equal-cost next hops across the diamond.
tables:
  "r1: 10.255.0.4/32 (after Task 5)":
    columns: [next hop, egress]
    rows: [["10.0.1.1 (r2)", eth1], ["10.0.2.1 (r3)", eth2]]
simulate:
  - caption: Flow A's hash picks eth1, so all its packets egress toward r2. Flow B has a different source, hashes to eth2, and takes r3. Both links carry traffic at once.
    send:
      - {path: [r1, r2, r4], label: "Flow A (north via r2)", color: "#e8590c"}
      - {path: [r1, r3, r4], label: "Flow B (south via r3)", at: 0.4, color: "#1c7ed6"}
  - caption: r4 has its own equal-cost pair for 10.255.0.1/32 and hashes the replies independently. Here they happen to come back the way they went, but nothing forces that.
    send:
      - {path: [r4, r2, r1], label: "Return A (via r2)", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "Return B (via r3)", at: 0.4, color: "#2b8a3e"}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: L3 vs L4 ECMP hashing in Linux</summary>

Linux defaults to L3-only hashing (`net.ipv4.fib_multipath_hash_policy = 0`), which hashes only source and destination IP. Two hosts opening 100 parallel TCP connections between the same IP pair will all land on one link unless you set `fib_multipath_hash_policy = 1` (L4 5-tuple hashing, including ports).

The kernel's IPv4 hash policies, set with `sysctl` (IPv6 has the same knob, `net.ipv6.fib_multipath_hash_policy`):

| Policy | Fields hashed | Typical use |
|---|---|---|
| `0` (default) | Layer 3: source and destination address | Many hosts talking to many hosts |
| `1` | Source and destination address, protocol, source and destination port | Few hosts, many connections |
| `2` | The inner packet's addresses when the kernel can see an inner IP header, otherwise the outer ones | Routers carrying tunnels such as Generic Routing Encapsulation (GRE) between two fixed endpoints |
| `3` | A custom set chosen with `fib_multipath_hash_fields` | Fine tuning |

Once the hash is computed, the kernel maps it onto a next hop by **hash-threshold** (RFC 2992): the
hash range is cut into one slice per next hop, so removing a path disturbs fewer flows than a plain modulo-N hash does (RFC 2992). FRR prints a `weight` for each next hop in an ECMP group (`weight 1` on both lines here).

Two things ECMP never does: it doesn't split one flow across links (a single large transfer uses one
link only), and it doesn't look at load. A link that is already full still gets its share of new
flows. Hash **polarization** is the case where every router in a chain makes the same choice because it hashes
the same fields the same way.


**Who made the case against per-packet splitting.** RFC 2991, on the problems of splitting traffic across paths, was written by D. Thaler of Microsoft and C. Hopps of NextHop Technologies in November 2000 ([RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html)).

</details>

<!-- only: srl -->
```show
title: Active/active ECMP across north (r2) and south (r3)
text: After Task 5, loopback prefixes 10.255.0.4/32 and 10.255.0.1/32 — plus recursive 10.44.0.0/24 — carry two equal-cost next hops across the diamond.
simulate:
  - caption: "After Task 5, r1 has two equal-cost next hops for 10.255.0.4/32: north via r2 and south via r3. It hashes each flow's addresses and ports, and flow A lands on r2."
    send:
      - {path: [r1, r2, r4], label: "Flow A (north via r2)", color: "#e8590c"}
  - caption: "Flow B has different ports, so it hashes onto r3. Both links carry traffic at once, and each flow stays on its own path, so its packets stay in order."
    send:
      - {path: [r1, r3, r4], label: "Flow B (south via r3)", color: "#1c7ed6"}
  - caption: "r4 has two next hops back toward 10.255.0.1/32 too, and hashes the replies on its own. Here return A comes via r2 and return B via r3."
    send:
      - {path: [r4, r2, r1], label: "Return A (via r2)", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "Return B (via r3)", color: "#2b8a3e", at: 0.4}
```
<!-- /only -->
<!-- only: frr -->
**Predict:** When you add a second, equal-distance next hop to `10.255.0.4/32` on `r1`, what happens to the recursive route `10.44.0.0/24` (from Task 3) even though you do not edit `10.44.0.0/24`?
<!-- /only -->

<!-- only: srl -->
**Predict:** When you repoint `10.255.0.4/32` on `r1` from single-path `to-r2` to two-path ECMP group `to-r2-r3`, what happens to the recursive route `10.44.0.0/24` (from Task 3) even though you do not edit `10.44.0.0/24`?
<!-- /only -->
<!-- only: frr -->
**Task 5.** On `r1`, add a second static route for `10.255.0.4/32` via `10.0.2.1` (`r3`) with the default distance. On `r4`, install equal-cost static routes for `10.255.0.1/32` via `10.0.3.0` and `10.0.4.0`:
<!-- /only -->

<!-- only: srl -->
**Task 5.** On `r1` (SR Linux), create ECMP next-hop-group `to-r2-r3` containing `10.0.1.1` and `10.0.2.1`, and repoint `10.255.0.4/32` to `to-r2-r3`. On `r4` (FRR), install equal-cost static routes for `10.255.0.1/32` via `10.0.3.0` and `10.0.4.0`:

```on:r1
enter candidate
set / network-instance default next-hop-groups group to-r2-r3 admin-state enable
set / network-instance default next-hop-groups group to-r2-r3 nexthop 1 ip-address 10.0.1.1
set / network-instance default next-hop-groups group to-r2-r3 nexthop 2 ip-address 10.0.2.1
set / network-instance default static-routes route 10.255.0.4/32 next-hop-group to-r2-r3
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
ip route 10.255.0.4/32 10.0.2.1
end
```
<!-- /only -->

```on:r4
configure terminal
ip route 10.255.0.1/32 10.0.3.0
ip route 10.255.0.1/32 10.0.4.0
end
```

```vendors
ios-xe:
  cmd: |
    ip route 10.255.0.1 255.255.255.255 10.0.3.0
    ip route 10.255.0.1 255.255.255.255 10.0.4.0
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_iri-iprouting.html
junos:
  cmd: set routing-options static route 10.255.0.1/32 next-hop [ 10.0.3.0 10.0.4.0 ]
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html
```

<!-- only: srl -->
Inspect both `10.255.0.4/32` and `10.44.0.0/24` on `r1`, and `10.255.0.1/32` on `r4`:
<!-- /only -->
<!-- only: frr -->
Inspect both `10.255.0.4/32` and `10.44.0.0/24` on `r1`, then the kernel's view:
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 10.255.0.4/32
show network-instance default route-table ipv4-unicast prefix 10.44.0.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 10.255.0.4/32
show ip route 10.44.0.0/24
```
<!-- /only -->

<!-- only: srl -->
```on:r4
show ip route 10.255.0.1/32
```
<!-- /only -->
<!-- only: frr -->
```text
Routing entry for 10.255.0.4/32
  Known via "static", distance 1, metric 0, best
  Last update 00:00:00 ago
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1

Routing entry for 10.44.0.0/24
  Known via "static", distance 1, metric 0, best
  Last update 00:00:00 ago
    10.255.0.4 (recursive), weight 1
  *   10.0.1.1, via eth1, weight 1
  *   10.0.2.1, via eth2, weight 1
```
<!-- /only -->

<!-- only: srl -->
On `r1`, both `10.255.0.4/32` and **`10.44.0.0/24`** now list both `ethernet-1/1.0` and `ethernet-1/2.0`. On `r4`, both the RIB and the Linux FIB (`ip route show 10.255.0.1`) show two active next hops:
<!-- /only -->
<!-- only: frr -->
```bash on:r1
ip route show 10.44.0.0/24
ip route show 10.255.0.4
ip nexthop show | grep -v eth0
```
<!-- /only -->

<!-- only: srl -->
```text
Routing entry for 10.255.0.1/32
  Known via "static", distance 1, metric 0, best
  * 10.0.3.0, via eth1, weight 1
  * 10.0.4.0, via eth2, weight 1
```
<!-- /only -->
<!-- only: frr -->
```text
10.44.0.0/24 nhid 50 proto 196 metric 20
	nexthop via 10.0.2.1 dev eth2 weight 1
	nexthop via 10.0.1.1 dev eth1 weight 1
10.255.0.4 nhid 50 proto 196 metric 20
	nexthop via 10.0.2.1 dev eth2 weight 1
	nexthop via 10.0.1.1 dev eth1 weight 1
id 28 via 10.0.2.1 dev eth2 scope link proto zebra
id 42 via 10.0.1.1 dev eth1 scope link proto zebra
id 50 group 28/42 proto zebra
```
<!-- /only -->

<!-- only: srl -->
```text
10.255.0.1 nhid 27 proto 196 metric 20
	nexthop via 10.0.3.0 dev eth1 weight 1
	nexthop via 10.0.4.0 dev eth2 weight 1
```

Run **Traceroute h1 → r4 service (10.44.0.1, recursive)** in the **Tests** panel to confirm reachability across the ECMP underlay.
<!-- /only -->
<!-- only: frr -->
Both prefixes point at the same kernel object, `nhid 50`, a group of the two single next hops `28` and `42`. Your id numbers and the order of the two `nexthop` lines may differ (zebra picks the ids at run time); what matters is that both prefixes show the same `nhid`. Check `r4` the same way (`show ip route 10.255.0.1/32`), then run **Traceroute h1 → r4 service (10.44.0.1, recursive)** in the **Tests** panel to confirm reachability across the ECMP underlay.
<!-- /only -->

### What happened

<!-- only: srl -->
Updating the single underlay route `10.255.0.4/32` to `to-r2-r3` automatically re-resolved `10.44.0.0/24` onto both links without touching `10.44.0.0/24`. That decoupling is the benefit of pointing service prefixes recursively at router loopbacks while the underlay handles multipath and failover. On `r4`, `zebra` merged the two equal-distance routes into one multipath next-hop object (`nhid 27`) in the Linux FIB.
<!-- /only -->
<!-- only: frr -->
Adding one next hop to the underlay route `10.255.0.4/32` made NHT report a new answer for `10.255.0.4`, and `staticd` re-resolved `10.44.0.0/24` onto both links without anyone touching `10.44.0.0/24`. That decoupling is the benefit of pointing service prefixes recursively at router loopbacks while the underlay handles multipath and failover. In the kernel, both routes share one next-hop group: if `eth1` fails, the kernel updates group `50` once, and every route using it moves at the same moment.
<!-- /only -->

<!-- only: srl -->
```show
title: Per-flow hashing keeps each flow on one path
text: After Task 5, r1 has two next hops for 10.255.0.4/32, and so for 10.44.0.0/24.
tables:
  "r1: 10.44.0.0/24":
    columns: [next hop, egress]
    rows: [["10.0.1.1", e1-1], ["10.0.2.1", e1-2]]
simulate:
  - caption: Flow A hashes to e1-1. Every packet in it takes r2, so the packets arrive in order.
    send:
      - {path: [r1, r2, r4], label: "flow A pkt 1", color: "#e8590c"}
      - {path: [r1, r2, r4], label: "flow A pkt 2", color: "#e8590c", at: 0.5}
  - caption: Flow B, with a different source, hashes to e1-2 and takes r3. The two links carry traffic at once.
    send: [{path: [r1, r3, r4], label: "flow B", color: "#1c7ed6"}]
  - caption: If r1 sprayed packets alternately instead, packet 2 might arrive before packet 1 on the faster path. TCP would see duplicate ACKs and slow down.
    send:
      - {path: [r1, r2, r4], label: "pkt 1 (slower)", color: "#c92a2a"}
      - {path: [r1, r3, r4], label: "pkt 2 (overtakes)", color: "#c92a2a", at: 0.2}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Per-flow hashing keeps each flow on one path
text: After Task 5, r1 has two next hops for 10.255.0.4/32, and so for 10.44.0.0/24.
tables:
  "r1: 10.44.0.0/24":
    columns: [next hop, egress]
    rows: [["10.0.1.1", eth1], ["10.0.2.1", eth2]]
simulate:
  - caption: Flow A hashes to eth1. Every packet in it takes r2, so the packets arrive in order.
    send:
      - {path: [r1, r2, r4], label: "flow A pkt 1", color: "#e8590c"}
      - {path: [r1, r2, r4], label: "flow A pkt 2", color: "#e8590c", at: 0.5}
  - caption: Flow B, with a different source, hashes to eth2 and takes r3. The two links carry traffic at once.
    send: [{path: [r1, r3, r4], label: "flow B", color: "#1c7ed6"}]
  - caption: If r1 sprayed packets alternately instead, packet 2 might arrive before packet 1 on the faster path. TCP would see duplicate ACKs and slow down.
    send:
      - {path: [r1, r2, r4], label: "pkt 1 (slower)", color: "#c92a2a"}
      - {path: [r1, r3, r4], label: "pkt 2 (overtakes)", color: "#c92a2a", at: 0.2}
```
<!-- /only -->

```quiz
question: "Why do routers spread ECMP traffic per flow rather than per packet?"
choices:
  - text: "So one TCP connection's packets stay in order on one path; reordering makes TCP think packets were lost and slow down"
    correct: true
    why: "Hashing the flow fields keeps a flow on one link while different flows share all the links."
  - text: "Because per-packet spreading isn't allowed by RFC 1812"
    why: "It's allowed; it's just harmful to TCP, which is why RFC 2991 recommends per-flow hashing."
  - text: "So every flow gets exactly half the bandwidth of each link"
    why: "Hashing balances flows statistically. One big flow still uses only one link."
```

<!-- only: srl -->
```quiz
question: "After Task 5 you changed only 10.255.0.4/32. Why does 10.44.0.0/24 now use both r2 and r3?"
choices:
  - text: "It resolves recursively through 10.255.0.4, so it inherits the ECMP next hops of that route"
    correct: true
    why: "That's the payoff of recursive routes: change the underlay route once and every dependent route follows."
  - text: "SR Linux applies ECMP to every route once a group has two next hops"
    why: "Only routes that use, or resolve through, the ECMP group get both paths."
  - text: "It doesn't; it still uses r2 only until you edit it"
    why: "The show output in Task 5 lists both e1-1 and e1-2 for 10.44.0.0/24."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "In Task 5 you added a next hop only to 10.255.0.4/32. Why does 10.44.0.0/24 now use both r2 and r3?"
choices:
  - text: "It resolves recursively through 10.255.0.4, so it inherits the ECMP next hops of that route"
    correct: true
    why: "That's the payoff of recursive routes: change the underlay route once and every dependent route follows."
  - text: "FRR applies ECMP to every static route once any route has two next hops"
    why: "Only routes that resolve through 10.255.0.4/32 get both paths."
  - text: "It doesn't; it still uses r2 only until you edit it"
    why: "The show output in Task 5 lists both eth1 and eth2 for 10.44.0.0/24."
```
<!-- /only -->

> **Think about it:** With Linux's default L3-only ECMP hashing, what happens if two hosts open 100 parallel TCP connections between the same IP pair? How does L4 5-tuple hashing change that?

```quiz
question: "Linux uses L3-only ECMP hashing by default. Two hosts open 100 TCP connections between the same pair of IP addresses. What happens?"
choices:
  - text: "All 100 connections hash the same way and use one link"
    correct: true
    why: "The hash sees only the source and destination IP, which are identical. Policy 1 adds ports so the connections spread."
  - text: "They're spread evenly across both links"
    why: "That needs the ports in the hash (fib_multipath_hash_policy = 1)."
  - text: "They alternate packet by packet"
    why: "Linux hashes per flow, never per packet."
```

## Implementation notes

<!-- only: srl -->
| Behavior | Nokia SR Linux 25.10 | FRRouting 10.4 | Standard / RFC note |
|---|---|---|---|
| **Static route model** | Route references a named `next-hop-groups group <name>` | Next-hop IP is configured inline on `ip route <prefix> <nh>` | Many routes can share one group, so a change to the group applies to all of them. |
| **Default static AD / preference** | Preference `5` (Nokia's examples set metric `1`); local `0`, OSPF `10`, BGP `170` | Distance `1` (metric `0`); connected `0`, eBGP `20`, OSPF `110` | Preference/distance is local to each router (RFC 1812 §5.2.4.4). |
| **Floating static failover** | Attaches `backup-next-hop-group` to the primary group serving the `prefix` | Multiple `ip route <prefix> <nh> <distance>` entries; lowest enters FIB | Neither detects silent blackholes when the local link stays up without BFD. |
| **Recursive static resolution** | `resolve` set to `true` follows any FIB route (this lab sets depth 2); `resolve false` requires a direct route | Always recursive via `zebra` Next-Hop Tracking (NHT) | Control plane flattens recursion so FIB stays a single lookup. |
| **ECMP static routes** | Multiple `nexthop` entries in one `next-hop-group`; recursive routes inherit ECMP | Equal-distance/metric `ip route` lines merge into one kernel multipath `nhid` | RFC 1812 §5.2.4 permits load-splitting; RFC 2991 §4 recommends per-flow hashing. |
| **ARP vs ND state table** | `show arpnd arp-entries` (expiry timer) vs `show arpnd neighbors` (NUD state + `Is Router`) | Linux `ip neigh` tracks `REACHABLE`/`STALE`/`DELAY`/`PROBE` for both | RFC 4861 defines NUD; Linux applies one state machine to both families. |
<!-- /only -->
<!-- only: frr -->
| Behavior | FRRouting 10.4 | Standard / RFC note |
|---|---|---|
| **Static route model** | Next-hop IP inline on `ip route <prefix> <nh> [distance]`; `zebra` shares kernel next-hop objects (`nhid`) between routes | Nokia SR Linux names a next-hop group and points routes at it; same idea, configured explicitly. |
| **Default static distance** | `1` (connected `0`, external BGP `20`, OSPF `110`, internal BGP `200`) | Distance is local to each router (RFC 1812 §5.2.4.4). |
| **Floating static failover** | Several `ip route` lines per prefix; the lowest distance whose gateway resolves enters the FIB | No silent-blackhole detection when the local link stays up; add BFD. |
| **Recursive resolution** | Always on through `zebra` NHT; an unresolved route stays in `staticd` and never reaches `zebra` | Control plane flattens recursion so the FIB stays a single lookup. |
| **Resolve via default** | `ip nht resolve-via-default` is on by default in the traditional profile; this lab turns it off because of the management default route | Resolving a gateway through `0.0.0.0/0` hides missing routes. |
| **ECMP static routes** | Equal-distance `ip route` lines merge into one kernel next-hop group | RFC 1812 §5.2.4 permits load-splitting; RFC 2991 §4 recommends per-flow hashing. |
| **ARP vs ND state table** | Linux `ip neigh` tracks `REACHABLE`/`STALE`/`DELAY`/`PROBE` for both families | RFC 4861 defines NUD; Linux applies one state machine to both. |
<!-- /only -->

## Summary

- A packet keeps its source and destination IP addresses from end to end. Each router lowers the TTL and builds a new Ethernet frame for the next link.
- A router finds the next hop's MAC address with ARP in IPv4, which broadcasts, and with Neighbor Discovery in IPv6, which asks a small multicast group.
- The RIB holds every candidate route. The FIB holds only the winning, resolved ones, so each packet needs a single lookup.
- The longest prefix always wins. Distance or preference is compared only between routes for the same prefix. You saw a host route with a worse score carry the traffic for its one address.
- A recursive route names a next hop that isn't on a connected link. The RIB resolves it once, and re-resolves it when the route underneath changes.
<!-- only: srl -->
- A backup path waits until the primary fails. You built it as a floating static route with a worse distance on FRR, and as a backup next-hop group on SR Linux.
<!-- /only -->
<!-- only: frr -->
- A floating static route has a worse distance than the primary. It waits in the RIB and enters the FIB only when the primary leaves. You built one on each edge router.
<!-- /only -->
- Static failover reacts only to what the local router can see. If the next router stops forwarding while the port stays up, the route stays in place.
- Equal-cost routes share traffic per flow, so one flow stays on one link and its packets stay in order.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Time to Live (TTL) | the header field each router lowers by 1, so a routing loop can't carry a packet forever | One packet, a new frame on every link |
| Routing Information Base (RIB) | the control plane's database of every candidate route | Two tables: the RIB decides, the FIB forwards |
| Forwarding Information Base (FIB) | the data plane's table, built from only the winning, resolved routes | Two tables: the RIB decides, the FIB forwards |
| Longest-prefix match (LPM) | the rule that the most specific matching prefix wins, whatever its score | Picking a route: three rules, in order |
| Administrative distance or route preference | the score that ranks sources for the exact same prefix; the lowest wins | Picking a route: three rules, in order |
| Recursive resolution | looking up a route's distant next hop in the RIB to find the real exit | Routes that point at other routes |
<!-- only: srl -->
| Floating static route | a static route with a worse distance than the primary, used only if the primary disappears | Part 4 — Floating static routes and backup next-hop groups |
| Next-hop group | the named object an SR Linux static route points at, which holds one or more next hops | Part 4 — Floating static routes and backup next-hop groups |
<!-- /only -->
<!-- only: frr -->
| Floating static route | a static route with a worse distance than the primary, used only if the primary disappears | Part 4 — Floating static routes |
| Next-Hop Tracking (NHT) | the zebra function that watches whether each next hop can be reached and reports changes | Part 3 — Recursive next-hop resolution |
<!-- /only -->
| Equal-Cost Multi-Path (ECMP) | installing two or more equal routes together and sharing traffic between them | Part 5 — Equal-Cost Multi-Path (ECMP) static routes |
| Per-flow hashing | choosing the link from a hash of a packet's flow fields, so one flow stays on one link | Part 5 — Equal-Cost Multi-Path (ECMP) static routes |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check routing-static
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check routing-static-frr
```
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. **Hierarchical FIB vs flat FIB at BGP scale:** When a router carries 1,000,000 BGP prefixes all resolving to one loopback, how does convergence time differ between a flat FIB and a hierarchical (indirect next-hop) FIB like SR Linux's `next-hop-groups` when that loopback moves to a new link?
<!-- /only -->
<!-- only: frr -->
1. **Shared next-hop objects at BGP scale:** When a router carries 1,000,000 BGP prefixes all resolving to one loopback, how does convergence time differ between a flat FIB (each route holds its own next hop) and one where every route points at a shared next-hop object, like the kernel `nhid` you saw in Part 5?
<!-- /only -->
2. **Asymmetric traceroute:** In Part 2, `traceroute` to `192.168.2.10` showed `r4`'s *north* interface `10.0.3.1` even though probes arrived on its *south* interface `10.0.4.1`. How can asymmetric return paths mislead engineers during an incident?
3. **Where static routes still belong:** Given dynamic Interior Gateway Protocols (IGPs) and BGP, where are static routes still the right tool (stub default routes, management Virtual Routing and Forwarding (VRF) instances, blackhole routes, floating backups with BFD)?
4. **ECMP polarization:** If every router in a multi-stage fabric uses the same hash function and seed on the same 5-tuple, traffic can pile onto one subset of uplinks. How can switch Application-Specific Integrated Circuits (ASICs) avoid polarization (explored in `ai-ecmp-elephant-flows`)?

## Reference

- [RFC 791 §3.1](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1): IPv4 header format, TTL decrement, and header checksum verification (Part 1)
- [RFC 1624](https://www.rfc-editor.org/rfc/rfc1624.html): Incremental Internet Checksum update when modifying TTL (Part 1)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP Time Exceeded, Type 11 Code 0 (Concepts, Part 2)
- [RFC 1812 §5.2.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4): Requirements for IPv4 Routers — route pruning order (LPM before preference and metric) and load-splitting (Parts 1, 2, 4, 5)
- [RIPE NCC: YouTube hijacking, a RIS case study](https://www.ripe.net/publications/news/industry-developments/youtube-hijacking-a-ripe-ncc-ris-case-study): the 2008 more-specific `/24` hijack (Part 2 fold: date, prefixes, duration and YouTube's `/25` announcements)
- [RFC 4632 §3–§5](https://www.rfc-editor.org/rfc/rfc4632.html#section-3): CIDR prefix aggregation and longest-prefix match hole-punching (Part 2)
- [RFC 2991 §4](https://www.rfc-editor.org/rfc/rfc2991.html#section-4): Multipath issues in unicast routing — per-flow hashing vs per-packet reordering (Part 5)
- [RFC 4861 §7](https://www.rfc-editor.org/rfc/rfc4861.html#section-7): IPv6 Neighbor Discovery — solicited-node multicast Neighbor Solicitation / Neighbor Advertisement replacing ARP (Part 1)
<!-- only: srl -->
- [Nokia SR Linux 25.10 Static Routes and Next-Hop Groups](https://documentation.nokia.com/srlinux/): `next-hop-groups`, `backup-next-hop-group`, `resolve`, and `route-table` state (Parts 1–5, Implementation notes)
- [FRRouting 10.4 Static Routing (`staticd`)](https://docs.frrouting.org/en/latest/static.html): `ip route` administrative distance, ECMP multipath, and `zebra` RIB-to-FIB programming (Parts 1, 4, 5, Implementation notes)
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 Static Routing (`staticd`)](https://docs.frrouting.org/en/latest/static.html): `ip route` administrative distance, ECMP multipath (Parts 1, 4, 5, Implementation notes)
- [FRRouting 10.4 zebra](https://docs.frrouting.org/en/latest/zebra.html): Next-Hop Tracking, `ip nht resolve-via-default`, next-hop groups in the kernel (Parts 3–5, Implementation notes)
<!-- /only -->
- [RFC 1812 §5.2.4.3–§5.2.4.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4.3): pruning rules, and administrative preference 0–255 where 255 means never use (Concepts; Part 4 fold)
- F. Baker (editor), [RFC 1812 §7.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-7.4), June 1995: static routing explicitly defines the next hop for a destination (Introduction)
- S. Knight et al., [RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1), April 1998: the statically configured default route as "quite popular", supported by virtually every IP implementation, and handed out by DHCP (Introduction)
- P. Lapukhov, A. Premji and J. Mitchell (editor), [RFC 7938 §6.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.1), August 2016: ECMP as the fundamental load-sharing mechanism of a Clos data-center fabric (Introduction)
- [FRR source, `zebra/zebra_rib.c`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_rib.c): routes with distance 255 (`DISTANCE_INFINITY`) are skipped in selection; [`lib/route_types.pl`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/route_types.pl): the `>`, `*`, `q`, `r` route codes (route-codes fold)
- [FRR: zebra, `ip nht resolve-via-default`](https://docs.frrouting.org/en/latest/zebra.html): enabled by default in the traditional profile (recursion fold)
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP — broadcast Request and unicast Reply (Part 1), packet fields and learning the sender's mapping (ARP fold); [RFC 4861 §7.3.2, §10](https://www.rfc-editor.org/rfc/rfc4861.html#section-7.3.2): neighbor-cache states and timers (30 s reachable, randomized ×0.5–1.5; 5 s delay; 3 probes) that Linux uses for ARP too (ARP fold)
- [Linux kernel: ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy` 0–3 and `fib_multipath_hash_fields` (ECMP fold); `icmp_ratelimit`, the minimum spacing between ICMP errors sent to one target (Part 2: the `*` at hop 3)
- [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992.html): hash-threshold versus modulo-N (ECMP fold)
- [RFC 1812 §4.3.2.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3.2.4): an ICMP message's source address is that of the interface it is sent out of; the kernel's icmp_errors_use_inbound_ifaddr is off by default (Part 2: hop 3 of the traceroute)
- [FRR source, zebra/rt_netlink.h](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt_netlink.h): RTPROT_ZSTATIC is 196, the kernel protocol number for FRR static routes (Part 1)
<!-- only: srl -->
- [SR Linux: network instances, static routes and next-hop groups](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html): static preference 5, `resolve` flag, backup next-hop groups; [SR Linux applications](https://documentation.nokia.com/srlinux/25-7/books/config-basics/sr-linux-applications.html): `static_route_mgr`, `fib_mgr` (SR Linux fold); [SR Linux 25.10.1 YANG model for static routes](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-static-routes.yang): the route list is keyed by prefix alone (Part 4)
<!-- /only -->
- V. Fuller, T. Li, J. Yu and K. Varadhan, [RFC 1519](https://www.rfc-editor.org/rfc/rfc1519.html), September 1993, §1 and §4.1: the class B and routing-table problems CIDR answered, and longest-match routing (Introduction; Part 2)
- D. Thaler and C. Hopps, [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2), November 2000: per-packet multipath breaks path MTU discovery and confuses ping and traceroute (Part 5); its authors (Part 5 ECMP fold)
