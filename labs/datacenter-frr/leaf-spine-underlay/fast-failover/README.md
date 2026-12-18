# Fast failure detection and failover

## Before you start

- `dc-leaf-spine-underlay-valley-routes-frr`: valley-free leaf export route-maps.
- `bgp-ebgp-fundamentals-timers-liveness-frr`: keepalives and hold-time negotiation between two routers.

## Scenario

Your leaf-spine fabric now runs active-active Equal-Cost Multi-Path (ECMP) with valley-free routing. But every External Border Gateway Protocol (eBGP) session still uses the FRRouting (FRR) default: a 60-second keepalive and a 180-second hold time. A silent control-plane failure could blackhole half of your east-west flows for three minutes. In this lab you tighten eBGP timers and test a spine link failure.

| Node | Role | Peer group | Underlay peers |
|------|------|------------|----------------|
| `leaf1` | Leaf (Autonomous System (AS) `65101`) | `spines` | `10.0.1.1` (`spine1`), `10.0.2.1` (`spine2`) |
| `leaf2` | Leaf (AS `65102`) | `spines` | `10.0.3.1` (`spine1`), `10.0.4.1` (`spine2`) |
| `h1`, `h2` | Servers | — | `192.168.1.10` ↔ `192.168.2.10` |

## Concepts for this lab

With ECMP and valley-free routing in place (`dc-reading-clos-underlay`), the remaining underlay question is how quickly a leaf detects a failed spine and withdraws it from the Forwarding Information Base (FIB).

### Hard failures vs soft failures

When a direct copper or fiber cable is unplugged, the Ethernet physical layer detects loss of carrier immediately and sets the interface's operational state to `down`. FRR's **fast external failover** (on by default) then tears down every eBGP session on that interface at once. It withdraws all routes learned over that peering from the Routing Information Base (RIB), and rewrites the FIB's ECMP next-hop group to point only at the surviving spine. How much traffic is lost depends on how quickly the platform reports the link down and reprograms its forwarding table (hardware or software forwarding, table size). Measure it rather than assume a figure.

**Soft failures** behave very differently. Think of a silent failure inside an optical device or media converter in the middle of the link, a line card whose forwarding chip has hung, or a wedged routing process. Each leaves the physical Ethernet interface `up`. Without a protocol heartbeat, Border Gateway Protocol (BGP) has no signal that the peer is unreachable. It keeps forwarding half of the fabric's 5-tuple flows into a dead next hop until its **Hold Timer** expires: a 180-second blackhole under FRR's default timers.

```show
title: A soft failure keeps carrier up and traffic disappears
text: Simulated. An optical transport box between leaf1 and spine1 stops passing leaf1's frames but keeps its lasers on toward both switches, with FRR's default 60 s / 180 s timers.
simulate:
  - caption: Frames from leaf1 stop reaching spine1, but each switch still receives light from the box in the middle, so both interfaces stay up and nothing tells BGP.
    ports: {leaf1:eth1: {text: oper up, tone: warn}}
  - caption: Flows that hash to spine1 leave leaf1's eth1 and vanish. leaf1 has no idea.
    send: [{path: [h1, leaf1, spine1], label: "flow to h2", color: "#e8590c", drop: "one-way break"}]
  - caption: spine1 stops hearing KEEPALIVEs from leaf1. Only when 180 s pass with nothing does spine1's hold timer expire and the session drop. Until then about half of h1's flows are blackholed.
    send: [{from: leaf1, to: spine1, label: KEEPALIVE, color: "#1c7ed6", drop: "lost"}]
    ports: {spine1:eth1: {text: "hold 180 s…", tone: bad}}
```

<details class="deeper"><summary>Going deeper: what the physical layer catches on its own</summary>

A plain one-way fiber cut is usually *not* a soft failure on modern links. The switch whose receive strand went dark loses signal and takes its port down at once. From 10 Gb/s up, Ethernet also has **link fault signalling** (Institute of Electrical and Electronics Engineers (IEEE) 802.3 clause 46). The side that lost signal sends a "Remote Fault" sequence on its transmit strand, and the far side stops sending data in reply. Most switches then report that link as down as well. So both ends usually notice quickly, and fast fallover does the rest.

What the physical layer can't see is a fault *between* two healthy lasers. Examples are a wavelength-multiplexing or media-converter shelf that keeps light on both sides while dropping frames, a switch chip that has stopped forwarding while its ports stay up, or a control plane too busy to answer. Those are the cases BGP timers and Bidirectional Forwarding Detection (BFD) exist for.

Two knobs work the other way, delaying reaction on purpose. A **carrier delay** or **link debounce** timer ignores flaps shorter than its value, so a marginal optic doesn't flap every BGP session. And **dampening** suppresses an interface or route that flaps repeatedly. Both trade a little extra outage on a real failure for stability on a noisy link.

</details>

### BGP hold-time negotiation and BFD

Under Request for Comments (RFC) 4271 §4.2, each BGP peer advertises its proposed **Hold Time** inside its `OPEN` message. RFC 4271 suggests `90 s`; FRR's `frr defaults traditional` proposes `180 s` and sends a `KEEPALIVE` every `60 s`. Both peers adopt the **smaller** of the two proposed hold times. Each sends keepalives at one-third of that negotiated value, or at its own configured keepalive if that is smaller. The smallest legal non-zero Hold Time is `3 s` (`0` disables keepalives altogether). So setting `timers 3 9` on the leaves lowers both the leaves *and* the spines to `3 s / 9 s`, without editing spine configs.

The Hold Time travels only in the `OPEN` message, so a new value can't reach a session that is already up. On FRR, changing `timers` stores the new value and waits: the running session keeps its old timers until it restarts. You restart it with `clear bgp *` (all sessions) or `clear bgp 10.0.1.1` (one peer). A hard clear drops the Transmission Control Protocol (TCP) session, and the routes learned over it, for a moment. On a live fabric you clear one spine at a time, so ECMP carries traffic on the other.

```figure
type: header
title: BGP OPEN message, showing the Hold Time
note: "Layout from RFC 4271 §4.1, §4.2."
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

Setting BGP timers much lower than `3 s / 9 s` risks false session flaps during brief control-plane processor spikes, because BGP runs in software over TCP. Production fabrics therefore pair moderate BGP timers (`3 s / 9 s`) with **Bidirectional Forwarding Detection (BFD)** (RFC 5880, `routing-bfd-frr`). BFD exchanges tiny User Datagram Protocol (UDP) port `3784` control packets on a dedicated fast path, at millisecond intervals: for example `50 ms` × detection multiplier `3` = `150 ms`. When three consecutive BFD packets vanish, BFD tells BGP to tear down the session immediately. You get sub-second failover and a stable control plane. On FRR that is `neighbor spines bfd`, served by the `bfdd` daemon.

```show
title: OPEN negotiates 9 s; BFD would catch it in 150 ms
text: Simulated. leaf1 proposes 9 s, spine1 still proposes FRR's default 180 s.
tables:
  "leaf1 ↔ spine1 timers":
    columns: [timer, value]
    rows: []
simulate:
  - caption: Task 1 sets timers 3 9 and then clear bgp * restarts the session, so each side sends a fresh OPEN with its Hold Time.
    send:
      - {from: leaf1, to: spine1, label: "OPEN · hold 9", color: "#1c7ed6"}
      - {from: spine1, to: leaf1, label: "OPEN · hold 180", color: "#1c7ed6"}
  - caption: Both adopt the smaller, 9 s, and send a KEEPALIVE every 3 s. spine1's config was never touched.
    tables: {"leaf1 ↔ spine1 timers": {set: [[negotiated hold, 9 s], [keepalive, 3 s]]}}
    send: [{from: spine1, to: leaf1, label: "KEEPALIVE · 3 s", color: "#2b8a3e"}]
  - caption: With BFD added (not in this lab), UDP 3784 hellos every 50 ms would flag a one-way break after 3 missed, 150 ms, and tell BGP to drop the session straight away.
    send: [{from: leaf1, to: spine1, label: "BFD · 50 ms", color: "#1c7ed6", drop: "3 missed"}]
    ports: {leaf1:eth1: {text: BFD down, tone: bad}}
```

<details class="deeper"><summary>Going deeper: how BFD works, packet by packet</summary>

BFD is a hello protocol with one job. It tells a client (BGP, Open Shortest Path First (OSPF), a static route) that the forwarding path to a neighbour has stopped working, faster than the client could notice by itself (RFC 5880).

**The packet.** A single-hop BFD control packet is a 24-byte UDP datagram to destination port 3784. It is sent with Internet Protocol (IP) Time to Live 255, so the receiver can reject anything that crossed a router (RFC 5881 §4, §5). Multihop sessions, between loopbacks, use port 4784 (RFC 5883).

| Field | Size | What it says |
|---|---|---|
| Version | 3 bits | 1 |
| Diagnostic | 5 bits | why the session last went down: 1 detection time expired, 3 neighbour signalled down, 7 administratively down |
| State | 2 bits | the sender's view: 0 AdminDown, 1 Down, 2 Init, 3 Up |
| Flags | 6 bits | Poll and Final (for changing timers without a reset), Control Plane Independent, Demand mode and others |
| Detect Mult | 8 bits | how many intervals may pass with nothing heard |
| My Discriminator, Your Discriminator | 32 bits each | session identifiers, so one address pair can carry several sessions |
| Desired Min TX Interval | 32 bits | how often the sender would like to send, in microseconds |
| Required Min RX Interval | 32 bits | the fastest the sender can receive |

**The handshake.** Both sides start in Down and send packets saying so. A side that hears a Down peer moves to Init; a side that hears Init or Up moves to Up. So a session comes Up only when each side has proof the other hears it, which is exactly what catches a one-way failure.

**The timers.** Each direction uses the slower of "how fast I want to send" and "how fast you can receive". The detection time is the *remote* Detect Mult times that agreed interval. With 50 ms both ways and a multiplier of 3, a dead path is declared after 150 ms. Sessions start slow (at least 1 second between packets until Up, RFC 5880 §6.8.3) and speed up once established.

**Where it runs.** On a hardware switch, BFD packets are usually generated and checked close to the forwarding chip, so a busy control plane doesn't cause false alarms. On FRR, BFD runs in software in the `bfdd` daemon, so very aggressive timers on a loaded host can flap. A good rule is to pick the most aggressive timer that the *slowest* device in the fabric sustains under load.

**BFD and graceful restart.** If a router restarts its control plane on purpose and keeps forwarding (graceful restart), BFD must not tear the sessions down. The `C` (Control Plane Independent) bit tells the peer whether BFD survives a control-plane restart; RFC 5882 describes how clients should combine the two.

</details>

### Reading the `show` output in this lab

`show bgp neighbors 10.0.1.1` prints two timer lines near the top:

| Field | Meaning |
|---|---|
| `Hold time is 9 seconds, keepalive interval is 3 seconds` | The **negotiated** values the running session uses (`min(local, remote)` hold time, and the keepalive derived from it) |
| `Configured hold time is 9 seconds, keepalive interval is 3 seconds` | What this router proposes in its next `OPEN`; it differs from the line above until the session restarts |
| `Connections established 2; dropped 1` | How many times this session came up and went down since FRR started |
| `Last reset 00:00:10, Notification sent (Hold Timer Expired)` | When and why the session last went down |

## Part 1 — Why default BGP timers are too slow for a fabric

Tightening BGP timers from `60 s / 180 s` to `3 s / 9 s` cuts soft-failure blackhole time twentyfold while staying safe against brief control-plane bursts.

Step through the heartbeat the new timers give, and what it means when it stops.

```show
title: 3 s KEEPALIVE heartbeat on leaf1–spine1
text: Step through KEEPALIVEs every 3 seconds and the 9-second hold timer they reset. After Task 1, Live shows real BGP KEEPALIVE packets crossing leaf1–spine1 every 3 seconds.
live: {link: "leaf1:eth1", filter: "tcp port 179", match: "KEEPALIVE", label: "KEEPALIVE", color: "#2b8a3e"}
simulate:
  - caption: Both OPENs offered timers and the session uses the lower hold time, 9 s, with a KEEPALIVE every 3 s. Each side sends one, and each one received restarts the other side's 9-second hold timer.
    send:
      - {from: leaf1, to: spine1, label: "KEEPALIVE (3 s)", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Hold Time: 9 s (negotiated), Interval: 3 s}}
      - {from: spine1, to: leaf1, label: "KEEPALIVE (3 s)", color: "#1c7ed6", at: 0.5, pdu: {proto: BGP KEEPALIVE, Hold Time: 9 s (negotiated), Interval: 3 s}}
  - caption: Three seconds later the next pair crosses the link, and the hold timers start again from 9 s.
    send:
      - {from: leaf1, to: spine1, label: "KEEPALIVE (3 s)", color: "#2b8a3e"}
      - {from: spine1, to: leaf1, label: "KEEPALIVE (3 s)", color: "#1c7ed6", at: 0.5}
  - caption: If KEEPALIVEs stop arriving while the link stays up, leaf1 declares spine1 dead after three missed intervals, 9 s, instead of 180 s with the defaults, and drops the routes it learned from spine1.
    send:
      - {from: spine1, to: leaf1, label: "KEEPALIVE (3 s)", color: "#1c7ed6", drop: "3 missed, 9 s"}
```

**Task 1.** Lower the eBGP timers on the `spines` peer group to keepalive `3` and hold time `9` on both `leaf1` and `leaf2`. Then reset the sessions, so the new hold time is offered in a fresh `OPEN`.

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

### What happened

Setting `timers 3 9` changed only what `leaf1` and `leaf2` would propose. After `clear bgp *`, both sessions restarted with `Hold Time = 9` in the `OPEN` message. So both spines adopted a `9 s` hold time and `3 s` keepalives (RFC 4271 §4.2).

```quiz
question: "You set 3 s / 9 s on the leaves only. What hold time does spine1 use on its session with leaf1?"
choices:
  - text: "9 s, because both peers adopt the smaller of the two proposed hold times"
    correct: true
    why: "Hold time is negotiated in OPEN; the lower proposal wins on both ends, so the leaf's setting tightens the spine too."
  - text: "180 s, because spine1's own config still says 180"
    why: "spine1 proposes 180 but must accept the smaller value its peer offers."
  - text: "It refuses the session until both sides match"
    why: "A hold-time difference is never an error; it's simply negotiated down."
```

```quiz
question: "You enter `timers 3 9` on leaf1's spines peer group but don't clear the sessions. What hold time do the running sessions use?"
choices:
  - text: "Still the old 180 s; the new value is only offered in the next OPEN"
    correct: true
    why: "Hold time is negotiated only in OPEN, and FRR leaves an established session alone until it restarts."
  - text: "9 s at once; FRR renegotiates live"
    why: "There's no in-session renegotiation in BGP; FRR waits for a reset (SR Linux resets for you)."
  - text: "The session drops immediately"
    why: "FRR doesn't reset it on its own; you choose when with `clear bgp`."
```

## Part 2 — When a spine fails

**Predict.** You pull the `leaf1–spine1` cable while **Steady ping h1 → h2 (20 s)** runs. How many pings do you expect to lose? Then `spine1` goes silent while its link stays up. How long until `leaf1` gives up on it, and what will `leaf1` send `spine1` when it does?

**Failover drill: a hard failure.** Start **Steady ping h1 → h2 (20 s)** in **Tests**. Right-click `leaf1–spine1` and choose **Take link down (pull the cable)**, or run `labctl link dc-leaf-spine-underlay-fast-failover-frr leaf1:eth1 down`. Watch traffic shift to `spine2` in **Flows**, and look at `leaf1`:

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

Two seconds after the cable went, the `eth1` next hop is `inactive` and the session is already `Active` (trying to reconnect). Fast external failover reacted to the interface going down, without waiting for any timer. The ping finishes with `0% packet loss`. **Bring link up** again before you go on.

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

`leaf1` heard no `KEEPALIVE` for 9 seconds, declared `spine1` dead, and sent it a `NOTIFICATION`. The filter drops only what `spine1` sends, so `spine1` gets it and closes its side too. With the default timers this would have taken three minutes. Remove the filter, and the session comes back within seconds:

```bash on:spine1
tc qdisc del dev eth1 clsact
```

### What happened

When `leaf1–spine1` drops, `leaf1` removes `10.0.1.1` from its ECMP next-hop group immediately and keeps forwarding over `10.0.2.1` (`spine2`). When `spine1` silently stops sending, the hold timer is what notices, now within 9 seconds. You can replay the withdrawal in **Flows → History**.

Failover is also a two-sided event across the fabric. When `leaf1–spine1` fails, `leaf1` immediately removes `10.0.1.1` from its own ECMP group. Meanwhile `spine1` detects the dead peering and sends BGP `UPDATE` withdrawals for `192.168.1.0/24` and `10.255.0.11/32` down to `leaf2`. So `leaf2` stops hashing return traffic toward `spine1` and shifts all return flows onto `spine2`.

```show
title: A cable pull is fixed on both sides of the fabric
text: Simulated. The leaf1–spine1 cable is pulled while h1 and h2 exchange traffic.
tables:
  "leaf1: ECMP next hops, 192.168.2.0/24":
    columns: [next hop, via]
    rows:
      - [10.0.1.1, spine1]
      - [10.0.2.1, spine2]
  "leaf2: ECMP next hops, 192.168.1.0/24":
    columns: [next hop, via]
    rows:
      - [10.0.3.1, spine1]
      - [10.0.4.1, spine2]
simulate:
  - caption: The cable is pulled. leaf1's eth1 loses carrier at once, so fast external fallover drops the session to spine1 and leaf1 removes 10.0.1.1 from its ECMP group.
    links: {leaf1:eth1: down}
    tables: {"leaf1: ECMP next hops, 192.168.2.0/24": {del: [10.0.1.1]}}
  - caption: spine1 also lost the session, so it withdraws leaf1's prefixes from leaf2.
    send: [{from: spine1, to: leaf2, label: "WITHDRAW 192.168.1.0/24", color: "#c92a2a"}]
    tables: {"leaf2: ECMP next hops, 192.168.1.0/24": {del: [10.0.3.1]}}
  - caption: Both directions now use spine2. Requests and replies flow again after a brief loss.
    send:
      - {path: [h1, leaf1, spine2, leaf2, h2], label: "echo request", color: "#e8590c"}
      - {path: [h2, leaf2, spine2, leaf1, h1], label: "echo reply", color: "#c2255c", at: 1.2}
```

<details class="deeper"><summary>Going deeper: timer changes on live sessions</summary>

RFC 4271 §4.2 negotiates hold time only inside `OPEN` messages. Platforms differ in what they do when you edit the timers of an established session. FRR stores the new values and leaves the session alone until the next reset, so you choose when to take the brief hit (a hard `clear bgp`). Nokia SR Linux resets and renegotiates the session for you as soon as you commit. Either way the session restarts, so plan timer changes one spine at a time.

FRR also lets a router refuse peers that offer too small a hold time (`bgp minimum-holdtime`). It can set the timers for every neighbor at once (`timers bgp 3 9` under `router bgp`). A per-neighbor or per-peer-group `timers` line overrides the router-wide one.

</details>

```quiz
question: "During the drill, Steady ping h1 → h2 runs and you pull the leaf1–spine1 cable. What happens to the ping?"
choices:
  - text: "At most a packet or two is lost, then it carries on via spine2"
    correct: true
    why: "Loss of carrier drops the session at once; leaf1 and (via spine1's withdrawal) leaf2 both move to spine2."
  - text: "It stops for 9 s until the new hold timer expires"
    why: "The hold timer matters for soft failures; a pulled cable is noticed immediately by the interface."
  - text: "It stops permanently until the cable is replugged"
    why: "spine2 is a complete second path, and both leaves fail over to it."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-fast-failover-frr
```

## Security lens

- Aggressive BGP hold timers make control-plane processor exhaustion attacks easier. If an attacker floods the control plane with packets and delays `KEEPALIVE` processing for 9 seconds, every fabric session flaps at once.
- A rogue peer offering `Hold Time = 0` disables keepalives altogether, unless a minimum-hold-time setting rejects it. A dead session then stays hidden indefinitely.
- Notice it: `show bgp neighbors` shows a rising `Connections established ...; dropped ...` count, `Hold Timer Expired` resets, or a hold time of `0`.
- Stop it: protect the control plane with Control Plane Policing (CoPP) so BGP `KEEPALIVE` packets are prioritized. Enforce a minimum hold time (`bgp minimum-holdtime`), and offload sub-second liveness detection to hardware-accelerated BFD.

## Further consideration

1. Suppose `spine1–leaf2` fails while `leaf1–spine1` stays up. Trace what happens to packets `leaf1` hashes onto `spine1` during the milliseconds before `spine1`'s BGP withdrawal reaches `leaf1`. How does a leaf-spine fabric minimize that blackhole window?
2. Why do large data centers prefer pairing standard BGP timers (such as 3 s / 9 s) with BFD rather than setting BGP's own hold time to 1 second?
3. In the soft-failure drill, `spine1` learned of the failure only because `leaf1`'s `NOTIFICATION` still reached it. What would `spine1` have done if the filter had dropped traffic in both directions, and how long would that have taken?

## Reference

- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271), A Border Gateway Protocol 4 (BGP-4): [§4.1](https://www.rfc-editor.org/rfc/rfc4271#section-4.1) message header format; [§4.2](https://www.rfc-editor.org/rfc/rfc4271#section-4.2) OPEN hold-time negotiation and KEEPALIVE interval
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880), Bidirectional Forwarding Detection (BFD): [§4, §6](https://www.rfc-editor.org/rfc/rfc5880#section-4) packet format, state machine and timers; [§6.8.3](https://www.rfc-editor.org/rfc/rfc5880#section-6.8.3) the slow start before a session is Up
- [RFC 5881](https://www.rfc-editor.org/rfc/rfc5881), BFD for single-hop IPv4 and IPv6: [§4](https://www.rfc-editor.org/rfc/rfc5881#section-4) UDP port 3784, [§5](https://www.rfc-editor.org/rfc/rfc5881#section-5) TTL 255
- [RFC 5882](https://www.rfc-editor.org/rfc/rfc5882): generic application of BFD, including interaction with graceful restart
- [RFC 5883](https://www.rfc-editor.org/rfc/rfc5883): BFD for Multihop Paths
- [IEEE 802.3-2022, clause 46](https://standards.ieee.org/ieee/802.3/10422/): 10 Gb/s Reconciliation Sublayer, link fault signalling (Local and Remote Fault); the standard is behind a paywall
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): neighbor `timers`, `clear bgp`, and fast external failover
