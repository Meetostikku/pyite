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
title: "BGP KEEPALIVE message: the common header and nothing else"
note: "Layout from RFC 4271 §4.4."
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

And this is what the Hold Time protects against: a peer that goes silent without saying goodbye.

```show
title: Hold Timer Expired after a silent failure
text: Simulated. r2's BGP process hangs with the link still up, so TCP sees nothing wrong.
start:
  ports: {r1:eth1: {text: "hold 9 s left", tone: ok}}
tables:
  "r1: routes from r2":
    columns: [prefix, state]
    rows:
      - ["192.168.2.0/24", active]
simulate:
  - caption: Every 3 seconds each router sends a KEEPALIVE. Each one that arrives resets the other side's 9-second countdown.
    send:
      - {from: r2, to: r1, label: KEEPALIVE, color: "#2b8a3e"}
  - caption: r2's BGP process hangs. No KEEPALIVE or UPDATE leaves r2, but the link stays up and TCP raises no alarm.
    ports: {r2:eth1: {text: hung, tone: bad}, r1:eth1: {text: "hold 3 s left", tone: warn}}
  - caption: Nine seconds pass with nothing heard. r1 sends NOTIFICATION code 4, Hold Timer Expired, closes TCP, and removes every route r2 sent.
    send: [{from: r1, to: r2, label: "NOTIFICATION 4 Hold Timer Exp.", color: "#c92a2a"}]
    ports: {r1:eth1: {text: Idle, tone: bad}}
    tables: {"r1: routes from r2": {del: ["192.168.2.0/24"]}}
```

What if two neighbors disagree on the timers? Each router advertises its own Hold Time in its `OPEN` message, and RFC 4271 §4.2 says both sides **adopt the smaller value**. For example, if `r1` proposes `9` seconds and `r2` proposes `180` seconds, both negotiate a Hold Time of `9` seconds and scale their Keepalive Interval down to `3` seconds (`9 / 3`).

Step through the negotiation with the values this lab uses:

```show
title: Two Hold Times, one agreed value
text: Simulated. r1 proposes 9 seconds, r2 proposes 180, and both settle on the smaller.
tables:
  "Timers in use":
    columns: [router, configured, negotiated hold, keepalive]
    rows:
      - [r1, "3 / 9", "-", "-"]
      - [r2, "60 / 180", "-", "-"]
simulate:
  - caption: After clear bgp, r1 opens a new session and sends an OPEN proposing Hold Time 9.
    send: [{from: r1, to: r2, label: "OPEN hold 9", color: "#1c7ed6"}]
  - caption: r2 sends its own OPEN proposing its configured 180.
    send: [{from: r2, to: r1, label: "OPEN hold 180", color: "#1c7ed6"}]
  - caption: Each side takes the smaller of the two, 9 seconds, and sends KEEPALIVEs every third of that, 3 seconds. r2's configuration still says 180; only the negotiated value changed.
    send:
      - {from: r1, to: r2, label: KEEPALIVE, color: "#2b8a3e"}
      - {from: r2, to: r1, label: KEEPALIVE, color: "#2b8a3e"}
    tables: {"Timers in use": {set: [[r1, "3 / 9", "9", "3"], [r2, "60 / 180", "9", "3"]]}}
```

Once the session is back up, both sides keep it alive on the negotiated interval:

```show
title: KEEPALIVE on its negotiated interval
text: After Task 1 lowers r1's timers to 3 s / 9 s, Live mode animates real 19-byte KEEPALIVE messages crossing r1–r2 every 3 seconds.
live: {link: "r1:eth1", filter: "tcp port 179", match: KEEPALIVE, label: "KEEPALIVE", color: "#1c7ed6"}
tables:
  "Hold timer (seconds left)":
    columns: [router, for its peer]
    rows:
      - [r1, "9"]
      - [r2, "9"]
simulate:
  - caption: r1 sends a 19-byte KEEPALIVE, just the BGP header with no data. r2 resets its hold timer for r1 to the negotiated 9 s.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6", pdu: {proto: BGP KEEPALIVE, Source IP: 10.0.12.0, Destination IP: 10.0.12.1, Length: 19 bytes}}
    tables: {"Hold timer (seconds left)": {set: [[r1, "7.5"], [r2, "9"]]}}
  - caption: r2 sends its own KEEPALIVE every 3 s too, though its configuration still says 60 / 180, because it scaled its interval down to a third of the negotiated 9 s. r1 resets its timer for r2.
    send:
      - {from: r2, to: r1, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6", pdu: {proto: BGP KEEPALIVE, Source IP: 10.0.12.1, Destination IP: 10.0.12.0, Length: 19 bytes}}
    tables: {"Hold timer (seconds left)": {set: [[r1, "9"], [r2, "7.5"]]}}
  - caption: This repeats every 3 s in both directions. A timer only reaches 0 if three KEEPALIVEs in a row go missing; then that router sends a NOTIFICATION (Hold Timer Expired) and closes the session.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "KEEPALIVE (every 3 s)", color: "#1c7ed6", at: 0.6}
    tables: {"Hold timer (seconds left)": {set: [[r1, "9"], [r2, "9"]]}}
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
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-neighbor-0.html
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

<details class="deeper"><summary>Going deeper: timer arithmetic, jitter and how fast a failure is really detected</summary>

**Detection time is the hold time, not the keepalive.** The keepalive interval only sets how much
slack there is. With 3 s / 9 s, a peer that dies right after sending a `KEEPALIVE` is declared dead
9 s later; one that dies just before its next `KEEPALIVE` was due is declared dead about 6 s after
it died, which is still 9 s after the last one arrived. Either way the receiver waits out the full hold timer from the last message
it heard, so the worst case is the negotiated hold time.

**Then the real outage starts.** Declaring the peer dead is only the first step. The router then
removes every route from that peer, runs best path again for each affected prefix, updates the
forwarding table, and sends withdrawals or new best paths to its own peers, each paced by the
Minimum Route Advertisement Interval (MRAI). With a full Internet table that can take many seconds
on its own, which is why the hold time is rarely the only number that matters.

**Jitter.** RFC 4271 §10 asks routers to apply a random factor between 0.75 and 1.0 to the
keepalive and other periodic timers, so that hundreds of sessions configured identically don't all
fire in the same instant. On a router that applies it, keepalives in a capture are a little closer together
than the nominal interval: a "3 s" keepalive arrives every 2.25 to 3 s.

**Limits.** A router must not send `KEEPALIVE`s more often than once a second (RFC 4271 §4.4), and
the hold time must be 0 or at least 3 s; a peer proposing 1 or 2 s is refused with `NOTIFICATION`
2/6 (Unacceptable Hold Time). While a session is still in OpenSent the hold timer runs at a "large"
value, 4 minutes suggested, because the peer's proposal hasn't arrived yet.

**The keepalive interval is never negotiated.** It isn't in the `OPEN` at all. Each router picks its
own: the configured value if that is no more than a third of the negotiated hold time, otherwise a
third of it (the rule FRR's source and SR Linux's data model both describe; RFC 4271 §4.4 only calls
a third "reasonable"). FRR shows the live values on the `Hold time is …` line and your settings on the `Configured hold time is …` line; only a session reset moves one to the other.

</details>

<details class="deeper"><summary>Going deeper: why operators don't just shrink BGP timers</summary>

It is tempting to set 1 s / 3 s everywhere. In production that tends to cause the very outages it
was meant to shorten:

- **The BGP process is busy exactly when it matters.** `KEEPALIVE`s are produced and consumed by the
  BGP process itself. During a big convergence event (a transit link fails and a full table of routes
  must be withdrawn and re-chosen) that process is busiest, keepalives queue behind `UPDATE`s, and a
  tight hold timer expires on a perfectly healthy peer. The session reset causes another wave of
  updates, and the outage feeds itself.
- **Every session pays.** A router with 500 peers at 1 s keepalives sends and receives 1,000
  messages a second just to stay alive.
- **Detection belongs in Bidirectional Forwarding Detection (BFD).** BFD (RFC 5880) runs in a
  separate, lightweight process or in hardware, sends tiny packets at an interval you
  configure (FRR defaults to 300 ms; how low you can safely go depends on whether the platform runs BFD in software or hardware), and tells BGP
  "the path is gone". BGP keeps relaxed timers for the case where the peer's BGP process hangs but
  forwarding is fine. `bgp-convergence-bfd` builds this.

**The opposite failure: the peer that stops reading.** The hold timer only catches a peer that
stops *sending*. If a peer keeps sending `KEEPALIVE`s but stops *reading* (its process is wedged,
its TCP receive window stays at zero), your router can't deliver anything, yet its hold timer is
happy. The session stays up forever while routes go stale, producing so-called **zombie routes**.
RFC 9687 (2024) adds a **Send Hold Timer**: if a router can't send anything to a peer for a long
time (at least 8 minutes, and at least twice the hold time), it drops the session with a new
`NOTIFICATION` code 8.

**Hold time 0.** The negotiated hold time is the lower of the two proposals, so if one router
proposes 0 and the other accepts it, neither sends keepalives and there is no hold timer; the
session lives as long as TCP does. RFC 4271 §4.2 lets a router reject a connection because of the
proposed hold time, which is how a router can refuse 0 on sessions where a silently dead peer must
be noticed.

</details>

```quiz
question: "You set `r1` to 3 s / 9 s and left `r2` at 60 s / 180 s. How often does `r2` now send KEEPALIVEs?"
choices:
  - text: "Every 60 seconds, its configured interval"
    why: "Then `r1` would wait 9 seconds, hear nothing, and drop the session. `r2` scales its interval to the negotiated Hold Time."
  - text: "Every 3 seconds"
    correct: true
    why: "Both sides adopt the smaller Hold Time, 9 s, and send KEEPALIVEs at a third of it, so `show bgp neighbors` reports a keepalive interval of 3."
  - text: "It doesn't: the session stays down because the timers disagree"
    why: "Timer disagreement never blocks BGP. RFC 4271 picks the smaller Hold Time and the session comes up."
```

```quiz
question: "Why does BGP need its own KEEPALIVEs when TCP already resends lost data?"
choices:
  - text: "TCP only notices a dead peer when it has data to send, so a quiet session could hide a failure forever"
    correct: true
    why: "An idle TCP connection sends nothing. KEEPALIVEs give the session regular traffic, and the Hold Time turns silence into a clear failure."
  - text: "KEEPALIVEs carry route updates in small pieces"
    why: "KEEPALIVEs are 19 bytes with no payload. Routes travel only in UPDATE messages, which also reset the Hold Time."
  - text: "TCP can't carry BGP once the session is Established"
    why: "Every BGP message, KEEPALIVEs included, rides on the same TCP connection to port 179 for the life of the session."
```

```quiz
question: "With a negotiated Hold Time of 9 s, `r1` hears nothing at all from `r2` for 10 seconds. What does `r1` do?"
choices:
  - text: "Keeps the session and its routes until TCP reports an error"
    why: "That's the very failure the Hold Time exists to catch: an idle TCP connection may never report anything."
  - text: "Sends NOTIFICATION Hold Timer Expired, closes the session and removes `r2`'s routes"
    correct: true
    why: "Nine seconds without a KEEPALIVE or UPDATE means the peer is presumed dead, so its routes can't be trusted any more."
  - text: "Doubles its Hold Time to give `r2` another chance"
    why: "The Hold Time is fixed when the session opens. It only changes if the session is reset (as `clear bgp` did) and a new OPEN negotiates a new value."
```

## Explore: watch the hold timer run out

The lab records every link, and the viewer draws each BGP connection as a ladder. On the lab page,
click **⛶ Open the viewer**; it opens on its **Experiments** tab, with the newest connection picked.

The drop rule in step 2 is one-sided on purpose. It throws away what *arrives* at `r2` on port 179,
but `r2`'s own `KEEPALIVE`s still leave and still reach `r1`. So `r1` keeps hearing `r2` and its hold
timer keeps restarting, while `r2` hears nothing and its hold timer runs down. Only one router can
notice, and it is the one that sends the `NOTIFICATION`: error code 4, Hold Timer Expired, with no
subcode (RFC 4271 §4.5, §6.5). Step through it before you run it:

```show
title: One deaf router, one hold timer running out
text: Simulated from RFC 4271 §6.5 and §8; your timings will differ.
start:
  ports: {r1:eth1: {text: Established, tone: ok}, r2:eth1: {text: Established, tone: ok}}
simulate:
  - caption: After Task 1 the negotiated hold time is 9 s, so each router sends a KEEPALIVE every 3 s. Every KEEPALIVE that arrives restarts the receiver's 9-second hold timer.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
      - {from: r2, to: r1, label: "KEEPALIVE", color: "#2b8a3e", at: 0.3, pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
    ports: {r1:eth1: {text: hold 9 s, tone: ok}, r2:eth1: {text: hold 9 s, tone: ok}}
  - caption: The nft rule goes in on r2. r1's KEEPALIVEs still cross the link, and the capture still records them, but r2 drops them on arrival, before TCP or BGP sees them. r2's hold timer starts counting down.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE (dropped)", color: "#c92a2a"}
      - {from: r2, to: r1, label: "KEEPALIVE", color: "#2b8a3e", at: 0.3}
    ports: {r1:eth1: {text: hold 9 s, tone: ok}, r2:eth1: {text: hold running down, tone: warn}}
  - caption: r2's own KEEPALIVEs keep arriving at r1, so r1 sees nothing wrong. The two routers now disagree about the session, and nothing at the link or interface level shows it.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE (dropped)", color: "#c92a2a"}
      - {from: r2, to: r1, label: "KEEPALIVE", color: "#2b8a3e", at: 0.3}
  - caption: Nine seconds after the last KEEPALIVE r2 really received, its hold timer reaches zero. r2 sends NOTIFICATION code 4 (Hold Timer Expired), closes the connection and goes to Idle. The NOTIFICATION leaves r2 unfiltered, so r1 receives it and goes to Idle too.
    send:
      - {from: r2, to: r1, label: "NOTIFICATION 4/0", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 4 (Hold Timer Expired), Subcode: 0}}
    ports: {r1:eth1: {text: Idle, tone: bad}, r2:eth1: {text: Idle, tone: bad}}
  - caption: Both routers close the TCP connection with FINs, but r2 still drops every segment with port 179 that arrives, so r1's FIN and acknowledgements never get through and TCP keeps resending. When you delete the table, a fresh TCP connection and OPEN exchange bring the session back.
    send:
      - {from: r2, to: r1, label: "FIN", color: "#868e96"}
      - {from: r1, to: r2, label: "FIN (dropped, resent)", color: "#868e96", at: 0.3}
```

1. After Task 1, the newest connection is the one your `clear bgp` opened. Its two `OPEN`s carry
   different hold times, `r1`'s **hold 9 s** and `r2`'s **hold 180 s**, and the pill above the ladder
   says **hold time 9 s**: the smaller one, as both routers agreed. Below the End-of-RIB `UPDATE`s, a
   `KEEPALIVE` goes each way every 3 seconds.

2. Now make `r2` deaf to BGP without taking anything down. This drops every TCP segment to or from
   port 179 as it arrives at `r2`; the link, `r2`'s interfaces and `r2`'s own sending are untouched:

   ```bash on:r2
   nft add table inet lab
   nft add chain inet lab in '{ type filter hook input priority 0; }'
   nft add rule inet lab in tcp dport 179 drop
   nft add rule inet lab in tcp sport 179 drop
   ```

   Watch the ladder. `r1`'s `KEEPALIVE`s are still recorded on the link, but `r2` throws them away
   on arrival. Within 9 seconds, `r2` sends **NOTIFICATION · Hold timer expired** and both lanes say
   **Idle**. Click it, note its time, and find the last `KEEPALIVE` from `r1` sent 9 s or more
   before it: that is the last one `r2` heard. In our two runs the NOTIFICATION came 7.6 and 9.0 s
   after the drop rule went in. Anything from 6 to 9 s is expected, depending on how long ago the last
   `KEEPALIVE` arrived. The `TCP FIN`s after it repeat: TCP sends them again while `r2` is still
   dropping `r1`'s segments.

3. Take the rule away, and the session comes back by itself:

   ```bash on:r2
   nft delete table inet lab
   ```

   A new connection appears in the list and reaches **Established** within a few seconds.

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
- [RFC 4271 §4.5, §6.5](https://www.rfc-editor.org/rfc/rfc4271#section-6.5): Hold Timer Expired error (code 4) and what a speaker does when the hold timer runs out
- [RFC 9687 §4–6, §9](https://www.rfc-editor.org/rfc/rfc9687): the BGP Send Hold Timer, its default (the greater of 8 minutes or twice the hold time) and error code 8 (Going deeper)
- [RFC 4271 §4.2, §4.4, §10](https://www.rfc-editor.org/rfc/rfc4271#section-10): hold-time rules, keepalive rate limits, jitter (Going deeper)
- [FRR source, bgpd/bgp_packet.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_packet.c) and [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): keepalive = the smaller of the configured value and a third of the hold time (Going deeper)
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): 300 ms default intervals (Going deeper)
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880): Bidirectional Forwarding Detection (Going deeper)
