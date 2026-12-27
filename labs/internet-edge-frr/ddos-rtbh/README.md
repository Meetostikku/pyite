# Fighting DDoS: remote triggered blackholing

## Before you start

- `inet-multihoming-te`: upstream action communities.
- `inet-anti-spoofing-frr`: loose Unicast Reverse Path Forwarding (uRPF), which Part 3 reuses.

## Scenario

You run `edge` (Autonomous System (AS) 65001), the border router of a small online shop. Your
prefix `203.0.113.0/24` holds two servers: `web`, the shop itself, and `mail`. You buy Internet
access from one upstream, `up` (AS 65002), over a single link.

It's Friday evening and someone is flooding you. In real life this is a Distributed Denial of
Service (DDoS) attack: thousands of hijacked machines sending more traffic than your link can carry.
In the lab it's one host, `bot`, sending a few pings a second. Your job is to get the flood dropped
*before* it reaches your link: first for `mail`, then for `web`. And you must not take the shop
offline for real customers like `user`.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | your border router (FRR) | 65001 | lo `10.255.0.1`, eth1 `10.0.1.0/31` → up, eth2 `203.0.113.1/25` → web, eth3 `203.0.113.129/25` → mail |
| `up` | your upstream provider (FRR) | 65002 | lo `10.255.0.2`, eth1 `10.0.1.1/31` → edge, eth2 `10.0.2.0/31` → inet |
| `inet` | the rest of the Internet (FRR) | 65010 | lo `10.255.0.10`, eth1 `10.0.2.1/31` → up, eth2 `192.0.2.1/24` → bot, eth3 `198.51.100.1/24` → user |
| `web` | your shop | | `203.0.113.10` |
| `mail` | your mail server | | `203.0.113.130` |
| `bot` | the attacker | | `192.0.2.66` |
| `user` | a real customer | | `198.51.100.10` |

## Concepts for this lab

For the full background on source validation and DDoS mitigation, read
`inet-reading-spoofing-and-ddos`. Everything you need for this lab is taught here.

### Why volumetric DDoS must be dropped upstream

A **volumetric DDoS attack** sends more bytes than your access circuit can carry. For example, 20
Gbit/s of flood traffic heads for a 1 Gbit/s upstream link. The upstream router's egress queue
overflows, and it tail-drops 95% of all packets without choosing, so legitimate customers die
alongside the flood. An Access Control List (ACL) on your own edge router can't save the link. By
the time the attack packets reach it, they have already used up the pipe on their way in.

So the drop must move upstream, to your provider's border routers, which have far more capacity.
You can't log in to your provider's routers. But you already share one authenticated control
channel with them, Border Gateway Protocol (BGP), and you can signal the drop over it. This lab
uses three such signals:

```mermaid
flowchart LR
  A["Destination RTBH (RFC 7999)"] -->|"Drops all traffic TO victim /32"| D["Saves link; victim offline"]
  B["Source RTBH (RFC 5635)"] -->|"Drops all traffic FROM attacker /32"| E["Victim stays online; non-spoofed only"]
  C["BGP FlowSpec (RFC 8955)"] -->|"Drops matching header fields (port/proto)"| F["Victim stays online; surgical"]
```

### Destination-based RTBH (Request for Comments (RFC) 5635 §3 and RFC 7999)

**Remotely Triggered Blackhole (RTBH)** filtering lets you ask your upstream to discard all traffic
for a single attacked host: a `/32` in IPv4, a `/128` in IPv6. It takes three steps:

1. **Trigger.** You originate a `/32` route for the attacked address. Typically you add a static
   `blackhole` route with a tag (such as `666`). Then you redistribute it into BGP with the
   well-known **BLACKHOLE** community, **`65535:666`** (RFC 7999 §5).
2. **Validate and rewrite.** Your upstream checks that the `/32` falls inside a prefix you are
   authorized to announce, so one customer can't blackhole another's server. It rewrites the
   route's `NEXT_HOP` to a pre-configured discard address, `192.0.0.66`. On every provider border
   router that address is routed to `blackhole` or `Null0`. It also attaches
   **`NO_EXPORT`** (`65535:65281`) or **`NO_ADVERTISE`** (`65535:65282`), so the `/32` stays inside
   the upstream's AS (RFC 7999 §3.2).
3. **Drop by longest match.** Routers forward by **Longest-Prefix Match (LPM)**: the most specific
   route wins. So in the upstream's Forwarding Information Base (FIB), the `/32` blackhole beats your
   covering `/24`. Every packet for the attacked host is silently discarded before it enters your
   link. Every other host in your `/24` stays online.

Two things to keep in mind. First, never attach `NO_EXPORT` yourself before advertising over
external BGP (eBGP); Part 2 shows why. Second, destination RTBH is blunt. Attackers and real users
both lose the blackholed host: you sacrifice one server to save the link and every other service
behind it.

<details class="deeper"><summary>Going deeper: how communities are encoded, and who may set BLACKHOLE</summary>

A standard community (RFC 1997) is a 32-bit number, written as two 16-bit halves, `AS:value`. The
range `65535:0` to `65535:65535` (hex `0xFFFF0000` upward) is reserved for **well-known**
communities that every router interprets the same way:

| Community | Hex | Meaning |
|---|---|---|
| `NO_EXPORT` | `0xFFFFFF01` (`65535:65281`) | don't send outside this AS (or confederation) |
| `NO_ADVERTISE` | `0xFFFFFF02` (`65535:65282`) | don't send to any peer at all |
| `BLACKHOLE` | `0xFFFF029A` (`65535:666`) | please discard traffic to this prefix (RFC 7999) |
| `GRACEFUL_SHUTDOWN` | `0xFFFF0000` (`65535:0`) | this path is about to go away, lower its preference (RFC 8326) |

FRR prints the names (`blackhole no-export`) instead of the numbers. Before RFC 7999, networks
triggered blackholing in different ways: a community of their own choosing, a special next-hop
address, or a separate BGP session (RFC 7999 §1), so older provider documentation still shows
provider-specific values.

The safety of RTBH rests entirely on the provider's inbound policy. It must accept a `/32` with
BLACKHOLE only if the `/32` sits inside a prefix the customer is authorized to announce (RFC 7999
§3.3). It should accept longer-than-/24 prefixes *only* when they carry BLACKHOLE. A provider that
skips the first check lets any customer blackhole anyone, which is an attack tool in itself.

</details>

### Source-based RTBH (RFC 5635 §4)

Sometimes the attacked host can't go offline, and the flood comes from a few real (not spoofed)
source addresses. Then **source-based RTBH** drops traffic *from* the attacker and keeps the victim
reachable. It needs two pieces working together on the upstream's Internet-facing edge:

1. **Loose uRPF** (RFC 3704 §2.4, Linux `rp_filter=2`). It looks up the packet's *source* Internet
   Protocol (IP) address in the FIB, and drops the packet if that source has no usable route.
2. **A `/32` blackhole route for the attacker's source address** (`192.0.2.66/32`). Loose uRPF
   treats a blackhole route as unusable. So with the two together, the attacker's packets are
   dropped as they arrive, before they ever touch your link. Part 3 shows what each piece does on
   its own.

### BGP FlowSpec (RFC 8955)

Sometimes neither blackhole fits. The attack uses thousands of spoofed sources, which defeats
source RTBH, and you can't sacrifice the victim's address, which rules out destination RTBH. Then
**BGP FlowSpec** distributes surgical match-and-action rules over BGP.

- **What it matches.** A single rule can combine any of 12 packet-header component types, such as
  destination prefix, IP protocol, and source or destination ports.
- **What it does.** The action is an Extended Community, such as `traffic-rate 0`, which means
  drop (RFC 8955 §7).
- **How it travels.** The rule rides in BGP as Network Layer Reachability Information (NLRI), the
  part of a BGP update message that normally carries prefixes. IPv4 rules use RFC 8955, Address Family
  Identifier (AFI) `1`; IPv6 rules use RFC 8956, AFI `2`. Both use Subsequent Address Family
  Identifier (SAFI) `133`.
- **Who may send it.** Before installing a rule in forwarding hardware, the receiver checks that
  the advertising peer also originates the best path for that destination prefix (RFC 8955 §6).

<details class="deeper"><summary>Going deeper: what a FlowSpec rule looks like inside BGP</summary>

A FlowSpec route's NLRI is a list of **components**, each a type byte followed by a value; a packet
must match all of them (RFC 8955 §4.2):

| Type | Matches | Type | Matches |
|---|---|---|---|
| 1 | destination prefix | 7 | Internet Control Message Protocol (ICMP) type |
| 2 | source prefix | 8 | ICMP code |
| 3 | IP protocol | 9 | Transmission Control Protocol (TCP) flags |
| 4 | port (source or destination) | 10 | packet length |
| 5 | destination port | 11 | Differentiated Services Code Point (DSCP) |
| 6 | source port | 12 | fragment flags |

Numeric components carry small operator bytes (`=`, `<`, `>`, and/or). So "User Datagram Protocol
(UDP) from source port 53" is type 3 `=17` and type 6 `=53`. The action rides as an extended
community:

- **traffic-rate** (`0x8006`), with a rate in bytes per second, 0 meaning drop;
- **traffic-action** (`0x8007`), for sampling and terminal flags;
- **redirect** (`0x8008`), to a Virtual Routing and Forwarding (VRF) table;
- **traffic-marking** (`0x8009`), to rewrite DSCP.

FlowSpec's power is also its risk: one bad rule installs on every border router at once. On
3 March 2013, Cloudflare pushed a rule matching packets 99,971 to 99,985 bytes long, an impossible
size taken from an attack report. Its routers used up all their memory and crashed, and the whole
network went offline for about an hour. Providers that accept customer FlowSpec limit which
components and actions they take, and how many rules.

</details>

```figure
type: header
title: BGP FlowSpec NLRI with a destination, protocol and source-port component
note: "Layout from RFC 8955 §4."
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
title: Traffic-rate action, an Extended Community carried with the rule
note: "Layout from RFC 8955 §7.3."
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
- `nstat -az TcpExtIPReversePathFilter` on `up` counts every packet loose uRPF has dropped on
  ingress since the node started. Here that means packets whose source resolves to a blackhole
  route. After `nstat -n`, a plain `nstat -z TcpExtIPReversePathFilter` prints only the drops since
  then.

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
a BGP session with them. BGP is the one channel you have for telling `up`
what to do with traffic for your addresses.

### See it happen

The **Tests** panel has the attack as a button, **Attack: bot pings mail 10 times a second (20 s)**.
Or start it from `bot`: ten pings a second for 20 seconds, a lab-sized flood. A ping is an Internet
Control Message Protocol (ICMP) echo request.

**Predict:** the attack is aimed at `mail`. Which of your links and routers does every attack packet
cross before anything can drop it?

```bash on:bot
ping -i 0.1 -c 200 -W1 203.0.113.130
```

While it runs, watch the flood arrive over your link:

```bash on:edge
timeout 5 tcpdump -ni eth1 icmp
```

Or press **▶ Live** on this card while the attack runs, and step through what the capture shows:

```show
title: The flood crosses your link
text: "Run Attack: bot pings mail 10 times a second (20 s), then watch ICMP arrive on edge's link to up."
live:
  link: edge:eth1
  filter: icmp or icmp6
  match: request
simulate:
  - caption: bot sends ten echo requests a second with destination address 203.0.113.130, mail. Each one crosses inet and up, then your link to edge, before edge can decide anything about it.
    send:
      - {path: [bot, inet, up, edge, mail], label: "flood", color: "#c92a2a", pdu: {proto: ICMP Echo Request, Source IP: 192.0.2.66, Destination IP: 203.0.113.130}, tag: [Destination IP]}
      - {path: [bot, inet, up, edge, mail], label: "flood", color: "#c92a2a", at: 0.4}
      - {path: [bot, inet, up, edge, mail], label: "flood", color: "#c92a2a", at: 0.8}
    ports: {edge:eth1: {text: link filling, tone: bad}}
  - caption: A real customer, user, reaches web over the same link at the same time. At real attack volumes its packets would queue and drop behind the flood, though nobody attacked web.
    send:
      - {path: [user, inet, up, edge, web], label: "real customer", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 198.51.100.10, Destination IP: 203.0.113.10}, tag: [Destination IP]}
      - {path: [bot, inet, up, edge, mail], label: "flood", color: "#c92a2a", at: 0.3}
```

### What happened

`edge`'s capture shows a steady stream of `ICMP echo request` from `192.0.2.66` to
`203.0.113.130`, coming in from `up`. In the lab the link copes. At real volumes, those packets would
be the ones filling it. To stop them before they arrive, `up` must drop them, and you need a way to
ask.

```show
title: Why edge can't save the link
text: "Step through the flood for mail and a real customer's traffic sharing edge's link to up. Or run Attack: bot pings mail and user → web together to watch both cross edge's link."
live: {link: "edge:eth1", filter: "ICMP", match: "request"}
simplifies: The lab's link copes with ten pings a second; the chips show what a real 20 Gbit/s flood into 1 Gbit/s would do.
simulate:
  - caption: bot's flood for 203.0.113.130 crosses inet and up, then fills edge's eth1 link.
    send: [{path: [bot, inet, up, edge, mail], label: flood, color: "#c92a2a", pdu: {proto: ICMP echo request, Source: 192.0.2.66, Destination: 203.0.113.130, Rate: "20 Gbit/s"}, tag: [Destination, Rate]}]
    ports: {up:eth1: {text: "20 into 1 Gbit/s", tone: bad}}
  - caption: user's traffic for web needs the same link. up drops packets at random to fit them in, so most of it is lost there.
    send: [{path: [user, inet, up, edge], label: "dst 203.0.113.10", color: "#e8590c", drop: "link full at up"}]
  - caption: A filter on edge's eth1 would throw the flood away only after it had used the link. The drop has to happen at up.
    ports: {edge:eth1: {text: "filter here: too late", tone: warn}}
```

```quiz
question: "The flood targets mail, yet user can't reach web either. Why?"
choices:
  - text: "Both share edge's link to up, which is full, so up drops packets for every address behind it"
    correct: true
    why: "A volumetric attack hits the pipe, not the server. Everything that needs the pipe suffers."
  - text: "web and mail are on the same host"
    why: "They're separate hosts on separate edge interfaces; only the uplink is shared."
  - text: "edge drops web traffic during an attack"
    why: "edge never sees most of it; the loss is upstream at up."
```

```quiz
question: "Why is BGP the right channel for asking up to drop traffic?"
choices:
  - text: "You can't log in to up's routers, but you already have a BGP session with them"
    correct: true
    why: "RTBH and FlowSpec reuse that session to carry instructions about your own addresses."
  - text: "BGP is faster than any other protocol"
    why: "Speed isn't the reason; it's the one control channel you share with up."
  - text: "BGP can filter traffic by itself"
    why: "BGP only carries routes; up's forwarding plane does the dropping."
```

## Part 2 — Destination blackholing: "drop everything for this address"

### The idea

Most providers offer **RTBH** filtering. You announce one of your own addresses as a `/32` with a
special community. The provider then routes all traffic for that address into a **blackhole**: a
route that silently discards packets (RFC 5635 §3).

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route advertising-protocol bgp 10.0.1.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:up
show bgp ipv4 unicast 203.0.113.130/32
show ip route 203.0.113.130
```

```vendors
ios-xe:
  cmd: show ip bgp 203.0.113.130/32
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 203.0.113.130/32 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:inet
show ip route 203.0.113.130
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

```show
title: Task 1, blackholing mail at up
text: "Step through the /32 traveling to up and what it does to the flood. Start the card and Attack: bot pings mail, then do Task 1: the real UPDATE leaves edge and the flood stops crossing the link."
live: {link: "edge:eth1", filter: "tcp port 179 or icmp", match: "UPDATE|request"}
tables:
  "up: routes for 203.0.113.130":
    columns: [prefix, next hop, communities]
    rows: [["203.0.113.0/24", "10.0.1.0 (edge)", ""]]
simulate:
  - caption: edge redistributes its tagged static route as 203.0.113.130/32 with BLACKHOLE 65535:666, and no NO_EXPORT.
    send: [{from: edge, to: up, label: "UPDATE /32 BLACKHOLE", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.130/32, AS_PATH: 65001, NEXT_HOP: 10.0.1.0, COMMUNITY: "65535:666"}, tag: [NLRI, COMMUNITY]}]
  - caption: up checks the /32 is inside your /24, sets the next hop to the discard address 192.0.0.66 and adds NO_EXPORT, so the /32 never reaches inet.
    tables: {"up: routes for 203.0.113.130": {set: [["203.0.113.130/32", "192.0.0.66 (blackhole)", "blackhole no-export"]]}}
    ports: {up:eth2: {text: "/32 not exported", tone: ok}}
  - caption: Longest match picks the /32. bot's flood dies at up and never touches your link.
    send: [{path: [bot, inet, up, edge], label: flood, color: "#c92a2a", drop: "blackhole /32", pdu: {proto: ICMP echo request, Source: 192.0.2.66, Destination: 203.0.113.130}, tag: [Destination]}]
  - caption: user loses mail too, the price of a blackhole, but web is untouched.
    send:
      - {path: [user, inet, up, edge], label: "dst 203.0.113.130", color: "#e8590c", drop: "blackhole /32"}
      - {path: [user, inet, up, edge, web], label: "dst 203.0.113.10", color: "#2b8a3e", at: 0.6}
```

```show
title: Task 1 in up's own words
text: "Task 1 in a run of this lab: what up printed once edge sent the tagged /32, and what the flood did."
simplifies: "Outputs trimmed to the lines that matter: the origin and last-update lines of the BGP entry are left out."
scene:
  - {type: terminal, id: up, host: "up (FRR 10.4)", prompt: "#", from: "inet-ddos-rtbh-frr, Task 1 run (Dec 21), vtysh on up"}
  - {type: terminal, id: bot, host: "bot", prompt: "$", from: "inet-ddos-rtbh-frr, Task 1 run (Dec 21), ping on bot"}
simulate:
  - caption: "up got 203.0.113.130/32 from edge with the BLACKHOLE community, and set the next hop to the discard address 192.0.0.66. no-export keeps the /32 from going further: 'Not advertised to any peer'."
    run:
      up:
        cmd: "show bgp ipv4 unicast 203.0.113.130/32"
        out: |
          Paths: (1 available, best #1, table default, inform peer to blackhole prefix)
            Not advertised to any peer
            65001
              192.0.0.66 from 10.0.1.0 (10.255.0.1)
                Community: blackhole no-export
        hl: {"192.0.0.66": info, "blackhole no-export": ok, "Not advertised to any peer": ok}
  - caption: "In up's forwarding table the /32 resolves through 192.0.0.66 to a blackhole: packets for mail are thrown away right here, before your link."
    run:
      up:
        cmd: "show ip route 203.0.113.130"
        out: |
          Routing entry for 203.0.113.130/32
            Known via "bgp", distance 20, metric 0, best
              192.0.0.66 (recursive), weight 1
            *   unreachable (blackhole), weight 1
        hl: {"unreachable (blackhole)": bad}
  - caption: "bot's flood toward mail gets nothing back: all 10 packets lost at up. user's ping to web, 203.0.113.10, still gets 3 of 3 answers."
    run:
      bot:
        cmd: "ping -i 0.2 -c 10 -W1 203.0.113.130 | tail -3"
        out: |
          --- 203.0.113.130 ping statistics ---
          10 packets transmitted, 0 received, 100% packet loss, time 1866ms
        hl: {"100% packet loss": ok}
```

```quiz
question: "After Task 1, inet still knows only your /24. Why doesn't up pass the /32 on?"
choices:
  - text: "up added NO_EXPORT, so the blackhole route stays inside up's AS"
    correct: true
    why: "A blackhole for your server should never spread around the Internet; RFC 7999 asks the receiver to scope it."
  - text: "inet filters /32s"
    why: "inet never receives it; up keeps it to itself."
  - text: "edge sent it with NO_EXPORT"
    why: "edge deliberately didn't, or it couldn't have sent it to up at all."
```

```quiz
question: "With mail blackholed, can user reach mail?"
choices:
  - text: "No: up drops everything for 203.0.113.130, real traffic included"
    correct: true
    why: "Destination RTBH sacrifices the attacked address to save the link and everything else behind it."
  - text: "Yes: only the attack is dropped"
    why: "A blackhole can't tell attack from real traffic; it matches only the destination."
  - text: "Yes, through a different upstream"
    why: "edge has only up here; and the /32 would be honored wherever it was sent."
```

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

Check the setting on `up` (`2` means loose):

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 192.0.2.66/32
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```bash on:up
nstat -n
```

`nstat -n` resets the drop counter you read at the end. The kernel's counters only ever go up. So
`nstat -n` prints nothing and saves every counter's current value; a later `nstat -z` (no `-a`)
prints only how much each one grew since. Now send five pings from `bot` and three from `user`,
then read the counter:

```bash on:bot
ping -c5 -W1 203.0.113.10
```

```bash on:user
ping -c3 -W1 203.0.113.10
```

```bash on:up
nstat -z TcpExtIPReversePathFilter
```

### What happened

`bot`'s five pings fail, and `up`'s `TcpExtIPReversePathFilter` counter goes up by five; it did
exactly that in each of two test runs of this lab. Loose uRPF dropped them on the way *in*, so they
never used your link. `user` still reaches `web`.

The answer to the prediction: without uRPF, the blackhole route only drops traffic *to* `bot`. Its
pings would still reach `web` and fill your link, and only `web`'s replies would die. The pair only
works together.

Real attacks come from thousands of sources, often spoofed, so a list of sources is never complete.
Source blackholing is for a handful of heavy hitters. Big providers put the trigger on one router.
BGP sends it to every border router with a discard next hop, so one line protects every entrance.

```show
title: Task 2, source blackhole plus loose uRPF
text: "Step through bot's pings to web, first with only the blackhole route, then with loose uRPF doing its part. Run Attack: bot pings web and user → web during Task 2 to watch bot's pings stop crossing edge's link while user's keep coming."
live: {link: "edge:eth1", filter: "ICMP", match: "request"}
simulate:
  - caption: up adds 192.0.2.66/32 as a blackhole. Without uRPF, that only drops traffic going to bot. bot's pings still cross your link to web.
    send: [{path: [bot, inet, up, edge, web], label: "src 192.0.2.66", color: "#c92a2a", pdu: {proto: ICMP echo request, Source: 192.0.2.66, Destination: 203.0.113.10}, tag: [Source]}]
  - caption: web's replies to bot hit the blackhole. Only the replies die.
    send: [{path: [web, edge, up], label: "reply dst 192.0.2.66", color: "#c2255c", drop: "blackhole to bot"}]
  - caption: With loose uRPF on up's eth2, the source lookup for 192.0.2.66 finds a blackhole, which counts as no usable route. Dropped on the way in; the counter rises by one.
    ports: {up:eth2: {text: "rp_filter 2", tone: ok}}
    send: [{path: [bot, inet, up], label: "src 192.0.2.66", color: "#c92a2a", drop: "uRPF: source blackholed", pdu: {proto: ICMP echo request, Source: 192.0.2.66, Destination: 203.0.113.10}, tag: [Source]}]
  - caption: user's traffic from 198.51.100.10 has a normal route back, so it passes, and the shop stays open.
    send: [{path: [user, inet, up, edge, web], label: "src 198.51.100.10", color: "#2b8a3e", pdu: {proto: ICMP echo request, Source: 198.51.100.10, Destination: 203.0.113.10}, tag: [Source]}]
```

```quiz
question: "Without uRPF on up, what does the blackhole route for 192.0.2.66 achieve?"
choices:
  - text: "Only web's replies to bot are dropped; bot's pings still reach web and fill your link"
    correct: true
    why: "A route only affects traffic going to its prefix. Loose uRPF is what applies it to the source of arriving packets."
  - text: "bot's pings are dropped on arrival"
    why: "That needs uRPF to look up the source."
  - text: "bot is disconnected from the Internet"
    why: "Only up is involved, and up only drops traffic to bot."
```

```quiz
question: "Why is source blackholing rarely enough for a real DDoS?"
choices:
  - text: "Real attacks come from thousands of often spoofed sources, so a list of sources is never complete"
    correct: true
    why: "Source RTBH suits a few heavy hitters with real addresses; spoofed floods need other tools."
  - text: "Loose uRPF drops legitimate traffic"
    why: "With a full table, loose uRPF drops almost nothing until a blackhole switches it on."
  - text: "Providers never accept source blackholes"
    why: "up's NOC agreed in this lab; many providers support it."
```

## Part 4 — Finer than a blackhole: FlowSpec

### The idea

Both blackholes are blunt: every packet to one address, or from one address. Most floods have a
shape. A Domain Name System (DNS) reflection flood (`inet-anti-spoofing-frr`) is User Datagram Protocol
(UDP) traffic from source port 53, aimed at one address. **BGP FlowSpec** (RFC 8955) sends that
shape as a BGP route: a match on packet fields, plus an action.

| Match | Action |
|---|---|
| destination `203.0.113.10/32`, protocol UDP, source port 53 | drop (traffic rate 0, §7) |

The receiving router turns it into a filter in its forwarding hardware. Web traffic to `203.0.113.10`
keeps flowing; only the reflected DNS dies. Providers usually accept FlowSpec only for destinations
inside the customer's own prefix, the same rule as for blackholes.

**Predict:** reflected DNS replies aimed at `mail` (`203.0.113.130`) arrive at `up` too. Does this
rule drop them? If not, what would you change in the match?

```show
title: A FlowSpec rule, then a filtered flood
text: The rule travels like a route; the drop happens at up's border.
simplifies: A what-if; FRR 10.4 can't originate FlowSpec, so nothing here runs in the lab.
simulate:
  - caption: edge sends the rule to up as a BGP UPDATE in the FlowSpec address family. Instead of a prefix it carries a match, UDP from source port 53 to 203.0.113.10, and an action, traffic rate 0.
    send:
      - {from: edge, to: up, label: "FlowSpec: UDP sport 53 → .10", color: "#1c7ed6", pdu: {proto: BGP UPDATE FlowSpec, Destination: 203.0.113.10/32, IP protocol: 17 (UDP), Source port: 53, Action: traffic-rate 0}, tag: [Source port, Action]}
    ports: {up:eth2: {text: "drop UDP sport 53", tone: warn}}
  - caption: up turns the rule into a filter on its border. The reflected DNS flood, UDP from source port 53 toward 203.0.113.10, is dropped as it enters up, before it can reach your link.
    send:
      - {path: [bot, inet, up], label: "DNS flood, dropped", color: "#c92a2a", drop: "FlowSpec rule", pdu: {proto: UDP, Source IP: 192.0.2.66, Destination IP: 203.0.113.10, Source port: "53"}, tag: [Source port]}
  - caption: user's web traffic, with the same destination address, doesn't match the rule, so it still reaches web. A destination blackhole would have dropped it too.
    send:
      - {path: [user, inet, up, edge, web], label: "web traffic", color: "#e8590c", pdu: {proto: TCP, Source IP: 198.51.100.10, Destination IP: 203.0.113.10}, tag: [Destination IP]}
```

### Why it isn't run here

Nothing in this lab can originate a FlowSpec rule. FRR 10.4 can accept FlowSpec routes from a peer
(`address-family ipv4 flowspec`), but has no command to create one, and every router here runs FRR.
In practice FlowSpec rules come from a DDoS detection system or a dedicated controller.

```quiz
question: "A FlowSpec rule drops UDP from source port 53 to 203.0.113.10. What does user notice while browsing web?"
choices:
  - text: "Nothing: web traffic doesn't match the rule, so only the reflected DNS is dropped"
    correct: true
    why: "Unlike a destination blackhole, FlowSpec matches the attack's shape, so web stays online."
  - text: "web is unreachable, as with RTBH"
    why: "That's what Part 2's blackhole did; FlowSpec avoids it."
  - text: "user's own DNS lookups to every server fail"
    why: "The rule matches only traffic destined for 203.0.113.10."
```

```quiz
question: "Why do providers accept FlowSpec rules only for destinations inside the customer's own prefix?"
choices:
  - text: "Otherwise one customer could drop traffic to anyone else's addresses"
    correct: true
    why: "It's the same ownership check as for blackhole routes."
  - text: "FlowSpec can't match other prefixes"
    why: "It can match any prefix; the restriction is policy."
  - text: "Only /32s are allowed in FlowSpec"
    why: "FlowSpec rules can match any prefix length."
```

## Implementation notes

- **Discard next hop on FRR.** `up` rewrites the next hop to `192.0.0.66`, routed to a blackhole.
  FRR only lets a route from a directly connected eBGP peer use a next hop that isn't on the link
  when the session has `disable-connected-check`, which `up.conf` sets.
- **Linux uRPF and blackholes.** Linux `rp_filter=2` treats a blackhole route as no route, which is
  what makes source RTBH work on `up`. `rp_filter` starts at 0 in every lab node, so this lab sets
  it in `up`'s `exec` in `lab.yaml`.
- **Withdrawing.** Removing the static route withdraws the `/32` and the blackhole ends at once.
  Teams often attach an expiry to every blackhole so a forgotten one doesn't silently keep a server
  offline.
- **Scrubbing, the next step up.** Instead of dropping, a cleaning service announces your prefix
  in BGP, so inbound traffic flows to its scrubbing centers. It filters the traffic and returns the
  clean part to you, for example over a Generic Routing Encapsulation (GRE) tunnel (Gcore's and
  Cloudflare's documentation describe this design). Blackholing works at Internet exchange points
  too: RFC 7999 §3.3 applies the same acceptance rules to route servers as to direct sessions.

## Verify

```console
labctl check inet-ddos-rtbh-frr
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

- [RFC 5635 §3](https://www.rfc-editor.org/rfc/rfc5635#section-3): destination-based RTBH (Concepts, Part 2)
- [RFC 5635 §4](https://www.rfc-editor.org/rfc/rfc5635#section-4): source-based RTBH with uRPF (Concepts, Part 3)
- [RFC 7999 §5](https://www.rfc-editor.org/rfc/rfc7999#section-5): the BLACKHOLE community value, 65535:666 (Part 2)
- [RFC 7999 §3.2](https://www.rfc-editor.org/rfc/rfc7999#section-3.2): keeping blackholes local with NO_EXPORT or NO_ADVERTISE (Part 2)
- [RFC 3704 §2.4](https://www.rfc-editor.org/rfc/rfc3704#section-2.4): loose uRPF (Part 3)
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997): standard communities and the well-known values (Concepts)
- [RFC 8955 §4.2](https://www.rfc-editor.org/rfc/rfc8955#section-4.2) and [RFC 8956](https://www.rfc-editor.org/rfc/rfc8956): FlowSpec components; IPv6 FlowSpec (Concepts)
- Cloudflare, [Today's outage post mortem](https://blog.cloudflare.com/todays-outage-post-mortem-82515/) (2013): the FlowSpec rule that crashed its routers (Concepts)
- [FRR: BGP](https://docs.frrouting.org/en/latest/bgp.html): the `blackhole` well-known community, `disable-connected-check` (Parts 2–3)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `rp_filter` (Part 3)
- [Gcore: DDoS protection with GRE tunneling and BGP routing](https://docs.gcore.com/ddos-protection/onboarding-service/gre-tunneling/about-gcore-ddos-protection-with-gre-tunneling-and-bgp-routing) and [Cloudflare Magic Transit reference architecture](https://cloudflare.com/resources/assets/slt3lc6tev37/3pQctgV8XEdU93aBlWTm6Q/1762f6d32ea7a68c1828fdf2ab374bc4/Whitepaper_Cloudflare-Magic-Transit-Reference-Architecture.pdf): scrubbing by BGP diversion and GRE return (Implementation notes)
- [RFC 7999 §1, §3](https://www.rfc-editor.org/rfc/rfc7999#section-3) and [RFC 8326](https://www.rfc-editor.org/rfc/rfc8326): BLACKHOLE and GRACEFUL_SHUTDOWN (Concepts)
- [RFC 8955 §7](https://www.rfc-editor.org/rfc/rfc8955#section-7): FlowSpec traffic-filtering actions (Concepts, Part 4)
- [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-n` updates the history without printing, a plain call prints the increments since the last one, `-a` absolute values, `-z` zeros
- Live output from this lab (Dec 11 2026): after `nstat -n`, `TcpExtIPReversePathFilter` +5 for `bot`'s five pings, in each of two runs (Part 3)
