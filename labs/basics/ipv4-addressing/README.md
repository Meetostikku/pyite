# IPv4 addresses, subnets and gateways

## Introduction

**The problem.** Before a host sends any packet, it decides whether the destination is on its own
network or behind a router. That decision rests on two numbers it was given: its address and its
prefix length. Get either one wrong and some destinations stop answering while others still work,
which is what makes addressing faults confusing.

**Where it came from.** The module's first lesson, `basics-primer`, told why an address has a
network part at all: the design of the 1970s that joined separate networks with gateways. How the
line between network and host moved from three fixed classes to prefixes of any length is in a fold
in "Concepts for this lab". The reading `basics-reading-addressing-arp` explains the whole mechanism
in binary.

**Where this lab fits.** This is the module's hands-on addressing lab. It follows
`basics-reading-addressing-arp`, and `basics-ethernet-arp` comes next, on how the packet then
crosses the local network.

## Before you start

<!-- only: srl -->
- `basics-packets`: the layers of a packet, Media Access Control (MAC) and Internet Protocol (IP) addresses, reading a capture.
<!-- /only -->
<!-- only: frr -->
- `basics-packets-frr`: the layers of a packet, Media Access Control (MAC) and Internet Protocol (IP) addresses, reading a capture.
<!-- /only -->

You'll configure the hosts with three Linux commands:

| To | Command |
|---|---|
| see addresses | `ip addr` (or `ip -br addr` for one line each) |
| add or remove an address | `ip addr add 192.168.10.13/24 dev eth1`, `ip addr del … dev eth1` |
| see and set the gateway | `ip route`, `ip route replace default via <gateway>` |

Every host also has an `eth0` with a `172.20.20.x` address. That's the lab's management network,
which lets the interface talk to the nodes. Ignore it: the lab's traffic all uses `eth1`.

## Scenario

A small office has one local area network (LAN), LAN A, with three PCs, a switch (`sw1`) and a
router (`r1`). The router connects LAN A to the server's LAN, and to a new LAN C that has just been
cabled.

Three things are wrong today. `pc3` is brand new and has no address. `pc1` and `pc2` can talk to
each other, but neither reaches the server. And nobody has worked out the addressing for LAN C.
You'll fix all of it, and learn how a computer decides where to send every packet.

| Node | Role | Addresses |
|---|---|---|
| `pc1`, `pc2`, `pc3` | PCs on LAN A | `192.168.10.11`, `.12`, `.13` (pc3 not set up yet) |
| `sw1` | a switch: connects LAN A's four cables into one LAN | none needed |
<!-- only: srl -->
| `r1` | router (SR Linux) | e1-1 `192.168.10.1/24` (LAN A); e1-2 `192.168.20.1/24` (server LAN); e1-3 `192.168.30.1/26` (LAN C) |
<!-- /only -->
<!-- only: frr -->
| `r1` | router (FRR) | eth1 `192.168.10.1/24` (LAN A); eth2 `192.168.20.1/24` (server LAN); eth3 `192.168.30.1/26` (LAN C) |
<!-- /only -->
| `server` | a server on its own LAN | `192.168.20.10/24` |
| `labc` | the first host on LAN C | not set up yet |

## Concepts for this lab

Every task in this lab comes back to three ideas:

1. How a prefix length splits an Internet Protocol version 4 (IPv4) address into a network part
   and a host part.
2. How a host uses its routing table to decide whether a destination is local or remote.
3. How the Address Resolution Protocol (ARP) finds the MAC address of the next hop.

For the full background and binary walkthroughs, see `basics-reading-addressing-arp`.

### Prefixes, masks and the two reserved addresses

An IPv4 address is 32 bits, written as four 8-bit decimal numbers (octets) from `0` to `255`.

A **prefix length** like `/26` says how many of the leading bits name the **network**. The other
$32 - p$ bits name individual **hosts** on that network. This way of splitting addresses is
Classless Inter-Domain Routing (CIDR), defined in Request for Comments (RFC) 4632.

The boundary wasn't always free to sit at any bit. Before CIDR, the Internet handed out
fixed-size network numbers in three classes, which were often too small or too large for an
organization. CIDR dropped
the classes in favor of prefixes of any length. The fold below has the full story.

<details class="deeper"><summary>Going deeper: from classes to CIDR</summary>

Class C held at most 254 hosts, too small for a mid-sized organization, and
class B up to 65,534, too large for most, so class B numbers were running out. Routing tables were
also outgrowing routers' software, hardware and the people managing them. In November 1991 the
Internet Engineering Task Force (IETF) set up the Routing and Addressing group to look at these
problems ([RFC 4632 §2](https://www.rfc-editor.org/rfc/rfc4632.html#section-2)).

The answer was CIDR, first published as RFC 1519 in September 1993 by V. Fuller, T. Li, J. Yu and K.
Varadhan ([RFC 1519](https://www.rfc-editor.org/rfc/rfc1519.html)). Its classless prefixes were
handed out to follow the Internet's topology, so that many customers' blocks could be advertised as
one route (RFC 4632 §4.1). It was meant as a stopgap of about three to five years, while a permanent
design was built, and it has far outlasted that ([RFC 4632
§3](https://www.rfc-editor.org/rfc/rfc4632.html#section-3)).

</details>

The **subnet mask** writes the same split another way: a `1` for each network bit, then a `0` for
each host bit.

| Prefix | Mask |
|---|---|
| `/24` | `255.255.255.0` |
| `/26` | `255.255.255.192` |
| `/27` | `255.255.255.224` |

**Which subnet is an address in?** A host works it out with a **bitwise AND** of the address and
the mask. Every network bit is kept, and every host bit becomes `0`. Two addresses are in the same
subnet if, and only if, that gives the same network address for both.

For example, take a `/26` mask. Its blocks are $2^{32 - 26} = 64$ addresses long.

- `10.5.0.70` and `10.5.0.120` both land in `10.5.0.64/26` (`.64` to `.127`), so they are on the
  same subnet.
- `10.5.0.130` lands in `10.5.0.128/26`. Reaching it from the other two requires a router.

**Every ordinary subnet reserves two addresses:**

- Host bits all `0`: the **network address**, which names the subnet itself.
- Host bits all `1`: the **directed broadcast** address, which reaches every host on the subnet.

That leaves $2^{32 - p} - 2$ usable host addresses. So a `/24` holds 254 hosts and a `/26` holds 62.
The only exception is a `/31` on a point-to-point link between two routers. Two routers need
neither a network nor a broadcast address, so RFC 3021 allows both addresses to be assigned.

**Private addresses.** Every address in this lab comes from **RFC 1918 private space**:
`10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16`. These blocks were reserved so organizations
could number internal networks freely, without using up public IPv4 addresses. Providers don't
route them across the Internet. So reaching the public Internet requires Network Address
Translation (NAT).

Private space has a cost too: moving hosts and networks between private and public addresses means
renumbering them, which can be expensive ([RFC
1918 §1](https://www.rfc-editor.org/rfc/rfc1918.html#section-1)).

### Host routing: connected routes and the default gateway

Give a Linux interface an IPv4 address and prefix (`ip addr add`), and the kernel adds a
**connected** (on-link) route for that subnet by itself. In `ip route` output, that line looks like
`192.168.10.0/24 dev eth1 proto kernel scope link src 192.168.10.13`:

| Part of the line | Meaning |
|---|---|
| `proto kernel` | the operating system created it from the interface address |
| `scope link` | destinations in that range sit directly on `eth1` |
| `src 192.168.10.13` | the source IP stamped on outgoing packets |

Setting a **default gateway** (`ip route replace default via <gw>`) adds a catch-all route,
`0.0.0.0/0`. It points to a router the host can reach directly (RFC 1122 §3.3.1.2).

Whenever the host sends a packet, it compares the destination IP with every route in its table. It
picks the **longest matching prefix**, the one with the most specific mask. There are two outcomes:

- **It matches the connected subnet ("near").** The destination is on the same LAN. The host
  uses ARP to find the destination's own MAC, and sends the Ethernet frame directly to it.
- **It falls through to `default` ("far").** The destination is on another network. The host
  leaves the IPv4 destination untouched. It uses ARP to find the **default gateway's** MAC, and
  sends the Ethernet frame to the router.

Two rules follow from this:

- The host must ARP for its gateway, so the gateway IP **must** lie inside the host's own subnet. A
  gateway on another subnet is unreachable.
- The host's own prefix length defines what counts as "near". Say a host is given `/16` by
  mistake, instead of `/24`. Its connected route grows to cover neighboring subnets. So it treats
  remote servers as local, and broadcasts ARP requests that never cross the router.

### ARP, neighbor states and Address Conflict Detection

**ARP** (RFC 826) translates an IPv4 address on the local LAN into a 48-bit MAC address:

1. The sender broadcasts an ARP Request to the Ethernet destination `ff:ff:ff:ff:ff:ff`: "who has
   IP X? tell IP Y".
2. Only the owner replies, with a unicast ARP Reply carrying its MAC.

Linux caches the answers in its neighbor table, which `ip neigh` shows. A confirmed entry is
`REACHABLE`, and later it ages to `STALE`.

If nobody answers, the entry stays `INCOMPLETE` and then becomes `FAILED`. That happens, for
instance, when the gateway IP doesn't exist, or when the host is ARPing for an off-subnet server.
A `FAILED` entry tells you at once that Layer 2 resolution broke before the packet ever left the
host.

Before using a new IPv4 address, a host can check that nobody else has it. This is **IPv4 Address
Conflict Detection (ACD)**, from RFC 5227. The host broadcasts an **ARP Probe** (`arping -D`) with:

- its Sender Protocol Address set to `0.0.0.0`, and
- its Target Protocol Address set to the address it wants.

Using `0.0.0.0` means other hosts don't overwrite their ARP caches if the address is already in use.
Any reply proves a conflict. You try this at the end of Part 4.

## Part 1 — What an address and a prefix say

### The idea

An IPv4 address is 32 bits. Nobody wants to read 32 ones and zeros, so they're written as four
groups of 8 bits, each turned into an ordinary number. Eight bits can count from 0 to 255, which is
why no part of an address is ever bigger than 255.

An address has two parts: the first part names the **network**, and the rest names one **host**
on it. The **prefix length** after the
slash says where the split is.

It's like a street address. `192.168.10.12/24` means "the first 24 bits are the street, the last 8
are the house number". Everyone whose first 24 bits match lives on the same street, and they can
knock on each other's doors directly.

| | `192.168.10.12/24` |
|---|---|
| Network (street) | `192.168.10` → the subnet `192.168.10.0/24` |
| Host (house) | `.12` |
| First and last addresses | `192.168.10.0` names the network itself; `192.168.10.255` is **broadcast**, "everyone on the street" |
| Usable for hosts | `.1` to `.254`, 254 addresses |
| The same thing as a mask | `/24` = `255.255.255.0` |

```mermaid
block-beta
  columns 4
  A["192"] B["168"] C["10"] D["12"]
  N["network: 24 bits"]:3 H["host: 8"]:1
```

### Seeing the split in binary

Computers don't see dots, only bits. Here's `192.168.10.12/24` the way the computer holds it, with
the `/24` marking where the network part ends:

```text
address   192      .168      .10       .12
          11000000  10101000  00001010 | 00001100
          <------ network: 24 bits ----> <host: 8>
mask      11111111  11111111  11111111 | 00000000   = 255.255.255.0
```

The **mask** is the prefix length written another way: one bit for each network bit, then zeros.
`/24` is 24 ones, which comes out as `255.255.255.0`. You'll see both forms: `/24` and `255.255.255.0` are the same mask.

To find which network an address is on, keep the network bits and set every host bit to zero.
Two addresses are on the same subnet if that gives the same answer for both. A worked example,
with addresses that aren't in this lab:

| Hosts | With `/24` | With `/16` |
|---|---|---|
| `10.1.5.9` | network `10.1.5.0` | network `10.1.0.0` |
| `10.1.7.20` | network `10.1.7.0` | network `10.1.0.0` |
| Same subnet? | **no**: they need a router between them | **yes**: they can talk directly |

The same two addresses are neighbors or strangers depending only on the prefix length. Keep that
in mind for Part 3.


<details class="deeper"><summary>Going deeper: private addresses</summary>

Every address in this lab is **private** (RFC 1918). `10.0.0.0/8`, `172.16.0.0/12` and
`192.168.0.0/16` are set aside for anyone to use inside their own networks, and are never routed on
the public Internet. That's why your home router can use `192.168.1.x` and so can your neighbor's.
To reach the Internet, a router translates them to a public address (NAT, in `services-nat`).

RFC 1918 (February 1996), by Y. Rekhter, B. Moskowitz, D. Karrenberg, G. J.
de Groot and E. Lear, gives the pressure behind the private blocks. Address registries were asking
for more justification than ever before, to stretch IPv4's life, while many hosts inside an
enterprise never needed to reach the Internet directly ([RFC 1918
§2](https://www.rfc-editor.org/rfc/rfc1918.html#section-2)).

</details>

**Predict:** once you give `pc3` the address `192.168.10.13/24`, can it ping `pc1` (`192.168.10.11`)
straight away? What about `server` (`192.168.20.10`) before you add the gateway?

**Task 1.** Give `pc3` the address `192.168.10.13/24` and `r1` as its gateway, then ping the
server:

```bash on:pc3
ip addr add 192.168.10.13/24 dev eth1
ip route replace default via 192.168.10.1
ping -c3 192.168.20.10
```

### What happened

`ip route` on `pc3` now shows two routes on `eth1`, plus the management network's route on `eth0`:

```text
default via 192.168.10.1 dev eth1
172.20.20.0/24 dev eth0 proto kernel scope link src 172.20.20.5
192.168.10.0/24 dev eth1 proto kernel scope link src 192.168.10.13
```

Adding the address created the last route by itself: "the whole of `192.168.10.0/24` is right
here on `eth1`". Read its fields left to right:

| Field | Meaning |
|---|---|
| `dev eth1` | the outgoing interface |
| `proto kernel` | the Linux kernel installed it automatically from the interface address |
| `scope link` | those destinations are directly reachable on this wire, with no router needed |
| `src 192.168.10.13` | the source IP `pc3` stamps on packets using this route |

The first line (`default via 192.168.10.1 dev eth1`) is the one you added: "for anything else, hand
it to `192.168.10.1`". Every host decision in this lab comes down to these two lines.

<details class="deeper"><summary>Going deeper: how Linux picks a route</summary>

The kernel looks up every outgoing packet the same way, whatever the table holds. It keeps the
routes that contain the destination, and picks the one with the **longest prefix**: a `/32` beats a
`/24`, which beats `/0`. Only if two routes have the same prefix length does the lower `metric` win.
`default` is just `0.0.0.0/0`, the shortest prefix there is. That's why it's used only when nothing
else matches.

| Destination | `192.168.10.0/24` matches? | `default` matches? | Chosen |
|---|---|---|---|
| `192.168.10.11` | yes, 24 bits | yes, 0 bits | the connected route: send directly |
| `192.168.20.10` | no | yes | `default`: send to `192.168.10.1` |

You can ask the kernel which route it would use, without sending anything. `ip route get
192.168.20.10` prints the chosen route, egress interface and source address. That's the fastest way
to check a host's decision when its table is long.

The `src` on a connected route is the **preferred** source address. When an interface has several
addresses, it's the one stamped on packets the host originates through that route. An application
can still choose another of the host's addresses by binding to it.

A gateway has to be reachable on a connected route, because the host must ARP for it. Try
`ip route add default via` an address outside every connected subnet, and Linux refuses with an
error about an invalid gateway. The `onlink` keyword overrides that check, saying "trust me, it's on
this wire" (ip-route(8)). With `onlink`, a mistyped gateway address is no longer refused.

</details>

```show
title: What each of pc3's two routes did
text: Step through pc3 before and after Task 1's two commands.
simplifies: ARP is left out (Part 2 covers it) and each ping is one request and one reply.
tables:
  "pc3: ip route":
    columns: [destination, via, added by]
    rows: []
simulate:
  - caption: pc3 starts with no address and no routes, so it can't send anything at all.
    ports: {pc3:eth1: {text: no address, tone: muted}}
  - caption: "ip addr add 192.168.10.13/24 makes the kernel add a connected route: the whole of 192.168.10.0/24 is right here on eth1."
    ports: {pc3:eth1: {text: 192.168.10.13/24, tone: ok}}
    tables: {"pc3: ip route": {set: [[192.168.10.0/24, "dev eth1 (connected)", kernel]]}}
  - caption: pc1 at 192.168.10.11 matches that route, so pc3 can already reach it directly through sw1. No gateway needed.
    send:
      - {path: [pc3, sw1, pc1], label: "echo dst .10.11", color: "#e8590c"}
      - {path: [pc1, sw1, pc3], label: echo reply, color: "#c2255c", at: 1.4}
  - caption: The server at 192.168.20.10 matches no route, so without a default route pc3 can't send it anywhere. ping prints Network is unreachable.
    ports: {pc3:eth1: {text: "no route .20.10", tone: bad}}
  - caption: "ip route replace default via 192.168.10.1 adds the catch-all. Now the server is far, the packet goes to r1, and r1 delivers it."
    tables: {"pc3: ip route": {set: [[default, 192.168.10.1, you]]}}
    ports: {pc3:eth1: {text: 192.168.10.13/24, tone: ok}}
    send:
      - {path: [pc3, sw1, r1, server], label: "echo dst .20.10", color: "#e8590c"}
      - {path: [server, r1, sw1, pc3], label: echo reply, color: "#c2255c", at: 2.1}
```

```quiz
question: "Right after `ip addr add 192.168.10.13/24 dev eth1`, before any gateway, what can pc3 reach?"
choices:
  - text: "Only addresses in 192.168.10.0/24, through the connected route the kernel added"
    correct: true
    why: "The address with its prefix creates the on-link route for its own subnet. Anything else needs a default route."
  - text: "Everything, because r1 is on the same LAN"
    why: "pc3 doesn't know r1 is a router until you tell it with a default route."
  - text: "Nothing until the gateway is set"
    why: "Near destinations need no gateway: pc1 answers as soon as pc3 has its address."
```

## Part 2 — Near or far?

### The idea

Before sending anything, a host asks one question: **is the destination on my own subnet?**

- **Yes, it's near:** send it straight to the destination.
- **No, it's far:** send it to the **gateway**, the router, and let it deal with the rest.

For example, `pc1` is `192.168.10.11/24`. A packet for `pc2`, `192.168.10.12`, starts with the
same 24 bits, so it's near. A packet for the server, `192.168.20.10`, differs in the third number, so
it's far and goes to the gateway. A host never needs to know where the server is. It only needs to
know that the server is *not here*, and who to hand the packet to.

The **gateway** (or default gateway) is a router on the host's own subnet. It's the way out, like
the front door of a house: everything that leaves goes through it. That's why a gateway address
must always be on the host's own subnet. A host can't use a door it can't reach.

```mermaid
flowchart TD
  A["Packet for 192.168.20.10"] --> B{"Same subnet as me?<br/>(compare using my prefix length)"}
  B -- "yes: near" --> C["ARP for the destination itself"]
  B -- "no: far" --> D["ARP for my gateway"]
  C --> E["Send the frame to the destination's MAC"]
  D --> F["Send the frame to the gateway's MAC"]
```

<!-- only: srl -->
Either way, the frame needs a MAC address (`basics-packets`). To find it, the host uses **ARP**. It
<!-- /only -->
<!-- only: frr -->
Either way, the frame needs a MAC address (`basics-packets-frr`). To find it, the host uses **ARP**. It
<!-- /only -->
broadcasts "who has 192.168.10.12? tell 192.168.10.11", and the owner replies with its MAC. The
host caches the answer in its neighbor table, so the next packet goes straight out.

```show
title: ARP, then the ping
text: pc1 broadcasts its question to the whole LAN. Only pc2 answers, and only then can the ping go.
simulate:
  - caption: "pc1 wants to ping 192.168.10.12. Its /24 says .12 is on its own LAN, but it doesn't know pc2's MAC, so it broadcasts an ARP request: who has 192.168.10.12? Tell 192.168.10.11."
    send:
      - from: pc1
        to: sw1
        label: "ARP: who has .12?"
        color: "#1c7ed6"
        pdu: {proto: ARP Request, Destination MAC: ff:ff:ff:ff:ff:ff, Sender IP: 192.168.10.11, Target IP: 192.168.10.12}
        tag: [Destination MAC, Target IP]
  - caption: "sw1 floods the broadcast out of every other port, so pc2, pc3 and r1 all hear the question. pc3 and r1 don't own .12, so they ignore it."
    send:
      - {from: sw1, to: pc2, label: "who has .12?", color: "#1c7ed6"}
      - {from: sw1, to: pc3, label: "who has .12?", color: "#1c7ed6"}
      - {from: sw1, to: r1, label: "who has .12?", color: "#1c7ed6"}
  - caption: "pc2 owns 192.168.10.12, so it answers with a unicast ARP reply carrying its MAC. pc1 stores the answer in its ARP cache."
    send:
      - path: [pc2, sw1, pc1]
        label: "ARP: .12 is at aa:c1:…"
        color: "#2b8a3e"
        pdu: {proto: ARP Reply, Sender IP: 192.168.10.12, Sender MAC: "pc2's MAC (aa:c1:…)", Target IP: 192.168.10.11}
        tag: [Sender IP, Sender MAC]
  - caption: "Now pc1 can fill in the frame: destination MAC pc2's, destination IP 192.168.10.12. The echo request goes out, and sw1 sends it to pc2 alone."
    send:
      - path: [pc1, sw1, pc2]
        label: "ICMP echo"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Destination MAC: pc2's MAC, Source IP: 192.168.10.11, Destination IP: 192.168.10.12}
        tag: [Destination MAC, Destination IP]
```

### See it

`pc1` reaches `pc2` fine, but not the server. Run **pc1 pings pc2 (same LAN)** and **pc1 pings the
server (another LAN)** from the **Tests** panel, or:

```bash on:pc1
ping -c2 192.168.10.12
ping -c2 192.168.20.10
ip route
ip neigh
```

**Predict:** `pc1` reaches its neighbor but nothing beyond LAN A. Which of the two decisions
above is going wrong?

Now capture on the `pc1`–`sw1` link with the filter `arp` and ping the server again.

**Task 2.** Make `pc1` reach the server.

### What happened

The capture showed `pc1` asking the same question again and again, with no answer:

```text
aa:c1:ab:5e:37:36 > ff:ff:ff:ff:ff:ff, ARP, Request who-has 192.168.10.254 tell 192.168.10.11
aa:c1:ab:5e:37:36 > ff:ff:ff:ff:ff:ff, ARP, Request who-has 192.168.10.254 tell 192.168.10.11
```

`pc1`'s gateway was `192.168.10.254`, an address nobody on LAN A owns, and `ip neigh` showed it
`INCOMPLETE`. The near traffic worked because it never needs the gateway. So "my neighbors work
but nothing else does" points straight at the gateway.

#### Measured: how long a host keeps asking

<!-- only: srl -->
We timed it in this lab (Dec 2026) with one `ping -c1 -W6 192.168.20.10` on `pc1`, the gateway
still wrong. Linux sent exactly **three** ARP requests for `192.168.10.254`, about 1.02 s apart.
`ip neigh` showed the entry `INCOMPLETE` the whole time. About 3 s after the ping started, the entry
turned `FAILED` and `ping` printed:
<!-- /only -->
<!-- only: frr -->
The retry count and timing below are set by `pc1`'s Linux kernel, not by the router. Nobody
answers, so `r1` never gets a say.

We timed it in the SR Linux version of this lab (Dec 2026). There, `pc1` is the same Linux host with
the same configuration as here. We ran one `ping -c1 -W6 192.168.20.10` on `pc1`, the gateway still
wrong. Linux sent exactly **three** ARP requests for `192.168.10.254`, about 1.02 s apart. `ip neigh`
showed the entry `INCOMPLETE` the whole time. About 3 s after the ping started, the entry turned
`FAILED` and `ping` printed:
<!-- /only -->

```text
From 192.168.10.11 icmp_seq=1 Destination Host Unreachable
```

Look at who it's from: `192.168.10.11`, `pc1` itself. No router sent that message. When the ARP
attempts run out, the kernel drops the packets it was holding for that neighbor. It reports "host
unreachable" back to the sending program. In the kernel source, `arp_error_report()` in
`net/ipv4/arp.c` calls the route's link-failure handler. That handler sends an Internet Control
Message Protocol (ICMP) Destination Unreachable, code Host Unreachable.

The three tries and the 1 s spacing are two per-interface settings, both at their defaults here:

| Setting | `pc1`'s value | Meaning (arp(7)) |
|---|---|---|
| `net.ipv4.neigh.eth1.mcast_solicit` | `3` | broadcast ARP requests before the entry is marked unreachable |
| `net.ipv4.neigh.eth1.retrans_time_ms` | `1000` | wait between requests |

So a wrong gateway costs each new conversation 3 s before the program hears anything. On Linux,
`Destination Host Unreachable` *from the host's own address* points at ARP on its own LAN.

Step through that measured timeline. Live mode shows whatever ARP crosses `pc1`'s link while you
ping.

```show
title: "pc1's ARP for a gateway that isn't there"
text: "Simulate replays one ping with the gateway still set to 192.168.10.254, timed as we measured it. Live shows ARP on pc1's link."
live: {link: "pc1:eth1", filter: "arp", label: "ARP", color: "#1c7ed6"}
tables:
  "pc1: ip neigh 192.168.10.254":
    columns: [time, state]
    rows: []
simulate:
  - caption: "ping queues its packet and asks ARP for the gateway's MAC. First request, broadcast to all of LAN A."
    send: [{path: [pc1, sw1, r1], label: "who has .10.254? (1)", color: "#1c7ed6", drop: "nobody owns .254", pdu: {proto: ARP Request, Destination MAC: "ff:ff:ff:ff:ff:ff", Sender IP: 192.168.10.11, Target IP: 192.168.10.254}, tag: [Target IP]}]
    tables: {"pc1: ip neigh 192.168.10.254": {set: [["0 s", INCOMPLETE]]}}
  - caption: "No answer after retrans_time_ms (1000 ms), so a second request."
    send: [{path: [pc1, sw1, r1], label: "who has .10.254? (2)", color: "#1c7ed6", drop: "no answer"}]
    tables: {"pc1: ip neigh 192.168.10.254": {set: [["1 s", INCOMPLETE]]}}
  - caption: "A third, the last one mcast_solicit (3) allows."
    send: [{path: [pc1, sw1, r1], label: "who has .10.254? (3)", color: "#1c7ed6", drop: "no answer"}]
    tables: {"pc1: ip neigh 192.168.10.254": {set: [["2 s", INCOMPLETE]]}}
  - caption: "About 3 s in, the entry turns FAILED. The kernel drops the queued echo request and ping prints Destination Host Unreachable, from pc1's own address."
    ports: {pc1:eth1: {text: "Host Unreachable", tone: bad}}
    tables: {"pc1: ip neigh 192.168.10.254": {set: [["3 s", FAILED]]}}
```

<!-- only: srl -->
Every one of those requests had the same 28 bytes after the 14-byte Ethernet header:
<!-- /only -->
<!-- only: frr -->
Every one of those requests had the same 28 bytes after the 14-byte Ethernet header. They were
recorded in that same run. The source MAC `aa:c1:ab:a7:95:67` is `pc1`'s from that deployment. Yours
will differ, since the container's MAC changes from one deployment to the next:
<!-- /only -->

```text
0x0000:  ffff ffff ffff aac1 aba7 9567 0806 0001
0x0010:  0800 0604 0001 aac1 aba7 9567 c0a8 0a0b
0x0020:  0000 0000 0000 c0a8 0afe
```

```figure
type: header
title: "pc1's ARP request for its gateway, as captured (28 bytes after the Ethernet header)"
fields:
  - {name: Hardware Type, bits: 16, value: 1, about: "Ethernet"}
  - {name: Protocol Type, bits: 16, value: "0x0800", about: "IPv4, the same number as Ethernet's EtherType for IPv4"}
  - {name: HW Addr Length, bits: 8, value: 6}
  - {name: Proto Addr Length, bits: 8, value: 4}
  - {name: Operation, bits: 16, value: 1, highlight: true, about: "1 = request, 2 = reply"}
  - {name: Sender MAC, bits: 48, value: "aa:c1:ab:a7:95:67", about: "pc1"}
  - {name: Sender IP, bits: 32, value: "192.168.10.11", about: "c0a8 0a0b"}
  - {name: Target MAC, bits: 48, value: "00:00:00:00:00:00", about: "Unknown: that's the question"}
  - {name: Target IP, bits: 32, value: "192.168.10.254", highlight: true, about: "c0a8 0afe, the wrong gateway"}
```

<!-- only: srl -->
After Task 2, the same capture showed the request for `192.168.10.1` and, 2 ms later, `r1`'s reply:
<!-- /only -->
<!-- only: frr -->
After Task 2, the same capture shows the request for `192.168.10.1` and then `r1`'s reply:
<!-- /only -->

| Field | Value |
|---|---|
| Operation | `2` (reply) |
<!-- only: srl -->
| Sender | `1a:aa:04:ff:00:01` / `192.168.10.1` (`r1`) |
<!-- /only -->
<!-- only: frr -->
| Sender | `r1`'s `eth1` MAC and `192.168.10.1` |
<!-- /only -->
| Target | `pc1`'s MAC and address |

<!-- only: srl -->
The reply arrived as a 60-byte frame, not 42. That's the 28-byte ARP message plus 18 zero bytes of
padding, up to Ethernet's 46-byte minimum payload (RFC 894). `pc1`'s requests show up as 42 bytes
because the capture runs on `pc1` itself, before anything pads them.
<!-- /only -->
<!-- only: frr -->
Here it is, measured in this lab with `ping -c1 192.168.20.10` on `pc1` and the capture running on
`pc1`'s `eth1`. Your MAC addresses will differ, since they are assigned at each start:
<!-- /only -->

<!-- only: srl -->
The first echo reply came back with `ttl=63`. The server sent it with 64 and `r1` subtracted 1:
one router on the way.
<!-- /only -->
<!-- only: frr -->
```
pc1# tcpdump -lnni eth1 -e arp or icmp
04:24:25.887030 aa:c1:ab:88:72:fa > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.10.1 tell 192.168.10.11, length 28
04:24:25.887093 aa:c1:ab:ce:c1:46 > aa:c1:ab:88:72:fa, ethertype ARP (0x0806), length 42: Reply 192.168.10.1 is-at aa:c1:ab:ce:c1:46, length 28
04:24:25.887096 aa:c1:ab:88:72:fa > aa:c1:ab:ce:c1:46, ethertype IPv4 (0x0800), length 98: 192.168.10.11 > 192.168.20.10: ICMP echo request, id 5231, seq 1, length 64
04:24:25.887152 aa:c1:ab:ce:c1:46 > aa:c1:ab:88:72:fa, ethertype IPv4 (0x0800), length 98: 192.168.20.10 > 192.168.10.11: ICMP echo reply, id 5231, seq 1, length 64
pc1# ping -c1 192.168.20.10
64 bytes from 192.168.20.10: icmp_seq=1 ttl=63 time=0.154 ms
```
<!-- /only -->

<!-- only: frr -->
`r1`'s reply came back 63 microseconds after the request (`.887030` to `.887093`), from `r1`'s
`eth1` MAC `aa:c1:ab:ce:c1:46`. The echo request went to that MAC straight after.

Ethernet requires at least 46 bytes of payload, and the 28-byte ARP message is shorter. So a sender
on a real wire pads the frame with zero bytes (RFC 894). On this lab's virtual links nothing pads
it. Both the request and `r1`'s reply show as bare 42-byte frames: 14 bytes of Ethernet header plus
28 of ARP. (The capture leaves out the 4-byte frame check sequence.)

The echo reply's `ttl=63` is the server's 64 minus one for `r1`, the single router on the path.
<!-- /only -->

```show
title: pc1's gateway before and after Task 2
text: pc1 pings the server, first with its gateway set to 192.168.10.254, then with 192.168.10.1.
simplifies: The flood of each ARP request out every sw1 port is shown as one frame to r1; pc2 and pc3 also hear it and ignore it.
tables:
  "pc1: ip neigh":
    columns: [address, MAC, state]
    rows: []
simulate:
  - caption: The server is far, so pc1 needs its gateway's MAC. It broadcasts who has 192.168.10.254, but no device on LAN A owns that address.
    send: [{path: [pc1, sw1, r1], label: "ARP who has .10.254?", color: "#1c7ed6", drop: nobody owns .254}]
    tables: {"pc1: ip neigh": {set: [[192.168.10.254, "-", INCOMPLETE]]}}
  - caption: pc1 asks again and again with no answer, and the ping never leaves. Pings to pc2 still work, because near traffic never uses the gateway.
    send: [{path: [pc1, sw1, r1], label: "ARP who has .10.254?", color: "#1c7ed6", drop: no answer}]
    tables: {"pc1: ip neigh": {set: [[192.168.10.254, "-", FAILED]]}}
  - caption: With the gateway set to 192.168.10.1, the ARP request reaches its owner, r1, which replies with its MAC.
    send:
      - {path: [pc1, sw1, r1], label: "ARP who has .10.1?", color: "#1c7ed6"}
      - {path: [r1, sw1, pc1], label: ".10.1 is at r1's MAC", color: "#2b8a3e", at: 1.4}
    tables: {"pc1: ip neigh": {set: [[192.168.10.1, "r1's MAC", REACHABLE]]}}
  - caption: The ping goes in a frame addressed to r1's MAC, with the server's IP as destination, and the reply comes back.
    send:
      - {path: [pc1, sw1, r1, server], label: "echo dst .20.10", color: "#e8590c"}
      - {path: [server, r1, sw1, pc1], label: echo reply, color: "#c2255c", at: 2.1}
```

```quiz
question: "pc1 reached pc2 even while its gateway was wrong. Why?"
choices:
  - text: "pc2 is near (same /24), so pc1 ARPs for pc2 itself and never uses the gateway"
    correct: true
    why: "The gateway is only the next hop for far destinations. Near traffic goes straight across the LAN."
  - text: "sw1 forwarded the ping using its own gateway"
    why: "sw1 is a switch with no IP settings; it only forwards frames by MAC."
  - text: "pc2 answered on the gateway's behalf"
    why: "pc2 only answers ARP for its own address, 192.168.10.12."
```

```quiz
question: "A capture shows a host repeatedly asking ARP who has 192.168.10.254, with no reply. What is most likely wrong?"
choices:
  - text: "The host's default gateway points at an address nobody owns"
    correct: true
    why: "A host only ARPs for its gateway when sending something far. Unanswered requests for that address mean the gateway setting is wrong."
  - text: "The host's mask is too long"
    why: "A wrong mask makes the host ARP for the far destination itself, not for a gateway address."
  - text: "The switch is blocking broadcasts"
    why: "Then pings to neighbors would fail too, since they also need ARP."
```

## Part 3 — When the mask is wrong

### The idea

The prefix length is how a host decides near or far. Get it wrong and the host makes the wrong
decision, even with a perfect gateway.

**Predict:** `pc2` has the right gateway (`192.168.10.1`), but it can't reach the server either.
Compare its address with `pc1`'s:

```bash on:pc2
ip -br addr show eth1
ip route
```

<!-- only: srl -->
```text
eth1@if10051     UP             192.168.10.12/16 fe80::a8c1:abff:fe61:93a2/64 
default via 192.168.10.1 dev eth1 
172.20.20.0/24 dev eth0 proto kernel scope link src 172.20.20.4 
192.168.0.0/16 dev eth1 proto kernel scope link src 192.168.10.12
```
<!-- /only -->
<!-- only: frr -->
```text
eth1@if10592     UP             192.168.10.12/16 fe80::a8c1:abff:feb4:d29a/64 
default via 192.168.10.1 dev eth1 
172.20.20.0/24 dev eth0 proto kernel scope link src 172.20.20.23 
192.168.0.0/16 dev eth1 proto kernel scope link src 192.168.10.12
```
<!-- /only -->

Capture `arp` on the `pc2`–`sw1` link and run **pc2 pings the server** from the Tests panel.

**Task 3.** Make `pc2` reach the server, with a subnet that matches the rest of LAN A.

### What happened

With `/16`, `pc2` believed every `192.168.x.x` address was on its own LAN. The server,
`192.168.20.10`, fitted, so `pc2` treated it as *near* and broadcast ARP for the server itself:

```text
aa:c1:ab:c3:30:e1 > ff:ff:ff:ff:ff:ff, ARP, Request who-has 192.168.20.10 tell 192.168.10.12
```

The server is on a different LAN, so it never heard the question. Compare the two captures:

- `pc1` asked for its **gateway** and got no answer.
- `pc2` asked for the **server** and got no answer.

That one difference tells you which setting is wrong.
<!-- only: srl -->

`ip route get` shows the same decision without sending anything. On `pc2`, before and after Task 3:

```text
192.168.20.10 dev eth1 src 192.168.10.12
192.168.20.10 via 192.168.10.1 dev eth1 src 192.168.10.12
```

The first line, with `/16`, has no `via`: the kernel treats the server as being on the wire. The
second, with `/24`, hands it to the gateway.

With `/16`, `ping` printed `Destination Host Unreachable` from `192.168.10.12`, `pc2` itself. Then
`ip neigh` listed `192.168.20.10 FAILED`. A neighbor entry for an address on another LAN is the
giveaway.
<!-- /only -->

<details class="deeper"><summary>Going deeper: a mask that's too long</summary>

`pc2`'s mask was too **short**: `/16` made its LAN look bigger than it is. A mask that's too
**long** fails differently. Take a host at `192.168.10.200` given `/25` instead of `/24`. Its
connected route becomes `192.168.10.128/25` (`.128`–`.255`), so it now thinks `pc1` at `.11` is far
away.

- Its gateway `192.168.10.1` is outside `192.168.10.128/25`, so Linux refuses the default route.
  The host can reach `.129`–`.254` and nothing else.
- If a gateway had been accepted, traffic for `.11` would go to the router and come back on the same
  LAN. A router that sees this sends an ICMP Redirect, "send it directly next time" (RFC 1122
  §3.2.2.2, RFC 1812 §5.2.7.2).

| Mask is | The host thinks | What you see |
|---|---|---|
| too short (`/16` for a `/24` LAN) | far hosts are near | ARP requests for remote addresses, no answer |
| too long (`/25` for a `/24` LAN) | near hosts are far | gateway refused, or traffic hairpins through the router |

Both show up in `ip route` straight away: compare the connected route with the LAN's real prefix.

</details>

```mermaid
sequenceDiagram
  participant P as pc2 (/16)
  participant S as sw1
  participant R as r1
  Note over P: thinks .20.10 is near
  P->>S: ARP: who has .20.10?
  S->>R: ARP: who has .20.10?
  Note over R: not my address — silent
```

```show
title: pc2's mask before and after Task 3
text: pc2 pings the server, first as 192.168.10.12/16, then as 192.168.10.12/24.
simplifies: The ARP flood out the other sw1 ports is shown as one frame to r1.
tables:
  "pc2: decision for 192.168.20.10":
    columns: [mask, connected route, verdict, ARPs for]
    rows: []
simulate:
  - caption: With /16, pc2's connected route is 192.168.0.0/16, and 192.168.20.10 fits inside it. pc2 decides the server is near and ARPs for the server itself.
    tables: {"pc2: decision for 192.168.20.10": {set: [[/16, 192.168.0.0/16, near, 192.168.20.10]]}}
    send: [{path: [pc2, sw1, r1], label: "ARP who has .20.10?", color: "#1c7ed6"}]
  - caption: r1 receives the broadcast, but 192.168.20.10 isn't r1's own address, and it doesn't answer for others. The server, on another LAN, never hears it.
    send: [{path: [pc2, sw1, r1], label: "ARP who has .20.10?", color: "#1c7ed6", drop: not my address}]
  - caption: With /24, the connected route is 192.168.10.0/24. The server no longer fits, so it's far, and pc2 ARPs for its gateway 192.168.10.1 instead.
    tables: {"pc2: decision for 192.168.20.10": {set: [[/24, 192.168.10.0/24, far, 192.168.10.1]]}}
    send:
      - {path: [pc2, sw1, r1], label: "ARP who has .10.1?", color: "#1c7ed6"}
      - {path: [r1, sw1, pc2], label: ".10.1 is at r1's MAC", color: "#2b8a3e", at: 1.4}
  - caption: The ping goes via r1 and the reply comes back.
    send:
      - {path: [pc2, sw1, r1, server], label: "echo dst .20.10", color: "#e8590c"}
      - {path: [server, r1, sw1, pc2], label: echo reply, color: "#c2255c", at: 2.1}
```

```quiz
question: "pc1's capture showed ARP for 192.168.10.254; pc2's showed ARP for 192.168.20.10. What does pc2's capture tell you?"
choices:
  - text: "pc2 thinks the server is near, so its mask is too short"
    correct: true
    why: "A host only ARPs for a far address when its prefix makes that address look local. A /16 swallows 192.168.20.x."
  - text: "pc2's gateway is wrong"
    why: "A wrong gateway shows up as ARP for the gateway's address, as in pc1's capture."
  - text: "The server is switched off"
    why: "Even with the server on, it's on another LAN and could never hear pc2's broadcast."
```

```quiz
question: "pc2 is 192.168.10.12/16. Which destination does it still reach correctly?"
choices:
  - text: "pc1, 192.168.10.11"
    correct: true
    why: "pc1 really is on LAN A, so treating it as near is right. The wrong mask only hurts addresses outside 192.168.10.0/24 but inside 192.168.0.0/16."
  - text: "The server, 192.168.20.10"
    why: "That's exactly what breaks: /16 makes the server look near."
  - text: "labc's LAN, 192.168.30.0/26"
    why: "192.168.30.x is also inside 192.168.0.0/16, so pc2 would wrongly ARP for it too."
```

## Part 4 — Subnetting by hand

### The idea

Subnetting means cutting a block of addresses into smaller subnets. A longer prefix leaves fewer
host bits, so a smaller block:

| Prefix | Mask | Addresses in the block | Usable hosts |
|---|---|---|---|
| /24 | 255.255.255.0 | 256 | 254 |
| /25 | 255.255.255.128 | 128 | 126 |
| /26 | 255.255.255.192 | 64 | 62 |
| /27 | 255.255.255.224 | 32 | 30 |
| /30 | 255.255.255.252 | 4 | 2 |

Here is one `/24` cut into four `/26` blocks of equal size. LAN C is the first:

```mermaid
block-beta
  columns 4
  A["1st /26<br/>LAN C"] B["2nd /26"] C["3rd /26"] D["4th /26"]
  N["192.168.30.0/24"]:4
```

Each block starts at a multiple of its size. The first address names the network, the last is the
broadcast, and everything between is usable. Two are always lost, which is why a `/26` holds 62
hosts, not 64.

### Working out a subnet, step by step

Subnetting questions all come down to the same four steps. Here they are for `10.1.1.70/27`, an
address from no particular network:

1. **Block size.** A `/27` leaves 32 − 27 = 5 host bits, and 5 bits count 2 × 2 × 2 × 2 × 2 = 32
   addresses. Or use the table above: a `/27` is 32 addresses.
2. **Where blocks start.** Blocks start at multiples of the block size in the last number: `.0`,
   `.32`, `.64`, `.96`, `.128` and so on.
3. **Which block holds the address.** `70` lies between `64` and `96`, so the network is
   `10.1.1.64/27`.
4. **The ends.** The broadcast is the last address before the next block: `.96` − 1 = `.95`.
   Hosts are everything between: `10.1.1.65` to `10.1.1.94`.

The same steps work for any prefix. Once the block size is bigger than 256 (shorter than `/24`),
the same counting happens in the third number instead of the fourth.

**Predict:** LAN C is `192.168.30.0/26`. Before you look anything up, what is its broadcast
address, and what is its last usable address?

**Task 4.** Configure `labc` with **the last usable address** of LAN C, the right prefix length,
and `r1` (`192.168.30.1`) as its gateway. Then ping the server from `labc`.

### What happened

A `/26` block holds 64 addresses, so LAN C runs from `192.168.30.0` to `192.168.30.63`. The network
is `.0`, the broadcast is `.63`, and the hosts are `.1` to `.62`. `r1` took the first usable address,
`labc` the last.

The next `/26`, `192.168.30.64/26`, starts right after. Laying subnets end to end like this is how a
network plan fits many LANs into one block without overlap.

<!-- only: srl -->
```show
title: Working out LAN C, and labc using it
text: The four steps on 192.168.30.0/26, then labc on the last usable address.
simplifies: The steps are slowed down; labc's ARP for its gateway is left out.
tables:
  "LAN C, 192.168.30.0/26":
    columns: [step, result]
    rows: []
simulate:
  - caption: "Block size: 32 − 26 = 6 host bits, 2⁶ = 64 addresses."
    tables: {"LAN C, 192.168.30.0/26": {set: [[block, 64 addresses]]}}
  - caption: "The block starts at .0, so it ends at .63. The network is .0 and the broadcast .63."
    tables: {"LAN C, 192.168.30.0/26": {set: [[network, 192.168.30.0], [broadcast, 192.168.30.63]]}}
  - caption: "Usable hosts are .1 to .62. r1 has the first (.1); labc takes the last (.62) with /26 and gateway .1."
    tables: {"LAN C, 192.168.30.0/26": {set: [[usable, .1 to .62]]}}
    ports: {labc:eth1: {text: .62/26, tone: ok}, r1:e1-3: {text: .1/26, tone: ok}}
  - caption: The server is far for labc, so the ping goes to r1 and on to the server LAN.
    send:
      - {path: [labc, r1, server], label: "echo dst .20.10", color: "#e8590c"}
      - {path: [server, r1, labc], label: echo reply, color: "#c2255c", at: 1.4}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Working out LAN C, and labc using it
text: The four steps on 192.168.30.0/26, then labc on the last usable address.
simplifies: The steps are slowed down; labc's ARP for its gateway is left out.
tables:
  "LAN C, 192.168.30.0/26":
    columns: [step, result]
    rows: []
simulate:
  - caption: "Block size: 32 − 26 = 6 host bits, 2⁶ = 64 addresses."
    tables: {"LAN C, 192.168.30.0/26": {set: [[block, 64 addresses]]}}
  - caption: "The block starts at .0, so it ends at .63. The network is .0 and the broadcast .63."
    tables: {"LAN C, 192.168.30.0/26": {set: [[network, 192.168.30.0], [broadcast, 192.168.30.63]]}}
  - caption: "Usable hosts are .1 to .62. r1 has the first (.1); labc takes the last (.62) with /26 and gateway .1."
    tables: {"LAN C, 192.168.30.0/26": {set: [[usable, .1 to .62]]}}
    ports: {labc:eth1: {text: .62/26, tone: ok}, r1:eth3: {text: .1/26, tone: ok}}
  - caption: The server is far for labc, so the ping goes to r1 and on to the server LAN.
    send:
      - {path: [labc, r1, server], label: "echo dst .20.10", color: "#e8590c"}
      - {path: [server, r1, labc], label: echo reply, color: "#c2255c", at: 1.4}
```
<!-- /only -->

```quiz
question: "Why can't labc use 192.168.30.63?"
choices:
  - text: "It's LAN C's broadcast address: every host bit is 1, so it means everyone on the subnet"
    correct: true
    why: "In a /26 starting at .0, .63 is the last address, reserved for broadcast. The last usable one is .62."
  - text: "Because r1 already uses it"
    why: "r1 uses .1, the first usable address."
  - text: "Addresses above .50 belong to the next subnet"
    why: "The next /26 starts at .64; everything up to .63 is LAN C."
```

### What if two hosts use the same address?

Someone typing an address by hand can pick one that's already taken. Then both hosts answer ARP,
and traffic goes to whichever answered last. Before using an address, you can ask the LAN whether
it's free:

```bash on:pc3
arping -D -c2 -I eth1 192.168.10.11
arping -D -c2 -I eth1 192.168.10.99
```

```text
Unicast reply from 192.168.10.11 [AA:C1:AB:5E:37:36]  0.550ms
Received 1 response(s)
...
Received 0 response(s)
```

`.11` answered, so it's in use (by `pc1`), while `.99` is free. That's **duplicate address
detection**: an RFC 5227 ARP Probe, sent from `0.0.0.0` so it doesn't disturb existing caches.

Dynamic Host Configuration Protocol (DHCP) clients are told to make the same check before using an
address they're offered (RFC 2131 §3.1, step 5). Servers are advised to check too (§3.1, step 2), and
dnsmasq, for one, pings an address before offering it by default.

<!-- only: srl -->
The next lab (`basics-ethernet-arp`) looks inside Ethernet frames and ARP in
detail, and `basics-dhcp` hands out addresses automatically.
<!-- /only -->
<!-- only: frr -->
The next lab (`basics-ethernet-arp-frr`) looks inside Ethernet frames and ARP in
detail, and `basics-dhcp-frr` hands out addresses automatically.
<!-- /only -->

<details class="deeper"><summary>Going deeper: Address Conflict Detection step by step</summary>

RFC 5227 turns "ask whether it's free" into a short, timed procedure. The constants are in §1.1:

1. **Wait** a random 0–1 second (`PROBE_WAIT`), so hosts that boot together don't probe together.
2. **Probe** three times (`PROBE_NUM`), 1–2 seconds apart. Each ARP Probe has Sender Protocol
   Address `0.0.0.0`, Sender Hardware Address = the host's own MAC, and Target Protocol Address =
   the candidate address. A sender address of zero means "I don't own an address yet", so nobody
   caches it.
3. **Listen.** Any ARP packet whose sender is the candidate address, or another host's probe for the
   same address, means a conflict: pick another address.
4. **Announce** twice (`ANNOUNCE_NUM`), 2 seconds apart: a gratuitous ARP with sender and target both
   set to the new address, so every cache on the LAN updates.

Detection keeps going after that. If a host later sees another host claiming its address, one allowed
response (RFC 5227 §2.4) is to defend once by announcing again. If a second conflict arrives
within 10 seconds (`DEFEND_INTERVAL`), it must stop using the address.

`arping -D` does step 2 only: it sends the probes and reports any reply. It doesn't announce. The
IPv6 equivalent, Duplicate Address Detection, applies to all unicast addresses on an IPv6 host
(RFC 4862 §5.4). RFC 5227 itself calls the IPv4 procedure Address Conflict Detection, and the older
name "duplicate address detection" is still used for it, as in arping -D.

</details>

```show
title: Checking an address before using it
text: pc3 runs arping -D for 192.168.10.11, then for 192.168.10.99.
simplifies: Two probes are sent each time; one is shown. The flood out the other ports is shown as one frame.
simulate:
  - caption: "pc3 broadcasts an ARP Probe: who has 192.168.10.11, with sender address 0.0.0.0 so no host's cache changes."
    send: [{path: [pc3, sw1, pc1], label: "Probe .11? SPA 0.0.0.0", color: "#1c7ed6"}]
  - caption: pc1 owns .11 and replies, so the address is taken. arping reports 1 response.
    send: [{path: [pc1, sw1, pc3], label: ".11 is at pc1's MAC", color: "#2b8a3e"}]
    ports: {pc3:eth1: {text: ".11 in use", tone: warn}}
  - caption: "The probe for .99 reaches every host on LAN A, and nobody owns it, so there's no reply: 0 responses, the address is free."
    send: [{path: [pc3, sw1, r1], label: "Probe .99? SPA 0.0.0.0", color: "#1c7ed6", drop: nobody owns .99}]
    ports: {pc3:eth1: {text: ".99 free", tone: ok}}
```

<!-- only: srl -->
```show
title: What arping -D prints
text: The same two checks on pc3, as arping reports them.
simplifies: From the lab's own run, trimmed to the reply and the count as the README prints them.
scene: {type: terminal, host: "root@pc3", prompt: "#", from: "basics-ipv4-addressing: arping -D on pc3 (pyite/host)"}
simulate:
  - caption: "Someone answers for 192.168.10.11, and says who: pc1's MAC. The address is taken, so pc3 must not use it."
    run:
      cmd: arping -D -c2 -I eth1 192.168.10.11
      out: |
        Unicast reply from 192.168.10.11 [AA:C1:AB:5E:37:36]  0.550ms
        Received 1 response(s)
      hl: {"Received 1 response(s)": warn, "AA:C1:AB:5E:37:36": info}
  - caption: No one answers for 192.168.10.99. Zero responses means the address is free.
    run:
      cmd: arping -D -c2 -I eth1 192.168.10.99
      out: "Received 0 response(s)"
      hl: {"Received 0 response(s)": ok}
```

<!-- /only -->
```quiz
question: "Why does an ARP Probe use 0.0.0.0 as its sender address?"
choices:
  - text: "So other hosts don't overwrite their cache entry for the address being checked, in case it really belongs to someone else"
    correct: true
    why: "A normal request carries the sender's IP and MAC, which listeners record. Sending from 0.0.0.0 asks without claiming anything."
  - text: "Because pc3 has no MAC address yet"
    why: "pc3 has a MAC; it's the IP address it hasn't confirmed."
  - text: "0.0.0.0 is the broadcast address"
    why: "IPv4's limited broadcast is 255.255.255.255; 0.0.0.0 means 'no address yet'."
```

## Implementation notes

- `sw1` is a Linux bridge: one virtual switch joining four cables. It needs no addresses, because
  a switch forwards frames by MAC address and never looks at IP. The switching module explains how
  it learns where each MAC lives.
- The hosts are Linux, so the commands are `ip addr` and `ip route`. Windows (`ipconfig`, `route
  print`) and macOS (`ifconfig`, `netstat -rn`) show the same two facts: address with prefix, and
  default gateway.
- `r1` replies to ARP only for its own addresses. Some routers can answer for addresses behind
<!-- only: srl -->
  them ("proxy ARP"), which can hide a wrong mask. r1 isn't configured to do so here.
<!-- /only -->
<!-- only: frr -->
  them ("proxy ARP"), which can hide a wrong mask. `r1` runs FRR, which leaves ARP to the Linux
  kernel, and the kernel only does that when `net.ipv4.conf.<interface>.proxy_arp` is `1`. It's `0`
  here, the default.
<!-- /only -->

## Summary

- The prefix length says how many leading bits of an address name the network. Two addresses share
  a subnet only if keeping those bits gives the same network address for both.
- Every ordinary subnet reserves two addresses: the first names the network, and the last is the
  broadcast.
- Giving an interface an address adds a connected route for its own subnet. A default gateway adds
  the route for everything else, and it must lie inside that subnet.
- A near destination gets the frame directly, and a far one goes to the gateway. ARP finds the MAC
  address in both cases.
- A wrong gateway shows up as unanswered ARP requests for the gateway's address: near traffic
  works and far traffic fails.
- A mask that is too short makes a far server look near, so the host sends ARP requests for the
  server itself and gets no answer.
- To work out a subnet, find the block size, list where the blocks start, find the block that
  holds the address, then read off its two ends.
- In this lab you addressed pc3, corrected the gateway on pc1 and the mask on pc2, and gave labc
  the last usable address of LAN C.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Prefix length | The number after the slash: how many leading bits name the network | Prefixes, masks and the two reserved addresses |
| Subnet mask | The same split written as a 1 for each network bit and a 0 for each host bit | Prefixes, masks and the two reserved addresses |
| Network address | The address with every host bit 0; it names the subnet itself | Prefixes, masks and the two reserved addresses |
| Directed broadcast | The address with every host bit 1; it reaches every host on the subnet | Prefixes, masks and the two reserved addresses |
| Private address | An address from the RFC 1918 blocks, which are not routed on the public Internet | Prefixes, masks and the two reserved addresses |
| Connected route | The route the kernel adds for the subnet of an interface's own address | Host routing: connected routes and the default gateway |
| Default gateway | The router on the host's own subnet that takes everything for other networks | Part 2 — Near or far? |
| Longest matching prefix | The rule for choosing between routes: the most specific match wins | Host routing: connected routes and the default gateway |
| ARP (Address Resolution Protocol) | Translates an IPv4 address on the local LAN into a MAC address | ARP, neighbor states and Address Conflict Detection |
| Block size | How many addresses a prefix covers; blocks start at multiples of it | Part 4 — Subnetting by hand |
| Address Conflict Detection (ACD) | Checking with ARP Probes that nobody else has an address before using it | ARP, neighbor states and Address Conflict Detection |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check basics-ipv4-addressing
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check basics-ipv4-addressing-frr
```
<!-- /only -->

## Further consideration

1. `pc2`'s `/16` mask broke its traffic to the server. What would the same mistake do to traffic
   from the server *to* `pc2`, and why is the failure one-sided?
2. A router with proxy ARP turned on would have "fixed" `pc2` without anyone noticing. Why might
   that be a bad thing in a real network?
3. You're given `10.20.0.0/22` for four LANs of 200 hosts each. Lay out the subnets. What's left
   for point-to-point links between routers, which need only two addresses?
4. Why does every subnet "waste" two addresses, and why does a `/31` (RFC 3021) get away without
   doing so on a link between two routers?

## Reference

- [RFC 791 §2.3](https://www.rfc-editor.org/rfc/rfc791.html#section-2.3): IPv4 addresses (Part 1)
- [RFC 4632](https://www.rfc-editor.org/rfc/rfc4632.html): CIDR, prefix lengths and aggregation (Concepts, Parts 1 and 4)
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html): private address space (Concepts, Part 1)
<!-- only: srl -->
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP (Concepts, Parts 2 and 3); packet fields and opcodes 1 (request) and 2 (reply) (Part 2 figure)
<!-- /only -->
<!-- only: frr -->
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP (Concepts, Parts 2 and 3)
<!-- /only -->
- [RFC 1122](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.1.1): §3.3.1.1 and §3.3.1.2: how a host chooses between direct delivery and a default gateway (Concepts, Parts 2 and 3); §3.2.2.2: ICMP Redirect received by hosts (mask fold)
- [RFC 5227](https://www.rfc-editor.org/rfc/rfc5227.html#section-1.1): IPv4 address conflict detection (Concepts, Part 4); §1.1 and §2: the constants and the probe, announce and defend steps (Part 4 fold)
- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021.html): /31 prefixes on point-to-point links (Concepts, Further consideration)
- [RFC 2131 §3.1](https://www.rfc-editor.org/rfc/rfc2131.html#section-3.1): DHCP server and client address checks (Part 4)
- [RFC 4862 §5.4](https://www.rfc-editor.org/rfc/rfc4862.html#section-5.4): IPv6 Duplicate Address Detection (Part 4)
- [RFC 1812 §5.2.7.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.7.2): when a router sends ICMP Redirect (Part 3)
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `ip route get`, `onlink`, `src` (Part 1)
<!-- only: srl -->
- [dnsmasq(8), `--no-ping`](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): dnsmasq pings an address before offering it, by default (Part 4)
<!-- /only -->
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): `mcast_solicit` (default 3) and `retrans_time_ms` (default 1000) (Part 2)
- [Linux `net/ipv4/arp.c` and `net/ipv4/route.c`](https://github.com/torvalds/linux/blob/master/net/ipv4/arp.c): `arp_error_report()` calls `dst_link_failure()`; `ipv4_link_failure()` sends ICMP Host Unreachable to the local sender (Part 2)
- [RFC 894](https://www.rfc-editor.org/rfc/rfc894.html): Ethernet data padded with zero octets to the 46-octet minimum (Part 2)
<!-- only: srl -->
- Live output from this lab (Dec 2026): ARP and ICMP captures on `pc1:eth1` before and after Task 2; `ip neigh` every 0.5 s during a ping; neighbor sysctls on `pc1`; `ip route get` and ping on `pc2` before and after Task 3
<!-- /only -->
<!-- only: frr -->
- [dnsmasq(8), `--no-ping`](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): dnsmasq pings an address before offering it, by default (Part 4)
<!-- /only -->
- V. Fuller, T. Li, J. Yu and K. Varadhan, ["Classless Inter-Domain Routing (CIDR): an Address Assignment and Aggregation Strategy"](https://www.rfc-editor.org/rfc/rfc1519.html), RFC 1519, September 1993: the first CIDR specification, its authors and date (classes fold)
- [RFC 4632 §2, §3 and §4.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-2): the history of classful addressing, the Routing and Addressing group (November 1991) and its three problems; classless prefixes that follow the topology, meant to last three to five years (classes fold)
- Y. Rekhter, B. Moskowitz, D. Karrenberg, G. J. de Groot and E. Lear, ["Address Allocation for Private Internets"](https://www.rfc-editor.org/rfc/rfc1918.html), RFC 1918, February 1996: §1, the cost of renumbering between private and public; §2, the motivation, registries asking for more justification and hosts that don't need outside connectivity (Concepts, Part 1 fold)
