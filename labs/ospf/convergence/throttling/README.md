<!-- only: srl -->
# Exponential SPF and LSA throttling
<!-- /only -->
<!-- only: frr -->
# SPF backoff and LSA throttling
<!-- /only -->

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

<!-- only: srl -->
- `ospf-convergence-bfd`: how Bidirectional Forwarding Detection (BFD) finds a silent failure quickly, and the five stages between a failure and traffic flowing again. This lab tunes two of those stages.
<!-- /only -->
<!-- only: frr -->
- `ospf-convergence-bfd-frr`: how Bidirectional Forwarding Detection (BFD) finds a silent failure quickly, and the five stages between a failure and traffic flowing again. This lab tunes two of those stages.
<!-- /only -->

## Scenario

<!-- only: srl -->
In the last lab you bound BFD to Open Shortest Path First (OSPF) on the north path, so link cuts are detected quickly. Yet fast detection is wasted if routers still sit on legacy 1–5 second delays before they send a **Link-State Advertisement (LSA)** or run **Shortest Path First (SPF)**. In this lab you tune three-stage exponential SPF and LSA throttling on all four routers: two Nokia SR Linux and two FRRouting (FRR).
<!-- /only -->
<!-- only: frr -->
In the last lab you bound BFD to Open Shortest Path First (OSPF) on the north path, so link cuts are detected quickly. Detection is only the first step. Each router must then send a new **Link-State Advertisement (LSA)** and run **Shortest Path First (SPF)**. OSPF's original timers held a changed LSA for seconds. FRRouting (FRR) 10.4 starts at the other extreme: its first SPF runs with no wait at all.
<!-- /only -->

<!-- only: srl -->
| Node | Platform | Default `spf-initial` / `lsa-initial` | Target Timers (`initial/second/max` + `lsa-arrival`) |
|------|----------|---------------------------------------|------------------------------------------------------|
| `r1`, `r3` | SR Linux | `1000 ms` / `5000 ms` | SPF `50/200/5000`, LSA `50/200/5000`, arrival `100 ms` |
| `r2`, `r4` | FRR | `0 ms` / `5000 ms` | SPF `50/200/5000`, LSA `50`, arrival `100 ms` |
<!-- /only -->
<!-- only: frr -->
In this lab you set SPF throttling and LSA pacing on all four FRR routers. Then you measure what the waits cost on a single cut, and what they buy when changes keep coming.

| Node | Platform | Default SPF delay / LSA minimum interval | Target Timers |
|------|----------|------------------------------------------|---------------|
| `r1`–`r4` | FRR | `0 ms` (hold `50`, max `5000`) / `5000 ms` | SPF `50/200/5000`, LSA `50`, arrival `100 ms` |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
In `ospf-convergence-bfd` you shrank failure detection from `40 s` to sub-second or `3 s`. This lab tunes stages 2 and 4 of convergence: **LSA origination**, **LSA arrival** and **SPF scheduling**. The tool is **exponential throttling**. For the full five-stage convergence budget, read `ospf-reading-convergence-and-operations`.
<!-- /only -->
<!-- only: frr -->
In `ospf-convergence-bfd-frr` you shrank failure detection from `40 s` to under a second. This lab tunes stages 2 and 4 of convergence: **LSA origination**, **LSA arrival** and **SPF scheduling**. The tool is **throttle timers**. For the full five-stage convergence budget, read `ospf-reading-convergence-and-operations`.
<!-- /only -->

<!-- only: srl -->
### Why legacy RFC 2328 timers bottleneck failover
<!-- /only -->
<!-- only: frr -->
### What RFC 2328's timers did, and what FRR does today
<!-- /only -->

Fast detection is only step one of convergence. The whole outage is **detection + LSA origination + flooding + SPF calculation + Forwarding Information Base (FIB) update**.

<!-- only: srl -->
The legacy defaults come from Request for Comments (RFC) 2328 Appendix B: `MinLSInterval = 5000 ms` and `MinLSArrival = 1000 ms`. Today they cause two problems:
<!-- /only -->
<!-- only: frr -->
The legacy defaults come from Request for Comments (RFC) 2328 Appendix B: `MinLSInterval = 5000 ms` and `MinLSArrival = 1000 ms`. Applied as written, they cause two problems:
<!-- /only -->

<!-- only: srl -->
- A router holds back a second change to the same LSA for seconds.
- A receiver discards a rapid update from its neighbor.
<!-- /only -->
<!-- only: frr -->
- A router holds a changed LSA for up to 5 seconds.
- A receiver discards a second update that arrives within 1 second.

FRR 10.4 doesn't work that way by default. Its first SPF waits `0 ms` (the table above). In this lab `r1` sent its changed Router-LSA as soon as the link went down (the step-through below).
<!-- /only -->

Setting every timer to `0 ms` is equally risky. RFC 8405 says an SPF back-off reduces the computational load and churn on routers when several close-together events each trigger an SPF run. A faulty optic flapping many times a second would otherwise cause an LSA and an SPF run per flap.

<!-- only: srl -->
Modern OSPF solves both problems at once with **three-stage exponential throttling** (`initial-wait`, `second-wait`, `max-wait`). It is quick the first time and patient when things keep changing:
<!-- /only -->
<!-- only: frr -->
Modern OSPF solves both problems at once with **three-stage throttling**: a short wait for the first event, a longer one while events keep coming, and a cap. Some implementations grow the wait exponentially (`initial-wait`, `second-wait`, `max-wait`). FRR's `timers throttle spf <delay> <initial-hold> <max-hold>` grows it in equal steps instead (`ospf_spf_calculate_schedule()` in `ospfd/ospf_spf.c`):
<!-- /only -->

<!-- only: srl -->
1. **First event:** waits **`initial-wait` (`50 ms` after Task 1)**. That adds little to the reaction to a clean link cut, and is still long enough to batch news that arrives together.
2. **Second rapid event:** waits **`second-wait` (`200 ms`)**.
3. **Continued flapping:** the wait grows, up to **`max-wait` (`5000 ms`)**. This shields the Central Processing Unit (CPU) until the link stabilizes.
4. **Quiet again:** after a quiet spell, the next change is fast again.
<!-- /only -->
<!-- only: frr -->
1. **First event:** SPF runs after **`delay` (`50 ms`)**. That adds only 50 ms to the reaction to a clean link cut. It is still long enough to batch news that arrives together into one SPF run.
2. **Second rapid event:** waits **`initial-hold` (`200 ms`)**.
3. **Continued flapping:** each further trigger inside the hold adds one more `initial-hold` step to the hold (`400 → 600 → 800 …` ms), up to **`max-hold` (`5000 ms`)**. This shields the Central Processing Unit (CPU) until the link stabilizes.
4. **Quiet again:** once the topology stays quiet past the hold window, the timer resets to `delay` (`50 ms`). The next clean outage is fast again.
<!-- /only -->

<!-- only: srl -->
SR Linux has these three timers twice: `spf-wait` for SPF runs and `lsa-generate` for its own LSAs. The LSAs can be timed on the wire. In a run after Task 1, `r2`'s `eth1` changed state about every 0.13 s for 16 s. The gaps between `r1`'s Router-LSAs, captured on its link to `r3`, were:
<!-- /only -->
<!-- only: frr -->
For LSAs, FRR has two fixed numbers instead of a backoff:
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart LR
  A["266 ms"] --> B["261 ms"] --> C["462 ms"] --> D["829 ms"] --> E["1600 ms"] --> F["3237 ms"] --> G["5108 ms<br/>max-lsa-wait 5000"]
```
<!-- /only -->
<!-- only: frr -->
- `timers lsa min-arrival <ms>` is the receive-side limit (`MinLSArrival`). It works exactly as RFC 2328 describes.
- `timers throttle lsa all <ms>` sets FRR's `MinLSInterval`, the minimum time between two originations of the same LSA. But in FRR 10.4 only opaque LSAs check it. The function that applies it, `ospf_lsa_refresh_delay()`, is called only from `ospfd/ospf_opaque.c`; the Router-LSA path never calls it.
<!-- /only -->

<!-- only: srl -->
In short: after the second wait, each gap about doubled until it hit the 5 s cap. A slower storm, one change every 0.33 s, behaved differently: the gaps were 246 ms, then 635–662 ms, and never grew further (the card under What happened).
<!-- /only -->
<!-- only: frr -->
We measured this in the lab (below). With the default `5000 ms` showing, `r1` re-originated its Router-LSA 264 ms after the previous one.
<!-- /only -->

<!-- only: srl -->
SPF runs aren't on the wire, but SR Linux records each full SPF run's time in its state (`info from state network-instance default protocols ospf instance main spf`, `last-full-spf run-time`, to 0.1 s). Polled through a storm like the first, `r1`'s runs came 0.2, 0.4, 0.8, 1.6 and 3.2 s apart, then 5.0 s apart: the SPF wait doubles too.
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  A["50 ms<br/>delay"] --> B["200 ms<br/>initial-hold"] --> C["400 ms"] --> D["600 ms"] --> E["800 ms"] --> F["… +200 ms each"] --> G["5000 ms<br/>max-hold"]
```
<!-- /only -->

<!-- only: srl -->
Step through a link failure on SR Linux `r1` with its default waits, before Task 1:
<!-- /only -->
<!-- only: frr -->
In short: each hold grows by 200 ms until it reaches the cap, and a quiet period resets the next wait to 50 ms. A trigger waits only for what is left of the current hold, so the waits you measure can be shorter than these numbers.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
Step through a second change on `r1` under the legacy `5000 ms` minimum LSA interval:
<!-- /only -->

<!-- only: srl -->
### Why `lsa-arrival` must stay below your neighbor's `lsa-second-wait`
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
The **`lsa-arrival`** timer (`MinLSArrival`) is a rate limit on the *receiving* side. Say a neighbor sends two updates for the same LSA faster than your `lsa-arrival` window. Your router discards the second one without acknowledging it.
<!-- /only -->
<!-- only: frr -->
### Why the arrival limit must stay below your neighbor's origination interval
<!-- /only -->

<!-- only: srl -->
An example: `r2` sends a second, legitimate Router-LSA `200 ms` after the first. `r1` still uses the legacy `1000 ms` `lsa-arrival`, so `r1` drops it. Now `r2` must wait a whole **`5000 ms` (its `RxmtInterval`)** before it retransmits. Keep **`lsa-arrival` (`100 ms`)** equal to or lower than your neighbors' `lsa-second-wait` (`200 ms`), and that 5-second stall can't happen.
<!-- /only -->
<!-- only: frr -->
The **`min-arrival`** timer (`MinLSArrival`) is a rate limit on the *receiving* side. Say a neighbor sends two updates for the same LSA faster than your arrival window. Your router discards the second one.

An example: `r2` sends a second, legitimate Router-LSA `200 ms` after the first. `r1` still uses the legacy `1000 ms` arrival limit, so `r1` drops it. `r1` keeps the stale copy until `r2` retransmits after its **`RxmtInterval` (`5 s`)**. Keep **`min-arrival` (`100 ms`)** at or below the fastest rate your neighbors originate the same LSA, and that 5-second stall can't happen.

FRR itself doesn't hold a changed Router-LSA back at all, as measured below. So on FRR, `min-arrival` is the only LSA pacing in play.
<!-- /only -->

Step through `r2` sending two real changes `200 ms` apart while `r1` still uses the `1000 ms` arrival limit:

<!-- only: srl -->
```show
title: A too-strict lsa-arrival drops a real update
text: "A real run after Task 1, with r1's lsa-arrival put back to 1000 ms. r2's cost on its link to r4 is changed twice, 0.2 s apart, so r2 floods two new copies of its Router-LSA. Captured on the r1–r2 link; times count from the first copy."
simplifies: "Only the r1–r2 link; r2's copies also reach r1 through r3, and r1 drops that second copy the same way."
scene:
  type: ladder
  from: "ospf-convergence-throttling after Task 1, r1 lsa-arrival 1000, capture on r2 eth1 (run Dec 21)"
  parties: [{r2: "r2 (FRR, sends)"}, {r1: "r1 (arrival 1000 ms)"}]
start: {mark: {r1: {text: "holds 0x8000001b", tone: muted}}}
simulate:
  - caption: "Cost 11: r2 floods its Router-LSA with sequence 0x8000001c. r1's copy is old, so r1 installs it."
    send:
      - {from: r2, to: r1, label: "LS Update: 0x8000001c (cost 11)", time: "0 s", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, LS seq: "0x8000001c", Link to r4: cost 11}, tag: [LS seq]}
    mark: {r1: {text: "holds 0x8000001c", tone: ok}}
  - caption: "Cost 12, 194 ms later: sequence 0x8000001d. r1 installed 0x8000001c less than 1000 ms ago, so it throws the newer copy away, without an acknowledgment (RFC 2328 §13 step 5a)."
    send:
      - {from: r2, to: r1, label: "LS Update: 0x8000001d (cost 12)", time: "+0.194 s", drop: "too soon", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, LS seq: "0x8000001d", Link to r4: cost 12}, new: [LS seq, Link to r4], tag: [LS seq]}
    mark: {r1: {text: "stale: 0x8000001c", tone: bad}}
  - caption: "About a second later r1 acknowledges, but only the first copy. r3, with lsa-arrival 100 ms, took both copies from r4 and acknowledged both."
    send:
      - {from: r1, to: r2, label: "Ack …1c", time: "+0.979 s", pdu: {proto: OSPF LS Acknowledge, Acks: "Router-LSA 10.255.0.2 0x8000001c"}, tag: [Acks]}
  - caption: "r2 has no acknowledgment for 0x8000001d, so it resends it after its 5 s retransmit interval: exactly 5.000 s after the first try. Now r1 takes it, and floods it on to r3."
    send:
      - {from: r2, to: r1, label: "LS Update again: 0x8000001d", time: "+5.194 s", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, LS seq: "0x8000001d", Kind: retransmission}, new: [Kind], tag: [Kind]}
      - {from: r1, to: r2, label: "LS Ack: 0x8000001d", time: "+6.141 s", pdu: {proto: OSPF LS Acknowledge, Acks: "Router-LSA 10.255.0.2 0x8000001d"}, tag: [Acks]}
    mark: {r1: {text: "0x8000001d, 5 s late", tone: warn}}
  - caption: "For 5 seconds r1 routed on a cost that no longer existed. With Task 1's lsa-arrival of 100 ms, below the 194 ms gap, r1 would have taken the second copy at once."
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<details class="deeper"><summary>Going deeper: the exact rules behind the three timers (RFC 2328 §12.4, §13, Appendix B)</summary>

**MinLSInterval (origination).** RFC 2328 §12.4: a router may not originate a new instance of the same LSA more often than once every MinLSInterval (5 s in the RFC's constants). The RFC says this may require delaying the next instance by up to MinLSInterval. The throttles in this lab replace that fixed wait with a short first wait and a growing one under storm.

**MinLSArrival (acceptance).** RFC 2328 §13 step 5(a): if the database copy of an LSA was installed less than MinLSArrival ago (1 s in the RFC), a newer instance received by flooding is discarded **without an acknowledgment**. That missing acknowledgment is what makes the sender retransmit after its RxmtInterval (5 s by default), the stall you just stepped through. The check stops one LSA that changes too fast from flooding the area with every intermediate version.

<!-- only: frr -->
**FRR and MinLSInterval.** FRR keeps the setting (`timers throttle lsa all`, shown as `LSA minimum interval`), but in 10.4 only opaque LSAs are delayed by it (`ospf_lsa_refresh_delay()`, called from `ospf_opaque.c`). Router-LSA changes are refreshed at once (`ospf_router_lsa_update_area()` → `ospf_lsa_refresh()`), so on FRR the receivers' `MinLSArrival` and the SPF backoff do the pacing.

<!-- /only -->
**SPF scheduling.** RFC 2328 says only that a changed LSA "may cause the routing table calculation to be scheduled". How long to wait is left to the implementation.

FRR 10.4's `timers throttle spf <delay> <initial-hold> <max-hold>` (defaults `0`, `50`, `5000` ms in `lib/libospf.h`) runs the first SPF after `delay`. An event that arrives within the hold time of the last SPF waits out the rest of that hold, and each such event lengthens the hold by one more `initial-hold` step (50, 100, 150 ms …) up to `max-hold`. An event after a quiet hold resets it (`ospf_spf_calculate_schedule()` in FRR's `ospfd/ospf_spf.c`).

<!-- only: srl -->
That growth is linear, not doubling. SR Linux's SPF waits can't be seen on the wire, but its state's SPF run times show them doubling (above). RFC 8405 defines a standard SPF back-off so that routers from different vendors in one area wait the same way.
<!-- /only -->
<!-- only: frr -->
That growth is linear, not doubling. RFC 8405 defines a standard SPF back-off so that routers from different vendors in one area wait the same way.
<!-- /only -->

**Why the whole area should agree.** If one router recomputes after 50 ms and its neighbor after 1 s, packets can loop between them in that window (a micro-loop, RFC 5715). Matching values on every router keep the routers' views changing together.

**The two timers were once the same number.** Before 1997, a receiver accepted a new copy of an LSA only every 5 seconds, the same interval its owner had to keep between updates. RFC 2178 says this led to unwanted retransmissions even when the sender obeyed its limit, and blames the coarseness of some routers' clocks or two routers' clocks running at different speeds. It cut the receiver's limit to 1 second to ease that ([RFC 2178 Appendix G.5](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.5)).

</details>

**Why the receiver's limit is the shorter one.** When both limits were 5 seconds, a receiver sometimes refused a copy that its sender was allowed to send, and the sender had to retransmit ([RFC 2178 Appendix G.5](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.5)).

<!-- only: srl -->
### Reading SR Linux `timers` vs FRR `show ip ospf`
<!-- /only -->
<!-- only: frr -->
### Reading `show ip ospf` timers on FRR
<!-- /only -->

<!-- only: srl -->
The two platforms show the same timers under different names, all in milliseconds:
<!-- /only -->
<!-- only: frr -->
`show ip ospf` reports the timers on these lines:
<!-- /only -->

<!-- only: srl -->
| What | SR Linux (`info from state ... timers`) | FRR (`show ip ospf`) |
|---|---|---|
| SPF waits | `spf-wait`: `spf-initial-wait`, `spf-second-wait`, `spf-max-wait` | `Initial SPF scheduling delay`, `Minimum hold time`, `Maximum hold time` |
| LSA origination | `lsa-generate`: `lsa-initial-wait`, `lsa-second-wait`, `max-lsa-wait` | `Minimum LSA interval` |
| LSA arrival | `lsa-arrival` | `Minimum LSA arrival` |

FRR's `show ip ospf` also shows the total `SPF algorithm executed` counter.
<!-- /only -->
<!-- only: frr -->
| Line | What it is |
|---|---|
| `Initial SPF scheduling delay` | the `delay` |
| `Minimum hold time between consecutive SPFs` | the `initial-hold` |
| `Maximum hold time between consecutive SPFs` | the `max-hold` |
| `Hold time multiplier is currently N` | the backoff's current step: the hold grows by one `initial-hold` per step; `1` or `2` when quiet |
| `LSA minimum interval`, `LSA minimum arrival` | the two LSA timers |
| `SPF algorithm last executed ... ago`, `Last SPF duration` | when SPF last ran and how long it took (microseconds on a lab this size) |
<!-- /only -->

## Tune the SPF and LSA waits

<!-- only: srl -->
Inspect SR Linux `r1`'s default OSPF timers right now:
<!-- /only -->
<!-- only: frr -->
Inspect `r1`'s default OSPF timers right now:
<!-- /only -->

<!-- only: srl -->
```on:r1
info from state network-instance default protocols ospf instance main timers
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf
```
<!-- /only -->

<!-- only: srl -->
```text
lsa-generate { max-lsa-wait 5000  lsa-initial-wait 5000  lsa-second-wait 5000 }
spf-wait     { spf-max-wait 10000 spf-initial-wait 1000  spf-second-wait 1000 }
lsa-arrival 1000
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

Read it this way:

<!-- only: srl -->
- SR Linux waits **1,000 ms** before running SPF.
- It sends the first changed LSA at once: about 110–135 ms after a cable pull in our captures.
- It holds the *next* change to the same LSA until **5,000 ms** after the first (`lsa-initial-wait`, the role of RFC 2328's `MinLSInterval`). In a flap test with these defaults, `r1`'s second Router-LSA followed its first by 5.8 s.
<!-- /only -->
<!-- only: frr -->
- FRR starts SPF immediately (`0 ms` delay), but then holds off further runs.
- It shows an `LSA minimum interval` of **5,000 ms**, the `MinLSInterval` of RFC 2328 Appendix B. As the Concepts explain, it applies that only to opaque LSAs; Router-LSAs go out as soon as they change.
- It ignores a new copy of an LSA that arrives within **1,000 ms** of the last (`MinLSArrival`).
<!-- /only -->

<!-- only: srl -->
FRR (`show ip ospf`) starts SPF immediately (`0 ms`). It still shows a **5,000 ms** `LSA minimum interval`, but FRR 10.4 applies that only to opaque LSAs. Its Router-LSAs go out as soon as they change (measured in `ospf-convergence-throttling-frr`).
<!-- /only -->
<!-- only: frr -->
Other implementations pick other defaults (Nokia SR Linux waits `1000 ms` before SPF, per its Yet Another Next Generation (YANG) data model). So mixed networks can converge unevenly until you align them.
<!-- /only -->

```mermaid
flowchart LR
  E1["1st change<br/>wait 50 ms"] --> E2["2nd flap<br/>wait 200 ms"] --> E3["3rd flap<br/>wait 400 ms"] --> EM["Storm<br/>cap at 5000 ms"]
```

<!-- only: srl -->
**Predict.** After Task 1, if a link flaps once cleanly, how long will `r1` wait before running SPF? How soon may it send a *second* changed Router-LSA? What if the link flaps 10 times in a row?
<!-- /only -->
<!-- only: frr -->
**Predict.** Task 1 sets a `50 ms` first SPF delay, where FRR's default is `0 ms`. On a single clean cut, will Task 1 make `r1` move traffic sooner or later than the defaults? What does the delay buy if the link flaps 10 times in a row?
<!-- /only -->

<!-- only: srl -->
**Task 1.** Tune SPF and LSA throttle timers on all four routers: `50 / 200 / 5000 ms` SPF wait, `50 ms` initial LSA generation wait, and `100 ms` minimum LSA arrival. SR Linux also gets the full `50 / 200 / 5000 ms` LSA backoff:
<!-- /only -->
<!-- only: frr -->
**Task 1.** Tune SPF and LSA timers on all four routers: `50 / 200 / 5000 ms` SPF throttle, `50 ms` minimum LSA interval, and `100 ms` minimum LSA arrival. The commands are the same on every router:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router ospf
 timers throttle spf 50 200 5000
 timers throttle lsa all 50
 timers lsa min-arrival 100
exit
end
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
router ospf
 timers throttle spf 50 200 5000
 timers throttle lsa all 50
 timers lsa min-arrival 100
exit
end
```
<!-- /only -->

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

<!-- only: srl -->
Verify the tuned timers on `r1` and `r4`:
<!-- /only -->
<!-- only: frr -->
Verify the tuned timers on `r1` (and the same way on the others):
<!-- /only -->

<!-- only: srl -->
```on:r1
info from state network-instance default protocols ospf instance main timers
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf
```
<!-- /only -->

```on:r4
show ip ospf
```

### What happened

<!-- only: srl -->
All four routers now run SPF `50 ms` after a single topology change, instead of SR Linux's `1,000 ms`. SR Linux may advertise a second change `50 ms` after the first, instead of `5,000 ms`. In flap tests, `r1`'s second Router-LSA followed its first by 238–266 ms, just over `lsa-second-wait` (`200 ms`). If a link flaps fast and continuously, the gaps still grow to about `5,000 ms` by themselves.
<!-- /only -->
<!-- only: frr -->
All four routers now accept a fresh copy of an LSA after `100 ms` instead of `1,000 ms`. They still back off SPF to `5,000 ms` if a link flaps continuously. `show ip ospf` on `r1` now reports `Initial SPF scheduling delay 50`, `Minimum hold time ... 200`, `LSA minimum interval 50 msecs` and `LSA minimum arrival 100 msecs`.
<!-- /only -->

<!-- only: srl -->
Notice the platform difference:
<!-- /only -->
<!-- only: frr -->
Notice what FRR does and doesn't throttle:
<!-- /only -->

<!-- only: srl -->
- FRR's `timers throttle lsa all 50` sets one fixed minimum LSA generation interval (`50 ms`). FRR 10.4 checks it only for opaque LSAs.
- SR Linux's `lsa-generate` uses a full three-stage exponential backoff (`50 / 200 / 5000 ms`).
<!-- /only -->
<!-- only: frr -->
- `timers throttle spf` is a real three-stage backoff (`50 / 200 / 5000 ms`, growing in equal steps).
- `timers throttle lsa all 50` sets one fixed minimum interval, which FRR 10.4 checks only for opaque LSAs.
<!-- /only -->

<!-- only: srl -->
Step through `r1`'s waits after Task 1 as the `r1`–`r2` link flaps:
<!-- /only -->
<!-- only: frr -->
Some implementations back off LSA generation in three stages too (Nokia SR Linux's `lsa-generate 50 200 5000`, in the vendor tabs). In FRR, the SPF backoff is what protects the CPU during a flap storm.
<!-- /only -->

<!-- only: srl -->
```show
title: Sixteen link changes, nine LSAs, six SPF runs
text: "A real run after Task 1: r2's end of the r1–r2 link is set down and up 8 times, 0.33 s apart, then left alone. Read on r1 (SR Linux): when it sent each new Router-LSA, and how many SPF runs it made. Times count from the first down."
simplifies: "r1's LSAs as captured on its link to r3, and its SPF counter read twice; the 6 middle LSAs are folded into one column. SPF run times themselves aren't on the wire."
scene:
  type: lanes
  from: "ospf-convergence-throttling after Task 1, 8 flaps of r2 eth1, capture on r1 e1-3 (run Dec 21)"
  lanes: [{link: "link r1–r2"}, {lsa: "r1's new LSA"}, {gap: "gap to its last"}, {spf: "r1's SPF runs"}]
  slots: [{c1: "1st change"}, {c2: "2nd change"}, {c3: "3rd and 4th"}, {rest: "5th to 16th"}, {after: "storm over"}, {single: "one flap, later"}]
simulate:
  - caption: "After a quiet minute, the link goes down. r1 sends a new Router-LSA 117 ms later: that is the time to notice, with no extra wait. Its SPF counter read 5 before the storm."
    pins: {now: c1}
    mark: {link.c1: {text: "down at 0 s", tone: bad}, lsa.c1: {text: "0x8000000a at +0.117 s", tone: ok}, gap.c1: {text: "first", tone: muted}, spf.c1: "5 before"}
  - caption: "The link comes back 0.34 s later. r1's next LSA leaves 246 ms after the first, just over its lsa-second-wait of 200 ms."
    pins: {now: c2}
    mark: {link.c2: {text: "up at +0.34 s", tone: ok}, lsa.c2: "0x8000000b at +0.363 s", gap.c2: {text: "246 ms", tone: warn}}
  - caption: "Down and up again. r1 sends only one LSA for the two changes, 661 ms after the last one."
    pins: {now: c3}
    mark: {link.c3: "down +0.68, up +1.01", lsa.c3: "0x8000000c at +1.025 s", gap.c3: {text: "661 ms", tone: warn}}
  - caption: "The other 12 changes bring six more LSAs, one per down-and-up, 635 to 662 ms apart. In this run the gap stayed near the flap cycle (0.66 s) rather than growing further."
    pins: {now: rest}
    mark: {link.rest: "6 more, to +4.93 s", lsa.rest: "0x8000000d to 0x80000012", gap.rest: "635 to 662 ms"}
  - caption: "Read 1.3 s after the last change, r1's counter says 11: six full SPF runs for 16 link changes and 9 LSAs. The waits gathered several changes into each run."
    pins: {now: after}
    mark: {spf.after: {text: "11: six runs", tone: ok}, link.after: {text: "stays up", tone: ok}}
  - caption: "48 s later, after a quiet spell, one flap: r1's LSA follows the down by 156 ms and the up by 15 ms, 238 ms after its first. Back to fast."
    pins: {now: single}
    mark: {link.single: "down, up 0.38 s later", lsa.single: {text: "+0.156 s, +0.394 s", tone: ok}, gap.single: {text: "238 ms", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
Step through `r1`'s SPF waits after Task 1 as the `r1`–`r2` link flaps:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
#### Measured: what the timers really did in this lab
<!-- /only -->

<!-- only: srl -->
```quiz
question: "What does SR Linux's `lsa-generate 50 200 5000` do that FRR's `timers throttle lsa all 50` doesn't?"
choices:
  - text: "It backs off LSA origination exponentially during a flap storm"
    correct: true
    why: "In a fast flap storm SR Linux's gaps between LSAs grew from about 260 ms to the 5000 ms cap; FRR keeps one fixed 50 ms minimum and relies on its SPF backoff."
  - text: "It speeds up the first LSA after a quiet period"
    why: "Neither delays the first changed Router-LSA: SR Linux sent it about 110–135 ms after the pull with or without Task 1, and FRR checks its minimum only for opaque LSAs."
  - text: "It changes how long received LSAs are kept"
    why: "Neither command affects LSA lifetime; that's MaxAge, 3600 s."
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

## Explore: the waits, measured

### Change one thing, run, compare

The timers you set in Task 1 are easy to read and hard to feel. Open the **Viewer** and its **Experiments**
tab. The strip on top has two levers.

| Lever | What it sets | The commands it types |
|---|---|---|
| **Failure** | What breaks a second into the run: the `r1–r2` cable is pulled (both interfaces go down at once), or `r1–r2` goes silent (both stay up, and BFD from the last lab notices) | nothing: the run puts it in and repairs it |
<!-- only: srl -->
| **SPF and LSA waits** | Task 1's `50 / 200 / 5000 ms` on all four routers, or each platform's defaults | SR Linux: `... timers spf-wait spf-initial-wait 50` and the rest of Task 1, or `delete ... timers`; FRR: `timers throttle spf 50 200 5000`, `timers throttle lsa all 50`, `timers lsa min-arrival 100`, or their `no` forms |
<!-- /only -->
<!-- only: frr -->
| **SPF and LSA waits** | Task 1's `50 / 200 / 5000 ms` on all four routers, or FRR's defaults (SPF at once, hold `50`, max `5000`; LSA interval `5000`, arrival `1000`) | under `router ospf`: `timers throttle spf 50 200 5000`, `timers throttle lsa all 50`, `timers lsa min-arrival 100`, or their `no` forms |
<!-- /only -->

**▶ Run** sets the levers, waits until the `r1–r2` adjacency is up, then `h1` pings `h2` about 100 times
a second while the failure goes in. The run follows OSPF until traffic is back, then repairs the link.
**Reset** puts back Task 1's design. The results look the same as in the last lab:

- four tiles: **Downtime**, **Detected in**, **Flooded to all** and **Probes lost**;
- a verdict with **Why**;
- the event strip with its list, each event with where it was measured.

**Pin this run** to compare the next one with it.

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

**Predict:** the card showed one cable pull with each set of waits. When the failure is silent and BFD has
<!-- only: srl -->
to notice it, how much of the outage will Task 1's waits still save?
<!-- /only -->
<!-- only: frr -->
to notice it, how much will Task 1's 50 ms matter? Will each router still need only one SPF run?
<!-- /only -->

1. **Reset**, then **▶ Run**: Task 1's waits on a cable pull. **Pin this run**.
2. **SPF and LSA waits** Defaults (before Task 1), **▶ Run**.
3. **Failure** r1–r2 goes silent (BFD notices), **SPF and LSA waits** 50 / 200 / 5000 ms (Task 1), **▶ Run**.
4. **SPF and LSA waits** Defaults (before Task 1), **▶ Run**.

**Reset** when you're done, so the checks see the finished design.

### What happened

<!-- only: srl -->
This is one set of runs on the PYITE virtual machine. Yours will land tens of milliseconds either side (a repeat of
run 1 here measured 97 ms and 7 probes lost), but the gap between runs 1 and 2 stays.
<!-- /only -->
<!-- only: frr -->
Each row below is several runs on the PYITE virtual machine (the last column says how many), given as
the lowest and highest value measured. Yours will land somewhere near them, not on them.
<!-- /only -->

<!-- only: srl -->
| Run | Levers | Detected in | Flooded to all | Downtime | Probes lost |
|---|---|---|---|---|---|
| 1 | Cable pulled, 50 / 200 / 5000 ms | 3.9 ms (interface down) | 1.7 ms | 71 ms | 5 |
| 2 | Cable pulled, defaults | 4.3 ms (interface down) | 1.6 ms | 1.02 s | 90 |
| 3 | Silent, 50 / 200 / 5000 ms | 2.64 s (BFD) | 1.6 ms | 2.72 s | 241 |
| 4 | Silent, defaults | 2.28 s (BFD) | 1.7 ms | 3.32 s | 295 |
<!-- /only -->
<!-- only: frr -->
| Run | Levers | Detected in | Flooded to all | Downtime | Probes lost | Runs |
|---|---|---|---|---|---|---|
| 1 | Cable pulled, 50 / 200 / 5000 ms | 4.1–8.4 ms (interface down) | 0.2–0.4 ms | 67–82 ms | 5–6 | 4 |
| 2 | Cable pulled, defaults | 4.6–9.3 ms (interface down) | 0.3–1.1 ms | 23–33 ms | 1–2 | 4 |
| 3 | Silent, 50 / 200 / 5000 ms | 0.64–0.87 s (BFD) | 0.3–0.5 ms | 0.72–0.95 s | 54–72 | 3 |
| 4 | Silent, defaults | 0.66–0.88 s (BFD) | 0.3–1.8 ms | 0.69–0.90 s | 51–68 | 3 |
<!-- /only -->

<!-- only: srl -->
Runs 1 and 2 had the same detection and the same flood, a few milliseconds each. The whole difference,
71 ms against 1.02 s, was waiting. In run 2 the event strip shows `r2` and `r4` changing their routes at
15 ms. Traffic came back only at 1.02 s, when `r1` had
run its SPF (SR Linux waits 1 s before an SPF by default). With Task 1's waits, `r1` sent its new Router-LSA at 107 ms, and its route had already
moved: traffic was back at 74 ms.
<!-- /only -->
<!-- only: frr -->
Runs 1 and 2 had the same detection (a few milliseconds) and the same flood (about a millisecond or less). The
difference was the wait, and here it goes the other way from what the timers' names suggest. Task 1 made
this single failure about 50 ms *slower*. FRR's default first SPF delay is `0 ms`, so with the defaults
the routes moved 15 to 27 ms after the pull. With Task 1's `50 ms` delay they moved at 65 to 76 ms.
<!-- /only -->

<!-- only: srl -->
There is a price in run 1's strip too: FRR now waits 50 ms before an SPF where its default was 0, so
`r2`'s and `r4`'s routes changed at 64 ms instead of 15. A small wait gathers the news of one failure
into one SPF.
<!-- /only -->
<!-- only: frr -->
What the 50 ms bought is in the strip's SPF lane. With the defaults every router ran SPF twice, in every
run: once for `r1`'s new Router-LSA and once for `r2`'s, about a millisecond apart. With Task 1's waits
each router ran SPF once for both. On four routers that saves little. During a storm of changes, when the
hold grows toward `5000 ms`, gathering news into fewer SPF runs is what keeps the routers' processors
free. Both settings already back off, since FRR's default hold also grows to `5000 ms`.
<!-- /only -->

<!-- only: srl -->
Runs 3 and 4 are silent failures. There BFD's 2 to 3 seconds dwarf the waits. (Where in that range it lands
depends on where in its 1 s cycle the failure falls.) Task 1 still cut the time from detection to traffic
back from 1.04 s to 67 ms, but detection is the bigger stage there. Each stage matters only once the
stages before it are fast.
<!-- /only -->
<!-- only: frr -->
Runs 3 and 4 are silent failures. There BFD's 0.64 to 0.88 s of detection dwarf the waits. (Where in that range it lands
depends on where in its 300 ms cycle the failure falls.) From detection to traffic back
took 73 to 81 ms with Task 1's waits and 19 to 23 ms with the defaults. It is the same 50 ms, now a small part
of the whole.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
In one of the three silent runs with Task 1's waits, `r1` and `r2` noticed 88 ms apart. That is more
than the 50 ms wait, so each router still ran SPF twice. Each stage matters only once the stages before it are fast.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

## Summary

- After a failure is detected, two waits decide how long failover takes: the wait before a new LSA and the wait before
  the SPF run.
- A long fixed wait slows every failover. No wait at all makes a flapping link trigger an LSA and an SPF run on every
  bounce.
- Three-stage throttling avoids both. The first event waits briefly, the next ones wait longer up to a cap, and a quiet
  spell makes the next reaction fast again.
<!-- only: srl -->
- SR Linux backs off both SPF and its own LSAs, and its waits double. FRR's SPF hold grows in equal steps, and FRR 10.4
  applies its LSA interval only to opaque LSAs.
<!-- /only -->
<!-- only: frr -->
- FRR's SPF hold grows in equal steps up to the cap. FRR 10.4 applies its LSA interval only to opaque LSAs, so a changed
  Router-LSA goes out at once.
<!-- /only -->
- A receiver discards a new copy of an LSA that arrives too soon, and the sender resends it only after 5 seconds. Keep
  the arrival limit at or below the pace at which neighbors send.
- Matching values on every router keep their views changing together. Otherwise packets can loop for a moment.
<!-- only: srl -->
- You set 50 / 200 / 5000 ms on all four routers. After a cable pull, the outage fell from 1.02 s to 71 ms, because r1
  no longer waited a second before its SPF run.
<!-- /only -->
<!-- only: frr -->
- You set 50 / 200 / 5000 ms on all four routers. A single cable pull took about 50 ms longer than with FRR's defaults,
  but each router ran SPF once instead of twice.
<!-- /only -->
- On a silent failure, detection by BFD is still the longest stage.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
<!-- only: srl -->
| MinLSInterval | The minimum time between two originations of the same LSA; 5 seconds in RFC 2328 | Why legacy RFC 2328 timers bottleneck failover |
| MinLSArrival | The minimum time between accepted copies of the same LSA; 1 second in RFC 2328 | Why legacy RFC 2328 timers bottleneck failover |
| Three-stage throttling | A short first wait, a longer one while events keep coming, and a cap | Why legacy RFC 2328 timers bottleneck failover |
| Initial wait | The wait after the first event; 50 ms in this lab | Why legacy RFC 2328 timers bottleneck failover |
| Second wait | The wait after a second rapid event; 200 ms in this lab | Why legacy RFC 2328 timers bottleneck failover |
| Max wait | The cap that a growing wait can't pass; 5000 ms in this lab | Why legacy RFC 2328 timers bottleneck failover |
| RxmtInterval | How long a sender waits for an acknowledgment before it resends; 5 seconds | Why lsa-arrival must stay below your neighbor's lsa-second-wait |
| Micro-loop | Packets looping between two routers that recompute at different times | Why lsa-arrival must stay below your neighbor's lsa-second-wait |
<!-- /only -->
<!-- only: frr -->
| MinLSInterval | The minimum time between two originations of the same LSA; 5 seconds in RFC 2328 | What RFC 2328's timers did, and what FRR does today |
| MinLSArrival | The minimum time between accepted copies of the same LSA; 1 second in RFC 2328 | What RFC 2328's timers did, and what FRR does today |
| Three-stage throttling | A short first wait, a longer one while events keep coming, and a cap | What RFC 2328's timers did, and what FRR does today |
| Delay | The wait after the first event; 50 ms in this lab | What RFC 2328's timers did, and what FRR does today |
| Initial hold | The wait after a second rapid event; 200 ms in this lab | What RFC 2328's timers did, and what FRR does today |
| Max hold | The cap that a growing wait can't pass; 5000 ms in this lab | What RFC 2328's timers did, and what FRR does today |
| RxmtInterval | How long a sender waits for an acknowledgment before it resends; 5 seconds | Why the arrival limit must stay below your neighbor's origination interval |
| Micro-loop | Packets looping between two routers that recompute at different times | Why the arrival limit must stay below your neighbor's origination interval |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-convergence-throttling
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-convergence-throttling-frr
```
<!-- /only -->

## Security lens

<!-- only: srl -->
- Without exponential backoff, or with `max-wait` set too low, a compromised router or flapping access port can flood rapid LSA updates. Every router in the area then runs SPF nonstop, and the CPU is exhausted.
- Notice it: `show ip ospf` (FRR) reports the total `SPF algorithm executed` count. A rapidly climbing counter signals a flap storm or flooding attack.
- Stop it: keep a reasonable `max-wait` (`5000 ms`), keep `lsa-arrival` below `lsa-second-wait`, and mark host-facing interfaces `passive` so user ports cannot trigger OSPF topology churn.
<!-- /only -->
<!-- only: frr -->
- Without an SPF backoff, or with `max-wait` set too low, a compromised router or flapping access port can flood rapid LSA updates. Every router in the area then runs SPF nonstop, and the CPU is exhausted.
- Notice it: `show ip ospf` reports the total `SPF algorithm executed` count. A rapidly climbing counter signals a flap storm or flooding attack.
- Stop it: keep a reasonable SPF `max-wait` (`5000 ms`), keep `timers lsa min-arrival` short (`100 ms`) so a real failover update is never ignored for long, and mark host-facing interfaces `passive` so user ports cannot trigger OSPF topology churn.
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. Why should `lsa-arrival` (`100 ms`) always be equal to or smaller than your neighbor's `lsa-second-wait` (`200 ms`)? What happens if a neighbor sends a legitimate second update faster than your `lsa-arrival` window?
<!-- /only -->
<!-- only: frr -->
1. Here a neighbor may re-originate an LSA every `50 ms` (`timers throttle lsa all 50`), but each router ignores a new copy that arrives within `100 ms` of the last (`timers lsa min-arrival 100`). What happens to a legitimate second update that arrives inside that window, and how long until RFC 2328's retransmission delivers it anyway?
<!-- /only -->
2. Even with `50 ms` SPF timers, `r1` and `r4` never update their FIBs at the exact same microsecond after `r1–r2` fails. Explain how a transient micro-loop can form between `r1` and `r3` for a few milliseconds, and how Loop-Free Alternates (LFA) or ordered FIB updates prevent it.

## Reference

<!-- only: srl -->
- Live captures from this lab (SR Linux 25.10.1, FRR 10.4.1, Dec 9 2026): `r1`'s LS Updates on `e1-3` after `r2`'s `eth1` went down, 125–134 ms with SR Linux defaults and with Task 1's timers (3 runs each), 111–128 ms with Task 1's in a re-walk (Dec 10, 3 runs); in flap tests `r1`'s second Router-LSA followed its first by 5.8 s (defaults) and 238–266 ms (Task 1, Dec 21 runs); in a storm of about 120 changes 0.13 s apart (Task 1, Dec 21) the gaps were 266, 261, 462, 829, 1600, 3237 and 5108 ms, and with defaults they stayed 5.0–5.8 s; `r1`'s SPF run times in state during the same kind of storm (Dec 22) were 0.2, 0.4, 0.8, 1.6, 3.2, then 5.0 s apart; SR Linux Yet Another Next Generation (YANG) model `srl_nokia-ospf.yang` defaults `lsa-initial-wait 5000`, `spf-initial-wait 1000`, `lsa-arrival 1000`
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `timers spf-wait`, `lsa-generate`, and `lsa-arrival`
<!-- /only -->
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `timers throttle spf`, `timers throttle lsa all`, and `timers lsa min-arrival`
- [RFC 2328 §12.4, §13 and Appendix B](https://www.rfc-editor.org/rfc/rfc2328.html#section-13): MinLSInterval and MinLSArrival, and their original defaults (`5 s` and `1 s`, Appendix B)
<!-- only: frr -->
- [FRR `ospfd/ospf_lsa.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_lsa.c) and [`ospfd/ospf_flood.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_flood.c): `ospf_lsa_refresh_delay()` reads `min_ls_interval` (called from `ospf_opaque.c` only); the Router-LSA refresh path; `ospf_flood()` discards an LSA received within `min_ls_arrival`
- Live output from this lab (Dec 2026): LS Updates and LS Acks captured on `r1:eth3` before and after Task 1, `r3`'s `debug ospf event` log, `show ip ospf` on `r1`
<!-- /only -->
- [RFC 8405](https://www.rfc-editor.org/rfc/rfc8405.html) (June 2018, Introduction): SPF back-off delay algorithm; different implementations with different algorithms, and one standard delay for multi-vendor networks (§1); its Abstract gives the reasons (less load and churn, fewer transient loops)
- [RFC 5715](https://www.rfc-editor.org/rfc/rfc5715.html): framework for loop-free convergence (micro-loops)
- [FRR `ospfd/ospf_spf.c` and `lib/libospf.h`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_spf.c): `ospf_spf_calculate_schedule()` hold growth and default timers
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2178.html), RFC 2178, July 1997: why the receiver's limit was cut from 5 seconds to 1 (Appendix G.5) (Going deeper: the exact rules behind the three timers)
