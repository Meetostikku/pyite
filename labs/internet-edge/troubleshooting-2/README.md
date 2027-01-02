# Internet edge troubleshooting 2

## Introduction

**What it is.** This is the second troubleshooting lab of the Internet edge module: tickets from
finance, a customer and your own teams, worked on a border router that uses the ideas from the
second half of the module.

**The problem it solves.** At the edge, every session has someone else's router on the other end,
running its own policy. A complaint tells you what the user saw, not which network or which policy
is involved, so you need a way to look from both ends before you change anything. Part 1 gives that
method.

**Where it came from.** `inet-primer` told why the edge needs its checks, and `inet-troubleshooting`
introduced the ticket loop used here. This lab adds no new history or features.

**Where this lab fits.** This is the last lab of the Internet edge module, after `inet-aspa`. It
draws on `inet-multihoming-te`, `inet-anti-spoofing`, `inet-ddos-rtbh` and `inet-ipv6-edge`, as the
design table in the Scenario shows.

## Before you start

- `inet-troubleshooting`: the ticket loop used here (reproduce, find the layer, ask the router why, change one thing).
- The four labs in the Scenario's design table. Each ticket builds on one of them, so you should have met traffic
  engineering with two upstreams, source address checks, blackholing and IPv6 route filters.
- General tools: running a packet capture on an interface, and testing a path with a traceroute or a ping.

## Scenario

You're on call for `edge`, the border router of a small Internet Service Provider (ISP),
Autonomous System (AS) 65001. It buys transit from two upstreams, sells transit to one customer,
and runs IPv4 and IPv6. Four tickets are waiting, and nobody wrote down what changed.

1. **Ticket 1, your finance team:** "The backup link to up2 is billed by the gigabyte, and this
   month's bill is huge. We prepend three times toward up2, so why is it carrying traffic?"
2. **Ticket 2, customer cust (AS 65020):** "We opened a new site, `198.18.1.0/24`, last week. Its
   users can't reach your web server `203.0.113.10`. Our main site, `198.18.0.0/24`, works fine."
3. **Ticket 3, your security team:** "`203.0.113.66` has been under a Distributed Denial of
   Service (DDoS) attack since this morning. We triggered blackholing at up1 an hour ago, and the
   attack still fills our link."
4. **Ticket 4, your server team:** "Our servers can't reach `far` over IPv6
   (`2001:db8:f:1::10`). IPv4 works."

The tickets are independent: work them in any order.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | you (FRR) | 65001 | lo `10.255.0.1`, `2001:db8:ffff::1`; eth1 `10.0.1.0/31` → up1; eth2 `10.0.2.0/31`, `2001:db8:0:2::/127` → up2; eth3 `10.0.3.0/31` → cust; eth4 `203.0.113.1/24`, `2001:db8:a:1::1/64` → web |
| `up1` | primary upstream (FRR) | 65002 | lo `10.255.0.2`; eth1 `10.0.1.1/31`; eth2 `10.0.4.0/31` → up2; eth3 `10.0.5.0/31` → cust; eth4 `192.0.2.1/24` → bot |
| `up2` | backup upstream, IPv4 and IPv6 (FRR) | 65003 | lo `10.255.0.3`, `3fff:3::1`; eth1 `10.0.2.1/31`, `2001:db8:0:2::1/127`; eth2 `10.0.4.1/31` → up1; eth3 `198.51.100.1/24`, `2001:db8:f:1::1/64` → far |
| `cust` | your customer, also a customer of up1 (FRR) | 65020 | lo `10.255.0.20`; eth1 `10.0.3.1/31`; eth2 `10.0.5.1/31`; eth3 `198.18.0.1/24` and `198.18.1.1/24` → office |
| `web` | your servers | | `203.0.113.10`, `2001:db8:a:1::10` |
| `office` | cust's users, both sites on one Local Area Network (LAN) here | | `198.18.0.10` (main site), `198.18.1.10` (new site) |
| `far` | a site in up2's network | | `198.51.100.10`, `2001:db8:f:1::10` |
| `bot` | the attacker, behind up1 | | `192.0.2.66` |

`up1` and `up2` peer with each other. Your prefixes are `203.0.113.0/24` and `2001:db8:a::/48`.
`203.0.113.66` has no host behind it any more: `edge` drops its traffic while the attack lasts.

Your edge design, from the earlier labs in this module:

| Protection or policy | Where you met it |
|---|---|
| up1 is primary, up2 is backup, in both directions | `inet-multihoming-te` |
| Strict unicast Reverse Path Forwarding (uRPF) on customer links | `inet-anti-spoofing` |
| Remotely Triggered Blackhole (RTBH) at up1 with the BLACKHOLE community | `inet-ddos-rtbh` |
| IPv6 from upstreams: global unicast only, no bogons | `inet-ipv6-edge` |

The upstreams' community guides are in comments at the top of their configs: on a real network
they're published on the provider's website. You can change any device, since here you play both
sides of every phone call. You may **not** close a ticket by switching off a protection.

## Concepts for this lab

At the Internet edge, a fault often crosses from one network into another. Border Gateway Protocol
(BGP) is a chain of independent routers, and each one applies its own policy. So a route can be
changed, stripped, rejected or outranked at four points:

1. your own outbound policy,
2. on the wire,
3. the neighbor's inbound policy,
4. the neighbor's best-path selection.

That independence is how BGP was built. The protocol says how two networks exchange routes, and
leaves what each one does with them to its own policy. Request for Comments (RFC) 4271 calls the
policy behind a route's preference "a local matter"
([§9.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.1)). RFC 8955's security section
describes routing between providers as a web of trust, where each network relies on its neighbors to
advertise valid information ([§12](https://www.rfc-editor.org/rfc/rfc8955.html#section-12)).

In this lesson's own summary, the gain is that every network can apply its own business rules, and the
cost lands on you when something fails: BGP has no message that says "I received your route and decided
against it", so each network has to be asked, or looked at, in turn.

And even when both routers' tables agree, a check in the data plane can still drop packets
without a word. For the full story of each protocol, see `inet-reading-multihoming-and-peering`,
`inet-reading-spoofing-and-ddos`, `inet-multihoming-te`, `inet-anti-spoofing`, `inet-ddos-rtbh`,
and `inet-ipv6-edge`.

### Cross-AS troubleshooting method

When a symptom spans two ASes, find the boundary where it goes wrong. Work
through four checkpoints:

```mermaid
flowchart LR
  A["1. Reproduce on host"] --> B["2. Sender table & outbound"]
  B --> C["3. Peer received & best path"]
  C --> D["4. Data plane (FIB, uRPF, capture)"]
```

1. **Reproduce it from the host** with `traceroute`, `curl` or `ping -6`. Note the exact source
   address, the destination address, and which direction fails.
2. **Check your own table and what you send**, with `show bgp ... <prefix>` and
   `advertised-routes`. The first shows what your router holds. The second shows what it puts on
   the wire.
3. **Check what the neighbor received, and what it decided**, with `received-routes` and
   `show bgp ... <prefix>` on the peer. Did the prefixes and their attributes, communities
   included, arrive intact? Which step of best-path selection picked the winner (`best (<reason>)`)?
4. **Check the data plane** whenever the tables look healthy but user traffic disappears. Use
   `tcpdump` on the interfaces where packets come in and go out, plus kernel counters such as
   `nstat`.

### Edge protocols in play

**Best-path selection and communities (RFC 4271 §9.1, RFC 1997, RFC 1998).** FRR compares the paths
for a prefix in a fixed order:

1. Weight (a local FRR value, not part of RFC 4271),
2. then **local preference** (`LOCAL_PREF`),
3. then whether the route is locally originated,
4. then **`AS_PATH` length**,
5. then Origin,
6. then Multi-Exit Discriminator (MED).

The first step where the paths differ decides. AS-path prepending makes your path look longer, so
it acts at step 4. A **community** is a 32-bit tag on a route, written `ASN:value` (RFC 1997). An
**action community** is one a provider publishes for its customers (RFC 1998). You attach it to a
route you send them, and it asks them to treat that route a certain way, for example with a
different local preference. Their router still keeps the route in its Routing Information Base
(RIB).

**Unicast Reverse Path Forwarding (uRPF, RFC 3704).** uRPF checks where a packet *came from*, not
where it's going. For each arriving packet, the router looks up the *source* Internet Protocol (IP)
address in its Forwarding Information Base (FIB):

- **Strict mode** (Linux `rp_filter=1`) accepts the packet only if the **best** route back to that
  source leaves by the interface the packet came in on.
- **Loose mode** (`rp_filter=2`) accepts it if there's any route back to the source at all.

A packet that fails the check is dropped on arrival, and Linux counts it in
`TcpExtIPReversePathFilter`.

**Remotely Triggered Blackhole (RTBH, RFC 5635, RFC 7999).** Destination RTBH is a deal between two
networks:

1. The customer announces a `/32` host route for the address under attack. It tags the route with
   the well-known **BLACKHOLE** community, `65535:666`.
2. The upstream matches that community and points the route's `NEXT_HOP` at a discard route.
3. The upstream keeps the `/32` to itself with `NO_EXPORT` or `NO_ADVERTISE`. Longest-Prefix Match
   (LPM) then drops the flood at the provider's border, and the `/32` never leaks to the rest of
   the Internet.

**IPv6 edge prefix filtering (RFC 4291, RFC 7454 §6.1.3).** The public IPv6 Internet lives in global
unicast space, `2000::/3`. An edge prefix-list checks its rules in sequence order, and anything no
rule permits is dropped by an implicit deny at the end. The rules deny blocks that shouldn't
arrive from the Internet, such as:

- the 6bone test block `3ffe::/16`, which RFC 3701 planned to have fully reclaimed by 6 June 2006,
- the 6to4 prefix `2002::/16` (RFC 3056),
- `fc00::/7` Unique Local Addresses (ULAs).

They then permit global unicast prefixes, with `ge`/`le` bounds that set which prefix lengths are
accepted. RFC 7454 §6.1.3 doesn't pick the bounds. It notes that, at the time it was written, IPv4
prefixes longer than /24 and IPv6 prefixes longer than /48 were generally neither announced nor
accepted, and that these values may change.

### Where each sign points

Each symptom below has more than one possible cause. The table mixes causes from all four
protocols, not just this lab's. Use it to pick what to read next, not as a list of answers.

| What you see | It can mean (any of these) | Where to read it |
|---|---|---|
| An IPv6 session is up but carries no IPv6 routes | The neighbor isn't activated in the IPv6 address family on one end (FRR turns address families on per neighbor) | `show bgp ipv6 unicast summary` on both ends |
| A community you set never arrives at the neighbor | Your side doesn't send communities on that session; or a route-map along the way replaces the community list instead of adding to it | the route on your router, then the same route on theirs |
| Packets from one source vanish on arrival, though every table looks right | Strict uRPF: the best route back to that source leaves by another interface (RFC 3704 §2.2); or the `all` value of `rp_filter` overrides the interface's, since Linux uses the larger of the two | `sysctl`, `nstat -az TcpExtIPReversePathFilter`, a capture on each hop |
| Prepending changes nothing at a neighbor | That neighbor decides at an earlier step than `AS_PATH` length, such as local preference or Weight | `best (<reason>)` on the neighbor's router |
| A route reaches your neighbor but not its neighbors | It carries `NO_EXPORT` or `NO_ADVERTISE` (RFC 1997); or the neighbor's own outbound policy holds it back | the route's `Community:` line on the neighbor |
| A prefix is in `received-routes` but not in your table | No rule permits it, so the implicit deny drops it; or the sequence order or `ge`/`le` bounds don't match what you meant | your prefix-list, rule by rule, against the prefix |
| A blackhole request has no effect upstream | The upstream's import filter doesn't accept a `/32`, or only accepts it from your own address space; or the BLACKHOLE community didn't arrive (RFC 7999 §3) | the upstream's `received-routes` and its route for the `/32` |
| An action community arrives but nothing changes | The provider doesn't offer that value, or it's mistyped: each provider publishes its own list (RFC 1998) | the provider's community guide, then its `best (<reason>)` |

### Reading the diagnostic commands

- `show bgp ipv4 unicast <prefix>` and `show bgp ipv6 unicast <prefix>`: compare every path's
  `localpref`, `AS_PATH` and `Community:` list. The `best (<reason>)` tag names the decision step
  that settled it. Check this on both the sender and the receiver. `advertised-routes` lists
  prefixes, but it doesn't print every community or attribute.
- `show bgp <afi> unicast neighbors <ip> received-routes` against `show bgp <afi> unicast`: the raw
  routes a peer sent, before policy, against the routes your router accepted after policy.
- `sysctl net.ipv4.conf.<iface>.rp_filter` and `nstat -az TcpExtIPReversePathFilter`: whether
  Linux reverse-path filtering is on (`1` strict, `2` loose), and whether it's counting drops.

<details class="deeper"><summary>Going deeper: which view of a route each FRR command shows</summary>

A BGP route passes through four tables inside one router (RFC 4271 §3.2 defines three; the
after-policy copy of Adj-RIB-In is a term from [RFC 7854 §2](https://www.rfc-editor.org/rfc/rfc7854.html#section-2)), and each `show` command
looks at a different one. Knowing which is the difference between "they never sent it" and "I
threw it away".

| Table | What it holds | FRR command |
|---|---|---|
| Adj-RIB-In, before policy | exactly what the neighbor sent | `show bgp <afi> unicast neighbors <ip> received-routes` (only with `soft-reconfiguration inbound`) |
| Adj-RIB-In, after policy | what survived your inbound route-map, with its changes | `show bgp <afi> unicast neighbors <ip> routes` |
| Loc-RIB | every accepted path and the one chosen as best | `show bgp <afi> unicast <prefix>` |
| Adj-RIB-Out | what passed your outbound policy for that neighbor | `show bgp <afi> unicast neighbors <ip> advertised-routes` |

Then come two more layers outside BGP: the kernel's routing table (`show ip route`, `ip route` in
the shell) and the packet path itself, where filters such as `rp_filter` act after every table looks
correct.

Two traps. Without `soft-reconfiguration inbound`, FRR doesn't store the pre-policy copy, so
`received-routes` has nothing to show; asking the neighbor for a route refresh gives you the
routes again but runs them straight through policy. And the summary tables print a prefix per line,
not its communities or MED: for attributes, read the detailed `show bgp … <prefix>` on both routers.
</details>

## Part 1 — When the cause is in someone else's router

### The idea

In `inet-troubleshooting` every cause sat on a session you could see. At the Internet edge, many
don't. BGP lets you *ask* other networks to treat your routes a certain
way, but each network applies its own policy and makes its own decision. A request that's ignored
looks exactly like one that was never sent, until you look from the other side.

It's like posting a letter. You know what you wrote and that you sent it. Whether it arrived, and
what the reader did with it, you learn only by asking them. The analogy stops at one point: here
you can log in to the other side.

### Look from both ends

```mermaid
flowchart TD
  A["Reproduce from the user's host"] --> B["What did I decide? (edge)"]
  B --> C["What did I send? (edge, advertised)"]
  C --> D["What did they get? (their side)"]
  D --> E["What did they decide? (their table)"]
  E --> F["Change one thing, retest"]
  F --> A
```

```show
title: One route, four places to look, two routers
text: "Step through the loop above on two routers: yours and a neighbor's. Each step is a different view of the same route."
simplifies: "Two routers, one host and one prefix, with no particular attributes; the frames show where to look, not what any ticket's routers hold."
stage:
  nodes:
    host: {at: [40, 130], kind: host, label: the user's host}
    you: {at: [300, 130], label: your router}
    them: {at: [560, 130], label: "the neighbor's router"}
  links:
    - host-you
    - {you-them: eBGP}
tables:
  "Look from both ends":
    columns: [step, where, view]
    rows: []
simulate:
  - caption: "Reproduce it from the user's host: note the exact source, destination and direction of the traffic that fails."
    send:
      - {path: [host, you, them], label: probe, color: "#e8590c"}
    tables: {"Look from both ends": {set: [[1 reproduce, the user's host, "traceroute, curl, ping"]]}}
  - caption: "What did I decide? Your router's table holds every path it accepted and the one it chose."
    ports: {you:them: {text: Loc-RIB, tone: info}}
    tables: {"Look from both ends": {set: [[2 decided, your router, "show bgp … <prefix>"]]}}
  - caption: "What did I send? Your outbound policy decides what goes on the wire. advertised-routes lists the prefixes; for attributes, read the route on both routers."
    send:
      - {from: you, to: them, label: UPDATE, color: "#1c7ed6"}
    ports: {you:them: {text: Adj-RIB-Out, tone: info}}
    tables: {"Look from both ends": {set: [[3 sent, your router, "neighbors <ip> advertised-routes"]]}}
  - caption: "What did they get? On the neighbor's router, what arrived before its inbound policy (kept only with soft-reconfiguration inbound), and what survived it."
    ports: {them:you: {text: Adj-RIB-In, tone: info}}
    tables: {"Look from both ends": {set: [[4 received, "the neighbor's router", "received-routes (needs soft-reconfiguration inbound), then routes"]]}}
  - caption: "What did they decide? The neighbor runs its own best-path selection with its own policy; the best (…) reason names the step that settled it."
    ports: {them:you: {text: Loc-RIB, tone: info}}
    tables: {"Look from both ends": {set: [[5 decided, "the neighbor's router", "show bgp … <prefix>: best (…)"]]}}
  - caption: "If every table agrees and traffic still vanishes, look at the packets: capture on the interface they come in on and the one they should leave by."
    send:
      - {path: [host, you, them], label: probe, color: "#e8590c"}
    ports: {you:host: {text: tcpdump in, tone: warn}, you:them: {text: tcpdump out, tone: warn}}
    tables: {"Look from both ends": {set: [[6 packets, any router or host, "tcpdump -lni <iface>"]]}}
```

The commands from the first troubleshooting lab still apply. These four add the other side and
the data plane:

| Question | Where | Command |
|---|---|---|
| Which path won, and why? | any FRR router | `show bgp ipv4 unicast <prefix>`: the `best (…)` reason |
| What did I send this neighbor? | `edge` | `show bgp ipv4 unicast neighbors <ip> advertised-routes` |
| What did my side send, attribute by attribute? | `edge` | `show bgp ipv4 unicast <prefix>`, then the same command on the neighbor |
| Does the packet arrive at all? | any router or host | `tcpdump -lni <iface> -c 5 <filter>` in its Linux shell |

Note that `advertised-routes` lists prefixes, not every attribute. To compare attributes, look at
the route on both routers.

**Predict:** you prepend on edge and nothing changes. List three places, on any router, where the
reason could be.

## Part 2 — Ticket 1: the expensive link is busy

Traffic you send leaves by up1: edge prefers up1's routes. Traffic *to* you is up to everyone
else, so edge prepends its own AS three times toward up2 to make that path look longer.

```show
title: How traffic from far should reach you
text: "Simulated. Your announcements, then the path traffic from up2's network should take with up1 as primary."
simulate:
  - {from: edge, to: up1, label: "UPDATE 203.0.113.0/24 · 65001", color: "#1c7ed6", at: 0}
  - {from: edge, to: up2, label: "UPDATE · 65001 65001 65001 65001", color: "#1c7ed6", at: 0}
  - {path: [far, up2, up1, edge, web], label: "Expected: in through up1", color: "#2b8a3e", at: 2}
```

Reproduce it from up2's side of the world. The **Path in (far → web)** test in **Tests** does the
same.

```bash on:far
traceroute -n -q1 -w1 203.0.113.10
```

Read the hop before `edge`, not `edge`'s own line. `edge` answers traceroute from the interface its
reply leaves by, and its replies leave toward up1. So `edge` shows as `10.0.1.0`, its up1-link
address, whichever way the probe came in. The hop before it tells you the path:

- `198.51.100.1` straight before `edge` means up2 handed the packet to you directly.
- up1's `10.0.4.0` in between means it went through up1.

**Predict:** up2 hears your prefix from you and from up1. Using the order in Concepts, at which
step do you expect up2 to decide between the two paths, and why there?

```on:up2
show bgp ipv4 unicast 203.0.113.0/24
```

```vendors
ios-xe:
  cmd: show ip bgp 203.0.113.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 203.0.113.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

Read the `best (…)` reason at the end of the winning path: FRR tells you which step of the
decision process (RFC 4271 §9.1) settled it. Then read up2's config comments for what up2 offers
its customers.

```bash on:up2
grep "^! " /etc/frr/frr.conf
```

**Task 1.** Make traffic from up2's network reach you through up1, while up2 keeps your route as a
backup if up1 fails. Change only what you send: up2's policy is theirs.

Check with the traceroute from `far` again. If you want proof that the backup still works, pull
the edge–up1 cable (`labctl link inet-troubleshooting-2 edge:eth1 down`), run the traceroute,
and put it back (`… up`).

**Close the ticket:** one sentence for finance, and one for your team: what does a prepend
actually change, and for whom?

## Part 3 — Ticket 2: the new site can't reach you

cust is multihomed: it buys from you and from up1. It sends all its outbound traffic through you,
and spreads inbound traffic by announcing each site to a different provider.

```show
title: A request from cust's new site
text: "Simulated. What should happen when a user at 198.18.1.10 opens your web page."
simulate:
  - {path: [office, cust, edge, web], label: "GET from 198.18.1.10", color: "#e8590c", at: 0}
  - {path: [web, edge, cust, office], label: "200 OK", color: "#c2255c", at: 3}
```

Reproduce both sites from `office`:

```bash on:office
curl -s -m 3 --interface 198.18.0.10 http://203.0.113.10/
curl -s -m 3 --interface 198.18.1.10 http://203.0.113.10/
```

**Predict:** both requests leave cust by the same link to edge. What can differ between them on the
way, if not the path?

Find where the request stops. Start a capture on each hop toward `web`, then repeat the `curl`
from the new site in another terminal.

```bash on:edge
tcpdump -lni eth3 -c 6 tcp port 80
```

```bash on:web
tcpdump -lni eth1 -c 6 tcp port 80
```

```on:edge
show ip route 198.18.0.0/24
show ip route 198.18.1.0/24
```

**Task 2.** Get users at cust's new site (`198.18.1.10`) to `http://203.0.113.10/`, with every
protection on edge still in place. Keep cust's inbound traffic engineering as it is: the rest of
the Internet should still send the new site's traffic through up1.

**Close the ticket:** one sentence for cust, and one for your team. Then answer: what should
every multihomed customer tell you when they add a prefix?

## Part 4 — Ticket 3: the blackhole that drops nothing

RTBH lets a victim ask its upstream to drop traffic for one address before it crosses the victim's
link (RFC 7999). The request is an ordinary BGP route with a well-known community attached.

```show
title: Remotely triggered blackholing at up1
text: "Simulated. How the request should work when both sides are set up."
tables:
  "up1: route to 203.0.113.66":
    columns: [prefix, next hop]
    rows:
      - [203.0.113.0/24, edge]
simulate:
  - caption: "edge announces 203.0.113.66/32 to up1, tagged with the BLACKHOLE community 65535:666."
    send:
      - {from: edge, to: up1, label: "UPDATE /32 · BLACKHOLE", color: "#1c7ed6"}
  - caption: "up1's import policy sees the community and points the /32 at its discard address."
    tables: {"up1: route to 203.0.113.66": {set: [[203.0.113.66/32, "192.0.0.66 (discard)"]]}}
  - caption: "bot's packets now die at up1. Your link to up1 stays clear for everything else."
    send:
      - {path: [bot, up1, edge], label: "ping 203.0.113.66", color: "#e8590c", drop: "blackhole"}
```

Run **Attack: bot pings 203.0.113.66** from **Tests** and watch whether it still crosses your link:

```bash on:edge
tcpdump -lni eth1 -c 5 icmp
```

**Predict:** edge's route for the /32 carries the community. Name two things between edge's table
and up1's table that could still lose it.

Look at both ends:

```on:edge
show bgp ipv4 unicast 203.0.113.66/32
show bgp ipv4 unicast neighbors 10.0.1.1 advertised-routes
show bgp neighbors 10.0.1.1
```

```vendors
ios-xe:
  cmd: |
    show ip bgp neighbors 10.0.1.1 advertised-routes
    show ip bgp neighbors 10.0.1.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.1.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:up1
show bgp ipv4 unicast neighbors 10.0.1.0 received-routes
show bgp ipv4 unicast 203.0.113.66/32
show ip route 203.0.113.66
```

```vendors
ios-xe:
  cmd: |
    show ip bgp neighbors 10.0.1.0 received-routes
    show ip bgp 203.0.113.66/32
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route receive-protocol bgp 10.0.1.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

**Task 3.** Make up1 drop all traffic to `203.0.113.66` at its border, and only that address.

**Close the ticket:** one sentence for security, and one for your team. Then answer: how would
you test RTBH with an upstream *before* the next attack?

## Part 5 — Ticket 4: IPv6 to far fails

IPv6 runs on edge's session to up2 only: up1 doesn't offer IPv6 yet. Everything IPv6 from outside
reaches you through up2.

```show
title: IPv6 from web to far
text: "Simulated. The path a ping from web to far should take."
simulate:
  - {path: [web, edge, up2, far], label: "echo request", color: "#e8590c", at: 0}
  - {path: [far, up2, edge, web], label: "echo reply", color: "#c2255c", at: 3}
```

```bash on:web
ping -6 -c3 -W1 2001:db8:f:1::10
ping -6 -c3 -W1 3fff:3::1
```

**Predict:** one of these answers and one doesn't, over the same session. What does that rule out?

```on:edge
show bgp ipv6 unicast summary
show bgp ipv6 unicast neighbors 2001:db8:0:2::1 received-routes
show bgp ipv6 unicast
```

Compare the two lists: everything up2 sent, and what edge kept. For each prefix up2 sent, decide
whether a sensible edge *should* keep it, then compare that with what edge actually kept.

**Task 4.** Get `web` reaching `2001:db8:f:1::10` over IPv6, while edge still keeps bogons and
over-long prefixes out of its table.

**Close the ticket:** one sentence for the server team, and one for your team. Then answer: which
rule told you where the line should be, and where is it written down?

## Implementation notes

- Every router here is FRR 10.4. FRR prints the reason a path won after `best` on its line, which
  saves walking the decision process by hand.
- FRR adds `inform peer to blackhole prefix` to a route that carries BLACKHOLE, and on receipt it
  adds NO_ADVERTISE itself (FRR BGP documentation, RFC 7999 support).
- uRPF on FRR is the Linux kernel's `rp_filter` (1 strict, 2 loose), per interface, read with
  `sysctl` in the router's shell. The kernel uses the larger of `all` and the interface value.
- `received-routes` works on `up1`'s session from edge and on edge's sessions to cust and up2's
  IPv6 side, because `soft-reconfiguration inbound` is set there.
- Traffic stays tiny: `curl`, `traceroute`, and a 10-second ping at five packets a second.

## Summary

- At the Internet edge a fault often sits in another network. Every network applies its own policy and makes its own best-path decision.
- BGP has no message that says a route was received and decided against. A request that is ignored looks like one that was never sent, until you look from the other side.
- A route can be changed, stripped, rejected or outranked at four points: your outbound policy, the wire, the neighbor's inbound policy, and the neighbor's best-path selection.
- Work through four checkpoints in order: reproduce from the host, check your table and what you send, check what the neighbor received and decided, then check the data plane.
- For attributes, compare the detailed view of one prefix on both routers. The summary tables list prefixes, not everything attached to them.
- When every table agrees and traffic still disappears, stop reading tables and capture packets on each hop.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Outbound policy | What decides which of your routes, with which attributes, go on the wire to a neighbor | Concepts for this lab |
| Checkpoint | One of four places to look, in order, when a symptom spans two networks | Cross-AS troubleshooting method |
| Data plane | The packet path itself, where a check can drop packets although every table looks right | Cross-AS troubleshooting method |
| Adj-RIB-In | The routes a neighbor sent, before or after your inbound policy | Reading the diagnostic commands |
| Loc-RIB | Every accepted path, and the one chosen as best | Reading the diagnostic commands |
| Adj-RIB-Out | The routes that passed your outbound policy for one neighbor | Reading the diagnostic commands |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check inet-troubleshooting-2
```

## Further consideration

1. Which of your inbound traffic engineering depends on decisions made in other networks, and how
   would your monitoring tell you it had stopped working?
2. A customer that buys from you and from another provider changes how it announces its routes.
   What should its change checklist contain, and who should run it?
3. RTBH completes the attack for the address it protects. What would you want from an upstream
   instead, and how would you agree it with them?
4. Your edge filters are lists someone wrote once. What would keep it correct as the registries
   and best practice change?

## Reference

- [RFC 4271 §3.2, §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.2): the Adj-RIB-In, Loc-RIB and Adj-RIB-Out, and the BGP decision process
- [RFC 4271 §9.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.1): a route's degree of preference comes from local policy
- [RFC 8955 §12](https://www.rfc-editor.org/rfc/rfc8955.html#section-12): inter-provider routing as a web of trust
- [RFC 7854 §2](https://www.rfc-editor.org/rfc/rfc7854.html#section-2): the term post-policy Adj-RIB-In (Going deeper: which view of a route each FRR command shows)
- [RFC 1998 §3.2](https://www.rfc-editor.org/rfc/rfc1998.html#section-3.2): community-based configuration between customers and providers
- [RFC 3704](https://www.rfc-editor.org/rfc/rfc3704.html): ingress filtering and the uRPF modes
- [RFC 8704](https://www.rfc-editor.org/rfc/rfc8704.html): enhanced feasible-path uRPF
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html): communities and NO_EXPORT
- [RFC 7999 §3](https://www.rfc-editor.org/rfc/rfc7999.html#section-3): the BLACKHOLE community, agreement between networks, keeping it local
- [RFC 7454 §6.1.3](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.3): prefix filtering at the edge
- [RFC 9637](https://www.rfc-editor.org/rfc/rfc9637.html): the `3fff::/20` IPv6 documentation prefix used for up2's block
- [RFC 3701 §1, §6](https://www.rfc-editor.org/rfc/rfc3701.html): 6bone phaseout, with all prefixes to be reclaimed by 6 June 2006 (`3ffe::/16`)
- [RFC 3056](https://www.rfc-editor.org/rfc/rfc3056.html): 6to4 and the `2002::/16` prefix
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `show bgp`, neighbor options, communities, RFC 7999 support
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `rp_filter`
