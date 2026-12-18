# Exponential SPF and LSA throttling

## Before you start

- `ospf-convergence-bfd`: fast failure detection with Bidirectional Forwarding Detection (BFD).

## Scenario

In the last lab you bound BFD to Open Shortest Path First (OSPF) on the north path, so link cuts are detected quickly. Yet fast detection is wasted if routers still sit on legacy 1–5 second delays before they send a **Link-State Advertisement (LSA)** or run **Shortest Path First (SPF)**. In this lab you tune three-stage exponential SPF and LSA throttling on all four routers: two Nokia SR Linux and two FRRouting (FRR).

| Node | Platform | Default `spf-initial` / `lsa-initial` | Target Timers (`initial/second/max` + `lsa-arrival`) |
|------|----------|---------------------------------------|------------------------------------------------------|
| `r1`, `r3` | SR Linux | `1000 ms` / `5000 ms` | SPF `50/200/5000`, LSA `50/200/5000`, arrival `100 ms` |
| `r2`, `r4` | FRR | `0 ms` / `5000 ms` | SPF `50/200/5000`, LSA `50`, arrival `100 ms` |

## Concepts for this lab

In `ospf-convergence-bfd` you shrank failure detection from `40 s` to sub-second or `3 s`. This lab tunes stages 2 and 4 of convergence: **LSA origination**, **LSA arrival** and **SPF scheduling**. The tool is **exponential throttling**. For the full five-stage convergence budget, read `ospf-reading-convergence-and-operations`.

### Why legacy RFC 2328 timers bottleneck failover

Fast detection is only step one of convergence. The whole outage is **detection + LSA origination + flooding + SPF calculation + Forwarding Information Base (FIB) update**.

The legacy defaults come from Request for Comments (RFC) 2328 Appendix B: `MinLSInterval = 5000 ms` and `MinLSArrival = 1000 ms`. They were written in the 1990s for slow Central Processing Units (CPUs). Today they cause two problems:

- A router holds back a second change to the same LSA for seconds.
- A receiver discards a rapid update from its neighbor.

Setting every timer to `0 ms` is equally dangerous. Picture a faulty optic flapping 50 times per second. It would flood nonstop LSAs and lock the CPU in back-to-back SPF runs.

Modern OSPF solves both problems at once with **three-stage exponential throttling** (`initial-wait`, `second-wait`, `max-wait`). It is quick the first time and patient when things keep changing:

1. **First event:** fires after **`initial-wait` (`50 ms`)**. That adds only 50 ms to the reaction to a clean link cut. It is still long enough to batch news that arrives together into one SPF run.
2. **Second rapid event:** waits **`second-wait` (`200 ms`)**.
3. **Continued flapping:** doubles the wait (`400 → 800 → 1600 → 3200 ms`) up to **`max-wait` (`5000 ms`)**. This shields the CPU until the link stabilizes.
4. **Quiet again:** once the topology stays quiet past the hold window, the timer resets to `initial-wait` (`50 ms`). The next clean outage is fast again.

```mermaid
flowchart LR
  A["50 ms<br/>initial-wait"] --> B["200 ms<br/>second-wait"] --> C["400 ms"] --> D["800 ms"] --> E["1600 ms"] --> F["3200 ms"] --> G["5000 ms<br/>max-wait"]
```

In short: each wait doubles until it reaches the cap, and a quiet period resets the next wait to 50 ms.

Step through a link failure on SR Linux `r1` with its default waits, before Task 1:

```show
title: Default waits hold the news back
text: r1 runs SR Linux defaults, lsa-initial-wait 5000 ms and spf-initial-wait 1000 ms. The r1–r2 cable is pulled.
simplifies: Detection is instant (the interface goes down); acknowledgments and r2's own LSA are left out.
simulate:
  - caption: The r1–r2 link goes down. r1 knows within milliseconds, and its Router-LSA should now drop the r2 link.
    links: {r1:e1-2: down}
  - caption: "r1 originates the changed Router-LSA at once: in our captures it left about 110–135 ms after the pull, with these defaults and with Task 1's alike. lsa-initial-wait (5000 ms by default) is the hold before r1 may originate the next change, so a link that comes back soon after waits seconds to be advertised."
    send:
      - {from: r1, to: r3, label: "LSU · r1 Router-LSA", color: "#1c7ed6", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.1, LSA: Router-LSA 10.255.0.1, Removed: r2 link}, tag: [Removed]}
    ports: {r1:e1-2: {text: LSA sent, tone: ok}}
  - caption: Separately, r1 waits spf-initial-wait, 1000 ms, before it recomputes its own routes. Until then h1's traffic still heads for the dead link.
    send: [{path: [h1, r1], label: "dst 192.168.2.10", color: "#e8590c", drop: "route not moved yet"}]
  - caption: Only then does r1 move h1's traffic to r3. Detection and flooding took milliseconds; r1's SPF wait took a second.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
  - caption: Setting every wait to 0 ms isn't the answer either. A flapping optic would then flood an LSA and trigger an SPF on every bounce, so modern timers back off instead.
```

### Why `lsa-arrival` must stay below your neighbor's `lsa-second-wait`

The **`lsa-arrival`** timer (`MinLSArrival`) is a rate limit on the *receiving* side. Say a neighbor sends two updates for the same LSA faster than your `lsa-arrival` window. Your router silently discards the second one.

An example: `r2` sends a second, legitimate Router-LSA `200 ms` after the first. `r1` still uses the legacy `1000 ms` `lsa-arrival`, so `r1` drops it. Now `r2` must wait a whole **`5000 ms` (`RxmtInterval`)** before it retransmits. Keep **`lsa-arrival` (`100 ms`)** equal to or lower than your neighbors' `lsa-second-wait` (`200 ms`), and that 5-second stall can't happen.

Step through `r2` sending two real changes `200 ms` apart while `r1` still uses the `1000 ms` arrival limit:

```show
title: A too-strict lsa-arrival drops a real update
text: r2 changes its Router-LSA twice, 200 ms apart (its second-wait); r1's lsa-arrival is 1000 ms.
simplifies: Sequence numbers are made up; the 5 s wait is compressed into one step.
tables:
  "r1's copy of r2's Router-LSA":
    columns: [LSA, sequence, state]
    rows:
      - [Router-LSA 10.255.0.2, "0x80000004", current]
simulate:
  - caption: r2 floods sequence 0x80000005. r1 accepts it, because its last copy is older than 1000 ms.
    send:
      - {from: r2, to: r1, label: "LSU · seq 0x…05", color: "#1c7ed6", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2, Seq: "0x80000005"}, tag: [Seq]}
    tables: {"r1's copy of r2's Router-LSA": {set: [[Router-LSA 10.255.0.2, "0x80000005", current]]}}
  - caption: 200 ms later r2 floods sequence 0x80000006 with a second real change. It arrives inside r1's 1000 ms window, so r1 discards it.
    send:
      - {from: r2, to: r1, label: "LSU · seq 0x…06", color: "#1c7ed6", drop: "lsa-arrival 1000 ms", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2, Seq: "0x80000006"}, new: [Seq], tag: [Seq]}
    tables: {"r1's copy of r2's Router-LSA": {set: [[Router-LSA 10.255.0.2, "0x80000005", stale]]}}
  - caption: No acknowledgment came back, so r2 retransmits after its RxmtInterval of 5 s. Only now does r1 learn the second change.
    send:
      - {from: r2, to: r1, label: "LSU retransmit · 0x…06", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, Seq: "0x80000006", Kind: retransmission}, tag: [Seq, Kind]}
    tables: {"r1's copy of r2's Router-LSA": {set: [[Router-LSA 10.255.0.2, "0x80000006", "current, 5 s late"]]}}
  - caption: With lsa-arrival 100 ms, below r2's 200 ms second-wait, the second copy would have been accepted at once.
```

<details class="deeper"><summary>Going deeper: the exact rules behind the three timers (RFC 2328 §12.4, §13, Appendix B)</summary>

**MinLSInterval (origination).** RFC 2328 §12.4: a router may not originate a new instance of the same LSA more often than once every MinLSInterval (5 s in the RFC's constants). A change that comes sooner is held and sent when the interval ends, carrying every change made meanwhile. The throttles in this lab replace that fixed wait with a short first wait and a growing one under storm.

**MinLSArrival (acceptance).** RFC 2328 §13 step 5(a): if the database copy of an LSA was installed less than MinLSArrival ago (1 s in the RFC), a newer instance received by flooding is discarded **without an acknowledgment**. That missing acknowledgment is what makes the sender retransmit after its RxmtInterval (5 s by default), the stall you just stepped through. The check stops one LSA that changes too fast from flooding the area with every intermediate version.

**SPF scheduling.** RFC 2328 says only that a changed LSA "may cause the routing table calculation to be scheduled". How long to wait is left to the implementation. FRR 10.4's `timers throttle spf <delay> <initial-hold> <max-hold>` (defaults `0`, `50`, `5000` ms in `lib/libospf.h`) runs the first SPF after `delay`; an event that arrives within the hold time of the last SPF waits out the rest of that hold, and each such event lengthens the hold by one more `initial-hold` step (50, 100, 150 ms …) up to `max-hold`, while an event after a quiet hold resets it (`ospf_spf_calculate_schedule()` in FRR's `ospfd/ospf_spf.c`). That growth is linear, not doubling; SR Linux's `spf-initial-wait`, `spf-second-wait` and `spf-max-wait` work as described above. RFC 8405 defines a standard SPF back-off so that routers from different vendors in one area wait the same way.

**Why the whole area should agree.** If one router recomputes after 50 ms and its neighbor after 1 s, packets can loop between them in that window (a micro-loop, RFC 5715). Matching values on every router keep the routers' views changing together.

</details>

### Reading SR Linux `timers` vs FRR `show ip ospf`

The two platforms show the same timers under different names, all in milliseconds:

| What | SR Linux (`info from state ... timers`) | FRR (`show ip ospf`) |
|---|---|---|
| SPF waits | `spf-wait`: `spf-initial-wait`, `spf-second-wait`, `spf-max-wait` | `Initial SPF scheduling delay`, `Minimum hold time`, `Maximum hold time` |
| LSA origination | `lsa-generate`: `lsa-initial-wait`, `lsa-second-wait`, `max-lsa-wait` | `Minimum LSA interval` |
| LSA arrival | `lsa-arrival` | `Minimum LSA arrival` |

FRR's `show ip ospf` also shows the total `SPF algorithm executed` counter.

## Tune the SPF and LSA waits

Inspect SR Linux `r1`'s default OSPF timers right now:

```on:r1
info from state network-instance default protocols ospf instance main timers
```

```text
lsa-generate { max-lsa-wait 5000  lsa-initial-wait 5000  lsa-second-wait 5000 }
spf-wait     { spf-max-wait 10000 spf-initial-wait 1000  spf-second-wait 1000 }
lsa-arrival 1000
```

Read it this way:

- SR Linux waits **1,000 ms** before running SPF.
- It sends the first changed LSA at once: about 110–135 ms after a cable pull in our captures.
- It holds the *next* change to the same LSA until **5,000 ms** after the first (`lsa-initial-wait`, the role of RFC 2328's `MinLSInterval`). In a flap test with these defaults, `r1`'s second Router-LSA followed its first by 5.8 s.

FRR (`show ip ospf`) starts SPF immediately (`0 ms`). It still shows a **5,000 ms** `LSA minimum interval`, but FRR 10.4 applies that only to opaque LSAs. Its Router-LSAs go out as soon as they change (measured in `ospf-convergence-throttling-frr`).

```mermaid
flowchart LR
  E1["1st change<br/>wait 50 ms"] --> E2["2nd flap<br/>wait 200 ms"] --> E3["3rd flap<br/>wait 400 ms"] --> EM["Storm<br/>cap at 5000 ms"]
```

**Predict.** After Task 1, if a link flaps once cleanly, how long will `r1` wait before running SPF? How soon may it send a *second* changed Router-LSA? What if the link flaps 10 times in a row?

**Task 1.** Tune SPF and LSA throttle timers on all four routers: `50 / 200 / 5000 ms` SPF wait, `50 ms` initial LSA generation wait, and `100 ms` minimum LSA arrival. SR Linux also gets the full `50 / 200 / 5000 ms` LSA backoff:

```on:r1
enter candidate
set / network-instance default protocols ospf instance main timers spf-wait spf-initial-wait 50
set / network-instance default protocols ospf instance main timers spf-wait spf-second-wait 200
set / network-instance default protocols ospf instance main timers spf-wait spf-max-wait 5000
set / network-instance default protocols ospf instance main timers lsa-generate lsa-initial-wait 50
set / network-instance default protocols ospf instance main timers lsa-generate lsa-second-wait 200
set / network-instance default protocols ospf instance main timers lsa-generate max-lsa-wait 5000
set / network-instance default protocols ospf instance main timers lsa-arrival 100
commit now
```

```on:r3
enter candidate
set / network-instance default protocols ospf instance main timers spf-wait spf-initial-wait 50
set / network-instance default protocols ospf instance main timers spf-wait spf-second-wait 200
set / network-instance default protocols ospf instance main timers spf-wait spf-max-wait 5000
set / network-instance default protocols ospf instance main timers lsa-generate lsa-initial-wait 50
set / network-instance default protocols ospf instance main timers lsa-generate lsa-second-wait 200
set / network-instance default protocols ospf instance main timers lsa-generate max-lsa-wait 5000
set / network-instance default protocols ospf instance main timers lsa-arrival 100
commit now
```

```on:r2
configure terminal
router ospf
 timers throttle spf 50 200 5000
 timers throttle lsa all 50
 timers lsa min-arrival 100
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     timers throttle spf 50 200 5000
     timers throttle lsa 50 200 5000
     timers lsa arrival 100
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: |
    /configure router "Base" ospf 0 timers spf-wait spf-initial-wait 50 spf-second-wait 200 spf-max-wait 5000
    /configure router "Base" ospf 0 timers lsa-generate lsa-initial-wait 50 lsa-second-wait 200 max-lsa-wait 5000
    /configure router "Base" ospf 0 timers lsa-arrival 100
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r4
configure terminal
router ospf
 timers throttle spf 50 200 5000
 timers throttle lsa all 50
 timers lsa min-arrival 100
exit
end
```

Verify the tuned timers on `r1` and `r4`:

```on:r1
info from state network-instance default protocols ospf instance main timers
```

```on:r4
show ip ospf
```

### What happened

All four routers now run SPF `50 ms` after a single topology change, instead of SR Linux's `1,000 ms`. SR Linux may advertise a second change `50 ms` after the first, instead of `5,000 ms`. In a flap test, `r1`'s second Router-LSA followed its first by 77–89 ms. If a link flaps continuously, the waits still back off to `5,000 ms` by themselves.

Notice the platform difference:

- FRR's `timers throttle lsa all 50` sets one fixed minimum LSA generation interval (`50 ms`). FRR 10.4 checks it only for opaque LSAs.
- SR Linux's `lsa-generate` uses a full three-stage exponential backoff (`50 / 200 / 5000 ms`).

Step through `r1`'s waits after Task 1 as the `r1`–`r2` link flaps:

```show
title: 50 ms once, then doubling to 5 s, then back
text: "SPF waits are now 50 / 200 / 5000 ms. On SR Linux r1 lsa-generate backs off LSA origination the same way, one step behind: the first changed LSA goes out at once, the next no sooner than lsa-initial-wait (50 ms) after it."
simplifies: Each flap is one step; the 800, 1600 and 3200 ms steps are folded together.
tables:
  "r1: wait before SPF":
    columns: [trigger, wait]
    rows: []
simulate:
  - caption: First change after a quiet period. r1 floods its new Router-LSA at once and runs SPF after spf-initial-wait, 50 ms, which gathers changes arriving together into one run.
    links: {r1:e1-2: down}
    tables: {"r1: wait before SPF": {set: [[1st change, 50 ms]]}}
    send:
      - {from: r1, to: r3, label: "LSU · at once", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Wait before: none (~125 ms to detect)}, tag: [Wait before]}
  - caption: The link comes back almost at once. A second change inside the hold window waits spf-second-wait, 200 ms, for its SPF; its LSA may go 50 ms after the first one (77–89 ms in our flap test).
    links: {r1:e1-2: up}
    tables: {"r1: wait before SPF": {set: [[2nd change, 200 ms]]}}
    send:
      - {from: r1, to: r3, label: "LSU · 50 ms after the first", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Wait before: 50 ms after the last}, new: [Wait before], tag: [Wait before]}
  - caption: It keeps flapping. Each new change doubles the wait, 400, 800, 1600, 3200 ms, until max-wait caps it at 5000 ms. Fewer LSAs and SPF runs, however hard it flaps.
    links: {r1:e1-2: down}
    tables: {"r1: wait before SPF": {set: [[3rd change, 400 ms], [4th to 7th, "800 → 3200 ms"], [8th change on, 5000 ms cap]]}}
    ports: {r1:e1-2: {text: flapping · 5 s waits, tone: warn}}
  - caption: The link settles. After a quiet period the backoff resets, so the next clean failure is handled in 50 ms again.
    links: {r1:e1-2: up}
    tables: {"r1: wait before SPF": {set: [[next clean change, 50 ms]]}}
    ports: {r1:e1-2: {text: stable · reset, tone: ok}}
```

```quiz
question: "After Task 1, the `r1`–`r2` cable is pulled once after a long quiet period. How long does `r1` wait before running SPF?"
choices:
  - text: "50 ms, the initial wait"
    correct: true
    why: "The first change after a quiet period waits only spf-initial-wait, long enough to gather changes that arrive together. (The new Router-LSA itself goes out at once.)"
  - text: "200 ms, the second wait"
    why: "spf-second-wait applies to a further change while the backoff is active, not the first one."
  - text: "1000 ms, as before Task 1"
    why: "That was SR Linux's default spf-initial-wait. Task 1 lowered it to 50 ms."
```

```quiz
question: "Why does `lsa-arrival` on `r1` need to stay below `r2`'s `lsa-second-wait`?"
choices:
  - text: "Otherwise r1 discards r2's second real update and waits about 5 s for the retransmission"
    correct: true
    why: "A copy arriving inside r1's arrival window is dropped and unacknowledged, so r2 resends it only after RxmtInterval."
  - text: "Otherwise the adjacency drops to ExStart"
    why: "lsa-arrival only filters LSA copies; it never touches the neighbor state."
  - text: "Otherwise r2 floods the LSA twice and doubles the load"
    why: "The cost isn't extra load, it is a 5-second stale copy on r1."
```

```quiz
question: "What does SR Linux's `lsa-generate 50 200 5000` do that FRR's `timers throttle lsa all 50` doesn't?"
choices:
  - text: "It backs off LSA origination exponentially during a flap storm"
    correct: true
    why: "SR Linux doubles its LSA wait up to 5000 ms; FRR keeps one fixed 50 ms minimum and relies on its SPF backoff."
  - text: "It speeds up the first LSA after a quiet period"
    why: "Neither delays the first changed Router-LSA: SR Linux sent it about 110–135 ms after the pull with or without Task 1, and FRR checks its minimum only for opaque LSAs."
  - text: "It changes how long received LSAs are kept"
    why: "Neither command affects LSA lifetime; that's MaxAge, 3600 s."
```

## Explore: the waits, measured

### Change one thing, run, compare

The timers you set in Task 1 are easy to read and hard to feel. Open the **Viewer** and its **Experiments**
tab. The strip on top has two levers.

| Lever | What it sets | The commands it types |
|---|---|---|
| **Failure** | What breaks a second into the run: the `r1–r2` cable is pulled (both interfaces go down at once), or `r1–r2` goes silent (both stay up, and BFD from the last lab notices) | nothing: the run puts it in and repairs it |
| **SPF and LSA waits** | Task 1's `50 / 200 / 5000 ms` on all four routers, or each platform's defaults | SR Linux: `... timers spf-wait spf-initial-wait 50` and the rest of Task 1, or `delete ... timers`; FRR: `timers throttle spf 50 200 5000`, `timers throttle lsa all 50`, `timers lsa min-arrival 100`, or their `no` forms |

**▶ Run** sets the levers, waits until the `r1–r2` adjacency is up, then `h1` pings `h2` about 100 times
a second while the failure goes in. The run follows OSPF until traffic is back, then repairs the link.
**Reset** puts back Task 1's design. The results look the same as in the last lab:

- four tiles: **Downtime**, **Detected in**, **Flooded to all** and **Probes lost**;
- a verdict with **Why**;
- the event strip with its list, each event with where it was measured.

**Pin this run** to compare the next one with it.

```show
title: The same cable pull, two sets of waits
text: "Simulated, with the numbers of runs 1 and 2 below. r1 runs SR Linux: its default waits 1 s before an SPF."
start:
  ports:
    r1:e1-3: {text: "SPF wait 1 s", tone: warn}
tables:
  "Runs":
    columns: [waits, detected in, flooded to all, downtime]
    rows:
      - [defaults, "–", "–", "–"]
      - [50 / 200 / 5000 ms, "–", "–", "–"]
simulate:
  - caption: h1's probe crosses the north path. Then the r1–r2 cable is pulled. Both interfaces go down, so r1 and r2 know at once (r2 logged it 4.3 ms later).
    send:
      - {path: [h1, r1, r2, r4, h2], label: "probe", color: "#e8590c"}
    links: {r1:e1-2: down}
  - caption: r2 floods a new Router-LSA without the r1–r2 link. r4, r3 and r1 all have it within 1.6 ms.
    send:
      - {from: r2, to: r4, label: "LSU r2", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, Adv Router: 10.255.0.2, Removed: r1 link}, tag: [LSA, Removed], color: "#1c7ed6"}
      - {from: r4, to: r3, label: "LSU r2", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, Adv Router: 10.255.0.2, Removed: r1 link}, tag: [LSA, Removed], color: "#1c7ed6", at: 0.4}
      - {from: r3, to: r1, label: "LSU r2", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, Adv Router: 10.255.0.2, Removed: r1 link}, tag: [LSA, Removed], color: "#1c7ed6", at: 0.8}
  - caption: r2 and r4 (FRR, SPF at once by default) move their routes back toward h1 in 15 ms. But h1's packets enter at r1, and r1 waits its default second before running SPF. Until then it still sends them toward the dead link.
    send:
      - {path: [h1, r1], label: "probe", color: "#e8590c", drop: "no SPF yet"}
    tables: {"Runs": {set: [[defaults, "4.3 ms", "1.6 ms", "…"]]}}
  - caption: r1's SPF runs, its route moves to r3, and the probe gets answers again 1.02 s after the pull.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "probe", color: "#2b8a3e"}
    tables: {"Runs": {set: [[defaults, "4.3 ms", "1.6 ms", "1.02 s"]]}}
  - caption: Run 1, Task 1's waits. Detection and flooding are the same; r1 now waits 50 ms before its SPF, and traffic is back after 71 ms.
    ports: {r1:e1-3: {text: "SPF wait 50 ms", tone: ok}}
    send:
      - {path: [h1, r1, r3, r4, h2], label: "probe", color: "#2b8a3e"}
    tables: {"Runs": {set: [[50 / 200 / 5000 ms, "3.9 ms", "1.7 ms", "71 ms"]]}}
```

**Predict:** the card showed one cable pull with each set of waits. When the failure is silent and BFD has
to notice it, how much of the outage will Task 1's waits still save?

1. **Reset**, then **▶ Run**: Task 1's waits on a cable pull. **Pin this run**.
2. **SPF and LSA waits** Defaults (before Task 1), **▶ Run**.
3. **Failure** r1–r2 goes silent (BFD notices), **SPF and LSA waits** 50 / 200 / 5000 ms (Task 1), **▶ Run**.
4. **SPF and LSA waits** Defaults (before Task 1), **▶ Run**.

**Reset** when you're done, so the checks see the finished design.

### What happened

This is one set of runs on the PYITE virtual machine. Yours will land tens of milliseconds either side (a repeat of
run 1 here measured 97 ms and 7 probes lost), but the gap between runs 1 and 2 stays.

| Run | Levers | Detected in | Flooded to all | Downtime | Probes lost |
|---|---|---|---|---|---|
| 1 | Cable pulled, 50 / 200 / 5000 ms | 3.9 ms (interface down) | 1.7 ms | 71 ms | 5 |
| 2 | Cable pulled, defaults | 4.3 ms (interface down) | 1.6 ms | 1.02 s | 90 |
| 3 | Silent, 50 / 200 / 5000 ms | 2.64 s (BFD) | 1.6 ms | 2.72 s | 241 |
| 4 | Silent, defaults | 2.28 s (BFD) | 1.7 ms | 3.32 s | 295 |

Runs 1 and 2 had the same detection and the same flood, a few milliseconds each. The whole difference,
71 ms against 1.02 s, was waiting. In run 2 the event strip shows `r2` and `r4` changing their routes at
15 ms. Traffic came back only at 1.02 s, when `r1` had
run its SPF (SR Linux waits 1 s before an SPF by default). With Task 1's waits, `r1` sent its new Router-LSA at 107 ms, and its route had already
moved: traffic was back at 74 ms.

There is a price in run 1's strip too: FRR now waits 50 ms before an SPF where its default was 0, so
`r2`'s and `r4`'s routes changed at 64 ms instead of 15. A small wait gathers the news of one failure
into one SPF.

Runs 3 and 4 are silent failures. There BFD's 2 to 3 seconds dwarf the waits. (Where in that range it lands
depends on where in its 1 s cycle the failure falls.) Task 1 still cut the time from detection to traffic
back from 1.04 s to 67 ms, but detection is the bigger stage there. Each stage matters only once the
stages before it are fast.

```quiz
question: "Runs 1 and 2 (cable pulled) had the same detection and flood times. Why was run 2's downtime 1.02 s against 71 ms?"
choices:
  - text: "With defaults, SR Linux r1 waited about 1 s before its SPF, and h1's traffic enters at r1"
    correct: true
    why: "r2 and r4 moved their routes in 15 ms, but traffic came back only when r1 had run its SPF."
  - text: "The flood was slower with default timers"
    why: "The flood took 1.6 to 1.7 ms in both runs."
  - text: "Detection was slower without Task 1"
    why: "Both runs detected the pulled cable in about 4 ms, from the interface going down."
```

```quiz
question: "On a silent failure (runs 3 and 4), Task 1's waits mattered much less. Why?"
choices:
  - text: "BFD's 2 to 3 seconds of detection dwarf a wait of a second or less"
    correct: true
    why: "Each stage matters only once the stages before it are fast; here detection is the biggest stage."
  - text: "Throttling is disabled when BFD is on"
    why: "The waits still apply; they cut detection-to-recovery from 1.04 s to 67 ms. Detection itself was simply longer."
  - text: "Silent failures don't trigger SPF"
    why: "Once BFD declares the neighbor down, OSPF floods and runs SPF as usual."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-convergence-throttling
```

## Security lens

- Without exponential backoff, or with `max-wait` set too low, a compromised router or flapping access port can flood rapid LSA updates. Every router in the area then runs SPF nonstop, and the CPU is exhausted.
- Notice it: `show ip ospf` (FRR) reports the total `SPF algorithm executed` count. A rapidly climbing counter signals a flap storm or flooding attack.
- Stop it: keep a reasonable `max-wait` (`5000 ms`), keep `lsa-arrival` below `lsa-second-wait`, and mark host-facing interfaces `passive` so user ports cannot trigger OSPF topology churn.

## Further consideration

1. Why should `lsa-arrival` (`100 ms`) always be equal to or smaller than your neighbor's `lsa-second-wait` (`200 ms`)? What happens if a neighbor sends a legitimate second update faster than your `lsa-arrival` window?
2. Even with `50 ms` SPF timers, `r1` and `r4` never update their FIBs at the exact same microsecond after `r1–r2` fails. Explain how a transient micro-loop can form between `r1` and `r3` for a few milliseconds, and how Loop-Free Alternates (LFA) or ordered FIB updates prevent it.

## Reference

- Live captures from this lab (SR Linux 25.10.1, FRR 10.4.1, Dec 9 2026): `r1`'s LS Updates on `e1-3` after `r2`'s `eth1` went down, 125–134 ms with SR Linux defaults and with Task 1's timers (3 runs each), 111–128 ms with Task 1's in a re-walk (Dec 10, 3 runs); in flap tests `r1`'s second Router-LSA followed its first by 5.8 s (defaults) and 77–89 ms (Task 1); SR Linux YANG `srl_nokia-ospf.yang` defaults `lsa-initial-wait 5000`, `spf-initial-wait 1000`, `lsa-arrival 1000`
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `timers spf-wait`, `lsa-generate`, and `lsa-arrival`
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `timers throttle spf`, `timers throttle lsa all`, and `timers lsa min-arrival`
- [RFC 2328 §12.4, §13 and Appendix B](https://www.rfc-editor.org/rfc/rfc2328#section-13): MinLSInterval and MinLSArrival, and their original defaults (`5 s` and `1 s`, Appendix B)
- [RFC 8405](https://www.rfc-editor.org/rfc/rfc8405): SPF back-off delay algorithm
- [RFC 5715](https://www.rfc-editor.org/rfc/rfc5715): framework for loop-free convergence (micro-loops)
- [FRR `ospfd/ospf_spf.c` and `lib/libospf.h`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_spf.c): `ospf_spf_calculate_schedule()` hold growth and default timers
