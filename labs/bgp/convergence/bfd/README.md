# Sub-second failure detection with BFD for BGP

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol that runs between separately run networks, each an **Autonomous System (AS)**. Routers exchange routes over long-lived sessions and keep each route only as long as the neighbor that sent it is alive. `bgp-ebgp-fundamentals-fsm-session` tells the protocol's full story, and `bgp-primer` covers the basics.

**Why convergence matters.** After a failure, routers need time to agree on new paths again, and until they do, some traffic is lost. In 2000, Craig Labovitz and colleagues reported a two-year study that included fault-injection machines at major Internet exchange points and several hundred thousand injected routing faults. They found that inter-domain routers can take tens of minutes to reach a consistent view of the network after a fault ([Labovitz et al., 2000](http://conferences.sigcomm.org/sigcomm/2000/conf/paper/sigcomm2000-5-2.pdf)). Each lab in this series takes one part of that time, starting with the first: noticing that something broke.

**What BFD is.** Bidirectional Forwarding Detection (BFD) is a small protocol with one job: to check, many times a second, that packets still get through to a neighbor, and to tell routing protocols such as BGP at once when they don't ([Request for Comments (RFC) 5880](https://www.rfc-editor.org/rfc/rfc5880.html)).

**Where it came from.** Some links report a break by themselves: Synchronous Optical Network (SONET) hardware raises an alarm quickly. Ethernet has no such signal. Routing protocols then had only their own hellos, which at best took about a second to notice, and a second is a lot of lost data at gigabit rates. Those hellos also test the path between two routing processes. BFD's authors, Dave Katz and Dave Ward, aimed at the path between the two forwarding engines instead, with one method for any kind of link rather than one per protocol ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)). Their specification, RFC 5880, was published in June 2010.

**Where this lab fits.** This is the first of four labs in the scale and convergence series, the BGP module's last series before troubleshooting. Here you attach BFD to two customer sessions so a silent failure is noticed in under a second. The next labs keep the same network: `add-path` gives a router a second path in advance, `graceful-restart-mrai` keeps traffic flowing through a software restart and paces updates, and `route-flap-damping` holds back routes that keep changing.

## Before you start

<!-- only: srl -->
- `bgp-policy-communities-customer-signaling`: Border Gateway Protocol (BGP) policy and communities.
<!-- /only -->
<!-- only: frr -->
- `bgp-policy-communities-customer-signaling-frr`: Border Gateway Protocol (BGP) policy and communities.
<!-- /only -->
- `routing-bfd`: Bidirectional Forwarding Detection (BFD) control packets and detection timers.
- How an External BGP (eBGP) session starts and ends: the Hold Timer, KEEPALIVE messages, and the withdrawal of a lost neighbor's routes.
- What a route reflector does: it passes routes between the internal BGP routers of one network.

## Scenario

<!-- only: srl -->
Backbone **Autonomous System (AS) 65000** connects west Provider Edge (PE) `pe1` (Nokia SR Linux) to dual-homed Customer Edge (CE) `ce` (AS 65100, FRRouting (FRR)). It has two equal-cost exits, `pe2` (north) and `pe3` (south), and Route Reflector (RR) `rr1` (FRR) reflects routes between them. Everything is up and `h1` can ping `h2`. Yet if the `pe2–ce` path fails silently, `pe2` waits up to **180 seconds** for FRR's BGP Hold Timer to expire. Your job is to attach BFD to both External Border Gateway Protocol (eBGP) sessions, so a failure is noticed in under a second.
<!-- /only -->
<!-- only: frr -->
Backbone **Autonomous System (AS) 65000** connects west Provider Edge (PE) `pe1` to dual-homed Customer Edge (CE) `ce` (AS 65100). It has two equal-cost exits, `pe2` (north) and `pe3` (south), and Route Reflector (RR) `rr1` reflects routes between them. Every router runs FRRouting (FRR). Everything is up and `h1` can ping `h2`. Yet if the `pe2–ce` path fails silently, `pe2` waits up to **180 seconds** for FRR's BGP Hold Timer to expire. Your job is to attach BFD to both External Border Gateway Protocol (eBGP) sessions, so a failure is noticed in under a second.
<!-- /only -->

| Node | Platform | Role / AS | Customer eBGP link |
|---|---|---|---|
| `pe2` | FRR | North exit PE, AS 65000 | `eth3` `10.0.6.0/31` → `ce` (`10.0.6.1`) |
| `pe3` | FRR | South exit PE, AS 65000 | `eth3` `10.0.7.0/31` → `ce` (`10.0.7.1`) |
| `ce` | FRR | Dual-homed customer, AS 65100 | `eth1` `10.0.6.1/31` → `pe2`, `eth2` `10.0.7.1/31` → `pe3` |
| `h1`, `h2` | Host | Source / customer host | `192.168.1.10/24` → `pe1`, `192.168.2.10/24` → `ce` |

## Concepts for this lab

**The problem: a dead path that looks alive.** BGP learns that a neighbor is gone in one of two ways: the interface goes down, or the neighbor stops talking. On a direct fiber between two routers, a cut usually takes the port down, and BGP reacts at once. But many links pass through a box in the middle: an optical switch, a media converter, or the switch fabric of an Internet Exchange Point (IXP). There the port can stay lit while nothing gets through.

When the port stays up, BGP falls back on its Hold Timer. Every session sends small KEEPALIVE messages over its Transmission Control Protocol (TCP) connection. If nothing arrives for the hold time, the peer is declared dead. On FRR with `frr defaults traditional` that is `180` s. Request for Comments (RFC) 4271 §10 suggests `90` s, which Nokia SR Linux uses. Left to BGP alone, `pe2` keeps sending traffic for `ce` into a black hole (a path that silently loses every packet) for up to 3 minutes.

**Why not just shrink the Hold Timer to 1 second?** The BGP daemon (`bgpd` on FRR) is busy. It processes routing updates, runs policies and picks best paths. Asking it to also handle sub-second KEEPALIVEs would, in this lesson's reasoning, load the Central Processing Unit (CPU), and a burst of routes could delay a KEEPALIVE and tear down a healthy session. BGP's hold time also can't be set below 3 seconds (RFC 4271 §4.2), except to zero, which turns keepalives off.

**The fix: a separate heartbeat.** BFD (RFC 5880, used by routing protocols as RFC 5882 describes) does one job: check that packets still get through to a neighbor.

Think of a security guard checking a door every 300 milliseconds, instead of asking the busy building manager (BGP) to check it once a minute. BFD runs in its own lightweight daemon (`bfdd` on FRR) or, on production routers, in line-card hardware. Each side sends tiny 24-byte control packets over User Datagram Protocol (UDP) port `3784` (port `4784` for multihop sessions).

**Where the idea came from.** Ethernet doesn't report a break by itself, and routing protocols' own hellos took about a second at best to notice one. BFD was designed as one fast check for any kind of link, aimed at the forwarding path rather than at the routing process (the Introduction has the story).

**Only neighbors on the link may speak.** Single-hop BFD sends its packets with an Internet Protocol (IP) Time to Live (TTL) of `255`. It drops any packet that arrives with a lower TTL. A packet that crossed a router has a lower TTL. So an attacker off the link can't inject a spoofed `Down`. This is the Generalized TTL Security Mechanism (GTSM, RFC 5881 §5).

**How a session comes up.** BFD has four states (RFC 5880 §6.2): `AdminDown`, `Down`, `Init` and `Up`. Every packet carries the sender's state, so each side learns what the other one hears:

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: rx Down
  Init --> Up: rx Init or Up
  Down --> Up: rx Init
  Up --> Down: rx Down or timer expires
```

1. `pe2` starts in `Down` and sends `Down`.
2. `ce` receives `Down` and moves to `Init`.
3. `pe2` receives `Init` and moves to `Up`.
4. `ce` receives `Up` and moves to `Up`.

**How fast it notices.** Every BFD packet carries three timer values (TX is short for transmit, RX for receive):

- `Desired Min TX Interval`: how often I'd like to send.
- `Required Min RX Interval`: how often I can accept packets.
- `Detect Mult`: how many packets in a row may go missing.

FRR's defaults are `300 ms`, `300 ms` and `3`. Each side sends at the slower of its own wish and the other side's limit: `max(local_tx, remote_rx)`. The **detection time** is `max(local_rx, remote_tx) × remote_detect_mult`. Here that is `300 ms × 3 = 900 ms`, 200 times faster than FRR's `180 s` Hold Timer.

BFD runs in **asynchronous mode** by default: both routers send control packets all the time, at the negotiated interval. Each packet also echoes the other side's 32-bit number in its `Your Discriminator` field. So each side knows its own packets arrive, which catches a fiber cut in one direction only. Carrier sense alone misses that.

**What BGP does with it.** `neighbor 10.0.6.1 bfd` subscribes `bgpd` to `bfdd` for that peer (RFC 5882). Here is what happens when `pe2–ce` fails silently:

1. `ce`'s BFD packets stop arriving on `pe2:eth3`. `pe2`'s BGP Hold Timer still has up to `180` s left.
2. After `900 ms` (`3 × 300 ms`), `bfdd` flips `10.0.6.1` from `Up` to `Down` (`control-detection-time-expired`) and tells `bgpd` at once.
3. `bgpd` tears down the eBGP session to `10.0.6.1` and flushes `ce`'s routes from its `Adj-RIB-In`, the table of routes received from that neighbor. It sends an Internal BGP (iBGP) withdrawal for `192.168.2.0/24` to `rr1`, so `pe1` shifts traffic onto `pe3`.

**One heartbeat, many users.** BFD doesn't care which protocol asked. A single BFD session on a link can protect BGP, Intermediate System to Intermediate System (IS-IS) and static routes at once, without duplicate heartbeats.

**Why only the sessions to the customer?** BFD gives advice; each protocol decides what to do with it. For an iBGP session, which depends on the Interior Gateway Protocol (IGP, here IS-IS) to find its way across the AS, that advice can do harm. If a link inside the AS fails, the IGP finds another way around and the iBGP session can live on. Tearing it down at once would cost far more than waiting.

So if the IGP already uses BFD, RFC 5882 calls it generally unwise for iBGP to use it too. The eBGP sessions here are different: each runs over one direct link, with no IGP underneath to repair it ([RFC 5882 §4.4](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.4), [§10.2](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.2)).

**How low can the timers go?** Tight software timers, such as `10 ms × 3`, can miss three packets during a short scheduling pause on a busy CPU. The session then flaps although the link is fine. The safe minimum depends on three things: where BFD runs (a software daemon sharing the CPU, or the line card's hardware), the CPU load, and the minimum the vendor supports for that platform. FRR's software default is `300 ms × 3` (`900 ms`).

Part 1 shows where to see all of this in the running lab. See `bgp-reading-mpbgp-and-convergence` for the full convergence toolkit.

## Part 1 — Decoupling liveness with BFD for BGP

Before changing anything, step through a silent failure on `pe2–ce` with this lab's routers. First it plays out with BGP alone, then with BFD:

```show
title: A silent failure on pe2–ce, with and without BFD
text: Simulated. The pe2–ce path breaks but pe2's port stays lit, as behind a media converter.
tables:
  "pe2: session to ce":
    columns: [detector, notices after]
    rows:
      - [BGP hold timer, "up to 180 s"]
      - [BFD 300 ms × 3, "0.9 s"]
simulate:
  - caption: h1's traffic for h2 leaves AS 65000 through pe2, its best exit.
    send: [{path: [h1, pe1, pe2, ce, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: The path between pe2 and ce dies silently. pe2's port has no link-down event, so neither the interface nor BGP reacts.
    links: {pe2:eth3: down}
    ports: {pe2:eth3: {text: "carrier still up", tone: warn}}
  - caption: Without BFD, pe2 keeps sending traffic into the dead path until the hold timer runs out, up to 180 seconds on FRR.
    send: [{path: [h1, pe1, pe2, ce], label: "dst 192.168.2.10", color: "#e8590c", drop: "black hole"}]
  - caption: With BFD, three missed 300 ms packets, 900 ms in all, mark the peer Down. bfdd tells bgpd at once, which closes the session and withdraws ce's routes toward rr1.
    ports: {pe2:eth3: {text: "BFD down", tone: bad}}
    send: [{from: pe2, to: rr1, label: "WITHDRAW 192.168.2.0/24", color: "#c92a2a"}]
  - caption: rr1 now has only pe3's path and sends it to pe1. Traffic moves to pe3 about a second after the failure instead of minutes.
    send:
      - {from: rr1, to: pe1, label: "best via pe3", color: "#2b8a3e"}
      - {path: [h1, pe1, pe3, ce, h2], label: "dst 192.168.2.10", color: "#e8590c", at: 0.8}
```

<!-- only: srl -->
Here is the same failure measured in a run of this lab: first with BGP alone, then after Task 1.

```show
title: The silent failure, timed in a real run
text: tc netem dropped every packet on pe2–ce while both ports stayed up; pe2 was polled every 0.4 s with BFD, every 1 s without.
simplifies: Times count from the moment the loss started. With BFD, the poll only bounds the moment of detection; the withdrawal time is from a capture on pe2's link to rr1.
scene:
  type: lanes
  from: "bgp-convergence-bfd, before and after Task 1, netem loss on pe2 eth3 and ce eth1"
  lanes: [{nobfd: BGP alone}, {bfd: With BFD}]
  slots: [{t0: "0 s: path silent"}, {t1: "+0.74 s"}, {t2: "+1.02 s"}, {t3: "+158 s"}]
simulate:
  - caption: "The path between pe2 and ce goes silent, but both ports stay up: there is no link-down event for anyone to react to."
    pins: {now: t0}
    mark: {nobfd.t0: {text: Established, tone: muted}, bfd.t0: {text: "Established, BFD Up", tone: muted}}
  - caption: "With BFD, pe2's next poll after +0.38 s finds the BFD peer down and the BGP session already Idle. Without BFD, nothing has changed."
    pins: {now: t1}
    mark: {bfd.t1: {text: "BFD Down, BGP Idle", tone: bad}, nobfd.t1: {text: still Established, tone: warn}}
  - caption: "At +1.02 s pe2 sends rr1 an UPDATE withdrawing 192.168.2.0/24 and 198.51.100.0, and rr1 answers with pe3's path. pe1's route to 192.168.2.0/24 moves from pe2 (10.255.0.2) to pe3 (10.255.0.3)."
    pins: {now: t2}
    mark: {bfd.t2: {text: "withdrawn, via pe3", tone: ok}, nobfd.t2: {text: still Established, tone: warn}}
  - caption: "BGP alone needs its hold timer. pe2 sends Hold Timer Expired at +158 s: the 180 s count started at the last KEEPALIVE pe2 received from ce, about 22 s before the failure. All that time traffic for h2 went into the dead path."
    pins: {now: t3}
    mark: {nobfd.t3: {text: Hold Timer Expired, tone: bad}, bfd.t3: {text: "long done, via pe3", tone: ok}}
```

<!-- /only -->
Task 1 sets up this steady state on both customer links:

```show
title: BFD liveness monitoring on pe2–ce and pe3–ce (UDP 3784)
text: After Task 1, Live mode animates real BFD control packets crossing pe2–ce every 300 ms.
live: {link: "pe2:eth3", filter: "udp port 3784", match: "Up", label: "BFD Up", color: "#1c7ed6"}
start:
  ports:
    pe2:eth3: {text: BFD Up, tone: ok}
    pe3:eth3: {text: BFD Up, tone: ok}
simulate:
  - caption: pe2 sends a BFD Control packet with destination address 10.0.6.1 and destination port 3784, saying State Up and asking for one every 300 ms, multiplier 3.
    send:
      - {from: pe2, to: ce, label: "BFD Up (300 ms)", color: "#1c7ed6", pdu: {proto: BFD Control, Source IP: 10.0.6.0, Destination IP: 10.0.6.1, Dst port: "3784", State: Up, Min TX/RX: 300/300 ms, Detect mult: "3"}, tag: [State, Min TX/RX]}
  - caption: ce answers on the same schedule. As long as these keep arriving, each side knows the other's forwarding path works, independent of BGP's 180 s hold timer.
    send:
      - {from: ce, to: pe2, label: "BFD Up (300 ms)", color: "#1c7ed6", pdu: {proto: BFD Control, Source IP: 10.0.6.1, Destination IP: 10.0.6.0, Dst port: "3784", State: Up, Min TX/RX: 300/300 ms, Detect mult: "3"}, tag: [State, Min TX/RX]}
  - caption: The same session runs on pe3–ce. If three packets in a row go missing on either link, 900 ms, BFD tells BGP at once and that session is torn down.
    send:
      - {from: pe3, to: ce, label: "BFD Up (300 ms)", color: "#1c7ed6", pdu: {proto: BFD Control, Source IP: 10.0.7.0, Destination IP: 10.0.7.1, Dst port: "3784", State: Up}}
      - {from: ce, to: pe3, label: "BFD Up (300 ms)", color: "#1c7ed6", at: 0.4}
```

**Predict:** Task 1 configures BFD at both ends of each customer link. If you configured it on `pe2` only and not on `ce`, what would `show bfd peers brief` on `pe2` show, and why?

**Task 1.** Enable BFD on both eBGP sessions (`pe2–ce` and `pe3–ce`), and give each of those neighbors `timers 60 180`:

```on:pe2
configure terminal
router bgp 65000
 neighbor 10.0.6.1 bfd
 neighbor 10.0.6.1 timers 60 180
exit
end
```

<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    router bgp 65000
     neighbor 10.0.6.1 fall-over bfd
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irb-bi-fwd-det-0.html
junos:
  cmd: |
    set protocols bgp group ce neighbor 10.0.6.1 bfd-liveness-detection minimum-interval 300
    set protocols bgp group ce neighbor 10.0.6.1 bfd-liveness-detection multiplier 3
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/bfd-liveness-detection-edit-protocols-bgp.html
```

<!-- /only -->
```on:pe3
configure terminal
router bgp 65000
 neighbor 10.0.7.1 bfd
 neighbor 10.0.7.1 timers 60 180
exit
end
```

```on:ce
configure terminal
router bgp 65100
 neighbor 10.0.6.0 bfd
 neighbor 10.0.6.0 timers 60 180
 neighbor 10.0.7.0 bfd
 neighbor 10.0.7.0 timers 60 180
exit
end
```
<!-- only: srl -->

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1
     bfd interval 300 min_rx 300 multiplier 3
    router bgp 65100
     neighbor 10.0.6.0 fall-over bfd
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-sup-for-bfd.html
junos:
  cmd: set protocols bgp group ebgp neighbor 10.0.6.0 bfd-liveness-detection minimum-interval 300
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/bfd-liveness-detection-edit-protocols-bgp.html
```
<!-- /only -->

**Why `timers 60 180`?** Those are the keepalive and hold time these sessions already use, so BGP's own timers don't change. The line is there because of FRR 10.4.1, the version in this lab.

When a neighbor has no hold time of its own configured, `bgpd` doesn't close the session when BFD goes down. It starts a 30-second "BFD hold" timer first: `show bgp neighbors 10.0.6.1` prints `BFD Hold Time (interval 30)`.

<!-- only: srl -->
In a run of this lab without the line, BFD went down within about a second of a silent failure, but the BGP session stayed up for 30 more seconds. With `neighbor … timers 60 180` the same failure closed the session at once.
<!-- /only -->
<!-- only: frr -->
In a run of this lab without the line, BFD went down about 1 s after a silent failure on `pe2–ce`, but the BGP session stayed up until +31 s. With `neighbor … timers 60 180` the same failure closed the session together with BFD, at about +1 s.
<!-- /only -->

FRR has since changed this (commit `ed8692b6` on its `stable/10.4` branch, after 10.4.1): the timer now starts only when the BGP hold time is configured as zero, and `neighbor … bfd strict hold-time` sets how long it runs (FRR source, file bgp_bfd.c).

Check that both BFD sessions reach `up`, and look at their negotiated intervals on `pe2` and `pe3`:

```on:pe2
show bfd peers brief
show bfd peer 10.0.6.1
```

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show bfd neighbors detail
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-sup-for-bfd.html
junos:
  cmd: show bfd session
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/ref/command/show-bfd-session.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show bfd neighbors detail
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irb-bi-fwd-det-0.html
junos:
  cmd: show bfd session detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/high-availability/topics/topic-map/bfd-configuring.html
sros:
  cmd: show router bfd session
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-s-commands-serv-2.html
```
<!-- /only -->

```on:pe3
show bfd peers brief
```

You should see `10.0.6.1` on `pe2` and `10.0.7.1` on `pe3`, both in status `up`. In `show bfd peer 10.0.6.1`, look for `Status: up` and `Diagnostics: ok`. The diagnostic changes to `control-detection-time-expired` after a real failure. Both the local and the remote timers show `Receive interval: 300ms`, `Transmission interval: 300ms` and `Detect-multiplier: 3`.

For proof that heartbeats flow both ways, run `show bfd peer 10.0.6.1 counters` on `pe2`: `Control packet input` and `Control packet output` keep rising. To watch the packets themselves, click **▶ Live** on the second **Show in action** card above, or open **Capture** on `pe2–ce` with the **BFD** preset. Real 24-byte BFD control packets on UDP port 3784 tick past every 300 ms, carrying `State: Up` and `Your Discriminator`.

### What happened

Adding `neighbor <ip> bfd` registered both eBGP peers with FRR's `bfdd` daemon. It brought up single-hop BFD sessions on `eth3`. Failure detection dropped from `180 s` to `900 ms`, 200 times faster, without loading `bgpd` with sub-second keepalives.

```quiz
question: "BFD on `pe2–ce` runs at 300 ms × 3. The fiber behind a media converter fails but `pe2`'s port stays up. How soon does `pe2` withdraw `ce`'s routes?"
choices:
  - text: "At once, because the link goes down"
    why: "The port stays lit, so there's no link-down event to react to. That's the case BFD is for."
  - text: "After about 900 ms, when BFD misses three packets and tells BGP"
    correct: true
    why: "Detection time is interval × multiplier. BGP then closes the session without waiting for its hold timer."
  - text: "After the BGP hold timer, 180 s, as before"
    why: "That's what happens without BFD. With BFD attached to the session, BFD's verdict ends it early."
```

```quiz
question: "Why not get the same speed by setting BGP's keepalive to 100 ms and hold time to 300 ms?"
choices:
  - text: "BGP doesn't allow a hold time of 100 to 300 ms: it must be zero or at least 3 seconds. And very fast keepalives would load the busy BGP process"
    correct: true
    why: "RFC 4271 §4.2 requires a hold time of zero (which turns keepalives off) or at least 3 seconds, and keepalives compete with UPDATE processing. BFD is a separate lightweight daemon."
  - text: "BGP keepalives can't detect silent failures"
    why: "They can; they're just slow. Any missing message counts against the hold time."
  - text: "Keepalives only run on iBGP sessions"
    why: "Every BGP session, eBGP and iBGP, sends KEEPALIVEs."
```

<details class="deeper"><summary>Going deeper: the 24-byte BFD control packet, field by field</summary>

What you see in the Capture is a UDP datagram (destination port `3784`, source port from `49152–65535`) whose payload is the mandatory section of a BFD control packet (RFC 5880 §4.1):

| Field | Size | What `pe2` sends once the session is up |
| --- | --- | --- |
| Version | 3 bits | `1` |
| Diagnostic | 5 bits | `0` (no diagnostic) while up; after a failure, why the last session went down: `1` Control Detection Time Expired, `3` Neighbor Signaled Session Down, `7` Administratively Down |
| State | 2 bits | `3` Up (`0` AdminDown, `1` Down, `2` Init) |
| Flags | 6 bits | Poll, Final, Control Plane Independent (C), Authentication Present, Demand, Multipoint |
| Detect Mult | 8 bits | `3` |
| Length | 8 bits | `24` (more if authentication is present) |
| My Discriminator | 32 bits | A non-zero number `pe2` chose for this session |
| Your Discriminator | 32 bits | `ce`'s My Discriminator, or `0` until `pe2` has heard from `ce` |
| Desired Min TX Interval | 32 bits | `300000` (microseconds) |
| Required Min RX Interval | 32 bits | `300000` |
| Required Min Echo RX Interval | 32 bits | `50000` (FRR's default echo receive interval, 50 ms, sent even with echo mode off; `0` would mean "I don't loop echo packets back") |

The discriminators let one router run many sessions between the same two addresses and tell them apart. Once `Your Discriminator` is known, a receiver finds the session by that number alone (RFC 5880 §6.3).

**The Control Plane Independent (C) bit.** A router sets it when its BFD doesn't share fate with its control plane, for example BFD running in the line card (RFC 5880 §4.1). RFC 5882 §4.3 describes how Graceful Restart uses it to decide whether a BFD failure means "the box is gone" (see `bgp-convergence-graceful-restart-mrai`).

</details>

<details class="deeper"><summary>Going deeper: changing timers on a live session (Poll and Final)</summary>

BFD lets you change the intervals without taking the session down. The side making the change sends packets with the **Poll** (P) bit set and the new values. The other side answers with the **Final** (F) bit. Only then do both use the new rate (RFC 5880 §6.8.3).

The order is chosen so detection never gets falsely fast: when you **slow down**, the sender keeps the old, faster transmit rate until the Final arrives; when you **speed up**, the receiver keeps the old, longer detection time until then. Either way, no packet gap during the change looks like a failure.

A worked negotiation: `pe2` asks for 300 ms both ways with multiplier 3; suppose `ce` were configured for 300 ms transmit, 1000 ms receive and multiplier 5.

- `pe2` transmits every max(300, 1000) = 1000 ms, because `ce` said it can't take packets faster.
- `ce` transmits every max(300, 300) = 300 ms.
- `pe2` declares failure after `ce`'s Detect Mult × the interval `ce` sends at: 5 × 300 ms = 1.5 s.
- `ce` declares failure after `pe2`'s Detect Mult × the interval `pe2` sends at: 3 × 1000 ms = 3 s.

So the two ends can detect at different speeds. On FRR, `show bfd peer` lists both the local and the remote timers.

</details>

<details class="deeper"><summary>Going deeper: echo mode, multihop, link bundles and BFD that flaps</summary>

**Echo mode** (RFC 5880 §6.4). A router sends packets addressed to itself to UDP port `3785`; the neighbor simply forwards them back without its BFD process looking at them.

This tests the neighbor's forwarding path rather than its BFD software, and lets slow control packets carry only the session state. The neighbor says whether it will loop echo packets back through its Required Min Echo RX Interval field (`0` means no). FRR offers it as `echo-mode`, and advertises its 50 ms echo receive interval in that field even on sessions where echo mode is off (as in this lab).

**Multihop BFD** (RFC 5883, port `4784`) protects sessions between loopbacks, such as iBGP. The TTL-255 check can't be used there, because the packets cross routers, so authentication matters more.

**Link aggregation groups.** One BFD session over a bundle can't check each member link. Micro-BFD (RFC 7130) runs one session per member link instead, to verify each member's continuity.

**When BFD itself is the problem.** Timers that are too tight for the platform make BFD declare a healthy neighbor dead during a CPU spike, and every false BFD failure tears down BGP and withdraws all its routes. In `show` output that looks like diagnostic 1, Control Detection Time Expired, on a link with no errors. The fixes are relaxing the timers or running BFD in hardware where the platform supports it.

</details>

## Summary

- When a path fails but the port stays lit, BGP notices only when its Hold Timer runs out: 180 seconds on FRR in this lab.
- BGP's hold time can't go below 3 seconds, except to zero, so BGP alone can't detect a failure in under a second.
- BFD is a separate heartbeat. It sends small UDP packets on port 3784 and tells its clients, such as BGP, when a neighbor stops answering.
- The detection time is the packet interval multiplied by the detect multiplier. With FRR's defaults, 300 ms and 3, that is 900 ms.
- Single-hop BFD accepts only packets that arrive with a TTL of 255, so a sender off the link can't inject a false Down.
- BFD only reports. An eBGP session on a direct link should react at once, while an iBGP session should usually leave the failure to the IGP.
- You enabled BFD on both customer sessions and saw both reach the up state. On FRR 10.4.1 you also set the timers explicitly, because otherwise BGP waits 30 more seconds after BFD goes down.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| BFD | A small, separate protocol that checks that packets still get through to a neighbor | Concepts for this lab |
| Hold Timer | The time BGP waits without hearing from a peer before it declares the peer dead | Concepts for this lab |
| Detect multiplier | How many BFD packets in a row may go missing before the session goes down | Concepts for this lab |
| Detection time | The agreed packet interval multiplied by the sender's detect multiplier | Concepts for this lab |
| Asynchronous mode | BFD's default mode: both routers send control packets all the time | Concepts for this lab |
| Discriminator | The 32-bit number a router uses to recognize one BFD session | Concepts for this lab |
| GTSM | Accepting only packets with a TTL of 255, which can't have crossed a router | Concepts for this lab |
| BFD hold timer | FRR 10.4.1's extra 30-second wait when a neighbor has no hold time of its own configured | Part 1 — Decoupling liveness with BFD for BGP |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-convergence-bfd
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-convergence-bfd-frr
```
<!-- /only -->

## Security lens

- An attacker can knock down an unauthenticated BFD session by flooding UDP port 3784 or injecting spoofed `Down` packets. BGP then tears down the session at once, and routes churn.
- Notice it: check BFD session status and flap counters with `show bfd peer 10.0.6.1` on `pe2`.
- Stop it: single-hop BFD enforces TTL = `255` (GTSM) to reject off-link packets. On shared IXP fabrics, also apply Control Plane Policing (CoPP), and BFD authentication where supported.

## Further consideration

1. Why is BFD even more critical on **multi-hop** or switched IXP eBGP sessions than on a direct point-to-point fiber between two routers?
2. What happens if BFD timers are set too aggressively (such as `10 ms × 3`) on a software router under heavy CPU load?
3. Task 1 protects only the eBGP sessions to `ce`. What would protect the iBGP sessions between loopbacks, such as `pe1` to `rr1`, and why can't they use the TTL-255 check?

## Reference

- [RFC 5880 §4.1, §6.2, §6.3, §6.4, §6.8.3, §6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html): Bidirectional Forwarding Detection (BFD): packet format, states, Poll/Final, detection time; [§1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1): why BFD was needed; D. Katz and D. Ward, June 2010 (Introduction)
- C. Labovitz, A. Ahuja, A. Bose and F. Jahanian, ["Delayed Internet Routing Convergence"](http://conferences.sigcomm.org/sigcomm/2000/conf/paper/sigcomm2000-5-2.pdf), ACM SIGCOMM 2000: abstract: two-year study, fault injection, convergence in tens of minutes (Introduction)
- [RFC 5882](https://www.rfc-editor.org/rfc/rfc5882.html): generic application of BFD, including to BGP; [§4.3](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.3): BFD and graceful restart, the C bit; [§4.4](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.4) and [§10.2](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.2): one session shared by all protocols, and why iBGP should usually leave BFD to the IGP
- [RFC 5881 §4–5](https://www.rfc-editor.org/rfc/rfc5881.html): UDP ports 3784/3785, source ports, TTL 255
- [RFC 5883 §3, §5–6](https://www.rfc-editor.org/rfc/rfc5883.html) and [RFC 7130](https://www.rfc-editor.org/rfc/rfc7130.html): multihop BFD and BFD on link aggregation group members
- [RFC 4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2), [§10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10) and [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): suggested and SR Linux hold time 90 s
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `neighbor <ip> bfd`
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `echo-mode` and timer defaults
<!-- only: frr -->
- [FRR 10.4.1 `bgpd/bgp_bfd.c`](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_bfd.c) and [commit ed8692b6](https://github.com/FRRouting/frr/commit/ed8692b6fd): in 10.4.1 a BFD Down starts the 30 s BFD hold timer when the neighbor has no configured hold time; the later commit starts it only when the hold time is configured as zero (Part 1)
<!-- /only -->
- Live output from this lab (Dec 2026, FRR 10.4): `show bfd peer 10.0.6.1` (and `counters`) on `pe2`, and BFD Control packets captured on `pe2:eth3`, whose last four bytes are `00 00 c3 50` (Required Min Echo RX Interval 50000 µs) with `Echo transmission interval: disabled`
