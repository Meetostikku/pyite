# Unnumbered fabric and fast failover

## Introduction

**What this lab is about.** An Artificial Intelligence (AI) training fabric has thousands of cables
between its leaf and spine switches, and some cable is always about to fail. When one does, every
flow on it stops, and so does every collective those flows belong to, until traffic moves to another
path. This lab builds a fabric that is easy to wire at that scale and quick to notice a dead link:
the Border Gateway Protocol (BGP) running over links with no Internet Protocol version 4 (IPv4)
addresses, and Bidirectional Forwarding Detection (BFD) watching each link.

**The problem it solves.** Two problems, one for each piece. An address plan per cable is a lot of
numbers to get right, and one typo breaks a session. And a link that fails silently, with its port
still up, is found by BGP only when its hold timer runs out, while every Graphics Processing Unit
(GPU) in the collective waits. The Scenario describes both.

**Where it came from.** The module's first lesson, `ai-primer`, tells the module's story; here is
the story of this lab's three standards. RFC 7938, the Request for Comments that made BGP the routing
protocol of large data centers, was published in 2016. Its authors work at Facebook and Arista
Networks ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)). The rule that
lets an IPv4 route carry an Internet Protocol version 6 (IPv6) next hop, which BGP unnumbered relies
on, was published in 2009 as RFC 5549 by two Cisco authors
([RFC 5549 §1](https://www.rfc-editor.org/rfc/rfc5549.html#section-1)). RFC 8950 replaced it in 2020.
D. Katz and D. Ward of Juniper Networks wrote the BFD specification
([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

**Where this lab fits.** This is the last lab of the module before its troubleshooting lab. It comes after `ai-cluster-fabrics`,
`ai-ecmp-elephant-flows` and `ai-congestion-ecn`. It also builds on `routing-bfd`. After it comes
`ai-troubleshooting`, where you find faults in a fabric like this one yourself.

## Before you start

- `ai-cluster-fabrics`: leaf-spine topology, External Border Gateway Protocol (eBGP) underlays, and Equal-Cost Multi-Path (ECMP).
- `routing-bfd`: how Bidirectional Forwarding Detection (BFD) detects dead links faster than routing protocol timers.
- Border Gateway Protocol (BGP) basics: a session between two neighbors, the messages that open it and carry routes, and the keepalive and hold timers that watch it.
- From the module's earlier lessons: a **rail** (the leaf that serves the same-numbered Graphics Processing Unit (GPU) in every server), and a **collective** (an exchange that every GPU takes part in and waits for).

## Scenario

Large Artificial Intelligence (AI) clusters contain thousands of leaf-to-spine cables. That causes two problems:

- **Addressing.** Giving every cable its own `/31` Internet Protocol version 4 (IPv4) subnet makes a huge addressing plan. One typo breaks peering.
- **Slow failure detection.** When a cable or optic fails, Border Gateway Protocol (BGP) may wait for its default hold timer. Meanwhile every Graphics Processing Unit (GPU) in a collective stalls for minutes.

In this fabric, none of the four leaf-to-spine links has an IPv4 address at all. They run **BGP unnumbered** over Internet Protocol version 6 (IPv6) link-local addresses. Right now `spine1`, `spine2` and `leaf2` are peering unnumbered, and both spines already have BFD enabled. `leaf1` has no BGP neighbors yet, and neither leaf runs BFD.

Your job has three steps: bring up `leaf1`'s unnumbered sessions, attach sub-second BFD to both leaves, and run a live link-failure drill.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `spine1` | Spine 1 (Autonomous System (AS) 65100) | `10.255.0.101/32` | eth1 unnumbered → `leaf1`; eth2 unnumbered → `leaf2` |
| `spine2` | Spine 2 (AS 65100) | `10.255.0.102/32` | eth1 unnumbered → `leaf1`; eth2 unnumbered → `leaf2` |
| `leaf1` | Rail 0 leaf (AS 65001) | `10.255.0.1/32` | eth1 unnumbered → `spine1`; eth2 unnumbered → `spine2`; eth3 `192.168.1.1/24` → `gpu1` |
| `leaf2` | Rail 1 leaf (AS 65002) | `10.255.0.2/32` | eth1 unnumbered → `spine1`; eth2 unnumbered → `spine2`; eth3 `192.168.2.1/24` → `gpu2` |
| `gpu1` | GPU server 1 (host) | — | eth1 `192.168.1.10/24` → `leaf1` |
| `gpu2` | GPU server 2 (host) | — | eth1 `192.168.2.10/24` → `leaf2` |

## Concepts for this lab

**BGP unnumbered: IPv6 link-local discovery plus extended next hops.** Configuring unique `/31` subnets on 4,000 leaf-to-spine cables is error-prone and slows down switch replacement. BGP unnumbered removes link IPv4 addresses entirely. It combines two standards, Request for Comments (RFC) 4861 and RFC 8950:

1. **IPv6 Neighbor Discovery (ND) Router Advertisements (RAs), RFC 4861 §4.2.** They tell each router who is at the other end of the cable.
   - Every IPv6-capable Ethernet interface gives itself a link-local address automatically. The address comes from the `fe80::/10` block, configured as `/64` on the link (RFC 4291 §2.5.6). It is usually built from the interface's Media Access Control (MAC) address.
   - Each router multicasts RAs to the all-nodes address (`ff02::1`) on its point-to-point fabric links.
   - Say `leaf1` receives `spine1`'s RA on `eth1`. `zebra`, the FRRouting (FRR) daemon that manages routes and interfaces, records `spine1`'s `fe80::` address as the neighbor on that interface.
   - Then `bgpd`, FRR's BGP daemon, opens a BGP session to it on Transmission Control Protocol (TCP) port `179`, scoped to `eth1`. No neighbor IP address appears anywhere in the configuration.
2. **Extended Next Hop Encoding, RFC 8950 (which obsoletes RFC 5549).** Classic BGP requires an IPv4 prefix to carry a 4-byte IPv4 next hop. RFC 8950 lifts that rule.
   - During the BGP Open handshake, both peers advertise **Capability Code 5**, Extended Next Hop Encoding (RFC 8950 §4). FRR turns it on automatically when peering over a link-local address.
   - The capability says: for IPv4 Unicast (Address Family Identifier (AFI) `1`, Subsequent Address Family Identifier (SAFI) `1`), I accept an IPv6 next hop (`Next Hop AFI=2`).
   - `spine1` then sends an `UPDATE` carrying IPv4 Network Layer Reachability Information (NLRI), here `192.168.2.0/24`. The route sits inside `MP_REACH_NLRI`, with `spine1`'s own `fe80::` link-local address as the next hop.

Why does IPv4 data traffic need no link IPv4 addresses at all? Trace one packet. `leaf1` installs `192.168.2.0/24` in the Linux Forwarding Information Base (FIB), with `spine1`'s `fe80::` address as its next hop. An IPv4 packet from `gpu1` arrives. `leaf1` resolves that `fe80::` address to `spine1`'s MAC address with IPv6 Neighbor Discovery (a Neighbor Solicitation and a Neighbor Advertisement). It writes `spine1`'s MAC into the Ethernet frame header and sends the IPv4 packet on unchanged. A router only ever needs the next hop's MAC address, and IPv6 can supply it.

```show
title: An IPv4 route with an IPv6 next hop, hop by hop
text: "How leaf1 learns 192.168.2.0/24 from spine1 and forwards gpu1's packet with no IPv4 address on eth1. Live shows the real Router Advertisements and Neighbor Discovery on leaf1's link to spine1, and after Task 1 gpu1's pings if they hash to spine1."
live: {link: "leaf1:eth1", filter: "ICMP", color: "#1c7ed6"}
tables:
  "leaf1: show ip route 192.168.2.0/24":
    columns: [via, interface]
    rows: []
simulate:
  - caption: "spine1 multicasts a Router Advertisement on its link to leaf1. leaf1's bgpd learns spine1's fe80:: address and opens a session scoped to eth1."
    send:
      - from: spine1
        to: leaf1
        label: IPv6 RA
        color: "#1c7ed6"
        pdu: {proto: ICMPv6 Router Adv, Src IP: "spine1 fe80::", Dst IP: "ff02::1"}
  - caption: Both sides advertise capability 5 in their OPEN, then spine1 sends 192.168.2.0/24 inside MP_REACH_NLRI with its link-local address as next hop.
    send:
      - path: [spine1, leaf1]
        label: UPDATE 192.168.2.0/24
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE (MP_REACH), AFI/SAFI: "1/1 (IPv4 unicast)", NLRI: 192.168.2.0/24, Next hop: "spine1 fe80:: (IPv6)", AS_PATH: 65100 65002}
        tag: [NLRI, Next hop]
    tables: {"leaf1: show ip route 192.168.2.0/24": {set: [["fe80:: (spine1)", eth1]]}}
  - caption: "gpu1 sends an IPv4 packet with destination 192.168.2.10. leaf1 resolves spine1's fe80:: address to a MAC with IPv6 Neighbor Discovery."
    send:
      - {from: leaf1, to: spine1, label: Neighbor Solicitation, color: "#1c7ed6"}
      - {from: spine1, to: leaf1, label: Neighbor Advertisement, color: "#1c7ed6", at: 0.4}
  - caption: leaf1 writes spine1's MAC as destination MAC and sends the IPv4 packet unchanged out egress interface eth1. No IPv4 link address was needed anywhere.
    send:
      - path: [gpu1, leaf1, spine1, leaf2, gpu2]
        label: IPv4 · dst 192.168.2.10
        color: "#e8590c"
        pdu: {proto: Ethernet + IPv4, Dst MAC: spine1 eth1 MAC, Src IP: 192.168.1.10, Dst IP: 192.168.2.10}
        tag: [Dst MAC, Dst IP]
```

The same chain in leaf1's own tables, from a run of this lab after Task 1:

```show
title: Where leaf1's IPv4 route gets its next hop
text: leaf1's neighbor table, its BGP route and its kernel route for 192.168.2.0/24, after Task 1. The arrows point at the neighbor entry each next hop uses.
simplifies: "Only the path through spine1 on eth1 is shown; the second, through spine2 on eth2, has the same shape with its own fe80:: address."
scene:
  type: table
  from: "ai-fabric-failover, ip -6 neigh, show bgp and ip route on leaf1, FRR 10.4"
  refs: {"leaf1: BGP route 192.168.2.0/24": {next hop: "leaf1: IPv6 neighbors on eth1"}, "leaf1: kernel route": {next hop: "leaf1: IPv6 neighbors on eth1"}}
tables:
  "leaf1: IPv6 neighbors on eth1":
    columns: [address, MAC address, state]
    rows: []
  "leaf1: BGP route 192.168.2.0/24":
    columns: [learned on, next hop, AS path, result]
    rows: []
  "leaf1: kernel route":
    columns: [prefix, next hop, device]
    rows: []
simulate:
  - caption: "spine1's Router Advertisements arrive on eth1 every 5 s (show interface eth1 counts 15 received). From them leaf1 knows spine1's link-local address, and Neighbor Discovery has its MAC: a router, reachable."
    tables: {"leaf1: IPv6 neighbors on eth1": {set: [["fe80::a8c1:abff:fed8:49fe", "aa:c1:ab:d8:49:fe", router REACHABLE]]}}
  - caption: "bgpd peers with that address, so spine1's UPDATE for 192.168.2.0/24 carries it as the next hop: an IPv4 route whose next hop is an IPv6 address (RFC 8950)."
    tables: {"leaf1: BGP route 192.168.2.0/24": {set: [["eth1 (spine1)", "fe80::a8c1:abff:fed8:49fe", "65100 65002", "best (Router ID)"]]}}
    mark: {"leaf1: BGP route 192.168.2.0/24": {"eth1 (spine1)": {next hop: info}}}
  - caption: "zebra installs it in the kernel as \"nexthop via inet6 fe80::… dev eth1\". The IPv4 table now points at an IPv6 neighbor."
    tables: {"leaf1: kernel route": {set: [[192.168.2.0/24, "fe80::a8c1:abff:fed8:49fe", eth1]]}}
    mark: {"leaf1: kernel route": {192.168.2.0/24: {next hop: info}}}
  - caption: "When gpu1's IPv4 packet for 192.168.2.10 arrives, leaf1 only needs the MAC from the neighbor entry: aa:c1:ab:d8:49:fe, spine1's eth1. That is the destination MAC of the frame; the IPv4 packet inside is unchanged, and eth1 never needed an IPv4 address."
    mark: {"leaf1: IPv6 neighbors on eth1": {"fe80::a8c1:abff:fed8:49fe": {MAC address: ok}}}
```

In `show` output, BGP unnumbered looks different from classic peering in two ways:

- `show bgp ipv4 unicast summary` lists peers by **interface name** (`eth1`, `eth2`) instead of IP address.
- `show ip route 192.168.2.0/24` shows `fe80::` IPv6 link-local next hops under an IPv4 prefix.

`neighbor eth1 interface remote-as external` peers with whatever external AS is plugged into `eth1`. So the fabric-facing lines can be identical on every leaf. Only the AS number and the leaf's own prefixes change.

**How BGP ended up here.** BGP was built to connect separate networks, and RFC 7938 notes that BGP is perceived as slow to converge and heavy on configuration inside a data center. The authors argue for it anyway. BGP leans on TCP instead of building its own reliable delivery, so its machinery is simpler than a link-state protocol's. It also contains failures: a router passes on only its best path, so once it has another path, the news of a failure stops there ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)). Unnumbered peering goes after the remaining complaint, the per-link configuration.

The next-hop extension was written for a different problem. The original, RFC 5549, was meant for carriers that need to connect islands of IPv4 across a transit core of the other address family, such as an IPv6 core ([RFC 5549 §1](https://www.rfc-editor.org/rfc/rfc5549.html#section-1)). A leaf-spine fabric with no IPv4 on its links is the same situation in miniature (the lesson's own comparison). The RFC adds a capability so that two routers can find out whether a peer supports an IPv6 next hop for IPv4 routes before one is sent ([RFC 5549 §4](https://www.rfc-editor.org/rfc/rfc5549.html#section-4)).

What do you give up? A link no longer has an IPv4 address to ping or to look up in an inventory. You find a cable by interface name, or by a link-local address that says nothing about where it is. And accepting any external AS means taking whichever neighbor answers, so a miswired cable can come up as a healthy session. The typing you save has to be repaid with cabling checks.

<details class="deeper"><summary>Going deeper: how FRR finds the peer on an unnumbered interface</summary>

`neighbor eth1 interface` names an interface, not an address, so FRR has to find one. According to the FRR documentation, `bgpd` first tries to work out the neighbor's IPv4 address from a `/30` or `/31` on the interface. If there is none, as here, it uses the peer's IPv6 link-local address. Adding `v6only` skips the IPv4 attempt.

The link-local address comes from Router Advertisements. FRR's documentation says this kind of peering is meant for point-to-point links: on a shared Ethernet segment with more than one BGP neighbor, only one of them comes up. That is why unnumbered peering expects one router at the far end of each cable. FRR's development branch, newer than the 10.4 release used here, adds `ipv6 nd multi-access` for shared segments. `bgpd` can also ask `zebra` to start sending RAs on an unnumbered interface by itself. That is the `bgp ipv6-auto-ra` behavior, on by default.

Why borrow Router Advertisements at all? BGP has no way to discover a neighbor, and IPv6 routers already announce themselves on every link. The announcement also carries the router's MAC address, so nobody has to ask for it ([RFC 4861 §3.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-3.1)). Receivers accept one only if its Hop Limit is still 255, which no packet that crossed a router can have. The cost is a dependency: until an RA has been heard, there is no address to open BGP to.

</details>

```figure
type: header
title: Extended Next Hop Encoding capability, code 5, one tuple for IPv4 unicast over an IPv6 next hop
note: "Layout from RFC 8950 §4."
fields:
  - {name: Capability Code, short: Code, bits: 8, value: 5, about: "5 means Extended Next Hop Encoding"}
  - {name: Capability Length, short: Length, bits: 8, value: 6, about: "6 bytes: one tuple of 6 bytes; a router may list several"}
  - {name: NLRI AFI, bits: 16, value: 1, about: "Routes being carried: 1 is IPv4"}
  - {name: NLRI SAFI, bits: 16, value: 1, about: "1 is unicast (16 bits here, unlike in MP-BGP attributes)"}
  - {name: Next Hop AFI, bits: 16, value: 2, highlight: true, about: "Next hops for those routes may be IPv6"}
```

**Fast failure detection with BFD (RFC 5880).** RFC 4271 §10 suggests a 90-second BGP hold timer. FRR's traditional defaults use 180 seconds, with 60-second keepalives. A local cable pull drops physical carrier at once, so the router notices quickly. Indirect failures are different. A frozen control plane, a one-way fiber break, or a failed Layer 1/Layer 2 device in between all leave carrier up. Every packet silently disappears (a black hole) until the hold timer expires.

Older telecom links did not have this gap. RFC 5880 notes that Synchronous Optical Network (SONET) equipment can raise alarms when a path fails, but that media such as Ethernet do not provide that kind of signaling. Routing protocols filled in with their own hellos, with detection times no better than about a second, and each protocol had its own. BFD was written to avoid that patchwork: one small, fast check that any protocol can use over any medium ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

It tests something different too. A BGP keepalive shows that two routing processes can talk. BFD aims to test the forwarding path itself, which is what your traffic depends on.

Could you just shorten BGP's own timers? Only so far. RFC 7938 notes that many implementations allow no hold time below three seconds ([RFC 7938 §7.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.1)). RFC 5880 also says BFD is intended to be implemented in the forwarding engine where control and forwarding are separate, which keeps it independent of the routing process ([RFC 5880 §2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2)). A BGP keepalive, by contrast, is handled by the routing process.

BFD runs in **asynchronous mode** over User Datagram Protocol (UDP) port `3784`. Without authentication, single-hop sessions must send every packet with a Time to Live (TTL) or Hop Limit of `255`. They discard any packet that arrives with less, so a packet from off the link cannot pose as the peer (RFC 5881 §5). That matters because a forged packet that takes the session down takes the route with it.

Three ideas make BFD work:

- **Control packet fields and 4-state machine (RFC 5880 §4.1, §6.2):** Each BFD packet carries 32-bit `My Discriminator` and `Your Discriminator` values that identify the session. It also carries the sender's state: `AdminDown`, `Down`, `Init`, or `Up`. Both peers start in `Down`.
  - A peer in `Down` that receives `Down` moves to `Init`, and one that receives `Init` moves straight to `Up`.
  - A peer in `Init` that receives `Init` or `Up` moves to `Up`.
  - A peer in `Up` that receives `Down` falls back to `Down`.
- **Timer negotiation (RFC 5880 §6.8.2, §6.8.7):** Each side advertises its Desired Min Transmit (TX) Interval and Required Min Receive (RX) Interval. The actual transmit interval is `max(local_tx, remote_rx)`: the slower side sets the pace. For example, say `leaf1` requests `100 ms` TX and a slower peer requires `250 ms` RX. Then `leaf1` transmits every `250 ms`, so it never floods the slower box.
- **Detection time (RFC 5880 §6.8.4):** the remote side's `detect-multiplier` × the remote side's agreed transmit interval, that is `max(local RX, remote TX)`. Each side works out its own, so the two directions can differ.
  - Take `detect-multiplier 3` and `100 ms` intervals on both ends. Missing three packets in a row (`3 × 100 ms = 300 ms`) moves BFD from `Up` to `Down`. `show bfd peers` records the diagnostic `Control Detection Time Expired`.
  - `bfdd`, FRR's BFD daemon, tells `bgpd` at once, and `bgpd` tears down the BGP session and removes the dead spine from the FIB.

All of that state fits in a 24-byte packet. This is what `leaf1` sends every 100 ms once its session to a spine is `Up` with profile `fabric`:

```figure
type: header
title: BFD Control packet from leaf1, session Up, profile fabric
note: "Layout from RFC 5880 §4.1 (mandatory section, no authentication). Intervals and multiplier from this lab's profile; discriminators differ per session."
fields:
  - {name: Version, short: Vers, bits: 3, value: 1}
  - {name: Diagnostic, short: Diag, bits: 5, value: 0, about: "why the session last went down; 0 = no diagnostic"}
  - {name: State, short: Sta, bits: 2, value: "3 (Up)", highlight: true, about: "0 AdminDown, 1 Down, 2 Init, 3 Up"}
  - {name: Poll, short: P, bits: 1, value: 0, about: "asks the peer to confirm a parameter change"}
  - {name: Final, short: F, bits: 1, value: 0, about: "the answer to a Poll"}
  - {name: Control Plane Independent, short: C, bits: 1, value: 0}
  - {name: Authentication Present, short: A, bits: 1, value: 0}
  - {name: Demand, short: D, bits: 1, value: 0}
  - {name: Multipoint, short: M, bits: 1, value: 0, about: "reserved, always 0"}
  - {name: Detect Mult, bits: 8, value: 3}
  - {name: Length, bits: 8, value: 24, about: "bytes in the whole BFD packet"}
  - {name: My Discriminator, bits: 32, about: "leaf1's non-zero number for this session"}
  - {name: Your Discriminator, bits: 32, about: "the spine's My Discriminator, or 0 until leaf1 has heard it"}
  - {name: Desired Min TX Interval, bits: 32, value: "100000 µs"}
  - {name: Required Min RX Interval, bits: 32, value: "100000 µs"}
  - {name: Required Min Echo RX Interval, bits: 32, value: "50000 µs", about: "FRR's default echo receive-interval: leaf1 says it can receive echo packets as often as one per 50 ms, though it sends none itself (echo-mode is off)"}
```

The first four bytes are `20 C0 03 18`: version 1 and diagnostic 0 make `0x20`, state Up with every flag clear makes `0xC0`, then multiplier 3 and length 24. The intervals are in microseconds, so 100 ms is `100000` (`00 01 86 A0`). The last field is `00 00 C3 50`, 50 ms. FRR advertises its default `echo receive-interval` even with `echo-mode` off, and `show bfd peers` lists it as `Echo receive interval: 50ms`.

One rule explains why a new session looks slow in a capture. While a session isn't `Up`, RFC 5880 §6.8.3 requires a Desired Min TX Interval of at least one second. So `leaf1` sends about one packet a second until the three-way handshake finishes. Only then does it switch to 100 ms. The RFC's reason is thrift: if the neighbor doesn't run BFD at all, you should not be flooding it.

Faster is not free. RFC 5880 §7 warns that traffic shapers and priority queues can delay BFD packets enough to matter when the detection time is short, and that many sessions at short intervals can overload a processor.

The lesson's own reading of that warning is a **false down**: a healthy link leaves the route because its hellos were late, traffic moves, and then moves back. That can cost a training job more than a slightly slower detection would, so, as the lesson's own advice, pick the slowest timer your job can live with, not the fastest the box accepts.

<details class="deeper"><summary>Going deeper: the BFD state machine, packet by packet</summary>

RFC 5880 §6.8.6 spells out what each state does with each received state. Two cases surprise people. A peer in `Down` that hears `Up` stays `Down`: the far end thinks the session is up but has not heard this side yet, so it must wait for a fresh `Init`. And a peer in `Up` that hears `Down` goes `Down` at once and records diagnostic 3, "Neighbor Signaled Session Down".

Packets are not sent at an exact rhythm. §6.8.7 requires each interval to be shortened by a random 0 to 25%, so on average packets leave about 12.5% sooner than the negotiated interval. This keeps many sessions on one box from firing in lockstep. It also means "three missed packets" is a rough count; the timer that matters is the detection time.

</details>

```show
title: The BFD three-way handshake and timer negotiation
text: leaf1 and spine1 bringing up BFD on eth1 as Task 2 was committed, then the session losing spine1's packets for 3 s. From a capture of this lab on leaf1 eth1.
simplifies: About 10 Up packets a second each way are drawn as one or two. The loss was made for the capture with tc netem on spine1 eth1; the lab's own drill in Part 3 takes the link down instead. Discriminators are per session.
scene:
  type: ladder
  from: "ai-fabric-failover, capture on leaf1 eth1, udp port 3784, FRR 10.4"
  parties: [{leaf1: "leaf1 (bfdd)"}, {spine1: "spine1 (bfdd)"}]
start: {mark: {leaf1: {text: no session yet, tone: muted}, spine1: {text: "down", tone: muted}}}
simulate:
  - caption: "spine1 already runs BFD and sends Down packets, once a second: a session that isn't Up must not go faster (RFC 5880 §6.8.3). It gives its own session number and leaves Your Discriminator at 0, as it hasn't heard leaf1."
    send:
      - {from: spine1, to: leaf1, label: "Down: I hear no one", time: "0 s", pdu: {proto: BFD Control, State: Down, My Discr: "723200367", Your Discr: "0", Min TX: 1000 ms, Detect Mult: "3", Hop limit: "255"}, tag: [State, Your Discr]}
      - {from: spine1, to: leaf1, label: "Down: I hear no one", time: "+0.89 s", pdu: {proto: BFD Control, State: Down, My Discr: "723200367", Your Discr: "0"}, tag: [State]}
  - caption: "Task 2 gives leaf1 its BFD session. It has heard spine1 say Down, so it answers Init and echoes spine1's number back."
    send:
      - {from: leaf1, to: spine1, label: "Init: I hear 723200367", time: "+1.069 s", pdu: {proto: BFD Control, State: Init, My Discr: "2806721307", Your Discr: "723200367", Min TX: 1000 ms}, new: [State, Your Discr], tag: [State]}
    mark: {leaf1: {text: "init: hears spine1", tone: warn}}
  - caption: "spine1 hears Init and goes Up; leaf1 hears Up and goes Up too, within the same millisecond. Both now ask for the profile's 100 ms, with the Poll flag set."
    send:
      - {from: spine1, to: leaf1, label: "Up, poll: 100 ms please", time: "+1.069 s", pdu: {proto: BFD Control, State: Up, Flags: Poll, My Discr: "723200367", Your Discr: "2806721307", Min TX: 100 ms, Min RX: 100 ms}, new: [State, Flags, Min TX], tag: [State, Flags]}
      - {from: leaf1, to: spine1, label: "Up, poll: 100 ms please", time: "+1.069 s", pdu: {proto: BFD Control, State: Up, Flags: Poll, Min TX: 100 ms, Min RX: 100 ms}, new: [State, Flags], tag: [State, Flags]}
    mark: {leaf1: {text: "up", tone: ok}, spine1: {text: "up", tone: ok}}
  - caption: "Each answers the other's Poll with Final, and from then on both send Up packets with no flags, about every 85 ms: 100 ms less a random 0 to 25% (RFC 5880 §6.8.7)."
    send:
      - {from: leaf1, to: spine1, label: "Up, final", time: "+1.069 s", pdu: {proto: BFD Control, State: Up, Flags: Final}, tag: [Flags]}
      - {from: spine1, to: leaf1, label: "Up, final", time: "+1.069 s", pdu: {proto: BFD Control, State: Up, Flags: Final}, tag: [Flags]}
      - {from: spine1, to: leaf1, label: "Up", time: "+1.153 s"}
      - {from: leaf1, to: spine1, label: "Up", time: "+1.160 s"}
  - caption: "Later, spine1's packets stop arriving while the link stays up: spine1 keeps sending, but nothing gets through. Times from here count from the last packet leaf1 heard."
    send:
      - {from: spine1, to: leaf1, label: "Up (the last one heard)", time: "T"}
    mark: {spine1: {text: "packets lost on the way", tone: bad}}
  - caption: "301 ms of silence is three intervals. leaf1 declares the session Down, with diagnostic 1, Control Detection Time Expired, forgets spine1's number and slows back to one packet a second."
    send:
      - {from: leaf1, to: spine1, label: "Down: time expired (diag 1)", time: "T + 301 ms", pdu: {proto: BFD Control, State: Down, Diag: 1 detection time expired, My Discr: "2806721307", Your Discr: "0"}, new: [State, Diag, Your Discr], tag: [State, Diag]}
    mark: {leaf1: {text: "down: time expired", tone: bad}}
  - caption: "When spine1's packets get through again, the same handshake runs: spine1 answers leaf1's Down with Init, and leaf1 goes straight to Up."
    send:
      - {from: spine1, to: leaf1, label: "Init: I hear 2806721307", time: "T + 3.35 s", pdu: {proto: BFD Control, State: Init, My Discr: "723200367", Your Discr: "2806721307"}, tag: [State]}
      - {from: leaf1, to: spine1, label: "Up", time: "T + 3.35 s", pdu: {proto: BFD Control, State: Up, Min TX: 100 ms}, tag: [State]}
    mark: {leaf1: {text: "up again", tone: ok}, spine1: {text: "up again", tone: ok}}
```

**Impact of failover on AI collectives.** Fast detection does not save capacity. Even with 300 ms BFD failover, losing a spine in a 2-spine fabric cuts cross-rail capacity by `1 / 2` (50%) at once. All active flows shift onto the surviving spine. Removing a next hop also makes ECMP rehash flows, which can briefly reorder in-flight packets on the flows that move.

An all-reduce step waits at a barrier for its slowest flow, so wider fabrics help. With `N` spines, one spine failure removes only `1 / N` of the leaf's uplink capacity (6.25% with 16 spines), not half.

```show
title: Losing one of two spines halves cross-rail capacity
text: "A two-flow collective running when spine1's link fails. Run Collective flow during failover (10 s) and pull the leaf1 eth1 cable as in Part 3 to watch both flows land on leaf1's uplink to spine2."
live: {link: "leaf1:eth2", filter: "tcp port 5201", label: "flow → spine2", color: "#1c7ed6", test: false}
start:
  ports: {leaf1:eth1: {text: ECMP, tone: ok}, leaf1:eth2: {text: ECMP, tone: ok}}
simulate:
  - caption: Two flows hash onto both spines, one each, at full speed.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: flow 1, color: "#e8590c"}
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: flow 2, color: "#e8590c", at: 0.2}
  - caption: leaf1–spine1 fails. Within 300 ms BFD removes spine1, and flow 1 is rehashed onto spine2. A few in-flight packets may arrive out of order.
    links: {leaf1:eth1: down}
  - caption: Both flows now share one uplink at half speed each. The collective waits for them, so the whole step runs at half speed. With 16 spines, one failure would cost only 1/16.
    send:
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: "flow 1 · 50%", color: "#e8590c"}
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: "flow 2 · 50%", color: "#e8590c", at: 0.2}
    ports: {leaf1:eth2: {text: "2 flows · congested", tone: bad}}
```

<details class="deeper"><summary>Going deeper: which flows move when a spine disappears</summary>

You might expect only the flows on the dead spine to move. That depends on how the router maps hashes to next hops. Linux's ordinary multipath groups give each next hop one continuous range of hash values, a method called hash-threshold. Remove one next hop and all the ranges are redrawn to fill the space. Some flows that were on perfectly healthy spines change path too ([Linux kernel documentation, resilient next-hop groups](https://docs.kernel.org/networking/nexthop-group-resilient.html)).

With two spines you can't see this: the survivor takes everything, and its own flows stay where they are. With more than two you can, and it happens again when the spine returns.

A **resilient** next-hop group adds a table of small buckets between the hash and the next hops. When a next hop is removed, only its buckets are handed to others, so the other flows stay put. When one comes back, the kernel prefers to move buckets that have been idle, which leaves busy flows alone. The price is balance: if every bucket stays busy, the returning spine may get little traffic for a while. This lab uses the ordinary groups.

</details>

<details class="deeper"><summary>Going deeper: BGP fast external failover vs BFD</summary>

FRR's `bgp fast-external-failover` (Cisco spells it `bgp fast-external-fallover`) takes an eBGP session down immediately when its link flaps. In FRR it is the default and does not even appear in `show running-config`. That handles a local cable pull. But it cannot see a silent forwarding failure where the laser stays lit, or a failure behind a Layer 1/Layer 2 device in between. BFD checks that packets actually arrive, whatever the link state: every 100 ms in this lab, every 300 ms with FRR's defaults.

RFC 7938 leans on the link signal first. Data center links are mostly point-to-point fiber, so a physical failure is often noticed within milliseconds. It treats BFD as an option, because it asks more of the vendor's software and perhaps hardware. The two work well together: link state for the clean failures, BFD for the silent ones.

</details>

## Part 1 — Bringing up a BGP unnumbered fabric

### Zero link IP addresses, full IPv4 reachability

Inspect `leaf1`'s interfaces (`eth1` and `eth2`) and `leaf2`'s active unnumbered sessions:

```bash on:leaf1
ip -br addr show
```

```on:leaf2
show bgp ipv4 unicast summary
show ip route 192.168.2.0/24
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

On `leaf1`, `ip -br addr show` confirms that `eth1` and `eth2` carry **only** `fe80::` IPv6 link-local addresses — zero IPv4 addresses:

```text
lo               UNKNOWN        127.0.0.1/8 10.255.0.1/32 ::1/128
eth1@if9126      UP             fe80::a8c1:abff:fe90:c29f/64
eth2@if9132      UP             fe80::a8c1:abff:feb3:bd9d/64
eth3@if9130      UP             192.168.1.1/24 fe80::a8c1:abff:fe26:5abd/64
```

And on `leaf2`, `show bgp ipv4 unicast summary` lists peers by **interface name** (`eth1`, `eth2`) instead of IP address:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
eth1            4      65100         5         6        1    0    0 00:01:32            0        1 N/A
eth2            4      65100         5         6        1    0    0 00:01:32            0        1 N/A
```

Here is the exchange Task 1 starts on each `leaf1` link. Router Advertisements reveal each neighbor's link-local address. Then BGP opens over it and carries IPv4 routes. Read the diagram, then step through the card:

```mermaid
sequenceDiagram
  participant L as leaf1 (AS 65001)
  participant S as spine1 (AS 65100)
  S->>L: IPv6 RA (src fe80::S1)
  L->>S: IPv6 RA (src fe80::L1)
  L->>S: BGP OPEN (RFC 8950 Extended Next Hop)
  S->>L: BGP OPEN (RFC 8950 Extended Next Hop)
  S->>L: UPDATE 192.168.2.0/24, NH fe80::S1
  L->>S: UPDATE 192.168.1.0/24, NH fe80::L1
```

```show
title: BGP unnumbered discovery and RFC 8950 route exchange
text: "IPv6 RAs discover each peer's link-local address; BGP then carries IPv4 over IPv6 next hops. Start the card, then do Task 1 to watch the real RAs and the BGP OPEN on leaf1's link to spine1."
live: {link: "leaf1:eth1", filter: "icmp6 or tcp port 179", match: "Router Advertisement|OPEN|UPDATE"}
start:
  ports:
    leaf1:eth1: {text: "fe80:: only", tone: info}
    leaf1:eth2: {text: "fe80:: only", tone: info}
simulate:
  - caption: spine1 and spine2 send IPv6 Router Advertisements on eth1 and eth2, announcing their link-local addresses.
    send:
      - {from: spine1, to: leaf1, label: "IPv6 RA (fe80::)", color: "#1c7ed6"}
      - {from: spine2, to: leaf1, label: "IPv6 RA (fe80::)", color: "#1c7ed6"}
  - caption: leaf1 opens eBGP sessions over those link-local addresses and negotiates RFC 8950 Extended Next Hop.
    send:
      - {from: leaf1, to: spine1, label: "BGP OPEN · RFC 8950", color: "#2b8a3e"}
      - {from: leaf1, to: spine2, label: "BGP OPEN · RFC 8950", color: "#2b8a3e"}
    ports:
      leaf1:eth1: {text: "Established", tone: ok}
      leaf1:eth2: {text: "Established", tone: ok}
  - caption: Both spines advertise IPv4 prefix 192.168.2.0/24 with IPv6 link-local next hops; gpu1 can now reach gpu2.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "IPv4 over fe80:: NH", color: "#e8590c"}
```

**Predict:** Once `leaf1` brings up `neighbor eth1 interface remote-as external` and `neighbor eth2 interface remote-as external`, what address family will the **next hops** in `show ip route 192.168.2.0/24` belong to?

**Task 1.** On `leaf1`, configure BGP unnumbered peering on `eth1` and `eth2`, advertise `192.168.1.0/24`, and enable `maximum-paths 2`.

```on:leaf1
configure terminal
router bgp 65001
 neighbor eth1 interface remote-as external
 neighbor eth2 interface remote-as external
 address-family ipv4 unicast
  network 192.168.1.0/24
  maximum-paths 2
 exit-address-family
end
show bgp ipv4 unicast summary
show ip route 192.168.2.0/24
```

```vendors
eos:
  cmd: |
    router bgp 65001
     neighbor SPINES peer group
     neighbor SPINES remote-as 65100
     neighbor interface Ethernet1 peer-group SPINES
     address-family ipv4
      neighbor SPINES activate
      neighbor SPINES next-hop address-family ipv6 originate
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

The sessions need a second or two to come up. Pasted as one block, the two `show` commands ran too early in our run and printed `Idle` and `% Network not in table`. Run them again. `show ip route 192.168.2.0/24` on `leaf1` then prints:

```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:09 ago
  * fe80::a8c1:abff:fe2d:9d9f, via eth2, weight 1
  * fe80::a8c1:abff:feea:3cc2, via eth1, weight 1
```

Notice that an IPv4 prefix (`192.168.2.0/24`) has two active `*` **IPv6 link-local** (`fe80::`) next hops. There is one per spine interface (`via eth1`, `via eth2`), and neither fabric link has an IPv4 address.

Verify end-to-end IPv4 reachability from `gpu1`:

```bash on:gpu1
ping -c3 -W1 192.168.2.10
```

### What happened

`leaf1` found `spine1` and `spine2` purely from their IPv6 Router Advertisements. It set up both eBGP sessions with no IPv4 link addresses. `show ip route 192.168.2.0/24` on `leaf1` shows an IPv4 prefix in the FIB with two `fe80::` IPv6 link-local next hops (`via eth1` and `via eth2`). That is RFC 8950 in action. When `gpu1` pings `192.168.2.10`, the Linux kernel resolves the neighbor's MAC address with IPv6 Neighbor Discovery and forwards the IPv4 packet unchanged.

> **Think about it:** Why did we still configure a `/32` IPv4 loopback (`10.255.0.1/32`) on every router even though every fabric link is unnumbered?

```quiz
question: "After Task 1, what address family are the next hops in leaf1's show ip route 192.168.2.0/24?"
choices:
  - text: "IPv6 link-local (fe80::), even though the prefix is IPv4"
    correct: true
    why: "RFC 8950 Extended Next Hop lets BGP carry IPv4 routes with IPv6 next hops."
  - text: "IPv4, spine1's loopback 10.255.0.101"
    why: "The session and next hop are the link-local addresses; loopbacks are only router IDs here."
  - text: "There are none; the route points straight out eth1"
    why: "The route lists fe80:: next hops via eth1 and eth2."
```

```quiz
question: "How does leaf1 find spine1's address on eth1 when nobody configured it?"
choices:
  - text: "spine1 sends IPv6 Router Advertisements, and bgpd learns its fe80:: address from them"
    correct: true
    why: "Every IPv6 interface makes its own link-local address, and RAs announce it on the link."
  - text: "DHCP hands both ends a /31"
    why: "No IPv4 link addresses exist in this fabric at all."
  - text: "leaf1 guesses it from spine1's router ID"
    why: "The router ID identifies the router in BGP; it isn't how the peer address is found."
```

## Part 2 — Sub-second failure detection with BFD

### Cutting detection time from minutes to 300 milliseconds

`spine1` and `spine2` already have BFD profile `fabric` attached to their leaf interfaces: `100 ms` transmit, `100 ms` receive, `detect-multiplier 3`, plus `timers 60 180` on each neighbor (see below). `leaf1` and `leaf2` have no BFD configured yet. Check `show bfd peers` on `leaf1`: it is empty.

Task 2 adds the leaf side of each BFD session. The diagram shows the session states. The card steps through the probes and what happens when they stop:

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Receive Down
  Init --> Up: Receive Init or Up
  Down --> Up: Receive Init
  Up --> Down: 3 missed packets (300 ms)
```

```show
title: BFD 100 ms probes protecting BGP unnumbered
text: "Three missed 100 ms BFD packets (300 ms) trigger immediate BGP teardown. After Task 2, watch the real BFD control packets on leaf1's link to spine1."
live: {link: "leaf1:eth1", filter: "BFD", color: "#7048e8"}
start:
  ports:
    leaf1:eth1: {text: "BFD Up · 300 ms", tone: ok}
    leaf1:eth2: {text: "BFD Up · 300 ms", tone: ok}
simulate:
  - caption: leaf1 and spine1 exchange BFD control packets every 100 ms over UDP port 3784.
    send:
      - {from: leaf1, to: spine1, label: "BFD Up", color: "#1c7ed6"}
      - {from: spine1, to: leaf1, label: "BFD Up", color: "#1c7ed6", at: 0.2}
  - caption: If spine1 stops forwarding, three BFD intervals (300 ms) expire with no reply.
    ports:
      leaf1:eth1: {text: "BFD Down (300 ms)", tone: bad}
    links:
      leaf1:eth1: down
  - caption: bfdd notifies bgpd immediately; leaf1 withdraws spine1 and shifts all flows to spine2.
    send:
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: "rerouted → spine2", color: "#2b8a3e"}
```

**Predict:** With `transmit-interval 100`, `receive-interval 100`, and `detect-multiplier 3` on both ends, what is the exact BFD detection time if packets stop arriving?

**Task 2.** Create BFD profile `fabric` (`detect-multiplier 3`, `receive-interval 100`, `transmit-interval 100`) and enable it on `neighbor eth1` and `neighbor eth2` on both `leaf1` and `leaf2`. Also set `timers 60 180` on both neighbors.

**Why `timers 60 180`?** Those are the keepalive and hold time each session already uses, so nothing about BGP's own timers changes. The line is there because of how FRR 10.4.1, the version in this lab, reacts to BFD. When a neighbor has no hold time of its own configured, `bgpd` doesn't close the session when BFD goes down: it starts a 30-second "BFD hold" timer first (`BFD Hold Time (interval 30)` in `show bgp neighbor eth1`).

We measured it in this lab: with a silent failure on `leaf1`'s `eth1`, BFD went down within half a second, yet BGP stayed `Established` and kept `eth1` in the route. With `neighbor eth1 timers 60 180` on both ends, the same failure closed the session within about 0.6 s and `eth1` left the route. Later FRR versions behave differently (see the fold below).

<details class="deeper"><summary>Going deeper: the BFD hold timer after FRR 10.4.1</summary>

After 10.4.1, FRR changed the behavior that Part 2 works around (commit `ed8692b6` on its `stable/10.4` branch). In the default case, a BFD down no longer starts that timer, and the timer's length is set with `neighbor … bfd strict hold-time`.

</details>

```on:leaf1
configure terminal
bfd
 profile fabric
  detect-multiplier 3
  receive-interval 100
  transmit-interval 100
 exit
exit
router bgp 65001
 neighbor eth1 bfd profile fabric
 neighbor eth1 timers 60 180
 neighbor eth2 bfd profile fabric
 neighbor eth2 timers 60 180
exit
end
show bfd peers brief
```

```on:leaf2
configure terminal
bfd
 profile fabric
  detect-multiplier 3
  receive-interval 100
  transmit-interval 100
 exit
exit
router bgp 65002
 neighbor eth1 bfd profile fabric
 neighbor eth1 timers 60 180
 neighbor eth2 bfd profile fabric
 neighbor eth2 timers 60 180
exit
end
show bfd peers brief
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     neighbor 10.0.1.1 fall-over bfd
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-neighbor-0.html
```

Here too the `show` at the end of the paste can run early. Ours printed both sessions `down` with `LocalAddress` `unknown`, then `up` about two seconds later. `show bfd peers brief` on `leaf1` then prints:

```text
Session count: 2
SessionId  LocalAddress                             PeerAddress                             Status         
=========  ============                             ===========                             ======         
2460586139 fe80::a8c1:abff:fe90:c29f                fe80::a8c1:abff:feea:3cc2               up             
3206976679 fe80::a8c1:abff:feb3:bd9d                fe80::a8c1:abff:fe2d:9d9f               up             
```

You can also run `show bfd peers` to inspect the negotiated timers:

```text
	peer fe80::a8c1:abff:feea:3cc2 local-address fe80::a8c1:abff:fe90:c29f vrf default interface eth1
		ID: 2460586139
		Remote ID: 2129899043
		Active mode
		Status: up
		Uptime: 53 second(s)
		Diagnostics: ok
		Remote diagnostics: ok
		Peer Type: dynamic
		RTT min/avg/max: 0/0/0 usec
		Local timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
			Echo receive interval: 50ms
			Echo transmission interval: disabled
		Remote timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
			Echo receive interval: 50ms
```

Reading the fields:
- `ID` / `Remote ID`: the 32-bit BFD discriminators (RFC 5880 §4.1) that demultiplex sessions on UDP port 3784.
- `Active mode`: `leaf1` initiates BFD control packets immediately rather than waiting passively.
- `Diagnostics: ok`: `0` (No Diagnostic). If a session drops, this field records why (for example, `Control Detection Time Expired`).
- `Local timers` / `Remote timers`: both ends agree on `100ms` TX/RX and `Detect-multiplier: 3`, yielding a `300 ms` detection time.

### What happened

`show bfd peers brief` on both `leaf1` and `leaf2` now shows two sessions in state `up`: one on `eth1` (`spine1`) and one on `eth2` (`spine2`). They run over the same IPv6 link-local addresses as BGP unnumbered. Both leaves now detect a forwarding failure in 300 ms instead of waiting for BGP's hold timer.

Notice what you did not configure: the peer's address. BFD has no discovery of its own. It leaves that to the protocol that asks for it ([RFC 5880 §3.1](https://www.rfc-editor.org/rfc/rfc5880.html#section-3.1)), so BGP passes on the link-local address it already learned. The order matters when you read a fault. If BGP never came up, a missing BFD session is a symptom, not the cause.

```quiz
question: "With transmit and receive intervals of 100 ms and detect-multiplier 3, how long does BFD take to declare a silent failure?"
choices:
  - text: "300 ms"
    correct: true
    why: "Detection time is the multiplier times the negotiated interval, 3 × 100 ms."
  - text: "100 ms"
    why: "One missed packet isn't enough; BFD waits for three."
  - text: "180 seconds"
    why: "That's FRR's BGP hold time, which BFD is there to beat."
```

```quiz
question: "A fiber breaks in one direction and the laser on leaf1's side stays lit. What notices first?"
choices:
  - text: "BFD, because its packets stop arriving even though carrier is up"
    correct: true
    why: "BFD checks actual forwarding, not link state."
  - text: "fast-external-fallover, because the link went down"
    why: "Fast external failover (FRR's bgp fast-external-failover; Cisco spells it fallover) reacts to loss of carrier, and carrier is still up on leaf1."
  - text: "BGP keepalives within a second"
    why: "BGP waits for its hold timer, 180 s with FRR's traditional defaults."
```

## Part 3 — Link-failure drill and collective impact

### Pulling a spine cable under live traffic

Now test failover live using PYITE's link-failure drill:

1. Start **Steady ping during failover (20 s)** in **Tests** (it records control-plane and data-plane packets for **Flows → History**).
2. While it runs, right-click the `leaf1`–`spine1` link on the topology and choose **Take link down (pull the cable)** (or run `labctl link ai-fabric-failover leaf1:eth1 down` from your terminal).
3. Watch `show ip route 192.168.2.0/24` and `show bfd peers brief` on `leaf1`. `eth1` drops out of the FIB and only `spine2` (`eth2`) remains.
4. Bring the link back up (**Bring link up** or `labctl link ai-fabric-failover leaf1:eth1 up`) so both spines are healthy again!

```show
title: Spine link failure and recovery on an AI fabric
text: "Pull leaf1:eth1 while pinging; replay the real BFD and BGP events in Flows → History. Live watches leaf1's link to spine2 during Steady ping during failover (20 s): after the cut every ping crosses it."
live: {link: "leaf1:eth2", filter: "ICMP", match: "request|reply"}
start:
  ports:
    leaf1:eth1: {text: "ECMP · BFD Up", tone: ok}
    leaf1:eth2: {text: "ECMP · BFD Up", tone: ok}
simulate:
  - caption: The leaf1–spine1 cable is pulled. BFD and carrier loss immediately tear down the spine1 session.
    links:
      leaf1:eth1: down
    ports:
      leaf1:eth1: {text: "down", tone: bad}
  - caption: leaf1 removes spine1 from the ECMP group; all gpu1 → gpu2 flows move onto spine2.
    send:
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: "100% on spine2", color: "#e8590c"}
    ports:
      leaf1:eth2: {text: "sole uplink", tone: warn}
  - caption: Bringing the link back up restores IPv6 RA discovery, BGP unnumbered, BFD, and 2-way ECMP.
    links:
      leaf1:eth1: up
    ports:
      leaf1:eth1: {text: "ECMP · BFD Up", tone: ok}
      leaf1:eth2: {text: "ECMP · BFD Up", tone: ok}
```

**Predict:** The ping drill sends a ping every 0.5 seconds for 20 seconds. Roughly how many pings do you expect to lose when `leaf1` `eth1` goes down? And if a two-flow collective (**Collective flow during failover (10 s)**) is running when `spine1` drops, what happens to total cross-rail bandwidth?

### What happened

In **Steady ping during failover (20 s)**, you lost at most zero or one ping. That is sub-second failover. Open **Flows → History** to replay the exact sequence:

1. BFD packets stop on `leaf1`–`spine1`.
2. BGP tears the session down.
3. Internet Control Message Protocol (ICMP) pings keep flowing over `leaf1`–`spine2`.

Once `leaf1:eth1` came back up, IPv6 RAs found `spine1` again automatically. 2-way ECMP returned without touching a single IP address. Leave all links up before running `labctl check`.

```quiz
question: "Why do large AI clusters use 8, 16 or 32 spines rather than 2?"
choices:
  - text: "So one spine failure removes only 1/N of the capacity instead of half"
    correct: true
    why: "A collective runs at its slowest flow's pace, so a small capacity loss keeps the whole job fast."
  - text: "Because BFD can only protect a few sessions per spine"
    why: "BFD is cheap; the reason is how much capacity a single failure removes."
  - text: "So BGP converges faster"
    why: "More spines mean more sessions, not faster convergence; the gain is resilience of capacity."
```

```quiz
question: "When leaf1:eth1 comes back up, what has to happen before 2-way ECMP returns?"
choices:
  - text: "spine1's Router Advertisements are heard again, BGP unnumbered and BFD come back up, and the route regains its second next hop"
    correct: true
    why: "Everything is rediscovered from link-local addresses, with no IP address to configure."
  - text: "An operator re-enters spine1's IPv4 address in leaf1's BGP configuration"
    why: "The neighbor is configured as eth1, so nothing needs re-entering."
  - text: "Nothing; ECMP never removed spine1"
    why: "BFD and BGP removed spine1 from the FIB when the link went down."
```

## Implementation notes

- **IPv6 RA interval in FRR.** `ipv6 nd suppress-ra` stops `zebra` sending Router Advertisements, although `bgpd` may still turn them on for unnumbered peers. FRR's default `ipv6 nd ra-interval` is 600 seconds, the same as RFC 4861 §6.2.1's default `MaxRtrAdvInterval`. This lab's fabric ports set `no ipv6 nd suppress-ra` and `ipv6 nd ra-interval 5`, so a re-plugged link is heard again within seconds.
- **BFD timers in containers.** Software `bfdd` on a shared Linux virtual machine runs here at 100 ms × 3 (300 ms) to avoid false flaps from processor scheduling delays. RFC 5880 §2 expects BFD to be implemented in the forwarding engine where control and forwarding are separate, so some platforms can go faster; check your platform's supported minimum before copying numbers.
- **RFC 8950 vs RFC 5549.** Many vendor command-line docs and engineers still say "RFC 5549" for BGP unnumbered. RFC 8950 (2020) obsoleted RFC 5549 with clarifications and is the current standard.

## Summary

- BGP unnumbered needs no address plan for the fabric links. Each router learns its neighbor's IPv6 link-local address from Router Advertisements and opens BGP to it.
- RFC 8950 lets an IPv4 route carry an IPv6 next hop. A router needs only the next hop's MAC address, and IPv6 Neighbor Discovery supplies it.
- You brought up two sessions by interface name and saw an IPv4 route with two link-local next hops.
- The price is that links are harder to identify, and a miswired cable can come up as a healthy session.
- BGP's hold timer (180 seconds with FRR's traditional defaults) is slow to notice a failure that leaves the link signal up. BFD tests whether packets actually arrive.
- Detection time is the multiplier times the agreed interval: 3 × 100 ms gives 300 ms here. Shorter timers raise the risk of a false down.
- In the drill you lost at most one ping, and both paths returned without anyone typing an address.
- Fast failover does not save capacity. Losing one of two spines halves it, while losing one of 16 costs 1/16.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| BGP unnumbered | BGP sessions over IPv6 link-local addresses, configured by interface name | Concepts for this lab |
| Router Advertisement (RA) | The IPv6 message that reveals a neighbor's link-local address | Concepts for this lab |
| Extended Next Hop Encoding | The BGP capability that allows an IPv6 next hop for an IPv4 route | Concepts for this lab |
| Black hole | A path where packets silently disappear while the link looks up | Concepts for this lab |
| Bidirectional Forwarding Detection (BFD) | A small, fast check that packets really arrive from the neighbor | Concepts for this lab |
| Discriminator | A 32-bit number that identifies one BFD session | Concepts for this lab |
| Detect multiplier | How many intervals may pass in silence before the session is declared down | Concepts for this lab |
| Detection time | The remote side's multiplier times its agreed transmit interval | Concepts for this lab |
| False down | A healthy link that leaves the route because its hellos were late | Concepts for this lab |
| Fast external failover | Closing an eBGP session at once when the link signal is lost | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal (make sure every link is back up first):

```console
labctl check ai-fabric-failover
```

## Further consideration

1. In this 2-spine fabric, losing `spine1` cut cross-rail capacity by 50%. What happens to the capacity loss if a cluster uses 8 spines instead of 2, and why does that matter for a synchronized all-reduce?
2. BGP unnumbered uses `remote-as external`, which accepts *any* remote AS different from the local AS. What operational risk does that create if a technician plugs a leaf cable into the wrong switch, and how do large fabrics guard against it?
3. When `leaf1:eth1` fails, `leaf1` immediately stops sending to `spine1`, but `spine1` still thinks `leaf1` is reachable until `spine1` also detects the failure (or receives a BGP withdrawal from `leaf2`). Why must BFD run symmetrically on *both* ends of every link?
4. When a failed spine comes back online, BGP re-establishes before all routes finish converging. What can happen to in-flight flows of Remote Direct Memory Access (RDMA) over Converged Ethernet version 2 (RoCEv2) if a leaf starts hashing traffic onto the returning spine too early?

## Reference

- [RFC 8950 §3, §4](https://www.rfc-editor.org/rfc/rfc8950.html#section-4): IPv4 NLRI with an IPv6 next hop of 16 or 32 bytes (§3), capability code 5 and its tuples (§4); obsoletes RFC 5549 (Introduction, Concepts, Part 1)
- [RFC 4291 §2.5.6](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.5.6): IPv6 link-local unicast address prefix `fe80::/10` (Concepts)
- [RFC 4861 §4.2, §6.2.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-4.2): IPv6 Neighbor Discovery Router Advertisements and default intervals (Part 1)
- [RFC 4861 §3.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-3.1): Router Advertisements carry the router's link-layer address; Hop Limit 255 keeps off-link senders out (Concepts fold)
- [RFC 5549 §1](https://www.rfc-editor.org/rfc/rfc5549.html#section-1), [§4](https://www.rfc-editor.org/rfc/rfc5549.html#section-4): the original use case, IPv4 islands across an IPv6 core; the capability for finding out whether a peer accepts an IPv6 next hop (Introduction, Concepts)
- [RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1), [§7.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.1): why BGP in the data center, hold timers, link-down failover and BFD (Introduction, Concepts)
- [RFC 4271 §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10): BGP Hold Time default (Concepts)
- [RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1), [§2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2), [§3.1](https://www.rfc-editor.org/rfc/rfc5880.html#section-3.1), [§7](https://www.rfc-editor.org/rfc/rfc5880.html#section-7): why BFD exists, forwarding-engine implementation, no discovery of its own, the risks of short timers (Introduction, Concepts, Part 2)
- [Linux kernel documentation, Resilient Next-hop Groups](https://docs.kernel.org/networking/nexthop-group-resilient.html): hash-threshold against resilient groups when a next hop is removed (Concepts fold)
- [RFC 5880 §4.1, §6.2, §6.8.2, §6.8.3, §6.8.4, §6.8.6, §6.8.7](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8): BFD Control packet mandatory section (version 1, intervals in microseconds, Length), state machine and reception rules, timer negotiation, at least one second between packets while a session is not Up (§6.8.3), detection time, 0–25% jitter (Concepts, Part 2)
- [RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881.html#section-5): single-hop BFD sends and requires TTL / Hop Limit `255` (Concepts)
- [FRRouting BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `neighbor PEER interface [v6only]`, automatic extended-nexthop over link-local, `bgp ipv6-auto-ra`, `bgp fast-external-failover` default (Concepts, Part 1)
- [FRRouting IPv6 support](https://docs.frrouting.org/en/latest/ipv6.html): `ipv6 nd suppress-ra`, `ipv6 nd ra-interval` default 600 s, `ipv6 nd multi-access` (development branch only; not in FRR 10.4) (Concepts, Implementation notes)
- [FRRouting 10.4 BGP documentation, `neighbor PEER interface remote-as`](https://github.com/FRRouting/frr/blob/stable/10.4/doc/user/bgp.rst): meant for point-to-point links; only one neighbor comes up on a shared segment (Concepts)
- [FRRouting BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `bfd profile`, `detect-multiplier`, `receive-interval` and `transmit-interval` (default 300 ms), `echo receive-interval` (default 50 ms) and `echo-mode` (off by default) (Part 2, Concepts)
- [FRR 10.4.1 `bgpd/bgp_bfd.c`](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_bfd.c) and [commit ed8692b6](https://github.com/FRRouting/frr/commit/ed8692b6fd): in 10.4.1 a BFD Down starts the 30 s BFD hold timer when the neighbor has no configured hold time; the later commit starts it only when one is configured (Part 2, hold-timer fold)
- [Cisco Internetwork Operating System XE (IOS XE) BGP Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html): `show bgp ipv4 unicast summary` (Part 1)
- [Juniper Junos BGP Documentation](https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html): `show bgp summary` (Part 1)
- [Arista Extensible Operating System (EOS) BGP User Manual](https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp): `show bgp ipv4 unicast summary`, RFC 8950 unnumbered (Part 1)
