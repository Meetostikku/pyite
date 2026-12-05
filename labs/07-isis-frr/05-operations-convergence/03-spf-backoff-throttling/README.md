# Convergence tuning: RFC 8405 SPF backoff and LSP throttling

## Scenario

All four routers now run standardized `3600 s` Link State Protocol Data Unit (LSP) lifetimes with Purge Originator Identification (POI), and `h1 ↔ h2` traffic flows cleanly over `r1–r3–r4`. However, every router still uses FRRouting (FRR)'s default Shortest Path First (SPF) timer: a fixed minimum interval of `1 s` between SPF runs, whether the network sees one event or a hundred. In this lab you tune Request for Comments (RFC) 8405 SPF backoff (`50 / 200 / 5000 ms`) and LSP generation throttling across all four routers.

| Node | Platform | SPF backoff (initial / second / max) | LSP generation throttle |
|------|----------|--------------------------------------|-------------------------|
| `r1`–`r4` | FRR | `50` / `200` / `5000 ms` (`holddown 10000`, `time-to-learn 500`) | `lsp-gen-interval 1` (seconds) |

## Concepts for this lab

In the previous labs (`isis-operations-convergence-lsp-lifetime-poi-frr`, and reading lesson `isis-reading-operations-security`), you drained transit traffic with `OL = 1` and extended Link State Protocol Data Unit (LSP) lifetimes. This lab tunes how fast routers react to topology changes without melting down during link flaps.

**Fast single-cut reaction vs flap protection.** When a single fiber cuts, every millisecond waiting to run Dijkstra's Shortest Path First (SPF) is another millisecond of dropped voice or video packets — FRR's default `spf-interval` of `1 s` can hold the next SPF back by up to a full second. Yet dropping the delay to `0 ms` backfires too: on a single cut, *both* ends of the link flood updated LSPs a few milliseconds apart, so a `0 ms` router runs SPF twice instead of coalescing them into one clean run. Worse, if a dying optic flaps 20 times in 5 seconds, running full Dijkstra 20 times burns 100% Central Processing Unit (CPU) and thrashes the Forwarding Information Base (FIB).

**RFC 8405 three-state backoff.** **Request for Comments (RFC) 8405** (*SPF Back-Off Delay Algorithm*, implemented by FRR's `spf-delay-ietf`) solves both cases with a deterministic three-state machine:
1. **`QUIET` → `SHORT_WAIT` (`50 ms`):** The first topology event schedules SPF in `INITIAL_SPF_DELAY` (`init-delay 50` — fast for a single cut, yet long enough to coalesce LSPs from both ends of the link) and starts `TIME_TO_LEARN` (`time-to-learn 500`).
2. **`SHORT_WAIT` (`200 ms`):** Additional events arriving before `TIME_TO_LEARN` expires wait `SHORT_SPF_DELAY` (`short-delay 200`), absorbing multi-link Shared Risk Link Group (SRLG) conduit cuts cleanly.
3. **`LONG_WAIT` (`5000 ms`):** If flaps keep arriving past `TIME_TO_LEARN`, the router backs off to `LONG_SPF_DELAY` (`long-delay 5000`) to protect the CPU, returning to `QUIET` only after `HOLDDOWN` (`holddown 10000`) of complete calm.

Other implementations use classic exponential backoff instead (`50 → 200 → 400 → … → 5000 ms`, see the vendor tabs), achieving the same fast-first / slow-flap curve. **LSP generation throttling** applies the same dampening *before* originating and flooding new LSPs, stopping a flapping local port from flooding the domain before neighbors even start their SPF backoff timers. FRR's knob is `lsp-gen-interval`, in seconds: the minimum time between two versions of the same LSP. Its default is `30`, which is why, in the earlier labs, a router that had just built its LSP made you wait before routes appeared; this lab sets it to `1`.

**Why matching timers across the domain matters.** RFC 8405 §6 recommends aligning SPF backoff parameters across every router in the same level: if `r1` reroutes in `50 ms` while `r3` still waits `1000 ms`, `r1` and `r3` temporarily disagree on the shortest path and can form a short-lived forwarding micro-loop. That is why Task 1 sets the same line on all four routers. In `show` output after Task 1, `show isis summary` on `r1` and `r4` reports `minimum interval : 1 (not used, IETF SPF delay activated)`.

## Before you start

- `isis-reading-operations-security`: SPF backoff (RFC 8405) and LSP generation throttling.
- `isis-operations-convergence-lsp-lifetime-poi-frr`: LSP lifetime, refresh, and RFC 6232 POI.

## Tuning SPF backoff and LSP generation throttling

```mermaid
stateDiagram-v2
  [*] --> QUIET
  QUIET --> SHORT_WAIT: First event (wait 50 ms)
  SHORT_WAIT --> LONG_WAIT: Flaps past time-to-learn (wait 200 ms -> 5000 ms)
  SHORT_WAIT --> QUIET: Quiet for holddown (10 s)
  LONG_WAIT --> QUIET: Quiet for holddown (10 s)
```

The first event waits just `50 ms` (fast convergence while still coalescing LSPs from both ends of a cut link). Follow-up events within `time-to-learn` wait `200 ms` (catching multi-link Shared Risk Link Group, SRLG failures), and sustained flapping backs off to `5000 ms` until the network stays calm for `10 s`. LSP generation throttling (`lsp-gen-interval` on FRR, the minimum number of seconds between two versions of the same LSP) applies the same idea before flooding.

<details class="deeper"><summary>Going deeper: prefix prioritization during Partial Route Calculation</summary>

Large carriers also use **prefix prioritization** — programming `/32` Provider Edge (PE) loopbacks ahead of customer prefixes during Partial Route Calculation (PRC) so Border Gateway Protocol (BGP) Virtual Private Network (VPN) next hops recover first. FRR 10.4 has no IS-IS Command-Line Interface (CLI) knob for prefix prioritization, so SPF/LSP backoff and Bidirectional Forwarding Detection (BFD) are the primary convergence controls here.

</details>

**Predict.** Compare FRR's default fixed `spf-interval` (`1 s`) against an RFC 8405 first wait of `50 ms`: how much idle delay can Task 1 remove from a single link failure, and what happens if a link flaps ten times in two seconds?

**Task 1.** Tune fast SPF backoff and LSP generation throttling across all four routers:

```on:r1
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
 lsp-gen-interval 1
exit
end
```

```on:r3
configure terminal
router isis core
 spf-delay-ietf init-delay 50 short-delay 200 long-delay 5000 holddown 10000 time-to-learn 500
 lsp-gen-interval 1
exit
end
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
show isis summary
```

```on:r4
show isis summary
```

In `show isis summary`, the Level-2 SPF section no longer uses the fixed interval:

```text
  Level-2:
    SPF:
      minimum interval  : 1 (not used, IETF SPF delay activated)
    IPv4 route computation:
      last run elapsed  : 00:01:00 ago
      last run duration : 135 usec
      run count         : 4
```

### What happened

With `spf-delay-ietf`, a single failure waits only `50 ms` before SPF instead of being held behind the fixed `1 s` interval, while the `5000 ms` ceiling still protects Central Processing Units during link flaps. `show isis summary` confirms that the RFC 8405 algorithm replaced the fixed interval.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-operations-convergence-spf-backoff-throttling-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Without SPF backoff and LSP generation throttling, an attacker (or a flapping access port) that triggers rapid LSP updates can pin router CPUs at 100% and cause control-plane starvation (denial of service).
- Conversely, an attacker who triggers continuous tiny topology flaps can push every router into `LONG_WAIT` (`5000 ms`), slowing convergence for real link failures by 100×.
- Notice it: `show isis summary` shows SPF run counts climbing rapidly or the backoff state stuck in `LONG_WAIT`.
- Stop it: enable RFC 8405 backoff, mark non-transit interfaces `passive`, and authenticate LSPs (RFC 5304).

## Further consideration

1. In a carrier Interior Gateway Protocol (IGP) carrying 2,000 `/32` PE loopbacks and 10,000 transit subnets, why does prioritizing `/32` loopback updates in the FIB cut BGP VPN failover time dramatically even though total SPF runtime is unchanged?
2. Why does RFC 8405 recommend identical `SPF` backoff parameters across every router in the same area, and what happens if one router runs `50 ms` while its neighbor runs `1000 ms`?

## Reference

- [RFC 8405 §3 & §6](https://www.rfc-editor.org/rfc/rfc8405#section-3): SPF Back-Off Delay Algorithm (`INITIAL_SPF_DELAY`, `SHORT_SPF_DELAY`, `LONG_SPF_DELAY`)
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `spf-delay-ietf` and `lsp-gen-interval`
