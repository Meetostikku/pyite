# IPv6 at the edge

## Scenario

You run `edge`, the border router of Autonomous System (AS) 65001. You already buy Internet access
from two upstreams, `up1` (AS 65002) and `up2` (AS 65003), and your IPv4 prefix `203.0.113.0/24`
reaches the world through both. Last year your Regional Internet Registry (RIR) gave you an IPv6
block as well: `2001:db8:a::/48`. Your team put the first `/64` of it on the office Local Area Network (LAN) and turned
on IPv6 with `up2`.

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
uses it, and on the real Internet it is itself a bogon you would filter. This lab uses it in place of
real global addresses, so read every `2001:db8:…` prefix here as "a real, allocated global prefix".

## Concepts for this lab

For the multihoming background that both IPv4 and IPv6 share, read
`inet-reading-multihoming-and-peering`. Everything specific to running IPv6 at the Internet edge is
taught here.

### Multiprotocol BGP (MP-BGP, RFC 4760) and IPv6 next hops (RFC 2545)

Original Border Gateway Protocol (BGP) version 4 was built exclusively for IPv4: its fixed
`NEXT_HOP` attribute is 4 bytes wide and its Network Layer Reachability Information (NLRI) field
assumes 32-bit prefixes. **Multiprotocol BGP (MP-BGP)** (RFC 4760) extends BGP to carry any
address family without redesigning the session protocol, using three mechanisms:

1. **Multiprotocol Capability (Capability Code `1`, RFC 4760 §8):** advertised in the BGP `OPEN`
   message, listing each supported **Address Family Identifier (AFI)** and **Subsequent Address
   Family Identifier (SAFI)** pair (`AFI 1 / SAFI 1` = IPv4 unicast; `AFI 2 / SAFI 1` = IPv6
   unicast). A family is exchanged only if both peers advertise it.
2. **`MP_REACH_NLRI` (attribute `14`, §3) and `MP_UNREACH_NLRI` (attribute `15`, §4):** optional
   non-transitive path attributes inside BGP `UPDATE` messages that carry IPv6 announcements (along
   with the IPv6 next hop) and withdrawals.
3. **Dual IPv6 next hops (RFC 2545 §2):** on a shared link, an external BGP (eBGP) speaker
   commonly encodes a 32-byte next hop containing both its **global** IPv6 address and its
   **link-local** (`fe80::`) address. Forwarding over the link-local address lets routers resolve
   the neighbour directly with Neighbor Discovery (ND) and stay unaffected by global renumbering.

Although one Transmission Control Protocol (TCP) session *can* carry both families, edge operators
almost always run **separate IPv4 and IPv6 sessions** so each protocol's control plane shares fate
with its own data plane (if IPv6 forwarding breaks, the IPv6 BGP session drops too). On FRR,
`no bgp default ipv4-unicast` prevents IPv4 unicast from activating automatically on an IPv6
neighbour.

```figure
type: header
title: MP_REACH_NLRI attribute value for IPv6 unicast (RFC 4760 §3; two next hops per RFC 2545 §3)
fields:
  - {name: Address Family Identifier, short: AFI, bits: 16, value: 2, about: "2 means IPv6"}
  - {name: Subsequent AFI, short: SAFI, bits: 8, value: 1, about: "1 means unicast"}
  - {name: Length of Next Hop, short: NH Len, bits: 8, value: 32, highlight: true, about: "32 bytes: a global and a link-local address"}
  - {name: Global Next Hop, bits: 128, about: "The neighbour's global IPv6 address"}
  - {name: Link-Local Next Hop, bits: 128, highlight: true, about: "The neighbour's fe80:: address on the shared link"}
  - {name: Reserved, bits: 8, value: 0, about: "Sent as zero"}
  - {name: Network Layer Reachability Information, short: NLRI, bits: var, about: "The IPv6 prefixes being announced"}
```

### IPv6 global unicast, bogons and the `/48` edge filter

Unlike IPv4's fragmented bogon list, the entire public IPv6 Internet lives inside a single block:
**global unicast `2000::/3`** (RFC 4291 §2.4, Internet Assigned Numbers Authority (IANA) registry),
meaning every address starting with binary `001` (`2000::` through `3fff:…`). Everything outside
`2000::/3`—including unspecified (`::/128`), loopback (`::1/128`), link-local (`fe80::/10`),
**Unique Local Addresses (ULAs)** (`fc00::/7`, with `fd00::/8` locally assigned per RFC 4193), and
multicast (`ff00::/8`)—is a **bogon** on the Internet. Inside `2000::/3`, retired or special blocks
must also be dropped: `3ffe::/16` (retired 6bone, RFC 3701), `2002::/16` (deprecated 6to4, RFC
7526), and in production `2001:db8::/32` (RFC 3849) and `3fff::/20` (RFC 9637).

```mermaid
flowchart TD
  A["Inbound IPv6 prefix"] --> B{"3ffe::/16 or 2002::/16?"}
  B -->|Yes| C["Deny (retired/deprecated)"]
  B -->|No| D{"Inside 2000::/3 and /16 to /48?"}
  D -->|Yes| E["Permit into Adj-RIB-In"]
  D -->|No| F["Implicit deny (bogon or too long)"]
```

Because every LAN uses a `/64` for Stateless Address Autoconfiguration (SLAAC) (RFC 4291 §2.5.1)
and sites receive a `/48` (or `/56`, RFC 6177), global edge filters accept only prefixes from
`/16` to **`/48`** (RFC 7454 §6.1.3). Prefix-lists evaluate rules in sequence order (`ge` and `le`
set the allowed length range, with an implicit deny at the end). Dropping a `/64` never breaks
reachability to a legitimate site because the owner still announces the covering `/48`.

### Aggregate announcements, import-check and multihoming without Network Address Translation (NAT)

FRR enables `bgp network import-check` by default: a `network 2001:db8:a::/48` statement is only
advertised if an exact matching `/48` route exists in the Routing Information Base (RIB). Adding a
static `ipv6 route 2001:db8:a::/48 blackhole` (a **pull-up route**) serves two purposes: it
satisfies import-check, and it prevents forwarding loops by dropping packets aimed at unused
`/64`s inside your `/48` (such as `2001:db8:a:99::1`) instead of bouncing them back to an upstream
until the IPv6 Hop Limit expires. By Longest-Prefix Match (LPM), your active connected `/64` LANs
still win for real hosts.

Because IPv6 has no standard Network Address Translation (NAT), a multihomed IPv6 site cannot
masquerade behind a provider's addresses when a link fails. Instead, sites obtain
**Provider-Independent (PI)** space (a `/48` assigned directly by their RIR) and announce it to
both upstreams (RFC 7157), rather than relying on **Provider-Aggregatable (PA)** space tied to a
single upstream.

### Reading the `show` output in this lab

- `show bgp ipv6 unicast summary`: checks whether each IPv6 neighbour is `Established` (integer
  under `State/PfxRcd`) and shows received (`PfxRcd`) and sent (`PfxSnt`) prefix counts.
- `show bgp ipv6 unicast`: displays the IPv6 BGP table; FRR prints the `fe80::` link-local next
  hop here and shows the global next hop alongside `(used)` in `show bgp ipv6 unicast <prefix>`.
- `show bgp ipv6 unicast <prefix>` showing `(inaccessible, import-check enabled)` means no exact
  matching route exists in the local RIB to back the `network` statement.

## Before you start

- `inet-multihoming-te`: two upstreams, local preference and prepending.
- `routing-ipv6-nd`: IPv6 addresses, link-local addresses and neighbor discovery.
- `bgp-ipv6-mpbgp`: address families in BGP, if you haven't met them yet.

## Part 1 — One protocol, two address families

### The idea

The Border Gateway Protocol (BGP) was built for IPv4: an UPDATE message lists IPv4 prefixes and one
IPv4 next hop, with no room for anything else. Rather than write a new protocol for IPv6,
Multiprotocol BGP (MP-BGP, RFC 4760) taught the old one to carry any kind of address.

It works like a parcel service adding a new kind of label. The van, the drivers and the routes stay
the same; each parcel just says what kind of address is written on it. In BGP the label is a pair of
numbers:

| Address family | AFI | SAFI |
|---|---|---|
| IPv4 unicast | 1 | 1 |
| IPv6 unicast | 2 | 1 |

The Address Family Identifier (AFI) says which protocol's addresses these are, and the Subsequent
Address Family Identifier (SAFI) says what they're for (1 means plain unicast forwarding).

### How it works

1. **The `OPEN` message agrees on families.** Each side lists, as a capability, every AFI/SAFI it wants to
   use (RFC 4760 §8). A family is only exchanged if both sides list it.
2. **The UPDATE carries IPv6 in a new attribute.** `MP_REACH_NLRI` holds the AFI/SAFI, the next
   hop and the prefixes; `MP_UNREACH_NLRI` withdraws them (RFC 4760 §3–4).
3. **The next hop is IPv6, often twice.** On a shared link the sender gives both its global address
   and its link-local `fe80::` address (RFC 2545 §2), so the receiver can forward over the link
   without depending on the global one.

So one Transmission Control Protocol (TCP) session *could* carry both families. Most operators still run **one session per
family**: IPv4 routes over an IPv4 session, IPv6 routes over an IPv6 session. Each session then
tests its own path (if IPv6 breaks on the link, the IPv6 session drops and its routes go with it),
and every next hop is naturally of the same family. FRR's `no bgp default ipv4-unicast` (already on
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
text: Live once you do Task 1 (BGP preset on edge–up1), or press Simulate.
live:
  link: edge:eth1
  filter: tcp port 179
  match: OPEN|UPDATE
simulate:
  - {from: edge, to: up1, label: "OPEN · MP IPv6 unicast", color: "#1c7ed6", at: 0}
  - {from: up1, to: edge, label: "OPEN · MP IPv6 unicast", color: "#1c7ed6", at: 0.9}
  - {from: up1, to: edge, label: "UPDATE · MP_REACH 4 pfx", color: "#2b8a3e", at: 2.2}
  - {from: edge, to: up1, label: "UPDATE · MP_REACH", color: "#2b8a3e", at: 2.6}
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
show bgp ipv6 unicast summary
show bgp neighbors 2001:db8:0:1::1
```

### What happened

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
2001:db8:0:1::1 4      65002         4         5        5    0    0 00:00:15            4        5 up1 (IPv6 session)
2001:db8:0:2::1 4      65003         9        12        5    0    0 00:01:04            4        5 up2 (IPv6 session)
```

The session reached Established and `up1` sent four prefixes. In `show bgp neighbors` the
capabilities line `Address Family IPv6 Unicast: advertised and received` is the AFI 2 / SAFI 1
agreement from the `OPEN`; IPv4 unicast is absent because you never activated it here.

Now look at the table:

```on:edge
show bgp ipv6 unicast
```

Every next hop is a `fe80::` address. `up1` sent both its global address and its link-local one
(the `length 32` next hop of RFC 2545), and FRR forwards over the link-local one. The global one
appears in `show bgp ipv6 unicast 2001:db8:f::/48`, next to `(used)` on the link-local.

## Part 2 — Keeping junk out: IPv6 bogons

### The idea

A **bogon** is a prefix that should never appear on the Internet: space nobody has been given,
space reserved for private or special use, or space that was handed back. Accepting one does real
harm. Traffic for it goes somewhere it shouldn't, and an attacker who announces unused space can
send spam or attacks from addresses nobody will answer for.

With IPv4 the bogon list is long and keeps changing. IPv6 is easier, because the Internet uses only
one slice of the address space: **global unicast, `2000::/3`** (RFC 4291 §2.4, IANA's address
registry). That's every address starting with binary `001`, from `2000::` to `3fff:…`. Anything
outside it, like a Unique Local Address (ULA) `fd00::/8` used inside companies (RFC 4193), is
not for the Internet.

### How it works

Your inbound filter answers three questions about each prefix, in order:

| Question | Example | Rule |
|---|---|---|
| Is it a retired block inside `2000::/3`? | `3ffe:b00::/24`, the 6bone test network, returned in 2006 (RFC 3701) | deny `3ffe::/16` |
| | `2002::/16`, 6to4: IPv6 tunnelled over IPv4, now deprecated (RFC 7526). Its addresses are built from IPv4 ones, so nobody should announce pieces of it | deny `2002::/16` |
| Is it global unicast at all? | `fd00:bad::/48` is a ULA | permit only `2000::/3` |
| Is it short enough? | `2001:db8:f:99::/64` is one LAN | at most `/48` (RFC 7454 §6.1.3) |

The length rule exists because every router on the Internet holds every route. Sites get a `/48`,
so anything longer is either a mistake or someone carving holes in another network's block. Almost
every network drops it, so accepting it only gives you routes nobody else has.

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
      - {path: [inet, up2], label: "UPDATE · 4 prefixes", color: "#2b8a3e"}
  - caption: Without a filter, edge installs all four. Its IPv6 table now holds space that should not exist.
    send:
      - {from: up2, to: edge, label: "UPDATE · 4 prefixes", color: "#2b8a3e"}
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

Only `far`'s `/48` is left, from both upstreams. You didn't reset any session: FRR noticed the
route-map change and asked both upstreams to send their routes again (a route refresh), then ran
each one through the new policy.

Losing `2001:db8:f:99::/64` cost nothing. It lies inside `2001:db8:f::/48`, so traffic for it still
follows the `/48` to `inet`, which knows the details. That's why dropping long prefixes is safe:
the owner of a `/64` is always reachable through the covering block they also announce.

> **Think about it:** the IANA registry also lists blocks inside `2000::/3` that were never
> allocated to any RIR. Should `edge` drop those too, and who would keep that list up to date?

## Part 3 — Announce a /48, not a /64

### The idea

In IPv6 a `/64` is one LAN: stateless address autoconfiguration needs 64 bits for the host part
(RFC 4291 §2.5.1). A site gets a `/48` (or a `/56`) so it has room for thousands of LANs (RFC 6177).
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

### How it works

Announcing the `/48` takes two things:

1. **A route for it in your own table.** A BGP `network` statement only announces a prefix that is
   already in the routing table. A static route to `blackhole` puts the `/48` there. It also stops
   loops: traffic for an unused part of your block (say `2001:db8:a:77::1`) is dropped at `edge`
   instead of following the default route back out to an upstream.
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
      - {from: edge, to: up2, label: "2001:db8:a:1::/64", color: "#c92a2a", drop: "not registered"}
  - caption: After Task 3 edge announces the whole /48 instead. up2 accepts it and passes it on to inet.
    send:
      - {path: [edge, up2, inet], label: "2001:db8:a::/48", color: "#2b8a3e"}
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

### What if you skip the blackhole route?

Delete the static route and look at your own announcement:

```on:edge
configure terminal
no ipv6 route 2001:db8:a::/48 blackhole
end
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

## Part 4 — No NAT to fall back on

### The idea

Small IPv4 sites often multihome with Network Address Translation (NAT). Each provider gives you a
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
      - {from: up1, to: inet, label: "UPDATE · MP_UNREACH /48", color: "#c92a2a"}
    tables:
      "inet: 2001:db8:a::/48": {del: [up1], set: [[up2, "65003 65001", "yes"]]}
  - caption: far's traffic now enters through up2. client keeps the same address the whole time.
    send:
      - {path: [far, inet, up2, edge, client], label: "ICMPv6 echo", color: "#e8590c"}
```

In **Tests**, start **Steady IPv6 ping (60 s)**. While it runs, take the link down from your own
shell (not a router Command-Line Interface (CLI)):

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

The ping lost about one packet. The traceroute now enters through `2001:db8:0:4::` (`up2`), and
`inet` has a single path, `65003 65001`. Nothing on `client` changed: its address belongs to *you*,
so either provider can deliver to it. When the link comes back, `inet` may stay on `up2`: with two
equal external paths, FRR keeps the one it has had longer, to avoid flapping.

If your LAN had been numbered from `up1`'s block instead, the same failure would have taken it off
the IPv6 Internet. `up2` can't announce a piece of `up1`'s block without punching a hole in `up1`'s
aggregate, and many networks would filter it anyway. That's why multihomed IPv6 sites apply for
their own provider-independent `/48`.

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

- [RFC 4760 §3, §4, §8](https://www.rfc-editor.org/rfc/rfc4760): MP_REACH_NLRI, MP_UNREACH_NLRI and the multiprotocol capability (Parts 1 and 4)
- [RFC 2545 §2](https://www.rfc-editor.org/rfc/rfc2545#section-2): the IPv6 next hop, global plus link-local (Part 1)
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950): IPv4 routes with an IPv6 next hop (Implementation notes)
- [RFC 4291 §2.4, §2.5.1](https://www.rfc-editor.org/rfc/rfc4291#section-2.4): global unicast and the 64-bit interface identifier (Parts 2 and 3)
- [IANA IPv6 address space registry](https://www.iana.org/assignments/ipv6-address-space/ipv6-address-space.xhtml): `2000::/3` as global unicast (Part 2)
- [RFC 7454 §6.1](https://www.rfc-editor.org/rfc/rfc7454#section-6.1) (BCP 194): special-purpose and unallocated prefixes, and `/48` as the usual IPv6 maximum (Part 2)
- [RFC 4193](https://www.rfc-editor.org/rfc/rfc4193): Unique Local Addresses, `fc00::/7` (Part 2)
- [RFC 3701](https://www.rfc-editor.org/rfc/rfc3701): the 6bone and the return of `3ffe::/16` (Part 2)
- [RFC 7526](https://www.rfc-editor.org/rfc/rfc7526): deprecating the 6to4 anycast prefix (Part 2)
- [RFC 3849](https://www.rfc-editor.org/rfc/rfc3849): `2001:db8::/32` for documentation (Scenario)
- [RFC 9637](https://www.rfc-editor.org/rfc/rfc9637): `3fff::/20`, the larger documentation block (Implementation notes)
- [RFC 6177](https://www.rfc-editor.org/rfc/rfc6177): IPv6 assignments to end sites, `/48` or `/56` (Part 3)
- [RFC 7157](https://www.rfc-editor.org/rfc/rfc7157): IPv6 multihoming without NAT (Part 4)
- [RFC 6296](https://www.rfc-editor.org/rfc/rfc6296): NPTv6 (Further consideration)
- [FRR: BGP](https://docs.frrouting.org/en/latest/bgp.html): address families, `no bgp default ipv4-unicast`, route-maps (Tasks 1–3)
- [FRR: prefix lists](https://docs.frrouting.org/en/latest/filter.html#ip-prefix-list): `ge` and `le` (Task 2)
