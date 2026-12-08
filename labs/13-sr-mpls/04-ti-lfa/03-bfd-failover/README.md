# Fast failure detection with BFD and live failover

## Scenario

Both `r1` and `r3` now have `100.00%` Topology-Independent Loop-Free Alternate (TI-LFA) node-protection coverage pre-computed in Intermediate System to Intermediate System (IS-IS) and Zebra. However, a backup stack is useless until the router notices the primary link has failed. In this lab you pair Bidirectional Forwarding Detection (BFD) with IS-IS along the north path (`r1–r2–r3`) and silence `r1–r2`, with its carrier still up, to watch live failover onto `r1–r6–r5–r4–r3`.

| Link | Endpoints | BFD profile | Timers | Detection time |
|------|-----------|-------------|--------|----------------|
| `r1–r2` | `r1 eth1` (`10.0.1.0`) ↔ `r2 eth1` (`10.0.1.1`) | `fast` | 100 ms tx / 100 ms rx, mult 3 | 300 ms |
| `r2–r3` | `r2 eth2` (`10.0.2.0`) ↔ `r3 eth1` (`10.0.2.1`) | `fast` | 100 ms tx / 100 ms rx, mult 3 | 300 ms |

## Before you start

- `srmpls-reading-fast-reroute`: BFD state machine, timer negotiation, Generalized TTL Security Mechanism (GTSM) with Time to Live (TTL) = `255`, and post-convergence failover.
- `srmpls-ti-lfa-node-protection`: TI-LFA `node-protection link-fallback` on `r1` and `r3`.
- `routing-bfd`: BFD control packets, timers, and state transitions.

## Concepts for this lab

In the previous two labs you gave `r1` and `r3` pre-computed TI-LFA node-protection backup stacks in Zebra, ready to activate (`srmpls-reading-fast-reroute` covers TI-LFA and BFD together). A pre-computed backup only saves traffic, however, if the Point of Local Repair (PLR) detects the failure quickly.

**Why IS-IS holdtime is too slow.** On direct dark fiber, physical Loss of Signal (LOS) drops the local interface as soon as the hardware notices, and failover starts without waiting for any protocol timer. When a link crosses an optical transponder, a Layer 2 (L2) switch, or a virtual bridge, the local interface stays **up** even when the remote router stops forwarding. Without fast liveness detection, IS-IS waits for its full 30-second holdtime (`Hello interval 3 s × Holddown count 10` in Free Range Routing, FRR) before tearing down the adjacency and activating TI-LFA — turning a sub-second backup into a 30-second outage.

**BFD control packets, GTSM security, and state machine (Request for Comments, RFC 5880 §6.8; RFC 5881 §5).** BFD sends lightweight 24-byte control packets over User Datagram Protocol (UDP) port `3784` between directly connected neighbors, carrying each router's 32-bit discriminator (`My Discriminator` and echoed `Your Discriminator`), session `State`, `Detect Mult`, `Desired Min TX` (Transmit) Interval, and `Required Min RX` (Receive) Interval. Single-hop BFD enforces the Generalized TTL Security Mechanism (GTSM, `TTL = 255`): every packet is transmitted with `TTL = 255`, and any arriving packet with `TTL < 255` is dropped so off-link attackers cannot spoof session teardowns.

Step through a BFD session coming up on `r1–r2`. Each side learns the other's discriminator from the first packet it hears.

```show
title: The BFD three-way handshake on r1–r2
text: Step through Down, Init and Up, with discriminators and TTL 255.
simplifies: Packets are drawn once per step; really they repeat every 100 ms or slower until Up. Discriminator values are taken from the show output below.
tables:
  "r1: BFD session to 10.0.1.1":
    columns: [field, value]
    rows:
      - [State, Down]
      - [My Discriminator, "576691055"]
      - [Your Discriminator, "0 (unknown)"]
simulate:
  - caption: Both ends send Down, TTL 255, on UDP port 3784. r1 doesn't know r2's discriminator yet, so it sends Your Discriminator 0.
    send:
      - {from: r1, to: r2, label: "BFD Down", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "BFD Down", color: "#1c7ed6"}
    ports: {r1:eth1: {text: Init, tone: warn}, r2:eth1: {text: Init, tone: warn}}
    tables: {"r1: BFD session to 10.0.1.1": {set: [[State, Init], [Your Discriminator, "3501953002"]]}}
  - caption: Hearing Down, each side moves to Init and echoes the other's discriminator. Hearing Init, each moves to Up.
    send:
      - {from: r1, to: r2, label: "BFD Init", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "BFD Init", color: "#1c7ed6"}
    ports: {r1:eth1: {text: Up, tone: ok}, r2:eth1: {text: Up, tone: ok}}
    tables: {"r1: BFD session to 10.0.1.1": {set: [[State, Up]]}}
  - caption: Up. Packets now flow every 100 ms both ways. A packet arriving with TTL below 255 would be dropped, so only a directly connected router can keep this session alive.
    send:
      - {from: r1, to: r2, label: "BFD Up", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "BFD Up", color: "#2b8a3e"}
```

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Receive peer Down (echoes nothing)
  Init --> Up: Receive peer Init or Up
  Down --> Up: Receive peer Init
  Up --> Down: Detection timer expires (3 missed packets)
```

**Timer negotiation and detection math.** Each peer advertises how fast it wants to send (`Desired Min TX`) and the fastest rate it can accept (`Required Min RX`). Each direction is negotiated on its own (RFC 5880 §6.8.2): a router sends at `max(its own Desired Min TX, the peer's Required Min RX)`, so a fast router never overwhelms a slower neighbour. The receiver's Detection Time is the sender's `Detect Mult × that sending interval` (§6.8.4). With `100 ms` TX, `100 ms` RX and multiplier `3` on both ends, either router declares the link dead after **three missed packets (`300 ms`)**. If `r1` asked to send every `50 ms` but `r2` required at least `100 ms` between packets, `r1` would still send every `100 ms`; the `r2 → r1` direction depends only on `r2`'s transmit and `r1`'s receive settings.

Step through the detection timer on `r1` after `r2` falls silent.

```show
title: Three missed packets, 300 ms
text: Step through r1 counting down its detection time while carrier stays up.
simplifies: The timer is shown in 100 ms steps; real BFD adds up to 25% jitter to transmit times.
tables:
  "r1: BFD to r2":
    columns: [time since last packet, state]
    rows:
      - ["0 ms", Up]
simulate:
  - caption: r2's last packet arrives. r1 restarts its detection timer, Detect Mult 3 × 100 ms = 300 ms.
    send: [{from: r2, to: r1, label: "BFD Up", color: "#2b8a3e"}]
  - caption: r2 stops forwarding, but the virtual link keeps r1's carrier up, so the interface stays up. 100 ms pass without a packet.
    send: [{from: r2, to: r1, label: "BFD Up", color: "#2b8a3e", drop: "never sent"}]
    tables: {"r1: BFD to r2": {set: [["0 ms", "Up (100 ms silent)"]]}}
  - caption: 200 ms, still nothing. Without BFD, IS-IS would wait for its 30-second holdtime.
    tables: {"r1: BFD to r2": {set: [["0 ms", "Up (200 ms silent)"]]}}
  - caption: At 300 ms the detection time expires. r1 declares the session Down and tells isisd and zebra.
    ports: {r1:eth1: {text: "BFD Down", tone: bad}}
    tables: {"r1: BFD to r2": {set: [["0 ms", "Down (300 ms)"]]}}
```

**From BFD Down to live failover and `show bfd peers`.** When `r2:eth1` stops sending, `bfdd` on `r1` expires its `300 ms` timer, moves `Up → Down`, and notifies `isisd` and `zebra`, which immediately switches traffic onto `r1–r6–r5–r4–r3`. When IS-IS subsequently floods new Link State Protocol Data Units (LSPs) and converges, packets stay on that exact same south path (now with single label `16003` instead of the 3-label repair stack) with zero second reroute. In `show bfd peers`, verify `ID` / `Remote ID` (the 32-bit discriminators), `Status: up`, `Diagnostics: ok`, `Peer Type: dynamic` (registered automatically by IS-IS), and `Local timers` / `Remote timers` (`100ms` TX/RX, multiplier `3`, Echo disabled).

## Triggering TI-LFA in 300 ms

When `r2:eth1` goes down, `r1` cannot rely on local carrier loss across the virtual link if the peer simply stops sending; BFD detects three missed `100 ms` control packets in `300 ms` and triggers immediate switchover onto `r1–r6–r5–r4–r3`.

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
  - caption: zebra activates the precomputed TI-LFA backup at once. h1's traffic for h2 leaves r1 out eth2 with the repair stack and follows the south path r6, r5, r4 to r3.
    send:
      - {path: [h1, r1, r6, r5, r4, r3, h2], label: "TI-LFA / post-conv path", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, labels at r1: "16005, Adj r5→r4, 16003", destination: 192.168.2.10}, tag: [labels at r1]}
  - caption: IS-IS floods the change and reconverges on the same south path, now with the single label 16003. Because TI-LFA repaired onto the post-convergence path, traffic does not move a second time.
```

**Predict.** When **Silence r1–r2** cuts `r2:eth1` off while `h1` pings `h2`, how will the Internet Control Message Protocol (ICMP) reply Time to Live (TTL) change as traffic shifts from the 2-transit-hop north path (`r1–r2–r3`) to the 4-transit-hop south path (`r1–r6–r5–r4–r3`)?

**Task 1.** Configure BFD profile `fast` (`detect-multiplier 3`, `transmit-interval 100`, `receive-interval 100`) and enable IS-IS BFD on both ends of `r1–r2` (`r1:eth1`, `r2:eth1`) and `r2–r3` (`r2:eth2`, `r3:eth1`):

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bfd/configuration/15-e/irb-bfd-15-e-book/irb-bfd-static-route.html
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

Key fields to check: **`ID` / `Remote ID`** are the local and peer 32-bit BFD discriminators; **`Status: up`** and **`Diagnostics: ok`** confirm bidirectional liveness; **`Peer Type: dynamic`** shows IS-IS registered the peer automatically; and **`Local timers` / `Remote timers`** confirm both ends agreed on `100 ms` TX/RX with multiplier `3` (`300 ms` detection, async mode with Echo disabled).

Now watch failover live:

1. In **Tests**, start **Steady ping h1 → h2 (30 s)** and open the **Flows** panel.
2. While pings cross `r1–r2–r3`, click **Silence r1–r2 (5 s, carrier stays up)** in **Tests**. For 5 seconds `r2` drops every packet that `eth1` sends or receives; the link itself stays up. Run `ip link show eth1` on `r1` during the cut: no `NO-CARRIER`, so only BFD can tell that `r2` is gone.
3. Watch the flow shift onto `r1–r6–r5–r4–r3` and return to `r1–r2–r3` once `r2` talks again. In the ping output, ICMP TTL drops from `61` (three routers: `r1`, `r2`, `r3` → `64 - 3 = 61`) to `59` (five routers: `r1`, `r6`, `r5`, `r4`, `r3` → `64 - 5 = 59`) during the cut, and returns to `61` a few seconds after it (about 2–3 seconds in our runs). Each cut lost about one second of pings in our runs (5 or 6 at 0.2 s; it varies from run to run): `r1` moves its traffic 300 ms after `r2`'s last BFD packet, but `h2`'s replies cross `r2`, which has no TI-LFA and must notice the failure (by BFD too) and recompute its own routes.
4. For comparison, run **Bounce r1–r2 link (down 5 s, then up)**. It shuts `r2:eth1`, and because `r1–r2` is a direct virtual Ethernet pair, `r1`'s `eth1` shows `NO-CARRIER` at once: `r1` reacts to the lost carrier without waiting for BFD.

The routers in this lab set `lsp-gen-interval 1` under `router isis core`. FRR's default is 30 seconds between two builds of the same LSP, so a link that came back within 30 seconds of failing would wait that long to be announced, and traffic would stay on the south path.

### What happened

When `r2` went silent, `r1:eth1` kept its carrier. BFD on `r1` heard nothing for 300 ms, declared the session Down, and told IS-IS and zebra, which shifted traffic immediately onto `r1–r6–r5–r4–r3` — the exact post-convergence path TI-LFA had pre-computed. Once `r1` and `r2` flooded updated Link State Protocol Data Units (LSPs) and the ring converged, packets stayed on `r1–r6–r5–r4–r3` (now with a single label `16003` instead of the 3-label repair stack) with zero second reroute. Without BFD the same silence would have lasted until the 30-second IS-IS hold time; the Bounce test, which drops the carrier, needs no BFD at all.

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
  - caption: zebra activates the precomputed backup at once. Packets leave eth2 with the repair stack on the south path.
    ports: {r1:eth2: {text: backup active, tone: ok}}
    send: [{path: [h1, r1, r6, r5, r4, r3, h2], label: "16005·Adj·16003", color: "#2b8a3e"}]
    tables: {"h1's ping replies": {set: [[during, "r1–r6–r5–r4–r3", "59"]]}}
  - caption: IS-IS floods the change and converges. The best path is now this same south path, so r1 just pushes 16003. Traffic does not move again.
    send: [{path: [r1, r6, r5, r4, r3], label: "16003", color: "#e8590c"}]
  - caption: After 5 seconds r2:eth1 talks again. BFD and IS-IS come up again, and traffic returns to the north path.
    links: {r1:eth1: up}
    ports: {r1:eth1: {text: "BFD Up", tone: ok}, r1:eth2: null}
    tables: {"h1's ping replies": {set: [[after, "r1–r2–r3", "61"]]}}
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
   switches the affected routes to their precomputed TI-LFA backups before any new Shortest Path First (SPF) run.
4. **Programming.** `zebra` writes the new next hops and label stacks into the Linux kernel. The
   time grows with the number of routes that must be rewritten one by one and depends on the
   platform; this lab has a handful. Rewriting every Border Gateway Protocol (BGP) route on its own is what BGP Prefix Independent Convergence (PIC) and hierarchical
   Forwarding Information Bases (FIBs) on
   hardware routers avoid.
5. **Reconvergence, later.** `r1` floods a new LSP without the adjacency, every router reruns SPF,
   and `r1` replaces the repair stack with plain `16003` on the same interface.

For a silent neighbor, a capture would show the boundary: the last BFD packet from `r2`, about 300 ms of
silence, then the first echo request leaving `r1 eth2` with three labels. Routers that run BFD in line-card hardware
and preinstall the backup in the forwarding chip can shorten steps 1–4 a great deal; how much
depends on the platform, the software release and the timers you configure.

</details>

> **Think about it:** When `r2:eth1` comes back up, `r1` may converge back to `r1–r2` before `r5` and `r6` finish processing the new LSP. How can that cause a brief return micro-loop?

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-ti-lfa-bfd-failover
```

## Security lens

- Aggressive BFD timers (300 ms detection) amplify control-plane Denial of Service (DoS): a burst of packet loss or Central Processing Unit (CPU) starvation on a router without hardware BFD offload can drop BFD sessions and trigger network-wide Shortest Path First (SPF) churn.
- Spoofed BFD `Down` packets on a shared segment can tear down IS-IS adjacencies instantly and force traffic onto an attacker-chosen path.
- Notice it: `show bfd peers` shows `Down` state or rising session flap counters, and `show isis neighbor` shows frequent adjacency resets.
- Stop it: enforce Generalized TTL Security Mechanism (GTSM, `TTL = 255` per RFC 5881), protect the router control plane with Control Plane Policing (CoPP), and pair BFD with IS-IS interface dampening.

## Further consideration

1. **Holddown timers and link flapping:** BFD detects a clean fiber cut in 300 ms, which is dangerous on a flapping transceiver. How do BFD holddown, IS-IS interface dampening, and prefix prioritization work together so a flapping link does not thrash SPF and TI-LFA tables across the domain?
2. **Micro-loop avoidance during link restoration:** TI-LFA prevents micro-loops during the *failure* window. Why does *restoration* (when `r1–r2` comes back up) still risk a transient loop if `r1` switches back before `r6` and `r5` update their Forwarding Information Bases (FIBs), and how does Segment Routing micro-loop avoidance solve it?

## Reference

- [RFC 5880 §6.2, §6.8.2–§6.8.4](https://www.rfc-editor.org/rfc/rfc5880#section-6.8): Bidirectional Forwarding Detection (BFD) state machine, per-direction timer negotiation and detection time (`Detect Mult × Interval`)
- [RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881#section-5): Single-hop BFD TTL=255 security check
- [RFC 9855 §4](https://www.rfc-editor.org/rfc/rfc9855#section-4): TI-LFA post-convergence path selection
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `bfd`, `profile`, `transmit-interval`, `receive-interval`, `detect-multiplier`, and `show bfd peers`
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `bfdd` timer defaults and profiles
- [FRR isisd/isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): `DEFAULT_LSP_LIFETIME` 1200, `DEFAULT_HELLO_INTERVAL` 3, `DEFAULT_HELLO_MULTIPLIER` 10 (IS-IS hold time)
