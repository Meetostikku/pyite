# IPv6 addressing, neighbor discovery and path MTU

## Introduction

**What IPv6 is.** Internet Protocol version 6 (IPv6) is not just IPv4 with longer addresses. Its designers changed five things:

- They removed broadcast traffic.
- They replaced the Address Resolution Protocol (ARP) with a targeted multicast protocol.
- They let hosts configure themselves directly from what routers announce.
- They fixed the header at 40 bytes.
- They forbade routers from fragmenting packets in transit.

**Where it came from: choosing IPv6.** The Internet Engineering Task Force (IETF) began looking for a successor to IPv4 in late 1990, when projections showed the address space would become a limiting resource. In late 1993 it formed a temporary IP Next Generation (IPng) Area, directed by Allison Mankin and Scott Bradner, to weigh the proposals. Their January 1995 recommendation chose the Simple Internet Protocol Plus proposal as the basis, with "a simplified header" among its features ([Request for Comments (RFC) 1752 §1](https://www.rfc-editor.org/rfc/rfc1752.html#section-1)). RFC 1883 followed in December 1995, by S. Deering of Xerox's Palo Alto Research Center and R. Hinden of Ipsilon Networks.

**Neighbor Discovery.** Neighbor Discovery (ND) was first specified in RFC 1970, in August 1996, by T. Narten (International Business Machines (IBM)), E. Nordmark (Sun Microsystems) and W. Simpson (Daydreamer). Today's RFC 4861, from September 2007, adds H. Soliman.

**Where it's used today.** On 1 January 2022, the share of users able to use IPv6 was 47.1% in the United States and 53.0% in Germany, according to the IETF's survey of IPv6 deployment ([RFC 9386 §2.1.1](https://www.rfc-editor.org/rfc/rfc9386.html#section-2.1.1)).

**Where this lesson fits.** This is the module's second deeper reading, after `routing-reading-forwarding-and-liveness` and the labs `routing-static` and `routing-bfd`. It explains each piece: IPv6 addressing, ND, Stateless Address Autoconfiguration (SLAAC), extension headers, and Path MTU Discovery (PMTUD). PMTUD finds the smallest Maximum Transmission Unit (MTU), the biggest packet a link carries, along a path. In the next two labs, `routing-ipv6-nd` and `routing-ipv6-mtu`, you build and break all of them.

## Before you start

This reading goes deeper into ideas from the module's first lesson, Routing basics. You should already know:

- how the Address Resolution Protocol (ARP) finds a neighbor's MAC address in IPv4, using a broadcast;
- the difference between a unicast, a multicast and a broadcast frame;
- how a host gets an address and a default gateway in IPv4, by hand or from a DHCP server;
- what hexadecimal notation is, and how a prefix length splits an address.

## IPv6 addresses and scopes

An IPv6 address is 128 bits long. It is written as eight 16-bit groups in hexadecimal, separated by colons. Two compression rules keep it readable (RFC 5952):

1. Drop leading zeros inside each group.
2. Replace the single longest run of all-zero groups with `::`.

So `2001:0db8:0000:0001:0000:0000:0000:0010` shortens to `2001:db8:0:1::10`.

```play
zoom: next
say: >-
  An IPv6 address is 128 bits long. It's written as eight groups of 16 bits in hexadecimal, separated by
  colons. Written out in full, like this one, it's hard to read. So two rules shorten it. Rule one: drop the
  leading zeros inside each group. Rule two: replace the single longest run of all-zero groups with a double
  colon. Both rules together turn this address into 2001, D B 8, 0, 1, double colon, 10.
mark:
  - (none)
  - [In full, "2001:0db8:0000:0001:0000:0000:0000:0010"]
  - ~
  - ["1. Drop leading zeros", "2001:db8:0:1:0:0:0:10", "2. The longest zero run becomes ::", "2001:db8:0:1::10"]
  - ["1. Drop leading zeros", "2001:db8:0:1:0:0:0:10"]
  - ["2. The longest zero run becomes ::", "2001:db8:0:1::10"]
  - ["2. The longest zero run becomes ::", "2001:db8:0:1::10"]
```

| Rule | Address |
|---|---|
| In full | `2001:0db8:0000:0001:0000:0000:0000:0010` |
| 1. Drop leading zeros | `2001:db8:0:1:0:0:0:10` |
| 2. The longest zero run becomes `::` | `2001:db8:0:1::10` |

On Ethernet Local Area Networks (LANs), the prefix is normally `/64`. The first 64 bits identify the network, and the last 64 bits are the **interface identifier**, which names the host. For point-to-point links between two routers, RFC 6164 recommends `/127`. That holds just two addresses, and it avoids the neighbor-cache exhaustion attack (see "What goes wrong" below).

```play
zoom: next
say: >-
  On an Ethernet LAN, the prefix is almost always slash 64. The first 64 bits identify the network. The last
  64 bits are the interface identifier, which names the host. Point-to-point links between two routers
  commonly use slash 127 instead, which holds just two addresses.
mark: [[Ethernet LAN, /64, first 64 bits, last 64 bits], first 64 bits, last 64 bits, [Point-to-point between two routers, /127, two addresses]]
```

| Link | Prefix | Network | Host |
|---|---|---|---|
| Ethernet LAN | `/64` | first 64 bits | last 64 bits |
| Point-to-point between two routers | `/127` | two addresses | |

Unlike IPv4, where an interface usually has one address, every IPv6 interface holds **several** addresses at once, each with a defined scope (RFC 4291):

```play
zoom: next
say: >-
  Unlike IPv4, where an interface usually has one address, every IPv6 interface holds several addresses at
  once, each with its own scope. A link-local address, from F E 80 slash 10, works on one link only, and
  routers never forward it. It's made automatically the moment IPv6 is enabled. It's used for Neighbor
  Discovery, default gateways and routing protocol adjacencies. A global unicast address, from 2000 slash 3,
  is routable across networks, for end-to-end traffic. Multicast, from F F 0 0 slash 8, replaces IPv4
  broadcast: only interfaces that subscribed process its frames.
mark:
  - [Link-local, Global Unicast, Multicast, One link only; never forwarded by routers, Routable across networks, "Link-local (ff02::/16) or wider"]
  - [Link-local, "fe80::/10", One link only; never forwarded by routers]
  - [Link-local, "Auto-generated the moment IPv6 is enabled; used for ND, default gateways, and routing protocol adjacencies"]
  - ~
  - [Global Unicast, "2000::/3 (docs: 2001:db8::/32)", Routable across networks, End-to-end host and router communication]
  - [Multicast, "ff00::/8", "Link-local (ff02::/16) or wider", Replaces IPv4 broadcast; only subscribed interfaces process frames]
```

| Type | Prefix | Scope | Purpose |
|---|---|---|---|
| **Link-local** | `fe80::/10` | One link only; never forwarded by routers | Auto-generated the moment IPv6 is enabled; used for ND, default gateways, and routing protocol adjacencies |
| **Global Unicast** | `2000::/3` (docs: `2001:db8::/32`) | Routable across networks | End-to-end host and router communication |
| **Multicast** | `ff00::/8` | Link-local (`ff02::/16`) or wider | Replaces IPv4 broadcast; only subscribed interfaces process frames |

Every IPv6 interface builds a link-local address at boot. Traditionally, it builds the interface identifier with **modified EUI-64**, named after the 64-bit Extended Unique Identifier (RFC 4291 Appendix A). Three steps turn the 48-bit Media Access Control (MAC) address into 64 bits:

1. Split the MAC address in half.
2. Insert `ff:fe` in the middle.
3. Invert the 7th bit, the universal/local bit.

For example, MAC `aa:c1:ab:94:14:f6` becomes `fe80::a8c1:abff:fe94:14f6`. The first byte `0xaa` is `10101010`; flipping bit 7 gives `10101000`, which is `0xa8`.

A hardware MAC inside the address lets a device be tracked across networks. So an operating system can generate stable opaque identifiers instead (RFC 7217), or rotating temporary addresses (RFC 8981).

```play
zoom: next
say: >-
  Every IPv6 interface builds a link-local address at boot. Traditionally, it builds the interface identifier
  from its 48-bit MAC address, with a method called modified E U I 64, in three steps. First, split the MAC
  address in half. Second, insert F F, F E in the middle. Third, invert the 7th bit, the universal or local
  bit. That's how this MAC address becomes this link-local address. But a hardware MAC inside the address lets
  trackers follow a laptop across networks. So modern operating systems often use stable opaque identifiers
  instead, or rotating temporary addresses.
mark:
  - "fe80::a8c1:abff:fe94:14f6"
  - "MAC aa:c1:ab:94:14:f6 (48 bits)"
  - 1. Split the MAC in half
  - "2. Insert ff:fe in the middle"
  - 3. Invert the 7th bit (universal/local)
  - ["MAC aa:c1:ab:94:14:f6 (48 bits)", "fe80::a8c1:abff:fe94:14f6"]
  - "MAC aa:c1:ab:94:14:f6 (48 bits)"
  - (none)
```

```mermaid
flowchart LR
  mac["MAC aa:c1:ab:94:14:f6 (48 bits)"] --> s1["1. Split the MAC in half"] --> s2["2. Insert ff:fe in the middle"] --> s3["3. Invert the 7th bit (universal/local)"] --> ll["fe80::a8c1:abff:fe94:14f6"]
```

One stage serves this lesson: h1 and h2 share a LAN with r1, and r2 sits one link further on.
First, scopes: the same ping to two kinds of address.

```play
show: next
say: >-
  Here's the small network this lesson uses. h1 and h2 share a LAN with r1, and r2 sits one link further on.
  First, h1 pings r2's global unicast address. r1 routes it like any IPv4 packet, lowering the Hop Limit from
  64 to 63. Next, h1 pings r1's link-local address. It's on h1's own link, so r1 answers. Last, h1 sends a
  packet to r2's link-local address. That's useless from h1's LAN. Link-local addresses only mean something on
  one link, and r1 never forwards them.
card: [{still: 0}, ~, 1, ~, 2, ~, 3, ~, ~]
mark: [(none), [h1, h2, r1, r2], [r2, "2001:db8:9::2"], r1, [r1, "fe80::1"], ~, r2, ~, r1]
```

```show
title: A global address crosses routers, a link-local one never does
text: h1 has fe80::a on its LAN and 2001:db8:2::10 from SLAAC. r2's far side is 2001:db8:9::2.
simplifies: Addresses are shortened; ND is assumed done.
stage:
  nodes:
    h1: {at: [40, 40], kind: host, label: "2001:db8:2::10"}
    h2: {at: [40, 230], kind: host}
    sw: {at: [230, 135], kind: switch}
    r1: {at: [430, 135], label: "fe80::1"}
    r2: {at: [640, 135], label: "2001:db8:9::2"}
  links: [h1-sw, h2-sw, sw-r1, {r1-r2: p2p link}]
simulate:
  - caption: h1 pings 2001:db8:9::2, a global unicast address. r1 routes it like any IPv4 packet, lowering the Hop Limit.
    send: [{path: [h1, sw, r1, r2], label: "dst 2001:db8:9::2", color: "#e8590c", pdu: {proto: IPv6 + ICMPv6 Echo, Source IP: "2001:db8:2::10", Destination IP: "2001:db8:9::2", Hop Limit: 64 then 63}, tag: [Destination IP]}]
  - caption: h1 pings r1's link-local address fe80::1. It's on h1's own link, so r1 answers.
    send: [{path: [h1, sw, r1], label: "dst fe80::1", color: "#2b8a3e"}]
  - caption: A packet whose destination is r2's link-local address is useless from h1's LAN. Link-local addresses only mean something on one link, and r1 never forwards them.
    send: [{path: [h1, sw, r1, r2], label: "dst fe80::2", color: "#c92a2a", drop: "link-local: not forwarded"}]
```

```quiz
question: "Why can routers use link-local fe80:: addresses as next hops and default gateways?"
choices:
  - text: "Every interface has one from the moment IPv6 starts, and a next hop is always on the same link anyway"
    correct: true
    why: "A next hop never needs to be reached across a router. A router's link-local address should also stay the same when a site renumbers its global prefixes (RFC 4861)."
  - text: "Link-local addresses are routed faster"
    why: "They're never routed at all. Their value is being always present and stable on the link."
  - text: "Global addresses can't appear in routing tables"
    why: "They can and do, as prefixes. Next hops are often link-local by choice, not necessity."
```

<details class="deeper"><summary>Going deeper: every address and group a router interface really holds</summary>

Run `ip -6 addr` and `ip -6 maddr` on a Linux router and one IPv6 interface turns out to hold far more than the one address you configured. Taking an interface configured with `2001:db8:2::1/64`:

| What | Example | Why it's there |
|---|---|---|
| Link-local unicast | `fe80::a8c1:abff:fe94:14f6` | Created automatically; used for ND and as the next hop routing protocols advertise |
| Global unicast | `2001:db8:2::1` | Configured, or built by SLAAC on a host |
| Subnet-router anycast | `2001:db8:2::` | Every router on a subnet answers the all-zeros interface ID (RFC 4291 §2.6.1) |
| All-nodes multicast | `ff02::1` | Every IPv6 node joins it; unsolicited Router Advertisements (RAs) go here |
| All-routers multicast | `ff02::2` | Only routers join it; Router Solicitations (RSs) go here |
| Solicited-node multicast | `ff02::1:ff00:1`, `ff02::1:ff94:14f6` | One group per unicast address, so Neighbor Solicitation (NS) messages can find it |

A node tells the switches which multicast groups it has joined with **Multicast Listener Discovery (MLD)**, the IPv6 cousin of the Internet Group Management Protocol (IGMP) (RFC 3810). A switch that snoops MLD (RFC 4541) can forward each solicited-node message only to the ports of hosts that joined that group; a switch that doesn't snoop floods it, and the network cards filter it instead.

Three more address ranges you'll meet: **Unique Local Addresses** `fc00::/7` (in practice `fd00::/8`, RFC 4193) are private addresses like IPv4's `10.0.0.0/8`; `::1` is the loopback; and `::ffff:0:0/96` represents IPv4 addresses inside IPv6 software. Why is a LAN normally a `/64`? SLAAC builds a 64-bit interface identifier, so it expects `/64` prefixes, and other mechanisms assume that boundary too (RFC 7421).

</details>

## Neighbor Discovery: replacing ARP without broadcast

In IPv4, ARP broadcasts "who has `192.168.1.1`?" to `ff:ff:ff:ff:ff:ff`. Every host on the LAN has to wake its processor and inspect the frame, even though only one host owns the address.

IPv6 has no broadcast at all. **ND** (RFC 4861) runs inside the Internet Control Message Protocol version 6 (ICMPv6, Next Header `58`). It defines five message types (RFC 4861 §4); these are the four core ones. All are sent with `Hop Limit = 255`. Every router lowers the Hop Limit, so a receiver can drop anything that arrives lower: it must have come from off the link (RFC 4861 §3.1).

```play
zoom: next
say: >-
  In IPv4, ARP broadcasts a question to the whole LAN: who has 192.168.1.1? Every host on the LAN has to wake
  its processor and inspect that frame, even though only one host owns the address. IPv6 has no broadcast at
  all. Its Neighbor Discovery, ND for short, runs inside ICMPv6, Next Header 58. Every ND message is sent with
  Hop Limit 255. Every router lowers the Hop Limit, so a receiver drops anything that arrives lower: it must
  have come from off the link.
mark:
  - ["IPv4 ARP: who has 192.168.1.1?", "broadcast to ff:ff:ff:ff:ff:ff"]
  - every host on the LAN wakes its processor
  - ["IPv6 Neighbor Discovery (RFC 4861)", no broadcast at all]
  - ["IPv6 Neighbor Discovery (RFC 4861)", "runs inside ICMPv6, Next Header 58"]
  - "every ND message: Hop Limit 255"
  - ["a router lowers it", "arrives lower: came from off the link"]
```

```mermaid
flowchart LR
  arp["IPv4 ARP: who has 192.168.1.1?"] -- "broadcast to ff:ff:ff:ff:ff:ff" --> all["every host on the LAN wakes its processor"]
  nd["IPv6 Neighbor Discovery (RFC 4861)"] -- "runs inside ICMPv6, Next Header 58" --> nob["no broadcast at all"]
  hl["every ND message: Hop Limit 255"] -- "a router lowers it" --> off["arrives lower: came from off the link"]
```

```play
zoom: next
say: >-
  ND uses four core message types. Type 133, a Router Solicitation, goes to all routers on the link: a host
  asks at boot, are there any routers on this LAN? Type 134, a Router Advertisement, goes to all nodes, or
  back to the host that asked. In it, a router announces its prefix, lifetimes, MTU and flags. Type 135, a
  Neighbor Solicitation, asks: who has this IPv6 address? It's also used for Duplicate Address Detection, and
  as a reachability probe. Type 136, a Neighbor Advertisement, answers: I own this address, here is my MAC.
mark:
  - ["133", "134", "135", "136", Router Solicitation (RS), Router Advertisement (RA), Neighbor Solicitation (NS), Neighbor Advertisement (NA)]
  - ["133", Router Solicitation (RS), "ff02::2 (all routers on link)", "Host asks at boot: \"any routers on this LAN?\""]
  - ["134", Router Advertisement (RA), "ff02::1 (all nodes) or unicast to requester"]
  - ["134", Router Advertisement (RA), "ff02::1 (all nodes) or unicast to requester", "Router announces prefix, lifetimes, MTU, and flags"]
  - ["135", Neighbor Solicitation (NS), "Solicited-node multicast (ff02::1:ffxx:xxxx) or unicast"]
  - ["135", Neighbor Solicitation (NS), "Solicited-node multicast (ff02::1:ffxx:xxxx) or unicast", "\"Who has this IPv6 address?\" / Duplicate Address Detection (DAD) / reachability probe"]
  - ["136", Neighbor Advertisement (NA), "Unicast to requester (or ff02::1)", "\"I own this address, here is my MAC\" (carries R router, S solicited, O override flags)"]
```

| ICMPv6 Type | Name | Destination | Job |
|---|---|---|---|
| `133` | **Router Solicitation (RS)** | `ff02::2` (all routers on link) | Host asks at boot: "any routers on this LAN?" |
| `134` | **Router Advertisement (RA)** | `ff02::1` (all nodes) or unicast to requester | Router announces prefix, lifetimes, MTU, and flags |
| `135` | **Neighbor Solicitation (NS)** | Solicited-node multicast (`ff02::1:ffxx:xxxx`) or unicast | "Who has this IPv6 address?" / Duplicate Address Detection (DAD) / reachability probe |
| `136` | **Neighbor Advertisement (NA)** | Unicast to requester (or `ff02::1`) | "I own this address, here is my MAC" (carries `R` router, `S` solicited, `O` override flags) |

Why fold ARP, router discovery and redirects into one protocol? Section 3.1 of RFC 4861 lists the gains over IPv4's separate pieces.

Router Advertisements carry the router's link-layer address and the link's prefixes, so no extra exchange is needed to find the router's MAC, and no separate mechanism hands out the netmask. Hosts never need to "snoop" routing protocols to find routers. Address-resolution multicasts are spread over 16 million (2^24) groups, which cuts interrupts on every node except the target. And reachability checking is built in: "unlike ARP", ND detects half-link failures ([RFC 4861 §3.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-3.1)).

### Solicited-node multicast

An NS doesn't shout to everyone. It goes to the target's **solicited-node multicast address**. That address is the fixed 104-bit prefix `ff02::1:ff00:0/104`, followed by the **last 24 bits** of the target's unicast address (RFC 4291 §2.7.1). On Ethernet, the IPv6 multicast address `ff02::1:ffXX:YYYY` maps to the MAC `33:33:ff:XX:YY:YY`.

A worked example. To resolve `2001:db8:0:1::1`, take its last 24 bits, `00:00:01`. The solicited-node IPv6 address is `ff02::1:ff00:1`, and the Ethernet destination MAC is `33:33:ff:00:00:01`.

```play
zoom: next
say: >-
  A Neighbor Solicitation doesn't shout to everyone. It goes to the target's solicited-node multicast address.
  That's a fixed 104-bit prefix, followed by the last 24 bits of the target's unicast address. Take this worked
  example. To resolve 2001, D B 8, 0, 1, double colon 1, take its last 24 bits: zero zero, zero zero, zero one.
  Put them after the prefix, and the solicited-node address is F F 0 2, double colon 1, colon F F 0 0, colon 1.
  On Ethernet, that group maps to the destination MAC 33:33:ff:00:00:01.
mark:
  - (none)
  - [Solicited-node address, "ff02::1:ff00:1"]
  - [Solicited-node prefix, "ff02::1:ff00:0/104", Its last 24 bits, "00:00:01"]
  - [Target unicast address, "2001:db8:0:1::1"]
  - [Target unicast address, "2001:db8:0:1::1", Its last 24 bits, "00:00:01"]
  - [Solicited-node address, "ff02::1:ff00:1"]
  - [Ethernet destination MAC, "33:33:ff:00:00:01"]
```

| Step | Value |
|---|---|
| Target unicast address | `2001:db8:0:1::1` |
| Its last 24 bits | `00:00:01` |
| Solicited-node prefix | `ff02::1:ff00:0/104` |
| Solicited-node address | `ff02::1:ff00:1` |
| Ethernet destination MAC | `33:33:ff:00:00:01` |

Every interface joins the solicited-node group for each of its own addresses. A Network Interface Card (NIC) that filters multicast in hardware passes up only the groups its host joined, so only the target is interrupted (RFC 4861 §3.1). The exception is another host whose address shares the same last 24 bits.

<details class="deeper"><summary>Going deeper: what an NS, NA and RA carry, field by field</summary>

Every ND message is an ICMPv6 message: 1 byte Type, 1 byte Code (always `0`), 2 bytes checksum, then a fixed part, then **options** in type-length-value form, each a multiple of 8 bytes (RFC 4861 §4).

**Neighbor Solicitation (type 135)**: 4 reserved bytes, then the 16-byte **Target Address**, the address being asked about. Option: **Source Link-Layer Address** (type 1, 8 bytes on Ethernet: type, length, 6-byte MAC), so the target can answer without asking back. A DAD probe leaves this option out, because its source is `::`.

**Neighbor Advertisement (type 136)**: three flags, then the 16-byte Target Address. Option: **Target Link-Layer Address** (type 2), the MAC being announced.

| Flag | Name | When set | Effect on the receiver |
|---|---|---|---|
| `R` | Router | The sender is a router | Hosts update their default router list if it clears |
| `S` | Solicited | The NA answers an NS | Only a solicited NA makes an entry `REACHABLE` |
| `O` | Override | The sender wants its MAC to replace a cached one | Without `O`, an existing entry's MAC isn't changed |

**Router Advertisement (type 134)**: a default **Cur Hop Limit** for hosts, the **M** and **O** flags, the **Router Lifetime** in seconds (0 means "don't use me as a default router"), and the **Reachable Time** and **Retrans Timer** hosts should use for Neighbor Unreachability Detection (NUD) (0 means "use your own").

Options follow: Source Link-Layer Address (type 1), **MTU** (type 5, tells hosts the link MTU), **Prefix Information** (type 3: prefix, length, `L` on-link and `A` autonomous flags, valid and preferred lifetimes), and **Recursive Domain Name System (DNS) Server** (type 25, RFC 8106).

**Timers.** RFC 4861 §6.2.1 has routers send unsolicited RAs at random intervals between `MinRtrAdvInterval` and `MaxRtrAdvInterval`, by default about 200 (a third of the maximum) and 600 seconds, and the default Router Lifetime is three times the maximum, 1,800 seconds. A host sends at most three RSs, four seconds apart (§10), so a host that comes up on a LAN with a slow router may wait minutes for an unsolicited RA if all three RSs are lost.

</details>

```play
show: next
say: >-
  Now watch it on a LAN. h1 needs the MAC address for r1's 2001, D B 8, 2, double colon 1. Its last 24 bits
  are zero zero, zero zero, zero one. So h1's Neighbor Solicitation goes to the solicited-node group F F 0 2,
  double colon 1, colon F F 0 0, colon 1. h2 shares this LAN. Does h2's processor have to look at this
  Neighbor Solicitation?
card: [{still: 0}, ~, 1, ~, ~, ~]
mark: [(none), [h1, r1], r1, [h1, sw], h2, ~]
think: 4
wait: 1
```

```show
title: A Neighbor Solicitation (NS) reaches only the target's network card
text: h1 needs the MAC for r1's 2001:db8:2::1.
simplifies: One switch that floods multicast, as most do without snooping. Interface IDs shortened.
stage:
  nodes:
    h1: {at: [40, 40], kind: host, label: "2001:db8:2::10"}
    h2: {at: [40, 230], kind: host, label: "2001:db8:2::20"}
    sw: {at: [230, 135], kind: switch}
    r1: {at: [430, 135], label: "2001:db8:2::1"}
  links: [h1-sw, h2-sw, sw-r1]
simulate:
  - caption: The last 24 bits of 2001:db8:2::1 are 00:00:01, so h1's Neighbor Solicitation has destination address ff02::1:ff00:1 and destination MAC 33:33:ff:00:00:01.
    send: [{from: h1, to: sw, label: "NS for ::1", color: "#1c7ed6", pdu: {proto: ICMPv6 Neighbor Solicitation, Destination IP: "ff02::1:ff00:1", Dest MAC: "33:33:ff:00:00:01", Target: "2001:db8:2::1", Hop Limit: "255"}, tag: [Destination IP, Target]}]
  - caption: The switch floods it, but h2's network card is only listening for 33:33:ff:00:00:20 and throws it away in hardware. Only r1, which joined ff02::1:ff00:1 for its own address, takes it up.
    send:
      - {from: sw, to: r1, label: NS, color: "#1c7ed6"}
      - {from: sw, to: h2, label: NS, color: "#1c7ed6", drop: "NIC filter: not my group"}
  - caption: r1 answers with a unicast Neighbor Advertisement carrying its MAC, with the Router and Solicited flags set.
    send: [{path: [r1, sw, h1], label: NA, color: "#2b8a3e", pdu: {proto: ICMPv6 Neighbor Advertisement, Target: "2001:db8:2::1", Target MAC: r1's MAC, Flags: R S O, Hop Limit: "255"}, tag: [Target MAC, Flags]}]
```

```play
show: A Neighbor Solicitation (NS) reaches only the target's network card
say: >-
  No. The switch floods the frame, as most switches do without snooping. But every interface joins only the
  solicited-node groups for its own addresses, and its network card filters out every other multicast group
  in hardware. So h2's card throws the frame away, and only r1, which joined that group, takes it up. The one
  exception would be a host whose address shares the same last 24 bits: a 1-in-16-million chance. r1 answers
  with a unicast Neighbor Advertisement carrying its MAC, with the Router and Solicited flags set.
card: [{still: 1}, 2, ~, ~, ~, 3]
mark: [h2, sw, [h2, r1], [h2, r1], (none), [r1, h1]]
```

### Neighbor Unreachability Detection

ARP (RFC 826) defines no reachability check; RFC 1122 §2.3.2.1 only requires a way to flush out-of-date entries, such as a timeout. If a neighbor vanished, a sender could keep sending frames into a dead MAC until the entry timed out. ND checks that neighbors are still reachable, with a five-state **Neighbor Unreachability Detection (NUD)** state machine (RFC 4861 §7.3):

```mermaid
stateDiagram-v2
  [*] --> INCOMPLETE: Packet needs MAC, send multicast NS
  INCOMPLETE --> REACHABLE: Receive solicited NA
  REACHABLE --> STALE: ReachableTime expires (~30s)
  STALE --> DELAY: Upper layer sends traffic
  DELAY --> PROBE: Delay timer expires (5s), send unicast NS
  PROBE --> REACHABLE: Receive NA
  PROBE --> [*]: Max probes fail, delete entry
```

```play
zoom: next
say: >-
  IPv6 also checks that its neighbors are still reachable. It uses a five-state machine called Neighbor
  Unreachability Detection, NUD. When a packet needs a MAC, the host sends a multicast NS, and the entry
  starts as INCOMPLETE. A solicited NA makes it REACHABLE. When the ReachableTime expires, after about 30
  seconds, the entry goes STALE. A STALE entry is still used for packets straight away. When upper layers send
  traffic, it moves to DELAY. When the 5-second delay timer expires, it moves to PROBE and sends a unicast NS.
  An NA brings it back to REACHABLE. If the maximum probes fail, the entry is deleted, so the host stops
  sending traffic into a dead MAC.
mark:
  - (none)
  - [start → INCOMPLETE, INCOMPLETE → REACHABLE, REACHABLE → STALE, STALE → DELAY, DELAY → PROBE, PROBE → REACHABLE, PROBE → entry deleted, "Packet needs MAC, send multicast NS", Receive solicited NA, "ReachableTime expires (~30s)", Upper layer sends traffic, "Delay timer expires (5s), send unicast NS", Receive NA, "Max probes fail, delete entry"]
  - [start → INCOMPLETE, "Packet needs MAC, send multicast NS"]
  - [INCOMPLETE → REACHABLE, Receive solicited NA]
  - [REACHABLE → STALE, "ReachableTime expires (~30s)"]
  - ~
  - [STALE → DELAY, Upper layer sends traffic]
  - [DELAY → PROBE, "Delay timer expires (5s), send unicast NS"]
  - [PROBE → REACHABLE, Receive NA]
  - [PROBE → entry deleted, "Max probes fail, delete entry"]
```

| Transition | What makes it happen |
|---|---|
| start → `INCOMPLETE` | Packet needs MAC, send multicast NS |
| `INCOMPLETE` → `REACHABLE` | Receive solicited NA |
| `REACHABLE` → `STALE` | ReachableTime expires (~30s) |
| `STALE` → `DELAY` | Upper layer sends traffic |
| `DELAY` → `PROBE` | Delay timer expires (5s), send unicast NS |
| `PROBE` → `REACHABLE` | Receive NA |
| `PROBE` → entry deleted | Max probes fail, delete entry |

A `STALE` entry is still used for packets straight away. In the background, the sender then quietly checks the neighbor is alive with a unicast NS (`DELAY → PROBE`). If no NA comes back, the entry is deleted, so the host or router stops sending traffic into a dead MAC.

The Linux kernel keeps IPv4 ARP entries in the same kind of neighbor table, so `ip neigh` shows REACHABLE and `STALE` for both families (ip-neighbour(8)).

```play
show: next
say: >-
  Here's NUD at work. h1's entry for r1 starts REACHABLE, because an NA just arrived. About 30 seconds pass
  with no confirmation. The entry becomes STALE, but h1 still uses it straight away. Next, h1 sends a packet
  using the stale entry. That moves the entry to DELAY. Meanwhile, r1 has crashed. No confirmation arrives, so h1 enters
  PROBE and sends unicast NS probes, with r1's MAC as the destination. After the maximum probes fail, h1
  deletes the entry. Classic ARP only had an expiry timer, so it kept sending frames into a dead MAC until the
  entry timed out.
card: [{still: 0}, ~, 1, ~, 2, ~, ~, 3, 4, ~]
mark: [(none), REACHABLE, (none), STALE, h1, DELAY, r1, PROBE, h1, ~]
```

```show
title: NUD notices that r1 has gone
text: h1's entry for r1 goes through the NUD states as traffic flows and then stops being answered.
simplifies: Timers compressed into steps. Real ReachableTime is about 30 seconds and the delay 5 seconds.
stage:
  nodes:
    h1: {at: [40, 135], kind: host}
    sw: {at: [260, 135], kind: switch}
    r1: {at: [480, 135]}
  links: [h1-sw, sw-r1]
tables:
  "h1: neighbor entry for r1":
    columns: [state, why]
    rows: [[REACHABLE, "NA just received"]]
simulate:
  - caption: About 30 seconds pass with no confirmation. The entry becomes STALE, but h1 still uses it straight away.
    tables: {"h1: neighbor entry for r1": {set: [[STALE, "ReachableTime expired"]]}}
  - caption: h1 sends a packet using the stale entry, so it enters DELAY. r1 has crashed in the meantime.
    links: {sw:r1: down}
    send: [{path: [h1, sw, r1], label: data, color: "#e8590c", drop: "r1 down"}]
    tables: {"h1: neighbor entry for r1": {set: [[DELAY, "traffic sent, 5 s grace"]]}}
  - caption: No upper-layer confirmation arrives, so h1 enters PROBE and sends unicast NS probes with r1's MAC as the destination MAC.
    send: [{path: [h1, sw, r1], label: "unicast NS", color: "#1c7ed6", drop: "no answer"}]
    tables: {"h1: neighbor entry for r1": {set: [[PROBE, "unicast NS sent"]]}}
  - caption: After the maximum probes fail, h1 deletes the entry instead of sending into a dead MAC for ever, as an IPv4 ARP cache might.
    tables: {"h1: neighbor entry for r1": {del: [PROBE]}}
```

<details class="deeper"><summary>Going deeper: the NUD timers, and what "reachable" really means</summary>

RFC 4861 §10 fixes the default constants that drive the state machine:

| Constant | Default | Used for |
|---|---|---|
| `REACHABLE_TIME` | 30 s, randomized to 15–45 s per entry | How long `REACHABLE` lasts without confirmation |
| `DELAY_FIRST_PROBE_TIME` | 5 s | How long `DELAY` waits for upper-layer confirmation |
| `RETRANS_TIMER` | 1 s | Gap between NS retransmissions |
| `MAX_MULTICAST_SOLICIT` | 3 | Multicast NSs in `INCOMPLETE` before giving up |
| `MAX_UNICAST_SOLICIT` | 3 | Unicast NSs in `PROBE` before deleting the entry |

RFC 4861 §6.3.4 says the random component eliminates the possibility that Neighbor Unreachability Detection messages will synchronize with each other. A router can override the reachable time and retransmit timer for a whole LAN through the fields in its RA.

"Reachable" has a precise meaning: forward-path confirmation that the neighbor received recent traffic. Two things count (§7.3.1): a *solicited* NA (an unsolicited one does not make an entry `REACHABLE`; at most it marks an entry `STALE`, RFC 4861 §7.2.5), or a hint from an upper layer, such as a new Transmission Control Protocol (TCP) acknowledgment, which proves packets got through.

That's why a busy TCP flow keeps an entry `REACHABLE` without any extra ND traffic, while a one-way User Datagram Protocol (UDP) stream can cause periodic `DELAY` and `PROBE` cycles you can see in a capture.

</details>

```quiz
question: "h2 is on the same LAN when h1 resolves 2001:db8:2::1. Does h2's processor have to look at the Neighbor Solicitation?"
choices:
  - text: "No: its destination is the solicited-node group for ...:00:01, and h2's network card filters that multicast MAC out in hardware"
    correct: true
    why: "Each host only joins the groups for its own addresses. Unlike an ARP broadcast, the NS wakes only the target."
  - text: "Yes: every Neighbor Discovery message has destination ff02::1, all nodes"
    why: "Only some messages, like unsolicited RAs, go to ff02::1. Solicitations target one solicited-node group."
  - text: "Yes, but h2 ignores it after reading the target"
    why: "That's how ARP works. The point of solicited-node multicast is that h2's card never passes it up."
```

```quiz
question: "An entry is STALE and h1 has a packet for that neighbor. What happens?"
choices:
  - text: "The packet is sent at once, and the entry moves to DELAY to confirm reachability in the background"
    correct: true
    why: "STALE doesn't block traffic. NUD checks quietly afterwards and only deletes the entry if probes go unanswered."
  - text: "h1 waits for a new multicast NS to be answered first"
    why: "That would add delay to every stale entry. NUD sends first and confirms afterwards with unicast probes."
  - text: "The packet is dropped until the entry is REACHABLE again"
    why: "STALE entries are still usable; that's the difference from INCOMPLETE."
```

## SLAAC, DAD, and DHCPv6

With **SLAAC** (RFC 4862), hosts build their own global addresses, with no central server.

1. When a host's link comes up, it sends an RS to `ff02::2`.
2. Each router answers with an RA, sent from the router's **link-local** address. The RA carries a Prefix Information Option: for example `2001:db8:2::/64` with the **A** (Autonomous) flag set, plus Preferred and Valid lifetimes. It also carries a **Router Lifetime**, 1,800 seconds by default.
3. The host appends its 64-bit interface identifier to the advertised `/64` prefix.
4. It installs the router's link-local address as its default gateway.

Why a link-local gateway? RFC 4861 §6.2.8 says a router's link-local address should not change when a site renumbers, so hosts can keep their router associations.

Before the host uses *any* unicast address, even its own link-local one, it marks the address **tentative** and runs DAD (RFC 4862 §5.4). It sends an NS for the tentative address to the solicited-node multicast group. The source IP is `::`, the unspecified address. Then it waits roughly one second. If any node answers with an NA, the address is taken: the host marks it `dadfailed` and refuses to use it. That prevents two hosts accidentally using one address.

```play
zoom: next
say: >-
  With Stateless Address Autoconfiguration, SLAAC, hosts build their own global addresses, with no central
  server. When a host's link comes up, it sends a Router Solicitation to all routers. Each router answers with
  a Router Advertisement, sent from the router's link-local address. The RA carries a prefix, for example 2001,
  D B 8, 2, double colon, slash 64, with the A flag, for autonomous, set. The host appends its 64-bit interface
  identifier to that prefix. And it installs the router's link-local address as its default gateway. Why a
  link-local gateway? Global prefixes can be renumbered, but the link-local address stays, so renumbering
  never breaks the host's default route.
mark:
  - New Host
  - 'RS to ff02::2 ("any routers?")'
  - "RA from fe80::... (prefix 2001:db8:2::/64, A=1)"
  - ~
  - [New Host, "RA from fe80::... (prefix 2001:db8:2::/64, A=1)"]
  - [Router, "RA from fe80::... (prefix 2001:db8:2::/64, A=1)"]
  - ~
  - ~
```

```mermaid
sequenceDiagram
  participant H as New Host
  participant R as Router
  H->>R: RS to ff02::2 ("any routers?")
  R->>H: RA from fe80::... (prefix 2001:db8:2::/64, A=1)
  Note over H: Build 2001:db8:2::10 (tentative)
  H->>R: NS from :: to ff02::1:ff00:10 (DAD)
  Note over H: No NA after ~1s → address becomes usable
```

```play
show: next
say: >-
  Now watch it on a LAN, where h2 already uses 2001, D B 8, 2, double colon 20. h1 sends a Router
  Solicitation, and r1 answers from its link-local address, F E 80 double colon 1, with the prefix and the A
  flag. h1 appends its interface identifier and gets 2001, D B 8, 2, double colon 10. But before a host uses
  any unicast address, even its own link-local one, it marks the address tentative. Then it runs Duplicate
  Address Detection, DAD: it sends a Neighbor Solicitation for the tentative address to its solicited-node
  group. The source IP is the unspecified address, written as a double colon. h1 waits about a second, and
  nobody answers with an NA, so the address becomes usable. What if h1 had picked double colon 20 instead?
  h2 already owns it, so h2 answers the DAD probe with a Neighbor Advertisement. h1 marks the address
  dadfailed and refuses to use it. That prevents two hosts from accidentally using one address.
card: [{still: 0}, 1, 2, ~, 3, ~, 4, ~, 5, ~, ~]
mark: [h2, [h1, r1], h1, tentative, h1, h1, "2001:db8:2::10", (none), h2, dadfailed, ~]
```

```show
title: SLAAC builds an address, and DAD catches a duplicate
text: h1 joins the LAN; h2 already uses 2001:db8:2::20.
simplifies: Interface IDs are short numbers instead of 64-bit values; timers compressed.
stage:
  nodes:
    h1: {at: [60, 40], kind: host, label: new host}
    h2: {at: [60, 400], kind: host, label: "2001:db8:2::20"}
    sw: {at: [220, 220], kind: switch}
    r1: {at: [380, 220], label: "fe80::1"}
  links: [h1-sw, h2-sw, sw-r1]
tables:
  "h1: addresses":
    columns: [address, state]
    rows: [["fe80::a", preferred]]
simulate:
  - caption: h1 sends a Router Solicitation with destination ff02::2, and r1 answers with source address fe80::1, the prefix and the A flag.
    send:
      - {path: [h1, sw, r1], label: RS, color: "#1c7ed6", pdu: {proto: ICMPv6 Router Solicitation, Destination IP: "ff02::2", Type: "133"}}
      - {path: [r1, sw, h1], label: RA, color: "#2b8a3e", at: 1.2, pdu: {proto: ICMPv6 Router Advertisement, Source IP: "fe80::1", Prefix: "2001:db8:2::/64", Flags: "A=1 M=0 O=0", Router life: 1800 s}, tag: [Prefix, Flags]}
  - caption: h1 appends its interface ID and gets 2001:db8:2::10, marked tentative. It installs fe80::1 as its default gateway.
    tables: {"h1: addresses": {set: [["2001:db8:2::10", tentative]]}}
  - caption: For DAD, h1 sends an NS for its own tentative address, with the unspecified address (two colons) as its source.
    send: [{path: [h1, sw, r1], label: "DAD NS", color: "#1c7ed6", pdu: {proto: ICMPv6 Neighbor Solicitation, Source IP: "::", Destination IP: "ff02::1:ff00:10", Target: "2001:db8:2::10"}, tag: [Source IP, Target]}]
  - caption: Nobody answers within about a second, so the address becomes usable.
    tables: {"h1: addresses": {set: [["2001:db8:2::10", preferred]]}}
  - caption: "What if h1 had picked ::20? h2 already owns it, so h2 answers the DAD probe with an NA, and h1 marks the address dadfailed and never uses it."
    send: [{path: [h2, sw, h1], label: "NA: ::20 is mine", color: "#c92a2a"}]
    tables: {"h1: addresses": {set: [["2001:db8:2::20", dadfailed]]}}
```

When an organization needs central address logging or extra options, two flags in the RA coordinate with **Dynamic Host Configuration Protocol version 6 (DHCPv6)** (RFC 8415):

```play
zoom: next
say: >-
  When an organization needs central address logging or extra options, two more flags in the RA bring in
  DHCPv6. With A set to 1, and M and O both 0, it's pure SLAAC: the address and the gateway come from the RA.
  DNS servers can ride in the RA too. With O set to 1, for Other, it's stateless DHCPv6: the host builds its
  address with SLAAC, and asks DHCPv6 only for options. With M set to 1, for Managed, it's stateful DHCPv6:
  the host requests its IPv6 address from a DHCPv6 server. Even then, the default gateway still comes only
  from the RA, because DHCPv6 defines no default-gateway option.
mark:
  - ["A = 1, M = 0, O = 1 (Other)", stateless DHCPv6, "built via SLAAC; DHCPv6 only for options", "M = 1 (Managed)", stateful DHCPv6, requested from a DHCPv6 server]
  - ["A = 1, M = 0, O = 0", "pure SLAAC; DNS servers can also ride in the RA (RFC 8106)", built via SLAAC, from the RA]
  - ~
  - ["A = 1, M = 0, O = 1 (Other)", stateless DHCPv6, "built via SLAAC; DHCPv6 only for options", also from the RA]
  - ["M = 1 (Managed)", stateful DHCPv6, requested from a DHCPv6 server]
  - ["M = 1 (Managed)", stateful DHCPv6, requested from a DHCPv6 server, still from the RA]
```

| RA flags | Mode | Host's address | Default gateway |
|---|---|---|---|
| `A = 1, M = 0, O = 0` | pure SLAAC; DNS servers can also ride in the RA (RFC 8106) | built via SLAAC | from the RA |
| `A = 1, M = 0, O = 1 (Other)` | stateless DHCPv6 | built via SLAAC; DHCPv6 only for options | also from the RA |
| `M = 1 (Managed)` | stateful DHCPv6 | requested from a DHCPv6 server | still from the RA |

Even with `M = 1`, the default gateway *still* comes exclusively from the RA, because DHCPv6 defines no default-gateway option.


```quiz
question: "An RA has A = 1, M = 0, O = 1. How does a host get its address, and its DNS servers?"
choices:
  - text: "Address by SLAAC from the RA's prefix; DNS servers and other options from stateless DHCPv6"
    correct: true
    why: "O = 1 means 'other information is in DHCPv6'. M = 0 means the address itself isn't."
  - text: "Both from a stateful DHCPv6 server"
    why: "That's M = 1. With M = 0 no DHCPv6 address is handed out."
  - text: "Address and default gateway both from DHCPv6"
    why: "DHCPv6 has no default-gateway option at all. The gateway always comes from the RA."
```

<details class="deeper"><summary>Going deeper: lifetimes, deprecated addresses and the two-hour rule</summary>

Every SLAAC address carries two clocks, both from the RA's Prefix Information option (RFC 4862 §5.5.3):

- The **preferred lifetime**. While it runs, the address is *preferred*: new connections may use it.
- The **valid lifetime**, at least as long. After the preferred lifetime ends the address is **deprecated**: existing connections keep it, new ones pick another address. When the valid lifetime ends, the address is removed.

Each new RA resets the clocks, so on a healthy LAN they never run out. Renumbering uses them deliberately: advertise the old prefix with preferred lifetime 0 and the new prefix normally, and hosts move new connections to the new prefix without breaking old ones.

An attacker on the LAN could try the reverse: send a forged RA with valid lifetime 0 to wipe everyone's address. RFC 4862 blocks that with the **two-hour rule**: an unauthenticated RA can shorten an address's remaining valid lifetime to no less than two hours. A rogue RA can still add a bogus prefix or a bogus default router, which is why RA Guard exists.

`ip -6 addr` on Linux shows both clocks as `valid_lft` and `preferred_lft`, and flags addresses `tentative` during DAD, `deprecated` after the preferred lifetime, and `dadfailed` after a collision.

</details>

## The IPv6 header chain and source-only fragmentation

An IPv4 header can be anywhere from 20 to 60 bytes, because optional fields sit inside the main header. Routers have to parse variable offsets. IPv6 fixes the base header at **40 bytes** (RFC 8200 §3):

```play
zoom: next
say: >-
  An IPv4 header can be anywhere from 20 to 60 bytes long, because optional fields sit inside the main header.
  Routers have to parse variable offsets. IPv6 fixes its base header at 40 bytes. Optional features move into
  extension headers, chained after the base header.
mark:
  - [IPv4, 20 to 60 bytes, optional fields inside the main header]
  - routers parse variable offsets
  - [IPv6, fixed 40 bytes]
  - [IPv6, fixed 40 bytes, "in extension headers, chained after the base header"]
```

| Header | Size | Optional features |
|---|---|---|
| IPv4 | 20 to 60 bytes | optional fields inside the main header |
| | | routers parse variable offsets |
| IPv6 | fixed 40 bytes | in extension headers, chained after the base header |

Why rebuild the header at all? The first IPv6 specification, RFC 1883, gives the reason: IPv4 fields were dropped or made optional "to reduce the common-case processing cost of packet handling and to limit the bandwidth cost of the IPv6 header" ([RFC 1883 §1](https://www.rfc-editor.org/rfc/rfc1883.html#section-1)).

```play
zoom: next
say: >-
  Here is the 40-byte IPv6 base header. Version is 6. Traffic Class carries the priority and congestion bits.
  The Flow Label lets routers keep one flow's packets on the same path. Payload Length counts the bytes after
  this 40-byte header, extension headers included. Next Header says what follows: an extension header, or the
  upper-layer protocol. Each router subtracts 1 from the Hop Limit, and at 0 the packet is dropped. Then come
  the sender's and the receiver's 128-bit addresses.
mark: [(none), Version, Traffic Class, Flow Label, Payload Length, Next Header, Hop Limit, [Source Address, Destination Address]]
```

```figure
type: header
title: IPv6 base header, 40 bytes
note: "Layout from RFC 8200 §3."
fields:
  - {name: Version, bits: 4, value: 6, about: "IP version number"}
  - {name: Traffic Class, short: Traffic Cls, bits: 8, about: "Priority and congestion bits (DSCP and ECN)"}
  - {name: Flow Label, bits: 20, about: "Lets routers keep one flow's packets on the same path"}
  - {name: Payload Length, short: Payload Len, bits: 16, about: "Bytes after this 40-byte header, extension headers included"}
  - {name: Next Header, bits: 8, highlight: true, about: "What follows: an extension header or the upper-layer protocol"}
  - {name: Hop Limit, short: Hop Lim, bits: 8, about: "Each router subtracts 1; at 0 the packet is dropped"}
  - {name: Source Address, bits: 128, about: "Sender's IPv6 address"}
  - {name: Destination Address, bits: 128, about: "Receiver's IPv6 address"}
```

Optional features move into **extension headers**, chained after the base header. Each header carries an 8-bit **Next Header** field that says what follows it: another extension header, or the payload's protocol.

```play
zoom: next
say: >-
  Each header in the chain carries an 8-bit Next Header field that says what follows it: another extension
  header, or the payload's protocol. Value 0 is Hop-by-Hop Options, the only extension header meant for
  routers along the path, and routers may skip it unless they're configured to read it. 43 is Routing, used
  by Segment Routing over IPv6. 44 is Fragment. 60 is Destination Options. And 6, 17 and 58 mean the payload:
  TCP, UDP or ICMPv6.
mark:
  - [Next Header, What follows]
  - ["0", "Hop-by-Hop Options: the only extension header meant for routers along the path, and RFC 8200 §4 lets them skip it unless configured to read it"]
  - ["43", "Routing, used by Segment Routing over IPv6"]
  - ["44", Fragment]
  - ["60", Destination Options]
  - ["6, 17, 58", "The payload: Transmission Control Protocol (TCP), User Datagram Protocol (UDP) or ICMPv6"]
```

| Next Header | What follows |
|---|---|
| `0` | Hop-by-Hop Options: the only extension header meant for routers along the path, and RFC 8200 §4 lets them skip it unless configured to read it |
| `43` | Routing, used by Segment Routing over IPv6 |
| `44` | Fragment |
| `60` | Destination Options |
| `6`, `17`, `58` | The payload: Transmission Control Protocol (TCP), User Datagram Protocol (UDP) or ICMPv6 |

Routers along the path need only the 40-byte base header, because extension headers other than Hop-by-Hop are not examined until the packet reaches its destination (RFC 8200 §4).

### Why routers never fragment in IPv6

The case against fragmenting in the network was made in 1987, in a paper called "Fragmentation
Considered Harmful" by Christopher Kent and Jeffrey Mogul. Their sharpest example came from the Transmission Control Protocol (TCP)
in the 4.2BSD Unix of the day. It sent 1,024 bytes of data in 1,064-byte IP datagrams. On a path
across the ARPANET, whose MTU was 1,007 bytes, a gateway cut each datagram into two fragments, of
1,000 and 84 bytes.

The gateway at the far end passed both fragments onto a local Proteon ring network. That ring's
interface couldn't buffer two packets arriving back to back, so it dropped the second fragment every
time. TCP timed out and resent the data, which was fragmented the same way and lost the same way,
until the connection broke. The paper called this **deterministic fragment loss**: resending can't
fix it.

```play
zoom: next
say: >-
  The case against fragmenting in the network was made in 1987, in a paper called Fragmentation Considered
  Harmful, by Christopher Kent and Jeffrey Mogul, of Digital Equipment Corporation's Western Research
  Laboratory. Their sharpest example came from the Transmission Control Protocol, TCP, in the 4.2 BSD Unix of
  the day. It sent 1,024 bytes of data in 1,064-byte IP datagrams. On a path across the ARPANET, whose MTU was
  1,007 bytes, a gateway cut each datagram into two fragments, of 1,000 and 84 bytes. The gateway at the far end
  passed both fragments onto a local Proteon ring network. That ring's interface couldn't buffer two packets
  arriving back to back, so it dropped the second fragment every time. TCP timed out and resent the data,
  which was fragmented the same way, and lost the same way, until the connection broke. The paper called this
  deterministic fragment loss: resending can't fix it.
mark: [(none), (none), "1,064-byte datagram", "ARPANET: MTU 1,007, two fragments: 1,000 + 84 bytes", "Proteon ring", "second fragment dropped, every time", "TCP resends: same split, same loss", ["1,064-byte datagram", "ARPANET: MTU 1,007, two fragments: 1,000 + 84 bytes", "Proteon ring", "second fragment dropped, every time", "TCP resends: same split, same loss"]]
```

```mermaid
flowchart LR
  D["1,064-byte datagram"] --> A["ARPANET: MTU 1,007, two fragments: 1,000 + 84 bytes"]
  A --> P["Proteon ring"]
  P --> X["second fragment dropped, every time"]
  X --> R["TCP resends: same split, same loss"]
  R --> D
```

Kent and Mogul's advice was to avoid fragmenting at all. One method they described: the sender sets
the **Don't Fragment (DF)** bit, and a gateway that would have to fragment drops the packet and
returns an Internet Control Message Protocol (ICMP) "Fragmentation Needed" message instead, so the
sender tries a smaller size. That method became Path MTU Discovery (RFC 1191), and IPv6's own
version, RFC 8201, is largely derived from it. **IPv6 builds the rule in: routers never fragment, and the
sender sizes its packets for the path.**

```play
show: next
say: >-
  h1 sends a 1,064-byte datagram, and r1, at the edge of the ARPANET,
  whose MTU is 1,007 bytes, cuts it into two fragments, of 1,000 and 84 bytes. The far gateway passes both
  onto the Proteon ring, which drops the second fragment, every time. TCP times out and resends, and the data is
  split and lost the same way, until the connection breaks. Kent and Mogul's advice was to avoid fragmenting at
  all. With the Don't Fragment bit set, r1 drops the packet and returns an Internet Control Message Protocol,
  ICMP, Fragmentation Needed message, so h1 tries a smaller size. In 1990, Mogul and Steve Deering turned that
  into Path MTU Discovery, RFC 1191, and IPv6's own version, RFC 8201, is largely derived from it. IPv6 builds
  the rule in: routers never fragment, and the sender sizes its packets for the path.
card: [0, 1, 2, ~, 3, 4, ~]
mark: [[h1, r1, "MTU 1,007"], [gw, "lost: 84-byte fragment"], [h1, "connection broken"], (none), [r1, "Fragmentation Needed: MTU 1,007"], [h1, "RFC 1191: sender sizes for the path"], "IPv6: routers never fragment"]
```

```show
title: Deterministic fragment loss, 1987
text: h1, on a local network, sends TCP data to h2 across the ARPANET; h2 sits on a Proteon ring behind gateway gw.
simplifies: One datagram and two gateways; the ARPANET's own switches and the sender's local network are not drawn.
stage:
  nodes:
    h1: {at: [40, 60], kind: host}
    r1: {at: [260, 220]}
    gw: {at: [480, 60]}
    h2: {at: [700, 220], kind: host}
  links: [h1-r1, {r1-gw: ARPANET}, {gw-h2: Proteon ring}]
simulate:
  - caption: h1 sends a 1,064-byte IP datagram. r1 faces the ARPANET's 1,007-byte MTU, so it cuts the datagram into fragments of 1,000 and 84 bytes.
    send:
      - {from: h1, to: r1, label: "1,064 B", color: "#e8590c"}
      - {from: r1, to: gw, label: "1,000 B", color: "#e8590c", at: 1}
      - {from: r1, to: gw, label: "84 B", color: "#c2255c", at: 2.2}
    ports: {r1:gw: {text: "MTU 1,007", tone: warn}}
  - caption: gw passes both fragments onto the Proteon ring. The ring's interface can't buffer two packets back to back, so it drops the second.
    send:
      - {from: gw, to: h2, label: "1,000 B", color: "#e8590c"}
      - {from: gw, to: h2, label: "84 B", color: "#c2255c", at: 1.2, drop: no buffer}
    ports: {gw:h2: {text: "lost: 84-byte fragment", tone: bad}}
  - caption: TCP times out and resends. The data is split and lost the same way every time, until the connection breaks.
    send:
      - {path: [h1, r1, gw, h2], label: "resend", color: "#868e96", drop: "same loss"}
    ports: {h1:r1: {text: connection broken, tone: bad}}
  - caption: The fix. h1 sets Don't Fragment. r1 drops the packet and returns ICMP Fragmentation Needed, so h1 tries a smaller size.
    send:
      - {from: h1, to: r1, label: "DF, 1,064 B", color: "#1c7ed6", drop: too big}
      - {from: r1, to: h1, label: "Frag Needed", color: "#1c7ed6", at: 1.2}
    ports: {h1:r1: null, r1:h1: {text: "Fragmentation Needed: MTU 1,007", tone: warn}}
  - caption: "In the end: Path MTU Discovery, RFC 1191 in 1990. IPv6 builds the rule in: routers never fragment."
    send: [{path: [h1, r1, gw, h2], label: "fits the path", color: "#2b8a3e"}]
    ports: {r1:h1: null, h1:r1: {text: "RFC 1191: sender sizes for the path", tone: ok}, gw:h2: {text: "IPv6: routers never fragment", tone: ok}}
```

<details class="deeper"><summary>Going deeper: from the 1987 paper to Path MTU Discovery</summary>

Kent and Mogul worked at Digital Equipment Corporation's Western Research Laboratory. In 1990 Mogul and Steve Deering turned the Don't Fragment method into Path MTU Discovery (RFC 1191). RFC 8201 still cites the paper for the case against fragmentation.

</details>

In IPv4, a router facing a link with a smaller MTU can slice a packet into fragments on the fly. Fragmenting inside the network has these costs:

- It breaks hardware load-balancing, because only the first fragment carries the TCP or UDP ports.
- One dropped fragment means the whole packet is lost.

```play
zoom: next
say: >-
  In IPv4, a router facing a link with a smaller MTU can slice a packet into fragments on the fly. That has
  three costs. It burns router processing. It breaks hardware load-balancing, because only the first fragment
  carries the TCP or UDP ports. And one dropped fragment means the whole packet is lost. So IPv6 forbids
  routers from fragmenting. Only the original sender fragments, and it inserts an 8-byte Fragment extension
  header, Next Header 44.
mark:
  - "IPv4: a router fragments in transit"
  - [burns router processing, "breaks hardware load-balancing: only the first fragment carries the ports", one dropped fragment loses the whole packet]
  - burns router processing
  - "breaks hardware load-balancing: only the first fragment carries the ports"
  - one dropped fragment loses the whole packet
  - "IPv6 (RFC 8200): routers never fragment"
  - ["only the original sender fragments", "8-byte Fragment extension header, Next Header 44"]
```

```mermaid
flowchart LR
  v4["IPv4: a router fragments in transit"] --> c1["burns router processing"]
  v4 --> c2["breaks hardware load-balancing: only the first fragment carries the ports"]
  v4 --> c3["one dropped fragment loses the whole packet"]
  v6["IPv6 (RFC 8200): routers never fragment"] --> src["only the original sender fragments"] --> fh["8-byte Fragment extension header, Next Header 44"]
```

IPv6 forbids routers from fragmenting (RFC 8200 §5). **Only the original sender fragments.** It inserts an 8-byte **Fragment extension header** (`Next Header = 44`, RFC 8200 §4.5):

```play
zoom: next
say: >-
  The Fragment header is 8 bytes long. Its first field, Next Header, says what follows it, for example 6 for
  TCP, 17 for UDP, or 58 for ICMPv6. Then every fragment carries three things the destination needs to rebuild
  the packet. A 13-bit Fragment Offset says where this fragment's data starts in the original packet, in
  8-byte units. The M flag, More Fragments, is 1 on every fragment except the last. And the same 32-bit
  Identification, chosen by the sender, links the pieces of one packet.
mark: [(none), Next Header, [Fragment Offset, M, Identification], Fragment Offset, M, Identification]
```

```figure
type: header
title: IPv6 Fragment extension header, 8 bytes
note: "Layout from RFC 8200 §4.5."
fields:
  - {name: Next Header, bits: 8, about: "What follows the fragment header (for example 6 TCP, 17 UDP, 58 ICMPv6)"}
  - {name: Reserved, bits: 8, about: "Must be 0"}
  - {name: Fragment Offset, short: Frag Offset, bits: 13, highlight: true, about: "Where this fragment's data starts in the original packet, in 8-byte units"}
  - {name: Res, bits: 2, about: "Reserved, must be 0"}
  - {name: M, bits: 1, highlight: true, about: "More Fragments: 1 on every fragment except the last"}
  - {name: Identification, short: ID, bits: 32, about: "Same value on every fragment of one packet; chosen by the sender"}
```

Every fragment carries three things the destination needs to rebuild the packet:

- the same 32-bit **Identification**, which links the pieces of one packet;
- a 13-bit **Fragment Offset**, in 8-byte units;
- an **M (More Fragments)** flag, `1` on every fragment except the last.

```play
show: next
say: >-
  Here h1 sends a 3,000-byte UDP datagram on a 1,500-byte path. h1 splits the datagram itself, adding an 8-byte
  Fragment header to each piece. Both pieces carry the same Identification. r1 reads only the 40-byte base
  header, and forwards each fragment. It never fragments, and never reassembles. Only the destination puts the
  pieces back together.
card: [{still: 0}, 1, ~, 2, ~, ~]
mark: [h1, h1, ~, r1, r1, r2]
```

```show
title: The source fragments, routers just forward
text: h1 sends a 3,000-byte UDP datagram on a 1,500-byte path.
simplifies: Fragment sizes rounded; only the first two fragments drawn.
stage:
  nodes:
    h1: {at: [40, 135], kind: host}
    r1: {at: [300, 135]}
    r2: {at: [560, 135]}
  links: [h1-r1, r1-r2]
simulate:
  - caption: h1 splits the datagram itself, adding an 8-byte Fragment header (Next Header 44) to each piece. Both carry the same Identification.
    send:
      - {path: [h1, r1, r2], label: "fragment 1", color: "#e8590c", pdu: {proto: IPv6 Fragment header, Next Header: "44 then 17", Identification: "0x1a2b", Offset: "0", M flag: "1"}, tag: [Offset, M flag]}
      - {path: [h1, r1, r2], label: "fragment 2", color: "#c2255c", at: 1.2, pdu: {proto: IPv6 Fragment header, Identification: "0x1a2b", Offset: "181 (×8 bytes)", M flag: "0"}, tag: [Offset, M flag]}
  - caption: r1 reads only the 40-byte base header and forwards each fragment. It never fragments and never reassembles; only the destination puts the pieces back together.
```

```quiz
question: "Which device may fragment an IPv6 packet?"
choices:
  - text: "Only the original sender, using a Fragment extension header"
    correct: true
    why: "RFC 8200 forbids routers from fragmenting. A router facing a smaller MTU drops the packet and sends Packet Too Big."
  - text: "Any router whose egress MTU is too small"
    why: "That's IPv4 behavior. IPv6 routers never fragment."
  - text: "Only the last router before the destination"
    why: "No router fragments in IPv6, last or otherwise."
```

<details class="deeper"><summary>Going deeper: the cost of fragments, and the alternatives</summary>

IPv6 kept fragmentation at the source, but fragments can still be a problem. Only the first fragment carries the transport header (the ports), so a filter can't tell what the others belong to. Measurements in RFC 7872 found packets carrying IPv6 extension headers, the Fragment header included, dropped on a significant share of paths, often inside transit networks.

A destination must be able to reassemble packets of at least 1,500 bytes (RFC 8200 §5). If one fragment of a packet is missing for 60 seconds, it throws away all of them.

So protocols avoid fragmenting in the first place:

- **TCP** never needs to fragment. It sends segments no larger than the Maximum Segment Size (MSS) both ends announced in the handshake (MTU minus 60 bytes for IPv6), and lowers it when a Packet Too Big arrives.
- **Packetization Layer Path MTU Discovery** (PLPMTUD, RFC 4821 for TCP, RFC 8899 for datagram protocols) probes with larger packets and watches whether they're acknowledged, so it works even when Packet Too Big messages are filtered. In Linux, `net.ipv4.tcp_mtu_probing = 1` enables it for TCP when an ICMP black hole is detected.
- **MSS clamping** on a router at a tunnel rewrites the MSS in TCP handshakes passing through to a value that fits the tunnel, so TCP never sends a packet too big. It only helps TCP.

</details>

## Path MTU Discovery and ICMPv6 filtering

A router can't fragment an oversized packet. So how does the sender learn that a link mid-path has a smaller MTU, such as 1,400 bytes across a tunnel? Through **PMTUD** (RFC 8201):

1. The sender starts with its local interface MTU, for example 1,500 bytes.
2. A packet exceeds a downstream router's egress MTU. The router drops it and returns an **ICMPv6 Packet Too Big** message (Type `2`, Code `0`, RFC 4443 §3.2). The message carries the 32-bit MTU of the narrow link, for example `1400`.
3. The sender caches a temporary route exception (`mtu 1400`) for that destination, for 10 minutes by default on Linux. TCP shrinks its segment size to fit, without fragmenting. A UDP sender that still wants to send larger datagrams must fragment them at the source.

There is a floor. RFC 8200 §5 requires every IPv6 link to carry at least **1,280 bytes**. So PMTUD can't shrink forever, and forged Packet Too Big messages can't push a sender below that size. A link layer that can't carry 1,280 bytes must fragment and reassemble below IPv6, invisibly.

```play
zoom: next
say: >-
  A router can't fragment an oversized packet. So how does the sender learn that a link mid-path has a
  smaller MTU, such as 1,400 bytes across a tunnel? Through Path MTU Discovery, PMTUD. The sender starts with
  its local interface MTU, typically 1,500 bytes. A packet exceeds a downstream router's egress MTU, so the
  router drops it. The router returns an ICMPv6 Packet Too Big message, type 2, code 0, carrying the MTU of
  the narrow link, here 1400. The sender caches a temporary route exception for that destination, for 10
  minutes by default on Linux. TCP shrinks its segment size to fit, without fragmenting. There is a floor:
  every IPv6 link must carry at least 1,280 bytes. So PMTUD can't shrink forever, and an attacker can't force
  tiny packets by forging tiny MTUs.
mark:
  - Router (egress MTU 1400)
  - [Sender (interface MTU 1500), Router (egress MTU 1400)]
  - ~
  - [Sender (interface MTU 1500), "packet of 1,500 bytes"]
  - ["packet of 1,500 bytes", "too big for the narrow link: dropped"]
  - "ICMPv6 Packet Too Big (Type 2, Code 0), MTU 1400"
  - "route exception: mtu 1400, 10 minutes (Linux default)"
  - TCP segments shrunk to fit, not fragmented
  - "floor: every IPv6 link carries at least 1,280 bytes"
  - ~
```

```mermaid
sequenceDiagram
  participant S as Sender (interface MTU 1500)
  participant R as Router (egress MTU 1400)
  S->>R: packet of 1,500 bytes
  Note over S,R: too big for the narrow link: dropped
  R->>S: ICMPv6 Packet Too Big (Type 2, Code 0), MTU 1400
  Note over S,R: route exception: mtu 1400, 10 minutes (Linux default)
  S->>R: TCP segments shrunk to fit, not fragmented
  Note over S,R: floor: every IPv6 link carries at least 1,280 bytes
```

```play
show: next
say: >-
  Here, the link between r1 and r2 is a tunnel with MTU 1400. h1 sends a full 1,500-byte segment, but r1's
  egress link only carries 1,400, so r1 drops it and returns ICMPv6 Packet Too Big. h1 caches an exception for h2,
  mtu 1400, for 10 minutes. TCP shrinks its segments, and they fit. But what if a firewall on r1 dropped all
  ICMPv6? The Packet Too Big would never arrive. The handshake and small packets would work, but the first
  full-size segment would vanish, again and again. That's a PMTUD black hole.
card: [{still: 0}, 1, 2, ~, 3, ~, ~, ~]
mark: [[r1, r2], [h1, r1], h1, ["h2", "1400", "600 s"], r1, h1, h1, ~]
```

```show
title: Packet Too Big shrinks the path, and a firewall can break it
text: The r1–r2 link is a tunnel with MTU 1400.
simplifies: One TCP flow, slowed down.
stage:
  nodes:
    h1: {at: [40, 135], kind: host}
    r1: {at: [260, 135]}
    r2: {at: [480, 135]}
    h2: {at: [700, 135], kind: host}
  links: [h1-r1, {r1-r2: MTU 1400}, r2-h2]
tables:
  "h1: route exceptions":
    columns: [destination, mtu, expires]
    rows: []
simulate:
  - caption: h1 sends a full 1,500-byte segment. r1's egress link only carries 1,400, so r1 drops it and returns ICMPv6 Packet Too Big.
    send:
      - {from: h1, to: r1, label: "1500 bytes", color: "#e8590c"}
      - {from: r1, to: r2, label: "1500 bytes", color: "#c92a2a", drop: "MTU 1400"}
      - {from: r1, to: h1, label: Packet Too Big, color: "#1c7ed6", at: 0.8, pdu: {proto: ICMPv6 Packet Too Big, Type/Code: 2 / 0, MTU: "1400"}, tag: [MTU]}
  - caption: h1 caches an exception for h2, mtu 1400, for 10 minutes. TCP shrinks its segments and they fit.
    tables: {"h1: route exceptions": {set: [[h2, "1400", "600 s"]]}}
    send: [{path: [h1, r1, r2, h2], label: "1400 bytes", color: "#2b8a3e"}]
  - caption: "If a firewall on r1 dropped all ICMPv6, the Packet Too Big would never arrive. The handshake and small packets would work; the first full-size segment would vanish, again and again: a PMTUD black hole."
    send: [{from: r1, to: h1, label: Packet Too Big, color: "#c92a2a", drop: "firewall: all ICMP blocked"}]
```

### What goes wrong: PMTUD black holes and rogue RAs

- **PMTUD black hole.** A firewall configured to "block all ICMP" drops ICMPv6 Type `2` (Packet Too Big). Small packets succeed: pings, TCP handshakes, short web pages. Large file transfers stall silently once the first full-size segment is dropped. RFC 4890 §4.3.1 lists the ICMPv6 messages a firewall must not drop: Type `1` (Destination Unreachable), Type `2` (Packet Too Big), Type `3` code 0 (Time Exceeded), Type `4` codes 1 and 2 (Parameter Problem), and Echo Request and Reply. ND messages must be allowed on the local link.
- **Rogue Router Advertisements.** Misconfigured or malicious hosts can send bogus RAs, which can cause operational problems for the hosts on the network (RFC 6104). RA Guard, described in RFC 6105, is one defense on access switches.
- **Neighbor-cache exhaustion.** A scan across a `/64` (2⁶⁴ addresses) can flood a router's ND table with `INCOMPLETE` entries, if nothing stops it (RFC 6583). Using `/127` on point-to-point router links avoids that attack there (RFC 6164).

```play
zoom: next
say: >-
  Three things commonly go wrong. First, the PMTUD black hole: a firewall configured to block all ICMP drops
  Packet Too Big. Small packets succeed, like pings, TCP handshakes and short web pages, but large file
  transfers stall silently. RFC 4890 lists the ICMPv6 messages a firewall must not drop, and Packet Too Big
  is one of them. Second, rogue Router Advertisements. Hosts trust any RA on the LAN, so a misconfigured or
  malicious host sending RAs can hijack the default gateway for the entire subnet. Access switches block this
  with RA Guard. Third, neighbor-cache exhaustion. A scan across a slash 64 can flood a router's ND table with
  INCOMPLETE entries, if nothing stops it. Using slash 127 on point-to-point router links removes that attack
  surface there. So: a web page loads its first bytes and then hangs, but pings work. Which of these three
  problems fits?
mark:
  - [PMTUD black hole, Rogue RAs, Neighbor-cache exhaustion]
  - [PMTUD black hole, a firewall blocking all ICMP drops Packet Too Big, "allow Packet Too Big (RFC 4890)"]
  - "small packets work; large transfers stall silently"
  - [PMTUD black hole, "allow Packet Too Big (RFC 4890)"]
  - [Rogue RAs, a host sending RAs can hijack the default gateway, RA Guard on access switches (RFC 6105)]
  - ~
  - ~
  - [Neighbor-cache exhaustion, "a /64 scan floods a router's ND table with INCOMPLETE entries", "/127 on point-to-point router links"]
  - ~
  - ~
  - (none)
  - [PMTUD black hole, Rogue RAs, Neighbor-cache exhaustion]
think: 4
wait: 1
```

| Problem | What happens | Protection |
|---|---|---|
| PMTUD black hole | a firewall blocking all ICMP drops Packet Too Big | allow Packet Too Big (RFC 4890) |
| | small packets work; large transfers stall silently | |
| Rogue RAs | a host sending RAs can hijack the default gateway | RA Guard on access switches (RFC 6105) |
| Neighbor-cache exhaustion | a `/64` scan floods a router's ND table with `INCOMPLETE` entries | `/127` on point-to-point router links |

```play
zoom: same
say: >-
  A PMTUD black hole. Small packets fit everywhere; only large ones need PMTUD. A rogue RA would usually
  break or redirect all traffic, small packets included.
mark:
  - [PMTUD black hole, a firewall blocking all ICMP drops Packet Too Big, "allow Packet Too Big (RFC 4890)", "small packets work; large transfers stall silently"]
  - "small packets work; large transfers stall silently"
  - [Rogue RAs, a host sending RAs can hijack the default gateway, RA Guard on access switches (RFC 6105)]
```


```quiz
question: "A web page loads its first bytes and then hangs, but pings work. Which IPv6 problem fits?"
choices:
  - text: "A PMTUD black hole: something drops ICMPv6 Packet Too Big, so full-size packets vanish silently"
    correct: true
    why: "Small packets fit everywhere; only large ones need PMTUD. Firewalls must allow ICMPv6 type 2 (RFC 4890)."
  - text: "A rogue Router Advertisement"
    why: "A rogue RA offers hosts a wrong gateway or prefix. That doesn't depend on packet size, so pings would be affected too."
  - text: "Duplicate Address Detection failed"
    why: "Then the host wouldn't use the address at all, and the pings would fail too."
```

## Seen in a running lab

In `routing-ipv6-nd`, host h2 builds its own addresses and joins the matching multicast groups.
Its multicast list shows one solicited-node group per address, each ending in the last 24 bits of
an address it owns, plus the all-nodes group `ff02::1`. Its neighbor table shows the routers it
has resolved and their NUD states.

This was captured once r2 advertises the `2001:db8:2::/64` prefix (the lab's Task 2) and h2 has
pinged r2. The lab fixes h2's interface identifier at `::10` with `ip token`, so its global address
is predictable instead of being built from its MAC:

```play
zoom: next
say: >-
  Here is real output from the IPv6 neighbor discovery lab, after r2 advertises the 2001, D B 8, 2, double
  colon, slash 64 prefix, and h2 has pinged r2. h2 has two addresses. The global one, 2001, D B 8, 2, double
  colon 10, was learned from r2's Router Advertisement, with the valid and preferred lifetimes the RA gave.
  The lab fixes h2's interface identifier at double colon 10, so the address is predictable instead of being
  built from its MAC. The second address is a link-local one, starting with F E 80, which h2 made itself.
mark:
  - ip -6 addr show dev eth1
  - ["inet6 2001:db8:2::10/64", "inet6 fe80::a8c1:abff:fec5:7daa/64"]
  - ["inet6 2001:db8:2::10/64", proto kernel_ra, valid_lft 2591989sec preferred_lft 604789sec]
  - "inet6 2001:db8:2::10/64"
  - ["inet6 fe80::a8c1:abff:fec5:7daa/64", proto kernel_ll]
```

```text
h2# ip -6 addr show dev eth1
38742: eth1@if38743: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 qdisc noqueue state UP group default  link-netnsid 1
    inet6 2001:db8:2::10/64 scope global dynamic mngtmpaddr proto kernel_ra
       valid_lft 2591989sec preferred_lft 604789sec
    inet6 fe80::a8c1:abff:fec5:7daa/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
```

```play
zoom: next
say: >-
  Each address has its own solicited-node group. The global address ends in zero zero, zero zero, one zero,
  so h2 joins F F 0 2, double colon 1, colon F F 0 0, colon 10. It listens for that group at the Ethernet
  address 33:33:ff:00:00:10. The link-local address gives the second group, and a second Ethernet address.
  Each Ethernet multicast address is 33, 33, plus the group's last 32 bits. And 33:33:00:00:00:01 is the
  all-nodes group, F F 0 2, double colon 1.
mark:
  - ["ff02::1:ff00:10", "ff02::1:ffc5:7daa"]
  - "ff02::1:ff00:10"
  - "33:33:ff:00:00:10"
  - ["ff02::1:ffc5:7daa", "33:33:ff:c5:7d:aa"]
  - ["33:33:ff:00:00:10", "33:33:ff:c5:7d:aa", "33:33:00:00:00:01"]
  - "33:33:00:00:00:01"
```

```text
h2# ip maddr show dev eth1
38742:	eth1
	link  33:33:00:00:00:01
	link  01:00:5e:00:00:01
	link  33:33:ff:c5:7d:aa
	...
	link  33:33:ff:00:00:10
	inet  224.0.0.1
	inet6 ff02::1:ff00:10
	inet6 ff02::1:ffc5:7daa
	inet6 ff02::1
	inet6 ff01::1
```

```play
zoom: next
say: >-
  In the neighbor table, both of r2's addresses carry the router flag, learned from the RA. The global one is
  REACHABLE after the ping. The link-local one, which h2 uses as its default gateway, has gone STALE since it
  was last confirmed.
mark:
  - [router REACHABLE, router STALE]
  - 2001:db8:2::1 lladdr aa:c1:ab:c0:25:8c router REACHABLE
  - "fe80::a8c1:abff:fec0:258c lladdr aa:c1:ab:c0:25:8c router STALE"
```

```text
h2# ip -6 neigh show dev eth1
2001:db8:2::1 lladdr aa:c1:ab:c0:25:8c router REACHABLE
fe80::a8c1:abff:fec0:258c lladdr aa:c1:ab:c0:25:8c router STALE
```

h2 has two addresses:

- the global `2001:db8:2::10`, learned from r2's Router Advertisement (`proto kernel_ra`, with the
  valid and preferred lifetimes the RA gave);
- the link-local `fe80::a8c1:abff:fec5:7daa`, which it made itself.

Each has its solicited-node group. `::10` ends in `00:00:10`, so h2 joins `ff02::1:ff00:10`,
listened for at the Ethernet address `33:33:ff:00:00:10`. The link-local ends in `c5:7daa`, giving
`ff02::1:ffc5:7daa` and `33:33:ff:c5:7d:aa`. Each Ethernet multicast address is `33:33` plus the
group's last 32 bits, and `33:33:00:00:00:01` is the all-nodes group `ff02::1`. (The `ip -6 maddr`
form lists only the `inet6` lines; plain `ip maddr` shows both.)

In the neighbor table, both of r2's addresses carry the `router` flag, learned from the RA. The
global one is `REACHABLE` after the ping. The link-local, which h2 uses as its default gateway, has
gone `STALE` since it was last confirmed.

Match each `ff02::1:ff…` group to the address whose last 24 bits it carries, as in the worked
example above.

## Summary

- An IPv6 address has 128 bits. Every interface holds several at once: a link-local address that works on one link only, usually a global one, and its multicast groups.
- Neighbor Discovery replaces ARP. A Neighbor Solicitation goes to a multicast group built from the last 24 bits of the target address, so few other hosts are interrupted.
- Neighbor Unreachability Detection checks that a neighbor still answers. A stale entry is still used while the check runs, and is deleted if no answer comes.
- With SLAAC, a host builds its own address from the prefix in a Router Advertisement, and checks for a duplicate before using it.
- The default gateway always comes from the Router Advertisement, even when a DHCPv6 server hands out the addresses.
- The IPv6 base header is fixed at 40 bytes. Optional features sit in extension headers, chained by the Next Header field.
- Only the sender may fragment an IPv6 packet. A router drops a packet that is too big and sends back Packet Too Big with the smaller MTU.
- A firewall that drops every ICMPv6 message breaks Path MTU Discovery: small packets work, and large transfers hang.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link-local address | an address starting fe80:: that works on one link only and is never forwarded | IPv6 addresses and scopes |
| Interface identifier | the last 64 bits of an address on a LAN, which name the host | IPv6 addresses and scopes |
| Neighbor Discovery (ND) | the ICMPv6 messages that find routers and neighbors' MAC addresses | Neighbor Discovery: replacing ARP without broadcast |
| Solicited-node multicast address | the group, built from an address's last 24 bits, that a Neighbor Solicitation is sent to | Solicited-node multicast |
| Neighbor Unreachability Detection (NUD) | the state machine that checks whether a neighbor can still be reached | Neighbor Unreachability Detection |
| Stateless Address Autoconfiguration (SLAAC) | a host building its own address from an advertised prefix | SLAAC, DAD, and DHCPv6 |
| Duplicate Address Detection (DAD) | the check that no other node on the link already uses an address | SLAAC, DAD, and DHCPv6 |
| Extension header | an optional header chained after the 40-byte base header | The IPv6 header chain and source-only fragmentation |
| Path MTU Discovery (PMTUD) | finding the smallest MTU on a path from Packet Too Big messages | Path MTU Discovery and ICMPv6 filtering |
| PMTUD black hole | large packets vanishing silently because the Packet Too Big messages are filtered | What goes wrong: PMTUD black holes and rogue RAs |

## Check your understanding

1. What is the solicited-node multicast address—and Ethernet multicast MAC—for `2001:db8:2::10`?

   <details class="deeper"><summary>Answer</summary>

   Take the last 24 bits of `2001:db8:2::10` (`00:00:10`) and append them to `ff02::1:ff00:0/104`: `ff02::1:ff00:10`. The Ethernet MAC is `33:33:ff:00:00:10`.

   </details>

2. A network sets the `M` (Managed) flag to `1` in its Router Advertisements so DHCPv6 assigns every host's IPv6 address. Where do hosts still learn their default gateway?

   <details class="deeper"><summary>Answer</summary>

   From the Router Advertisement's source link-local address (`fe80::...`). DHCPv6 has no default-gateway option.

   </details>

3. A web page loads instantly over IPv6, pings succeed, and Secure Shell (SSH) connects, yet downloading a 200 kB file hangs at zero bytes. What is the first thing to check?

   <details class="deeper"><summary>Answer</summary>

   A PMTUD black hole: a link along the path has an MTU smaller than 1,500 bytes, and a firewall is dropping ICMPv6 Type 2 (Packet Too Big) messages before they reach the server.

   </details>

4. Why must a host send its DAD Neighbor Solicitation from source address `::`?

   <details class="deeper"><summary>Answer</summary>

   The new address is still tentative—it might already belong to another host on the link. RFC 4862 §5.4.2 sets the source of the DAD probe to the unspecified address `::`, and a receiver takes such a solicitation as coming from a node performing DAD.

   </details>

## Where you'll see this

- `routing-ipv6-nd`: link-local EUI-64, solicited-node NS/NA, NUD states, SLAAC with FRR and SR Linux, DAD, and M/O flags.
- `routing-ipv6-mtu`: the IPv6 header chain, Fragment headers, 1,280-byte floor, PMTUD black holes, and RFC 4890 ICMPv6 filtering.
- `routing-tunnels`: how tunnel encapsulation shrinks path MTU and triggers PMTUD.
- `routing-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Christopher A. Kent and Jeffrey C. Mogul, ["Fragmentation Considered Harmful"](https://ftp.mirrorservice.org/sites/www.bitsavers.org/pdf/dec/tech_reports/WRL-87-3.pdf), DEC Western Research Laboratory Research Report 87/3, December 1987 (revised from ACM SIGCOMM '87): the 4.2BSD TCP, ARPANET MTU 1,007 and Proteon ring example of deterministic fragment loss (§2.3), the Don't Fragment and Fragmentation Needed method (§3.3.1) (Why routers never fragment in IPv6, and its fold).
- J. Mogul and S. Deering, [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html), November 1990: Path MTU Discovery for IPv4, citing Kent and Mogul for the case against fragmentation; J. McCann, S. Deering, J. Mogul and R. Hinden, [RFC 8201](https://www.rfc-editor.org/rfc/rfc8201.html), July 2017: IPv6 PMTUD, largely derived from RFC 1191, citing the same paper (§5.1) (Why routers never fragment in IPv6, and its fold).
- [RFC 4291 §2.6.1](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.6.1): subnet-router anycast; §2.7.1 all-nodes, all-routers and solicited-node groups.
- [RFC 3810](https://www.rfc-editor.org/rfc/rfc3810.html): Multicast Listener Discovery version 2.
- [RFC 4193](https://www.rfc-editor.org/rfc/rfc4193.html): Unique Local Addresses; [RFC 7421](https://www.rfc-editor.org/rfc/rfc7421.html): the /64 boundary.
- [RFC 4861 §4, §6.2.1, §6.2.8, §7.2–§7.3, §10](https://www.rfc-editor.org/rfc/rfc4861.html#section-4): ND message formats and options, RA timers (600 s maximum, 0.33 × maximum, lifetime 3 × maximum), link-local router addresses when a site renumbers, NUD states and reachability confirmation, protocol constants.
- [RFC 8106](https://www.rfc-editor.org/rfc/rfc8106.html): the Recursive DNS Server RA option.
- [RFC 4862 §5.5.3](https://www.rfc-editor.org/rfc/rfc4862.html#section-5.5.3): preferred and valid lifetimes and the two-hour rule.
- [RFC 8200 §4, §4.5, §5](https://www.rfc-editor.org/rfc/rfc8200.html#section-4): Hop-by-Hop processing only when configured, 60 s reassembly timeout, 1,500-byte reassembly minimum.
- [RFC 7872](https://www.rfc-editor.org/rfc/rfc7872.html): measured drops of packets with IPv6 extension headers.
- [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821.html) and [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899.html): Packetization Layer Path MTU Discovery.
- [Linux kernel: ip-sysctl, `tcp_mtu_probing`](https://docs.kernel.org/networking/ip-sysctl.html): 1 = enabled when an ICMP black hole is detected.
- [RFC 4541](https://www.rfc-editor.org/rfc/rfc4541.html), [RFC 6104](https://www.rfc-editor.org/rfc/rfc6104.html), [RFC 6164](https://www.rfc-editor.org/rfc/rfc6164.html), [RFC 6583](https://www.rfc-editor.org/rfc/rfc6583.html): MLD snooping switches; the rogue RA problem; /127 on router links; ND cache exhaustion. [RFC 1122 §2.3.2.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-2.3.2.1): ARP cache timeouts. [RFC 4862 §5.4](https://www.rfc-editor.org/rfc/rfc4862.html#section-5.4): DAD with an unspecified source. [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): one neighbor table for ARP and ND.
- [RFC 4890 §4.3.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.3.1): ICMPv6 that firewalls must not drop.
- [RFC 6105](https://www.rfc-editor.org/rfc/rfc6105.html): RA Guard.
- T. Narten, E. Nordmark and W. Simpson, [RFC 1970](https://www.rfc-editor.org/rfc/rfc1970.html), August 1996: the first Neighbor Discovery specification and its authors; [RFC 4861 §3.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-3.1): ND's improvements over IPv4's protocols (Introduction; Neighbor Discovery)
- G. Fioccola, P. Volpato, J. Palet Martinez, G. Mishra and C. Xie, [RFC 9386 §2.1.1](https://www.rfc-editor.org/rfc/rfc9386.html#section-2.1.1), "IPv6 Deployment Status", April 2023: IPv6 deployment per country on 1 January 2022 (Introduction)
- S. Bradner and A. Mankin, [RFC 1752](https://www.rfc-editor.org/rfc/rfc1752.html), "The Recommendation for the IP Next Generation Protocol", January 1995, §1 and §2: the IPng timeline, its Area Directors, and Simple Internet Protocol Plus as the basis (Introduction)
- S. Deering and R. Hinden, [RFC 1883 §1](https://www.rfc-editor.org/rfc/rfc1883.html#section-1), December 1995: the first IPv6 specification and its header-simplification rationale (Introduction; The IPv6 header chain)
