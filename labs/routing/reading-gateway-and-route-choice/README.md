# First-hop redundancy, route preference and redistribution

## Introduction

**What this lesson is about.** Real networks rarely rely on one router or one routing protocol:

- Offices put two gateway routers on a Local Area Network (LAN), so one failed box never cuts off users.
- Edge routers learn the same destination from several protocols at once.
- Merged networks copy routes from one protocol into another.

Each of those designs brings its own coordination problem. This lesson explains the three tools that solve them: the Virtual Router Redundancy Protocol (VRRP), administrative distance, and route redistribution.

**Where VRRP came from.** Request for Comments (RFC) 2338 was published in April 1998 by nine authors from five companies, among them Microsoft, Nokia and Digital Equipment Corporation. It notes that two vendor protocols already did the same job: Cisco's Hot Standby Router Protocol, documented in RFC 2281 a month earlier, and Digital's IP Standby Protocol. The first Part tells the problem that standard set out to solve.

**VRRP's revisions.** RFC 2338 was first revised as RFC 3768, edited by R. Hinden of Nokia in April 2004. RFC 5798 (March 2010, S. Nadas of Ericsson, editor) defined version 3, one VRRP for both IPv4 and IPv6, built from version 2 for IPv4 and a separate IPv6 draft ([RFC 5798](https://www.rfc-editor.org/rfc/rfc5798.html)). RFC 9568, by A. Lindem and A. Dogra in April 2024, is the current text.

**Where this lesson fits.** This is the module's third deeper reading, after the IPv6 labs `routing-ipv6-nd` and `routing-ipv6-mtu`. It also shows how each tool fails, which you will observe and fix in the next three labs: `routing-vrrp`, `routing-route-selection` and `routing-redistribution`.

## Before you start

This reading goes deeper into ideas from the module's first lesson, Routing basics. You should already know:

- how a host uses its default gateway, and how the Address Resolution Protocol (ARP) finds the gateway's MAC address;
- how a switch learns which port each MAC address is on;
- that the longest matching prefix wins when a router looks up a packet;
- that routers can learn routes from static configuration and from routing protocols such as OSPF and BGP.

## First-hop redundancy: why hosts need a virtual gateway

A host on a LAN holds a single default gateway Internet Protocol (IP) address. It is set by hand or learned from the Dynamic Host Configuration Protocol (DHCP). Hosts don't run dynamic routing protocols. So if that gateway router fails, hosts keep sending packets to its Media Access Control (MAC) address indefinitely. A second healthy router can sit plugged into the same switch, and the hosts will never use it.

One stage serves the VRRP part of this lesson: an office PC, a switch, two gateways and a core router, as in the VRRP lab.

```play
show: next
say: >-
  A host on a LAN holds a single default gateway address, set by hand or learned from DHCP. Here, h1's
  gateway is r1's own address, 192.168.1.2, and r2, at 192.168.1.3, is healthy on the same switch. h1 sends
  everything off its subnet with r1's MAC address as the Ethernet destination. Hosts don't run dynamic routing
  protocols. So when r1 dies, h1 keeps sending to r1's MAC address, and every frame vanishes. A second healthy
  router sits on the same switch, and h1 never uses it.
card: [0, ~, 1, ~, 2, ~]
mark: [["192.168.1.10", "192.168.1.2"], ["192.168.1.2", "192.168.1.3"], "r1's MAC", (none), "r1's MAC", "192.168.1.3"]
```
```show
title: Without VRRP, a dead gateway strands the PC
text: h1's gateway is r1's own address 192.168.1.2. r2 (192.168.1.3) is healthy on the same switch.
simplifies: Routing between r1, r2 and r3 is assumed to work; ARP is already done.
stage:
  nodes:
    h1: {at: [40, 170], kind: host, label: "192.168.1.10"}
    sw1: {at: [190, 170], kind: switch}
    r1: {at: [340, 20], label: "192.168.1.2"}
    r2: {at: [340, 320], label: "192.168.1.3"}
    r3: {at: [490, 170], label: core}
  links: [h1-sw1, sw1-r1, sw1-r2, r1-r3, r2-r3]
tables:
  "h1: neighbor cache":
    columns: [ip, mac]
    rows: [["192.168.1.2", "r1's MAC"]]
simulate:
  - caption: h1 sends everything off-subnet with r1's MAC as the Ethernet destination.
    send: [{path: [h1, sw1, r1, r3], label: "dst MAC r1", color: "#e8590c"}]
  - caption: r1 dies. h1 doesn't run a routing protocol, so it keeps using r1's MAC and every frame vanishes, while r2 sits idle on the same switch.
    links: {sw1:r1: down}
    send: [{path: [h1, sw1, r1], label: "dst MAC r1", color: "#c92a2a", drop: "r1 is down"}]
```

The problem is older than VRRP itself, and the first VRRP standard, RFC 2338,
spelled it out. It weighed the ways a host can find its first router. The host can run a routing protocol, such as the Routing Information Protocol (RIP) or Open
Shortest Path First (OSPF), or an Internet Control Message Protocol (ICMP) router discovery client.
Or it can use a statically configured default route.

Running a routing protocol on every host may be infeasible, the RFC said: it costs administration
and processing, it raises security issues, and some platforms have no implementation. Discovery
protocols may need every host to take part, so their timers are set long, and a dead router can go
unnoticed long enough to make a "black hole". The static default route is popular because it is
simple and nearly every host supports it. But it creates a single point of failure.

```play
zoom: next
say: >-
  The problem is older than VRRP itself, and the first VRRP standard spelled it out: RFC 2338, published in April
  1998, by nine authors from five companies, among them Microsoft, Nokia and Digital Equipment Corporation. It
  weighed the ways a host can find its first router. The host can run a routing protocol, such as the Routing
  Information Protocol, RIP, or Open Shortest Path First, OSPF, or an Internet Control Message Protocol router
  discovery client. Or it can use a statically configured default route. Running a routing protocol on every
  host may be infeasible, the RFC said: it costs administration and processing, it raises security issues,
  and some platforms have no implementation. Discovery protocols may need every host to take part, so their
  timers are set long, and a dead router can go unnoticed long enough to make a black hole. The static default
  route is popular because it is simple, and nearly every host supports it. But it creates a single point of
  failure.
mark: ["RFC 2338, April 1998: how a host finds its first router", "RFC 2338, April 1998: how a host finds its first router", ["run a routing protocol (RIP, OSPF)", "router discovery: long timers, black holes"], "static default route", "run a routing protocol (RIP, OSPF)", "router discovery: long timers, black holes", "static default route", "a single point of failure"]
```

```mermaid
flowchart LR
  Q["RFC 2338, April 1998: how a host finds its first router"] --> P["run a routing protocol (RIP, OSPF)"]
  Q --> D["router discovery: long timers, black holes"]
  Q --> S["static default route"]
  S --> F["a single point of failure"]
```

**So VRRP left the hosts alone and put the fix in the routers: the default gateway address became
virtual, held by whichever router is Master.**

```play
show: next
say: >-
  On the office LAN, with router discovery, h1 has to listen to every router's
  advertisements, so the timers are set long. When r1 dies, h1 keeps sending to it until those long timers
  run out, a black hole. A static default route is simpler, but r1 is then a single point of failure. So VRRP
  left the hosts alone, and put the fix in the routers: the default gateway address became virtual, held by
  whichever router is Master. h1 keeps the same gateway, and r2 now answers for it. RFC 2338 notes that two
  vendor protocols already did the same job: Cisco's Hot Standby Router Protocol, documented in RFC 2281 a
  month earlier, and Digital's IP Standby Protocol.
card: [0, 1, 2, 3, ~, ~]
mark: [[h1, "listens to every router"], [r1, "long timers: black hole"], [h1, "static gateway: single point of failure"], [r2, "Master: holds the virtual gateway"], "same gateway", (none)]
```

```show
title: Finding the first router, 1998
text: h1 on the office LAN, with r1 and r2 as its possible first routers.
simplifies: One host and two routers; the routing protocol option is left out of the steps, and ARP is assumed done.
stage:
  nodes:
    h1: {at: [40, 170], kind: host}
    sw1: {at: [220, 170], kind: switch}
    r1: {at: [420, 40]}
    r2: {at: [420, 300]}
  links: [h1-sw1, sw1-r1, sw1-r2]
simulate:
  - caption: "Router discovery: h1 listens to every router's advertisements. With many hosts taking part, the timers are set long."
    send:
      - {path: [r1, sw1, h1], label: advert, color: "#1c7ed6"}
      - {path: [r2, sw1, h1], label: advert, color: "#1c7ed6", at: 1.2}
    ports: {h1:sw1: {text: listens to every router, tone: warn}}
  - caption: r1 dies. h1 keeps sending to it until its long timers run out, a black hole.
    links: {sw1:r1: down}
    send: [{path: [h1, sw1, r1], label: "to r1", color: "#c92a2a", drop: "r1 is down"}]
    ports: {r1:sw1: {text: "long timers: black hole", tone: bad}}
  - caption: A static default route is simpler, but with r1 dead, h1 is cut off. r1 is a single point of failure.
    send: [{path: [h1, sw1, r1], label: "to r1", color: "#c92a2a", drop: "r1 is down"}]
    ports: {h1:sw1: {text: "static gateway: single point of failure", tone: bad}}
  - caption: "In the end, VRRP: the gateway address is virtual, held by whichever router is Master. h1 keeps the same gateway, and r2 now answers for it."
    send: [{path: [h1, sw1, r2], label: "to the gateway", color: "#2b8a3e"}]
    ports: {h1:sw1: {text: same gateway, tone: ok}, r2:sw1: {text: "Master: holds the virtual gateway", tone: ok}}
```

**VRRP version 3 (VRRPv3)** (RFC 9568), the version this lesson teaches, works like this. Two or more routers share one **virtual IP address** and one **virtual MAC address**.

- One router, the **Master**, answers Address Resolution Protocol (ARP) requests for the virtual IP and forwards the traffic. RFC 9568 calls it the *Active Router*.
- The other routers are **Backups**. They listen silently. If the Master goes quiet, one of them takes over the exact same virtual IP and MAC.

Hosts never change their gateway, and they don't notice the switchover.

```play
show: "The master advertises; the backup listens"
say: >-
  VRRP version 3, from RFC 9568, solves this. Two or more routers share one virtual IP address and one
  virtual MAC address. Here r1 and r2 share the virtual IP 192.168.1.1, and that is the gateway h1 uses. One
  router, the Master, answers ARP requests for the virtual IP and forwards the traffic; the RFC calls it the
  Active Router. The other routers are Backups, and they listen silently. If the Master goes quiet, a Backup
  takes over the exact same virtual IP and MAC, so hosts never change their gateway, and don't notice the
  switchover.
card: [{still: 0}]
mark: [(none), ["master, prio 200", "backup, prio 100"], "gw 192.168.1.1", "master, prio 200", "backup, prio 100", ["master, prio 200", "backup, prio 100"]]
```

### VRRPv3 packet format, virtual MAC, and timers

Routers that share a virtual gateway form a group with a **Virtual Router ID (VRID)**, from `1` to `255`. For IPv4, the shared virtual MAC address comes straight from the VRID (RFC 9568 §7.3): `00:00:5e:00:01:{VRID}` in hexadecimal. So VRID `1` uses `00:00:5e:00:01:01`.

The Master sends VRRP **Advertisement** packets at a regular interval (RFC 9568 §5):

- to the multicast address `224.0.0.18` (Ethernet `01:00:5e:00:00:12`);
- as IP protocol number `112`;
- with a Time to Live (TTL) of `255`.

VRRPv3 measures the advertisement interval in **centiseconds** (1/100 s). The default is `100` cs, 1 second. Being able to set less than 100 cs allows sub-second failover.

```play
zoom: next
say: >-
  Routers that share a virtual gateway form a group, named by a Virtual Router ID, the VRID, from 1 to 255.
  The Master announces itself in VRRP Advertisement packets, laid out like this. Version is 3, and Type 1
  means Advertisement. Then come the VRID, and the Priority: the higher priority wins the election. The Max
  Advertise Interval says how often the Master advertises, in centiseconds, hundredths of a second. A
  checksum covers the message, and the virtual IPv4 addresses follow, 4 bytes each.
mark: [VRID, (none), [Version, Type], [VRID, Priority], Max Advertise Interval, [Checksum, Virtual IPv4 Addresses]]
```
```figure
type: header
title: VRRPv3 Advertisement, IPv4
note: "Layout from RFC 9568 §5.1."
fields:
  - {name: Version, bits: 4, value: 3, about: "VRRP version"}
  - {name: Type, bits: 4, value: 1, about: "Message type: 1 is Advertisement"}
  - {name: Virtual Router ID, short: VRID, bits: 8, about: "Which virtual router (1-255) this advertisement is for"}
  - {name: Priority, bits: 8, about: "Higher wins the election (255 = owns the virtual IP, 0 = giving up)"}
  - {name: Count IPvX Addr, short: Count IP, bits: 8, about: "How many virtual addresses follow"}
  - {name: Rsvd, bits: 4, about: "Reserved, must be 0"}
  - {name: Max Advertise Interval, short: Max Adv Int, bits: 12, highlight: true, about: "How often the Master advertises, in centiseconds (1/100 s)"}
  - {name: Checksum, bits: 16, about: "Covers the whole VRRP message and a pseudo-header"}
  - {name: Virtual IPv4 Addresses, short: Virtual IPs, bits: var, about: "The shared gateway address or addresses, 4 bytes each"}
```

```play
zoom: next
say: >-
  For IPv4, the virtual MAC comes straight from the VRID: zero zero, zero zero, five E, zero zero, zero one,
  and then the VRID itself, in hex, so VRID 1 ends in zero one, zero one. Priorities 1
  to 254 are configurable, and the default is 100. 255 means the router owns the virtual IP address, and 0
  means the Master is resigning immediately. The interval defaults to 100 centiseconds, 1 second, and setting
  it under 100 allows sub-second failover.
mark:
  - ["Virtual Rtr ID (VRID)", "Group number (1–255), the last byte of the virtual MAC 00:00:5e:00:01:{VRID} (VRID 1: 00:00:5e:00:01:01)"]
  - [Priority, "1–254 configurable (default 100); 255 = IP address owner; 0 = Master resigning immediately"]
  - ~
  - [Max Adver Int, "Master's advertisement interval in centiseconds (default 100 = 1 s; under 100 for sub-second failover)"]
```

| Field | Size | Purpose |
|---|---|---|
| `Version` / `Type` | 4 + 4 bits | Version `3` (VRRPv3) or `2` (VRRPv2); Type `1` (Advertisement) |
| `Virtual Rtr ID (VRID)` | 8 bits | Group number (`1–255`), the last byte of the virtual MAC `00:00:5e:00:01:{VRID}` (VRID `1`: `00:00:5e:00:01:01`) |
| `Priority` | 8 bits | `1–254` configurable (default `100`); `255` = IP address owner; `0` = Master resigning immediately |
| `Max Adver Int` | 12 bits | Master's advertisement interval in centiseconds (default `100` = 1 s; under `100` for sub-second failover) |
| `IP Address(es)` | 32 bits each | One or more virtual IPv4 addresses protected by this group |

```play
show: next
say: >-
  Every 100 centiseconds,
  r1 multicasts an Advertisement to 224.0.0.18, as IP protocol 112, with a TTL of 255. The switch floods it,
  and r2 resets its Master Down timer, while h1, which isn't a router, ignores it. h1's gateway is the
  virtual IP, 192.168.1.1, and only the Master answers ARP for it, with the virtual MAC. So h1's frames leave
  the switch on the port toward r1.
card: [1, ~, 2, ~]
mark: ["master, prio 200", "backup, prio 100", "gw 192.168.1.1", "master, prio 200"]
```
```show
title: The master advertises; the backup listens
text: r1 and r2 share VRID 1, virtual IP 192.168.1.1 and virtual MAC 00:00:5e:00:01:01. r1 has priority 200, r2 the default 100.
simplifies: The election at start-up is skipped; r1 is already master.
stage:
  nodes:
    h1: {at: [40, 170], kind: host, label: "gw 192.168.1.1"}
    sw1: {at: [190, 170], kind: switch}
    r1: {at: [340, 20], label: "master, prio 200"}
    r2: {at: [340, 320], label: "backup, prio 100"}
    r3: {at: [490, 170], label: core}
  links: [h1-sw1, sw1-r1, sw1-r2, r1-r3, r2-r3]
simulate:
  - caption: Every 100 centiseconds r1 multicasts an Advertisement with destination address 224.0.0.18, IP protocol 112, TTL 255. The switch floods it, and r2 resets its Master_Down_Timer.
    send:
      - {path: [r1, sw1, r2], label: "VRRP advert", color: "#1c7ed6", pdu: {proto: VRRPv3 Advertisement, Source IP: "192.168.1.2", Destination IP: "224.0.0.18", TTL: "255", VRID: "1", Priority: "200", Max Adv Int: 100 cs, Virtual IPs: "192.168.1.1"}, tag: [VRID, Priority]}
      - {from: sw1, to: h1, label: "VRRP advert", color: "#1c7ed6", drop: "not a router: ignored"}
  - caption: h1's gateway is 192.168.1.1, and only the master answers ARP for it, with the virtual MAC. h1's frames egress sw1 on the port toward r1.
    send: [{path: [h1, sw1, r1, r3], label: "dst MAC 00:00:5e:00:01:01", color: "#e8590c"}]
```

```play
show: "The master advertises; the backup listens"
think: 4
wait: 1
say: >-
  Why do the two routers share a virtual MAC, as well as a virtual IP address?
card: [{still: 2}]
mark: ["master, prio 200"]
```
```play
show: "The master advertises; the backup listens"
say: >-
  So that hosts' ARP caches stay correct after a failover: the new Master answers with the same MAC. h1
  never has to ARP again. Only the switch has to learn that the virtual MAC now lives on a different port.
card: [{still: 2}]
mark: ["backup, prio 100", "gw 192.168.1.1", sw1]
```

```quiz
question: "Why do the two routers share a virtual MAC as well as a virtual IP address?"
choices:
  - text: "So hosts' ARP caches stay correct after a failover: the new master answers with the same MAC"
    correct: true
    why: "h1 never has to re-ARP. Only the switch has to learn that 00:00:5e:00:01:01 now lives on a different port."
  - text: "Because each router needs a MAC to send advertisements"
    why: "Advertisements use the router's own interface. The virtual MAC is for traffic hosts send to the gateway."
  - text: "So both routers can forward the hosts' traffic at once"
    why: "Two routers answering for one MAC on one switch would make it flap. VRRP has exactly one master."
```

### State machine, election, and preemption

VRRP uses a three-state machine (RFC 9568 §6.4): **Initialize**, **Backup**, and **Master**.

```play
zoom: next
say: >-
  VRRP runs a three-state machine: Initialize, Backup and Master. A router with priority 255, the IP address
  owner, goes straight to Master, and any other starts as Backup. A Backup becomes Master when its Master
  Down timer expires. A Master steps back to Backup when it hears an advert with a higher priority. With
  equal priorities, for example after a split LAN reconnects, the router with the higher primary IP address
  stays Master. And when its interface goes down, or it shuts down, a Master sends priority 0 and returns
  to Initialize.
mark:
  - [Initialize, Backup, Master]
  - ["Priority == 255 (IP owner)", "Priority < 255"]
  - "Master_Down_Timer expires"
  - "Receive higher priority advert(or equal priority + higher IP)"
  - ~
  - "Interface down / shutdown (sends Priority 0)"
```
```mermaid
stateDiagram-v2
  [*] --> Initialize
  Initialize --> Master: Priority == 255 (IP owner)
  Initialize --> Backup: Priority < 255
  Backup --> Master: Master_Down_Timer expires
  Master --> Backup: Receive higher priority advert<br/>(or equal priority + higher IP)
  Master --> Initialize: Interface down / shutdown (sends Priority 0)
```

While in **Backup**, a router resets its `Master_Down_Timer` whenever it hears an acceptable Advertisement. That timer equals:

`Master_Down_Interval = (3 × Master_Adver_Interval) + Skew_Time`

where `Skew_Time = ((256 − Priority) × Master_Adver_Interval) / 256`. RFC 9568 §6.1 gives these formulas under its newer names, Active_Down_Interval and Active_Adver_Interval; this lesson keeps the older Master names that RFC 5798 and FRR use.

A worked example: a 100 cs (1 s) interval and the default priority `100`. `Skew_Time` is `60` cs: 600 ms in whole centiseconds, 609.375 ms exactly. So `Master_Down_Interval` is `3.6 s`. A higher-priority backup has a smaller skew, so its timer expires first and it claims Master first.

```play
zoom: next
say: >-
  While in Backup, a router resets its Master Down timer whenever it hears an acceptable Advertisement. The
  timer runs for three times the advertisement interval, plus a skew time. The skew is 256 minus the
  priority, times the interval, divided by 256. With a 1 second interval and the default priority, 100, the
  skew is 60 centiseconds, so the Master Down Interval is 3.6 seconds. A higher priority backup has a smaller
  skew, so its timer expires first, and it claims Master first.
mark:
  - [Master_Down_Interval, "(3 × Master_Adver_Interval) + Skew_Time", "3.6 s"]
  - [Master_Down_Interval, "(3 × Master_Adver_Interval) + Skew_Time"]
  - [Skew_Time, "((256 − Priority) × Master_Adver_Interval) / 256"]
  - [Master_Down_Interval, "(3 × Master_Adver_Interval) + Skew_Time", "3.6 s", Skew_Time, "((256 − Priority) × Master_Adver_Interval) / 256", "60 cs (609.375 ms exactly)"]
  - [Skew_Time, "((256 − Priority) × Master_Adver_Interval) / 256", "60 cs (609.375 ms exactly)"]
```

| Timer | Formula (RFC 9568 §6.1, with the older Master names) | Interval `100` cs, priority `100` |
|---|---|---|
| `Master_Down_Interval` | (3 × Master_Adver_Interval) + Skew_Time | `3.6 s` |
| `Skew_Time` | ((256 − Priority) × Master_Adver_Interval) / 256 | `60` cs (609.375 ms exactly) |

When a Backup becomes Master, it immediately broadcasts a **gratuitous ARP** from the virtual MAC: an ARP message nobody asked for. Ethernet switches see it and move the virtual MAC to the new router's port, without waiting for their MAC entries to age out.

- **Tie-breaking.** Sometimes two routers with equal priority both act as Master, for example after a split LAN reconnects. Then the router with the **higher primary IP address** stays Master (RFC 9568 §6.4.3). A Backup with *equal* priority never preempts a working Master.
- **Preemption** is on by default. A higher-priority router that recovers starts in Backup. It ignores the lower-priority Master's adverts, lets its `Master_Down_Timer` expire, and takes over. Turning preemption off keeps the current Master in place when a better router returns (`Preempt_Mode`, [RFC 9568 §6.1](https://www.rfc-editor.org/rfc/rfc9568.html#section-6.1)), and traffic stays on the backup path until someone intervenes.
- **The uplink blind spot.** VRRP only checks reachability on the LAN. Suppose the Master loses its upstream Wide Area Network (WAN) link. It keeps advertising on the LAN, and every host's traffic dies at it. This gap can be closed in two ways. **Interface or object tracking** lowers the VRRP priority when the uplink fails, so the backup preempts. Or the Master keeps a backup route across the LAN, through the peer router.
- **VRRP versus anycast gateways.** VRRP elects one active router per group. Two routers answering for the same MAC on a shared Ethernet switch would make the MAC flap between ports. Some data center fabrics run Ethernet Virtual Private Network (EVPN) with integrated routing and bridging. RFC 9135 describes a design where all the edge switches of a subnet use the same default gateway IP and MAC, an **anycast gateway**. EVPN, not a shared Ethernet switch, carries the state among those switches.

<details class="deeper"><summary>Going deeper: what a Backup checks, the learned interval, Accept Mode and IPv6</summary>

**Receive checks.** A router accepts an Advertisement only if it passes every test in RFC 9568 §7.1:

- the IP TTL (or IPv6 Hop Limit) is exactly 255;
- the version is 3;
- the checksum is correct;
- the VRID is configured on that interface.

The checksum covers the VRRP message only for IPv4, plus a pseudo-header for IPv6 (RFC 9568 §5.2.8). FRR adds an IPv4 pseudo-header by default, for compatibility with older implementations (`checksum-with-ipv4-pseudoheader`).

A packet that fails a check must be discarded and should be logged (RFC 9568 §7.1). So a VRID or version mismatch can show up as *two* Masters, not as an error on the wire.

**The Backup learns the Master's interval.** Each Advertisement carries the sender's `Max Adver Int`. A Backup copies it into its own `Master_Adver_Interval` and computes `Master_Down_Interval` from that, not from its own configured interval (RFC 9568 §6.4.2). So the Master alone decides how fast failover is; a Backup configured for 1 s still waits more than 30 s behind a Master advertising every 10 s.

**Accept Mode.** By default, a Master that doesn't own the virtual address *forwards* traffic sent to the virtual MAC but doesn't *accept* packets addressed to the virtual IP itself (RFC 9568 §6.1, `Accept_Mode` False). So `ping 10.1.1.1` to the gateway can fail even though forwarding through it works. Turning Accept Mode on lets the Master answer; the address owner (priority 255) always does.

**IPv6.** VRRPv3 covers IPv6 with the same state machine. Advertisements go to `ff02::12`, the virtual MAC is `00:00:5e:00:02:{VRID}`, the first virtual address must be a link-local address, and a new Master announces itself with unsolicited Neighbor Advertisements instead of gratuitous ARP.

</details>

```play
show: next
say: >-
  Here is a real failover, from a run of the VRRP lab. r1, at priority 200, is Master, and its adverts leave
  every second from the virtual MAC, while r2, at 100, hears them and stays Backup. Then r1's cable to the
  switch is pulled. r2 starts its Master Down timer: 3 times 1 second, plus 600 milliseconds of skew for
  priority 100, 3600 milliseconds. 3.615 seconds after r1's last advert, r2 sends its first advert as Master.
  0.12 milliseconds later, it broadcasts a gratuitous ARP from the virtual MAC, an ARP message nobody asked for.
  The switch moves the virtual MAC to r2's port at once, without waiting for its entry to age out. h1 never
  changed anything: its gateway is still 192.168.1.1, with the same virtual MAC. Then the cable goes back.
  Preemption is on by default, so r1 ignores r2's lower priority adverts, lets its timer expire, and takes over.
  r2 hears the higher priority, and steps down to Backup. Turning preemption off keeps r2 as Master
  when r1 returns, but then traffic stays on the backup path until someone intervenes.
card: [0, 1, 2, ~, 3, ~, ~, 4, 5, ~, ~, ~]
mark: [(none), [master, backup], none reach the LAN, "waiting 3600 ms", "master + gratuitous ARP", ~, ~, "master, 1 advert/s", master again, ~, [master again, backup], ~]
```
```show
title: Failover in about 3.6 seconds, then preemption
text: "From a run of the routing-vrrp lab after Task 2: r1 (priority 200) is master, r2 (priority 100) is backup, adverts every 1 s. r1's cable to the switch is pulled, then put back. Captured on h1."
simplifies: "Each column is a moment of the capture, not an equal stretch of time; the repeated one-a-second adverts are folded into one cell."
scene:
  type: lanes
  lanes: [{r1: "r1, prio 200"}, {r2: "r2, prio 100"}]
  slots: [{before: before the pull}, {gap: cable pulled}, {take: "+3.615 s"}, {down: while r1 is away}, {back: cable back}]
  from: "routing-vrrp run after Task 2, tcpdump on h1 eth1 and show vrrp on r1 and r2 (FRR 10.4)"
simulate:
  - caption: "r1 is master. Its adverts, prio 200, leave every second from the virtual MAC 00:00:5e:00:01:01. r2 hears them and stays backup."
    pins: {now: before}
    mark: {r1.before: {text: master, tone: ok}, r2.before: {text: backup, tone: muted}}
  - caption: "The cable is pulled. r1's last advert reaches h1, and then nothing. r2 starts its Master Down timer: 3 × 1 s plus a skew of 600 ms for priority 100, 3600 ms in show vrrp."
    pins: {now: gap}
    mark: {r1.gap: {text: none reach the LAN, tone: bad}, r2.gap: {text: "waiting 3600 ms", tone: warn}}
  - caption: "3.615 s after r1's last advert, r2 sends its first advert as master, prio 100, from the same virtual MAC. 0.12 ms later it sends a gratuitous ARP for 192.168.1.1, so the switch moves the MAC to r2's port."
    pins: {now: take}
    mark: {r2.take: {text: "master + gratuitous ARP", tone: ok}}
  - caption: "r2 adverts every second. h1 never changed anything: its gateway is still 192.168.1.1 and the same virtual MAC."
    pins: {now: down}
    mark: {r2.down: {text: "master, 1 advert/s", tone: ok}, r1.down: {text: cut off, tone: muted}}
  - caption: "The cable goes back. 0.405 s after r2's last advert, r1's prio 200 adverts are back, and r2 hears a higher priority and steps down to backup. show vrrp summary: r1 Master at 200."
    pins: {now: back}
    mark: {r1.back: {text: master again, tone: ok}, r2.back: {text: backup, tone: muted}}
```

```play
show: next
say: >-
  VRRP has a blind spot: it only checks reachability on the LAN. Suppose r1, the Master, loses its uplink to
  the core. It keeps advertising on the LAN at priority 200, so it stays Master, and every host's traffic dies
  at r1. Interface or object tracking closes this gap: when the uplink fails, it lowers r1's priority, here to
  50. r2, at 100, now preempts and becomes Master. h1's frames reach r2, and go out its healthy uplink.
card: [{still: 0}, 1, ~, 2, ~, 3]
mark: [(none), core, ["200", Master], "50", ["100", Master], core]
```
```show
title: The uplink blind spot, and tracking
text: r1 is master. Its uplink to r3 fails, but its LAN port is fine.
simplifies: Tracking lowers r1's priority by 150; real decrements are set by the operator.
stage:
  nodes:
    h1: {at: [40, 170], kind: host}
    sw1: {at: [190, 170], kind: switch}
    r1: {at: [340, 20]}
    r2: {at: [340, 320]}
    r3: {at: [490, 170], label: core}
  links: [h1-sw1, sw1-r1, sw1-r2, r1-r3, r2-r3]
tables:
  VRRP state:
    columns: [router, priority, state]
    rows: [[r1, "200", Master], [r2, "100", Backup]]
simulate:
  - caption: The r1–r3 link fails. r1 keeps advertising on the LAN at priority 200, so it stays master, and h1's traffic dies at r1.
    links: {r1:r3: down}
    send:
      - {path: [r1, sw1, r2], label: "advert prio 200", color: "#1c7ed6"}
      - {path: [h1, sw1, r1], label: data, color: "#c92a2a", drop: "no route onward"}
  - caption: With tracking on the uplink, r1 lowers its own priority to 50. r2 (100) now preempts and becomes master.
    tables: {VRRP state: {set: [[r1, "50", Backup], [r2, "100", Master]]}}
    send: [{path: [r2, sw1, r1], label: "advert prio 100", color: "#2b8a3e"}]
  - caption: h1's frames reach r2 and go out its healthy uplink.
    send: [{path: [h1, sw1, r2, r3], label: data, color: "#e8590c"}]
```

```play
zoom: next
say: >-
  VRRP elects one active router per group. Two routers answering for the same MAC on a shared Ethernet switch
  would make that MAC flap between ports. Modern data center fabrics run EVPN, Ethernet Virtual Private Network,
  instead. There, every leaf switch owns the exact same virtual IP and MAC: an anycast gateway.
mark:
  - ["Who answers for the virtual IP and MAC", "the Master, one per group"]
  - ["Where it runs", "routers on a shared Ethernet switch"]
  - ["Where it runs", "data center fabrics running EVPN (RFC 9135)"]
  - ["Who answers for the virtual IP and MAC", "every leaf switch, all with the same IP and MAC"]
```

| | VRRP | EVPN anycast gateway |
|---|---|---|
| Who answers for the virtual IP and MAC | the Master, one per group | every leaf switch, all with the same IP and MAC |
| Where it runs | routers on a shared Ethernet switch | data center fabrics running EVPN (RFC 9135) |

```quiz
question: "r1 (priority 200) and r2 (priority 100) both have preemption on. r1 reboots and comes back. What happens?"
choices:
  - text: "r1 returns as Backup, ignores r2's lower-priority adverts, and takes master back when its timer expires"
    correct: true
    why: "Preemption lets the higher-priority router reclaim the role. Turning it off would leave traffic on r2 until someone intervenes."
  - text: "r2 stays master for ever, because an established master is never replaced"
    why: "That's true only with preemption off, or with equal priorities."
  - text: "Both become master until an operator resets one"
    why: "r2 hears r1's higher-priority adverts and steps back. Two masters only happen when they can't hear each other."
```

```quiz
question: "r1 is master and its uplink fails, but its LAN port stays up. Without tracking, what do hosts see?"
choices:
  - text: "Their off-subnet traffic is black-holed, because r1 still advertises at full priority and stays master"
    correct: true
    why: "VRRP only watches the LAN. Tracking, or a backup route via r2, closes the gap."
  - text: "r2 takes over within 3.6 seconds"
    why: "r2 still hears r1's adverts every second, so its timer never expires."
  - text: "Hosts switch their gateway to r2's real address"
    why: "Hosts know only the virtual IP and never pick another gateway on their own."
```

<details class="deeper"><summary>Going deeper: VRRP's Cisco cousins</summary>

Cisco built its own first-hop redundancy protocol before VRRP existed. The **Hot Standby Router Protocol** (described, not standardized, in RFC 2281) works like VRRP with different numbers: hellos over User Datagram Protocol (UDP) port 1985 to `224.0.0.2` (version 1), a hello every 3 s and a hold time of 10 s, a virtual MAC `00:00:0c:07:ac:{group}`, default priority 100, and **preemption off by default**, the opposite of VRRP.

The **Gateway Load Balancing Protocol**, also Cisco's, goes a step further: one router, the active virtual gateway, answers ARP for the virtual IP and assigns a different virtual MAC to each group member, so every member can forward some of the LAN's traffic ([Cisco: GLBP](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp_fhrp/configuration/xe-16/fhp-xe-16-book/fhp-glbp.html)). VRRP can only share load by running several groups with different masters and pointing half the hosts at each virtual IP.

All three exchange hellos on the LAN, so none of them watches the uplink by itself; an upstream failure needs tracking.

</details>

## Choosing between protocols: administrative distance and preference

A router often learns the exact same prefix, the same network and mask, from several sources. For example: Open Shortest Path First (OSPF), the Border Gateway Protocol (BGP), and a static route. OSPF's metric is a link cost. BGP's is the length of the Autonomous System (AS) path, the list of autonomous systems a route crossed. The two can't be compared, like dollars against miles.

So the router ranks whole sources instead. Cisco and FRRouting (FRR) call the rank **Administrative Distance (AD)**. Nokia SR Linux and Juniper Junos call it **route preference**. The lowest number wins. RFC 1812 §5.2.4.4 suggests this "administrative preference", from 0 (best) to 255 (never use), but leaves the values to each vendor.

```play
zoom: next
say: >-
  A router often learns the exact same prefix, the same network and mask, from several sources: OSPF, BGP,
  and a static route. OSPF's metric is a link cost, and BGP's is the length of the AS path, the list of
  autonomous systems a route crossed. The two can't be compared, like dollars against miles. So the router
  ranks whole sources instead. Cisco and FRR call the rank administrative distance, AD, and Nokia SR Linux and
  Juniper Junos call it route preference. RFC 1812 suggests this ranking, from 0, the best, to 255, never use,
  but leaves the values to each vendor. The lowest number wins: connected routes get 0 everywhere, and static
  routes get 1 on FRR, or 5 on SR Linux. Now look closely at eBGP against OSPF. FRR trusts eBGP, at 20, over
  OSPF, at 110. SR Linux trusts OSPF, at 10, over eBGP, at 170.
mark:
  - [Static, External BGP (eBGP), OSPF internal]
  - [OSPF internal, External BGP (eBGP)]
  - ~
  - [Connected / local, Static, External BGP (eBGP), OSPF internal, OSPF external, "Intermediate System to Intermediate System (IS-IS) (Level 1 / Level 2)", Internal BGP (iBGP)]
  - [FRR / Cisco AD, SR Linux / Junos preference]
  - (none)
  - [Connected / local, "0", Static, "1", "5"]
  - [External BGP (eBGP), OSPF internal]
  - [External BGP (eBGP), "20", OSPF internal, "110"]
  - [OSPF internal, "10", External BGP (eBGP), "170"]
```

| Route source | FRR / Cisco AD | SR Linux / Junos preference |
|---|---|---|
| Connected / local | 0 | 0 |
| Static | 1 | 5 |
| External BGP (eBGP) | 20 | 170 |
| OSPF internal | 110 | 10 |
| OSPF external | 110 | 150 |
| Intermediate System to Intermediate System (IS-IS) (Level 1 / Level 2) | 115 | 15 / 18 |
| Internal BGP (iBGP) | 200 | 170 |

Look closely at **eBGP versus OSPF**. FRR trusts eBGP (`20`) over OSPF (`110`). SR Linux trusts OSPF (`10`) over eBGP (`170`).

Picture a mixed network with one SR Linux edge and one FRR edge, both learning the same prefixes from OSPF and eBGP. Traffic leaves via OSPF in one direction and returns via eBGP in the other: an **asymmetric path**. Asymmetric paths make troubleshooting harder. They can also upset stateful firewalls, which then see only half of each connection. The fix is to set AD or preference consistently across the vendors.

```play
show: next
say: >-
  Picture a mixed network, with one SR Linux edge and one FRR edge, both learning the same prefixes from OSPF
  and eBGP. In this run of the route selection lab, r4, on FRR, also gets a static route for a moment, so it
  holds three routes for one prefix: static at 1, eBGP at 20 and OSPF at 110, and the static is used. When the
  static route is removed, eBGP, at 20, beats OSPF, at 110, so r4 sends via r3. On SR Linux the ranks are the
  other way round: r1 gives OSPF 10 and eBGP 170, so OSPF wins. So traffic leaves via OSPF in one direction, and
  returns via eBGP in the other: an asymmetric path. Asymmetric paths make troubleshooting harder, and they can
  upset stateful firewalls, which then see only half of each connection. The fix is to set distance or
  preference consistently across the vendors.
card: [{still: 0}, 1, 2, 3, ~, ~, ~]
mark:
  - [eBGP, OSPF, OSPF (ospfv2)]
  - [static, "1", "yes (best, *)", "20", "110"]
  - ["20", "110"]
  - [OSPF (ospfv2), "10", "yes (Active)", "170", "no (Valid, not Used)"]
  - ["yes (best, *)", "yes (Active)"]
  - ~
  - (none)
```
```show
title: One prefix, three sources, one winner
text: "From a run of the routing-route-selection lab: r4 (FRR) learns 192.168.1.0/24 from OSPF and eBGP, and a static route is added for a moment. r1 (SR Linux) ranks the same two protocols for its own office's prefix."
simplifies: One prefix on each router, three fields of each route; timestamps and the other routes are left out.
scene:
  type: table
  from: "routing-route-selection run, r4 show ip route (FRR 10.4) and r1 route-table (SR Linux 25.10.1)"
tables:
  "r4 (FRR): 192.168.1.0/24":
    columns: [source, rank (distance), in use]
    rows:
      - [static, "1", "yes (best, *)"]
      - [eBGP, "20", "no"]
      - [OSPF, "110", "no"]
  "r1 (SR Linux): 192.168.2.0/24":
    columns: [source, rank (Pref), in use]
    rows:
      - [OSPF (ospfv2), "10", "yes (Active)"]
      - [eBGP, "170", "no (Valid, not Used)"]
simulate:
  - caption: "With the static route added, r4 holds three routes for one prefix. FRR ranks static 1, eBGP 20 and OSPF 110, lowest first, so the static is used."
    mark: {"r4 (FRR): 192.168.1.0/24": {static: ok, eBGP: muted, OSPF: muted}}
  - caption: "The static route is removed. Now eBGP (20) beats OSPF (110) on FRR, and r4 sends via 10.0.4.0, r3."
    tables: {"r4 (FRR): 192.168.1.0/24": {del: [static], set: [[eBGP, "20", "yes (best, *)"]]}}
    mark: {"r4 (FRR): 192.168.1.0/24": {eBGP: ok, OSPF: muted}}
  - caption: "On SR Linux the ranks are the other way round. r1 gives OSPF 10 and eBGP 170, so OSPF wins. Same two protocols, opposite choice: the two offices' traffic goes out one way and back the other."
    mark: {"r1 (SR Linux): 192.168.2.0/24": {OSPF (ospfv2): ok, eBGP: muted}}
```

```quiz
question: "Why can't a router simply compare OSPF cost 20 against BGP's AS-path length 3?"
choices:
  - text: "The numbers measure different things, so the router ranks whole sources by administrative distance instead"
    correct: true
    why: "Metrics are only compared within one protocol. Between protocols, the lowest AD or preference wins outright."
  - text: "It can; the lowest metric wins whatever the protocol"
    why: "There is no common unit between link cost and AS-path length, so the comparison would mean nothing."
  - text: "It always prefers the protocol that learned the route first"
    why: "Arrival order doesn't decide. A better-AD source replaces an installed route at once."
```

```quiz
question: "A temporary static route for a prefix is left behind after maintenance. OSPF also knows the prefix. Which does the router use?"
choices:
  - text: "The static route, because its distance (1 on FRR, 5 on SR Linux) beats OSPF's"
    correct: true
    why: "That's why forgotten static routes silently override the routing protocol and cause odd paths."
  - text: "OSPF, because dynamic routes are always preferred"
    why: "By default, static routes have a lower distance than every interior routing protocol."
  - text: "Both, load-balanced"
    why: "Equal-cost multipath only spreads across routes from the same source with the same metric."
```

The mismatch above is allowed, and RFC 1812 warned about it. RFC 1812, "Requirements for IP Version 4 Routers", offers administrative preference as only "one suggested mechanism". It then warns that the policy "can easily be misused to create routing loops", because no protocol checks that one router's preferences agree with its neighbors' ([RFC 1812 §5.2.4.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4.4)). The redistribution sections below build a loop and then break it.

### Distance only settles ties between identical prefixes

Administrative distance compares routes for the *same* prefix, the same network and the same mask.
It never compares a `/8` with a `/16`. The two questions happen at different times:

1. **When routes are learned**, the routing table keeps, for each prefix, the route from the source
   with the lowest distance (and, within one protocol, the lowest metric; equal ones may share the traffic as
   equal-cost multipath, ECMP). The winners go into the forwarding table.
2. **When a packet arrives**, the router looks up its destination address and picks the **longest
   matching prefix** in the forwarding table (RFC 1812 §5.2.4.3, "Longest Match"). Distance plays no
   part at this point.

So a static route for `10.0.0.0/8` (distance 1 on FRR) and an OSPF route for `10.1.0.0/16` (distance
110) both stay in the table: they are different prefixes and never compete. A packet for
`10.1.2.3` matches both and follows the OSPF `/16`, because it is longer. A packet for `10.9.9.9`
matches only the `/8` and follows the static route.

```play
show: next
say: >-
  Administrative distance only compares routes for the same prefix: the same network and the same mask. It
  never compares a slash 8 with a slash 16. When routes are learned, the routing table keeps, for each prefix,
  the route from the source with the lowest distance, and the winners go into the forwarding table. Here r1
  has a static route for 10.0.0.0/8 toward r2, at distance 1, and an OSPF route for 10.1.0.0/16 toward r3, at
  110. Both stay in the table: they are different prefixes, and never compete. When a packet arrives, the
  router picks the longest matching prefix in the forwarding table, and distance plays no part.
card: [{still: 0}, ~, ~, ~, 1, ~]
mark:
  - (none)
  - [10.0.0.0/8, 10.1.0.0/16]
  - [static, OSPF]
  - [10.0.0.0/8, 10.1.0.0/16, static /8 via r2, OSPF /16 via r3]
  - [10.0.0.0/8, 10.1.0.0/16]
  - [10.0.0.0/8, 10.1.0.0/16]
```
```show
title: Longest match first, distance never asked
text: r1 has a static 10.0.0.0/8 towards r2 and an OSPF 10.1.0.0/16 towards r3. Two packets arrive.
simplifies: Two routes and two packets; FRR distances. The OSPF adjacency itself is not shown.
stage:
  nodes:
    pc: {at: [40, 170], kind: host, label: sender}
    r1: {at: [240, 170]}
    r2: {at: [440, 20], label: "static /8 via r2"}
    r3: {at: [440, 320], label: "OSPF /16 via r3"}
  links: [pc-r1, r1-r2, r1-r3]
tables:
  "r1: forwarding table":
    columns: [prefix, source, distance, next hop]
    rows:
      - [10.0.0.0/8, static, 1, r2]
      - [10.1.0.0/16, OSPF, 110, r3]
simulate:
  - caption: "Both routes are installed: they are different prefixes, so distance never compared them."
  - caption: "A packet for 10.1.2.3 matches both. The /16 is longer, so it goes to r3, though the static route has the lower distance."
    send: [{path: [pc, r1, r3], label: "dst 10.1.2.3", color: "#e8590c"}]
  - caption: "A packet for 10.9.9.9 matches only the /8, so it goes to r2."
    send: [{path: [pc, r1, r2], label: "dst 10.9.9.9", color: "#e8590c"}]
```

```play
show: "Longest match first, distance never asked"
think: 4
wait: 1
say: >-
  So a packet for 10.1.2.3 matches both routes. Which one does it follow?
card: [{still: 1}, ~]
mark: [[10.0.0.0/8, 10.1.0.0/16], ~]
```
```play
show: "Longest match first, distance never asked"
say: >-
  The slash 16, because it is longer: it goes to r3, though the static route has the lower distance. A packet
  for 10.9.9.9 matches only the slash 8, so it follows the static route to r2.
card: [2, 3]
mark: [[10.1.0.0/16, OSPF /16 via r3], [10.0.0.0/8, static /8 via r2]]
```

<details class="deeper"><summary>Going deeper: why the vendors chose these numbers</summary>

The default values differ by vendor, and the vendors' documentation lists them without a stated reason.

- **Connected is 0** on every vendor in the table.
- **Static** is below every dynamic protocol in the table, so a forgotten static route overrides the protocol.
- **Cisco and FRR: eBGP 20, iBGP 200.** eBGP ranks above the Interior Gateway Protocols (IGPs) such as OSPF (110), and iBGP ranks below them ([Cisco](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/15986-admin-distance.html), [FRR](https://docs.frrouting.org/en/stable-10.4/zebra.html)).
- **SR Linux and Junos: one BGP preference, 170, below the IGPs.** Internal and external OSPF are split (10 and 150), and IS-IS likewise (15 or 18 internal, 160 or 165 external), so a route redistributed into an IGP loses to any internal IGP route; BGP, at 170, ranks below all of them ([Nokia](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html)).

In a mixed network, these differing defaults produce the eBGP-versus-OSPF disagreement in the table above.

**Who wrote the suggestion down.** RFC 1812 was edited by F. Baker of Cisco Systems in June 1995.

</details>

## Route redistribution: copying routes across boundaries

Two networks may run different Interior Gateway Protocols (IGPs), the routing protocols used inside one organization. For example, one office runs OSPF and an acquired office runs IS-IS. A border router running both protocols can copy routes from one into the other. That is **redistribution**.

```play
zoom: next
say: >-
  Two networks may run different interior gateway protocols, the routing protocols used inside one
  organization. For example, one office runs OSPF, and an acquired office runs IS-IS. A border router running
  both protocols can copy routes from one into the other, and that is redistribution.
mark: [[OSPF office, IS-IS office (acquired)], ~, [border router (runs both), redistribution]]
```

```mermaid
flowchart LR
  O["OSPF office"] <-->|"redistribution"| B["border router (runs both)"]
  B <-->|"redistribution"| I["IS-IS office (acquired)"]
```

Redistribution obeys two strict rules:

1. **Only routes currently selected (active) in the router's Routing Information Base (RIB) are redistributed** ([Cisco: Redistributing Routing Protocols](https://www.cisco.com/c/en/us/support/docs/ip/enhanced-interior-gateway-routing-protocol-eigrp/8606-redist.html)). Say a border router knows a prefix via both IS-IS and OSPF, and OSPF won in its RIB. Then `redistribute isis` will *not* export that prefix into OSPF.
2. **The original metrics don't translate.** The border router assigns a new **seed metric**. In OSPF, the border acts as an Autonomous System Boundary Router (ASBR). It originates a **Type 5 AS-External Link-State Advertisement (LSA)** (RFC 2328 §A.4.5). Cisco OSPF uses metric 20 when none is given (same Cisco page), and FRR's source sets a default of metric `20` and **External Type 2 (E2)** ([FRR ospf_lsa.h](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_lsa.h)). E2 keeps the external cost the same everywhere in the OSPF domain. **E1** instead adds the internal OSPF path cost to reach the ASBR.

```play
zoom: next
say: >-
  Redistribution obeys two strict rules. First, only routes currently selected, active, in the router's
  routing table, its RIB, are redistributed. Say a border router knows a prefix via both IS-IS and OSPF, and
  OSPF won in its RIB: then redistribute IS-IS will not export that prefix into OSPF. Second, the original
  metrics don't translate, so the border router assigns a new seed metric. In OSPF, the border acts as an
  Autonomous System Boundary Router, an ASBR, and originates a Type 5 AS-External LSA. The default is metric
  20, External Type 2, E2. E2 keeps the external cost the same everywhere in the OSPF domain. E1 instead adds
  the internal OSPF path cost to reach the ASBR.
mark:
  - (none)
  - [1. Only active routes are redistributed, "OSPF won the prefix in the RIB, so redistribute isis does not export it"]
  - [1. Only active routes are redistributed, "OSPF won the prefix in the RIB, so redistribute isis does not export it"]
  - [2. Metrics don't translate, the border sets a new seed metric]
  - [Into OSPF, the border is an ASBR and originates a Type 5 AS-External LSA]
  - [Default, "metric 20, External Type 2 (E2)"]
  - [E2, the external cost stays the same everywhere in the OSPF domain]
  - [E1, adds the internal OSPF path cost to reach the ASBR]
```

| Rule | In practice |
|---|---|
| 1. Only active routes are redistributed | OSPF won the prefix in the RIB, so `redistribute isis` does not export it |
| 2. Metrics don't translate | the border sets a new seed metric |
| Into OSPF | the border is an ASBR and originates a Type 5 AS-External LSA |
| Default | metric `20`, External Type 2 (E2) |
| E2 | the external cost stays the same everywhere in the OSPF domain |
| E1 | adds the internal OSPF path cost to reach the ASBR |

<details class="deeper"><summary>Going deeper: what a Type 5 LSA carries, and how OSPF compares external routes</summary>

A redistributed route enters OSPF as an **AS-External LSA** (type 5, RFC 2328 §A.4.5). After the 20-byte LSA header (age, options, type, Link State ID set to the prefix, the advertising ASBR's router ID, sequence number, checksum, length) it carries:

| Field | Size | Example for `192.168.2.0/24` from `r2` |
|---|---|---|
| Network Mask | 32 bits | `255.255.255.0` |
| E bit | 1 bit | `1` for E2 (metric is not added to internal cost), `0` for E1 |
| Metric | 24 bits | `20`, the seed metric |
| Forwarding Address | 32 bits | `0.0.0.0` means "send to the ASBR"; a real address lets traffic skip the ASBR |
| External Route Tag | 32 bits | `0`, or the tag a route map set; OSPF itself never reads it |

OSPF chooses among routes for the same prefix in a fixed order (RFC 2328 §16.4):

1. Any intra-area or inter-area route beats any external one.
2. **E1 beats E2**, whatever the metrics.
3. Between E1 routes, the lower total cost wins.
4. Between E2 routes, the lower external metric wins, and the cost to reach the ASBR breaks ties.

A router never installs a route from its own Type 5 LSA.

Each redistributing border becomes an ASBR, and other areas learn how to reach it through Type 4 ASBR-summary LSAs. That's why `show ip ospf database` on a router far from the border lists both the external LSA and the ASBR summary.

</details>

### How two-point mutual redistribution creates a loop

With a single border router, redistribution is simple. Add a second border router for redundancy, and AD and redistribution interact in a subtle way. The result is **suboptimal routing**, and then **persistent routing loops**:

1. Border 1 (`r2`) redistributes east prefix `192.168.2.0/24` from IS-IS into OSPF as a Type 5 external route.
2. Border 2 (`r3`) now hears `192.168.2.0/24` from *two* sources: directly from IS-IS (FRR AD `115`) and indirectly from `r2` via OSPF external (FRR AD `110`).
3. `110 < 115`, so `r3` prefers the OSPF copy. Traffic from `r3` to the east detours back through the OSPF domain: suboptimal routing.
4. Worse, `r3`'s active route is now OSPF. So `r3`'s `redistribute ospf` into IS-IS feeds `192.168.2.0/24` **back into IS-IS**.
5. Now the real `192.168.2.0/24` link fails. `r2` still learns the prefix from `r3`'s IS-IS echo, so `r2` keeps advertising it into OSPF. And `r3` keeps advertising it back into IS-IS. The dead route survives forever, and packets loop `r1 → r2 → r4 → r3 → r1` until their TTL expires.

```play
show: next
say: >-
  With one border router, redistribution is simple. But add a second border for redundancy, and distance and
  redistribution interact in a subtle way. Here r1 is in OSPF, r4 is in IS-IS with the east prefix
  192.168.2.0/24 behind it, and r2 and r3 both redistribute in both directions. First, border 1, r2,
  redistributes the east prefix from IS-IS into OSPF, as a Type 5 external route, metric 20, E2. Now r3's
  traffic to the east detours back through r1 and r2: suboptimal routing. Why? Border 2, r3, now holds two
  routes: its native IS-IS route at 115, and r2's OSPF copy at 110. 110 is lower than 115, so r3 prefers the
  OSPF copy.
  Worse, r3's active route is now OSPF, and only active routes get redistributed, so r3 feeds the prefix back
  into IS-IS. Now the real east LAN fails. r2 still learns the prefix from r3's IS-IS echo, so it keeps
  advertising it into OSPF, and r3 keeps advertising it back into IS-IS. The dead route survives forever, and
  packets loop from r1 to r2, to r4, to r3 and back to r1, until their TTL expires.
card: [{still: 0}, ~, ~, 1, 2, ~, ~, ~, 3, {still: 4}, 4, ~]
mark:
  - (none)
  - [border 1, border 2]
  - [OSPF, IS-IS, 192.168.2.0/24]
  - border 1
  - [OSPF, border 1]
  - (none)
  - [IS-IS, "115", "no", OSPF external, "110", "yes"]
  - [OSPF external, "110", "yes"]
  - border 2
  - 192.168.2.0/24
  - [border 1, border 2]
  - [r1, r2, r4, r3]
```
```show
title: Two borders echo a prefix back into IS-IS
text: r1 is in OSPF, r4 is in IS-IS with 192.168.2.0/24 behind it; r2 and r3 both redistribute in both directions.
simplifies: Four routers; LSAs and IS-IS updates drawn as single messages; FRR distances.
stage:
  nodes:
    r1: {at: [40, 170], label: OSPF}
    r2: {at: [240, 20], label: border 1}
    r3: {at: [240, 320], label: border 2}
    r4: {at: [440, 170], label: IS-IS}
    lan: {at: [440, 330], kind: host, label: "192.168.2.0/24"}
  links: [r1-r2, r1-r3, r2-r4, r3-r4, r4-lan]
tables:
  "r3: routes to 192.168.2.0/24":
    columns: [source, AD, active]
    rows: [[IS-IS, "115", "yes"]]
simulate:
  - caption: r2 redistributes the IS-IS route into OSPF as a Type 5 external LSA, metric 20, E2.
    send: [{path: [r2, r1, r3], label: "Type 5 LSA", color: "#1c7ed6", pdu: {proto: OSPF Type 5 AS-External LSA, Link State ID: "192.168.2.0", Adv Router: r2, Metric: 20 (E2), Route Tag: "0"}, tag: [Link State ID, Metric]}]
  - caption: r3 now has an OSPF copy at AD 110, which beats its native IS-IS route at 115. r3's traffic for the east now detours through r1 and r2.
    tables: {"r3: routes to 192.168.2.0/24": {set: [[IS-IS, "115", "no"], [OSPF external, "110", "yes"]]}}
    send: [{path: [r3, r1, r2, r4], label: data, color: "#e8590c"}]
  - caption: Only active routes get redistributed, and r3's active route is now OSPF. So r3 feeds the prefix back into IS-IS.
    send: [{path: [r3, r4, r2], label: "IS-IS echo", color: "#c92a2a"}]
  - caption: The real LAN fails. r2 still hears the prefix in IS-IS (r3's echo) and keeps advertising it into OSPF, which keeps r3's copy alive. Packets loop until their TTL runs out.
    links: {r4:lan: down}
    send: [{path: [r1, r2, r4, r3, r1], label: "loops", color: "#c92a2a", drop: "TTL expired"}]
```

```play
zoom: next
say: >-
  So the circle runs like this. The east prefix starts in IS-IS, and r2 redistributes it into OSPF, at
  distance 110. r3 prefers that OSPF copy over IS-IS, at 115, and redistributes it back into IS-IS. When the
  real east link fails, the echo keeps itself alive.
mark:
  - "East prefix in IS-IS"
  - ["East prefix in IS-IS", "r2 redistributes IS-IS → OSPF (AD 110)"]
  - ["r3 prefers OSPF (110) over IS-IS (115)", "r3 redistributes OSPF → IS-IS"]
  - "Real east link fails: echo keeps itself alive"
```

```mermaid
flowchart LR
  A["East prefix in IS-IS"] --> B["r2 redistributes IS-IS → OSPF (AD 110)"]
  B --> C["r3 prefers OSPF (110) over IS-IS (115)"]
  C --> D["r3 redistributes OSPF → IS-IS"]
  D -->|"Real east link fails: echo keeps itself alive"| B
```

```quiz
question: "In the example, why does r3 prefer the copy of the east prefix that came the long way round?"
choices:
  - text: "On FRR, OSPF (AD 110) beats IS-IS (AD 115), even for an external route redistributed by r2"
    correct: true
    why: "Administrative distance ignores how far away the route originated. Raising OSPF's external distance fixes this."
  - text: "Because the OSPF metric 20 is lower than r3's IS-IS metric"
    why: "Metrics from different protocols are never compared. The decision is by distance."
  - text: "Because r2's route is newer"
    why: "Age plays no part. The OSPF copy wins on distance as soon as it arrives."
```

### Stopping loops: route tags and external AD

Operators defend two-point redistribution with two complementary mechanisms:

- **Route tags (RFC 2328 §A.4.5).** Every OSPF Type 5 LSA carries a 32-bit **External Route Tag** field, and IS-IS carries administrative tags too (RFC 5130). A **route map** is a list of match-and-set rules applied to routes. With one, both borders stamp `tag 100` on every route they redistribute from IS-IS into OSPF. Going the other way, from OSPF back into IS-IS, they deny `tag 100`. That breaks the circle, whatever the AD says.
- **Raising the OSPF external AD.** Set the OSPF external distance above IS-IS's, for example `200` on FRR. That matches how SR Linux and Junos already separate internal and external OSPF preference. Now every border prefers its native IS-IS routes over redistributed OSPF copies, and the detours disappear.

```play
show: next
say: >-
  Operators defend two-point redistribution with two complementary mechanisms. The first is route tags: every
  OSPF Type 5 LSA carries a 32-bit External Route Tag field, and IS-IS carries administrative tags too. With a
  route map, a list of match-and-set rules, both borders stamp tag 100 on every route they redistribute from
  IS-IS into OSPF. Here r2's Type 5 LSA for the east prefix carries tag 100. Going the other way, from OSPF
  back into IS-IS, the borders deny tag 100. So r3 never feeds the prefix back into IS-IS, and when the LAN
  fails, nothing keeps the dead route alive, whatever the distances say.
card: [{still: 0}, ~, 1, ~, 2, ~]
mark: [(none), ~, [border 1, border 2], border 1, border 2, 192.168.2.0/24]
```
```show
title: A route tag breaks the echo
text: Both borders stamp tag 100 on routes they redistribute from IS-IS into OSPF, and refuse tag 100 going the other way.
simplifies: Same four routers; only the tag decision is shown.
stage:
  nodes:
    r1: {at: [40, 170], label: OSPF}
    r2: {at: [240, 20], label: border 1}
    r3: {at: [240, 320], label: border 2}
    r4: {at: [440, 170], label: IS-IS}
    lan: {at: [440, 330], kind: host, label: "192.168.2.0/24"}
  links: [r1-r2, r1-r3, r2-r4, r3-r4, r4-lan]
simulate:
  - caption: r2's Type 5 LSA for 192.168.2.0/24 now carries External Route Tag 100.
    send: [{path: [r2, r1, r3], label: "LSA tag 100", color: "#1c7ed6", pdu: {proto: OSPF Type 5 AS-External LSA, Link State ID: "192.168.2.0", Adv Router: r2, Metric: 20 (E2), Route Tag: "100"}, new: [Route Tag], tag: [Link State ID, Route Tag]}]
  - caption: r3's OSPF-to-IS-IS route map denies tag 100, so the prefix is never fed back into IS-IS. When the LAN fails, nothing keeps the dead route alive.
    send: [{from: r3, to: r4, label: "tag 100", color: "#c92a2a", drop: "route map: deny tag 100"}]
```

```play
zoom: next
say: >-
  The second mechanism is raising the OSPF external distance above IS-IS's, for example to 200 on FRR. Now r3
  prefers its native IS-IS route, at 115, over the redistributed OSPF copy, at 200, and the detour disappears.
  The tag breaks the circle, and the distance removes the detour, so the two are used together.
mark: [["OSPF external (r2's copy)", "110: active", "200"], ["IS-IS (native)", "115", "115: active", "OSPF external (r2's copy)", "110: active", "200"], (none)]
```

| r3's routes to `192.168.2.0/24` | FRR default AD | After raising OSPF external AD |
|---|---|---|
| IS-IS (native) | `115` | `115`: active |
| OSPF external (r2's copy) | `110`: active | `200` |

```quiz
question: "Which fix stops the redistribution loop even if r3 still prefers the OSPF copy?"
choices:
  - text: "Tagging routes on the way into OSPF and denying that tag on the way back into IS-IS"
    correct: true
    why: "The tag breaks the circle whatever the distances say. Raising OSPF external distance fixes the detour too, so the two are used together."
  - text: "Raising the seed metric to 1000"
    why: "Metrics don't affect which source r3 prefers, and the echoed route would still be redistributed."
  - text: "Changing the LSA from E2 to E1"
    why: "E1 only changes how the cost is counted inside OSPF; the echo still happens."
```

The tag field was built for notes like this. RFC 2328 says the External Route Tag "is not used by the OSPF protocol itself"; it exists so boundary routers can pass information to each other, and "the precise nature of such information is outside the scope of this specification" ([RFC 2328 §A.4.5](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A.4.5)). A loop-prevention tag is a simpler message between borders: "this route was redistributed here".

<details class="deeper"><summary>Going deeper: the OSPF tag field's early use</summary>

RFC 2328 was written by J. Moy in April 1998. An early use of the tag came in RFC 1745, from December 1994, by K. Varadhan, S. Hares and Y. Rekhter. It packed BGP path information into the tag, so that a border could rebuild BGP's origin and path attributes when it handed OSPF routes back to BGP ([RFC 1745 §4](https://www.rfc-editor.org/rfc/rfc1745.html#section-4)).

</details>

## What goes wrong and how you'd see it

- **VRRP split-brain (two Masters).** Both routers report `Master`, and the switch logs the virtual MAC flapping between two ports. Causes include a blocked or filtered LAN link, a mismatched VRID, or a mismatched VRRP version (v2 vs v3).
- **A forgotten static route.** A temporary static route (AD `1`, preference `5`) is left behind after maintenance. It silently overrides OSPF (`110`, `10`), and traffic takes an unexpected hop or an asymmetric path.
- **VRRP security exposure.** VRRPv3 has no authentication, because the earlier authentication types were found not to provide enough security, and even protected messages would not stop a hostile node from acting as an Active Router (RFC 9568 §9). So a rogue host on the LAN (VRRP runs directly over IP, protocol number `112`) can send priority `254` adverts for VRID `1` and may take over as Master.

```play
show: next
say: >-
  The first fault is VRRP split brain: two Masters. Here the link between the switch and r2 is filtered, so r2
  hears no adverts, its timer expires, and it declares itself Master as well. A mismatched VRID, or a
  mismatched VRRP version, 2 against 3, has the same effect, because each router drops the other's adverts.
  Both routers now send frames
  from the virtual MAC, so the switch logs that MAC flapping between two ports, and h1's traffic flips between
  routers. And both routers report Master.
card: [{still: 0}, 1, ~, 2, ~]
mark: [[r1, r2], r2, [r1, r2], ["00:00:5e:00:01:01", "port toward r2 (flapping)", r1, r2], [r1, r2]]
```
```show
title: Split brain - two masters
text: The link between sw1 and r2 is filtered, so r1 and r2 can't hear each other's adverts.
simplifies: Filtering drawn as a blocked link; MAC table shown for the virtual MAC only.
stage:
  nodes:
    h1: {at: [40, 170], kind: host}
    sw1: {at: [190, 170], kind: switch}
    r1: {at: [340, 20]}
    r2: {at: [340, 320]}
    r3: {at: [490, 170], label: core}
  links: [h1-sw1, sw1-r1, sw1-r2, r1-r3, r2-r3]
tables:
  "sw1: MAC table":
    columns: [mac, port]
    rows: [["00:00:5e:00:01:01", "port toward r1"]]
simulate:
  - caption: r2 hears no adverts, so its timer expires and it declares itself master as well.
    send: [{from: r1, to: sw1, label: "advert", color: "#1c7ed6"}, {from: sw1, to: r2, label: "advert", color: "#1c7ed6", drop: "filtered"}]
  - caption: Both send frames sourced from 00:00:5e:00:01:01. The switch moves the MAC back and forth, and h1's traffic flips between routers.
    send: [{from: r2, to: sw1, label: "src 00:00:5e:00:01:01", color: "#c92a2a"}]
    tables: {"sw1: MAC table": {set: [["00:00:5e:00:01:01", "port toward r2 (flapping)"]]}}
```

```play
show: "One prefix, three sources, one winner"
say: >-
  The second fault is a forgotten static route: a temporary static, at distance 1 on FRR, left behind after
  maintenance. It silently overrides OSPF, at 110, so traffic takes an unexpected hop, or an asymmetric path.
card: [{still: 1}]
mark: [[static, "1", "yes (best, *)"], [static, "1", "yes (best, *)", OSPF, "110"]]
```

```play
zoom: next
say: >-
  The third is a security exposure: VRRP version 3 has no authentication. So any rogue host on the LAN can send
  priority 254 adverts for VRID 1, and hijack the gateway. Switch ports can filter IP protocol 112 where hosts
  are untrusted.
mark:
  - [No authentication, "VRRPv3 has none (RFC 9568 §9)"]
  - [Risk, a rogue host on the LAN sends priority 254 adverts for VRID 1 and hijacks the gateway]
  - [Defense, switch ports filter IP protocol 112]
```

| VRRP security exposure | Detail |
|---|---|
| No authentication | VRRPv3 has none (RFC 9568 §9) |
| Risk | a rogue host on the LAN sends priority `254` adverts for VRID `1` and hijacks the gateway |
| Defense | switch ports filter IP protocol `112` |
| | RFC 9568 §9 says this can be considered where hosts on the LAN are untrusted |

```quiz
question: "Both VRRP routers report Master and the switch logs the virtual MAC moving between two ports. What's the most likely cause?"
choices:
  - text: "The routers can't hear each other's advertisements: a filtered link, mismatched VRID or mismatched VRRP version"
    correct: true
    why: "Each backup only becomes master because its timer expired, which means adverts aren't getting through."
  - text: "Both have priority 255"
    why: "Only the address owner can have 255, and even then the routers would hear each other and settle on one."
  - text: "Preemption is disabled on both"
    why: "Preemption only matters when a router hears a lower-priority master. It doesn't create two masters."
```

## Seen in a running lab

In `routing-route-selection`, the east edge r4 (FRR) and the west edge r1 (SR Linux) each learn the
other office's prefix from both OSPF and eBGP. FRR shows each source with its distance and metric
in square brackets, `[distance/metric]`, and marks the one it selected; SR Linux shows its
preference in the route table:

```play
zoom: next
say: >-
  In the route selection lab, the east edge r4, on FRR, and the west edge r1, on SR Linux, each learn the other
  office's prefix from both OSPF and eBGP. FRR shows each source with its distance and metric in square
  brackets, and marks the one it selected. On r4 the prefix appears twice. The BGP line shows 20 and 0:
  distance 20, for eBGP, and metric 0. Its marks mean selected, the greater-than sign, and installed in the
  forwarding table, the star. The OSPF line shows 110 and 36: distance 110, and OSPF cost 36, with no marks,
  because 20 beats 110.
mark: ["r4# show ip route", ["[20/0]", "[110/36]", "B>*"], "192.168.1.0/24", "[20/0]", "B>*", "[110/36]"]
```

```text
r4# show ip route
...
B>* 192.168.1.0/24 [20/0] via 10.0.4.0, eth2, weight 1, 00:00:27
O   192.168.1.0/24 [110/36] via 10.0.3.0, eth1, weight 1, 00:00:39
...
```

```text
r1# show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
...
+----------------------------+-------+------------+----------------------+----------+----------+---------+------------+-----------------+-----------------+...
|           Prefix           |  ID   | Route Type |     Route Owner      |  Active  |  Origin  | Metric  |    Pref    | Next-hop (Type) |    Next-hop     |...
|                            |       |            |                      |          | Network  |         |            |                 |    Interface    |...
|                            |       |            |                      |          | Instance |         |            |                 |                 |...
+============================+=======+============+======================+==========+==========+=========+============+=================+=================+...
| 192.168.2.0/24             | 0     | ospfv2     | ospf_mgr             | True     | default  | 36      | 10         | 10.0.1.1        | ethernet-1/1.0  |...
|                            |       |            |                      |          |          |         |            | (direct)        |                 |...
+----------------------------+-------+------------+----------------------+----------+----------+---------+------------+-----------------+-----------------+...
...
```

```play
zoom: next
say: >-
  On r1, SR Linux shows its preference in the route table; here are the columns that matter, from that output.
  It holds the OSPF route, type ospfv2, as Active, with preference 10, and the same cost, 36, as its metric.
mark: [Pref, [ospfv2, "True", "10", "36"]]
```

| Prefix | Route Type | Active | Metric | Pref | Next-hop |
|---|---|---|---|---|---|
| `192.168.2.0/24` | `ospfv2` | `True` | `36` | `10` | `10.0.1.1` |

On r4 (FRR) the prefix appears twice. The BGP line `B>*` has `[20/0]`: distance 20 (eBGP), metric 0;
`>` means selected and `*` means installed in the forwarding table. The OSPF line has `[110/36]`:
distance 110, OSPF cost 36, and no marks, because 20 beats 110.

On r1 (SR Linux) the route table
holds the OSPF route (`ospfv2`, owner `ospf_mgr`) as `Active`, with preference 10 and the same cost
36 as its metric. r1 learns the prefix over eBGP too, but at preference 170 that path stays in BGP's
own table and is never installed. The table's right-hand columns (backup next hops) are trimmed.

So r4 sends traffic for the west office over eBGP, through r3 (`10.0.4.0`, the south path). r1
sends traffic for the east office over OSPF, through r2 (`10.0.1.1`, the north path). The two edges
chose opposite protocols: exactly the asymmetric path the distance table above predicts.

```play
show: "One prefix, three sources, one winner"
say: >-
  r1 learns the prefix over eBGP too, but at preference 170 that path stays in BGP's own table, and is never
  installed. So r4 sends traffic for the west office over eBGP, and r1 sends traffic for the east office over
  OSPF. The two edges chose opposite protocols: exactly the asymmetric path the distance table predicts.
card: [{still: 3}]
mark: [["170", "no (Valid, not Used)"], ["20", "yes (best, *)", "OSPF (ospfv2)", "yes (Active)"], ["yes (best, *)", "yes (Active)"]]
```

## Summary

- A host knows one default gateway and doesn't run a routing protocol. If that router dies, the host keeps sending to it, even with a healthy router on the same switch.
- VRRP gives a group of routers one virtual IP address and one virtual MAC address. The Master answers for them, and a Backup takes them over when the Master goes quiet.
- A Backup waits three advertisement intervals plus a skew time. A higher priority makes the skew smaller, so the best Backup wakes first.
- VRRP watches only the LAN. Tracking the uplink, or a backup route through the peer router, covers an upstream failure.
- Administrative distance, also called route preference, ranks sources that offer the same prefix. The defaults differ by vendor, so a mixed network can choose different protocols in each direction.
- Redistribution copies active routes from one protocol into another and gives them a new seed metric.
- With two border routers, a copied route can come back into the protocol it started in, and a dead route can then loop forever.
- Route tags stop a route from re-entering its first protocol. A higher distance for external OSPF routes keeps each border on its native routes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Virtual Router Redundancy Protocol (VRRP) | the protocol that lets several routers share one gateway address | First-hop redundancy: why hosts need a virtual gateway |
| Master and Backup | the router that answers for the virtual address, and the routers that wait to replace it | First-hop redundancy: why hosts need a virtual gateway |
| Virtual Router ID (VRID) | the group number, which is also the last byte of the virtual MAC address | VRRPv3 packet format, virtual MAC, and timers |
| Skew time | the small extra wait, shorter for a higher priority, that decides which Backup acts first | State machine, election, and preemption |
| Preemption | a recovered router with a higher priority taking the Master role back | State machine, election, and preemption |
| Anycast gateway | one gateway IP and MAC address used by every edge switch of a subnet at once | State machine, election, and preemption |
| Administrative distance (AD) or route preference | the rank that decides between sources offering the same prefix; the lowest wins | Choosing between protocols: administrative distance and preference |
| Redistribution | copying routes from one routing protocol into another | Route redistribution: copying routes across boundaries |
| Seed metric | the new metric a border router gives a redistributed route | Route redistribution: copying routes across boundaries |
| Autonomous System Boundary Router (ASBR) | the OSPF router that brings external routes into OSPF | Route redistribution: copying routes across boundaries |
| Route tag | a number carried with a route so that border routers can recognize it later | Stopping loops: route tags and external AD |

## Check your understanding

1. Two routers run VRRPv3 (VRID `5`, interval `100` cs) with priorities `200` and `100`. What is the virtual MAC address, and roughly how long does the priority-`200` router wait when preempting?

   <details class="deeper"><summary>Answer</summary>

   The virtual MAC is `00:00:5e:00:01:05`. Its `Skew_Time` is `((256 − 200) × 100) / 256 ≈ 21` cs (~219 ms), so `Master_Down_Interval` is `300 + 21 = 321` cs (~3.2 s).

   </details>

2. An SR Linux router and an FRR router both learn `192.168.2.0/24` via OSPF and eBGP using vendor defaults. Which protocol wins on each router, and what happens to traffic?

   <details class="deeper"><summary>Answer</summary>

   SR Linux picks OSPF (preference `10` beats eBGP `170`), while FRR picks eBGP (AD `20` beats OSPF `110`). Traffic flows asymmetrically—out over OSPF and back over eBGP.

   </details>

3. Why do production networks use *both* route tags and adjusted external administrative distance on two-point mutual redistribution borders?

   <details class="deeper"><summary>Answer</summary>

   Adjusting external AD prevents suboptimal routing on each border, while route tags guarantee a route can never re-enter its origin protocol even if a border is misconfigured or a third border is added later.

   </details>

4. Why can't you simply run an anycast gateway on two routers plugged into a plain Ethernet switch?

   <details class="deeper"><summary>Answer</summary>

   Both routers would answer ARP and transmit with the same MAC address on the same Layer 2 broadcast domain, causing the switch's MAC table to flap back and forth between the two router ports on every frame.

   </details>

## Where you'll see this

- `routing-vrrp`: VRRPv3 election, `Master_Down_Interval`, preemption, the uplink blind spot, and anycast gateways.
- `routing-route-selection`: multi-vendor AD/preference mismatches, floating statics, and multi-source fallback.
- `routing-redistribution`: OSPF Type 5 LSAs, mutual redistribution loops, route tags, and external AD.
- `routing-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- S. Knight, D. Weaver, D. Whipple, R. Hinden, D. Mitzel, P. Hunt, P. Higginson, M. Shand and A. Lindem, [RFC 2338](https://www.rfc-editor.org/rfc/rfc2338.html), IETF, April 1998: authors and companies, the ways a host finds its first router, why routing protocols on every host and router discovery fall short, the static default route as a single point of failure, the similar vendor protocols HSRP and IP Standby Protocol (Introduction; First-hop redundancy, §1).
- T. Li, B. Cole, P. Morton and D. Li, [RFC 2281](https://www.rfc-editor.org/rfc/rfc2281.html), IETF, March 1998: the publication date of Cisco's HSRP document (Introduction).
- A. Lindem and A. Dogra, [RFC 9568](https://www.rfc-editor.org/rfc/rfc9568.html), IETF, April 2024: VRRPv3, obsoleting RFC 5798, which obsoleted RFC 3768 (VRRPv2, which obsoleted RFC 2338) (First-hop redundancy).
- [RFC 9568 §5.2.8, §6.1, §6.4, §7.1, §7.3](https://www.rfc-editor.org/rfc/rfc9568.html#section-6.4.2): VRRPv3 checksum, Accept_Mode and Preempt_Mode defaults, learning the Active router's interval, receive checks, IPv4 and IPv6 virtual MACs; `ff02::12` (§5.1.2.2).
- [FRR: VRRP](https://docs.frrouting.org/en/latest/vrrp.html): `checksum-with-ipv4-pseudoheader` (on by default), gratuitous ARP and unsolicited NA.
- [RFC 2281](https://www.rfc-editor.org/rfc/rfc2281.html): HSRP (Informational), UDP 1985, `224.0.0.2`, recommended 3 s hello and 10 s hold; [Cisco: Configuring HSRP](https://www.cisco.com/en/US/docs/ios-xml/ios/ipapp_fhrp/configuration/15-0s/fhp-hsrp.html): virtual MAC `0000.0C07.ACxx`, default priority 100, preemption off by default.
- [RFC 1812 §5.2.4.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4.4): administrative preference 0–255.
- [Cisco: Redistributing Routing Protocols](https://www.cisco.com/c/en/us/support/docs/ip/enhanced-interior-gateway-routing-protocol-eigrp/8606-redist.html): redistributed routes must be in the routing table; OSPF default metric 20. [Cisco: GLBP](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp_fhrp/configuration/xe-16/fhp-xe-16-book/fhp-glbp.html): active virtual gateway and per-member virtual MACs.
- [Cisco: administrative distance](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/15986-admin-distance.html), [FRR: zebra](https://docs.frrouting.org/en/stable-10.4/zebra.html) and [Nokia SR Linux: network instances](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html): default distances and preferences.
- [RFC 9135](https://www.rfc-editor.org/rfc/rfc9135.html): EVPN integrated routing and bridging with an anycast default gateway; [RFC 9568 §7.1, §9](https://www.rfc-editor.org/rfc/rfc9568.html#section-7.1): receive checks and the lack of authentication.
- [Juniper: Understanding Route Preference Values](https://networkingdocs.hpe.com/documentation/en_US/junos12.2/topics/reference/general/routing-protocols-default-route-preference-values.html): Junos defaults (OSPF 10/150, IS-IS 15/18 and 160/165, BGP 170); [SR Linux: IS-IS](https://documentation.nokia.com/srlinux/25-3/books/routing-protocols/is-is.html): SR Linux IS-IS route preferences 15/18/160/165.
- [RFC 2328 §16.4, §A.4.5](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A.4.5): AS-External LSA fields and the external-route preference order.
- R. Hinden (editor), [RFC 3768](https://www.rfc-editor.org/rfc/rfc3768.html), April 2004; S. Nadas (editor), [RFC 5798](https://www.rfc-editor.org/rfc/rfc5798.html), March 2010, abstract: the VRRP revisions between RFC 2338 and RFC 9568 (Introduction)
- F. Baker (editor), [RFC 1812 §5.2.4.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4.4), June 1995: administrative preference as one suggested mechanism, and its warning about routing loops; its editor (Choosing between protocols, and its vendor-numbers fold)
- J. Moy, [RFC 2328 §A.4.5](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A.4.5), April 1998: the External Route Tag is not used by OSPF itself (Stopping loops, and its tag fold)
- K. Varadhan, S. Hares and Y. Rekhter, [RFC 1745](https://www.rfc-editor.org/rfc/rfc1745.html), "BGP4/IDRP for IP---OSPF Interaction", December 1994, §4: setting BGP origin and path attributes from the OSPF tag (Stopping loops: tag fold)
