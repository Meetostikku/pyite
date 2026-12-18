# Forwarding, route lookup and BFD

Every router on the Internet does the same core job, for every packet it receives. It takes the frame, looks up the destination Internet Protocol (IP) address, and sends the packet one hop closer. When a link or neighbor fails, the router must notice quickly and switch to a backup before users feel an outage.

This lesson covers three things:

- the forwarding pipeline: what a router does to each packet;
- how routers build their routing tables and search them;
- how Bidirectional Forwarding Detection (BFD) spots failures that nothing else reports, in under a second.

## Hop-by-hop forwarding: what changes and what stays

Ethernet switches forward frames by 48-bit Media Access Control (MAC) addresses. A MAC address is flat: it says nothing about where a device is. That works inside one Local Area Network (LAN), but not across millions of networks.

IP solves this by splitting the job in two. The **IP header** names the original sender and the final destination, and they stay the same from start to finish. The **Ethernet header** only covers one link, so it is stripped and rebuilt on each link.

Think of a letter mailed across a country. The postal address on the envelope never changes, but each sorting depot loads the letter into a different local van.

At every router along the path, the forwarding pipeline runs the same five steps (Request for Comments (RFC) 791 §3.1, RFC 1812 §5.2):

1. **Receive and validate.** Strip the incoming Ethernet header and verify the Ethernet frame check sequence. Check the IPv4 header checksum and the total length.
2. **Decrement the Time to Live (TTL).** Subtract `1` from the 8-bit TTL field. If the TTL reaches `0`, drop the packet and send an Internet Control Message Protocol (ICMP) Time Exceeded message back to the source. This stops a routing loop from circling a packet forever. It is also how `traceroute` discovers each hop.
3. **Update the IPv4 header checksum.** Changing the TTL changes the header, so the 16-bit checksum must change too. The router updates it incrementally (RFC 1624), without re-reading every byte. IPv6 has no header checksum at all.
4. **Look up the destination IP.** Search the forwarding table, the Forwarding Information Base (FIB), for the longest-prefix match (LPM). The result is the outgoing interface and the next-hop IP address.
5. **Resolve the next-hop MAC and transmit.** Find the next hop's MAC address in the Address Resolution Protocol (ARP) cache (IPv4, RFC 826) or the Neighbor Discovery (ND) cache (IPv6, RFC 4861). Write a fresh Ethernet header: the source MAC is the router's egress port, the destination MAC is the next hop's. Then transmit.

```mermaid
flowchart TD
  A["Frame arrives on ingress port"] --> B["Strip Ethernet header,<br/>verify IPv4 checksum"]
  B --> C["Decrement TTL by 1"]
  C --> D{"TTL == 0?"}
  D -->|yes| E["Drop + send ICMP<br/>Time Exceeded"]
  D -->|no| F["Update IPv4 checksum,<br/>lookup dst IP in forwarding table"]
  F --> G["Resolve next-hop MAC<br/>via ARP / ND cache"]
  G --> H["Write new Ethernet header<br/>and transmit"]
```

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

The TTL step is how traceroute maps a path. Watch two probes die at successive routers.

```show
title: TTL counts down, and traceroute listens for the Time Exceeded
text: h1 traceroutes h2. Each probe starts with a TTL one bigger than the last.
simplifies: Two probes of one traceroute, slowed down. ARP is already done.
stage:
  nodes:
    h1: {at: [30, 135], kind: host, label: 10.1.1.10}
    r1: {at: [200, 135], label: 10.1.1.1}
    r2: {at: [380, 135], label: 10.0.12.2}
    r4: {at: [560, 135]}
    h2: {at: [730, 135], kind: host, label: 192.168.2.10}
  links: [h1-r1, r1-r2, r2-r4, r4-h2]
simulate:
  - caption: The first probe has TTL 1. r1 subtracts 1, reaches 0, drops the packet and sends h1 an ICMP Time Exceeded from its own address. That's hop 1.
    send:
      - {from: h1, to: r1, label: "probe, TTL 1", color: "#e8590c", drop: "TTL reached 0", pdu: {proto: UDP probe, Destination IP: 192.168.2.10, TTL: "1"}}
      - {from: r1, to: h1, label: Time Exceeded, color: "#c92a2a", at: 0.8, pdu: {proto: ICMP Time Exceeded, Source IP: 10.1.1.1, Destination IP: 10.1.1.10, Type/Code: 11 / 0}, tag: [Source IP]}
  - caption: The second probe has TTL 2. r1 lowers it to 1, updates the checksum, looks up the destination and rebuilds the frame for r2. r2 lowers it to 0 and reports itself. That's hop 2.
    send:
      - {path: [h1, r1, r2], label: "probe, TTL 2", color: "#e8590c", drop: "TTL reached 0", pdu: {proto: UDP probe, Destination IP: 192.168.2.10, TTL: 2 then 1}}
      - {path: [r2, r1, h1], label: Time Exceeded, color: "#c92a2a", at: 1.4, pdu: {proto: ICMP Time Exceeded, Source IP: 10.0.12.2, Destination IP: 10.1.1.10, Type/Code: 11 / 0}, tag: [Source IP]}
  - caption: Probes with TTL 3 and 4 reach r4 and then h2. A loop could never keep a packet forever, because every router takes one off.
    send: [{path: [h1, r1, r2, r4, h2], label: "probe, TTL 4", color: "#2b8a3e"}]
```

```quiz
question: "A packet arrives at r2 with TTL 1. What does r2 do?"
choices:
  - text: "Lowers it to 0, drops the packet and sends the source an ICMP Time Exceeded"
    correct: true
    why: "Every router subtracts 1 before forwarding. At 0 the packet must die, and the Time Exceeded tells the sender where, which is what traceroute relies on."
  - text: "Forwards it with TTL 0, and the next router drops it"
    why: "A router never sends a packet on with TTL 0. The router where it reaches 0 drops it."
  - text: "Forwards it, because TTL only matters to the destination host"
    why: "TTL is checked and lowered at every hop; that's how loops are stopped."
```

<details class="deeper"><summary>Going deeper: the rest of the router's checklist, and IPv6</summary>

The five steps above are the happy path. RFC 1812 adds a few more decisions a router makes on every
packet, and each one shows up in captures and counters when something is wrong.

- **Header sanity (RFC 1812 §5.2.2).** The frame must hold at least 20 bytes of IP, the checksum
  must be correct, the version must be 4, the Internet Header Length (IHL) at least 5 (20 bytes),
  and the total length at least as large as the header. A packet that fails must be silently
  discarded, and the error should be logged. The one exception: for a bad header length or total
  length the router *may* send an ICMP Parameter Problem, but it still drops the packet.
- **Too big for the egress link.** If the packet is larger than the egress interface's Maximum
  Transmission Unit (MTU) and the Don't Fragment (DF) bit is clear, the router fragments it. If DF is
  set, it drops the packet and sends ICMP Destination Unreachable, code 4 "Fragmentation Needed",
  with the next-hop MTU in the message (RFC 1191 §4). Path MTU Discovery depends on that reply.
- **Sending it back where it came from.** If the egress interface is the ingress interface and the
  source is on that subnet, the router still forwards the packet but also sends the source an ICMP
  Redirect (type 5) naming a better first hop (RFC 1812 §5.2.7.2). The Linux kernel does this by
  default (`net.ipv4.conf.*.send_redirects = 1`).
- **No route at all.** The packet is dropped and the source gets ICMP Destination Unreachable, code 0
  "Network Unreachable". A `blackhole` route drops silently instead; an `unreachable` route sends
  the ICMP.
- **Rate limits.** Routers limit how many ICMP errors they generate per second, so a flood of
  expiring packets can't eat the control plane. That's why `traceroute` sometimes shows `* * *` for
  a hop that forwards traffic fine.

IPv6 (RFC 8200) keeps the same pipeline with three differences. The field is called **Hop Limit**
and the error is ICMPv6 Time Exceeded (type 3). There is **no header checksum**, so there's nothing
to update. And routers **never fragment**: a packet too big for the egress link is dropped and
answered with ICMPv6 Packet Too Big (type 2), whatever the packet says.

On a Linux router such as the FRR containers in these labs, forwarding only happens when
`net.ipv4.ip_forward = 1` (and `net.ipv6.conf.all.forwarding = 1` for IPv6). Reverse-path filtering
(`rp_filter`, RFC 3704) can also drop a packet whose source address wouldn't be routed back out of
the interface it arrived on, which surprises people running asymmetric paths.

</details>

## RIB versus FIB: planning office versus signpost

A router does two different jobs: it learns routes, and it forwards packets. Each job has its own table.

- The **Routing Information Base (RIB)** lives in the **control plane**, the part of the router that makes decisions. It collects *every* candidate route. They come from connected interfaces, static configuration, and routing protocols: Open Shortest Path First (OSPF), Intermediate System to Intermediate System (IS-IS) and the Border Gateway Protocol (BGP). The RIB also keeps inactive backups, administrative scores, metrics and recursive next hops.
- The **Forwarding Information Base (FIB)** lives in the **data plane**, the part that moves packets. That is often specialized forwarding hardware, or the operating system kernel. The FIB holds *only* the winning, fully resolved entries, each flattened to an outgoing interface and a next-hop MAC. So every packet is forwarded in a single fast lookup.

Think of the RIB as a transit planner's full binder of every bus, train and detour. The FIB is the painted signpost at the junction, showing only the single fastest way out. When a primary link fails, the control plane consults the RIB, promotes a backup, and updates the FIB.

Here is the planning office and the signpost during a failure.

```show
title: The RIB promotes a backup, the FIB follows
text: r1 knows 192.168.2.0/24 from OSPF via r2 and from a floating static via r3.
simplifies: One prefix and one failure, slowed down. OSPF's own reaction time is left out.
stage:
  nodes:
    h1: {at: [30, 135], kind: host}
    r1: {at: [200, 135]}
    r2: {at: [400, 40]}
    r3: {at: [400, 230]}
    r4: {at: [600, 135]}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "r1: RIB for 192.168.2.0/24":
    columns: [source, distance, next hop, state]
    rows:
      - [OSPF, "110", r2, best]
      - [static, "200", r3, inactive backup]
  "r1: FIB":
    columns: [prefix, egress]
    rows: [["192.168.2.0/24", "toward r2"]]
simulate:
  - caption: Packets only ever consult the FIB, a single fast lookup with the next hop already resolved.
    send: [{path: [h1, r1, r2, r4], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: The r1–r2 link fails. The control plane removes the OSPF route from the RIB and promotes the static, which was waiting there all along.
    links: {r1:r2: down}
    tables: {"r1: RIB for 192.168.2.0/24": {del: [OSPF], set: [[static, "200", r3, best]]}}
  - caption: The new winner is pushed down into the FIB, and the next packet takes the new signpost.
    tables: {"r1: FIB": {set: [["192.168.2.0/24", "toward r3"]]}}
    send: [{path: [h1, r1, r3, r4], label: "dst 192.168.2.10", color: "#2b8a3e"}]
```

```quiz
question: "Where does r1 look when it forwards each packet, and why not the other table?"
choices:
  - text: "The FIB: it holds only resolved winners, so one fast lookup gives the egress and next hop"
    correct: true
    why: "The RIB is for deciding; it holds every candidate and its scores. The FIB is the result of that decision, built for speed."
  - text: "The RIB, because it has every route including backups"
    why: "Choosing among candidates per packet would be far too slow. The choice is made once, in the control plane."
  - text: "Both, comparing them each time"
    why: "They're kept in step by the control plane. Packets only touch the FIB."
```

<details class="deeper"><summary>Going deeper: where the RIB and FIB live in FRR, SR Linux and Linux</summary>

The planning office and the signpost are separate programs on a real router, and you can query each.

**FRR.** Each protocol runs as its own daemon: `staticd` for static routes, `ospfd`, `bgpd`,
`bfdd`. They all hand their candidate routes to **zebra**, FRR's RIB manager. Zebra picks one winner
per prefix (lowest distance, then lowest metric), resolves its next hops, and writes the winner into
the Linux kernel over a netlink socket. The kernel's table is the FIB, and the kernel forwards the
packets. In `show ip route`, `>` marks the route zebra selected and `*` marks one that is installed
in the FIB. `ip route` in the Linux shell shows the kernel's copy, where FRR's routes carry a
protocol number (`proto 196` for static routes) and `metric 20`.

**SR Linux.** Protocol managers such as `static_route_mgr` feed the route table of each network
instance; the **FIB manager** (`fib_mgr`) programs the winners into the forwarding plane.
`show network-instance default route-table` prints the RIB, and its `Active` column says which
entry won and was programmed.

**Next-hop indirection.** A modern FIB doesn't copy the next hop into every route. Routes point at
a shared **next-hop object** (Linux `nhid`, SR Linux `next-hop-group`), and the object points at the
interface and MAC. When a link fails, the router rewrites one object, and a million routes that share
it move at once. This is called a hierarchical FIB, or Prefix Independent Convergence (PIC).

</details>

## Route selection: LPM, distance, and metric

Several routes may cover one destination address. The router ranks them in a strict three-step order. The first step happens per packet, in the FIB. The other two happen once, in the RIB, when the router decides which route for a prefix is copied into the FIB.

1. **Longest-prefix match always comes first.** Under Classless Inter-Domain Routing (CIDR, RFC 4632), prefixes can nest inside larger summaries. A `/32` matches 32 bits of the destination, a `/24` matches 24 bits, and the default route `0.0.0.0/0` matches 0 bits. The most specific prefix wins. It doesn't matter which protocol learned it or what its administrative score is.
2. **Administrative Distance (AD), or route preference, breaks ties on the exact same prefix.** Say two *different* sources offer the exact same prefix and length: a static route and OSPF both offer `192.168.2.0/24`. Their metrics can't be compared. So each source has a local trustworthiness rank, and the lowest number wins.
3. **The metric breaks ties within one source.** If one protocol offers two paths to the exact same prefix, the lower metric wins. If distance and metric both tie, the router can install both paths in the FIB and share the load: Equal-Cost Multi-Path (ECMP).

The standard says the same. RFC 1812 §5.2.4.3 lists these pruning rules: longest match, then the best metric among routes of one routing protocol, then "vendor policy". Its §5.2.4.4 suggests that vendor policy be an administrative preference, a number from 0 (most preferred) to 255 (never use). The actual values are each vendor's choice.

### Worked example: three routes for one destination

Suppose a router's routing table holds these four winning entries and a packet arrives for `192.168.2.10`:

| Prefix | Source | Distance / Preference | Next hop | Matches `192.168.2.10`? |
|---|---|---|---|---|
| `0.0.0.0/0` | static | 1 | `10.0.1.1` | Yes (0 bits) |
| `192.168.0.0/16` | OSPF | 110 | `10.0.1.1` | Yes (16 bits) |
| `192.168.2.0/24` | static | 1 | `10.0.1.1` | Yes (24 bits) |
| `192.168.2.10/32` | static | 200 | `10.0.2.1` | Yes (32 bits) — **wins** |

`192.168.2.10/32` has a terrible administrative score (`200`), but it matches all 32 bits of the destination. Longest match picks it at once, without ever comparing `200` against `1`.

Distance only matters when two entries have the **exact same** prefix and mask. That is how a **floating static route** works. Give a backup static route for `192.168.2.0/24` a worse distance than the primary route, such as `50` or `200`. It then waits quietly in the RIB until the primary disappears.

```show
title: The /32 wins before distance is ever looked at
text: The worked example's four routes on r1, and one packet for 192.168.2.10.
simplifies: Only the lookup is shown.
stage:
  nodes:
    h1: {at: [30, 135], kind: host}
    r1: {at: [200, 135]}
    r2: {at: [400, 40], label: "10.0.1.1"}
    r3: {at: [400, 230], label: "10.0.2.1"}
  links: [h1-r1, r1-r2, r1-r3]
tables:
  "r1: routes that match 192.168.2.10":
    columns: [prefix, source, distance, bits matched]
    rows:
      - ["0.0.0.0/0", static, "1", "0"]
      - ["192.168.0.0/16", OSPF, "110", "16"]
      - ["192.168.2.0/24", static, "1", "24"]
      - ["192.168.2.10/32", static, "200", "32"]
simulate:
  - caption: All four rows match. Longest prefix comes first, and the /32 matches all 32 bits, so it wins. Its distance of 200 is never compared with anything.
    send: [{path: [h1, r1, r3], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: A packet for 192.168.2.11 doesn't match the /32. The /24 is now the longest match, and it goes via 10.0.1.1.
    send: [{path: [h1, r1, r2], label: "dst 192.168.2.11", color: "#c2255c"}]
```

```quiz
question: "When does administrative distance decide between two routes?"
choices:
  - text: "Only when two sources offer exactly the same prefix and length"
    correct: true
    why: "Longest match is applied first. Distance only breaks ties between routes for the identical prefix, like a static and an OSPF route for the same /24."
  - text: "Always, before longest-prefix match"
    why: "Then the /32 with distance 200 would lose to the default route with distance 1, and specific routes could never override summaries."
  - text: "Only between two routes from the same protocol"
    why: "Within one protocol the metric decides. Distance compares different sources."
```

## Recursive next hops and ECMP

In a large network, you could point thousands of service prefixes at a physical link address. But then every route is tied to one cable. Instead, routers point service routes at a remote router's **loopback address**. A loopback is a virtual `/32` interface, and it stays reachable as long as any path to that router exists. The loopback isn't directly connected, so the RIB has to look it up in turn: **recursive next-hop resolution**.

1. Look up service route `10.44.0.0/24` → next hop is `10.255.0.4` (not directly connected).
2. Look up `10.255.0.4/32` in the RIB → next hop is `10.0.1.1` (directly connected on link `r1–r2`).
3. Flatten the result into the FIB: `10.44.0.0/24` exits toward `10.0.1.1`.

Recursion happens once, in the control plane, never per packet. Later the route to `10.255.0.4/32` may move to a backup link, or gain a second equal-cost path. Then the RIB re-resolves every route that depends on it, automatically. If the resolving route disappears, the recursive route becomes **unresolved** and is removed from the FIB.

Implementations also guard against circular resolution, where route A resolves through B and B resolves back through A. A route is never allowed to resolve its next hop through itself.

When a prefix resolves to several equal-cost paths, the router uses ECMP forwarding. It could alternate packets round-robin, but that would deliver one Transmission Control Protocol (TCP) connection's segments out of order. The receiver then sends duplicate acknowledgements, the sender mistakes them for loss, and it halves its congestion window.

So routers use **per-flow hashing** instead (RFC 2991 §4). The router hashes the packet's flow fields: source IP and destination IP, and ideally the protocol and the source and destination ports too (the **5-tuple**). It maps the hash onto one of the next hops. Every packet in one flow takes the same link, while many flows spread across all the links.

```show
title: One loopback, two equal paths, many flows
text: r1 has 10.44.0.0/24 via r4's loopback 10.255.0.4, and OSPF reaches 10.255.0.4/32 via both r2 and r3 at equal cost.
simplifies: Hashing results are illustrative. Recursion is shown once, as the control plane does it.
stage:
  nodes:
    h1: {at: [30, 135], kind: host}
    r1: {at: [200, 135]}
    r2: {at: [400, 40]}
    r3: {at: [400, 230]}
    r4: {at: [600, 135], label: "lo 10.255.0.4"}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "r1: FIB after resolution":
    columns: [prefix, resolved via]
    rows: []
simulate:
  - caption: The control plane looks up 10.44.0.0/24 and finds next hop 10.255.0.4, which isn't connected. It looks up 10.255.0.4/32 and finds two equal-cost paths, via r2 and via r3. It writes the flattened result into the FIB once.
    tables: {"r1: FIB after resolution": {set: [["10.44.0.0/24", "r2 and r3 (ECMP)"]]}}
  - caption: Each flow's source and destination addresses and ports are hashed. Flow A lands on r2, flow B on r3, and each stays on its own path so its packets arrive in order.
    send:
      - {path: [h1, r1, r2, r4], label: flow A, color: "#e8590c"}
      - {path: [h1, r1, r3, r4], label: flow B, color: "#c2255c", at: 0.3}
  - caption: The r1–r2 link fails. Only the route to 10.255.0.4/32 changes, but every route that depends on it is re-resolved automatically, so 10.44.0.0/24 now uses r3 alone.
    links: {r1:r2: down}
    tables: {"r1: FIB after resolution": {set: [["10.44.0.0/24", "r3 only"]]}}
    send: [{path: [h1, r1, r3, r4], label: flow A, color: "#e8590c"}]
```

```quiz
question: "Why do routers hash flows across ECMP paths instead of alternating packets?"
choices:
  - text: "Alternating would deliver one TCP connection's segments out of order, which TCP treats as loss"
    correct: true
    why: "Two paths never have identical delay. Keeping each flow on one path keeps its packets in order, while many flows still spread out."
  - text: "Alternating needs both paths to have the same metric"
    why: "ECMP paths already have equal cost. The problem is reordering, not the metric."
  - text: "Hashing makes each flow use both links at once"
    why: "It does the opposite: each flow uses one link. Spreading comes from having many flows."
```

<details class="deeper"><summary>Going deeper: how a hash becomes a path, and why it sometimes doesn't spread</summary>

The hash is just a number computed from header fields. The router then maps that number onto one of
the N next hops. Two mappings are common:

- **Modulo-N:** `hash mod N`. Simple, but when one next hop of four fails, N changes and almost
  every flow lands on a different path, even flows whose path was fine. RFC 2992 analyses this.
- **Hash-threshold:** the hash range is cut into N equal slices, one per next hop. When a next hop
  leaves, only the flows next to the changed boundaries move. The Linux kernel has used this for
  IPv4 since version 4.4 and for IPv6 since 4.16.
- **Resilient hashing:** a fixed table of buckets, each pointing at a next hop. A failure only
  re-points the failed path's buckets, so no healthy flow moves. Linux offers it as a nexthop group
  of `type resilient`; switching chips, Application-Specific Integrated Circuits (ASICs), offer it for load balancers and anycast.

Which fields go into the hash matters as much. Linux's default for IPv4,
`net.ipv4.fib_multipath_hash_policy = 0`, hashes only source and destination address, so every
connection between two hosts takes the same path. Policy `1` adds the protocol and the source and
destination ports. Tunnels hide the inner ports, so fabrics often hash on the outer User Datagram Protocol (UDP) source port,
which Virtual Extensible LAN (VXLAN) and similar encapsulations set from a hash of the inner flow for exactly this reason.

</details>

## Fast failure detection: why BFD exists

Unplug a cable from a router and the interface loses carrier. The router withdraws the routes through it at once. But in real networks, routers often connect across Ethernet switches, optical transponders or carrier circuits. If the remote router freezes, or a fiber breaks on the far side of a switch, the local Ethernet link stays **up**. Nothing tells the router.

Static routes have no keepalive at all, so they keep sending traffic into the dead path forever: a **blackhole**. Dynamic routing protocols do send hellos, but their defaults are slow. OSPF waits 40 seconds by default, and BGP 90 to 180 seconds. They are slow on purpose: running millisecond timers inside every routing daemon wastes processor time and risks control-plane instability.

**BFD** (RFC 5880) separates the question "is the path alive?" from routing. One lightweight heartbeat watches the forwarding path every few hundred milliseconds or faster. The moment the path fails, it tells every client that subscribed: static routes, OSPF, IS-IS, BGP, the Virtual Router Redundancy Protocol (VRRP).

```show
title: A frozen router behind a switch, without and with BFD
text: r1 has a static route via r2, across a provider switch, and a floating backup via r3.
simplifies: Slowed down; BFD runs every 300 ms with multiplier 3.
stage:
  nodes:
    h1: {at: [30, 135], kind: host}
    r1: {at: [200, 135]}
    sw: {at: [400, 40], kind: switch, label: provider}
    r2: {at: [600, 40]}
    r3: {at: [400, 230]}
  links: [h1-r1, r1-sw, sw-r2, r1-r3]
start:
  ports:
    r1:sw: {text: link up, tone: ok}
simulate:
  - caption: r2 freezes. r1's own link to the switch stays up, so nothing tells r1. Without BFD the static route stays in the FIB, and every packet is lost, for ever.
    ports: {r2:sw: {text: frozen, tone: bad}}
    send: [{path: [h1, r1, sw, r2], label: "dst via r2", color: "#c92a2a", drop: "r2 frozen"}]
  - caption: With BFD, r1 and r2 exchange Control packets every 300 ms. When three in a row go missing, r1 declares the session Down, about 900 ms after the freeze.
    send: [{path: [r1, sw, r2], label: BFD, color: "#1c7ed6", drop: "no answer", pdu: {proto: BFD Control, State: Up, Detect Mult: "3", Min TX: 300 ms}, tag: [State]}]
    ports: {r1:sw: {text: "BFD Down", tone: bad}}
  - caption: BFD tells its client, the static route, which is withdrawn. The floating backup via r3 takes over.
    send: [{path: [h1, r1, r3], label: "now via r3", color: "#2b8a3e"}]
```

```quiz
question: "Why don't routers just run OSPF hellos every 100 ms instead of using BFD?"
choices:
  - text: "Fast timers inside every routing daemon waste processor time and risk instability; BFD is one lightweight heartbeat many protocols share"
    correct: true
    why: "BFD separates liveness from routing. One session can serve static routes, OSPF, BGP and VRRP at once."
  - text: "OSPF can't send hellos faster than once a second"
    why: "Some implementations allow sub-second hellos. The reason is cost and stability, not impossibility."
  - text: "BFD packets are encrypted"
    why: "BFD can authenticate but isn't encrypted. Its value is speed and sharing."
```

<details class="deeper"><summary>Going deeper: BFD's family, and where it runs</summary>

**Single-hop BFD** (RFC 5881) watches one link between direct neighbours: UDP port 3784, TTL 255.
That's what this module's labs run.

**Multihop BFD** (RFC 5883) watches a path across several routers, for example between two BGP
speakers' loopbacks. It uses UDP port 4784. Its packets lose TTL on the way, so the TTL 255 check
can't apply; RFC 5883 §6 says implementations should use BFD's cryptographic authentication
instead, and FRR also offers an optional `minimum-ttl` check for multihop peers. The Echo function
must not be used multihop (RFC 5883 §3).

**BFD on Link Aggregation Group (LAG) members** (micro-BFD, RFC 7130) runs one session on each
member link of the bundle, on UDP port 6784, so one dead member can be taken out of the bundle.

**Where the timers run.** On a software router, BFD packets are built by a user-space daemon (FRR's
`bfdd`), so a busy central processing unit (CPU) or a container scheduler pause can delay them and trigger a false failure.
Many hardware routers run BFD on the line card instead. How short an interval a router sustains
depends on its model, whether BFD runs in software or on the line card, how many sessions it carries
and how busy its CPU is, so vendors publish minimum intervals and session counts per platform.
FRR's default is 300 ms × 3, which is where the `routing-bfd` lab starts; check the vendor's figure before going lower.

</details>

## Inside BFD: packet format, state machine, and timers

Single-hop BFD for IPv4 and IPv6 (RFC 5881) runs over User Datagram Protocol (UDP) destination port **3784**. The source port is in the dynamic range `49152–65535`.

Every single-hop BFD Control packet MUST be sent with `TTL = 255` (IPv4) or `Hop Limit = 255` (IPv6). Receivers drop any packet whose TTL is not `255`. Each router on the way lowers the TTL, so a packet with 255 can only come from a direct neighbor. This is the Generalized TTL Security Mechanism (GTSM), and it means an attacker off the link can't fake a BFD teardown.

A BFD Control packet is a fixed 24-byte header (RFC 5880 §4.1):

```figure
type: header
title: BFD Control packet
note: "Layout from RFC 5880 §4.1."
fields:
  - {name: Version, short: Vers, bits: 3, value: 1, about: "BFD version"}
  - {name: Diagnostic, short: Diag, bits: 5, highlight: true, about: "Why the session last left Up"}
  - {name: State, short: Sta, bits: 2, highlight: true, about: "Session state: 0 AdminDown, 1 Down, 2 Init, 3 Up"}
  - {name: P, bits: 1, about: "Poll: sender asks for a reply carrying Final"}
  - {name: F, bits: 1, about: "Final: reply to a Poll"}
  - {name: C, bits: 1, about: "Control Plane Independent: BFD keeps running if the control plane restarts"}
  - {name: A, bits: 1, about: "Authentication Present: an auth section follows"}
  - {name: D, bits: 1, about: "Demand mode: sender relies on demand mode instead of periodic packets"}
  - {name: M, bits: 1, about: "Multipoint: reserved for point-to-multipoint BFD, must be 0"}
  - {name: Detect Mult, bits: 8, about: "Detection Multiplier: missed packets tolerated before declaring the session down"}
  - {name: Length, bits: 8, about: "Length of the whole BFD packet in bytes (24 with no authentication)"}
  - {name: My Discriminator, short: My Disc, bits: 32, about: "Sender's non-zero session ID"}
  - {name: Your Discriminator, short: Your Disc, bits: 32, about: "Session ID learned from the peer (0 until heard)"}
  - {name: Desired Min TX Interval, short: Min TX, bits: 32, about: "Fastest rate the sender wants to transmit, in microseconds"}
  - {name: Required Min RX Interval, short: Min RX, bits: 32, about: "Fastest rate the sender can receive, in microseconds"}
  - {name: Required Min Echo RX Interval, short: Echo RX, bits: 32, about: "Fastest echo rate the sender supports (0 = no echo)"}
```

| Field | Size | Purpose |
|---|---|---|
| `Vers` / `Diag` | 3 + 5 bits | Version (`1`) and diagnostic code for the last state change (`1` = Control Detection Time Expired, `3` = Neighbor Signaled Session Down, `7` = AdminDown) |
| `Sta` | 2 bits | Session state: `0` = AdminDown, `1` = Down, `2` = Init, `3` = Up |
| Flags (`P`, `F`, `C`, `A`, `D`, `M`) | 6 bits | `P` = Poll (requesting parameter change), `F` = Final (acknowledging Poll), `C` = Control Plane Independent, `A` = Auth, `D` = Demand, `M` = Multipoint |
| `Detect Mult` | 8 bits | Number of consecutive missed packets before declaring the peer dead |
| `My Discriminator` | 32 bits | Non-zero local session ID chosen by the sender |
| `Your Discriminator` | 32 bits | Echo of the peer's discriminator (`0` if not yet learned) |
| `Desired Min TX Interval` | 32 bits | Fastest interval (in microseconds) the sender wishes to transmit |
| `Required Min RX Interval` | 32 bits | Fastest interval (in microseconds) the sender can receive |
| `Required Min Echo RX Interval` | 32 bits | Fastest Echo interval (in microseconds) the sender can loop (`0` = Echo unsupported) |

### The three-way handshake

A fiber can break in one direction only. BFD must never bring a session up on one side in that case. So it runs a four-state machine (RFC 5880 §6.2):

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Receive Down from peer
  Down --> Up: Receive Init from peer
  Init --> Up: Receive Init or Up from peer
  Init --> Down: Detect timer expires or receive AdminDown
  Up --> Down: Detect timer expires or receive Down/AdminDown
```

Each router picks a **discriminator**, a session ID, and sends it as `My Discriminator`. It echoes the peer's ID back as `Your Discriminator`.

1. Both peers begin in **Down**, with `Your Discriminator = 0`: they haven't heard each other yet.
2. Router B hears A's `Down`. B records A's discriminator and moves to **Init**.
3. A hears B's `Init`, which echoes A's discriminator. Now A knows both directions work, and it moves to **Up**.
4. B hears A's `Up` and moves to **Up** too.

**AdminDown** signals a planned shutdown, so the peer knows the teardown was on purpose.

<details class="deeper"><summary>Going deeper: the Diagnostic code, and how to read a BFD failure</summary>

When a session leaves Up, the router writes the reason into its next packets' **Diagnostic** field
(RFC 5880 §4.1), and `show bfd peers` prints it. Reading it tells you *which side* noticed first.

| Code | Name | What it means in practice |
|---|---|---|
| 0 | No Diagnostic | The session hasn't failed |
| 1 | Control Detection Time Expired | *This* router stopped hearing packets: path down, peer frozen, or a CPU pause |
| 2 | Echo Function Failed | Echo packets stopped looping back, though Control packets still arrive |
| 3 | Neighbor Signaled Session Down | The *peer* said Down first; look at the peer's diagnostic for the cause |
| 4 | Forwarding Plane Reset | The peer's forwarding plane restarted |
| 5 | Path Down | An underlying path told BFD it failed |
| 7 | Administratively Down | Someone shut the session on purpose |

A typical one-way failure shows code 1 on one router and code 3 on the other: the router that stopped
hearing declares Down and says so, and the peer, which can still hear, takes it down on request.
The session then restarts from Down and stays there until packets flow both ways again. When a
session goes AdminDown, or the peer signals AdminDown, RFC 5882 §3.2 splits clients in two: one
with its own liveness check (OSPF or BGP hellos) should not treat it as a path failure, while one
with no other check, such as a static route, should treat it as Down.

</details>

```show
title: The BFD handshake with discriminators
text: rA and rB bring up a single-hop BFD session. rA picks discriminator 11, rB picks 22.
simplifies: One packet per state change, slowed down. Timers are shown in the next section.
stage:
  nodes:
    rA: {at: [80, 135]}
    rB: {at: [480, 135]}
  links: [rA-rB]
tables:
  "session state":
    columns: [router, state]
    rows: [[rA, Down], [rB, Down]]
simulate:
  - caption: rA starts in Down and doesn't know rB's discriminator yet, so Your Discriminator is 0.
    send: [{from: rA, to: rB, label: "Down", color: "#1c7ed6", pdu: {proto: BFD Control, State: Down, My Discr: "11", Your Discr: "0", TTL: "255"}, tag: [State, Your Discr]}]
  - caption: rB records 11 and moves to Init, echoing rA's discriminator. That proves rB hears rA.
    send: [{from: rB, to: rA, label: "Init", color: "#1c7ed6", pdu: {proto: BFD Control, State: Init, My Discr: "22", Your Discr: "11", TTL: "255"}, new: [Your Discr], tag: [State, Your Discr]}]
    tables: {"session state": {set: [[rB, Init]]}}
  - caption: rA sees its own 11 echoed, so both directions work. It goes Up and says so.
    send: [{from: rA, to: rB, label: "Up", color: "#2b8a3e", pdu: {proto: BFD Control, State: Up, My Discr: "11", Your Discr: "22", TTL: "255"}, new: [State, Your Discr], tag: [State]}]
    tables: {"session state": {set: [[rA, Up]]}}
  - caption: rB hears Up and goes Up too. A one-way fiber could never get this far, because one side would never see its discriminator echoed.
    tables: {"session state": {set: [[rB, Up]]}}
```

### Asymmetric timer negotiation and jitter

Unlike OSPF, BFD timers don't need to match. Each direction runs at the speed of the slower router (RFC 5880 §6.8.3–§6.8.4):

- Router A's actual send interval = `max(A Desired Min TX, B Required Min RX)`.
- Router B's detection time for A = `A Detect Mult × A actual send interval`.

Notice that each router uses the **remote** router's `Detect Mult` to work out how long to wait before declaring that peer dead. A worked example:

| | Router A | Router B |
|---|---|---|
| Advertises | `TX = 100 ms, RX = 100 ms, Mult = 3` | `TX = 300 ms, RX = 200 ms, Mult = 4` |
| Actually sends every | `max(100, 200) = 200 ms` | `max(300, 100) = 300 ms` |
| The other side declares it dead after | `3 × 200 = 600 ms` (B waits) | `4 × 300 = 1,200 ms` (A waits) |

To change timers without dropping an `Up` session, a router sets the **Poll (`P`)** bit. The peer replies with **Final (`F`)**, and both switch over smoothly.

Hundreds of sessions sending in step would spike the processor. To prevent that, RFC 5880 §6.8.7 subtracts a random 0–25% jitter from every transmit interval. When `Detect Mult = 1`, the reduction must be between 10% and 25%, so one late packet can't by itself exceed the detection time.

### Asynchronous mode versus Echo mode

In **Asynchronous mode**, both peers exchange Control packets on UDP `3784`, through their BFD daemons.

In **Echo mode** (RFC 5880 §3.2, RFC 5881 §4), a router also sends fast packets on UDP `3785`. They are addressed to *its own* IP address but sent to the neighbor's MAC address. So the neighbor's forwarding plane loops each one straight back, without touching its BFD daemon. That tests the data plane directly, at high speed. Meanwhile Control packets on UDP `3784` keep the session alive at a slower rate. Echo mode works only on single-hop links.

```quiz
question: "rA advertises TX 100 ms, RX 100 ms, multiplier 3; rB advertises TX 300 ms, RX 200 ms, multiplier 4. How long does rB wait before declaring rA dead?"
choices:
  - text: "600 ms: rA sends every max(100, 200) = 200 ms, times rA's multiplier 3"
    correct: true
    why: "rA can't send faster than rB is willing to receive, so it sends every 200 ms. rB uses rA's advertised multiplier to time it out."
  - text: "300 ms: rA's 100 ms times 3"
    why: "rA wants 100 ms but rB will only receive every 200 ms, so rA actually sends every 200 ms."
  - text: "800 ms: 200 ms times rB's own multiplier 4"
    why: "The waiting router uses the remote router's multiplier. rB's own 4 is what rA uses for rB."
```

```quiz
question: "Why must single-hop BFD packets be sent with TTL 255, and dropped if they arrive with anything else?"
choices:
  - text: "A packet from off the link would have lost at least 1 on the way, so TTL 255 proves the sender is directly attached"
    correct: true
    why: "That's the Generalized TTL Security Mechanism. A remote attacker can't forge a BFD Down that arrives with TTL 255."
  - text: "So BFD packets can cross the whole network"
    why: "Single-hop BFD never leaves the link. The high TTL is a check, not a range."
  - text: "Because 255 means Up in the state field"
    why: "State is a separate 2-bit field. TTL is in the IP header."
```

## What goes wrong and how you'd see it

- **Unresolved recursive next hop.** A static route is in the running configuration, yet packets drop with Destination Net Unreachable. The RIB or the next-hop tracking table shows the recursive gateway as `unresolved`.
- **Silent blackhole on a static route.** A transit router freezes behind a switch, while the local Ethernet interface stays `Up`. Without BFD, the primary static route stays in the FIB and the floating backup never takes over.
- **Address-only ECMP imbalance.** Two servers open dozens of parallel TCP flows between the same pair of IP addresses, yet one link sits idle. The router hashes only the source and destination IP, not the 5-tuple, so every flow lands on the same path.
- **Over-aggressive BFD timers.** Set 10 ms intervals on a software router, and brief processor pauses trigger false `Control Detection Time Expired` flaps. Every routing protocol subscribed to BFD flaps with it.

```quiz
question: "A static route is in the configuration, but packets to its prefix get Destination Net Unreachable. What is the likely cause?"
choices:
  - text: "Its recursive next hop is unresolved, so the route never made it into the FIB"
    correct: true
    why: "A static route needs its next hop to be reachable through another route. If that lookup fails, the route stays in config but not in the FIB."
  - text: "BFD is running too fast"
    why: "Over-aggressive BFD causes flaps, not a permanently missing route."
  - text: "ECMP is hashing on IP addresses only"
    why: "That causes imbalance between links, not unreachability."
```

## Seen in a running lab

In `routing-bfd`, r2 (FRR) and r1 (SR Linux) run BFD for the static route between them. Once the
session is up, FRR's peer view shows each field this lesson describes: the two discriminators, the
state, the negotiated transmit and receive intervals, and the detect multiplier.

This was captured after the lab's Task 1, with r1 configured for 100 ms intervals and r2 on FRR's
defaults:

```text
r2# show bfd peers
BFD Peers:
	peer 10.0.1.0 vrf default
		ID: 1513816097
		Remote ID: 16385
		Active mode
		Status: up
		Uptime: 48 second(s)
		Diagnostics: ok
		Remote diagnostics: ok
		...
		Local timers:
			Detect-multiplier: 3
			Receive interval: 300ms
			Transmission interval: 300ms
			...
		Remote timers:
			Detect-multiplier: 3
			Receive interval: 1000ms
			Transmission interval: 1000ms
			...
r1# info from state / bfd
    ...
        peer 16385 {
            ...
            remote-discriminator 1513816097
            session-state UP
            remote-session-state UP
            ...
            remote-minimum-receive-interval 300000
            active-transmit-interval 1000000
            active-receive-interval 1000000
            remote-multiplier 3
```

`ID` is r2's own discriminator and `Remote ID` is r1's. r1 shows the same two numbers the other way
round (`peer 16385`, `remote-discriminator 1513816097`).

The local timers are FRR's defaults: 300 ms each way, multiplier 3. The remote timers are what r1
advertises in its packets. They show 1000 ms, not the 100 ms configured, because this virtual
SR Linux holds BFD at a 1,000 ms floor; the `routing-bfd` workbook covers this. SR Linux shows
intervals in microseconds, so `1000000` is 1 s.

The time r2 waits before declaring r1 down is r1's detect multiplier times the agreed interval at
which r1 sends: the larger of r1's desired transmit interval and r2's required receive interval
(RFC 5880 §6.8.4). Here that is 3 × max(1000 ms, 300 ms) = 3 seconds.

## Check your understanding

1. A router has `10.20.0.0/16` (static, distance 1) and `10.20.5.0/24` (OSPF, distance 110). Which route does a packet to `10.20.5.9` take, and why?

   <details class="deeper"><summary>Answer</summary>

   `10.20.5.0/24` via OSPF. Longest-prefix match (`/24` vs `/16`) is always evaluated before administrative distance. Distance only breaks ties between routes for the exact same prefix and length.

   </details>

2. Why do routers flatten recursive next hops in the control plane (RIB) instead of resolving them in the data plane (FIB) for each packet?

   <details class="deeper"><summary>Answer</summary>

   Flattening in the RIB keeps data-plane forwarding to a single lookup per packet. If the underlying loopback route moves, the control plane updates the flattened FIB pointer once for all dependent routes.

   </details>

3. Router A configures BFD with `TX = 100 ms, RX = 100 ms, Mult = 3`. Router B configures `TX = 250 ms, RX = 200 ms, Mult = 5`. How often does B send packets to A, and how long does A wait before declaring B dead?

   <details class="deeper"><summary>Answer</summary>

   B sends at `max(B TX 250 ms, A RX 100 ms) = 250 ms`. A uses B's multiplier (`5`), so A detects B dead in `5 × 250 ms = 1,250 ms`.

   </details>

4. Why does single-hop BFD require `TTL = 255` on every Control packet?

   <details class="deeper"><summary>Answer</summary>

   Each router hop decrements TTL by 1, so only a directly attached neighbor can deliver a packet with TTL still equal to 255. That prevents remote attackers multiple hops away from forging BFD packets to tear down a session.

   </details>

## Where you'll see this

- `routing-static`: RIB vs FIB, ARP vs ND, longest-prefix match, recursive next hops, floating statics and ECMP.
- `routing-bfd`: BFD three-way handshake, asymmetric timers, static-route failover and Echo mode.
- `routing-route-selection`: administrative distance and vendor defaults across SR Linux and FRR.
- `routing-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 1812 §5.2.2](https://www.rfc-editor.org/rfc/rfc1812#section-5.2.2): IP header validation; §5.2.4.3 pruning rules; §5.2.4.4 administrative preference; §5.2.7.1 Destination Unreachable codes; §5.2.7.2 Redirect.
- [RFC 1191 §4](https://www.rfc-editor.org/rfc/rfc1191#section-4): Fragmentation Needed with the next-hop MTU.
- [RFC 8200](https://www.rfc-editor.org/rfc/rfc8200) and [RFC 4443 §3.2–§3.3](https://www.rfc-editor.org/rfc/rfc4443#section-3.2): IPv6 Hop Limit, no header checksum, Packet Too Big (type 2) and Time Exceeded (type 3).
- [RFC 3704](https://www.rfc-editor.org/rfc/rfc3704): reverse-path filtering.
- [Linux kernel: ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `send_redirects` (default on), `fib_multipath_hash_policy` (0 Layer 3, 1 Layer 4, 2 inner Layer 3, 3 custom), `ip_forward`, `rp_filter`.
- [Linux commit 0e884c78ee19](https://github.com/torvalds/linux/commit/0e884c78ee19) (IPv4 hash-based multipath, v4.4) and [3d709f69a3e7](https://github.com/torvalds/linux/commit/3d709f69a3e749f4d1c195dab499df8ab66e25a8) (IPv6 hash-threshold, v4.16).
- [ip-nexthop(8)](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): shared next-hop objects and `resilient` groups.
- [RFC 2991 §4](https://www.rfc-editor.org/rfc/rfc2991#section-4) and [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992): per-flow ECMP hashing; modulo-N versus hash-threshold.
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): VXLAN outer UDP source port from a hash of the inner packet.
- [draft-ietf-rtgwg-bgp-pic](https://datatracker.ietf.org/doc/draft-ietf-rtgwg-bgp-pic/): hierarchical FIB and Prefix Independent Convergence.
- [FRR: zebra](https://docs.frrouting.org/en/latest/zebra.html) and [FRR source, `lib/route_types.pl`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/route_types.pl): `>` selected, `*` FIB route; [`zebra/rt_netlink.h`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt_netlink.h) `RTPROT_ZSTATIC 196`; [`zebra/rt.h`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt.h) kernel metric 20.
- [SR Linux applications](https://documentation.nokia.com/srlinux/25-7/books/config-basics/sr-linux-applications.html): `fib_mgr`, `static_route_mgr` and the other managers.
- [RFC 5880 §4.1, §6.2, §6.8.3, §6.8.7](https://www.rfc-editor.org/rfc/rfc5880#section-6.2): BFD fields, diagnostics, state machine, timer rules and jitter (10–25% when Detect Mult is 1).
- [RFC 5881](https://www.rfc-editor.org/rfc/rfc5881), [RFC 5883 §3, §5–§6](https://www.rfc-editor.org/rfc/rfc5883#section-5) and [RFC 7130](https://www.rfc-editor.org/rfc/rfc7130): single-hop (3784), multihop (4784, no Echo) and micro-BFD (6784).
- [RFC 5882 §3.2](https://www.rfc-editor.org/rfc/rfc5882#section-3.2): how clients treat AdminDown.
- [FRR: BFD](https://docs.frrouting.org/en/latest/bfd.html): `bfdd` defaults (300 ms, multiplier 3) and `minimum-ttl`.
