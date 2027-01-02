# Multicast basics

## Introduction

**What multicast is for.** Some traffic has one sender and many receivers: a live television channel on a provider's network, a stock
exchange's price feed, a classroom watching the same video, one software image pushed to a thousand
machines. This module builds the machinery that delivers it. This lesson comes first. It explains,
with no commands, the ideas that the labs then show you live.

**The host group.** In the early 1980s, a program that wanted to reach a group of machines had to send
a separate copy to each one. In December 1985, Steve Deering and D. R. Cheriton of Stanford University
named the two costs of that and proposed the host group (Request for Comments (RFC) 966). They had conferencing, replicated
databases and distributed computing in mind. Deering's RFC 1112 (August 1989) made it the Internet
standard.

**The MBone.** The first big test came in March 1992, at the Internet Engineering Task Force (IETF)
meeting in San Diego. Live audio of the general sessions and several working groups went out by IP
multicast to about 20 remote sites, and remote listeners could talk back to the room. A mesh of
multicast routers was set up for it, and the mesh was named the **MBone**, the multicast backbone. At
the November 1992 meeting, over 200 networks in 15 countries received the broadcast. Steve Deering,
Steve Casner and Van Jacobson are credited as its three principal creators. The card at the end of
the first section steps through that audiocast.

**Where it's used today.** Cisco's multicast guide lists video conferencing, corporate
communications, distance learning, and the distribution of software, stock quotes and news among
the applications that use it. CME Group describes its market data platform as a dual-feed, User
Datagram Protocol (UDP) multicast architecture. Inside data centers, Virtual Extensible Local Area Network
(VXLAN) can carry a virtual network's broadcast frames to an IP multicast group (RFC 7348 §4.2).
And on almost every local network, multicast works unseen: an IPv6 host joins a multicast group
for each of its addresses so that neighbors can find it (RFC 4861 §7.2.1), and names ending in
`.local` are looked up by multicast to `224.0.0.251` (RFC 6762 §3).

**Where this lesson fits.** This is the first lesson of the IP multicast module. The reading
`mcast-reading-group-membership` and the lab `mcast-igmp-mld` take the last hop, from hosts to
their router. `mcast-reading-pim-and-rpf`, `mcast-pim-sm` and `mcast-pim-ssm` build trees between
routers. `mcast-reading-rp-redundancy` and `mcast-anycast-rp-msdp` make the meeting point
redundant, and `mcast-troubleshooting` closes the module.

## Before you start

This lesson assumes three things the earlier modules teach:

- IPv4 and IPv6 addresses and prefixes, and how a router uses its routing table to pick the next hop
  (the routing module's first lesson).
- Media Access Control (MAC) addresses, and how the Address Resolution Protocol (ARP) finds one for a
  unicast address (the basics module).
- How a switch learns MAC addresses, floods what it doesn't know, and keeps Virtual Local Area
  Networks (VLANs) apart (the switching module's first lesson).

You don't need to know any multicast protocol.

## The problem: one sender, many receivers

Say a video server sends a 5 megabit-per-second stream to 200 viewers. With ordinary **unicast**,
one copy per receiver, it sends 200 copies, 1,000 megabits per second, and the first link out of the
server carries all of them. Every viewer you add costs the server and that link another copy.

**Broadcast** goes the other way: send once to everyone on the network segment. That is cheap for
the sender. But every machine receives the stream whether it wants it or not. And routers don't
forward broadcasts at all, so the stream never leaves the local network.

**Multicast** sits between the two. The sender sends **one** copy to a **group address**. The
network copies the packet only where the path forks towards receivers, and sends it only down
branches where someone has asked for it. Think of a newsletter: the publisher prints one master,
and the post office makes copies only for the streets with subscribers.

```mermaid
flowchart TD
  S["source:<br/>sends one copy"] --> R1["r1"]
  R1 --> R2["r2: copies here"]
  R2 --> H1["receiver h1"]
  R2 --> H2["receiver h2"]
  R1 -.->|"no receivers:<br/>nothing sent"| R3["r3"]
```

```show
title: Three viewers, one copy
text: Step through the same stream sent as unicast and as multicast.
simplifies: Three receivers and one stream; real networks have many more of both.
stage:
  nodes:
    src: {at: [40, 120], label: 10.0.1.10, kind: host}
    r1: {at: [230, 120]}
    r2: {at: [420, 50]}
    r3: {at: [420, 200]}
    h1: {at: [620, 10], kind: host}
    h2: {at: [620, 100], kind: host}
    h3: {at: [620, 200], label: not interested, kind: host}
  links: [src-r1, r1-r2, r1-r3, r2-h1, r2-h2, r3-h3]
tables:
  "copies on the src–r1 link":
    columns: [method, copies]
    rows: []
simulate:
  - caption: Unicast. src sends a separate copy to h1, h2 and h3, so the first link carries three copies, one per viewer, even though all three hold the same video.
    send:
      - {path: [src, r1, r2, h1], label: copy for h1, color: "#e8590c"}
      - {path: [src, r1, r2, h2], label: copy for h2, color: "#e8590c", at: 0.3}
      - {path: [src, r1, r3, h3], label: copy for h3, color: "#e8590c", at: 0.6}
    tables: {"copies on the src–r1 link": {set: [[unicast, "3"]]}}
  - caption: Multicast. Only h1 and h2 have asked for group 239.1.1.1. src sends one copy to the group.
    send:
      - {path: [src, r1], label: "to 239.1.1.1", color: "#2b8a3e", pdu: {proto: IPv4, Source: 10.0.1.10, Destination: 239.1.1.1}}
    tables: {"copies on the src–r1 link": {set: [[multicast, "1"]]}}
  - caption: r1 sends it only toward r2, where receivers are. r2 copies it once for each interested link. r3 gets nothing because h3 never asked.
    send:
      - {path: [r1, r2], label: "239.1.1.1", color: "#2b8a3e"}
      - {path: [r2, h1], label: copy, color: "#2b8a3e", at: 0.9}
      - {path: [r2, h2], label: copy, color: "#2b8a3e", at: 0.9}
    ports: {r1:r3: {text: no receivers, tone: muted}}
```

```quiz
question: "Twenty more viewers behind r2 join the same multicast stream. What changes on the src–r1 link?"
choices:
  - text: "Nothing: it still carries one copy"
    correct: true
    why: "The network copies only where the path forks; r2 makes the extra copies on its own links."
  - text: "It carries 22 copies, one per viewer"
    why: "That is unicast. Multicast sends one copy to the group address."
  - text: "src must join the group first"
    why: "A source doesn't need to be a member to send to a group."
```

### The host group model

The 1985 proposal for multicast on the Internet named two costs of sending a separate copy to each
receiver (RFC 966):

- The sender has to know every recipient's address in advance. So it can't use a group to *find* a
  service, such as a diskless workstation looking for a disk server.
- Identical copies cross the same links and routers again and again.

The answer was the **host group**: a set of zero or more hosts that share one IP address. **A
sender doesn't have to be a member, members join and leave at any time, and the network, not the
sender, makes the copies.** RFC 1112 made that the Internet standard in 1989, along with the first
version of the Internet Group Management Protocol (IGMP), which hosts use to join. Every lesson in
this module builds on that model. The Introduction tells where it came from, and this card replays
its first big test, the 1992 IETF audiocast.

```show
title: From one copy per listener to one copy per fork
text: Step through an IETF audio stream sent copy by copy, then to a host group.
simplifies: Three remote sites stand for the 20 of March 1992; the real MBone mesh had many more routers.
stage:
  nodes:
    ietf: {at: [40, 130], label: IETF room, kind: host}
    m1: {at: [240, 130], label: multicast router}
    m2: {at: [440, 50], label: multicast router}
    m3: {at: [440, 210], label: multicast router}
    s1: {at: [660, 10], label: site 1, kind: host}
    s2: {at: [660, 100], label: site 2, kind: host}
    s3: {at: [660, 210], label: site 3, kind: host}
  links: [ietf-m1, m1-m2, m1-m3, m2-s1, m2-s2, m3-s3]
tables:
  "copies leaving the IETF room":
    columns: [method, copies]
    rows: []
simulate:
  - caption: Before host groups, a sender reached a group by sending one copy per recipient. It had to know every address, and the copies crossed the same links again and again.
    send:
      - {path: [ietf, m1, m2, s1], label: copy for site 1, color: "#e8590c"}
      - {path: [ietf, m1, m2, s2], label: copy for site 2, color: "#e8590c", at: 0.3}
      - {path: [ietf, m1, m3, s3], label: copy for site 3, color: "#e8590c", at: 0.6}
    tables: {"copies leaving the IETF room": {set: [[one per site, "3"]]}}
  - caption: With the host group model (RFC 966, 1985; RFC 1112, 1989), the room sends one copy to the group's address and doesn't need to know who is listening.
    send:
      - {path: [ietf, m1], label: to the group, color: "#2b8a3e"}
    tables: {"copies leaving the IETF room": {set: [[host group, "1"]]}}
  - caption: The routers copy the packet only where the path forks toward listeners.
    send:
      - {path: [m1, m2], label: copy, color: "#2b8a3e"}
      - {path: [m1, m3], label: copy, color: "#2b8a3e"}
      - {path: [m2, s1], label: copy, color: "#2b8a3e", at: 0.9}
      - {path: [m2, s2], label: copy, color: "#2b8a3e", at: 0.9}
      - {path: [m3, s3], label: copy, color: "#2b8a3e", at: 0.9}
  - caption: In March 1992 this carried the San Diego IETF's audio to about 20 sites over the MBone. By November 1992, over 200 networks in 15 countries received it.
    ports: {ietf:m1: {text: "~20 sites, then 200+ networks", tone: ok}}
```

## Group addresses

A multicast group is an address, not a machine. Any host can join it, and a source doesn't need to
be a member to send to it. In IPv4, groups are the block 224.0.0.0/4, every address from 224.0.0.0
to 239.255.255.255.

No machine owns a group address, so two applications could pick the same one by accident, and their
packets would reach each other's receivers. The block is therefore split up by purpose and by how
far packets may travel. A few ranges inside it matter:

| Range | Used for |
|---|---|
| 224.0.0.0/24 | the local link only; routers never forward these (224.0.0.1 is every host on the link) |
| 232.0.0.0/8 | source-specific multicast, met below |
| 239.0.0.0/8 | private groups for use inside one organization, like 10.0.0.0/8 for unicast |
| the rest | groups for use across networks |

In IPv6, every address starting with `ff` is a group: `ff02::1` is every node on the link, and
`ff02::2` every router on it.

<details class="deeper"><summary>Going deeper: who hands out group addresses, and IPv6 scopes</summary>

The Internet Assigned Numbers Authority (IANA) keeps the IPv4 group registry (Request for Comments
(RFC) 5771). Besides the ranges above, 224.0.1.0/24 holds groups for protocols that cross networks
(224.0.1.1 is the Network Time Protocol). The GLOP block, 233.0.0.0 to 233.251.255.255, gives
each holder of a 16-bit public Autonomous System (AS) number 256 groups by putting the AS number in
the middle two bytes.

Inside 239.0.0.0/8 (RFC 2365), 239.255.0.0/16 is the Local Scope (its extent depends on the site), 239.192.0.0/14 is the
Organization Local Scope, from which an organization carves out scopes of its own. Most of the rest is
unassigned, kept back for growth ([RFC 2365 §6.2.1](https://www.rfc-editor.org/rfc/rfc2365.html#section-6.2.1)).
Routers never forward packets for groups in 224.0.0.0/24 off their link, whatever the time to live.

An IPv6 group address carries its own reach. After the `ff`, one hexadecimal digit holds four flags
and the next holds the **scope** (RFC 4291 §2.7): 1 is one interface, 2 one link, 5 one site, 8 one
organization and e the whole Internet. So `ff02::1` is link scope, and `ff05::1:3` is site scope. A
router never forwards a packet beyond the boundary its scope names.

The flags answer three questions:

- Is the group permanent (flag 0) or temporary?
- Is it built from a unicast prefix (RFC 3306)?
- Does it carry the address of its rendezvous point, the meeting-place router that a later
  section explains, inside the group address itself (RFC 3956)?

Source-specific groups in IPv6 are `ff3x::/32`.

</details>

```show
title: Link-local groups stay on their link
text: Step through src sending to a link-local group and to a private group.
simplifies: Routing to the group is assumed to be in place; only the address range is the point here.
stage:
  nodes:
    src: {at: [40, 120], label: 10.0.1.10, kind: host}
    r1: {at: [230, 120]}
    r2: {at: [420, 50]}
    r3: {at: [420, 200]}
    h1: {at: [620, 10], kind: host}
    h2: {at: [620, 100], kind: host}
    h3: {at: [620, 200], label: not interested, kind: host}
  links: [src-r1, r1-r2, r1-r3, r2-h1, r2-h2, r3-h3]
simulate:
  - caption: src sends to 224.0.0.1, every host on its own link. r1 receives it like any host, but never forwards a 224.0.0.0/24 group.
    send:
      - {path: [src, r1], label: "to 224.0.0.1", color: "#1c7ed6", pdu: {proto: IPv4, Source: 10.0.1.10, Destination: 224.0.0.1, TTL: "1"}}
      - {path: [r1, r2], label: "224.0.0.1", color: "#1c7ed6", at: 0.9, drop: link-local}
  - caption: src sends to 239.1.1.1, a private group in 239.0.0.0/8. That range can be forwarded, so r1 sends it on toward the receivers that asked.
    send:
      - {path: [src, r1, r2, h1], label: "to 239.1.1.1", color: "#2b8a3e", pdu: {proto: IPv4, Source: 10.0.1.10, Destination: 239.1.1.1}}
```

```quiz
question: "Which of these groups would a router never forward off the local link?"
choices:
  - text: "224.0.0.5"
    correct: true
    why: "Everything in 224.0.0.0/24 is link-local; routing protocols use it to talk to neighbors only."
  - text: "239.1.1.1"
    why: "239.0.0.0/8 is private to an organization but routable inside it."
  - text: "232.1.1.1"
    why: "232.0.0.0/8 is for source-specific multicast, met below, and routers forward it."
```

## From group address to MAC address

On Ethernet a frame needs a destination Media Access Control (MAC) address, and there's no Address
Resolution Protocol (ARP) for a group. Instead the MAC is computed from the group: IPv4 groups map to
`01:00:5e` followed by the low 23 bits of the address. So 239.1.1.1 goes in frames to
`01:00:5e:01:01:01`. A network card told to listen for that MAC lets those frames in and ignores
other groups.

Twenty-three bits can't hold all 28 bits that vary in a group address, so 32 groups share each
MAC: 239.129.1.1 and 224.1.1.1 also map to `01:00:5e:01:01:01`. The card lets them all in. The
host's Internet Protocol (IP) stack then drops the groups it never joined. IPv6 uses `33:33`
followed by the low 32 bits of the group.

This buys speed and simplicity: no question to ask, no table to keep, and every member works out the
same MAC. The price is those shared MACs. It wasn't the first plan, either: the 1986 version copied all
28 bits, if a large enough block of Ethernet addresses could be obtained ([RFC 988 §6.4](https://www.rfc-editor.org/rfc/rfc988.html#page-6)). The reading
lesson on group membership tells the rest.

<details class="deeper"><summary>Going deeper: why 23 bits, and what a switch does with the frame</summary>

The first bit transmitted in an Ethernet destination address says "group" when it is 1, which is
why every multicast MAC starts with an odd first byte (`01`, `33`). RFC 1112 maps IPv4 groups into the
range `01:00:5e:00:00:00` to `01:00:5e:7f:ff:ff`, which leaves 23 bits for the group. IPv4 groups
have 28 variable bits, so the top 5 are lost: 2⁵ = 32 groups per MAC.

A switch learns unicast MAC addresses from the frames' source addresses, but no frame is ever sent
*from* a group MAC. So a plain switch floods multicast frames out of every port in the Virtual
Local Area Network (VLAN), like broadcast.
**Internet Group Management Protocol (IGMP) snooping** (RFC 4541) fixes that: the switch reads the
IGMP reports passing through it. It forwards each group only to ports where someone reported it,
plus the ports towards routers. Snooping switches still flood 224.0.0.0/24, because routing
protocols on the link rely on it. Many switches snoop by MAC address, so two groups that share a MAC
also share a port list.

</details>

```show
title: 32 groups share one MAC
text: Step through one host joining three groups whose low 23 bits are the same.
simplifies: The rows come from ip maddr show dev eth1 on h1 in mcast-igmp-mld; its other MACs and the IPv6 groups are left out.
scene:
  type: table
  refs: {"h1 joined": {MAC: h1's card listens for}}
  from: "mcast-igmp-mld, ip maddr on h1 (iperf -B joins), pyite/host"
tables:
  "h1 joined":
    columns: [group, MAC]
    rows:
      - [239.1.1.1, "01:00:5e:01:01:01"]
  "h1's card listens for":
    columns: [MAC, users]
    rows:
      - ["01:00:5e:01:01:01", "1"]
simulate:
  - caption: h1 watches 239.1.1.1. Its card listens for 01:00:5e followed by the group's low 23 bits, 01:01:01.
  - caption: h1 joins 239.129.1.1 and 224.1.1.1 too. Both differ from 239.1.1.1 only in bits the MAC leaves out, so the card's list keeps one entry, now with 3 users.
    tables:
      "h1 joined": {set: [[239.129.1.1, "01:00:5e:01:01:01"], [224.1.1.1, "01:00:5e:01:01:01"]]}
      "h1's card listens for": {set: [["01:00:5e:01:01:01", "3"]]}
    mark: {"h1's card listens for": {"01:00:5e:01:01:01": warn}}
  - caption: A frame for any of the three, or for 29 more groups, gets through the card. h1's IP stack keeps only the groups it joined and drops the rest in software.
    mark: {"h1 joined": {239.1.1.1: ok, 239.129.1.1: ok, 224.1.1.1: ok}}
  - caption: When the two extra joins end, they leave h1's list. The MAC stays, because 239.1.1.1 still uses it.
    tables:
      "h1 joined": {del: [239.129.1.1, 224.1.1.1]}
      "h1's card listens for": {set: [["01:00:5e:01:01:01", "1"]]}
```

```quiz
question: "Why can two different IPv4 groups arrive in frames with the same destination MAC?"
choices:
  - text: "The MAC holds only the low 23 bits of the group, so 32 groups map to each MAC"
    correct: true
    why: "A group has 28 varying bits; the 5 that don't fit are dropped. The host's IP stack filters out groups it didn't join."
  - text: "ARP resolved both groups to the same router"
    why: "There is no ARP for groups; the MAC is computed from the address."
  - text: "The switch rewrote one of them"
    why: "Switches don't rewrite destination MACs; the mapping itself overlaps."
```

## Joining: IGMP and MLD

Routers forward a group onto a network only if someone there wants it. Hosts say so with the
**Internet Group Management Protocol (IGMP)** in IPv4. In IPv6 they use **Multicast Listener
Discovery (MLD)**, part of the Internet Control Message Protocol for IPv6 (ICMPv6). They do the same
job with different packets: hosts report, a router listens.

- The router on the network, the **querier**, asks every minute or two: "who wants which groups?"
  That question is a **general query**.
- A host that wants a group answers with a **membership report** for it. A host joining between
  queries sends a report at once rather than wait.
- If no one reports a group for a few query rounds, the router stops forwarding it.

If two routers share a network, they elect one querier, the one with the lowest address, so hosts
aren't asked twice.

Notice what the router does *not* keep: a list of members. It needs to know only that at least one
host wants the group, because one copy on the wire serves them all ([RFC 1112 Appendix I](https://www.rfc-editor.org/rfc/rfc1112.html#page-12)). That keeps
its table small, and it is also why leaving is awkward.

Leaving is where time matters. An IGMP version 2 host that leaves says so. The router can't just
stop the stream, because another host on the same network may still want it. So it asks about that
one group, a **group-specific query**, a couple of times, a second apart. No answer, and it stops.
That pause is the **leave latency**. It's why changing television channel on a multicast network
can lag.

Version 1 was worse. It had no leave message at all, so a stream ran on until several queries had
gone unanswered. Version 2, in November 1997, added the leave to fix that. It matters most for
high-bandwidth streams and for networks where members come and go quickly ([RFC 2236](https://www.rfc-editor.org/rfc/rfc2236.html)).

```mermaid
sequenceDiagram
  participant R as router (querier)
  participant H as host h1
  R->>H: query: who wants which groups?
  H->>R: report: I want 239.1.1.1
  Note over R: forwards 239.1.1.1 onto this network
  H->>R: leave 239.1.1.1
  R->>H: group query: anyone else want 239.1.1.1?
  R->>H: group query again
  Note over R: no answer, so it stops forwarding
```

IGMP version 3 and MLD version 2 add **source lists**: a host can say "I want 232.1.1.1, but only
from 10.0.1.10". That small addition is what makes source-specific multicast possible.

<details class="deeper"><summary>Going deeper: IGMP and MLD messages and timers</summary>

IGMP rides directly on IPv4 (protocol number 2), with a time to live of 1 and the Router Alert
option so every router on the link looks at it. The message types (RFC 2236, RFC 3376):

| Type | Message | Sent to |
|---|---|---|
| 0x11 | membership query (general or group-specific) | 224.0.0.1, or the group itself |
| 0x16 | version 2 membership report | the group being reported |
| 0x17 | version 2 leave group | 224.0.0.2, all routers |
| 0x22 | version 3 membership report | 224.0.0.22, all IGMP version 3 routers |

A version 3 report holds one **group record** per group: "include only these sources" or "exclude
these sources". Joining any source is "exclude nobody"; leaving is "include nobody", so version 3 has
no separate leave message. MLD carries the same ideas as ICMPv6 types 130 (query), 131 (report),
132 (done) and 143 (version 2 report, to `ff02::16`) (RFC 2710, RFC 3810).

No host promises to say goodbye, since a box can crash or lose its cable. So the router treats
silence as leaving, and the timers decide how much silence is enough. The defaults fit together
(RFC 3376 §8):

| Timer | Default | Meaning |
|---|---|---|
| query interval | 125 s | how often the querier sends a general query |
| query response interval | 10 s | hosts answer at a random moment within it |
| robustness variable | 2 | how much loss to plan for: the protocol tolerates one lost message fewer than this |
| group membership interval | 2 × 125 + 10 = 260 s | no report for this long, and the group is gone |
| other querier present | 2 × 125 + 5 = 255 s | a silent querier is replaced after this |
| last member query interval and count | 1 s, 2 | the group-specific queries after a leave |

So a host that disappears without leaving costs up to 260 s of unwanted traffic, while a clean leave
stops it in about 2 s. In version 1 and 2, a host that hears another host's report for the same group
stays quiet (report suppression); version 3 drops that, so a router can track every member if it wants to.

RFC 9776 replaced RFC 3376 in March 2025. It is compatible, but it counts the response interval
twice in the group membership interval, which makes the default 270 s ([RFC 9776 §8.4](https://www.rfc-editor.org/rfc/rfc9776.html#section-8.4)).

</details>

```show
title: Join, and the slow leave
text: Step through an IGMP version 2 host joining a group for 5 s, then leaving it.
simplifies: Captured in mcast-igmp-mld, where h2 speaks version 2 and r1 is the querier; times count from the first report.
scene:
  type: ladder
  parties: [{host: h2 192.168.2.11}, {router: r1 asks (querier)}]
  from: "mcast-igmp-mld, tcpdump -v igmp and vtysh on r1, FRR 10.4.1"
simulate:
  - caption: An application on h2 joins 239.1.1.9. The host doesn't wait for a query; it says so at once in a report, sent to the group itself, and repeats it a second later.
    send:
      - {from: host, to: router, label: "I want 239.1.1.9 (report)", time: "0 s", pdu: {proto: IGMPv2 Report, Source: 192.168.2.11, Destination: 239.1.1.9, Group: 239.1.1.9}}
      - {from: host, to: router, label: "report (repeat)", time: "+1.057 s", at: 0.5}
    mark: {router: {text: "239.1.1.9, timer 1:09", tone: ok}}
  - caption: Five seconds later the application closes. The host sends a leave to 224.0.0.2, all routers.
    send:
      - {from: host, to: router, label: "I'm leaving 239.1.1.9 (leave)", time: "+5.000 s", pdu: {proto: IGMPv2 Leave, Destination: 224.0.0.2, Group: 239.1.1.9}}
  - caption: The router can't tell whether anyone else on the LAN still wants the group. It drops the group's timer to 1 s and asks the group itself (a group-specific query), allowing 1.0 s for an answer.
    send:
      - {from: router, to: host, label: "anyone for 239.1.1.9?", time: "+5.002 s", pdu: {proto: IGMPv3 Query, Destination: 239.1.1.9, Max resp time: 1.0 s}}
    mark: {router: {text: timer 1 s, tone: warn}}
  - caption: No answer. It asks again a second later, then stops forwarding. That wait is the leave latency.
    send:
      - {from: router, to: host, label: "anyone for 239.1.1.9?", time: "+6.002 s"}
    mark: {router: {text: stops 239.1.1.9, tone: muted}}
```

```quiz
question: "h1 sends an IGMP leave for 239.1.1.1. Why doesn't r2 stop forwarding at once?"
choices:
  - text: "Another host on the same LAN may still want the group, so r2 asks about that group before stopping"
    correct: true
    why: "Routers track groups per interface, not per host; the group-specific query finds out if anyone is left."
  - text: "r2 must first tell the source to stop"
    why: "The source keeps sending regardless; r2 only decides what goes onto its own LAN."
  - text: "Leaves are ignored until the next general query"
    why: "A leave triggers group-specific queries straight away; that is the fast path IGMPv2 added."
```

## Trees, and where packets may come from

IGMP and MLD only cover the last network, between a host and its router. Between routers, the
**Protocol Independent Multicast (PIM)** protocol builds a **distribution tree**: the set of links a
group's packets follow from a source to every interested router. "Protocol independent" means PIM
has no routing of its own: it borrows whatever unicast routes are in the routing table, however
they got there.

Unicast routing asks "where is the destination?" and sends the packet towards it. Multicast can't:
the destination is a group, and its members are everywhere. So a multicast router looks **backwards**,
at the source. It accepts a packet only if it arrived on the interface the router would itself use
to send unicast traffic *to* that source. This is the **Reverse Path Forwarding (RPF) check**.

| Packet from 10.0.1.10 arrives on | Route to 10.0.1.10 points out of | Result |
|---|---|---|
| eth1 | eth1 | passes: copied to every interested interface |
| eth2 | eth1 | fails: dropped |

Why so strict? Copies go out of several interfaces at once, and with loops in the topology a copy
could come back round and be copied again and again until its time to live ran out. Accepting each source's packets on one
interface only, the one pointing back at the source, breaks every loop. A wrong or missing unicast
route therefore breaks multicast, even when unicast pings still work.

In the card below, "RP" labels a router whose job the next section explains. Here it is only a second
path to the receiver's router.

<details class="deeper"><summary>Going deeper: RPF neighbors, ties and a separate multicast table</summary>

For each source, the RPF check picks two things: the **RPF interface** (where packets must arrive)
and the **RPF neighbor** (the PIM router on that interface towards the source). Joins for that
source go to the RPF neighbor. For a shared-tree entry (the next section explains shared trees and the
rendezvous point, or RP), the check uses the RP's address instead of the source's.

When the unicast table holds several equal-cost routes to the source, the router must still choose
one interface, or the loop protection is lost. The PIM specification (RFC 7761) leaves the tie-break
to the implementation. Cisco IOS (Internetwork Operating System), for example, picks the PIM
neighbor with the highest address, unless `ip multicast multipath` tells it to spread flows across
the paths. FRR uses the first next hop it finds, unless PIM's `ecmp` option is on.

The check normally uses the unicast routing table. But routers can keep a separate table for it,
often filled with multicast routes from Multiprotocol Border Gateway Protocol (MBGP), or with static
routes. That lets multicast take a different path from unicast, for example to keep video off a
costly link.

</details>

```show
title: The RPF check breaks loops
text: Step through two copies of one packet reaching the receiver's router by different paths.
simplifies: Both copies are drawn at once to show the check; normally only one path carries the stream.
stage:
  nodes:
    src: {at: [40, 200], label: 10.0.1.10, kind: host}
    fh: {at: [240, 200], label: source's router}
    rp: {at: [440, 50], label: RP}
    lh: {at: [640, 200], label: receiver's router}
    rcv: {at: [840, 200], kind: host}
  links: [src-fh, fh-rp, rp-lh, {fh-lh: shortest}, lh-rcv]
tables:
  "receiver's router: route to 10.0.1.10":
    columns: [via, interface]
    rows:
      - [source's router, "link to fh"]
simulate:
  - caption: A packet from 10.0.1.10 to 239.1.1.1 reaches the receiver's router on its link to fh. Its unicast route back to 10.0.1.10 points out of that same link, so the RPF check passes and the packet is copied toward rcv.
    send:
      - {path: [src, fh, lh, rcv], label: "from 10.0.1.10", color: "#2b8a3e", pdu: {proto: IPv4, Source: 10.0.1.10, Destination: 239.1.1.1}}
    ports: {lh:fh: {text: RPF passes, tone: ok}}
  - caption: Another copy reaches it on the link to the RP. The route to 10.0.1.10 doesn't point that way, so the check fails and this copy is dropped.
    send:
      - {path: [fh, rp, lh], label: "from 10.0.1.10", color: "#c92a2a", drop: RPF fails}
    ports: {lh:rp: {text: RPF fails, tone: bad}}
  - caption: Because each source's packets are accepted on one interface only, a copy that loops back is always dropped, and the triangle can't multiply packets.
```

```quiz
question: "Unicast pings to the source work, yet multicast from it is dropped at a router. What is a likely cause?"
choices:
  - text: "The router's unicast route to the source points out of a different interface than the one the stream arrives on"
    correct: true
    why: "The RPF check accepts a source's packets only on the interface toward that source; a route pointing elsewhere fails it."
  - text: "The source isn't a member of the group"
    why: "Sources don't need to join; the RPF check is about where packets arrive."
  - text: "Pings and multicast use different ports"
    why: "Neither uses ports in the RPF check; it compares interfaces with the unicast route."
```

## PIM sparse mode: the rendezvous point

**Sparse mode** assumes receivers are few and scattered, so nothing is sent anywhere until someone
asks. A router that hears an IGMP report sends a PIM **join** one hop upstream, towards the root of
the tree, and each router passes it on, hop by hop, laying a branch of the tree. Traffic then flows back down the branches
that joins built.

But join towards *what*? A receiver asks for a group, not a source, and often has no idea who sends
to it. So sparse mode picks a meeting place, the **rendezvous point (RP)**, a router every router
agrees on. Receivers' routers join towards the RP. That tree, rooted at the RP and the same for
every source in the group, is the **shared tree**, written (*,G): any source, group G.

A source's first router doesn't join anything; it **registers**. It wraps the source's first
packets in unicast and sends them to the RP. The RP unwraps them and sends them down the shared tree,
then joins towards the source itself (the "join (S,G)" in the diagram; the notation is explained
below it). Once real multicast arrives that way, it sends a **register-stop**, so the wrapping ends.

```mermaid
sequenceDiagram
  participant LH as receiver's router
  participant RP as rendezvous point
  participant FH as source's router
  LH->>RP: join (*,G)
  FH->>RP: register: packets wrapped in unicast
  RP->>LH: packets down the shared tree
  RP->>FH: join (S,G)
  FH->>RP: packets as plain multicast
  RP->>FH: register-stop
```

The path through the RP is often a detour. So once traffic flows, the receiver's router learns the
source's address from the packets and joins **directly towards the source**: a **shortest-path
tree**, written (S,G), source S and group G. When packets arrive on it, the router **prunes** itself
off the shared tree: it asks for that source's packets to stop coming that way. Think of meeting a stranger at a well-known café the first time, then going straight
to their house after that.

Each router keeps a table of this state: for each (*,G) or (S,G), the interface packets should come
in on, the one the RPF check chose, and the list of interfaces to copy them out of.

| Entry | Incoming | Outgoing |
|---|---|---|
| (*, 239.1.1.1) | eth1, towards the RP | eth3 |
| (10.0.1.10, 239.1.1.1) | eth2, towards the source | eth3 |

<details class="deeper"><summary>Going deeper: PIM sparse mode messages, timers and elections</summary>

PIM messages ride directly on IP (protocol number 103). Most are sent to the
all-PIM-routers group, 224.0.0.13 (`ff02::d` in IPv6), with a time to live of 1. The exceptions are
unicast: Register and Register-Stop between a source's router and the RP, Candidate-RP-Advertisements
to the bootstrap router, and (optionally) a Bootstrap message sent straight to a newly found
neighbor.

| Type | Message | What it does |
|---|---|---|
| 0 | Hello | finds PIM neighbors; carries the holdtime and designated-router priority |
| 1 | Register | a source's packet, wrapped in unicast to the RP |
| 2 | Register-Stop | tells the source's router to stop wrapping |
| 3 | Join/Prune | adds or removes this link from a tree; one message holds many groups |
| 4 | Bootstrap | floods the list of candidate RPs |
| 5 | Assert | picks one forwarder when two routers would both send onto a link |
| 8 | Candidate-RP-Advertisement | a router offers itself as RP to the bootstrap router |

Tree state is soft: it disappears unless refreshed. The defaults (RFC 7761 §4.11) are hellos every
30 s with a 105 s holdtime, joins resent every 60 s and held for 210 s, and (S,G) forwarding kept
for 210 s after the last packet (the keepalive timer). After a register-stop, the source's router
stays quiet for 60 s, then sends an empty "null register" 5 s before the end to ask whether the RP
still wants the stop.

On a link with several PIM routers, one is the **designated router (DR)**: highest priority, then
highest address. The DR on a receiver's network sends joins for its hosts; the DR on a source's
network sends registers. FRR, like many implementations, switches to the shortest-path tree on the
first packet by default; a setting (`spt-switchover infinity-and-beyond` in FRR) can keep
receivers on the shared tree.

</details>

```show
title: Meeting at the RP, then the shortcut
text: Step through a receiver finding a source through the RP and then joining the source directly.
simplifies: Register and Join messages shown once each; PIM refreshes Joins every 60 seconds.
stage:
  nodes:
    src: {at: [40, 200], label: 10.0.1.10, kind: host}
    fh: {at: [240, 200], label: source's router}
    rp: {at: [440, 50], label: RP}
    lh: {at: [640, 200], label: receiver's router}
    rcv: {at: [840, 200], kind: host}
  links: [src-fh, fh-rp, rp-lh, {fh-lh: shortest}, lh-rcv]
tables:
  "receiver's router: state":
    columns: [entry, incoming, outgoing]
    rows: []
simulate:
  - caption: rcv reports for 239.1.1.1. Its router doesn't know any source, so it joins toward the RP, building the shared tree (*,G).
    send:
      - {from: rcv, to: lh, label: IGMP report, color: "#2b8a3e", pdu: {proto: IGMPv2 Report, Group: 239.1.1.1}}
      - {from: lh, to: rp, label: "Join (*,G)", color: "#1c7ed6", at: 0.9, pdu: {proto: PIM Join/Prune, Upstream: RP, Join: "(*, 239.1.1.1)"}}
    tables: {"receiver's router: state": {set: [["(*, 239.1.1.1)", toward RP, toward rcv]]}}
  - caption: src starts sending. Its router wraps the packets in unicast Register messages to the RP, which unwraps them and sends them down the shared tree.
    send:
      - {path: [src, fh], label: data, color: "#e8590c"}
      - {from: fh, to: rp, label: Register (wrapped), color: "#e8590c", at: 0.9, pdu: {proto: PIM Register, Source: 10.0.1.10, Group: 239.1.1.1, Destination: RP (unicast)}}
      - {from: rp, to: lh, label: data, color: "#e8590c", at: 1.8}
  - caption: The RP joins toward the source, (S,G). Once plain multicast arrives that way, it sends Register-Stop and the wrapping ends.
    send:
      - {from: rp, to: fh, label: "Join (S,G)", color: "#1c7ed6"}
      - {from: rp, to: fh, label: Register-Stop, color: "#c92a2a", at: 0.9, pdu: {proto: PIM Register-Stop, Source: 10.0.1.10, Group: 239.1.1.1}}
  - caption: The receiver's router now knows the source from the packets. It joins (S,G) straight toward fh over the shorter link, and when data arrives that way, prunes itself off the shared tree.
    send:
      - {from: lh, to: fh, label: "Join (S,G)", color: "#1c7ed6", pdu: {proto: PIM Join/Prune, Join: "(10.0.1.10, 239.1.1.1)"}}
      - {path: [src, fh, lh, rcv], label: data (shortest path), color: "#2b8a3e", at: 0.9}
      - {from: lh, to: rp, label: "Prune (S,G) on shared tree", color: "#c92a2a", at: 1.8}
    tables: {"receiver's router: state": {set: [["(10.0.1.10, 239.1.1.1)", toward fh, toward rcv]]}}
```

```quiz
question: "Why does sparse mode need a rendezvous point at all?"
choices:
  - text: "A receiver asks for a group, not a source, so its router needs a known place to join where sources also announce themselves"
    correct: true
    why: "The RP is the agreed meeting place: receivers' routers join toward it and sources' routers register with it."
  - text: "Because the RP copies every packet for every receiver"
    why: "Once shortest-path trees form, traffic may not pass the RP at all."
  - text: "Because PIM has no routing table of its own"
    why: "That's why PIM borrows unicast routes for RPF; it isn't why an RP is needed."
```

```quiz
question: "After the switch to the shortest-path tree, which way does the stream reach rcv's router?"
choices:
  - text: "Directly from the source's router, with the shared-tree branch pruned for this source"
    correct: true
    why: "The (S,G) join builds the direct branch, and the prune stops the duplicate copy via the RP."
  - text: "Still through the RP, as on the shared tree"
    why: "That's before the switchover; the point of (S,G) is to skip the detour."
  - text: "Both ways, so a lost packet has a backup"
    why: "Duplicates would reach rcv; the prune exists to stop the second copy."
```

## Source-specific multicast: skip the meeting

If receivers already know the source, there is nothing to discover and no need to meet.
**Source-specific multicast (SSM)** has the host ask for a source and a group together, with IGMP
version 3 or MLD version 2, and its router joins (S,G) straight towards the source. There is no RP,
no shared tree, no register and no switchover. Groups in 232.0.0.0/8 are reserved for it.

The original model, where receivers ask for a group and an RP introduces them to sources, is
**any-source multicast (ASM)**. SSM is simpler and harder to disrupt, since nobody else can send to
your group and source pair. ASM suits groups where sources come and go and receivers can't know them
in advance, such as conferencing.

<details class="deeper"><summary>Going deeper: why SSM is harder to disrupt</summary>

In any-source multicast, anyone who can reach the RP can send to a group: the RP accepts the
register and every receiver gets the packets. In SSM (RFC 4607), a router only builds (S,G) state
that a receiver asked for, so packets from an unrequested source have no tree to follow and stop at
their first router. The receiver's application names the source, usually from a channel list or a
configuration file it already trusts.

SSM needs three things lined up: the host's operating system and application must use IGMP version
3 or MLD version 2 with source lists, the receiver's router must run those versions, and the group
must sit in the SSM range (232.0.0.0/8 or `ff3x::/32`), where routers refuse shared-tree joins.

</details>

```show
title: Source-specific, straight to the source
text: Step through an SSM join, with no RP involved.
simplifies: The receiver uses IGMPv3; one Join is shown.
stage:
  nodes:
    src: {at: [40, 200], label: 10.0.1.10, kind: host}
    fh: {at: [240, 200], label: source's router}
    rp: {at: [440, 50], label: RP}
    lh: {at: [640, 200], label: receiver's router}
    rcv: {at: [840, 200], kind: host}
  links: [src-fh, fh-rp, rp-lh, {fh-lh: shortest}, lh-rcv]
simulate:
  - caption: rcv knows the source in advance. Its IGMPv3 report asks for 232.1.1.1, but only from 10.0.1.10.
    send:
      - {from: rcv, to: lh, label: "IGMPv3 report (S,G)", color: "#2b8a3e", pdu: {proto: IGMPv3 Report, Group: 232.1.1.1, Mode: INCLUDE, Sources: 10.0.1.10}}
  - caption: Its router joins (S,G) straight toward the source along the unicast route. No shared tree, no Register, no switchover.
    send:
      - {from: lh, to: fh, label: "Join (S,G)", color: "#1c7ed6", pdu: {proto: PIM Join/Prune, Join: "(10.0.1.10, 232.1.1.1)"}}
    ports: {rp:fh: {text: not used, tone: muted}}
  - caption: Data flows down that one branch. Another host sending to 232.1.1.1 reaches no one, because rcv asked for 10.0.1.10 only.
    send:
      - {path: [src, fh, lh, rcv], label: "232.1.1.1 data", color: "#e8590c"}
```

```quiz
question: "What does a receiver need for source-specific multicast that any-source multicast doesn't require?"
choices:
  - text: "To know the source's address in advance, and IGMPv3 or MLDv2 to ask for it"
    correct: true
    why: "SSM joins (S,G) directly, so the receiver supplies S; the source lists in IGMPv3 and MLDv2 carry it."
  - text: "An RP address"
    why: "SSM uses no RP at all."
  - text: "A Register tunnel to the source"
    why: "Registers are a sparse-mode ASM mechanism between the source's router and the RP."
```

## Keeping the RP alive

In any-source multicast every new receiver and every new source depends on the RP. If it fails,
new joins have nowhere to go. Two ideas make it redundant:

- **Anycast RP**: two or more routers carry the *same* RP address. Unicast routing sends each router
  to the nearest. If one fails, routing simply points at the next. The catch: a source may register
  with one RP while a receiver joins at another. So the RPs tell each other about their active
  sources. They use the **Multicast Source Discovery Protocol (MSDP)** and its **Source-Active**
  messages, or PIM itself.
- **Finding the RP**: every router must agree which address is the RP. You can configure it on each
  router, or let PIM's **bootstrap router** mechanism announce it, so a change in one place reaches
  every router.

One last detail: a multicast packet's time to live counts down at each router like any other. An
application that sends with a time to live of 1 never leaves its own network, however well the tree
is built. That is also the default: an application that doesn't set the value gets 1, so that sending
further is always a deliberate choice ([RFC 1112 §6.1](https://www.rfc-editor.org/rfc/rfc1112.html#section-6.1)).

<details class="deeper"><summary>Going deeper: MSDP, PIM anycast RP and the bootstrap router</summary>

The **Multicast Source Discovery Protocol (MSDP)** (RFC 3618) runs over Transmission Control
Protocol (TCP) port 639 between RPs. When an RP learns a new source by a register, it sends a
Source-Active message naming the source, the group and itself. It repeats it every 60 s while the
source is active.

A peer accepts it only from the neighbor that leads back towards the RP that
created it (peer-RPF), which stops floods looping. RPs in a full **mesh group** skip that check, and
never pass a mesh member's message to another member. An RP that has receivers for the group joins
(S,G) towards the source. Anycast RP with MSDP is RFC 3446.

RFC 4610 does the same job with PIM alone: an RP that receives a register forwards a copy, as
another register, to every other RP in the anycast set. Each RP then knows every source, with no
TCP sessions to maintain.

The **bootstrap router (BSR)** mechanism (RFC 5059) elects one router, the highest BSR priority
then the highest address. Candidate RPs send it unicast advertisements; it floods the set hop by hop
to every PIM router in Bootstrap messages. Each router then runs the same hash over the group address
to choose among equal candidates, so every router picks the same RP for each group. For candidate
RPs, a *lower* priority value wins.

</details>

```show
title: Anycast RP and a Source-Active message
text: Step through a source and a receiver that reach different routers sharing one RP address.
simplifies: Two RPs and one MSDP session; PIM anycast RP (RFC 4610) can do the same job without MSDP.
stage:
  nodes:
    src: {at: [40, 50], label: 10.0.1.10, kind: host}
    fh: {at: [240, 50]}
    rpA: {at: [440, 50], label: RP 10.0.0.100}
    rpB: {at: [440, 220], label: RP 10.0.0.100}
    lh: {at: [640, 220]}
    rcv: {at: [840, 220], kind: host}
  links: [src-fh, fh-rpA, {rpA-rpB: MSDP}, rpB-lh, lh-rcv]
simulate:
  - caption: Both RPs carry 10.0.0.100. The source's router reaches the nearer one, rpA, and registers there.
    send:
      - {path: [src, fh], label: data, color: "#e8590c"}
      - {from: fh, to: rpA, label: Register, color: "#e8590c", at: 0.9, pdu: {proto: PIM Register, Source: 10.0.1.10, Group: 239.1.1.1}}
  - caption: The receiver's router reaches the nearer copy too, rpB, and joins there. rpB knows nothing of the source.
    send:
      - {from: rcv, to: lh, label: IGMP report, color: "#2b8a3e"}
      - {from: lh, to: rpB, label: "Join (*,G)", color: "#1c7ed6", at: 0.9}
  - caption: rpA tells rpB about its active source with an MSDP Source-Active message.
    send:
      - {from: rpA, to: rpB, label: Source-Active, color: "#1c7ed6", pdu: {proto: MSDP SA, Source: 10.0.1.10, Group: 239.1.1.1, RP: rpA}}
  - caption: rpB now has a receiver and a source, so it joins (S,G) toward the source and the stream reaches rcv. If either RP fails, unicast routing simply sends everyone to the other.
    send:
      - {from: rpB, to: rpA, label: "Join (S,G)", color: "#1c7ed6"}
      - {path: [rpA, rpB, lh, rcv], label: data, color: "#e8590c", at: 0.9}
```

```quiz
question: "With anycast RP, why do the RPs need MSDP (or PIM anycast RP) between them?"
choices:
  - text: "A source may register with one RP while a receiver joins at another, so they must share which sources are active"
    correct: true
    why: "Each router reaches the nearest copy of the shared address; Source-Active messages connect the halves."
  - text: "To elect which one is the real RP"
    why: "Both are real RPs at once; that's the point of anycast."
  - text: "To copy every multicast packet between them"
    why: "MSDP announces sources; the data then follows (S,G) joins."
```

## Seen in a running lab

In `mcast-igmp-mld`, set-top box `h1` watches channel 1, IPv4 group `239.1.1.1`, and an IPv6 channel,
`ff05::1:1`. Its network card has been told which multicast MAC addresses to accept:

```text
h1# ip maddr show dev eth1
40077:	eth1
	link  33:33:00:00:00:01
	link  01:00:5e:00:00:01
...
	link  33:33:00:01:00:01
	link  01:00:5e:01:01:01
...
	inet  239.1.1.1
	inet  224.0.0.1
	inet6 ff05::1:1
...
	inet6 ff02::1
...
```

`239.1.1.1` maps to `01:00:5e:01:01:01`: the fixed `01:00:5e` prefix plus the group's low 23 bits.
`ff05::1:1` maps to `33:33:00:01:00:01`: `33:33` plus the low 32 bits. `224.0.0.1` and `ff02::1`
(all hosts, all nodes) are joined on every box. Once the lab's Task 1 turns on IGMP on router `r1`'s
interface towards the boxes, `r1` knows which groups have members there:

```text
r1# show ip igmp groups
Total IGMP groups: 2
Watermark warn limit(Not Set): 0
Interface        Group           Mode Timer    Srcs V Uptime
eth2             239.1.1.2       ---- 00:01:04    1 2 00:00:05
eth2             239.1.1.1       EXCL 00:01:06    1 3 00:00:03
```

Two groups on `eth2`: channel 1 from `h1`, which speaks IGMP version 3 (`V 3`), and channel 2 from
the older box `h2`, version 2. `Timer` is how long `r1` keeps the group without hearing another
report; each answer to the next query resets it. `r1` forwards a group onto that link only while it is
in this table.

## Summary

- Unicast sends one copy per receiver, and broadcast reaches every machine but never leaves the local network. Multicast sends one copy to a group address, and the network copies it only where the path forks towards receivers.
- A group is an address, not a machine. IPv4 groups are 224.0.0.0/4, IPv6 groups start with ff, and routers never forward 224.0.0.0/24 off its link.
- The destination MAC address is computed from the group. In IPv4 only the low 23 bits fit, so 32 groups share each MAC and the host's IP stack drops the groups it never joined.
- Hosts report the groups they want with IGMP or MLD. The router knows only that at least one host wants a group, so after a leave it has to ask before it stops.
- PIM builds the tree between routers. The RPF check accepts a source's packets only on the interface that leads back to that source, which breaks every loop.
- In sparse mode, receivers' routers join towards the rendezvous point and a source's router registers with it. Once traffic flows, the receiver's router joins directly towards the source and prunes itself off the shared tree.
- Source-specific multicast has the host name the source and the group together, so it needs no rendezvous point, shared tree or register.
- Any-source multicast depends on the rendezvous point. Anycast RP puts the same address on two or more routers, which tell each other about their active sources.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Host group | A set of zero or more hosts that share one IP address | The host group model |
| Querier | The router on a network that asks which groups the hosts want | Joining: IGMP and MLD |
| Membership report | A host's message that it wants a group | Joining: IGMP and MLD |
| Leave latency | The pause between a leave and the end of the stream, while the router asks whether anyone else wants the group | Joining: IGMP and MLD |
| Distribution tree | The links a group's packets follow from a source to every interested router | Trees, and where packets may come from |
| RPF check | Accepting a packet only on the interface the router would use to send unicast to its source | Trees, and where packets may come from |
| Rendezvous point (RP) | The router, agreed on by every router, where receivers' joins and sources' registers meet | PIM sparse mode: the rendezvous point |
| Shared tree, (*,G) | The tree rooted at the RP, the same for every source in the group | PIM sparse mode: the rendezvous point |
| Shortest-path tree, (S,G) | The tree joined directly towards one source | PIM sparse mode: the rendezvous point |
| Register | A source's packets, wrapped in unicast by its first router and sent to the RP | PIM sparse mode: the rendezvous point |
| Source-specific multicast (SSM) | Joining a source and a group together, with no RP | Source-specific multicast: skip the meeting |
| Anycast RP | Two or more routers carrying the same RP address | Keeping the RP alive |

## Check your understanding

1. A server streams to 50 receivers on five networks, ten on each. How many copies leave the server
   with unicast, and with multicast?

   <details class="deeper"><summary>Answer</summary>

   Unicast: 50, one per receiver. Multicast: one. Routers copy it where the path forks, and the
   router on each network sends one copy onto that network for all ten receivers there.

   </details>

2. Three hosts on one network watch 239.1.1.1 and one of them leaves. Why doesn't the router stop
   forwarding at once?

   <details class="deeper"><summary>Answer</summary>

   It can't tell whether anyone else on that network still wants the group. It sends a
   group-specific query and keeps forwarding; the other two hosts answer, so the stream stays.
   Only if nobody answers does it stop.

   </details>

3. A router receives packets from 10.0.1.10 on eth2, but its unicast route to 10.0.1.10 points out
   of eth1. What happens, and why?

   <details class="deeper"><summary>Answer</summary>

   It drops them: they fail the RPF check. Accepting a source's packets only on the interface that
   leads back to it is what stops copies circling the loop.

   </details>

4. A receiver's application knows the one server that sends its group. Why is source-specific
   multicast a better fit than sparse mode with an RP?

   <details class="deeper"><summary>Answer</summary>

   There is nothing to discover, so the RP is a detour and a single point of failure for no gain.
   With SSM the router joins straight towards the known source.

   </details>

## Where you'll see this

- `mcast-igmp-mld`: group addresses, the MAC mapping, reports, the querier and leave latency.
- `mcast-pim-sm`: the RPF check, the RP, the shared tree, register and register-stop, and the
  switch to the shortest-path tree.
- `mcast-pim-ssm`: source lists in IGMP version 3, (S,G) joins and 232.0.0.0/8.
- `mcast-anycast-rp-msdp`: anycast RP, MSDP Source-Active messages and finding the RP.
- `mcast-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- S. Deering and D. Cheriton, ["Host Groups: A Multicast Extension to the Internet Protocol"](https://www.rfc-editor.org/rfc/rfc966.html), RFC 966, December 1985: the cost of one copy per recipient, the uses they had in mind, and the host group (The host group model, Introduction)
- S. Deering, ["Host Extensions for IP Multicasting"](https://www.rfc-editor.org/rfc/rfc1112.html), RFC 1112, August 1989: host groups as the standard, senders need not be members, IGMP version 1 (The host group model, Introduction)
- Ron Frederick (Xerox PARC), ["Technology and Trends: IETF Audio & Videocast"](https://discmaster.textfiles.com/view/13689/Internet_Info_CD-ROM_Walnut_Creek_December_1997.iso/isoc/pub/isoc_news/1-4/n-1-4-030.60.2a), Internet Society News vol. 1 no. 4 (after December 1992): the March 1992 San Diego audiocast to about 20 sites with talk-back, the router mesh named "MBONE", November 1992 reaching over 200 networks in 15 countries (Introduction)
- Jeffery Kahn, ["Videoconferencing Debuts on the Internet"](https://www2.lbl.gov/Science-Articles/Archive/Stu-Loken-MBONE.html), Lawrence Berkeley Laboratory, 1995: Van Jacobson, Steve Deering and Steve Casner as the MBone's three principal creators (Introduction)
- [Cisco, "IP Multicast Technology Overview"](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipmulti_pim/configuration/xe-16/imc-pim-xe-16-book/imc-tech-oview.html), IOS XE 16: applications that use multicast, among them video conferencing, distance learning and stock quotes (Introduction)
- [CME Group, "CME Market Data"](https://cmegroupclientsite.atlassian.net/wiki/spaces/EPICSANDBOX/pages/457215891/CME+Market+Data): the Market Data Platform as a dual-feed UDP multicast architecture (Introduction)
- [RFC 7348 §4.2](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.2): VXLAN sends broadcast frames to the IP multicast group of the overlay (Introduction)
- [RFC 4861 §7.2.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-7.2.1): IPv6 nodes join the solicited-node multicast group of each address, using MLD (Introduction)
- [RFC 6762 §3](https://www.rfc-editor.org/rfc/rfc6762.html#section-3): Multicast DNS queries for `.local` names go to 224.0.0.251 or ff02::fb (Introduction)
- [RFC 5771](https://www.rfc-editor.org/rfc/rfc5771.html): IANA guidelines for IPv4 multicast address assignments; §4, §9–10: 224.0.0.0/24 is not forwarded off link, the GLOP block ends at 233.251.255.255, and the administratively scoped block
- [RFC 2365](https://www.rfc-editor.org/rfc/rfc2365.html): administratively scoped IP multicast (239.0.0.0/8); §6.1–6.2: the IPv4 Local Scope (239.255.0.0/16) and Organization Local Scope (239.192.0.0/14)
- [RFC 3180](https://www.rfc-editor.org/rfc/rfc3180.html): GLOP addressing in 233/8 from 16-bit AS numbers
- [RFC 4291 §2.7](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.7): IPv6 multicast addresses, flags and scopes
- [RFC 3306](https://www.rfc-editor.org/rfc/rfc3306.html) and [RFC 3956](https://www.rfc-editor.org/rfc/rfc3956.html): unicast-prefix-based and embedded-RP IPv6 groups
- [RFC 1112 §6.4](https://www.rfc-editor.org/rfc/rfc1112.html#section-6.4): mapping IPv4 groups onto Ethernet addresses
- [RFC 1112 §6.1 and Appendix I](https://www.rfc-editor.org/rfc/rfc1112.html#section-6.1): time to live defaults to 1 for multicast; routers need not know which hosts belong to a group
- [RFC 988 §6.4](https://www.rfc-editor.org/rfc/rfc988.html#page-6): the 1986 plan to copy 28 bits of the group into the MAC
- [RFC 4541](https://www.rfc-editor.org/rfc/rfc4541.html): IGMP and MLD snooping switches; §2.1.2: snooping switches flood 224.0.0.0/24
- [RFC 2236](https://www.rfc-editor.org/rfc/rfc2236.html): IGMP version 2 (leave, group-specific query)
- [RFC 3376](https://www.rfc-editor.org/rfc/rfc3376.html): IGMP version 3 (source lists, timers in §8)
- [RFC 9776 §8.4](https://www.rfc-editor.org/rfc/rfc9776.html#section-8.4): the March 2025 revision of IGMP version 3; group membership interval
- [RFC 3810](https://www.rfc-editor.org/rfc/rfc3810.html): MLD version 2 for IPv6
- [RFC 7761](https://www.rfc-editor.org/rfc/rfc7761.html): PIM sparse mode (RPF, RP, register, shortest-path tree); §4.11: PIM-SM timer defaults
- [RFC 4607](https://www.rfc-editor.org/rfc/rfc4607.html): source-specific multicast for IP
- [RFC 3618](https://www.rfc-editor.org/rfc/rfc3618.html): Multicast Source Discovery Protocol
- [RFC 3446](https://www.rfc-editor.org/rfc/rfc3446.html): anycast RP using PIM and MSDP
- [RFC 4610](https://www.rfc-editor.org/rfc/rfc4610.html): anycast RP using PIM alone
- [RFC 5059](https://www.rfc-editor.org/rfc/rfc5059.html): bootstrap router mechanism for PIM; §3.1, §3.2, §3.5: bootstrap election, unicast Candidate-RP-Advertisements, and Bootstrap messages to new neighbors (No-Forward, or optionally unicast)
- [Cisco IOS, "Load Splitting IP Multicast Traffic over ECMP"](https://www.cisco.com/en/US/docs/ios/12_4t/ip_mcast/configuration/guide/mctlsplt.html): highest-address PIM neighbor by default; `ip multicast multipath`
- [FRR PIM documentation](https://docs.frrouting.org/en/latest/pim.html): `ecmp` (otherwise the first next hop found), `spt-switchover infinity-and-beyond`, SSM default range 232.0.0.0/8
