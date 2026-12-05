# Keepalives, hold-time negotiation, and liveness

## Scenario

Your External Border Gateway Protocol (eBGP) session between `r1` (Autonomous System (AS) 65001) and `r2` (AS 65002) is now `Established` using FRR's default 180-second Hold Time and 60-second Keepalive Interval. In this lab you lower the timers on `r1` alone and watch both peers negotiate a faster dead-man's switch.

| Node | Platform | Role / AS | Peering interface |
|---|---|---|---|
| `r1` | FRR | Border router, AS 65001 | `eth1` `10.0.12.0/31` → `r2` |
| `r2` | FRR | Border router, AS 65002 | `eth1` `10.0.12.1/31` → `r1` |

## Concepts for this lab

In the previous lab (`bgp-ebgp-fundamentals-fsm-session-frr`), `r1` and `r2` brought up a Transmission Control Protocol (TCP) port `179` session and exchanged `OPEN` and `KEEPALIVE` messages to reach `established`. Once synchronized, Border Gateway Protocol (BGP) sends zero traffic until a route changes — and an idle TCP connection sends zero packets on its own.

If a fiber breaks behind an optical switch or a peer's routing daemon hangs, TCP never notices until data moves, leaving stale routes installed and traffic blackholed. BGP therefore monitors liveness at the application layer with two timers (Request for Comments (RFC) 4271 §4.2, §4.4):

- **Hold Time:** the longest a router waits without receiving a `KEEPALIVE` or `UPDATE` before declaring the peer dead, sending `NOTIFICATION` Hold Timer Expired (Error Code `4`), and flushing all routes from that peer.
- **Keepalive Interval:** how often a router transmits a 19-byte `KEEPALIVE` — by default one-third of the Hold Time, so two consecutive losses still leave a third chance before the session drops.

```figure
type: header
title: "BGP KEEPALIVE message (RFC 4271 §4.4): the common header and nothing else"
fields:
  - {name: Marker, bits: 128, value: "all ones", about: "Sixteen bytes of 1s, a framing marker kept from old authentication"}
  - {name: Length, bits: 16, value: 19, about: "Total message length in bytes: the header alone"}
  - {name: Type, bits: 8, value: 4, highlight: true, about: "Message type 4 is KEEPALIVE"}
```

Every `KEEPALIVE` consists solely of the 19-byte BGP common header (`16` bytes of `0xff`, `Length = 19`, `Type = 4`) with no payload. During `OPEN`, each peer proposes its configured Hold Time, and RFC 4271 §4.2 mandates that both sides **adopt the smaller value** (`min(local, remote)`). Values of `1` or `2` seconds are forbidden and rejected with `NOTIFICATION` Code `2`, Subcode `6` (Unacceptable Hold Time); `0` disables keepalives completely.

Notice a subtle detail of `OPEN`: the message carries **only** the Hold Time, never the Keepalive Interval. Each router independently computes its own Keepalive Interval as at most one-third of the negotiated Hold Time (RFC 4271 §4.4). For example, if `r1` proposes `9` s and `r2` proposes `180` s, both adopt a negotiated Hold Time of `9` s and scale their Keepalive Interval to `9 / 3 = 3` s. If `r1` had configured a Keepalive Interval of `2` s with Hold Time `9` s, `r1` would send every `2` s while `r2` still sent every `3` s — both safely within the 9-second window.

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

While the session is `established`, **any** received `KEEPALIVE` or `UPDATE` resets the Hold Timer back to its full negotiated value. If the countdown hits zero — because a link failed silently or the peer's BGP process froze — the router sends `NOTIFICATION` Code `4` (Hold Timer Expired), tears down TCP, flushes the peer's `Adj-RIB-In`, and withdraws every route learned from it.

In `show bgp neighbors <peer>`, compare the configured line (`Configured hold time is …`) against the live one above it (`Hold time is …, keepalive interval is …`): only the negotiated values govern what moves on the wire. RFC 4271 §10 suggests `90` s Hold Time and `30` s Keepalive; FRR's `traditional` defaults are `180 / 60` s (its `datacenter` profile uses `9 / 3`). FRR keeps an established session running when you change its timers, so the new values take effect only when you reset the session (`clear bgp`) and a fresh `OPEN` is exchanged. See `bgp-reading-sessions-and-ribs` for the full message formats and FSM transitions.

## Before you start

- `bgp-ebgp-fundamentals-fsm-session-frr`: Border Gateway Protocol (BGP) finite-state machine and session establishment.

## Hold-time negotiation and keepalives

An idle Transmission Control Protocol (TCP) connection sends zero packets. If a fiber breaks silently or a peer's routing process hangs, TCP will not notice until data is sent — leaving stale routes installed and traffic blackholed.

BGP monitors liveness at the application layer with two timers (Request for Comments (RFC) 4271 §4.2, §4.4):

- **Hold Time:** the longest a router will wait without hearing a `KEEPALIVE` or `UPDATE` before declaring the peer dead and tearing down the session.
- **Keepalive Interval:** how often a router sends a tiny "I'm still here" `KEEPALIVE` — by default one-third of the Hold Time, so two messages can be lost before the third rescues the session.

It works like checking in on a two-way radio every 3 minutes with the rule: "if you don't hear from me for 9 minutes, assume I'm gone." Unlike radio, any normal route `UPDATE` also resets the countdown, so busy sessions don't need extra check-ins until they go quiet.

What if two neighbors disagree on the timers? Each router advertises its own Hold Time in its `OPEN` message, and RFC 4271 §4.2 says both sides **adopt the smaller value**. For example, if `r1` proposes `9` seconds and `r2` proposes `180` seconds, both negotiate a Hold Time of `9` seconds and scale their Keepalive Interval down to `3` seconds (`9 / 3`).

```show
title: KEEPALIVE on its negotiated interval
text: After Task 1 lowers r1's timers to 3 s / 9 s, Live mode animates real 19-byte KEEPALIVE messages crossing r1–r2 every 3 seconds.
live: {link: "r1:eth1", filter: "tcp port 179", match: KEEPALIVE, label: "KEEPALIVE", color: "#1c7ed6"}
simulate:
  - {from: r1, to: r2, label: "KEEPALIVE (every 3 s)", every: 3, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "KEEPALIVE (every 3 s)", every: 3, at: 1.5, color: "#1c7ed6"}
```

**Predict:** If you lower timers **only on `r1`** (to `3` s / `9` s) and leave `r2` at its `60` s / `180` s defaults, what will `r2` report for its configured hold time versus the hold time in use?

**Task 1.** On `r1` only, lower the `ebgp` peer-group timers to keepalive `3` s and hold time `9` s, then reset the session so `r1` sends a new `OPEN`:

```on:r1
configure terminal
router bgp 65001
 neighbor ebgp timers 3 9
end
clear bgp 10.0.12.1
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     neighbor 10.0.12.1 timers 3 9
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
```

Wait a few seconds for the session to re-establish, then inspect the timers on `r2` (the side you did **not** change):

```on:r2
show bgp neighbors 10.0.12.0
```

`r2` still has its configured `180` s hold time and `60` s keepalive, yet the values in use dropped to match `r1`:

```text
  BGP state = Established, up for 00:00:07
  Hold time is 9 seconds, keepalive interval is 3 seconds
  Configured hold time is 180 seconds, keepalive interval is 60 seconds
  Minimum time between advertisement runs is 0 seconds
  Connections established 2; dropped 1
…
BGP Connect Retry Timer in Seconds: 30
```

Every timer line has a distinct job: `Hold time is 9 seconds, keepalive interval is 3 seconds` are
the live values agreed in `OPEN`; `Configured hold time is 180 seconds, keepalive interval is 60
seconds` are `r2`'s own settings, untouched; `Minimum time between advertisement runs` (`0` s for
eBGP on FRR) is the Minimum Route Advertisement Interval (MRAI) pacing outbound updates;
`Connections established 2; dropped 1` records the reset you just caused; and `BGP Connect Retry
Timer` (`30` s here) is how long BGP waits in `Active` before retrying a failed TCP connection.

Click **▶ Live** on the **Show in action** card above (or open **Capture** on `r1–r2` with the **BGP** preset) and watch both `r1` and `r2` transmit `KEEPALIVE` messages every 3 seconds.

### What happened

`clear bgp 10.0.12.1` closed the session with a `NOTIFICATION` (Cease), and the new session began with a fresh `OPEN` from `r1` carrying `Hold Time: 9`. When `r2` compared its local `180` against `r1`'s `9`, it picked `min(180, 9) = 9` (RFC 4271 §4.2) and scaled its own keepalive interval down to `9 / 3 = 3` seconds so its keepalives arrive fast enough to satisfy `r1`. Without the clear, the old session would have kept its old `180` s hold time indefinitely.

<details class="deeper"><summary>Going deeper: KEEPALIVE wire format, Hold Time rules, and vendor defaults</summary>

A `KEEPALIVE` is the smallest BGP message: exactly **19 bytes** (the 16-byte `0xff` marker, 2-byte length `19`, and 1-byte message type `4`, with no payload).

RFC 4271 §4.2 forbids Hold Times of `1` or `2` seconds: the proposed value must be either `0` (disabling keepalives completely) or at least `3` seconds. If the timer expires with no `KEEPALIVE` or `UPDATE` received, the speaker sends `NOTIFICATION` Hold Timer Expired (error code `4`) and closes the session.

**Implementation notes (FRR and other routers):** RFC 4271 §10 suggests a 90 s Hold Time (30 s Keepalive) and 120 s ConnectRetry. FRR `traditional` uses `180 / 60` (and `datacenter` `9 / 3`); SR Linux and most commercial routers use `90 / 30`. FRR keeps an existing session up when you change its timers until you clear it; SR Linux resets the peer by itself when you commit the change.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ebgp-fundamentals-timers-liveness-frr
```

## Security lens

- Because BGP adopts the smaller proposed Hold Time, a misconfigured or malicious peer can propose a Hold Time of `3` seconds (or `0` to disable keepalives entirely), increasing Central Processing Unit (CPU) churn or hiding dead sessions.
- Flooding the control plane during congestion can starve `KEEPALIVE` processing and knock down sessions with aggressive timers.
- Notice it: check the hold time in use with `show bgp neighbors 10.0.12.0` and watch `Last reset` for Hold Timer Expired.
- Stop it: enforce a minimum acceptable Hold Time on external peers and use Control Plane Policing (CoPP) plus Bidirectional Forwarding Detection (BFD) instead of aggressive BGP timers.

## Further consideration

1. Why do operators usually leave BGP Hold Times at 30–90 seconds and pair BGP with Bidirectional Forwarding Detection (BFD, `routing-bfd`) for sub-second failure detection instead of shrinking BGP timers?
2. What happens if a peer proposes a Hold Time of `0` in its `OPEN` message, and why might an operator reject `0` on an Internet peering session?

## Reference

- [RFC 4271 §4.2, §4.4, §10](https://www.rfc-editor.org/rfc/rfc4271#section-4.2): Hold Time negotiation, KEEPALIVE format, and suggested timer defaults
- [FRR documentation: BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor … timers`, `clear bgp` and the `traditional` and `datacenter` defaults
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): default profile timers
