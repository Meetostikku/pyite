# BGP monitoring with BMP

## Scenario

You run `edge` (Autonomous System (AS) 65001) with two upstreams, `up1` (AS 65002) and `up2` (AS 65003). Your monitoring
team runs `mon`, a collector. Today they learn about Border Gateway Protocol (BGP) by logging in to routers and running show
commands, and they're tired of it.

You'll set up the **BGP Monitoring Protocol (BMP)**: `edge` streams every route, every session
event and regular statistics to `mon`, as they happen. Then you'll use it to answer the questions
that usually need a router login.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | you (FRR) | 65001 | lo `10.255.0.1`; eth1 `10.0.1.0/31` → up1; eth2 `10.0.2.0/31` → up2; eth3 `192.168.9.1/24` → mon |
| `up1` | upstream (FRR) | 65002 | `10.0.1.1`; sends `198.51.100.0/24`, `198.51.100.128/25`, `10.99.0.0/16` |
| `up2` | upstream (FRR) | 65003 | `10.0.2.1`; sends `198.51.100.0/24`, `203.0.113.0/24` |
| `mon` | BMP collector | | `192.168.9.10`, listening on tcp/11019 |

`edge` already filters what the upstreams send: private space and anything longer than /24 are
dropped. On `mon`, `nf-bmp` is a small collector that prints each BMP message in plain words
(`nf-bmp log`, `peers`, `rib`, `stats`).

## Concepts for this lab

### Why polling fails and how BMP flips the model

A Border Gateway Protocol (BGP) router processes routes in stages, and each stage has its own
conceptual Routing Information Base (RIB) table (Request for Comments (RFC) 4271 §3.2):

1. **Pre-policy Adj-RIB-In:** raw routes exactly as each neighbour advertised them, *before*
   inbound filters, prefix lists, route-maps, or AS-path loop checks run. Routers discard rejected
   routes immediately by default to save memory unless you configure `soft-reconfiguration inbound`
   (as opposed to Route Refresh, RFC 2918, which re-requests routes on demand without storing a
   copy).
2. **Post-policy Adj-RIB-In:** routes that survived inbound policy for each neighbour.
3. **Loc-RIB:** the single best path per prefix chosen by the BGP decision process across all
   neighbours.
4. **Adj-RIB-Out:** routes selected and modified by outbound policy for advertisement to each peer.

Polling Command-Line Interface (CLI) `show` commands or Simple Network Management Protocol (SNMP)
tables only snapshots one router at a time. Anything that flapped between polls disappears, and
routes rejected by inbound policy are often never stored on the router at all.

**BGP Monitoring Protocol (BMP)** (RFC 7854) flips the architecture from pull to push. Instead of a
collector logging in to poll routers, each monitored router opens a persistent, one-way Transmission
Control Protocol (TCP) connection to the collector and streams every session event and route change
as it happens (RFC 7854 §3.2). Because the collector never sends BGP messages back, it cannot inject
routes or disrupt forwarding, and the router controls its own reconnection backoff (`min-retry` and
`max-retry`) if the collector restarts.

### BMP packet structure: Common Header and Per-Peer Header

Every BMP message starts with a 6-byte **Common Header** (RFC 7854 §4.1): 1-byte Version (`3`),
4-byte Message Length, and 1-byte Message Type (`0` Route Monitoring, `1` Statistics Report, `2`
Peer Down, `3` Peer Up, `4` Initiation, `5` Termination, `6` Route Mirroring).

Every message except Initiation and Termination is followed by a 42-byte **Per-Peer Header** (RFC
7854 §4.2) identifying which BGP neighbour the message describes: Peer Type (`0` global instance,
`1` Route Distinguisher (RD) instance, `2` local instance, or `3` Loc-RIB per RFC 9069), **Peer Flags**
(`V` = IPv6 peer address, `L` = `0` for pre-policy or `1` for post-policy, `A` = 2-byte legacy
`AS_PATH`), Peer Distinguisher (8 bytes), Peer Internet Protocol (IP) Address (16 bytes), Peer
Autonomous System Number (ASN, 4 bytes), Peer BGP ID (4 bytes), and a high-resolution timestamp
(4-byte seconds plus 4-byte microseconds).

For example, when `edge` receives `198.51.100.0/24` from `10.0.1.1` (AS 65002), it wraps the raw
BGP `UPDATE` inside a BMP Route Monitoring packet: Common Header `Version=3, Type=0`, followed by
Per-Peer Header `Peer Type=0, Flags V=0 L=0` (pre-policy) or `L=1` (post-policy), `Peer IP=10.0.1.1`,
`Peer AS=65002`, and the router's clock timestamp. If the same route survives inbound policy, the
collector sees two separate Route Monitoring messages for the same prefix—one tagged `L=0` and one
tagged `L=1`—which is how a monitoring system diffs what was offered against what was accepted.

```figure
type: header
title: BMP Common Header and Per-Peer Header (RFC 7854 §4.1 and §4.2), Route Monitoring from edge
fields:
  - {name: Version, short: Ver, bits: 8, value: 3, about: "BMP version 3"}
  - {name: Message Length, bits: 32, about: "Whole BMP message in bytes"}
  - {name: Message Type, short: Type, bits: 8, value: 0, about: "0 means Route Monitoring"}
  - {name: Peer Type, bits: 8, value: 0, about: "0 means a global instance peer"}
  - {name: IPv6 flag, short: V, bits: 1, value: 0, about: "1 if the peer address is IPv6"}
  - {name: Post-policy flag, short: L, bits: 1, highlight: true, about: "0: as received (pre-policy); 1: after inbound policy (post-policy)"}
  - {name: AS_PATH flag, short: A, bits: 1, about: "1 if the UPDATE uses legacy 2-byte AS numbers"}
  - {name: Reserved flags, short: Rsv, bits: 5, about: "Sent as zero"}
  - {name: Peer Distinguisher, bits: 64, about: "Tells apart peers in different VRFs; zero here"}
  - {name: Peer Address, bits: 128, value: "10.0.1.1", about: "The peer's address (IPv4 sits in the last 4 bytes)"}
  - {name: Peer AS, bits: 32, value: 65002, about: "The peer's AS number"}
  - {name: Peer BGP ID, bits: 32, about: "The peer's BGP router ID"}
  - {name: Timestamp (seconds), short: Seconds, bits: 32, about: "When the router got the route"}
  - {name: Timestamp (microseconds), short: Microsec., bits: 32, about: "Sub-second part of the timestamp"}
```

### BMP session lifecycle, message types and statistics

When a router connects to a BMP collector, it synchronises its entire BGP state in a strict order so
the collector can reconstruct every peer's table without missing live changes:

```mermaid
sequenceDiagram
  participant R as Monitored Router (edge)
  participant C as BMP Collector (mon)
  R->>C: Initiation (sysName, sysDescr)
  R->>C: Peer Up (peer IP, ASN, sent & rcvd OPEN)
  R->>C: Route Monitoring (L=0 pre / L=1 post UPDATEs)
  R->>C: Route Monitoring (empty UPDATE = End-of-RIB)
  Note over R,C: Live incremental updates follow
  R->>C: Statistics Report (periodic counters)
  R->>C: Peer Down (reason code 1-5 + NOTIFICATION)
```

- **Initiation (type `4`, RFC 7854 §4.3):** sent once when BMP connects; carries Type-Length-Value
  (TLV) strings identifying the router's hostname (`sysName`) and software version (`sysDescr`).
- **Peer Up (type `3`, RFC 7854 §4.10):** sent for each established BGP session; embeds the exact
  BGP `OPEN` messages sent and received so the collector knows negotiated capabilities such as
  4-byte ASNs or Add-Path before parsing subsequent `UPDATE`s.
- **Route Monitoring (type `0`, RFC 7854 §4.6):** encapsulates a raw BGP `UPDATE` message
  (announcements or withdrawals), tagged with the `L` flag (`0` = pre-policy, `1` = post-policy).
  After initial table replay finishes for a peer, the router sends an empty `UPDATE` as an
  **End-of-RIB** marker (RFC 4724 §2) so the collector knows the baseline dump is complete and
  subsequent messages are live changes.
- **Statistics Report (type `1`, RFC 7854 §4.8):** periodic per-peer counters—such as Type `0`
  (prefixes rejected by inbound policy), Type `3` (updates invalidated due to `AS_PATH` loop), Type
  `7` (current routes in Adj-RIB-In), and Type `8` (current routes in Loc-RIB).
- **Peer Down (type `2`, RFC 7854 §4.9):** sent when a BGP session drops, carrying a 1-byte reason
  code: `1` (local system closed with `NOTIFICATION`), `2` (local system closed without
  `NOTIFICATION`), `3` (remote peer closed with `NOTIFICATION`, carrying the peer's exact
  `NOTIFICATION` Protocol Data Unit (PDU)), `4` (remote closed without `NOTIFICATION`), or `5`
  (peer de-configured). Upon Peer Down, the collector implicitly clears all routes learned from that
  peer.

Later extensions added **Adj-RIB-Out** monitoring (RFC 8671, using the `O` flag in the Per-Peer
Header) and **Loc-RIB** monitoring (RFC 9069, Peer Type `3`), both of which FRR supports.

### Reading the `nf-bmp` and `show bmp` output in this lab

In `nf-bmp log`, each line decodes one BMP message: the message type, peer IP and ASN, `pre-policy`
or `post-policy` (from the Per-Peer Header `L` flag), and `+prefix [AS_PATH]` for announcements or
`End-of-RIB` when replay finishes. In `nf-bmp stats`, counters like `rejected by inbound policy`
and `invalid: AS path loop` are cumulative totals since the BGP session came up, whereas `routes
in Adj-RIB-In` and `routes in Loc-RIB` are current gauges. On `edge`, `show bmp` confirms whether
the TCP connection to the collector is `Up`, how many messages have been queued or sent, and which
RIB views are enabled.

## Before you start

- `bgp-ebgp-fundamentals-export-rib`: Adj-RIB-In, Loc-RIB and where inbound policy sits between them.
- `inet-session-hardening`: the inbound filter on `edge` works like the bogon filter there.

## Part 1 — Why show commands don't scale

### The problem

A router keeps several views of BGP. The **Adj-RIB-In** holds what each neighbor sent, before your
policy (*pre-policy*) and after it (*post-policy*). The **Loc-RIB** holds the best paths you
picked. Show commands let you see these, but only one router at a time, only now, and only while
you're logged in.

That breaks down quickly. With 200 routers you end up scraping Command-Line Interface (CLI) output on a timer, which is
slow, and you still miss whatever happened between polls. And the most useful view, what a peer
sent *before* your policy, often isn't kept at all.

```mermaid
flowchart TD
  A["Peer sends UPDATE"] --> B["Pre-policy Adj-RIB-In"]
  B --> C["Inbound policy (filters / route-maps)"]
  C --> D["Post-policy Adj-RIB-In"]
  D --> E["Best-path selection -> Loc-RIB"]
```

### A real example

When Facebook disappeared from the Internet on 4 October 2021, Cloudflare noticed within minutes:
its systems saw a burst of BGP withdrawals for Facebook's prefixes, then the Domain Name System (DNS) failures that
followed. That only works if route changes are **streamed** to a system that's watching, not
polled from the CLI later.

### What if a peer says "but I'm announcing it!"?

**Predict:** `edge` filters `10.99.0.0/16` on ingress and does not have `soft-reconfiguration inbound` enabled. If you ask `edge` for `up1`'s `received-routes`, will it show `10.99.0.0/16`?

`up1` opens a ticket: "We announce `10.99.0.0/16` and you aren't carrying it." To answer today, you
log in and check what `up1` sent:

```on:edge
show bgp ipv4 unicast neighbors 10.0.1.1 received-routes
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.1.1 received-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
```

```text
% Inbound soft reconfiguration not enabled
```

You can't. `edge` never kept the pre-policy routes, so it can show what it *accepted*, not what it
was *offered*. Keep that error in mind; it comes back in Part 3.

## Part 2 — A BMP session

### The idea

BMP turns the question around. Instead of a collector asking the router, the **router** opens a
Transmission Control Protocol (TCP) connection to the collector and pushes a copy of what it knows, as it changes (Request for Comments (RFC) 7854). The
collector never speaks BGP to anyone. It's a one-way feed, like a security camera rather than a
guard doing rounds.

Everything arrives as one of a few message types:

| Message | Sent when | Tells you |
|---|---|---|
| **Initiation** | the BMP session starts | which router this is (name, software) |
| **Peer Up** | a BGP session comes up, or BMP starts | the peer, and both `OPEN` messages |
| **Route Monitoring** | a route is learned or withdrawn | the BGP `UPDATE`, for one peer, pre- or post-policy |
| **Statistics Report** | on a timer | counters per peer: rejected by policy, loops, table sizes |
| **Peer Down** | a BGP session drops | the peer, and the reason |

Every message after Initiation carries a **per-peer header**: which peer, its AS, and a flag saying
whether the routes are pre-policy or post-policy (the `L` flag).

```show
title: A BMP session starts
text: Do Task 1 with this card running. edge introduces itself, reports each peer, replays its routes, then sends statistics every 10 s.
live:
  link: mon:eth1
  filter: tcp port 11019
  color: "#1c7ed6"
simulate:
  - {from: edge, to: mon, label: "Initiation (edge, FRRouting)", color: "#1c7ed6"}
  - {from: edge, to: mon, label: "Peer Up 10.0.1.1 AS65002", at: 0.8, color: "#2b8a3e"}
  - {from: edge, to: mon, label: "Peer Up 10.0.2.1 AS65003", at: 1.4, color: "#2b8a3e"}
  - {from: edge, to: mon, label: "Route Monitoring ×N", at: 2.2, color: "#2b8a3e"}
  - {from: edge, to: mon, label: "Statistics Report", at: 3.4, every: 4, count: 2, color: "#1c7ed6"}
```

**Predict:** when `edge` connects to `mon` on TCP port 11019, does `mon` need to speak BGP to `edge`, or does `edge` push its existing sessions and routes one-way?

**Task 1.** Point `edge` at the collector, stream post-policy routes, and send statistics every
10 seconds:

```on:edge
configure terminal
router bgp 65001
 bmp targets mon
  bmp connect 192.168.9.10 port 11019 min-retry 1000 max-retry 5000
  bmp monitor ipv4 unicast post-policy
  bmp stats interval 10000
 exit
end
show bmp
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     bmp server 1
      address 192.168.9.10 port-number 11019
      activate
     neighbor 10.0.1.1 bmp-activate server 1
     neighbor 10.0.2.1 bmp-activate server 1
    !
    show ip bgp bmp server 1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-6/irg-xe-16-6-book/irg-bmp.html
```

```bash on:mon
nf-bmp log
nf-bmp peers
```

```text
Initiation from router edge (FRRouting 10.4.1_git)
Peer Up      0.0.0.0 AS65001 (Loc-RIB)
Peer Up      10.0.1.1 AS65002
Peer Up      10.0.2.1 AS65003
Route Mon.   10.0.1.1 AS65002 post-policy: +198.51.100.0/24 [65001 65002]
Route Mon.   10.0.2.1 AS65003 post-policy: +203.0.113.0/24 [65001 65003]
Route Mon.   10.0.1.1 AS65002 post-policy: End-of-RIB
Statistics   10.0.1.1 AS65002: rejected by inbound policy = 6, ...
```

### What happened

When the BMP session came up, `edge` introduced itself, reported every BGP session that was
already up, and replayed its tables, ending each peer with an **End-of-RIB** marker. From then on,
every change is pushed as it happens. The collector rebuilt `edge`'s post-policy view without
ever logging in: try `nf-bmp rib post`.

Two details to notice. The `0.0.0.0 AS65001 (Loc-RIB)` peer is FRR describing its own Loc-RIB
(RFC 9069). And each AS path starts with `65001`, `edge`'s own AS, which up1 never sent. See
Implementation notes.

## Part 3 — Before and after policy

### The idea

The post-policy view shows what you *kept*. To settle "but I'm announcing it!", you need what you
were *offered*. That's the pre-policy Adj-RIB-In, and there's a catch: a router can only report a
copy it has kept. Keeping every route every peer sends costs memory, which is why routers don't do
it by default.

**Predict:** you ask for pre-policy monitoring without telling `edge` to keep pre-policy routes.
What will the collector receive?

**Task 2.** Keep a pre-policy copy for both upstreams (`soft-reconfiguration inbound`), and stream it:

```on:edge
configure terminal
router bgp 65001
 address-family ipv4 unicast
  neighbor 10.0.1.1 soft-reconfiguration inbound
  neighbor 10.0.2.1 soft-reconfiguration inbound
 exit-address-family
 bmp targets mon
  bmp monitor ipv4 unicast pre-policy
 exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     address-family ipv4
      neighbor 10.0.1.1 soft-reconfiguration inbound
      neighbor 10.0.2.1 soft-reconfiguration inbound
    !
    show ip bgp bmp server summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-s4.html
```

```bash on:mon
nf-bmp rib
```

```text
pre-policy Adj-RIB-In
  10.0.1.1 AS65002         10.99.0.0/16         [65001 65002]
  10.0.1.1 AS65002         192.168.9.0/24       [65001 65002 65001]
  10.0.1.1 AS65002         198.51.100.0/24      [65001 65002]
  10.0.1.1 AS65002         198.51.100.128/25    [65001 65002]
  10.0.1.1 AS65002         203.0.113.0/24       [65001 65002 65001 65003]
post-policy Adj-RIB-In
  10.0.1.1 AS65002         198.51.100.0/24      [65001 65002]
```

### What happened

```mermaid
flowchart TD
  A["Pre-policy Adj-RIB-In from up1 (5 routes)"] --> B["10.99.0.0/16 & /25 -> Rejected by policy"]
  A --> C["192.168.9.0/24 & 203.0.113.0/24 -> AS-path loop"]
  A --> D["198.51.100.0/24 -> Post-policy Adj-RIB-In"]
```

Without the stored copy, pre-policy monitoring sends only End-of-RIB markers: an empty view. With
it, the two views tell the whole story for `up1`:

- `10.99.0.0/16` and `198.51.100.128/25` were **offered** and **rejected** by your policy (private
  space; longer than /24). That answers the ticket, with evidence, from the collector.
- `192.168.9.0/24` and `203.0.113.0/24` came back from `up1` with `65001` already in the path.
  Those are your own routes echoed back; BGP's AS-path loop check drops them. The statistics show
  both kinds of rejection:

```bash on:mon
nf-bmp stats
```

```text
10.0.1.1 AS65002
  rejected by inbound policy               12
  invalid: AS path loop                    11
  routes in Adj-RIB-In (pre-policy)        5
  routes in Loc-RIB                        1
```

The counters are cumulative message counts since the session started, not current routes.

## Part 4 — What happened at 3 a.m.?

### The idea

Show commands describe *now*. When a session flapped overnight, you want to know when, which peer,
and who closed it. BMP's **Peer Down** message carries a reason code, and the collector keeps it.

**Predict:** when `up1` shuts down its BGP session to `edge`, what Peer Down reason will `mon` log, and what happens to `up1`'s routes in `mon`'s views?

**What if** `up1` takes the session down for maintenance and brings it back? Play `up1`:

```on:up1
configure terminal
router bgp 65002
 neighbor 10.0.1.0 shutdown message maintenance
end
```

Wait a few seconds, then bring it back:

```on:up1
configure terminal
router bgp 65002
 no neighbor 10.0.1.0 shutdown
end
```

```bash on:mon
nf-bmp log 40 | grep Peer
```

```text
00:10:52 Peer Down    10.0.1.1 AS65002: remote peer sent a NOTIFICATION
00:10:58 Peer Up      10.0.1.1 AS65002
```

```show
title: A flap, as the collector sees it
text: The BGP session drops and recovers; edge reports both, with a reason, and replays up1's routes.
simulate:
  - {from: up1, to: edge, label: "NOTIFICATION Cease (shutdown)", color: "#c92a2a"}
  - {from: edge, to: mon, label: "Peer Down: remote sent NOTIFICATION", at: 0.8, color: "#c92a2a"}
  - {from: up1, to: edge, label: "OPEN", at: 2.2, color: "#1c7ed6"}
  - {from: edge, to: mon, label: "Peer Up 10.0.1.1", at: 3, color: "#2b8a3e"}
  - {from: edge, to: mon, label: "Route Monitoring (replay)", at: 3.6, color: "#2b8a3e"}
```

### What happened

The collector recorded the flap with timestamps and a reason, *remote peer sent a NOTIFICATION*,
so the next morning you know `up1` closed the session, not you. It also dropped `up1`'s routes from
its views and rebuilt them after Peer Up, so its picture of `edge` stayed correct throughout. A
real collector (OpenBMP, pmacct, GoBMP) stores all of this in a database, so you can ask what any
peer was sending at any moment last week.

## Implementation notes

- **FRR prepends its own AS in BMP route monitoring.** Every AS path FRR 10.4 reported started with
  `65001`. tshark decodes the same thing, so it isn't the collector. RFC 7854 §4.6 says Route
  Monitoring carries the `UPDATE` as received; remember this when comparing FRR's BMP feed with
  other routers'.
- **Pre-policy needs a stored copy.** FRR only sends pre-policy routes for peers with
  `soft-reconfiguration inbound`; without it you get End-of-RIB markers only.
- **No standard port.** BMP has no IANA-assigned port; collectors commonly use 1790, 5000 or
  11019. This lab uses 11019, and the Capture panel's **BMP** preset decodes it.
- FRR's statistics include a vendor-specific counter (type 65531), shown as such by the collector.

## Verify

```console
labctl check inet-bmp-monitoring
```

## Further consideration

1. Pre-policy monitoring needs the router to keep every route every peer sends. On a router with
   20 full-table peers, what does that cost, and where would you turn it on?
2. BMP is one-way and unauthenticated. What happens if the collector is unreachable for an hour,
   and what does that mean for how you design the collector tier?
3. RFC 8671 adds Adj-RIB-Out monitoring and RFC 9069 the Loc-RIB. Which problems does each solve
   that pre- and post-policy Adj-RIB-In can't?
4. You can now see every route change across your network. What would you alert on, and how
   would you avoid alerting on normal Internet churn?

## Reference

- [RFC 7854 §4](https://www.rfc-editor.org/rfc/rfc7854#section-4): BMP message types, the per-peer header and the L flag (Parts 2–3)
- [RFC 7854 §4.8–§4.9](https://www.rfc-editor.org/rfc/rfc7854#section-4.8): Statistics Report types and Peer Down reasons (Parts 3–4)
- [RFC 9069](https://www.rfc-editor.org/rfc/rfc9069): Loc-RIB monitoring (Part 2)
- [RFC 8671](https://www.rfc-editor.org/rfc/rfc8671): Adj-RIB-Out monitoring (Further consideration)
- [FRR BMP](https://docs.frrouting.org/en/latest/bmp.html): `bmp targets`, `bmp connect`, `bmp monitor`, `bmp stats` (Tasks 1–2)
- Cloudflare, [Understanding how Facebook disappeared from the Internet](https://blog.cloudflare.com/october-2021-facebook-outage/) (2021): route changes seen as they happened (Part 1)
