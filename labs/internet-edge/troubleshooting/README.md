# Internet edge troubleshooting

## Introduction

**What it is.** Troubleshooting at the Internet edge means working from a customer's complaint back
to its cause, on a router whose sessions and filters run other people's traffic. The complaint
rarely names the layer: "unreachable" or "slow" can come from a session, a route or a path.

**The problem it solves.** Every protection at the edge is also a way to drop traffic. A
careful design still breaks when something changes around it, and the person on call has to find
out which part is involved without switching the protections off. Part 1 gives a method for working
a ticket before the first one arrives.

**Where it came from.** `inet-primer` told why the edge needs its checks at all. This lab adds no new
history or features: it uses only what the earlier labs configured.

**Where this lab fits.** This is the first troubleshooting lab of the Internet edge module, after
`inet-rpki-rov`, `inet-route-leaks`, `inet-session-hardening` and `inet-bmp-monitoring`. The second
half of the module, from `inet-reading-multihoming-and-peering` on, has its own troubleshooting lab,
`inet-troubleshooting-2`.

## Before you start

Finish these three labs first:

- `inet-rpki-rov`: what a Resource Public Key Infrastructure (RPKI) cache is, and how a router validates a route's origin.
<!-- only: srl -->
- `inet-route-leaks`: Border Gateway Protocol (BGP) roles, prefix limits, and what a route leak looks like.
- `inet-session-hardening`: how an edge router protects its own BGP sessions.
<!-- /only -->
<!-- only: frr -->
- `inet-route-leaks-frr`: Border Gateway Protocol (BGP) roles, prefix limits, and what a route leak looks like.
- `inet-session-hardening-frr`: how an edge router protects its own BGP sessions.
<!-- /only -->

You should also be able to read a BGP summary and one prefix's list of paths. This lab uses no new
features. It uses only ones you've already configured, now misbehaving.

## Scenario

You're on call for `edge`, the border router of a small Internet Service Provider (ISP),
Autonomous System (AS) 65001. It has two customers and one peer. Three tickets landed overnight,
and nobody wrote down what changed.

Work them in order. As in a real Network Operations Center (NOC), closing one ticket can uncover
the next.

1. **Ticket 1, Customer A (AS 65010):** "Since last night's maintenance our site `203.0.113.0/24`
   is unreachable from your network. Our router looks fine to us."
2. **Ticket 2, Customer C (AS 65020):** "We added ten new offices yesterday. Since then our Border Gateway Protocol
   (BGP) session with you is down."
3. **Ticket 3, your own users:** "The Content Delivery Network (CDN) at `198.51.100.10` is slow, and
   traceroute takes a strange detour." *You may not be able to reproduce this one until ticket 2 is closed.*

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | you (FRR) | 65001 | lo `10.255.0.1`; eth1 `10.0.1.0/31` → cust-a; eth2 `10.0.2.0/31` → cust-c; eth3 `10.0.3.0/31` → cdn; eth4 `192.168.1.1/24` → client; eth5 `192.168.9.1/24` → cache |
<!-- only: srl -->
| `cust-a` | Customer A (SR Linux) | 65010 | system0 `10.255.0.10`; e1-1 `10.0.1.1/31`; e1-2 `203.0.113.1/24` → office-a |
<!-- /only -->
<!-- only: frr -->
| `cust-a` | Customer A (FRR) | 65010 | lo `10.255.0.10`; eth1 `10.0.1.1/31`; eth2 `203.0.113.1/24` → office-a |
<!-- /only -->
| `cust-c` | Customer C, multihomed (FRR) | 65020 | lo `10.255.0.20`; eth1 `10.0.2.1/31`; eth2 `10.0.4.1/31` → isp2; eth3 `198.18.0.1/24` → office-c |
| `isp2` | Customer C's other provider (FRR) | 65002 | eth1 `10.0.4.0/31`; eth2 `10.0.5.0/31` → cdn |
| `cdn` | content network, peers with you and isp2 (FRR) | 65003 | eth1 `10.0.3.1/31`; eth2 `10.0.5.1/31`; eth3 `198.51.100.1/24` → web |
| `cache` | your Resource Public Key Infrastructure (RPKI) cache (stayrtr) | | `192.168.9.10`, RPKI-to-Router (RTR) on port 323 |
| `client` | your users | | `192.168.1.10` |
| `office-a`, `office-c`, `web` | servers that answer Hypertext Transfer Protocol (HTTP) | | `203.0.113.10`, `198.18.0.10`, `198.51.100.10` |

Your standard edge design, from the earlier labs in this module:

| Protection | Where you met it |
|---|---|
| Drop RPKI-invalid routes from everyone | `inet-rpki-rov` |
<!-- only: srl -->
| BGP roles on every eBGP session, plus a prefix limit on customers | `inet-route-leaks` |
| Generalized Time to Live (TTL) Security Mechanism (GTSM) on directly connected customers | `inet-session-hardening` |
| Customers get local preference 200 and community `65001:100`; peers get 100 | `bgp-policy-communities-communities-localpref` |
<!-- /only -->
<!-- only: frr -->
| BGP roles on every eBGP session, plus a prefix limit on customers | `inet-route-leaks-frr` |
| Generalized Time to Live (TTL) Security Mechanism (GTSM) on directly connected customers | `inet-session-hardening-frr` |
| Customers get local preference 200 and community `65001:100`; peers get 100 | `bgp-policy-communities-communities-localpref-frr` |
<!-- /only -->

You can change any device: in a real NOC you'd ask the customer to make their side of a change, and
here you play both parts. What you may **not** do is make a ticket go away by removing a protection.

## Concepts for this lab

Every ticket at an edge router lands in one of three layers:

1. **The session.** Is the BGP session up?
2. **Route acceptance.** Did the route arrive, and did your inbound policy keep it?
3. **Best path and forwarding.** Of the routes you kept, which one wins, and where do the packets
   really go?

Work them from the bottom up. A router can't judge a prefix while the session is down. And
best-path selection can't pick a route that inbound policy already threw away. For the full story
<!-- only: srl -->
of each protection, see `inet-reading-rpki-and-leaks`, `inet-rpki-rov`, `inet-route-leaks`, and
`inet-session-hardening`.
<!-- /only -->
<!-- only: frr -->
of each protection, see `inet-reading-rpki-and-leaks`, `inet-rpki-rov`, `inet-route-leaks-frr`, and
`inet-session-hardening-frr`.
<!-- /only -->

<!-- only: srl -->
The order isn't a matter of taste. In this lesson's own reasoning, each layer takes the layer below
it as its input, so a fault low down produces symptoms in every layer above it. Work from the top
instead, and you can spend an hour explaining a symptom whose cause you haven't looked at yet.
<!-- /only -->
<!-- only: frr -->
The order isn't a matter of taste. Each layer takes the layer below it as its input, so a fault low
down produces symptoms in every layer above it. Work from the top instead, and you can spend an hour
explaining a symptom whose cause you haven't looked at yet.
<!-- /only -->

```mermaid
flowchart TD
  A["Layer 1: Is BGP Established?"] -->|No| B["Read the state and Last reset"]
  A -->|Yes| C["Layer 2: In received-routes & routes?"]
  C -->|In received only| D["Walk through each inbound check"]
  C -->|In both| E["Layer 3: Does best path match policy?"]
  E -->|No| F["Compare the paths, then trace the packets"]
```

### Layer 1: the session and its protections

BGP doesn't deliver its own messages. It hands them to an ordinary Transmission Control Protocol (TCP) connection, then runs a short
conversation on top of it: who are you, do we agree, are you still there? A session can
<!-- only: srl -->
fail in either part, and the two failures need different fixes. The states record how far the
conversation has got, which makes them your best first clue.
<!-- /only -->
<!-- only: frr -->
fail in either part, and the two failures need different fixes. The states exist so that each router
knows how far the conversation has got, and that makes them your best first clue.
<!-- /only -->

A BGP session moves through six states, set out in Request for Comments
(RFC) 4271 §8: `Idle`, `Connect`, `Active`, `OpenSent`, `OpenConfirm`, and `Established`. The state
a broken session is stuck in tells you a lot:

<!-- only: srl -->
- **`Connect` or `Active`:** the router is trying to open a Transmission Control Protocol (TCP)
<!-- /only -->
<!-- only: frr -->
- **`Connect` or `Active`:** the router is trying to open a TCP
<!-- /only -->
  connection to port 179, and it isn't completing. Packets aren't getting through, or something
  throws them away before BGP can send its `OPEN`.
<!-- only: srl -->
- **`OpenSent` or `OpenConfirm`:** TCP worked, so the transport is fine. The two peers then
  disagreed about something in their `OPEN` messages, or one of them stopped answering.
<!-- /only -->
<!-- only: frr -->
- **`OpenSent` or `OpenConfirm`:** TCP worked. Usually the two peers then disagreed about
  something in their `OPEN` messages. But if one end never receives anything from the other (its
  `MsgRcvd` stays at `0`), and the two ends report different states, look below BGP instead:
  packets are being dropped after the handshake.
<!-- /only -->
- **`Idle`:** the router isn't even trying TCP. Either someone shut the session down, or the router
  stopped it on purpose.

A session that reaches the last state still has to prove it is alive. BGP doesn't rely on TCP for
that. Each side sends small keepalive messages, about three in every hold time, and gives up on a
neighbor that stays silent for the whole hold time
<!-- only: srl -->
([RFC 4271 §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4),
[§6.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.5)). That is why "up a second ago" and "up" aren't the same thing.
<!-- /only -->
<!-- only: frr -->
([RFC 4271 §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4)). That is why "up a second ago" and "up" aren't the same thing.
<!-- /only -->

When a router does close a session on purpose, it can say why. The Cease message's reason codes were
added in 2006 to help operators match up events and diagnose peering problems
([RFC 4486 §1](https://www.rfc-editor.org/rfc/rfc4486.html#section-1)). They only help if you read them, on both ends.

Two of your edge protections act on the session itself:

- **GTSM (RFC 5082).** Every router a packet crosses lowers its TTL by one. Directly connected
  peers send their BGP packets with TTL `255`. Each side also tells its kernel to discard any arriving BGP packet with a lower TTL. A packet from a
<!-- only: srl -->
  directly connected peer arrives with TTL `255`. An attacker further away can't manage that, so the
<!-- /only -->
<!-- only: frr -->
  directly connected peer arrives with TTL `255`. An attacker further away normally can't manage that (RFC 5082 §5.1), so the
<!-- /only -->
  attacker's packets are dropped before BGP ever sees them. Those drops are silent: they come with
  no BGP message and no reason.
<!-- only: srl -->
- **Maximum-prefix limits (RFC 4486 §3).** You set a cap on how many prefixes a neighbor may send.
  If it sends more, the router protects its memory and forwarding table. It sends a `NOTIFICATION`
<!-- /only -->
<!-- only: frr -->
- **Maximum-prefix limits (RFC 4486 §3, §4).** You set a cap on how many prefixes a neighbor may send.
  If it sends more, the router ends the session. It sends a `NOTIFICATION`
<!-- /only -->
  (Cease, subcode `1`: Maximum Number of Prefixes Reached) and leaves the session in `Idle`. The
  `Last reset` line in `show bgp neighbors <ip>` shows whether your router closed the session itself,
  and why.

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: how the BGP state machine moves between states</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: state-machine timers and NOTIFICATION codes</summary>
<!-- /only -->

<!-- only: srl -->
RFC 4271 §8 drives the six states with events. The common path and the ways back:
<!-- /only -->
<!-- only: frr -->
The states come with timers (RFC 4271 §10), and FRR's defaults (the `traditional` profile) are:
<!-- /only -->

<!-- only: srl -->
| From | Event | To |
<!-- /only -->
<!-- only: frr -->
| Timer | Default | What it does |
<!-- /only -->
|---|---|---|
<!-- only: srl -->
| `Idle` | start (configured, not shut down, no hold-down running) | `Connect` |
| `Connect` | TCP connection completes | `OpenSent` (sends `OPEN`) |
| `Connect` | TCP attempt fails | `Active` (waits, retries on the ConnectRetry timer) |
| `Active` | a TCP connection completes, ours or the neighbor's | `OpenSent` |
| `OpenSent` | acceptable `OPEN` received | `OpenConfirm` (sends `KEEPALIVE`) |
| `OpenConfirm` | `KEEPALIVE` received | `Established` |
| most states | `NOTIFICATION` sent or received, hold timer expires, TCP closes | `Idle` (from `OpenSent`, a closed TCP connection goes back to `Active`) |
<!-- /only -->
<!-- only: frr -->
| ConnectRetry | 30 s (RFC 4271 suggests 120 s) | how long a router waits before trying TCP again after a failed attempt |
| Hold time | 180 s | how long a session may go without any message before it's declared dead; the two peers use the lower of their two values |
| Keepalive | 60 s | one-third of the hold time; a KEEPALIVE is a bare 19-byte header |
<!-- /only -->

<!-- only: srl -->
Two things follow for reading `show` output. First, `Active` and `Connect` alternate while TCP keeps
failing. So the exact word matters less than "not past TCP". Second, almost every error path ends
in `Idle`. A session that stays in `Idle` is one the router isn't trying to bring up yet, and
`show bgp neighbors` with its `Last reset` line says why.
<!-- /only -->
<!-- only: frr -->
So a session that fails to connect can take up to half a minute to retry on its own, and a peer that
silently disappears is noticed only after the hold time, unless Bidirectional Forwarding Detection
(BFD) is watching the link. `Active` and `Connect` alternate while TCP keeps failing; neither means
"working".

When a router closes a session on purpose, it says why in a `NOTIFICATION` message (RFC 4271
§4.5), an error code and a subcode. `Last reset` in `show bgp neighbors` prints them in words.

| Code | Name | Common subcodes |
|---|---|---|
| 1 | Message Header Error | 1 connection not synchronized, 2 bad message length, 3 bad message type |
| 2 | `OPEN` Message Error | 2 bad peer AS, 3 bad BGP identifier, 6 unacceptable hold time, 7 unsupported capability, 11 role mismatch (RFC 9234) |
| 3 | UPDATE Message Error | malformed attributes; RFC 7606 now treats most of these as "withdraw the route" instead of closing the session |
| 4 | Hold Timer Expired | no message within the hold time |
| 5 | Finite State Machine Error | a message arrived in a state that doesn't expect it |
| 6 | Cease | 1 maximum prefixes reached, 2 administrative shutdown, 3 peer de-configured, 4 administrative reset, 5 connection rejected, 6 other configuration change, 7 connection collision resolution, 9 hard reset (RFC 8538) |

A session closed by TCP itself (a reset, a timeout, a dropped handshake) sends no `NOTIFICATION`
at all, so `Last reset` then shows a TCP-level reason or nothing new. The absence of a code is
itself a clue that the failure is below BGP.
<!-- /only -->

</details>

### Layer 2: which routes your router keeps

Once a session is `Established`, the neighbor sends its routes in `UPDATE` messages. Your router
handles each route in two steps:

1. It stores the route exactly as it arrived. This copy is the **pre-policy Adj-RIB-In** (a
   Routing Information Base, RIB, is a table of routes). You see it with `received-routes`, but only
   when `soft-reconfiguration inbound` is set on that session.
<!-- only: srl -->
2. It runs the route through your inbound policy. What survives is the **post-policy Adj-RIB-In**
   (a name from the BGP Monitoring Protocol, [RFC 7854 §2](https://www.rfc-editor.org/rfc/rfc7854.html#section-2)),
<!-- /only -->
<!-- only: frr -->
2. It runs the route through your inbound policy. What survives is the **post-policy Adj-RIB-In**,
<!-- /only -->
   which you see with `routes`.

Compare the two. A prefix missing from both was never sent. A prefix in the first but not the
second was thrown away by your own router.

The first copy is optional. BGP's specification treats these tables as a model, and doesn't require a
router to store each one separately ([RFC 4271 §3.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.2)). Your edge pays the
memory for it on purpose on its customer sessions. Without that copy, a route your filters rejected looks the same as one that never arrived.

Two of your edge protections act here:

- **RPKI Route Origin Validation (ROV, RFC 6811).** RPKI data says which AS may originate which
  prefix. Your router fetches it from the cache as Validated ROA Payloads (VRPs), over the RTR
  protocol (RFC 8210). Each route then gets one of three results:
  - **Valid:** a VRP covers the prefix, and both the origin AS and the `maxLength` match.
  - **Invalid:** a VRP covers the prefix, but the origin AS differs, or the prefix is longer than
    `maxLength`.
  - **NotFound:** no VRP covers the prefix.

  Your inbound route-maps drop `Invalid` routes. A dropped route shows in `received-routes` but not
  in `routes`.
- **BGP roles and Only to Customer (OTC, RFC 9234).** Each side declares its relationship to the
  other: `provider`, `customer` or `peer`. The role travels in the `OPEN` message, so both sides can
  check that their roles pair up. Routes sent to a customer or a peer get stamped with the OTC
  attribute (path attribute type `35`), and the stamp stays on as the route travels. A router whose
  role on a session is `provider` drops any route from that customer that already carries an OTC
<!-- only: srl -->
  stamp. That stops route leaks (RFC 7908) without any per-prefix lists.
<!-- /only -->
<!-- only: frr -->
  stamp. That helps prevent and detect route leaks (RFC 7908) without any per-prefix lists (RFC 9234 §5).
<!-- /only -->

### Layer 3: best path and forwarding

Several routes for the same prefix can survive layer 2. BGP picks one best path. That path goes
into the Loc-RIB and the Forwarding Information Base (FIB), the table the router forwards with. The
<!-- only: srl -->
first steps of the tie-break order are fixed (RFC 4271 §9.1.1 and §9.1.2.2). FRR also checks its own
weight first, and prefers locally originated routes before AS_PATH length:
<!-- /only -->
<!-- only: frr -->
first four steps of the tie-break order are (RFC 4271 §9.1; FRR also checks a local weight before them):
<!-- /only -->

1. highest **local preference**,
2. then shortest **AS_PATH**,
3. then lowest Origin code,
4. then lowest Multi-Exit Discriminator (MED), compared only between paths from the same neighboring AS.

Your design sets local preference on the way in: `200` for customers and `100` for peers. Don't
stop at the BGP table, though. Check the real path from the user's host with `curl` and
`traceroute`.

### Where each sign points

A symptom rarely has only one possible cause. This table collects common ones from all three
layers, not just this lab's. Use it to choose what to read next, not as a list of answers.

| Layer | What you see | It can mean (any of these) | Where to read it |
|---|---|---|---|
| 1 | The session reaches `OpenSent`, then closes | The `OPEN`s disagree: wrong AS number (Bad Peer AS, RFC 4271 §6.2), a hold time of 1 or 2 seconds, an unsupported capability, or roles that don't pair (Role Mismatch, RFC 9234 §4.2). Different hold times are fine: both sides use the lower one | `Last reset` on both ends |
| 2 | The prefix is in `received-routes` but not in `routes` | An inbound route-map or prefix-list denies it; RPKI says `Invalid`; it carries OTC and arrived from a customer; your own AS is already in its AS_PATH (a loop, RFC 4271 §9.1.2) | `show rpki prefix <prefix>`, your route-maps, the route's attributes |
| 1 | `Active` or `Connect`, and nothing in `Last reset` | TCP to port 179 isn't completing: no Internet Protocol (IP) route to the neighbor, an access list, the two ends using different addresses for the session, a TCP Message Digest 5 (MD5) password on one side only (RFC 2385), or a TTL check dropping packets | `BGP state`, and the same command on the other end |
| 3 | The route is there but never chosen, or a different path wins | The next hop isn't reachable (RFC 4271 §9.1.2), or another path wins at an earlier step of the tie-break | `show bgp ipv4 unicast <prefix>`: every path and why one is best |
| 2 | The prefix isn't in `received-routes` either | The neighbor never sent it: its own outbound policy, or it doesn't have the route | the neighbor's own table |
| 1 | `Idle`, and `Last reset` names a Cease | One end stopped it on purpose: an administrative shutdown (subcode `2`), or a limit tripped, such as maximum prefixes (subcode `1`) (RFC 4486). `Last reset` says whether the Cease was sent or received | `Last reset`, `Maximum prefixes allowed` |

### Reading the diagnostic commands

Part 1's toolbox lists the commands. Three readings matter most:

- In `show bgp ipv4 unicast summary`, read the `State/PfxRcd` column. A number (`0`, `1`, …) means
  the session is `Established`, and it counts the prefixes you accepted. A word (`Idle`, `Active`,
  `Connect`) means the session is down.
- In `show bgp neighbors <ip>`, read `BGP state`, `Last reset`, `Local Role` / `Remote Role`,
  and `Maximum prefixes allowed`.
- Compare `received-routes` (before policy) with `routes` (after policy). Anything in the first but
  missing from the second was rejected by your router's own inbound checks.

## Part 1 — How to work a ticket

### The idea

A ticket is a symptom told by someone who can't see your router. Your job is to turn it into a
cause you can point at. The fastest way is to ask the router, not to guess: BGP almost always
records *why* it did something.

A doctor works the same way. They don't start by prescribing. They take a temperature, ask where
it hurts, and rule things out in order. The analogy stops at one point: a router will tell you the
diagnosis if you ask the right command.

### A loop that works

1. **Reproduce it** from the customer's point of view: `curl` or `traceroute` from `client`.
2. **Find the layer.** Is the session down, is the route missing, or is the route there but losing?
3. **Ask edge why.** Each layer has a command that records a reason (table below).
4. **Change one thing**, then go back to step 1. If the symptom changes but doesn't go away, you
   have found *a* problem, not necessarily *the* problem.

```mermaid
flowchart TD
  A["1. Reproduce from client"] --> B["2. Find the layer (session / route / best path)"]
  B --> C["3. Ask edge why"]
  C --> D["4. Change one thing"]
  D --> A
```

To know a bad answer, know a good one. Your session with the peer `cdn` is not part of any ticket:
this is what its three layers look like.

<!-- only: srl -->
```show
title: What normal looks like, layer by layer, on the cdn session
text: "Simulated. edge and cdn bring their session up, then cdn announces its servers' prefix. Read each layer's evidence in the table."
tables:
  "edge: evidence for neighbor 10.0.3.1":
    columns: [layer, where to read it, healthy]
    rows: []
simulate:
  - caption: "Layer 1 starts with Transmission Control Protocol (TCP) to port 179. Either side may open it; here edge does, and cdn answers."
    send:
      - {path: [edge, cdn], label: "TCP SYN :179", color: "#1c7ed6", pdu: {proto: TCP SYN, Source address: 10.0.3.0, Destination: 10.0.3.1, Destination port: 179}}
      - {path: [cdn, edge], label: SYN-ACK, color: "#1c7ed6", at: 1.2}
    ports: {edge:eth3: {text: Connect, tone: info}}
  - caption: "Each side sends an OPEN with its AS number, hold time and BGP identifier. Both accept what they receive, so both move to OpenConfirm."
    send:
      - {path: [edge, cdn], label: OPEN AS65001, color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65001, Hold time: 180 s, BGP identifier: 10.255.0.1}}
      - {path: [cdn, edge], label: OPEN AS65003, color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65003, Hold time: 180 s, BGP identifier: 10.255.0.3}}
    ports: {edge:eth3: {text: OpenConfirm, tone: info}}
  - caption: "A KEEPALIVE each way confirms the OPENs, and the session is Established. From now on a KEEPALIVE every 60 seconds keeps it so."
    send:
      - {path: [edge, cdn], label: KEEPALIVE, color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19, Type: 4}}
      - {path: [cdn, edge], label: KEEPALIVE, color: "#2b8a3e"}
    ports: {edge:eth3: {text: Established, tone: ok}}
    tables: {"edge: evidence for neighbor 10.0.3.1": {set: [[1 session, show bgp neighbors 10.0.3.1, BGP state = Established]]}}
  - caption: "Layer 2: cdn announces 198.51.100.0/24. edge already holds the cache's Validated ROA Payloads (VRPs) over RTR, and one of them authorizes AS 65003 for this prefix, so the route is Valid."
    send:
      - {path: [cache, edge], label: RTR · VRPs, color: "#1c7ed6"}
      - {path: [cdn, edge], label: UPDATE 198.51.100.0/24, color: "#2b8a3e", at: 1.0, pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65003, NEXT_HOP: 10.0.3.1, ORIGIN: IGP}}
    tables: {"edge: evidence for neighbor 10.0.3.1": {set: [[2 route, show bgp ipv4 unicast 198.51.100.0/24, "rpki validation-state: valid"]]}}
  - caption: "PEER-IN keeps a route that isn't Invalid and sets local preference 100, as the design gives peers. The route is in edge's table; which path then wins is layer 3, read with the same command."
    tables: {"edge: evidence for neighbor 10.0.3.1": {set: [[3 best path, show bgp ipv4 unicast 198.51.100.0/24, "every path, and why one is best"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: What normal looks like, layer by layer, on the cdn session
text: "edge and cdn bring their session up, then cdn announces its servers' prefix. Read each layer's evidence in the table. Live shows the real cdn session staying up: a KEEPALIVE each way every 60 seconds."
live: {link: "edge:eth3", filter: "BGP", color: "#2b8a3e"}
tables:
  "edge: evidence for neighbor 10.0.3.1":
    columns: [layer, where to read it, healthy]
    rows: []
simulate:
  - caption: "Layer 1 starts with Transmission Control Protocol (TCP) to port 179. Either side may open it; here edge does, and cdn answers."
    send:
      - {path: [edge, cdn], label: "TCP SYN :179", color: "#1c7ed6", pdu: {proto: TCP SYN, Source address: 10.0.3.0, Destination: 10.0.3.1, Destination port: 179}}
      - {path: [cdn, edge], label: SYN-ACK, color: "#1c7ed6", at: 1.2}
    ports: {edge:eth3: {text: Connect, tone: info}}
  - caption: "Each side sends an OPEN with its AS number, hold time and BGP identifier. Both accept what they receive, so both move to OpenConfirm."
    send:
      - {path: [edge, cdn], label: OPEN AS65001, color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65001, Hold time: 180 s, BGP identifier: 10.255.0.1}}
      - {path: [cdn, edge], label: OPEN AS65003, color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65003, Hold time: 180 s, BGP identifier: 10.255.0.3}}
    ports: {edge:eth3: {text: OpenConfirm, tone: info}}
  - caption: "A KEEPALIVE each way confirms the OPENs, and the session is Established. From now on a KEEPALIVE every 60 seconds keeps it so."
    send:
      - {path: [edge, cdn], label: KEEPALIVE, color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19, Type: 4}}
      - {path: [cdn, edge], label: KEEPALIVE, color: "#2b8a3e"}
    ports: {edge:eth3: {text: Established, tone: ok}}
    tables: {"edge: evidence for neighbor 10.0.3.1": {set: [[1 session, show bgp neighbors 10.0.3.1, BGP state = Established]]}}
  - caption: "Layer 2: cdn announces 198.51.100.0/24. edge already holds the cache's Validated ROA Payloads (VRPs) over RTR, and one of them authorizes AS 65003 for this prefix, so the route is Valid."
    send:
      - {path: [cache, edge], label: RTR · VRPs, color: "#1c7ed6"}
      - {path: [cdn, edge], label: UPDATE 198.51.100.0/24, color: "#2b8a3e", at: 1.0, pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65003, NEXT_HOP: 10.0.3.1, ORIGIN: IGP}}
    tables: {"edge: evidence for neighbor 10.0.3.1": {set: [[2 route, show bgp ipv4 unicast 198.51.100.0/24, "rpki validation-state: valid"]]}}
  - caption: "PEER-IN keeps a route that isn't Invalid and sets local preference 100, as the design gives peers. The route is in edge's table; which path then wins is layer 3, read with the same command."
    tables: {"edge: evidence for neighbor 10.0.3.1": {set: [[3 best path, show bgp ipv4 unicast 198.51.100.0/24, "every path, and why one is best"]]}}
```
<!-- /only -->

### The toolbox

| Question | Command on `edge` | What to read |
|---|---|---|
| Which sessions are up? | `show bgp ipv4 unicast summary` | State/PfxRcd: a number means up; a word means not |
| Why is a session down? | `show bgp neighbors <ip>` | `BGP state`, `Last reset`, notifications, TTL and role lines |
| What did they send me? | `show bgp ipv4 unicast neighbors <ip> received-routes` | Everything, before your policy |
| What did I keep? | `show bgp ipv4 unicast neighbors <ip> routes` | After your policy. The difference is what you filtered |
| Why does this route win or lose? | `show bgp ipv4 unicast <prefix>` | Every path, `rpki validation-state`, `otc`, local preference, and why one is best |
| What does the RPKI cache say? | `show rpki prefix <prefix>` | Which origin AS is authorized |

<!-- only: srl -->
On SR Linux (`cust-a`), the equivalents are `show network-instance default protocols bgp neighbor`
and `info from state network-instance default protocols bgp neighbor 10.0.1.0`.
<!-- /only -->
<!-- only: frr -->
Every router in this lab runs FRR, so the same commands work on the customers' routers too: on
any of them, `show bgp neighbors <edge's address on that link>` shows the session from the other end.
<!-- /only -->

<details class="deeper"><summary>Going deeper: soft and hard resets in FRR</summary>

FRR applies inbound policy as routes arrive. If you change something the policy depends on, such
as a route-map, a role or the RPKI data, routes already in the table are not always looked at
again.

- `clear bgp ipv4 unicast <ip> soft in` re-runs your inbound policy on what the neighbor already
  sent. The session stays up. It needs `soft-reconfiguration inbound` or route refresh, and both are
  available here.
- `clear bgp ipv4 unicast <ip>` closes the session and opens it again. Use it when the session
  itself has to restart: after the router stopped it on purpose, or for anything negotiated when the
  session opens.

A hard reset on a real customer drops their traffic for the seconds it takes to come back. Reach
for a soft reset first.

</details>

### What if you take the shortcut?

**Predict:** if a customer's session fails to come up because of an edge protection, what happens to your network's security if you remove that protection instead of fixing the underlying mismatch?

Every ticket here could be "fixed" in ten seconds by deleting a protection. The checks include
one that fails if any of edge's original protections is missing. That's deliberate: in a real
network the shortcut closes the ticket and reopens the hole that the protection was there to
close.

## Part 2 — Ticket 1: Customer A can't be reached

```mermaid
flowchart LR
  client --> edge --> cust-a --> office-a["office-a (203.0.113.10)"]
```

```show
title: "Ticket 1's path, and the checkpoints along it"
text: "Simulated. The path a working request to office-a takes, then the two layers edge needs before it can forward one. Check each against the lab."
tables:
  "Checkpoints on edge":
    columns: [layer, command, healthy]
    rows: []
simulate:
  - caption: "A working request: client's HTTP connection to 203.0.113.10 goes to its gateway, edge, which hands it to Customer A's router, cust-a, which delivers it to office-a."
    send:
      - {path: [client, edge, cust-a, office-a], label: "TCP SYN :80", color: "#e8590c", pdu: {proto: TCP SYN, Source address: 192.168.1.10, Destination: 203.0.113.10, Destination port: 80}}
      - {path: [office-a, cust-a, edge, client], label: SYN-ACK, color: "#c2255c", at: 2.4}
  - caption: "edge can only forward it if it has a route to 203.0.113.0/24 from cust-a, and that needs layer 1 first: a BGP session in Established, kept alive by KEEPALIVEs both ways."
    send:
      - {path: [edge, cust-a], label: KEEPALIVE, color: "#2b8a3e"}
      - {path: [cust-a, edge], label: KEEPALIVE, color: "#2b8a3e"}
    tables: {"Checkpoints on edge": {set: [[1 session, show bgp neighbors 10.0.1.1, BGP state = Established]]}}
  - caption: "Layer 2: cust-a announces its prefix, and the route must survive edge's inbound policy. Compare what arrived with what edge kept; if they differ, work through edge's inbound checks."
    send:
      - {path: [cust-a, edge], label: UPDATE 203.0.113.0/24, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65010, NEXT_HOP: 10.0.1.1}}
    tables: {"Checkpoints on edge": {set: [["2 arrived", received-routes from 10.0.1.1, the prefix is listed], ["2 kept", routes from 10.0.1.1, the same prefix is listed], ["2 if not kept", "each inbound check edge applies (Concepts, Layer 2)", "every check passes"]]}}
  - caption: "Work down the table in order and stop at the first line that isn't healthy: that is the layer to fix. After a fix, go back to the first step and run the curl again."
```

Customer A says their router "looks fine". Start where your user would.

```on:client
curl -s -m 3 http://203.0.113.10/
traceroute -n -q1 -w1 203.0.113.10
```

**Predict:** before you look at edge, which of the three layers in Part 1 do you expect this to be?

The **edge's BGP neighbors** test in **Tests** runs the summary below with one click.

```on:edge
show bgp ipv4 unicast summary
show bgp neighbors 10.0.1.1
```

```vendors
ios-xe:
  cmd: |
    show ip bgp summary
    show ip bgp neighbors 10.0.1.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: |
    show bgp summary
    show bgp neighbor 10.0.1.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

<!-- only: srl -->
```on:cust-a
show network-instance default protocols bgp neighbor
```
<!-- /only -->
<!-- only: frr -->
```on:cust-a
show bgp ipv4 unicast summary
show bgp neighbors 10.0.1.0
```
<!-- /only -->

**Task 1.** Get `client` reaching `http://203.0.113.10/` again, with every edge protection still
in place.

When the session is up, don't stop. Run the `curl` again. If it still fails, go back to step 2 of the
loop: is the route missing, or is it there but being thrown away?

```on:edge
show bgp ipv4 unicast neighbors 10.0.1.1 received-routes
show bgp ipv4 unicast neighbors 10.0.1.1 routes
show rpki prefix 203.0.113.0/24
```

```vendors
ios-xe:
  cmd: |
    show ip bgp neighbors 10.0.1.1 received-routes
    show ip bgp neighbors 10.0.1.1 routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route receive-protocol bgp 10.0.1.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

The cache's data lives in `/rpki/vrps.json` on `cache`, and stayrtr re-reads it every 10 seconds.

```bash on:cache
cat /rpki/vrps.json
```

**Close the ticket:** write one sentence a customer would understand. Then write one for your
team: what was wrong, on which device, and what stops it happening at the next maintenance.

## Part 3 — Ticket 2: Customer C's session is down

```mermaid
flowchart LR
  client --> edge --> cust-c --> office-c["office-c (198.18.0.10)"]
```

Customer C added offices. Their session was fine before.

```on:edge
show bgp ipv4 unicast summary
show bgp neighbors 10.0.2.1
```

<!-- only: srl -->
**Predict:** the session state isn't `Active` or `Connect`, which are the states you saw in
ticket 1. What does the different state tell you about who closed the session?
<!-- /only -->
<!-- only: frr -->
**Predict:** the session state isn't any of the states you saw in ticket 1. What does the different state tell you about who closed the session?
<!-- /only -->

```on:cust-c
show ip bgp
```

<!-- only: srl -->
```show
title: When a BGP session ends, one side says why
text: "Three closings in a throwaway run of bgp-ebgp-fundamentals-fsm-session (r1 and r2, SR Linux), none of them this ticket's. Then read both ends of Customer C's session."
simplifies: "Times are seconds into the capture on r1 e1-1; the OPENs, KEEPALIVEs and TCP teardown between the closings are left out. The last reason is r2's own state output."
scene:
  type: ladder
  from: "throwaway run of bgp-ebgp-fundamentals-fsm-session, tshark on r1 e1-1 and r2 info from state"
  parties: [{r1: "r1 (AS 65001)"}, {r2: "r2 (AS 65002)"}]
simulate:
  - caption: "r1's operator resets the session. Before closing it, r1 says why in a NOTIFICATION: error code 6, Cease (I am stopping on purpose), subcode 9, Hard Reset."
    send: [{from: r1, to: r2, label: "stopping: reset (Cease, Hard Reset)", time: "+23.686 s", pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 9 (Hard Reset)}, tag: [Error code, Subcode]}]
    mark: {r2: {text: "got: Hard Reset", tone: warn}}
  - caption: "Both routers reconnect at the same moment, so there are two TCP connections. r2 closes the extra one, and says why: Cease, subcode 7, Connection Collision Resolution."
    send: [{from: r2, to: r1, label: "one too many (Cease, Collision)", time: "+23.703 s", pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 7 (Collision Resolution)}, tag: [Subcode]}]
  - caption: "r2's expected peer AS is changed to 65009. r1's OPEN still says AS 65001, so r2 refuses it: Open Message Error, Bad Peer AS. r2 keeps trying and refusing: 5 notifications."
    send:
      - {from: r1, to: r2, label: "hello, I am AS 65001 (OPEN)", pdu: {proto: BGP OPEN, My AS: "65001"}, tag: [My AS]}
      - {from: r2, to: r1, label: "wrong AS (Open Error, Bad Peer AS)", at: 0.6, pdu: {proto: BGP NOTIFICATION, Error code: Open Message Error, Subcode: Bad Peer As}, tag: [Subcode]}
    mark: {r2: {text: "sent: Bad Peer As", tone: bad}}
  - caption: "The sender's reason is the one to read: it is who decided, and why. The other end records the same NOTIFICATION as received. Now read both ends of Customer C's session: which one sent it?"
```
<!-- /only -->
<!-- only: frr -->
```show
title: When a BGP session ends, one side says why
text: "Step through two routers, A and B, closing a session on purpose. Then read both ends of Customer C's session."
simplifies: "Two routers in a generic session; the NOTIFICATION's code is left abstract, and the TCP teardown is not drawn."
stage:
  nodes:
    A: [80, 120]
    B: [420, 120]
  links:
    - A-B
tables:
  "show bgp neighbors, on each end":
    columns: [router, BGP state, Last reset says]
    rows:
      - [A, Established, "—"]
      - [B, Established, "—"]
simulate:
  - caption: "The session is up: A and B exchange KEEPALIVEs, and both report Established."
    send:
      - {from: A, to: B, label: KEEPALIVE, color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19, Type: 4}}
      - {from: B, to: A, label: KEEPALIVE, color: "#2b8a3e"}
    ports: {A:B: {text: Established, tone: ok}, B:A: {text: Established, tone: ok}}
  - caption: "A decides to close the session. Before it does, it sends a NOTIFICATION: an error code and a subcode that say why (RFC 4271 §4.5)."
    send:
      - {from: A, to: B, label: NOTIFICATION, color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: "c (why A closed it)", Error subcode: "s (the detail)"}}
  - caption: "Both ends go to Idle, and both record the same reason, from opposite sides: A that it sent the NOTIFICATION, B that it received one."
    ports: {A:B: {text: Idle, tone: bad}, B:A: {text: Idle, tone: bad}}
    tables: {"show bgp neighbors, on each end": {set: [[A, Idle, "NOTIFICATION sent, and why"], [B, Idle, "NOTIFICATION received, and why"]]}}
  - caption: "B soon tries again, so its state moves on to Connect and Active. A router that closed a session on purpose may stay in Idle: it isn't trying to bring it up yet. So the state and the word sent or received tell you which side to ask."
    ports: {B:A: {text: Connect, tone: warn}}
    tables: {"show bgp neighbors, on each end": {set: [[B, Connect / Active, "NOTIFICATION received, and why"]]}}
```
<!-- /only -->

**Task 2.** Get Customer C's session established and `client` reaching `http://198.18.0.10/`.
Size whatever you change for growth: they'll add more offices next quarter.

Check the session a minute later too. A session that comes up and then falls over again isn't
fixed.

**Close the ticket** the same way as ticket 1. This time also say what the customer should do
before their next change.

## Part 4 — Ticket 3: the detour to the CDN

With Customer C back online, look at how your users reach the CDN.

```show
title: How your users should reach the CDN
text: "edge peers directly with cdn. Traffic for 198.51.100.10 should take one hop out of your network."
simulate:
  - {path: [client, edge, cdn, web], label: "Expected: over your peering link", at: 0, color: "#2b8a3e"}
```

```on:client
traceroute -n -q1 -w1 198.51.100.10
```

The **Trace the path to the CDN** test in **Tests** runs the same traceroute. **Who announces the
CDN's prefix to edge?** runs the first `show` command below.

**Predict:** look at the hops. Whose networks do the packets cross, and is any of them a network
that should never carry traffic between you and a peer?

```on:edge
show bgp ipv4 unicast 198.51.100.0/24
show bgp neighbors 10.0.2.1
```

```vendors
ios-xe:
  cmd: |
    show ip bgp 198.51.100.0/24
    show ip bgp neighbors 10.0.2.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: |
    show route protocol bgp 198.51.100.0/24
    show bgp neighbor 10.0.2.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

**Task 3.** Make `edge` send CDN traffic over its peering link again. Customer C must keep receiving
the CDN's prefix from you, because they pay you for a full table. The fix belongs on **your**
router: you can't rely on every customer configuring theirs correctly.

<details class="deeper"><summary>Going deeper: why "just lower the preference" isn't the answer</summary>

You could make edge prefer `cdn` with a route-map that matches `198.51.100.0/24`. It works today,
and it breaks the next time a different prefix leaks the same way. A fix that names the prefix
treats one symptom. A fix that deals with *why* edge accepted the route treats the cause.

</details>

**Close the ticket**, and this time also answer: was Customer C *wrong* to send you these routes,
or just unprotected?

## Implementation notes

<!-- only: srl -->
- `cust-a` runs SR Linux and everything else runs FRR, so you'll see both vendors' reasons for the
  same events in different words.
<!-- /only -->
<!-- only: frr -->
- Every router runs FRR, so both ends of a session report the same events in the same words.
  Read both: each end only knows what it received, and the two views together usually point at
  the cause.
<!-- /only -->
- FRR keeps routes it filtered out in the Adj-RIB-In because `soft-reconfiguration inbound` is set
  on the customer sessions. That's why `received-routes` shows them.
- In traceroute, the hop for `cdn` may show `10.0.3.1` even on the detour, because cdn sends its
  reply out of whichever interface leads back to `client`. Read the hops before it.
- Nothing here generates more than a few packets a second. `curl` and `traceroute` are all the
  traffic you need.

## Summary

- Every ticket at an edge router lands in one of three layers: the session, route acceptance, or best path and forwarding.
- Work from the bottom up. Each layer takes the one below as its input, so a low fault produces symptoms in every layer above it.
- The state a session is stuck in, and the reason recorded for its last reset, are your best first clues. Read them on both ends.
- Compare what a neighbor sent with what your router kept. A prefix missing from both was never sent; a prefix in the first only was rejected by your own policy.
- A healthy BGP table isn't proof. Check the real path from the user's host with curl and traceroute.
- Reproduce, find the layer, ask the router why, change one thing, and reproduce again. If the symptom changes but stays, you found a problem, not necessarily the problem.
- A ticket closed by removing a protection reopens the hole that the protection was there to close.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Session layer | Layer 1: whether the BGP session with the neighbor is up | Concepts for this lab |
| Route acceptance | Layer 2: whether a route arrived, and whether your inbound policy kept it | Concepts for this lab |
| Best path and forwarding | Layer 3: which of the kept routes wins, and where the packets really go | Concepts for this lab |
| Established | The last of the six BGP session states, in which routes are exchanged | Layer 1: the session and its protections |
| Pre-policy Adj-RIB-In | The routes from a neighbor exactly as they arrived | Layer 2: which routes your router keeps |
| Post-policy Adj-RIB-In | The routes that survived your inbound policy | Layer 2: which routes your router keeps |
| Forwarding Information Base (FIB) | The table the router forwards packets with | Layer 3: best path and forwarding |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check inet-troubleshooting
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check inet-troubleshooting-frr
```
<!-- /only -->

## Further consideration

1. Two of these tickets followed "maintenance" or "a change". What would a pre-change and
   post-change check for an eBGP customer turn-up look like, and which of these faults would it
   have caught?
2. When one ticket has more than one cause, what in your monitoring would tell you about the
   second cause before the customer called?
3. A prefix limit that's too tight takes a customer offline. One that's too loose doesn't protect
   you. How would you set and maintain limits for 500 customers?
4. Which edge protections should be per-session templates that nobody types by hand? How would
   you audit that every session has them, on your side and on the customer's?

## Reference

<!-- only: srl -->
- [RFC 4271 §4.2, §6.2, §8, §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-8): hold time 0 or at least 3 seconds; OPEN errors such as Bad Peer AS; the BGP finite state machine and its events; the decision process, AS loops and unreachable next hops (Concepts)
- [RFC 4271 §3.2, §4.4, §6.5, §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4): the routing tables as a conceptual model; keepalives and the hold time; best-path steps (Concepts)
- [RFC 7854 §2](https://www.rfc-editor.org/rfc/rfc7854.html#section-2): the terms pre-policy and post-policy Adj-RIB-In (Concepts)
- [FRR BGP best path selection](https://docs.frrouting.org/en/latest/bgp.html): FRR's own order, weight first (Concepts)
<!-- /only -->
<!-- only: frr -->
- [RFC 4271 §4.5, §6.2, §8, §9.1, §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.5): NOTIFICATION error codes and OPEN errors such as Bad Peer AS; the BGP finite state machine and its timers; the decision process, AS loops and unreachable next hops (Concepts)
- [RFC 4271 §3.2, §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4): the routing tables as a conceptual model; keepalives and the hold time (Concepts)
<!-- /only -->
- [RFC 4486 §1](https://www.rfc-editor.org/rfc/rfc4486.html#section-1): why Cease messages got reason codes (Concepts)
- [RFC 6811](https://www.rfc-editor.org/rfc/rfc6811.html): RPKI-based route origin validation
- [RFC 8210](https://www.rfc-editor.org/rfc/rfc8210.html): the RPKI-to-Router protocol
<!-- only: srl -->
- [RFC 5082](https://www.rfc-editor.org/rfc/rfc5082.html): the Generalized TTL Security Mechanism
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486.html#section-3): Cease notification subcodes
- [RFC 9234](https://www.rfc-editor.org/rfc/rfc9234.html): BGP roles, Role Mismatch (§4.2), and the Only to Customer attribute
<!-- /only -->
<!-- only: frr -->
- [RFC 5082](https://www.rfc-editor.org/rfc/rfc5082.html): the Generalized TTL Security Mechanism (§5.1: TTL 255 cannot be engineered from a distance)
- [RFC 4486 §3, §4](https://www.rfc-editor.org/rfc/rfc4486.html#section-3): Cease notification subcodes, and when the maximum-prefix subcode is sent
- [RFC 9234](https://www.rfc-editor.org/rfc/rfc9234.html): BGP roles, Role Mismatch (§4.2), and the Only to Customer attribute (§5)
<!-- /only -->
- [RFC 2385](https://www.rfc-editor.org/rfc/rfc2385.html): TCP MD5 signatures for BGP sessions (Concepts sign table)
- [RFC 7908](https://www.rfc-editor.org/rfc/rfc7908.html): route leak types
- [FRR 10.4 `bgp_route.c`, `bgp_update()`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_route.c): with soft-reconfiguration inbound, the received copy is stored (`bgp_adj_in_set`) before the AS-loop check, the inbound filter and the OTC filter, so a rejected route still shows in `received-routes` (Concepts sign table)
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `show bgp neighbors`, `clear bgp`, RPKI, roles and neighbor options
<!-- only: srl -->
- [SR Linux BGP documentation](https://documentation.nokia.com/srlinux/): BGP groups, multihop and transport settings
<!-- /only -->
<!-- only: frr -->
- [FRR 10.4.1 `bgpd.h`](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.h) and [`bgp_vty.h`](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_vty.h): traditional-profile keepalive 60 s, hold 180 s, connect retry 30 s (Concepts)
- [RFC 4486](https://www.rfc-editor.org/rfc/rfc4486.html), [RFC 8538](https://www.rfc-editor.org/rfc/rfc8538.html), [RFC 7606](https://www.rfc-editor.org/rfc/rfc7606.html), [RFC 9234 §4.2](https://www.rfc-editor.org/rfc/rfc9234.html#section-4.2): Cease subcodes, hard reset, treat-as-withdraw, role mismatch (Concepts)
<!-- /only -->
