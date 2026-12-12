# Internet edge troubleshooting

## Scenario

You're on call for `edge` (Autonomous System (AS) 65001), a small Internet Service Provider (ISP)'s border router. It has two customers and one
peer, and three tickets landed overnight. Nobody wrote down what changed.

Work them in order. As in a real Network Operations Center (NOC), closing one ticket can uncover the next.

1. **Ticket 1, Customer A (AS 65010):** "Since last night's maintenance our site `203.0.113.0/24`
   is unreachable from your network. Our router looks fine to us."
2. **Ticket 2, Customer C (AS 65020):** "We added ten new offices yesterday. Since then our Border Gateway Protocol (BGP)
   session with you is down."
3. **Ticket 3, your own users:** "The Content Delivery Network (CDN) (`198.51.100.10`) is slow, and traceroute takes a strange
   detour." *You may not be able to reproduce this one until ticket 2 is closed.*

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | you (FRR) | 65001 | lo `10.255.0.1`; eth1 `10.0.1.0/31` → cust-a; eth2 `10.0.2.0/31` → cust-c; eth3 `10.0.3.0/31` → cdn; eth4 `192.168.1.1/24` → client; eth5 `192.168.9.1/24` → cache |
| `cust-a` | Customer A (FRR) | 65010 | lo `10.255.0.10`; eth1 `10.0.1.1/31`; eth2 `203.0.113.1/24` → office-a |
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
| BGP roles on every eBGP session, plus a prefix limit on customers | `inet-route-leaks-frr` |
| Generalized Time to Live (TTL) Security Mechanism (GTSM) on directly connected customers | `inet-session-hardening-frr` |
| Customers get local preference 200 and community `65001:100`; peers get 100 | `bgp-policy-communities-communities-localpref-frr` |

You can change any device: in a real NOC you'd ask the customer to make their side of a change, and
here you play both parts. What you may **not** do is make a ticket go away by removing a protection.

## Concepts for this lab

Every edge ticket in this lab reduces to one of three layers: **transport and session bring-up**,
**inbound route acceptance**, or **best-path selection and forwarding**. Working bottom-up through
these layers prevents chasing symptoms: a router cannot evaluate a prefix if the session is down,
and best-path selection cannot pick a route that inbound policy discarded. For full protocol deep
dives, see `inet-reading-rpki-and-leaks`, `inet-rpki-rov`, `inet-route-leaks-frr`, and
`inet-session-hardening-frr`.

```mermaid
flowchart TD
  A["Layer 1: Is BGP Established?"] -->|No| B["Check state, Last reset, TTL/GTSM, limits"]
  A -->|Yes| C["Layer 2: In received-routes & routes?"]
  C -->|In received only| D["Check RPKI ROV, BGP roles/OTC, filters"]
  C -->|In both| E["Layer 3: Does best path match policy?"]
  E -->|No| F["Check Local Pref, AS_PATH, forwarding"]
```

### Layer 1: BGP Finite State Machine (FSM) and session protections

A Border Gateway Protocol (BGP) session walks through six states (Request for Comments (RFC) 4271
§8): `Idle`, `Connect`, `Active`, `OpenSent`, `OpenConfirm`, and `Established`. Which state a
broken session sits in narrows the fault immediately:

- **`Connect` or `Active`:** the router is trying to complete the Transmission Control Protocol
  (TCP) handshake on port 179, but packets are not getting through or are being rejected before BGP
  can exchange `OPEN` messages. Common causes are Internet Protocol (IP) reachability issues, access lists, transport
  endpoint mismatches, or a Time to Live (TTL) check dropping packets at the socket.
- **`OpenSent` or `OpenConfirm`:** TCP succeeded. Usually the peers disagreed during `OPEN`
  negotiation (wrong Autonomous System Number (ASN), incompatible capabilities, or an
  unacceptable hold time of 1 or 2 seconds; different hold times are fine, both sides use the lower).
  If one end never receives anything from the other (its `MsgRcvd` stays at `0`) and the two ends
  report different states, look below BGP instead: packets are being dropped after the handshake.
- **`Idle`:** the router is not even attempting TCP. Either the session is administratively shut
  down, or a protective limit tripped and halted the FSM on purpose.

Two edge protections operate at Layer 1:

- **Generalized TTL Security Mechanism (GTSM, RFC 5082):** directly connected peers send BGP
  packets with TTL `255` and instruct the kernel to discard any incoming packet with a lower TTL.
  Because an off-link attacker's packet decrements at every router hop, it arrives with TTL below
  `255` and is dropped before reaching the BGP process. If the two sides disagree on outgoing TTL
  or transport settings, legitimate packets are silently dropped and the session never comes up.
  Which state each end then shows depends on which packets get through.
- **Maximum-prefix limits (RFC 4486 §3):** if a neighbour advertises more prefixes than its
  configured cap, the router protects its memory and forwarding table by sending a `NOTIFICATION`
  (Cease, subcode `1`: Maximum Number of Prefixes Reached) and parking the session in `Idle`.
  Reading `Last reset` in `show bgp neighbors <ip>` tells you immediately whether the router closed
  the session itself and why.

<details class="deeper"><summary>Going deeper: FSM timers and NOTIFICATION codes</summary>

The states come with timers (RFC 4271 §10), and FRR's defaults (the `traditional` profile) are:

| Timer | Default | What it does |
|---|---|---|
| ConnectRetry | 30 s (RFC 4271 suggests 120 s) | how long a router waits before trying TCP again after a failed attempt |
| Hold time | 180 s | how long a session may go without any message before it's declared dead; the two peers use the lower of their two values |
| Keepalive | 60 s | one-third of the hold time; a KEEPALIVE is a bare 19-byte header |

So a session that fails to connect can take up to half a minute to retry on its own, and a peer that
silently disappears is noticed only after the hold time, unless Bidirectional Forwarding Detection
(BFD) is watching the link. `Active` and `Connect` alternate while TCP keeps failing; neither means
"working".

When a router closes a session on purpose, it says why in a `NOTIFICATION` message (RFC 4271
§4.5), an error code and a subcode. `Last reset` in `show bgp neighbors` prints them in words.

| Code | Name | Common subcodes |
|---|---|---|
| 1 | Message Header Error | 1 connection not synchronised, 2 bad message length, 3 bad message type |
| 2 | `OPEN` Message Error | 2 bad peer AS, 3 bad BGP identifier, 6 unacceptable hold time, 7 unsupported capability, 11 role mismatch (RFC 9234) |
| 3 | UPDATE Message Error | malformed attributes; RFC 7606 now treats most of these as "withdraw the route" instead of closing the session |
| 4 | Hold Timer Expired | no message within the hold time |
| 5 | Finite State Machine Error | a message arrived in a state that doesn't expect it |
| 6 | Cease | 1 maximum prefixes reached, 2 administrative shutdown, 3 peer de-configured, 4 administrative reset, 5 connection rejected, 6 other configuration change, 7 connection collision resolution, 9 hard reset (RFC 8538) |

A session closed by TCP itself (a reset, a timeout, a dropped handshake) sends no `NOTIFICATION`
at all, so `Last reset` then shows a TCP-level reason or nothing new. The absence of a code is
itself a clue that the failure is below BGP.

</details>

### Layer 2: Inbound policy, RPKI Route Origin Validation (ROV) and BGP roles

Once a session reaches `Established`, every received `UPDATE` enters the **pre-policy
Routing Information Base (RIB)** (`Adj-RIB-In`, visible in `received-routes` when
`soft-reconfiguration inbound` is enabled) and then passes through inbound policy before entering
the **post-policy Adj-RIB-In** (`routes`). Comparing those two views tells you in seconds whether
the peer failed to advertise a prefix or your own router filtered it out.

Two edge protections act at Layer 2:

- **Resource Public Key Infrastructure (RPKI) Route Origin Validation (ROV, RFC 6811):** each
  route's prefix and origin ASN are checked against Validated ROA Payloads (VRPs) fetched over the
  RPKI-to-Router (RTR) protocol (RFC 8210). A route is marked **Valid** (a covering VRP matches
  both origin ASN and `maxLength`), **Invalid** (a covering VRP exists, but the origin ASN does not
  match or the prefix length exceeds `maxLength`), or **NotFound** (no covering VRP). Inbound
  route-maps drop `Invalid` routes, so the prefix appears in `received-routes` but is absent from
  `routes`.
- **BGP roles and Only to Customer (OTC, RFC 9234):** when a router declares its relationship role
  (`provider`, `customer`, `peer`), it advertises that role in the `OPEN` capability so both sides
  can verify agreement, and stamps routes sent to customers or peers with the transitive OTC
  attribute (path attribute type `35`). A router configured with a `provider` role automatically
  drops any route arriving from a customer that already carries an OTC stamp, stopping route leaks
  (RFC 7908) without per-prefix lists.

### Layer 3: Best-path selection and forwarding

When multiple valid paths survive Layer 2, BGP chooses a single best path for the Loc-RIB and
Forwarding Information Base (FIB) using a fixed tie-break order (RFC 4271 §9.1): highest **Local
Preference** wins first, before shortest **AS_PATH** length, lowest Origin code, or lowest
Multi-Exit Discriminator (MED). Because Internet Service Provider (ISP) routing policy normally
assigns customer routes a higher Local Preference (`200`) than peering routes (`100`), any route
accepted from a customer automatically overrides a shorter direct peering path. Always verify the
actual data-plane path from the user's host with `curl` and `traceroute`, not just the BGP table.

### Reading the diagnostic commands

- `show bgp ipv4 unicast summary`: check the `State/PfxRcd` column — an integer (`0`, `1`, …) means
  `Established` and shows accepted prefix count; a word (`Idle`, `Active`, `Connect`) means the
  session is down.
- `show bgp neighbors <ip>`: inspect `BGP state`, `Last reset`, `Local Role` / `Remote Role`,
  `Minimum incoming TTL`, and `Maximum prefixes allowed`.
- Compare `received-routes` (pre-policy) against `routes` (post-policy): any prefix present in the
  first but missing from the second was rejected by your router's inbound checks.

## Before you start

Finish `inet-rpki-rov`, `inet-route-leaks-frr` and `inet-session-hardening-frr` first. This lab uses no new features, only ones you've already
configured, now misbehaving.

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

### The toolbox

| Question | Command on `edge` | What to read |
|---|---|---|
| Which sessions are up? | `show bgp ipv4 unicast summary` | State/PfxRcd: a number means up; a word means not |
| Why is a session down? | `show bgp neighbors <ip>` | `BGP state`, `Last reset`, notifications, TTL and role lines |
| What did they send me? | `show bgp ipv4 unicast neighbors <ip> received-routes` | Everything, before your policy |
| What did I keep? | `show bgp ipv4 unicast neighbors <ip> routes` | After your policy. The difference is what you filtered |
| Why does this route win or lose? | `show bgp ipv4 unicast <prefix>` | Every path, `rpki validation-state`, `otc`, local preference, and why one is best |
| What does the RPKI cache say? | `show rpki prefix <prefix>` | Which origin AS is authorised |

Every router in this lab runs FRR, so the same commands work on the customers' routers too: on
any of them, `show bgp neighbors <edge's address on that link>` shows the session from the other end.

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

Customer A says their router "looks fine". Start where your user would.

```on:client
curl -s -m 3 http://203.0.113.10/
traceroute -n -q1 -w1 203.0.113.10
```

**Predict:** before you look at edge, which of the three layers in Part 1 do you expect this to be?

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

```on:cust-a
show bgp ipv4 unicast summary
show bgp neighbors 10.0.1.0
```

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

**Predict:** the session state isn't any of the states you saw in ticket 1. What does the different state tell you about who closed the session?

```on:cust-c
show ip bgp
```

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
treats one symptom. A fix that names the relationship treats the cause.

</details>

**Close the ticket**, and this time also answer: was Customer C *wrong* to send you these routes,
or just unprotected?

## Implementation notes

- Every router runs FRR, so both ends of a session report the same events in the same words.
  Read both: each end only knows what it received, and the two views together usually point at
  the cause.
- FRR keeps routes it filtered out in the Adj-RIB-In because `soft-reconfiguration inbound` is set
  on the customer sessions. That's why `received-routes` shows them.
- In traceroute, the hop for `cdn` may show `10.0.3.1` even on the detour, because cdn sends its
  reply out of whichever interface leads back to `client`. Read the hops before it.
- Nothing here generates more than a few packets a second. `curl` and `traceroute` are all the
  traffic you need.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check inet-troubleshooting-frr
```

## Further consideration

1. Two of these tickets followed "maintenance" or "a change". What would a pre-change and
   post-change check for an eBGP customer turn-up look like, and which of these faults would it
   have caught?
2. Ticket 1 had more than one cause. What in your monitoring would have told you the second cause
   existed before the customer called?
3. A prefix limit that's too tight takes a customer offline. One that's too loose doesn't protect
   you. How would you set and maintain limits for 500 customers?
4. In ticket 3, the protection that should have caught the problem was missing from your side, and
   the customer's side had none. Which protections should be per-session templates that nobody
   types by hand, and how would you audit that they're applied?

## Reference

- [RFC 4271 §4.5 and §10](https://www.rfc-editor.org/rfc/rfc4271#section-4.5): NOTIFICATION error codes and the FSM timers (Concepts)
- [RFC 6811](https://www.rfc-editor.org/rfc/rfc6811): RPKI-based route origin validation
- [RFC 8210](https://www.rfc-editor.org/rfc/rfc8210): the RPKI-to-Router protocol
- [RFC 5082](https://www.rfc-editor.org/rfc/rfc5082): the Generalized TTL Security Mechanism
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486#section-3): Cease notification subcodes
- [RFC 9234](https://www.rfc-editor.org/rfc/rfc9234): BGP roles and the Only to Customer attribute
- [RFC 7908](https://www.rfc-editor.org/rfc/rfc7908): route leak types
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `show bgp neighbors`, `clear bgp`, RPKI, roles and neighbor options
- [FRR 10.4.1 `bgpd.h`](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.h) and [`bgp_vty.h`](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_vty.h): traditional-profile keepalive 60 s, hold 180 s, connect retry 30 s (Concepts)
- [RFC 4486](https://www.rfc-editor.org/rfc/rfc4486), [RFC 8538](https://www.rfc-editor.org/rfc/rfc8538), [RFC 7606](https://www.rfc-editor.org/rfc/rfc7606), [RFC 9234 §4.2](https://www.rfc-editor.org/rfc/rfc9234#section-4.2): Cease subcodes, hard reset, treat-as-withdraw, role mismatch (Concepts)
