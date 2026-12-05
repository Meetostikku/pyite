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

**RFC 8405 three-state backoff vs exponential backoff.** **RFC 8405** (*SPF Back-Off Delay Algorithm*, implemented by FRR's `spf-delay-ietf`) solves both cases with a deterministic three-state machine:
1. **`QUIET` → `SHORT_WAIT` (`50 ms`):** The first topology event schedules SPF in `INITIAL_SPF_DELAY` (`50 ms` — fast for a single cut, yet long enough to coalesce LSPs from both ends of the link) and starts `TIME_TO_LEARN` (`500 ms`).
2. **`SHORT_WAIT` (`200 ms`):** Additional events arriving before `TIME_TO_LEARN` expires wait `SHORT_SPF_DELAY` (`200 ms`), absorbing multi-link Shared Risk Link Group (SRLG) conduit cuts cleanly.
3. **`LONG_WAIT` (`5000 ms`):** If flaps keep arriving past `TIME_TO_LEARN`, the router backs off to `LONG_SPF_DELAY` (`5000 ms`) to protect the CPU, returning to `QUIET` only after `HOLDDOWN` (`10000 ms`) of complete calm.

SR Linux's `timers spf initial-wait / second-wait / max-wait` uses classic exponential backoff (`50 → 200 → 400 → … → 5000 ms`) rather than RFC 8405's fixed three-step table, achieving the same fast-first / slow-flap curve. **LSP generation throttling** (`10 / 100 / 5000 ms` on SR Linux; `lsp-gen-interval 1` on FRR) applies the same dampening *before* originating and flooding new LSPs, stopping a flapping local port from flooding the domain before neighbors even start their SPF backoff timers.

**Why matching timers across the domain matters.** RFC 8405 §6 recommends aligning SPF backoff parameters across every router in the same level: if `r1` reroutes in `50 ms` while `r3` still waits `1000 ms`, `r1` and `r3` temporarily disagree on the shortest path and can form a short-lived forwarding micro-loop. In `show` output after Task 1, `show network-instance default protocols isis summary` on `r1` reports `SPF initial wait: 50`, `second wait: 200`, and `max wait: 5000`, while `show isis summary` on `r4` confirms `IETF SPF delay activated`.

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

Large carriers also use **prefix prioritization** — programming `/32` Provider Edge (PE) loopbacks ahead of customer prefixes during Partial Route Calculation (PRC) so Border Gateway Protocol (BGP) Virtual Private Network (VPN) next hops recover first. Neither SR Linux 25.10 nor FRR 10.4 exposes an IS-IS Command-Line Interface (CLI) knob for prefix prioritization, so SPF/LSP backoff and Bidirectional Forwarding Detection (BFD) are the primary convergence controls here.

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
