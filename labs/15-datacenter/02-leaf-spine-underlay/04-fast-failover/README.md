# Fast failure detection and failover

## Scenario

Your leaf-spine fabric now runs active-active Equal-Cost Multi-Path (ECMP) with valley-free routing, but every External Border Gateway Protocol (eBGP) session still uses the default 30-second keepalive and 90-second hold time. A silent control-plane failure could blackhole half of your east-west flows for a minute and a half. In this lab you tighten eBGP timers and test a spine link failure.

| Node | Role | Peer group | Underlay peers |
|------|------|------------|----------------|
| `leaf1` | Leaf (Autonomous System (AS) `65101`) | `spines` | `10.0.1.1` (`spine1`), `10.0.2.1` (`spine2`) |
| `leaf2` | Leaf (AS `65102`) | `spines` | `10.0.3.1` (`spine1`), `10.0.4.1` (`spine2`) |
| `h1`, `h2` | Servers | — | `192.168.1.10` ↔ `192.168.2.10` |

## Concepts for this lab

With ECMP and valley-free routing in place (`dc-reading-clos-underlay`), the remaining underlay question is how quickly a leaf detects a failed spine and withdraws it from the Forwarding Information Base (FIB).

### Hard failures vs soft failures

When a direct copper or fiber cable is unplugged, the Ethernet physical layer detects loss of carrier immediately and transitions the interface operational state to `down`. Fast external fallover tears down the eBGP session in milliseconds, withdraws all routes learned over that peering from the Routing Information Base (RIB), and rewrites the FIB's ECMP next-hop group to point solely at the surviving spine—limiting packet loss to a handful of milliseconds.

**Soft failures** behave very differently. A unidirectional fiber break, a silent failure inside an intermediate optical switch, or a wedged routing process leaves the physical Ethernet interface `up`. Without a protocol heartbeat, Border Gateway Protocol (BGP) has no signal that the peer is unreachable and keeps forwarding half of the fabric's 5-tuple flows into a dead next hop until its **Hold Timer** expires—a 90-second blackhole under default timers.

Failover is also a two-sided event across the fabric. When `leaf1–spine1` fails, `leaf1` immediately removes `10.0.1.1` from its own ECMP group, while `spine1` detects the dead peering and sends BGP `UPDATE` withdrawals for `192.168.1.0/24` and `10.255.0.11/32` down to `leaf2` so `leaf2` stops hashing return traffic toward `spine1` and shifts all return flows onto `spine2`.

### BGP hold-time negotiation and BFD

Under Request for Comments (RFC) 4271 §4.2, each BGP peer advertises its proposed **Hold Time** inside its `OPEN` message (default `90 s`, with `KEEPALIVE` sent every `30 s`). Both peers adopt the **smaller** of the two proposed hold times and set their keepalive interval to one-third of that negotiated value. The smallest legal non-zero Hold Time is `3 s` (`0` disables keepalives altogether). Setting `keepalive-interval 3` and `hold-time 9` on the leaves therefore lowers both the leaves *and* the spines to `3 s / 9 s` automatically without editing spine configs.

```figure
type: header
title: BGP OPEN message (RFC 4271 §4.1, §4.2), showing the Hold Time
fields:
  - {name: Marker, bits: 128, about: "All ones; a fixed pattern that marks the start of every BGP message"}
  - {name: Length, bits: 16, about: "Total size of the message in bytes, header included"}
  - {name: Type, bits: 8, value: 1, about: "Message type: 1 means OPEN"}
  - {name: Version, bits: 8, value: 4, about: "BGP version number"}
  - {name: My Autonomous System, short: My AS, bits: 16, about: "The sender's Autonomous System Number (ASN)"}
  - {name: Hold Time, bits: 16, highlight: true, about: "Seconds the sender will wait without hearing from its peer before declaring the session dead"}
  - {name: BGP Identifier, bits: 32, about: "The sender's Router ID"}
  - {name: Optional Parameters Length, short: Opt Param Len, bits: 8, about: "Size in bytes of the optional parameters (such as capabilities) that follow"}
  - {name: Optional Parameters, bytes: var, about: "Optional parameters, such as capabilities"}
```

Setting BGP timers much lower than `3 s / 9 s` risks false session flaps during brief control-plane processor spikes, because BGP runs in software over Transmission Control Protocol (TCP). Production fabrics therefore pair moderate BGP timers (`3 s / 9 s`) with **Bidirectional Forwarding Detection (BFD)** (RFC 5880, `routing-bfd`). BFD exchanges tiny User Datagram Protocol (UDP) port `3784` control packets on a dedicated fast path at millisecond intervals (for example `50 ms` × detection multiplier `3` = `150 ms`). When three consecutive BFD packets vanish, BFD signals BGP to tear down the session immediately—combining sub-second failover with control-plane stability.

### Reading the `show` output in this lab

In `info from state network-instance default protocols bgp neighbor 10.0.1.1 timers`:

| Field | Meaning |
|---|---|
| `hold-time` / `keepalive-interval` | Locally configured values proposed in `leaf1`'s `OPEN` message (`9` / `3`) |
| `negotiated-hold-time` | The active hold time agreed by both peers (`min(local, remote) = 9 s`) |
| `negotiated-keepalive-interval` | Active heartbeat interval (`negotiated-hold-time / 3 = 3 s`) |

## Before you start

- `dc-leaf-spine-underlay-valley-routes`: valley-free leaf export policies.

## Why default BGP timers are too slow for a fabric

Tightening BGP timers from `30 s / 90 s` to `3 s / 9 s` cuts soft-failure blackhole time tenfold while staying safe against brief control-plane bursts.

```show
title: 3 s KEEPALIVE heartbeat on leaf1–spine1
text: After Task 1, Live mode shows real BGP KEEPALIVE packets crossing leaf1–spine1 every 3 seconds.
live: {link: "leaf1:e1-1", filter: "tcp port 179", match: "KEEPALIVE", label: "KEEPALIVE", color: "#2b8a3e"}
simulate:
  - {from: leaf1, to: spine1, label: "KEEPALIVE (3 s)", at: 0, every: 3, count: 3, color: "#2b8a3e"}
  - {from: spine1, to: leaf1, label: "KEEPALIVE (3 s)", at: 1.5, every: 3, count: 3, color: "#1c7ed6"}
```

**Predict.** After changing timers on `leaf1` and `leaf2`, if you pull the cable on `leaf1–spine1` while running **Steady ping h1 → h2**, does `h1` lose connectivity permanently or fail over to `spine2`?

**Task 1.** Lower the eBGP timers on the `spines` peer group to `keepalive-interval 3` and `hold-time 9` on both `leaf1` and `leaf2`.

```on:leaf1
enter candidate
set / network-instance default protocols bgp group spines timers keepalive-interval 3 hold-time 9
commit now
```

```vendors
eos:
  cmd: |
    router bgp 65101
     neighbor spines timers 3 9
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

```on:leaf2
enter candidate
set / network-instance default protocols bgp group spines timers keepalive-interval 3 hold-time 9
commit now
```

Verify the negotiated timers on `leaf1`:

```on:leaf1
info from state network-instance default protocols bgp neighbor 10.0.1.1 timers
```

```text
    hold-time 9
    keepalive-interval 3
    negotiated-hold-time 9
    negotiated-keepalive-interval 3
```

Optional failover drill: start **Steady ping h1 → h2 (20 s)** in **Tests**, right-click `leaf1–spine1` and choose **Take link down (pull the cable)** (or run `labctl link dc-leaf-spine-underlay leaf1:e1-1 down`), watch traffic shift to `spine2` in **Flows**, and then **Bring link up** before checking your work.

### What happened

Committing the tighter timers caused SR Linux to renegotiate both sessions with `Hold Time = 9` in the `OPEN` message, so both spines adopted `negotiated-hold-time 9` and `negotiated-keepalive-interval 3` (RFC 4271 §4.2). When `leaf1–spine1` drops, `leaf1` removes `10.0.1.1` from its ECMP next-hop group immediately and keeps forwarding over `10.0.2.1` (`spine2`). You can replay the withdrawal in **Flows → History**.

<details class="deeper"><summary>Going deeper: timer changes on live sessions</summary>

RFC 4271 §4.2 negotiates hold time only inside `OPEN` messages. On SR Linux, editing `timers` on an active peer group automatically resets and renegotiates the session so the new hold time takes effect without a manual clear; on some other platforms, timer changes only take effect after the next session reset.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-fast-failover
```

## Security lens

- Aggressive BGP hold timers make control-plane processor exhaustion attacks easier: if an attacker floods the control plane with packets and delays `KEEPALIVE` processing for 9 seconds, every fabric session flaps at once.
- A rogue peer offering `Hold Time = 0` disables keepalives altogether unless rejected by a minimum-hold-time setting, hiding a dead session indefinitely.
- Notice it: `show network-instance default protocols bgp neighbor` shows rising session flap counts or a `negotiated-hold-time` of `0`.
- Stop it: protect the control plane with Control Plane Policing (CoPP) so BGP `KEEPALIVE` packets are prioritized, enforce a `minimum-hold-time`, and offload sub-second liveness detection to hardware-accelerated BFD.

## Further consideration

1. Suppose `spine1–leaf2` fails while `leaf1–spine1` stays up. Trace what happens to packets `leaf1` hashes onto `spine1` during the milliseconds before `spine1`'s BGP withdrawal reaches `leaf1`, and how a leaf-spine fabric minimizes that blackhole window.
2. Why do large data centers prefer pairing standard BGP timers (such as 3 s / 9 s) with BFD rather than setting BGP's own hold time to 1 second?

## Reference

- [RFC 4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271#section-4.2): BGP OPEN hold-time negotiation and KEEPALIVE interval
- [RFC 5880 §4](https://www.rfc-editor.org/rfc/rfc5880#section-4): Bidirectional Forwarding Detection (BFD) for sub-second link failure detection
- [Nokia SR Linux 25.10 BGP Configuration Guide](https://documentation.nokia.com/srlinux/): BGP `timers` configuration and live renegotiation
