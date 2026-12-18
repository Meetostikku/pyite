# First-hop redundancy, route preference and redistribution

Real networks rarely rely on one router or one routing protocol:

- Offices put two gateway routers on a Local Area Network (LAN), so one failed box never cuts off users.
- Edge routers learn the same destination from several protocols at once.
- Merged networks copy routes from one protocol into another.

Each of those designs brings its own coordination problem. This lesson explains the three tools that solve them: the Virtual Router Redundancy Protocol (VRRP), administrative distance, and route redistribution. It also shows how each one fails, which you will observe and fix in the next three labs.

## First-hop redundancy: why hosts need a virtual gateway

A host on a LAN holds a single default gateway Internet Protocol (IP) address. It is set by hand or learned from the Dynamic Host Configuration Protocol (DHCP). Hosts don't run dynamic routing protocols. So if that gateway router fails, hosts keep sending packets to its Media Access Control (MAC) address indefinitely. A second healthy router can sit plugged into the same switch, and the hosts will never use it.

**VRRP version 3 (VRRPv3)** (Request for Comments (RFC) 9568) solves this. Two or more routers share one **virtual IP address** and one **virtual MAC address**.

- One router, the **Master**, answers Address Resolution Protocol (ARP) requests for the virtual IP and forwards the traffic. RFC 9568 calls it the *Active Router*.
- The other routers are **Backups**. They listen silently. If the Master goes quiet, one of them takes over the exact same virtual IP and MAC.

Hosts never change their gateway, and they don't notice the switchover.

One stage serves the VRRP part of this lesson: an office PC, a switch, two gateways and a core router, as in the VRRP lab.

```show
title: Without VRRP, a dead gateway strands the PC
text: h1's gateway is r1's own address 192.168.1.2. r2 (192.168.1.3) is healthy on the same switch.
simplifies: Routing between r1, r2 and r3 is assumed to work; ARP is already done.
stage:
  nodes:
    h1: {at: [40, 135], kind: host, label: "192.168.1.10"}
    sw1: {at: [200, 135], kind: switch}
    r1: {at: [380, 40], label: "192.168.1.2"}
    r2: {at: [380, 230], label: "192.168.1.3"}
    r3: {at: [580, 135], label: core}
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

### VRRPv3 packet format, virtual MAC, and timers

Routers that share a virtual gateway form a group with a **Virtual Router ID (VRID)**, from `1` to `255`. For IPv4, the shared virtual MAC address comes straight from the VRID (RFC 9568 §7.3): `00:00:5e:00:01:{VRID}` in hexadecimal. So VRID `1` uses `00:00:5e:00:01:01`.

The Master sends VRRP **Advertisement** packets at a regular interval (RFC 9568 §5):

- to the multicast address `224.0.0.18` (Ethernet `01:00:5e:00:00:12`);
- as IP protocol number `112`;
- with a Time to Live (TTL) of `255`.

VRRPv3 measures the advertisement interval in **centiseconds** (1/100 s). The default is `100` cs, 1 second. Being able to set less than 100 cs allows sub-second failover.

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

| Field | Size | Purpose |
|---|---|---|
| `Version` / `Type` | 4 + 4 bits | Version `3` (VRRPv3) or `2` (VRRPv2); Type `1` (Advertisement) |
| `Virtual Rtr ID (VRID)` | 8 bits | Group number (`1–255`), matching the last byte of the virtual MAC |
| `Priority` | 8 bits | `1–254` configurable (default `100`); `255` = IP address owner; `0` = Master resigning immediately |
| `Max Adver Int` | 12 bits | Master's advertisement interval in centiseconds (default `100` = 1 s) |
| `IP Address(es)` | 32 bits each | One or more virtual IPv4 addresses protected by this group |

```show
title: The master advertises; the backup listens
text: r1 and r2 share VRID 1, virtual IP 192.168.1.1 and virtual MAC 00:00:5e:00:01:01. r1 has priority 200, r2 the default 100.
simplifies: The election at start-up is skipped; r1 is already master.
stage:
  nodes:
    h1: {at: [40, 135], kind: host, label: "gw 192.168.1.1"}
    sw1: {at: [200, 135], kind: switch}
    r1: {at: [380, 40], label: "master, prio 200"}
    r2: {at: [380, 230], label: "backup, prio 100"}
    r3: {at: [580, 135], label: core}
  links: [h1-sw1, sw1-r1, sw1-r2, r1-r3, r2-r3]
simulate:
  - caption: Every 100 centiseconds r1 multicasts an Advertisement with destination address 224.0.0.18, IP protocol 112, TTL 255. The switch floods it, and r2 resets its Master_Down_Timer.
    send:
      - {path: [r1, sw1, r2], label: "VRRP advert", color: "#1c7ed6", pdu: {proto: VRRPv3 Advertisement, Source IP: "192.168.1.2", Destination IP: "224.0.0.18", TTL: "255", VRID: "1", Priority: "200", Max Adv Int: 100 cs, Virtual IPs: "192.168.1.1"}, tag: [VRID, Priority]}
      - {from: sw1, to: h1, label: "VRRP advert", color: "#1c7ed6", drop: "not a router: ignored"}
  - caption: h1's gateway is 192.168.1.1, and only the master answers ARP for it, with the virtual MAC. h1's frames egress sw1 on the port toward r1.
    send: [{path: [h1, sw1, r1, r3], label: "dst MAC 00:00:5e:00:01:01", color: "#e8590c"}]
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

where `Skew_Time = ((256 − Priority) × Master_Adver_Interval) / 256` (RFC 9568 §6.1).

A worked example: a 100 cs (1 s) interval and the default priority `100`. `Skew_Time` is `60` cs: 600 ms in whole centiseconds, 609.375 ms exactly. So `Master_Down_Interval` is `3.6 s`. A higher-priority backup has a smaller skew, so its timer expires first and it claims Master first.

When a Backup becomes Master, it immediately broadcasts a **gratuitous ARP** from the virtual MAC: an ARP message nobody asked for. Ethernet switches see it and move the virtual MAC to the new router's port, without waiting for their MAC entries to age out.

- **Tie-breaking.** Sometimes two routers with equal priority both act as Master, for example after a split LAN reconnects. Then the router with the **higher primary IP address** stays Master (RFC 9568 §6.4.3). A Backup with *equal* priority never preempts a working Master.
- **Preemption** is on by default. A higher-priority router that recovers starts in Backup. It ignores the lower-priority Master's adverts, lets its `Master_Down_Timer` expire, and takes over. Turning preemption off stops a flapping router from bouncing traffic back and forth. The cost: traffic stays on the backup path until someone intervenes.
- **The uplink blind spot.** VRRP only checks reachability on the LAN. Suppose the Master loses its upstream Wide Area Network (WAN) link. It keeps advertising on the LAN, and every host's traffic dies at it. Operators close this gap in one of two ways. **Interface or object tracking** lowers the VRRP priority when the uplink fails, so the backup preempts. Or the Master keeps a backup route across the LAN, through the peer router.
- **VRRP versus anycast gateways.** VRRP elects one active router per group. Two routers answering for the same MAC on a shared Ethernet switch would make the MAC flap between ports. Modern data center fabrics run Ethernet Virtual Private Network (EVPN, RFC 9135). There every leaf switch owns the exact same virtual IP and MAC, an **anycast gateway**. That works because the EVPN control plane keeps host traffic local to each leaf and never exposes duplicate gateway MACs on a shared LAN.

<details class="deeper"><summary>Going deeper: what a Backup checks, the learned interval, Accept Mode and IPv6</summary>

**Receive checks.** A router accepts an Advertisement only if it passes every test in RFC 9568 §7.1:

- the IP TTL (or IPv6 Hop Limit) is exactly 255;
- the version is 3;
- the checksum is correct;
- the VRID is configured on that interface.

The checksum covers the VRRP message only for IPv4, plus a pseudo-header for IPv6 (RFC 9568 §5.2.8). FRR adds an IPv4 pseudo-header by default, for compatibility with older implementations (`checksum-with-ipv4-pseudoheader`).

Anything that fails is dropped and counted. That is why a VRID or version mismatch shows up as *two* Masters, not as an error on the wire.

**The Backup learns the Master's interval.** Each Advertisement carries the sender's `Max Adver Int`. A Backup copies it into its own `Master_Adver_Interval` and computes `Master_Down_Interval` from that, not from its own configured interval (RFC 9568 §6.4.2). So the Master alone decides how fast failover is; a Backup configured for 1 s still waits more than 30 s behind a Master advertising every 10 s.

**Accept Mode.** By default, a Master that doesn't own the virtual address *forwards* traffic sent to the virtual MAC but doesn't *accept* packets addressed to the virtual IP itself (RFC 9568 §6.1, `Accept_Mode` False). So `ping 10.1.1.1` to the gateway can fail even though forwarding through it works. Turning Accept Mode on lets the Master answer; the address owner (priority 255) always does.

**IPv6.** VRRPv3 covers IPv6 with the same state machine. Advertisements go to `ff02::12`, the virtual MAC is `00:00:5e:00:02:{VRID}`, the first virtual address must be a link-local address, and a new Master announces itself with unsolicited Neighbor Advertisements instead of gratuitous ARP.

</details>

```show
title: Failover in about 3.6 seconds, then preemption
text: r1 (priority 200) is master; r2 (priority 100) is backup. Interval 100 cs.
simplifies: Timers are shown as steps. r2's Master_Down_Interval is 3 × 1 s + 0.6 s skew = 3.6 s.
stage:
  nodes:
    h1: {at: [40, 135], kind: host}
    sw1: {at: [200, 135], kind: switch}
    r1: {at: [380, 40]}
    r2: {at: [380, 230]}
    r3: {at: [580, 135], label: core}
  links: [h1-sw1, sw1-r1, sw1-r2, r1-r3, r2-r3]
tables:
  VRRP state:
    columns: [router, priority, state]
    rows: [[r1, "200", Master], [r2, "100", Backup]]
simulate:
  - caption: r1 loses power. r2 hears no Advertisement, and 3.6 seconds later its Master_Down_Timer expires.
    links: {sw1:r1: down}
    tables: {VRRP state: {set: [[r1, "200", down]]}}
  - caption: r2 becomes master, sends a gratuitous ARP with source MAC 00:00:5e:00:01:01 so the switch moves the MAC to r2's port, and starts advertising.
    send: [{path: [r2, sw1, h1], label: gratuitous ARP, color: "#2b8a3e", pdu: {proto: ARP reply (gratuitous), Sender MAC: "00:00:5e:00:01:01", Sender IP: "192.168.1.1", Target IP: "192.168.1.1", Dest MAC: "ff:ff:ff:ff:ff:ff"}, tag: [Sender MAC, Sender IP]}]
    tables: {VRRP state: {set: [[r2, "100", Master]]}}
  - caption: h1 never changed anything. Its frames keep destination MAC 00:00:5e:00:01:01 and now egress the switch port toward r2.
    send: [{path: [h1, sw1, r2, r3], label: "dst MAC 00:00:5e:00:01:01", color: "#e8590c"}]
  - caption: r1 comes back in Backup. With preemption on, it ignores r2's priority-100 adverts, its own timer runs out, and it takes over again.
    links: {sw1:r1: up}
    send: [{path: [r1, sw1, r2], label: "advert prio 200", color: "#1c7ed6"}]
    tables: {VRRP state: {set: [[r1, "200", Master], [r2, "100", Backup]]}}
```

```show
title: The uplink blind spot, and tracking
text: r1 is master. Its uplink to r3 fails, but its LAN port is fine.
simplifies: Tracking lowers r1's priority by 150; real decrements are set by the operator.
stage:
  nodes:
    h1: {at: [40, 135], kind: host}
    sw1: {at: [200, 135], kind: switch}
    r1: {at: [380, 40]}
    r2: {at: [380, 230]}
    r3: {at: [580, 135], label: core}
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

Cisco built its own first-hop redundancy protocol before VRRP existed, and it is still common. The **Hot Standby Router Protocol** (described, not standardised, in RFC 2281) works like VRRP with different numbers: hellos over User Datagram Protocol (UDP) port 1985 to `224.0.0.2` (version 1), a hello every 3 s and a hold time of 10 s, a virtual MAC `00:00:0c:07:ac:{group}`, default priority 100, and **preemption off by default**, the opposite of VRRP. The virtual IP is never a real interface address, so there's no "owner".

The **Gateway Load Balancing Protocol**, also Cisco's, goes a step further: one router answers ARP for the virtual IP with *different* virtual MACs for different hosts, so every router in the group forwards some of the LAN's traffic. VRRP can only share load by running several groups with different masters and pointing half the hosts at each virtual IP.

All three share VRRP's blind spot: they watch the LAN, not the uplink, so all three need tracking to notice an upstream failure.

</details>

## Choosing between protocols: administrative distance and preference

A router often learns the exact same prefix, the same network and mask, from several sources. For example: Open Shortest Path First (OSPF), the Border Gateway Protocol (BGP), and a static route. OSPF's metric is a link cost. BGP's is the length of the Autonomous System (AS) path, the list of autonomous systems a route crossed. The two can't be compared, like dollars against miles.

So the router ranks whole sources instead. Cisco and FRRouting (FRR) call the rank **Administrative Distance (AD)**. Nokia SR Linux and Juniper Junos call it **route preference**. The lowest number wins. RFC 1812 §5.2.4.4 suggests this "administrative preference", from 0 (best) to 255 (never use), but leaves the values to each vendor.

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

Picture a mixed network with one SR Linux edge and one FRR edge, both learning the same prefixes from OSPF and eBGP. Traffic leaves via OSPF in one direction and returns via eBGP in the other: an **asymmetric path**. Asymmetric paths make troubleshooting harder. They also break stateful firewalls, which then see only half of each connection. The fix is to set AD or preference consistently across the vendors.

```show
title: One prefix, three sources, one winner
text: Router r1 learns 192.168.2.0/24 from a static route, from OSPF and from eBGP.
simplifies: Only the route table matters here, so the peers are drawn without link details.
stage:
  nodes:
    r1: {at: [330, 135], label: "r1 (FRR)"}
    rs: {at: [80, 40], label: static nh}
    ro: {at: [80, 230], label: OSPF peer}
    rb: {at: [600, 135], label: eBGP peer}
  links: [r1-rs, r1-ro, r1-rb]
tables:
  "r1: candidates for 192.168.2.0/24":
    columns: [source, FRR AD, SR Linux pref, installed]
    rows: [[static, "1", "5", "yes"], [eBGP, "20", "170", "no"], [OSPF, "110", "10", "no"]]
simulate:
  - caption: All three offer the same prefix. FRR compares administrative distance, lowest first, and installs the static route.
    send: [{from: r1, to: rs, label: "next hop", color: "#2b8a3e"}]
  - caption: Someone removes the forgotten static route. On FRR eBGP (20) now beats OSPF (110).
    tables: {"r1: candidates for 192.168.2.0/24": {del: [static], set: [[eBGP, "20", "170", "yes"]]}}
    send: [{from: r1, to: rb, label: "next hop", color: "#2b8a3e"}]
  - caption: Had r1 been SR Linux, OSPF (preference 10) would beat eBGP (170). Same prefixes, opposite choice, which is how mixed-vendor edges end up with asymmetric paths.
    tables: {"r1: candidates for 192.168.2.0/24": {set: [[eBGP, "20", "170", "no (SR Linux)"], [OSPF, "110", "10", "yes (SR Linux)"]]}}
    send: [{from: r1, to: ro, label: "next hop", color: "#1c7ed6"}]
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
matches only the `/8` and follows the static route. Engineers who expect "static always wins" are
surprised by exactly this.

```show
title: Longest match first, distance never asked
text: r1 has a static 10.0.0.0/8 towards r2 and an OSPF 10.1.0.0/16 towards r3. Two packets arrive.
simplifies: Two routes and two packets; FRR distances. The OSPF adjacency itself is not shown.
stage:
  nodes:
    pc: {at: [40, 160], kind: host, label: sender}
    r1: {at: [300, 160]}
    r2: {at: [600, 50], label: "static /8 via r2"}
    r3: {at: [600, 270], label: "OSPF /16 via r3"}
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

<details class="deeper"><summary>Going deeper: why the vendors chose these numbers</summary>

The values look arbitrary but encode a design opinion about which source knows best.

- **Connected beats everything.** The router can see the interface; no protocol knows better.
- **Static beats every protocol.** An operator who typed a route presumably meant it. That's also the danger: a forgotten static route silently overrides the protocol forever.
- **Cisco and FRR: eBGP 20, iBGP 200.** A route learned from another autonomous system is the only source of truth for external destinations, so it beats the Interior Gateway Protocols (IGPs) such as OSPF. An iBGP route, by contrast, is a copy of something learned elsewhere in your own network, and its next hop is found through the IGP. Ranking iBGP (200) below the IGPs means that, for a prefix your own IGP carries, the IGP's view of the inside of your network wins.
- **SR Linux and Junos: one BGP preference, 170, below the IGPs.** These vendors trust the IGP for anything it knows, and use BGP for what the IGP doesn't carry. Internal and external OSPF are split (10 and 150), and IS-IS likewise (15 or 18 internal, 160 or 165 external), so a route redistributed into an IGP loses to any internal IGP route; BGP, at 170, still ranks below all of them.

The rationale cuts both ways in a mixed network: the eBGP-versus-OSPF disagreement in the table above is the direct result of two reasonable but different opinions.

</details>

## Route redistribution: copying routes across boundaries

Two networks may run different Interior Gateway Protocols (IGPs), the routing protocols used inside one organization. For example, one office runs OSPF and an acquired office runs IS-IS. A border router running both protocols can copy routes from one into the other. That is **redistribution**.

Redistribution obeys two strict rules:

1. **Only routes currently selected (active) in the router's Routing Information Base (RIB) are redistributed.** Say a border router knows a prefix via both IS-IS and OSPF, and OSPF won in its RIB. Then `redistribute isis` will *not* export that prefix into OSPF.
2. **The original metrics don't translate.** The border router assigns a new **seed metric**. In OSPF, the border acts as an Autonomous System Boundary Router (ASBR). It originates a **Type 5 AS-External Link-State Advertisement (LSA)** (RFC 2328 §A.4.5). The default is metric `20` and **External Type 2 (E2)**. E2 keeps the external cost the same everywhere in the OSPF domain. **E1** instead adds the internal OSPF path cost to reach the ASBR.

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

```mermaid
flowchart TD
  A["East prefix in IS-IS"] --> B["r2 redistributes IS-IS → OSPF (AD 110)"]
  B --> C["r3 prefers OSPF (110) over IS-IS (115)"]
  C --> D["r3 redistributes OSPF → IS-IS"]
  D -->|"Real east link fails:<br/>echo keeps itself alive"| B
```

```show
title: Two borders echo a prefix back into IS-IS
text: r1 is in OSPF, r4 is in IS-IS with 192.168.2.0/24 behind it; r2 and r3 both redistribute in both directions.
simplifies: Four routers; LSAs and IS-IS updates drawn as single messages; FRR distances.
stage:
  nodes:
    r1: {at: [80, 135], label: OSPF}
    r2: {at: [320, 40], label: border 1}
    r3: {at: [320, 230], label: border 2}
    r4: {at: [580, 135], label: IS-IS}
    lan: {at: [720, 135], kind: host, label: "192.168.2.0/24"}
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

```show
title: A route tag breaks the echo
text: Both borders stamp tag 100 on routes they redistribute from IS-IS into OSPF, and refuse tag 100 going the other way.
simplifies: Same four routers; only the tag decision is shown.
stage:
  nodes:
    r1: {at: [80, 135], label: OSPF}
    r2: {at: [320, 40], label: border 1}
    r3: {at: [320, 230], label: border 2}
    r4: {at: [580, 135], label: IS-IS}
    lan: {at: [720, 135], kind: host, label: "192.168.2.0/24"}
  links: [r1-r2, r1-r3, r2-r4, r3-r4, r4-lan]
simulate:
  - caption: r2's Type 5 LSA for 192.168.2.0/24 now carries External Route Tag 100.
    send: [{path: [r2, r1, r3], label: "LSA tag 100", color: "#1c7ed6", pdu: {proto: OSPF Type 5 AS-External LSA, Link State ID: "192.168.2.0", Adv Router: r2, Metric: 20 (E2), Route Tag: "100"}, new: [Route Tag], tag: [Link State ID, Route Tag]}]
  - caption: r3's OSPF-to-IS-IS route map denies tag 100, so the prefix is never fed back into IS-IS. When the LAN fails, nothing keeps the dead route alive.
    send: [{from: r3, to: r4, label: "tag 100", color: "#c92a2a", drop: "route map: deny tag 100"}]
```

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

## What goes wrong and how you'd see it

- **VRRP split-brain (two Masters).** Both routers report `Master`, and the switch logs the virtual MAC flapping between two ports. Causes include a blocked or filtered LAN link, a mismatched VRID, or a mismatched VRRP version (v2 vs v3).
- **A forgotten static route.** A temporary static route (AD `1`, preference `5`) is left behind after maintenance. It silently overrides OSPF (`110`, `10`), and traffic takes an unexpected hop or an asymmetric path.
- **VRRP security exposure.** VRRPv3 deliberately has no authentication (RFC 9568 §9). So any rogue host on the LAN can send priority `254` adverts for VRID `1` and hijack the gateway, unless switch ports filter IP protocol `112`.

```show
title: Split brain - two masters
text: The link between sw1 and r2 is filtered, so r1 and r2 can't hear each other's adverts.
simplifies: Filtering drawn as a blocked link; MAC table shown for the virtual MAC only.
stage:
  nodes:
    h1: {at: [40, 135], kind: host}
    sw1: {at: [200, 135], kind: switch}
    r1: {at: [380, 40]}
    r2: {at: [380, 230]}
    r3: {at: [580, 135], label: core}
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

```text
r4# show ip route
...
B>* 192.168.1.0/24 [20/0] via 10.0.4.0, eth2, weight 1, 00:00:27
O   192.168.1.0/24 [110/36] via 10.0.3.0, eth1, weight 1, 00:00:39
...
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

On r4 (FRR) the prefix appears twice. The BGP line `B>*` has `[20/0]`: distance 20 (eBGP), metric 0;
`>` means selected and `*` means installed in the forwarding table. The OSPF line has `[110/36]`:
distance 110, OSPF cost 36, and no marks, because 20 beats 110. On r1 (SR Linux) the route table
holds the OSPF route (`ospfv2`, owner `ospf_mgr`) as `Active`, with preference 10 and the same cost
36 as its metric. r1 learns the prefix over eBGP too, but at preference 170 that path stays in BGP's
own table and is never installed. The table's right-hand columns (backup next hops) are trimmed.

So r4 sends traffic for the west office over eBGP, through r3 (`10.0.4.0`, the south path). r1
sends traffic for the east office over OSPF, through r2 (`10.0.1.1`, the north path). The two edges
chose opposite protocols: exactly the asymmetric path the distance table above predicts.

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

- [RFC 9568 §5.2.8, §6.1, §6.4, §7.1, §7.3](https://www.rfc-editor.org/rfc/rfc9568#section-6.4.2): VRRPv3 checksum, Accept_Mode and Preempt_Mode defaults, learning the Active router's interval, receive checks, IPv4 and IPv6 virtual MACs; `ff02::12` (§5.1.2.2).
- [FRR: VRRP](https://docs.frrouting.org/en/latest/vrrp.html): `checksum-with-ipv4-pseudoheader` (on by default), gratuitous ARP and unsolicited NA.
- [RFC 2281](https://www.rfc-editor.org/rfc/rfc2281): HSRP (Informational), UDP 1985, `224.0.0.2`, recommended 3 s hello and 10 s hold; [Cisco: Configuring HSRP](https://www.cisco.com/en/US/docs/ios-xml/ios/ipapp_fhrp/configuration/15-0s/fhp-hsrp.html): virtual MAC `0000.0C07.ACxx`, default priority 100, preemption off by default.
- [RFC 1812 §5.2.4.4](https://www.rfc-editor.org/rfc/rfc1812#section-5.2.4.4): administrative preference 0–255.
- [Juniper: Understanding Route Preference Values](https://networkingdocs.hpe.com/documentation/en_US/junos12.2/topics/reference/general/routing-protocols-default-route-preference-values.html): Junos defaults (OSPF 10/150, IS-IS 15/18 and 160/165, BGP 170); [SR Linux: IS-IS](https://documentation.nokia.com/srlinux/25-3/books/routing-protocols/is-is.html): SR Linux IS-IS route preferences 15/18/160/165.
- [RFC 2328 §16.4, §A.4.5](https://www.rfc-editor.org/rfc/rfc2328#appendix-A.4.5): AS-External LSA fields and the external-route preference order.
