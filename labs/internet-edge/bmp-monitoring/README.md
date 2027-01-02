# BGP monitoring with BMP

## Introduction

**What it is.** The BGP Monitoring Protocol (BMP) lets a router stream what its Border Gateway
Protocol (BGP) sessions carry to a collector, as it happens: every route each neighbor sent, before
and after the router's own policy, every session going up or down, and regular statistics. The
collector only listens; BMP never changes a route.

**The problem it solves.** The earlier labs of this module filter and protect BGP, but someone
still has to see what the routers received. Logging in to one router at a time shows only that
router, only now, and only the routes it kept. Part 1 shows why that breaks down on a real network.

**Where it came from.** `inet-primer` gave the module's story; this is BMP's own. John Scudder made
the case against an ordinary BGP session in the first BMP draft, written at Cisco Systems in August
2005: researchers wanted the Adj-RIBs-In, the tables of routes each neighbor sent, and the outbound
side wasn't enough
([draft-scudder-bmp-00 §1](https://www.ietf.org/archive/id/draft-scudder-bmp-00.txt)). It took until
2016 to become Request for Comments (RFC) 7854, by Scudder, Rex Fernando and Stephen Stuart.

**Where this lab fits.** This is the fourth hands-on lab of the Internet edge module, after
`inet-session-hardening`. You connect `edge` to a collector and answer with BMP the questions that
usually need a router login. `inet-troubleshooting` comes next and puts the first half of the module
to work on broken networks.

## Before you start

- `bgp-ebgp-fundamentals-export-rib`: the table of routes received from each neighbor (Adj-RIB-In), the table of best routes (Loc-RIB), and where inbound policy sits between them.
- `inet-session-hardening`: how an inbound filter drops private address space and prefixes that are too long. The inbound filter on `edge` works like the bogon filter there.
- General Border Gateway Protocol (BGP) knowledge: how two routers open a session, what an UPDATE message announces or withdraws, and that a router rejects a route that already has its own Autonomous System (AS) number in the path.

## Scenario

You run `edge` (AS 65001) with two upstreams, `up1` (AS 65002) and `up2`
(AS 65003). Your monitoring team runs `mon`, a collector. Today they learn about BGP by logging in to routers and running show commands, and they're tired of it.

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

**The plain idea.** A BGP router doesn't keep one table of routes; it keeps several, one for each
stage a route passes through. Request for Comments (RFC) 4271 §3.2 names three conceptual
Routing Information Bases (RIBs): Adj-RIBs-In, Loc-RIB and Adj-RIBs-Out. BMP then splits the
Adj-RIB-In into a pre-policy and a post-policy view (RFC 7854 §5), which gives four stages:

| Stage | What it holds |
|---|---|
| 1. **Pre-policy Adj-RIB-In** | raw routes exactly as each neighbor advertised them, *before* inbound filters, prefix lists, route-maps or AS-path loop checks run |
| 2. **Post-policy Adj-RIB-In** | the routes from each neighbor that survived inbound policy |
| 3. **Loc-RIB** | the single best path per prefix, chosen by the BGP decision process across all neighbors |
| 4. **Adj-RIB-Out** | the routes chosen, and changed by outbound policy, for advertising to each peer |

Whether a router really keeps a copy of stage 1 is a separate question. Part 1 asks it, and
Part 3 answers it.

Polling Command-Line Interface (CLI) `show` commands or Simple Network Management Protocol (SNMP)
tables only gives you a snapshot of one router at a time. Anything that flapped (went away and came
back) between two polls is gone.

Before BMP, operators lived with that. RFC 7854 says this data could only be obtained through screen scraping
([RFC 7854 §1](https://www.rfc-editor.org/rfc/rfc7854.html#section-1)): a script that logs in, runs a show command and picks the text
apart. That is the lesson's description of the technique. Since the output is written for people, a script has to be fitted to
each vendor's layout.

You could also give the collector an ordinary BGP session with the router. But BGP advertises
only the routes a router uses itself ([RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3)). The collector would hear the
winners, and never the routes that lost or were filtered. BMP was designed to fill that gap.

**BMP** (RFC 7854) flips the model from pull to push. A collector no longer logs in to poll
routers. Instead, each monitored router holds a long-lived Transmission Control Protocol (TCP)
connection to the collector, and messages flow one way over it. The router streams session events and
route changes as they happen (RFC 7854 §3.2). In this lab the router opens the connection. The RFC
lets either side do it, by configuration.

- The collector never sends BGP messages back, so it can't inject routes or disrupt forwarding.
- If the collector restarts, the router controls its own reconnection backoff, the growing wait
  between attempts (`min-retry` and `max-retry`).

One-way is a design goal, not a missing feature. The authors wanted BMP to be simple, easy to
implement and to disturb the router's service as little as possible, and they state that it isn't
suitable as a routing protocol ([RFC 7854 Abstract](https://www.rfc-editor.org/rfc/rfc7854.html)).
A router that never listens has nothing to parse from the collector and nothing to obey. The RFC even
lets the router block the return direction, or throw away whatever arrives on it
([RFC 7854 §3.2](https://www.rfc-editor.org/rfc/rfc7854.html#section-3.2)).

The cost is that the collector can't ask for anything. It can't say "send that again" or "only these
prefixes". Every option is set on the router, and a collector that wants a fresh copy has to drop the
connection and let the router start over.

"As they happen" has one small print. If a route changes several times before the router gets to send
it, the router may send only the final state. The RFC calls this state compression
([RFC 7854 §5](https://www.rfc-editor.org/rfc/rfc7854.html#section-5)). Without it, the RFC warns, a router could need unbounded storage to queue messages
([RFC 7854 §6](https://www.rfc-editor.org/rfc/rfc7854.html#section-6)). The price is that a very
fast flap can be missing from the collector's log too.

### BMP packet structure: Common Header and Per-Peer Header

A collector reads one long stream of bytes that mixes many neighbors and many kinds of event. For each
message it needs two answers: where does this message end and what kind is it, and which neighbor is
it about? BMP uses one header for each question.

Every BMP message starts with a 6-byte **Common Header** (RFC 7854 §4.1):

| Field | Size | Value |
|---|---|---|
| Version | 1 byte | `3` |
| Message Length | 4 bytes | the whole message |
| Message Type | 1 byte | `0` Route Monitoring, `1` Statistics Report, `2` Peer Down, `3` Peer Up, `4` Initiation, `5` Termination, `6` Route Mirroring |

Every message except Initiation and Termination then has a 42-byte **Per-Peer Header** (RFC 7854
§4.2). It says which BGP neighbor the message is about. A wrong answer here would file one
neighbor's routes under another. An address alone isn't enough, because two private networks on the
same router can each have a neighbor with the same address. The Peer Type and Peer Distinguisher are
there to tell those apart ([RFC 7854 §4.2](https://www.rfc-editor.org/rfc/rfc7854.html#section-4.2)):

- **Peer Type:** `0` global instance, `1` Route Distinguisher (RD) instance, `2` local instance,
  or `3` Loc-RIB (RFC 9069).
- **Peer Flags:** `V` = IPv6 peer address; `L` = `0` for pre-policy or `1` for post-policy;
  `A` = 2-byte legacy `AS_PATH`.
- **Peer Distinguisher** (8 bytes), **Peer Internet Protocol (IP) Address** (16 bytes), **Peer
  Autonomous System Number** (ASN, 4 bytes) and **Peer BGP ID** (4 bytes).
- A high-resolution **timestamp**: 4 bytes of seconds plus 4 bytes of microseconds. It records when
  the router received the route, not when the collector heard about it. Zero means the router doesn't
  know.

**An example.** Say `edge` receives `198.51.100.0/24` from `10.0.1.1` (AS 65002). It wraps the
route, as a BGP `UPDATE`, inside a BMP Route Monitoring message:

- Common Header: `Version=3, Type=0`.
- Per-Peer Header: `Peer Type=0`, `Flags V=0 L=0` (pre-policy) or `L=1` (post-policy),
  `Peer IP=10.0.1.1`, `Peer AS=65002`, and the router's clock timestamp.

If the route survives inbound policy and both views are monitored, the collector sees two Route
Monitoring messages for the same prefix: one tagged `L=0` and one tagged `L=1`. Comparing the two
is how a monitoring system tells what was offered from what was accepted.

Why send both? They answer different questions. The pre-policy view shows what the neighbor really
said, and is the main thing most users want to monitor. The post-policy view shows whether your
own filters did what you meant, so it serves for checking and auditing policy
([RFC 8671 §1](https://www.rfc-editor.org/rfc/rfc8671.html#section-1)). A router may offer only one of them. The RFC allows for that, because
some BGP implementations don't store routes that policy has filtered out
([RFC 7854 §5](https://www.rfc-editor.org/rfc/rfc7854.html#section-5)). Part 3 runs into exactly that limit.

```figure
type: header
title: BMP Common Header and Per-Peer Header, Route Monitoring from edge
note: "Layout from RFC 7854 §4.1 and §4.2."
fields:
  - {name: Version, short: Ver, bits: 8, value: 3, about: "BMP version 3"}
  - {name: Message Length, bits: 32, about: "Whole BMP message in bytes"}
  - {name: Message Type, short: Type, bits: 8, value: 0, about: "0 means Route Monitoring"}
  - {name: Peer Type, bits: 8, value: 0, about: "0 means a global instance peer"}
  - {name: IPv6 flag, short: V, bits: 1, value: 0, about: "1 if the peer address is IPv6"}
  - {name: Post-policy flag, short: L, bits: 1, highlight: true, about: "0: as received (pre-policy); 1: after inbound policy (post-policy)"}
  - {name: AS_PATH flag, short: A, bits: 1, about: "1 if the UPDATE uses legacy 2-byte AS numbers"}
  - {name: Reserved flags, short: Rsv, bits: 5, about: "Sent as zero"}
  - {name: Peer Distinguisher, bits: 64, about: "Tells apart peers that share an address, in different private networks; zero here"}
  - {name: Peer Address, bits: 128, value: "10.0.1.1", about: "The peer's address (IPv4 sits in the last 4 bytes)"}
  - {name: Peer AS, bits: 32, value: 65002, about: "The peer's AS number"}
  - {name: Peer BGP ID, bits: 32, about: "The peer's BGP router ID"}
  - {name: Timestamp (seconds), short: Seconds, bits: 32, about: "When the router got the route"}
  - {name: Timestamp (microseconds), short: Microsec., bits: 32, about: "Sub-second part of the timestamp"}
```

### BMP session lifecycle, message types and statistics

A collector that joins late has a problem: a stream of changes means nothing without the starting
point. It's like being handed the score updates from a match without knowing the score.

When a router connects to a BMP collector, it first sends its whole BGP state, in a fixed order.
That way the collector can rebuild every peer's table without missing live changes:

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
  R->>C: Peer Down (reason code 1-5, with the NOTIFICATION for 1 and 3)
```

- **Initiation (type `4`, RFC 7854 §4.3):** sent as the first message when BMP connects (the RFC lets a router send more later). It carries
  Type-Length-Value (TLV) strings with the router's hostname (`sysName`) and software version
  (`sysDescr`).
- **Peer Up (type `3`, RFC 7854 §4.10):** sent for each established BGP session. It embeds the
  exact BGP `OPEN` messages sent and received. So the collector knows the negotiated
  capabilities, such as 4-byte ASNs or Add-Path, before it parses any `UPDATE`.
- **Route Monitoring (type `0`, RFC 7854 §4.6):** wraps a BGP `UPDATE` (announcements or
  withdrawals), tagged with the `L` flag (`0` = pre-policy, `1` = post-policy). When the first
  replay of a peer's table is done, the router sends an empty `UPDATE` as an **End-of-RIB** marker
  (RFC 4724 §2). Now the collector knows the baseline is complete and later messages are live
  changes.
- **Statistics Report (type `1`, RFC 7854 §4.8):** periodic counters per peer. Examples: type `0`
  (prefixes rejected by inbound policy), type `4` (updates invalid because of an `AS_PATH` loop),
  type `7` (routes now in Adj-RIB-In) and type `8` (routes now in Loc-RIB).
- **Peer Down (type `2`, RFC 7854 §4.9):** sent when a BGP session drops. It carries a 1-byte
  reason code:

  | Code | Who closed it, and how |
  |---|---|
  | `1` | the local system, with a `NOTIFICATION` |
  | `2` | the local system, without a `NOTIFICATION` |
  | `3` | the remote peer, with a `NOTIFICATION`; the peer's exact `NOTIFICATION` Protocol Data Unit (PDU) is included |
  | `4` | the remote peer, without a `NOTIFICATION` |
  | `5` | nobody, necessarily: the router will no longer report on this peer, because its configuration changed |

The reason code matters because it says which end acted, which is the first thing you ask after an
outage. Peer Down also saves work: it tells the collector to drop every route from that peer, so the router doesn't
need to withdraw them one by one ([RFC 7854 §4.9](https://www.rfc-editor.org/rfc/rfc7854.html#section-4.9)).

Later extensions filled in the other two tables, and each came from a gap operators had hit:

- **Adj-RIB-Out** (RFC 8671, 2019, the `O` flag in the Per-Peer Header). A provider couldn't see through BMP what it
  was advertising to a customer, and asking the customer to run BMP wasn't realistic
  ([RFC 8671 §1](https://www.rfc-editor.org/rfc/rfc8671.html#section-1)).
- **Loc-RIB** (RFC 9069, 2022, Peer Type `3`). To learn which routes had won, a collector had to
  take in everything and re-run the router's decision process itself, including internal distances
  it couldn't easily know ([RFC 9069 §1](https://www.rfc-editor.org/rfc/rfc9069.html#section-1)).

FRR 10.4 supports Loc-RIB monitoring, but not Adj-RIB-Out: its BMP source has no RFC 8671 support ([FRR 10.4.1 bgp_bmp.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_bmp.c)).

<details class="deeper"><summary>Going deeper: the other message types and every statistics counter</summary>

Two message types never appear in this lab:

- **Termination (type 5)** is the router's last message before it closes the BMP connection on
  purpose. It carries a reason: administratively closed, unspecified, out of resources, redundant
  connection, or permanently closed.
- **Route Mirroring (type 6)** copies BGP messages verbatim. RFC 7854 §4.7 names two uses: a
  full-fidelity copy of everything the peer sent, and error reporting, where it carries the exact
  bytes of an `UPDATE` the router treated as a withdrawal because it was malformed (RFC 7606), or
  says that messages were lost. FRR 10.4 mirrors every message except `OPEN`. The RFC advises against
  the first use on ordinary routers: with no state compression, the queue could grow without limit,
  and could even slow routing down ([RFC 7854 §6](https://www.rfc-editor.org/rfc/rfc7854.html#section-6)).

The Statistics Report carries a list of (type, length, value) counters (RFC 7854 §4.8):

| Type | Counter | Kind |
|---|---|---|
| 0 | prefixes rejected by inbound policy | count |
| 1 | duplicate prefix advertisements | count |
| 2 | duplicate withdraws | count |
| 3 | updates invalid because of a CLUSTER_LIST loop | count |
| 4 | updates invalid because of an AS_PATH loop | count |
| 5 | updates invalid because of ORIGINATOR_ID | count |
| 6 | updates invalid because of an AS_CONFED loop | count |
| 7 | routes in Adj-RIBs-In | gauge |
| 8 | routes in Loc-RIB | gauge |
| 9, 10 | the same two gauges per address family | gauge |
| 11 | updates treated as withdraw | count |
| 12 | prefixes treated as withdraw | count |
| 13 | duplicate update messages | count |

Counts are 32-bit and only grow; gauges are 64-bit and go up and down (RFC 7854 §4.8). Later RFCs (for example
RFC 8671 for Adj-RIB-Out) add more types, and vendors use numbers near the top of the range for
their own, like FRR's 65531 (see Implementation notes).

</details>

### Reading the `nf-bmp` and `show bmp` output in this lab

- **`nf-bmp log`:** each line decodes one BMP message. It shows the message type, the peer IP and
  ASN, and `pre-policy` or `post-policy` (from the Per-Peer Header `L` flag). Then comes
  `+prefix [AS_PATH]` for an announcement, or `End-of-RIB` when a replay finishes.
- **`nf-bmp stats`:** counters like `rejected by inbound policy` and `invalid: AS path loop` are
  cumulative totals since the BGP session came up. `routes in Adj-RIB-In` and `routes in Loc-RIB`
  are gauges: they show the current number, which can go up or down.
- **`show bmp`** on `edge`: whether the TCP connection to the collector is `Up`, how many messages
  have been queued or sent, and which RIB views are enabled.

## Part 1 — Why show commands don't scale

### The problem

A router keeps several views of BGP. The **Adj-RIB-In** holds what each neighbor sent, before your
policy (*pre-policy*) and after it (*post-policy*). The **Loc-RIB** holds the best paths you
picked. Show commands let you see these, but only one router at a time, only now, and only while
you're logged in.

That breaks down quickly. With 200 routers you end up scraping CLI output on a timer. That's
slow, and you still miss whatever happened between polls. And the most useful view, what a peer
sent *before* your policy, often isn't kept at all.

That isn't sloppiness by router vendors. BGP's specification describes the tables as a way of
thinking about the process, and says outright that a router needn't keep separate copies
([RFC 4271 §3.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.2)). Once a filter has rejected a route, forwarding has no use for it,
so keeping it is a choice someone has to make.

```mermaid
flowchart TD
  A["Peer sends UPDATE"] --> B["Pre-policy Adj-RIB-In"]
  B --> C["Inbound policy (filters / route-maps)"]
  C --> D["Post-policy Adj-RIB-In"]
  D --> E["Best-path selection -> Loc-RIB"]
```

### A real example

When Facebook disappeared from the Internet on 4 October 2021, Cloudflare noticed within minutes.
Its systems saw a burst of BGP withdrawals for Facebook's prefixes, then the Domain Name System
(DNS) failures that followed. Cloudflare's post doesn't mention BMP, so what follows is the lesson's own reasoning: that kind of
detection only works if route changes are **streamed** to a system that's watching, not
polled from the CLI later.

### What if a peer says "but I'm announcing it!"?

**Predict:** `edge` filters `10.99.0.0/16` on ingress, and `soft-reconfiguration inbound` (the option
that keeps a copy of every route a neighbor sends) is not enabled. If you ask `edge` for `up1`'s `received-routes`, will it show `10.99.0.0/16`?

`up1` opens a ticket: "We announce `10.99.0.0/16` and you aren't carrying it." To answer today, you
log in and check what `up1` sent:

```on:edge
show bgp ipv4 unicast neighbors 10.0.1.1 received-routes
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.1.1 received-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
```

```text
% Inbound soft reconfiguration not enabled
```

You can't. `edge` never kept the pre-policy routes, so it can show what it *accepted*, not what it
was *offered*. Keep that error in mind; it comes back in Part 3.

```show
title: Where 10.99.0.0/16 disappears
text: Step through up1's announcement passing edge's three views of BGP.
tables:
  "edge: views of 10.99.0.0/16":
    columns: [view, "holds it"]
    rows: [[pre-policy Adj-RIB-In, "not kept"], [post-policy Adj-RIB-In, "-"], [Loc-RIB, "-"]]
simulate:
  - caption: up1 announces 10.99.0.0/16 on edge's eth1, exactly as its ticket says.
    send: [{from: up1, to: edge, label: "UPDATE 10.99.0.0/16", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 10.99.0.0/16, AS_PATH: 65002, NEXT_HOP: 10.0.1.1}, tag: [NLRI]}]
  - caption: edge's inbound policy rejects private space. Without soft-reconfiguration inbound, no pre-policy copy is kept, so the route leaves no trace.
    send: [{from: up1, to: edge, label: "UPDATE 10.99.0.0/16", color: "#c92a2a", drop: "inbound policy", pdu: {proto: BGP UPDATE, NLRI: 10.99.0.0/16}, tag: [NLRI]}]
    tables: {"edge: views of 10.99.0.0/16": {set: [[post-policy Adj-RIB-In, "no: rejected"], [Loc-RIB, "no"]]}}
  - caption: Asked for received-routes, edge can only say inbound soft reconfiguration isn't enabled. It knows what it accepted, not what it was offered.
    ports: {edge:eth1: {text: "no pre-policy copy", tone: warn}}
```

```quiz
question: "Why can't edge show what up1 sent in `received-routes`?"
choices:
  - text: "Without soft-reconfiguration inbound, edge doesn't keep the pre-policy copy of the routes"
    correct: true
    why: "Keeping every route every peer sends costs memory, so routers discard what policy rejects unless told otherwise."
  - text: "up1 never sent the route"
    why: "The error says nothing about up1; it says edge didn't keep a copy."
  - text: "Show commands only work on the Loc-RIB"
    why: "Show commands can display Adj-RIB-In views, but only views the router keeps."
```

```quiz
question: "Why does polling routers with show commands miss things?"
choices:
  - text: "Anything that changes and changes back between two polls is never seen"
    correct: true
    why: "Polling samples the state now. A flap at 3 a.m. between polls leaves no trace; a stream reports changes as they happen, though several very fast changes can be merged into the last one."
  - text: "Show commands are slower than BGP"
    why: "Speed isn't the issue; the gaps between samples are."
  - text: "Show commands only work for one address family"
    why: "They can show any address family; they still only describe one router at one moment."
```

## Part 2 — A BMP session

### The idea

BMP turns the question around. Instead of a collector asking the router, the **router** opens a
TCP connection to the collector. It pushes a copy of what it knows, as it changes (RFC 7854). There
is no greeting to wait for: the router starts sending as soon as the connection is up. The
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

Every message except Initiation (and Termination, which this lab never sends) carries a
**per-peer header**: which peer, its AS, and a flag saying whether the routes are pre-policy or
post-policy (the `L` flag).

**Predict:** `edge`'s BGP sessions to `up1` and `up2` came up long before you point it at `mon`.
When `edge` connects, will `mon` ever hear about those sessions and the routes learned on them,
or only about changes from now on?

```show
title: A BMP session starts
text: Step through what edge sends once it connects, or start the card and do Task 1 to see the real messages. Every message goes one way, edge to mon.
live:
  link: mon:eth1
  filter: tcp port 11019
  color: "#1c7ed6"
simulate:
  - caption: edge opens a TCP connection to mon on port 11019 and introduces itself with an Initiation message, its name and software. mon never answers in BMP; it only listens.
    send:
      - {from: edge, to: mon, label: "Initiation (edge, FRRouting)", color: "#1c7ed6", pdu: {proto: BMP Initiation, sysName: edge, sysDescr: FRRouting}, tag: [sysName]}
  - caption: For each BGP session that is already up, edge sends a Peer Up, with the peer's address and AS in the per-peer header. up1 is 10.0.1.1 in AS 65002, up2 is 10.0.2.1 in AS 65003.
    send:
      - {from: edge, to: mon, label: "Peer Up 10.0.1.1 AS65002", color: "#2b8a3e", pdu: {proto: BMP Peer Up, Peer address: 10.0.1.1, Peer AS: 65002}, tag: [Peer address, Peer AS]}
      - {from: edge, to: mon, label: "Peer Up 10.0.2.1 AS65003", at: 0.6, color: "#2b8a3e", pdu: {proto: BMP Peer Up, Peer address: 10.0.2.1, Peer AS: 65003}, tag: [Peer address, Peer AS]}
  - caption: edge replays every route it already holds, each wrapped in a Route Monitoring message. With post-policy monitoring, the L flag is set, so these are the routes edge accepted.
    send:
      - {from: edge, to: mon, label: "Route Monitoring ×N", color: "#2b8a3e", pdu: {proto: BMP Route Monitoring, Peer address: 10.0.1.1, L flag: post-policy, Carries: BGP UPDATE}, tag: [Peer address, L flag]}
  - caption: From now on, edge sends a Statistics Report every 10 seconds, with counters for each peer, such as routes rejected by policy.
    send:
      - {from: edge, to: mon, label: "Statistics Report", color: "#1c7ed6", pdu: {proto: BMP Statistics Report, Peer address: 10.0.1.1, Interval: 10 s}}
      - {from: edge, to: mon, label: "Statistics Report", at: 1.6, color: "#1c7ed6", pdu: {proto: BMP Statistics Report, Peer address: 10.0.2.1, Interval: 10 s}}
```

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
```

`edge` needs a few seconds to connect to the collector. Wait a moment, then look:

```on:edge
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
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_bgp_monitoring_protocol.html
eos:
  cmd: |
    # EOS sends pre- and post-policy routes by default
    router bgp 65001
     bgp monitoring
     monitoring station mon
      connection address 192.168.9.10
      connection mode active port 11019
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
sros:
  cmd: |
    # MD-CLI; BMP and each station are disabled by default
    configure bmp admin-state enable
    configure bmp station "mon" admin-state enable
    configure bmp station "mon" connection station-address ip-address 192.168.9.10
    configure bmp station "mon" connection station-address port 11019
    configure router bgp monitor admin-state enable
    configure router bgp monitor station "mon"
  doc: https://documentation.nokia.com/sr/25-3/7750-sr/pdf/Unicast_Routing_Protocols_Guide_25.3.R1.pdf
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
Statistics   10.0.1.1 AS65002: rejected by inbound policy = 8, ...
```

The same log as a ladder, one message per row. Every arrow points one way:

```show
title: What mon logged, as a ladder
text: Step through nf-bmp's log from the start of the BMP session. mon only listens.
simplifies: "The log is trimmed: one Route Monitoring per upstream, one End-of-RIB and one Statistics Report; the TCP handshake is left out."
scene:
  type: ladder
  from: "inet-bmp-monitoring, nf-bmp log on mon after Task 1 (FRRouting 10.4.1 on edge)"
  parties: [{edge: "edge (FRR, AS 65001)"}, {mon: "mon (collector)"}]
simulate:
  - caption: edge connects to mon on port 11019 and introduces itself with an Initiation message, its name and its software.
    send: [{from: edge, to: mon, label: "hello, I am edge (Initiation)", pdu: {proto: BMP Initiation, sysName: edge, sysDescr: FRRouting 10.4.1_git}, tag: [sysName]}]
  - caption: "A Peer Up for each session edge already has. The first is FRR's own Loc-RIB, peer 0.0.0.0; then up1, 10.0.1.1 in AS 65002, and up2, 10.0.2.1 in AS 65003."
    send:
      - {from: edge, to: mon, label: "own table: Loc-RIB, AS65001 (Peer Up)", pdu: {proto: BMP Peer Up, Peer address: 0.0.0.0, Peer AS: "65001", Table: Loc-RIB}, tag: [Peer address]}
      - {from: edge, to: mon, label: "session up: 10.0.1.1, AS65002 (Peer Up)", pdu: {proto: BMP Peer Up, Peer address: 10.0.1.1, Peer AS: "65002"}, tag: [Peer address, Peer AS]}
      - {from: edge, to: mon, label: "session up: 10.0.2.1, AS65003 (Peer Up)", pdu: {proto: BMP Peer Up, Peer address: 10.0.2.1, Peer AS: "65003"}, tag: [Peer address, Peer AS]}
    mark: {mon: "3 peers"}
  - caption: "edge replays the routes it accepted, post-policy, one Route Monitoring message per route. FRR puts its own AS first in the path it reports."
    send:
      - {from: edge, to: mon, label: "up1 route +198.51.100.0/24 (Route Mon.)", pdu: {proto: BMP Route Monitoring, Peer address: 10.0.1.1, View: post-policy, NLRI: 198.51.100.0/24, AS_PATH: 65001 65002}, tag: [View, NLRI]}
      - {from: edge, to: mon, label: "up2 route +203.0.113.0/24 (Route Mon.)", pdu: {proto: BMP Route Monitoring, Peer address: 10.0.2.1, View: post-policy, NLRI: 203.0.113.0/24, AS_PATH: 65001 65003}, tag: [View, NLRI]}
  - caption: An End-of-RIB marker closes each peer's replay. From here on, edge sends only changes.
    send: [{from: edge, to: mon, label: "all of up1's routes sent (End-of-RIB)", pdu: {proto: BMP Route Monitoring, Peer address: 10.0.1.1, View: post-policy, Carries: End-of-RIB}, tag: [Carries]}]
    mark: {mon: "post-policy RIB built"}
  - caption: Every 10 seconds a Statistics Report per peer. up1's says 8 routes were rejected by inbound policy so far.
    send: [{from: edge, to: mon, label: "counters: 8 rejected by policy (Stats)", pdu: {proto: BMP Statistics Report, Peer address: 10.0.1.1, Policy rejects: "8"}, tag: [Policy rejects]}]
```

### What happened

When the BMP session came up, `edge` introduced itself, reported every BGP session that was
already up, and replayed its tables, ending each peer with an **End-of-RIB** marker. From then on,
every change is pushed as it happens. The collector rebuilt `edge`'s post-policy view without
ever logging in: try `nf-bmp rib post`.

The two retry values you set matter on the day the collector goes away. RFC 7854
requires the side that connects to back off between attempts, and suggests starting at 30 seconds and
growing to 720 ([RFC 7854 §3.2](https://www.rfc-editor.org/rfc/rfc7854.html#section-3.2)). This lab retries every 1 to 5 seconds so that you
don't have to wait. While the collector is gone, changes aren't saved for it: when it returns, it
gets a fresh copy of the tables as they are now, and whatever happened in between is missing.

<details class="deeper"><summary>Going deeper: running BMP at scale</summary>

One full-table peer means every route in the Internet table (the Classless Inter-Domain Routing
(CIDR) Report publishes the current count), and every Peer Up replays all of them. A real
monitoring tier is built around that.

- **Collectors.** Open-source collectors such as OpenBMP and goBMP decode BMP and publish it to a
  message bus; both projects name Apache Kafka as an output. Several routers stream to one
  collector, and in FRR one `bmp targets` group "may cover multiple outbound active BMP sessions",
  so one router can feed several collectors.
- **Replays.** When the collector restarts, every router reconnects and replays every table: the
  number of routers, times full-table peers per router, times the size of the table. How fast that
  arrives depends on the routers' BMP implementation and the links, so a collector has to be
  able to absorb the replay, not just the steady state.
- **Back pressure.** BMP runs over TCP. If the collector reads slowly, the router has to queue
  messages in memory, and how it limits that queue is up to the implementation. FRR, for example,
  caps the Route Mirroring buffer with `bmp mirror buffer-limit`; when it fills, FRR flushes the
  affected BMP sessions' queues and sends a "Mirroring Messages Lost" message.
- **Security.** RFC 7854 §11 warns that BMP itself offers no authentication or confidentiality,
  that pre-policy routes let an observer infer your import policy, and suggests IPsec where that
  matters. Keeping the feed on a management network is the usual way to limit who can reach it.

</details>

Two details to notice. The `0.0.0.0 AS65001 (Loc-RIB)` peer is FRR describing its own Loc-RIB
(RFC 9069). And each AS path starts with `65001`, `edge`'s own AS, which up1 never sent. See
Implementation notes.

```show
title: What one BMP message carries
text: Step through edge wrapping up1's route in a Route Monitoring message for mon.
simulate:
  - caption: up1 sends 198.51.100.0/24 over BGP on eth1. It passes edge's inbound policy.
    send: [{from: up1, to: edge, label: "UPDATE 198.51.100.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002, NEXT_HOP: 10.0.1.1}, tag: [NLRI]}]
  - caption: edge copies that UPDATE into a Route Monitoring message. The per-peer header says which peer and AS it came from, and the L flag marks it post-policy.
    send: [{from: edge, to: mon, label: "Route Monitoring", color: "#2b8a3e", pdu: {proto: BMP Route Monitoring, Peer: 10.0.1.1, Peer AS: 65002, L flag: "1 (post-policy)", NLRI: 198.51.100.0/24}, tag: [Peer, L flag]}]
  - caption: After replaying a peer's table, edge sends End-of-RIB for it. mon now knows its copy of up1's routes is complete.
    send: [{from: edge, to: mon, label: "End-of-RIB", color: "#1c7ed6", pdu: {proto: BMP Route Monitoring, Peer: 10.0.1.1, NLRI: End-of-RIB}, tag: [NLRI]}]
  - caption: mon never sends a route or opens a BGP session. Everything flows one way on TCP port 11019.
    ports: {mon:eth1: {text: "listen only", tone: info}}
```

```quiz
question: "In the BMP session, who opens the TCP connection, and who speaks BGP?"
choices:
  - text: "edge opens the connection to mon, and mon never speaks BGP at all"
    correct: true
    why: "BMP is a one-way feed: the router pushes what it knows. The collector just listens."
  - text: "mon connects to edge on port 179 and peers with it"
    why: "That would make mon a BGP peer. BMP uses its own connection, here to port 11019."
  - text: "mon polls edge every 10 s"
    why: "The 10 s is edge's statistics timer. Route changes are pushed as they happen."
```

```quiz
question: "What does the L flag in a Route Monitoring per-peer header tell the collector?"
choices:
  - text: "Whether the route is post-policy (set) or pre-policy (clear)"
    correct: true
    why: "The same peer can be reported in both views, and the flag says which one this copy belongs to."
  - text: "Whether the route is the Loc-RIB best path"
    why: "Loc-RIB is reported as its own peer (0.0.0.0) under RFC 9069, not with this flag."
  - text: "Whether the peer is local or remote"
    why: "The peer address and AS are in the header; the L flag is about policy."
```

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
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
  rejected by inbound policy               10
  invalid: AS path loop                    9
  routes in Adj-RIB-In (pre-policy)        5
  routes in Loc-RIB                        1
```

The first two counters are cumulative message counts since the session started, not current
routes, so yours may differ from these.

<details class="deeper"><summary>Going deeper: soft-reconfiguration versus route refresh</summary>

There are two ways to re-run inbound policy, and only one of them helps BMP.

**Soft-reconfiguration inbound** keeps an unmodified copy of everything each peer sent. Re-running
policy reads that copy, and `received-routes` shows it. The cost is memory: for a full-table
peer, a second copy of the whole table for each such peer; how many bytes that is depends on the
implementation and the attributes the routes carry.

BMP pre-policy monitoring needs the same unmodified copy, and implementations differ in how they
get it. In FRR 10.4, the version in this lab, `bgpd` stores a peer's routes as received only when
that peer has `soft-reconfiguration inbound`, and pre-policy monitoring reads that store; a peer
without it gets withdrawals and End-of-RIB markers, no routes. So in this lab you keep the copy
with `soft-reconfiguration inbound`. FRR's development branch changed this in July 2026: its
documentation says `bgpd` now keeps the copy itself for every peer pre-policy monitoring covers.
That change isn't in the 10.4 to 10.7 stable branches, so check the documentation for the
version you run.

**Route refresh** (RFC 2918) keeps nothing; to re-run policy, the router asks the peer to send its
routes again. Enhanced Route Refresh (RFC 7313) adds markers around the resend, so stale routes can
be removed cleanly. It is cheap in memory, but on its own it keeps no copy for anyone to look at
between refreshes.

So the trade-off in Further consideration 1 is real: pre-policy visibility costs memory on every
router where you want it, whichever mechanism keeps the copy.

</details>

```show
title: Task 2, the two views side by side
text: Step through up1's five routes passing edge's filters, as mon sees them after Task 2.
tables:
  "mon: up1's routes":
    columns: [prefix, pre-policy, post-policy, why]
    rows: []
simulate:
  - caption: With soft-reconfiguration inbound, edge keeps every route as sent, and reports each one pre-policy (L flag clear).
    send: [{from: edge, to: mon, label: "Route Monitoring pre ×5", color: "#1c7ed6", pdu: {proto: BMP Route Monitoring, Peer: 10.0.1.1, L flag: "0 (pre-policy)", NLRI: "10.99.0.0/16 … ×5"}, tag: [L flag]}]
    tables: {"mon: up1's routes": {set: [["10.99.0.0/16", yes, "", ""], ["198.51.100.128/25", yes, "", ""], ["192.168.9.0/24", yes, "", ""], ["203.0.113.0/24", yes, "", ""], ["198.51.100.0/24", yes, "", ""]]}}
  - caption: Private space and a /25 are rejected by policy. mon sees them offered and missing post-policy, with evidence for the ticket.
    tables: {"mon: up1's routes": {set: [["10.99.0.0/16", yes, no, policy], ["198.51.100.128/25", yes, no, "policy: > /24"]]}}
  - caption: Two routes came back with 65001 already in the path. They are edge's own routes echoed back, dropped by the AS-path loop check.
    send: [{from: up1, to: edge, label: "203.0.113.0/24", color: "#c92a2a", drop: "AS path loop", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65002 65001 65003}, tag: [AS_PATH]}]
    tables: {"mon: up1's routes": {set: [["192.168.9.0/24", yes, no, "loop"], ["203.0.113.0/24", yes, no, "loop"]]}}
  - caption: Only 198.51.100.0/24 makes it through, and it is the one route in edge's post-policy view.
    tables: {"mon: up1's routes": {set: [["198.51.100.0/24", yes, yes, accepted]]}}
```

```show
title: The collector's two views of up1, and the counters behind them
text: What mon prints after Task 2, next to a table of up1's five routes.
simplifies: Only up1's routes; up2's and the column spacing of nf-bmp are left out.
scene:
  - {type: terminal, host: "root@mon", prompt: "#", from: "inet-bmp-monitoring, nf-bmp on mon after Task 2 (FRR 10.4 on edge)"}
  - type: table
tables:
  "up1's routes at mon":
    columns: [prefix, pre-policy, post-policy, why]
    rows: []
simulate:
  - caption: The pre-policy view lists all five routes up1 sent, as they arrived, because Task 2 keeps a copy with soft-reconfiguration inbound.
    run:
      cmd: nf-bmp rib
      out: |
        pre-policy Adj-RIB-In
          10.0.1.1 AS65002         10.99.0.0/16         [65001 65002]
          10.0.1.1 AS65002         192.168.9.0/24       [65001 65002 65001]
          10.0.1.1 AS65002         198.51.100.0/24      [65001 65002]
          10.0.1.1 AS65002         198.51.100.128/25    [65001 65002]
          10.0.1.1 AS65002         203.0.113.0/24       [65001 65002 65001 65003]
      hl: {"pre-policy Adj-RIB-In": info}
    tables: {"up1's routes at mon": {set: [["10.99.0.0/16", "yes", "", ""], ["192.168.9.0/24", "yes", "", ""], ["198.51.100.0/24", "yes", "", ""], ["198.51.100.128/25", "yes", "", ""], ["203.0.113.0/24", "yes", "", ""]]}}
  - caption: The post-policy view has one route. Everything else was offered and refused at edge.
    run:
      out: |
        post-policy Adj-RIB-In
          10.0.1.1 AS65002         198.51.100.0/24      [65001 65002]
      hl: {"198.51.100.0/24": ok}
    tables: {"up1's routes at mon": {set: [["198.51.100.0/24", "yes", "yes", accepted], ["10.99.0.0/16", "yes", "no", ""], ["192.168.9.0/24", "yes", "no", ""], ["198.51.100.128/25", "yes", "no", ""], ["203.0.113.0/24", "yes", "no", ""]]}}
    mark: {"up1's routes at mon": {"198.51.100.0/24": {post-policy: ok}}}
  - caption: "The statistics name the two reasons. Private space and the /25 were rejected by policy; the two paths with 65001 in them are edge's own routes echoed back, dropped by the AS-path loop check. The counts are messages since the session started."
    run:
      cmd: nf-bmp stats
      out: |
        10.0.1.1 AS65002
          rejected by inbound policy               10
          invalid: AS path loop                    9
          routes in Adj-RIB-In (pre-policy)        5
          routes in Loc-RIB                        1
      hl: {"rejected by inbound policy": warn, "invalid: AS path loop": warn}
    tables: {"up1's routes at mon": {set: [["10.99.0.0/16", "yes", "no", policy], ["198.51.100.128/25", "yes", "no", policy], ["192.168.9.0/24", "yes", "no", AS path loop], ["203.0.113.0/24", "yes", "no", AS path loop]]}}
```

```quiz
question: "You enable pre-policy monitoring but not soft-reconfiguration inbound. What does mon receive for the pre-policy view?"
choices:
  - text: "Only End-of-RIB markers: an empty view, because edge kept no pre-policy copy to report"
    correct: true
    why: "BMP can only report a table the router keeps. No stored copy, nothing to stream."
  - text: "Every route up1 sends, as usual"
    why: "That needs the stored copy that soft-reconfiguration inbound provides."
  - text: "The post-policy routes, labeled pre-policy"
    why: "BMP doesn't relabel views; the pre-policy view is simply empty."
```

```quiz
question: "203.0.113.0/24 from up1 shows in the pre-policy view with 65001 in its path, but not post-policy. Why?"
choices:
  - text: "It's edge's own route echoed back; BGP's AS-path loop check rejects any route containing edge's own AS"
    correct: true
    why: "The statistics count it under AS path loop, separately from routes rejected by policy."
  - text: "edge's prefix filter rejects it for being longer than /24"
    why: "It's a /24. The /25 is the one rejected for length."
  - text: "up1 withdrew it"
    why: "A withdrawn route wouldn't appear in the pre-policy view either."
```

## Part 4 — What happened at 3 a.m.?

### The idea

Show commands describe *now*. When a session flapped overnight, you want to know when, which peer,
and who closed it. BMP's **Peer Down** message carries a reason code, and the collector keeps it.

**Predict:** when `up1` shuts down its BGP session to `edge`, what Peer Down reason will `mon` log, and what happens to `up1`'s routes in `mon`'s views?

The timing is what makes this useful. The router reports the session when it ends, not when
someone gets round to asking. If the peer sent a closing message, Peer Down carries that message
as received, so the reason comes in the peer's own words
([RFC 7854 §4.9](https://www.rfc-editor.org/rfc/rfc7854.html#section-4.9)).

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
text: Step through the flap you just caused. The BGP session drops and recovers; edge reports both to mon, with a reason, and replays up1's routes.
simulate:
  - caption: The shutdown on up1 sends edge a Cease NOTIFICATION on eth1 and closes the BGP session.
    send:
      - {from: up1, to: edge, label: "NOTIFICATION Cease (shutdown)", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 2 (shutdown), Message: maintenance}, tag: [Error code, Message]}
    ports: {edge:eth1: {text: down, tone: bad}}
  - caption: edge tells mon at once with a Peer Down for 10.0.1.1. The reason code says the remote peer sent a NOTIFICATION, so the log shows up1 closed the session, not edge.
    send:
      - {from: edge, to: mon, label: "Peer Down: remote sent NOTIFICATION", color: "#c92a2a", pdu: {proto: BMP Peer Down, Peer address: 10.0.1.1, Peer AS: 65002, Reason: remote NOTIFICATION}, tag: [Peer address, Reason]}
  - caption: "no shutdown on up1 lets the session come back: the two routers exchange OPEN messages again."
    send:
      - {from: up1, to: edge, label: "OPEN", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65002, BGP ID: 10.255.0.2}, tag: [My AS]}
      - {from: edge, to: up1, label: "OPEN", at: 0.6, color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65001, BGP ID: 10.255.0.1}, tag: [My AS]}
    ports: {edge:eth1: {text: Established, tone: ok}}
  - caption: edge reports Peer Up for 10.0.1.1 and replays up1's routes in Route Monitoring messages, so mon rebuilds its view of that peer.
    send:
      - {from: edge, to: mon, label: "Peer Up 10.0.1.1", color: "#2b8a3e", pdu: {proto: BMP Peer Up, Peer address: 10.0.1.1, Peer AS: 65002}, tag: [Peer address]}
      - {from: edge, to: mon, label: "Route Monitoring (replay)", at: 0.6, color: "#2b8a3e", pdu: {proto: BMP Route Monitoring, Peer address: 10.0.1.1, Carries: BGP UPDATE}, tag: [Peer address]}
```

### What happened

The collector recorded the flap with timestamps and a reason, *remote peer sent a NOTIFICATION*,
so the next morning you know `up1` closed the session, not you. It also dropped `up1`'s routes from
its views and rebuilt them after Peer Up, so its picture of `edge` stayed correct throughout. A
real collector (OpenBMP, pmacct, GoBMP) stores all of this in a database, so you can ask what any
peer was sending at any moment last week.

```show
title: The 3 a.m. flap, step by step
text: "up1's maintenance shutdown and what mon logged, with the times nf-bmp printed."
simplifies: "The BGP messages between up1 and edge are named from the commands and RFC 4486 (Cease, subcode 2); mon's two lines are the nf-bmp log above. The route replay after Peer Up is left out."
scene:
  type: ladder
  from: "inet-bmp-monitoring, nf-bmp log on mon after up1's shutdown and no shutdown (FRR 10.4)"
  parties: [{up1: "up1 (AS 65002)"}, {edge: "edge (AS 65001)"}, {mon: "mon (collector)"}]
simulate:
  - caption: "up1 closes its session with a goodbye: a Cease NOTIFICATION, subcode 2 (administrative shutdown), carrying the text 'maintenance'."
    send: [{from: up1, to: edge, label: "goodbye: maintenance (NOTIFICATION)", pdu: {proto: BGP NOTIFICATION, Error: 6 Cease, Subcode: 2 Admin Shutdown, Message: maintenance}, tag: [Subcode, Message]}]
    mark: {edge: {text: "session to up1 down", tone: bad}}
  - caption: "edge tells mon at once. The Peer Down's reason says the remote peer sent the NOTIFICATION, so the log shows up1 ended it, not edge. mon drops up1's routes from its views."
    send: [{from: edge, to: mon, label: "up1 gone, it closed (Peer Down)", time: "00:10:52", pdu: {proto: BMP Peer Down, Peer: 10.0.1.1, Peer AS: "65002", Reason: remote sent NOTIFICATION}, tag: [Reason]}]
    mark: {mon: {text: "Peer Down 10.0.1.1", tone: bad}}
  - caption: "no shutdown on up1: the two routers exchange OPEN messages and the session forms again."
    send:
      - {from: up1, to: edge, label: "let's talk again (OPEN, AS 65002)"}
      - {from: edge, to: up1, label: "OPEN, AS 65001", at: 0.6}
    mark: {edge: {text: "session to up1 up", tone: ok}}
  - caption: "Six seconds after the Peer Down, edge reports Peer Up for 10.0.1.1 and replays up1's routes, so mon rebuilds its view of that peer."
    send: [{from: edge, to: mon, label: "up1 is back (Peer Up)", time: "00:10:58", pdu: {proto: BMP Peer Up, Peer: 10.0.1.1, Peer AS: "65002"}, tag: [Peer]}]
    mark: {mon: {text: "Peer Up 10.0.1.1", tone: ok}}
```

```quiz
question: "The next morning, how do you know up1 closed the session and not edge?"
choices:
  - text: "mon logged Peer Down with the reason 'remote peer sent a NOTIFICATION'"
    correct: true
    why: "Peer Down carries a reason code, so the collector records who ended the session and when."
  - text: "`show bgp summary` on edge shows the reason for every past flap"
    why: "It shows the last reset at best; BMP's log keeps the whole history."
  - text: "You can't tell after the session is back up"
    why: "That's exactly the gap BMP closes: the event was streamed and stored when it happened."
```

## Implementation notes

- **FRR prepends its own AS in BMP route monitoring.** Every AS path FRR 10.4 reported started with
  `65001`. tshark decodes the same thing, so it isn't the collector. Remember this when comparing FRR's
  BMP feed with other routers'. RFC 7854 says two things about it:
  - The pre-policy view is the peer's unprocessed routes (§2), so you wouldn't expect your own AS there.
  - The `UPDATE` inside a Route Monitoring message isn't a replica of the one received, and may be
    formatted differently ([RFC 7854 §5](https://www.rfc-editor.org/rfc/rfc7854.html#section-5)).
- **Pre-policy needs a stored copy.** FRR only sends pre-policy routes for peers with
  `soft-reconfiguration inbound`; without it you get End-of-RIB markers only.
- **No standard port.** RFC 7854 doesn't name a port, and the Internet Assigned Numbers Authority (IANA) registry has no BMP entry, so you pick
  one in configuration. This lab uses 11019, and the Capture panel's **BMP** preset decodes it.
- FRR's statistics include a vendor-specific counter (type 65531), shown as such by the collector.

## Summary

- Show commands give a snapshot of one router. Whatever changes and changes back between two polls is lost.
- With BMP the router pushes its BGP state to a collector over one TCP connection. The collector never sends routes back, so it can't disturb routing.
- A new BMP session starts with an Initiation, a Peer Up for every session already established, and a replay of the routes that ends with End-of-RIB. After that come live changes.
- You connected edge to mon, and mon rebuilt edge's post-policy routes without anyone logging in.
- The pre-policy view shows what a neighbor offered, and the post-policy view shows what your filters kept. FRR 10.4 can report the first only if soft-reconfiguration inbound keeps a copy.
- Comparing the two views settled up1's ticket: 10.99.0.0/16 was offered, and edge's policy rejected it.
- Peer Down carries a reason code that says which end closed the session. After the flap you caused, mon's log showed that up1 had closed it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| BGP Monitoring Protocol (BMP) | A one-way stream of a router's BGP routes, session events and statistics to a collector | Why polling fails and how BMP flips the model |
| Pre-policy Adj-RIB-In | Routes exactly as a neighbor sent them, before inbound policy | Why polling fails and how BMP flips the model |
| Post-policy Adj-RIB-In | The routes from a neighbor that survived inbound policy | Why polling fails and how BMP flips the model |
| State compression | Sending only the final state of a route that changed several times | Why polling fails and how BMP flips the model |
| Per-Peer Header | The part of a BMP message that says which BGP neighbor it is about | BMP packet structure: Common Header and Per-Peer Header |
| L flag | The bit that marks a route as pre-policy (0) or post-policy (1) | BMP packet structure: Common Header and Per-Peer Header |
| Peer Up | The message for an established BGP session, with both sides' opening messages inside | BMP session lifecycle, message types and statistics |
| Route Monitoring | The message that wraps a BGP UPDATE for the collector | BMP session lifecycle, message types and statistics |
| End-of-RIB | An empty UPDATE that marks the end of a peer's first replay | BMP session lifecycle, message types and statistics |
| Statistics Report | Periodic counters for each peer, such as prefixes rejected by policy | BMP session lifecycle, message types and statistics |
| Peer Down | The message for a dropped BGP session, with a reason code | BMP session lifecycle, message types and statistics |
| Soft-reconfiguration inbound | The setting that makes a router keep an unmodified copy of a neighbor's routes | Part 3 — Before and after policy |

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

- [RFC 7854 §4](https://www.rfc-editor.org/rfc/rfc7854.html#section-4): BMP message types, the per-peer header and the L flag (Concepts, Parts 2–3); §4.5 Termination reasons, §4.8 Statistics Report types 0–13, §4.9 Peer Down reasons, §11 security considerations (Concepts, Parts 3–4, Going deeper folds)
- [RFC 7854 Abstract, §1–§3, §5, §6](https://www.rfc-editor.org/rfc/rfc7854.html): screen scraping before BMP, design goals, one-way operation, retry backoff, state compression, and the caution on Route Mirroring (Concepts, Parts 2 and 4, Implementation notes)
- J. Scudder, [BGP Monitoring Protocol, draft-scudder-bmp-00](https://www.ietf.org/archive/id/draft-scudder-bmp-00.txt) (Internet-Draft, August 2005): the original motivation (Introduction)
- [RFC 4271 §3.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.2): the Adj-RIBs-In, Loc-RIB and Adj-RIBs-Out (Concepts)
- [RFC 4271 §3, §3.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-3): a BGP speaker advertises only the routes it uses; the tables are conceptual (Concepts, Part 1)
- [RFC 8671 §1](https://www.rfc-editor.org/rfc/rfc8671.html#section-1) and [RFC 9069 §1](https://www.rfc-editor.org/rfc/rfc9069.html#section-1): what pre- and post-policy views are for, and why Adj-RIB-Out and Loc-RIB monitoring were added (Concepts)
- [RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724.html#section-2): the End-of-RIB marker (Concepts)
- [RFC 9069](https://www.rfc-editor.org/rfc/rfc9069.html): Loc-RIB monitoring (Part 2)
- [RFC 8671](https://www.rfc-editor.org/rfc/rfc8671.html): Adj-RIB-Out monitoring (Further consideration)
- [FRR BMP documentation (latest)](https://docs.frrouting.org/en/latest/bmp.html): `bmp targets`, `bmp connect`, `bmp monitor`, `bmp stats` (Tasks 1–2); `bmp mirror buffer-limit`, and pre-policy Adj-RIB-In kept without soft-reconfiguration in the development branch (Going deeper folds)
- Cloudflare, [Understanding how Facebook disappeared from the Internet](https://blog.cloudflare.com/october-2021-facebook-outage/) (2021): route changes seen as they happened (Part 1)
- FRR 10.4.1 source: [bgp_route.c, `bgp_update()`](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_route.c) stores the Adj-RIB-In only with `PEER_FLAG_SOFT_RECONFIG`; [bgp_bmp.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_bmp.c) reads pre-policy routes from it and sends a withdrawal when there is none, and encodes monitored routes with `bgp_packet_attribute()`, which adds the local AS for an eBGP peer ([bgp_attr.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_attr.c)) (Going deeper: soft-reconfiguration; Implementation notes)
- [FRR 10.4.1 BMP documentation](https://github.com/FRRouting/frr/blob/frr-10.4.1/doc/user/bmp.rst): statistics types implemented (including 65531), route mirroring without `OPEN` (Going deeper folds)
- [FRR commit: BMP pre-policy monitoring no longer requires soft-reconfiguration](https://github.com/FRRouting/frr/commits/master/doc/user/bmp.rst) (July 2026, development branch) (Going deeper: soft-reconfiguration)
- [OpenBMP](https://github.com/SNAS/openbmp) and [goBMP](https://github.com/sbezverk/gobmp): open-source BMP collectors with Kafka output (Going deeper: running BMP at scale)
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918.html) and [RFC 7313](https://www.rfc-editor.org/rfc/rfc7313.html): Route Refresh and Enhanced Route Refresh (Going deeper: soft-reconfiguration versus route refresh)
