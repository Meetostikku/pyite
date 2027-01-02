# IPv6 at the edge

## Introduction

**What it is.** Running IPv6 at the Internet edge means doing everything the earlier labs did for
IPv4, with a second address family: carrying IPv6 routes in the Border Gateway Protocol (BGP),
keeping addresses that should never be routed out of your table, announcing a block the rest of the
Internet will accept, and staying reachable when an upstream fails.

**The problem it solves.** The ideas carry over, but the numbers and habits don't. An IPv6 block
that works on your own network can be invisible everywhere else, and without the address
translation many IPv4 sites lean on, a multihomed site has to get its announcements right on both
upstreams.

**Where it came from.** `inet-primer` gave the module's story, and its section on the IPv6 edge
introduced these limits. BGP version 4 was built only for IPv4. Tony Bates, Ravi Chandra, Dave Katz
and Yakov Rekhter first published the multiprotocol extensions that let it carry IPv6 in February
1998 (Request for Comments (RFC) 2283).

**Where this lab fits.** This lab comes near the end of the Internet edge module, after
`inet-ddos-rtbh`. You bring IPv6 up with two upstreams, filter IPv6 bogons, announce a `/48`, and
make it survive losing a provider. `inet-aspa` comes next.

## Before you start

- `inet-multihoming-te`: why a network buys from two upstreams, and how traffic moves to the second when the first fails.
- `routing-ipv6-nd`: how to read an IPv6 address and prefix, what a link-local address is, and how Neighbor Discovery finds a neighbor.
- `bgp-ipv6-mpbgp`: address families in the Border Gateway Protocol (BGP), if you haven't met them yet. This lab explains them again briefly.
- General routing: longest-prefix match, static routes, and what a prefix-list and a route-map do.

## Scenario

You run `edge`, the border router of Autonomous System (AS) 65001. You already buy Internet access
from two upstreams, `up1` (AS 65002) and `up2` (AS 65003), and your IPv4 prefix `203.0.113.0/24`
reaches the world through both. Last year your Regional Internet Registry (RIR) gave you an IPv6
block as well: `2001:db8:a::/48`. Your team put the first `/64` of it on the office Local Area
Network (LAN) and turned on IPv6 with `up2`.

It doesn't work. Nobody on the Internet can reach `client` over IPv6, `edge`'s IPv6 table is full
of addresses that shouldn't exist, and `up1` doesn't carry your IPv6 at all. Your job: bring IPv6
up with both upstreams, keep the junk out, announce your block so the world accepts it, and make
sure it survives losing an upstream.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | your border router (FRR) | 65001 | lo `10.255.0.1`, `2001:db8:ffff::1`; eth1 `10.0.1.0/31`, `2001:db8:0:1::/127` → up1; eth2 `10.0.2.0/31`, `2001:db8:0:2::/127` → up2; eth3 `203.0.113.1/24`, `2001:db8:a:1::1/64` → client |
| `up1` | upstream (FRR) | 65002 | eth1 `10.0.1.1/31`, `2001:db8:0:1::1/127`; eth2 `10.0.3.0/31`, `2001:db8:0:3::/127` → inet |
| `up2` | upstream (FRR) | 65003 | eth1 `10.0.2.1/31`, `2001:db8:0:2::1/127`; eth2 `10.0.4.0/31`, `2001:db8:0:4::/127` → inet |
| `inet` | the rest of the Internet (FRR) | 65010 | eth1 `2001:db8:0:3::1/127`, eth2 `2001:db8:0:4::1/127`, eth3 `198.51.100.1/24`, `2001:db8:f:1::1/64`; originates `2001:db8:f::/48` and some junk |
| `client` | a host on your LAN | | `203.0.113.10`, `2001:db8:a:1::10` |
| `far` | a server out on the Internet | | `198.51.100.10`, `2001:db8:f:1::10` |

**About these addresses.** `2001:db8::/32` is reserved for documentation by Request for Comments (RFC) 3849: no real network
uses it, and on the real Internet it is itself a bogon (a prefix that should never appear there) that you would filter. This lab uses it in place of
real global addresses, so read every `2001:db8:…` prefix here as "a real, allocated global prefix".

## Concepts for this lab

For the multihoming background that both IPv4 and IPv6 share, read
`inet-reading-multihoming-and-peering`. Everything specific to running IPv6 at the Internet edge is
taught here.

### Carrying IPv6 in BGP

The original BGP version 4 was built only for IPv4. Its `NEXT_HOP`
attribute is 4 bytes wide. Its Network Layer Reachability Information (NLRI) field, the list of
prefixes, assumes 32-bit addresses. **Multiprotocol BGP (MP-BGP)** (RFC
4760) lets the same protocol carry any address family, without redesigning the session. It adds
three things. Part 1 shows each of them on the lab.

1. **A capability in the `OPEN` message** (Capability Code `1`, RFC 4760 §8). Each side lists the
   families it wants. A family is named by two numbers: an **Address Family Identifier (AFI)** and
   a **Subsequent Address Family Identifier (SAFI)**. `AFI 1 / SAFI 1` is IPv4 unicast;
   `AFI 2 / SAFI 1` is IPv6 unicast. A family is exchanged only if both peers list it.
2. **Two new path attributes in the `UPDATE` message.** `MP_REACH_NLRI` (attribute `14`, §3)
   carries IPv6 announcements, together with the IPv6 next hop. `MP_UNREACH_NLRI` (attribute `15`,
   §4) carries withdrawals. Both are optional and non-transitive.
3. **Two IPv6 next hops** (RFC 2545 §3). On a shared link, an external BGP (eBGP) speaker commonly
   sends a 32-byte next hop. It holds both its **global** IPv6 address and its **link-local**
   (`fe80::`) address. Forwarding to the link-local address lets a router find the neighbor
   directly with Neighbor Discovery (ND).

Why extend the old protocol instead of writing a new one? Because so little of it was tied to IPv4.
The specification counts three IPv4-only items in all of BGP: the next hop, the prefixes, and
the AGGREGATOR attribute. Only the first two needed a new home
([RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1)). The rest could stay as it
was.

The details follow from wanting old and new routers to work side by side. Announcements and
withdrawals are separate attributes because a withdrawal has no use for a next hop. Both are
**optional and non-transitive**, so a router that doesn't know them ignores them and doesn't pass
them on. A trace of IPv4 remains: the 32-bit BGP identifier. That's why the output in Part 3 shows
an IPv6 route coming from a router called 10.255.0.1.

One Transmission Control Protocol (TCP) session *can* carry both families. Even so, edge operators
commonly run **separate IPv4 and IPv6 sessions**. That way, in this lesson's reasoning, each
protocol's routes share fate with its own forwarding: if IPv6 forwarding breaks, the IPv6 BGP session drops too. On FRR,
`no bgp default ipv4-unicast` stops IPv4 unicast from switching on by itself for an IPv6
neighbor.

The IPv6 specification for BGP makes the same point: a TCP connection over IPv6 gives explicit
confirmation that the two peers can reach each other over IPv6
([RFC 2545 §4](https://www.rfc-editor.org/rfc/rfc2545.html#section-4)). The cost is a second session
to configure, secure and monitor for every neighbor.

```figure
type: header
title: MP_REACH_NLRI attribute value for IPv6 unicast
note: "Layout from RFC 4760 §3. Two next hops per RFC 2545 §3."
fields:
  - {name: Address Family Identifier, short: AFI, bits: 16, value: 2, about: "2 means IPv6"}
  - {name: Subsequent AFI, short: SAFI, bits: 8, value: 1, about: "1 means unicast"}
  - {name: Length of Next Hop, short: NH Len, bits: 8, value: 32, highlight: true, about: "32 bytes: a global and a link-local address"}
  - {name: Global Next Hop, bits: 128, about: "The neighbor's global IPv6 address"}
  - {name: Link-Local Next Hop, bits: 128, highlight: true, about: "The neighbor's fe80:: address on the shared link"}
  - {name: Reserved, bits: 8, value: 0, about: "Sent as zero"}
  - {name: Network Layer Reachability Information, short: NLRI, bits: var, about: "The IPv6 prefixes being announced"}
```

<details class="deeper"><summary>Going deeper: where the link-local next hop comes from, and where it disappears</summary>

The sender decides whether to add a link-local address, and RFC 2545 §3 gives the rule: include it
only when the sender shares a subnet with the next hop *and* with the peer it is advertising to. On
the `edge`–`up1` link both are true, so `up1` sends 32 bytes: `2001:db8:0:1::1` plus its `fe80::`
address on eth1.

Two next hops look like one too many, but each has its own reason
([RFC 2545 §2](https://www.rfc-editor.org/rfc/rfc2545.html#section-2)). IPv6 routers must use
link-local addresses in the redirect messages they send to hosts, so a router needs to know its
neighbor's link-local address. BGP's own rules for next hops don't suit an address that means
nothing beyond one link. Sending both serves both needs.

The receiver then chooses which one to install. FRR uses the link-local one when it's present,
which is why `show bgp ipv6 unicast` lists `fe80::` next hops. Linux installs that next hop together
with the egress interface, because a link-local address means nothing without one
(`via fe80::… dev eth1`).

The link-local address never leaves its link. When `up1` passes your `/48` to `inet` on another
link, it sends a next hop from that link. Inside an AS, iBGP peers usually see a global address
(often the router's loopback with `next-hop-self`), so the global next hop must be reachable through
the Interior Gateway Protocol (IGP), exactly as with IPv4.

Two FRR features change this behavior. By default FRR installs the link-local next hop when it
receives both; `set ipv6 next-hop prefer-global` in an inbound route-map makes it install the global
one (FRR 10.4, this lab's version; FRR's development documentation also lists an address-family
command, `nexthop prefer-global`, which 10.4 doesn't have). And `neighbor eth1 interface` builds an
"unnumbered" session named by the interface: in FRR 10.4's source, bgpd first tries an IPv4 address
derived from a `/30` or `/31` on it, and otherwise uses the peer's IPv6 link-local address (`v6only`
skips the IPv4 attempt).
</details>

### Which IPv6 prefixes belong on the Internet

IPv4's list of bogons (prefixes that should never appear on the Internet) is long and patchy.
IPv6 is simpler. The whole public IPv6 Internet lives inside one block: **global unicast,
`2000::/3`** (RFC 4291 §2.4, and the Internet Assigned Numbers Authority (IANA) registry). That is
every address whose first three bits are `001`, from `2000::` up to `3fff:…`.

That boundary is a policy, not part of the protocol. RFC 4291 §2.4 calls nearly everything global
unicast. IANA's registry notes that its assignments are "currently limited" to this one block. So
the filter is right today, and it's a decision someone should look at again if IANA ever opens
another block.

Everything outside `2000::/3` is a bogon on the Internet. That includes:

- unspecified (`::/128`) and loopback (`::1/128`);
- link-local (`fe80::/10`);
- **Unique Local Addresses (ULAs)** (`fc00::/7`; `fd00::/8` is the locally assigned half, RFC
  4193);
- multicast (`ff00::/8`).

A few blocks *inside* `2000::/3` must be dropped too:

- `3ffe::/16`, the retired 6bone, an early IPv6 test network (RFC 3701);
- `2002::/16`, 6to4, a way to tunnel IPv6 over IPv4 (RFC 3056). RFC 7526 deprecated its anycast relays; this lab filters the
  whole block too;
- in production, also the documentation blocks `2001:db8::/32` (RFC 3849) and `3fff::/20`
  (RFC 9637).

Two kinds of block on these lists exist for a reason that also explains the filter:

- **ULAs** were given one well-known prefix on purpose, so that borders could filter them easily.
  They're meant to work inside a site, and a leaked one conflicts with nobody else's addresses
  ([RFC 4193 §1](https://www.rfc-editor.org/rfc/rfc4193.html#section-1)).
- **Documentation prefixes** exist because people paste examples into real routers. With IPv4,
  addresses from manuals ended up in production and caused conflicts
  ([RFC 3849 §1](https://www.rfc-editor.org/rfc/rfc3849.html#section-1)).

```mermaid
flowchart TD
  A["Inbound IPv6 prefix"] --> B{"3ffe::/16 or 2002::/16?"}
  B -->|Yes| C["Deny (retired/deprecated)"]
  B -->|No| D{"Inside 2000::/3 and /16 to /48?"}
  D -->|Yes| E["Permit into Adj-RIB-In"]
  D -->|No| F["Implicit deny (bogon or too long)"]
```

In the diagram, Adj-RIB-In is BGP's table of the routes received from a neighbor.

Length matters as well. Every LAN uses a `/64`, because IPv6 interface identifiers are 64 bits long and
Stateless Address Autoconfiguration (SLAAC) builds addresses from them (RFC 4291 §2.5.1). Sites
receive a `/48` (or a `/56`, RFC 6177). Separately, operators generally neither announce nor accept
IPv6 prefixes longer than **`/48`** (RFC 7454 §6.1.3); this lab also sets a lower bound of `/16`.
Dropping a `/64` normally cuts no real site off, because its owner also announces the covering
`/48`.

The two sizes come from different places:

- **The /64** wasn't in the first design, which was expected to split at /80. It moved for two
  reasons: a proposal that needed a fixed line between the site part and the local part, and an
  expected switch to 64-bit hardware addresses. What it buys is simplicity. Every LAN is the same
  size, and nobody calculates subnets
  ([RFC 7421 §1, §2](https://www.rfc-editor.org/rfc/rfc7421.html#section-1)).
- **The /48** was the advice of the Internet Engineering Task Force (IETF) in 2001. The aim was a site that never has to beg for addresses
  and can change providers without redrawing its subnets. The 2011 update
  dropped the single default size but kept the principle that every site gets room for several LANs
  ([RFC 6177 §2](https://www.rfc-editor.org/rfc/rfc6177.html#section-2)).

The /48 limit in filters is a habit, not a law of the protocol. RFC 7454 only reports what operators
generally accept, and adds that the values may change.

<details class="deeper"><summary>Going deeper: the argument over the /48</summary>

**The argument over the /48.** Critics called the 2001 advice wasteful, since a home got the same 65,536 LANs as a large
company ([RFC 6177 §2](https://www.rfc-editor.org/rfc/rfc6177.html#section-2)).

</details>

A prefix-list checks its lines in sequence order. `ge` and `le` set the range of prefix lengths a
line matches. A prefix that matches no line is denied at the end. Part 2 builds this filter.

<details class="deeper"><summary>Going deeper: the 6bone</summary>

**The 6bone.** It was an IPv6 test network set up in March 1996. Its addresses were always a loan, and the plan to close it set June 6, 2006 as the end date. It also says operators may filter the block so nobody misuses it ([RFC 3701 §1, §2](https://www.rfc-editor.org/rfc/rfc3701.html#section-1)).

</details>

<details class="deeper"><summary>Going deeper: a production IPv6 bogon policy</summary>

The lab's three-line filter is the core of what operators run. Real policies add the special blocks
inside `2000::/3`, mostly taken from the IANA IPv6 Special-Purpose Address Registry (RFC 6890):

| Prefix | What it is | Source |
|---|---|---|
| `2001::/23` | IETF protocol assignments (careful: `2001::/32`, Teredo, sits inside it) | RFC 2928 |
| `2001:2::/48` | benchmarking | RFC 5180 |
| `2001:10::/28` | deprecated ORCHID (Overlay Routable Cryptographic Hash Identifiers) | RFC 4843 |
| `2001:db8::/32` | documentation | RFC 3849 |
| `3fff::/20` | documentation | RFC 9637 |
| `2002::/16` | 6to4 (the prefix itself isn't deprecated; RFC 7526 deprecated only the anycast relays) | RFC 3056 |
| `3ffe::/16` | the old 6bone | RFC 3701 |

The `2000::/3` permit already removes everything outside global unicast: `::/8` (including the
IPv4-mapped `::ffff:0:0/96`), `100::/64` (the discard prefix of RFC 6666), `fc00::/7`, `fe80::/10`,
the deprecated site-local `fec0::/10` and multicast `ff00::/8`.

Two further layers catch what a static list can't:

- **Unallocated space.** Team Cymru publishes bogon lists for IPv4 and IPv6: space IANA hasn't
  allocated to a registry, and "fullbogons", which add space registries hold but haven't assigned to
  anyone. They are available as plain-text files and as a BGP feed that updates automatically.
- **Allocated but not yours.** A valid, allocated `/32` announced by the wrong AS passes every bogon
  filter. Route origin validation with the Resource Public Key Infrastructure (RPKI) (see
  `inet-rpki-rov`) and registry-based filters for customers catch that.

Note what RFC 7454 itself recommends: discard the prefixes whose "Global" column in the IANA
special-purpose registry is False (§6.1.1.2), consider accepting only prefixes derived from IANA's
allocations (§6.1.2.1), and treat IPv6 prefixes longer than `/48` as "generally neither announced
nor accepted" (§6.1.3). The lab's `2000::/3` permit and `ge 16` lower bound are this lab's choices,
not RFC values.

A tighter filter isn't always a better one. In the IPv4 years many operators blocked space that
hadn't been handed out yet and then never updated the list. When those addresses were finally
assigned, the stale filters caused trouble for them, and the registries had to work to get them
removed. RFC 7454 therefore says that if you can't keep such a list current, you shouldn't have one
([§6.1.2](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2)). A short, coarse list like the
lab's stays correct much longer.
</details>

<details class="deeper"><summary>Going deeper: filtering packets is another matter</summary>

The filter in this lab drops *routes*. Many edges also filter *packets*, and there an IPv4 habit
does harm: blocking the Internet Control Message Protocol (ICMP). RFC 4890 warns that the IPv6
version, ICMPv6, can't be treated as an extra that is safe to drop
([§1](https://www.rfc-editor.org/rfc/rfc4890.html#section-1)).

The clearest example is packet size. An IPv4 router may cut a packet that's too large for the next
link into fragments. IPv6 routers don't. Only the sender may fragment
([RFC 8200 §4.5](https://www.rfc-editor.org/rfc/rfc8200.html#section-4.5)), so the router drops the
packet and returns an ICMPv6 Packet Too Big message. Block that message and the TCP handshake, made
of small packets, succeeds. Then the connection hangs as soon as real data flows
([RFC 8201 §1](https://www.rfc-editor.org/rfc/rfc8201.html#section-1)).

A packet filter at the edge should therefore let these through
([RFC 4890 §4.3.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.3.1)):

- Destination Unreachable, so a sender learns that it should give up;
- Packet Too Big, for the reason above;
- Time Exceeded, code 0, which a loop produces and traceroute depends on;
- Parameter Problem, codes 1 and 2;
- Echo Request and Echo Reply, which the pings in this lab use.

This lab has no packet filter, so you won't see this failure here.
</details>

### Announcing your block

By default FRR turns on `bgp network import-check`. With it, a statement like
`network 2001:db8:a::/48` is announced only if a route for exactly that `/48` exists in the Routing
Information Base (RIB). The usual answer is a static `ipv6 route 2001:db8:a::/48 blackhole`, called
a **pull-up route**. It does two jobs:

- it satisfies import-check, so the `/48` is announced;
- it stops forwarding loops. Packets for unused `/64`s inside your `/48` (such as
  `2001:db8:a:99::1`) are dropped. Without it they could bounce back to an upstream until the IPv6
  Hop Limit runs out.

The second job is a rule, not a nicety. The plan that gave the Internet address aggregation says a
router that announces an aggregate must discard packets that match only the aggregate, precisely to
prevent such loops ([RFC 4632 §5.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-5.1)).

Part 3 shows how this route lives alongside your real LANs.

<details class="deeper"><summary>Going deeper: the loop the pull-up route prevents</summary>

Without the blackhole `/48`, a packet for an unused subnet can travel in a circle. Most border
routers carry a default route (this lab's `edge` doesn't, so here it would simply drop the packet).
Take a probe for `2001:db8:a:77::1` arriving at `up1` in a network where `edge` has a default
route towards `up1`:

1. `up1` matches your `/48` (learned from `edge`) and sends the packet out of its eth1 interface.
2. `edge` has no `/64` for `2001:db8:a:77::/64` and no `/48`, so the longest match is its default
   route, and the packet leaves through eth1 again, back to `up1`.
3. `up1` matches the `/48` again, and so on. Each pass costs one from the IPv6 Hop Limit field, and
   the packet keeps crossing the link until the Hop Limit reaches zero and a router sends an Internet
   Control Message Protocol for IPv6 (ICMPv6) Time Exceeded.

One packet becomes many on your upstream link, and an attacker sending a flood to random addresses
in your `/48` gets the same multiplication. That's why an aggregate you announce is normally paired
with a discard route for the whole block.

The blackhole also helps the LAN side. A `/64` holds 2^64 addresses; scanning it makes the router
try Neighbor Discovery for each unknown one, filling its neighbor cache with incomplete entries
(one of the Neighbor Discovery problems RFC 6583 describes). The `/48` blackhole doesn't protect live `/64`s,
which still win by longest match, but it stops scans of the unused parts of your block at the border.
</details>

### Multihoming without address translation

IPv6 has no standard Network Address Translation (NAT). So a multihomed IPv6 site can't hide
behind a provider's addresses and switch to the other provider's when a link fails. Instead, sites
get **Provider-Independent (PI)** space: a `/48` assigned directly by their RIR. They announce it
to both upstreams. The other kind, **Provider-Aggregatable (PA)** space, belongs to one upstream.
A third design gives every host one PA address from each provider; RFC 7157 describes it. Part 4
compares the three.

None of the three is as easy as NAT was, but NAT had its own price. It made multihoming cheap for
the rest of the world, because the site puts no route of its own into the global table, but servers
behind the NAT can't be reached directly. PI space keeps connections alive through a provider
failure, at the price of one more route in every router that holds the full table. Concern about
that growth is one main reason registries hesitate to give PI space to everyone
([RFC 5902 §2.1, §2.2](https://www.rfc-editor.org/rfc/rfc5902.html#section-2.1)).

### Reading the `show` output in this lab

- `show bgp ipv6 unicast summary` shows whether each IPv6 neighbor is up. A number under
  `State/PfxRcd` means `Established`. `PfxRcd` and `PfxSnt` count the prefixes received and sent.
- `show bgp ipv6 unicast` lists the IPv6 BGP table. FRR prints the `fe80::` link-local next hop
  here. `show bgp ipv6 unicast <prefix>` also shows the global next hop, with `(used)` on the one
  FRR forwards to.
- `(inaccessible, import-check enabled)` in `show bgp ipv6 unicast <prefix>` means no route for
  exactly that prefix is in the local RIB, so the `network` statement has nothing to back it.

## Part 1 — One protocol, two address families

### The idea

BGP was built for IPv4: an UPDATE message lists IPv4 prefixes and one
IPv4 next hop, with no room for anything else. Rather than write a new protocol for IPv6,
MP-BGP (RFC 4760) taught the old one to carry any kind of address.

It works like a parcel service adding a new kind of label. The van, the drivers and the routes stay
the same; each parcel just says what kind of address is written on it. In BGP the label is a pair of
numbers:

| Address family | AFI | SAFI |
|---|---|---|
| IPv4 unicast | 1 | 1 |
| IPv6 unicast | 2 | 1 |

The AFI says which protocol's addresses these are. The SAFI says what they're for (1 means plain
unicast forwarding).

### How it works

1. **The `OPEN` message agrees on families.** Each side lists, as a capability, every AFI/SAFI it wants to
   use (RFC 4760 §8). A family is only exchanged if both sides list it.
2. **The UPDATE carries IPv6 in a new attribute.** `MP_REACH_NLRI` holds the AFI/SAFI, the next
   hop and the prefixes; `MP_UNREACH_NLRI` withdraws them (RFC 4760 §3–4).
3. **The next hop is IPv6, often twice.** On a shared link the sender gives both its global address
   and its link-local `fe80::` address (RFC 2545 §3). The receiver can then forward over the link
   without depending on the global one.

So one TCP session *could* carry both families. Most operators still run **one session per
family**: IPv4 routes over an IPv4 session, IPv6 routes over an IPv6 session. Each session then
tests its own path: if IPv6 breaks on the link, the IPv6 session drops and its routes go with it.
And every next hop is naturally of the same family. FRR's `no bgp default ipv4-unicast` (already on
`edge`) makes this explicit: no family is turned on for a neighbor until you `activate` it.

```mermaid
flowchart TD
  E[edge] -->|"TCP over IPv4: IPv4 unicast"| U1[up1]
  E -->|"TCP over IPv6: IPv6 unicast"| U1
```

### See it happen

```on:edge
show bgp summary
```

```vendors
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

`edge` has two IPv4 sessions but only one IPv6 session, to `up2`. `up1` already has a neighbor
configured for you (`2001:db8:0:1::`), so only your side is missing.

**Predict:** once you add the neighbor, which capabilities will the two `OPEN` messages list, and
which family will the new session carry?

```show
title: OPEN on the new IPv6 session
text: Step through the new session, or start the card and do Task 1 (BGP preset on edge–up1) to see the real messages.
live:
  link: edge:eth1
  filter: tcp port 179
  match: OPEN|UPDATE
simulate:
  - caption: edge opens the session to up1's IPv6 address 2001:db8:0:1::1. Its OPEN lists the Multiprotocol capability for AFI 2, SAFI 1, IPv6 unicast, and nothing for IPv4.
    send:
      - {from: edge, to: up1, label: "OPEN · MP IPv6 unicast", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65001, BGP ID: 10.255.0.1, Capability: "MP: AFI 2 / SAFI 1"}, tag: [Capability]}
  - caption: up1 answers with its own OPEN offering the same family. Both sides offered IPv6 unicast, so that is the one family the session carries.
    send:
      - {from: up1, to: edge, label: "OPEN · MP IPv6 unicast", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65002, BGP ID: 10.255.0.2, Capability: "MP: AFI 2 / SAFI 1"}, tag: [Capability]}
    ports: {edge:eth1: {text: "IPv6 session up", tone: ok}}
  - caption: Routes follow. IPv6 prefixes don't fit in the classic UPDATE fields, so each side sends them in the MP_REACH_NLRI attribute, with a global and a link-local next hop.
    send:
      - {from: up1, to: edge, label: "UPDATE · MP_REACH 4 pfx", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Attribute: MP_REACH_NLRI, AFI/SAFI: 2 / 1, Next hop: "2001:db8:0:1::1 + fe80::…", NLRI: "2001:db8:f::/48 + 3 more"}, tag: [Attribute, NLRI]}
      - {from: edge, to: up1, label: "UPDATE · MP_REACH", color: "#2b8a3e", at: 0.4, pdu: {proto: BGP UPDATE, Attribute: MP_REACH_NLRI, AFI/SAFI: 2 / 1, Next hop: "2001:db8:0:1:: + fe80::…"}, tag: [Attribute]}
```

**Task 1.** Bring up an IPv6 session from `edge` to `up1`, carrying IPv6 unicast only, with the same
route-maps as the `up2` session:

```on:edge
configure terminal
router bgp 65001
 neighbor 2001:db8:0:1::1 remote-as 65002
 neighbor 2001:db8:0:1::1 description up1 (IPv6 session)
 address-family ipv6 unicast
  neighbor 2001:db8:0:1::1 activate
  neighbor 2001:db8:0:1::1 route-map UP-V6-IN in
  neighbor 2001:db8:0:1::1 route-map UP-V6-OUT out
 exit-address-family
end
```

The session takes a few seconds to come up. Wait a moment, then look:

```on:edge
show bgp ipv6 unicast summary
show bgp neighbors 2001:db8:0:1::1
```

### What happened

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
2001:db8:0:1::1 4      65002         4         5        5    0    0 00:00:15            4        5 up1 (IPv6 session)
2001:db8:0:2::1 4      65003         9        12        5    0    0 00:01:04            4        5 up2 (IPv6 session)
```

The session reached Established and `up1` sent four prefixes. In `show bgp neighbors`, look at
the capabilities line `Address Family IPv6 Unicast: advertised and received`. That is the AFI 2 /
SAFI 1 agreement from the `OPEN`. IPv4 unicast is absent because you never activated it here.

Now look at the table:

```on:edge
show bgp ipv6 unicast
```

Every next hop is a `fe80::` address. `up1` sent both its global address and its link-local one
(the `length 32` next hop of RFC 2545), and FRR forwards over the link-local one. The global one
appears in `show bgp ipv6 unicast 2001:db8:f::/48`, next to `(used)` on the link-local.

```show
title: Two next hops in one IPv6 route
text: Step through up1's announcement of far's /48 and the next hop edge picks.
tables:
  "edge: 2001:db8:f::/48 via up1":
    columns: [next hop, kind, used]
    rows: []
simulate:
  - caption: up1's UPDATE carries MP_REACH_NLRI with a 32-byte next hop field, its global address and its link-local address.
    send: [{from: up1, to: edge, label: "MP_REACH /48", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Attribute: MP_REACH_NLRI, AFI/SAFI: 2 / 1, Next hop len: 32 bytes, Global NH: "2001:db8:0:1::1", Link-local NH: "fe80::… (up1 eth1)", NLRI: "2001:db8:f::/48"}, tag: [Global NH, Link-local NH]}]
    tables: {"edge: 2001:db8:f::/48 via up1": {set: [["2001:db8:0:1::1", global, ""], ["fe80::…", link-local, ""]]}}
  - caption: FRR forwards over the link-local address on eth1, so forwarding doesn't depend on the global address being reachable.
    tables: {"edge: 2001:db8:f::/48 via up1": {set: [["fe80::…", link-local, "(used)"]]}}
    ports: {edge:eth1: {text: "nh fe80::…", tone: info}}
```

```quiz
question: "Task 1 activated only IPv6 unicast on the new session. Why doesn't it carry IPv4 routes too?"
choices:
  - text: "A family is exchanged only if both OPENs list it, and with no bgp default ipv4-unicast nothing is on until you activate it"
    correct: true
    why: "The capabilities line shows IPv6 Unicast advertised and received, and no IPv4."
  - text: "TCP over IPv6 can't carry IPv4 prefixes"
    why: "MP-BGP can carry any family over any session; the choice here is configuration."
  - text: "up1 refuses IPv4"
    why: "edge never offered IPv4 on this session."
```

```quiz
question: "In an IPv6 UPDATE, where are the prefixes and the next hop carried?"
choices:
  - text: "In the MP_REACH_NLRI attribute, together with the AFI/SAFI"
    correct: true
    why: "The original UPDATE fields are IPv4-only, so MP-BGP added a new attribute that names the family."
  - text: "In the classic NLRI field and the NEXT_HOP attribute"
    why: "Those hold only IPv4 prefixes and an IPv4 next hop."
  - text: "In the OPEN message"
    why: "OPEN only agrees which families will be used."
```

## Part 2 — Keeping junk out: IPv6 bogons

### The idea

A **bogon** is a prefix that should never appear on the Internet: space nobody has been given,
space reserved for private or special use, or space that was handed back. Accepting one does real
harm. Traffic for it goes somewhere it shouldn't, and an attacker who announces unused space can
send spam or attacks from addresses nobody will answer for.

With IPv4 the bogon list is long and keeps changing. IPv6 is easier, because the Internet uses only
one slice of the address space: **global unicast, `2000::/3`** (RFC 4291 §2.4, IANA's address
registry). That's every address starting with binary `001`, from `2000::` to `3fff:…`. Anything
outside it, like a ULA in `fd00::/8` used inside companies (RFC 4193), is
not for the Internet.

### How it works

Your inbound filter answers three questions about each prefix, in order:

| Question | Example | Rule |
|---|---|---|
| Is it a retired block inside `2000::/3`? | `3ffe:b00::/24`, the 6bone test network, due to be handed back in 2006 (RFC 3701) | deny `3ffe::/16` |
| | `2002::/16`, 6to4: IPv6 tunneled over IPv4 (RFC 3056). Its addresses are built from IPv4 ones; RFC 7526 deprecated its anycast relays, and this lab filters announcements inside it | deny `2002::/16` |
| Is it global unicast at all? | `fd00:bad::/48` is a ULA | permit only `2000::/3` |
| Is it short enough? | `2001:db8:f:99::/64` is one LAN | at most `/48` (RFC 7454 §6.1.3) |

The length rule exists because every router on the Internet holds every route. Sites get a `/48`
or something close to it, so in this lesson's reasoning anything longer is a mistake or someone carving holes in
another network's block. Most networks drop it (RFC 7454 §6.1.3), so accepting it only gives you
routes few others have.

A prefix-list says this in three lines. `ge` and `le` set the range of prefix lengths a line
matches, and the first matching line wins:

```text
seq 10  deny   3ffe::/16 le 128          3ffe::/16 and anything inside it
seq 20  deny   2002::/16 le 128          2002::/16 and anything inside it
seq 100 permit 2000::/3 ge 16 le 48      inside 2000::/3, length /16 to /48
                                         (no match: denied)
```

### See it happen

`inet` announces `far`'s network plus three kinds of junk a real full table carries. Your
`UP-V6-IN` route-map permits everything.

```on:edge
show bgp ipv6 unicast
```

**Predict:** of the five prefixes, which will be left after the filter? Will any of them still be
reachable some other way?

```show
title: Junk arrives, and edge drops it
text: Simulated. The UPDATE from inet reaches edge through both upstreams; follow one copy.
tables:
  "edge: IPv6 BGP table":
    columns: [prefix, from]
    rows:
      - ["2001:db8:a:1::/64", local]
simulate:
  - caption: inet originates far's /48 and three junk prefixes and sends them to up2, which passes everything on.
    send:
      - {path: [inet, up2], label: "UPDATE · 4 prefixes", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Attribute: MP_REACH_NLRI, NLRI: "2001:db8:f::/48 + 3 junk", AS_PATH: 65010}, tag: [NLRI]}
  - caption: Without a filter, edge installs all four. Its IPv6 table now holds space that should not exist.
    send:
      - {from: up2, to: edge, label: "UPDATE · 4 prefixes", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Attribute: MP_REACH_NLRI, NLRI: "2001:db8:f::/48 + 3 junk", AS_PATH: 65003 65010}, tag: [NLRI]}
    tables:
      "edge: IPv6 BGP table":
        set:
          - ["2001:db8:f::/48", up2]
          - ["2001:db8:f:99::/64", up2]
          - ["3ffe:b00::/24", up2]
          - ["fd00:bad::/48", up2]
  - caption: With the filter, edge refreshes the routes from up2 and keeps only global unicast, no longer than /48, outside the retired blocks.
    send:
      - {from: up2, to: edge, label: "fd00:bad::/48", color: "#c92a2a", drop: "not 2000::/3"}
      - {from: up2, to: edge, label: "3ffe:b00::/24", color: "#c92a2a", drop: "6bone"}
      - {from: up2, to: edge, label: "2001:db8:f:99::/64", color: "#c92a2a", drop: "longer than /48"}
    tables:
      "edge: IPv6 BGP table":
        del: ["2001:db8:f:99::/64", "3ffe:b00::/24", "fd00:bad::/48"]
```

**Task 2.** Filter what both upstreams send you:

```on:edge
configure terminal
ipv6 prefix-list V6-FROM-UPSTREAM seq 10 deny 3ffe::/16 le 128
ipv6 prefix-list V6-FROM-UPSTREAM seq 20 deny 2002::/16 le 128
ipv6 prefix-list V6-FROM-UPSTREAM seq 100 permit 2000::/3 ge 16 le 48
route-map UP-V6-IN permit 10
 match ipv6 address prefix-list V6-FROM-UPSTREAM
exit
end
```

FRR applies the changed route-map a few seconds later. Wait a moment, then look:

```on:edge
show bgp ipv6 unicast
```

```vendors
junos:
  cmd: show route receive-protocol bgp 2001:db8:0:2::1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

### What happened

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  2001:db8:a:1::/64
                    ::                       0         32768 i
 *>  2001:db8:f::/48  fe80::a8c1:abff:fe29:b9e5
                                                           0 65003 65010 i
 *                    fe80::a8c1:abff:fe78:dc6
                                                           0 65002 65010 i
```

Your `fe80::` next hops will differ. They're built from each interface's Media Access Control
(MAC) address: the `a8c1:abff:fe..` pattern is a modified 64-bit Extended Unique Identifier
(EUI-64), RFC 4291 Appendix A. The lab picks new MAC addresses each time it starts.

Step through the four prefixes from `inet` against the prefix-list, one at a time. Each arrow goes to
the line that decides; a prefix with no matching line is denied at the end of the list.

```show
title: Four prefixes against V6-FROM-UPSTREAM
text: Each prefix from inet is checked top down; the first line it matches decides.
simplifies: One copy of each prefix (both upstreams send the same four); next hops and the AS path are left out.
scene:
  type: table
  from: "inet-ipv6-edge: inet's networks, Task 2's prefix-list and edge's table after it; FRR 10.4"
  refs: {"from inet": {"first match": V6-FROM-UPSTREAM}}
tables:
  V6-FROM-UPSTREAM:
    columns: [line (seq), action, prefix]
    rows:
      - ["10", deny, "3ffe::/16 le 128"]
      - ["20", deny, "2002::/16 le 128"]
      - ["100", permit, "2000::/3 ge 16 le 48"]
  "from inet":
    columns: [prefix, first match, result]
    rows: []
simulate:
  - caption: "far's 2001:db8:f::/48 is inside 2000::/3 and 48 long, within ge 16 le 48. seq 100 permits it."
    tables: {"from inet": {set: [["2001:db8:f::/48", "100", kept]]}}
    mark: {"from inet": {"2001:db8:f::/48": {result: ok}}}
  - caption: "3ffe:b00::/24, the old 6bone block, is inside 3ffe::/16. seq 10 denies it before seq 100 is reached."
    tables: {"from inet": {set: [["3ffe:b00::/24", "10", dropped]]}}
    mark: {"from inet": {"3ffe:b00::/24": {result: bad}}}
  - caption: "2001:db8:f:99::/64 is inside 2000::/3, but /64 is longer than le 48. No line matches, so the list denies it."
    tables: {"from inet": {set: [["2001:db8:f:99::/64", "none", dropped]]}}
    mark: {"from inet": {"2001:db8:f:99::/64": {result: bad}}}
  - caption: "fd00:bad::/48 is a ULA, outside 2000::/3. No line matches, so it is denied too. edge's table keeps only the /48."
    tables: {"from inet": {set: [["fd00:bad::/48", "none", dropped]]}}
    mark: {"from inet": {"fd00:bad::/48": {result: bad}}}
```

Only `far`'s `/48` is left, from both upstreams. You didn't reset any session: FRR noticed the
route-map change and asked both upstreams to send their routes again (a route refresh), then ran
each one through the new policy.

Losing `2001:db8:f:99::/64` cost nothing. It lies inside `2001:db8:f::/48`, so traffic for it still
follows the `/48` to `inet`, which knows the details. That's why dropping long prefixes is safe:
the owner of a `/64` is always reachable through the covering block they also announce.

> **Think about it:** the IANA registry also lists blocks inside `2000::/3` that were never
> allocated to any RIR. Should `edge` drop those too, and who would keep that list up to date?

```quiz
question: "Which line of V6-FROM-UPSTREAM drops 2001:db8:f:99::/64?"
choices:
  - text: "None matches it, so the implicit deny at the end drops it: seq 100 only permits lengths up to /48"
    correct: true
    why: "The /64 is inside 2000::/3 but longer than 48, so le 48 doesn't match."
  - text: "seq 10, because it's inside 3ffe::/16"
    why: "2001:db8:f:99::/64 starts with 2001, not 3ffe."
  - text: "seq 100 denies it"
    why: "seq 100 is a permit; the deny comes from matching nothing."
```

```quiz
question: "After the filter, can edge still reach 2001:db8:f:99::1?"
choices:
  - text: "Yes: it follows the covering 2001:db8:f::/48 to inet, which knows the details"
    correct: true
    why: "Dropping a long prefix is safe when its owner also announces the covering block."
  - text: "No: the /64 was denied, so the address is unreachable"
    why: "The /48 still covers it."
  - text: "Only through up1"
    why: "Both upstreams sent the /48; either path works."
```

```quiz
question: "Why is fd00:bad::/48 rejected even though it's a /48?"
choices:
  - text: "It's a Unique Local Address, outside 2000::/3, the only space used on the Internet"
    correct: true
    why: "seq 100 permits only prefixes inside 2000::/3, so the ULA falls through to the implicit deny."
  - text: "It's longer than /48"
    why: "It's exactly /48, which the length rule allows."
  - text: "It's the 6bone"
    why: "The 6bone was 3ffe::/16."
```

## Part 3 — Announce a /48, not a /64

### The idea

In IPv6 a `/64` is one LAN: interface identifiers are 64 bits long
(RFC 4291 §2.5.1). A site gets a `/48` (or a `/56`), which leaves room for 65,536 (or 256) LANs (RFC 6177).
Your upstreams know you by that `/48`: it's what you registered with them, and like most providers
they accept exactly that from you and nothing longer.

`edge` announces only the LAN's `/64`. Check what each side sees:

```on:up2
show bgp ipv6 unicast summary
```

```on:inet
show bgp ipv6 unicast 2001:db8:a:1::10
```

`up2` shows `0` in **State/PfxRcd** for you, and `inet` answers `% Network not in table`. Your
LAN has an address, a route and an upstream, and is still unreachable from the whole Internet.

No error appears anywhere. Your router sent the route correctly, the session is up, and the customer
filter at the other end dropped it without telling you. The zero on the neighbor's side is the only
trace. When you can't log in to your upstream, a public looking glass (a server that lets anyone query its BGP
table) can at least show whether the wider Internet has your prefix.

### How it works

Announcing the `/48` takes two things:

1. **A route for it in your own table.** A BGP `network` statement only announces a prefix that is
   already in the routing table. A static route to `blackhole` puts the `/48` there. It also stops
   loops: traffic for an unused part of your block (say `2001:db8:a:77::1`) is dropped at `edge`.
   On a border router with a default route, it would otherwise follow that route back out to an
   upstream. This lab's `edge` has no default route; the Concepts fold on the loop walks through
   the case.
2. **An outbound filter that sends only your block.** `UP-V6-OUT` permits everything today. Since
   Task 1, `edge` has been passing `up2`'s routes on to `up1` and back the other way, offering to
   carry traffic between your two providers. Their customer filters dropped those routes; yours
   should never have sent them.

```show
title: The /64 is dropped, the /48 travels
text: Simulated. up2 accepts exactly 2001:db8:a::/48 from edge.
simulate:
  - caption: Today edge announces only its LAN, 2001:db8:a:1::/64. up2's customer filter drops it.
    send:
      - {from: edge, to: up2, label: "2001:db8:a:1::/64", color: "#c92a2a", drop: "not registered", pdu: {proto: BGP UPDATE, Attribute: MP_REACH_NLRI, NLRI: "2001:db8:a:1::/64", AS_PATH: 65001}, tag: [NLRI]}
  - caption: After Task 3 edge announces the whole /48 instead. up2 accepts it and passes it on to inet.
    send:
      - {path: [edge, up2, inet], label: "2001:db8:a::/48", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Attribute: MP_REACH_NLRI, NLRI: "2001:db8:a::/48", AS_PATH: 65001}, tag: [NLRI]}
  - caption: far's reply now has a route. inet follows the /48 to an upstream, then edge delivers to its own /64.
    send:
      - {path: [far, inet, up2, edge, client], label: "ICMPv6 echo", color: "#e8590c"}
```

**Predict:** after you announce the `/48`, `edge` holds two routes for `client`: the connected
`/64` and the blackhole `/48`. Which one does it use for `2001:db8:a:1::10`, and why?

**Task 3.** Announce your `/48`, and only your `/48`, to both upstreams:

```on:edge
configure terminal
ipv6 route 2001:db8:a::/48 blackhole
ipv6 prefix-list MY-V6 seq 5 permit 2001:db8:a::/48
route-map UP-V6-OUT permit 10
 match ipv6 address prefix-list MY-V6
exit
router bgp 65001
 address-family ipv6 unicast
  network 2001:db8:a::/48
 exit-address-family
end
```

Wait a moment for FRR to apply the changed route-map, then look:

```on:edge
show bgp ipv6 unicast neighbors 2001:db8:0:1::1 advertised-routes
```

```vendors
junos:
  cmd: show route advertising-protocol bgp 2001:db8:0:1::1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:inet
show bgp ipv6 unicast 2001:db8:a::/48
```

```bash on:far
ping -6 -c3 -W1 2001:db8:a:1::10
traceroute -6 -n -q1 -w1 2001:db8:a:1::10
```

The traceroute is also a button: **IPv6 path in (far → client)** in **Tests**. Next to it,
**IPv4 path in (far → client)** asks the same question for IPv4, for comparison.

### What happened

`edge` now advertises exactly one prefix, and `inet` has two paths for it:

```text
  65002 65001
    2001:db8:0:3:: from 2001:db8:0:3:: (10.255.0.2)
      Origin IGP, valid, external, best (Router ID)
  65003 65001
    2001:db8:0:4:: from 2001:db8:0:4:: (10.255.0.3)
      Origin IGP, valid, external
```

`far`'s traceroute comes in through `up1` (`2001:db8:0:3::`, then `2001:db8:0:1::`). At `edge` the
longest match wins: the connected `/64` beats the blackhole `/48` for `client`, and the blackhole
only catches the parts of your block that no LAN uses.

The `/64` route is still in `edge`'s BGP table (its `network` statement is still there), but
`UP-V6-OUT` no longer lets it out. The rule is the same one every upstream applies to you: **announce
what you were given, as it was registered, and nothing else.**

```show
title: Longest match inside your own block
text: Step through edge forwarding two packets for addresses inside 2001:db8:a::/48.
simplifies: "This lab's edge has no default route. The ::/0 row shows a typical border router's, to show the loop the blackhole prevents."
tables:
  "edge: IPv6 routes":
    columns: [prefix, via]
    rows: [["2001:db8:a:1::/64", "connected eth3"], ["2001:db8:a::/48", blackhole], ["::/0 (default)", upstream]]
simulate:
  - caption: For client's 2001:db8:a:1::10, the connected /64 is the longest match, so the packet goes out of eth3.
    send: [{path: [far, inet, up1, edge, client], label: "dst 2001:db8:a:1::10", color: "#2b8a3e", pdu: {proto: ICMPv6 echo, Destination: "2001:db8:a:1::10"}, tag: [Destination]}]
  - caption: For an unused 2001:db8:a:77::1, the /48 blackhole is the longest match. edge drops it instead of sending it back out to an upstream in a loop.
    send: [{path: [far, inet, up1, edge], label: "dst 2001:db8:a:77::1", color: "#c92a2a", drop: "blackhole /48", pdu: {proto: ICMPv6 echo, Destination: "2001:db8:a:77::1"}, tag: [Destination]}]
```

### What if you skip the blackhole route?

Delete the static route and look at your own announcement:

```on:edge
configure terminal
no ipv6 route 2001:db8:a::/48 blackhole
end
```

Wait a moment for BGP to notice the route is gone, then look:

```on:edge
show bgp ipv6 unicast 2001:db8:a::/48
```

```text
Paths: (1 available, no best path)
  Not advertised to any peer
  Local
    :: (inaccessible, import-check enabled) from :: (10.255.0.1)
```

The `network` line is still configured, but with nothing in the routing table to back it, FRR
marks the path invalid and withdraws it from both upstreams. `show bgp ipv6 unicast 2001:db8:a::/48`
on `inet` answers `% Network not in table` again. This import check stops a router from announcing
space it can't actually reach. Put the route back:

```on:edge
configure terminal
ipv6 route 2001:db8:a::/48 blackhole
end
```

```show
title: Import check without the blackhole route
text: Step through what happens to your /48 when its static route is deleted.
simulate:
  - caption: With no route for 2001:db8:a::/48 in the routing table, the network statement has nothing to point at. FRR marks it inaccessible and withdraws it from both upstreams.
    send:
      - {from: edge, to: up1, label: "MP_UNREACH /48", color: "#c92a2a", pdu: {proto: BGP UPDATE, Attribute: MP_UNREACH_NLRI, Withdrawn: "2001:db8:a::/48"}, tag: [Withdrawn]}
      - {from: edge, to: up2, label: "MP_UNREACH /48", color: "#c92a2a", pdu: {proto: BGP UPDATE, Attribute: MP_UNREACH_NLRI, Withdrawn: "2001:db8:a::/48"}, tag: [Withdrawn]}
    ports: {edge:eth1: {text: "/48 withdrawn", tone: bad}, edge:eth2: {text: "/48 withdrawn", tone: bad}}
  - caption: Putting the blackhole route back gives the network statement a route, and the /48 is announced again.
    send: [{from: edge, to: up2, label: "MP_REACH /48", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Attribute: MP_REACH_NLRI, NLRI: "2001:db8:a::/48", AS_PATH: 65001}, tag: [NLRI]}]
    ports: {edge:eth1: {text: "/48 announced", tone: ok}, edge:eth2: {text: "/48 announced", tone: ok}}
```

```quiz
question: "Before Task 3, edge announced only 2001:db8:a:1::/64. Why was client unreachable from far?"
choices:
  - text: "The upstreams accept only your registered /48, so they dropped the /64 and nobody else learned a route"
    correct: true
    why: "up2 showed 0 prefixes received from you. Announce what you were given, as registered."
  - text: "IPv6 can't route /64s"
    why: "/64s route fine inside a network; they're just filtered on the Internet."
  - text: "client had no IPv6 address"
    why: "client had 2001:db8:a:1::10; the problem was the missing route outside."
```

```quiz
question: "Why does edge need `ipv6 route 2001:db8:a::/48 blackhole` for the /48 announcement?"
choices:
  - text: "A network statement only announces a prefix already in the routing table, and the blackhole also drops traffic for unused parts of the block"
    correct: true
    why: "Without it, import-check marks the path inaccessible and withdraws it."
  - text: "The blackhole drops all traffic to client"
    why: "The connected /64 is longer, so client's traffic never hits the blackhole."
  - text: "Upstreams require a blackhole community"
    why: "No community is involved; this is about edge's own routing table."
```

```quiz
question: "Before Task 3, UP-V6-OUT permitted everything. What was edge doing wrong?"
choices:
  - text: "Passing up2's routes to up1 and back, offering transit between its own two providers"
    correct: true
    why: "That's a route leak. The fix is an outbound filter that permits only your own block."
  - text: "Announcing its /48 twice"
    why: "It wasn't announcing the /48 at all before Task 3."
  - text: "Nothing, because upstreams filter customers anyway"
    why: "They did drop the leak, but relying on others to catch your mistakes isn't a design."
```

## Part 4 — No NAT to fall back on

### The idea

Small IPv4 sites often multihome with NAT. Each provider gives you a
few of its own addresses, hosts use private ones, and the router rewrites the source to whichever
provider is up. If one provider fails, new connections simply leave through the other one with the
other provider's address.

IPv6 has no such fallback by design: there are enough addresses for every host to have a global one,
and IPv6 has no standard NAT. So the question becomes *whose* addresses your hosts use:

| Your hosts' addresses come from | If that provider fails |
|---|---|
| one provider's block (provider-aggregatable) | they become unreachable: the other provider can't announce a slice of someone else's block |
| a block from each provider | each host has two addresses and must pick the working one (RFC 7157) |
| your own block (provider-independent), announced to both | nothing changes for the hosts: the Internet just uses the other path |

`2001:db8:a::/48` came from your RIR, not from `up1` or `up2`, and since Task 3 both upstreams carry
it. That's the third row.

### See it happen

**Predict:** `far`'s traffic arrives through `up1`. If the `edge`–`up1` link fails, how many pings
are lost, and does anything on `client` have to change?

```show
title: The edge–up1 link fails
text: Simulated. Watch inet's choice for your /48.
tables:
  "inet: 2001:db8:a::/48":
    columns: [via, path, best]
    rows:
      - [up1, "65002 65001", "yes"]
      - [up2, "65003 65001", ""]
start:
  links: {edge:eth1: up}
simulate:
  - caption: The cable between edge and up1 fails. up1 loses its session to edge at once.
    links: {edge:eth1: down}
  - caption: up1 withdraws your /48 from inet. The IPv6 withdrawal travels in MP_UNREACH_NLRI.
    send:
      - {from: up1, to: inet, label: "UPDATE · MP_UNREACH /48", color: "#c92a2a", pdu: {proto: BGP UPDATE, Attribute: MP_UNREACH_NLRI, AFI/SAFI: 2 / 1, Withdrawn: "2001:db8:a::/48"}, tag: [Attribute, Withdrawn]}
    tables:
      "inet: 2001:db8:a::/48": {del: [up1], set: [[up2, "65003 65001", "yes"]]}
  - caption: far's traffic now enters through up2. client keeps the same address the whole time.
    send:
      - {path: [far, inet, up2, edge, client], label: "ICMPv6 echo", color: "#e8590c"}
```

In **Tests**, start **Steady IPv6 ping (60 s)**. While it runs, take the link down from your own
shell (not a router's Command-Line Interface (CLI)):

```console
labctl link inet-ipv6-edge edge:eth1 down
```

```bash on:far
traceroute -6 -n -q1 -w1 2001:db8:a:1::10
```

```on:inet
show bgp ipv6 unicast 2001:db8:a::/48
```

Then bring it back:

```console
labctl link inet-ipv6-edge edge:eth1 up
```

### What happened

In two runs on the lab the ping lost no packets at all (60 of 60 answered each time, with the link down for 25 s). The
traceroute now enters through `2001:db8:0:4::` (`up2`), and
`inet` has a single path, `65003 65001`. Nothing on `client` changed: its address belongs to *you*,
so either provider can deliver to it. When the link comes back, `inet` may stay on `up2`: with two
equal external paths, FRR keeps the one already selected, which the FRR documentation says can prevent some oscillation.

If your LAN had been numbered from `up1`'s block instead, the same failure would have taken it off
the IPv6 Internet. `up2` can't announce a piece of `up1`'s block without punching a hole in `up1`'s
aggregate (the one large prefix that covers all of its customers), and many networks would filter it anyway. That's why multihomed IPv6 sites apply for
their own provider-independent `/48`.

That design suits a network that can run BGP and get its own block. For a home or a small office the
problem is still open. In 2014 RFC 7157 said plainly that IPv6 had no replacement for the cheap
NAT-based multihoming of IPv4, and hosts with one address from each provider can easily pick the
wrong one for the link they leave by
([RFC 7157 §1](https://www.rfc-editor.org/rfc/rfc7157.html#section-1)).

```show
title: Provider-aggregatable addresses can't fail over
text: Step through the same link failure if client were numbered from up1's block instead.
simplifies: Imagine up1's block is 2001:db8:100::/32 and client's LAN 2001:db8:100:5::/64; up1 announces only its aggregate.
simulate:
  - caption: up1 announces its whole block. client's addresses sit inside it, so far reaches client only through up1.
    send: [{path: [up1, inet], label: "up1's /32", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Attribute: MP_REACH_NLRI, NLRI: "2001:db8:100::/32", AS_PATH: 65002}, tag: [NLRI]}]
  - caption: The edge-up1 link fails. up1 still announces its aggregate, so far's traffic still goes to up1, which can no longer deliver it.
    links: {edge:eth1: down}
    send: [{path: [far, inet, up1], label: "dst client", color: "#c92a2a", drop: "up1 can't reach edge"}]
  - caption: up2 can't help. Announcing a slice of up1's block would punch a hole in up1's aggregate, and many networks would filter it.
    ports: {edge:eth2: {text: "no PI block to announce", tone: warn}}
```

```quiz
question: "The edge-up1 link fails. Why does nothing on client have to change?"
choices:
  - text: "client's address comes from your own provider-independent /48, which up2 also announces"
    correct: true
    why: "The Internet just moves to the other path to the same prefix."
  - text: "NAT rewrites client's address to up2's"
    why: "IPv6 has no standard NAT; that's the point of Part 4."
  - text: "client gets a new address from up2 automatically"
    why: "That would be the two-blocks design, which needs hosts to pick between addresses."
```

```quiz
question: "When the link returns, inet may keep using up2. Why?"
choices:
  - text: "With two equal external paths, FRR keeps the older one to avoid flapping"
    correct: true
    why: "The up1 path is newer after the outage, so it loses the late tie-breaker."
  - text: "up1 is still withdrawing the route"
    why: "Once the session is back, up1 announces the /48 again."
  - text: "up2 has a higher local preference"
    why: "inet sets no local preference here; it's a tie-break on age."
```

<details class="deeper"><summary>Going deeper: multihoming choices in the real world</summary>

**Provider-independent space.** Getting your own `/48` from an RIR depends on that registry's
policy, which differs between regions; check yours. Every such block is also one more route in every
default-free router's table.

**Two provider blocks.** With RFC 7157's design each host has two addresses and has to choose a
source address. RFC 6724 (default address selection) and RFC 8028 (choosing the first-hop router by
source address) make that work: a packet with a source address from `up1`'s block must leave through
`up1`, or `up2`'s anti-spoofing filter (see `inet-anti-spoofing`) drops it.

**NPTv6.** RFC 6296 rewrites the prefix one-for-one, keeping the transport checksum unchanged, so no
per-connection state is needed. It gives you internal addresses that never change; the cost is that
applications carrying addresses inside their payload break, and the RFC is Experimental.

**Dual-stack failures.** If the IPv6 session drops but IPv4 stays up, clients that use Happy
Eyeballs (RFC 8305) try IPv6 first and, after a short delay (RFC 8305 §5 recommends 250 ms), also try IPv4. Users see slightly
slower connections rather than an outage, which is why IPv6 failures often go unnoticed unless the
IPv6 sessions and prefixes are monitored on their own.
</details>

## Implementation notes

- **Next hops on screen.** FRR lists the link-local next hop in `show bgp ipv6 unicast` and only
  shows the global one in the detailed view. Other platforms usually show the global address.
- **`no bgp default ipv4-unicast`.** Without it, FRR activates IPv4 unicast on every neighbor,
  including IPv6 ones, so an IPv6 session would also carry IPv4 routes with an IPv6 next hop.
  That works only with extended next hop (RFC 8950); here it would just be confusing.
- **`le 128`.** In an FRR prefix-list, `3ffe::/16` alone matches only that exact `/16`. `le 128`
  extends the line to every prefix inside it.
- **The management network.** Each router's `show ipv6 route` also shows a kernel default
  route via `eth0` to `3fff:172:20:20::1`. That's the lab's management network, which uses
  `3fff::/20`, the newer documentation block (RFC 9637). The hosts delete it at start-up so it
  can't compete with the lab's routes.

## Summary

- Multiprotocol BGP lets the existing protocol carry IPv6. The two sides agree on address families when the session opens, and IPv6 prefixes and next hops travel in their own path attributes.
- Operators commonly run one session per family, so that an IPv6 failure takes down the IPv6 session and its routes with it. You brought up such a session with up1.
- On a shared link an IPv6 route usually carries two next hops, one global and one link-local. FRR forwards over the link-local one.
- The public IPv6 Internet uses only 2000::/3, and networks generally accept nothing longer than a /48. Your prefix-list applied both limits, and only the real route from inet was left.
- Upstreams drop a customer's /64 without an error. You announced the registered /48 instead, and far could then reach client.
- The blackhole route for the /48 backs the announcement, and it drops traffic for unused subnets that could otherwise loop. The connected /64 still wins for real hosts.
- IPv6 has no standard NAT to fall back on. Because the /48 is your own and both upstreams carry it, taking the up1 link down changed nothing on client.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Multiprotocol BGP (MP-BGP) | The extension that lets BGP carry any address family | Carrying IPv6 in BGP |
| AFI and SAFI | Two numbers that name a family: whose addresses they are, and what they are for | Part 1 — One protocol, two address families |
| Link-local next hop | The neighbor's address on the shared link, sent next to its global address | Carrying IPv6 in BGP |
| Global unicast | The block 2000::/3, which holds the whole public IPv6 Internet | Which IPv6 prefixes belong on the Internet |
| Bogon | A prefix that should never appear on the Internet | Part 2 — Keeping junk out: IPv6 bogons |
| Unique Local Address (ULA) | An address meant to work only inside a site | Which IPv6 prefixes belong on the Internet |
| Pull-up route | A static blackhole route for your whole block, so that BGP can announce it | Announcing your block |
| Import check | FRR's rule that a network statement is announced only if a route for exactly that prefix exists | Announcing your block |
| Provider-Independent (PI) space | A block assigned to the site by its registry, which both upstreams can announce | Multihoming without address translation |
| Provider-Aggregatable (PA) space | A slice of one upstream's block, which fails with that upstream | Multihoming without address translation |

## Verify

```console
labctl check inet-ipv6-edge
```

## Further consideration

1. `edge` drops anything longer than `/48`. A customer of yours wants to announce its own `/56`
   through you. What would you ask it for, and what would the rest of the Internet do with it?
2. Your filter permits every `/16`–`/48` inside `2000::/3`. Large networks filter IPv6 against the
   registries' allocations or against the Resource Public Key Infrastructure (RPKI). What would those catch that yours doesn't?
3. You run IPv4 and IPv6 sessions side by side. If the IPv6 session drops but IPv4 stays up, what
   do your users notice, and how would you find out before they call?
4. Network Prefix Translation (NPTv6, RFC 6296) swaps one `/48` for another at the border without
   tracking connections. What would it give a multihomed site, and what would it cost?

## Reference

- [RFC 4760 §3, §4, §8](https://www.rfc-editor.org/rfc/rfc4760.html): MP_REACH_NLRI, MP_UNREACH_NLRI and the multiprotocol capability (Parts 1 and 4)
- [RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1): what in BGP was IPv4-only, and why two optional non-transitive attributes; first published as [RFC 2283](https://www.rfc-editor.org/rfc/rfc2283.html), February 1998 (Concepts, Introduction)
- [RFC 2545 §3](https://www.rfc-editor.org/rfc/rfc2545.html#section-3): the IPv6 next hop, global plus link-local, and when the link-local is included (Concepts and its fold, Part 1)
- [RFC 2545 §2, §4](https://www.rfc-editor.org/rfc/rfc2545.html#section-2): why two next hops, and what TCP over IPv6 confirms (Concepts and its fold)
- [RFC 3056](https://www.rfc-editor.org/rfc/rfc3056.html): 6to4 and `2002::/16` (Part 2)
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950.html): IPv4 routes with an IPv6 next hop (Implementation notes)
- [RFC 4291 §2.4, §2.5.1](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.4): global unicast and the 64-bit interface identifier (Parts 2 and 3)
- [IANA IPv6 address space registry](https://www.iana.org/assignments/ipv6-address-space/ipv6-address-space.xhtml): `2000::/3` as global unicast (Part 2)
- [RFC 7454 §6.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1) (BCP 194): special-purpose prefixes (§6.1.1.2), IANA-derived prefixes (§6.1.2.1), `/48` as the usual IPv6 maximum (§6.1.3) (Concepts and its bogon fold, Part 2)
- [RFC 4193](https://www.rfc-editor.org/rfc/rfc4193.html): Unique Local Addresses, `fc00::/7` (Part 2)
- [RFC 3701](https://www.rfc-editor.org/rfc/rfc3701.html): the 6bone and the return of `3ffe::/16` (Part 2, Concepts fold)
- [RFC 7526 §4](https://www.rfc-editor.org/rfc/rfc7526.html): deprecating the 6to4 anycast prefix; `2002::/16` itself is not deprecated (Part 2)
- [RFC 3849](https://www.rfc-editor.org/rfc/rfc3849.html): `2001:db8::/32` for documentation (Scenario)
- [RFC 9637](https://www.rfc-editor.org/rfc/rfc9637.html): `3fff::/20`, the larger documentation block (Implementation notes)
- [RFC 6177](https://www.rfc-editor.org/rfc/rfc6177.html): IPv6 assignments to end sites, `/48` or `/56` (Part 3)
- [RFC 7421 §1, §2](https://www.rfc-editor.org/rfc/rfc7421.html#section-1): why the interface part of an address is 64 bits (Concepts)
- [RFC 6177 §2](https://www.rfc-editor.org/rfc/rfc6177.html#section-2): the reasons behind the 2001 advice in [RFC 3177](https://www.rfc-editor.org/rfc/rfc3177.html) and the criticism of it (Concepts and its fold)
- [RFC 7454 §6.1.2](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2): stale filters for unallocated space (Concepts fold)
- [RFC 4632 §5.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-5.1): discard packets that match only the aggregate (Concepts)
- [RFC 5902 §2.1, §2.2](https://www.rfc-editor.org/rfc/rfc5902.html#section-2.1): the Internet Architecture Board on NAT, provider-independent space and multihoming (Concepts)
- [RFC 4890 §1, §4.3.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.3.1), [RFC 8200 §4.5](https://www.rfc-editor.org/rfc/rfc8200.html#section-4.5), [RFC 8201 §1](https://www.rfc-editor.org/rfc/rfc8201.html#section-1): ICMPv6 messages a filter must let through, and why (Concepts fold)
- [RFC 7157](https://www.rfc-editor.org/rfc/rfc7157.html): IPv6 multihoming without NAT, one block from each provider (Part 4)
- [RFC 6583](https://www.rfc-editor.org/rfc/rfc6583.html): Neighbor Discovery exhaustion (Concepts fold)
- [RFC 6890](https://www.rfc-editor.org/rfc/rfc6890.html) and the [IANA IPv6 special-purpose registry](https://www.iana.org/assignments/iana-ipv6-special-registry/iana-ipv6-special-registry.xhtml): special blocks inside `2000::/3`; its rows also give the sources RFC 2928, RFC 5180 and RFC 4843 for the table (Concepts fold)
- [RFC 6666](https://www.rfc-editor.org/rfc/rfc6666.html): the IPv6 discard prefix `100::/64` (Concepts fold)
- [Team Cymru: bogon reference](https://www.team-cymru.com/bogon-networks): bogons, fullbogons, BGP and text distribution (Concepts fold)
- [RFC 6724](https://www.rfc-editor.org/rfc/rfc6724.html), [RFC 8028](https://www.rfc-editor.org/rfc/rfc8028.html), [RFC 8305](https://www.rfc-editor.org/rfc/rfc8305.html): address selection, first-hop selection, Happy Eyeballs (Part 4 fold)
- [RFC 6296](https://www.rfc-editor.org/rfc/rfc6296.html): NPTv6 (Further consideration)
- [FRR: BGP](https://docs.frrouting.org/en/latest/bgp.html): address families, `no bgp default ipv4-unicast`, route-maps, unnumbered neighbors, `bgp network import-check` (Tasks 1–3, folds)
- [FRR 10.4.1 route-map documentation](https://github.com/FRRouting/frr/blob/frr-10.4.1/doc/user/routemap.rst): `set ipv6 next-hop prefer-global`; [FRR 10.4.1 `bgpd.c`](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.c) `bgp_peer_conf_if_to_su_update_v4()`: IPv4 peer address derived from a /30 or /31 (Going deeper: link-local next hop)
- [FRR: prefix lists](https://docs.frrouting.org/en/latest/filter.html#ip-prefix-list): `ge` and `le` (Task 2)
