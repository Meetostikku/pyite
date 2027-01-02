# ECMP hashing, asymmetry, and stateful devices

## Introduction

**What this lesson is about.** When only one path exists between two hosts, troubleshooting is linear: walk the chain until
packets stop. Real networks rarely have just one path. They run **Equal-Cost Multi-Path (ECMP)**
links for capacity and redundancy, and their forward and return routes do not always mirror each
other. This lesson explains how routers choose among parallel paths, why standard tools mislead you
when they do, and why a stateful firewall turns harmless routing asymmetry into a hard outage.

**A quick recap.** The primer, `tshoot-primer`, tells where the troubleshooting method comes from,
and `tshoot-reading-evidence-and-captures` shows what traceroute and captures prove. Both assumed,
mostly, that a packet and its reply follow one path. This reading drops that assumption.

**Where it came from.** The issues of spreading traffic over equal-cost paths were set out in
November 2000, in Request for Comments (RFC) 2991, "Multipath Issues in Unicast and
Multicast Next-Hop Selection", by D. Thaler of Microsoft and C. Hopps of NextHop Technologies
([RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html)). Its answer, keeping each flow on one path,
is the first section below. Who measured asymmetry, who first described the firewall problem, and
how often traceroute drew false paths are told in folds beside each mechanism.

**Where this lesson fits.** It is the troubleshooting module's last reading, after `tshoot-primer`,
`tshoot-reading-evidence-and-captures` and `tshoot-reading-mtu-and-pmtud`. The lab
`tshoot-asymmetry-ecmp` comes next and puts it to work; the module ends with `tshoot-capstone`.

## Before you start

- The troubleshooting primer and the reading on evidence and captures: narrowing down along the path,
  what traceroute sends, and the three segments that open a Transmission Control Protocol (TCP)
  connection.
- How a link-state routing protocol such as Open Shortest Path First (OSPF) adds up link costs, and
  that two paths can end up with the same total.
- What a firewall does, in general: it lets some packets through and drops others.

## Why per-flow hashing beats per-packet load balancing

Suppose a router learns two equal-cost routes to the same prefix: for example, two
OSPF paths with the same total cost. It installs both next hops in its Forwarding
Information Base (FIB). How should it pick which next hop gets each packet?

A tempting idea is **per-packet round-robin**: send packet 1 on the upper link, packet 2 on the
lower link, packet 3 on the upper link. In practice, per-packet splitting wrecks
TCP performance. If the two paths differ by even a millisecond of delay,
packets from the same connection arrive out of order. The receiver sends duplicate acknowledgments
(ACKs). The sender takes the reordering for packet loss, retransmits early (fast retransmit), and
cuts its congestion window, the amount of data it allows itself in flight, in half
([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2) on fast retransmit;
[RFC 5681 §3.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.2) on the halving).

Instead, routers keep each conversation on one path, and spread the conversations. This is
**per-flow hashing**, described in Request for Comments (RFC) 2991 and RFC 2992. A **flow** is one
conversation: the packets that share the same addresses, protocol and ports.

The router feeds those
header fields into a fast hash function, and maps the result to one of the N equal-cost next hops.
Every packet of a flow has the same header fields, so it gets the same hash and rides the same
link. Packet order is kept, while *different* flows spread across all the parallel links. Each of the
parallel paths is called a **leg**.

When RFC 2991 was written, some routers did split traffic packet by packet. It lists three things that go wrong
([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)). Reordering, described above, is
one. The second is that parallel paths may have different Maximum Transmission Units (MTUs), so the
largest packet that fits can change from one packet to the next. The third concerns you directly:
ping and traceroute become less reliable, and may show completely wrong results.

Per-flow hashing has its own cost. It balances flows, not bytes, and the shares even out only when
there are many flows. The RFC says these methods suit routers carrying many flows better than, for
example, a small business network ([RFC 2991 §5](https://www.rfc-editor.org/rfc/rfc2991.html#section-5)).
It follows (the lesson's own inference) that with a handful of connections, a lopsided split can be plain chance.

```show
title: Per-packet splitting reorders a flow; per-flow hashing doesn't
text: One TCP connection crosses a router with two equal-cost paths, one slightly slower than the other.
simplifies: Generic stage; three packets of one connection, and the delay difference is exaggerated to make the reordering visible.
stage:
  nodes:
    src: {at: [60, 160], kind: host, label: Host A}
    edge: {at: [300, 160], label: edge router}
    up: {at: [560, 50], label: upper path}
    lo: {at: [560, 270], label: "lower path (slower)"}
    far: {at: [800, 160], label: far edge}
    dst: {at: [960, 160], kind: host, label: Server B}
  links: [src-edge, edge-up, edge-lo, up-far, lo-far, far-dst]
simulate:
  - caption: "Per-packet round-robin: segment 1 goes up, segment 2 down, segment 3 up. Segment 2 takes the slower path and arrives after segment 3."
    send:
      - {path: [src, edge, up, far, dst], label: "seg 1", color: "#e8590c"}
      - {path: [src, edge, lo, far, dst], label: "seg 2", color: "#c2255c", at: 0.2}
      - {path: [src, edge, up, far, dst], label: "seg 3", color: "#e8590c", at: 0.3}
  - caption: Server B sees 1, 3, 2 and sends duplicate ACKs. Host A takes the reordering for loss, retransmits and halves its sending rate.
    send: [{path: [dst, far, up, edge, src], label: "dup ACK", color: "#1c7ed6"}]
  - caption: "Per-flow hashing: every segment has the same addresses and ports, so the same hash, so the same path. They arrive in order."
    send:
      - {path: [src, edge, up, far, dst], label: "seg 1", color: "#2b8a3e"}
      - {path: [src, edge, up, far, dst], label: "seg 2", color: "#2b8a3e", at: 0.2}
      - {path: [src, edge, up, far, dst], label: "seg 3", color: "#2b8a3e", at: 0.4}
```

```quiz
question: "Why does a router hash per flow rather than alternate packets across equal-cost paths?"
choices:
  - text: "Hashing is faster to compute than alternating"
    why: "Speed isn't the point; alternating is trivial to compute too. The problem is what alternating does to TCP."
  - text: "So every packet of one flow takes the same path and arrives in order"
    correct: true
    why: "Reordering makes TCP see duplicate ACKs, retransmit and slow down; per-flow hashing avoids it while still spreading different flows."
  - text: "So both paths carry exactly the same amount of traffic"
    why: "Per-flow hashing spreads flows, not bytes; one big flow can still load one path more than the other."
```

## Inside the hash: from header fields to a next hop

A hash function turns a handful of header fields into one number, the same number every time for
the same input. The router then needs a rule that turns that number into one of its N next hops.
The rule matters more than it looks, because it decides how many flows move when a next hop comes
or goes.

RFC 2992 analyzes a rule called **hash-threshold**, which Linux's multipath next-hop groups use by default
([kernel documentation](https://docs.kernel.org/networking/nexthop-group-resilient.html)). Picture the hash's whole range of
values as a ruler, cut into N equal regions, one per next hop. A packet goes to the next hop whose
region its hash value falls in. With equal regions and a hash whose output is spread evenly, each
next hop gets about 1/N of the flows.

A worked example with a toy 8-bit hash (values 0 to 255) and four next hops, nh1 to nh4: the
regions are 0–63, 64–127, 128–191 and 192–255. A client at 10.0.1.10, source port 50001, opens a
connection to 192.168.2.10 port 443. Suppose its five header fields hash to 141. That falls in
128–191, so every packet of that connection leaves through nh3. A second connection from the same
client on source port 50002 hashes to some other value, say 40, and leaves through nh1.

Real
hashes are wider. The Linux kernel spreads a 31-bit hash value over its next hops this way, each
next hop owning the range up to an upper bound. A next hop given a larger `weight` in `ip route`
owns a proportionally larger range (unequal-cost multipath).

Now nh2 fails. The three survivors stretch to cover the ruler: nh1 0–85, nh3 86–170, nh4 171–255.
Flows that were on nh2 must move, since their link is gone. But the boundaries moved too: a flow
that hashed to 180 was on nh3 and is now on nh4, although nh3 is fine. In this example a third of
all flows change path when one next hop of four disappears. RFC 2992 §2.2 shows the share always
lies between a quarter and a half, depending on which region is removed.

```show
title: Hash-threshold before and after one next hop fails
text: Step through five flows across four next hops, then lose nh2.
simplifies: A toy 8-bit hash with made-up hash values; real routers use a wider hash, but the regions behave the same way (RFC 2992 §2.2).
stage:
  nodes:
    edge: {at: [80, 160], label: edge router}
    nh1: {at: [420, 20]}
    nh2: {at: [420, 120]}
    nh3: {at: [420, 220]}
    nh4: {at: [420, 320]}
  links: [edge-nh1, edge-nh2, edge-nh3, edge-nh4]
tables:
  "edge router: regions":
    columns: [next hop, hash values]
    rows:
      - [nh1, 0–63]
      - [nh2, 64–127]
      - [nh3, 128–191]
      - [nh4, 192–255]
  "flows":
    columns: [flow, hash, next hop]
    rows:
      - [A, 40, nh1]
      - [B, 100, nh2]
      - [C, 141, nh3]
      - [D, 180, nh3]
      - [E, 230, nh4]
simulate:
  - caption: Each flow's hash falls in one region, so each flow has one next hop. Flows C and D share nh3.
    send:
      - {from: edge, to: nh1, label: A}
      - {from: edge, to: nh2, label: B, at: 0.1}
      - {from: edge, to: nh3, label: "C, D", at: 0.2}
      - {from: edge, to: nh4, label: E, at: 0.3}
  - caption: The link to nh2 fails. Flow B has nowhere to go, so it has to move.
    links: {edge:nh2: down}
    ports: {edge:nh2: {text: down, tone: bad}}
  - caption: The three surviving next hops split the range again, each now a third of it. The boundaries shift.
    tables:
      "edge router: regions": {set: [[nh1, 0–85], [nh3, 86–170], [nh4, 171–255]], del: [nh2]}
  - caption: Flow B moves to nh3, as it must. Flow D moves too, from nh3 to nh4, although nh3 never failed. A, C and E stay put.
    send:
      - {from: edge, to: nh1, label: A}
      - {from: edge, to: nh3, label: "B, C", at: 0.1}
      - {from: edge, to: nh4, label: "D, E", at: 0.2}
    tables:
      "flows": {set: [[B, 100, nh3], [D, 180, nh4]]}
```

The simplest rule of all, the hash **modulo N**, is worse: change N and almost every flow lands on
a different next hop, (N−1)/N of them (RFC 2992 §3). For a plain router that costs some reordered
packets. For anything that keeps state per flow, it breaks connections that were never on the failed
link. The fold below covers the rules built to move fewer flows.

So why not always use the rule that moves the fewest flows? Because the choice was a trade between
stability and work per packet. The least disruptive rule in RFC 2991 needs one hash calculation *per
next hop*. The RFC recommends it where the router already remembers each flow and so has to choose
only once. A router that keeps no such memory must choose again for every packet, and there it
recommends hash-threshold, which needs one hash and a division
([RFC 2991 §4](https://www.rfc-editor.org/rfc/rfc2991.html#section-4)).

## Layer 3 versus Layer 4 hashing

Which header fields go into the hash changes how traffic spreads across parallel links:

| Hash policy | Header fields hashed | What happens to 10 TCP connections between Host A and Server B? |
|---|---|---|
| **Layer 3 (2-tuple)** | Source Internet Protocol (IP), destination IP | Every connection has the same two IP addresses, so **all 10** hash to the same single link while the other link sits idle |
| **Layer 4 (5-tuple)** | Source IP, destination IP, IP protocol, source port, destination port | Each connection uses a different ephemeral (temporary) source port, so the 10 connections spread across **all** parallel links |

Layer 3 hashing has one narrow advantage: it keeps **fragmented IP packets** together, because
only the first fragment carries the Layer 4 port numbers. Under Layer 4 hashing, fragment 1 hashes
on the full 5-tuple, while fragments 2 and 3 lack ports and may hash onto a different link. For
everyday unfragmented TCP traffic, though, Layer 3 hashing can load the links very unevenly. It
happens whenever a few host pairs open many parallel connections, such as an application server
talking to a database, or a storage replication pair.

Each policy is a reasonable answer to a different situation. Addresses alone are enough to keep
packets in order, and in the core of a large network, with many sources and destinations, they
often spread the load well enough. Adding ports gives the best chance of an even split, but ports can
be missing from fragments and hidden by encryption
([RFC 6438 §1.1](https://www.rfc-editor.org/rfc/rfc6438.html#section-1.1)).

RFC 2991 had raised the
fragment problem already, and added a quieter one: if the path depends on ports, then what a host
learned about the path on one connection, such as its MTU, may not hold for the next.

### ECMP polarization

Picture a network with two stages of ECMP, such as a leaf-spine fabric, where every
leaf switch connects to every spine switch above it. Suppose two routers in a
row use the **exact same hash function and seed** (the starting value mixed into the hash). They then make the exact same choice for the
same 5-tuple. Every flow that hashed to "odd" at stage 1 also hashes to "odd" at stage 2, and half
the downstream links sit unused. This is **ECMP polarization**. A common remedy is to mix a per-device
seed into the calculation; Linux, for example, uses a random multipath hash seed unless one is set
([kernel ip-sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html)).

<details class="deeper"><summary>Going deeper: moving fewer flows when a path is added or lost</summary>

Three rules, from most to least disruptive, as RFC 2992 §3 compares them:

- **Modulo-N** moves (N−1)/N of the flows whenever N changes.
- **Hash-threshold** moves between a quarter and a half: the fewest when the removed region sits in
  the middle of the range, the most (half) when it is the first or the last. That is why the RFC
  recommends adding new regions in the middle.
- **Highest random weight (HRW)** hashes the flow together with each next hop and picks the highest
  result. A change then moves only the 1/N of flows that belonged to the lost (or gain to the new)
  next hop, at the cost of N hash computations per packet instead of one.

**Resilient hashing** aims at the same minimum with one lookup. The router keeps a fixed table of many
buckets, each pointing at a next hop, and hashes each flow to a bucket. On a failure it reassigns
only the buckets that pointed at the lost link, so other flows ideally stay where they are. Linux offers this as a
next-hop group of `type resilient` (kernel 5.13 and later), and most data-center switches have an
equivalent.

It matters most in front of stateful devices: load balancers, firewall clusters and
anything else that would drop a flow it sees arrive mid-stream.

The kernel documentation gives the reason in terms of servers. If the group spreads traffic over
several servers, a moved flow arrives at one that doesn't expect it, and the connection may be reset.
The cost is a table to maintain, and shares that can stay uneven for a while: when weights change,
Linux prefers to move buckets that no traffic is using, so a group with busy buckets may take time to
reach its new balance
([Linux resilient next-hop groups](https://docs.kernel.org/networking/nexthop-group-resilient.html)).

</details>

<details class="deeper"><summary>Going deeper: how the Linux kernel came to hash flows</summary>

Linux is a useful example because its history is public. Until 2015 its IPv4 multipath code chose a
path per packet. In September 2015 Peter Nørlund replaced that with a hash of the source and
destination addresses
([commit 0e884c78ee19](https://github.com/torvalds/linux/commit/0e884c78ee19e902f300ed147083c28a0c6302f0)),
which first shipped in kernel 4.4. Hashing on ports as well came in March 2017, as a selectable
policy written by Nikolay Aleksandrov of Cumulus Networks
([commit bf4e0a3db97e](https://github.com/torvalds/linux/commit/bf4e0a3db97eb882368fd82980b3b1fa0b5b9778)).

**ICMP errors.** An ICMP error is sent by a router in the middle, so its source address doesn't match
the flow it reports on. Nørlund's second change made the address hash read the packet *quoted inside* the
error, so that the error follows the same path as its flow. The commit gives two reasons: a bad
path is then less likely to affect flows on other paths, and services that share one address across several servers can
work with ECMP
([commit 79a131592dbb](https://github.com/torvalds/linux/commit/79a131592dbb81a2dba208622a2ffbfc53f28bc0)).

**Fragments.** When the kernel computes a port-based hash itself, it doesn't read ports from any IPv4
fragment, not even the first
([flow_dissector.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/core/flow_dissector.c)). From that code we infer that the pieces of one packet stay together, but may take a
different path from the unfragmented packets of the same flow. Other equipment may read the ports
that the first fragment carries, and so separate it from the rest
([RFC 8900 §3.5](https://www.rfc-editor.org/rfc/rfc8900.html#section-3.5)).

</details>

```show
title: Same two hosts, three connections, two hash policies
text: A backup client opens three TCP connections to one server across two equal-cost paths.
simplifies: Generic stage; which path a hash picks is illustrative, the point is what changes between the two policies.
stage:
  nodes:
    cli: {at: [60, 160], kind: host, label: backup client}
    edge: {at: [320, 160], label: edge router}
    up: {at: [580, 50], label: upper path}
    lo: {at: [580, 270], label: lower path}
    srv: {at: [880, 160], kind: host, label: server}
  links: [cli-edge, edge-up, edge-lo, up-srv, lo-srv]
tables:
  "edge router: hash input":
    columns: [policy, fields]
    rows:
      - [Layer 3, "source IP, destination IP"]
simulate:
  - caption: "Layer 3 hashing: all three connections have the same two IP addresses, so the same hash. All three ride the upper path; the lower one idles."
    send:
      - {path: [cli, edge, up, srv], label: "port 50001", color: "#e8590c"}
      - {path: [cli, edge, up, srv], label: "port 50002", color: "#c2255c", at: 0.2}
      - {path: [cli, edge, up, srv], label: "port 50003", color: "#1c7ed6", at: 0.4}
    ports: {edge:lo: {text: idle, tone: warn}}
  - caption: "Layer 4 hashing adds the protocol and both ports. Each connection has its own source port, so the hashes differ and the connections spread."
    tables: {"edge router: hash input": {set: [[Layer 4, "+ protocol, source port, destination port"]]}}
    send:
      - {path: [cli, edge, up, srv], label: "port 50001", color: "#e8590c"}
      - {path: [cli, edge, lo, srv], label: "port 50002", color: "#c2255c", at: 0.2}
      - {path: [cli, edge, up, srv], label: "port 50003", color: "#1c7ed6", at: 0.4}
    ports: {edge:lo: {text: busy, tone: ok}}
```

```quiz
question: "Under Layer 4 hashing, why can the fragments of one large UDP datagram take different paths?"
choices:
  - text: "Fragments have different source addresses"
    why: "All fragments carry the same source and destination addresses as the original packet."
  - text: "Only the first fragment carries the UDP ports, so the others hash on different input"
    correct: true
    why: "The later fragments have no ports to hash, so their hash can differ from the first one's. Layer 3 hashing keeps them together."
  - text: "Routers send fragments round-robin on purpose"
    why: "Routers hash fragments like any other packet; the input to the hash is what differs."
```

## Why classic traceroute lies under ECMP

Classic User Datagram Protocol (UDP) traceroute adds one to the destination port on every probe:
`33434`, `33435`, `33436`, and so on. That lets it match each returning Internet Control Message
Protocol (ICMP) Time Exceeded message to the probe that triggered it.

Why the port? A router drops a probe whose Time to Live ran out, and sends back an ICMP Time
Exceeded message. That message quotes the dropped packet: its IP header plus the first 64 bits,
8 bytes, of what followed it (RFC 792). For a UDP probe those 8 bytes are exactly the UDP header: source port,
destination port, length and checksum. Whatever traceroute uses to tell its probes apart has to sit
in the quoted bytes, and the classic tool picked the destination port.

```figure
type: header
title: UDP header of a classic traceroute probe, the 8 bytes an ICMP Time Exceeded quotes back
note: "Layout from RFC 768."
fields:
  - {name: Source port, bits: 16, about: "chosen by the system; part of the flow"}
  - {name: Destination port, bits: 16, value: 33435, highlight: true, about: "classic traceroute adds one per probe, which changes the flow"}
  - {name: Length, bits: 16, value: 40, about: "UDP header plus payload: 40 for the Linux tool's default 60-byte IPv4 probe"}
  - {name: Checksum, bits: 16, highlight: true, about: "not part of the flow; Paris traceroute varies this instead"}
```

Under Layer 4 ECMP hashing, changing the UDP destination port changes the 5-tuple on every probe:

- Probe 1 has a Time to Live (TTL) of 2 and port `33434`. It hashes onto the **upper** router.
- Probe 2 (TTL 2, port `33435`) hashes onto the **lower** router.
- Probe 3 (TTL 3, port `33436`) may take the upper router at hop 2 and report a router on the upper
  leg. Probe 4 (TTL 4, port `33437`) may take the lower leg. The output then suggests a direct link
  between an upper-leg router and a lower-leg router that are not even wired together: a **phantom
  link**.

```mermaid
flowchart TD
  S["Source"] --> R1["Edge router<br/>(L4 ECMP hash)"]
  R1 -->|"port 33434 -> upper"| U["Upper transit"]
  R1 -->|"port 33435 -> lower"| L["Lower transit"]
  U --> R2["Far edge"]
  L --> R2
  U -. "phantom link<br/>(never exists!)" .-> L
```

Classic traceroute fails in a second way too: with three probes per hop and a two-way split, there
is a fair chance all three go the same way and one leg is never seen. The Paris traceroute authors
put it at 0.5³ × 2 = 0.25 for purely random splitting across two next hops.

**Paris traceroute** fixes both. It holds constant every field a load balancer might hash, across
all probes to one destination. It tells probes apart with fields that sit in the quoted bytes but
that load balancers don't hash.

Its authors found that routers hash various combinations of the IP addresses, protocol and
ports, plus the Type of Service byte and, for ICMP, the code and checksum fields. They could not
tell whether the ICMP type counts too. They concluded that varying any field in the first four bytes
after the IP header changes the flow. So Paris traceroute varies, per probe type:

| Probe | Held constant | Varied to identify the probe |
|---|---|---|
| UDP | both ports | the UDP checksum, by adjusting the payload so the checksum still verifies |
| ICMP Echo | type, code and checksum | the identifier and sequence number, chosen so the checksum stays the same |
| TCP | both ports | the sequence number |

Even without Paris traceroute, you can apply the same principle when troubleshooting: **fix the
5-tuple**. The Linux `traceroute` tool can keep the destination port constant: `-U` sends UDP to
one port (53 by default), and `-T` sends TCP synchronize (SYN) probes to a constant `-p` port.
`--sport` fixes the source port as well, so every probe is the same flow.

For a test client, pin its
source port. A "50% random failure" where one ECMP leg is broken then becomes a 100% reproducible
test. One pinned source port always succeeds, another always fails, and captures on the parallel
links name the broken leg.

False paths like these are common, not a curiosity. In a 2006 study from one source, per-flow load
balancing caused most of the loops that classic traceroute drew (Augustin et al., 2006). The
fold below has the numbers.

<details class="deeper"><summary>Going deeper: how often classic traceroute lied</summary>

How much did this matter in practice? In 2006 the team behind Paris traceroute, at Université Pierre et
Marie Curie in Paris, measured it (Augustin et al., 2006). From one source they traced 5,000 randomly chosen destinations, with classic traceroute and
Paris traceroute side by side, in 1,465 rounds from June to August 2006 (Viger et al., the longer
version of the study).

Classic traceroute showed a **loop**, the same address twice or more in a row, in more than 4.35% of
the routes, toward more than 24.6% of the destinations. It showed **cycles**, one address at two
places further apart, in 0.60% of routes.

And 90.2% of the destinations led to at least one
**diamond**, a pair of hops with two or more different addresses seen between them. Per-flow load
balancing caused most of the loops and about half of the diamonds. **The team's decision was to fix
the tool, not the network: hold every hashed field constant, so each trace follows one real path.**
The authors add that one vantage point can't stand for the whole Internet.

```show
title: What one source in Paris saw, 2006
text: Step through the study's findings for classic traceroute, then what load balancing explained.
simplifies: A single source and four destinations stand for the 5,000 the study traced; the percentages are the paper's.
stage:
  nodes:
    paris: {at: [80, 200], kind: host, label: one source}
    lb: {at: [380, 200], label: load balancer}
    d1: {at: [760, 40], kind: host}
    d2: {at: [760, 150], kind: host}
    d3: {at: [760, 260], kind: host}
    d4: {at: [760, 370], kind: host}
  links: [paris-lb, lb-d1, lb-d2, lb-d3, lb-d4]
tables:
  "classic traceroute, June to August 2006":
    columns: [anomaly, how often]
    rows: []
simulate:
  - caption: Every round, the source traces each destination twice, once with classic traceroute and once with Paris traceroute.
    send:
      - {path: [paris, lb, d1], label: classic, color: "#e8590c"}
      - {path: [paris, lb, d2], label: Paris, color: "#1c7ed6", at: 0.3}
  - caption: Loops, the same address twice or more in a row, appear in more than 4.35% of classic routes, toward more than 24.6% of destinations.
    tables: {"classic traceroute, June to August 2006": {set: [[loops, "> 4.35% of routes"]]}}
  - caption: Cycles appear in 0.60% of routes, and 90.2% of destinations lead to at least one diamond.
    tables: {"classic traceroute, June to August 2006": {set: [[cycles, 0.60% of routes], [diamonds, 90.2% of destinations]]}}
  - caption: "In the end, per-flow load balancing explained most loops and about half the diamonds. Paris traceroute holds the hashed fields constant, so its probes stay on one path."
    ports: {lb:paris: {text: same flow, tone: ok}}
    send:
      - {path: [paris, lb, d3], label: Paris probe, color: "#2b8a3e"}
```

</details>

<details class="deeper"><summary>Going deeper: where the entropy comes from in tunnels and IPv6</summary>

A hash can only spread what differs between flows, called the **entropy**. Tunnels hide it: every packet in a Generic
Routing Encapsulation (GRE) tunnel between two routers carries the same outer source and destination
address and no ports, so transit routers see one flow however many connections ride inside.

Encapsulations designed for data centers put the entropy back. Virtual Extensible LAN (VXLAN)
computes the outer UDP source port from a hash of the inner headers (RFC 7348 §5, suggesting the
range 49152–65535), so transit routers hashing on the outer 5-tuple still spread inner flows.
GRE-in-UDP (RFC 8086) and Multiprotocol Label Switching (MPLS) entropy labels (RFC 6790) do the
same job for their encapsulations.

IPv6 adds a 20-bit **flow label** in the fixed header. A sender sets it per flow (RFC 6437), and
a router may hash on source, destination and flow label alone, which works even for fragments and
encrypted traffic where ports are invisible. RFC 6438 recommends that tunnel endpoints set the
outer flow label from the inner flow for the same reason.

</details>

```show
title: Classic traceroute draws a link that doesn't exist
text: UDP traceroute changes the destination port on every probe, and the edge router hashes on ports.
simplifies: Generic stage, one probe per TTL; which leg each port hashes onto is illustrative.
stage:
  nodes:
    src: {at: [60, 160], kind: host, label: source}
    edge: {at: [300, 160], label: edge router}
    up: {at: [560, 50], label: upper transit}
    lo: {at: [560, 270], label: lower transit}
    far: {at: [820, 160], label: far edge}
  links: [src-edge, edge-up, edge-lo, up-far, lo-far]
tables:
  "traceroute output":
    columns: [hop, prints]
    rows:
      - [1, edge router]
simulate:
  - caption: The TTL 2 probe uses port 33435 and hashes onto the upper leg. Hop 2 prints the upper transit router.
    send: [{path: [src, edge, up], label: "TTL 2, port 33435", color: "#e8590c", pdu: {proto: UDP probe, TTL: 2, destination port: 33435}, tag: [destination port]}]
    tables: {"traceroute output": {set: [[2, upper transit]]}}
  - caption: The TTL 3 probe uses port 33436 and hashes onto the lower leg. It expires at the far edge, reached through the lower transit router.
    send: [{path: [src, edge, lo, far], label: "TTL 3, port 33436", color: "#c2255c", pdu: {proto: UDP probe, TTL: 3, destination port: 33436}, tag: [destination port]}]
    tables: {"traceroute output": {set: [[3, far edge]]}}
  - caption: With more legs or more hops, the printed path mixes hops from different legs, suggesting links that aren't cabled. Holding every flow field constant, as Paris traceroute does, keeps all probes on one leg.
```

```quiz
question: "On a two-way ECMP path, about half of the connections to a server fail. How do you turn that into a test that fails every time?"
choices:
  - text: "Run classic traceroute until it shows the broken hop"
    why: "Its probes change ports, so they wander across both legs and can't pin down one."
  - text: "Fix the 5-tuple, for example by pinning the client's source port, and capture on each parallel link"
    correct: true
    why: "A fixed 5-tuple always hashes onto the same leg, so one pinned port always fails, another always works, and the captures name the broken leg."
  - text: "Send more traffic until the failure rate is clearer"
    why: "More random flows still spread across both legs; you learn the rate, not the leg."
```

## Where asymmetric paths come from

A path is a chain of independent decisions. Each router looks only at the destination address and
its own table, so the route from A to B and the route from B to A are chosen by different routers
using different entries. Nothing in IP routing makes them mirror each other. Asymmetry is the
normal case unless someone designs it away. Four common causes:

1. **Link costs are per direction.** An OSPF cost is "the cost of
   sending a data packet on the interface" (RFC 2328 Appendix C.3), set on each router's own
   outgoing interface. If r1 sets 10 towards the upper path and 20 towards the lower, while r2 sets
   20 towards the upper and 10 towards the lower, traffic goes up and comes back down.
2. **ECMP is decided again at each end.** The far edge router hashes the reply with its own hash
   function, its own seed and its own list of next hops. The reply's 5-tuple is the request's with
   source and destination swapped. Unless the hash is built to give the same answer both ways and both
   ends list their next hops alike, the reply can take the other leg.
3. **Hot-potato routing between networks.** Each network hands traffic off as early as it can, like
   a hot potato. When a Border Gateway Protocol (BGP) router has several equally good exits to
   another network, it prefers the exit with the lowest interior cost to the next hop (RFC 4271
   §9.1.2.2, rule e). Two
   networks that both do this hand traffic to each other at different places in each direction.
4. **Redundant pairs that are both active.** Two firewalls, two Network Address Translation (NAT)
   gateways or two internet links that each carry traffic will, sooner or later, carry the two halves
   of one conversation.

How normal is normal? Vern Paxson ran traceroutes between a few dozen Internet sites in both
directions. At the end of 1995, 49% of the paired measurements passed through at least
one different city on the way back. He also named the consequence for this lesson: asymmetry makes
troubleshooting harder, because a problem in one direction may not be visible from the other
([Paxson, 1996, §8](https://conferences.sigcomm.org/sigcomm/1996/papers/paxson.pdf)).

<details class="deeper"><summary>Going deeper: who measured it</summary>

**Measured asymmetry.** Vern Paxson worked at the University of California, Berkeley and Lawrence
Berkeley National Laboratory when he measured it in the 1990s. A year before the 49% figure
he had found 30%, though from less closely matched measurements
([Paxson, 1996, §8](https://conferences.sigcomm.org/sigcomm/1996/papers/paxson.pdf)).

</details>

```show
title: Per-direction costs send the reply another way
text: Step through a request and its reply when the two edge routers set their costs differently.
simplifies: Two edge routers running one link-state protocol; each cost is set on the sending router's interface, as in OSPF. Host routes and the SPF run itself are not shown.
stage:
  nodes:
    a: {at: [40, 150], kind: host, label: Host A}
    r1: {at: [220, 150], label: r1}
    up: {at: [480, 30], label: upper}
    lo: {at: [480, 270], label: lower}
    r2: {at: [740, 150], label: r2}
    b: {at: [920, 150], kind: host, label: Server B}
  links: [a-r1, r1-up, r1-lo, up-r2, lo-r2, r2-b]
start:
  ports:
    r1:up: {text: cost 10, tone: ok}
    r1:lo: {text: cost 20, tone: muted}
    r2:up: {text: cost 20, tone: muted}
    r2:lo: {text: cost 10, tone: ok}
simulate:
  - caption: r1's cheapest way to Server B is out its cost-10 interface, towards the upper router. The request goes up.
    send: [{path: [a, r1, up, r2, b], label: request, color: "#e8590c"}]
  - caption: r2 makes its own choice for the reply. Its cost-10 interface faces the lower router, so the reply comes back the other way.
    send: [{path: [b, r2, lo, r1, a], label: reply, color: "#c2255c"}]
  - caption: Both routers did exactly what their tables say. A stateless router on either leg sees only half of the conversation and doesn't care; a stateful device would.
```

## Asymmetric routing and stateful firewalls

Stateless IP routers make each forwarding decision independently based on the destination IP
address. Say packets from Host A to Server B travel via Router U, and replies from Server B to Host
A return via Router L. Stateless routers don't care, and the conversation works normally.

Why would anyone give that up by adding a device that remembers? Early packet filters ignored the
state of a connection. A remote host could send in packets with the TCP ACK flag set that claimed to
belong to an established connection but did not. Some mapping tools could then chart the inside
network as if the firewall weren't there.

The remedy was to record the state of each connection, for example to allow return
packets only after the initial SYN was seen
([Ingham and Forrest, §3.1.1](http://iar.cs.unm.edu/~forrest/publications/firewalls-05.pdf)).

<details class="deeper"><summary>Going deeper: who first pointed it out</summary>

**Remembering connections.** In 1992 D. Brent Chapman was one of the first to point out the problem
with packet filters that ignore connection state
([Ingham and Forrest, §3.1.1](http://iar.cs.unm.edu/~forrest/publications/firewalls-05.pdf)).

</details>

A **stateful firewall** (or a NAT gateway) is different. It remembers every TCP connection in a
**connection-tracking (`conntrack`)** table. It only lets through mid-stream packets that belong to
a handshake it watched complete:

```mermaid
stateDiagram-v2
  [*] --> SYN_SENT: Forward SYN seen
  SYN_SENT --> ESTABLISHED: Return SYN-ACK seen
  ESTABLISHED --> CLOSED: FIN / RST
  SYN_SENT --> DROPPED: Forward ACK arrives<br/>without prior SYN-ACK
```

Watch what happens when routing is asymmetric around a strict stateful firewall:

1. Host A sends `TCP SYN` toward Server B. The forward path sends it through **Firewall U**, which
   creates a half-open `SYN_SENT` entry and forwards the `SYN` to Server B.
2. Server B replies with `TCP SYN-ACK`. Because of an asymmetric return route, the reply travels
   through **Router L**, bypassing Firewall U completely.
3. Host A receives the `SYN-ACK`, completes its own handshake, and sends `TCP ACK` plus its
   application request (for example, `HTTP GET`) along the forward path—back into **Firewall U**.
4. Firewall U never saw the `SYN-ACK`, so its table still has the flow stuck in `SYN_SENT` (or has
   no established state at all). Under strict TCP tracking, Firewall U refuses to guess mid-stream
   state and **drops** the `ACK` and data packets.

This is the hidden price of remembering: the device assumes it sees everything. A comment in
Linux's TCP tracking code spells out the assumption that all the packets pass through it
([nf_conntrack_proto_tcp.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nf_conntrack_proto_tcp.c)).
Ordinary routing makes no such promise.

The symptom is distinctive. Pings, or UDP probes that need no TCP handshake, may still succeed,
while TCP connections stall right after the handshake. The fix is almost never "turn off the
firewall" or "make the firewall loose". The fix is to make the forward and return paths
**symmetric** through the stateful device, or to synchronize state between redundant firewalls
that are both active.

<details class="deeper"><summary>Going deeper: how Linux connection tracking handles a half-seen connection</summary>

Linux `conntrack` follows TCP more finely than the diagram. A `SYN` creates an entry in
`SYN_SENT`; the `SYN-ACK` in the reply direction moves it to `SYN_RECV`; the final `ACK` moves it
to `ESTABLISHED`. Each state has its own timeout: 120 seconds for `SYN_SENT`, 60 for `SYN_RECV`,
and five days (432,000 seconds) for `ESTABLISHED`. A packet that doesn't fit the state machine,
such as an `ACK` in the original direction while the entry is still `SYN_SENT`, is classed
`invalid`, and a ruleset that drops `ct state invalid` drops it.

What happens to a mid-stream packet with *no* entry depends on `nf_conntrack_tcp_loose`. At its
default of 1, Linux "picks up" the connection and creates an entry from the middle; at 0 it refuses.
The kernel documentation doesn't say why. One practical effect is that sessions already running can
be tracked again after a firewall restarts. It doesn't give the firewall the half of an asymmetric
conversation that it never sees.

Memory is the other cost. Every connection takes an entry in a table of limited size, and a tracker
can't always tell a quiet connection from a dead one, so it has to give up on idle entries at some
point. Too early, and it cuts live sessions; too late, and dead entries fill the table (the lesson's own reasoning).

For NAT
devices the Internet Engineering Task Force (IETF) set a lower limit of 2 hours and 4 minutes for
established TCP connections. TCP's own keep-alive packets go out every 2 hours by default, and the
extra 4 minutes lets them arrive
([RFC 5382 §5](https://www.rfc-editor.org/rfc/rfc5382.html#section-5)).

Asymmetry breaks other checks too. Strict unicast Reverse Path Forwarding (uRPF, RFC 3704 §2.2)
drops a packet when the route back to its source doesn't point out the interface it arrived on,
which is the normal case for return traffic on an asymmetric path. Linux implements it as
`rp_filter = 1`.

The RFC is open about this limit. The strict check is simple, cheap and follows the routing table by
itself, but it suits only places where routing is symmetrical, such as the edge between a customer
and a provider. The loose variant asks only whether *any* route to the source exists. It survives
asymmetry, but it can no longer tell whether a packet came from the right side
([RFC 3704 §2.4](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.4)).

</details>

<details class="deeper"><summary>Going deeper: redundant stateful firewalls without asymmetry</summary>

A pair of stateful firewalls has to answer one question: which box holds the state for a given
connection? The conntrack-tools manual, which documents Linux's state-synchronization daemon
`conntrackd`, describes three answers.

- **Active-backup.** One firewall filters everything; the other receives a copy of its connection
  table and takes over on failure (with a failover manager such as keepalived). Paths are symmetric
  because only one box is in the path.
- **Active-active, symmetric.** Both filter, but each flow always crosses the same one, for example
  by giving each firewall its own virtual address (the manual's example uses two virtual addresses and two firewalls).
- **Active-active, asymmetric.** Packets of one flow may cross either firewall, so every state change
  has to reach both before the next packet does. The manual calls this setup hard, because state
  synchronization and packet forwarding race each other, and notes it goes against the design of
  stateful firewalls, whose policy is about flows, not packets.

The lesson's own practical rule: design the routing so that both directions of a flow cross the same
stateful device, and use synchronization for failover, not as a cure for asymmetry.

</details>

```show
title: The firewall never sees the SYN, ACK
text: The forward path crosses Firewall U; the return path bypasses it through Router L.
simplifies: Generic stage with strict TCP connection tracking on Firewall U; timeouts and the loose pick-up option are in the "Going deeper" fold on connection tracking.
stage:
  nodes:
    hosta: {at: [60, 160], kind: host, label: Host A}
    edge: {at: [300, 160], label: edge router}
    fwu: {at: [560, 50], label: Firewall U}
    rl: {at: [560, 270], label: Router L}
    srvb: {at: [880, 160], kind: host, label: Server B}
  links: [hosta-edge, edge-fwu, edge-rl, fwu-srvb, rl-srvb]
tables:
  "Firewall U: connection table":
    columns: [connection, state]
    rows: []
simulate:
  - caption: Host A's SYN goes through Firewall U, which records a new connection in SYN_SENT and passes it on.
    send: [{path: [hosta, edge, fwu, srvb], label: "SYN", color: "#e8590c", pdu: {proto: TCP, flags: SYN}, tag: [flags]}]
    tables: {"Firewall U: connection table": {set: [["Host A → Server B", SYN_SENT]]}}
  - caption: Server B's route back to Host A goes through Router L. The SYN, ACK reaches Host A without crossing Firewall U.
    send: [{path: [srvb, rl, edge, hosta], label: "SYN, ACK", color: "#2b8a3e", pdu: {proto: TCP, flags: "SYN, ACK"}, tag: [flags]}]
  - caption: Host A completes the handshake and sends its ACK and request the forward way. Firewall U never saw the SYN, ACK, so to it this ACK doesn't fit the connection, and it drops it.
    send: [{path: [hosta, edge, fwu], label: "ACK + GET", color: "#e8590c", drop: "doesn't fit SYN_SENT"}]
  - caption: Pings still work, because they need no handshake state. The fix is to make both directions cross the same stateful device, not to loosen the firewall.
```

```quiz
question: "Pings between Host A and Server B work, but TCP connections stall right after the handshake. A stateful firewall sits on one of two parallel paths. What do you check first?"
choices:
  - text: "Whether the firewall allows ICMP"
    why: "The pings already work. The question is what happens to TCP's later packets."
  - text: "Which path the SYN, ACK took back, compared with the SYN's path"
    correct: true
    why: "If the SYN crossed the firewall and the SYN, ACK didn't, the firewall never saw the handshake complete and drops what follows."
  - text: "Whether the server's application is listening"
    why: "A completed handshake shows something is listening; the stall comes after it."
```

## How to isolate ECMP and asymmetry faults

Each pattern below points at a different first check. They are in no particular order.

- **Traceroute shows a hop, or a link, that isn't cabled:** classic traceroute is changing ports and
  wandering across legs. Repeat it with a fixed 5-tuple (Paris traceroute, or `-U` or `-T` with
  `--sport`) before believing the path it draws.
- **Ping works, TCP stalls through a firewall:** check *both* directions independently. Inspect the
  forward routing decision on the source-side edge router and the return routing decision on the
  destination-side edge router. Capture `SYN` and `SYN-ACK` on each parallel path to verify
  whether both halves cross the same stateful device.
- **Connections that never used a failed link break when one next hop goes away:** the hash
  regions moved, and flows on healthy links changed path. A stateful device that then sees them
  arrive mid-stream drops them. Look at how the router maps hashes to next hops (resilient hashing
  moves only the lost link's flows).
- **All flows between two hosts ride one ECMP link:** verify that both next hops are truly
  installed in the FIB. Then check whether the hashing router uses Layer 3 (2-tuple) or Layer 4
  (5-tuple) hashing, by testing with several source ports.
- **Return traffic is dropped by a router on an asymmetric path, with no filter rule to blame:**
  check for strict unicast Reverse Path Forwarding (uRPF), which Linux calls `rp_filter = 1`. It drops packets
  that arrive on an interface other than the one its route back to the source uses.
- **Intermittent failures (~50% on 2-way ECMP, ~25% on 4-way ECMP):** suspect a single broken leg.
  Hold the 5-tuple constant (pin the source port) and capture on every parallel link to see which
  leg drops traffic.
- **All traffic inside a tunnel loads one link:** the tunnel's outer header is the same for every
  inner connection, so transit routers see one flow. Encapsulations that carry entropy spread it again,
  such as Virtual Extensible LAN (VXLAN) with its outer UDP source port, or the IPv6 flow label.

```quiz
question: "Through a router with four equal-cost next hops, roughly one connection in four fails, and the same connection fails every time you retry it with the same ports. What does that pattern suggest?"
choices:
  - text: "The whole destination is overloaded"
    why: "Overload would hit connections at random, not the same ones every time, and not in a steady one-in-four share."
  - text: "One of the four legs is broken, and flows that hash onto it fail"
    correct: true
    why: "Hashing sends about a quarter of flows to each leg, and a given 5-tuple always to the same one. Pin the 5-tuple and capture on each leg to find which."
  - text: "The router is load balancing per packet"
    why: "Per-packet splitting would put every connection partly on the bad leg, so nearly all of them would suffer, not a fixed quarter."
```

## Seen in a running lab

In the `tshoot-asymmetry-ecmp` lab, the campus edge router r1 reaches the api service subnet,
192.168.3.0/24, over two equal-cost OSPF paths, through fw1 and fw2. A multipath route shows up in the kernel's table as one
destination with several `nexthop` lines, one per leg, each with its own `weight`:

```text
r1# ip route show 192.168.3.0/24
192.168.3.0/24 nhid 41 proto ospf metric 20
	nexthop via 10.0.1.1 dev eth2 weight 1
	nexthop via 10.0.2.1 dev eth3 weight 1
r1# show ip route 192.168.3.0/24
Routing entry for 192.168.3.0/24
  Known via "ospf", distance 110, metric 30, best
  Last update 00:00:28 ago
  * 10.0.1.1, via eth2, weight 1
  * 10.0.2.1, via eth3, weight 1
```

The kernel holds one route with two `nexthop` lines: `10.0.1.1` is fw1's address towards r1 (out of
r1's `eth2`) and `10.0.2.1` is fw2's (out of `eth3`). `proto ospf` says FRRouting (FRR) installed
it, and `nhid 41` is the kernel's ID for the group of next hops. The `metric 20` in the kernel is
not the OSPF cost: FRR installs every route with kernel metric 20. The cost, 30, appears in FRR's
own view (`metric 30`). There, the `*` on both lines marks each next hop as active in an installed route.

Two equal weights mean two equal halves of the hash range. Which half a given connection lands in
is what the pinned-port tests in that lab let you control.

## Summary

- A router with several equal-cost next hops hashes header fields, so every packet of one flow takes
  the same leg and arrives in order.
- Per-flow hashing spreads flows, not bytes. With only a few flows, a lopsided split can be chance.
- The rule that maps a hash to a next hop decides how many flows move when a next hop is lost.
- Layer 3 hashing reads only the two addresses, so all connections between two hosts share one leg.
  Layer 4 hashing adds the protocol and ports, and spreads them.
- Classic traceroute changes the destination port on every probe, so its probes can take different
  legs and draw links that don't exist.
- Hold the 5-tuple constant and an intermittent failure becomes a test that gives the same answer
  every time.
- The forward and return paths are chosen separately, so asymmetry is normal. Routers that keep no
  state don't mind it.
- A stateful firewall must see both directions of a connection. Make the paths symmetric through it,
  or synchronize the state, instead of loosening it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Equal-Cost Multi-Path (ECMP) | using several next hops with the same total cost for one prefix | Why per-flow hashing beats per-packet load balancing |
| Flow | the packets that share the same addresses, protocol and ports | Why per-flow hashing beats per-packet load balancing |
| Per-flow hashing | picking the next hop from a hash of a flow's header fields | Why per-flow hashing beats per-packet load balancing |
| Hash-threshold | a rule that cuts the hash range into regions, one per next hop | Inside the hash: from header fields to a next hop |
| 5-tuple | source and destination address, protocol, source and destination port | Layer 3 versus Layer 4 hashing |
| ECMP polarization | routers in a row making the same choice for the same flow, so some links sit unused | ECMP polarization |
| Phantom link | a link in traceroute's output between routers that aren't wired together | Why classic traceroute lies under ECMP |
| Paris traceroute | a traceroute that holds constant every field a load balancer might hash | Why classic traceroute lies under ECMP |
| Hot-potato routing | handing traffic to the next network as early as possible | Where asymmetric paths come from |
| Stateful firewall | a firewall that remembers every connection and judges packets by it | Asymmetric routing and stateful firewalls |
| Connection tracking (conntrack) | the table in which such a device keeps each connection's state | Asymmetric routing and stateful firewalls |

## Check your understanding

1. Why do routers avoid per-packet round-robin load balancing across equal-cost paths?

   <details class="deeper"><summary>Answer</summary>

   Small delay differences between parallel paths cause packets of the same TCP flow to arrive out
   of order. TCP interprets out-of-order arrivals as packet loss via duplicate ACKs, triggering
   unnecessary fast retransmits and shrinking the congestion window.

   </details>

2. Ten clients on different source IP addresses talk to one server, and traffic spreads evenly across
   two ECMP links. Yet when one backup server opens ten parallel TCP connections to that same
   server, all ten ride one link. Which hash policy is the router using?

   <details class="deeper"><summary>Answer</summary>

   Layer 3 (2-tuple) hashing on source and destination IP addresses. Different client IPs produce
   different hashes, but ten connections between the same pair of IP addresses produce the exact
   same hash every time.

   </details>

3. Classic UDP traceroute shows two different routers at hop 2. Does that mean the network is
   broken?

   <details class="deeper"><summary>Answer</summary>

   No. Classic UDP traceroute changes the destination port on every probe, so Layer 4 ECMP hashing
   sends probes down different valid equal-cost paths. Use constant-flow probing (like Paris
   traceroute or pinned source ports) to isolate a single path.

   </details>

4. A host can ping a web server, and the web server's capture shows both `SYN` arriving and
   `SYN-ACK` leaving, yet the client's `HTTP GET` never reaches the server. A stateful firewall
   sits on one of two parallel paths. What should you check?

   <details class="deeper"><summary>Answer</summary>

   Check which path the `SYN-ACK` took on the way back. If the `SYN` crossed the stateful firewall
   while the `SYN-ACK` returned on the bypass path, the firewall never saw the handshake complete
   and dropped the client's subsequent `ACK` and `HTTP GET`.

   </details>

## Where you'll see this

- `tshoot-asymmetry-ecmp`: three tickets on a network with two equal-cost paths, where some flows fail,
  return traffic breaks, or the load isn't shared the way it should be.
- `tshoot-capstone`: verifying dual-path OSPF ECMP across a redundant core as the foundation for
  BGP and an overlay tunnel.

## Reference

- [FRR zebra/rt.h](https://github.com/FRRouting/frr/blob/master/zebra/rt.h): `ROUTE_INSTALLATION_METRIC 20`, the kernel metric zebra gives the routes it installs (Seen in a running lab)
- D. Thaler and C. Hopps, [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html), and C. Hopps, [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992.html), both November 2000: multipath issues (RFC 2991 §2), ports in the hash (§3), which rule suits which router (§4), the need for many flows (§5), and modulo-N vs hash-threshold (RFC 2992 §2.2 disruption, §3 comparison); the authors and date (Introduction)
- Linux kernel commits [0e884c78ee19](https://github.com/torvalds/linux/commit/0e884c78ee19e902f300ed147083c28a0c6302f0) and [79a131592dbb](https://github.com/torvalds/linux/commit/79a131592dbb81a2dba208622a2ffbfc53f28bc0) (Peter Nørlund, September 2015) and [bf4e0a3db97e](https://github.com/torvalds/linux/commit/bf4e0a3db97eb882368fd82980b3b1fa0b5b9778) (Nikolay Aleksandrov, March 2017): the change from per-packet to hashed IPv4 multipath, ICMP errors following their flow, and port-based hashing
- [Linux net/core/flow_dissector.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/core/flow_dissector.c) and [net/ipv4/route.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/route.c): which fields the IPv4 multipath hash reads, and no ports for fragments
- [RFC 8900 §3.5](https://www.rfc-editor.org/rfc/rfc8900.html#section-3.5): how fragments upset port-based load balancing
- Vern Paxson, ["End-to-End Routing Behavior in the Internet"](https://conferences.sigcomm.org/sigcomm/1996/papers/paxson.pdf), ACM SIGCOMM 1996, §8: how often the two directions of a path differed in 1994 and 1995 (Where asymmetric paths come from, Going deeper: who measured it)
- Kenneth Ingham and Stephanie Forrest, ["Network Firewalls"](http://iar.cs.unm.edu/~forrest/publications/firewalls-05.pdf), University of New Mexico, §3.1.1: why packet filters began to record connection state, and D. Brent Chapman in 1992 (Asymmetric routing and stateful firewalls, Going deeper: who first pointed it out)
- [RFC 5382 §5](https://www.rfc-editor.org/rfc/rfc5382.html#section-5): how long a NAT device must keep an idle TCP connection, and why (requirement REQ-5)
- [RFC 3704 §2.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.2) and [§2.4](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.4): strict and loose reverse-path forwarding, and where each fits
- [RFC 6437](https://www.rfc-editor.org/rfc/rfc6437.html) and [RFC 6438](https://www.rfc-editor.org/rfc/rfc6438.html): the IPv6 flow label, and its use for ECMP in tunnels; address-only versus five-field hashing (RFC 6438 §1.1)
- [RFC 6790](https://www.rfc-editor.org/rfc/rfc6790.html): MPLS entropy labels
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): VXLAN outer UDP source port
- [RFC 8086](https://www.rfc-editor.org/rfc/rfc8086.html): GRE-in-UDP encapsulation
- Viger, Augustin, Cuvellier, Magnien, Latapy, Friedman and Teixeira, ["Detection, Understanding, and Prevention of Traceroute Measurement Artifacts"](https://arxiv.org/abs/0904.2733), the longer version of the IMC 2006 paper: one source at Université Pierre et Marie Curie (LIP6), 5,000 destinations, 1,465 rounds from June to August 2006, loop, cycle and diamond definitions and rates, the share caused by per-flow load balancing (Table 1), no claim to represent the whole Internet (Why classic traceroute lies under ECMP, Going deeper: how often classic traceroute lied)
- Augustin et al., ["Avoiding traceroute anomalies with Paris traceroute"](https://conferences.sigcomm.org/imc/2006/papers/p15-augustin.pdf), IMC 2006 (the 0.5³ × 2 = 0.25 estimate, fields routers use for flow identification); and the [Paris traceroute About page](https://paris-traceroute.net/about/): missing nodes and false links, which fields Paris varies per probe type
- [RFC 5681 §3.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.2): fast retransmit and fast recovery, with the congestion window halved
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): the multipath hash seed, random by default
- [Linux nf_conntrack sysctl](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): TCP timeouts and `nf_conntrack_tcp_loose`
- [ip-nexthop(8)](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): next-hop groups, including `type resilient`
- [RFC 768](https://www.rfc-editor.org/rfc/rfc768.html): the UDP header
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): Time Exceeded quotes the IP header plus the first 64 bits of the original datagram
- [RFC 2328 Appendix C.3](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-C): OSPF interface output cost, per sending interface
- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2): BGP tie-breaking, rule (e) lowest interior cost to the next hop
- [Linux net/ipv4/fib_semantics.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/fib_semantics.c): `fib_rebalance()` and `fib_select_multipath()`, hash-threshold over a 31-bit hash with per-next-hop weights
- [Linux resilient next-hop groups](https://docs.kernel.org/networking/nexthop-group-resilient.html): buckets, idle timer and migration
- [traceroute(8)](https://man7.org/linux/man-pages/man8/traceroute.8.html): the default method (port 33434 and up), `-U`, `-T`, `-p`, `--sport`, default 60-byte IPv4 probe
- [conntrack-tools user manual](https://conntrack-tools.netfilter.org/manual.html), "Active-Backup setups" and "Active-Active setups": state synchronization for firewall pairs
- [Linux nf_conntrack_proto_tcp.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nf_conntrack_proto_tcp.c): the TCP state table, including an original-direction ACK in `SYN_SENT` as invalid
