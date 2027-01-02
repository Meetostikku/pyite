# SPF backoff and LSA throttling

## Introduction

**Convergence in brief.** After a failure, Open Shortest Path First (OSPF) goes through several
steps before traffic flows again: detect the failure, send a new Link-State Advertisement (LSA),
flood it, run Shortest Path First (SPF), and update the forwarding table. The first lab of this
series, `ospf-convergence-bfd`, makes the first step fast, and `ospf-adjacencies-hellos` tells OSPF's
story.

**The problem: wait, or react at once?** A router that reacts to every change at once can spend all
its time recomputing while a link flaps. A router that always waits adds that wait to every failure.
**Throttling** answers both: a short first wait, and longer waits while changes keep coming.

**Where it came from.** OSPF's original timers held a changed LSA for seconds (Request for Comments
(RFC) 2328 Appendix B). Implementations then each chose their own back-off algorithm for SPF, until RFC 8405, in June
2018, defined one standard algorithm so that routers from different vendors in one area wait the same
way (RFC 8405 §1). How the
two LSA timers came to differ is in a box in the Concepts.

**Where this lab fits.** This is the second of four labs in the convergence series. It keeps the
diamond and Bidirectional Forwarding Detection (BFD) from `bfd` and tunes the waits after detection. The next labs, `max-metric` and
`graceful-restart`, handle planned work on a router.

## Before you start

- `ospf-convergence-bfd-frr`: how Bidirectional Forwarding Detection (BFD) finds a silent failure quickly, and the five stages between a failure and traffic flowing again. This lab tunes two of those stages.

## Scenario

In the last lab you bound BFD to Open Shortest Path First (OSPF) on the north path, so link cuts are detected quickly. Detection is only the first step. Each router must then send a new **Link-State Advertisement (LSA)** and run **Shortest Path First (SPF)**. OSPF's original timers held a changed LSA for seconds. FRRouting (FRR) 10.4 starts at the other extreme: its first SPF runs with no wait at all.

In this lab you set SPF throttling and LSA pacing on all four FRR routers. Then you measure what the waits cost on a single cut, and what they buy when changes keep coming.

| Node | Platform | Default SPF delay / LSA minimum interval | Target Timers |
|------|----------|------------------------------------------|---------------|
| `r1`–`r4` | FRR | `0 ms` (hold `50`, max `5000`) / `5000 ms` | SPF `50/200/5000`, LSA `50`, arrival `100 ms` |

## Concepts for this lab

In `ospf-convergence-bfd-frr` you shrank failure detection from `40 s` to under a second. This lab tunes stages 2 and 4 of convergence: **LSA origination**, **LSA arrival** and **SPF scheduling**. The tool is **throttle timers**. For the full five-stage convergence budget, read `ospf-reading-convergence-and-operations`.

### What RFC 2328's timers did, and what FRR does today

Fast detection is only step one of convergence. The whole outage is **detection + LSA origination + flooding + SPF calculation + Forwarding Information Base (FIB) update**.

The legacy defaults come from Request for Comments (RFC) 2328 Appendix B: `MinLSInterval = 5000 ms` and `MinLSArrival = 1000 ms`. Applied as written, they cause two problems:

- A router holds a changed LSA for up to 5 seconds.
- A receiver discards a second update that arrives within 1 second.

FRR 10.4 doesn't work that way by default. Its first SPF waits `0 ms` (the table above). In this lab `r1` sent its changed Router-LSA as soon as the link went down (the step-through below).

Setting every timer to `0 ms` is equally risky. RFC 8405 says an SPF back-off reduces the computational load and churn on routers when several close-together events each trigger an SPF run. A faulty optic flapping many times a second would otherwise cause an LSA and an SPF run per flap.

Modern OSPF solves both problems at once with **three-stage throttling**: a short wait for the first event, a longer one while events keep coming, and a cap. Some implementations grow the wait exponentially (`initial-wait`, `second-wait`, `max-wait`). FRR's `timers throttle spf <delay> <initial-hold> <max-hold>` grows it in equal steps instead (`ospf_spf_calculate_schedule()` in `ospfd/ospf_spf.c`):

1. **First event:** SPF runs after **`delay` (`50 ms`)**. That adds only 50 ms to the reaction to a clean link cut. It is still long enough to batch news that arrives together into one SPF run.
2. **Second rapid event:** waits **`initial-hold` (`200 ms`)**.
3. **Continued flapping:** each further trigger inside the hold adds one more `initial-hold` step to the hold (`400 → 600 → 800 …` ms), up to **`max-hold` (`5000 ms`)**. This shields the Central Processing Unit (CPU) until the link stabilizes.
4. **Quiet again:** once the topology stays quiet past the hold window, the timer resets to `delay` (`50 ms`). The next clean outage is fast again.

For LSAs, FRR has two fixed numbers instead of a backoff:

- `timers lsa min-arrival <ms>` is the receive-side limit (`MinLSArrival`). It works exactly as RFC 2328 describes.
- `timers throttle lsa all <ms>` sets FRR's `MinLSInterval`, the minimum time between two originations of the same LSA. But in FRR 10.4 only opaque LSAs check it. The function that applies it, `ospf_lsa_refresh_delay()`, is called only from `ospfd/ospf_opaque.c`; the Router-LSA path never calls it.

We measured this in the lab (below). With the default `5000 ms` showing, `r1` re-originated its Router-LSA 264 ms after the previous one.

```mermaid
flowchart LR
  A["50 ms<br/>delay"] --> B["200 ms<br/>initial-hold"] --> C["400 ms"] --> D["600 ms"] --> E["800 ms"] --> F["… +200 ms each"] --> G["5000 ms<br/>max-hold"]
```

In short: each hold grows by 200 ms until it reaches the cap, and a quiet period resets the next wait to 50 ms. A trigger waits only for what is left of the current hold, so the waits you measure can be shorter than these numbers.

Step through a second change on `r1` under the legacy `5000 ms` minimum LSA interval:

```show
title: What RFC 2328's MinLSInterval does to a changed LSA
text: Simulated, the RFC 2328 rule with its 5000 ms constant. r1 originated its Router-LSA a moment ago. Now the r1–r2 link fails, so that LSA must change again.
simplifies: Detection is instant here (BFD from the previous lab); acknowledgments are left out.
start:
  ports:
    r1:eth2: {text: Router-LSA sent 1 s ago, tone: info}
simulate:
  - caption: The r1–r2 link goes down. r1 knows at once, and r1's Router-LSA should now drop the r2 link.
    links: {r1:eth2: down}
  - caption: With MinLSInterval 5000 ms, r1 may not originate the same LSA twice within 5 s. The new copy waits about 4 s while r3 and r4 still believe in the dead link.
    ports: {r1:eth2: {text: LSA held · 4 s left, tone: warn}}
  - caption: Only then does the new Router-LSA flood, and the others run SPF. Detection took milliseconds; origination took seconds.
    send:
      - from: r1
        to: r3
        label: "LSU · r1 Router-LSA"
        color: "#1c7ed6"
        pdu: {proto: OSPF LS Update, Router ID: 10.255.0.1, LSA: Router-LSA 10.255.0.1, Removed: r2 link}
        tag: [LSA, Removed]
    ports: {r1:eth2: {text: LSA sent, tone: ok}}
  - caption: Setting every timer to 0 ms isn't the answer either. A flapping optic would then flood an LSA and trigger an SPF on every bounce, so modern timers back off instead.
  - caption: FRR 10.4 doesn't hold a Router-LSA like this, whatever LSA minimum interval it shows. In this lab r1 sent the changed Router-LSA about 1.3 s after the previous one, as soon as the link went down.
```

### Why the arrival limit must stay below your neighbor's origination interval

The **`min-arrival`** timer (`MinLSArrival`) is a rate limit on the *receiving* side. Say a neighbor sends two updates for the same LSA faster than your arrival window. Your router discards the second one.

An example: `r2` sends a second, legitimate Router-LSA `200 ms` after the first. `r1` still uses the legacy `1000 ms` arrival limit, so `r1` drops it. `r1` keeps the stale copy until `r2` retransmits after its **`RxmtInterval` (`5 s`)**. Keep **`min-arrival` (`100 ms`)** at or below the fastest rate your neighbors originate the same LSA, and that 5-second stall can't happen.

FRR itself doesn't hold a changed Router-LSA back at all, as measured below. So on FRR, `min-arrival` is the only LSA pacing in play.

Step through `r2` sending two real changes `200 ms` apart while `r1` still uses the `1000 ms` arrival limit:

```show
title: A too-strict min-arrival drops a real update
text: r2 changes its Router-LSA twice in quick succession; r1's min-arrival is 1000 ms.
simplifies: Sequence numbers are made up; the 5 s wait is compressed into one step.
tables:
  "r1's copy of r2's Router-LSA":
    columns: [LSA, sequence, state]
    rows:
      - [Router-LSA 10.255.0.2, "0x80000004", current]
simulate:
  - caption: r2 floods sequence 0x80000005. r1 accepts it, because the last copy is older than 1000 ms.
    send:
      - from: r2
        to: r1
        label: "LSU · seq 0x…05"
        color: "#1c7ed6"
        pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2, Seq: "0x80000005"}
        tag: [Seq]
    tables: {"r1's copy of r2's Router-LSA": {set: [[Router-LSA 10.255.0.2, "0x80000005", current]]}}
  - caption: 200 ms later r2 floods sequence 0x80000006 with a second real change. It arrives inside r1's 1000 ms window, so r1 discards it.
    send:
      - from: r2
        to: r1
        label: "LSU · seq 0x…06"
        color: "#1c7ed6"
        pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2, Seq: "0x80000006"}
        new: [Seq]
        tag: [Seq]
        drop: "min-arrival 1000 ms"
    tables: {"r1's copy of r2's Router-LSA": {set: [[Router-LSA 10.255.0.2, "0x80000005", stale]]}}
  - caption: No acknowledgment came back, so r2 retransmits after its RxmtInterval of 5 s. Only now does r1 learn the second change.
    send:
      - {from: r2, to: r1, label: "LSU retransmit · 0x…06", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, Seq: "0x80000006"}, tag: [Seq]}
    tables: {"r1's copy of r2's Router-LSA": {set: [[Router-LSA 10.255.0.2, "0x80000006", "current, 5 s late"]]}}
  - caption: With min-arrival 100 ms, below the rate r2 can originate, the second copy would have been accepted at once.
```

<details class="deeper"><summary>Going deeper: the exact rules behind the three timers (RFC 2328 §12.4, §13, Appendix B)</summary>

**MinLSInterval (origination).** RFC 2328 §12.4: a router may not originate a new instance of the same LSA more often than once every MinLSInterval (5 s in the RFC's constants). The RFC says this may require delaying the next instance by up to MinLSInterval. The throttles in this lab replace that fixed wait with a short first wait and a growing one under storm.

**MinLSArrival (acceptance).** RFC 2328 §13 step 5(a): if the database copy of an LSA was installed less than MinLSArrival ago (1 s in the RFC), a newer instance received by flooding is discarded **without an acknowledgment**. That missing acknowledgment is what makes the sender retransmit after its RxmtInterval (5 s by default), the stall you just stepped through. The check stops one LSA that changes too fast from flooding the area with every intermediate version.

**FRR and MinLSInterval.** FRR keeps the setting (`timers throttle lsa all`, shown as `LSA minimum interval`), but in 10.4 only opaque LSAs are delayed by it (`ospf_lsa_refresh_delay()`, called from `ospf_opaque.c`). Router-LSA changes are refreshed at once (`ospf_router_lsa_update_area()` → `ospf_lsa_refresh()`), so on FRR the receivers' `MinLSArrival` and the SPF backoff do the pacing.

**SPF scheduling.** RFC 2328 says only that a changed LSA "may cause the routing table calculation to be scheduled". How long to wait is left to the implementation.

FRR 10.4's `timers throttle spf <delay> <initial-hold> <max-hold>` (defaults `0`, `50`, `5000` ms in `lib/libospf.h`) runs the first SPF after `delay`. An event that arrives within the hold time of the last SPF waits out the rest of that hold, and each such event lengthens the hold by one more `initial-hold` step (50, 100, 150 ms …) up to `max-hold`. An event after a quiet hold resets it (`ospf_spf_calculate_schedule()` in FRR's `ospfd/ospf_spf.c`).

That growth is linear, not doubling. RFC 8405 defines a standard SPF back-off so that routers from different vendors in one area wait the same way.

**Why the whole area should agree.** If one router recomputes after 50 ms and its neighbor after 1 s, packets can loop between them in that window (a micro-loop, RFC 5715). Matching values on every router keep the routers' views changing together.

**The two timers were once the same number.** Before 1997, a receiver accepted a new copy of an LSA only every 5 seconds, the same interval its owner had to keep between updates. RFC 2178 says this led to unwanted retransmissions even when the sender obeyed its limit, and blames the coarseness of some routers' clocks or two routers' clocks running at different speeds. It cut the receiver's limit to 1 second to ease that ([RFC 2178 Appendix G.5](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.5)).

</details>

**Why the receiver's limit is the shorter one.** When both limits were 5 seconds, a receiver sometimes refused a copy that its sender was allowed to send, and the sender had to retransmit ([RFC 2178 Appendix G.5](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.5)).

### Reading `show ip ospf` timers on FRR

`show ip ospf` reports the timers on these lines:

| Line | What it is |
|---|---|
| `Initial SPF scheduling delay` | the `delay` |
| `Minimum hold time between consecutive SPFs` | the `initial-hold` |
| `Maximum hold time between consecutive SPFs` | the `max-hold` |
| `Hold time multiplier is currently N` | the backoff's current step: the hold grows by one `initial-hold` per step; `1` or `2` when quiet |
| `LSA minimum interval`, `LSA minimum arrival` | the two LSA timers |
| `SPF algorithm last executed ... ago`, `Last SPF duration` | when SPF last ran and how long it took (microseconds on a lab this size) |

## Tune the SPF and LSA waits

Inspect `r1`'s default OSPF timers right now:

```on:r1
show ip ospf
```

```text
 OSPF Routing Process, Router ID: 10.255.0.1
 Supports only single TOS (TOS0) routes
 This implementation conforms to RFC2328
 RFC1583Compatibility flag is disabled
 OpaqueCapability flag is disabled
 Initial SPF scheduling delay 0 millisec(s)
 Minimum hold time between consecutive SPFs 50 millisec(s)
 Maximum hold time between consecutive SPFs 5000 millisec(s)
 Hold time multiplier is currently 2
 SPF algorithm last executed 30.257s ago
 Last SPF duration 119 usecs
 SPF timer is inactive
 LSA minimum interval 5000 msecs
 LSA minimum arrival 1000 msecs
 Write Multiplier set to 20
 Refresh timer 10 secs
 Maximum multiple paths(ECMP) supported 64
```

Read it this way:

- FRR starts SPF immediately (`0 ms` delay), but then holds off further runs.
- It shows an `LSA minimum interval` of **5,000 ms**, the `MinLSInterval` of RFC 2328 Appendix B. As the Concepts explain, it applies that only to opaque LSAs; Router-LSAs go out as soon as they change.
- It ignores a new copy of an LSA that arrives within **1,000 ms** of the last (`MinLSArrival`).

Other implementations pick other defaults (Nokia SR Linux waits `1000 ms` before SPF, per its Yet Another Next Generation (YANG) data model). So mixed networks can converge unevenly until you align them.

```mermaid
flowchart LR
  E1["1st change<br/>wait 50 ms"] --> E2["2nd flap<br/>wait 200 ms"] --> E3["3rd flap<br/>wait 400 ms"] --> EM["Storm<br/>cap at 5000 ms"]
```

**Predict.** Task 1 sets a `50 ms` first SPF delay, where FRR's default is `0 ms`. On a single clean cut, will Task 1 make `r1` move traffic sooner or later than the defaults? What does the delay buy if the link flaps 10 times in a row?

**Task 1.** Tune SPF and LSA timers on all four routers: `50 / 200 / 5000 ms` SPF throttle, `50 ms` minimum LSA interval, and `100 ms` minimum LSA arrival. The commands are the same on every router:

```on:r1
configure terminal
router ospf
 timers throttle spf 50 200 5000
 timers throttle lsa all 50
 timers lsa min-arrival 100
exit
end
```

```on:r3
configure terminal
router ospf
 timers throttle spf 50 200 5000
 timers throttle lsa all 50
 timers lsa min-arrival 100
exit
end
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

Verify the tuned timers on `r1` (and the same way on the others):

```on:r1
show ip ospf
```

```on:r4
show ip ospf
```

### What happened

All four routers now accept a fresh copy of an LSA after `100 ms` instead of `1,000 ms`. They still back off SPF to `5,000 ms` if a link flaps continuously. `show ip ospf` on `r1` now reports `Initial SPF scheduling delay 50`, `Minimum hold time ... 200`, `LSA minimum interval 50 msecs` and `LSA minimum arrival 100 msecs`.

Notice what FRR does and doesn't throttle:

- `timers throttle spf` is a real three-stage backoff (`50 / 200 / 5000 ms`, growing in equal steps).
- `timers throttle lsa all 50` sets one fixed minimum interval, which FRR 10.4 checks only for opaque LSAs.

Some implementations back off LSA generation in three stages too (Nokia SR Linux's `lsa-generate 50 200 5000`, in the vendor tabs). In FRR, the SPF backoff is what protects the CPU during a flap storm.

Step through `r1`'s SPF waits after Task 1 as the `r1`–`r2` link flaps:

```show
title: 50 ms once, then growing to 5 s, then back
text: Timers are now 50 / 200 / 5000 ms on every router. The r1–r2 link starts flapping.
simplifies: Each flap is shown as one step; the 600 ms to 4800 ms steps are folded together, and each wait is shown as the full hold.
tables:
  "r1: SPF waits":
    columns: [trigger, wait before SPF]
    rows: []
simulate:
  - caption: First change after a quiet period. r1 waits only the 50 ms delay, which batches any changes arriving together, then runs SPF.
    links: {r1:eth2: down}
    tables: {"r1: SPF waits": {set: [[1st change, 50 ms]]}}
  - caption: The link comes back almost immediately. A second trigger inside the hold window waits the initial-hold, 200 ms.
    links: {r1:eth2: up}
    tables: {"r1: SPF waits": {set: [[2nd change, 200 ms]]}}
  - caption: It keeps flapping. Each new trigger adds another 200 ms to the hold, 400, 600, 800 ms and on, until it is capped at max-hold.
    links: {r1:eth2: down}
    tables: {"r1: SPF waits": {set: [[3rd change, 400 ms], [4th to 25th, "600 → 4800 ms"], [26th change on, 5000 ms cap]]}}
    ports: {r1:eth2: {text: flapping · SPF 5 s, tone: warn}}
  - caption: The link settles. After a quiet period longer than the hold, the backoff resets, so the next clean failure is handled in 50 ms again.
    links: {r1:eth2: up}
    tables: {"r1: SPF waits": {set: [[next clean change, 50 ms]]}}
    ports: {r1:eth2: {text: stable · reset, tone: ok}}
```

#### Measured: what the timers really did in this lab

We changed `r1`'s cost on `eth1` (any change to `r1`'s Router-LSA would do). We captured on `r1:eth3`, the link to `r3`, and read `r3`'s OSPF debug log.

**Origination, before Task 1** (`LSA minimum interval 5000 msecs`). Two cost changes about 200 ms apart went out as two Router-LSAs 264 ms apart: `seq 0x8000000f` and `seq 0x80000010`. A cost change followed 1 s later by `r1:eth2` going down gave two originations 1.3 s apart. Nothing waited 5 s.

**Arrival, before Task 1** (`r3`'s `LSA minimum arrival 1000 msecs`). `r3` acknowledged the first instance. The second one arrived 264 ms later, and `r3` discarded it without an acknowledgment. `r1` retransmitted it 5.0 s later, one `RxmtInterval`:

```text
22:04:23.334614  10.0.2.0 > 224.0.0.5: LS-Update  Advertising Router 10.255.0.1, seq 0x8000000f
22:04:23.598587  10.0.2.0 > 224.0.0.5: LS-Update  Advertising Router 10.255.0.1, seq 0x80000010
22:04:24.338628  10.0.2.1 > 224.0.0.5: LS-Ack     Advertising Router 10.255.0.1, seq 0x8000000f
22:04:28.606260  10.0.2.0 > 224.0.0.5: LS-Update  Advertising Router 10.255.0.1, seq 0x80000010, age 6s
22:04:29.616739  10.0.2.1 > 224.0.0.5: LS-Ack     Advertising Router 10.255.0.1, seq 0x80000010
```

That is the second simulation above, measured: `r3` ran on the old copy for 5 s. Note also the `LS-Ack`s about 1 s after each update. FRR delays its acknowledgments by 1 s to batch them.

**Arrival, after Task 1** (`100 msecs`). The same test sent two instances 250 ms apart. `r3` accepted both and acknowledged them together in one `LS-Ack` a second later. No retransmission.

**SPF, after Task 1.** Eight cost changes 100 ms apart on `r1`. `r3`'s log (`debug ospf event`) printed the wait it chose before each SPF run:

```text
SPF: calculation timer delay = 50 msec
SPF: calculation timer delay = 113 msec
SPF: calculation timer delay = 356 msec
SPF: calculation timer delay = 511 msec
```

The first change after a quiet period waits the 50 ms `delay`. The next ones wait whatever is left of a hold that grows by 200 ms each time (200, 400, 600 ms). So the measured waits are shorter than the holds. Some changes arrived while a run was already scheduled (`calculation timer is already scheduled` in the log); they joined that run. Eight changes cost four SPF runs.

```quiz
question: "After Task 1 the `r1`–`r2` link fails once, after a long quiet period. How long does `r1` wait before running SPF?"
choices:
  - text: "50 ms, the initial delay"
    correct: true
    why: "The first trigger after a quiet period waits only the delay, long enough to batch changes that arrive together."
  - text: "200 ms, the initial hold"
    why: "The hold applies to a second trigger that arrives while the backoff is active, not to the first one."
  - text: "5000 ms, the maximum hold"
    why: "That cap is reached only during a sustained flap storm."
```

```quiz
question: "Why is setting every SPF and LSA timer to `0 ms` a bad idea?"
choices:
  - text: "FRR rejects timers below 50 ms"
    why: "It accepts them. The problem is what happens when a link misbehaves."
  - text: "A flapping link would trigger nonstop floods and back-to-back SPF runs, starving the CPU"
    correct: true
    why: "A backoff gives fast reaction to the first change and protection when changes keep coming."
  - text: "Zero timers break the adjacency"
    why: "Throttle timers don't touch Hellos or adjacencies. They only pace LSAs and SPF."
```

```quiz
question: "`r2` originates two real updates to the same LSA 200 ms apart, and `r1` still has `min-arrival` 1000 ms. What happens to the second update?"
choices:
  - text: "r1 discards it and learns the change only when r2 retransmits after about 5 s"
    correct: true
    why: "The copy arrived inside r1's arrival window, so it is dropped and unacknowledged, and r2 resends it after RxmtInterval."
  - text: "r1 queues it and processes it after 1000 ms"
    why: "min-arrival doesn't queue. The early copy is simply discarded."
  - text: "r1 accepts it, because min-arrival only applies to the same sequence number"
    why: "A repeat of the same sequence is a duplicate anyway. min-arrival limits newer copies of the same LSA."
```

## Explore: the waits, measured

### Change one thing, run, compare

The timers you set in Task 1 are easy to read and hard to feel. Open the **Viewer** and its **Experiments**
tab. The strip on top has two levers.

| Lever | What it sets | The commands it types |
|---|---|---|
| **Failure** | What breaks a second into the run: the `r1–r2` cable is pulled (both interfaces go down at once), or `r1–r2` goes silent (both stay up, and BFD from the last lab notices) | nothing: the run puts it in and repairs it |
| **SPF and LSA waits** | Task 1's `50 / 200 / 5000 ms` on all four routers, or FRR's defaults (SPF at once, hold `50`, max `5000`; LSA interval `5000`, arrival `1000`) | under `router ospf`: `timers throttle spf 50 200 5000`, `timers throttle lsa all 50`, `timers lsa min-arrival 100`, or their `no` forms |

**▶ Run** sets the levers, waits until the `r1–r2` adjacency is up, then `h1` pings `h2` about 100 times
a second while the failure goes in. The run follows OSPF until traffic is back, then repairs the link.
**Reset** puts back Task 1's design. The results look the same as in the last lab:

- four tiles: **Downtime**, **Detected in**, **Flooded to all** and **Probes lost**;
- a verdict with **Why**;
- the event strip with its list, each event with where it was measured.

**Pin this run** to compare the next one with it.

```show
title: The same cable pull, two sets of waits
text: "Simulated, with the numbers of one measured run of each kind below. All four routers run FRR."
start:
  ports:
    r1:eth3: {text: "SPF wait 50 ms", tone: info}
tables:
  "Runs":
    columns: [waits, detected in, flooded to all, downtime]
    rows:
      - [50 / 200 / 5000 ms, "–", "–", "–"]
      - [defaults, "–", "–", "–"]
simulate:
  - caption: h1's probe crosses the north path. Then the r1–r2 cable is pulled. Both interfaces go down, so r1 and r2 know at once (r1 logged it 4.6 ms later).
    send:
      - {path: [h1, r1, r2, r4, h2], label: "probe", color: "#e8590c"}
    links: {r1:eth2: down}
  - caption: r1 floods a new Router-LSA without the r1–r2 link, and r2 one without r1. Every router has r1's within 0.2 ms.
    send:
      - {from: r1, to: r3, label: "LSU r1", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Adv Router: 10.255.0.1, Removed: r2 link}, tag: [LSA, Removed], color: "#1c7ed6"}
      - {from: r3, to: r4, label: "LSU r1", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Adv Router: 10.255.0.1, Removed: r2 link}, tag: [LSA, Removed], color: "#1c7ed6", at: 0.4}
      - {from: r4, to: r2, label: "LSU r1", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Adv Router: 10.255.0.1, Removed: r2 link}, tag: [LSA, Removed], color: "#1c7ed6", at: 0.8}
    tables: {"Runs": {set: [[50 / 200 / 5000 ms, "4.6 ms", "0.2 ms", "…"]]}}
  - caption: Task 1's waits. Each router holds its SPF for 50 ms, which gathers both new LSAs into one SPF run. Meanwhile h1's packets still go toward the dead link.
    send:
      - {path: [h1, r1], label: "probe", color: "#e8590c", drop: "no SPF yet"}
  - caption: The SPF runs, the routes move to r3 at about 65 ms, and the probe's outage lasted 67 ms.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "probe", color: "#2b8a3e"}
    tables: {"Runs": {set: [[50 / 200 / 5000 ms, "4.6 ms", "0.2 ms", "67 ms"]]}}
  - caption: The defaults. Detection and flooding are the same; FRR now runs SPF at once, once per new LSA, so twice. The routes move at about 15 ms and the outage lasts 23 ms.
    ports: {r1:eth3: {text: "SPF at once", tone: ok}}
    send:
      - {path: [h1, r1, r3, r4, h2], label: "probe", color: "#2b8a3e"}
    tables: {"Runs": {set: [[defaults, "4.6 ms", "0.3 ms", "23 ms"]]}}
```

**Predict:** the card showed one cable pull with each set of waits. When the failure is silent and BFD has
to notice it, how much will Task 1's 50 ms matter? Will each router still need only one SPF run?

1. **Reset**, then **▶ Run**: Task 1's waits on a cable pull. **Pin this run**.
2. **SPF and LSA waits** Defaults (before Task 1), **▶ Run**.
3. **Failure** r1–r2 goes silent (BFD notices), **SPF and LSA waits** 50 / 200 / 5000 ms (Task 1), **▶ Run**.
4. **SPF and LSA waits** Defaults (before Task 1), **▶ Run**.

**Reset** when you're done, so the checks see the finished design.

### What happened

Each row below is several runs on the PYITE virtual machine (the last column says how many), given as
the lowest and highest value measured. Yours will land somewhere near them, not on them.

| Run | Levers | Detected in | Flooded to all | Downtime | Probes lost | Runs |
|---|---|---|---|---|---|---|
| 1 | Cable pulled, 50 / 200 / 5000 ms | 4.1–8.4 ms (interface down) | 0.2–0.4 ms | 67–82 ms | 5–6 | 4 |
| 2 | Cable pulled, defaults | 4.6–9.3 ms (interface down) | 0.3–1.1 ms | 23–33 ms | 1–2 | 4 |
| 3 | Silent, 50 / 200 / 5000 ms | 0.64–0.87 s (BFD) | 0.3–0.5 ms | 0.72–0.95 s | 54–72 | 3 |
| 4 | Silent, defaults | 0.66–0.88 s (BFD) | 0.3–1.8 ms | 0.69–0.90 s | 51–68 | 3 |

Runs 1 and 2 had the same detection (a few milliseconds) and the same flood (about a millisecond or less). The
difference was the wait, and here it goes the other way from what the timers' names suggest. Task 1 made
this single failure about 50 ms *slower*. FRR's default first SPF delay is `0 ms`, so with the defaults
the routes moved 15 to 27 ms after the pull. With Task 1's `50 ms` delay they moved at 65 to 76 ms.

What the 50 ms bought is in the strip's SPF lane. With the defaults every router ran SPF twice, in every
run: once for `r1`'s new Router-LSA and once for `r2`'s, about a millisecond apart. With Task 1's waits
each router ran SPF once for both. On four routers that saves little. During a storm of changes, when the
hold grows toward `5000 ms`, gathering news into fewer SPF runs is what keeps the routers' processors
free. Both settings already back off, since FRR's default hold also grows to `5000 ms`.

Runs 3 and 4 are silent failures. There BFD's 0.64 to 0.88 s of detection dwarf the waits. (Where in that range it lands
depends on where in its 300 ms cycle the failure falls.) From detection to traffic back
took 73 to 81 ms with Task 1's waits and 19 to 23 ms with the defaults. It is the same 50 ms, now a small part
of the whole.

In one of the three silent runs with Task 1's waits, `r1` and `r2` noticed 88 ms apart. That is more
than the 50 ms wait, so each router still ran SPF twice. Each stage matters only once the stages before it are fast.

```quiz
question: "Runs 1 and 2 (cable pulled) had the same detection and flood times. Why was run 1, with Task 1's waits, slower?"
choices:
  - text: "Task 1 makes every router wait 50 ms before its first SPF, where FRR's default is to run it at once"
    correct: true
    why: "The routes moved at 15 to 27 ms with the defaults and at 65 to 76 ms with Task 1's waits: the 50 ms delay."
  - text: "The flood was slower with Task 1's LSA timers"
    why: "The flood took about a millisecond or less in every run."
  - text: "Detection was slower with Task 1's timers"
    why: "Both settings detected the pulled cable in a few milliseconds, from the interface going down."
```

```quiz
question: "Then what does Task 1's 50 ms delay buy?"
choices:
  - text: "The two new Router-LSAs from r1 and r2 are handled in one SPF run instead of two"
    correct: true
    why: "The strip's SPF lane shows one run per router with Task 1's waits and two with the defaults. In a storm of changes, fewer SPF runs keep the processor free."
  - text: "A faster flood"
    why: "SPF timers don't touch flooding; the flood took about the same time in every run."
  - text: "Faster detection of silent failures"
    why: "BFD detects silent failures; SPF timers start only after detection."
```

## Summary

- After a failure is detected, two waits decide how long failover takes: the wait before a new LSA and the wait before
  the SPF run.
- A long fixed wait slows every failover. No wait at all makes a flapping link trigger an LSA and an SPF run on every
  bounce.
- Three-stage throttling avoids both. The first event waits briefly, the next ones wait longer up to a cap, and a quiet
  spell makes the next reaction fast again.
- FRR's SPF hold grows in equal steps up to the cap. FRR 10.4 applies its LSA interval only to opaque LSAs, so a changed
  Router-LSA goes out at once.
- A receiver discards a new copy of an LSA that arrives too soon, and the sender resends it only after 5 seconds. Keep
  the arrival limit at or below the pace at which neighbors send.
- Matching values on every router keep their views changing together. Otherwise packets can loop for a moment.
- You set 50 / 200 / 5000 ms on all four routers. A single cable pull took about 50 ms longer than with FRR's defaults,
  but each router ran SPF once instead of twice.
- On a silent failure, detection by BFD is still the longest stage.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MinLSInterval | The minimum time between two originations of the same LSA; 5 seconds in RFC 2328 | What RFC 2328's timers did, and what FRR does today |
| MinLSArrival | The minimum time between accepted copies of the same LSA; 1 second in RFC 2328 | What RFC 2328's timers did, and what FRR does today |
| Three-stage throttling | A short first wait, a longer one while events keep coming, and a cap | What RFC 2328's timers did, and what FRR does today |
| Delay | The wait after the first event; 50 ms in this lab | What RFC 2328's timers did, and what FRR does today |
| Initial hold | The wait after a second rapid event; 200 ms in this lab | What RFC 2328's timers did, and what FRR does today |
| Max hold | The cap that a growing wait can't pass; 5000 ms in this lab | What RFC 2328's timers did, and what FRR does today |
| RxmtInterval | How long a sender waits for an acknowledgment before it resends; 5 seconds | Why the arrival limit must stay below your neighbor's origination interval |
| Micro-loop | Packets looping between two routers that recompute at different times | Why the arrival limit must stay below your neighbor's origination interval |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-convergence-throttling-frr
```

## Security lens

- Without an SPF backoff, or with `max-wait` set too low, a compromised router or flapping access port can flood rapid LSA updates. Every router in the area then runs SPF nonstop, and the CPU is exhausted.
- Notice it: `show ip ospf` reports the total `SPF algorithm executed` count. A rapidly climbing counter signals a flap storm or flooding attack.
- Stop it: keep a reasonable SPF `max-wait` (`5000 ms`), keep `timers lsa min-arrival` short (`100 ms`) so a real failover update is never ignored for long, and mark host-facing interfaces `passive` so user ports cannot trigger OSPF topology churn.

## Further consideration

1. Here a neighbor may re-originate an LSA every `50 ms` (`timers throttle lsa all 50`), but each router ignores a new copy that arrives within `100 ms` of the last (`timers lsa min-arrival 100`). What happens to a legitimate second update that arrives inside that window, and how long until RFC 2328's retransmission delivers it anyway?
2. Even with `50 ms` SPF timers, `r1` and `r4` never update their FIBs at the exact same microsecond after `r1–r2` fails. Explain how a transient micro-loop can form between `r1` and `r3` for a few milliseconds, and how Loop-Free Alternates (LFA) or ordered FIB updates prevent it.

## Reference

- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `timers throttle spf`, `timers throttle lsa all`, and `timers lsa min-arrival`
- [RFC 2328 §12.4, §13 and Appendix B](https://www.rfc-editor.org/rfc/rfc2328.html#section-13): MinLSInterval and MinLSArrival, and their original defaults (`5 s` and `1 s`, Appendix B)
- [FRR `ospfd/ospf_lsa.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_lsa.c) and [`ospfd/ospf_flood.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_flood.c): `ospf_lsa_refresh_delay()` reads `min_ls_interval` (called from `ospf_opaque.c` only); the Router-LSA refresh path; `ospf_flood()` discards an LSA received within `min_ls_arrival`
- Live output from this lab (Dec 2026): LS Updates and LS Acks captured on `r1:eth3` before and after Task 1, `r3`'s `debug ospf event` log, `show ip ospf` on `r1`
- [RFC 8405](https://www.rfc-editor.org/rfc/rfc8405.html) (June 2018, Introduction): SPF back-off delay algorithm; different implementations with different algorithms, and one standard delay for multi-vendor networks (§1); its Abstract gives the reasons (less load and churn, fewer transient loops)
- [RFC 5715](https://www.rfc-editor.org/rfc/rfc5715.html): framework for loop-free convergence (micro-loops)
- [FRR `ospfd/ospf_spf.c` and `lib/libospf.h`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_spf.c): `ospf_spf_calculate_schedule()` hold growth and default timers
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2178.html), RFC 2178, July 1997: why the receiver's limit was cut from 5 seconds to 1 (Appendix G.5) (Going deeper: the exact rules behind the three timers)
