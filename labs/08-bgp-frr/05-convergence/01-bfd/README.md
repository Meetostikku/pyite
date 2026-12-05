# Sub-second failure detection with BFD for BGP

## Scenario

Backbone **Autonomous System (AS) 65000** connects west Provider Edge (PE) `pe1` to dual-homed Customer Edge (CE) `ce` (AS 65100); every router runs Free Range Routing (FRR) through two equal-cost exits — `pe2` (north) and `pe3` (south) — coordinated by Route Reflector (RR) `rr1`. Everything is up and `h1` can ping `h2`, yet a silent failure on `pe2–ce` waits up to **180 seconds** for FRR's Border Gateway Protocol (BGP) Hold Timer to expire. Your job is to attach Bidirectional Forwarding Detection (BFD) to both External Border Gateway Protocol (eBGP) sessions for sub-second failure detection.

| Node | Platform | Role / AS | Customer eBGP link |
|---|---|---|---|
| `pe2` | FRR | North exit PE, AS 65000 | `eth3` `10.0.6.0/31` → `ce` (`10.0.6.1`) |
| `pe3` | FRR | South exit PE, AS 65000 | `eth3` `10.0.7.0/31` → `ce` (`10.0.7.1`) |
| `ce` | FRR | Dual-homed customer, AS 65100 | `eth1` `10.0.6.1/31` → `pe2`, `eth2` `10.0.7.1/31` → `pe3` |
| `h1`, `h2` | Host | Source / customer host | `192.168.1.10/24` → `pe1`, `192.168.2.10/24` → `ce` |

## Concepts for this lab

Border Gateway Protocol (BGP) relies on Transmission Control Protocol (TCP) keepalives and its Hold Timer (`180` s on FRR with `frr defaults traditional`; many other platforms default to `90` s) to detect dead peers. On a direct point-to-point fiber, losing physical carrier can trigger fast link-down teardown — yet behind an optical switch, media converter, or Internet Exchange Point (IXP) switch fabric, physical carrier stays **up** even when forwarding dies completely. Left to BGP timers alone, `pe2` keeps blackholing traffic toward `ce` for up to 3 minutes.

Why not simply shrink BGP's own Hold Timer to 1 second? BGP's control-plane daemon (`bgpd`) is busy processing routing updates, policies, and best-path calculations; forcing it to service sub-second TCP keepalives loads the Central Processing Unit (CPU) and causes false session flaps whenever a peer sends a burst of routes.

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

Because BFD is protocol-independent, a single BFD session on a link can protect BGP, Intermediate System to Intermediate System (IS-IS), and static routes at once without duplicating heartbeats. Keep one important limit in mind when tuning timers: aggressive software timers (such as `10 ms × 3`) on a busy CPU can miss three packets during a brief scheduling pause and trigger false flaps, which is why hardware-offloaded routers run `10–50 ms` while software routers like FRR default to `300 ms × 3` (`900 ms`).

In `show bfd peers brief` and `show bfd peer 10.0.6.1`, verify `status up`, `transmit-interval 300`, `receive-interval 300`, `detect-multiplier 3`, and diagnostic `ok` (which changes to `control-detection-time-expired` on a real failure), plus rising `control-packet-input` and `control-packet-output` counters proving heartbeats are flowing in both directions. You can also open **Capture** on `pe2–ce` with the **BFD** preset (`udp port 3784`) to see the live 24-byte control packets carrying `State: Up` and `Your Discriminator`. See `bgp-reading-mpbgp-and-convergence` for the full convergence toolkit.

## Before you start

- `bgp-policy-communities-customer-signaling-frr`: BGP policy and communities.
- `routing-bfd`: BFD control packets and detection timers.

## Decoupling liveness with BFD for BGP

BGP checks whether a peer is alive with Transmission Control Protocol (TCP) keepalives and a Hold Timer (180 s on FRR `traditional`). If a path breaks silently behind an optical switch or media converter — so physical link carrier stays up — BGP keeps sending customer traffic into a black hole for up to 3 minutes.

**BFD** (Request for Comments (RFC) 5880 / RFC 5882) moves liveness checks out of BGP into a tiny, dedicated heartbeat over User Datagram Protocol (UDP) port 3784. Think of a security guard checking a door every 300 milliseconds instead of asking the busy building manager (BGP) to check it once a minute.

With FRR's defaults (`300 ms` interval × detect multiplier `3`), BFD notices a dead neighbor in **`900 ms`**. The instant BFD flips `Up → Down`, `bfdd` notifies `bgpd`, which tears down the BGP session and withdraws affected routes immediately without waiting for the Hold Timer.

```show
title: BFD liveness monitoring on pe2–ce and pe3–ce (UDP 3784)
text: After Task 1, Live mode animates real BFD control packets crossing pe2–ce every 300 ms.
live: {link: "pe2:eth3", filter: "udp port 3784", match: "Up", label: "BFD Up", color: "#1c7ed6"}
simulate:
  - {from: pe2, to: ce, label: "BFD Up (300 ms)", at: 0, every: 1.5, color: "#1c7ed6"}
  - {from: ce, to: pe2, label: "BFD Up (300 ms)", at: 0.7, every: 1.5, color: "#1c7ed6"}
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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
```

Verify both BFD sessions reach `up` and inspect their negotiated intervals on `pe2` and `pe3`:

```on:pe2
show bfd peers brief
show bfd peer 10.0.6.1
```

```on:pe3
show bfd peers brief
```

You should see `10.0.6.1` (`pe2`) and `10.0.7.1` (`pe3`) in status `up` with `receive-interval 300`, `transmit-interval 300`, and `detect-multiplier 3`. Click **▶ Live** on the **Show in action** card above (or open **Capture** on `pe2–ce` with the **BFD** preset) to watch real UDP 3784 packets ticking every 300 ms.

### What happened

Adding `neighbor <ip> bfd` registered both eBGP peers with FRR's `bfdd` daemon, which brought up single-hop BFD sessions on `eth3`. Failure detection dropped from `180 s` to `900 ms` — a 200× speedup — without burdening `bgpd` with sub-second TCP keepalives.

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
