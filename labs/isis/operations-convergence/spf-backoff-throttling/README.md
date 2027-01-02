# Convergence tuning: RFC 8405 SPF backoff and LSP throttling

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol: after
any change in the map, every router reruns the Shortest Path First (SPF) calculation
(`isis-primer`). The first two labs of this series, `overload-bit` and `lsp-lifetime-poi`, drained
transit traffic with the overload bit and extended the lifetime of Link State Protocol Data Units
(LSPs).

**Where it came from.** Routers usually delayed and backed off their SPF runs when changes came in
bursts, but each implementation used its own algorithm. In a network with routers from several
vendors, they then finished their calculations at different times, which makes short forwarding
loops during convergence more likely. Request for Comments (RFC) 8405, in June 2018, specified one
standard back-off algorithm so that every router waits the same time
([RFC 8405 §1](https://www.rfc-editor.org/rfc/rfc8405.html#section-1)).

**Where this lab fits.** This lab tunes how fast routers react to a topology change, without melting
down when a link flaps. It is the third of five labs in the operations series; `bfd-for-isis` comes
next, making the routers notice a failure sooner.

## Before you start

<!-- only: srl -->
- `isis-reading-operations-security`: the Request for Comments (RFC) 8405 Shortest Path First (SPF) backoff finite state machine (FSM), exponential backoff, and Link State Protocol Data Unit (LSP) generation throttling.
- `isis-operations-convergence-lsp-lifetime-poi`: LSP lifetime, refresh, and RFC 6232 Purge Originator Identification (POI).
<!-- /only -->
<!-- only: frr -->
- `isis-reading-operations-security`: Shortest Path First (SPF) backoff (Request for Comments (RFC) 8405) and Link State Protocol Data Unit (LSP) generation throttling.
- `isis-operations-convergence-lsp-lifetime-poi-frr`: LSP lifetime, refresh, and RFC 6232 Purge Originator Identification (POI).
<!-- /only -->

## Scenario

<!-- only: srl -->
All four routers now run standardized `3600 s` LSP lifetimes with POI, and `h1 ↔ h2` traffic flows cleanly over `r1–r3–r4`. However, Nokia Service Router Linux (SR Linux) still waits a full `1000 ms` before running SPF after a link cut. In this lab you tune RFC 8405 SPF backoff (`50 / 200 / 5000 ms`) and LSP generation throttling on all four routers.
<!-- /only -->
<!-- only: frr -->
All four routers now run standardized `3600 s` LSP lifetimes with POI, and `h1 ↔ h2` traffic flows cleanly over `r1–r3–r4`. However, every router still uses FRRouting (FRR)'s default SPF timer: a fixed minimum interval of `1 s` between SPF runs, whether the network sees one event or a hundred. In this lab you tune RFC 8405 SPF backoff (`50 / 200 / 5000 ms`) and LSP generation throttling on all four routers.
<!-- /only -->

| Node | Platform | SPF backoff (initial / second / max) | LSP generation throttle |
|------|----------|--------------------------------------|-------------------------|
<!-- only: srl -->
| `r1`, `r3` | SR Linux | `50` / `200` / `5000 ms` | `10` / `100` / `5000 ms` |
| `r2`, `r4` | FRRouting (FRR) | `50` / `200` / `5000 ms` (`holddown 10000`, `time-to-learn 500`) | `lsp-gen-interval 1` |
<!-- /only -->
<!-- only: frr -->
| `r1`–`r4` | FRR | `50` / `200` / `5000 ms` (`holddown 10000`, `time-to-learn 500`) | `lsp-gen-interval 1` (seconds) |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
**The dilemma: react fast, but not too often.** After a change, each router waits a moment, then runs SPF (Dijkstra's algorithm) to recompute its paths. When a single fiber is cut, every millisecond of that wait is another millisecond of dropped voice or video packets. SR Linux's default `initial-wait 1000 ms` sits idle for a full second before even starting SPF.
<!-- /only -->
<!-- only: frr -->
**The dilemma: react fast, but not too often.** After a change, each router waits a moment, then runs SPF (Dijkstra's algorithm) to recompute its paths. When a single fiber is cut, every millisecond of that wait is another millisecond of dropped voice or video packets. FRR's default `spf-interval` of `1 s` can hold the next SPF back by up to a full second.
<!-- /only -->

Dropping the wait to `0 ms` backfires too. On a single cut, *both* ends of the link flood updated LSPs a few milliseconds apart. A `0 ms` router runs SPF twice instead of folding both into one clean run. Worse, if a dying optic flaps 20 times in 5 seconds, 20 full Dijkstra runs keep the Central Processing Unit (CPU) busy. Each run can also trigger updates to the Forwarding Information Base (FIB), the table the router forwards packets with, and work in the other protocols that react to route changes ([RFC 8405 §1](https://www.rfc-editor.org/rfc/rfc8405.html#section-1)).

Step through one fiber cut on `r3–r4` and what each SPF delay does with it:

<!-- only: srl -->
```show
title: One cut, two LSPs, how many SPF runs?
text: The r3–r4 link fails. Both ends notice and each floods a new LSP, a few milliseconds apart. Watch r1.
simplifies: Times are examples; only r1's SPF runs are counted.
tables:
  "SPF runs on r1":
    columns: [delay setting, runs, first run after]
    rows:
      - [0 ms, "-", "-"]
      - [SR Linux default 1000 ms, "-", "-"]
      - [50 ms (RFC 8405), "-", "-"]
simulate:
  - caption: r3–r4 fails. r3 floods a new LSP without its link to r4.
    links: {r3:e1-2: down}
    send: [{from: r3, to: r1, label: "LSP r3 (no r4)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, IS Reach: r1 30}, new: [IS Reach]}]
  - caption: A few milliseconds later r4's LSP arrives through r2, also without the link.
    send: [{path: [r4, r2, r1], label: "LSP r4 (no r3)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, IS Reach: r2 10}, new: [IS Reach]}]
  - caption: With 0 ms, r1 ran SPF on the first LSP and has to run it again for the second. With SR Linux's default initial-wait of 1000 ms it ran once, but traffic waited a full second. With 50 ms both LSPs are in before the single run.
    tables: {"SPF runs on r1": {set: [[0 ms, "2", "~0 ms"], [SR Linux default 1000 ms, "1", "1000 ms"], [50 ms (RFC 8405), "1", "50 ms"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: One cut, two LSPs, how many SPF runs?
text: The r3–r4 link fails. Both ends notice and each floods a new LSP, a few milliseconds apart. Watch r1.
simplifies: Times are examples; only r1's SPF runs are counted.
tables:
  "SPF runs on r1":
    columns: [delay setting, runs, first run after]
    rows:
      - [0 ms, "-", "-"]
      - [fixed 1 s (default), "-", "-"]
      - [50 ms (RFC 8405), "-", "-"]
simulate:
  - caption: r3–r4 fails. r3 floods a new LSP without its link to r4.
    links: {r3:eth2: down}
    send: [{from: r3, to: r1, label: "LSP r3 (no r4)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, IS Reach: r1 30}, new: [IS Reach]}]
  - caption: A few milliseconds later r4's LSP arrives through r2, also without the link.
    send: [{path: [r4, r2, r1], label: "LSP r4 (no r3)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, IS Reach: r2 10}, new: [IS Reach]}]
  - caption: With 0 ms, r1 ran SPF on the first LSP and has to run it again for the second. With a fixed 1 s it ran once, but traffic waited up to a second. With 50 ms both LSPs are in before the single run.
    tables: {"SPF runs on r1": {set: [[0 ms, "2", "~0 ms"], [fixed 1 s (default), "1", "up to 1000 ms"], [50 ms (RFC 8405), "1", "50 ms"]]}}
```
<!-- /only -->

**The answer: back off as events pile up.** The plain idea: react fast to the first event, a bit slower to the next few, and slowly to a link that keeps changing. **RFC 8405** (*SPF Back-Off Delay Algorithm*, which FRR implements as `spf-delay-ietf`) does this with a three-state machine:
<!-- only: srl -->
1. **`QUIET` → `SHORT_WAIT` (`50 ms`):** the first topology event schedules SPF after `INITIAL_SPF_DELAY` (`50 ms`). That is fast for a single cut, yet long enough to collect the LSPs from both ends of the link. It also starts `TIME_TO_LEARN` (`500 ms`).
2. **`SHORT_WAIT` (`200 ms`):** more events before `TIME_TO_LEARN` expires wait `SHORT_SPF_DELAY` (`200 ms`). That cleanly absorbs several links cut in one conduit, a Shared Risk Link Group (SRLG).
3. **`LONG_WAIT` (`5000 ms`):** when `TIME_TO_LEARN` expires, 500 ms after the first event, the router moves to `LONG_WAIT` whether or not more events came (RFC 8405 §5.4, transition 3). Any further event now waits `LONG_SPF_DELAY` (`5000 ms`) to protect the CPU. The router returns to `QUIET` only after `HOLDDOWN` (`10000 ms`) of complete calm, counted from the last event.
<!-- /only -->
<!-- only: frr -->
1. **`QUIET` → `SHORT_WAIT` (`50 ms`):** the first topology event schedules SPF after `INITIAL_SPF_DELAY` (`init-delay 50`). That is fast for a single cut, yet long enough to collect the LSPs from both ends of the link. It also starts `TIME_TO_LEARN` (`time-to-learn 500`).
2. **`SHORT_WAIT` (`200 ms`):** more events before `TIME_TO_LEARN` expires wait `SHORT_SPF_DELAY` (`short-delay 200`). That cleanly absorbs several links cut in one conduit, a Shared Risk Link Group (SRLG).
3. **`LONG_WAIT` (`5000 ms`):** when `TIME_TO_LEARN` expires, 500 ms after the first event, the router moves to `LONG_WAIT` whether or not more events came (RFC 8405 §5.4, transition 3). Any further event now waits `LONG_SPF_DELAY` (`long-delay 5000`) to protect the CPU. The router returns to `QUIET` only after `HOLDDOWN` (`holddown 10000`) of complete calm, counted from the last event.
<!-- /only -->

<!-- only: srl -->
Step through the three states on `r4`, which runs FRR's `spf-delay-ietf`, as a dying optic on `r3–r4` starts flapping:
<!-- /only -->
<!-- only: frr -->
Step through the three states on `r1` as a dying optic starts flapping:
<!-- /only -->

<!-- only: srl -->
```show
title: RFC 8405 backoff on a flapping link
text: The r3–r4 link starts flapping after Task 1. The table is r4's SPF state machine.
simplifies: Times squeezed into steps; each flap is drawn as one LSP from r3.
tables:
  "r4 SPF backoff":
    columns: [state, next SPF waits]
    rows:
      - [QUIET, "-"]
simulate:
  - caption: First event. r4 leaves QUIET, schedules SPF 50 ms out (init-delay) and starts the 500 ms time-to-learn timer.
    links: {r4:eth2: down}
    send: [{from: r3, to: r4, label: "LSP r3", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00}}]
    tables: {"r4 SPF backoff": {set: [[SHORT_WAIT, "50 ms, then 200 ms"]], del: [QUIET]}}
  - caption: More events inside time-to-learn wait 200 ms each (short-delay). Several links cut in one conduit are handled in a few quick runs.
    links: {r4:eth2: up}
    tables: {"r4 SPF backoff": {set: [[SHORT_WAIT, "200 ms"]]}}
  - caption: Half a second after the first event, time-to-learn expires and r4 moves to LONG_WAIT, whatever happens next. Every further event, like this flap, now waits 5000 ms for SPF, so the processor and forwarding table get a rest.
    links: {r4:eth2: down}
    ports: {r4:eth2: {text: flapping, tone: bad}}
    tables: {"r4 SPF backoff": {del: [SHORT_WAIT], set: [[LONG_WAIT, "5000 ms"]]}}
  - caption: Only after 10 s with no new events (holddown) does r4 return to QUIET, ready to react in 50 ms again.
    links: {r4:eth2: up}
    ports: {r4:eth2: {text: stable, tone: ok}}
    tables: {"r4 SPF backoff": {del: [LONG_WAIT], set: [[QUIET, "50 ms for the next first event"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: RFC 8405 backoff on a flapping link
text: The r1–r3 link starts flapping after Task 1. The table is r1's SPF state machine.
simplifies: Times squeezed into steps; each flap is drawn as one LSP from r3.
tables:
  "r1 SPF backoff":
    columns: [state, next SPF waits]
    rows:
      - [QUIET, "-"]
simulate:
  - caption: First event. r1 leaves QUIET, schedules SPF 50 ms out (init-delay) and starts the 500 ms time-to-learn timer.
    links: {r1:eth2: down}
    send: [{from: r3, to: r1, label: "LSP r3", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00}}]
    tables: {"r1 SPF backoff": {set: [[SHORT_WAIT, "50 ms, then 200 ms"]], del: [QUIET]}}
  - caption: More events inside time-to-learn wait 200 ms each (short-delay). Several links cut in one conduit are handled in a few quick runs.
    links: {r1:eth2: up}
    tables: {"r1 SPF backoff": {set: [[SHORT_WAIT, "200 ms"]]}}
  - caption: Half a second after the first event, time-to-learn expires and r1 moves to LONG_WAIT, whatever happens next. Every further event, like this flap, now waits 5000 ms for SPF, so the processor and forwarding table get a rest.
    links: {r1:eth2: down}
    ports: {r1:eth2: {text: flapping, tone: bad}}
    tables: {"r1 SPF backoff": {del: [SHORT_WAIT], set: [[LONG_WAIT, "5000 ms"]]}}
  - caption: Only after 10 s with no new events (holddown) does r1 return to QUIET, ready to react in 50 ms again.
    links: {r1:eth2: up}
    ports: {r1:eth2: {text: stable, tone: ok}}
    tables: {"r1 SPF backoff": {del: [LONG_WAIT], set: [[QUIET, "50 ms for the next first event"]]}}
```
<!-- /only -->

<!-- only: srl -->
**SR Linux: three timers instead of a state machine.** SR Linux's `timers spf` has three values. Its data model, written in the Yet Another Next Generation (YANG) modeling language (`srl_nokia-isis.yang`, on every SR Linux node under `/opt/srlinux/models`), defines them:

| Timer | Meaning |
|---|---|
| `initial-wait` | time between detecting a topology change and running SPF |
| `second-wait` | time between the first and second SPF run |
| `max-wait` | longest interval between two consecutive runs |

The model doesn't say how the waits grow from `second-wait` to `max-wait`. Nokia's other router operating system, Service Router Operating System (SR OS), uses the same three timers and documents doubling. Each later run waits twice as long as the previous one, up to the maximum. The wait drops back to the initial value after a full maximum interval with no SPF runs (SR OS Intermediate System to Intermediate System (IS-IS) command reference, `spf-wait`). Either way it is the same idea as RFC 8405: fast first, slow under flapping.
<!-- /only -->
<!-- only: frr -->
Other implementations use classic exponential backoff instead (`50 → 200 → 400 → … → 5000 ms`, see the vendor tabs). The curve is the same idea: fast first, slow under flapping.
<!-- /only -->

**Why RFC 8405 counts time, not SPF runs.** Routers receive the same news at different moments. One router may get three changes within its 50 ms wait and run SPF once. Another gets two in time and the third just after, and has to run it again. So the RFC can't assume that every router does the same number of runs. Measuring time from the first event keeps routers across the network more consistent ([RFC 8405 §4](https://www.rfc-editor.org/rfc/rfc8405.html#section-4)).

<!-- only: srl -->
**LSP generation throttling** (`10 / 100 / 5000 ms` on SR Linux; `lsp-gen-interval 1` on FRR) applies the same damping one step earlier, before a router originates and floods a new LSP. A flapping local port then can't flood the domain before the neighbors' SPF backoff even starts.
<!-- /only -->
<!-- only: frr -->
**LSP generation throttling** applies the same damping one step earlier, before a router originates and floods a new LSP. A flapping local port then can't flood the domain before the neighbors' SPF backoff even starts. FRR's knob is `lsp-gen-interval`, in seconds: the minimum time between two versions of the same LSP. Its default is `30`. That is why, in the earlier labs, a router that had just built its LSP made you wait before routes appeared. This lab sets it to `1`.
<!-- /only -->

<!-- only: srl -->
Step through that curve on `r1`, with the doubling as SR OS documents it:

```show
title: Exponential SPF backoff on r1 (SR Linux)
text: After Task 1, r1 uses initial-wait 50, second-wait 200 and max-wait 5000 ms.
simplifies: One event per step. The doubling between 200 and 5000 ms is SR OS's documented behavior; SR Linux's model defines only the first, second and maximum waits.
tables:
  "r1 SPF waits":
    columns: [event, wait before SPF]
    rows:
      - [first, "-"]
simulate:
  - caption: The first event after a calm period waits initial-wait, 50 ms, the same fast start as RFC 8405.
    links: {r1:e1-2: down}
    tables: {"r1 SPF waits": {set: [[first, "50 ms"]]}}
  - caption: The next run waits second-wait, 200 ms. In SR OS's documented scheme each later run doubles the wait, 400, 800, 1600 ms and so on.
    links: {r1:e1-2: up}
    tables: {"r1 SPF waits": {set: [[second, "200 ms"], [third, "400 ms"], [fourth, "800 ms"]]}}
  - caption: The doubling stops at max-wait, 5000 ms. Once the network stays calm, the wait drops back to the initial wait. Different curve, same idea as RFC 8405, fast first and slow under flapping.
    links: {r1:e1-2: down}
    ports: {r1:e1-2: {text: flapping, tone: bad}}
    tables: {"r1 SPF waits": {set: [[later, "5000 ms (cap)"]]}}
```

**Why matching timers across the domain matters.** RFC 8405 §6 recommends the same SPF backoff parameters on every router in a level. Suppose `r1` reroutes after `50 ms` while `r3` still waits `1000 ms`. For that moment they disagree on the shortest path, and they can form a short-lived forwarding micro-loop.
<!-- /only -->
<!-- only: frr -->
**Why matching timers across the domain matters.** RFC 8405 §6 recommends the same SPF backoff parameters on every router in a level. Suppose `r1` reroutes after `50 ms` while `r3` still waits `1000 ms`. For that moment they disagree on the shortest path, and they can form a short-lived forwarding micro-loop. That is why Task 1 sets the same line on all four routers.
<!-- /only -->

Step through a micro-loop caused by mismatched timers, in a what-if where `r2` runs SPF after `50 ms` but `r1` still waits `1000 ms`:

```show
title: Mismatched SPF timers form a micro-loop
text: A what-if, with the r2–r4 link failing and r1 converging slower than r2.
simplifies: Times are examples; only traffic toward h2 is drawn.
tables:
  "Next hop toward 192.168.2.0/24":
    columns: [router, next hop]
    rows:
      - [r1, r2]
      - [r2, r4]
simulate:
  - caption: The r2–r4 link fails. After 50 ms r2 reruns SPF; its new best path to h2 is back through r1 and r3, at 10 + 30 + 10 + 10 = 60.
    links: {r2:eth2: down}
    tables: {"Next hop toward 192.168.2.0/24": {set: [[r2, "r1 (new)"]]}}
  - caption: r1 is still waiting out its 1 s and keeps its old route via r2. Packets for h2 bounce between r1 and r2 until their Time to Live (TTL) runs out.
    send:
      - {path: [h1, r1, r2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {from: r2, to: r1, label: "dst 192.168.2.10 (loop)", color: "#c92a2a", at: 0.6}
  - caption: When r1 finally runs SPF it switches to r3 and the loop ends. With the same 50 ms on every router, both would switch within a few milliseconds of each other.
    tables: {"Next hop toward 192.168.2.0/24": {set: [[r1, "r3 (new)"]]}}
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
```

<details class="deeper"><summary>Going deeper: the RFC 8405 timers exactly, and where convergence time really goes</summary>

**The machine, transition by transition** (RFC 8405 §5). Two timers run beside the SPF delay:
`TIME_TO_LEARN` (default 500 ms) and `HOLDDOWN` (default 10 s).

| State | Event | SPF scheduled after | Next state |
|---|---|---|---|
| `QUIET` | first change | `INITIAL_SPF_DELAY` (50 ms); start both timers | `SHORT_WAIT` |
| `SHORT_WAIT` | another change | `SHORT_SPF_DELAY` (200 ms); restart `HOLDDOWN` | `SHORT_WAIT` |
| `SHORT_WAIT` | `TIME_TO_LEARN` expires | nothing | `LONG_WAIT` |
| `LONG_WAIT` | another change | `LONG_SPF_DELAY` (5 s); restart `HOLDDOWN` | `LONG_WAIT` |
| either | `HOLDDOWN` expires | nothing | `QUIET` |

The key design point: the move to `LONG_WAIT` is driven by *time*, not by counting flaps. Half a
second after the first event, anything still changing is treated as instability.

**Where the rest of the time goes.** Total convergence after a failure is detection + LSP generation
+ flooding + SPF delay + SPF run + routing table and forwarding table update. How long the SPF run takes depends on the number of routers and links and on the processor. How long the update takes depends on the number of prefixes and on where they go: a Linux kernel table on FRR, hardware forwarding tables on a hardware router. The fold below shows FRR's way of installing some routes before others.

**Full SPF and Partial Route Calculation.** If only prefixes changed (a Type-Length-Value (TLV) 135 entry added or
removed) and no TLV 22 link did, the tree is unchanged, so in principle a router only needs to recompute routes
for the prefixes that moved: a **Partial Route Calculation (PRC)**. A link change always needs full SPF.

<!-- only: srl -->
Whether a router takes that shortcut is up to the implementation, and neither router type in this lab does
for a single new prefix. We added `10.255.9.5/32` to `r4`'s loopback (one new TLV 135 entry in
`r4.00-00`, sequence `0x00000004`), then removed it. Each time, SR Linux `r1` and `r3` counted one more
`spf-runs` while `partial-spf-runs` stayed `0`
(`info from state network-instance default protocols isis instance core`), and FRR `r2` and `r4` counted one more
`run count` under `IPv4 route computation` (`show isis summary`).
<!-- /only -->
<!-- only: frr -->
Whether a router takes that shortcut is up to the implementation, and FRR 10.4 doesn't: `isisd` has no partial
calculation, and every changed LSP schedules a full SPF run (`isis_spf_schedule()` in `isis_lsp.c`). We
measured it in the SR Linux version of this series, whose `r2` and `r4` are the same FRR 10.4.1 routers: adding `10.255.9.5/32` to `r4`'s loopback (one new TLV 135 entry,
`r4.00-00` sequence `0x00000004`) and removing it again each raised the `run count` under
`IPv4 route computation` in `show isis summary` by one on `r2` and `r4`.
<!-- /only -->

<!-- only: srl -->
FRR 10.4's `isisd` has no partial
calculation at all: every changed LSP schedules a full SPF run (`isis_spf_schedule()` in `isis_lsp.c`).
So in this lab a flapping customer prefix costs the same SPF work as a flapping link, and the backoff timers
you tune below are what protect the CPU.
<!-- /only -->
<!-- only: frr -->
So in this lab a flapping customer
prefix costs the same SPF work as a flapping link, and the backoff timers you tune below are what protect the CPU.
<!-- /only -->

**Micro-loops remain.** Even with identical timers, routers finish updating their forwarding tables at different moments, so for a moment two routers can point at each other. RFC 8405 §8 says the standard back-off only makes this rarer and shorter; preventing it takes heavier mechanisms such as ordered forwarding-table updates (RFC 6976) or the tunnel and synchronized-update approaches of RFC 5715.

</details>

## Tuning SPF backoff and LSP generation throttling

<!-- only: srl -->
```mermaid
stateDiagram-v2
  [*] --> QUIET
  QUIET --> SHORT_WAIT: First event (wait 50 ms)
  SHORT_WAIT --> SHORT_WAIT: More events before time-to-learn (wait 200 ms)
  SHORT_WAIT --> LONG_WAIT: time-to-learn expires (wait 5000 ms)
  SHORT_WAIT --> QUIET: Quiet for holddown (10 s)
  LONG_WAIT --> QUIET: Quiet for holddown (10 s)
```
<!-- /only -->
<!-- only: frr -->
```mermaid
stateDiagram-v2
  [*] --> QUIET
  QUIET --> SHORT_WAIT: First event (wait 50 ms)
  SHORT_WAIT --> LONG_WAIT: time-to-learn expires (next waits 5000 ms)
  SHORT_WAIT --> QUIET: Quiet for holddown (10 s)
  LONG_WAIT --> QUIET: Quiet for holddown (10 s)
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: prefix prioritization while routes are installed</summary>

<!-- only: srl -->
A router can also use **prefix prioritization**: when the results of a route calculation are installed, some prefixes, for example `/32` loopback routes, are programmed ahead of others. FRR has a Command-Line Interface (CLI) knob for it, documented with its fast-reroute settings: `spf prefix-priority [critical | high | medium] WORD`. WORD names an access list; by default loopback prefixes get medium priority and the rest low. This lab doesn't configure prefix priorities on either platform, so SPF/LSP backoff and Bidirectional Forwarding Detection (BFD) are the convergence controls here.
<!-- /only -->
<!-- only: frr -->
A router can also use **prefix prioritization**: when the results of a route calculation are installed, some prefixes, for example `/32` loopback routes, are programmed ahead of others. FRR has a Command-Line Interface (CLI) knob for it, documented with its fast-reroute settings: `spf prefix-priority [critical | high | medium] WORD`. WORD names an access list; by default loopback prefixes get medium priority and the rest low. This lab doesn't use it, so SPF/LSP backoff and Bidirectional Forwarding Detection (BFD) are the convergence controls here.
<!-- /only -->

</details>

**Predict.** Concepts said a `50 ms` first wait lets one SPF run absorb the LSPs from both ends of a cut. After Task 1 you will fail `r3–r4`, a link that ends on `r4` itself. How many SPF runs do you expect `r4` to count for that one failure? And when you bring the link back, how soon will `r4` use it again?

**Task 1.** Tune fast SPF backoff and LSP generation throttling across all four routers:

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols isis instance core timers spf initial-wait 50
set / network-instance default protocols isis instance core timers spf second-wait 200
set / network-instance default protocols isis instance core timers spf max-wait 5000
set / network-instance default protocols isis instance core timers lsp-generation initial-wait 10
set / network-instance default protocols isis instance core timers lsp-generation second-wait 100
set / network-instance default protocols isis instance core timers lsp-generation max-wait 5000
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
 lsp-gen-interval 1
exit
end
```
<!-- /only -->

<!-- only: srl -->
```on:r3
enter candidate
set / network-instance default protocols isis instance core timers spf initial-wait 50
set / network-instance default protocols isis instance core timers spf second-wait 200
set / network-instance default protocols isis instance core timers spf max-wait 5000
set / network-instance default protocols isis instance core timers lsp-generation initial-wait 10
set / network-instance default protocols isis instance core timers lsp-generation second-wait 100
set / network-instance default protocols isis instance core timers lsp-generation max-wait 5000
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
 lsp-gen-interval 1
exit
end
```
<!-- /only -->

```on:r2
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
 lsp-gen-interval 1
exit
end
```

```on:r4
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
 lsp-gen-interval 1
exit
end
```

```vendors
ios-xe:
  cmd: |
    router isis core
     spf-interval 5 50 200
     lsp-gen-interval 5 10 100
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-l1.html
eos:
  cmd: |
    router isis core
     timers spf-delay-ietf 50 200 5000 10000 500
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Verify the active timers on `r1` and `r4`:

<!-- only: srl -->
```on:r1
show network-instance default protocols isis summary
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show isis summary
```
<!-- /only -->

```on:r4
show isis summary
```

<!-- only: srl -->
On `r1`, the summary reports `SPF initial wait: 50`, `second wait: 200`, `max wait: 5000`. Before the task it showed SR Linux's defaults, `initial-wait 1000`, `second-wait 1000`, `max-wait 10000`. On `r4`, `show isis summary` reports `SPF minimum interval: 1 (not used, IETF SPF delay activated)`.
<!-- /only -->
<!-- only: frr -->
In `show isis summary` on `r1` and `r4`, the Level-2 SPF section no longer uses the fixed interval:
<!-- /only -->

<!-- only: srl -->
One detail the summary doesn't show: SR Linux's YANG model says these timers have a granularity of 100 ms. Configured values are "rounded down to the nearest granularity" (its example: 550 ms runs as 500 ms). The model gives no example below 100 ms, so it doesn't document how SR Linux runs `initial-wait 50` (or the `lsp-generation initial-wait 10` default). The summary only echoes the configured value. FRR's `spf-delay-ietf` takes milliseconds as given.
<!-- /only -->
<!-- only: frr -->
```text
  Level-2:
    SPF:
      minimum interval  : 1 (not used, IETF SPF delay activated)
    IPv4 route computation:
      last run elapsed  : 00:01:00 ago
      last run duration : 135 usec
      run count         : 4
```
<!-- /only -->

<!-- only: srl -->
**Watch the state machine react.** `r4` runs FRR, so you can watch RFC 8405 at work. Fail the `r3`–`r4` link and bring it back while you read `r4`'s state machine. Right-click the link for **Take link down (pull the cable)**, or from a terminal:
<!-- /only -->
<!-- only: frr -->
FRR also shows the state machine itself:
<!-- /only -->

<!-- only: srl -->
```console
labctl link isis-operations-convergence-spf-backoff-throttling r3:e1-2 down
```
<!-- /only -->
<!-- only: frr -->
```on:r4
show isis spf-delay-ietf
```
<!-- /only -->

<!-- only: srl -->
```on:r4
show isis spf-delay-ietf
show isis summary
```
<!-- /only -->
<!-- only: frr -->
```text
Area core:
  Level-2:
    SPF delay status: Not scheduled
    Using draft-ietf-rtgwg-backoff-algo-04
    Current state:     QUIET
    Init timer:        50 msec
    Short timer:       200 msec
    Long timer:        5000 msec
    Holddown timer:    10000 msec
                       Inactive
    TimeToLearn timer: 500 msec
                       Inactive
    First event:       (never)
    Last event:        (never)
```
<!-- /only -->

<!-- only: srl -->
Run the two commands at once, after a second, then bring the link up (`... r3:e1-2 up`) and run them every few seconds. One run gave this (times differ per run):
<!-- /only -->
<!-- only: frr -->
`draft-ietf-rtgwg-backoff-algo` is the Internet-Draft that became RFC 8405 ([IETF Datatracker](https://datatracker.ietf.org/doc/rfc8405/)); FRR still names it. The state is `QUIET` with no events yet. Task 1 changed timers, not the contents of any LSP, so nothing has asked for an SPF run since the new algorithm took over. If something did change an LSP in the last ten seconds, you catch it in `LONG_WAIT` with the holddown still running, and ten quiet seconds later it is back to `QUIET`. Before Task 1 the same command printed `Using legacy backoff algo`.

**Watch it react.** Fail the `r3`–`r4` link and bring it back, reading `r4`'s state machine as you go. Right-click the link for **Take link down (pull the cable)**, or from a terminal:

```console
labctl link isis-operations-convergence-spf-backoff-throttling-frr r3:eth2 down
```

Run `show isis spf-delay-ietf` and `show isis summary` on `r4` at once, again after a second, then bring the link back up (`... r3:eth2 up`) and run them again every few seconds. One run gave this (times differ per run):
<!-- /only -->

| When | State | SPF delay status | Holddown left | Time-to-learn left | SPF run count |
|---|---|---|---|---|---|
<!-- only: srl -->
| before | `QUIET` | Not scheduled | Inactive | Inactive | 11 |
| link down, at once | `SHORT_WAIT` | Not scheduled | 9730 ms | 146 ms | 13 |
| 1 s later | `LONG_WAIT` | Not scheduled | 8031 ms | Inactive | 13 |
| link up, at once | `LONG_WAIT` | Pending, due in 4693 msec | 9793 ms | Inactive | 13 |
| 2 s later | `LONG_WAIT` | Pending, due in 1948 msec | 8974 ms | Inactive | 13 |
| 6 s later | `LONG_WAIT` | Not scheduled | 6862 ms | Inactive | 14 |
| 18 s later | `QUIET` | Not scheduled | Inactive | Inactive | 14 |
<!-- /only -->
<!-- only: frr -->
| before | `QUIET` | Not scheduled | Inactive | Inactive | 6 |
| link down, at once | `SHORT_WAIT` | Not scheduled | 9781 ms | 277 ms | 7 |
| 1 s later | `LONG_WAIT` | Not scheduled | 8076 ms | Inactive | 7 |
| link up, at once | `LONG_WAIT` | Pending, due in 4767 msec | 9815 ms | Inactive | 7 |
| 2 s later | `LONG_WAIT` | Pending, due in 2064 msec | 8317 ms | Inactive | 7 |
| 6 s later | `LONG_WAIT` | Not scheduled | 3622 ms | Inactive | 8 |
| 18 s later | `QUIET` | Not scheduled | Inactive | Inactive | 8 |
<!-- /only -->

<!-- only: srl -->
Read it against RFC 8405 §5.4:
<!-- /only -->
<!-- only: frr -->
Read it row by row against RFC 8405 §5.4:
<!-- /only -->

<!-- only: srl -->
- **Two quick runs for one failure.** The count went from 11 to 13 within about 350 ms. The first event got the 50 ms initial delay; another LSP change arrived while `r4` was in `SHORT_WAIT` and got the 200 ms short delay. That is the `SHORT_WAIT` state doing its job: a failure that needs several LSPs is absorbed in a few fast runs.
- **`LONG_WAIT` comes from the clock.** One second later, with no new failure, the state was `LONG_WAIT`: time-to-learn expired 500 ms after the first event (transition 3).
- **The repair waits the long delay.** Bringing the link up is an event in `LONG_WAIT`, so SPF is scheduled 5000 ms out (`due in 4693 msec`). For those seconds `r4` routes around a link that is already back: the price of flap protection.
- **Holddown restarts with every event**, so `QUIET` returns only ten calm seconds after the last one.
<!-- /only -->
<!-- only: frr -->
- **The failure got the fast path.** By the time the first command returned, the 50 ms delay had passed and SPF had already run (count 6 → 7). The event started both timers: holddown at 10 s, time-to-learn at 500 ms.
- **`LONG_WAIT` came from the clock, not from more failures.** Nothing else happened, yet one second later the state was `LONG_WAIT`: time-to-learn expired, and the state machine moved (transition 3).
- **The repair waited the long delay.** Bringing the link up is an event too, and in `LONG_WAIT` it schedules SPF 5000 ms out (`due in 4767 msec`). For about five seconds `r4` kept routing around a link that was already back. That is the price of flap protection: a link that returns within the holddown of a failure is treated as possibly unstable.
- **Holddown restarts on every event.** It jumped back to almost 10 s when the link came up, and `QUIET` returned only ten calm seconds after the *last* event.
<!-- /only -->

<!-- only: srl -->
```show
title: "r4's state machine through one failure and one repair"
text: r4's spf-delay-ietf state from the run in the table above, after Task 1.
simplifies: Five of the seven readings, one per step; the two LONG_WAIT readings while the repair is pending are folded into one.
scene:
  type: table
  from: "isis-operations-convergence-spf-backoff-throttling, r4 show isis spf-delay-ietf, FRR 10.4"
tables:
  "r4 spf-delay-ietf":
    columns: [item, value]
    rows:
      - [state, "calm (QUIET)"]
      - [SPF delay status, Not scheduled]
      - [holddown left, Inactive]
      - [time-to-learn left, Inactive]
      - [SPF run count, "11"]
simulate:
  - caption: Before the cut r4 is calm (QUIET). No timer runs, and the next event gets the fast 50 ms delay.
  - caption: Just after the r3–r4 link fails. Two LSP changes came in, so SPF ran twice (11 to 13), first after 50 ms, then after the 200 ms short delay. Holddown (10 s) and time-to-learn (500 ms) are counting down.
    tables: {"r4 spf-delay-ietf": {set: [[state, "short wait (SHORT_WAIT)"], [holddown left, "9730 ms"], [time-to-learn left, "146 ms"], [SPF run count, "13"]]}}
    mark: {"r4 spf-delay-ietf": {state: warn, SPF run count: info}}
  - caption: One second later, with no new event, time-to-learn has expired and r4 has moved to the long wait (LONG_WAIT).
    tables: {"r4 spf-delay-ietf": {set: [[state, "long wait (LONG_WAIT)"], [holddown left, "8031 ms"], [time-to-learn left, Inactive]]}}
    mark: {"r4 spf-delay-ietf": {state: bad}}
  - caption: The link comes back. That event arrives in the long wait, so SPF is scheduled 5000 ms out and holddown starts again. Meanwhile r4 keeps routing around a link that is already up.
    tables: {"r4 spf-delay-ietf": {set: [[SPF delay status, "Pending, due in 4693 msec"], [holddown left, "9793 ms"]]}}
    mark: {"r4 spf-delay-ietf": {SPF delay status: warn, holddown left: info}}
  - caption: Six seconds after the repair SPF has run once more (14), and the r3–r4 link is used again. r4 is still in the long wait until holddown ends.
    tables: {"r4 spf-delay-ietf": {set: [[SPF delay status, Not scheduled], [holddown left, "6862 ms"], [SPF run count, "14"]]}}
    mark: {"r4 spf-delay-ietf": {SPF run count: ok}}
  - caption: Eighteen seconds after the repair, ten calm seconds after the last event, holddown has expired. r4 is calm again (QUIET), ready to react in 50 ms.
    tables: {"r4 spf-delay-ietf": {set: [[state, "calm (QUIET)"], [holddown left, Inactive]]}}
    mark: {"r4 spf-delay-ietf": {state: ok}}
```
<!-- /only -->
<!-- only: frr -->
Here is a second run, step by step. Its readings came about 2 s after each command, so the short wait had already passed by the first one:

```show
title: "r4's state machine through one failure and one repair"
text: One run after Task 1, read with show isis spf-delay-ietf and show isis summary on r4 while the r3–r4 link went down and came back.
simplifies: Six readings out of the run; times are counted from the link-down event that r4 logged as First event.
scene:
  type: table
  from: "isis-operations-convergence-spf-backoff-throttling-frr, r4 show isis spf-delay-ietf, pyite/frr image"
tables:
  "r4 spf-delay-ietf":
    columns: [item, value]
    rows:
      - [state, "calm (QUIET)"]
      - [SPF delay status, Not scheduled]
      - [holddown, Inactive]
      - [run count, "7"]
simulate:
  - caption: Before the failure r4 is in QUIET, with no event in the last ten seconds and SPF run count 7.
  - caption: "The r3–r4 link fails. r4 logs the first event, and the fast path fires: by the first reading, 1.8 s later, SPF had already run (count 8). Time-to-learn (500 ms) had already run out too, so r4 had passed through the short wait (SHORT_WAIT) and sat in the long wait (LONG_WAIT) with 8203 ms of holddown left."
    tables: {"r4 spf-delay-ietf": {set: [[state, "long wait (LONG_WAIT)"], [holddown, 8203 ms left], [run count, "8"]]}}
    mark: {"r4 spf-delay-ietf": {state: warn, run count: ok}}
  - caption: "Nothing else happens. At +6.3 s r4 is still in LONG_WAIT, holddown 3685 ms left, and SPF is not scheduled."
    tables: {"r4 spf-delay-ietf": {set: [[holddown, 3685 ms left]]}}
  - caption: "The link comes back while r4 is still in LONG_WAIT. The repair is an event too, so SPF waits the long delay: read at +11.6 s, it is Pending, due in 3343 msec, and holddown has restarted, 9405 ms left. Meanwhile r4 keeps routing around a link that is already back."
    tables: {"r4 spf-delay-ietf": {set: [[SPF delay status, "Pending, due in 3343 msec"], [holddown, 9405 ms left]]}}
    mark: {"r4 spf-delay-ietf": {SPF delay status: warn}}
  - caption: "At +17 s SPF has run (count 9) and the r3–r4 link is used again. Holddown, 4006 ms left, still keeps r4 in LONG_WAIT."
    tables: {"r4 spf-delay-ietf": {set: [[SPF delay status, Not scheduled], [holddown, 4006 ms left], [run count, "9"]]}}
    mark: {"r4 spf-delay-ietf": {run count: ok}}
  - caption: "Ten calm seconds after the last event, holddown expires. By +25 s r4 is back in QUIET, ready to react in 50 ms, and First event reads (never) again."
    tables: {"r4 spf-delay-ietf": {set: [[state, "calm (QUIET)"], [holddown, Inactive]]}}
    mark: {"r4 spf-delay-ietf": {state: ok}}
```
<!-- /only -->

Leave the link up when you finish.

### What happened

<!-- only: srl -->
Cutting SR Linux's `initial-wait` from `1000 ms` to `50 ms` shaved nearly a full second off single-failure convergence. The `5000 ms` ceiling still protects CPUs during link flaps. FRR's `show isis summary` confirms that RFC 8405 `spf-delay-ietf` replaced the legacy fixed interval.
<!-- /only -->
<!-- only: frr -->
With `spf-delay-ietf`, a single failure waits only `50 ms` before SPF, instead of being held behind the fixed `1 s` interval. The `5000 ms` ceiling still protects CPUs during link flaps. `show isis summary` confirms that the RFC 8405 algorithm replaced the fixed interval.
<!-- /only -->

```quiz
question: "Why not set the first SPF delay to 0 ms for the fastest possible convergence?"
choices:
  - text: "Both ends of a cut link flood LSPs a few milliseconds apart, so 0 ms runs SPF twice where 50 ms would run it once"
    correct: true
    why: "A short wait lets the second LSP arrive, so one SPF run sees the whole change. 50 ms costs very little time."
  - text: "FRR doesn't accept 0"
    why: "The reason is how link failures are reported by both ends, not a configuration limit."
  - text: "Running SPF at 0 ms skips the LSDB update"
    why: "The LSDB is always updated before SPF runs; the waste is running SPF twice, not skipping anything."
```

```quiz
question: "A link flaps ten times in two seconds. What does RFC 8405 backoff do?"
choices:
  - text: "After time-to-learn it moves to LONG_WAIT and runs SPF at most every 5 s until 10 s of calm"
    correct: true
    why: "Fast reaction is kept for the first events; a sustained flap is recognized and dampened to protect the processor and the forwarding table."
  - text: "It runs SPF after every flap, 50 ms each time"
    why: "Only the first event gets 50 ms. Later events wait 200 ms, then 5000 ms."
  - text: "It brings the IS-IS adjacency down until the flapping stops"
    why: "SPF backoff only delays calculations; it never touches adjacencies."
```

<!-- only: srl -->
```quiz
question: "Why does Task 1 give all four routers the same 50 / 200 / 5000 ms SPF timers?"
choices:
  - text: "Routers that converge at different times can disagree on paths for a moment and loop traffic between them"
    correct: true
    why: "RFC 8405 recommends matching timers in a level so all routers switch to the new paths at about the same moment."
  - text: "Neighbors with different SPF timers can't form an adjacency"
    why: "SPF timers are local and never sent in Hellos; adjacencies don't check them."
  - text: "The fastest router's timer is copied to the others"
    why: "Nothing is exchanged; each router uses only its own configuration, which is why you set all four."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why does Task 1 set the same spf-delay-ietf line on all four routers?"
choices:
  - text: "Routers that converge at different times can disagree on paths for a moment and loop traffic between them"
    correct: true
    why: "RFC 8405 recommends matching timers in a level so all routers switch to the new paths at about the same moment."
  - text: "Neighbors with different SPF timers can't form an adjacency"
    why: "SPF timers are local and never sent in Hellos; adjacencies don't check them."
  - text: "The fastest router's timer is copied to the others"
    why: "Nothing is exchanged; each router uses only its own configuration, which is why you set all four."
```
<!-- /only -->

## Summary

- A router waits briefly after a change before it runs SPF. A wait that is too long loses traffic; no wait at all wastes work, because both ends of a failed link flood new LSPs.
- RFC 8405 waits 50 ms for a first event, 200 ms for events soon after it, and 5 seconds once the network has been changing for half a second.
- The move to the long wait depends on time since the first event, not on the number of events. Ten seconds without events return the router to its quiet state.
- LSP generation throttling applies the same idea one step earlier, before a router floods a new version of its own LSP.
- All routers in a level should use the same timers. If they differ, two routers can briefly send packets back and forth to each other in a micro-loop.
- Matching timers make micro-loops rarer and shorter, but do not prevent them.
<!-- only: srl -->
- You set the same timers on SR Linux and FRR and watched r4 through one failure and one repair. The failure got the fast delays; the repair, arriving in the long wait, had to wait 5 seconds.
<!-- /only -->
<!-- only: frr -->
- You set the same timers on four FRR routers and watched r4 through one failure and one repair. The failure got the fast delay; the repair, arriving in the long wait, had to wait 5 seconds.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| SPF backoff | Reacting quickly to a first event and more slowly while events keep coming | Concepts for this lab |
| Quiet state | The RFC 8405 state in which the next event gets the shortest delay | Concepts for this lab |
| Short wait | The state in which further events wait 200 ms, meant for one failure that produces several events | Concepts for this lab |
| Long wait | The state in which every event waits 5 seconds, which protects the processor | Concepts for this lab |
| Time to learn | The 500 ms after the first event, when the router moves to the long wait | Concepts for this lab |
| Holddown | The 10 seconds without events that return the router to the quiet state | Concepts for this lab |
| LSP generation throttling | A limit on how soon a router floods another version of its own LSP | Concepts for this lab |
| Micro-loop | Packets that bounce between routers while their paths briefly disagree | Concepts for this lab |
| Partial Route Calculation (PRC) | Recomputing only the prefixes that moved, without a full SPF run | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-operations-convergence-spf-backoff-throttling
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-operations-convergence-spf-backoff-throttling-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

- Without SPF backoff and LSP generation throttling, an attacker (or a flapping access port) that triggers rapid LSP updates can keep router CPUs busy with back-to-back SPF runs. That starves the rest of the control plane (denial of service).
- Conversely, an attacker who triggers continuous tiny topology flaps can push every router into `LONG_WAIT` (`5000 ms`), slowing convergence for real link failures by 100×.
<!-- only: srl -->
- Notice it: `show isis summary` on FRR or `show network-instance default protocols isis summary` on SR Linux shows SPF run counts climbing rapidly or the backoff state stuck in `LONG_WAIT`.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show isis summary` shows SPF run counts climbing rapidly or the backoff state stuck in `LONG_WAIT`.
<!-- /only -->
- Stop it: enable RFC 8405 backoff, mark non-transit interfaces `passive`, and authenticate LSPs (RFC 5304).

## Further consideration

1. An Interior Gateway Protocol (IGP) carries 2,000 `/32` Provider Edge (PE) loopbacks and 10,000 transit subnets. Why can installing the `/32` loopback routes in the FIB first shorten Border Gateway Protocol (BGP) Virtual Private Network (VPN) failover, even though total SPF runtime is unchanged?
2. Why does RFC 8405 recommend identical `SPF` backoff parameters across every router in the same area, and what happens if one router runs `50 ms` while its neighbor runs `1000 ms`?

## Reference

- [RFC 8405 §1, §3, §5, §6, §8](https://www.rfc-editor.org/rfc/rfc8405.html): SPF Back-Off Delay Algorithm (`INITIAL_SPF_DELAY`, `SHORT_SPF_DELAY`, `LONG_SPF_DELAY`); the back-off state machine (§5.4 transitions 1-3: time-to-learn expiry alone moves SHORT_WAIT to LONG_WAIT; holddown restarts on every event), its default timers, and its effect on micro-loops; why the algorithm uses time since the first event rather than a count of SPF runs (§4); June 2018; different implementations used different back-off algorithms, so multi-vendor networks could not delay SPF by the same amount (§1; Introduction)
<!-- only: srl -->
- [Nokia SR Linux 25.7 IS-IS guide](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): `timers spf` and `timers lsp-generation` and their defaults
- [SR Linux 25.10.1 YANG model `srl_nokia-isis.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang) (also on the node under `/opt/srlinux/models/srl_nokia/models/network-instance/`): `timers spf` and `lsp-generation` leaf descriptions, defaults (SPF 1000 / 1000 / 10000 ms, LSP generation 10 / 1000 / 5000 ms) and the 100 ms granularity
- [Nokia SR OS IS-IS command reference, `spf-wait`](https://documentation.nokia.com/html/0_add-h-f/93-0074-HTML/7750_SR_OS_Routing_Protols_Guide/ISIS-CLI.html): SR OS doubles the wait after the second run up to the maximum (SR OS, not SR Linux)
<!-- /only -->
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `spf-delay-ietf` and `lsp-gen-interval`
<!-- only: frr -->
- [FRR isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): lsp-gen-interval default 30 s, minimum SPF interval 1 s
- [IETF Datatracker, RFC 8405](https://datatracker.ietf.org/doc/rfc8405/): RFC 8405 came from draft-ietf-rtgwg-backoff-algo
<!-- /only -->
- [FRR isisd source, isis_cli.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_cli.c): `spf-delay-ietf init-delay … short-delay … long-delay … holddown … time-to-learn …` exists in FRR 10.4.1 although the documentation page omits it; `spf prefix-priority` takes an access list
- [FRR isisd source, isis_lsp.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lsp.c): every LSP install or update calls `isis_spf_schedule()`; `isisd` has no partial route calculation
<!-- only: srl -->
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): `spf-runs` / `partial-spf-runs` on `r1` and `r3` and `show isis summary` run counts on `r2` and `r4` while `10.255.9.5/32` was added to and removed from `r4`'s loopback
<!-- /only -->
<!-- only: frr -->
- Live output from FRR 10.4.1 routers (the SR Linux version of this series, whose `r2` and `r4` run FRR): `show isis summary` run counts while `10.255.9.5/32` was added to and removed from `r4`'s loopback
<!-- /only -->
