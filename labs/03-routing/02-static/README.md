# IP forwarding, ARP/ND and static routes

## Before you start

- `basics-ipv4-addressing`: subnets, masks, default gateways, and how Address Resolution Protocol (ARP) works on a Local Area Network (LAN).

## Scenario

Two hosts sit across a four-router diamond: **h1** on the west LAN (`192.168.1.0/24` and `2001:db8:1::/64`) and **h2** on the east LAN (`192.168.2.0/24`). **r1** runs Nokia SR Linux at the west edge; **r2** (north transit), **r3** (south transit), and **r4** (east edge) run FRRouting (FRR).

All interfaces, `/31` transit links, loopbacks, and host default gateways are already up. Transit routers **r2** and **r3** already have static routes toward both LANs and loopbacks, so directly connected neighbors can ping each other.

However, **r1** and **r4** have no static routes yet, so `h1` cannot reach `h2` (`192.168.2.10`) or `r4`'s service prefix (`10.44.0.0/24`). You will build reachability step by step and watch Internet Protocol (IP) forwarding, Routing Information Base (RIB) vs Forwarding Information Base (FIB) programming, Address Resolution Protocol (ARP) vs Neighbor Discovery (ND), longest-prefix match, recursive lookup, failover, and load-sharing in action.

| Node | Platform | Role | Loopback | Interfaces |
|------|----------|------|----------|------------|
| h1 | Alpine host | West client | — | `eth1` `192.168.1.10/24`, `2001:db8:1::10/64` → r1 |
| r1 | SR Linux | West edge | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3, `e1-3` `192.168.1.1/24` & `2001:db8:1::1/64` → h1 |
| r2 | FRR | North transit | `10.255.0.2/32` (`lo`) | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| r3 | FRR | South transit | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.0/31` → r4 |
| r4 | FRR | East edge | `10.255.0.4/32`, `10.44.0.1/24` (`lo`) | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3, `eth3` `192.168.2.1/24` → h2 |
| h2 | Alpine host | East server | — | `eth1` `192.168.2.10/24` → r4 |

Connect with `labctl connect routing-static r1`, or click any node in the topology.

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
2. **Administrative Distance (AD) / route preference:** breaks ties only between different sources for the **exact same prefix and mask** (lowest wins: on FRR, connected `0` beats static `1` beats Open Shortest Path First (OSPF) `110`; on SR Linux, local `0` beats static `5` beats OSPF `10`). A static route given a worse distance than the primary becomes a **floating static** backup that stays in the RIB and enters the FIB only if the primary disappears.
3. **Metric and Equal-Cost Multi-Path (ECMP):** breaks ties within the same source. When two routes share the same prefix, distance, and metric, the router installs both next hops in the FIB and splits traffic using **per-flow hashing** (RFC 2991 §4)—hashing the packet's 5-tuple (source IP, destination IP, protocol, and source/destination ports) rather than round-robining individual packets, which would reorder Transmission Control Protocol (TCP) segments and trigger false retransmissions.

**Worked example.** Suppose a router holds three routes covering `198.51.100.42`: a static route `198.51.100.0/24` (AD `1`), an OSPF route `198.51.100.0/26` (AD `110`), and a floating static route `198.51.100.0/26` (AD `50`). First, LPM discards the `/24` because `/26` matches 26 bits instead of 24—even though the `/24` has AD `1`. Next, between the two `/26` candidates, AD `50` beats AD `110`, so the router installs the floating static `/26` into the FIB.

### Recursive next-hop resolution

Pointing hundreds of service prefixes directly at a physical link IP ties every route to one cable. Instead, routers point service prefixes at a remote router's **loopback address** (such as `10.255.0.4/32`), which stays reachable as long as *any* transit path survives.

Because a remote loopback is not directly connected, the router cannot ARP for it. Instead, the RIB performs **recursive resolution**: it looks up `10.255.0.4` in its own route table, finds the resolving route (`10.255.0.4/32` via directly connected neighbor `10.0.1.1` on `e1-1`), and writes the flattened result (`egress e1-1, next-hop MAC of 10.0.1.1`) into the FIB. Recursion happens once in the control plane, never per packet in the data plane. If the loopback route later fails over to another link or gains ECMP paths, every dependent service route updates automatically without touching its configuration.

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `Active: True` / `False` (SR Linux) | Whether this RIB entry won selection and is installed in the FIB |
| `Pref` / `Metric` (SR Linux) | Route preference (default `5` for static) and protocol metric (default `1` for static) |
| `Next-hop (Type)` (SR Linux) | Resolved next hop; `indirect/local` resolves on a connected link, `indirect/static` resolves recursively via another static route |
| `distance 1, metric 0, best` (FRR) | Administrative distance, metric, and `best` indicating the winning RIB candidate |
| `* 10.0.3.0, via eth1` (FRR) | Leading `*` marks a next hop programmed into the Linux kernel FIB |
| `proto 196` / `nhid` (Linux `ip route`) | `proto 196` identifies FRR `staticd` routes in the kernel FIB; `nhid` is the kernel next-hop object ID (holding multiple next hops for ECMP) |

## Part 1 — Hop-by-hop forwarding, ARP/ND, and RIB vs FIB

### The idea

Ethernet switches forward frames using flat 48-bit Media Access Control (MAC) addresses that carry no location structure. To scale across networks, IP separates end-to-end delivery from single-link delivery. Think of a letter mailed across a country: the postal address on the envelope stays the same from start to finish (the IP header), while each local van only cares about the next sorting depot (the Ethernet header, rewritten at every router hop).

Inside each router, control and forwarding are split into two tables. The **Routing Information Base (RIB)** holds *every* candidate route — including inactive backups and protocol scores — like a full reference binder. The **Forwarding Information Base (FIB)** is a slim index card compiled from only the winning, resolved RIB entries so packets forward at line rate with no decision logic.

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

- **ARP vs ND:** ARP uses EtherType `0x0806` (`op = 1` Request, `op = 2` Reply). IPv6 ND rides inside IPv6 (`0x86dd`) as ICMPv6 Type 135 (Neighbor Solicitation) and Type 136 (Neighbor Advertisement), sent to the solicited-node multicast address (`ff02::1:ff00:0/104` plus the target's last 24 bits, mapped to Ethernet `33:33:ff:xx:xx:xx`). We unpack ND, Duplicate Address Detection (DAD), and Stateless Address Autoconfiguration (SLAAC) in `routing-ipv6-nd`.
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
aa:c1:ab:c5:72:eb > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806): Request who-has 192.168.1.1 tell 192.168.1.10
1a:ee:02:ff:00:03 > aa:c1:ab:c5:72:eb, ethertype ARP (0x0806): Reply 192.168.1.1 is-at 1a:ee:02:ff:00:03
aa:c1:ab:c5:72:eb > 33:33:ff:00:00:01, ethertype IPv6 (0x86dd): 2001:db8:1::10 > ff02::1:ff00:1: ICMP6, neighbor solicitation, who has 2001:db8:1::1
1a:ee:02:ff:00:03 > aa:c1:ab:c5:72:eb, ethertype IPv6 (0x86dd): 2001:db8:1::1 > 2001:db8:1::10: ICMP6, neighbor advertisement, tgt is 2001:db8:1::1
```

Inspect `r1`'s neighbor tables to see how SR Linux tracks ARP (simple expiry timer) versus IPv6 ND (Neighbor Unreachability Detection (NUD) state machine):

```on:r1
show arpnd arp-entries interface ethernet-1/3
show arpnd neighbors interface ethernet-1/3
```

**Predict:** Before adding static routes on `r1` and `r4`, what happens if `h1` pings `192.168.2.10` right now? And once static routes via `r2` are added on both ends, what TTL will `h1` see on replies from `h2` (Linux starts at TTL `64`)?

**Task 1.** On `r1` (SR Linux), create next-hop-group `to-r2` pointing at `10.0.1.1` and install static route `192.168.2.0/24` using `to-r2`. On `r4` (FRR), install the return static route `192.168.1.0/24` via `10.0.3.0` (`r2`):

```on:r1
enter candidate
set / network-instance default next-hop-groups group to-r2 admin-state enable
set / network-instance default next-hop-groups group to-r2 nexthop 1 ip-address 10.0.1.1
set / network-instance default static-routes route 192.168.2.0/24 admin-state enable
set / network-instance default static-routes route 192.168.2.0/24 next-hop-group to-r2
commit now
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

Inspect the route tables on both routers, then ping `h2` from `h1`:

```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

```on:r4
show ip route 192.168.1.0/24
```

```vendors
ios-xe:
  cmd: show ip route 192.168.1.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios/iproute_pi/command/reference/iri_book.html
junos:
  cmd: show route 192.168.1.0/24
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```

```bash on:h1
ping -c3 -W1 192.168.2.10
```

You should see `0% packet loss` and `ttl=61` on every reply. On `r1`, the route shows `Active: True`, `Pref: 5`, `Metric: 1`, and egress `ethernet-1/1.0`. On `r4`, compare `show ip route 192.168.1.0/24` (FRR's RIB, `distance 1`, `*` for FIB) against `ip route show 192.168.1.0/24` in Linux (`proto 196` = FRR static route in the kernel FIB).

### What happened

Before Task 1, `r1` had no route covering `192.168.2.10`, so it dropped the ping and returned ICMP Destination Net Unreachable. Adding the static route let `r1`'s `static_route_mgr` resolve `10.0.1.1` onto connected subnet `10.0.1.0/31` (`ethernet-1/1.0`) and push the entry to the FIB.

On `r4`, `staticd` passed `192.168.1.0/24` to `zebra`, which programmed it into the Linux kernel FIB. Each of the three routers along `h2 → r4 → r2 → r1 → h1` decremented TTL by 1 (`64 → 63 → 62 → 61`) and rewrote the Ethernet MAC header for the next link.

> **Think about it:** Why does SR Linux require every static route to reference a named `next-hop-group` instead of placing the next-hop IP inline like FRR does? What happens during a link failure when 10,000 routes share one `next-hop-group`?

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
  D -->|yes| F[Lowest Administrative Distance / Preference]
  F --> G[Lowest Metric, else ECMP]
```

A common mistake is expecting a better preference (`5`) on a `/24` to override a worse preference (`20`) on a `/32`. It never does: `/32` has 32 matching bits versus 24, so LPM picks the `/32` before preference is ever checked.

```show
title: Longest-prefix match splits 192.168.2.1 (/24) vs 192.168.2.10 (/32)
text: After Task 2, traffic to r4's LAN IP (192.168.2.1) matches /24 via r2, while traffic to h2 (192.168.2.10) matches /32 via r3 despite its worse preference.
simulate:
  - {path: [h1, r1, r2, r4], label: "192.168.2.1 (/24, pref 5)", at: 0, color: "#1c7ed6"}
  - {path: [h1, r1, r3, r4, h2], label: "192.168.2.10 (/32, pref 20)", at: 1.8, color: "#2b8a3e"}
```

**Predict:** If you add `192.168.2.10/32` on `r1` via `r3` (`10.0.2.1`) with `preference 20` (worse than `192.168.2.0/24`'s preference `5`), which transit router will `traceroute 192.168.2.1` use, which will `traceroute 192.168.2.10` use, and what IP will `r4` show at hop 3?

**Task 2.** On `r1` (SR Linux), create next-hop-group `to-r3` pointing at `10.0.2.1`, and add static route `192.168.2.10/32` using `to-r3` with `preference 20`:

```on:r1
enter candidate
set / network-instance default next-hop-groups group to-r3 admin-state enable
set / network-instance default next-hop-groups group to-r3 nexthop 1 ip-address 10.0.2.1
set / network-instance default static-routes route 192.168.2.10/32 admin-state enable
set / network-instance default static-routes route 192.168.2.10/32 preference 20
set / network-instance default static-routes route 192.168.2.10/32 next-hop-group to-r3
commit now
```

Verify both prefixes on `r1`, then run both traceroutes from `h1` (or click the two traceroute buttons in the **Tests** panel):

```on:r1
show network-instance default route-table ipv4-unicast summary
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.1
traceroute -n -q1 -w1 192.168.2.10
```

You see two different paths across the diamond:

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

### What happened

Both `192.168.2.0/24` (pref `5`) and `192.168.2.10/32` (pref `20`) stay active in `r1`'s FIB because they are distinct prefixes. For `192.168.2.1`, only the `/24` matches, sending packets north via `r2`. For `192.168.2.10`, both match, and LPM picks the `/32`, sending packets south via `r3`.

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
  C --> D["Directly connected on e1-1 (10.0.1.0/31)"]
  D --> E["FIB: 10.44.0.0/24 -> egress e1-1, MAC of 10.0.1.1"]
```

Whenever the resolving route (`10.255.0.4/32`) changes, the RIB automatically re-resolves every dependent route. On SR Linux, `resolve` defaults to `true` on a `nexthop` (up to depth 2); `resolve false` restricts it to directly connected subnets. On FRR, `zebra`'s Next-Hop Tracking (NHT) resolves static gateways recursively by default.

```show
title: Recursive route 10.44.0.0/24 resolves via 10.255.0.4/32
text: Simulate shows r1 flattening 10.44.0.0/24 → 10.255.0.4 → 10.0.1.1 so packets forward to r4's service loopback.
simulate:
  - {path: [h1, r1, r2, r4], label: "10.44.0.1 (via 10.255.0.4 → r2)", at: 0, color: "#e8590c"}
  - {path: [r4, r2, r1, h1], label: "ICMP echo reply", at: 1.6, color: "#c2255c"}
```

**Predict:** What would `r1`'s route table show for `10.44.0.0/24` if you pointed it at `10.255.0.4` *without* a route to `10.255.0.4/32` (or with `resolve false`)?

**Task 3.** On `r1` (SR Linux), add static route `10.255.0.4/32` via `to-r2`, create next-hop-group `to-r4-lo` pointing recursively at `10.255.0.4` (`resolve true`), and bind `10.44.0.0/24` to `to-r4-lo`:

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

Inspect `10.44.0.0/24` on `r1` and ping `10.44.0.1` from `h1`:

```on:r1
show network-instance default route-table ipv4-unicast prefix 10.44.0.0/24
```

```bash on:h1
ping -c3 -W1 10.44.0.1
```

In `r1`'s output, `10.44.0.0/24` shows `Active: True`, `Next-hop (Type): 10.255.0.4/32 (indirect/static)`, and `Next-hop Interface: ethernet-1/1.0`.

**What if recursion is disabled?** Try setting `resolve false` on `to-r4-lo nexthop 1`, committing, and checking `10.44.0.0/24` — it vanishes from the active route table immediately because `10.255.0.4` is not directly connected. Set `resolve true` and commit again before continuing.

### What happened

`static_route_mgr` looked up `10.255.0.4`, matched active static route `10.255.0.4/32`, followed it to `10.0.1.0/31` on `ethernet-1/1.0`, and programmed the flattened FIB entry for `10.44.0.0/24`. SR Linux distinguishes `indirect/local` (resolved via a connected link) from `indirect/static` (resolved recursively via another static route).

> **Think about it:** Why do routers cap recursion depth (SR Linux caps it at 2)? What happens if route A resolves via prefix B and route B resolves back via prefix A?

## Part 4 — Floating static routes and backup next-hop groups

### The idea

When two paths reach the **exact same prefix** — a primary link and a standby backup — only the primary should carry traffic while it is healthy. In routing (RFC 1812 §5.2.4.4), you rank competing routes for the same prefix using **Administrative Distance (AD)** (FRR) or **preference** (SR Linux): lower numbers win.

### How it works

SR Linux and FRR build static backup paths differently, though both keep the backup out of active forwarding until the primary fails:

```mermaid
flowchart TD
  A["Primary: 192.168.1.0/24 via r2 (AD 1)"] --> C[RIB holds both]
  B["Backup: 192.168.1.0/24 via r3 (AD 50)"] --> C
  C --> D["FIB installs primary only"]
  D -. "primary link down" .-> E["Promote backup via r3"]
```

- **FRR (`staticd` + `zebra`):** Accepts multiple `ip route` lines for the same prefix with different distances (default `1`). Both live in the RIB, but only the lowest distance enters the kernel FIB; the higher-distance **floating static route** takes over if the primary drops.
- **SR Linux (`static_route_mgr`):** Keys each static route uniquely by `prefix`, so you cannot define two static routes for `192.168.2.0/24` with different preferences (SR Linux's `preference` arbitrates across protocols: `0` local, `5` static, `10` Open Shortest Path First (OSPF), `170` BGP). Instead, you attach a **`backup-next-hop-group`** directly to the primary `next-hop-group`.

```show
title: Floating static (FRR) and backup next-hop group (SR Linux)
text: Primary path stays in the FIB; backup waits in the RIB / backup next-hop group and takes over if the primary link fails.
simulate:
  - {path: [r4, r2, r1], label: "Primary: AD 1 via r2 (in FIB)", at: 0, color: "#2b8a3e"}
  - {path: [r4, r3, r1], label: "Floating backup: AD 50 via r3 (RIB only)", at: 1.6, color: "#1c7ed6"}
```

**Predict:** After adding `ip route 192.168.1.0/24 10.0.4.0 50` on `r4`, how many entries for `192.168.1.0/24` appear in FRR's `show ip route` (RIB) versus Linux's `ip route show` (FIB)?

**Task 4.** On `r4` (FRR), add a floating static route for `192.168.1.0/24` via `r3` (`10.0.4.0`) with distance `50`. On `r1` (SR Linux), attach `backup-next-hop-group to-r3` to `to-r2`:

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
enter candidate
set / network-instance default next-hop-groups group to-r2 backup-next-hop-group to-r3
commit now
```

Compare `r4`'s RIB against its Linux FIB, and inspect `r1`'s route table:

```on:r4
show ip route 192.168.1.0/24
```

```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

On `r4`, the RIB holds **both** routes, with only distance `1` marked `best` and `*`:

```text
Routing entry for 192.168.1.0/24
  Known via "static", distance 1, metric 0, best
  * 10.0.3.0, via eth1, weight 1

Routing entry for 192.168.1.0/24
  Known via "static", distance 50, metric 0
    10.0.4.0, via eth2, weight 1
```

In `r4`'s Linux shell (`ip route show 192.168.1.0/24`), only the winning FIB entry exists:

```text
192.168.1.0/24 nhid 28 via 10.0.3.0 dev eth1 proto 196 metric 20
```

On `r1`, the route table now fills in both the primary columns (`ethernet-1/1.0`) and the **Backup Next-hop** columns (`ethernet-1/2.0`).

**What if the primary link drops?** Right-click `r1–r2` in the topology and choose **Take link down** (or run `labctl link routing-static r1:e1-1 down`), then run `traceroute -n -q1 -w1 192.168.2.1` on `h1` to watch `r1` flip to `r3`. Bring `r1–r2` back up before continuing.

### What happened

On `r4`, the RIB holds every candidate route (distance `1` and `50`), while the FIB holds only the best path (`10.0.3.0`). On `r1`, pre-programming `backup-next-hop-group to-r3` lets the router switch paths by flipping one pointer inside `to-r2`.

Static failover has one major blind spot: if `r2` freezes or loses its other link while `r4 eth1` stays electrically up (for example across a switch), a plain floating static route **never fails over** because the local interface never drops. That is why `routing-bfd` pairs static routes with Bidirectional Forwarding Detection (BFD).

> **Think about it:** Suppose `r4–r2` crosses an Ethernet switch and `r2`'s software hangs while the switch port stays up. What happens to traffic using `r4`'s floating static route?

## Part 5 — Equal-Cost Multi-Path (ECMP) static routes

### The idea

When two routes to the same prefix tie on prefix length, administrative distance, and metric, RFC 1812 §5.2.4 lets the router install **both** in the FIB at once. That is **Equal-Cost Multi-Path (ECMP)**: active/active bandwidth across parallel links (`r1–r2–r4` and `r1–r3–r4`) with instant resilience.

### How it works

Alternating packets 1-2-1-2 across links (per-packet round-robin) hurts Transmission Control Protocol (TCP) throughput. Slight latency differences deliver packets out of order, triggering duplicate Acknowledgements (ACKs) and causing TCP to halve its sending rate.

Instead, routers use **per-flow hashing** (RFC 2991 §4). They hash a packet's flow fields — source/destination IP, and usually protocol plus TCP/User Datagram Protocol (UDP) ports — so every packet of one flow stays on one link while different flows spread across all links.

- **SR Linux:** Adding multiple `nexthop` entries to one `next-hop-group` creates an ECMP group. Any recursive route resolving through it inherits all ECMP paths automatically.
- **FRR:** Adding two `ip route` lines for the same prefix with the same distance and metric merges them into one multipath route in `zebra` and the Linux FIB.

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

**Predict:** When you repoint `10.255.0.4/32` on `r1` from single-path `to-r2` to two-path ECMP group `to-r2-r3`, what happens to the recursive route `10.44.0.0/24` (from Task 3) even though you do not edit `10.44.0.0/24`?

**Task 5.** On `r1` (SR Linux), create ECMP next-hop-group `to-r2-r3` containing `10.0.1.1` and `10.0.2.1`, and repoint `10.255.0.4/32` to `to-r2-r3`. On `r4` (FRR), install equal-cost static routes for `10.255.0.1/32` via `10.0.3.0` and `10.0.4.0`:

```on:r1
enter candidate
set / network-instance default next-hop-groups group to-r2-r3 admin-state enable
set / network-instance default next-hop-groups group to-r2-r3 nexthop 1 ip-address 10.0.1.1
set / network-instance default next-hop-groups group to-r2-r3 nexthop 2 ip-address 10.0.2.1
set / network-instance default static-routes route 10.255.0.4/32 next-hop-group to-r2-r3
commit now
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

Inspect both `10.255.0.4/32` and `10.44.0.0/24` on `r1`, and `10.255.0.1/32` on `r4`:

```on:r1
show network-instance default route-table ipv4-unicast prefix 10.255.0.4/32
show network-instance default route-table ipv4-unicast prefix 10.44.0.0/24
```

```on:r4
show ip route 10.255.0.1/32
```

On `r1`, both `10.255.0.4/32` and **`10.44.0.0/24`** now list both `ethernet-1/1.0` and `ethernet-1/2.0`. On `r4`, both the RIB and the Linux FIB (`ip route show 10.255.0.1`) show two active next hops:

```text
Routing entry for 10.255.0.1/32
  Known via "static", distance 1, metric 0, best
  * 10.0.3.0, via eth1, weight 1
  * 10.0.4.0, via eth2, weight 1
```

```text
10.255.0.1 nhid 27 proto 196 metric 20
	nexthop via 10.0.3.0 dev eth1 weight 1
	nexthop via 10.0.4.0 dev eth2 weight 1
```

Run **Traceroute h1 → r4 service (10.44.0.1, recursive)** in the **Tests** panel to confirm reachability across the ECMP underlay.

### What happened

Updating the single underlay route `10.255.0.4/32` to `to-r2-r3` automatically re-resolved `10.44.0.0/24` onto both links without touching `10.44.0.0/24`. That decoupling is why large networks point service prefixes recursively at router loopbacks while the underlay handles multipath and failover. On `r4`, `zebra` merged the two equal-distance routes into one multipath next-hop object (`nhid 27`) in the Linux FIB.

> **Think about it:** With Linux's default L3-only ECMP hashing, what happens if two hosts open 100 parallel TCP connections between the same IP pair? How does L4 5-tuple hashing change that?

## Implementation notes

| Behaviour | Nokia SR Linux 25.10 | FRRouting 10.4 | Standard / RFC note |
|---|---|---|---|
| **Static route model** | Route references a named `next-hop-groups group <name>` | Next-hop IP is configured inline on `ip route <prefix> <nh>` | Indirection lets SR Linux update thousands of routes in one FIB pointer flip. |
| **Default static AD / preference** | Preference `5` (metric `1`); local `0`, OSPF `10`, BGP `170` | Distance `1` (metric `0`); connected `0`, eBGP `20`, OSPF `110` | Preference/distance is local to each router (RFC 1812 §5.2.4.4). |
| **Floating static failover** | Keyed by `prefix`; uses `backup-next-hop-group` on the primary group | Multiple `ip route <prefix> <nh> <distance>` entries; lowest enters FIB | Neither detects silent blackholes when the local link stays up without BFD. |
| **Recursive static resolution** | `resolve` defaults to `true` (max depth 2); `resolve false` requires direct subnet | Always recursive via `zebra` Next-Hop Tracking (NHT) | Control plane flattens recursion so FIB stays a single lookup. |
| **ECMP static routes** | Multiple `nexthop` entries in one `next-hop-group`; recursive routes inherit ECMP | Equal-distance/metric `ip route` lines merge into one kernel multipath `nhid` | RFC 1812 §5.2.4 permits load-splitting; RFC 2991 §4 recommends per-flow hashing. |
| **ARP vs ND state table** | `show arpnd arp-entries` (expiry timer) vs `show arpnd neighbors` (NUD state + `Is Router`) | Linux `ip neigh` tracks `REACHABLE`/`STALE`/`DELAY`/`PROBE` for both | RFC 4861 defines NUD; Linux applies one state machine to both families. |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check routing-static
```

## Further consideration

1. **Hierarchical FIB vs flat FIB at BGP scale:** When a router carries 1,000,000 BGP prefixes all resolving to one loopback, how does convergence time differ between a flat FIB and a hierarchical (indirect next-hop) FIB like SR Linux's `next-hop-groups` when that loopback moves to a new link?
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
- [Nokia SR Linux 25.10 Static Routes and Next-Hop Groups](https://documentation.nokia.com/srlinux/): `next-hop-groups`, `backup-next-hop-group`, `resolve`, and `route-table` state (Parts 1–5, Implementation notes)
- [FRRouting 10.4 Static Routing (`staticd`)](https://docs.frrouting.org/en/latest/static.html): `ip route` administrative distance, ECMP multipath, and `zebra` RIB-to-FIB programming (Parts 1, 4, 5, Implementation notes)
