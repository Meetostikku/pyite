# Peering at an IXP: route servers

## Scenario

You run `edge` (Autonomous System (AS) 65001), a small network with the prefix `203.0.113.0/24`.
Today you pay a transit provider for every byte. Most of those bytes go to two networks: `cdn`, a
video service, and `isp`, a broadband provider whose customers are your users' friends and family.

Both are members of the local **Internet Exchange Point (IXP)**: a big Ethernet switch in a data
center that networks plug into so they can exchange traffic directly, for free. You've just bought a
port. Your cable is in, your address on the peering local area network (LAN) is configured, and nothing else is. Your job:
start exchanging routes with both, find out why one of them is sending you somewhere odd, and keep
your prefix away from a member you haven't agreed to peer with.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | your border router (FRR) | 65001 | lo `10.255.0.1`, eth1 `192.168.1.1/24` (IXP), eth2 `203.0.113.1/24` → client |
| `ixp` | the exchange's switch (Linux bridge) | | eth1 edge, eth2 cdn, eth3 isp, eth4 rs |
| `rs` | the exchange's route server (FRR) | 65100 | lo `10.255.0.100`, eth1 `192.168.1.100/24` |
| `cdn` | content network (FRR) | 65004 | lo `10.255.0.4`, eth1 `192.168.1.4/24`, eth2 `198.51.100.1/24` → video |
| `isp` | broadband provider (FRR) | 4200000005 | lo `10.255.0.5`, eth1 `192.168.1.5/24`, eth2 `192.0.2.1/24` → home |
| `client` | a host in your network | | `203.0.113.10` |
| `video` | cdn's server | | `198.51.100.10` |
| `home` | one of isp's customers | | `192.0.2.10` |

`isp` uses a 4-byte AS number. That detail matters in Part 4. Real exchanges number their peering
LAN from public address space; this lab uses `192.168.1.0/24`.

## Concepts for this lab

For the full background on multihoming, communities and Internet Exchange Points, read
`inet-reading-multihoming-and-peering`. Everything you need for this lab is taught here.

### Peering economics and the IXP Layer 2 fabric

Transit costs money per megabit and carries routes to the entire Internet; **settlement-free
peering** exchanges routes only between two networks' own customer cones for free, keeping local
traffic off paid upstream links. An **Internet Exchange Point (IXP)** is a shared Layer 2 Ethernet
switch fabric in a data centre where dozens or hundreds of networks connect their border routers
onto one shared peering Local Area Network (LAN)—here `192.168.1.0/24`.

Because the exchange is a Layer 2 switch rather than a router, members resolve each other's Media
Access Control (MAC) addresses directly with Address Resolution Protocol (ARP). User packets cross
the switch in a single Internet Protocol (IP) hop, decrementing Time to Live (TTL) only at the
peer's border router, so the IXP switch never appears in `traceroute`.

### Bilateral versus multilateral peering and route server transparency

In **bilateral peering**, every pair of networks negotiates an agreement and configures its own
external Border Gateway Protocol (BGP) session—scaling as $N(N-1)/2$ sessions for $N$ members (at
500 members, that is 124,750 sessions across the exchange). In **multilateral peering** (Request
for Comments (RFC) 7948 §3), every member opens a single eBGP session to the exchange's **route
server** (RFC 7947), reducing $N-1$ sessions per member to one.

A route server lives strictly in the control plane and never forwards user packets:

```mermaid
flowchart LR
  edge["edge (.1)"] ---|"Data plane: direct via IXP switch"| isp["isp (.5)"]
  edge -.->|"Control plane: BGP"| rs["rs (.100)"]
  isp -.->|"Control plane: BGP"| rs
```

Two rules keep a route server **transparent** (RFC 7947 §2.2). Trace `isp`'s route `192.0.2.0/24`
(AS `4200000005`, peering IP `192.168.1.5`) as `rs` (AS `65100`, `192.168.1.100`) relays it to
`edge`:

1. **Unchanged `NEXT_HOP` (§2.2.1):** `rs` leaves `192.168.1.5` as `NEXT_HOP` instead of replacing
   it with `192.168.1.100`, so `edge` sends data frames straight across the switch to `isp`.
2. **Unchanged `AS_PATH` (§2.2.2):** `rs` omits its own Autonomous System Number (ASN) `65100` from
   `AS_PATH`, so `edge` sees `[4200000005]`—the exact same path length as a bilateral session.

Omitting `65100` creates a surprise on the client router. Many routers enforce the optional
**first-AS check** (RFC 4271 §6.3), silently rejecting any eBGP `UPDATE` whose leftmost AS does not
match the peer's configured remote AS. Because every route from `rs` (AS `65100`) begins with
*another member's* AS, the session comes up `Established` with `0` prefixes until you disable that
check for the route-server neighbour (`no neighbor <ip> enforce-first-as` on FRR, RFC 7948 §4.5).

### Per-member filtering, path hiding and large communities

Centralising route distribution also concentrates blast radius: if one member accidentally leaks a
more-specific prefix (such as a `/25` inside another member's `/24`), Longest-Prefix Match (LPM)
pulls traffic across the entire exchange toward the leaker. To prevent this, exchanges build strict
per-member inbound prefix filters from **Internet Routing Registry (IRR)** route objects and
Resource Public Key Infrastructure (RPKI) records (RFC 7948 §4.3).

Route servers also guard against **path hiding** (RFC 7947 §2.3): if a route server ran only one
shared Routing Information Base (RIB) and its single best path for a prefix was blocked from
reaching Member C by an export policy, Member C would receive *no* route even when a valid second
path existed. Real route servers avoid this with per-client RIBs or Advertisement of Multiple Paths
(ADD-PATH) (RFC 7911).

Finally, to let members exclude specific peers without abandoning the route server, exchanges
publish **Large BGP Communities** (RFC 8092, path attribute code `32`, 96 bits): three 32-bit
unsigned integers written `GlobalAdmin:Function:Parameter` (RFC 8195 §4.4). Standard 32-bit
communities (RFC 1997, two 16-bit halves) cannot encode 4-byte ASNs above `65535`, whereas
`65100:0:4200000005` cleanly tells `rs` (AS `65100`), function `0` (do not announce), target `isp`
(AS `4200000005`).

```figure
type: header
title: BGP Large Community (RFC 8092 §3), 65100:0:4200000005
fields:
  - {name: Global Administrator, bits: 32, value: 65100, about: "The AS that defines the meaning: the route server's AS"}
  - {name: Local Data Part 1, bits: 32, value: 0, highlight: true, about: "The function, here 0: do not announce to"}
  - {name: Local Data Part 2, bits: 32, value: 4200000005, highlight: true, about: "The parameter, here the peer to skip: isp"}
```

### Reading the `show` output in this lab

In `show bgp summary`, `State/PfxRcd` shows `0` when the session is `Established` but routes were
dropped (check `Withdrawn` or `Inbound filtered` in `show bgp neighbors <ip>`). In
`show bgp ipv4 unicast <prefix>`, read `from <peer>` (the route server `192.168.1.100`) separately
from `NEXT_HOP` (`192.168.1.5`, the actual member), and inspect `Large Community:` and
`Advertised to peers` on `rs` to confirm export control.

## Before you start

- `inet-multihoming-te`: route-maps on a neighbor, and how AS-path length steers traffic.
- `inet-route-leaks`: what a route leak is and why it pulls traffic the wrong way.

## Part 1 — Bilateral peering: one session per pair

### The idea

**Peering** means two networks exchange routes to their *own* customers, for free, so traffic
between them skips the transit provider both pay. The simplest form is **bilateral**: the two
networks agree (often by email), then each configures a Border Gateway Protocol (BGP) session to the
other's address on the peering LAN.

`cdn`'s peering team has already configured its side: neighbor `192.168.1.1`, AS 65001. Until you
configure yours, the session can't come up.

```on:edge
show bgp summary
```

**Predict:** `video` is one switch away from `edge`. Once the session is up, how many hops will
`client`'s traceroute to `video` show, and will `ixp` be one of them?

**Task 1.** Bring up the bilateral session with `cdn`. Use the route-maps already in your config:
`FROM-IXP` accepts what peers send, `TO-IXP` announces only your own prefix.

```on:edge
configure terminal
router bgp 65001
 neighbor 192.168.1.4 remote-as 65004
 neighbor 192.168.1.4 description cdn (bilateral)
 address-family ipv4 unicast
  neighbor 192.168.1.4 route-map FROM-IXP in
  neighbor 192.168.1.4 route-map TO-IXP out
 exit-address-family
end
```

The session takes a few seconds to come up. Then:

```on:edge
show bgp summary
show bgp ipv4 unicast 198.51.100.0/24
```

```vendors
ios-xe:
  cmd: |
    show ip bgp summary
    show ip bgp 198.51.100.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: |
    show bgp summary
    show route protocol bgp 198.51.100.0/24
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```bash on:client
traceroute -n -q1 -w1 198.51.100.10
```

### What happened

The session to `192.168.1.4` reaches `Established` and `PfxRcd` shows 1: cdn's `198.51.100.0/24`,
with the AS path `65004` and next hop `192.168.1.4`. `client`'s traceroute goes `edge` →
`192.168.1.4` → `video`. The switch in the middle forwards Ethernet frames and doesn't appear as a
hop, because it isn't a router.

This works well for one peer. The trouble is the count. If every member of an exchange peers with
every other one, the number of sessions grows with the square of the members:

| Members | Sessions, every pair | Your sessions |
|---|---|---|
| 3 | 3 | 2 |
| 100 | 4,950 | 99 |
| 1,000 | 499,500 | 999 |

Large exchanges have close to a thousand members. Each of your sessions needs an email thread, a
config change on both sides, and monitoring forever. Big networks don't answer small networks'
emails. `isp`, for example, hasn't replied to yours.

## Part 2 — Multilateral peering: the route server

### The idea

A **route server** is a BGP speaker run by the exchange. Every member peers with it once, sends it
their routes, and receives everyone else's. One session gets you routes from every member who uses
it. This is **multilateral** peering (Request for Comments (RFC) 7947, RFC 7948 §3).

The key word is *transparent*. The route server only passes routes around; it never carries
traffic. Two rules make that work (RFC 7947 §2.2):

- **Next hop unchanged.** A route from `isp` keeps `isp`'s own address, `192.168.1.5`, as next hop,
  so your packets go straight to `isp` across the switch (§2.2.1).
- **AS path unchanged.** The route server doesn't add its AS, 65100, so the path you see is just
  `4200000005`, the same length as if you peered with `isp` directly (§2.2.2).

```mermaid
sequenceDiagram
    participant isp
    participant rs
    participant edge
    isp->>rs: 192.0.2.0/24, path 4200000005, next hop .5
    rs->>edge: 192.0.2.0/24, path 4200000005, next hop .5
    Note over edge,isp: packets go edge to isp, never through rs
```

```show
title: Routes via the route server, packets direct
text: Control plane goes through rs; the data plane skips it.
simulate:
  - {path: [isp, ixp, rs], label: "UPDATE 192.0.2.0/24", color: "#1c7ed6"}
  - {path: [rs, ixp, edge], label: "UPDATE, next hop .5", color: "#1c7ed6", at: 1.6}
  - {path: [client, edge, ixp, isp, home], label: "ICMP to home", color: "#e8590c", at: 3.4}
```

**Predict:** you configure a session to `rs` in AS 65100. The first route it sends you has the AS
path `4200000005`. Does anything about that path look wrong to a router that checks it carefully?

**Task 2.** Peer with the route server:

```on:edge
configure terminal
router bgp 65001
 neighbor 192.168.1.100 remote-as 65100
 neighbor 192.168.1.100 description IXP route server
 address-family ipv4 unicast
  neighbor 192.168.1.100 route-map FROM-IXP in
  neighbor 192.168.1.100 route-map TO-RS out
 exit-address-family
end
```

Wait a few seconds, then:

```on:edge
show bgp summary
show bgp neighbors 192.168.1.100
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 192.168.1.100
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show bgp neighbor 192.168.1.100
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

The session is `Established`, but `PfxRcd` is 0. In the neighbor details, `Withdrawn` has gone up:
`edge` received routes and threw them away.

That's the **first-AS check**. A router may check that the leftmost AS in a path is the AS of the
peer that sent it (RFC 4271 §6.3). It catches a peer passing on a route while pretending it's
someone else's. FRR does this by default. A route server breaks the rule on purpose: it's AS 65100,
but every path it sends starts with somebody else. So you turn the check off for this one neighbor
(RFC 7948 §4.5), and ask the route server to send its routes again:

```on:edge
configure terminal
router bgp 65001
 no neighbor 192.168.1.100 enforce-first-as
end
clear bgp ipv4 unicast 192.168.1.100 soft in
```

```on:edge
show bgp ipv4 unicast
show bgp ipv4 unicast 192.0.2.0/24
```

```bash on:client
traceroute -n -q1 -w1 192.0.2.10
```

### What happened

`edge` now has `192.0.2.0/24`, shown as `4200000005` from `192.168.1.100` with next hop
`192.168.1.5`. Read that line closely: learned *from* the route server, but *via* `isp`. The
traceroute agrees: `edge` → `192.168.1.5` → `home`. The route server is nowhere in the data path.
If it crashed now, the routes would age out, but no packet would notice it was gone.

Your existing routes stayed: cdn's `198.51.100.0/24` now arrives twice, once on the bilateral session
and once through `rs`. Many networks keep bilateral sessions with their biggest peers and use the
route server for everyone else.

Now look at the whole table. There's a `198.51.100.0/25` from `isp`. That's half of *cdn's* space.

```bash on:client
traceroute -n -q1 -w1 198.51.100.10
```

Traffic to `video` now goes `edge` → `isp` → `cdn` → `video`. The longest matching prefix wins, so
`isp`'s `/25` beats cdn's own `/24`, even on your bilateral session. Fixing that is Part 3.

## Part 3 — Filtering at the route server

### The idea

Peering with one route server means trusting what every member tells it. One member's typo now
reaches every member at once. That's a **route leak**: someone announcing routes they have no right
to announce (`inet-route-leaks`).

Here, `isp`'s engineer added a static route to `198.51.100.0/25` for a test last week, and isp's
`network` statement announces it. Nothing malicious, just a forgotten line, but `edge`'s traffic for
half of cdn now takes a detour through `isp`.

You could filter it on `edge`. But then every member has to spot it and filter it themselves. The
exchange can do it once, for everyone, because it knows which prefixes each member is allowed to
announce. Members register their prefixes in an **Internet Routing Registry (IRR)** or sign them
with Resource Public Key Infrastructure (RPKI). The exchange builds an inbound filter per member from
those records (RFC 7948 §4.3, §4.6.2). Say `isp` registered `192.0.2.0/24` only.

```on:rs
show bgp ipv4 unicast neighbors 192.168.1.5 routes
```

`isp` sends four routes, and only one is its own. Besides the `/25`, it passes back cdn's and your
routes, which it learned from `rs`, with its own AS in front. `rs` didn't pick those because their
paths are longer, but they're leaks too.

```mermaid
flowchart TD
    A["route from isp"] --> B{"in isp's registered prefixes?"}
    B -->|"yes: 192.0.2.0/24"| C["accept, pass to members"]
    B -->|"no"| D["drop at the route server"]
```

**Predict:** you'll change a filter on `rs`, not on `edge`. Will `edge` need any change of its own
to lose the `/25`?

**Task 3.** You're now the exchange's operator. On `rs`, accept only `isp`'s registered prefix:

```on:rs
configure terminal
ip prefix-list ISP-ALLOWED seq 10 permit 192.0.2.0/24
route-map FROM-ISP permit 10
 match ip address prefix-list ISP-ALLOWED
exit
end
```

FRR re-runs the inbound policy on its own a few seconds after the change. Then:

```on:rs
show bgp ipv4 unicast neighbors 192.168.1.5 routes
show bgp neighbors 192.168.1.5
```

```on:edge
show ip route 198.51.100.10
```

```bash on:client
traceroute -n -q1 -w1 198.51.100.10
```

### What happened

`rs` now holds only `192.0.2.0/24` from `isp`, and its neighbor details show `Inbound filtered: 3`.
A route-map denies anything it doesn't permit, so the three leaked routes fall through and are
dropped. `rs` withdraws the `/25` from every member. On `edge`, the best match for `198.51.100.10`
is the `/24` via `192.168.1.4` again, and the traceroute goes straight to `cdn`. `edge` changed
nothing: `rs` sent a withdrawal, and every member's table followed.

`isp` still announces the `/25`; you can see it on `isp` with `show bgp ipv4 unicast`. The exchange
can't fix a member's config, only refuse to spread its mistakes. Note that cdn's own inbound filter
already rejected the `/25`: cdn never accepts its own space from a peer. Without that, cdn would have
sent its own traffic to `isp`, which sends it back, a forwarding loop.

## Part 4 — Steering with large communities

### The idea

A route server gives everyone's routes to everyone. But peering is a business choice. Your peering
policy says you only peer with networks that have signed your peering agreement, and `isp` hasn't.
With a bilateral session you'd simply not configure it. With the route server, you need a way to say
"send my prefix to everyone except `isp`".

Exchanges publish **action communities** for this, like the upstream communities in
`inet-multihoming-te`. You tag your route; the route server reads the tag. The classic
**community** (RFC 1997) is 32 bits, written `AS:value`, 16 bits each. `isp`'s AS, 4200000005,
doesn't fit in 16 bits (the maximum is 65535). So exchanges use **large communities** (RFC 8092):
three 32-bit numbers, written `a:b:c`.

```figure
type: header
title: BGP Large Community (RFC 8092 §3), 65100:0:4200000005
fields:
  - {name: Global Administrator, bits: 32, value: 65100, about: "The AS that defines the meaning: the route server's AS"}
  - {name: Local Data Part 1, bits: 32, value: 0, highlight: true, about: "The function, here 0: do not announce to"}
  - {name: Local Data Part 2, bits: 32, value: 4200000005, highlight: true, about: "The parameter, here the peer to skip: isp"}
```

Your exchange's scheme, which follows RFC 8195 §4.4:

| Large community | `rs` does |
|---|---|
| `65100:0:<peer-AS>` | does not announce this route to `<peer-AS>` |

```on:rs
show bgp ipv4 unicast 203.0.113.0/24
```

```vendors
ios-xe:
  cmd: show ip bgp 203.0.113.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 203.0.113.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

Under `Advertised to peers` you'll see all three members, including `isp`.

**Predict:** once you tag your prefix, `isp` loses its route to `203.0.113.0/24`. Can `client` still
reach `home`? Think about both directions.

**Task 4.** Tag your announcement to the route server:

```on:edge
configure terminal
route-map TO-RS permit 10
 set large-community 65100:0:4200000005 additive
exit
end
```

```on:rs
show bgp ipv4 unicast 203.0.113.0/24
```

```vendors
ios-xe:
  cmd: show ip bgp 203.0.113.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 203.0.113.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:isp
show bgp ipv4 unicast 203.0.113.0/24
```

```on:cdn
show bgp ipv4 unicast 203.0.113.0/24
```

```bash on:client
traceroute -n -q1 -w1 -m5 192.0.2.10
```

### What happened

On `rs` your route now carries `Large Community: 65100:0:4200000005`, and `Advertised to peers`
lists `192.168.1.1` and `192.168.1.4` only. `rs`'s outbound route-map toward `isp` matches the tag
and denies the route, so `isp` reports `Network not in table`. `cdn` still has two paths to you.

The traceroute to `home` shows `edge` and then only `*`. Your packets still reach `isp`: you didn't
stop *accepting* isp's routes, only stopped *announcing* yours. But `isp` has no route back, so every
reply is lost, even isp's own "time exceeded" for hop 2. In a real network, `isp` would reach you through transit, and that's the point: traffic
from `isp` now arrives over the link you pay for, under your policy. To stop sending to `isp` across
the exchange as well, you'd filter `192.0.2.0/24` on your inbound route-map.

## Implementation notes

- **First-AS check.** FRR enforces it by default (`no neighbor X enforce-first-as` disables it per
  neighbor). Other implementations call it something else, and some turn it off automatically when
  they detect a route server. RFC 7947 §2.2.2.2 only requires that it *can* be disabled.
- **`route-server-client`.** On `rs`, each neighbor has this setting under the address family. It
  is what keeps the next hop and AS path unchanged; `show bgp neighbors 192.168.1.5` on `rs` says
  `NEXT_HOP is propagated unchanged to this neighbor`. Without it, FRR would behave as a normal eBGP
  router: prepend 65100 and, in many cases, set itself as next hop.
- **Stripping action communities.** Production route servers remove their own action communities
  before passing a route on. This lab's `rs` doesn't, which is why `cdn` sees your tag.
- **Path hiding.** A plain route server picks one best path per prefix and sends only that. If its
  best path is filtered toward a member, that member gets nothing, even if a second path would have
  been allowed. RFC 7947 §2.3 describes the problem and its fixes: a separate Routing Information Base (RIB) per member, or sending several paths per prefix with ADD-PATH (Advertisement of Multiple Paths, RFC 7911).

## Verify

```console
labctl check inet-ixp-route-servers
```

## Further consideration

1. Most exchanges run two route servers on different hardware. Since neither carries traffic, what
   actually breaks if both fail at once, and how quickly?
2. The route server's prefix filters are built from IRR records, which anyone can create. How would
   an attacker exploit that, and how does RPKI Route Origin Validation change it?
3. A large content network keeps bilateral sessions with its top 50 peers and refuses route servers
   entirely. What does it gain, and what does it give up?
4. An exchange's peering LAN is one big broadcast domain shared by hundreds of networks. What could
   one misbehaving member do at layer 2, and what should the exchange filter on the switch ports?

## Reference

- [RFC 7947 §2.2](https://www.rfc-editor.org/rfc/rfc7947#section-2.2): route server attribute transparency, next hop and AS path (Part 2)
- [RFC 7947 §2.3](https://www.rfc-editor.org/rfc/rfc7947#section-2.3): per-client policy and path hiding (Implementation notes)
- [RFC 7948 §3](https://www.rfc-editor.org/rfc/rfc7948#section-3): multilateral interconnection (Part 2)
- [RFC 7948 §4.3](https://www.rfc-editor.org/rfc/rfc7948#section-4.3) and [§4.6.2](https://www.rfc-editor.org/rfc/rfc7948#section-4.6.2): prefix leak mitigation and IRR-based filters (Part 3)
- [RFC 7948 §4.5](https://www.rfc-editor.org/rfc/rfc7948#section-4.5): clients disabling the AS-path consistency check (Part 2)
- [RFC 4271 §6.3](https://www.rfc-editor.org/rfc/rfc4271#section-6.3): the optional first-AS check (Part 2)
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997): standard 32-bit communities (Part 4)
- [RFC 8092 §3](https://www.rfc-editor.org/rfc/rfc8092#section-3): the large community encoding (Part 4)
- [RFC 8195 §4.4](https://www.rfc-editor.org/rfc/rfc8195#section-4.4): route server prefix distribution control with large communities (Part 4)
- [RFC 6996](https://www.rfc-editor.org/rfc/rfc6996): private AS numbers, including the 4-byte range used for `isp` (Scenario)
- [FRR: BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor X route-server-client` (Parts 2–3)
- [FRR: `enforce-first-as`](https://docs.frrouting.org/en/latest/bgp.html#clicmd-bgp-enforce-first-as): enabled by default, and the advice to disable it toward a route server (Part 2)
- [FRR: `set large-community`](https://docs.frrouting.org/en/latest/bgp.html#clicmd-set-large-community-LARGE-COMMUNITY-additive) and [`match large-community`](https://docs.frrouting.org/en/latest/bgp.html#clicmd-match-large-community-LINE-exact-match) (Part 4)
