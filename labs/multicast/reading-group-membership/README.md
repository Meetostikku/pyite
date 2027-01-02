# Group membership: addressing, IGMP, MLD and snooping

## Introduction

**What this lesson covers.** Before a multicast router can build a tree across a core network, it has to answer one local question:
does anyone on this Local Area Network (LAN) want this group? And on the same LAN, the Ethernet switch
has to answer a second question: which ports should receive the frames, so that one video stream does
not flood every host on the segment?

This lesson covers the full last-hop machinery, in four steps:

- how multicast addresses are structured;
- how they map onto Ethernet;
- how hosts and routers run the Internet Group Management Protocol (IGMP) and Multicast Listener
  Discovery (MLD);
- how switches eavesdrop on both with snooping.

IGMPv3 is short for IGMP version 3, MLDv2 for MLD version 2, and so on.

**The story so far.** The module's first lesson, `mcast-primer`, tells multicast's own story: the
host group of 1985, the MBone of 1992, and where multicast runs today. This lesson tells the story
of joining: how hosts came to announce their own groups, and who wrote the protocols.

**From agents to hosts.** Steve Deering and D. R. Cheriton of Stanford University called a group that
anyone may send to an open group, and picked it over a closed one
([RFC 966 §4](https://www.rfc-editor.org/rfc/rfc966.html#section-4)). In Deering's July 1986 version, a host asked a
nearby multicast agent, in a gateway or a special-purpose host, to create, join or leave a group. A
private group had an access key, like a password, and the agent could turn a host away
([RFC 988 §8.1](https://www.rfc-editor.org/rfc/rfc988.html#page-9)).

By May 1988 that was gone, for the two reasons given under "Two choices behind the model" below. Access keys
went because routers were no longer considered trustworthy controllers of membership
([RFC 1054 Appendix III](https://www.rfc-editor.org/rfc/rfc1054.html#page-17)). RFC 1112 carried the new design into the Internet standard in
August 1989.

**The authors.** William Fenner, then at Xerox's Palo Alto research center, wrote the IGMP version 2
text; it credits the design to Rosen Sharma and Steve Deering ([RFC 2236 §11](https://www.rfc-editor.org/rfc/rfc2236.html#section-11)). Deering is
also among the authors of version 3, and Brian Haberman edited its 2025 revision, RFC 9776. MLD
version 1 was published in October 1999 by Steve Deering, William Fenner and Brian Haberman, and
version 2 in June 2004, edited by R. Vida and L. Costa. RFC 4541, the snooping advice, is by M.
Christensen, K. Kimball and F. Solensky, and draws partly on a questionnaire answered by six vendors
([RFC 4541 §1](https://www.rfc-editor.org/rfc/rfc4541.html#section-1)).

**Where this lesson fits.** This is the second lesson of the IP multicast module. The lab
`mcast-igmp-mld` shows the same machinery live, and `mcast-reading-pim-and-rpf` moves on to the routers
between the last hops.

## Before you start

This lesson assumes:

- The ideas of the module's first lesson, Multicast basics: one copy to a group address, reports and
  queries, and what Protocol Independent Multicast (PIM) and a rendezvous point (RP), the router where
  a group's receivers and sources meet, are for.
- Binary and hexadecimal: the address mapping is worked out bit by bit.
- How a switch learns Media Access Control (MAC) addresses and floods the ones it doesn't know, what a
  Virtual LAN (VLAN) is, and what the Address Resolution Protocol (ARP) does.

## Multicast address ranges and scopes

A unicast address names one network interface. A multicast group address names a *set of interested
receivers*: zero, one, or ten thousand hosts anywhere in the network. A sender does not have to join
a group to transmit to it. It simply puts the group address in the packet's destination field.

### Two choices behind the model

That model looks obvious today, but two of its choices were argued out in the 1980s:

- **Anyone may send to a group**, member or not. This open kind of group was picked over a closed one
  because it was more flexible and closer to how unicast already worked, even though it might be
  harder to implement ([RFC 966 §4](https://www.rfc-editor.org/rfc/rfc966.html#section-4)).
- **Hosts announce what they listen to, and nobody approves it.** An earlier design made a host ask an
  agent first. The change matched the Internet's lightweight routers, which hold only short-lived
  state, and it lets hosts on one network use multicast with no router present at all
  ([RFC 1054 Appendix III](https://www.rfc-editor.org/rfc/rfc1054.html#page-17)). The Introduction
  tells that story.

You still live with that trade. Joining is simple, needs no permission, and survives a router
restart, because hosts just say it again. But the network doesn't keep a group secret: any host on
the LAN can ask for any group. RFC 1112 tells a sender who worries about unwanted listeners to
encrypt, or to limit where the packets are routed ([RFC 1112 Appendix II](https://www.rfc-editor.org/rfc/rfc1112.html#page-16)).

### IPv4 ranges: who may use which group

A unicast address has an owner, the interface it is configured on. A group address has none, so
nothing in the address stops two applications from picking the same one, and then each one's
receivers get the other's packets too. Splitting the space into blocks, each with its own rule for
who may use it and how far it travels, is how IPv4 keeps groups apart.

In Internet Protocol version 4 (IPv4), the Internet Assigned Numbers Authority (IANA) reserves
`224.0.0.0/4` (`224.0.0.0` through `239.255.255.255`) for multicast (Request for Comments (RFC) 5771).
Different slices inside that block carry strict forwarding rules:

| Range | Name | Scope and forwarding rule |
|---|---|---|
| `224.0.0.0/24` | Local Network Control Block | Link-local only; routers must never forward these packets, even if Time to Live (TTL) > 1 (for example `224.0.0.1` all hosts, `224.0.0.2` all routers, `224.0.0.13` all Protocol Independent Multicast (PIM) routers, `224.0.0.22` all IGMPv3 routers) |
| `224.0.1.0/24` | Internetwork Control Block | Routable control protocols (for example Network Time Protocol (NTP) or Precision Time Protocol (PTP)) |
| `232.0.0.0/8` | Source-Specific Multicast (SSM) | Reserved for source-specific channels `(S,G)` with no rendezvous point (RFC 4607) |
| `233.0.0.0`–`233.251.255.255` | GLOP (Autonomous System (AS)-scoped) | Embeds a 16-bit AS number in the middle two octets (RFC 3180); the rest of 233/8, `233.252.0.0/14`, is the AD-HOC Block III (RFC 5771) |
| `239.0.0.0/8` | Administratively Scoped | Private multicast for one organization, analogous to RFC 1918 private unicast (RFC 2365) |

The last three rows are three answers to one question: how do you get a group nobody else is using?

- **Source-specific groups** make the question go away. Receivers ask for a source and a group
  together, so two sources can use the same group address without conflict ([RFC 4607 §2](https://www.rfc-editor.org/rfc/rfc4607.html#section-2)).
- **GLOP** derives groups from a number that is already unique, the AS number, so nobody has to
  register anything. RFC 3180 (2001) gives the need: many deployments, such as content
  providers that need fixed addresses, did not suit dynamic allocation, and there was no consensus on
  one allocation mechanism ([RFC 3180 §2](https://www.rfc-editor.org/rfc/rfc3180.html#section-2)). The catch is size: 256 groups per AS, and
  none for 32-bit AS numbers.
- **Administratively scoped groups** can be reused by every organization, because they aren't meant
  to leave it. That is only true if a boundary is configured on the edge routers.

The organization-wide block replaced a trick. Early multicast networks limited a stream's reach with
the TTL: a router interface got a threshold, and packets with too little TTL left were dropped
there. One field now did two jobs, reach and loop protection, and the schemes were hard to get
right. A router that dropped a packet for its TTL also couldn't tell the routers upstream to stop
sending ([RFC 2365 §3](https://www.rfc-editor.org/rfc/rfc2365.html#section-3)).

RFC 2365 made scoping by address the practice in 1998. It adds a warning: a misconfigured boundary
leaks, so don't rely on the scope to protect sensitive data. Encrypt it
([RFC 2365 §10](https://www.rfc-editor.org/rfc/rfc2365.html#page-6)).

<details class="deeper"><summary>Going deeper: how 239.0.0.0/8 is divided</summary>

RFC 2365 names two scopes inside the block. **239.255.0.0/16 is the Local Scope**, the smallest one:
every other boundary is also a boundary for it. **239.192.0.0/14 is the Organization Local Scope**,
and it is where an organization should carve out ranges for its own scopes. The ranges 239.0.0.0/10,
239.64.0.0/10 and 239.128.0.0/10 are unassigned. They are kept back until 239.192.0.0/14 is no
longer enough, in case a later document defines scopes larger than an organization ([RFC 2365 §6.2.1](https://www.rfc-editor.org/rfc/rfc2365.html#section-6.2.1)).
This module's labs use low addresses such as 239.1.1.1; a production plan would start from
239.192.0.0/14.

**Scoping by address.** Van Jacobson and Steve Deering presented address-based scoping at the Internet
Engineering Task Force (IETF) meeting in Toronto in July 1994, four years before RFC 2365
([RFC 2365 §3](https://www.rfc-editor.org/rfc/rfc2365.html#section-3)).

</details>

### IPv6: the scope is in the address

IPv4 needs a list of blocks, and a configured boundary, to say how far a group reaches. IPv6 made
reach a field, so a router can read it straight from the destination address.

Internet Protocol version 6 (IPv6) encodes the scope directly inside the address header (RFC 4291 §2.7).
Every IPv6 multicast address starts with `ff`, followed by a 4-bit **flags** field and a 4-bit **scope**
field, leaving 112 bits for the group identifier.

```figure
type: header
title: "IPv6 multicast address"
note: "Layout from RFC 4291 §2.7."
fields:
  - {name: "Prefix", bits: 8, value: "0xff", about: "Fixed 11111111 prefix identifying an IPv6 multicast address"}
  - {name: "Reserved", short: "0", bits: 1, value: 0, about: "Reserved flag bit, must be 0"}
  - {name: "Embedded RP", short: "R", bits: 1, about: "1 when a rendezvous point address is embedded (RFC 3956)"}
  - {name: "Prefix-based", short: "P", bits: 1, about: "1 for unicast-prefix-based multicast (RFC 3306); requires T=1"}
  - {name: "Transient", short: "T", bits: 1, highlight: true, about: "0 for permanent well-known IANA group, 1 for transient/dynamic"}
  - {name: "Scope", bits: 4, highlight: true, about: "Forwarding boundary: 2 = link-local, 5 = site-local, e = global"}
  - {name: "Group ID", bits: 112, about: "Identifies the multicast group within the given scope"}
```

```mermaid
block-beta
  columns 4
  a["ff (8 bits)<br/>multicast"] b["flags (4 bits)<br/>0 R P T"] c["scope (4 bits)<br/>2=link, 5=site, e=global"] d["group ID<br/>(112 bits)"]
```

The flags nibble says what kind of group it is:

- `T = 0` marks a permanent, well-known IANA group. Examples: `ff02::1` is all nodes on the link,
  `ff02::2` all routers on the link, `ff02::16` all MLDv2 routers, and `ff05::2` all routers in the
  site.
- `T = 1` marks a transient, dynamically assigned group.
- `P = 1` and `T = 1` together (flags = `3`, giving `ff3x::`) mark a unicast-prefix-based address.
  RFC 3306 §6 reserves these for IPv6 SSM when the prefix length is zero.

Separating the group from its reach has a neat effect: for permanent groups the number keeps its
meaning at every scope. If a group ID is assigned to time servers, scope 2 means the time servers on
this link and scope 5 the ones in this site. Transient groups get no such promise. The same address
at two sites is two unrelated groups ([RFC 4291 §2.7](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.7)).

The P flag solves the GLOP problem without GLOP's limits. It puts the network's own unicast prefix
inside the group address, so a network that has addresses also has groups, by a simple calculation
([RFC 6308 §2.1.2](https://www.rfc-editor.org/rfc/rfc6308.html#section-2.1.2)).

```show
title: Scope decides how far a group travels
text: Step through h1 sending to a link-local group and to an organization-wide group.
simplifies: rA is assumed to have a route and a tree for 239.1.1.1 toward the rest of the network.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
simulate:
  - caption: h1 sends to 224.0.0.251, inside 224.0.0.0/24. Every device on the LAN may receive it, but rA must never forward it, whatever its TTL.
    send:
      - {path: [h1, sw, rA], label: "to 224.0.0.251", color: "#1c7ed6", pdu: {proto: IPv4, Source: h1, Destination: 224.0.0.251, TTL: "255"}}
      - {path: [rA, up], label: "224.0.0.251", color: "#1c7ed6", at: 1.4, drop: link-local}
  - caption: h1 sends to 239.1.1.1, administratively scoped for the organization. rA may forward it onward, within the organization's boundary.
    send:
      - {path: [h1, sw, rA, up], label: "to 239.1.1.1", color: "#2b8a3e", pdu: {proto: IPv4, Source: h1, Destination: 239.1.1.1}}
  - caption: In IPv6 the scope is a field in the address. ff02::fb has scope 2, link-local, so it stays on the LAN; ff05::1:1 has scope 5, site, and may cross rA.
    send:
      - {path: [h1, sw, rA], label: "to ff02::fb", color: "#1c7ed6", pdu: {proto: IPv6, Destination: "ff02::fb", Flags: "0", Scope: 2 (link)}}
      - {path: [rA, up], label: "ff02::fb", color: "#1c7ed6", at: 1.4, drop: link scope}
```

```quiz
question: "An IPv6 packet is sent to `ff05::1:1`. What does the `5` tell a router?"
choices:
  - text: "The scope is site-local, so it may be forwarded inside the site but not beyond"
    correct: true
    why: "IPv6 multicast carries its scope in the fourth hex digit: 2 is link, 5 is site, e is global."
  - text: "It is the fifth group on the link"
    why: "The group ID is in the last 112 bits; the 5 is the scope field."
  - text: "It is a transient group"
    why: "Transient is the T flag, in the third hex digit; here the flags are 0."
```

## Mapping a group to an Ethernet MAC address

On an Ethernet LAN, every frame needs a 48-bit destination Media Access Control (MAC) address. You
cannot send an Address Resolution Protocol (ARP) request for a multicast group. Dozens of hosts
might belong to it, each with a different unicast MAC. Instead, the sender computes the destination
MAC from the group IP address. Every listening host programs its Network Interface Card (NIC)
hardware filter to accept that same MAC.

For IPv4 (RFC 1112 §6.4), the MAC starts with the fixed 25-bit prefix `01:00:5e` (with the 25th bit set
to `0`), followed by the **low 23 bits** of the IPv4 group address.

Worked example for `239.1.1.1`:
1. Write the four octets in binary: `11101111 . 00000001 . 00000001 . 00000001`.
2. Drop the fixed 4-bit class-D prefix (`1110`), leaving 28 variable bits.
3. Drop the next 5 bits (`1111 0`), keeping only the lowest 23 bits: `0000001 . 00000001 . 00000001`.
4. Convert those 23 bits (padded with a leading `0`) to three hex bytes (`01:01:01`) and append to
   `01:00:5e`: the Ethernet MAC is `01:00:5e:01:01:01`.

Because 5 variable IPv4 bits are discarded, **2⁵ = 32 different IPv4 groups map to the exact same MAC
address**. For example, `224.1.1.1`, `224.129.1.1`, `239.1.1.1`, and `239.129.1.1` all produce
`01:00:5e:01:01:01`. If host A listens to `239.1.1.1` and host B listens to `239.129.1.1` on the same
LAN, both NICs accept frames for both streams. Each host's IP stack then has to discard the
unwanted packets in software. Network engineers avoid assigning groups that collide in the low 23 bits.

For IPv6 (RFC 2464 §7), the mapping is cleaner: `33:33` followed by the **low 32 bits** of the IPv6
address. Thus `ff05::1:1` (low 32 bits `0001:0001`) maps to `33:33:00:01:00:01`.

**Why throw bits away?** It wasn't the first plan. The 1986 version copied all 28 bits into the MAC,
but it needed a block of Ethernet addresses that large, which had not yet been obtained
([RFC 988 §6.4](https://www.rfc-editor.org/rfc/rfc988.html#page-6)). The 23-bit rule fills exactly half of the multicast addresses that go with one manufacturer
prefix, 00-00-5E, which belongs to IANA ([RFC 9542 §2.1.3](https://www.rfc-editor.org/rfc/rfc9542.html#section-2.1.3)). The RFCs don't say why it was half.

**What it buys, and what it costs.** The sender needs no lookup and no table, and every member
computes the same answer. The price is that the card's filter is only a first sieve, and RFC 1112
treats it that way: many Ethernet cards of 1989 could hold only a few addresses, so a host may open
the card to all multicast when the list overflows, because IP checks the full group address
afterwards ([RFC 1112 §7.4](https://www.rfc-editor.org/rfc/rfc1112.html#section-7.4)). If a collision puts a heavy stream on your MAC, though, your processor
pays for every packet it throws away.

IPv6 keeps more bits but has far more to lose: 112 bits of group squeezed into 32, so over 10²⁴
possible groups share each MAC. What softens it is that the first IPv6 groups were assigned using
only the low 32 bits of the group ID ([RFC 4541 §3](https://www.rfc-editor.org/rfc/rfc4541.html#section-3)).

<details class="deeper"><summary>Going deeper: where the 23 bits and the 33-33 prefix came from</summary>

**The Ethernet mapping.** RFC 988 (1986) said that if the block of addresses for all 28 bits couldn't
be obtained, another mapping would follow ([RFC 988 §6.4](https://www.rfc-editor.org/rfc/rfc988.html#page-6)). By 1988 the text had the 23-bit
rule used today ([RFC 1054 §6.4](https://www.rfc-editor.org/rfc/rfc1054.html#section-6.4)). As for the IPv6 prefix of four hexadecimal 3s, 3333 Coyote
Hill Road in Palo Alto is the address of the Palo Alto Research Center, once part of Xerox, and IPv6's
designers habitually used 3 as an example value ([RFC 9542 §2.3.1](https://www.rfc-editor.org/rfc/rfc9542.html#section-2.3.1)).

</details>

```show
title: Two groups, one MAC, two hosts
text: Step through h1 and h2 in mcast-igmp-mld joining groups that share their low 23 bits.
simplifies: The rows come from ip maddr show dev eth1 on each host; IPv6 and link-local entries are left out.
scene:
  type: table
  refs: {"groups joined": {MAC: NIC listens for}}
  from: "mcast-igmp-mld, ip maddr on h1 and h2 (iperf -B joins), pyite/host"
tables:
  "groups joined":
    columns: [joined, MAC]
    rows:
      - ["h1: 239.1.1.1", "01:00:5e:01:01:01"]
      - ["h2: 239.1.1.2", "01:00:5e:01:01:02"]
  "NIC listens for":
    columns: [MAC, hosts]
    rows:
      - ["01:00:5e:01:01:01", h1]
      - ["01:00:5e:01:01:02", h2]
simulate:
  - caption: h1 watches 239.1.1.1 and h2 watches 239.1.1.2. Their last bytes differ, so each NIC listens for its own MAC.
  - caption: h2 also joins 239.129.1.1. Its low 23 bits are the same as 239.1.1.1's, so h2's list gains 01:00:5e:01:01:01, h1's MAC.
    tables:
      "groups joined": {set: [["h2: 239.129.1.1", "01:00:5e:01:01:01"]]}
      "NIC listens for": {set: [["01:00:5e:01:01:01", "h1, h2"]]}
    mark: {"NIC listens for": {"01:00:5e:01:01:01": warn}}
  - caption: Now both NICs accept frames for 239.1.1.1 and for 239.129.1.1. Each host's IP stack drops the group it didn't join, in software.
    mark: {"groups joined": {"h1: 239.1.1.1": warn, "h2: 239.129.1.1": warn}}
  - caption: When h2 leaves 239.129.1.1 its extra entry goes again. Choosing groups that differ in the low 23 bits avoids the overlap.
    tables:
      "groups joined": {del: ["h2: 239.129.1.1"]}
      "NIC listens for": {set: [["01:00:5e:01:01:01", h1]]}
```

```quiz
question: "Which MAC address does `239.1.1.1` map to, and why can't ARP find it?"
choices:
  - text: "`01:00:5e:01:01:01`, computed from the low 23 bits; there is no single owner for ARP to ask"
    correct: true
    why: "A group may have many members with different unicast MACs, so the MAC is derived from the address instead."
  - text: "`01:00:5e:ef:01:01`, the full address in hex"
    why: "Only the low 23 bits fit; the top 5 variable bits (including most of 239) are dropped."
  - text: "The MAC of the router that forwards it"
    why: "Multicast frames use a group MAC so every member's NIC can accept them."
```

## How IGMP works: queries, reports and versions

Once a host's NIC is programmed, the host still has to tell its local router which groups it wants.
IGMP (IP protocol number `2`) handles that host-to-router conversation on IPv4 LANs. Every IGMP packet
is sent with **TTL 1**, so it never crosses a router. IGMPv2 and v3 messages also carry the IPv4
**Router Alert** option (RFC 2113). It makes routers inspect them in the control plane, the router's
own protocol processing, even when they are addressed to a group the router has not joined.

Two early design choices explain most of what you'll see in a capture. **The router asks everyone at
once, and never learns who the members are.** It needs to know only that at least one host on the
network wants the group, because one copy on the wire serves them all. That keeps its table small:
one entry per group, not one per viewer.

**Hosts wait a random time before answering.** If two hundred hosts replied the moment a query
arrived, the router would face what RFC 1112 calls an implosion of reports. A random delay spreads
them out. In versions 1 and 2 the report also goes to the group itself, so the other members
overhear it and stay quiet. Usually one report per group is enough ([RFC 1112 Appendix I](https://www.rfc-editor.org/rfc/rfc1112.html#page-12)).

IGMP wasn't always this careful about leaving. Picture a viewer flicking through television channels on a
LAN, each channel a different group. In IGMP version 1 (RFC 1112, August 1989) a host had no way
to say "I'm done". Only two messages existed, the router's query and the host's report. The router
sent queries "no more than once a minute", and it assumed a group was empty only after some number
of queries went unanswered. Until then the old channel kept pouring onto the LAN, on top of the new
one.

RFC 2236 (November 1997) gave that gap a name, **leave latency**: the time between
the last host leaving a group and the routing protocol hearing about it. **Version 2 added an
explicit Leave message, and a query sent to the group itself to check that nobody else still wants
it**, so the end of membership is reported quickly. Version 3 (RFC 3376, October 2002) then added
source filtering, which source-specific multicast needs: a host can ask for a group from one sender
only.

Version 2 also closed a second gap. On a LAN with several routers, one of them, the **querier**, should
do the asking. Version 1 left the choice of querier to whichever multicast routing protocol the routers ran, and different protocols chose
differently, so one network could end up with two routers asking. Version 2 put one election rule
inside IGMP itself ([RFC 2236 Appendix I](https://www.rfc-editor.org/rfc/rfc2236.html#section-13)).

```show
title: Leaving a group, IGMP version 1 against version 2
text: Step through h1 switching off a channel, first with no Leave message, then with one.
simplifies: One host on the LAN and no other members; the version 1 wait is drawn as one silent query, though RFC 1112 leaves the number of queries open.
stage:
  nodes:
    src: {at: [40, 120], label: channel source, kind: host}
    r1: {at: [300, 120], label: r1 (querier)}
    h1: {at: [560, 120], label: h1, kind: host}
  links: [src-r1, r1-h1]
simulate:
  - caption: h1 watches group 239.1.1.1, so r1 forwards the channel onto h1's LAN.
    send:
      - {path: [src, r1, h1], label: "239.1.1.1 stream", color: "#2b8a3e"}
  - caption: IGMP version 1. h1 switches the channel off, but version 1 has no Leave message, so it says nothing and the stream keeps arriving.
    send:
      - {path: [src, r1, h1], label: "239.1.1.1 stream (unwanted)", color: "#e8590c"}
    ports: {r1:h1: {text: still forwarding, tone: warn}}
  - caption: r1 queries no more than once a minute and stops only after queries go unanswered, so the unwanted stream runs on for a minute or more.
    send:
      - {path: [r1, h1], label: "General Query", color: "#7048e8", pdu: {proto: IGMPv1 Query, Destination: 224.0.0.1}}
    ports: {r1:h1: {text: "a minute or more", tone: bad}}
  - caption: IGMP version 2 (1997). h1 sends a Leave to all routers, and r1 asks the group itself whether anyone still wants it.
    send:
      - {path: [h1, r1], label: "Leave 239.1.1.1", color: "#c92a2a", pdu: {proto: IGMPv2 Leave, Destination: 224.0.0.2, Group: 239.1.1.1}}
      - {path: [r1, h1], label: "anyone for 239.1.1.1?", color: "#7048e8", at: 0.6}
  - caption: Nobody answers, so r1 stops forwarding about 2 s after the leave with default timers. Version 3 (2002) kept this and added source filtering.
    ports: {r1:h1: {text: "stopped after ~2 s", tone: ok}}
```

Three versions exist, and version 3 (RFC 3376) is the modern default:

- **IGMPv1 (RFC 1112):** Hosts send Membership Reports (`0x12`), routers send General Queries (`0x11`),
  which ask about every group at once.
  There is no Leave message; a router only stops forwarding after a silent host times out.
- **IGMPv2 (RFC 2236):** Adds an explicit **Leave Group** message (`0x17`, sent to `224.0.0.2`, all
  routers), **Group-Specific Queries** to check whether any other host still wants the group, and
  **Querier Election** when multiple routers share a LAN. Reports (`0x16`) go to the group address
  itself, and hosts suppress duplicate reports if they hear another host report the same group first.
- **IGMPv3 (RFC 3376):** Adds **source filtering**, so a host can name which sources it wants or
  blocks. It drops report suppression: every host answers every query, which helps snooping switches.
  And it packs multiple groups into a single **Version 3 Membership Report** (`0x22`) sent to
  `224.0.0.22`.

**Why version 3 made hosts talk more.** Dropping suppression looks like a step back, since every
member now answers. The authors gave four reasons ([RFC 3376 Appendix A.2](https://www.rfc-editor.org/rfc/rfc3376.html#appendix-A.2)):

- a router may want to track each host, to act on a leave faster or for accounting;
- suppression works badly with snooping switches, many of which had to hide reports from other hosts
  to keep it from doing harm;
- hosts have fewer messages to process, so their code is simpler;
- one version 3 report carries many groups, which wins back much of the traffic.

The new report address, 224.0.0.22, was chosen with switches in mind too: the RFC says it is there
to assist Layer 2 switches in snooping ([RFC 3376 Appendix B](https://www.rfc-editor.org/rfc/rfc3376.html#appendix-B)).
The effect is that a switch can pick out version 3 reports by one address instead of watching every group.

In March 2025 the version 3 specification was reissued as RFC 9776, an Internet Standard. It replaces RFC 3376, stays compatible with it, and changes the definition of two
timers, one of which you'll meet below ([RFC 9776 Appendix C](https://www.rfc-editor.org/rfc/rfc9776.html#appendix-C)). The timers in this lesson are the ones in RFC 3376.

The query below does a second job besides asking. Its last fields tell the other routers which
timers the querier uses, so that a standby router doesn't age groups out on a different clock.

```figure
type: header
title: "IGMPv3 Membership Query"
note: "Layout from RFC 3376 §4.1."
fields:
  - {name: "Type", bits: 8, value: "0x11", about: "Membership Query (always 0x11)"}
  - {name: "Max Resp Code", short: "Max Resp", bits: 8, highlight: true, about: "Maximum time hosts have to reply (in 1/10 s units, or floating-point if >= 128)"}
  - {name: "Checksum", bits: 16, about: "16-bit one's complement checksum over the entire IGMP message"}
  - {name: "Group Address", bits: 32, highlight: true, about: "0.0.0.0 for a General Query, or the target group for a Group-Specific Query"}
  - {name: "Reserved", short: "Resv", bits: 4, value: 0, about: "Zeroed on transmission, ignored on receipt"}
  - {name: "Suppress Router-Side Processing", short: "S", bits: 1, about: "1 tells other routers not to lower their timers for this query"}
  - {name: "Querier's Robustness Variable", short: "QRV", bits: 3, about: "How much loss to plan for (default 2): IGMP survives QRV − 1 lost packets, and the timers are built from it"}
  - {name: "Querier's Query Interval Code", short: "QQIC", bits: 8, about: "Encodes the Query Interval (default 125 s) for non-querier routers"}
  - {name: "Number of Sources", short: "Num Sources", bits: 16, about: "Count (N) of 32-bit source addresses that follow (0 for General Query)"}
  - {name: "Source Addresses", bytes: var, about: "N 32-bit IPv4 source addresses (empty for General or Group-Specific Queries)"}
```

<details class="deeper"><summary>Going deeper: what is inside an IGMP query</summary>

An IGMP version 2 message is 8 bytes: type, **Max Response Time** in tenths of a second, checksum,
and a group address. A general query carries group `0.0.0.0` ("all groups") and goes to `224.0.0.1`;
a group-specific query carries the group and goes to that group, so only its members process it.

The version 3 query (RFC 3376 §4.1) keeps those 8 bytes, so an older host can still read it, and
adds:

- an **S flag** ("suppress router-side processing"), set on queries after a leave so other routers
  don't lower their timers;
- the querier's robustness variable (QRV) and query interval code (QQIC), so non-queriers learn the
  querier's timers;
- a list of sources. With sources, it becomes a **group-and-source-specific query**: "does anyone
  still want 239.1.1.1 from 192.168.1.10?". It is how a router checks a source after one host blocks
  it.

The response field is a code, not plain tenths: values up to 127 are tenths of a second (12.7 s
at most), and from 128 the code is a small floating-point number that reaches about 53 minutes.
A host picks a random delay between 0 and that value before it answers, which spreads the replies
of a busy LAN across the whole window.

</details>

### IGMPv3 filter modes and group records

Instead of a simple "join" or "leave", an IGMPv3 host describes its reception state for each group as a
**filter mode** plus a list of source addresses (RFC 3376 §4.2.12):

- **Include (`INCL`):** Deliver traffic *only* from the listed sources. `INCLUDE {192.168.1.10}` is a
  source-specific join. `INCLUDE {}` (an empty source list) means "I want no sources at all". That is
  how an IGMPv3 host leaves a group.
- **Exclude (`EXCL`):** Deliver traffic from *every* source *except* the listed ones. `EXCLUDE {}`
  (exclude nothing) means "send me any source for this group". It is the IGMPv3 equivalent of an old
  IGMPv2 any-source join.

Each group inside a `0x22` report carries one of six **Group Record Types**:

| Record type | Code | Sent when | Example meaning |
|---|---|---|---|
| `MODE_IS_INCLUDE` (`IS_IN`) | 1 | Answering a query | Current state is `INCLUDE` these sources |
| `MODE_IS_EXCLUDE` (`IS_EX`) | 2 | Answering a query | Current state is `EXCLUDE` these sources (empty list = any source) |
| `CHANGE_TO_INCLUDE_MODE` (`TO_IN`) | 3 | Host state change | Switched to `INCLUDE`; `TO_IN {}` is an IGMPv3 leave |
| `CHANGE_TO_EXCLUDE_MODE` (`TO_EX`) | 4 | Host state change | Switched to `EXCLUDE`; `TO_EX {}` is an immediate any-source join |
| `ALLOW_NEW_SOURCES` (`ALLOW`) | 5 | Host state change | Add these sources to an `INCLUDE` list (or remove from `EXCLUDE`) |
| `BLOCK_OLD_SOURCES` (`BLOCK`) | 6 | Host state change | Remove these sources from an `INCLUDE` list (or add to `EXCLUDE`) |

The table has two families for one reason: the router must tell a routine answer from news. An
answer to a query only refreshes what the router already knows. A change needs action, such as
asking whether anyone else still wants the group. If the two looked alike, the router would have to
treat every report as a possible change, with more work for it and more IGMP on the network
([RFC 3376 Appendix A.1](https://www.rfc-editor.org/rfc/rfc3376.html#appendix-A.1)).

Worked example: a host tunes to `239.1.1.1` from any source.

1. It immediately sends an unsolicited IGMPv3 report to `224.0.0.22`, with a `TO_EX {}` record for
   `239.1.1.1`. It sends it Robustness Variable times in all, so twice by default, in case one is
   lost. (That variable is a setting for how much packet loss to plan for; the section on timers
   explains it.)
2. Later the router sends a General Query to `224.0.0.1`. The host waits a random fraction of the
   **Max Response Time**, so a busy LAN doesn't answer in one burst. Then it replies with `IS_EX {}`
   for `239.1.1.1`.
3. When the host tunes away, it sends `TO_IN {}`.

```show
title: An IGMPv3 host's life in one group
text: Step through h1 in mcast-igmp-mld tuning to 239.1.1.7 for 45 s, answering two queries and tuning away.
simplifies: Times count from h1's first report; the other groups' records are left out of the table.
scene:
  - type: ladder
    parties: [{h1: h1 192.168.2.10}, {r1: r1 asks (querier)}]
    from: "mcast-igmp-mld, tcpdump -v igmp and vtysh on r1, FRR 10.4.1"
  - type: table
tables:
  "r1: 239.1.1.7":
    columns: [field, value]
    rows: []
simulate:
  - caption: "h1 tunes in. Its record says \"now any source\": exclude no sources (CHANGE_TO_EXCLUDE). It repeats it 0.8 s later in case one is lost."
    send:
      - {from: h1, to: r1, label: "join 239.1.1.7, any source (to_ex)", time: "0 s", pdu: {proto: IGMPv3 Report, Destination: 224.0.0.22, Record: "to_ex, 0 sources", Group: 239.1.1.7}}
      - {from: h1, to: r1, label: "join again (to_ex)", time: "+0.821 s", at: 0.5}
    tables: {"r1: 239.1.1.7": {set: [[filter mode, "EXCL (any source)"], [timer, "00:01:05"], [version, "3"]]}}
  - caption: r1's general query arrives. h1 waits a random part of the 10 s, 9.3 s this time, then reports where it stands, still any source (MODE_IS_EXCLUDE), together with its other group.
    send:
      - {from: r1, to: h1, label: "who wants what? (general query)", time: "+6.589 s", pdu: {proto: IGMPv3 Query, Source: 192.168.2.1, Destination: 224.0.0.1}}
      - {from: h1, to: r1, label: "still in both groups (is_ex)", time: "+15.861 s", at: 0.5}
  - caption: The next query, 30 s later, draws the same answer, 7.9 s after it.
    send:
      - {from: r1, to: h1, label: "who wants what? (general query)", time: "+36.590 s"}
      - {from: h1, to: r1, label: "still in both groups (is_ex)", time: "+44.533 s", at: 0.5}
  - caption: "h1 tunes away. Its record says \"now only these sources\", and lists none (CHANGE_TO_INCLUDE): IGMPv3's leave. Within a millisecond r1 asks if anyone else wants the group, allowing 1.0 s."
    send:
      - {from: h1, to: r1, label: "leave 239.1.1.7 (to_in, 0 sources)", time: "+45.016 s", pdu: {proto: IGMPv3 Report, Destination: 224.0.0.22, Record: "to_in, 0 sources", Group: 239.1.1.7}}
      - {from: r1, to: h1, label: "anyone for 239.1.1.7?", time: "+45.017 s", at: 0.5, pdu: {proto: IGMPv3 Query, Destination: 239.1.1.7, Max resp time: 1.0 s}}
  - caption: h1 repeats its leave, and r1 keeps asking for 2 s, the last time at +47.017 s. Nobody answers, and 239.1.1.7 is gone from show ip igmp groups.
    send:
      - {from: h1, to: r1, label: "leave again (to_in)", time: "+45.814 s"}
      - {from: r1, to: h1, label: "anyone for 239.1.1.7?", time: "+47.017 s", at: 0.5}
    tables: {"r1: 239.1.1.7": {del: [filter mode, timer, version], set: [[state, removed]]}}
```

### Backward compatibility with IGMPv2 hosts

An IGMPv3 router can coexist with an older IGMPv2 host on the same LAN (RFC 3376 §7.3.2). The router
tracks a **compatibility mode per group**, not just per interface. Say an IGMPv2 report (`0x16`)
arrives for `239.1.1.2`. The router starts the **Older Version Host Present** timer for `239.1.1.2`.
Until the timer expires, it runs that group in version 2 mode, which drops the source filtering a
version 3 host such as a source-specific `INCLUDE` join relies on (RFC 3376 §7.3.2 names the block
records and the source lists in exclude-mode changes). Meanwhile `239.1.1.1` stays in full version 3 mode.

This is a deliberate compromise in favor of the older box. Version 2 has no way to name a source, so
the only safe reading of its report is "from anyone". Honoring a newer host's "not from that sender"
would cut a stream the older host may be watching. The cost lands on the version 3 hosts: they can
still join and leave, but until the old host is gone, source filtering for that group stops working.

<details class="deeper"><summary>Going deeper: the compatibility rules in full</summary>

On the router (RFC 3376 §7.3.2), an IGMPv2 report for a group starts that group's Older Version
Host Present timer, set to the group membership interval (260 s by default; the section on timers
explains it). While it runs, the router:

- translates an IGMPv2 report into "any source" (IS_EX with an empty list);
- ignores source lists in `TO_EX` records, and ignores `BLOCK` records;
- treats an IGMPv2 leave like `TO_IN {}`.

The RFC doesn't say why it ignores them. The likely reason is that blocking a source for one host
could cut it off for the IGMPv2 host, which can't say which sources it wants. When the timer expires without another IGMPv2 report, the group returns to version 3 behavior.

Hosts adapt the other way (RFC 3376 §7.2). A host that hears an IGMPv1 or IGMPv2 query falls back to
that version on that interface and answers with older reports until it has heard no older query
for the Older Version Querier Present timeout. Two routers on one LAN running different versions
confuse each other, so RFC 3376 §7.3.1 asks the administrator to configure every router on a link to
the lowest version present.

</details>

```show
title: One IGMPv2 host downgrades one group
text: Step through rA tracking compatibility mode per group.
simplifies: The Older Version Host Present timer (260 s by default) is not drawn.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
tables:
  "rA: compatibility mode":
    columns: [group, mode]
    rows:
      - [239.1.1.1, v3]
      - [239.1.1.2, v3]
simulate:
  - caption: h3 runs an old IGMPv2 stack and sends a version 2 report for 239.1.1.2.
    send:
      - {path: [h3, sw, rA], label: "v2 report 239.1.1.2", color: "#e8590c", pdu: {proto: IGMPv2 Report, Type: "0x16", Group: 239.1.1.2}}
  - caption: rA starts the Older Version Host Present timer for 239.1.1.2 and treats only that group in version 2 mode, ignoring block records and exclude lists for it. 239.1.1.1 stays in full version 3.
    tables: {"rA: compatibility mode": {set: [[239.1.1.2, "v2 (older host present)"]]}}
    ports: {rA:sw: {text: 239.1.1.2 in v2, tone: warn}}
```

```quiz
question: "How does an IGMPv3 host leave a group, given IGMPv3 has no Leave message?"
choices:
  - text: "It sends a report with a CHANGE_TO_INCLUDE record and an empty source list"
    correct: true
    why: "Include no sources means it wants nothing from the group; the router then runs the group-specific queries."
  - text: "It stops answering queries and waits for the group to time out"
    why: "That is how IGMPv1 hosts leave; v3 signals the change at once."
  - text: "It sends an IGMPv2 Leave to 224.0.0.2"
    why: "That's the v2 message; a v3 host uses a state-change record in a 0x22 report."
```

```quiz
question: "An IGMPv2 host reports 239.1.1.2 on a LAN where other hosts use IGMPv3. What does the router do?"
choices:
  - text: "It runs 239.1.1.2 in version 2 mode, ignoring block records and exclude lists for that group only"
    correct: true
    why: "Compatibility mode is per group, so other groups keep full version 3 behavior."
  - text: "It drops the whole interface back to IGMPv2"
    why: "RFC 3376 tracks the older-version host per group, not per interface."
  - text: "It ignores the v2 report"
    why: "Routers must keep serving older hosts, so the report is honored in v2 mode."
```

## Timers, querier election and leave latency

IGMP is soft-state: memberships expire unless refreshed. A viewer whose box crashes or whose cable
is pulled never says goodbye, so silence has to mean something. The cost is a steady trickle of
queries and reports, and a wait before silence counts.

How long a wait? Long enough that one lost packet doesn't cut off a viewer, short enough that
a dead stream doesn't fill the link for long. The numbers below are that balance. They also have to
agree with each other: the RFC requires settings that differ from the defaults to match on every
system on the link ([RFC 3376 §8](https://www.rfc-editor.org/rfc/rfc3376.html#section-8)).

RFC 3376 §8 builds most of its timers from three base knobs:

- the **Query Interval (QI)**, `125 s` by default: the time between General Queries;
- the **Max Response Time (MRT)**, `10 s` by default: how long a host may wait before it answers;
- the **Querier's Robustness Variable (QRV)**, `2` by default: how much loss to plan for. IGMP
  survives QRV − 1 lost packets, so one.

From those three come the timers:

| Timer | Formula (RFC 3376 §8) | Default | Role |
|---|---|---|---|
| Startup Query Interval | `QI / 4` | `31.25 s` | Faster queries at boot (sent `QRV` times) so the router learns active groups quickly |
| Group Membership Interval (GMI) | `(QRV × QI) + MRT` | `260 s` | How long a group stays alive without a refreshing report |
| Other Querier Present Interval (OQPI) | `(QRV × QI) + (MRT / 2)` | `255 s` | How long a non-querier waits in silence before taking over as querier |
| Last Member Query Interval (LMQI) | configurable | `1 s` | Spacing between Group-Specific Queries after a leave |
| Last Member Query Count (LMQC) | `QRV` | `2` | Number of Group-Specific Queries sent on a leave |
| Last Member Query Time (LMQT) | `LMQI × LMQC` | `2 s` | Total **leave latency** before forwarding stops |

Each knob trades one thing for another ([RFC 3376 §8.14](https://www.rfc-editor.org/rfc/rfc3376.html#section-8.14)):

- A **longer query interval** means less IGMP traffic, but a vanished host's stream runs on for
  longer.
- A **longer response time** spreads the answers out more, so a large LAN sees no burst. In a
  group-specific query it also makes leaving slower.
- A **higher robustness variable** suits a lossy network, such as a poor wireless link. It makes
  leaving slower too, because the router asks more times before it believes the silence.

Watch the second row if you compare a newer router with this table. RFC 9776 adds the response time
**twice** to the Group Membership Interval, which gives 270 s with the defaults instead of 260 s
([RFC 9776 §8.4](https://www.rfc-editor.org/rfc/rfc9776.html#section-8.4)). The change came from a reported error in the older text.

### Querier election

If two routers share a LAN and both sent General Queries, hosts would answer twice as often for no
benefit. Every IGMP router starts in the **Querier** state and sends queries. Whenever a router hears a
query from a **lower IPv4 source address**, it transitions to **Non-Querier**, stops sending General
Queries, and starts the Other Querier Present timer (RFC 3376 §6.6.2). Every subsequent query from the
elected querier resets that timer. If the querier fails and the timer reaches zero, the standby router
transitions back to **Querier** and resumes polling.

```mermaid
stateDiagram-v2
  [*] --> Querier: IGMP enabled
  Querier --> NonQuerier: hears query from lower IP
  NonQuerier --> NonQuerier: hears query from lower IP (reset OQPI)
  NonQuerier --> Querier: OQPI timer expires
```

The RFCs don't say why the lowest address wins rather than the highest. What the rule does buy is
that every router reaches the same answer from a query it had to receive anyway, with no extra
message and nothing to configure. The weakness is the same simplicity: any machine on the LAN that
sends a query from a lower address takes over the job. If it then goes silent and ignores leaves,
unwanted streams can run on for up to the Group Membership Interval ([RFC 3376 §9.1](https://www.rfc-editor.org/rfc/rfc3376.html#section-9.1)).

A subtle design point: **the IGMP querier does not have to be the multicast forwarder**. Querying only
keeps host reports flowing onto the LAN; forwarding is controlled by PIM.

```show
title: Querier election, and the standby taking over
text: Step through r1 and r2 in mcast-igmp-mld, whose 30 s query interval makes the standby's timer 65 s.
simplifies: The lab's query interval is 30 s, so the Other Querier Present timer is 2 × 30 + 10/2 = 65 s, not the default 255 s.
scene:
  type: lanes
  lanes: [{r1: r1 192.168.2.1}, {r2: r2 192.168.2.2}]
  slots: [{s0: "r2 starts (0 s)"}, {s7: "+7.1 s"}, {s37: "+37.1 s"}, {s41: "+40.8 s cable out"}, {s102: "+102.1 s"}, {s141: "+137.5 s cable in"}]
  from: "mcast-igmp-mld Task 3 and the cable pull, tcpdump on sw1 and vtysh on r2, FRR 10.4.1"
simulate:
  - caption: IGMP comes up on r2. Like every router it starts as the one who asks (querier) and sends a query.
    pins: {now: s0}
    mark: {r1.s0: {text: asks (querier), tone: ok}, r2.s0: {text: "asks too (local)", tone: info}}
  - caption: r1's query arrives 70 ms after r2's second startup query. Its source, .1, is lower, so r2 stands down and only listens (other).
    pins: {now: s7}
    mark: {r1.s7: {text: query, tone: ok}, r2.s7: {text: "listens, 65 s (other)", tone: muted}}
  - caption: Each of r1's queries, every 30 s, restarts r2's timer.
    pins: {now: s37}
    mark: {r1.s37: {text: query, tone: ok}, r2.s37: {text: timer restarts, tone: muted}}
  - caption: r1's LAN cable is pulled, 3.7 s after its last query. r2 still listens (other) 32 s later.
    pins: {now: s41}
    mark: {r1.s41: {text: cable out, tone: bad}, r2.s41: {text: still listens (other), tone: warn}}
  - caption: 65.001 s after r1's last query, r2's timer runs out. It takes over the asking (querier) and sends a query, though only r1 runs PIM and could bring a channel in.
    pins: {now: s102}
    mark: {r2.s102: {text: "asks now (local)", tone: ok}}
  - caption: The cable goes back. r1's startup query has the lower address again, and r2 goes back to listening (other).
    pins: {now: s141}
    mark: {r1.s141: {text: asks again (querier), tone: ok}, r2.s141: {text: listens (other), tone: muted}}
```

### Leave latency

A host leaves with a Leave (`0x17` in IGMPv2) or `TO_IN {}` (in IGMPv3). The router cannot cut the
stream at once, because another host on the same LAN might still be watching. Instead, the querier
lowers the group's timer to `LMQT`. It sends `LMQC` **Group-Specific Queries** addressed to the group
itself (`239.1.1.1`), spaced `LMQI` apart (RFC 3376 §6.4.2).

- If another viewer answers, the timer jumps back to `GMI` and the stream continues uninterrupted.
- If nobody answers, forwarding stops after `LMQT` (2 seconds by default).

Because the router asks before it acts, a mistaken or forged leave can't take a stream away from
someone who is watching. It only causes a few extra packets ([RFC 2236 §10](https://www.rfc-editor.org/rfc/rfc2236.html#section-10)). Two seconds is the price
of that safety. For a viewer it means the old channel and the new one share the link for a moment,
which matters most on a line that can only just carry one of them.

Shortening `LMQI` speeds up channel zapping. Set it too low, though, and a busy host that can't
reply in time is cut off.

```show
title: Leave latency, and a viewer who stays
text: Step through h2 leaving 239.1.1.1 while h1 still watches, then h2 leaving a group nobody else wants.
simplifies: r2's copies of the queries are left out; times count from each leave.
scene:
  type: ladder
  parties: [{h2: h2 (version 2)}, {r1: r1 asks (querier)}, {h1: h1 (version 3)}]
  from: "mcast-igmp-mld, tcpdump on r1 eth2: the lab's Part 4 capture, then a Dec 19 run"
simulate:
  - caption: h2 leaves 239.1.1.1 with an explicit leave to 224.0.0.2. r1 lowers the group's timer and asks the group itself if anyone still wants it (a group-specific query), allowing 1.0 s.
    send:
      - {from: h2, to: r1, label: "I'm leaving 239.1.1.1 (leave)", time: "0 s", pdu: {proto: IGMPv2 Leave, Destination: 224.0.0.2, Group: 239.1.1.1}}
      - {from: r1, to: h1, label: "anyone for 239.1.1.1?", time: "0 s", at: 0.5, pdu: {proto: IGMPv3 Query, Destination: 239.1.1.1, Max resp time: 1.0 s}}
  - caption: h1 still watches, so it reports 0.21 s later. The timer goes back up and the stream never stops.
    send:
      - {from: h1, to: r1, label: "still watching (v3 report)", time: "+0.210 s"}
    mark: {r1: {text: keeps 239.1.1.1, tone: ok}}
  - caption: Later h2 leaves 239.1.1.9, which only it had joined. The group's timer drops from 66 s to 1 s, and r1 queries at once.
    send:
      - {from: h2, to: r1, label: "I'm leaving 239.1.1.9 (leave)", time: "0 s"}
      - {from: r1, to: h1, label: "anyone for 239.1.1.9?", time: "+0.002 s", at: 0.5}
    mark: {r1: {text: "timer 1 s", tone: warn}}
  - caption: Nobody answers. r1 asks once more a second later; when the 2 s it waits after a leave (the last member query time) run out, it stops forwarding the group.
    send:
      - {from: r1, to: h1, label: "anyone for 239.1.1.9?", time: "+1.002 s"}
    mark: {r1: {text: stops 239.1.1.9, tone: muted}}
```

```quiz
question: "rA is 192.168.10.1 and rB is 192.168.10.2. Which is the IGMP querier, and what happens if it fails?"
choices:
  - text: "rA, the lower address; rB takes over once its Other Querier Present timer (255 s by default) expires"
    correct: true
    why: "A router that hears a query from a lower address goes Non-Querier and waits; silence lets it resume."
  - text: "rB, the higher address; rA takes over at once"
    why: "IGMP elects the lowest address, and takeover waits for the timer."
  - text: "Both keep querying; hosts answer the first one"
    why: "Election exists so hosts aren't asked twice."
```

```quiz
question: "Why does a leave cost about 2 seconds by default?"
choices:
  - text: "The router sends 2 group-specific queries 1 s apart before it stops, in case another host still wants the group"
    correct: true
    why: "LMQT = LMQI × LMQC = 1 s × 2. Shortening LMQI speeds up channel changes but risks cutting off a slow host."
  - text: "The host waits 2 s before sending its leave"
    why: "The leave goes out immediately; the wait is on the router."
  - text: "PIM needs 2 s to prune the branch"
    why: "This is the last-hop IGMP timer; PIM pruning happens upstream afterwards."
```

## MLDv2: the IPv6 equivalent

IPv6 replaces IGMP with **MLD**. MLD is carried inside Internet Control Message Protocol version 6
(ICMPv6), rather than in its own IP protocol number (RFC 3810). Every MLDv2 packet is sent from the
host's or router's **link-local (`fe80::`) address**. It has **Hop Limit 1** and the IPv6 **Router
Alert** Hop-by-Hop option. Using link-local addresses means MLD works even before a host acquires a global IPv6 address.

Each MLD version follows an IGMP version closely, so what you learned above carries over: MLDv1 is the
IPv6 copy of IGMPv2, and MLDv2 of IGMPv3. The Router Alert option is there
for the same reason as in IPv4: a report may be addressed to a group the router itself doesn't
listen to, and without the option it would have no cause to look inside ([RFC 3810 §5](https://www.rfc-editor.org/rfc/rfc3810.html#section-5)).

There is one exception to the link-local rule, and it comes from IPv6's own start-up. Before a host
may use an address, it checks that nobody else has it, and that check needs a multicast group. So
the host must report a group before it has any usable address, and it sends that report from the
unspecified address, all zeros. Routers ignore such a report, so the host reports again once its
link-local address is ready ([RFC 3810 §5.2.13](https://www.rfc-editor.org/rfc/rfc3810.html#section-5.2.13)).

| Feature | IGMPv3 (RFC 3376) | MLDv2 (RFC 3810) |
|---|---|---|
| Transport | IPv4 protocol 2 | ICMPv6 (IPv6 next header 58) |
| Query message | Type `0x11` to `224.0.0.1` (general) or group | ICMPv6 Type `130` to `ff02::1` (general) or group |
| Report message | Type `0x22` to `224.0.0.22` | ICMPv6 Type `143` to `ff02::16` |
| Source address | Interface IPv4 address | Link-local `fe80::` address |
| Querier election | Lowest IPv4 address | Lowest link-local IPv6 address |
| Filter modes & timers | `INCLUDE` / `EXCLUDE`, same formulas | Identical (`QI=125 s`, `MRT=10 s`, `QRV=2`) |

<details class="deeper"><summary>Going deeper: MLDv1, and why IPv6 can't live without MLD</summary>

MLD version 1 (RFC 2710) is the IPv6 copy of IGMPv2: a query (ICMPv6 type 130), a report sent to
the group (type 131) and a **Done** message to `ff02::2` (type 132), with report suppression and no
source lists. MLDv2 keeps type 130 for its longer query and adds the type 143 report. The
compatibility rules match IGMP's: one MLDv1 host puts its group into "any source" mode.

IPv6 depends on multicast for its own plumbing. Neighbor Discovery, which replaces ARP, sends its
address lookups to a **solicited-node** group: `ff02::1:ff` followed by the low 24 bits of the
target's unicast address. Every IPv6 host joins one such group per address, and announces it with
MLD. A host with three addresses on one link therefore reports up to three solicited-node groups
(fewer when the low 24 bits match). If MLD snooping drops those reports, neighbor lookups fail and
plain unicast IPv6 breaks.

</details>

```show
title: MLDv2 elects by link-local address
text: Step through two IPv6 routers on the LAN electing an MLD querier.
simplifies: rA's link-local is fe80::99 and rB's is fe80::10, matching the question below.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
start:
  ports: {rA:sw: {text: "fe80::99", tone: info}, rB:sw: {text: "fe80::10", tone: info}}
simulate:
  - caption: Both send MLDv2 General Queries, ICMPv6 type 130, from their link-local addresses to ff02::1, with Hop Limit 1.
    send:
      - {path: [rA, sw], label: "Query fe80::99", color: "#1c7ed6", pdu: {proto: MLDv2 Query, Type: "130", Source: "fe80::99", Destination: "ff02::1", Hop Limit: "1"}}
      - {path: [rB, sw], label: "Query fe80::10", color: "#1c7ed6", pdu: {proto: MLDv2 Query, Type: "130", Source: "fe80::10", Destination: "ff02::1", Hop Limit: "1"}}
  - caption: rA hears a lower link-local address, fe80::10, and becomes Non-Querier. Global addresses play no part.
    send:
      - {path: [rB, sw, rA], label: "Query fe80::10", color: "#1c7ed6"}
    ports: {rA:sw: {text: Non-Querier, tone: muted}, rB:sw: {text: Querier, tone: ok}}
  - caption: h1 reports with an MLDv2 report, ICMPv6 type 143, sent to ff02::16, all MLDv2 routers.
    send:
      - {path: [h1, sw, rB], label: MLDv2 Report, color: "#2b8a3e", pdu: {proto: MLDv2 Report, Type: "143", Destination: "ff02::16", Group: "ff05::1:1", Record: TO_EX (4)}}
```

## IGMP and MLD snooping on switches

An Ethernet switch learns unicast MAC addresses by inspecting the **source MAC** of every incoming
frame. A multicast group MAC (`01:00:5e:…` or `33:33:…`) is *never* used as a source MAC. So an
unmanaged switch has no idea which ports want a group. It floods every multicast frame out of every
port in the Virtual LAN (VLAN), turning multicast back into broadcast at Layer 2.

For an ARP request, meant for everyone, that is exactly right. For a video stream it isn't: on a
segment where nobody is watching, the link is busy carrying frames that every host throws away
([RFC 4541 §1](https://www.rfc-editor.org/rfc/rfc4541.html#section-1)).

**IGMP/MLD snooping** (RFC 4541) fixes this without turning the switch into a router. The switch
eavesdrops on IGMP and MLD control packets crossing its ports and builds a **Multicast Database (MDB)**:

1. **Member ports:** When a Membership Report for group `G` arrives on port `p`, the switch records
   `(G → p)` in its MDB and refreshes that entry's aging timer.
2. **Router ports:** When a General Query arrives on port `r`, the switch marks `r` as
   a **router port**. All multicast traffic and all host reports are forwarded toward router ports, so
   routers never miss a receiver or a local sender.
3. **Selective forwarding:** Data frames for `G` are copied *only* to `G`'s member ports and to router
   ports. All other ports receive nothing.

A query is not the only sign of a router. RFC 4541 §2.1.1 also lists multicast router discovery
messages and manual configuration. The Linux bridge treats a PIM Hello, the message PIM routers use to
find each other, as a sign too, per its
[source](https://github.com/torvalds/linux/blob/master/net/bridge/br_multicast.c).

```mermaid
flowchart TD
  Q["Router sends Query on eth1"] --> RP["Switch marks eth1 as router port"]
  R["Host h1 sends Report for 239.1.1.1 on eth3"] --> MDB["Switch adds (239.1.1.1 -> eth3) to MDB"]
  D["Data for 239.1.1.1 arrives from eth1"] --> F["Switch forwards to eth3 only;<br/>eth4 (h2) gets nothing"]
```

Snooping didn't start as a standard. Vendors shipped it first, in switches that broke the rule that
a Layer 2 device doesn't look at Layer 3. RFC 4541 came in May 2006 to write down what such switches
should do. It is advice, not a standard ([RFC 4541 §1](https://www.rfc-editor.org/rfc/rfc4541.html#section-1)), so check your own switch's manual for the
cases it leaves open.

Because the switch only eavesdrops, **snooping requires an active querier on the VLAN**. If no router
is querying, hosts stop sending periodic reports, and the switch's MDB entries age out. Then either
multicast traffic is silently blackholed, or the switch falls back to flooding. On a Layer 2-only VLAN
with no multicast router, the switch itself must be enabled as an **IGMP snooping querier**.

<details class="deeper"><summary>Going deeper: what snooping switches do beyond the basic table</summary>

Snooping switches forward host reports only to router ports, not to other hosts (RFC 4541 §2.1.1).
In IGMPv2 that silently changes the protocol: hosts no longer hear each other's reports, so report
suppression stops working and every host answers, which is what the switch needs anyway. If a switch
did pass one host's report on to the others, a second viewer would stay silent, the switch would
never see a report on that viewer's port, and that viewer would get no stream ([RFC 4541 §2.1.1](https://www.rfc-editor.org/rfc/rfc4541.html#section-2.1.1)).

Traffic for groups nobody has reported (unregistered multicast) is a policy choice. Some switches
flood it to all ports, some send it only to router ports; RFC 4541 asks that 224.0.0.0/24 always be
flooded, because many hosts and some routers use addresses in it without sending an IGMP join
(OSPF and PIM hellos are examples of such traffic) ([RFC 4541 §2.1.2](https://www.rfc-editor.org/rfc/rfc4541.html#section-2.1.2)).

On a port with a single host, a switch can stop forwarding the moment it sees a leave (often called
**fast leave** or immediate leave), skipping the group-specific queries. On a port shared by
several hosts behind another switch, that cuts off the others, so it is safe only on edge ports.

A switch that sends queries to speed up convergence, but is not the querier, should use 0.0.0.0 as
the source. It means "this didn't come from a multicast router". Using its own address would make
the queries look like those of a newly elected querier. Queries from 0.0.0.0 stay out of the
election, and other snooping switches shouldn't treat the port they arrive on as a router port
([RFC 4541 §2.1.1](https://www.rfc-editor.org/rfc/rfc4541.html#section-2.1.1)). A switch that is
the querier can use its own address and then takes part in the normal election, so a router with
a lower address takes over. The Linux bridge uses 0.0.0.0 unless told to use its own address
([ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html)).

IPv6 gives a snooping switch more to do. MLD covers link-local groups too, all except the all-nodes
group, so the switch sees solicited-node groups for every host ([RFC 4541 §3](https://www.rfc-editor.org/rfc/rfc4541.html#section-3)). That can fill its
table, and a group that doesn't fit is flooded ([RFC 9119 §3.2.3](https://www.rfc-editor.org/rfc/rfc9119.html#section-3.2.3)).

</details>

```show
title: Snooping builds the switch's MDB
text: Step through sw learning a router port and a member port, then aging out when queries stop.
simplifies: One VLAN, one group; aging is folded into one step.
stage:
  nodes:
    up: {at: [20, 130], label: rest of network}
    rA: {at: [220, 40], label: 192.168.10.1}
    rB: {at: [220, 220], label: 192.168.10.2}
    sw: {at: [440, 130], kind: switch}
    h1: {at: [660, 30], kind: host}
    h2: {at: [660, 130], kind: host}
    h3: {at: [660, 230], kind: host}
  links: [up-rA, rA-sw, rB-sw, sw-h1, sw-h2, sw-h3]
tables:
  "sw: MDB":
    columns: [group, ports]
    rows: []
simulate:
  - caption: rA's General Query arrives on sw's port toward rA, so sw marks that port as a router port.
    send:
      - {path: [rA, sw], label: General Query, color: "#1c7ed6"}
    ports: {sw:rA: {text: router port, tone: info}}
  - caption: h1 reports 239.1.1.1. sw records the group on h1's port and forwards the report toward the router port.
    send:
      - {path: [h1, sw, rA], label: "Report 239.1.1.1", color: "#2b8a3e"}
    tables: {"sw: MDB": {set: [[239.1.1.1, "h1's port"]]}}
  - caption: Data for 239.1.1.1 goes only to h1. h2 and h3 receive nothing.
    send:
      - {path: [rA, sw, h1], label: "239.1.1.1 data", color: "#e8590c"}
    ports: {sw:h2: {text: nothing, tone: muted}, sw:h3: {text: nothing, tone: muted}}
  - caption: If nobody queries, h1 never refreshes its report. The MDB entry ages out and the stream stops reaching h1, minutes after it worked.
    tables: {"sw: MDB": {del: [239.1.1.1]}}
    send:
      - {path: [rA, sw, h1], label: "239.1.1.1 data", color: "#e8590c", drop: no MDB entry}
```

```show
title: sw1's MDB in mcast-igmp-mld
text: Step through what the Linux bridge printed 40 s after snooping went on.
simplifies: "The ff02:: entries, IPv6 neighbor discovery groups, are left out."
scene: {type: table, from: "mcast-igmp-mld Task 2, bridge mdb show on sw1, pyite/host"}
tables:
  "sw1 multicast database":
    columns: [port, group, kind]
    rows: []
simulate:
  - caption: "r1's queries arrive on eth1, so the bridge marks it a router port: the way to a router. It gets every group."
    tables: {"sw1 multicast database": {set: [[eth1, every group, router port]]}}
  - caption: h1's report on eth3 makes it a member of 239.1.1.1. temp means learned from a report, so it ages out unless the next one refreshes it.
    tables: {"sw1 multicast database": {set: [[eth3, 239.1.1.1, learned (temp)]]}}
    mark: {"sw1 multicast database": {eth3: ok}}
  - caption: h2's report on eth4 adds 239.1.1.2. Data for 239.1.1.1 now leaves by eth3 and the router port only.
    tables: {"sw1 multicast database": {set: [[eth4, 239.1.1.2, learned (temp)]]}}
    mark: {"sw1 multicast database": {eth4: ok}}
```

```quiz
question: "Why does an IGMP snooping switch need a querier on the VLAN?"
choices:
  - text: "It only listens to reports; without queries, hosts stop reporting and its entries age out"
    correct: true
    why: "Snooping is eavesdropping. Periodic queries keep the reports, and so the MDB, fresh."
  - text: "The querier tells the switch which ports to use"
    why: "Queries mark the router port, but member ports come from host reports."
  - text: "Switches can't forward multicast without a router"
    why: "They can, within the VLAN; the problem is stale membership, not forwarding."
```

```quiz
question: "Why can't a switch learn group membership the way it learns unicast MACs?"
choices:
  - text: "A group MAC never appears as a source MAC, which is what MAC learning reads"
    correct: true
    why: "Without snooping, the switch has no idea who wants the group and floods it like broadcast."
  - text: "Group MACs are too long for its table"
    why: "They are ordinary 48-bit MACs; they just never appear as a source."
  - text: "Multicast frames have no destination MAC"
    why: "They have one, the group MAC; the switch just never sees it as a source."
```

## What goes wrong and how you'd see it

- **No querier on a snooping VLAN:** Streams work for a few minutes after a host's initial unsolicited
  report. Then they abruptly freeze: the switch's MDB entries expire, because no periodic queries
  prompted fresh reports.
- **IGMPv2 host downgrading a group:** One legacy IGMPv2 receiver forces the router into version 2
  compatibility mode for that group, breaking source-specific filtering for newer IGMPv3 hosts on the
  same LAN.
- **Excessive leave latency:** The default 2-second leave latency causes noticeable bandwidth overlap
  when many Internet Protocol Television (IPTV) viewers zap channels rapidly. Overly aggressive `LMQI`
  tuning causes false drops when busy hosts miss the tiny response window.
- **IPv4 MAC aliasing on hardware switches:** Switches that snoop by 48-bit MAC instead of 32-bit IP
  group leak traffic between two groups that share the low 23 bits (such as `239.1.1.1` and
  `239.129.1.1`).
- **An old snooping switch among newer hosts:** A switch that knows only IGMPv2 may not understand
  version 3 reports. It then either floods those groups or cuts them off, while the router sees
  nothing wrong. RFC 4541 suggests running the router in IGMPv2, or turning snooping off
  ([RFC 4541 §2.2](https://www.rfc-editor.org/rfc/rfc4541.html#section-2.2)).
- **Multicast over Wi-Fi:** A stream that is harmless on a cable can swamp a wireless network. An
  access point generally sends multicast at the slowest rate of all its connected devices, so that
  the farthest one can hear it, and no receiver acknowledges it, so losses aren't repaired
  ([RFC 9119 §3.1.1 and §3.1.2](https://www.rfc-editor.org/rfc/rfc9119.html#section-3.1.2)).

## Seen in a running lab

In `mcast-igmp-mld`, Task 1 turns on IGMP on `r1`'s LAN interface `eth2` with a 30-second query
interval. A capture on that interface during one query round shows both kinds of report:

```text
r1# tcpdump -lni eth2 -c3 -vv igmp
...
IP (tos 0xc0, ttl 1, id 0, offset 0, flags [DF], proto IGMP (2), length 40, options (RA))
    192.168.2.10 > 224.0.0.22: igmp v3 report, 1 group record(s) [gaddr 239.1.1.1 is_ex { }]
IP (tos 0xc0, ttl 1, id 0, offset 0, flags [DF], proto IGMP (2), length 32, options (RA))
    192.168.2.11 > 239.1.1.2: igmp v2 report 239.1.1.2
```

Both reports have TTL 1 and the Router Alert IP option (`options (RA)`), and both are IP protocol 2.
`h1` (`192.168.2.10`) answers in version 3, to `224.0.0.22`, with one group record: `is_ex { }` is
MODE_IS_EXCLUDE with an empty source list, "any source". `h2` (`192.168.2.11`) answers in version 2,
sent to the group itself, with no source information at all. (The first packet of the capture, a
report from `r1`'s own kernel about the groups it listens on, is trimmed.) What `r1` keeps:

```text
r1# show ip igmp interface
Interface         State          Address  V  Querier          QuerierIp  Query Timer    Uptime
eth1               mtrc      192.168.1.1  3    other        192.168.1.1     --:--:--  00:00:27
eth2                 up      192.168.2.1  3    local        192.168.2.1     00:00:01  00:00:06
lo                 mtrc       10.255.0.1  3    other         10.255.0.1     --:--:--  00:00:27

r1# show ip igmp groups
Total IGMP groups: 2
Watermark warn limit(Not Set): 0
Interface        Group           Mode Timer    Srcs V Uptime
eth2             239.1.1.2       ---- 00:01:04    1 2 00:00:05
eth2             239.1.1.1       EXCL 00:01:06    1 3 00:00:03
```

On `eth2`, `r1` runs version 3 and is the querier (`local`); `Query Timer` counts down to its next
general query. On the other interfaces IGMP is off. `mtrc` means FRR opened a socket there only to
answer multicast traceroute (mtrace). In the group table, `239.1.1.1` is in exclude mode (`EXCL`)
with version 3. `239.1.1.2` has no filter mode (`----`) and `V 2`: one IGMPv2 member puts that group,
and only that group, into version 2 compatibility. Each `Timer` started at
the group membership interval, 70 s with this query interval, and counts down until the next report.

## Summary

- A group address names a set of interested receivers. Anyone may send to it, hosts join without permission, and the network doesn't keep a group secret.
- IPv4 splits its multicast space into blocks with their own rules: 224.0.0.0/24 never leaves the link, 232.0.0.0/8 is for source-specific channels, and 239.0.0.0/8 is private to one organization. IPv6 puts the reach in a scope field of the address.
- The MAC address is computed from the group. IPv4 keeps the low 23 bits, so 32 groups share each MAC; IPv6 keeps the low 32 bits.
- The router asks the whole LAN at once and needs to know only that at least one host wants a group, because one copy on the wire serves them all.
- An IGMPv3 report carries a filter mode and a source list for each group. Leaving is "include no sources", and joining any source is "exclude no sources".
- Memberships expire unless refreshed. With the defaults a silent group lasts 260 s, a standby router waits 255 s before it takes over, and a leave takes 2 s.
- The router with the lowest address becomes the querier. It doesn't have to be the router that forwards the group.
- MLDv2 does the same job for IPv6 inside ICMPv6, and elects its querier by link-local address. A snooping switch reads IGMP and MLD to send each group only to member ports and router ports, and it needs an active querier to keep its entries fresh.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Administratively scoped group | A private group in 239.0.0.0/8, meant to stay inside one organization | IPv4 ranges: who may use which group |
| Scope (IPv6) | The 4-bit field of a group address that says how far the group reaches | IPv6: the scope is in the address |
| General Query | The querier's question to the whole LAN about every group at once | How IGMP works: queries, reports and versions |
| Group-Specific Query | A query sent to one group, to check whether any host still wants it | How IGMP works: queries, reports and versions |
| Report suppression | In IGMP versions 1 and 2, staying quiet after hearing another host report the same group | How IGMP works: queries, reports and versions |
| Filter mode | Include (only the listed sources) or exclude (every source except the listed ones) | IGMPv3 filter modes and group records |
| Compatibility mode | Running one group in version 2 mode while an older host is present | Backward compatibility with IGMPv2 hosts |
| Group Membership Interval (GMI) | How long a group stays alive without a refreshing report | Timers, querier election and leave latency |
| Querier | The one router on a LAN that sends the General Queries, elected by lowest address | Querier election |
| Leave latency | The time between the last host leaving a group and the routing protocol hearing about it, 2 s by default | Leave latency |
| Multicast Database (MDB) | A snooping switch's record of which ports want which group | IGMP and MLD snooping on switches |
| Router port | A switch port that leads to a multicast router and gets all multicast traffic and reports | IGMP and MLD snooping on switches |

## Check your understanding

1. Which Ethernet MAC address does `239.130.5.10` map to, and name one other IPv4 group that maps to
   the exact same MAC.

   <details class="deeper"><summary>Answer</summary>

   The low 23 bits of `239.130.5.10` come from `.130` (`10000010` → drop top bit → `0000010` = `02`),
   `.5` (`05`), and `.10` (`0a`), giving `01:00:5e:02:05:0a`. Any group with the same low 23 bits maps
   to it, for example `239.2.5.10` or `224.2.5.10`.

   </details>

2. A router runs IGMPv3 with `QI = 30 s`, `MRT = 10 s`, and `QRV = 2`. How long does it keep a silent
   group alive, and how long does a standby router wait before taking over if the querier fails?

   <details class="deeper"><summary>Answer</summary>

   Group Membership Interval = `(2 × 30) + 10 = 70 s`. Other Querier Present Interval =
   `(2 × 30) + (10 / 2) = 65 s`.

   </details>

3. How does an IGMPv3 host signal that it is leaving a group, since IGMPv3 has no separate Leave
   message type?

   <details class="deeper"><summary>Answer</summary>

   It sends a Version 3 Membership Report (`0x22`) to `224.0.0.22` containing a
   `CHANGE_TO_INCLUDE_MODE` (`TO_IN`) group record with an empty source list `{}`.

   </details>

4. Why does an IGMP snooping switch fail if there is no router (and no snooping querier) on the VLAN?

   <details class="deeper"><summary>Answer</summary>

   The switch only eavesdrops on host reports to refresh its Multicast Database. Without periodic
   queries from a querier, hosts stop sending reports after their initial join, so the switch's learned
   entries age out.

   </details>

5. Two IPv6 routers on a LAN run MLDv2. Router A has global address `2001:db8:2::1` and link-local
   `fe80::99`, while Router B has global address `2001:db8:2::2` and link-local `fe80::10`. Which one
   becomes the MLD querier?

   <details class="deeper"><summary>Answer</summary>

   Router B. MLDv2 queries are sent from link-local addresses, and querier election compares the
   link-local source addresses (`fe80::10` < `fe80::99`), not global addresses.

   </details>

## Where you'll see this

- `mcast-igmp-mld`: MAC mapping, IGMPv2/v3 compatibility, IGMP snooping on a Linux bridge, querier
  election, tuning leave latency, and MLDv2.
- `mcast-pim-ssm`: IGMPv3 and MLDv2 `INCLUDE` source lists driving source-specific trees directly.
- `mcast-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- S. Deering, ["Host Extensions for IP Multicasting"](https://www.rfc-editor.org/rfc/rfc1112.html), RFC 1112, August 1989: IGMP version 1 has only Query and Report, queries no more than once a minute, a group is assumed empty after unanswered queries (How IGMP works)
- W. Fenner, ["Internet Group Management Protocol, Version 2"](https://www.rfc-editor.org/rfc/rfc2236.html), RFC 2236, November 1997: the Leave Group message, termination "quickly reported", leave latency defined in §2.2 (How IGMP works; Leave latency)
- B. Cain, S. Deering, I. Kouvelas, B. Fenner and A. Thyagarajan, ["Internet Group Management Protocol, Version 3"](https://www.rfc-editor.org/rfc/rfc3376.html), RFC 3376, October 2002: source filtering added to support source-specific multicast (§1) (How IGMP works)
- S. Deering and D. Cheriton, ["Host Groups: A Multicast Extension to the Internet Protocol"](https://www.rfc-editor.org/rfc/rfc966.html#section-4), RFC 966, December 1985: §4: open groups chosen as more flexible and closer to unicast (Two choices behind the model; Introduction)
- S. Deering, ["Host Extensions for IP Multicasting"](https://www.rfc-editor.org/rfc/rfc988.html#page-6), RFC 988, July 1986: §2, §8.1: multicast agents and access keys; §6.4: the planned 28-bit Ethernet mapping (Mapping a group to an Ethernet MAC address, Introduction and its fold)
- S. Deering, ["Host Extensions for IP Multicasting"](https://www.rfc-editor.org/rfc/rfc1054.html#section-6.4), RFC 1054, May 1988: §6.4: the 23-bit mapping; Appendix III: why responsibility moved from routers to hosts (Two choices behind the model; Introduction)
- [RFC 1112 Appendix I and II](https://www.rfc-editor.org/rfc/rfc1112.html#page-11): random report delay and suppression against an "implosion" of reports, routers need no member list, encrypt against unwanted listeners; §7.4: small Ethernet filters (Two choices behind the model; Mapping a group to an Ethernet MAC address; How IGMP works)
- B. Haberman (editor), ["Internet Group Management Protocol, Version 3"](https://www.rfc-editor.org/rfc/rfc9776.html#section-8.4), RFC 9776, March 2025: obsoletes RFC 3376; §8.4: Group Membership Interval with twice the response interval; Appendix C: changes (How IGMP works; Timers, querier election and leave latency)
- [RFC 6308](https://www.rfc-editor.org/rfc/rfc6308.html#section-2): overview of multicast address allocation; §2.1.2: unicast-prefix-based groups as an easy computation (Multicast address ranges and scopes)
- [RFC 9542](https://www.rfc-editor.org/rfc/rfc9542.html#section-2.1.3): §2.1.3: 01-00-5E-00-00-00 to 01-00-5E-7F-FF-FF for IPv4 multicast; §2.3.1: the 33-33 prefix and 3333 Coyote Hill Road (Mapping a group to an Ethernet MAC address, Introduction and its fold)
- [RFC 9119](https://www.rfc-editor.org/rfc/rfc9119.html#section-3.1): multicast over IEEE 802 wireless media; §3.1: slowest rate, no acknowledgements; §3.2.3: MLD state and flooding (IGMP and MLD snooping on switches; What goes wrong)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): the Linux bridge's queries use 0.0.0.0 by default (IGMP and MLD snooping on switches)
- [RFC 5771](https://www.rfc-editor.org/rfc/rfc5771.html): IANA guidelines for IPv4 multicast address assignments (224.0.0.0/4 and its blocks); §3, §6, §9: the GLOP block 233.0.0.0–233.251.255.255 and AD-HOC Block III 233.252.0.0/14
- [RFC 3180](https://www.rfc-editor.org/rfc/rfc3180.html): GLOP addressing from 16-bit AS numbers
- [RFC 2365](https://www.rfc-editor.org/rfc/rfc2365.html): administratively scoped IP multicast (239.0.0.0/8)
- [RFC 4607](https://www.rfc-editor.org/rfc/rfc4607.html): source-specific multicast (232.0.0.0/8)
- [RFC 4291 §2.7](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.7): IPv6 multicast address flags and scopes; §2.7.1: solicited-node multicast addresses
- [RFC 3306](https://www.rfc-editor.org/rfc/rfc3306.html) and [RFC 3956](https://www.rfc-editor.org/rfc/rfc3956.html): unicast-prefix-based and embedded-RP IPv6 groups
- [RFC 1112 §6.4](https://www.rfc-editor.org/rfc/rfc1112.html#section-6.4): IGMPv1, and mapping IPv4 groups onto Ethernet addresses
- [RFC 2464 §7](https://www.rfc-editor.org/rfc/rfc2464.html#section-7): mapping IPv6 groups onto Ethernet addresses (`33:33`)
- [RFC 2113](https://www.rfc-editor.org/rfc/rfc2113.html): the IP Router Alert option
- [RFC 2236](https://www.rfc-editor.org/rfc/rfc2236.html): IGMP version 2 (Leave Group, group-specific queries, querier election)
- [RFC 3376](https://www.rfc-editor.org/rfc/rfc3376.html): IGMP version 3; §4.1: the version 3 query (Max Resp Code, S flag, QRV, QQIC, source list); §4.2.12: filter modes and group records; §6.4.2 and §6.6.2: leave handling and querier election, lowest address wins; §7.2–7.3: host and router compatibility, Older Version Host Present timer; §8: timer defaults and formulas
- [RFC 2710](https://www.rfc-editor.org/rfc/rfc2710.html) and [RFC 3810](https://www.rfc-editor.org/rfc/rfc3810.html): MLD versions 1 and 2, ICMPv6 types 130, 131, 132 and 143
- [RFC 4541](https://www.rfc-editor.org/rfc/rfc4541.html): IGMP and MLD snooping switches; §2.1.1–2.1.2: reports forwarded only to router ports; unregistered traffic and 224.0.0.0/24 flooding
- [Juniper Junos, `immediate-leave` (IGMP snooping, QFX Series)](https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/configuration-statement/immediate-leave-igmp-snooping-qfx-series.html): use only with one IGMPv2 host on the interface
- [Linux kernel, net/bridge/br_multicast.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_multicast.c): the bridge notes a router port on a PIM Hello (function br_multicast_pim)
- [RFC 4541 §2.1.2](https://www.rfc-editor.org/rfc/rfc4541.html#section-2.1.2): 224.0.0.X must be forwarded on all ports
- [FRR source, pimd/pim_cmd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_cmd.c): `show ip igmp interface` prints `mtrc` for an interface whose IGMP socket is mtrace-only
