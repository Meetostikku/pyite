# Fast failure detection with BFD and live failover

## Scenario

Both `r1` and `r3` now have `100.00%` Topology-Independent Loop-Free Alternate (TI-LFA) node-protection coverage pre-computed in Intermediate System to Intermediate System (IS-IS) and Zebra. However, a backup stack is useless until the router notices the primary link has failed. In this lab you pair Bidirectional Forwarding Detection (BFD) with IS-IS along the north path (`r1–r2–r3`) and bounce `r1–r2` to watch live failover onto `r1–r6–r5–r4–r3`.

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

**Why IS-IS holdtime is too slow.** On direct dark fiber, physical Loss of Signal (LOS) drops the local interface immediately and triggers failover in milliseconds. When a link crosses an optical transponder, a Layer 2 (L2) switch, or a virtual bridge, the local interface stays **up** even when the remote router stops forwarding. Without fast liveness detection, IS-IS waits for its full 30-second holdtime (`Hello interval 3 s × Holddown count 10` in Free Range Routing, FRR) before tearing down the adjacency and activating TI-LFA — turning a sub-second backup into a 30-second outage.

**BFD control packets, GTSM security, and state machine (Request for Comments, RFC 5880 §6.8; RFC 5881 §5).** BFD sends lightweight 24-byte control packets over User Datagram Protocol (UDP) port `3784` between directly connected neighbors, carrying each router's 32-bit discriminator (`My Discriminator` and echoed `Your Discriminator`), session `State`, `Detect Mult`, `Desired Min TX` (Transmit) Interval, and `Required Min RX` (Receive) Interval. Single-hop BFD enforces the Generalized TTL Security Mechanism (GTSM, `TTL = 255`): every packet is transmitted with `TTL = 255`, and any arriving packet with `TTL < 255` is dropped so off-link attackers cannot spoof session teardowns.

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Receive peer Down (echoes nothing)
  Init --> Up: Receive peer Init or Up
  Down --> Up: Receive peer Init
  Up --> Down: Detection timer expires (3 missed packets)
```

**Timer negotiation and detection math.** Each peer advertises how fast it wants to send (`Desired Min TX`) and the fastest rate it can accept (`Required Min RX`). Both sides negotiate the slower of the two — `Sending Interval = max(local TX, remote RX)` — so a fast router never overwhelms a slower neighbor. Detection Time equals `remote Detect Mult × Sending Interval`. With `100 ms` TX, `100 ms` RX, and multiplier `3` on both ends, either router declares the link dead after **three missed packets (`300 ms`)**; if one side instead requested `50 ms` TX while the peer required `100 ms` RX, both would settle at `100 ms` (`300 ms` detection).

**From BFD Down to live failover and `show bfd peers`.** When `r2:eth1` stops sending, `bfdd` on `r1` expires its `300 ms` timer, moves `Up → Down`, and notifies `isisd` and `zebra`, which immediately switches traffic onto `r1–r6–r5–r4–r3`. When IS-IS subsequently floods new Link State Protocol Data Units (LSPs) and converges, packets stay on that exact same south path (now with single label `16003` instead of the 3-label repair stack) with zero second reroute. In `show bfd peers`, verify `ID` / `Remote ID` (the 32-bit discriminators), `Status: up`, `Diagnostics: ok`, `Peer Type: dynamic` (registered automatically by IS-IS), and `Local timers` / `Remote timers` (`100ms` TX/RX, multiplier `3`, Echo disabled).

## Triggering TI-LFA in 300 ms

When `r2:eth1` goes down, `r1` cannot rely on local carrier loss across the virtual link if the peer simply stops sending; BFD detects three missed `100 ms` control packets in `300 ms` and triggers immediate switchover onto `r1–r6–r5–r4–r3`.

```show
title: BFD fast detection (300 ms) and post-convergence failover on r1–r2
text: After Task 1, Live mode animates real BFD control packets on r1–r2. Simulate shows BFD detecting the cut and r1 switching traffic onto r1–r6–r5–r4–r3.
live: {link: "r1:eth1", filter: "udp port 3784", match: "Up", label: "BFD Up (100 ms)", color: "#1c7ed6"}
simulate:
  - {from: r1, to: r2, label: "BFD Up (100 ms)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "BFD Up (100 ms)", at: 0.3, color: "#1c7ed6"}
  - {from: r1, to: r2, label: "r1–r2 CUT (3 missed = 300 ms)", at: 1.2, color: "#c92a2a"}
  - {path: [h1, r1, r6, r5, r4, r3, h2], label: "TI-LFA / post-conv path", at: 2.2, color: "#2b8a3e"}
```

**Predict.** When **Bounce r1–r2 link** shuts `r2:eth1` while `h1` pings `h2`, how will the Internet Control Message Protocol (ICMP) reply Time to Live (TTL) change as traffic shifts from the 2-transit-hop north path (`r1–r2–r3`) to the 4-transit-hop south path (`r1–r6–r5–r4–r3`)?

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
		ID: 576691055
		Remote ID: 3501953002
		Active mode
		Status: up
		Diagnostics: ok
		Remote diagnostics: ok
		Peer Type: dynamic
		Local timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
			Echo transmission interval: disabled
		Remote timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
```

Key fields to check: **`ID` / `Remote ID`** are the local and peer 32-bit BFD discriminators; **`Status: up`** and **`Diagnostics: ok`** confirm bidirectional liveness; **`Peer Type: dynamic`** shows IS-IS registered the peer automatically; and **`Local timers` / `Remote timers`** confirm both ends agreed on `100 ms` TX/RX with multiplier `3` (`300 ms` detection, async mode with Echo disabled).

Now watch failover live:

1. In **Tests**, start **Steady ping h1 → h2 (30 s)** and open the **Flows** panel.
2. While pings cross `r1–r2–r3`, click **Bounce r1–r2 link (down 5 s, then up)** in **Tests** (shuts `r2:eth1` for 5 seconds, then restores it).
3. Watch the flow shift onto `r1–r6–r5–r4–r3` and return to `r1–r2–r3` once `r2:eth1` recovers. In the ping output, ICMP TTL drops from `61` (three routers: `r1`, `r2`, `r3` → `64 - 3 = 61`) to `59` (five routers: `r1`, `r6`, `r5`, `r4`, `r3` → `64 - 5 = 59`) during the cut and returns to `61` on recovery.

### What happened

When `r2:eth1` went down, BFD on `r1:eth1` detected the loss within 300 ms instead of waiting 30 seconds for IS-IS holdtime, tore down the IS-IS adjacency, and shifted traffic immediately onto `r1–r6–r5–r4–r3` — the exact post-convergence path TI-LFA had pre-computed. Once `r1` and `r2` flooded updated Link State Protocol Data Units (LSPs) and the ring converged, packets stayed on `r1–r6–r5–r4–r3` (now with a single label `16003` instead of the 3-label repair stack) with zero second reroute.

> **Think about it:** When `r2:eth1` comes back up, `r1` may converge back to `r1–r2` before `r5` and `r6` finish processing the new LSP. How can that cause a brief return micro-loop?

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

- [RFC 5880 §6.8](https://www.rfc-editor.org/rfc/rfc5880#section-6.8): Bidirectional Forwarding Detection (BFD) state machine and detection time (`Detect Mult × Interval`)
- [RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881#section-5): Single-hop BFD TTL=255 security check
- [RFC 9855 §4](https://www.rfc-editor.org/rfc/rfc9855#section-4): TI-LFA post-convergence path selection
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `bfd`, `profile`, `transmit-interval`, `receive-interval`, `detect-multiplier`, and `show bfd peers`
