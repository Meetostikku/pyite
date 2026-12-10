# Sub-second failure detection with BFD for BGP

## Scenario

Backbone **Autonomous System (AS) 65000** connects west Provider Edge (PE) `pe1` through two equal-cost exits — `pe2` (north) and `pe3` (south) — to dual-homed Customer Edge (CE) `ce` (AS 65100), coordinated by Route Reflector (RR) `rr1`. Every router runs FRRouting (FRR). Everything is up and `h1` can ping `h2`, yet a silent failure on `pe2–ce` waits up to **180 seconds** for FRR's Border Gateway Protocol (BGP) Hold Timer to expire. Your job is to attach Bidirectional Forwarding Detection (BFD) to both External Border Gateway Protocol (eBGP) sessions for sub-second failure detection.

| Node | Platform | Role / AS | Customer eBGP link |
|---|---|---|---|
| `pe2` | FRR | North exit PE, AS 65000 | `eth3` `10.0.6.0/31` → `ce` (`10.0.6.1`) |
| `pe3` | FRR | South exit PE, AS 65000 | `eth3` `10.0.7.0/31` → `ce` (`10.0.7.1`) |
| `ce` | FRR | Dual-homed customer, AS 65100 | `eth1` `10.0.6.1/31` → `pe2`, `eth2` `10.0.7.1/31` → `pe3` |
| `h1`, `h2` | Host | Source / customer host | `192.168.1.10/24` → `pe1`, `192.168.2.10/24` → `ce` |

## Concepts for this lab

Border Gateway Protocol (BGP) relies on its own KEEPALIVE messages, carried over Transmission Control Protocol (TCP), and its Hold Timer (`180` s on FRR with `frr defaults traditional`; Request for Comments (RFC) 4271 §10 suggests `90` s, which Nokia SR Linux uses) to detect dead peers. On a direct point-to-point fiber, losing physical carrier can trigger fast link-down teardown — yet behind an optical switch, media converter, or Internet Exchange Point (IXP) switch fabric, physical carrier stays **up** even when forwarding dies completely. Left to BGP timers alone, `pe2` keeps blackholing traffic toward `ce` for up to 3 minutes.

Why not simply shrink BGP's own Hold Timer to 1 second? BGP's control-plane daemon (`bgpd`) is busy processing routing updates, policies, and best-path calculations; forcing it to service sub-second BGP KEEPALIVEs loads the Central Processing Unit (CPU) and causes false session flaps whenever a peer sends a burst of routes.

**Bidirectional Forwarding Detection (BFD)** (Request for Comments (RFC) 5880 / RFC 5882) solves this by decoupling liveness from routing. A dedicated, lightweight daemon (`bfdd` in FRR, or line-card hardware on production routers) exchanges tiny 24-byte control packets over **User Datagram Protocol (UDP) port `3784`** (port `4784` for multihop). Single-hop BFD enforces **Generalized TTL Security Mechanism (GTSM, RFC 5881 §5)** by setting Internet Protocol (IP) Time to Live (TTL) = `255` and dropping any packet arriving with TTL < `255`, preventing off-link attackers from injecting spoofed `Down` packets.

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: rx Down
  Init --> Up: rx Init or Up
  Down --> Up: rx Init
  Up --> Down: rx Down or timer expires
```

Walk through BFD's **four-state Finite State Machine (FSM)** (RFC 5880 §6.2: `AdminDown`, `Down`, `Init`, `Up`): `pe2` starts in `Down` and transmits `Down`; `ce` receives `Down` and moves to `Init`; `pe2` receives `Init` and moves to `Up`; `ce` receives `Up` and moves to `Up`.

Each peer advertises three timer parameters inside every BFD packet: `Desired Min TX Interval`, `Required Min RX Interval`, and `Detect Mult` (FRR defaults: `300 ms`, `300 ms`, and `3`). Both ends negotiate the slower rate (`max(local_tx, remote_rx)`), and the **detection time** equals `max(local_rx, remote_tx) × remote_detect_mult` — here `300 ms × 3 = 900 ms`, a 200× speedup over FRR's `180 s` Hold Timer. Notice how BFD runs in **asynchronous mode** by default: both routers transmit control packets continuously at the negotiated interval, and each packet echoes the remote peer's 32-bit `Your Discriminator` so both sides verify bidirectional forwarding (catching one-way fiber cuts that carrier-sense alone misses).

Configuring `neighbor 10.0.6.1 bfd` subscribes `bgpd` to `bfdd` (RFC 5882). Walk through what happens when `pe2–ce` fails silently:

1. `ce`'s BFD packets stop arriving on `pe2:eth3`, while `pe2`'s BGP Hold Timer still has up to `180` s left.
2. After `900 ms` (`3 × 300 ms`), `bfdd` flips `10.0.6.1` from `Up` to `Down` (`control-detection-time-expired`) and immediately notifies `bgpd`.
3. `bgpd` tears down the eBGP session to `10.0.6.1`, flushes `ce`'s `Adj-RIB-In`, and sends an Internal BGP (iBGP) withdrawal for `192.168.2.0/24` to `rr1` so `pe1` shifts traffic onto `pe3`.

Because BFD is protocol-independent, a single BFD session on a link can protect BGP, Intermediate System to Intermediate System (IS-IS), and static routes at once without duplicating heartbeats. Keep one important limit in mind when tuning timers: aggressive software timers (such as `10 ms × 3`) on a busy CPU can miss three packets during a brief scheduling pause and trigger false flaps, which is why the safe minimum depends on where BFD runs (a software daemon sharing the CPU, or the line card's hardware), on CPU load, and on the minimum the vendor supports for that platform. FRR's software default is `300 ms × 3` (`900 ms`).

In `show bfd peers brief` and `show bfd peer 10.0.6.1`, verify `Status: up`, `Transmission interval: 300ms`, `Receive interval: 300ms`, `Detect-multiplier: 3`, and `Diagnostics: ok` (which changes to `control-detection-time-expired` on a real failure). `show bfd peer 10.0.6.1 counters` adds rising `Control packet input` and `Control packet output` counts, proof that heartbeats flow in both directions. You can also open **Capture** on `pe2–ce` with the **BFD** preset (`udp port 3784`) to see the live 24-byte control packets carrying `State: Up` and `Your Discriminator`. See `bgp-reading-mpbgp-and-convergence` for the full convergence toolkit.

## Before you start

- `bgp-policy-communities-customer-signaling-frr`: BGP policy and communities.
- `routing-bfd`: BFD control packets and detection timers.

## Decoupling liveness with BFD for BGP

BGP checks whether a peer is alive with Transmission Control Protocol (TCP) keepalives and a Hold Timer (180 s on FRR `traditional`). If a path breaks silently behind an optical switch or media converter — so physical link carrier stays up — BGP keeps sending customer traffic into a black hole for up to 3 minutes.

**BFD** (Request for Comments (RFC) 5880 / RFC 5882) moves liveness checks out of BGP into a tiny, dedicated heartbeat over User Datagram Protocol (UDP) port 3784. Think of a security guard checking a door every 300 milliseconds instead of asking the busy building manager (BGP) to check it once a minute.

With FRR's defaults (`300 ms` interval × detect multiplier `3`), BFD notices a dead neighbor in **`900 ms`**. The instant BFD flips `Up → Down`, `bfdd` notifies `bgpd`, which tears down the BGP session and withdraws affected routes immediately without waiting for the Hold Timer.

Step through a silent failure on `pe2–ce`, first as it would play out with BGP alone and then with BFD, using this lab's routers:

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

Here is the steady state Task 1 sets up on both customer links:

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

**Predict:** What is the worst-case silent-failure detection time on `pe2–ce` before enabling BFD versus after (`180 s` vs `300 ms × 3`)?

**Task 1.** Enable BFD on both eBGP sessions (`pe2–ce` and `pe3–ce`):

```on:pe2
configure terminal
router bgp 65000
 neighbor 10.0.6.1 bfd
exit
end
```

```on:pe3
configure terminal
router bgp 65000
 neighbor 10.0.7.1 bfd
exit
end
```

```on:ce
configure terminal
router bgp 65100
 neighbor 10.0.6.0 bfd
 neighbor 10.0.7.0 bfd
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     neighbor 10.0.6.1 fall-over bfd
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-neighbor-0.html
```

Verify both BFD sessions reach `up` and inspect their negotiated intervals on `pe2` and `pe3`:

```on:pe2
show bfd peers brief
show bfd peer 10.0.6.1
```

```on:pe3
show bfd peers brief
```

You should see `10.0.6.1` (`pe2`) and `10.0.7.1` (`pe3`) in status `up`; `show bfd peer 10.0.6.1` shows `Receive interval: 300ms`, `Transmission interval: 300ms` and `Detect-multiplier: 3` for both the local and the remote timers. Click **▶ Live** on the **Show in action** card above (or open **Capture** on `pe2–ce` with the **BFD** preset) to watch real UDP 3784 packets ticking every 300 ms.

### What happened

Adding `neighbor <ip> bfd` registered both eBGP peers with FRR's `bfdd` daemon, which brought up single-hop BFD sessions on `eth3`. Failure detection dropped from `180 s` to `900 ms` — a 200× speedup — without burdening `bgpd` with sub-second TCP keepalives.

```quiz
question: "BFD on `pe2–ce` runs at 300 ms × 3. The fiber behind a media converter fails but `pe2`'s port stays up. How soon does `pe2` withdraw `ce`'s routes?"
choices:
  - text: "At once, because the link goes down"
    why: "The port stays lit, so there's no link-down event to react to. That's the case BFD is for."
  - text: "After about 900 ms, when BFD misses three packets and tells BGP"
    correct: true
    why: "Detection time is interval × multiplier. BGP then closes the session without waiting for its hold timer."
  - text: "After the BGP hold timer, 180 s, as before"
    why: "That's what happens without BFD. With `fall-over bfd`, BFD's verdict ends the session early."
```

```quiz
question: "Why not get the same speed by setting BGP's keepalive to 100 ms and hold time to 300 ms?"
choices:
  - text: "BGP doesn't allow a hold time below 3 seconds, and very fast keepalives would load the busy BGP process"
    correct: true
    why: "RFC 4271 forbids hold times of 1 or 2 seconds, and keepalives compete with UPDATE processing. BFD is a separate lightweight daemon."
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

**The C bit.** A router sets it when its BFD doesn't share fate with its control plane, for example BFD running in the line card (RFC 5880 §4.1). RFC 5882 §4.3 describes how Graceful Restart uses it to decide whether a BFD failure means "the box is gone" (see `bgp-convergence-graceful-restart-mrai`).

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

**Echo mode** (RFC 5880 §6.4). A router sends packets addressed to itself to UDP port `3785`; the neighbor simply forwards them back without its BFD process looking at them. This tests the neighbor's forwarding path rather than its BFD software, and lets slow control packets carry only the session state. The neighbor says whether it will loop echo packets back through its Required Min Echo RX Interval field (`0` means no). FRR offers it as `echo-mode`, and advertises its 50 ms echo receive interval in that field even on sessions where echo mode is off (as in this lab).

**Multihop BFD** (RFC 5883, port `4784`) protects sessions between loopbacks, such as iBGP. The TTL-255 check can't be used there, because the packets cross routers, so authentication matters more.

**Link aggregation groups.** One BFD session over a bundle can't check each member link. Micro-BFD (RFC 7130) runs one session per member link instead, to verify each member's continuity.

**When BFD itself is the problem.** Timers that are too tight for the platform make BFD declare a healthy neighbor dead during a CPU spike, and every false BFD failure tears down BGP and withdraws all its routes. In `show` output that looks like diagnostic 1, Control Detection Time Expired, on a link with no errors. The fixes are relaxing the timers or running BFD in hardware where the platform supports it.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-convergence-bfd-frr
```

## Security lens

- An unauthenticated BFD session can be knocked down by an attacker who floods UDP port 3784 or injects spoofed `Down` packets, causing instant BGP session teardown and route churn.
- Notice it: check BFD session status and flap counters with `show bfd peer 10.0.6.1` on `pe2`.
- Stop it: single-hop BFD enforces Time to Live (TTL) = `255` (Generalized TTL Security Mechanism (GTSM)) to reject off-link packets; on shared Internet Exchange Point (IXP) fabrics, also apply Control Plane Policing (CoPP) and BFD authentication where supported.

## Further consideration

1. Why is BFD even more critical on **multi-hop** or switched IXP eBGP sessions than on a direct point-to-point fiber between two routers?
2. What happens if BFD timers are set too aggressively (such as `10 ms × 3`) on a software router under heavy Central Processing Unit (CPU) load?

## Reference

- [RFC 5880 & RFC 5882](https://www.rfc-editor.org/rfc/rfc5882): Bidirectional Forwarding Detection (BFD) and generic application to BGP
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `neighbor <ip> bfd`
- [RFC 5880 §4.1, §6.8.3, §6.8.4](https://www.rfc-editor.org/rfc/rfc5880): packet format, Poll/Final, detection time
- [RFC 5882 §4.3](https://www.rfc-editor.org/rfc/rfc5882#section-4.3): BFD and graceful restart, the C bit
- [RFC 5883 §3, §5–6](https://www.rfc-editor.org/rfc/rfc5883) and [RFC 7130](https://www.rfc-editor.org/rfc/rfc7130): multihop BFD and BFD on link aggregation group members
- [RFC 5881 §4–5](https://www.rfc-editor.org/rfc/rfc5881): UDP ports 3784/3785, source ports, TTL 255
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `echo-mode` and timer defaults
- Live output from this lab (Dec 2026, FRR 10.4): `show bfd peer 10.0.6.1` (and `counters`) on `pe2`, and BFD Control packets captured on `pe2:eth3`, whose last four bytes are `00 00 c3 50` (Required Min Echo RX Interval 50000 µs) with `Echo transmission interval: disabled`
- [RFC 4271 §10](https://www.rfc-editor.org/rfc/rfc4271#section-10) and [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): suggested and SR Linux hold time 90 s
