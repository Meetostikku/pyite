# Fighting DDoS: remote triggered blackholing

## Scenario

You run `edge` (Autonomous System (AS) 65001), the border router of a small online shop. Your
prefix `203.0.113.0/24` holds two servers: `web`, the shop itself, and `mail`. You buy Internet
access from one upstream, `up` (AS 65002), over a single link.

It's Friday evening and someone is flooding you. In real life this is a Distributed Denial of
Service (DDoS) attack: thousands of hijacked machines sending more traffic than your link can carry.
In the lab it's one host, `bot`, sending a few pings a second. Your job: get the flood dropped
*before* it reaches your link, first for `mail`, then for `web`, without taking the shop offline for
real customers like `user`.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | your border router (FRR) | 65001 | lo `10.255.0.1`, eth1 `10.0.1.0/31` → up, eth2 `203.0.113.1/25` → web, eth3 `203.0.113.129/25` → mail |
| `up` | your upstream provider (FRR) | 65002 | lo `10.255.0.2`, eth1 `10.0.1.1/31` → edge, eth2 `10.0.2.0/31` → inet |
| `inet` | the rest of the Internet (SR Linux) | 65010 | system0 `10.255.0.10`, e1-1 `10.0.2.1/31` → up, e1-2 `192.0.2.1/24` → bot, e1-3 `198.51.100.1/24` → user |
| `web` | your shop | | `203.0.113.10` |
| `mail` | your mail server | | `203.0.113.130` |
| `bot` | the attacker | | `192.0.2.66` |
| `user` | a real customer | | `198.51.100.10` |

## Concepts for this lab

For the full background on source validation and Distributed Denial of Service (DDoS) mitigation,
read `inet-reading-spoofing-and-ddos`. Everything you need for this lab is taught here.

### Why volumetric DDoS must be dropped upstream

A **volumetric DDoS attack** overwhelms the bandwidth of your access circuit—for example, pushing
20 Gbit/s of flood traffic toward a 1 Gbit/s upstream link. The upstream router's egress queue
overflows and tail-drops 95% of all packets indiscriminately, killing legitimate customers alongside
the flood. Installing an Access Control List (ACL) on your own edge router cannot save the link
because the attack packets have already consumed the pipe on their way in.

The drop must move upstream to your provider's border routers, which have far more capacity. Because
you cannot log in to your provider's routers, you signal the drop over the one authenticated control
channel you already share: Border Gateway Protocol (BGP).

```mermaid
flowchart LR
  A["Destination RTBH (RFC 7999)"] -->|"Drops all traffic TO victim /32"| D["Saves link; victim offline"]
  B["Source RTBH (RFC 5635)"] -->|"Drops all traffic FROM attacker /32"| E["Victim stays online; non-spoofed only"]
  C["BGP FlowSpec (RFC 8955)"] -->|"Drops matching header fields (port/proto)"| F["Victim stays online; surgical"]
```

### Destination-based RTBH (Request for Comments (RFC) 5635 §3 & RFC 7999)

**Remotely Triggered Blackhole (RTBH)** filtering lets you instruct your upstream to discard all
traffic destined for a single attacked host (`/32` in IPv4, `/128` in IPv6) in three steps:

1. **Trigger:** you originate a `/32` route for the attacked address—typically by adding a static
   `blackhole` route with a tag (such as `666`) and redistributing it into BGP with the well-known
   **BLACKHOLE** community **`65535:666`** (RFC 7999 §5).
2. **Validate and rewrite:** your upstream verifies that the `/32` falls inside a prefix you are
   authorised to announce (so one customer cannot blackhole another's server), rewrites its
   `NEXT_HOP` to a pre-configured discard address (`192.0.0.66`, routed to `blackhole`/`Null0` on
   every provider border), and attaches **`NO_EXPORT`** (`65535:65281`) or **`NO_ADVERTISE`**
   (`65535:65282`) so the `/32` stays inside the upstream's Autonomous System (AS) (RFC 7999 §3.2).
3. **Drop by LPM:** by **Longest-Prefix Match (LPM)**, the `/32` blackhole overrides your covering
   `/24` in the upstream's Forwarding Information Base (FIB), silently discarding every packet for
   the attacked host before it enters your link while every other host in your `/24` stays online.

Never attach `NO_EXPORT` yourself before advertising over external BGP (eBGP), or your own router
will refuse to send the `/32` to the upstream. The trade-off of destination RTBH is bluntness: both
attackers and real users lose access to the blackholed host, sacrificing one server to save the
link and every other service behind it.

### Source-based RTBH (RFC 5635 §4)

When the attacked host cannot be taken offline and the flood comes from a small set of non-spoofed
source addresses, **source-based RTBH** drops traffic *from* the attacker while keeping the victim
reachable. It relies on two mechanisms working together on the upstream's Internet-facing edge:

1. **Loose Unicast Reverse Path Forwarding (uRPF)** (RFC 3704 §2.4, Linux `rp_filter=2`), which
   checks the packet's *source* Internet Protocol (IP) address against the FIB and drops any packet
   whose source has no usable route.
2. **A `/32` blackhole route for the attacker's source IP** (`192.0.2.66/32`). On its own, a
   blackhole route only drops *return* traffic going *to* the attacker—the flood would still hit
   your server. Because loose uRPF treats a blackhole route as unusable, pairing the two drops the
   attacker's inbound packets on ingress before they ever touch your link.

### BGP FlowSpec (RFC 8955)

When an attack uses thousands of spoofed sources (breaking source RTBH) and you cannot sacrifice the
victim IP (ruling out destination RTBH), **BGP FlowSpec** (RFC 8955, Address Family Identifier (AFI)
`1`/`2`, Subsequent Address Family Identifier (SAFI) `133`) distributes surgical match-and-action
rules as BGP Network Layer Reachability Information (NLRI). A single rule can combine up to 12
packet-header components—such as destination prefix, IP protocol, and source or destination
ports—paired with an Extended Community action like `traffic-rate 0` (drop, RFC 8955 §7). Receivers
validate that the advertising peer also originates the best path for that destination prefix
(RFC 8955 §6) before installing the rule in forwarding hardware.

```figure
type: header
title: BGP FlowSpec NLRI (RFC 8955 §4) with a destination, protocol and source-port component
fields:
  - {name: NLRI Length, short: Len, bits: 8, about: "Length of the rule in bytes"}
  - {name: Component Type, short: Type, bits: 8, value: 1, about: "1 means Destination Prefix"}
  - {name: Prefix Length, bits: 8, about: "Length of the destination prefix"}
  - {name: Destination Prefix, bits: var, highlight: true, about: "Only as many bytes as the prefix length needs"}
  - {name: Component Type, short: Type, bits: 8, value: 3, about: "3 means IP Protocol"}
  - {name: Operator, short: Op, bits: 8, about: "End-of-list flag, value size and comparison (equal here)"}
  - {name: Value, bits: 8, about: "IP protocol number"}
  - {name: Component Type, short: Type, bits: 8, value: 6, about: "6 means Source Port"}
  - {name: Operator, short: Op, bits: 8, about: "End-of-list flag, value size and comparison (equal here)"}
  - {name: Value, bits: 16, about: "Source port number"}
```

```figure
type: header
title: Traffic-rate action, an Extended Community carried with the rule (RFC 8955 §7.3)
fields:
  - {name: Type, bits: 8, value: "0x80", about: "Transitive experimental community"}
  - {name: Sub-Type, bits: 8, value: "0x06", about: "0x06 means traffic-rate"}
  - {name: Local Administrator, short: AS, bits: 16, about: "AS number of the router that set it"}
  - {name: Rate, bits: 32, value: 0, highlight: true, about: "Bytes per second as a floating-point number; 0 drops everything"}
```

### Reading the `show` output in this lab

- `show bgp ipv4 unicast 203.0.113.130/32` on `up` shows `Community: blackhole no-export` and the
  rewritten discard next hop `192.0.0.66`.
- `show ip route <ip>` shows `unreachable (blackhole)` when the route resolves to discard in the
  Routing Information Base (RIB) and FIB.
- `nstat -az TcpExtIPReversePathFilter` on `up` counts every packet dropped on ingress by loose
  uRPF once the attacker's source IP resolves to a blackhole route.

## Before you start

- `inet-multihoming-te`: upstream action communities.
- `inet-anti-spoofing`: loose Unicast Reverse Path Forwarding (uRPF), which Part 3 reuses.

## Part 1 — A flood you can't filter yourself

### The idea

A **volumetric** attack doesn't exploit a bug. It just sends more bytes than your link can carry.
Picture a 1 Gbit/s link to `up` and 20 Gbit/s of junk heading for `web`. `up`'s router has to squeeze
20 Gbit/s into a 1 Gbit/s link, so it drops 95% of everything at random, junk and real customers
alike.

Your own router can't help. By the time a packet reaches `edge`, it has already used the link. A
filter on `edge` could throw the junk away, but the real traffic was already lost upstream. Think of
a flooded road: closing your own driveway doesn't stop the traffic jam on the street.

```mermaid
flowchart LR
    B["bot: 20 Gbit/s"] --> U["up"]
    R["user: real traffic"] --> U
    U -->|"1 Gbit/s link: full"| E["edge"]
    E --> W["web"]
```

So the drop has to happen at `up`, or further out. You can't log in to `up`'s routers, but you have
a Border Gateway Protocol (BGP) session with them. BGP is the one channel you have for telling `up`
what to do with traffic for your addresses.

### See it happen

The **Tests** panel has the attack as a button. Or start it from `bot`: ten pings a second for 20
seconds, a lab-sized flood.

```show
title: The flood crosses your link
text: Run the attack test, then watch ICMP arrive on edge's link to up.
live:
  link: edge:eth1
  filter: icmp or icmp6
  match: request
simulate:
  - {path: [bot, inet, up, edge, web], label: "flood", color: "#c92a2a", every: 0.5, count: 6}
  - {path: [user, inet, up, edge, web], label: "real customer", color: "#e8590c", at: 1.2}
```

**Predict:** the attack is aimed at `mail`. Which of your links and routers does every attack packet
cross before anything can drop it?

```bash on:bot
ping -i 0.1 -c 200 -W1 203.0.113.130
```

While it runs, watch the flood arrive over your link:

```bash on:edge
timeout 5 tcpdump -ni eth1 icmp
```

### What happened

`edge`'s capture shows a steady stream of `ICMP echo request` from `192.0.2.66` to
`203.0.113.130`, coming in from `up`. In the lab the link copes. At real volumes, those packets would
be the ones filling it. To stop them before they arrive, `up` must drop them, and you need a way to
ask.

## Part 2 — Destination blackholing: "drop everything for this address"

### The idea

Most providers offer **Remotely Triggered Blackhole (RTBH)** filtering. You announce one of your own addresses
as a `/32` with a special community, and the provider routes all traffic for that address into a
**blackhole**: a route that silently discards packets (Request for Comments (RFC) 5635 §3).

The community is standard: **BLACKHOLE**, `65535:666` (RFC 7999 §5). `up`'s documentation says:

| You send | `up` does |
|---|---|
| a `/32` inside your `203.0.113.0/24`, community `65535:666` | sets its next hop to a discard address and adds `NO_EXPORT` |

The `/32` is more specific than your `/24`, so it wins at `up` without touching your other addresses.
**`NO_EXPORT`** keeps it inside `up`'s network: a blackhole route for your server should never travel
around the Internet (RFC 7999 §3.2).

Here's the catch: the blackhole drops *everything* for that address, attack and real traffic alike.
The attacker wanted `mail` unreachable. Blackholing makes it unreachable, but saves your link and
everything else behind it. It's a trade you make for a server you can live without for an hour.

```mermaid
sequenceDiagram
    participant edge
    participant up
    participant inet
    edge->>up: UPDATE 203.0.113.130/32, BLACKHOLE
    Note over up: next hop = discard, add NO_EXPORT
    Note over up,inet: not passed on to inet
    inet->>up: flood for 203.0.113.130
    Note over up: dropped here
```

**Predict:** after you announce the `/32`, can `user` still reach `mail`? Can it still reach `web`?

**Task 1.** Blackhole `mail`. The usual trigger is a static route with a tag, redistributed into
BGP with the community. Your `TO-UP` route-map already allows a `/32` of yours tagged BLACKHOLE.

```on:edge
configure terminal
ip route 203.0.113.130/32 blackhole tag 666
route-map RTBH permit 10
 match tag 666
 set community blackhole additive
exit
router bgp 65001
 address-family ipv4 unicast
  redistribute static route-map RTBH
 exit-address-family
end
```

```on:edge
show bgp ipv4 unicast neighbors 10.0.1.1 advertised-routes
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.1.1 advertised-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route advertising-protocol bgp 10.0.1.1
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:up
show bgp ipv4 unicast 203.0.113.130/32
show ip route 203.0.113.130
```

```vendors
ios-xe:
  cmd: show ip bgp 203.0.113.130/32
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 203.0.113.130/32 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:inet
show network-instance default route-table ipv4-unicast prefix 203.0.113.0/24
```

Start the attack on `mail` again, and test from `user`:

```bash on:bot
ping -i 0.1 -c 50 -W1 203.0.113.130
```

```bash on:user
ping -c3 -W1 203.0.113.130
ping -c3 -W1 203.0.113.10
```

### What happened

`up` now has `203.0.113.130/32` with `Community: blackhole no-export` and next hop `192.0.0.66`,
which resolves to `unreachable (blackhole)`. `inet` still knows only your `/24`, because `NO_EXPORT`
stopped `up` from passing the `/32` on. `bot`'s pings all fail, and nothing reaches your link: run
the capture on `edge` again if you want to see the silence.

`user` can't reach `mail` either. That's the attack completed, on purpose. `web` is untouched: only
the one `/32` is blackholed.

Notice that `edge` sent the `/32` *without* `NO_EXPORT`. If you add it yourself, your own router
refuses to send the route to `up`, because `up` is in another AS. Leave that to the receiver.

## Part 3 — Source blackholing: "drop everything from them"

### The idea

Now the attack moves to `web`. Blackholing `web` would close the shop, which is exactly what the
attacker wants. You'd rather drop traffic *from* the attacker and let everyone else in.

**Source-based RTBH** does that with two pieces you've met (RFC 5635 §4):

1. A blackhole route *to* the attacker's address on `up`'s border router.
2. **Loose uRPF** on the interface the attack arrives on. It drops any packet whose source has no
   usable route back. A source whose route is a blackhole counts as having none.

`up` already runs loose uRPF on `eth2`, its link to `inet`. With a full routing table it drops almost
nothing, so it's harmless until a blackhole route switches it on for one source.

```mermaid
flowchart TD
    A["packet in on up eth2, from 192.0.2.66"] --> B{"route back to 192.0.2.66?"}
    B -->|"normal route"| C["forward to edge"]
    B -->|"blackhole route"| D["drop: uRPF fails"]
```

```bash on:up
sysctl net.ipv4.conf.eth2.rp_filter
```

**Predict:** `up` adds the blackhole route for `192.0.2.66`, but imagine uRPF were off. Would `bot`'s
pings still reach `web`? Would `bot` notice any difference?

**Task 2.** You've called `up`'s Network Operations Center (NOC) and they agreed to blackhole the
attacker's source. As `up`'s operator, add it:

```on:up
configure terminal
ip route 192.0.2.66/32 blackhole
end
```

```on:up
show ip route 192.0.2.66
```

```vendors
ios-xe:
  cmd: show ip bgp 192.0.2.66/32
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 192.0.2.66/32
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```bash on:up
nstat -az TcpExtIPReversePathFilter
```

```bash on:bot
ping -c5 -W1 203.0.113.10
```

```bash on:user
ping -c3 -W1 203.0.113.10
```

```bash on:up
nstat -az TcpExtIPReversePathFilter
```

### What happened

`bot`'s five pings fail, and `up`'s `TcpExtIPReversePathFilter` counter goes up by five: loose uRPF
dropped them on the way *in*, so they never used your link. `user` still reaches `web`.

The answer to the prediction: without uRPF, the blackhole route only drops traffic *to* `bot`. Its
pings would still reach `web` and fill your link, and only `web`'s replies would die. The pair only
works together.

Real attacks come from thousands of sources, often spoofed, so a list of sources is never complete.
Source blackholing is for a handful of heavy hitters. Big providers put the trigger on one router and
send it to every border router over BGP, with a discard next hop, so one line protects every
entrance.

## Part 4 — Finer than a blackhole: FlowSpec

### The idea

Both blackholes are blunt: every packet to one address, or from one address. Most floods have a
shape. A Domain Name System (DNS) reflection flood (`inet-anti-spoofing`) is User Datagram Protocol
(UDP) traffic from source port 53, aimed at one address. **BGP FlowSpec** (RFC 8955) sends that shape as a BGP route: a match on packet fields, plus
an action.

| Match | Action |
|---|---|
| destination `203.0.113.10/32`, protocol UDP, source port 53 | drop (traffic rate 0, §7) |

The receiving router turns it into a filter in its forwarding hardware. Web traffic to `203.0.113.10`
keeps flowing; only the reflected DNS dies.

**Predict:** compared with the destination blackhole in Part 2, what does `user` notice while this
rule is active? Providers usually accept FlowSpec only for destinations
inside the customer's own prefix, the same rule as for blackholes.

```show
title: A FlowSpec rule, then a filtered flood
text: The rule travels like a route; the drop happens at up's border.
simulate:
  - {from: edge, to: up, label: "FlowSpec: UDP sport 53 → .10", color: "#1c7ed6"}
  - {path: [bot, inet, up], label: "DNS flood, dropped", color: "#c92a2a", at: 1.4}
  - {path: [user, inet, up, edge, web], label: "web traffic", color: "#e8590c", at: 2.2}
```

### Why it isn't run here

Nothing in this lab can originate a FlowSpec rule. FRR 10.4 can accept FlowSpec routes from a peer
(`address-family ipv4 flowspec`), but has no command to create one. Nokia documents BGP FlowSpec for
SR Linux 26.10 (drop actions only), but the SR Linux 25.10 image in this lab has no FlowSpec address
family. In practice FlowSpec rules come from a DDoS detection system or a dedicated controller.

## Implementation notes

- **Discard next hop on FRR.** `up` rewrites the next hop to `192.0.0.66`, routed to a blackhole.
  FRR only lets a route from a directly connected eBGP peer use a next hop that isn't on the link
  when the session has `disable-connected-check`, which `up.conf` sets.
- **Linux uRPF and blackholes.** Linux `rp_filter=2` treats a blackhole route as no route, which is
  what makes source RTBH work on `up`. The lab's FRR image turns `rp_filter` off at boot, so this lab
  sets it again in `up`'s `exec` in `lab.yaml`.
- **Withdrawing.** Removing the static route withdraws the `/32` and the blackhole ends at once.
  Teams often attach an expiry to every blackhole so a forgotten one doesn't silently keep a server
  offline.

## Verify

```console
labctl check inet-ddos-rtbh
```

## Further consideration

1. `up` blackholes your `/32`, but `up`'s own links from its upstreams are now full too. What would
   `up` do next, and what does that mean for how far out RTBH should reach?
2. A provider accepts BLACKHOLE from customers. What has to be true of its filters so that a customer
   can't blackhole someone else's address, and what happens if one is missing?
3. An attacker spoofs random source addresses. Which of today's tools still help, and which become
   useless?
4. Many networks buy a "scrubbing" service instead: traffic is diverted through a cleaning center
   that drops the junk and returns the rest. How would BGP do the diversion, and what does it cost
   in latency and trust?

## Reference

- [RFC 5635 §3](https://www.rfc-editor.org/rfc/rfc5635#section-3): destination-based RTBH (Part 2)
- [RFC 5635 §4](https://www.rfc-editor.org/rfc/rfc5635#section-4): source-based RTBH with uRPF (Part 3)
- [RFC 7999 §5](https://www.rfc-editor.org/rfc/rfc7999#section-5): the BLACKHOLE community value, 65535:666 (Part 2)
- [RFC 7999 §3.2](https://www.rfc-editor.org/rfc/rfc7999#section-3.2): keeping blackholes local with NO_EXPORT or NO_ADVERTISE (Part 2)
- [RFC 3704 §2.4](https://www.rfc-editor.org/rfc/rfc3704#section-2.4): loose uRPF (Part 3)
- [RFC 8955 §7](https://www.rfc-editor.org/rfc/rfc8955#section-7): FlowSpec traffic filtering actions (Part 4)
- [FRR: BGP](https://docs.frrouting.org/en/latest/bgp.html): the `blackhole` well-known community, `disable-connected-check` (Parts 2–3)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `rp_filter` (Part 3)
- [SR Linux: BGP](https://documentation.nokia.com/srlinux/26-10/books/routing-protocols/bgp.html): BGP FlowSpec in SR Linux 26.10 (Part 4)
