# Keepalives, hold-time negotiation, and liveness

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol that runs between
separately run networks, each an Autonomous System (AS). Two BGP routers first open a Transmission
Control Protocol (TCP) connection and agree to talk, then exchange routes over it. The previous lab,
`bgp-ebgp-fundamentals-fsm-session`, tells BGP's full story and brings that session up.

**The problem: silence looks like health.** Once two peers are in sync, BGP sends nothing until a
route changes, and an idle TCP connection sends no packets on its own either. If the link breaks
somewhere in the middle, or the peer's routing process hangs, nothing tells the other router. It
keeps the peer's routes and keeps sending traffic toward a peer that is gone. So BGP needs its own
way to ask "are you still there?", and a rule for when to give up.

**Where it came from.** The answer was in BGP from the first version. Request for Comments (RFC) 1105 (June 1989) sends
keepalive messages periodically "to ensure the liveness of the connection" (§2). It says BGP uses no
keepalive mechanism of the transport protocol; its own `KEEPALIVE` messages go often enough that the
hold time doesn't run out, and a third of the hold time is suggested as a reasonable pace. When the
hold time runs out, the connection is closed (§3.6). In that first version the hold time rode in the
header of every BGP message. The next version (RFC 1163, June 1990) moved it into the `OPEN` message
(Appendix 2), which is where it is today.

**When each end had its own deadline.** In BGP-3, each router simply obeyed the hold time its neighbor announced, so the two ends of one session could run on different deadlines (RFC 1267 §8). BGP-4 brought the single negotiated value, and it allowed zero at the same time ([RFC 4271 Appendix B](https://www.rfc-editor.org/rfc/rfc4271.html#appendix-B)). It doesn't say why zero was wanted.

**Where this lab fits.** This is the second of four labs in the External BGP (eBGP) fundamentals series. It keeps
the session from `fsm-session` and asks how a router notices its peer is gone: you lower the timers
on one side and watch both peers agree on new ones. The next labs, `export-rib` and
`import-rfc8212`, decide which routes cross the session. Faster failure detection with Bidirectional
Forwarding Detection (BFD) comes later, in `bgp-convergence-bfd`.

## Before you start

<!-- only: srl -->
- `bgp-ebgp-fundamentals-fsm-session`: the Border Gateway Protocol (BGP) finite-state machine (FSM) and session establishment. You need the BGP OPEN message and the KEEPALIVE, the states Active, OpenSent and Established, and what a NOTIFICATION is.
<!-- /only -->
<!-- only: frr -->
- `bgp-ebgp-fundamentals-fsm-session-frr`: the Border Gateway Protocol (BGP) finite-state machine (FSM) and session establishment. You need the BGP OPEN message and the KEEPALIVE, the states Active, OpenSent and Established, and what a NOTIFICATION is.
<!-- /only -->
- The lab starts where that one ended, with the session up on default timers.

## Scenario

<!-- only: srl -->
Your External Border Gateway Protocol (eBGP) session between `r1` (Autonomous System (AS) 65001) and `r2` (AS 65002) is now `established` using SR Linux's default 90-second Hold Time and 30-second Keepalive Interval. In this lab you lower the timers on `r1` alone and watch both peers negotiate a faster dead-man's switch.
<!-- /only -->
<!-- only: frr -->
Your External Border Gateway Protocol (eBGP) session between `r1` (Autonomous System (AS) 65001) and `r2` (AS 65002) is now `Established`, using the defaults of FRRouting (FRR): a 180-second Hold Time and a 60-second Keepalive Interval. In this lab you lower the timers on `r1` alone and watch both peers negotiate a faster dead-man's switch.
<!-- /only -->

| Node | Platform | Role / AS | Peering interface |
|---|---|---|---|
<!-- only: srl -->
| `r1` | SR Linux | Border router, AS 65001 | `e1-1` `10.0.12.0/31` → `r2` |
| `r2` | SR Linux | Border router, AS 65002 | `e1-1` `10.0.12.1/31` → `r1` |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | Border router, AS 65001 | `eth1` `10.0.12.0/31` → `r2` |
| `r2` | FRR | Border router, AS 65002 | `eth1` `10.0.12.1/31` → `r1` |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
**The problem.** In the previous lab (`bgp-ebgp-fundamentals-fsm-session`), `r1` and `r2` brought up a Transmission Control Protocol (TCP) session to port `179`. They exchanged `OPEN` and `KEEPALIVE` messages to reach `established`. Once the two are in sync, BGP sends nothing until a route changes. An idle TCP connection sends no packets on its own either.
<!-- /only -->
<!-- only: frr -->
**The problem.** In the previous lab (`bgp-ebgp-fundamentals-fsm-session-frr`), `r1` and `r2` brought up a Transmission Control Protocol (TCP) session to port `179`. They exchanged `OPEN` and `KEEPALIVE` messages to reach `established`. Once the two are in sync, BGP sends nothing until a route changes. An idle TCP connection sends no packets on its own either.
<!-- /only -->

Now picture a fiber that breaks behind an optical switch, or a peer whose routing process hangs. TCP won't notice until it has data to send. Meanwhile the stale routes stay installed, and traffic disappears into a black hole. So BGP checks for itself that the peer is alive, with two timers (Request for Comments (RFC) 4271 §4.2, §4.4):

- **Hold Time:** the longest a router waits without receiving a `KEEPALIVE` or `UPDATE`. When it runs out, the router declares the peer dead. It sends `NOTIFICATION` Hold Timer Expired (Error Code `4`) and flushes every route from that peer.
- **Keepalive Interval:** how often a router sends a 19-byte `KEEPALIVE`. By default it's a third of the Hold Time. One lost `KEEPALIVE` then does no harm, and after two losses in a row the third is due just as the Hold Time runs out.

```figure
type: header
title: "BGP KEEPALIVE message: the common header and nothing else"
note: "Layout from RFC 4271 §4.4."
fields:
  - {name: Marker, bits: 128, value: "all ones", about: "Sixteen bytes of 1s, a framing marker kept from old authentication"}
  - {name: Length, bits: 16, value: 19, about: "Total message length in bytes: the header alone"}
  - {name: Type, bits: 8, value: 4, highlight: true, about: "Message type 4 is KEEPALIVE"}
```

A `KEEPALIVE` is just the 19-byte BGP common header (`16` bytes of `0xff`, `Length = 19`, `Type = 4`), with no payload.

**Agreeing on a Hold Time.** In its `OPEN`, each peer proposes its configured Hold Time. RFC 4271 §4.2 says both sides **adopt the smaller value** (`min(local, remote)`). Values of `1` or `2` seconds are forbidden, and refused with `NOTIFICATION` Code `2`, Subcode `6` (Unacceptable Hold Time). A value of `0` turns keepalives off completely.

**Why one shared value.** BGP negotiates a single value for each connection so that both hold timers match ([RFC 4271 Appendix B](https://www.rfc-editor.org/rfc/rfc4271.html#appendix-B)). It wasn't always so (see Introduction). The price of agreeing is that your own setting isn't the last word: a neighbor that proposes less pulls you down with it. That's what r1 is about to do to r2.

**The Keepalive Interval is never sent.** The `OPEN` carries **only** the Hold Time. Each router works out its own Keepalive Interval: at most a third of the negotiated Hold Time (RFC 4271 §4.4).

<!-- only: srl -->
For example, if `r1` proposes `9` s and `r2` proposes `90` s, both adopt a negotiated Hold Time of `9` s and scale their Keepalive Interval to `9 / 3 = 3` s. Had `r1` configured a Keepalive Interval of `2` s with its `9` s Hold Time, `r1` would send every `2` s while `r2` still sent every `3` s. Both are safely inside the 9-second window.
<!-- /only -->
<!-- only: frr -->
For example, if `r1` proposes `9` s and `r2` proposes `180` s, both adopt a negotiated Hold Time of `9` s and scale their Keepalive Interval to `9 / 3 = 3` s. Had `r1` configured a Keepalive Interval of `2` s with its `9` s Hold Time, `r1` would send every `2` s while `r2` still sent every `3` s. Both are safely inside the 9-second window.
<!-- /only -->

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant r1 as r1 (cfg 3s / 9s)
  participant r2 as r2 (cfg 30s / 90s)
  r1->>r2: OPEN (Hold Time = 9)
  r2->>r1: OPEN (Hold Time = 90)
  Note over r1,r2: Both adopt min(9, 90) = 9 s, Keepalive = 3 s
  r1->>r2: KEEPALIVE (every 3 s)
  r2->>r1: KEEPALIVE (every 3 s)
  Note over r2: If no KEEPALIVE/UPDATE for 9 s:<br/>NOTIFICATION Code 4 (Hold Timer Expired)
```
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant r1 as r1 (cfg 3s / 9s)
  participant r2 as r2 (cfg 60s / 180s)
  r1->>r2: OPEN (Hold Time = 9)
  r2->>r1: OPEN (Hold Time = 180)
  Note over r1,r2: Both adopt min(9, 180) = 9 s, Keepalive = 3 s
  r1->>r2: KEEPALIVE (every 3 s)
  r2->>r1: KEEPALIVE (every 3 s)
  Note over r2: If no KEEPALIVE/UPDATE for 9 s:<br/>NOTIFICATION Code 4 (Hold Timer Expired)
```
<!-- /only -->

**What restarts the countdown.** While the session is `established`, **any** `KEEPALIVE` or `UPDATE` that arrives resets the Hold Timer to its full negotiated value. Suppose the countdown reaches zero, because a link failed silently or the peer's BGP process froze. The router sends `NOTIFICATION` Code `4` (Hold Timer Expired) and tears down TCP. It flushes the peer's `Adj-RIB-In` (its Routing Information Base, or RIB, of routes received from that peer) and withdraws every route it learned from that peer.

<!-- only: srl -->
**Where you'll see it.** `info from state network-instance default protocols bgp neighbor <peer> timers` shows both sets of values. The configured fields are `hold-time` and `keepalive-interval`. The live fields are `negotiated-hold-time` and `negotiated-keepalive-interval`, and only those govern what moves on the wire. SR Linux 25.10 matches RFC 4271 §10's suggested defaults: `90` s Hold Time, `30` s Keepalive, `120` s ConnectRetry. FRRouting (FRR) `traditional` defaults to `180 / 60` s. See `bgp-reading-sessions-and-ribs` for the full message formats and FSM transitions.
<!-- /only -->
<!-- only: frr -->
**Where you'll see it.** `show bgp neighbors <peer>` shows both sets of values. The configured line reads `Configured hold time is …`. The live one above it reads `Hold time is …, keepalive interval is …`, and only those negotiated values govern what moves on the wire. RFC 4271 §10 suggests a `90` s Hold Time and `30` s Keepalive. FRR's `traditional` defaults are `180 / 60` s (its `datacenter` profile uses `9 / 3`). See `bgp-reading-sessions-and-ribs` for the full message formats and FSM transitions.
<!-- /only -->

## Hold-time negotiation and keepalives

An idle TCP connection sends no packets, so BGP keeps its own watch with the two timers from Concepts. The **Hold Time** is the deadline: hear nothing for that long and the peer is dead. The **Keepalive Interval** is how often each router sends a tiny "I'm still here" `KEEPALIVE`.

It works like checking in on a two-way radio every 3 minutes, with the rule "if you don't hear from me for 9 minutes, assume I'm gone." Unlike radio, any normal route `UPDATE` also resets the countdown. So a busy session needs no extra check-ins until it goes quiet.

And this is what the Hold Time protects against: a peer that goes silent without saying goodbye.

<!-- only: srl -->
```show
title: Hold Timer Expired after a silent failure
text: Simulated. r2's BGP process hangs with the link still up, so TCP sees nothing wrong.
start:
  ports: {r1:e1-1: {text: "hold 9 s left", tone: ok}}
simulate:
  - caption: Every 3 seconds each router sends a KEEPALIVE. Each one that arrives resets the other side's 9-second countdown.
    send:
      - {from: r2, to: r1, label: KEEPALIVE, color: "#2b8a3e"}
  - caption: r2's BGP process hangs. No KEEPALIVE or UPDATE leaves r2, but the link stays up and TCP raises no alarm.
    ports: {r2:e1-1: {text: hung, tone: bad}, r1:e1-1: {text: "hold 3 s left", tone: warn}}
  - caption: Nine seconds pass with nothing heard. r1 sends NOTIFICATION code 4, Hold Timer Expired, closes TCP, and would remove every route r2 had sent (none yet in this series, until the policy labs).
    send: [{from: r1, to: r2, label: "NOTIFICATION 4 Hold Timer Exp.", color: "#c92a2a"}]
    ports: {r1:e1-1: {text: Idle, tone: bad}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Hold Timer Expired after a silent failure
text: Simulated. r2's BGP process hangs with the link still up, so TCP sees nothing wrong.
start:
  ports: {r1:eth1: {text: "hold 9 s left", tone: ok}}
tables:
  "r1: routes from r2":
    columns: [prefix, state]
    rows:
      - ["192.168.2.0/24", active]
simulate:
  - caption: Every 3 seconds each router sends a KEEPALIVE. Each one that arrives resets the other side's 9-second countdown.
    send:
      - {from: r2, to: r1, label: KEEPALIVE, color: "#2b8a3e"}
  - caption: r2's BGP process hangs. No KEEPALIVE or UPDATE leaves r2, but the link stays up and TCP raises no alarm.
    ports: {r2:eth1: {text: hung, tone: bad}, r1:eth1: {text: "hold 3 s left", tone: warn}}
  - caption: Nine seconds pass with nothing heard. r1 sends NOTIFICATION code 4, Hold Timer Expired, closes TCP, and removes every route r2 sent.
    send: [{from: r1, to: r2, label: "NOTIFICATION 4 Hold Timer Exp.", color: "#c92a2a"}]
    ports: {r1:eth1: {text: Idle, tone: bad}}
    tables: {"r1: routes from r2": {del: ["192.168.2.0/24"]}}
```
<!-- /only -->

<!-- only: srl -->
We ran that failure once: after Task 1, r2 stopped sending anything to r1 (a firewall rule on r2), while the link stayed up. This is what r1's capture recorded, counted from the last message r1 heard from r2:

```show
title: "Nine silent seconds, as r1 lived them"
text: The silent failure we caused after Task 1, from the capture on r1 e1-1.
simplifies: TCP's own retransmissions are shown once; times are rounded to a tenth of a second.
scene:
  type: lanes
  from: "bgp-ebgp-fundamentals-timers-liveness, VM run: r2's output to r1 dropped, capture on r1 e1-1"
  lanes: [{r2: "r2 sends"}, {r1: "r1 sends"}, {hold: "r1's hold timer"}]
  slots: [{t0: "+0.0 s"}, {t3: "+3.0 s"}, {t6: "+6.5 s"}, {t9: "+9.0 s"}]
simulate:
  - caption: "Both routers send a KEEPALIVE, as every 3 s. r2's is the last message r1 will hear from it. It resets r1's hold timer to the full 9 s."
    pins: {now: t0}
    mark: {r2.t0: {text: "KEEPALIVE (last one)", tone: ok}, r1.t0: {text: KEEPALIVE, tone: ok}, hold.t0: {text: "reset to 9 s", tone: ok}}
  - caption: "3 s later r1 sends its next KEEPALIVE. Nothing comes back, not even a TCP acknowledgment: r2 has gone silent, but the link is still up, so nothing tells r1."
    pins: {now: t3}
    mark: {r2.t3: {text: nothing, tone: muted}, r1.t3: {text: "KEEPALIVE, no reply", tone: warn}, hold.t3: {text: running, tone: warn}}
  - caption: "TCP keeps resending r1's unanswered KEEPALIVE, five times in all. Still nothing from r2."
    pins: {now: t6}
    mark: {r2.t6: {text: nothing, tone: muted}, r1.t6: {text: "TCP resends it", tone: warn}, hold.t6: {text: running, tone: warn}}
  - caption: "9.0 s after the last word from r2, r1's hold timer runs out. r1 sends NOTIFICATION code 4, Hold Timer Expired, resets the connection and starts dialing again."
    pins: {now: t9}
    mark: {r2.t9: {text: nothing, tone: muted}, r1.t9: {text: "NOTIFICATION 4", tone: bad}, hold.t9: {text: expired, tone: bad}}
```

What if two neighbors disagree on the timers? Each router puts its own Hold Time in its `OPEN`, and both adopt the smaller one (RFC 4271 §4.2). If `r1` proposes `9` seconds and `r2` proposes `90`, both use `9` seconds and send a `KEEPALIVE` every `3` (`9 / 3`).
<!-- /only -->
<!-- only: frr -->
What if two neighbors disagree on the timers? Each router puts its own Hold Time in its `OPEN`, and both adopt the smaller one (RFC 4271 §4.2). If `r1` proposes `9` seconds and `r2` proposes `180`, both use `9` seconds and send a `KEEPALIVE` every `3` (`9 / 3`).
<!-- /only -->

Step through the negotiation with the values this lab uses:

<!-- only: srl -->
```show
title: Two Hold Times, one agreed value
text: Task 1 as we captured it on r1 e1-1. r1 proposes 9 seconds, r2 proposes 90, and both settle on the smaller.
simplifies: The SYNs, TCP acknowledgments and the second connection that r1 closed are left out; times count from r1's NOTIFICATION.
scene:
  type: ladder
  from: "bgp-ebgp-fundamentals-timers-liveness, Task 1, capture on r1 e1-1 and timers state on both"
  parties: [{r1: "r1 (3 s / 9 s)"}, {r2: "r2 (30 s / 90 s)"}]
tables:
  "Timers in use":
    columns: [router, configured, negotiated hold, keepalive]
    rows:
      - [r1, "30 / 90", "90", "30"]
      - [r2, "30 / 90", "90", "30"]
simulate:
  - caption: "Before Task 1 both routers run SR Linux's defaults: keepalive 30 s, hold time 90 s. You commit 3 / 9 on r1, and r1 resets the session to use them."
    tables: {"Timers in use": {set: [[r1, "3 / 9", "90", "30"]]}}
    send: [{from: r1, to: r2, label: "reset: config changed (6/6)", time: "0 ms", color: "#c92a2a"}]
  - caption: "A new connection, and each router sends an OPEN with its own configured hold time: r2 proposes 90 s, r1 proposes 9 s."
    send:
      - {from: r2, to: r1, label: "OPEN: hold 90 s", time: "+8.3 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65002", Hold time: 90 s, BGP ID: 10.255.0.2}, tag: [Hold time]}
      - {from: r1, to: r2, label: "OPEN: hold 9 s", time: "+12.0 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Hold time: 9 s, BGP ID: 10.255.0.1}, new: [Hold time], tag: [Hold time]}
  - caption: "Each takes the smaller value, 9 s, and a KEEPALIVE each way confirms the OPENs. r2's configuration still says 90; only the negotiated value changed."
    send:
      - {from: r2, to: r1, label: "KEEPALIVE: agreed", time: "+14.2 ms", color: "#2b8a3e"}
      - {from: r1, to: r2, label: "KEEPALIVE: agreed", time: "+22.7 ms", color: "#2b8a3e"}
    tables: {"Timers in use": {set: [[r1, "3 / 9", "9", "3"], [r2, "30 / 90", "9", "3"]]}}
  - caption: "Both now send a KEEPALIVE every 3 s, a third of 9. r2 scaled its own interval down without any change to its configuration."
    send:
      - {from: r2, to: r1, label: "KEEPALIVE: still here", time: "+3.0 s", color: "#2b8a3e"}
      - {from: r1, to: r2, label: "KEEPALIVE: still here", time: "+3.0 s", color: "#2b8a3e"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Two Hold Times, one agreed value
text: Simulated. r1 proposes 9 seconds, r2 proposes 180, and both settle on the smaller.
tables:
  "Timers in use":
    columns: [router, configured, negotiated hold, keepalive]
    rows:
      - [r1, "3 / 9", "-", "-"]
      - [r2, "60 / 180", "-", "-"]
simulate:
  - caption: After clear bgp, r1 opens a new session and sends an OPEN proposing Hold Time 9.
    send: [{from: r1, to: r2, label: "OPEN hold 9", color: "#1c7ed6"}]
  - caption: r2 sends its own OPEN proposing its configured 180.
    send: [{from: r2, to: r1, label: "OPEN hold 180", color: "#1c7ed6"}]
  - caption: Each side takes the smaller of the two, 9 seconds, and sends KEEPALIVEs every third of that, 3 seconds. r2's configuration still says 180; only the negotiated value changed.
    send:
      - {from: r1, to: r2, label: KEEPALIVE, color: "#2b8a3e"}
      - {from: r2, to: r1, label: KEEPALIVE, color: "#2b8a3e"}
    tables: {"Timers in use": {set: [[r1, "3 / 9", "9", "3"], [r2, "60 / 180", "9", "3"]]}}
```
<!-- /only -->

Once the session is back up, both sides keep it alive on the negotiated interval:

<!-- only: srl -->
```show
title: KEEPALIVE on its negotiated interval
text: After Task 1 lowers r1's timers to 3 s / 9 s, Live mode animates real 19-byte KEEPALIVE messages crossing r1–r2 every 3 seconds.
live: {link: "r1:e1-1", filter: "tcp port 179", match: KEEPALIVE, label: "KEEPALIVE", color: "#1c7ed6"}
simulate:
  - caption: r1 sends a 19-byte KEEPALIVE, just the BGP header with no data. r2 resets its hold timer for r1 to the negotiated 9 s.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6", pdu: {proto: BGP KEEPALIVE, Source IP: 10.0.12.0, Destination IP: 10.0.12.1, Length: 19 bytes}}
  - caption: r2 sends its own KEEPALIVE every 3 s too, though its configuration still says 30 / 90, because it scaled its interval down to a third of the negotiated 9 s. r1 resets its timer for r2.
    send:
      - {from: r2, to: r1, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6", pdu: {proto: BGP KEEPALIVE, Source IP: 10.0.12.1, Destination IP: 10.0.12.0, Length: 19 bytes}}
  - caption: "This repeats every 3 s in both directions. A timer reaches 0 only if nothing arrives for 9 s: one lost KEEPALIVE does no harm, but after two in a row the third is due just as the timer runs out. At 0, that router sends a NOTIFICATION (Hold Timer Expired) and closes the session."
    send:
      - {from: r1, to: r2, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6", at: 0.6}
```
<!-- /only -->
<!-- only: frr -->
```show
title: KEEPALIVE on its negotiated interval
text: After Task 1 lowers r1's timers to 3 s / 9 s, Live mode animates real 19-byte KEEPALIVE messages crossing r1–r2 every 3 seconds.
live: {link: "r1:eth1", filter: "tcp port 179", match: KEEPALIVE, label: "KEEPALIVE", color: "#1c7ed6"}
tables:
  "Hold timer (seconds left)":
    columns: [router, for its peer]
    rows:
      - [r1, "9"]
      - [r2, "9"]
simulate:
  - caption: r1 sends a 19-byte KEEPALIVE, just the BGP header with no data. r2 resets its hold timer for r1 to the negotiated 9 s.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6", pdu: {proto: BGP KEEPALIVE, Source IP: 10.0.12.0, Destination IP: 10.0.12.1, Length: 19 bytes}}
    tables: {"Hold timer (seconds left)": {set: [[r1, "7.5"], [r2, "9"]]}}
  - caption: r2 sends its own KEEPALIVE every 3 s too, though its configuration still says 60 / 180, because it scaled its interval down to a third of the negotiated 9 s. r1 resets its timer for r2.
    send:
      - {from: r2, to: r1, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6", pdu: {proto: BGP KEEPALIVE, Source IP: 10.0.12.1, Destination IP: 10.0.12.0, Length: 19 bytes}}
    tables: {"Hold timer (seconds left)": {set: [[r1, "9"], [r2, "7.5"]]}}
  - caption: "This repeats every 3 s in both directions. A timer reaches 0 only if nothing arrives for 9 s: one lost KEEPALIVE does no harm, but after two in a row the third is due just as the timer runs out. At 0, that router sends a NOTIFICATION (Hold Timer Expired) and closes the session."
    send:
      - {from: r1, to: r2, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6", at: 0.6}
    tables: {"Hold timer (seconds left)": {set: [[r1, "9"], [r2, "9"]]}}
```
<!-- /only -->

<!-- only: srl -->
**Predict:** You'll lower the timers **only on `r1`** (to `3` s / `9` s) and commit. The running session agreed on `90` s in its `OPEN`s, and timers travel only in the `OPEN`. What has to happen to the session before either router can use `9` s, and will you have to do it by hand?
<!-- /only -->
<!-- only: frr -->
**Predict:** Task 1 lowers the timers **only on `r1`** (to `3` s / `9` s), then runs `clear bgp`. Timers travel only in the `OPEN`. If you left out the `clear bgp` line, what hold time would the running session use, and for how long?
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `r1` only, lower the `ebgp` peer-group timers to `keepalive-interval 3` and `hold-time 9`:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `r1` only, lower the `ebgp` peer-group timers to keepalive `3` s and hold time `9` s, then reset the session so `r1` sends a new `OPEN`:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols bgp group ebgp timers keepalive-interval 3 hold-time 9
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router bgp 65001
 neighbor ebgp timers 3 9
end
clear bgp 10.0.12.1
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    # timers bgp sets the timers for every neighbor
    router bgp 65001
     timers bgp 3 9
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-basic-net-0.html
junos:
  cmd: |
    # Junos sets only the hold time; keepalive is one third of it
    set protocols bgp group ebgp hold-time 9
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/hold-time-edit-protocols-bgp.html
sros:
  cmd: |
    /configure router "Base" bgp group "ebgp" keepalive 3
    /configure router "Base" bgp group "ebgp" hold-time seconds 9
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/bgp.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    router bgp 65001
     neighbor 10.0.12.1 timers 3 9
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-m1.html
junos:
  cmd: |
    # keepalive is not set on its own: it is one third of the hold time
    set protocols bgp group ebgp hold-time 9
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/hold-time-edit-protocols-bgp.html
sros:
  cmd: |
    # keepalive: the lower of one third of the hold time and the keepalive value
    config router bgp group "ebgp"
        hold-time 9
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/bgp-unicast-routing-protocols.html
```
<!-- /only -->

<!-- only: srl -->
Wait a few seconds for the session to re-establish, then inspect `timers` on `r2` (the side you did **not** change):
<!-- /only -->
<!-- only: frr -->
Wait a few seconds for the session to re-establish, then inspect the timers on `r2` (the side you did **not** change):
<!-- /only -->

<!-- only: srl -->
```on:r2
info from state network-instance default protocols bgp neighbor 10.0.12.0 timers
```
<!-- /only -->
<!-- only: frr -->
```on:r2
show bgp neighbors 10.0.12.0
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show ip bgp ipv4 unicast neighbors 10.0.12.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.12.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-peering-sessions.html
sros:
  cmd: show router bgp neighbor 10.0.12.0
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1224-ebgp-def-reject-policy-md-cli.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.12.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.12.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-bgp-neighbor.html
sros:
  cmd: show router bgp neighbor 10.0.12.0
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```
<!-- /only -->

<!-- only: srl -->
`r2` still has its configured `hold-time 90` and `keepalive-interval 30`, yet its negotiated values dropped to match `r1`:
<!-- /only -->
<!-- only: frr -->
`r2` still has its configured `180` s hold time and `60` s keepalive, yet the values in use dropped to match `r1`:
<!-- /only -->

<!-- only: srl -->
```text
    connect-retry 120
    hold-time 90
    keepalive-interval 30
    minimum-advertisement-interval 5
    prefix-limit-restart-timer 0
    negotiated-hold-time 9
    negotiated-keepalive-interval 3
```
<!-- /only -->
<!-- only: frr -->
```text
  BGP state = Established, up for 00:00:07
  Hold time is 9 seconds, keepalive interval is 3 seconds
  Configured hold time is 180 seconds, keepalive interval is 60 seconds
  Minimum time between advertisement runs is 0 seconds
  Connections established 2; dropped 1
…
BGP Connect Retry Timer in Seconds: 30
```
<!-- /only -->

<!-- only: srl -->
Every field in `timers` has its own job:
<!-- /only -->
<!-- only: frr -->
Every timer line has its own job:
<!-- /only -->

<!-- only: srl -->
| Field | Value | What it is |
|---|---|---|
| `connect-retry` | `120` s | how long BGP waits in `Active` before retrying a failed TCP connection |
| `hold-time`, `keepalive-interval` | `90` s, `30` s | `r2`'s own configured values |
| `minimum-advertisement-interval` | `5` s | the Minimum Route Advertisement Interval (MRAI), which paces outbound updates |
| `prefix-limit-restart-timer` | `0` (disabled) | automatic restart after a max-prefix teardown |
| `negotiated-hold-time`, `negotiated-keepalive-interval` | `9` s, `3` s | the live values agreed in `OPEN` |
<!-- /only -->
<!-- only: frr -->
| Line | What it is |
|---|---|
| `Hold time is 9 seconds, keepalive interval is 3 seconds` | the live values agreed in `OPEN` |
| `Configured hold time is 180 seconds, keepalive interval is 60 seconds` | `r2`'s own settings, untouched |
| `Minimum time between advertisement runs` | the Minimum Route Advertisement Interval (MRAI), which paces outbound updates (`0` s for eBGP on FRR) |
| `Connections established 2; dropped 1` | the reset you just caused |
| `BGP Connect Retry Timer` | how long BGP waits in `Active` before retrying a failed TCP connection (`30` s here) |
<!-- /only -->

Click **▶ Live** on the **Show in action** card above (or open **Capture** on `r1–r2` with the **BGP** preset) and watch both `r1` and `r2` transmit `KEEPALIVE` messages every 3 seconds.

### What happened

<!-- only: srl -->
Committing a timer change on SR Linux reset the session automatically, so `r1` could send a fresh `OPEN` carrying `Hold Time: 9`. `r2` compared its local `90` with `r1`'s `9` and picked `min(90, 9) = 9` (RFC 4271 §4.2). It then scaled its own `negotiated-keepalive-interval` down to `9 / 3 = 3` seconds, so its keepalives arrive fast enough to satisfy `r1`.
<!-- /only -->
<!-- only: frr -->
`clear bgp 10.0.12.1` closed the session with a `NOTIFICATION` (Cease). The new session began with a fresh `OPEN` from `r1` carrying `Hold Time: 9`. `r2` compared its local `180` with `r1`'s `9` and picked `min(180, 9) = 9` (RFC 4271 §4.2). It then scaled its own keepalive interval down to `9 / 3 = 3` seconds, so its keepalives arrive fast enough to satisfy `r1`.

Without the clear, the old session would have kept its old `180` s hold time indefinitely: FRR keeps an established session running when you change its timers.
<!-- /only -->

<details class="deeper"><summary>Going deeper: KEEPALIVE wire format, Hold Time rules, and vendor defaults</summary>

A `KEEPALIVE` is the smallest BGP message: exactly **19 bytes** (the 16-byte `0xff` marker, 2-byte length `19`, and 1-byte message type `4`, with no payload).

RFC 4271 §4.2 forbids Hold Times of `1` or `2` seconds: the proposed value must be either `0` (disabling keepalives completely) or at least `3` seconds. If the timer expires with no `KEEPALIVE` or `UPDATE` received, the speaker sends `NOTIFICATION` Hold Timer Expired (error code `4`) and closes the session.

<!-- only: srl -->
**Implementation notes (SR Linux vs FRR):** RFC 4271 §10 suggests a 90 s Hold Time (30 s Keepalive) and 120 s ConnectRetry. SR Linux 25.10 matches those defaults (`90 / 30 / 120`), while FRR `traditional` defaults to `180 / 60` (and `datacenter` to `9 / 3`). Changing `timers` on SR Linux automatically resets the peer to renegotiate `OPEN`, whereas FRR keeps the existing session up until you clear it.
<!-- /only -->
<!-- only: frr -->
**Implementation notes (FRR and other routers):** RFC 4271 §10 suggests a 90 s Hold Time (30 s Keepalive) and 120 s ConnectRetry. FRR `traditional` uses `180 / 60` (and `datacenter` `9 / 3`); SR Linux uses `90 / 30`. FRR keeps an existing session up when you change its timers until you clear it; SR Linux resets the peer by itself when you commit the change.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: timer arithmetic, jitter and how fast a failure is really detected</summary>

**Detection time is the hold time, not the keepalive.** The keepalive interval only sets how much
slack there is. With 3 s / 9 s, a peer that dies right after sending a `KEEPALIVE` is declared dead
9 s later; one that dies just before its next `KEEPALIVE` was due is declared dead about 6 s after
it died, which is still 9 s after the last one arrived.

Either way the receiver waits out the full hold timer from the last message
it heard, so the worst case is the negotiated hold time.

**Then the real outage starts.** Declaring the peer dead is only the first step. The router then
removes every route from that peer, runs best path again for each affected prefix, updates the
forwarding table, and sends withdrawals or new best paths to its own peers, each paced by the
MRAI. With a full Internet table that can take many seconds
on its own, which is why the hold time is rarely the only number that matters.

**Jitter.** RFC 4271 §10 asks routers to apply a random factor between 0.75 and 1.0 to the
keepalive and other periodic timers, so that hundreds of sessions configured identically don't all
fire in the same instant. On a router that applies it, keepalives in a capture are a little closer together
than the nominal interval: a "3 s" keepalive arrives every 2.25 to 3 s.

**Limits.** A router must not send `KEEPALIVE`s more often than once a second (RFC 4271 §4.4), and
the hold time must be 0 or at least 3 s; a peer proposing 1 or 2 s is refused with `NOTIFICATION`
2/6 (Unacceptable Hold Time). While a session is still in OpenSent the hold timer runs at a "large"
value, 4 minutes suggested, because the peer's proposal hasn't arrived yet.

**The keepalive interval is never negotiated.** It isn't in the `OPEN` at all. Each router picks its
own: the configured value if that is no more than a third of the negotiated hold time, otherwise a
third of it (the rule FRR's source and SR Linux's data model both describe; RFC 4271 §4.4 only calls
<!-- only: srl -->
a third "reasonable"). SR Linux shows the live values as `negotiated-hold-time` and `negotiated-keepalive-interval`; the configured ones never change on their own.
<!-- /only -->
<!-- only: frr -->
a third "reasonable"). FRR shows the live values on the `Hold time is …` line and your settings on the `Configured hold time is …` line; only a session reset moves one to the other.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: why operators don't just shrink BGP timers</summary>

It is tempting to set 1 s / 3 s everywhere. In production that tends to cause the very outages it
was meant to shorten:

- **The BGP process is busy exactly when it matters.** `KEEPALIVE`s are produced and consumed by the
  BGP process itself. During a big convergence event (a transit link fails and a full table of routes
  must be withdrawn and re-chosen) that process is busiest, keepalives queue behind `UPDATE`s, and a
  tight hold timer expires on a perfectly healthy peer. The session reset causes another wave of
  updates, and the outage feeds itself.
- **Every session pays.** A router with 500 peers at 1 s keepalives sends and receives 1,000
  messages a second just to stay alive.
- **Detection belongs in Bidirectional Forwarding Detection (BFD).** BFD (RFC 5880) runs in a
  separate, lightweight process or in hardware, sends tiny packets at an interval you
  configure (FRR defaults to 300 ms; how low you can safely go depends on whether the platform runs BFD in software or hardware), and tells BGP
  "the path is gone". BGP keeps relaxed timers for the case where the peer's BGP process hangs but
  forwarding is fine. `bgp-convergence-bfd` builds this.

**The opposite failure: the peer that stops reading.** The hold timer only catches a peer that
stops *sending*. If a peer keeps sending `KEEPALIVE`s but stops *reading* (its process is wedged,
its TCP receive window stays at zero), your router can't deliver anything, yet its hold timer is
happy. The session stays up forever while routes go stale, producing so-called **zombie routes**.

RFC 9687 (2024) adds a **Send Hold Timer**: if a router can't send anything to a peer for a long
time (at least 8 minutes, and at least twice the hold time), it drops the session with a new
`NOTIFICATION` code 8.

**Hold time 0.** The negotiated hold time is the lower of the two proposals, so if one router
proposes 0 and the other accepts it, neither sends keepalives and there is no hold timer; the
session lives as long as TCP does. RFC 4271 §4.2 lets a router reject a connection because of the
proposed hold time, which is how a router can refuse 0 on sessions where a silently dead peer must
be noticed.

<!-- only: frr -->
FRR has a minimum hold time setting for this. It is off by default; once set, a peer that
proposes less, zero included, is refused with Unacceptable Hold Time (FRR source, bgp_packet.c).

<!-- /only -->
</details>

<!-- only: srl -->
```quiz
question: "You set `r1` to 3 s / 9 s and left `r2` at 30 s / 90 s. How often does `r2` now send KEEPALIVEs?"
choices:
  - text: "Every 30 seconds, its configured interval"
    why: "Then `r1` would wait 9 seconds, hear nothing, and drop the session. `r2` scales its interval to the negotiated Hold Time."
  - text: "Every 3 seconds"
    correct: true
    why: "Both sides adopt the smaller Hold Time, 9 s, and send KEEPALIVEs at a third of it, so `negotiated-keepalive-interval` is 3."
  - text: "It doesn't: the session stays down because the timers disagree"
    why: "Timer disagreement never blocks BGP. RFC 4271 picks the smaller Hold Time and the session comes up."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "You set `r1` to 3 s / 9 s and left `r2` at 60 s / 180 s. How often does `r2` now send KEEPALIVEs?"
choices:
  - text: "Every 60 seconds, its configured interval"
    why: "Then `r1` would wait 9 seconds, hear nothing, and drop the session. `r2` scales its interval to the negotiated Hold Time."
  - text: "Every 3 seconds"
    correct: true
    why: "Both sides adopt the smaller Hold Time, 9 s, and send KEEPALIVEs at a third of it, so `show bgp neighbors` reports a keepalive interval of 3."
  - text: "It doesn't: the session stays down because the timers disagree"
    why: "Timer disagreement never blocks BGP. RFC 4271 picks the smaller Hold Time and the session comes up."
```
<!-- /only -->

```quiz
question: "Why does BGP need its own KEEPALIVEs when TCP already resends lost data?"
choices:
  - text: "TCP only notices a dead peer when it has data to send, so a quiet session could hide a failure forever"
    correct: true
    why: "An idle TCP connection sends nothing. KEEPALIVEs give the session regular traffic, and the Hold Time turns silence into a clear failure."
  - text: "KEEPALIVEs carry route updates in small pieces"
    why: "KEEPALIVEs are 19 bytes with no payload. Routes travel only in UPDATE messages, which also reset the Hold Time."
  - text: "TCP can't carry BGP once the session is Established"
    why: "Every BGP message, KEEPALIVEs included, rides on the same TCP connection to port 179 for the life of the session."
```

<!-- only: srl -->
```quiz
question: "With a negotiated Hold Time of 9 s, `r1` hears nothing at all from `r2` for 10 seconds. What does `r1` do?"
choices:
  - text: "Keeps the session and its routes until TCP reports an error"
    why: "That's the very failure the Hold Time exists to catch: an idle TCP connection may never report anything."
  - text: "Sends NOTIFICATION Hold Timer Expired, closes the session and removes `r2`'s routes"
    correct: true
    why: "Nine seconds without a KEEPALIVE or UPDATE means the peer is presumed dead, so its routes can't be trusted any more."
  - text: "Doubles its Hold Time to give `r2` another chance"
    why: "The Hold Time is fixed when the session opens. It only changes if the session is reset and a new OPEN negotiates a new value."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "With a negotiated Hold Time of 9 s, `r1` hears nothing at all from `r2` for 10 seconds. What does `r1` do?"
choices:
  - text: "Keeps the session and its routes until TCP reports an error"
    why: "That's the very failure the Hold Time exists to catch: an idle TCP connection may never report anything."
  - text: "Sends NOTIFICATION Hold Timer Expired, closes the session and removes `r2`'s routes"
    correct: true
    why: "Nine seconds without a KEEPALIVE or UPDATE means the peer is presumed dead, so its routes can't be trusted any more."
  - text: "Doubles its Hold Time to give `r2` another chance"
    why: "The Hold Time is fixed when the session opens. It only changes if the session is reset (as `clear bgp` did) and a new OPEN negotiates a new value."
```
<!-- /only -->

<!-- only: srl -->
## Explore: the reset and the new timers as a ladder
<!-- /only -->
<!-- only: frr -->
## Explore: watch the hold timer run out
<!-- /only -->

The lab records every link, and the viewer draws each BGP connection as a ladder. On the lab page,
click **⛶ Open the viewer**; it opens on its **Experiments** tab, with the newest connection picked.

<!-- only: srl -->
Timers are only exchanged in the `OPEN`, so a running session can't pick up new ones: the session
has to restart. SR Linux does that for you at `commit`, and it says why in the `NOTIFICATION`: error
code 6 (Cease), subcode 6, **Other Configuration Change** (RFC 4486 §3, §4). Step through the
ladder you are about to read:
<!-- /only -->
<!-- only: frr -->
The drop rule in step 2 is one-sided on purpose. It throws away what *arrives* at `r2` on port 179,
but `r2`'s own `KEEPALIVE`s still leave and still reach `r1`. So `r1` keeps hearing `r2` and its hold
timer keeps restarting, while `r2` hears nothing and its hold timer runs down. Only one router can
notice, and it is the one that sends the `NOTIFICATION`: error code 4, Hold Timer Expired, with no
subcode (RFC 4271 §4.5, §6.5). Step through it before you run it:
<!-- /only -->

<!-- only: srl -->
```show
title: Committing new timers resets and renegotiates the session
text: What the viewer draws for Task 1's commit, from our capture on r1 e1-1. Your timings will differ.
simplifies: TCP acknowledgments are left out; times count from r1's NOTIFICATION.
scene:
  type: ladder
  from: "bgp-ebgp-fundamentals-timers-liveness, Task 1 commit, capture on r1 e1-1"
  parties: [{r1: "r1 (10.255.0.1)"}, {r2: "r2 (10.255.0.2)"}]
start: {mark: {r1: {text: "up, hold 90 s", tone: ok}, r2: {text: "up, hold 90 s", tone: ok}}}
simulate:
  - caption: "You commit keepalive 3 s and hold time 9 s on r1. Timers travel only in the OPEN, so SR Linux resets the session itself: NOTIFICATION code 6 (Cease), subcode 6 (Other Configuration Change). r2 closes its end at once."
    send: [{from: r1, to: r2, label: "reset: config changed (NOTIF 6/6)", time: "0 ms", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 6 (Other Config Change)}}]
    mark: {r1: {text: "down (Idle)", tone: muted}, r2: {text: "down (Idle)", tone: muted}}
  - caption: "Both dial again within 7 ms: r2 at +3.9 ms, r1 at +10.8 ms. Two connections open, as in the fsm-session lab."
    send:
      - {from: r2, to: r1, label: "SYN: r2's connection", time: "+3.9 ms", color: "#1c7ed6"}
      - {from: r1, to: r2, label: "SYN: r1's connection", time: "+10.8 ms", color: "#1c7ed6"}
  - caption: "On r2's connection each router sends an OPEN with its own hold time: 90 s from r2, 9 s from r1. Neither is wrong; 0 or at least 3 s is valid."
    send:
      - {from: r2, to: r1, label: "OPEN: hold 90 s", time: "+8.3 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65002", Hold time: 90 s, BGP ID: 10.255.0.2}}
      - {from: r1, to: r2, label: "OPEN: hold 9 s", time: "+12.0 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Hold time: 9 s, BGP ID: 10.255.0.1}, new: [Hold time]}
    mark: {r1: {text: "OPENs crossed", tone: info}, r2: {text: "OPENs crossed", tone: info}}
  - caption: "r2's OPEN also arrives on r1's connection, so r1 closes the one it opened (the higher BGP Identifier, r2's, keeps its own). A KEEPALIVE each way: Established, both on 9 s."
    send:
      - {from: r2, to: r1, label: "KEEPALIVE: agreed", time: "+14.2 ms", color: "#2b8a3e"}
      - {from: r1, to: r2, label: "FIN: r1 drops its own connection", time: "+22.7 ms", color: "#868e96"}
      - {from: r1, to: r2, label: "KEEPALIVE: agreed", time: "+22.7 ms", color: "#2b8a3e"}
    mark: {r1: {text: "up, hold 9 s", tone: ok}, r2: {text: "up, hold 9 s", tone: ok}}
  - caption: "From then on each router sends a KEEPALIVE every 3 s, a third of 9. One lost KEEPALIVE does no harm; after two in a row, the next is due just as the peer's hold timer runs out."
    send:
      - {from: r2, to: r1, label: "KEEPALIVE: still here", time: "+3.0 s", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
      - {from: r1, to: r2, label: "KEEPALIVE: still here", time: "+3.0 s", color: "#2b8a3e"}
      - {from: r1, to: r2, label: "KEEPALIVE: still here", time: "+5.9 s", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "KEEPALIVE: still here", time: "+6.0 s", color: "#2b8a3e"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: One deaf router, one hold timer running out
text: Simulated from RFC 4271 §6.5 and §8; your timings will differ.
start:
  ports: {r1:eth1: {text: Established, tone: ok}, r2:eth1: {text: Established, tone: ok}}
simulate:
  - caption: After Task 1 the negotiated hold time is 9 s, so each router sends a KEEPALIVE every 3 s. Every KEEPALIVE that arrives restarts the receiver's 9-second hold timer.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
      - {from: r2, to: r1, label: "KEEPALIVE", color: "#2b8a3e", at: 0.3, pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
    ports: {r1:eth1: {text: hold 9 s, tone: ok}, r2:eth1: {text: hold 9 s, tone: ok}}
  - caption: The nft rule goes in on r2. r1's KEEPALIVEs still cross the link, and the capture still records them, but r2 drops them on arrival, before TCP or BGP sees them. r2's hold timer starts counting down.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE (dropped)", color: "#c92a2a"}
      - {from: r2, to: r1, label: "KEEPALIVE", color: "#2b8a3e", at: 0.3}
    ports: {r1:eth1: {text: hold 9 s, tone: ok}, r2:eth1: {text: hold running down, tone: warn}}
  - caption: r2's own KEEPALIVEs keep arriving at r1, so r1 sees nothing wrong. The two routers now disagree about the session, and nothing at the link or interface level shows it.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE (dropped)", color: "#c92a2a"}
      - {from: r2, to: r1, label: "KEEPALIVE", color: "#2b8a3e", at: 0.3}
  - caption: Nine seconds after the last KEEPALIVE r2 really received, its hold timer reaches zero. r2 sends NOTIFICATION code 4 (Hold Timer Expired), closes the connection and goes to Idle. The NOTIFICATION leaves r2 unfiltered, so r1 receives it and goes to Idle too.
    send:
      - {from: r2, to: r1, label: "NOTIFICATION 4/0", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 4 (Hold Timer Expired), Subcode: 0}}
    ports: {r1:eth1: {text: Idle, tone: bad}, r2:eth1: {text: Idle, tone: bad}}
  - caption: Both routers close the TCP connection with FINs, but r2 still drops every segment with port 179 that arrives, so r1's FIN and acknowledgments never get through and TCP keeps resending. When you delete the table, a fresh TCP connection and OPEN exchange bring the session back.
    send:
      - {from: r2, to: r1, label: "FIN", color: "#868e96"}
      - {from: r1, to: r2, label: "FIN (dropped, resent)", color: "#868e96", at: 0.3}
```
<!-- /only -->

<!-- only: srl -->
1. Pick the connection that was up before Task 1 (the list is newest last). It ends with a
   `NOTIFICATION` from `r1`: **Cease: other configuration change**. That is SR Linux resetting the
   peer by itself when you committed the new timers. If the list no longer reaches back that far,
   commit any timer change on `r1` and put it back, and watch it happen.
<!-- /only -->
<!-- only: frr -->
1. After Task 1, the newest connection is the one your `clear bgp` opened. Its two `OPEN`s carry
   different hold times, `r1`'s **hold 9 s** and `r2`'s **hold 180 s**, and the pill above the ladder
   says **hold time 9 s**: the smaller one, as both routers agreed. Below the End-of-RIB `UPDATE`s, a
   `KEEPALIVE` goes each way every 3 seconds.
<!-- /only -->

<!-- only: srl -->
2. Pick the newest connection, the one whose pill says **Established**. Its two `OPEN`s carry
   different hold times, `r1`'s **hold 9 s** and `r2`'s **hold 90 s**, and the pill says **hold time
   9 s**: the smaller one, which both routers use. Below the End-of-RIB `UPDATE`s, a `KEEPALIVE` goes
   each way every 3 seconds; click one and the right-hand side says how long it was since that
   router's previous one. In our runs that was 2.90 to 3.01 s; it varies a little from message to message.
<!-- /only -->
<!-- only: frr -->
2. Now make `r2` deaf to BGP without taking anything down. This drops every TCP segment to or from
   port 179 as it arrives at `r2`; the link, `r2`'s interfaces and `r2`'s own sending are untouched:
<!-- /only -->

<!-- only: srl -->
3. You may also see a connection opened at the same moment that is **closed** with no session on it.
   Both routers tried at once, and `r1` closed the one it had opened when `r2`'s `OPEN` arrived:
   `r2`'s BGP identifier is the higher, so its connection is kept (RFC 4271 §6.8). In both of the
   resets we recorded this happened; whether it does depends on timing.
<!-- /only -->
<!-- only: frr -->
   ```bash on:r2
   nft add table inet lab
   nft add chain inet lab in '{ type filter hook input priority 0; }'
   nft add rule inet lab in tcp dport 179 drop
   nft add rule inet lab in tcp sport 179 drop
   ```

   Watch the ladder. `r1`'s `KEEPALIVE`s are still recorded on the link, but `r2` throws them away
   on arrival.

   Within 9 seconds, `r2` sends **NOTIFICATION · Hold timer expired** and both lanes say
   **Idle**. Click it, note its time, and find the last `KEEPALIVE` from `r1` sent 9 s or more
   before it: that is the last one `r2` heard.

   In our two runs the NOTIFICATION came 7.6 and 9.0 s
   after the drop rule went in. Anything from 6 to 9 s is expected, depending on how long ago the last
   `KEEPALIVE` arrived. The `TCP FIN`s after it repeat: TCP sends them again while `r2` is still
   dropping `r1`'s segments.

3. Take the rule away, and the session comes back by itself:

   ```bash on:r2
   nft delete table inet lab
   ```

   A new connection appears in the list and reaches **Established** within a few seconds.
<!-- /only -->

## Summary

- An idle TCP connection sends nothing, so it can hide a dead peer. BGP checks for itself with the Hold Time and the Keepalive Interval.
- Each router proposes its Hold Time in the OPEN, and both use the smaller value. It must be 0 or at least 3 seconds.
- The Keepalive Interval is never sent. Each router sends at its own interval, at most a third of the agreed Hold Time.
- Any KEEPALIVE or UPDATE restarts the countdown. If it reaches zero, the router sends NOTIFICATION code 4, closes the session and removes that peer's routes.
<!-- only: srl -->
- You changed the timers on r1 alone to 3 and 9 seconds. r2 kept its configured 30 and 90, but the values in use dropped to 3 and 9.
- Timers travel only in the OPEN, so a running session has to restart to use new ones. SR Linux resets the session by itself when you commit.
- In the ladder you read both proposals, 9 and 90 seconds, and then a KEEPALIVE each way every 3 seconds.
<!-- /only -->
<!-- only: frr -->
- You changed the timers on r1 alone to 3 and 9 seconds. r2 kept its configured 60 and 180, but the values in use dropped to 3 and 9.
- Timers travel only in the OPEN, so a running session has to restart to use new ones. FRR keeps the old session until you clear it.
- You made r2 deaf to BGP while the link stayed up. Its hold timer ran out within 9 seconds, and r2, the router that heard nothing, sent the NOTIFICATION.
<!-- /only -->
- Very short BGP timers can drop healthy sessions when the BGP process is busy. Fast detection is a job for BFD.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hold Time | The longest a router waits without a KEEPALIVE or UPDATE before it declares the peer dead | Concepts for this lab |
| Keepalive Interval | How often a router sends a KEEPALIVE; each router works it out for itself | Concepts for this lab |
| KEEPALIVE | The 19-byte BGP message that is only a header | Concepts for this lab |
| Negotiated Hold Time | The smaller of the two values proposed in the OPEN messages, used by both sides | Concepts for this lab |
| Hold Timer Expired | NOTIFICATION code 4, sent when the Hold Time runs out | Concepts for this lab |
| Jitter | A random factor that keeps many identical timers from firing at the same instant | What happened (Going deeper) |
| Bidirectional Forwarding Detection (BFD) | A separate, lightweight protocol that detects a dead path faster than BGP's own timers | What happened (Going deeper) |
| Send Hold Timer | The timer that drops a session when nothing can be sent to the peer for a long time | What happened (Going deeper) |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-ebgp-fundamentals-timers-liveness
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-ebgp-fundamentals-timers-liveness-frr
```
<!-- /only -->

## Security lens

- Because BGP adopts the smaller proposed Hold Time, a misconfigured or malicious peer can propose a Hold Time of `3` seconds (or `0` to disable keepalives entirely), increasing Central Processing Unit (CPU) churn or hiding dead sessions.
- Flooding the control plane during congestion can starve `KEEPALIVE` processing and knock down sessions with aggressive timers.
<!-- only: srl -->
- Notice it: check negotiated values with `info from state network-instance default protocols bgp neighbor 10.0.12.0 timers` and watch for Hold Timer Expired resets.
<!-- /only -->
<!-- only: frr -->
- Notice it: check the hold time in use with `show bgp neighbors 10.0.12.0` and watch `Last reset` for Hold Timer Expired.
<!-- /only -->
- Stop it: enforce a minimum acceptable Hold Time on external peers and use Control Plane Policing (CoPP) plus Bidirectional Forwarding Detection (BFD) instead of aggressive BGP timers.

## Further consideration

1. Why do operators usually leave BGP Hold Times at 30–90 seconds and pair BGP with BFD (`routing-bfd`) for sub-second failure detection, instead of shrinking BGP timers?
2. What happens if a peer proposes a Hold Time of `0` in its `OPEN` message, and why might an operator reject `0` on an Internet peering session?
3. Your hold time is 9 s, but withdrawing and re-advertising a full Internet table can take much longer than that. Which number really decides how long customers lose traffic when a peer dies, and what would you measure to find out?

## Reference

<!-- only: srl -->
- [RFC 4271 §4.2, §4.4, §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2): Hold Time negotiation and rules, the KEEPALIVE format and rate limit, suggested timer defaults, and jitter (Going deeper)
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): BGP `timers` and session renegotiation
- [FRR documentation, Basic Setup](https://docs.frrouting.org/en/latest/basic.html): the traditional and datacenter default timers (Going deeper)
- [RFC 4486 §3, §4](https://www.rfc-editor.org/rfc/rfc4486.html#section-3): Cease subcode 6, Other Configuration Change, sent when a configuration change resets a session
<!-- /only -->
<!-- only: frr -->
- [RFC 4271 §4.2, §4.4, §4.5, §6.5, §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2): Hold Time negotiation and rules, the KEEPALIVE format and rate limit, the Hold Timer Expired error (code 4) and what a speaker does when the hold timer runs out, suggested timer defaults, and jitter (Going deeper)
- [FRR documentation: BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor … timers`, `clear bgp` and the minimum hold time setting
- [FRR documentation, Basic Setup](https://docs.frrouting.org/en/latest/basic.html): the `traditional` and `datacenter` default timers
<!-- /only -->
- [RFC 4271 Appendix B](https://www.rfc-editor.org/rfc/rfc4271.html#appendix-B) and [RFC 1267 §8](https://www.rfc-editor.org/rfc/rfc1267.html#section-8): the hold time negotiated per connection since BGP-4, and the neighbor's value used in BGP-3 (Introduction)
- K. Lougheed and Y. Rekhter, ["A Border Gateway Protocol (BGP)"](https://www.rfc-editor.org/rfc/rfc1105.html), RFC 1105, June 1989, §2 and §3.6, and [RFC 1163](https://www.rfc-editor.org/rfc/rfc1163.html), June 1990, Appendix 2: keepalives and the hold time in the first BGP, no transport-protocol keepalives, a third of the hold time suggested, and the hold time moved from the header into the `OPEN` (Introduction)
- [RFC 9687 §4–6, §9](https://www.rfc-editor.org/rfc/rfc9687.html): the BGP Send Hold Timer, its default (the greater of 8 minutes or twice the hold time) and error code 8 (Going deeper)
<!-- only: srl -->
- [FRR source, bgpd/bgp_packet.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_packet.c) and [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): keepalive = the smaller of the configured value and a third of the hold time (Going deeper)
<!-- /only -->
<!-- only: frr -->
- [FRR source, bgpd/bgp_packet.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_packet.c) and [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): keepalive = the smaller of the configured value and a third of the hold time; FRR's check against the minimum hold time (Going deeper)
<!-- /only -->
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): 300 ms default intervals (Going deeper)
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): Bidirectional Forwarding Detection (Going deeper)
