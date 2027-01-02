# IPv6 addressing and neighbor discovery

## Introduction

**What this lab is about.** Internet Protocol version 6 (IPv6) keeps the routing you already know: prefixes, next hops, longest match. What changes is the local link. An interface has several addresses, not one. Neighbors find each other's Media Access Control (MAC) addresses without a broadcast, with **Neighbor Discovery (ND)**. And hosts can build their own addresses from what a router announces.

**Where it came from.** The reading `routing-reading-ipv6-nd-and-mtu` tells how IPv6 was chosen in 1995 as the successor to IPv4, whose address space was running out. ND was first specified in [Request for Comments (RFC) 1970](https://www.rfc-editor.org/rfc/rfc1970.html), in August 1996, by T. Narten of International Business Machines (IBM), E. Nordmark of Sun Microsystems and W. Simpson of Daydreamer. Today's [RFC 4861](https://www.rfc-editor.org/rfc/rfc4861.html), from September 2007, adds H. Soliman as an author.

**Where this lab fits.** This is the module's first IPv6 lab, after `routing-static` and `routing-bfd`. You address a two-router link by hand, then let the hosts of two office networks build their own addresses. The next lab, `routing-ipv6-mtu`, keeps to IPv6 and asks what happens when a packet is too big for the path.

## Before you start

This lab assumes two earlier labs:

<!-- only: srl -->
- `routing-static`: how a router reads its route table, what a next hop is, and how a static route is configured.
- `basics-ipv4-addressing`: IPv4 prefixes, and how Address Resolution Protocol (ARP) finds a MAC address. This lab is the IPv6 version of that story.
<!-- /only -->
<!-- only: frr -->
- `routing-static-frr`: how a router reads its route table, what a next hop is, and how a static route is configured.
- `basics-ipv4-addressing-frr`: IPv4 prefixes, and how Address Resolution Protocol (ARP) finds a MAC address. This lab is the IPv6 version of that story.
<!-- /only -->

## Scenario

Your company is adding IPv6 to its two offices. The routers are cabled and the IPv6 protocol is
switched on, but nobody has typed a single IPv6 address on the link between them yet, and the
office hosts on each Local Area Network (LAN) have no address beyond the one every IPv6 interface makes for itself.

<!-- only: srl -->
`r1` in the west is Nokia SR Linux, `r2` in the east is FRRouting (FRR). Your job: address the
<!-- /only -->
<!-- only: frr -->
Both routers, `r1` in the west and `r2` in the east, run FRRouting (FRR). Your job: address the
<!-- /only -->
`r1–r2` link, watch how two IPv6 neighbors find each other without ARP, and let each office's hosts build their own addresses from what their router announces.

| Node | Role | Addresses |
|---|---|---|
| `h1` | west office host | eth1: link-local only; gets `2001:db8:1::10/64` in Task 3 |
<!-- only: srl -->
| `r1` | west router, SR Linux | e1-3 `2001:db8:1::1/64` (west LAN), e1-1 → r2: link-local only; `2001:db8:0:1::/127` in Task 1 |
<!-- /only -->
<!-- only: frr -->
| `r1` | west router, FRR | eth3 `2001:db8:1::1/64` (west LAN), eth1 → r2: link-local only; `2001:db8:0:1::/127` in Task 1 |
<!-- /only -->
| `r2` | east router, FRR | eth2 `2001:db8:2::1/64` (east LAN), eth1 → r1: link-local only; `2001:db8:0:1::1/127` in Task 1 |
| `h2` | east office host | eth1: link-local only; gets `2001:db8:2::10/64` in Task 2 |

The static routes between the offices are already in place: `r1` sends `2001:db8:2::/64` to
`2001:db8:0:1::1`, and `r2` sends `2001:db8:1::/64` to `2001:db8:0:1::`. They point at addresses
that don't exist yet, so they do nothing until Task 1.

## Concepts for this lab

For the full background on IPv6 addressing, Neighbor Discovery and path Maximum Transmission Unit (MTU), read `routing-reading-ipv6-nd-and-mtu`. Everything this lab needs is taught here.

IPv6 changes three things you know from IPv4. An interface has several addresses, not one. Neighbors find each other's MAC addresses without a broadcast. And hosts can build their own addresses from what a router announces. This section is the map; each Part then shows one piece of it live.

### Addresses: several per interface

An IPv6 address is 128 bits, written as eight groups of four hexadecimal digits separated by colons (RFC 4291). Two shortcuts make it shorter: drop the leading zeros in each group, and write one run of all-zero groups as `::` (RFC 5952). Part 1 works an example.

An IPv4 interface usually has one address. An IPv6 interface holds several at once, each with a different reach, called its **scope**:

| Scope | Prefix | Where it comes from | Reaches |
|---|---|---|---|
| link-local | `fe80::/10` | made automatically on every IPv6 interface, before any configuration | that one link only; routers never forward it |
| global unicast | `2000::/3` | typed in, built by the host with Stateless Address Autoconfiguration (SLAAC), or handed out by Dynamic Host Configuration Protocol version 6 (DHCPv6) | anywhere routes go |
| multicast | `ff00::/8` | joined automatically | a group of listeners; it replaces broadcast entirely |

Three terms come with these scopes:

<!-- only: srl -->
- **Zone identifier.** Every interface has an `fe80::` address, so an `fe80::` destination alone doesn't say which link to use. You name the interface after a `%`: `%e1-1.0` on SR Linux, `%eth1` on Linux (RFC 4007).
<!-- /only -->
<!-- only: frr -->
- **Zone identifier.** Every interface has an `fe80::` address, so an `fe80::` destination alone doesn't say which link to use. You name the interface after a `%`: `%eth1` on Linux (SR Linux writes `%e1-1.0`) (RFC 4007).
<!-- /only -->
- **Interface Identifier (IID).** RFC 4291 §2.5.1 requires interface identifiers of 64 bits for unicast addresses (except those starting with binary 000), so a LAN uses a `/64` prefix and the lower 64 bits name the interface. The IID is built from the MAC address by modified 64-bit Extended Unique Identifier (EUI-64) (RFC 4291 Appendix A). Or it is opaque or random, for privacy (RFC 7217, RFC 8981).
- **Groups every interface joins.** Every IPv6 node joins `ff02::1`, all nodes on the link. Every router also joins `ff02::2`, all routers on the link. And every interface joins one **solicited-node multicast** group per unicast address: the block `ff02::1:ff00:0/104` plus the last 24 bits of that address. On Ethernet these groups map to MAC addresses `33:33:ff:xx:xx:xx` (RFC 2464 §7). Part 2 shows why that matters.

### Neighbor Discovery: one protocol, four messages

In IPv4, three separate mechanisms look after the local link: ARP finds a neighbor's MAC address, router discovery finds gateways, and redirects point a host at a better gateway. IPv6 replaces all three with one protocol, **ND** (RFC 4861). ND messages are ordinary Internet Control Message Protocol version 6 (ICMPv6) packets, Next Header `58`.

**Why one protocol instead of three.** Today's ND specification, RFC 4861, lists in section 3.1 what the merger buys over IPv4's separate pieces ([RFC 4861 §3.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-3.1)):

- Router Advertisements carry the router's link-layer address and the link's prefixes, so no extra exchange is needed to find the router's MAC, and no separate mechanism hands out the netmask.
- Router discovery is part of the base protocol, so hosts never need to "snoop" routing protocols.
- Reachability checking is built in: "unlike ARP", ND detects half-link failures and avoids sending to a neighbor that can't answer back.

One safety rule covers them all. Every ND packet is sent with **Hop Limit 255**, and a receiver silently discards any ND packet whose Hop Limit is not 255. Routers lower the Hop Limit by one, so 255 proves the sender is on the same link: an attacker on another network can't forge neighbor messages.

| ICMPv6 Type | Message | From → to | What it's for | Fields you'll meet |
|---|---|---|---|---|
| 133 | **Router Solicitation (RS)** | host → `ff02::2` | asks routers to send a Router Advertisement now, instead of waiting for the periodic timer | |
| 134 | **Router Advertisement (RA)** | router → `ff02::1`, or unicast to the asker | "I'm a router, and here is the prefix" | Cur Hop Limit; the `M` (Managed) and `O` (Other) flags; Router Lifetime in seconds (`0` means "not a default router"); the Reachable and Retrans timers; options such as Prefix Information (`L` On-link, `A` Autonomous, Valid and Preferred lifetimes) and Source Link-Layer Address (SLLA) |
| 135 | **Neighbor Solicitation (NS)** | node → the target's solicited-node group, or unicast when re-checking a neighbor | "who has this address?"; also used by Neighbor Unreachability Detection (NUD) and Duplicate Address Detection (DAD), below | the 128-bit Target Address; an SLLA option, unless the source is `::` |
| 136 | **Neighbor Advertisement (NA)** | node → the asker by unicast, or `ff02::1` if unsolicited | "that address is mine, and here is my MAC" | Target Address; Target Link-Layer Address (TLLA) option; three flags: **R** (the sender is a router), **S** (a solicited reply to an NS) and **O** (override the cached entry) |

Part 4 explains what the M and O flags in the RA tell a host.

The two messages you'll capture most, and the RA option hosts build addresses from, laid out field by field:

```figure
type: header
title: ICMPv6 Neighbor Advertisement; a Neighbor Solicitation has the same layout with Type 135 and all 32 bits after the checksum reserved
note: "Layout from RFC 4861 §4.4 (Neighbor Solicitation: §4.3)."
fields:
  - {name: Type, bits: 8, value: 136, about: "Message type 136: Neighbor Advertisement"}
  - {name: Code, bits: 8, value: 0, about: "Always 0"}
  - {name: Checksum, bits: 16, about: "Covers the ICMPv6 message and an IPv6 pseudo-header"}
  - {name: R, bits: 1, highlight: true, about: "Router flag: the sender is a router"}
  - {name: S, bits: 1, highlight: true, about: "Solicited flag: this answers a Neighbor Solicitation"}
  - {name: O, bits: 1, about: "Override flag: replace any cached link-layer address"}
  - {name: Reserved, short: Rsv, bits: 29, about: "Reserved, must be 0"}
  - {name: Target Address, short: Target, bits: 128, about: "For an advertisement, the address whose link-layer address is being given"}
  - {name: Options, bits: var, about: "Usually a Target Link-Layer Address option: type 2, length 1, then the 6-byte MAC"}
```
```figure
type: header
title: ICMPv6 Router Advertisement
note: "Layout from RFC 4861 §4.2."
fields:
  - {name: Type, bits: 8, value: 134, about: "Message type 134: Router Advertisement"}
  - {name: Code, bits: 8, value: 0, about: "Always 0"}
  - {name: Checksum, bits: 16, about: "Covers the ICMPv6 message and an IPv6 pseudo-header"}
  - {name: Cur Hop Limit, short: Cur Hop, bits: 8, about: "Default Hop Limit hosts should put in outgoing packets (0 = unspecified)"}
  - {name: M, bits: 1, highlight: true, about: "Managed flag: get addresses from DHCPv6"}
  - {name: O, bits: 1, highlight: true, about: "Other flag: get other settings (such as DNS) from DHCPv6"}
  - {name: Reserved, short: Rsv, bits: 6, about: "Reserved, must be 0"}
  - {name: Router Lifetime, short: Lifetime, bits: 16, about: "Seconds this router may be used as a default gateway (0 = not a default router)"}
  - {name: Reachable Time, short: Reachable, bits: 32, about: "Milliseconds a neighbor is considered reachable after confirmation"}
  - {name: Retrans Timer, short: Retrans, bits: 32, about: "Milliseconds between Neighbor Solicitation retransmissions"}
  - {name: Options, bits: var, about: "Zero or more options: Source Link-Layer Address, MTU, Prefix Information"}
```

Inside the RA, the Prefix Information option carries the prefix that hosts use for SLAAC:

```figure
type: header
title: Prefix Information option, carried inside a Router Advertisement
note: "Layout from RFC 4861 §4.6.2."
fields:
  - {name: Type, bits: 8, value: 3, about: "Option type 3: Prefix Information"}
  - {name: Length, bits: 8, value: 4, about: "Option size in 8-byte units (4 = 32 bytes)"}
  - {name: Prefix Length, short: Prefix Len, bits: 8, about: "How many leading bits of the prefix are meaningful (64 for SLAAC)"}
  - {name: L, bits: 1, about: "On-link flag: addresses in this prefix are reachable directly on this link"}
  - {name: A, bits: 1, about: "Autonomous flag: hosts may build their own address from this prefix (SLAAC)"}
  - {name: Reserved1, short: Rsv1, bits: 6, about: "Reserved, must be 0"}
  - {name: Valid Lifetime, short: Valid, bits: 32, about: "Seconds the prefix stays valid for on-link decisions"}
  - {name: Preferred Lifetime, short: Preferred, bits: 32, about: "Seconds addresses built from this prefix stay preferred"}
  - {name: Reserved2, short: Rsv2, bits: 32, about: "Reserved, must be 0"}
  - {name: Prefix, bits: 128, about: "The IPv6 prefix being advertised"}
```

<details class="deeper"><summary>Going deeper: one Neighbor Solicitation, byte by byte</summary>

Here is the solicitation `r1` sends in Task 1, laid out as it crosses the wire. It is 86 bytes on Ethernet.

| Layer | Field | Value in this lab | Size |
|---|---|---|---|
| Ethernet | Destination MAC | `33:33:ff:00:00:01` (`33:33` + last 32 bits of the group) | 6 bytes |
| | Source MAC | `r1`'s interface MAC | 6 bytes |
| | EtherType | `0x86dd` (IPv6) | 2 bytes |
| IPv6 | Version, Traffic Class, Flow Label | `6`, `0`, `0` | 4 bytes |
| | Payload Length | `32` | 2 bytes |
| | Next Header | `58` (ICMPv6) | 1 byte |
| | Hop Limit | `255`, checked by the receiver | 1 byte |
<!-- only: srl -->
| | Source, Destination | `r1`'s link-local `fe80::` address, `ff02::1:ff00:1` | 16 + 16 bytes |
<!-- /only -->
<!-- only: frr -->
| | Source, Destination | `2001:db8:0:1::`, `ff02::1:ff00:1` | 16 + 16 bytes |
<!-- /only -->
| ICMPv6 | Type, Code, Checksum | `135`, `0`, computed over a pseudo-header | 1 + 1 + 2 bytes |
| | Reserved | `0` | 4 bytes |
| | Target Address | `2001:db8:0:1::1` | 16 bytes |
| Option | Source Link-Layer Address | type `1`, length `1` (8 bytes), `r1`'s MAC | 8 bytes |

The answer, the Neighbor Advertisement, has the same shape with Type `136`, the `R`, `S` and `O` flags in the first three bits of the reserved word, and a **Target Link-Layer Address** option (type `2`) instead. Unlike ARP, all of it is ordinary IPv6: it can be filtered, captured and secured with the same tools as any other IPv6 packet.

Why does the receiver insist on Hop Limit 255? Every router lowers the Hop Limit by one, so a packet that arrives with 255 can only have been sent by a node on the same link (RFC 4861 §7.1.1). The ICMPv6 checksum also covers a pseudo-header of the source and destination addresses (RFC 4443 §2.3), so a message damaged in transit, or delivered to the wrong address, fails the check. It is error detection, not security: anyone can compute it.

</details>

### Keeping neighbors fresh: NUD

Classic ARP (RFC 826) defines no reachability check. RFC 1122 §2.3.2.1 requires a way to flush out-of-date cache entries, and lists a timeout and polling with unicast requests among the ways to do it. ND tracks whether each neighbor is still reachable as part of the protocol (RFC 4861 §7.3). Each neighbor entry moves through these states, and Part 2 watches them in the running lab:

```mermaid
stateDiagram-v2
  [*] --> Incomplete: Neighbor Solicitation sent
  Incomplete --> Reachable: solicited NA received
  Reachable --> Stale: ReachableTime (~30 s) expires
  Stale --> Delay: packet sent to neighbor
  Delay --> Probe: 5 s passes with no upper-layer confirmation
  Probe --> Reachable: unicast NS answered by NA
  Probe --> [*]: 3 probes unanswered (entry deleted)
```

### SLAAC, DAD, and `/127` router links

With **SLAAC** (RFC 4862), a host builds its own global address in three steps:

1. It learns a `/64` prefix from an RA with the `A` (Autonomous) flag set.
2. It appends its 64-bit IID to the prefix.
3. It takes the RA's source, the router's link-local address, as its default gateway.

**DAD** (RFC 4862 §5.4) checks that nobody else has an address. A host runs it before activating any unicast address, link-local or global. The address enters the `tentative` state, and the host sends an NS for it from `::` (the unspecified address) to the address's solicited-node group. If no NA arrives within `RetransTimer` (default 1 s), the address becomes active. If an NA does arrive, the address is marked `dadfailed` and never used.

**`/127` on router links.** On a point-to-point link between routers, RFC 6164 recommends a `/127` prefix: two addresses, one per end. RFC 6164 §5.2 describes an attack on a longer link prefix such as `/64`: packets sent to many unused addresses in the prefix make the router create neighbor cache entries in INCOMPLETE state and send Neighbor Solicitations, which can exhaust the cache (**Neighbor Cache Exhaustion**).

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `fe80::.../64 scope link` (`ip -6 addr`) | Auto-generated link-local address; valid only on this interface |
| `2001:db8:2::10/64 scope global dynamic` (`ip -6 addr`) | Global address built from an RA; `valid_lft` and `preferred_lft` count down and refresh on each RA |
| `dadfailed tentative` (`ip -6 addr`) | DAD received an NA claiming the address; kernel refuses to use it |
| `default via fe80::... proto ra` (`ip -6 route`) | Default route installed from an RA; next hop is the router's link-local address |
<!-- only: srl -->
| `Current state: reachable / stale` (`show arpnd neighbors`) | NUD state of the neighbor entry on SR Linux |
| `Is Router: true` (`show arpnd neighbors`) | Set because the neighbor's NA carried the `R` (Router) flag |
<!-- /only -->
<!-- only: frr -->
| `REACHABLE` / `STALE` (`ip -6 neigh`) | NUD state of the neighbor entry; FRR leaves neighbor resolution to the Linux kernel |
| `router` (`ip -6 neigh`) | Set because the neighbor's NA carried the `R` (Router) flag |
<!-- /only -->
| `Autonomous address conf.: Yes` (`rdisc6`) | The RA Prefix Information Option has the `A` flag set (hosts may use SLAAC) |
| `Stateful address conf.` / `Stateful other conf.` (`rdisc6`) | The RA `M` (Managed DHCPv6) and `O` (Other DHCPv6 options) flags |

## Part 1 — Two addresses on every interface

### The idea

An IPv6 address is 128 bits, written as eight groups of four hex digits. Two shortcuts keep it
readable: leading zeros in a group are dropped, and one run of all-zero groups becomes `::`. So
`2001:0db8:0000:0001:0000:0000:0000:0001` is written `2001:db8:0:1::1`. The first 64 bits usually
name the network (the prefix); the last 64 name the interface.

The bigger change from IPv4 is that an IPv6 interface normally has **several** addresses at once,
each with a scope:

| Address | Example from this lab | Reaches | Where it comes from |
|---|---|---|---|
| link-local | `fe80::a8c1:abff:fe94:14f6` | only this link, never routed | the interface makes it itself, at boot |
| global | `2001:db8:2::10` | anywhere routes go | configured, or built from a router's announcement |
| multicast | `ff02::1` (everyone on this link) | a group of listeners | joined automatically |

Think of the link-local address as your name inside one room: everyone in the room can call it,
nobody outside ever hears it, and you have it the moment you walk in. That's why IPv6 protocols
that only talk to the next hop (routing protocols, router announcements, neighbor discovery) use
link-local addresses: they work before anyone has planned a single prefix.

### See it happen

<!-- only: srl -->
**Predict:** nobody has configured an IPv6 address on `r1 e1-1` or on `h2`. Will either have an
<!-- /only -->
<!-- only: frr -->
**Predict:** nobody has configured an IPv6 address on `r1 eth1` or on `h2`. Will either have an
<!-- /only -->
IPv6 address? Can `r1` ping anything on the `r1–r2` link?

<!-- only: srl -->
```on:r1
show interface ethernet-1/1
ping6 ff02::1%e1-1.0 network-instance default -c 2
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show interface eth1
```

```bash on:r1
ping -6 -c2 ff02::1%eth1
```
<!-- /only -->

```bash on:h2
ip -6 addr show dev eth1
```

### What happened

<!-- only: srl -->
Both already have an address starting `fe80::`, built from the interface's MAC address. In one run, `h2`'s MAC `aa:c1:ab:94:14:f6` became `fe80::a8c1:abff:fe94:14f6`. (The lab gives each host interface a new random `aa:c1:ab:…` MAC when it starts, so yours will differ.) The recipe has three steps:
<!-- /only -->
<!-- only: frr -->
Both already have an address starting `fe80::`, built from the interface's MAC address. In one run on `r1`,
`show interface eth1` listed `HWaddr: aa:c1:ab:8e:6c:3f` and `inet6 fe80::a8c1:abff:fe8e:6c3f/64`. (The lab picks new MAC addresses each time it starts, so yours differ, but the recipe is the same.) The recipe has three steps:
<!-- /only -->

1. Split the 48-bit MAC in half.
2. Insert `ff:fe` in the middle, to reach 64 bits.
3. Flip the 7th bit of the first byte, the Universal/Local bit: `0xaa` = `10101010` becomes `10101000` = `0xa8`.

This recipe is called modified EUI-64 (RFC 4291, Appendix A). Hosts that care about privacy use a random or opaque interface
identifier instead (RFC 8981, RFC 7217), so don't expect to read a MAC out of every address.

<!-- only: srl -->
`ff02::1` means "every IPv6 node on this link". The first request got three answers, each from a link-local address:
<!-- /only -->
<!-- only: frr -->
`ff02::1` means "every IPv6 node on this link". `r1` got answers from two link-local addresses, its own and
`r2`'s (`ping` counts the extra replies as `+1 duplicates`). The `%eth1` suffix is the **zone identifier**
(RFC 4007). It tells the kernel which link to send on, since `fe80::/10` exists on every interface:
<!-- /only -->

<!-- only: srl -->
- `r1`'s own;
- `r2`'s, the one starting `fe80::a8c1:abff:`;
- one from an internal interface that the virtual SR Linux keeps inside the `r1` container.
<!-- /only -->
<!-- only: frr -->
```text
64 bytes from fe80::a8c1:abff:fe8e:6c3f%eth1: icmp_seq=1 ttl=64 time=0.034 ms
64 bytes from fe80::a8c1:abff:fe2a:5b7b%eth1: icmp_seq=1 ttl=64 time=0.078 ms
```
<!-- /only -->

<!-- only: srl -->
`ping` counts the extras as `+2 duplicates`. The `%e1-1.0` suffix is the **zone identifier** (RFC 4007). It tells the kernel which link to send on, since `fe80::/10` exists on every interface. So two routers can already talk with zero
<!-- /only -->
<!-- only: frr -->
So two routers can already talk with zero
<!-- /only -->
configuration. What they can't do is route: a link-local address is useless as a destination for
anyone further away.

<!-- only: srl -->
```show
title: Link-local addresses work with zero configuration, but only on one link
text: "Before Task 1. r1's e1-1 and r2's eth1 have only fe80:: addresses."
tables:
  "h2: eth1 addresses":
    columns: [address, scope]
    rows: [["fe80::a8c1:abff:fe94:14f6", link]]
simulate:
  - caption: h2 built its link-local address from its MAC aa:c1:ab:94:14:f6, by modified EUI-64. Insert ff:fe in the middle and flip the Universal/Local bit (aa becomes a8).
  - caption: r1 pings ff02::1 with zone %e1-1.0, so the request leaves on e1-1. Everyone on that link answers, r2 from its own link-local address.
    send:
      - {from: r1, to: r2, label: "dst ff02::1", color: "#e8590c", pdu: {proto: ICMPv6 Echo Request, Source IP: "fe80:: (r1 e1-1)", Destination IP: "ff02::1", Hop Limit: "64"}, tag: [Destination IP]}
      - {from: r2, to: r1, label: "reply src fe80::", color: "#c2255c", at: 0.8}
  - caption: "Nothing beyond r2 can use r2's fe80:: address as a destination. Routers never forward link-local packets, so the offices still can't reach each other."
    send: [{path: [r1, r2, h2], label: "dst fe80:: of r1", color: "#c92a2a", drop: "link-local: not forwarded"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Link-local addresses work with zero configuration, but only on one link
text: "Before Task 1. r1's eth1 and r2's eth1 have only fe80:: addresses."
tables:
  "r1: eth1 addresses":
    columns: [address, scope]
    rows: [["fe80::a8c1:abff:fe8e:6c3f", link]]
simulate:
  - caption: r1 built its link-local address from its MAC aa:c1:ab:8e:6c:3f, by modified EUI-64. Insert ff:fe in the middle and flip the Universal/Local bit (aa becomes a8).
  - caption: r1 pings ff02::1 with zone %eth1, so the request leaves on eth1. Everyone on that link answers, r2 from its own link-local address.
    send:
      - {from: r1, to: r2, label: "dst ff02::1", color: "#e8590c", pdu: {proto: ICMPv6 Echo Request, Source IP: "fe80::a8c1:abff:fe8e:6c3f", Destination IP: "ff02::1", Hop Limit: "64"}, tag: [Destination IP]}
      - {from: r2, to: r1, label: "reply src fe80::", color: "#c2255c", at: 0.8}
  - caption: "Nothing beyond r2 can use r2's fe80:: address as a destination. Routers never forward link-local packets, so the offices still can't reach each other."
    send: [{path: [r1, r2, h2], label: "dst fe80:: of r1", color: "#c92a2a", drop: "link-local: not forwarded"}]
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Nobody configured IPv6 on r1's e1-1 or on h2, yet both have an fe80:: address. Why?"
choices:
  - text: "Every IPv6 interface makes its own link-local address as soon as it comes up"
    correct: true
    why: "That's what lets ND, RAs and routing protocols work before any prefix is planned."
  - text: "The routers handed them out by DHCPv6"
    why: "No DHCPv6 server runs here, and link-local addresses never come from one."
  - text: "They were learned from an RA"
    why: "RAs give global prefixes. Link-local addresses exist before any RA is heard."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Nobody configured IPv6 on r1's eth1 or on h2, yet both have an fe80:: address. Why?"
choices:
  - text: "Every IPv6 interface makes its own link-local address as soon as it comes up"
    correct: true
    why: "That's what lets ND, RAs and routing protocols work before any prefix is planned."
  - text: "The routers handed them out by DHCPv6"
    why: "No DHCPv6 server runs here, and link-local addresses never come from one."
  - text: "They were learned from an RA"
    why: "RAs give global prefixes. Link-local addresses exist before any RA is heard."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Why does r1's ping to ff02::1 need the zone %e1-1.0?"
choices:
  - text: "Link-local and link-scope multicast addresses exist on every interface, so the kernel needs to be told which link to send on"
    correct: true
    why: "The zone identifier (RFC 4007) picks the interface; the address alone is ambiguous."
  - text: "It sets the hop limit for the ping"
    why: "The zone chooses an interface; it has nothing to do with the hop limit."
  - text: "It's the virtual LAN (VLAN) tag of the link"
    why: "Zones are a host-side notion. Nothing about them appears on the wire."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why does r1's ping to ff02::1 need the zone %eth1?"
choices:
  - text: "Link-local and link-scope multicast addresses exist on every interface, so the kernel needs to be told which link to send on"
    correct: true
    why: "The zone identifier (RFC 4007) picks the interface; the address alone is ambiguous."
  - text: "It sets the hop limit for the ping"
    why: "The zone chooses an interface; it has nothing to do with the hop limit."
  - text: "It's the virtual LAN (VLAN) tag of the link"
    why: "Zones are a host-side notion. Nothing about them appears on the wire."
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: how an interface chooses its link-local address</summary>

The link-local address is made in three steps when IPv6 comes up on an interface (RFC 4862 §5.3):

1. **Pick an interface identifier.** Modified EUI-64 from the MAC, as here, or a stable opaque value (RFC 7217) or a random one. On Linux the choice is `net.ipv6.conf.<interface>.addr_gen_mode`: `0` EUI-64 (the default), `1` none, `2` stable privacy (a hash of a secret, the prefix and the interface), `3` random.
2. **Prepend `fe80::/64`** to make a tentative address.
3. **Run Duplicate Address Detection** on it (Part 4), and only then use it.

<!-- only: srl -->
The zone identifier you typed (`%e1-1.0` on SR Linux, `%eth1` on Linux) is needed because every interface has an address in `fe80::/10`, so the destination address alone doesn't say which link to send on. Routing protocols lean on link-local addresses heavily: Open Shortest Path First (OSPF) for IPv6 sends its hellos from them, routers advertise them as next hops, and Border Gateway Protocol (BGP) "unnumbered" peering runs entirely over them. A route whose next hop is link-local always shows the interface too, because the address alone is ambiguous.
<!-- /only -->
<!-- only: frr -->
The zone identifier you typed (`%eth1` on Linux; SR Linux writes it as `%e1-1.0`) is needed because every interface has an address in `fe80::/10`, so the destination address alone doesn't say which link to send on. Routing protocols lean on link-local addresses heavily: Open Shortest Path First (OSPF) for IPv6 sends its hellos from them, routers advertise them as next hops, and Border Gateway Protocol (BGP) "unnumbered" peering runs entirely over them. A route whose next hop is link-local always shows the interface too, because the address alone is ambiguous.
<!-- /only -->

</details>

## Part 2 — Neighbor discovery: ARP without the broadcast

### The idea

Before `r1` can send a packet to `2001:db8:0:1::1`, it needs `r2`'s MAC address. IPv4 asks with
ARP: a broadcast that every host on the LAN must receive and examine, even though only one of
them is meant. On a LAN of a thousand hosts, every ARP interrupts a thousand machines.

IPv6 replaced ARP with **ND** (RFC 4861), carried in ICMPv6 messages. Two of them do this job:

| Message | Sent to | Means |
|---|---|---|
| Neighbor Solicitation | the target's **solicited-node** multicast group | "who has `2001:db8:0:1::1`? my MAC is …" |
| Neighbor Advertisement | the asker, unicast | "that's me, my MAC is `aa:c1:…`; and I'm a router" |

The trick is the **solicited-node multicast address**: `ff02::1:ff` followed by the last 24 bits
of the address being looked for. `2001:db8:0:1::1` maps to `ff02::1:ff00:1`. Each interface joins
the group for each of its own addresses. So
the question reaches the one machine (or the few) whose address ends the same way.

RFC 4861 §3.1 says this spreading of address resolution over 2^24 multicast addresses greatly reduces address-resolution interrupts on nodes other than the target. It's like calling out only the people whose
phone number ends in 0001, instead of shouting at the whole building.

```mermaid
sequenceDiagram
  participant r1
  participant r2
  r1->>r2: Neighbor Solicitation to ff02::1:ff00:1<br/>"who has 2001:db8:0:1::1?"
  r2->>r1: Neighbor Advertisement (unicast)<br/>"me: aa:c1:..., router flag set"
  r1->>r2: the packet, to r2's MAC
```

<!-- only: srl -->
```show
title: Neighbor discovery on r1–r2
text: After Task 1, ping r2 from r1 and watch the solicitation and advertisement cross the link.
live:
  link: r1:e1-1
  filter: icmp6
  match: neighbor
simulate:
  - caption: "r1 pings 2001:db8:0:1::1 but has no MAC for it yet. It sends a Neighbor Solicitation (NS) to the solicited-node multicast address ff02::1:ff00:1, which only r2's network card listens for."
    send:
      - from: r1
        to: r2
        label: "NS → ff02::1:ff00:1"
        color: "#1c7ed6"
        pdu: {proto: ICMPv6 Neighbor Solicitation, Source IP: "r1's fe80:: address", Destination IP: "ff02::1:ff00:1", Destination MAC: "33:33:ff:00:00:01", Target: "2001:db8:0:1::1", Source MAC opt: r1 e1-1's MAC}
        tag: [Destination IP, Target]
  - caption: "r2 answers with a Neighbor Advertisement (NA): its MAC, with the Router flag set because r2 forwards packets. r1 stores it in its neighbor table."
    send:
      - from: r2
        to: r1
        label: "NA: my MAC, router"
        color: "#1c7ed6"
        pdu: {proto: ICMPv6 Neighbor Advertisement, Target: "2001:db8:0:1::1", Target MAC: r2 eth1's MAC, Flags: "R (router), S (solicited)"}
        tag: [Target MAC, Flags]
  - caption: "Now r1 can address the echo request to r2's MAC, and the ping goes."
    send:
      - from: r1
        to: r2
        label: "echo request"
        color: "#e8590c"
        pdu: {proto: ICMPv6 Echo Request, Source IP: "2001:db8:0:1::", Destination IP: "2001:db8:0:1::1"}
        tag: [Destination IP]
  - caption: "r2 replies, but first it asks too. r1's NS came from r1's link-local address, so r2 learned the MAC for that address only. It sends its own NS for 2001:db8:0:1:: and holds the reply until r1 answers."
    send:
      - {from: r2, to: r1, label: "echo reply", color: "#c2255c"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Neighbor discovery on r1–r2
text: After Task 1, ping r2 from r1 and watch the solicitation and advertisement cross the link.
live:
  link: r1:eth1
  filter: icmp6
  match: neighbor
simulate:
  - caption: r1 needs r2's MAC for 2001:db8:0:1::1. It sends a Neighbor Solicitation (NS) to the solicited-node group ff02::1:ff00:1 (the last 24 bits of the target), not to everyone.
    send: [{from: r1, to: r2, label: "NS → ff02::1:ff00:1", color: "#1c7ed6", pdu: {proto: ICMPv6 Neighbor Solicitation, Type: "135", Source IP: "2001:db8:0:1::", Destination IP: "ff02::1:ff00:1", Dst MAC: "33:33:ff:00:00:01", Target: "2001:db8:0:1::1"}, tag: [Destination IP, Target]}]
  - caption: r2 joined that group for its own address, so it answers with a unicast Neighbor Advertisement carrying its MAC and the Router flag.
    send: [{from: r2, to: r1, label: "NA: my MAC, router", color: "#1c7ed6", pdu: {proto: ICMPv6 Neighbor Advertisement, Type: "136", Source IP: "2001:db8:0:1::1", Destination IP: "2001:db8:0:1::", Target: "2001:db8:0:1::1", Flags: "R=1 S=1"}, tag: [Target, Flags]}]
  - caption: r1 stores r2's MAC in its neighbor table and sends the Echo Request straight to it. r2 replies; it learned r1's MAC from the solicitation, so it needn't ask back.
    send:
      - {from: r1, to: r2, label: "echo request", color: "#e8590c", pdu: {proto: ICMPv6 Echo Request, Source IP: "2001:db8:0:1::", Destination IP: "2001:db8:0:1::1"}, tag: [Destination IP]}
      - {from: r2, to: r1, label: "echo reply", color: "#c2255c", at: 1.0, pdu: {proto: ICMPv6 Echo Reply, Source IP: "2001:db8:0:1::1", Destination IP: "2001:db8:0:1::"}, tag: [Destination IP]}
```
<!-- /only -->

**Task 1.** Give the `r1–r2` link its global addresses: `2001:db8:0:1::/127` on `r1` and
`2001:db8:0:1::1/127` on `r2`. A `/127` holds exactly two addresses, one per end (RFC 6164), which
is what RFC 6164 recommends for router-to-router links.

<!-- only: srl -->
```on:r1
enter candidate
set / interface ethernet-1/1 subinterface 0 ipv6 address 2001:db8:0:1::/127
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
interface eth1
 ipv6 address 2001:db8:0:1::/127
exit
end
```
<!-- /only -->

```on:r2
configure terminal
interface eth1
 ipv6 address 2001:db8:0:1::1/127
exit
end
```

**Predict:** the first ping from `r1` to `r2`'s new address: which address will the very first
<!-- only: srl -->
packet on the wire be sent to? Open **Capture** on `r1 e1-1` with the **ICMP** preset, then:
<!-- /only -->
<!-- only: frr -->
packet on the wire be sent to? Open **Capture** on `r1 eth1` with the **ICMP** preset, then, in
`r1`'s Linux shell (FRR leaves neighbor discovery to the kernel, so the table lives there):
<!-- /only -->

<!-- only: srl -->
```on:r1
ping6 2001:db8:0:1::1 network-instance default -c 3
show arpnd neighbors interface ethernet-1/1
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
ping -6 -c3 2001:db8:0:1::1
ip -6 neigh show dev eth1
```
<!-- /only -->

```vendors
ios-xe:
  cmd: show ipv6 neighbors
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/ipv6/command/ipv6-s4.html
junos:
  cmd: show ipv6 neighbors
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.1/topics/reference/command-summary/show-ipv6-neighbors.html
```

### What happened

<!-- only: srl -->
The first packet was not the ping. It was an ICMPv6 Type 135 `neighbor solicitation, who has 2001:db8:0:1::1`.
`r1` sent it from its link-local (`fe80::`) address, with Hop Limit 255, to `ff02::1:ff00:1` (Ethernet
destination `33:33:ff:00:00:01`). `r2` answered with a unicast Type 136 `neighbor advertisement` carrying the
`R` (Router), `S` (Solicited) and `O` (Override) flags. Only then did the echo request go out.
<!-- /only -->
<!-- only: frr -->
The first packet was not the ping. It was an ICMPv6 Type 135 neighbor solicitation, sent with
Hop Limit 255 to `ff02::1:ff00:1` (Ethernet destination `33:33:ff:00:00:01`). `r2` answered
with a unicast Type 136 neighbor advertisement carrying the `R` (Router), `S` (Solicited) and `O`
(Override) flags. Only then did the echo request go out:
<!-- /only -->

<!-- only: srl -->
SR Linux's command name, `arpnd`, shows that the two jobs share one table. The entry for `2001:db8:0:1::1`
shows `Origin` (`dynamic`), `Link Layer Address` (`r2`'s MAC) and `Is Router: true`. The last one is there
because the advertisement carried the `R` flag. ARP has no such flag.
<!-- /only -->
<!-- only: frr -->
```text
IP6 2001:db8:0:1:: > ff02::1:ff00:1: ICMP6, neighbor solicitation, who has 2001:db8:0:1::1, length 32
IP6 2001:db8:0:1::1 > 2001:db8:0:1::: ICMP6, neighbor advertisement, tgt is 2001:db8:0:1::1, length 32
IP6 2001:db8:0:1:: > 2001:db8:0:1::1: ICMP6, echo request, id 181, seq 1, length 64
```

Add `-v` to the capture (`tcpdump -lnvei eth1 icmp6` in `r1`'s shell) and tcpdump prints those
details: the solicitation goes to Ethernet `33:33:ff:00:00:01`, both messages carry `hlim 255`, and
the advertisement ends in the flags (the lab's MAC addresses change each time it starts):

```text
aa:c1:ab:62:13:28 > 33:33:ff:00:00:01, ethertype IPv6 (0x86dd), length 86: (hlim 255, next-header ICMPv6 (58) payload length: 32) 2001:db8:0:1:: > ff02::1:ff00:1: [icmp6 sum ok] ICMP6, neighbor solicitation, length 32, who has 2001:db8:0:1::1
aa:c1:ab:53:19:f9 > aa:c1:ab:62:13:28, ethertype IPv6 (0x86dd), length 86: (hlim 255, next-header ICMPv6 (58) payload length: 32) 2001:db8:0:1::1 > 2001:db8:0:1::: [icmp6 sum ok] ICMP6, neighbor advertisement, length 32, tgt is 2001:db8:0:1::1, Flags [router, solicited, override]
```

The kernel's neighbor table now has `r2`'s MAC, and marks it `router`, because the advertisement
carried the `R` flag. ARP has no such flag. (`r2`'s link-local address is there too: the two
routers had already talked over link-local.)

```text
2001:db8:0:1::1 lladdr aa:c1:ab:2a:5b:7b router REACHABLE
fe80::a8c1:abff:fe2a:5b7b lladdr aa:c1:ab:2a:5b:7b router REACHABLE
```
<!-- /only -->

### Watching NUD

<!-- only: srl -->
The entry's `Current state` starts as `reachable` and turns `stale` about 30 seconds later. (SR Linux's
`reachable-time` defaults to 30 s per the Nokia documentation; see it with `info from state interface ethernet-1/1 subinterface 0 ipv6 neighbor-discovery`.)
That's NUD (RFC 4861 §7.3): ND doesn't resolve an address once and forget it, it keeps checking. In the RFC
the cycle goes like this:
<!-- /only -->
<!-- only: frr -->
The state starts as `REACHABLE` and turns `STALE` about 30 seconds later; run
`ip -6 neigh show dev eth1` again to see it. That's NUD (RFC 4861 §7.3): ND doesn't resolve an
address once and forget it, it keeps checking:
<!-- /only -->

| State | What happens |
|---|---|
<!-- only: srl -->
| `stale` | still used for forwarding; the next packet sent to it moves the entry to `delay` |
| `delay` | if nothing confirms the neighbor within 5 s, the entry moves to `probe` |
| `probe` | the node sends up to three unicast solicitations, 1 s apart |
<!-- /only -->
<!-- only: frr -->
| `STALE` | still used for forwarding; the next packet sent to it moves the entry to `DELAY` |
| `DELAY` | 5 s to confirm the neighbor some other way, then `PROBE` |
| `PROBE` | up to three unicast solicitations, 1 s apart, to confirm the neighbor is still there |
<!-- /only -->
| (dropped) | no answer came, so traffic stops going into a dead next hop |

Classic ARP (RFC 826) defines no such check, so a router keeps sending to a vanished MAC until its cache entry expires.
<!-- only: frr -->
The Linux kernel, which does neighbor discovery for the FRR routers and the
hosts here, runs NUD for its ARP entries too.
<!-- /only -->

<!-- only: srl -->
The cleanest place to watch this cycle in this lab is `r2`, where the Linux kernel does neighbor discovery.
Its timers are under `net.ipv6.neigh.eth1`: `base_reachable_time_ms` 30000, `delay_first_probe_time` 5 and
`ucast_solicit` 3. Wait until `r2`'s entry for `r1` shows `STALE`. Then run **Ping h1 → h2 (IPv6)** in
**Tests** and look again within a few seconds. The replies `r2` forwards to `r1` move the entry to `DELAY`, and
about 5 s later it is `REACHABLE` again:

```bash on:r2
ip -6 neigh show dev eth1
```

With **Capture** open on `r2 eth1` (**ICMP** preset) you see why. `r2` sent a Neighbor Solicitation to `r1`'s own
address `2001:db8:0:1::` and `r1`'s MAC, not to the solicited-node group, and `r1` answered. That is the `probe`
step. It lasts only until the answer, so you rarely catch the word `PROBE` in the table.

SR Linux doesn't show the cycle on the entry it forwards with. In this lab (SR Linux 25.10.1), `r1`'s entry
for `2001:db8:0:1::1` stayed `stale`, with `Next state change` "3 hours from now", while pings went through it.
That held for pings forwarded from `h1` and for pings sent from `r1`'s own command-line interface (CLI).
SR Linux keeps a stale entry for up to `stale-time` (default 14400 s, four hours, per the [Nokia ND documentation](https://documentation.nokia.com/srlinux/25-10/books/interfaces/ipv4-arp-ipv6-nd.html)).

Its entry for `r2`'s link-local address did go to `delay` and back to
`reachable`, right after `r1` answered `r2`'s probe. Implementations differ in when they probe; the states and
the unicast probe are the same.

```show
title: NUD keeps checking a neighbor entry
text: "After Task 3, r2's entry for r1's address 2001:db8:0:1:: (the Linux kernel's neighbor table), polled every second, with a capture on r2's eth1."
simplifies: One entry and its states in order; the poll's timestamps are left out, and PROBE lasted too short to be seen in a poll.
scene:
  type: lanes
  lanes: [{entry: "r2's entry"}, {wire: "r2's eth1"}]
  slots: [{re: reachable}, {st: stale}, {de: delay}, {pr: probe}, {ok: reachable again}]
  from: "routing-ipv6-nd after Task 3, ip -6 neigh polled on r2, tcpdump on r2 eth1"
simulate:
  - caption: "h1 pings h2, and r2 learns r1's MAC, 1a:c1:02:ff:00:01. The entry says router REACHABLE: r1 answered with an advertisement (NA)."
    pins: {now: re}
    mark: {entry.re: {text: REACHABLE, tone: ok}}
  - caption: "Nothing confirms r1 for a while, and the entry turns STALE. Linux picks that time at random around base_reachable_time_ms 30000 (RFC 4861 §6.3.2: 0.5 to 1.5 times it). A stale entry is still used."
    pins: {now: st}
    mark: {entry.st: {text: STALE, tone: warn}}
  - caption: "h1 pings again. r2 forwards the reply to r1 using the stale entry, so the entry moves to DELAY: r2 waits up to delay_first_probe_time, 5 s, for something else to confirm r1."
    pins: {now: de}
    mark: {entry.de: {text: DELAY, tone: warn}, wire.de: {text: echo reply to r1, tone: info}}
  - caption: "Nothing does, so r2 probes. It sends a Neighbor Solicitation (NS) to r1's own address, 2001:db8:0:1::, and r1's MAC: unicast, not the solicited-node group."
    pins: {now: pr}
    mark: {entry.pr: {text: PROBE, tone: info}, wire.pr: {text: "unicast NS to r1", tone: info}}
  - caption: "r1 answers with an NA 3.8 ms later, and the poll shows REACHABLE again. The cycle starts over."
    pins: {now: ok}
    mark: {entry.ok: {text: REACHABLE, tone: ok}, wire.ok: {text: "NA, 3.8 ms later", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: NUD keeps checking a neighbor entry
text: After Task 1. r1's neighbor entry for 2001:db8:0:1::1 goes through the NUD states.
simplifies: Timers compressed into steps.
tables:
  "r1: ip -6 neigh for 2001:db8:0:1::1":
    columns: [state, why]
    rows: [[REACHABLE, "NA just received"]]
simulate:
  - caption: About 30 seconds with no confirmation. The entry turns STALE, but it's still used for forwarding.
    tables: {"r1: ip -6 neigh for 2001:db8:0:1::1": {set: [[STALE, "ReachableTime passed"]]}}
  - caption: r1 forwards a packet using the stale entry, so it moves to DELAY and waits 5 seconds for something (a Transmission Control Protocol (TCP) acknowledgment, say) to confirm r2 is alive.
    send: [{from: r1, to: r2, label: "data", color: "#e8590c"}]
    tables: {"r1: ip -6 neigh for 2001:db8:0:1::1": {set: [[DELAY, "5 s grace"]]}}
  - caption: Nothing confirms it, so r1 enters PROBE and sends a unicast NS straight to r2's address and MAC. For a forwarded packet, Linux sources the probe from its link-local address. r2 answers, and the entry is REACHABLE again.
    send:
      - {from: r1, to: r2, label: "unicast NS", color: "#1c7ed6", pdu: {proto: ICMPv6 Neighbor Solicitation, Source IP: "r1's link-local (fe80::…)", Destination IP: "2001:db8:0:1::1", Target: "2001:db8:0:1::1", Hop Limit: "255"}, tag: [Destination IP]}
      - {from: r2, to: r1, label: NA, color: "#2b8a3e", at: 0.8, pdu: {proto: ICMPv6 Neighbor Advertisement, Target: "2001:db8:0:1::1", Flags: "R S"}, tag: [Flags]}
    tables: {"r1: ip -6 neigh for 2001:db8:0:1::1": {set: [[REACHABLE, "probe answered"]]}}
```
<!-- /only -->

The static route on `r1` now has a next hop it can reach, so it's active. Check with
<!-- only: srl -->
`show network-instance default route-table ipv6-unicast summary`.
<!-- /only -->
<!-- only: frr -->
`show ipv6 route`: `S>* 2001:db8:2::/64 [1/0] via 2001:db8:0:1::1, eth1`.
<!-- /only -->

```quiz
question: "r1 pings 2001:db8:0:1::1 for the first time. What's the destination address of the very first packet on the wire?"
choices:
  - text: "ff02::1:ff00:1, the solicited-node group for addresses ending :00:01"
    correct: true
    why: "r1 has no MAC for r2 yet, so it sends a Neighbor Solicitation to that group before the echo request."
  - text: "2001:db8:0:1::1, the echo request itself"
    why: "The echo request can't be framed without r2's MAC, so ND goes first."
  - text: "ff02::1, all nodes on the link"
    why: "Solicitations target the one solicited-node group, not every node."
```

<!-- only: srl -->
```quiz
question: "SR Linux shows Is Router: true for r2's entry. Where does r1 learn that?"
choices:
  - text: "From the R flag in r2's Neighbor Advertisement"
    correct: true
    why: "ND tells hosts which neighbors are routers. ARP has no such flag."
  - text: "From r2's static routes"
    why: "Routes never cross the link; only ND messages do."
  - text: "r1 guesses from the MAC address"
    why: "Nothing in a MAC says router. The NA flag does."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "ip -6 neigh marks r2's entry router. Where does r1 learn that?"
choices:
  - text: "From the R flag in r2's Neighbor Advertisement"
    correct: true
    why: "ND tells hosts which neighbors are routers. ARP has no such flag."
  - text: "From r2's static routes"
    why: "Routes never cross the link; only ND messages do."
  - text: "r1 guesses from the MAC address"
    why: "Nothing in a MAC says router. The NA flag does."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "r1 dies after r2's entry for it went stale. What does NUD do differently from an ARP cache?"
choices:
  - text: "The next packet triggers delay and then unicast probes; when they go unanswered, the entry is deleted"
    correct: true
    why: "Classic ARP (RFC 826) defines no reachability check; RFC 1122 only requires a way to flush out-of-date entries, such as a timeout. Linux happens to run NUD for ARP entries too."
  - text: "The stale entry blocks traffic at once"
    why: "Stale entries are still used; NUD confirms in the background."
  - text: "Nothing; IPv6 entries never expire"
    why: "NUD exists precisely to keep checking that neighbors are alive."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "r2 dies after its entry on r1 went stale. What does NUD do differently from an ARP cache?"
choices:
  - text: "The next packet triggers delay and then unicast probes; when they go unanswered, the entry is deleted"
    correct: true
    why: "Classic ARP (RFC 826) defines no reachability check; RFC 1122 only requires a way to flush out-of-date entries, such as a timeout. Linux happens to run NUD for ARP entries too."
  - text: "The stale entry blocks traffic at once"
    why: "Stale entries are still used; NUD confirms in the background."
  - text: "Nothing; IPv6 entries never expire"
    why: "NUD exists precisely to keep checking that neighbors are alive."
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: what happens to the packet that triggered the solicitation</summary>

When `r1` wants to forward a packet to `2001:db8:0:1::1` and has no neighbor entry, it creates one in `INCOMPLETE`, sends the multicast NS, and has to do something with the packet in hand. RFC 4861 §7.2.2 says to keep a small queue that holds at least one packet per neighbor, and the Linux kernel's queue is sized by `unres_qlen_bytes`. Other platforms may queue less, so whether the first packet to a new neighbor survives depends on the implementation.

If three solicitations, one second apart, get no answer, the entry goes `FAILED`, the queued packets are dropped, and the sender of each gets an ICMPv6 Destination Unreachable, code 3 "address unreachable".

Two NA flags change state beyond the cache entry. An NA with the **R** flag cleared from a neighbor that used to be a router makes hosts remove it from their default router list (RFC 4861 §7.2.5), which is how a router leaving the role is noticed. And an unsolicited NA with **O** set overrides the cached MAC at once; that's how a new MAC is announced after a failover, and also how ND spoofing works, the IPv6 twin of ARP spoofing.

ND has one more message the lab doesn't use: **Redirect** (type 137). A router sends it when it forwards a packet out of the same interface it arrived on, telling the host a better first hop on the same link, just like the IPv4 ICMP Redirect.

</details>

## Part 3 — Routers announce themselves: SLAAC

### The idea

An IPv4 host needs someone to give it an address, a mask and a gateway, usually the Dynamic Host
Configuration Protocol (DHCP) server. IPv6 lets the router simply announce what a host needs, and
each host builds its own address. That's **SLAAC**
(RFC 4862): "stateless" because nothing keeps a list of who has which address.

Two more ND messages do it:

| Message | Sent by | To | Says |
|---|---|---|---|
| Router Solicitation (RS) | a host, when its link comes up | `ff02::2` (all routers) | "any routers here?" |
| Router Advertisement (RA) | a router, on request and periodically (at most 600 s apart by default, RFC 4861 §6.2.1) | `ff02::1` (everyone) | "I'm a router; the prefix here is `2001:db8:2::/64`; you may build addresses in it" |

The host takes the advertised 64-bit prefix, appends its own 64-bit interface identifier, and has
a global address. It also takes the RA's source, the router's **link-local** address, as its
default gateway. A link-local address doesn't contain the global prefix, so the gateway stays the same when
you renumber the network.

<!-- only: srl -->
```show
title: A host configures itself
text: h2 asks, r2 answers, h2 builds its address and checks nobody else has it.
simulate:
  - caption: "h2 comes up and doesn't want to wait for the next periodic advert, so it sends a Router Solicitation (RS) to ff02::2, every router on the link."
    send:
      - from: h2
        to: r2
        label: "RS → ff02::2"
        color: "#1c7ed6"
        pdu: {proto: ICMPv6 Router Solicitation, Source IP: "h2's fe80:: address", Destination IP: "ff02::2"}
        tag: [Destination IP]
  - caption: "r2 answers with a Router Advertisement (RA) from its link-local address: prefix 2001:db8:2::/64, autonomous flag set. h2 will build its address from the prefix and use r2's link-local address as its default gateway."
    send:
      - from: r2
        to: h2
        label: "RA: 2001:db8:2::/64"
        color: "#2b8a3e"
        pdu: {proto: ICMPv6 Router Advertisement, Source IP: "r2's fe80:: address", Prefix: "2001:db8:2::/64", A flag: 1}
        tag: [Prefix, A flag]
  - caption: "h2 appends its interface ID, ::10, to the prefix. Before using 2001:db8:2::10 it runs Duplicate Address Detection: an NS for that address, sent from ::. No answer means nobody else has it, and the address is h2's."
    send:
      - from: h2
        to: r2
        label: "NS for 2001:db8:2::10 (DAD)"
        color: "#1c7ed6"
        pdu: {proto: ICMPv6 Neighbor Solicitation, Source IP: "::", Destination IP: "ff02::1:ff00:10", Target: "2001:db8:2::10"}
        tag: [Source IP, Target]
```
<!-- /only -->
<!-- only: frr -->
```show
title: A host configures itself
text: h2 asks, r2 answers, h2 builds its address and checks nobody else has it.
simulate:
  - caption: h2's link comes up. It sends a Router Solicitation to ff02::2, all routers on the link.
    send: [{from: h2, to: r2, label: "RS → ff02::2", color: "#1c7ed6", pdu: {proto: ICMPv6 Router Solicitation, Type: "133", Destination IP: "ff02::2"}, tag: [Destination IP]}]
  - caption: r2 answers with a Router Advertisement from its link-local address, carrying the prefix 2001:db8:2::/64 with the A flag set.
    send: [{from: r2, to: h2, label: "RA: 2001:db8:2::/64", color: "#2b8a3e", pdu: {proto: ICMPv6 Router Advertisement, Type: "134", Source IP: "fe80:: (r2 eth2)", Destination IP: "ff02::1", Prefix: "2001:db8:2::/64", Prefix flags: "A=1"}, tag: [Prefix, Prefix flags]}]
  - caption: h2 appends its interface ID ::10 to the prefix. Before using 2001:db8:2::10 it runs Duplicate Address Detection, a Neighbor Solicitation for that address with the unspecified source ::. No answer, so the address is its own.
    send: [{from: h2, to: r2, label: "NS for 2001:db8:2::10 (DAD)", color: "#1c7ed6", pdu: {proto: ICMPv6 Neighbor Solicitation, Type: "135", Source IP: "::", Destination IP: "ff02::1:ff00:10", Target: "2001:db8:2::10"}, tag: [Source IP, Target]}]
```
<!-- /only -->

```show
title: What h2 takes from one Router Advertisement
text: After Task 2, r2 advertises on eth2.
tables:
  "h2: eth1":
    columns: [item, value]
    rows: [[address, "fe80::a8c1:abff:fe94:14f6 only"], [default route, none]]
simulate:
  - caption: h2 asks with a Router Solicitation, destination ff02::2 (all routers).
    send: [{from: h2, to: r2, label: RS, color: "#1c7ed6", pdu: {proto: ICMPv6 Router Solicitation, Source IP: "fe80::a8c1:abff:fe94:14f6", Destination IP: "ff02::2", Type: "133"}, tag: [Destination IP]}]
  - caption: r2 answers from its own link-local address with the prefix, the A flag and a router lifetime.
    send: [{from: r2, to: h2, label: RA, color: "#2b8a3e", pdu: {proto: ICMPv6 Router Advertisement, Source IP: "fe80:: (r2 eth2)", Destination IP: "ff02::1", Router life: 1800 s, Flags: "M=0 O=0", Prefix: "2001:db8:2::/64", Prefix flags: "L=1 A=1"}, tag: [Prefix, Prefix flags]}]
  - caption: h2 appends its interface ID ::10 to the prefix, and takes the RA's source address as its default gateway. Nothing was configured on h2.
    tables: {"h2: eth1": {set: [[address, "2001:db8:2::10/64 (dynamic)"], [default route, "via fe80:: of r2, proto ra"]]}}
```
<!-- only: srl -->

```show
title: The Router Advertisement, as h2 sees it
text: "Step through Task 2 on h2: rdisc6 asks for an RA and prints it, and the kernel builds the address and route."
simplifies: rdisc6's fields for the prefix and the router lifetime, h2's two eth1 addresses and its default route (without its last field, pref medium); the other fields are left out.
scene:
  - {type: terminal, host: "h2", prompt: "#", from: "routing-ipv6-nd Task 2, rdisc6 and ip on h2 (pyite/host)"}
  - type: table
tables:
  "h2: eth1":
    columns: [item, value]
    rows:
      - [address, "fe80::a8c1:abff:fe33:3098 only"]
      - [default route, none]
simulate:
  - caption: "Before Task 2, h2 has only its link-local address (fe80::) and no default route. Nothing has been configured on it but a fixed interface ID, ::10."
    mark: {"h2: eth1": {address: muted, default route: muted}}
  - caption: "rdisc6 sends a Router Solicitation to ff02::2, every router. r2 answers from its link-local address: the prefix 2001:db8:2::/64 is on this link, and hosts may build their own addresses from it (Autonomous Yes)."
    run:
      cmd: rdisc6 -1 eth1
      out: |
        Soliciting ff02::2 (ff02::2) on eth1...
        Stateful address conf.    :           No
        Router lifetime           :         1800 (0x00000708) seconds
         Prefix                   : 2001:db8:2::/64
          On-link                 :          Yes
          Autonomous address conf.:          Yes
          Valid time              :      2592000 (0x00278d00) seconds
          Pref. time              :       604800 (0x00093a80) seconds
         from fe80::a8c1:abff:fea1:e428
      hl: {"2001:db8:2::/64": info, "Autonomous address conf.:          Yes": ok, "fe80::a8c1:abff:fea1:e428": info}
  - caption: "The kernel puts the prefix and ::10 together: 2001:db8:2::10/64, marked dynamic, from the RA (proto kernel_ra). It lives as long as the prefix's valid time."
    run:
      cmd: ip -6 addr show dev eth1
      out: |
        inet6 2001:db8:2::10/64 scope global dynamic mngtmpaddr proto kernel_ra
           valid_lft 2591994sec preferred_lft 604794sec
        inet6 fe80::a8c1:abff:fe33:3098/64 scope link proto kernel_ll
      hl: {"2001:db8:2::10/64": ok, "proto kernel_ra": info}
    tables: {"h2: eth1": {set: [[address, "2001:db8:2::10/64 (dynamic)"]]}}
    mark: {"h2: eth1": {address: ok}}
  - caption: "The RA's source address becomes h2's default gateway, for the router lifetime of 1800 s (1793 s left here)."
    run:
      cmd: ip -6 route show default
      out: "default via fe80::a8c1:abff:fea1:e428 dev eth1 proto ra metric 1024 expires 1793sec hoplimit 64"
      hl: {"via fe80::a8c1:abff:fea1:e428": ok, "expires 1793sec": info}
    tables: {"h2: eth1": {set: [[default route, "via fe80::a8c1:abff:fea1:e428"]]}}
    mark: {"h2: eth1": {default route: ok}}
```
<!-- /only -->

In this lab the hosts' interface identifier is fixed at `::10` (`ip token set ::10 dev eth1` in
their start-up script), so the addresses are predictable. A real host would use its EUI-64 or a
random identifier.

**Predict:** `h2`'s interface has been up since the lab started, and `r2` already has an address on
the east LAN. Why does `h2` still have no global address? Find out what `h2` hears when it asks:

```bash on:h2
rdisc6 eth1
```

FRR keeps quiet here: its RA sending is controlled by `ipv6 nd suppress-ra`, and until you turn it off (no ipv6 nd suppress-ra) the router sends none.

**Task 2.** Make `r2` advertise the east office prefix on `eth2`:

```on:r2
configure terminal
interface eth2
 ipv6 nd prefix 2001:db8:2::/64
 no ipv6 nd suppress-ra
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet0/0/1
     ipv6 nd prefix 2001:db8:2::/64
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/ipv6/command/ipv6-i3.html
```

A few seconds later:

```bash on:h2
rdisc6 eth1
ip -6 addr show dev eth1
ip -6 route
```

### What happened

`rdisc6` prints the RA field by field: the prefix `2001:db8:2::/64` with `On-link: Yes` and
`Autonomous address conf.: Yes` (the A flag: "build an address from this"), a valid and a preferred
lifetime, and a `Router lifetime` of 1800 seconds. It came `from fe80::…`, `r2`'s link-local
address.

<!-- only: frr -->
```text
 Prefix                   : 2001:db8:2::/64
  On-link                 :          Yes
  Autonomous address conf.:          Yes
  Valid time              :      2592000 (0x00278d00) seconds
  Pref. time              :       604800 (0x00093a80) seconds
 Source link-layer address: AA:C1:AB:1B:B0:09
 from fe80::a8c1:abff:fe1b:b009
```

<!-- /only -->
`h2` now has `2001:db8:2::10/64 scope global dynamic`: "dynamic" because it lives only as long as
the RA's lifetimes, renewed by each new RA. Its default route is `default via fe80::… dev eth1
proto ra`. The kernel learned it from the advertisement, not from any configuration on `h2`.

<!-- only: srl -->
**Task 3.** Do the same on the west side with SR Linux, where advertising is a "router role" on
the subinterface:
<!-- /only -->
<!-- only: frr -->
**Task 3.** Do the same on the west side, on `r1`, and add one thing `r2` left out: the address
of the office's Domain Name System (DNS) server. An RA can carry it in a Recursive DNS Server
(RDNSS) option (RFC 8106), so a host gets its address, gateway and resolver from one message:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / interface ethernet-1/3 subinterface 0 ipv6 router-advertisement router-role admin-state enable
set / interface ethernet-1/3 subinterface 0 ipv6 router-advertisement router-role prefix 2001:db8:1::/64
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
interface eth3
 ipv6 nd prefix 2001:db8:1::/64
 ipv6 nd rdnss 2001:db8:1::53
 no ipv6 nd suppress-ra
exit
end
```
<!-- /only -->

<!-- only: frr -->
There's no DNS server at `2001:db8:1::53` in this lab; the point is to see the option arrive.
<!-- /only -->
Then test the whole path:

<!-- only: srl -->
```bash on:h1
ip -6 addr show dev eth1
ping -6 -c3 -W1 2001:db8:2::10
traceroute -6 -n -q1 -w1 2001:db8:2::10
```
<!-- /only -->
<!-- only: frr -->
```bash on:h1
rdisc6 eth1
ip -6 addr show dev eth1
ping -6 -c3 -W1 2001:db8:2::10
traceroute -6 -n -q1 -w1 2001:db8:2::10
```
<!-- /only -->

### What happened

<!-- only: srl -->
`h1` builds `2001:db8:1::10` the same way, from a different vendor's RA. The ping works, and the
traceroute shows `2001:db8:1::1`, `2001:db8:0:1::1`, then `h2`. Every address on the path except
the two LAN gateways was either built by its owner or typed once on a router link.
<!-- /only -->
<!-- only: frr -->
`h1` builds `2001:db8:1::10` the same way. Its RA has one block more than `h2`'s did:

```text
 Recursive DNS server     : 2001:db8:1::53
  DNS server lifetime     :         1800 (0x00000708) seconds
```

```show
title: One RA, address, gateway and resolver
text: After Task 3, r1 advertises on eth3 with an RDNSS option.
tables:
  "h1: eth1":
    columns: [item, value]
    rows: [[address, link-local only], [default route, none], [DNS server, none]]
simulate:
  - caption: r1's RA carries the prefix with the A flag, a router lifetime, and a Recursive DNS Server option naming 2001:db8:1::53.
    send: [{from: r1, to: h1, label: RA, color: "#2b8a3e", pdu: {proto: ICMPv6 Router Advertisement, Source IP: "fe80:: (r1 eth3)", Destination IP: "ff02::1", Prefix: "2001:db8:1::/64", Prefix flags: "L=1 A=1", Router life: 1800 s, RDNSS: "2001:db8:1::53", RDNSS lifetime: 1800 s}, new: [RDNSS], tag: [Prefix, RDNSS]}]
  - caption: h1 builds 2001:db8:1::10, takes r1's link-local address as its gateway, and learns its DNS server, all from one message.
    tables: {"h1: eth1": {set: [[address, "2001:db8:1::10/64"], [default route, "via fe80:: of r1"], [DNS server, "2001:db8:1::53"]]}}
```

```quiz
question: "Once r1's RA carries an RDNSS option, what can h1 get without any DHCPv6 server?"
choices:
  - text: "Getting an address, a default gateway and a DNS server: all three come in the RA"
    correct: true
    why: "RFC 8106 adds DNS servers to RAs, so a simple network needs no DHCPv6 at all."
  - text: "Only the address; DNS always needs DHCPv6"
    why: "RDNSS in the RA is exactly the alternative to DHCPv6 for DNS."
  - text: "Nothing; RDNSS only works with M = 1"
    why: "RDNSS works with plain SLAAC; M = 1 would move addressing to DHCPv6."
```

The ping works, and the traceroute shows `2001:db8:1::1`, `2001:db8:0:1::1`, then `h2`. Every
address on the path except the two LAN gateways was either built by its owner or typed once on a
router link.
<!-- /only -->

Nobody configured a gateway on either host. In IPv4 that's the classic mistake; in IPv6 the
router's announcement makes it unnecessary. The flip side is that any device that sends RAs
becomes a gateway too, which is the Security lens below.

```quiz
question: "Before Task 2, h2's link was up and r2 had an address on the east LAN, yet h2 had no global address. Why?"
choices:
  - text: "FRR suppresses Router Advertisements by default, so h2's solicitations went unanswered"
    correct: true
    why: "In FRR, no ipv6 nd suppress-ra is the command that enables sending Router Advertisements on the interface."
  - text: "h2 needs a DHCPv6 server first"
    why: "SLAAC needs only an RA with the A flag; DHCPv6 isn't involved."
  - text: "h2's link-local address was a duplicate"
    why: "Its fe80:: address was fine; nothing announced a prefix."
```

```quiz
question: "Where does h2's default gateway come from after Task 2?"
choices:
  - text: "The source address of r2's RA, which is r2's link-local address"
    correct: true
    why: "A link-local address doesn't contain the global prefix, so the gateway stays the same when the network is renumbered."
  - text: "The first address of the advertised prefix, 2001:db8:2::1"
    why: "The RA's source, not the prefix, names the router. h2's route says via fe80::."
  - text: "DHCPv6"
    why: "DHCPv6 has no gateway option at all. The gateway always comes from RAs."
```

<details class="deeper"><summary>Going deeper: on-link, off-link, and choosing between routers</summary>

**On-link is a separate question from "has an address in the prefix".** In IPv4, a host with `192.168.1.10/24` assumes every address in `192.168.1.0/24` is on its link. IPv6 hosts don't assume that (RFC 5942). A prefix is on-link only if an RA says so, with the `L` flag in its Prefix Information option, or if it's configured. Otherwise the host sends even "neighboring" addresses to its router. So a prefix advertised with `A` set and `L` clear gives hosts addresses but sends their traffic through the router.

**Several routers on one LAN.** Each RA is a vote to be a default router, valid for its Router Lifetime. Hosts keep a default router list and pick among them, preferring routers whose neighbor entry is reachable. RFC 4191 adds a two-bit **Default Router Preference** (high, medium, low) so an operator can make one router the primary; a router can also say "I route, but not by default" with Router Lifetime `0`.

Losing a default router costs a host until NUD notices: with RFC 4861's default timers that's from about 8 s to about 53 s (a `REACHABLE` entry can have up to 45 s left, then come 5 s in `DELAY` and three probes 1 s apart), unless the routers share a virtual address with the Virtual Router Redundancy Protocol (VRRP) version 3, which works for IPv6 too.

**What an RA must not be trusted for.** A host accepts RAs from any link-local source with Hop Limit 255. That's enough to stop an attacker on another network, but not one on the same LAN, which is the Security lens below.

</details>

## Part 4 — Duplicate address detection, and when DHCPv6 wins

### The idea

If every host picks its own address, two could pick the same one. So before using a new address,
a host runs **DAD** (RFC 4862 §5.4):

1. The address starts in the `tentative` state: it can't send or receive normal traffic yet.
2. The host sends a Neighbor Solicitation for that address. Its source is the unspecified address `::`, its
   destination is the address's solicited-node multicast group, and it carries no Source Link-Layer Address
   option (RFC 4861 §4.3).
3. The host waits `RetransTimer`, by default 1 second.
4. If anyone answers with a Neighbor Advertisement, the address is taken, and the host marks it `dadfailed` and
   refuses to use it. The answer goes to `ff02::1`, because the asker had no unicast source to reply to.

That's the third step of the **A host configures itself** card in Part 3.

```mermaid
sequenceDiagram
  participant N as new address owner
  participant L as everyone else on the link
  Note over N: address is "tentative"
  N->>L: Neighbor Solicitation from ::<br/>"who has this address?"
  alt nobody answers in about 1 s
    Note over N: address becomes usable
  else someone answers
    Note over N: "dadfailed": never used
  end
```

### What if someone takes the router's address?

A colleague "helpfully" types `r2`'s address on `h2`. **Predict:** does `h2` steal `r2`'s
traffic?

```bash on:h2
ip addr add 2001:db8:2::1/64 dev eth1
sleep 2
ip -6 addr show dev eth1
ip addr del 2001:db8:2::1/64 dev eth1
```

The address shows up as `dadfailed tentative`. `h2`'s solicitation for `2001:db8:2::1` got an
answer from `r2`, so the kernel never used the address: no traffic was stolen, and the clash is in
plain sight in `ip addr`. The last line removes it again.

```show
title: DAD stops h2 using r2's address
text: Someone types 2001:db8:2::1, r2's address, on h2.
tables:
  "h2: eth1":
    columns: [address, state]
    rows: [["2001:db8:2::10/64", preferred]]
simulate:
  - caption: The new address starts tentative. h2 sends an NS for it with the unspecified source address and destination ff02::1:ff00:1.
    tables: {"h2: eth1": {set: [["2001:db8:2::1/64", tentative]]}}
    send: [{from: h2, to: r2, label: "DAD NS", color: "#1c7ed6", pdu: {proto: ICMPv6 Neighbor Solicitation, Source IP: "::", Destination IP: "ff02::1:ff00:1", Target: "2001:db8:2::1", Src link-layer: none}, tag: [Source IP, Target]}]
  - caption: r2 owns 2001:db8:2::1, so it answers. The asker has no address yet, so the NA goes to all nodes, ff02::1.
    send: [{from: r2, to: h2, label: NA, color: "#c92a2a", pdu: {proto: ICMPv6 Neighbor Advertisement, Destination IP: "ff02::1", Target: "2001:db8:2::1", Flags: "R O"}, tag: [Destination IP, Target]}]
  - caption: h2 marks the address dadfailed and never uses it. r2's traffic was never stolen.
    tables: {"h2: eth1": {set: [["2001:db8:2::1/64", "dadfailed tentative"]]}}
```

<!-- only: srl -->
```show
title: What h2 prints when DAD fails
text: Step through the clash above on h2, with a capture running on its eth1.
simplifies: The capture's two packets without their timestamps and IPv6 header details; ip prints only the addresses on eth1.
scene: {type: terminal, host: "h2", prompt: "#", from: "routing-ipv6-nd after Task 3, ip and tcpdump 4.99 on h2 (pyite/host)"}
simulate:
  - caption: "r2's address is added on h2. ip prints nothing: the address starts tentative while h2 checks it."
    run:
      cmd: ip -6 addr add 2001:db8:2::1/64 dev eth1
      out: ""
  - caption: "The capture shows the check. h2 asks from the unspecified address :: to the solicited-node group of the address. r2 owns it, so it answers, to every node (ff02::1), since the asker has no address yet."
    run:
      from: "routing-ipv6-nd after Task 3, tcpdump -ni eth1 -vv icmp6 on h2"
      cmd: tcpdump -ni eth1 -vv icmp6
      out: |
        :: > ff02::1:ff00:1: ICMP6, neighbor solicitation, length 32, who has 2001:db8:2::1
        2001:db8:2::1 > ff02::1: ICMP6, neighbor advertisement, tgt is 2001:db8:2::1,
          Flags [router, override]
      hl: {":: > ff02::1:ff00:1": info, "2001:db8:2::1 > ff02::1": bad}
  - caption: "Three seconds later the address is still there, marked dadfailed tentative. The kernel never uses it, so no traffic for r2 is stolen."
    run:
      cmd: ip -6 addr show dev eth1
      out: |
        inet6 2001:db8:2::1/64 scope global dadfailed tentative
        inet6 2001:db8:2::10/64 scope global dynamic mngtmpaddr proto kernel_ra
        inet6 fe80::a8c1:abff:fe33:3098/64 scope link proto kernel_ll
      hl: {"dadfailed tentative": bad, "2001:db8:2::10/64": ok}
```

<!-- /only -->
### SLAAC or DHCPv6?

SLAAC hands out addresses, but no record of who has which, and on its own it can't give a host
options such as which time server to use. DHCPv6 (RFC 8415) does keep a record. Two flags in every RA tell
hosts which to use:

| RA flags | The host… | Typical use |
|---|---|---|
| neither (what you just built) | uses SLAAC only | addresses don't need to be recorded |
| O ("other configuration") | uses SLAAC for its address, asks DHCPv6 for options | when you need options but not address records |
| M ("managed") | asks DHCPv6 for its address too | enterprises that must log which device had which address |

`rdisc6` showed both as `No`: `Stateful address conf.` is M, `Stateful other conf.` is O. Even
<!-- only: srl -->
with M set, the default gateway still comes only from RAs; DHCPv6 has no gateway option. Domain Name System (DNS)
servers can come either way: RAs can carry them too (RFC 8106).
<!-- /only -->
<!-- only: frr -->
with M set, the default gateway still comes only from RAs; DHCPv6 has no gateway option. DNS
servers can come either way: RAs can carry them too (RFC 8106), as `r1`'s did in Task 3.
<!-- /only -->

```quiz
question: "Why is a DAD Neighbor Solicitation sent with the unspecified source address ::?"
choices:
  - text: "The host may not use the tentative address yet, and if it's a duplicate, using it would confuse everyone's neighbor caches"
    correct: true
    why: "Until DAD passes, the address is tentative and can't be a source. That's also why the answer goes to ff02::1."
  - text: "To hide the host's identity"
    why: "The target field still names the address; privacy isn't the reason."
  - text: "Because :: means all routers"
    why: "All routers is ff02::2. :: means no address."
```

```quiz
question: "An enterprise must log which device had which IPv6 address. Which RA flags should its routers send?"
choices:
  - text: "M = 1, so hosts get their addresses from a DHCPv6 server that keeps records"
    correct: true
    why: "M (managed) moves address assignment to DHCPv6. The gateway still comes from RAs."
  - text: "O = 1 only"
    why: "O asks DHCPv6 for options only; addresses stay SLAAC and unrecorded."
  - text: "Neither flag; SLAAC already logs addresses"
    why: "SLAAC is stateless: nothing keeps a record of who has what."
```

<details class="deeper"><summary>Going deeper: DAD's timing, its blind spots, and what DHCPv6 sends</summary>

**Timing.** Before its first DAD probe a host waits a random 0–1 s, so hosts powered on together don't collide (RFC 4862 §5.4.2), and it sends `DupAddrDetectTransmits` probes, by default 1, one `RetransTimer` (1 s) apart. It also joins the address's solicited-node group first, so it hears a competing probe. If two hosts probe for the same tentative address at once, each hears the other's NS and both give up the address: DAD treats a simultaneous claim as a duplicate.

**Waiting is expensive.** A tentative address can't be used, so DAD delays every new address by a second or more. **Optimistic DAD** (RFC 4429) lets a host use the address straight away with care, and Linux supports it per interface (`optimistic_dad`). Linux also lets you turn DAD off (`accept_dad = 0`).

**What DAD can't see.** RFC 4862 §5.4 notes the method isn't completely reliable: duplicates can still exist, for example if the link was partitioned while DAD ran. Two hosts on two halves of a split LAN will both pass, and collide when the halves rejoin.

**DHCPv6 in four messages.** When the M flag sends a host to DHCPv6 (RFC 8415), it multicasts a **Solicit** from its link-local address to `ff02::1:2` on User Datagram Protocol (UDP) port 547; servers or relays reply with an **Advertise** to port 546; the client sends a **Request**, and the chosen server confirms with a **Reply**. Clients and servers identify each other by a **DHCP Unique Identifier** (RFC 8415 §11), not necessarily by MAC address.

</details>

## Security lens

- **Anyone can be a router.** A host on the LAN that sends RAs (by mistake, or an attacker) becomes
  a default gateway for every host that hears it, and can read or drop their traffic.
- **How you'd notice:** `rdisc6 eth1` on a host prints one block per router that answers; two
  answers on a LAN with one router is the alarm. `ip -6 route show default` shows the extra gateway.
- **ND can be spoofed like ARP:** a forged Neighbor Advertisement can claim another host's address.
<!-- only: srl -->
  Compare `show arpnd neighbors` with the MACs you expect.
<!-- /only -->
<!-- only: frr -->
  Compare `ip -6 neigh` with the MACs you expect.
<!-- /only -->
- **How you'd stop it:** RA Guard on the access switch (RFC 6105) drops RAs from host ports, and
  ND inspection binds addresses to ports, the IPv6 cousins of DHCP snooping and ARP inspection
  (`switching-l2-security-dhcp-snooping`, `switching-l2-security-arp-inspection`).

## Implementation notes

<!-- only: srl -->
- **Who advertises by default.** FRR sends no RAs on an interface until you enable them (no ipv6 nd suppress-ra); SR
  Linux sends them once the subinterface gets a `router-role` (the lab's Task 3). A Linux host acting as a router
  with `radvd` sends none until configured.
- **Where the neighbor table is.** SR Linux shows ARP and ND together in `show arpnd`; FRR has no
  ND table of its own, because the Linux kernel does ND, so use `ip -6 neigh` in `r2`'s shell.
- **Link-local recipe.** SR Linux and the Alpine hosts here both use modified EUI-64 for link-local
  addresses. Some systems use stable opaque identifiers instead (RFC 7217).
<!-- /only -->
<!-- only: frr -->
- **Who advertises by default.** FRR sends no RAs on an interface until you enable them (turn off `ipv6 nd suppress-ra`, see the FRR IPv6 documentation).
  Nokia SR Linux originates RAs once a subinterface is configured with a `router-role`,
  and a Linux host acting as a router with `radvd` sends none until configured.

- **RA timers.** `show interface eth2` on `r2` says `ND router advertisements are sent every 600
  seconds` and the lifetime `tracks ra-interval` (3 × 600 = the 1800 s `rdisc6` showed). RFC 4861
  §6.2.1 sets the same defaults: MaxRtrAdvInterval 600 s, AdvDefaultLifetime 3 × that. Hosts don't
  wait 600 s because they send a Router Solicitation when their link comes up.

- **Where the neighbor table is.** FRR has no ND table of its own, because the Linux kernel does
  ND, so use `ip -6 neigh` in the router's shell. Vendors with their own data plane keep it in
  their own tables, and show it with their own command (Cisco's `show ipv6 neighbors` displays the ND cache).

- **Link-local recipe.** FRR's interfaces and the Alpine hosts here both use modified EUI-64 for
  link-local addresses (the kernel's default). Some systems use stable opaque identifiers instead
  (RFC 7217).
<!-- /only -->

## Summary

- Every IPv6 interface makes its own link-local address before any configuration. It works on that one link only, so a zone identifier says which interface to use.
- Neighbor Discovery does the work of ARP, router discovery and redirects with ICMPv6 messages. Its packets must arrive with Hop Limit 255, which proves that the sender is on the same link.
- A Neighbor Solicitation goes to the target's solicited-node multicast group instead of a broadcast, so it reaches only the few nodes whose addresses end the same way.
- Neighbor Unreachability Detection keeps checking an entry: a stale entry that is used again is checked, and it is dropped if the neighbor doesn't answer.
- You turned on Router Advertisements on both routers, and each host built a global address from the announced prefix and took the router's link-local address as its gateway.
<!-- only: frr -->
- A Router Advertisement can also carry a DNS server, so a host can get its address, gateway and resolver from one message.
<!-- /only -->
- Duplicate Address Detection asks for an address before using it. You saw a host refuse the router's address because the router answered.
- SLAAC keeps no record of who has which address. The M flag sends hosts to DHCPv6 for their addresses, and the default gateway still comes only from Router Advertisements.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Scope | how far an address reaches: one link, or anywhere routes go | Addresses: several per interface |
| Link-local address | an address in fe80::/10 that every IPv6 interface makes itself; routers never forward it | Addresses: several per interface |
| Zone identifier | the interface name written after a percent sign, which says which link to send on | Addresses: several per interface |
| Interface Identifier (IID) | the lower 64 bits of an address, which name the interface | Addresses: several per interface |
| Solicited-node multicast | the group an interface joins for each address, built from the address's last 24 bits | Addresses: several per interface |
| Neighbor Solicitation and Advertisement | the question "who has this address?" and the answer that carries the MAC address | Neighbor Discovery: one protocol, four messages |
| Router Solicitation and Advertisement | a host's request for routers, and a router's announcement of itself and the prefix | Neighbor Discovery: one protocol, four messages |
| Neighbor Unreachability Detection (NUD) | the checks that keep confirming whether a neighbor can still be reached | Keeping neighbors fresh: NUD |
| Stateless Address Autoconfiguration (SLAAC) | a host building its own global address from an advertised prefix | Part 3 — Routers announce themselves: SLAAC |
| Duplicate Address Detection (DAD) | asking for an address before using it, to check that nobody else has it | Part 4 — Duplicate address detection, and when DHCPv6 wins |
<!-- only: frr -->
| Recursive DNS Server (RDNSS) option | the part of a Router Advertisement that carries a DNS server's address | Part 3 — Routers announce themselves: SLAAC |
<!-- /only -->
| Neighbor Cache Exhaustion | filling a router's neighbor cache with entries for addresses that nobody uses | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check routing-ipv6-nd
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check routing-ipv6-nd-frr
```
<!-- /only -->

## Further consideration

1. A /64 is the prefix length SLAAC expects. Why did the designers fix the interface
   identifier at 64 bits, and what does that cost on point-to-point links (hence the /127 here)?
2. Your security team requires a record of which device used which IPv6 address last Tuesday.
   SLAAC with random identifiers gives you none. Compare DHCPv6 with M set against logging the
   routers' neighbor tables.
3. A data-center LAN has 2,000 hosts and the router's neighbor table can hold 1,000 entries. What
   happens when someone scans the /64, and why is IPv6 worse here than IPv4's /24?

## Reference

- [RFC 4291 §2.5.6 and Appendix A](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.5.6): link-local addresses and modified EUI-64 (Part 1)
- [RFC 5952](https://www.rfc-editor.org/rfc/rfc5952.html): canonical IPv6 address text representation and `::` compression (Concepts, Part 1)
- [RFC 4007](https://www.rfc-editor.org/rfc/rfc4007.html): IPv6 scoped address architecture and `%zone` identifiers (Concepts, Part 1)
- [RFC 2464 §7](https://www.rfc-editor.org/rfc/rfc2464.html#section-7): mapping IPv6 multicast addresses to Ethernet `33:33:xx:xx:xx:xx` (Concepts, Part 2)
- [RFC 4291 §2.7.1](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.7.1): ff02::1, ff02::2 and the solicited-node multicast address (Parts 1–2)
- [RFC 4861 §4 and §7](https://www.rfc-editor.org/rfc/rfc4861.html#section-4): Router and Neighbor Solicitation and Advertisement, address resolution, Neighbor Unreachability Detection (Parts 2–3)
- [RFC 4862 §5.4–5.5](https://www.rfc-editor.org/rfc/rfc4862.html#section-5.4): duplicate address detection and building an address from an RA prefix (Parts 3–4)
- [RFC 6164](https://www.rfc-editor.org/rfc/rfc6164.html): /127 prefixes on router-to-router links (Task 1)
- [RFC 8415](https://www.rfc-editor.org/rfc/rfc8415.html): DHCPv6, its Solicit/Advertise/Request/Reply exchange, ports 546/547, `ff02::1:2` and the DHCP Unique Identifier (DUID) (Part 4 and its fold)
- [RFC 4861 §4.2](https://www.rfc-editor.org/rfc/rfc4861.html#section-4.2): the RA layout and the M and O flags (Concepts, Part 4)
- [RFC 8106](https://www.rfc-editor.org/rfc/rfc8106.html): DNS servers in RAs (Part 4)
- [RFC 8981](https://www.rfc-editor.org/rfc/rfc8981.html) and [RFC 7217](https://www.rfc-editor.org/rfc/rfc7217.html): random and stable opaque interface identifiers (Concepts, Part 1 and its fold, Implementation notes)
- [RFC 6105](https://www.rfc-editor.org/rfc/rfc6105.html): RA Guard (Security lens)
<!-- only: srl -->
- [FRR: IPv6 support, Router Advertisement](https://docs.frrouting.org/en/latest/ipv6.html): `ipv6 nd prefix`, `ipv6 nd suppress-ra` (Task 2)
- [SR Linux 25.10: interfaces, IPv6 router advertisement](https://documentation.nokia.com/srlinux/25-10/books/interfaces/subinterfaces.html): `router-advertisement router-role` (Task 3); [IPv4 ARP and IPv6 ND](https://documentation.nokia.com/srlinux/25-10/books/interfaces/ipv4-arp-ipv6-nd.html): reachable time default 30 s, stale time default 14400 s, five neighbor states (Part 2)
<!-- /only -->
<!-- only: frr -->
- [Cisco IOS IPv6 Command Reference, show ipv6 neighbors](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipv6/command/ipv6-cr-book/ipv6-s4.html): displays the ND cache (Implementation notes)
- [FRR: IPv6 support, Router Advertisement](https://docs.frrouting.org/en/latest/ipv6.html): `ipv6 nd prefix`, `ipv6 nd suppress-ra`, `ipv6 nd rdnss` (Tasks 2–3)
- [RFC 4861 §6.2.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-6.2.1): RA interval and router lifetime defaults (Implementation notes)
<!-- /only -->
- [RFC 4861 §4.3–§4.4, §4.6.1, §7.1.1, §7.2.2, §7.2.5, §10](https://www.rfc-editor.org/rfc/rfc4861.html#section-7.2.2): NS/NA layout and link-layer address options, Hop Limit 255 check, queueing and Address Unreachable after failed resolution, R and O flag handling, default timers (Concepts NS fold; Part 2 and Part 3 folds)
- [RFC 4443 §2.3](https://www.rfc-editor.org/rfc/rfc4443.html#section-2.3): the ICMPv6 checksum and its pseudo-header (Concepts NS fold)
- [RFC 4862 §5.3–§5.4](https://www.rfc-editor.org/rfc/rfc4862.html#section-5.3): link-local creation, DAD timing (random 0–1 s delay, one probe, 1 s apart) and simultaneous probes (Concepts; Part 1 and Part 4 folds)
<!-- only: srl -->
- [Linux kernel: ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `addr_gen_mode` 0–3, `accept_dad`, `optimistic_dad`, neighbor `unres_qlen_bytes` and the `net.ipv6.neigh` timers (Part 2; Part 1, Part 2 and Part 4 folds)
<!-- /only -->
<!-- only: frr -->
- [Linux kernel: ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `addr_gen_mode` 0–3, `accept_dad`, `optimistic_dad`, neighbor `unres_qlen_bytes` (Part 1, Part 2 and Part 4 folds)
<!-- /only -->
- [RFC 4429](https://www.rfc-editor.org/rfc/rfc4429.html): Optimistic DAD (Part 4 fold)
- [RFC 5942](https://www.rfc-editor.org/rfc/rfc5942.html) and [RFC 4191](https://www.rfc-editor.org/rfc/rfc4191.html): the IPv6 on-link model; Default Router Preference (Part 3 fold)
- T. Narten, E. Nordmark and W. Simpson, [RFC 1970](https://www.rfc-editor.org/rfc/rfc1970.html), August 1996: the first Neighbor Discovery specification and its authors (Introduction)
- [RFC 4861 §3.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-3.1), September 2007: Neighbor Discovery's improvements over the IPv4 protocols it replaces, including fewer address-resolution interrupts from the solicited-node group (Concepts: why one protocol instead of three; Part 2; Introduction)
- [RFC 4861 §6.2.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-6.2.1): MaxRtrAdvInterval default of 600 seconds (Concepts, Part 3)
- [RFC 4291 §2.5.1](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.5.1): 64-bit interface identifiers (Concepts)
- [RFC 6164 §5.2](https://www.rfc-editor.org/rfc/rfc6164.html#section-5.2): Neighbor Cache Exhaustion on router links (Concepts)
- [RFC 1122 §2.3.2.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-2.3.2.1): ARP cache timeout and unicast polling (Concepts, Part 2)
- [RFC 4862 §5.4](https://www.rfc-editor.org/rfc/rfc4862.html#section-5.4): DAD is not completely reliable, for example if the link was partitioned (Part 4 fold)
