# IP forwarding, ARP/ND and static routes

## Before you start

- `basics-ipv4-addressing-frr`: subnets, masks, default gateways, and how Address Resolution Protocol (ARP) works on a Local Area Network (LAN).

## Scenario

Two hosts sit across a four-router diamond: **h1** on the west LAN (`192.168.1.0/24` and `2001:db8:1::/64`) and **h2** on the east LAN (`192.168.2.0/24`). All four routers run FRRouting (FRR): **r1** at the west edge, **r2** (north transit), **r3** (south transit), and **r4** at the east edge.

All interfaces, `/31` transit links, loopbacks, and host default gateways are already up. Transit routers **r2** and **r3** already have static routes toward both LANs and loopbacks, so directly connected neighbors can ping each other.

However, **r1** and **r4** have no static routes yet, so `h1` cannot reach `h2` (`192.168.2.10`) or `r4`'s service prefix (`10.44.0.0/24`). You will build reachability step by step and watch Internet Protocol (IP) forwarding, Routing Information Base (RIB) vs Forwarding Information Base (FIB) programming, Address Resolution Protocol (ARP) vs Neighbor Discovery (ND), longest-prefix match, recursive lookup, failover, and load-sharing in action.

| Node | Platform | Role | Loopback | Interfaces |
|------|----------|------|----------|------------|
| h1 | Alpine host | West client | — | `eth1` `192.168.1.10/24`, `2001:db8:1::10/64` → r1 |
| r1 | FRR | West edge | `10.255.0.1/32` (`lo`) | `eth1` `10.0.1.0/31` → r2, `eth2` `10.0.2.0/31` → r3, `eth3` `192.168.1.1/24` & `2001:db8:1::1/64` → h1 |
| r2 | FRR | North transit | `10.255.0.2/32` (`lo`) | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| r3 | FRR | South transit | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.0/31` → r4 |
| r4 | FRR | East edge | `10.255.0.4/32`, `10.44.0.1/24` (`lo`) | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3, `eth3` `192.168.2.1/24` → h2 |
| h2 | Alpine host | East server | — | `eth1` `192.168.2.10/24` → r4 |

Connect with `labctl connect routing-static-frr r1`, or click any node in the topology.

## Concepts for this lab

If you want the full background on forwarding pipelines, route lookup, and Bidirectional Forwarding Detection (BFD), read `routing-reading-forwarding-and-liveness`. Everything you need for this lab is taught here.

### End-to-end IP versus hop-by-hop Ethernet

An Internet Protocol (IP) packet keeps the same source and destination IP addresses from `h1` to `h2`, while each router strips and rewrites the Ethernet frame header for the next physical link (Request for Comments (RFC) 791 §3.1, RFC 1812 §5.2). Think of a letter mailed across a country: the postal address on the envelope never changes, while each local delivery van only cares about the next sorting depot.

At every hop, a router runs the same forwarding pipeline. First it strips the incoming Ethernet header and verifies the IPv4 header checksum. Next it decrements **Time to Live (TTL)** by 1 so a routing loop cannot spin a packet forever; if TTL reaches `0`, the router discards the packet and returns Internet Control Message Protocol (ICMP) Time Exceeded (Type 11, Code 0, RFC 792).

Because decrementing TTL alters the IPv4 header, the router updates the 16-bit header checksum incrementally (RFC 1624) without re-scanning every byte. It then looks up the destination IP in its forwarding table to find the egress interface and next-hop IP, resolves that next hop's Media Access Control (MAC) address, writes a fresh Ethernet header, and transmits the frame.

```figure
type: header
title: IPv4 header (RFC 791 §3.1), the fields a router reads and changes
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

On an Ethernet link, IPv4 and IPv6 resolve the next-hop MAC address differently. IPv4 uses **Address Resolution Protocol (ARP)** (RFC 826, EtherType `0x0806`): the sender broadcasts "who has this IP?" to `ff:ff:ff:ff:ff:ff`, waking every host on the Local Area Network (LAN), and the owner replies with a unicast ARP Reply.

IPv6 replaces ARP with **Neighbor Discovery (ND)** (RFC 4861), which rides inside IPv6 as ICMPv6 Neighbor Solicitation (Type 135) and Neighbor Advertisement (Type 136). Instead of broadcasting to the entire LAN, the sender multicasts to the target's **solicited-node multicast** address (`ff02::1:ff00:0/104` plus the last 24 bits of the target IPv6 address, mapped to Ethernet `33:33:ff:xx:xx:xx`), so only the target interface interrupts its processor.

### RIB versus FIB, LPM, and route ranking

A router separates control-plane route learning from data-plane packet forwarding using two tables:

- **Routing Information Base (RIB):** the control-plane database that holds every candidate route from connected links, static configuration, and dynamic protocols—including inactive backups, administrative scores, and unresolved recursive next hops.
- **Forwarding Information Base (FIB):** the data-plane forwarding table compiled from only the winning, fully resolved RIB entries so packets forward at line rate in a single lookup.

When multiple routes cover a destination IP, RFC 1812 §5.2.4 applies a strict three-step decision order:

1. **Longest-Prefix Match (LPM):** the most specific prefix (most matching bits, such as `/32` over `/24` over `/0`) *always* wins, regardless of routing protocol or administrative score.
2. **Administrative Distance (AD) / route preference:** breaks ties only between different sources for the **exact same prefix and mask** (lowest wins: on FRR, connected `0` beats static `1` beats Open Shortest Path First (OSPF) `110`; the numbers are local to each vendor, so Nokia SR Linux and Juniper Junos call it *preference* and give static `5` and OSPF `10`). A static route given a worse distance than the primary becomes a **floating static** backup that stays in the RIB and enters the FIB only if the primary disappears.
3. **Metric and Equal-Cost Multi-Path (ECMP):** breaks ties within the same source. When two routes share the same prefix, distance, and metric, the router installs both next hops in the FIB and splits traffic using **per-flow hashing** (RFC 2991 §4)—hashing the packet's 5-tuple (source IP, destination IP, protocol, and source/destination ports) rather than round-robining individual packets, which would reorder Transmission Control Protocol (TCP) segments and trigger false retransmissions.

**Worked example.** Suppose a router holds three routes covering `198.51.100.42`: a static route `198.51.100.0/24` (AD `1`), an OSPF route `198.51.100.0/26` (AD `110`), and a floating static route `198.51.100.0/26` (AD `50`). First, LPM discards the `/24` because `/26` matches 26 bits instead of 24—even though the `/24` has AD `1`. Next, between the two `/26` candidates, AD `50` beats AD `110`, so the router installs the floating static `/26` into the FIB.

### Recursive next-hop resolution

Pointing hundreds of service prefixes directly at a physical link IP ties every route to one cable. Instead, routers point service prefixes at a remote router's **loopback address** (such as `10.255.0.4/32`), which stays reachable as long as *any* transit path survives.

Because a remote loopback is not directly connected, the router cannot ARP for it. Instead, the RIB performs **recursive resolution**: it looks up `10.255.0.4` in its own route table, finds the resolving route (`10.255.0.4/32` via directly connected neighbor `10.0.1.1` on `eth1`), and writes the flattened result (`egress eth1, next-hop MAC of 10.0.1.1`) into the FIB. Recursion happens once in the control plane, never per packet in the data plane. If the loopback route later fails over to another link or gains ECMP paths, every dependent service route updates automatically without touching its configuration.

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `Known via "static"` (`show ip route`) | Which source supplied this RIB candidate (`static`, `connected`, `ospf`, …) |
| `distance 1, metric 0, best` (`show ip route`) | Administrative distance, metric, and `best` marking the winning RIB candidate; a backup shows its distance with no `best` |
| `* 10.0.1.1, via eth1, weight 1` (`show ip route`) | Leading `*` marks a next hop programmed into the Linux kernel FIB; two `*` lines are ECMP |
| `10.255.0.4 (recursive)` then an indented `*   10.0.1.1, via eth1` (`show ip route`) | The configured next hop, and below it the connected next hop it resolved to, which is what the FIB got |
| `resolved via static, prefix 10.255.0.4/32` (`show ip nht`) | Next-Hop Tracking (NHT): which route `zebra` used to reach a next hop |
| `proto 196` / `nhid` (Linux `ip route`) | `proto 196` identifies FRR `staticd` routes in the kernel FIB; `nhid` is the kernel next-hop object ID (holding multiple next hops for ECMP) |

## Part 1 — Hop-by-hop forwarding, ARP/ND, and RIB vs FIB

### The idea

Ethernet switches forward frames using flat 48-bit Media Access Control (MAC) addresses that carry no location structure. To scale across networks, IP separates end-to-end delivery from single-link delivery. Think of a letter mailed across a country: the postal address on the envelope stays the same from start to finish (the IP header), while each local van only cares about the next sorting depot (the Ethernet header, rewritten at every router hop).

Inside each router, control and forwarding are split into two tables. The **Routing Information Base (RIB)** holds *every* candidate route — including inactive backups and protocol scores — like a full reference binder. The **Forwarding Information Base (FIB)** is a slim index card compiled from only the winning, resolved RIB entries so packets forward at line rate with no decision logic. On FRR the split is visible as two programs: `zebra` keeps the RIB, and the Linux kernel routing table is the FIB.

### How it works

Before `h1` sends a packet off its LAN, it needs its gateway's MAC address (`192.168.1.1`). IPv4 uses **ARP** (Request for Comments (RFC) 826): `h1` broadcasts "who has `192.168.1.1`?" to every device on the LAN (`ff:ff:ff:ff:ff:ff`), and `r1` sends a unicast reply.

IPv6 replaces ARP with **Neighbor Discovery (ND)** (RFC 4861). Instead of waking every Network Interface Card (NIC) on the LAN, `h1` sends an Internet Control Message Protocol (ICMP) v6 Neighbor Solicitation to a targeted multicast address (`ff02::1:ff00:1`). Only `r1` listens to that group and replies with a unicast Neighbor Advertisement.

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

Each router decrements **Time to Live (TTL)** by 1 so a routing loop cannot spin a packet forever. When TTL hits `0`, the router drops the packet and returns ICMP Time Exceeded — which is how `traceroute` discovers each hop.

<details class="deeper"><summary>Going deeper: ARP vs ND wire details and IPv4 checksum updates</summary>

- **ARP vs ND:** ARP uses EtherType `0x0806` (`op = 1` Request, `op = 2` Reply). IPv6 ND rides inside IPv6 (`0x86dd`) as ICMPv6 Type 135 (Neighbor Solicitation) and Type 136 (Neighbor Advertisement), sent to the solicited-node multicast address (`ff02::1:ff00:0/104` plus the target's last 24 bits, mapped to Ethernet `33:33:ff:xx:xx:xx`). We unpack ND, Duplicate Address Detection (DAD), and Stateless Address Autoconfiguration (SLAAC) in `routing-ipv6-nd-frr`.
- **Incremental checksum:** Changing TTL changes the IPv4 header, so routers update the header checksum incrementally (RFC 1624) without re-scanning every byte. IPv6 drops the header checksum altogether.

</details>

```show
title: End-to-end IP forwarding across r1–r2–r4
text: Simulate shows hop-by-hop L2 rewrites with TTL decrementing at each router. After Task 1, Live mode animates real ICMP traffic on h1–r1.
live: {link: "h1:eth1", filter: "icmp or icmp6", match: "request|reply", label: "ICMP", color: "#e8590c"}
simulate:
  - {from: h1, to: r1, label: "ARP who-has 192.168.1.1", at: 0, color: "#1c7ed6"}
  - {from: r1, to: h1, label: "ARP Reply (r1 MAC)", at: 0.7, color: "#1c7ed6"}
  - {path: [h1, r1, r2, r4, h2], label: "Echo req (TTL 64→61)", at: 1.6, color: "#e8590c"}
  - {path: [h2, r4, r2, r1, h1], label: "Echo reply (TTL 64→61)", at: 3.4, color: "#c2255c"}
```

First, watch ARP and IPv6 ND side by side. Open **Capture** on `h1–r1` (filter `arp or icmp6`), then flush `h1`'s neighbor cache and send one IPv4 ping and one IPv6 ping to `r1`:

```bash on:h1
ip neigh flush dev eth1
ping -c1 -W1 192.168.1.1
ping -6 -c1 -W1 2001:db8:1::1
ip neigh show dev eth1
```

In the capture you see the architectural shift directly: broadcast (`ff:ff:ff:ff:ff:ff`) for ARP versus multicast (`33:33:ff:00:00:01`) for ND:

```text
aa:c1:ab:4b:d9:f7 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.1.1 tell 192.168.1.10, length 28
aa:c1:ab:1e:ce:09 > aa:c1:ab:4b:d9:f7, ethertype ARP (0x0806), length 42: Reply 192.168.1.1 is-at aa:c1:ab:1e:ce:09, length 28
aa:c1:ab:4b:d9:f7 > 33:33:ff:00:00:01, ethertype IPv6 (0x86dd), length 86: 2001:db8:1::10 > ff02::1:ff00:1: ICMP6, neighbor solicitation, who has 2001:db8:1::1, length 32
aa:c1:ab:1e:ce:09 > aa:c1:ab:4b:d9:f7, ethertype IPv6 (0x86dd), length 86: 2001:db8:1::1 > 2001:db8:1::10: ICMP6, neighbor advertisement, tgt is 2001:db8:1::1, length 32
```

`h1`'s neighbor table now holds both answers, and marks the IPv6 one `router` (the Neighbor Advertisement carried the Router flag):

```text
192.168.1.1 lladdr aa:c1:ab:1e:ce:09 REACHABLE
2001:db8:1::1 lladdr aa:c1:ab:1e:ce:09 router REACHABLE
```

FRR leaves neighbor resolution to the Linux kernel, so `r1`'s own tables are in its Linux shell. One state machine, Neighbor Unreachability Detection (NUD), tracks both families (`REACHABLE`, `STALE`, `DELAY`, `PROBE`):

```bash on:r1
ip neigh show dev eth3
ip -6 neigh show dev eth3
```

**Predict:** Before adding static routes on `r1` and `r4`, what happens if `h1` pings `192.168.2.10` right now? And once static routes via `r2` are added on both ends, what TTL will `h1` see on replies from `h2` (Linux starts at TTL `64`)?

**Task 1.** On `r1`, install static route `192.168.2.0/24` via `10.0.1.1` (`r2`). On `r4`, install the return static route `192.168.1.0/24` via `10.0.3.0` (`r2`):

```on:r1
configure terminal
ip route 192.168.2.0/24 10.0.1.1
end
```

```on:r4
configure terminal
ip route 192.168.1.0/24 10.0.3.0
end
```

```vendors
ios-xe:
  cmd: ip route 192.168.1.0 255.255.255.0 10.0.3.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios/iproute_pi/command/reference/iri_book.html
junos:
  cmd: set routing-options static route 192.168.1.0/24 next-hop 10.0.3.0
  doc: https://www.juniper.net/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html
```

Inspect the route on `r1`, both in FRR's RIB and in the Linux FIB, then ping `h2` from `h1`:

```on:r1
show ip route 192.168.2.0/24
```

```vendors
ios-xe:
  cmd: show ip route 192.168.2.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios/iproute_pi/command/reference/iri_book.html
junos:
  cmd: show route 192.168.2.0/24
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```

```bash on:r1
ip route show 192.168.2.0/24
```

```bash on:h1
ping -c3 -W1 192.168.2.10
```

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

### What happened

Before Task 1, `r1` had no route covering `192.168.2.10`, so the ping died at `r1`. Adding the static route let `staticd` (FRR's static-route daemon) hand the route to `zebra`, which found `10.0.1.1` on the connected subnet `10.0.1.0/31` (`eth1`) and programmed the entry into the kernel FIB. `r4` did the same for the return path.

Each of the three routers along `h2 → r4 → r2 → r1 → h1` decremented TTL by 1 (`64 → 63 → 62 → 61`) and rewrote the Ethernet MAC header for the next link.

> **Think about it:** The kernel route says `nhid 42`: it points at a separate next-hop object instead of holding the next hop itself. What does that buy when 10,000 routes share one next hop and its link fails?

## Part 2 — Longest-prefix match (LPM)

### The idea

Before Classless Inter-Domain Routing (CIDR) (RFC 4632), networks came in fixed `/8`, `/16`, or `/24` sizes with no overlap. CIDR let routers bundle many subnets into one short prefix (say, one `/20` for sixteen `/24`s) while still carving out exceptions when one subnet moves to another path.

When two routes both cover a destination address, the router always picks the **more specific** one — the **Longest-Prefix Match (LPM)**. Think of mail directions: "all of California goes to hub A, except 123 Main Street goes to hub B." Even if hub A is preferred in general, the exact street address always wins for that house.

### How it works

RFC 1812 §5.2.4 defines a strict decision order. Administrative scores only break ties between routes of the **exact same prefix length**:

```mermaid
flowchart TD
  A[Destination IP] --> B[Keep routes whose prefix covers IP]
  B --> C[Keep only longest prefix length /LPM]
  C --> D{Multiple routes for same prefix?}
  D -->|no| E[Forward using this route]
  D -->|yes| F[Lowest Administrative Distance]
  F --> G[Lowest Metric, else ECMP]
```

A common mistake is expecting a better administrative distance (`1`) on a `/24` to override a worse one (`20`) on a `/32`. It never does: `/32` has 32 matching bits versus 24, so LPM picks the `/32` before distance is ever checked.

```show
title: Longest-prefix match splits 192.168.2.1 (/24) vs 192.168.2.10 (/32)
text: After Task 2, traffic to r4's LAN IP (192.168.2.1) matches /24 via r2, while traffic to h2 (192.168.2.10) matches /32 via r3 despite its worse distance.
simulate:
  - {path: [h1, r1, r2, r4], label: "192.168.2.1 (/24, AD 1)", at: 0, color: "#1c7ed6"}
  - {path: [h1, r1, r3, r4, h2], label: "192.168.2.10 (/32, AD 20)", at: 1.8, color: "#2b8a3e"}
```

**Predict:** If you add `192.168.2.10/32` on `r1` via `r3` (`10.0.2.1`) with distance `20` (worse than `192.168.2.0/24`'s distance `1`), which transit router will `traceroute 192.168.2.1` use, which will `traceroute 192.168.2.10` use, and what IP will `r4` show at hop 3?

**Task 2.** On `r1`, add static route `192.168.2.10/32` via `10.0.2.1` with administrative distance `20` (the last number on the line):

```on:r1
configure terminal
ip route 192.168.2.10/32 10.0.2.1 20
end
```

Verify both prefixes on `r1`, then run both traceroutes from `h1` (or click the two traceroute buttons in the **Tests** panel):

```on:r1
show ip route static
```

```text
S>* 192.168.2.0/24 [1/0] via 10.0.1.1, eth1, weight 1, 00:00:05
S>* 192.168.2.10/32 [20/0] via 10.0.2.1, eth2, weight 1, 00:00:01
```

`[20/0]` is `[distance/metric]`; `>` means selected, `*` means in the FIB.

```bash on:h1
traceroute -n -q1 -w1 192.168.2.1
traceroute -n -q1 -w1 192.168.2.10
```

You see two different paths across the diamond:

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

If hop 3 of the second trace shows `*`, run it again a second later: Linux rate-limits the ICMP errors it sends (`net.ipv4.icmp_ratelimit`, 1 per second per destination by default), and `r4` just answered the first trace.

### What happened

Both `192.168.2.0/24` (distance `1`) and `192.168.2.10/32` (distance `20`) stay in `r1`'s FIB because they are distinct prefixes. For `192.168.2.1`, only the `/24` matches, sending packets north via `r2`. For `192.168.2.10`, both match, and LPM picks the `/32`, sending packets south via `r3`.

Look closely at hop 3 of the second traceroute: `10.0.3.1` is `r4`'s *north* interface (`eth1`), not `10.0.4.1` (`eth2`). Forward probes entered `r4` from `r3`, but `r4`'s return route to `h1` exits `eth1` via `r2`, and Linux sources ICMP Time Exceeded from the egress interface toward `h1`.

> **Think about it:** Suppose an enterprise advertises a `/24` via one Internet Service Provider (ISP) and accidentally leaks a `/25` via a second ISP. Even with a higher Border Gateway Protocol (BGP) Local Preference on the `/24`, where does traffic for the first half of the `/24` go?

## Part 3 — Recursive next-hop resolution

### The idea

Pointing hundreds of remote service routes at a physical link IP (`10.0.1.1`) ties every route to that single cable. If `r1–r2` fails, every route pointing at `10.0.1.1` breaks even though `r4` is still reachable via `r3`. Instead, production networks point service routes at the remote router's **loopback address** (`10.255.0.4`), which stays up as long as *any* path to `r4` exists.

Because `10.255.0.4` is not directly connected to `r1`, the router cannot ARP for it. Instead, the RIB performs **recursive resolution**: it looks up `10.255.0.4` in its own route table to find the real outgoing interface and neighbor.

### How it works

Recursion happens once in the control plane (RIB), never per packet in the data plane (FIB). The FIB stores the flattened result so forwarding stays a single lookup:

```mermaid
flowchart TD
  A["RIB: 10.44.0.0/24 -> next-hop 10.255.0.4"] --> B["Not directly connected: recurse"]
  B --> C["RIB: 10.255.0.4/32 -> next-hop 10.0.1.1"]
  C --> D["Directly connected on eth1 (10.0.1.0/31)"]
  D --> E["FIB: 10.44.0.0/24 -> egress eth1, MAC of 10.0.1.1"]
```

On FRR, `staticd` registers every gateway with `zebra`'s **Next-Hop Tracking (NHT)**: `zebra` resolves the address against the RIB and tells `staticd` whenever the answer changes, so every dependent route re-resolves automatically. `show ip nht` lists each tracked address and what currently resolves it.

One switch matters here. `ip nht resolve-via-default` lets NHT resolve a gateway through the default route `0.0.0.0/0`. FRR 10.4 turns it **on** unless you say otherwise, and every container in this lab has a default route on its management interface `eth0`. A gateway with no real route would then "resolve" out of `eth0` and black-hole traffic. So all four routers start with `no ip nht resolve-via-default` in their configuration: a gateway resolves through a specific route or not at all.

```show
title: Recursive route 10.44.0.0/24 resolves via 10.255.0.4/32
text: Simulate shows r1 flattening 10.44.0.0/24 → 10.255.0.4 → 10.0.1.1 so packets forward to r4's service loopback.
simulate:
  - {path: [h1, r1, r2, r4], label: "10.44.0.1 (via 10.255.0.4 → r2)", at: 0, color: "#e8590c"}
  - {path: [r4, r2, r1, h1], label: "ICMP echo reply", at: 1.6, color: "#c2255c"}
```

**Predict:** What would `r1`'s route table show for `10.44.0.0/24` if you pointed it at `10.255.0.4` *before* adding a route to `10.255.0.4/32`?

**What if there is no route to the gateway?** Try it: add only the service route, then look.

```on:r1
configure terminal
ip route 10.44.0.0/24 10.255.0.4
end
show ip route 10.44.0.0/24
show ip nht 10.255.0.4
```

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

```bash on:h1
ping -c3 -W1 10.44.0.1
```

### What happened

NHT looked up `10.255.0.4`, matched static route `10.255.0.4/32`, followed it to `10.0.1.1` on `eth1`, and told `staticd` the gateway was reachable. `zebra` then installed `10.44.0.0/24` with two next-hop lines: the configured one, marked `(recursive)`, and the one it resolved to, indented and marked `*` because that is what went into the FIB. The kernel never sees `10.255.0.4`; it only gets `via 10.0.1.1 dev eth1`.

> **Think about it:** Why must a router guard against recursion loops? What happens if route A resolves via prefix B and route B resolves back via prefix A?

## Part 4 — Floating static routes

### The idea

When two paths reach the **exact same prefix** — a primary link and a standby backup — only the primary should carry traffic while it is healthy. In routing (RFC 1812 §5.2.4.4), you rank competing routes for the same prefix using **Administrative Distance (AD)**: lower numbers win.

### How it works

FRR's `staticd` accepts several `ip route` lines for the same prefix with different distances (default `1`). `zebra` keeps all of them in the RIB, but only the lowest distance enters the kernel FIB. The higher-distance **floating static route** takes over when the primary's next hop stops resolving — for example when its interface goes down.

```mermaid
flowchart TD
  A["Primary: 192.168.1.0/24 via r2 (AD 1)"] --> C[RIB holds both]
  B["Backup: 192.168.1.0/24 via r3 (AD 50)"] --> C
  C --> D["FIB installs primary only"]
  D -. "primary link down" .-> E["Promote backup via r3"]
```

```show
title: Floating static route
text: Primary path stays in the FIB; the backup waits in the RIB and takes over if the primary link fails.
simulate:
  - {path: [r4, r2, r1], label: "Primary: AD 1 via r2 (in FIB)", at: 0, color: "#2b8a3e"}
  - {path: [r4, r3, r1], label: "Floating backup: AD 50 via r3 (RIB only)", at: 1.6, color: "#1c7ed6"}
```

**Predict:** After adding `ip route 192.168.1.0/24 10.0.4.0 50` on `r4`, how many entries for `192.168.1.0/24` appear in FRR's `show ip route` (RIB) versus Linux's `ip route show` (FIB)?

**Task 4.** On `r4`, add a floating static route for `192.168.1.0/24` via `r3` (`10.0.4.0`) with distance `50`. On `r1`, do the mirror image: a floating `192.168.2.0/24` via `r3` (`10.0.2.1`) with distance `50`:

```on:r4
configure terminal
ip route 192.168.1.0/24 10.0.4.0 50
end
```

```vendors
ios-xe:
  cmd: ip route 192.168.1.0 255.255.255.0 10.0.4.0 50
  doc: https://www.cisco.com/c/en/us/td/docs/ios/iproute_pi/command/reference/iri_book.html
junos:
  cmd: set routing-options static route 192.168.1.0/24 qualified-next-hop 10.0.4.0 preference 50
  doc: https://www.juniper.net/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html
```

```on:r1
configure terminal
ip route 192.168.2.0/24 10.0.2.1 50
end
```

Compare `r4`'s RIB against its Linux FIB:

```on:r4
show ip route 192.168.1.0/24
```

```bash on:r4
ip route show 192.168.1.0/24
```

The RIB holds **both** routes, with only distance `1` marked `best` and `*`:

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

In the Linux FIB, only the winning entry exists:

```text
192.168.1.0/24 nhid 25 via 10.0.3.0 dev eth1 proto 196 metric 20
```

**What if the primary link drops?** Right-click `r1–r2` in the topology and choose **Take link down** (or run `labctl link routing-static-frr r1:eth1 down`), then look at `r1` and trace from `h1`:

```on:r1
show ip route 192.168.2.0/24
```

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

### What happened

On both edges, the RIB holds every candidate route (distance `1` and `50`), while the FIB holds only the best path. When `eth1` went down on `r1`, NHT reported `10.0.1.1` unreachable, the distance-1 route left the FIB, and the distance-50 route took its place.

The return path shows static failover's blind spot: a floating static route only reacts to what the local router can see. `r4`'s link to `r2` stayed up, so `r4` kept sending into a path that was broken one hop further on. The same happens if `r2` freezes while `r4 eth1` stays electrically up (for example across a switch). That is why `routing-bfd-frr` pairs static routes with Bidirectional Forwarding Detection (BFD).

> **Think about it:** Without `no ip nht resolve-via-default`, what would `r1` have done with `10.0.1.1` when `eth1` went down — and would the floating route ever have taken over?

## Part 5 — Equal-Cost Multi-Path (ECMP) static routes

### The idea

When two routes to the same prefix tie on prefix length, administrative distance, and metric, RFC 1812 §5.2.4 lets the router install **both** in the FIB at once. That is **Equal-Cost Multi-Path (ECMP)**: active/active bandwidth across parallel links (`r1–r2–r4` and `r1–r3–r4`) with instant resilience.

### How it works

Alternating packets 1-2-1-2 across links (per-packet round-robin) hurts Transmission Control Protocol (TCP) throughput. Slight latency differences deliver packets out of order, triggering duplicate Acknowledgements (ACKs) and causing TCP to halve its sending rate.

Instead, routers use **per-flow hashing** (RFC 2991 §4). They hash a packet's flow fields — source/destination IP, and usually protocol plus TCP/User Datagram Protocol (UDP) ports — so every packet of one flow stays on one link while different flows spread across all links.

On FRR, two `ip route` lines for the same prefix with the same distance merge into one multipath route in `zebra`. `zebra` hands the kernel a **next-hop group**: one object (`nhid`) holding both next hops, which every route using that pair shares. A recursive route that resolves through a multipath route inherits all its paths.

<details class="deeper"><summary>Going deeper: L3 vs L4 ECMP hashing in Linux</summary>

Linux defaults to L3-only hashing (`net.ipv4.fib_multipath_hash_policy = 0`), which hashes only source and destination IP. Two hosts opening 100 parallel TCP connections between the same IP pair will all land on one link unless you set `fib_multipath_hash_policy = 1` (L4 5-tuple hashing, including ports).

</details>

```show
title: Active/active ECMP across north (r2) and south (r3)
text: After Task 5, loopback prefixes 10.255.0.4/32 and 10.255.0.1/32 — plus recursive 10.44.0.0/24 — carry two equal-cost next hops across the diamond.
simulate:
  - {path: [r1, r2, r4], label: "Flow A (north via r2)", at: 0, color: "#e8590c"}
  - {path: [r1, r3, r4], label: "Flow B (south via r3)", at: 0.4, color: "#1c7ed6"}
  - {path: [r4, r2, r1], label: "Return A (via r2)", at: 1.8, color: "#c2255c"}
  - {path: [r4, r3, r1], label: "Return B (via r3)", at: 2.2, color: "#2b8a3e"}
```

**Predict:** When you add a second, equal-distance next hop to `10.255.0.4/32` on `r1`, what happens to the recursive route `10.44.0.0/24` (from Task 3) even though you do not edit `10.44.0.0/24`?

**Task 5.** On `r1`, add a second static route for `10.255.0.4/32` via `10.0.2.1` (`r3`) with the default distance. On `r4`, install equal-cost static routes for `10.255.0.1/32` via `10.0.3.0` and `10.0.4.0`:

```on:r1
configure terminal
ip route 10.255.0.4/32 10.0.2.1
end
```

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios/iproute_pi/command/reference/iri_book.html
junos:
  cmd: set routing-options static route 10.255.0.1/32 next-hop [ 10.0.3.0 10.0.4.0 ]
  doc: https://www.juniper.net/documentation/us/en/software/junos/static-routing/topics/topic-map/config_static-routes.html
```

Inspect both `10.255.0.4/32` and `10.44.0.0/24` on `r1`, then the kernel's view:

```on:r1
show ip route 10.255.0.4/32
show ip route 10.44.0.0/24
```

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

```bash on:r1
ip route show 10.44.0.0/24
ip route show 10.255.0.4
ip nexthop show | grep -v eth0
```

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

Both prefixes point at the same kernel object, `nhid 50`, a group of the two single next hops `28` and `42`. Check `r4` the same way (`show ip route 10.255.0.1/32`), then run **Traceroute h1 → r4 service (10.44.0.1, recursive)** in the **Tests** panel to confirm reachability across the ECMP underlay.

### What happened

Adding one next hop to the underlay route `10.255.0.4/32` made NHT report a new answer for `10.255.0.4`, and `staticd` re-resolved `10.44.0.0/24` onto both links without anyone touching `10.44.0.0/24`. That decoupling is why large networks point service prefixes recursively at router loopbacks while the underlay handles multipath and failover. In the kernel, both routes share one next-hop group: if `eth1` fails, the kernel updates group `50` once, and every route using it moves at the same moment.

> **Think about it:** With Linux's default L3-only ECMP hashing, what happens if two hosts open 100 parallel TCP connections between the same IP pair? How does L4 5-tuple hashing change that?

## Implementation notes

| Behaviour | FRRouting 10.4 | Standard / RFC note |
|---|---|---|
| **Static route model** | Next-hop IP inline on `ip route <prefix> <nh> [distance]`; `zebra` shares kernel next-hop objects (`nhid`) between routes | Other vendors (Nokia SR Linux, Juniper) name a next-hop group and point routes at it; same idea, configured explicitly. |
| **Default static distance** | `1` (connected `0`, external BGP `20`, Open Shortest Path First (OSPF) `110`, internal BGP `200`) | Distance is local to each router (RFC 1812 §5.2.4.4). |
| **Floating static failover** | Several `ip route` lines per prefix; the lowest distance whose gateway resolves enters the FIB | No silent-blackhole detection when the local link stays up; add BFD. |
| **Recursive resolution** | Always on through `zebra` NHT; an unresolved route stays in `staticd` and never reaches `zebra` | Control plane flattens recursion so the FIB stays a single lookup. |
| **Resolve via default** | `ip nht resolve-via-default` is on unless configured off; this lab turns it off because of the management default route | Resolving a gateway through `0.0.0.0/0` hides missing routes. |
| **ECMP static routes** | Equal-distance `ip route` lines merge into one kernel next-hop group | RFC 1812 §5.2.4 permits load-splitting; RFC 2991 §4 recommends per-flow hashing. |
| **ARP vs ND state table** | Linux `ip neigh` tracks `REACHABLE`/`STALE`/`DELAY`/`PROBE` for both families | RFC 4861 defines NUD; Linux applies one state machine to both. |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check routing-static-frr
```

## Further consideration

1. **Shared next-hop objects at BGP scale:** When a router carries 1,000,000 BGP prefixes all resolving to one loopback, how does convergence time differ between a flat FIB (each route holds its own next hop) and one where every route points at a shared next-hop object, like the kernel `nhid` you saw in Part 5?
2. **Asymmetric traceroute:** In Part 2, `traceroute` to `192.168.2.10` showed `r4`'s *north* interface `10.0.3.1` even though probes arrived on its *south* interface `10.0.4.1`. How can asymmetric return paths mislead engineers during an incident?
3. **Where static routes still belong:** Given dynamic Interior Gateway Protocols (IGPs) and BGP, where are static routes still the right tool (stub default routes, management Virtual Routing and Forwarding (VRF) instances, blackhole routes, floating backups with BFD)?
4. **ECMP polarization:** If every router in a multi-stage fabric uses the same hash function and seed on the same 5-tuple, traffic can pile onto one subset of uplinks. How do modern Application-Specific Integrated Circuits (ASICs) prevent polarization (explored in `ai-ecmp-elephant-flows`)?

## Reference

- [RFC 791 §3.1](https://www.rfc-editor.org/rfc/rfc791#section-3.1): IPv4 header format, TTL decrement, and header checksum verification (Part 1)
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): Ethernet Address Resolution Protocol — broadcast ARP Request and unicast ARP Reply (Part 1)
- [RFC 1624](https://www.rfc-editor.org/rfc/rfc1624): Incremental Internet Checksum update when modifying TTL (Part 1)
- [RFC 1812 §5.2.4](https://www.rfc-editor.org/rfc/rfc1812#section-5.2.4): Requirements for IPv4 Routers — route pruning order (LPM before preference and metric) and load-splitting (Parts 1, 2, 4, 5)
- [RFC 4632 §3–§5](https://www.rfc-editor.org/rfc/rfc4632#section-3): CIDR prefix aggregation and longest-prefix match hole-punching (Part 2)
- [RFC 2991 §4](https://www.rfc-editor.org/rfc/rfc2991#section-4): Multipath issues in unicast routing — per-flow hashing vs per-packet reordering (Part 5)
- [RFC 4861 §7](https://www.rfc-editor.org/rfc/rfc4861#section-7): IPv6 Neighbor Discovery — solicited-node multicast Neighbor Solicitation / Neighbor Advertisement replacing ARP (Part 1)
- [FRRouting 10.4 Static Routing (`staticd`)](https://docs.frrouting.org/en/latest/static.html): `ip route` administrative distance, ECMP multipath (Parts 1, 4, 5, Implementation notes)
- [FRRouting 10.4 zebra](https://docs.frrouting.org/en/latest/zebra.html): Next-Hop Tracking, `ip nht resolve-via-default`, next-hop groups in the kernel (Parts 3–5, Implementation notes)
