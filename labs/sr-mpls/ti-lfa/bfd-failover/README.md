# Fast failure detection with BFD and live failover

## Introduction

**The story so far.** `srmpls-reading-fast-reroute` tells the story of fast reroute, and the two
labs before this one gave `r1` and `r3` prepared Topology-Independent Loop-Free Alternate (TI-LFA)
detours, first for a broken link and then for a dead neighbor.

**The problem this lab solves.** A prepared detour saves traffic only if the router notices the
failure quickly. When a transponder or a switch sits between two routers, the interface stays up
after the far end stops forwarding, and Intermediate System to Intermediate System (IS-IS) waits
out its hold time before it reacts. The Concepts section shows how long that is.

**Where it came from.** Bidirectional Forwarding Detection (BFD) was written to close that gap: one
light check of the forwarding path that any routing protocol can use; its standard is Request for Comments (RFC) 5880 ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)). `srmpls-reading-fast-reroute` tells who wrote it and why, in its section on BFD.

**Where this lab fits.** This is the last of three labs in the TI-LFA series, after
`srmpls-ti-lfa-node-protection`. You pair BFD with TI-LFA, make every router recompute with the
same timers, and measure a live failover. The traffic engineering reading,
`srmpls-reading-policies-and-flex-algo`, comes next.

## Before you start

- `srmpls-reading-fast-reroute`: the fast-reroute reading lesson. It covers the Bidirectional Forwarding Detection (BFD) state machine, timer negotiation, the Generalized TTL Security Mechanism (GTSM) with Time to Live (TTL) = `255`, and post-convergence failover.
- `srmpls-ti-lfa-node-protection`: the previous lab, with Topology-Independent Loop-Free Alternate (TI-LFA) `node-protection link-fallback` on `r1` and `r3`.
- `routing-bfd`: BFD control packets, timers, and state transitions.

## Scenario

`r1` and `r3` now have `100.00%` TI-LFA node-protection coverage, pre-computed in Intermediate System to Intermediate System (IS-IS) and Zebra. But a backup stack is useless until the router notices that the primary link has failed.

In this lab you:

- pair BFD with IS-IS along the north path (`r1–r2–r3`);
- give `r2` TI-LFA too, so the replies coming back toward `h1` are protected as well;
- silence `r1–r2`, with its carrier still up, and watch live failover onto `r1–r6–r5–r4–r3`;
- give all six routers the same Shortest Path First (SPF) timers, the back-off from Request for Comments (RFC) 8405, and measure the outage again.

| Link | Endpoints | BFD profile | Timers | Detection time |
|------|-----------|-------------|--------|----------------|
| `r1–r2` | `r1 eth1` (`10.0.1.0`) ↔ `r2 eth1` (`10.0.1.1`) | `fast` | 100 ms tx / 100 ms rx, mult 3 | 300 ms |
| `r2–r3` | `r2 eth2` (`10.0.2.0`) ↔ `r3 eth1` (`10.0.2.1`) | `fast` | 100 ms tx / 100 ms rx, mult 3 | 300 ms |

## Concepts for this lab

In the previous two labs you gave `r1` and `r3` pre-computed TI-LFA node-protection backup stacks in Zebra, ready to activate. (`srmpls-reading-fast-reroute` covers TI-LFA and BFD together.) But a pre-computed backup only saves traffic if the Point of Local Repair (PLR) detects the failure quickly.

### Why the IS-IS hold time is too slow

On direct dark fiber, with no active equipment between the two routers, physical Loss of Signal (LOS) drops the local interface as soon as the hardware notices. Failover starts without waiting for any protocol timer.

Now put an optical transponder, a Layer 2 (L2) switch, or a virtual bridge in the middle. The local interface stays **up** even when the remote router stops forwarding. Without fast liveness detection, IS-IS waits out its full 30-second hold time before it tears down the adjacency and activates TI-LFA. In FRRouting (FRR) that is `Hello interval 3 s × Holddown count 10`. A sub-second backup turns into a 30-second outage.

Faster Hellos would help only so far. IS-IS can't detect a failure in under one second ([RFC 5882 §10.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.1)), and a Hello tests the wrong thing: it shows that two routing processes can talk, not that the forwarding path works. BFD (RFC 5880) was designed for media such as Ethernet that give no hardware alarm. The aim was one light mechanism that any protocol could use, instead of a fast Hello for each ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

### BFD control packets, GTSM, and the state machine (RFC 5880 §6.8; RFC 5881 §5)

BFD sends small 24-byte control packets between directly connected neighbors, over User Datagram Protocol (UDP) port `3784`. Each packet has to say who is talking, what state they are in, and how fast each side can go:

| Field | What it says |
|---|---|
| `My Discriminator` / `Your Discriminator` | each router's 32-bit session ID, and the one it heard from the peer |
| `State` | the sender's session state |
| `Detect Mult` | how many missed packets mean "dead" |
| `Desired Min TX` (Transmit) Interval | how fast the sender wants to send |
| `Required Min RX` (Receive) Interval | the fastest rate the sender can accept |

Single-hop BFD enforces GTSM. Every packet is sent with `TTL = 255`, and any packet that arrives with `TTL < 255` is dropped. So an attacker who is not on the link cannot spoof a session teardown.

The check is cheap and needs no key, because each router on the way lowers the TTL. Its limit is just as clear: somebody on the link itself can send 255 too ([RFC 5880 §9](https://www.rfc-editor.org/rfc/rfc5880.html#section-9)).

Why a three-way handshake for something so small? RFC 5880 says it makes sure both systems are aware of each state change ([RFC 5880 §2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2)), and that a path is declared operational only once two-way communication has been established ([RFC 5880 §3](https://www.rfc-editor.org/rfc/rfc5880.html#section-3)). The lesson's own reading: a link can fail in one direction only, so "Up" has to mean that both directions work.

Step through a BFD session coming up on `r1–r2`. Each side learns the other's discriminator from the first packet it hears.

```show
title: The BFD three-way handshake on r1–r2
text: "A real run: r1's eth1 captured while Task 1 went in on both ends. Step through Down, Init and Up, then the switch to the fast timers."
scene:
  type: ladder
  parties: [{r1: "r1 (10.0.1.0)"}, {r2: "r2 (10.0.1.1)"}]
  from: "srmpls-ti-lfa-bfd-failover Task 1, tshark on r1:eth1 udp 3784, show bfd peers"
simplifies: "The discriminators are random per session, so yours differ (this run: r1 280621153, r2 224822618). After the handshake the packets repeat about every 100 ms; only the first few are drawn."
simulate:
  - caption: "r1 sends first: state Down, TTL 255, its own discriminator, and Your Discriminator 0 because it has not heard r2 yet. Until the session is Up it asks for slow timers, 1 second."
    send:
      - {from: r1, to: r2, label: "Down, your disc 0", color: "#1c7ed6", pdu: {proto: BFD Control, state: Down, My Discrim.: 280621153, Your Discrim.: 0, TTL: 255, min TX: 1 s}, tag: [state, Your Discrim.]}
  - caption: "79 ms later r2 answers Init: it heard r1, and it echoes r1's discriminator back."
    send:
      - {from: r2, to: r1, label: "Init, your disc = r1's", color: "#1c7ed6", pdu: {proto: BFD Control, state: Init, My Discrim.: 224822618, Your Discrim.: 280621153, TTL: 255}, tag: [state, Your Discrim.]}
  - caption: "Hearing Init, r1 goes Up. In the same packet it starts a Poll (P bit): it now wants the profile's 100 ms timers."
    send:
      - {from: r1, to: r2, label: "Up + Poll, 100 ms", color: "#2b8a3e", pdu: {proto: BFD Control, state: Up, flags: P, min TX: 100 ms, min RX: 100 ms}, tag: [state, flags]}
  - caption: "r2 is Up too, polls for its own 100 ms timers, and answers r1's poll with the Final bit (F). r1 answers r2's poll the same way. All of this took under 1 ms."
    send:
      - {from: r2, to: r1, label: "Up + Poll", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "Up + Final", at: 0.3, color: "#2b8a3e"}
      - {from: r1, to: r2, label: "Up + Final", at: 0.6, color: "#2b8a3e"}
  - caption: "Up, on both ends. From now on each sends one packet about every 100 ms. A packet arriving with TTL below 255 would be dropped, so only a directly connected router can keep this session alive."
    send:
      - {from: r1, to: r2, label: "Up", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "Up", at: 0.4, color: "#2b8a3e"}
```

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Receive peer Down (echoes nothing)
  Init --> Up: Receive peer Init or Up
  Down --> Up: Receive peer Init
  Up --> Down: Detection timer expires (3 missed packets)
```

### Timer negotiation and detection maths

Each direction is negotiated on its own (RFC 5880 §6.8.2). A router sends at `max(its own Desired Min TX, the peer's Required Min RX)`, so a fast router never overwhelms a slower neighbor. The receiver's Detection Time is the sender's `Detect Mult × that sending interval` (§6.8.4).

With `100 ms` TX, `100 ms` RX and multiplier `3` on both ends, either router declares the link dead after **three missed packets (`300 ms`)**. If `r1` asked to send every `50 ms` but `r2` required at least `100 ms` between packets, `r1` would still send every `100 ms`. The `r2 → r1` direction depends only on `r2`'s transmit and `r1`'s receive settings.

Notice whose multiplier counts. The receiver uses the one its neighbor *sent*, not its own. So if you want r1 to be more patient with r2, you raise the multiplier on r2.

**Choosing the numbers is a trade.** Short timers find failures sooner, but they cost processor time, and they make mistakes more likely. A router that is too busy to send for 300 ms looks exactly like a dead one. The reaction is the same as well: the adjacency drops, traffic moves, and all six routers recompute. RFC 5880 warns that many sessions or very short intervals can use up the processor ([RFC 5880 §7](https://www.rfc-editor.org/rfc/rfc5880.html#section-7)). The multiplier is the safety margin, since a lost packet or two doesn't end the session.

Step through the detection timer on `r1` after `r2` falls silent.

```show
title: Three missed packets, 300 ms
text: Step through r1 counting down its detection time while carrier stays up.
simplifies: "The timer is shown in 100 ms steps; real BFD adds up to 25% jitter to transmit times (RFC 5880 §6.8.7)."
scene:
  type: lanes
  from: "RFC 5880 §6.8.4 with this lab's BFD timers (100 ms, multiplier 3, as in show bfd peers on r1)"
  lanes: [{rx: "r1 hears r2"}, {state: "r1's BFD session"}]
  slots: [{t0: "0 ms: last packet"}, {t1: "100 ms"}, {t2: "200 ms"}, {t3: "300 ms"}]
simulate:
  - caption: "r2's last packet arrives. r1 restarts its detection timer: 3 missed packets × 100 ms = 300 ms (Detect Mult × interval)."
    pins: {now: t0}
    mark: {rx.t0: {text: "packet", tone: ok}, state.t0: {text: "Up", tone: ok}}
  - caption: "r2 stops forwarding, but the virtual link keeps r1's carrier up, so the interface stays up. 100 ms pass without a packet."
    pins: {now: t1}
    mark: {rx.t1: {text: "nothing", tone: muted}, state.t1: {text: "Up, 1 missed", tone: warn}}
  - caption: "200 ms, still nothing. Without BFD, IS-IS would wait for its 30-second hold time."
    pins: {now: t2}
    mark: {rx.t2: {text: "nothing", tone: muted}, state.t2: {text: "Up, 2 missed", tone: warn}}
  - caption: "At 300 ms the detection time runs out. r1 declares the session Down and tells isisd and zebra."
    pins: {now: t3}
    mark: {rx.t3: {text: "nothing", tone: muted}, state.t3: {text: "Down", tone: bad}}
```

### From BFD Down to live failover

1. `r2:eth1` stops sending. `bfdd` on `r1` lets its `300 ms` timer expire, moves `Up → Down`, and tells `isisd`.
2. `isisd` drops the adjacency. At once it switches every IS-IS route and label that used `r2` onto its precomputed repair stack out `eth2`. (`isis_adj_state_change` in `isisd/isis_adjacency.c` starts the fast reroute on any adjacency leaving Up. If the interface itself went down, the interface handler in [isis_circuit.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_circuit.c) has already done it.)
3. It then floods new Link State Protocol Data Units (LSPs) and runs SPF. The single label `16003` replaces the 3-label repair stack, on the same south path, so labeled traffic does not move a second time.

The division of labor is deliberate. BFD only advises. It reports that the path failed, and leaves each protocol to react in its own way ([RFC 5882 §2](https://www.rfc-editor.org/rfc/rfc5882.html#section-2)). That is why one session can serve several protocols. In FRR the order is also fixed at the start: IS-IS finds the neighbor with its Hellos and then asks for the BFD session, since BFD can't discover anyone. So for a moment after an adjacency comes up, it has no fast detection yet.

Step 3 hides a weak spot. The repair stack is loop-free whatever the other routers think, but the plain label that replaces it isn't. If r1 converges before r6 does, r6 still believes the north path works and sends the packet back. Packets that bounce like this between routers with different views of the network are in a **micro-loop** ([RFC 9855 §1](https://www.rfc-editor.org/rfc/rfc9855.html#section-1)). Task 3 deals with that kind of timing.

The repair covers IS-IS routes. `h1`'s pings to `h2` follow a Border Gateway Protocol (BGP) route, so they mostly skip it.

<details class="deeper"><summary>Going deeper: why the pings to h2 mostly skip the repair stack</summary>

One thing the repair does not cover by itself, as we measured: `h1`'s pings follow `r1`'s BGP route for `192.168.2.0/24`, whose next hop is `r3`'s loopback. In our runs that route usually changed 70 to 120 ms after `r1`'s adjacency went down, with TI-LFA or without it. It went straight to the post-convergence path (label `16003`).

In five of our six captures no ping to `h2` rode the repair stack. In the sixth, 16 of them (about 160 ms at 100 pings a second) did first. Traffic to `r3`'s loopback, an IS-IS route, takes the repair route once every router runs Task 3's SPF timers; step 4 below and the end of Task 3 show it. The Explore part shows what the BGP route's delay does to the outage.

</details>

## Triggering TI-LFA in 300 ms

When `r2:eth1` simply stops sending, `r1` cannot rely on losing carrier across the virtual link. BFD detects three missed `100 ms` control packets in `300 ms` and triggers an immediate switchover onto `r1–r6–r5–r4–r3`.

```show
title: BFD fast detection (300 ms) and post-convergence failover on r1–r2
text: Step through BFD detecting a silent r2 and r1 switching onto r1–r6–r5–r4–r3. After Task 1, Live animates real BFD control packets on r1–r2.
live: {link: "r1:eth1", filter: "udp port 3784", match: "Up", label: "BFD Up (100 ms)", color: "#1c7ed6"}
simulate:
  - caption: The BFD session on r1–r2 is Up. Each side sends a control packet every 100 ms, and each packet restarts the other side's 300 ms detection timer.
    send:
      - {from: r1, to: r2, label: "BFD Up (100 ms)", color: "#1c7ed6", pdu: {proto: BFD Control, State: Up, Detect Mult: "3", Min Tx: 100 ms, Min Rx: 100 ms, Dst port: UDP 3784}, tag: [State, Min Tx]}
      - {from: r2, to: r1, label: "BFD Up (100 ms)", color: "#1c7ed6", at: 0.3, pdu: {proto: BFD Control, State: Up, Detect Mult: "3", Min Tx: 100 ms, Min Rx: 100 ms, Dst port: UDP 3784}, tag: [State, Min Tx]}
  - caption: Suppose r2 goes silent while r1's carrier stays up, for example with a switch between them or a hung r2. r1 only notices because r2's packets stop arriving. After three missed packets, 300 ms, BFD on r1 declares the session Down and tells IS-IS and zebra.
    send:
      - {from: r2, to: r1, label: "BFD (missed ×3)", color: "#c92a2a", drop: "300 ms, nothing heard", pdu: {proto: BFD Control, State: Up}}
    links: {r1:eth1: down}
    ports: {r1:eth1: {text: "BFD Down", tone: bad}}
  - caption: isisd switches r1's IS-IS routes and labels to the precomputed repair stack at once. Toward r3's loopback that stack is 16005, Adj r5→r4, Adj r4→r3, out eth2 along the south path r6, r5, r4.
    send:
      - {path: [r1, r6, r5, r4, r3], label: "repair stack", color: "#2b8a3e", pdu: {proto: MPLS, labels at r1: "16005, Adj r5→r4, Adj r4→r3", destination: "10.255.0.3 (r3)"}, tag: [labels at r1]}
  - caption: IS-IS floods the change and reconverges on the same south path, now with the single label 16003. h1's pings to h2 follow r1's BGP route via r3's loopback; in our runs it moved 70 to 120 ms after the adjacency went down, straight to 16003 on this path.
    send:
      - {path: [h1, r1, r6, r5, r4, r3, h2], label: "16003 + IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, labels at r1: "16003", destination: 192.168.2.10}, tag: [labels at r1]}
```

**Predict.** **Silence r1–r2** cuts `r2:eth1` off while `h1` pings `h2`. Traffic shifts from the north path (`r1–r2–r3`) to the south path (`r1–r6–r5–r4–r3`). How will the TTL of the Internet Control Message Protocol (ICMP) replies change?

**Task 1.** Configure BFD profile `fast` (`detect-multiplier 3`, `transmit-interval 100`, `receive-interval 100`). Enable IS-IS BFD on both ends of `r1–r2` (`r1:eth1`, `r2:eth1`) and of `r2–r3` (`r2:eth2`, `r3:eth1`):

```on:r1
configure terminal
bfd
 profile fast
  detect-multiplier 3
  transmit-interval 100
  receive-interval 100
 exit
exit
interface eth1
 isis bfd
 isis bfd profile fast
exit
end
```

```on:r2
configure terminal
bfd
 profile fast
  detect-multiplier 3
  transmit-interval 100
  receive-interval 100
 exit
exit
interface eth1
 isis bfd
 isis bfd profile fast
exit
interface eth2
 isis bfd
 isis bfd profile fast
exit
end
```

```on:r3
configure terminal
bfd
 profile fast
  detect-multiplier 3
  transmit-interval 100
  receive-interval 100
 exit
exit
interface eth1
 isis bfd
 isis bfd profile fast
exit
end
```

Verify the BFD sessions are `up` with `100` ms timers on `r1` and `r3`:

```on:r1
show bfd peers
```

```vendors
ios-xe:
  cmd: show bfd neighbors details
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/iproute_bfd/configuration/15-e/irbfd-bfd-static-route-supp.html
```

```on:r3
show bfd peers
```

On `r1`, `show bfd peers` confirms the negotiated asynchronous session to `r2` (`10.0.1.1`):

```text
BFD Peers:
	peer 10.0.1.1 local-address 10.0.1.0 vrf default interface eth1
		ID: 2353994963
		Remote ID: 2220784246
		Active mode
		Status: up
		Uptime: 4 second(s)
		Diagnostics: ok
		Remote diagnostics: ok
		Peer Type: dynamic
		RTT min/avg/max: 0/0/0 usec
		Local timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
			Echo receive interval: 50ms
			Echo transmission interval: disabled
		Remote timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
			Echo receive interval: 50ms
```

Key fields to check:

- **`ID` / `Remote ID`:** the local and peer 32-bit BFD discriminators.
- **`Status: up`** and **`Diagnostics: ok`:** both directions are alive.
- **`Peer Type: dynamic`:** IS-IS registered the peer automatically.
- **`Local timers` / `Remote timers`:** both ends agreed on `100 ms` TX/RX with multiplier `3`. That is `300 ms` detection. Asynchronous mode is BFD's primary mode, in which both ends keep sending control packets. The Echo function, which has the other system loop packets back, is disabled ([RFC 5880 §3.2](https://www.rfc-editor.org/rfc/rfc5880.html#section-3.2)).

**Task 2.** Fast reroute protects only the traffic that the router running it forwards. `r1`'s repair carries `h1`'s pings toward `h2`. But `h2`'s replies come back `r3 → r2 → r1`, and when `r1–r2` fails, it is `r2` that holds those packets. Give `r2` the same protection as `r1` and `r3` (TI-LFA with node protection and link fallback) on both of its core interfaces:

```on:r2
configure terminal
interface eth1
 isis fast-reroute ti-lfa node-protection link-fallback
exit
interface eth2
 isis fast-reroute ti-lfa node-protection link-fallback
exit
end
```

Check that `r2` now covers every destination, and look at its repair for `r1`'s Node Segment Identifier (Node-SID) `16001`:

```on:r2
show isis fast-reroute summary
show mpls table 16001
```

```text
Area core:
 IS-IS L2 IPv4 Fast ReRoute summary:

 Protection \ Priority     Critical  High      Medium    Low       Total
 ---------------------------------------------------------------------------
 Classic LFA               0         0         0         0         0
 Remote LFA                0         0         0         0         0
 Topology Independent LFA  0         0         5         6         11
 ECMP                      0         0         0         0         0
 Unprotected               0         0         0         0         0
 Protection coverage       0.00%     0.00%     100.00%   100.00%   100.00%

Local label: 16001 (installed)
 type: SR (IS-IS) remote label: 3 distance: 150
  via 10.0.1.0 dev eth1 (installed)
   [backup 0] type: SR (IS-IS) remote label: 16004/15000/16001 distance: 150
     via 10.0.2.1 dev eth2 (backup)
```

The primary path to `r1` is straight out `eth1` (remote label `3`, Implicit Null: `r1` is the next hop). The backup goes the other way round the ring:

1. out `eth2` to `r3`;
2. Node Segment Identifier (Node-SID) `16004` to `r4`;
3. `r4`'s Adjacency SID (Adj-SID) `15000` across the metric-100 link to `r5` (check it in `show isis database detail r4.00-00`; the Adj-SID numbers can differ after a restart);
4. then `16001` to `r1`.

`r1` itself is the destination here, so node protection can't avoid it: this is the link-fallback repair.

Now watch failover live. Steps 3 and 4 say what to look for:

1. In **Tests**, start **Steady ping h1 → h2 (30 s)** and open the **Flows** panel.
2. While pings cross `r1–r2–r3`, click **Silence r1–r2 (5 s, carrier stays up)** in **Tests**. For 5 seconds `r2` drops every packet that `eth1` sends or receives; the link itself stays up. Run `ip link show eth1` on `r1` during the cut: no `NO-CARRIER`, so only BFD can tell that `r2` is gone.
3. Watch the flow shift onto `r1–r6–r5–r4–r3` and return to `r1–r2–r3` once `r2` talks again.
   - In the ping output, the ICMP TTL drops during the cut from `61` (three routers: `r1`, `r2`, `r3` → `64 - 3 = 61`) to `59` (five routers: `r1`, `r6`, `r5`, `r4`, `r3` → `64 - 5 = 59`).
   - It returns to `61` a couple of seconds after the cut (2.0 to 2.4 s in our three runs).
   - Each of our three cuts, after Task 2, lost 6 pings at 0.2 s, about 1.2 s. Task 3 below takes most of that second away.
4. Now look for the repair stack itself. Pings to `h2` mostly skip it (see above), so aim at an IS-IS route.
   - Start **Watch r1's route to r3 loopback (12 s)**, **Count label stacks leaving r1 eth2 (10 s)** and **Ping h1 → r3 loopback (8 s, 20 a second)**, then, while they run, **Silence r1–r2 (5 s, carrier stays up)**.
   - `show ip route 10.255.0.3` on `r1` lists the repair. Yet with FRR's default SPF timers the kernel never used it in our nine cuts. The watch went from `16003` out `eth1` straight to `16003` out `eth2`, with no 3-label packet, and the ping lost about 25 of 160 echoes.
   - You repeat this after Task 3.
5. For comparison, run **Bounce r1–r2 link (down 5 s, then up)**. It shuts `r2:eth1`, and because `r1–r2` is a direct virtual Ethernet pair, `r1`'s `eth1` shows `NO-CARRIER` at once: `r1` reacts to the lost carrier without waiting for BFD.

<details class="deeper"><summary>Going deeper: why the lab sets lsp-gen-interval 1</summary>

The routers in this lab set `lsp-gen-interval 1` under `router isis core`. FRR's default is 30 seconds between two builds of the same LSP, so a link that came back within 30 seconds of failing would wait that long to be announced, and traffic would stay on the south path.

</details>

### What happened

When `r2` went silent, `r1:eth1` kept its carrier. BFD on `r1` heard nothing for 300 ms, declared the session Down, and told IS-IS. IS-IS switched its own routes and labels onto the repair stacks along `r1–r6–r5–r4–r3`, the post-convergence path TI-LFA had precomputed. `r2` did the same for traffic toward `r1`.

Once `r1` and `r2` flooded updated LSPs and the ring converged, labeled traffic stayed on `r1–r6–r5–r4–r3`, now with a single label instead of the 3-label repair stack. Before Task 3, even the pings to `r3`'s loopback, an IS-IS route, went straight to `16003`. After it, they ride the repair stack for a few tens of milliseconds first.

The pings still lost about a second. Task 3 and the Explore part show that the other routers' SPF timing, not the repair, set that time. Without BFD the same silence would have lasted until the 30-second IS-IS hold time. The Bounce test, which drops the carrier, needs no BFD at all.

Step through the cut you just ran, from the silence to the recovery, with the reply TTL you saw.

```show
title: "Silence r1–r2: detect, repair, converge, return"
text: Step through the 5-second silence on r1–r2 while h1 pings h2.
simplifies: Times are approximate and slowed down. Only the echo requests and their path are drawn.
tables:
  "h1's ping replies":
    columns: [phase, path, reply TTL]
    rows:
      - [before, "r1–r2–r3", "61"]
simulate:
  - caption: Steady ping crosses the north path. Three routers forward the reply, so h1 sees TTL 61.
    send: [{path: [h1, r1, r2, r3, h2], label: "16003 + IP", color: "#e8590c"}]
  - caption: r2:eth1 goes silent. r1's carrier stays up, but BFD hears nothing for 300 ms and declares r2 down.
    links: {r1:eth1: down}
    ports: {r1:eth1: {text: "BFD Down", tone: bad}}
  - caption: isisd switches r1's IS-IS routes and labels to the precomputed repair stacks at once, out eth2 on the south path. r2 does the same for traffic toward r1.
    ports: {r1:eth2: {text: backup active, tone: ok}}
    send: [{path: [r1, r6, r5, r4, r3], label: "16005·Adj·Adj", color: "#2b8a3e"}]
  - caption: IS-IS floods the change and converges. The best path is now this same south path, so r1 pushes 16003 for h1's pings. In our runs the replies came back about 1.2 s after the silence began, once every router on the ring had run SPF.
    send: [{path: [h1, r1, r6, r5, r4, r3, h2], label: "16003 + IP", color: "#e8590c"}]
    tables: {"h1's ping replies": {set: [[during, "r1–r6–r5–r4–r3", "59"]]}}
  - caption: After 5 seconds r2:eth1 talks again. BFD and IS-IS come up again, and traffic returns to the north path.
    links: {r1:eth1: up}
    ports: {r1:eth1: {text: "BFD Up", tone: ok}, r1:eth2: null}
    tables: {"h1's ping replies": {set: [[after, "r1–r2–r3", "61"]]}}
```

The same cut as a timeline, with the times measured in this lab:

```show
title: "The silence on a timeline, FRR default SPF timers"
text: Step through one 5-second silence of r2:eth1 after Task 2, column by column.
simplifies: Times are ranges from our runs after Task 2 (FRR default SPF timers); columns are not drawn to scale.
scene:
  type: lanes
  from: "srmpls-ti-lfa-bfd-failover, our measured runs after Task 2 (this README)"
  lanes: [{bfd: BFD on r1}, {isis: IS-IS on r1}, {route: r1 route to h2}, {ping: h1 ping replies}]
  slots: [{cut: "0 s: r2 goes silent"}, {det: "0.23–0.30 s"}, {mv: "+70–120 ms"}, {conv: "about 1.3 s"}, {talk: "5 s: r2 talks"}, {ret: "+2.0–2.4 s"}]
simulate:
  - caption: r2:eth1 drops everything, but r1's carrier stays up. BFD is still Up; the replies still show TTL 61.
    pins: {now: cut}
    mark: {bfd.cut: {text: Up, tone: ok}, ping.cut: {text: "TTL 61, north", tone: ok}}
  - caption: Three 100 ms packets missed. BFD declares r2 down and isisd drops the adjacency, switching IS-IS routes to their repair stacks at once.
    pins: {now: det}
    mark: {bfd.det: {text: Down, tone: bad}, isis.det: {text: repair stacks on, tone: warn}, ping.det: {text: lost, tone: bad}}
  - caption: "r1's BGP route for 192.168.2.0/24 moves 70 to 120 ms after the adjacency went down, straight to 16003 on the south path."
    pins: {now: mv}
    mark: {route.mv: {text: "16003 out eth2", tone: info}, ping.mv: {text: lost, tone: bad}}
  - caption: "The replies return about 1.3 s after the silence began, once every router on the ring has run SPF. Five routers now forward them: TTL 59."
    pins: {now: conv}
    mark: {isis.conv: {text: converged south, tone: ok}, ping.conv: {text: "TTL 59, south", tone: warn}}
  - caption: After 5 seconds r2 talks again. BFD and the adjacency come back up.
    pins: {now: talk}
    mark: {bfd.talk: {text: Up, tone: ok}}
  - caption: "TTL 61 is back 2.0 to 2.4 s after r2 talked again, on the north path. Task 3 takes most of the 1.3 s away."
    pins: {now: ret}
    mark: {route.ret: {text: "north again", tone: ok}, ping.ret: {text: "TTL 61, north", tone: ok}}
```

<details class="deeper"><summary>Going deeper: where the milliseconds go inside FRR</summary>

The plain idea: failover time is detection plus reaction, and in software routers the reaction
part is not free.

1. **Detection: 300 ms with this lab's `fast` profile (100 ms × 3).** `bfdd` on `r1` stops hearing `r2`. After three intervals it moves
   the session to Down with diagnostic 1 (Control Detection Time Expired).
2. **Notification.** `bfdd` tells its clients through `zebra`'s client protocol (the Zebra Application Programming Interface, ZAPI). `isisd`
   registered this peer when you typed `isis bfd`, which is why `show bfd peers` says
   `Peer Type: dynamic`.
3. **Adjacency down.** `isisd` drops the `r1–r2` adjacency at once instead of waiting 30 s, and
   switches the affected IS-IS routes to their precomputed TI-LFA backups before any new SPF run.
   In one run we traced, `r1`'s routes to the loopbacks took their repair stacks within a millisecond of each other,
   about 50 ms before SPF replaced them; `r1`'s BGP route toward `h2` changed only with the SPF result.
4. **Programming.** `zebra` writes the new next hops and label stacks into the Linux kernel. The
   time grows with the number of routes that must be rewritten one by one and depends on the
   platform; this lab has a handful. Rewriting every BGP route on its own is what BGP Prefix Independent Convergence (PIC) avoids, by organizing
   the Forwarding Information Base (FIB) in a hierarchy that routes share
   ([draft-ietf-rtgwg-bgp-pic](https://datatracker.ietf.org/doc/draft-ietf-rtgwg-bgp-pic/)).
5. **Reconvergence, later.** `r1` floods a new LSP without the adjacency, every router reruns SPF,
   and `r1` replaces the repair stack with plain `16003` on the same interface.

For a silent neighbor, a capture would show the boundary: the last BFD packet from `r2`, about 300 ms of
silence, then the first echo request to `r3`'s loopback leaving `r1 eth2` with three labels. Routers that run BFD in line-card hardware
and preinstall the backup in the forwarding chip can shorten steps 1–4; how much
depends on the platform, the software release and the timers you configure.

</details>

> **Think about it:** When `r2:eth1` comes back up, `r1` moves back to `r1–r2`, and `r5` and `r6` turn their traffic for Site B north again. In which order must the three routers update, so that no packet bounces between two of them?

```quiz
question: "Suppose r2 hangs and stops sending while r1's eth1 keeps carrier. Without BFD, how long until r1 stops using the dead path?"
choices:
  - text: "Up to 30 seconds, until the IS-IS hold time expires"
    correct: true
    why: "With carrier up, only missing Hellos reveal the failure: 3 s × 10 = 30 s in FRR by default. BFD cuts that to 300 ms."
  - text: "300 ms, because TI-LFA is configured"
    why: "TI-LFA provides the backup but needs something to detect the failure. Without BFD, detection waits for IS-IS."
  - text: "Instantly, because the interface goes down"
    why: "Here the carrier stays up. Only a cable or port failure drops it, as the Bounce test in this lab does."
```

```quiz
question: "During the cut, h1's ping replies show TTL 59 instead of 61. Why?"
choices:
  - text: "The traffic crosses five routers (r1, r6, r5, r4, r3) instead of three"
    correct: true
    why: "Each router on the path decrements the TTL once; the south path has two more routers."
  - text: "Each label in the repair stack costs one TTL"
    why: "TTL is decremented per hop, not per label pushed."
  - text: "BFD packets lower the TTL of the ping"
    why: "BFD packets are separate; they don't touch the ping's TTL."
```

```quiz
question: "r1 sets 100 ms intervals, but r2 is configured with transmit-interval 300. How long does r1 now take to detect r2 going silent?"
choices:
  - text: "900 ms: r2 sends every max(300, 100) = 300 ms, and r1 waits three intervals"
    correct: true
    why: "The sending interval is the slower of the sender's TX and the receiver's RX, and detection is Detect Mult times that."
  - text: "300 ms, as r1 configured"
    why: "r1 can't make r2 send faster than r2 wants; detection follows r2's actual sending interval."
  - text: "100 ms, the faster of the two"
    why: "BFD always negotiates the slower rate so neither router is overwhelmed."
```

## Task 3: the same SPF timers on every router

BFD noticed the silence in 0.3 s, and `r1` and `r2` had their repairs ready, yet the pings lost more than a second. The rest is SPF scheduling.

With FRR's default, `isisd` runs SPF as soon as something changes, unless it ran one less than a second ago. Then it waits out the rest of that second (`show isis summary` shows `minimum interval  : 1`). A failure changes several LSPs a few milliseconds apart (`r1`'s and `r2`'s, each without the other). So a router that ran SPF on the first one can sit out most of a second before it acts on the next.

Until it does, it still forwards along the old picture of the ring. In one of our runs `r4` kept sending `r1`'s Node-SID `16001` back toward `r3` for 1.3 s (the Explore part has the details).

RFC 8405 describes an SPF back-off algorithm meant to be used with the same values on every router, so that they all recompute at about the same time (RFC 8405 §1).

The problem it solves is disagreement. Each vendor had its own back-off algorithm, so in a mixed network one router might run SPF at once while its neighbor waited. Different waiting times mean more and longer micro-loops, because for that long the two forward by different maps ([RFC 8405 §1](https://www.rfc-editor.org/rfc/rfc8405.html#section-1)). The algorithm itself isn't clever, and doesn't have to be. What counts is that everyone runs the same one.

In short: react fast to the first change, slow down if changes keep coming, and calm down again after a quiet spell. The card below steps through it.

<details class="deeper"><summary>Going deeper: the RFC 8405 states and timers in full</summary>

A router starts in **`QUIET`**. The first change schedules an SPF after `INITIAL_SPF_DELAY` (50 ms), moves the router to **`SHORT_WAIT`** and starts two more timers, `TIME_TO_LEARN_INTERVAL` (500 ms) and `HOLDDOWN_INTERVAL` (10000 ms).

In `SHORT_WAIT` a further change gets an SPF after `SHORT_SPF_DELAY` (200 ms), unless one is already scheduled. When the 500 ms learning time runs out, the router moves to **`LONG_WAIT`**, where a change waits `LONG_SPF_DELAY` (5000 ms): changes still coming after half a second look like an unstable network.

Every change restarts the 10-second holddown, and when it runs out with nothing new, the router is back in `QUIET` (RFC 8405 §5).

Each state stands for a guess about what is going on ([RFC 8405 §4](https://www.rfc-editor.org/rfc/rfc8405.html#section-4)). One change is probably one link, so waiting gains nothing. More changes soon after are probably one bigger failure, such as a whole router, so it pays to wait a little and compute once for all of them. Changes that keep coming mean trouble, so the router slows down to protect its processor. The switch to the slow state goes by the clock rather than by counting SPF runs, because routers receive the same changes at different moments and would count differently.

</details>

Task 3 uses the five default values RFC 8405 §6 gives (50 ms, 200 ms, 5000 ms, 10000 ms and 500 ms). §7 adds the catch. The algorithm only helps against micro-loops when every router in the area uses the same values; a partial roll-out can make them worse. So set it on all six routers, not only on the ones at the failure.

Even then the remedy is partial. It evens out only the wait before SPF. Flooding, the calculation and the loading of the new routes still take different times on different routers, so RFC 8405 promises fewer and shorter micro-loops, not none ([RFC 8405 §8](https://www.rfc-editor.org/rfc/rfc8405.html#section-8)).

```show
title: RFC 8405 back-off on one router
text: Step through r4's states as a failure changes several LSPs and the network calms down again.
simplifies: "Only the state and the wait before the next SPF are shown; times are the RFC 8405 §6 defaults this task sets. Columns are not to scale."
scene:
  type: lanes
  from: "RFC 8405 §5 (states) and §6 (default values), as set by Task 3"
  lanes: [{state: "r4's state"}, {wait: "next SPF waits"}]
  slots: [{quiet: "calm"}, {first: "first change"}, {more: "within 500 ms"}, {long: "after 500 ms"}, {back: "10 s after the last"}]
simulate:
  - caption: "Nothing has changed for a while, so r4 is calm (QUIET). The next change gets an SPF 50 ms later (INITIAL_SPF_DELAY). The wait is short because RFC 8405 assumes that a first change is a single event."
    pins: {now: quiet}
    mark: {state.quiet: {text: "calm (QUIET)", tone: ok}, wait.quiet: {text: "50 ms", tone: info}}
  - caption: "r1's and r2's new LSPs arrive a few milliseconds apart. One SPF 50 ms after the first covers both. r4 starts its 500 ms learning timer and moves to a short wait (SHORT_WAIT)."
    pins: {now: first}
    mark: {state.first: {text: "short wait (SHORT_WAIT)", tone: warn}, wait.first: {text: "200 ms", tone: info}}
  - caption: "Another change inside the first 500 ms gets an SPF 200 ms later (SHORT_SPF_DELAY)."
    pins: {now: more}
    mark: {state.more: {text: "short wait (SHORT_WAIT)", tone: warn}, wait.more: {text: "200 ms", tone: info}}
  - caption: "When the 500 ms run out (TIME_TO_LEARN), r4 moves to a long wait (LONG_WAIT). A change now waits 5 s (LONG_SPF_DELAY), so a flapping link can't keep the CPU busy."
    pins: {now: long}
    mark: {state.long: {text: "long wait (LONG_WAIT)", tone: bad}, wait.long: {text: "5000 ms", tone: info}}
  - caption: "10 seconds after the last change (HOLDDOWN_INTERVAL), r4 is calm again, ready to react within 50 ms. Every router uses the same timers, so they reach the new path at about the same time."
    pins: {now: back}
    mark: {state.back: {text: "calm (QUIET)", tone: ok}, wait.back: {text: "50 ms", tone: info}}
```

**Task 3.** On all six routers, switch IS-IS to the RFC 8405 back-off with the RFC's default values:

```on:r1
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
end
```

```on:r2
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
end
```

```on:r3
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
end
```

```on:r4
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
end
```

```on:r5
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
end
```

```on:r6
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
end
```

Check one router; every router should print the same timers:

```on:r4
show isis spf-delay-ietf
```

```text
vrf    : default
Area core:
  Level-2:
    SPF delay status: Not scheduled
    Using draft-ietf-rtgwg-backoff-algo-04
    Current state:     QUIET
    Init timer:        50 msec
    Short timer:       200 msec
    Long timer:        5000 msec
    Holddown timer:    10000 msec
                       Inactive
    TimeToLearn timer: 500 msec
                       Inactive
    First event:       (never)
    Last event:        (never)
```

<details class="deeper"><summary>Going deeper: reading the output</summary>

`Using draft-ietf-rtgwg-backoff-algo-04` is FRR's name for the algorithm: the Internet-Draft that became RFC 8405. Before the task the same command says `Using legacy backoff algo`, and `show isis summary` now prints `minimum interval  : 1 (not used, IETF SPF delay activated)`.

</details>

Now run the same experiment again. Start **Steady ping h1 → h2 (30 s)** and, while it runs, **Silence r1–r2 (5 s, carrier stays up)**. In our three runs after Task 3, the ping lost 1, 2 and 2 replies instead of 6 (FRR default, measured on the same lab the same evening: 6, 6, 6). With a probe sending 100 pings a second, the longest gap in the replies was:

| SPF timers on every router | Longest gap in h1's replies, three runs |
|---|---|
| FRR default (after Task 2) | 1.32 s, 1.37 s, 1.28 s |
| RFC 8405 back-off (after Task 3) | 0.38 s, 0.33 s, 0.37 s |

TTL `61` also came back sooner, 1.4 s after `r2` talked again (2.0 to 2.4 s before Task 3). Leave 10 seconds between cuts. A cut started 1 s after the previous one got TTL `61` back only after 6.4 s, while `r1`'s `show isis spf-delay-ietf` read `LONG_WAIT` with an SPF `Pending`.

Now repeat step 4 of the previous part: the three tests, then **Silence r1–r2**. The watch now prints `16005/15001/15001` out `eth2` for 30 to 50 ms before `16003`. That is Node-SID `16005` to `r5`, then the Adj-SIDs `r5→r4` and `r4→r3`, which can differ after a restart. The ping lost 5 or 6 echoes. The count caught one 3-label packet in five of our six runs.

### What happened

Values vary from run to run. What is left is mostly BFD's 0.3 s detection.

<details class="deeper"><summary>Going deeper: the replies with TTL 57, and why the repair stack shows 59</summary>

Look closely at the reply TTL in a fast probe and you may catch a few replies, in our runs the first four or five after the gap, with TTL `57`: seven routers.

Those are `h2`'s replies caught between two routers' SPF runs. `r3` hasn't finished yet and still sends them to `r2`. `r2` has finished, and sends them back out `eth2` with its new single label `16001`; a capture on `r2`'s `eth2` shows `MPLS (label 16001, tc 0, [S], ttl 62)` for exactly those replies. They go through `r3` again and round the south path to `r1` (`r3`, `r2`, `r3`, `r4`, `r5`, `r6`, `r1`: `64 - 7 = 57`). A moment later `r3` has run its own SPF and sends them south directly, TTL `59`.

A reply on `r2`'s 3-label repair stack, `16004/15001/16001`, would have shown `59`, not `57`, although it crosses the same seven routers. We installed that stack on `r2` by hand and pinged: `h1` saw TTL 59. Linux counts a hop only when it writes a label or an Internet Protocol (IP) header. When `r3` pops `16004` and `r4` pops the Adj-SID `15001`, another label lies underneath, and the kernel leaves that label's TTL as `r2` wrote it (`mpls_forward()` in `net/mpls/af_mpls.c`). RFC 3032 §2.4.2 wants the outgoing TTL written into the new top label, which would make it `57`.

</details>

```quiz
question: "Only r1 and r2, the routers at the failure, get the RFC 8405 timers; r3 to r6 keep FRR's default. What does RFC 8405 say about that?"
choices:
  - text: "It can make micro-loops more frequent or longer; all routers in the area should use the same values"
    correct: true
    why: "RFC 8405 §7: the algorithm helps only when every router in the area runs it with the same parameters. The routers that keep the old timing still decide when the ring has a consistent picture."
  - text: "It's enough, because only the routers at the failure run SPF"
    why: "Every router that receives the new LSPs runs SPF. In our runs it was r4, in the middle of the south path, that kept the old route longest."
  - text: "It makes no difference, because TI-LFA covers the gap"
    why: "TI-LFA repairs traffic on r1 and r2 only; the other routers still forward on their old routes until their own SPF runs."
```

## Explore: measure the failover

The viewer can repeat the failure as a measured run while `h1` pings `h2` 100 times a second, with
the failure, fast reroute, BFD and the SPF timers as levers. On the lab page, click **⛶ Open the viewer**;
it opens on its **Experiments** tab. Pick the levers and click **▶ Run**. Each run shows the
downtime, when the failure was noticed and how, and the events behind it (adjacency down, Link
State PDU flooding, `r1`'s and `r3`'s route change toward the probe), each with where it was measured.
**Reset** puts the lab's design back: TI-LFA on `r1` and `r2`, BFD on, RFC 8405 SPF timers on every router (Task 3).

The SPF timers lever sets the same thing on all six routers. **FRR default** is what the routers ran
before Task 3: SPF at once, unless one ran less than a second ago (`minimum interval: 1`).
**RFC 8405 back-off** is Task 3's setting, with the RFC 8405 §6 default values, the same on every router.

These are our runs. Values vary from run to run.

| Failure | Fast reroute | BFD | SPF timers | Noticed after | Downtime |
|---|---|---|---|---|---|
| `r1–r2` goes silent | TI-LFA on `r1` and `r2` | on | FRR default | 0.23–0.24 s | 1.29 s, 1.31 s, 1.29 s |
| `r1–r2` goes silent | off | on | FRR default | 0.25–0.30 s | 1.33 s, 1.28 s, 1.28 s |
| `r1–r2` goes silent | TI-LFA on `r1` and `r2` | on | RFC 8405 | 0.22–0.24 s | 0.52 s, 0.39 s, 0.39 s |
| `r1–r2` goes silent | TI-LFA on `r1` only | on | RFC 8405 | 0.24–0.27 s | 0.38 s, 0.33 s, 0.36 s |
| `r1–r2` goes silent | off | on | RFC 8405 | 0.23–0.26 s | 0.38 s, 0.39 s, 0.36 s |
| `r1–r2` goes silent | TI-LFA on `r1` and `r2` | off | RFC 8405 | 29.2 s (hold time) | 29.7 s |
| Pull the `r1–r2` cable | TI-LFA on `r1` and `r2` | on | RFC 8405 | 0.005–0.007 s (interface down) | 0.08 s, 0.09 s, 0.09 s |
| Pull the `r1–r2` cable | TI-LFA on `r1` only | on | RFC 8405 | 0.005 s | 0.19 s, 0.19 s |
| Pull the `r1–r2` cable | off | on | RFC 8405 | 0.004–0.009 s | 0.243 s, 0.245 s, 0.238 s |
| Pull the `r1–r2` cable | TI-LFA on `r1` and `r2` | on | FRR default | 0.005–0.006 s | 0.08 s, 0.09 s, 1.02 s |
| Pull the `r1–r2` cable | TI-LFA on `r1` only | on | FRR default | 0.007–0.009 s | 0.95 s, 0.96 s |
| Pull the `r1–r2` cable | off | on | FRR default | 0.005–0.006 s | 0.19 s, 1.14 s |

In one line: BFD makes a silent failure fast, the SPF timers decide most of what is left, and TI-LFA's benefit shows when the cable is pulled. Compare your runs with ours, then open the fold.

<details class="deeper"><summary>Going deeper: what the runs show, case by case</summary>

- **BFD is what makes a silent failure fast.** With BFD on, a router at the failure noticed it after
  0.22 to 0.30 s: three missed 100 ms packets. With BFD off, nothing noticed until the IS-IS hold time
  ran out, 29.2 s into the run, and the probe was down for 29.7 s.
- **With FRR's default SPF timing, a silent failure cost about 1.3 s whatever fast reroute did.** In
  those runs `r1`'s route toward `h2` changed 0.07 s after `r1` noticed, yet traffic came back about a
  second later. The routers that were still wrong are the ones in the middle of the south path: in one
  run we watched `r4`'s label table, and its entry for `r1`'s Node-SID `16001` kept pointing back
  toward `r3` until 1.30 s: any reply that reached `r4` before then was sent back the way it came,
  a micro-loop, until `r4` caught up. Changing only the SPF timers to RFC 8405's brought the same failure down to
  0.33 to 0.52 s, so the waiting was SPF scheduling, not detection and not the repair.
- **For a silent failure, TI-LFA made no measurable difference here,** on `r1`, on both, or off. What is
  left after BFD's 0.3 s is under 0.2 s, and the probe's pings use BGP routes (`192.168.2.0/24` via
  `r3`'s loopback, and back via `r1`'s). In every run `r1`'s route moved 70 to 120 ms after `r1`'s
  adjacency went down, straight onto the new path, with TI-LFA or without it.
- **With a pulled cable, TI-LFA's benefit shows.** With RFC 8405 timers, TI-LFA on `r1` and `r2` cut the
  outage from about 0.24 s to 0.08 to 0.09 s. On `r1` alone it was 0.19 s: `h1`'s pings were repaired, but
  `h2`'s replies waited at `r2` for SPF, which is why Task 2 gives `r2` the same protection. With FRR's
  default timers the same runs swung between under 0.1 s and about 1 s, depending on whether a router's
  next SPF fell inside its one-second wait.

</details>

## Summary

- A backup is useful only once the router notices the failure. When carrier stays up, IS-IS alone waits out its 30-second hold time.
- BFD reports a silent neighbor after three missed 100 ms packets, 300 ms.
- The receiver uses the multiplier its neighbor sent, and the slower side sets the sending rate.
- BFD only reports. IS-IS drops the adjacency and moves its routes to the repair stacks.
- Each router repairs only what it forwards, so r2 needs protection for the replies.
- With different SPF timing, routers forward by different maps. RFC 8405's back-off helps only if every router uses the same values.
- You cut the silent-failure outage from about 1.3 s to 0.33–0.52 s by changing the SPF timers. TI-LFA's own gain showed when the cable was pulled.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Bidirectional Forwarding Detection (BFD) | Small control packets that test the path between two neighbors, for any protocol that asks | BFD control packets, GTSM, and the state machine |
| Hold time | How long IS-IS waits without Hellos before it drops an adjacency; 30 seconds here | Why the IS-IS hold time is too slow |
| Discriminator | Each router's 32-bit identifier for a BFD session | BFD control packets, GTSM, and the state machine |
| Generalized TTL Security Mechanism (GTSM) | Sending with TTL 255 and dropping anything that arrives lower, so only the link itself can be the source | BFD control packets, GTSM, and the state machine |
| Detect multiplier | How many missed packets in a row mean that the neighbor is dead | Timer negotiation and detection maths |
| Detection time | The sender's multiplier times its sending interval; 300 ms here | Timer negotiation and detection maths |
| Micro-loop | Packets bouncing between routers that forward by different views of the network | From BFD Down to live failover |
| SPF back-off | A rule for how long to wait before the next SPF run when changes keep coming | Task 3: the same SPF timers on every router |
| Quiet, short wait, long wait | The three RFC 8405 states: react fast, group a few changes, then slow down | Task 3: the same SPF timers on every router |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-ti-lfa-bfd-failover
```

## Security lens

- Aggressive BFD timers (300 ms detection) amplify control-plane Denial of Service (DoS). A burst of packet loss, or central processing unit (CPU) starvation on a router without hardware BFD offload, can drop BFD sessions and trigger network-wide SPF churn.
- Spoofed BFD `Down` packets on a shared segment can tear down IS-IS adjacencies instantly and force traffic onto an attacker-chosen path.
- Notice it: `show bfd peers` shows `Down` state or rising session flap counters, and `show isis neighbor` shows frequent adjacency resets.
- Stop it: enforce GTSM (`TTL = 255` per RFC 5881) against senders beyond the link, protect the router control plane with Control Plane Policing (CoPP), and pair BFD with IS-IS interface dampening.
- Know the limit: GTSM can't tell an attacker on the shared segment from the real neighbor. RFC 5880 defines BFD authentication for that ([RFC 5880 §9](https://www.rfc-editor.org/rfc/rfc5880.html#section-9)), but the FRR 10.4 BFD documentation (read in the source tree, not run) describes no command for it; later FRR documentation does list an authentication option, so check your release. Until it is configured, keep untrusted hosts off the segments between routers.

## Further consideration

1. **Holddown timers and link flapping:** BFD detects a clean fiber cut in 300 ms, which is dangerous on a flapping transceiver. How do BFD holddown, IS-IS interface dampening, and prefix prioritization work together so a flapping link does not thrash SPF and TI-LFA tables across the domain?
2. **Micro-loop avoidance during link restoration:** A TI-LFA repair can't loop while it is in use, but it plays no part in *restoration* (when `r1–r2` comes back up). Why is it harmless if `r1` updates its Forwarding Information Base (FIB) first, and risky if `r6` or `r5` updates before the router it will now send through? How does Segment Routing micro-loop avoidance make the order irrelevant?
3. **BFD in hardware:** here `bfdd` runs in software, and the Explore runs noticed a silent failure after 0.22–0.30 s. If BFD ran on a line card with much shorter timers, which rows of the Explore table would change, and which would not?

## Reference

- [RFC 5880 §6.2, §6.8.2–§6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8): BFD state machine, per-direction timer negotiation and detection time (`Detect Mult × Interval`)
- [RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881.html#section-5): Single-hop BFD TTL=255 security check
- [RFC 5880 §1, §2, §3, §7, §9](https://www.rfc-editor.org/rfc/rfc5880.html#section-1): why BFD was written (Introduction); the three-way handshake and two-way operation, asynchronous mode and the Echo function, processor load, what GTSM and authentication each protect against
- [RFC 5882 §2, §10.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-2): BFD as an adviser to its clients, no discovery of its own, and the one-second limit of IS-IS Hellos
- [RFC 9855 §1](https://www.rfc-editor.org/rfc/rfc9855.html#section-1): micro-loops when the repair is released before other routers converge
- [RFC 8405 §1, §4, §8](https://www.rfc-editor.org/rfc/rfc8405.html#section-4): why one common algorithm, the reasoning behind each delay, and its partial effect on micro-loops
- [FRR isisd/isis_circuit.c (10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_circuit.c): the interface-down handler starts the switch to backup routes itself
- [FRR isisd/isis_bfd.c (10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_bfd.c): the BFD session is requested when the IS-IS adjacency comes up
- [RFC 3032 §2.4.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.4.2): the outgoing TTL goes into the top label "independent of whether any labels are pushed or popped"
- [Linux net/mpls/af_mpls.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c): `mpls_forward()` decrements only the top entry and, on a pop that exposes another label, pushes nothing
- [RFC 9855 §4](https://www.rfc-editor.org/rfc/rfc9855.html#section-4): TI-LFA post-convergence path selection
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `bfd`, `profile`, `transmit-interval`, `receive-interval`, `detect-multiplier`, and `show bfd peers`; `bfdd` timer defaults and profiles
- [RFC 8405 §5, §6](https://www.rfc-editor.org/rfc/rfc8405.html#section-6): SPF back-off algorithm states and the recommended values (50 ms, 200 ms, 5000 ms, 500 ms, 10000 ms); same delays on every router to reduce micro-loops (§1, §7, §8)
- [FRR isisd/isis_spf.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_spf.c): `_isis_spf_schedule`, legacy minimum SPF interval versus `spf-delay-ietf` back-off
- [FRR isisd/isis_adjacency.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_adjacency.c): `isis_adj_state_change` starts fast reroute (`isis_adj_route_switchover`) when an adjacency leaves Up
- [draft-ietf-rtgwg-bgp-pic](https://datatracker.ietf.org/doc/draft-ietf-rtgwg-bgp-pic/): BGP Prefix Independent Convergence, restoring traffic in a time that does not depend on the number of prefixes by sharing forwarding elements in a hierarchy (abstract)
- [FRR isisd/isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): `DEFAULT_LSP_LIFETIME` 1200, `DEFAULT_HELLO_INTERVAL` 3, `DEFAULT_HELLO_MULTIPLIER` 10 (IS-IS hold time)
