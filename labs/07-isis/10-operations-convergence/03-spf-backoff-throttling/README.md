# Convergence tuning: RFC 8405 SPF backoff and LSP throttling

## Scenario

All four routers now run standardized `3600 s` Link State Protocol Data Unit (LSP) lifetimes with Purge Originator Identification (POI), and `h1 ↔ h2` traffic flows cleanly over `r1–r3–r4`. However, Nokia Service Router Linux (SR Linux) still waits a full `1000 ms` before running Shortest Path First (SPF) on a link cut. In this lab you tune Request for Comments (RFC) 8405 SPF backoff (`50 / 200 / 5000 ms`) and LSP generation throttling across all four routers.

| Node | Platform | SPF backoff (initial / second / max) | LSP generation throttle |
|------|----------|--------------------------------------|-------------------------|
| `r1`, `r3` | SR Linux | `50` / `200` / `5000 ms` | `10` / `100` / `5000 ms` |
| `r2`, `r4` | FRRouting (FRR) | `50` / `200` / `5000 ms` (`holddown 10000`, `time-to-learn 500`) | `lsp-gen-interval 1` |

## Concepts for this lab

In the previous labs (`isis-operations-convergence-lsp-lifetime-poi`, and reading lesson `isis-reading-operations-security`), you drained transit traffic with `OL = 1` and extended LSP lifetimes. This lab tunes how fast routers react to topology changes without melting down during link flaps.

**Fast single-cut reaction vs flap protection.** When a single fiber cuts, every millisecond waiting to run Dijkstra is another millisecond of dropped voice or video packets — SR Linux's default `initial-wait 1000 ms` sits idle for a full second before even starting SPF. Yet dropping the delay to `0 ms` backfires too: on a single cut, *both* ends of the link flood updated LSPs a few milliseconds apart, so a `0 ms` router runs SPF twice instead of coalescing them into one clean run. Worse, if a dying optic flaps 20 times in 5 seconds, running full Dijkstra 20 times burns 100% Central Processing Unit (CPU) and thrashes the Forwarding Information Base (FIB).

Step through one fiber cut on `r3–r4` and what each SPF delay does with it:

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

**RFC 8405 three-state backoff vs exponential backoff.** **RFC 8405** (*SPF Back-Off Delay Algorithm*, implemented by FRR's `spf-delay-ietf`) solves both cases with a deterministic three-state machine:
1. **`QUIET` → `SHORT_WAIT` (`50 ms`):** The first topology event schedules SPF in `INITIAL_SPF_DELAY` (`50 ms` — fast for a single cut, yet long enough to coalesce LSPs from both ends of the link) and starts `TIME_TO_LEARN` (`500 ms`).
2. **`SHORT_WAIT` (`200 ms`):** Additional events arriving before `TIME_TO_LEARN` expires wait `SHORT_SPF_DELAY` (`200 ms`), absorbing multi-link Shared Risk Link Group (SRLG) conduit cuts cleanly.
3. **`LONG_WAIT` (`5000 ms`):** Once `TIME_TO_LEARN` has expired with the network still changing, the router backs off to `LONG_SPF_DELAY` (`5000 ms`) to protect the CPU, returning to `QUIET` only after `HOLDDOWN` (`10000 ms`) of complete calm.

Step through the three states on `r4`, which runs FRR's `spf-delay-ietf`, as a dying optic on `r3–r4` starts flapping:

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
  - caption: Events still arriving after time-to-learn mean a real flap. r4 moves to LONG_WAIT and runs SPF at most every 5000 ms, so its processor and forwarding table get a rest.
    links: {r4:eth2: down}
    ports: {r4:eth2: {text: flapping, tone: bad}}
    tables: {"r4 SPF backoff": {del: [SHORT_WAIT], set: [[LONG_WAIT, "5000 ms"]]}}
  - caption: Only after 10 s with no new events (holddown) does r4 return to QUIET, ready to react in 50 ms again.
    links: {r4:eth2: up}
    ports: {r4:eth2: {text: stable, tone: ok}}
    tables: {"r4 SPF backoff": {del: [LONG_WAIT], set: [[QUIET, "50 ms for the next first event"]]}}
```

SR Linux's `timers spf initial-wait / second-wait / max-wait` uses classic exponential backoff (`50 → 200 → 400 → … → 5000 ms`) rather than RFC 8405's fixed three-step table, achieving the same fast-first / slow-flap curve. **LSP generation throttling** (`10 / 100 / 5000 ms` on SR Linux; `lsp-gen-interval 1` on FRR) applies the same dampening *before* originating and flooding new LSPs, stopping a flapping local port from flooding the domain before neighbors even start their SPF backoff timers.

Step through the exponential curve SR Linux uses on `r1` and `r3` instead:

```show
title: Exponential SPF backoff on r1 (SR Linux)
text: After Task 1, r1 uses initial-wait 50, second-wait 200 and max-wait 5000 ms.
simplifies: One event per step; the exact doubling between 200 and 5000 ms is shown as a few examples.
tables:
  "r1 SPF waits":
    columns: [event, wait before SPF]
    rows:
      - [first, "-"]
simulate:
  - caption: The first event after a calm period waits initial-wait, 50 ms, the same fast start as RFC 8405.
    links: {r1:e1-2: down}
    tables: {"r1 SPF waits": {set: [[first, "50 ms"]]}}
  - caption: The next event waits second-wait, 200 ms, and every event after that doubles the wait, 400, 800, 1600 ms and so on.
    links: {r1:e1-2: up}
    tables: {"r1 SPF waits": {set: [[second, "200 ms"], [third, "400 ms"], [fourth, "800 ms"]]}}
  - caption: The doubling stops at max-wait, 5000 ms. Once the network stays calm, the wait drops back to 50 ms. Different curve, same idea as RFC 8405, fast first and slow under flapping.
    links: {r1:e1-2: down}
    ports: {r1:e1-2: {text: flapping, tone: bad}}
    tables: {"r1 SPF waits": {set: [[later, "5000 ms (cap)"]]}}
```

**Why matching timers across the domain matters.** RFC 8405 §6 recommends aligning SPF backoff parameters across every router in the same level: if `r1` reroutes in `50 ms` while `r3` still waits `1000 ms`, `r1` and `r3` temporarily disagree on the shortest path and can form a short-lived forwarding micro-loop. In `show` output after Task 1, `show network-instance default protocols isis summary` on `r1` reports `SPF initial wait: 50`, `second wait: 200`, and `max wait: 5000`, while `show isis summary` on `r4` confirms `IETF SPF delay activated`.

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
+ flooding + SPF delay + SPF run + routing table and forwarding table update. How long the SPF run takes depends on the number of routers and links and on the processor. How long the update takes depends on the number of prefixes and on where they go: a Linux kernel table on FRR, hardware forwarding tables on a hardware router. That is why carriers prioritize loopbacks (see the fold below): the routes that matter most are installed first.

**Full SPF and Partial Route Calculation.** If only prefixes changed (a Type-Length-Value (TLV) 135 entry added or
removed) and no TLV 22 link did, the tree is unchanged, so a router only needs to recompute routes
for the prefixes that moved: a **Partial Route Calculation (PRC)**. A link change always needs full SPF.

**Micro-loops remain.** Even with identical timers, routers finish updating their forwarding tables at different moments, so for a moment two routers can point at each other. RFC 8405 §8 says the standard back-off only makes this rarer and shorter; preventing it takes heavier mechanisms such as ordered forwarding-table updates (RFC 6976) or the tunnel and synchronized-update approaches of RFC 5715.

</details>

## Before you start

- `isis-reading-operations-security`: RFC 8405 SPF backoff finite state machine (FSM), exponential backoff, and LSP generation throttling.
- `isis-operations-convergence-lsp-lifetime-poi`: LSP lifetime, refresh, and RFC 6232 POI.

## Tuning SPF backoff and LSP generation throttling

```mermaid
stateDiagram-v2
  [*] --> QUIET
  QUIET --> SHORT_WAIT: First event (wait 50 ms)
  SHORT_WAIT --> SHORT_WAIT: More events before time-to-learn (wait 200 ms)
  SHORT_WAIT --> LONG_WAIT: time-to-learn expires (wait 5000 ms)
  SHORT_WAIT --> QUIET: Quiet for holddown (10 s)
  LONG_WAIT --> QUIET: Quiet for holddown (10 s)
```

<details class="deeper"><summary>Going deeper: prefix prioritization during Partial Route Calculation</summary>

Large carriers also use **prefix prioritization** — programming `/32` Provider Edge (PE) loopbacks ahead of customer prefixes during Partial Route Calculation (PRC) so Border Gateway Protocol (BGP) Virtual Private Network (VPN) next hops recover first. FRR has a Command-Line Interface (CLI) knob for it, `spf prefix-priority [critical | high | medium] WORD` (WORD names an access list; by default loopback prefixes get medium priority and the rest low), documented with its fast-reroute settings; this lab doesn't configure prefix priorities on either platform, so SPF/LSP backoff and Bidirectional Forwarding Detection (BFD) are the convergence controls here.

</details>

**Predict.** Compare SR Linux's default SPF `initial-wait` (`1000 ms`) against `50 ms` — how much idle convergence delay does Task 1 remove from a single link failure, and what happens if a link flaps ten times in two seconds?

**Task 1.** Tune fast SPF backoff and LSP generation throttling across all four routers:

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-book/irs_s1.html
eos:
  cmd: |
    router isis core
     timers spf-delay-ietf 50 200 5000 10000 500
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Verify the active timers on `r1` and `r4`:

```on:r1
show network-instance default protocols isis summary
```

```on:r4
show isis summary
```

On `r1`, `SPF initial wait: 50`, `second wait: 200`, `max wait: 5000`; on `r4`, `SPF minimum interval: 1 (not used, IETF SPF delay activated)`.

### What happened

Cutting SR Linux's `initial-wait` from `1000 ms` to `50 ms` shaved nearly a full second off single-failure convergence, while the `5000 ms` ceiling still protects CPUs during link flaps. FRR's `show isis summary` confirms RFC 8405 `spf-delay-ietf` replaced the legacy fixed interval.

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-operations-convergence-spf-backoff-throttling
```

Then continue with **Next lab ▶**.

## Security lens

- Without SPF backoff and LSP generation throttling, an attacker (or a flapping access port) that triggers rapid LSP updates can pin router CPUs at 100% and cause control-plane starvation (denial of service).
- Conversely, an attacker who triggers continuous tiny topology flaps can push every router into `LONG_WAIT` (`5000 ms`), slowing convergence for real link failures by 100×.
- Notice it: `show isis summary` on FRR or `show network-instance default protocols isis summary` on SR Linux shows SPF run counts climbing rapidly or the backoff state stuck in `LONG_WAIT`.
- Stop it: enable RFC 8405 backoff, mark non-transit interfaces `passive`, and authenticate LSPs (RFC 5304).

## Further consideration

1. In a carrier Interior Gateway Protocol (IGP) carrying 2,000 `/32` PE loopbacks and 10,000 transit subnets, why does prioritizing `/32` loopback updates in the FIB cut BGP VPN failover time dramatically even though total SPF runtime is unchanged?
2. Why does RFC 8405 recommend identical `SPF` backoff parameters across every router in the same area, and what happens if one router runs `50 ms` while its neighbor runs `1000 ms`?

## Reference

- [RFC 8405 §3 & §6](https://www.rfc-editor.org/rfc/rfc8405#section-3): SPF Back-Off Delay Algorithm (`INITIAL_SPF_DELAY`, `SHORT_SPF_DELAY`, `LONG_SPF_DELAY`)
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `timers spf` and `timers lsp-generation`
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `spf-delay-ietf` and `lsp-gen-interval`
- [RFC 8405 §5, §6, §8](https://www.rfc-editor.org/rfc/rfc8405#section-5): the back-off state machine, its default timers, and its effect on micro-loops
- [FRR isisd source, isis_cli.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_cli.c): `spf-delay-ietf init-delay … short-delay … long-delay … holddown … time-to-learn …` exists in FRR 10.4.1 although the documentation page omits it; `spf prefix-priority` takes an access list
