# Fast failure detection and failover

## Scenario

Your leaf-spine fabric now runs active-active Equal-Cost Multi-Path (ECMP) with valley-free routing, but every External Border Gateway Protocol (eBGP) session still uses FRR's default 60-second keepalive and 180-second hold time. A silent control-plane failure could blackhole half of your east-west flows for three minutes. In this lab you tighten eBGP timers and test a spine link failure.

| Node | Role | Peer group | Underlay peers |
|------|------|------------|----------------|
| `leaf1` | Leaf (Autonomous System (AS) `65101`) | `spines` | `10.0.1.1` (`spine1`), `10.0.2.1` (`spine2`) |
| `leaf2` | Leaf (AS `65102`) | `spines` | `10.0.3.1` (`spine1`), `10.0.4.1` (`spine2`) |
| `h1`, `h2` | Servers | — | `192.168.1.10` ↔ `192.168.2.10` |

## Concepts for this lab

With ECMP and valley-free routing in place (`dc-reading-clos-underlay`), the remaining underlay question is how quickly a leaf detects a failed spine and withdraws it from the Forwarding Information Base (FIB).

### Hard failures vs soft failures

When a direct copper or fiber cable is unplugged, the Ethernet physical layer detects loss of carrier immediately and transitions the interface operational state to `down`. FRR's **fast external failover** (on by default) tears down every eBGP session on that interface at once, withdraws all routes learned over that peering from the Routing Information Base (RIB), and rewrites the FIB's ECMP next-hop group to point solely at the surviving spine—limiting packet loss to a handful of milliseconds.

**Soft failures** behave very differently. A unidirectional fiber break, a silent failure inside an intermediate optical switch, or a wedged routing process leaves the physical Ethernet interface `up`. Without a protocol heartbeat, Border Gateway Protocol (BGP) has no signal that the peer is unreachable and keeps forwarding half of the fabric's 5-tuple flows into a dead next hop until its **Hold Timer** expires—a 180-second blackhole under FRR's default timers.

Failover is also a two-sided event across the fabric. When `leaf1–spine1` fails, `leaf1` immediately removes `10.0.1.1` from its own ECMP group, while `spine1` detects the dead peering and sends BGP `UPDATE` withdrawals for `192.168.1.0/24` and `10.255.0.11/32` down to `leaf2` so `leaf2` stops hashing return traffic toward `spine1` and shifts all return flows onto `spine2`.

### BGP hold-time negotiation and BFD

Under Request for Comments (RFC) 4271 §4.2, each BGP peer advertises its proposed **Hold Time** inside its `OPEN` message. RFC 4271 suggests `90 s`; FRR's `frr defaults traditional` proposes `180 s` and sends a `KEEPALIVE` every `60 s`. Both peers adopt the **smaller** of the two proposed hold times, and each sends keepalives at one-third of that negotiated value (or its own configured keepalive, if smaller). The smallest legal non-zero Hold Time is `3 s` (`0` disables keepalives altogether). Setting `timers 3 9` on the leaves therefore lowers both the leaves *and* the spines to `3 s / 9 s` without editing spine configs.

Because the Hold Time travels only in the `OPEN` message, a new value can't reach a session that is already up. On FRR, changing `timers` stores the new value and waits: the running session keeps its old timers until it restarts. You restart it with `clear bgp *` (all sessions) or `clear bgp 10.0.1.1` (one peer). A hard clear drops the TCP session and the routes learned over it for a moment; on a live fabric you clear one spine at a time, so ECMP carries traffic on the other.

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

Setting BGP timers much lower than `3 s / 9 s` risks false session flaps during brief control-plane processor spikes, because BGP runs in software over Transmission Control Protocol (TCP). Production fabrics therefore pair moderate BGP timers (`3 s / 9 s`) with **Bidirectional Forwarding Detection (BFD)** (RFC 5880, `routing-bfd-frr`). BFD exchanges tiny User Datagram Protocol (UDP) port `3784` control packets on a dedicated fast path at millisecond intervals (for example `50 ms` × detection multiplier `3` = `150 ms`). When three consecutive BFD packets vanish, BFD signals BGP to tear down the session immediately—combining sub-second failover with control-plane stability. On FRR that is `neighbor spines bfd`, served by the `bfdd` daemon.

### Reading the `show` output in this lab

`show bgp neighbors 10.0.1.1` prints two timer lines near the top:

| Field | Meaning |
|---|---|
| `Hold time is 9 seconds, keepalive interval is 3 seconds` | The **negotiated** values the running session uses (`min(local, remote)` hold time, and the keepalive derived from it) |
| `Configured hold time is 9 seconds, keepalive interval is 3 seconds` | What this router proposes in its next `OPEN`; it differs from the line above until the session restarts |
| `Connections established 2; dropped 1` | How many times this session came up and went down since FRR started |
| `Last reset 00:00:10, Notification sent (Hold Timer Expired)` | When and why the session last went down |

## Before you start

- `dc-leaf-spine-underlay-valley-routes-frr`: valley-free leaf export route-maps.
- `bgp-ebgp-fundamentals-timers-liveness-frr`: keepalives and hold-time negotiation between two routers.

## Why default BGP timers are too slow for a fabric

Tightening BGP timers from `60 s / 180 s` to `3 s / 9 s` cuts soft-failure blackhole time twentyfold while staying safe against brief control-plane bursts.

```show
title: 3 s KEEPALIVE heartbeat on leaf1–spine1
text: After Task 1, Live mode shows real BGP KEEPALIVE packets crossing leaf1–spine1 every 3 seconds.
live: {link: "leaf1:eth1", filter: "tcp port 179", match: "KEEPALIVE", label: "KEEPALIVE", color: "#2b8a3e"}
simulate:
  - {from: leaf1, to: spine1, label: "KEEPALIVE (3 s)", at: 0, every: 3, count: 3, color: "#2b8a3e"}
  - {from: spine1, to: leaf1, label: "KEEPALIVE (3 s)", at: 1.5, every: 3, count: 3, color: "#1c7ed6"}
```

**Predict.** After changing timers on `leaf1` and `leaf2`, if you pull the cable on `leaf1–spine1` while running **Steady ping h1 → h2**, does `h1` lose connectivity permanently or fail over to `spine2`? And which failure actually needs the 9-second hold timer: the pulled cable, or a spine that stops talking while its link stays up?

**Task 1.** Lower the eBGP timers on the `spines` peer group to keepalive `3` and hold time `9` on both `leaf1` and `leaf2`, then reset the sessions so the new hold time is offered in a fresh `OPEN`.

Set the timers on `leaf1` first and look before you clear:

```on:leaf1
configure terminal
router bgp 65101
 neighbor spines timers 3 9
end
show bgp neighbors 10.0.1.1
```

```vendors
eos:
  cmd: |
    router bgp 65101
     neighbor spines timers 3 9
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

The configured values changed, but the session still runs on the old ones:

```text
  BGP state = Established, up for 00:00:49
  Hold time is 180 seconds, keepalive interval is 60 seconds
  Configured hold time is 9 seconds, keepalive interval is 3 seconds
```

Reset both sessions on `leaf1`, then do the same on `leaf2`:

```on:leaf1
clear bgp *
```

```on:leaf2
configure terminal
router bgp 65102
 neighbor spines timers 3 9
end
clear bgp *
```

Wait a few seconds for the sessions to come back, then verify the negotiated timers on `leaf1` and on `spine1` (the side you did **not** change):

```on:leaf1
show bgp neighbors 10.0.1.1
```

```text
  BGP state = Established, up for 00:00:15
  Hold time is 9 seconds, keepalive interval is 3 seconds
  Configured hold time is 9 seconds, keepalive interval is 3 seconds
```

```on:spine1
show bgp neighbors 10.0.1.0
```

```text
  Hold time is 9 seconds, keepalive interval is 3 seconds
  Configured hold time is 180 seconds, keepalive interval is 60 seconds
```

`spine1` still proposes `180 s`, but it accepted `leaf1`'s smaller `9 s`.

**Failover drill: a hard failure.** Start **Steady ping h1 → h2 (20 s)** in **Tests**, right-click `leaf1–spine1` and choose **Take link down (pull the cable)** (or run `labctl link dc-leaf-spine-underlay-fast-failover-frr leaf1:eth1 down`), watch traffic shift to `spine2` in **Flows**, and look at `leaf1`:

```on:leaf1
show ip route 192.168.2.0/24
show bgp summary
```

```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:02 ago
    10.0.1.1, via eth1 inactive, weight 1
  * 10.0.2.1, via eth2, weight 1

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65001        26        19        0    0    0 00:00:02       Active        0 N/A
10.0.2.1        4      65002        27        20       23    0    0 00:00:25            3        2 N/A
```

Two seconds after the cable went, the `eth1` next hop is `inactive` and the session is already `Active` (trying to reconnect): fast external failover reacted to the interface going down, without waiting for any timer. The ping finishes with `0% packet loss`. **Bring link up** again before you go on.

**Failover drill: a soft failure.** Now make `spine1` go silent while the link stays up. In `spine1`'s Linux shell, drop every packet it sends out of `eth1` (toward `leaf1`):

```bash on:spine1
tc qdisc add dev eth1 clsact
tc filter add dev eth1 egress protocol ip flower action drop
```

Wait about ten seconds, then look at the session on `leaf1`:

```on:leaf1
show bgp neighbors 10.0.1.1
```

```text
  BGP state = Connect
  Last reset 00:00:10,  Notification sent (Hold Timer Expired)
```

`leaf1` heard no `KEEPALIVE` for 9 seconds, declared `spine1` dead, and sent it a `NOTIFICATION` (the filter drops only what `spine1` sends, so `spine1` gets it and closes its side too). With the default timers this would have taken three minutes. Remove the filter, and the session comes back within seconds:

```bash on:spine1
tc qdisc del dev eth1 clsact
```

### What happened

Setting `timers 3 9` changed only what `leaf1` and `leaf2` would propose. After `clear bgp *`, both sessions restarted with `Hold Time = 9` in the `OPEN` message, so both spines adopted a `9 s` hold time and `3 s` keepalives (RFC 4271 §4.2). When `leaf1–spine1` drops, `leaf1` removes `10.0.1.1` from its ECMP next-hop group immediately and keeps forwarding over `10.0.2.1` (`spine2`). When `spine1` silently stops sending, the hold timer is what notices, now within 9 seconds. You can replay the withdrawal in **Flows → History**.

<details class="deeper"><summary>Going deeper: timer changes on live sessions</summary>

RFC 4271 §4.2 negotiates hold time only inside `OPEN` messages. Platforms differ in what they do when you edit the timers of an established session. FRR stores the new values and leaves the session alone until the next reset, so you choose when to take the brief hit (a hard `clear bgp`); Nokia SR Linux resets and renegotiates the session for you as soon as you commit. Either way the session restarts: plan timer changes one spine at a time.

FRR also lets a router refuse peers that offer too small a hold time (`bgp minimum-holdtime`) and set the timers for every neighbor at once (`timers bgp 3 9` under `router bgp`); a per-neighbor or per-peer-group `timers` line overrides the router-wide one.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-fast-failover-frr
```

## Security lens

- Aggressive BGP hold timers make control-plane processor exhaustion attacks easier: if an attacker floods the control plane with packets and delays `KEEPALIVE` processing for 9 seconds, every fabric session flaps at once.
- A rogue peer offering `Hold Time = 0` disables keepalives altogether unless rejected by a minimum-hold-time setting, hiding a dead session indefinitely.
- Notice it: `show bgp neighbors` shows a rising `Connections established ...; dropped ...` count, `Hold Timer Expired` resets, or a hold time of `0`.
- Stop it: protect the control plane with Control Plane Policing (CoPP) so BGP `KEEPALIVE` packets are prioritized, enforce a minimum hold time (`bgp minimum-holdtime`), and offload sub-second liveness detection to hardware-accelerated BFD.

## Further consideration

1. Suppose `spine1–leaf2` fails while `leaf1–spine1` stays up. Trace what happens to packets `leaf1` hashes onto `spine1` during the milliseconds before `spine1`'s BGP withdrawal reaches `leaf1`, and how a leaf-spine fabric minimizes that blackhole window.
2. Why do large data centers prefer pairing standard BGP timers (such as 3 s / 9 s) with BFD rather than setting BGP's own hold time to 1 second?
3. In the soft-failure drill, `spine1` learned of the failure only because `leaf1`'s `NOTIFICATION` still reached it. What would `spine1` have done if the filter had dropped traffic in both directions, and how long would that have taken?

## Reference

- [RFC 4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271#section-4.2): BGP OPEN hold-time negotiation and KEEPALIVE interval
- [RFC 5880 §4](https://www.rfc-editor.org/rfc/rfc5880#section-4): Bidirectional Forwarding Detection (BFD) for sub-second link failure detection
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): neighbor `timers`, `clear bgp`, and fast external failover
