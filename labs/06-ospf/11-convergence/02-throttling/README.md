# Exponential SPF and LSA throttling

## Scenario

In the last lab you bound Bidirectional Forwarding Detection (BFD) to Open Shortest Path First (OSPF) on the north path so link cuts are detected quickly. Yet fast detection is wasted if routers still sit on legacy 1–5 second **Link-State Advertisement (LSA)** origination and **Shortest Path First (SPF)** scheduling delays. In this lab you tune three-stage exponential SPF and LSA throttling across all four Nokia SR Linux and FRRouting (FRR) routers.

| Node | Platform | Default `spf-initial` / `lsa-initial` | Target Timers (`initial/second/max` + `lsa-arrival`) |
|------|----------|---------------------------------------|------------------------------------------------------|
| `r1`, `r3` | SR Linux | `1000 ms` / `5000 ms` | SPF `50/200/5000`, LSA `50/200/5000`, arrival `100 ms` |
| `r2`, `r4` | FRR | `0 ms` / `5000 ms` | SPF `50/200/5000`, LSA `50`, arrival `100 ms` |

## Concepts for this lab

In `ospf-convergence-bfd` you shrank failure detection from `40 s` down to sub-second / `3 s`; for the full five-stage convergence budget, read `ospf-reading-convergence-and-operations`. This lab tunes stages 2 and 4 — **LSA origination**, **LSA arrival**, and **SPF scheduling** — using **exponential throttling**.

### Why legacy RFC 2328 timers bottleneck failover

Fast detection is only step one of convergence: **detection + LSA origination + flooding + SPF calculation + Forwarding Information Base (FIB) update**. Legacy Request for Comments (RFC) 2328 Appendix B defaults (`MinLSInterval = 5000 ms`, `MinLSArrival = 1000 ms`) were written in the 1990s for slow Central Processing Units (CPUs); today they force routers to sit idle for seconds before re-originating a changed LSA or accepting a rapid update.

Setting every timer to `0 ms` is equally dangerous: a faulty optic flapping 50 times per second would flood nonstop LSAs and lock the CPU in back-to-back SPF runs. Modern OSPF solves both problems at once using **three-stage exponential throttling** (`initial-wait`, `second-wait`, `max-wait`):

1. **First event:** fires after **`initial-wait` (`50 ms`)** — fast enough for sub-second convergence on a clean link cut while still batching simultaneous neighbor notifications into one SPF run.
2. **Second rapid event:** waits **`second-wait` (`200 ms`)**.
3. **Continued flapping:** doubles the wait (`400 → 800 → 1600 → 3200 ms`) up to **`max-wait` (`5000 ms`)**, shielding the CPU until the link stabilizes. Once the topology stays quiet past the hold window, the timer automatically resets to `initial-wait` (`50 ms`) so the next clean outage is fast again.

```mermaid
flowchart LR
  A["50 ms<br/>initial-wait"] --> B["200 ms<br/>second-wait"] --> C["400 ms"] --> D["800 ms"] --> E["1600 ms"] --> F["3200 ms"] --> G["5000 ms<br/>max-wait"]
```

The waits are for repeated events while the topology keeps changing: each wait doubles until it reaches the cap, and a quiet period resets the next wait to 50 ms.

### Why `lsa-arrival` must stay below your neighbor's `lsa-second-wait`

The **`lsa-arrival`** timer (`MinLSArrival`) is a receiver-side rate limit: if a neighbor sends two updates for the same LSA faster than your `lsa-arrival` window, your router silently discards the second update! For example, if `r2` sends a second legitimate Router-LSA `200 ms` after the first while `r1` still uses the legacy `1000 ms` `lsa-arrival`, `r1` drops it — forcing `r2` to wait an entire **`5000 ms` (`RxmtInterval`)** before retransmitting! Keeping **`lsa-arrival` (`100 ms`)** equal to or lower than your neighbors' `lsa-second-wait` (`200 ms`) prevents that 5-second stall.

### Reading SR Linux `timers` vs FRR `show ip ospf`

On SR Linux, `info from state ... timers` displays `spf-wait` (`spf-initial-wait`, `spf-second-wait`, `spf-max-wait`), `lsa-generate` (`lsa-initial-wait`, `lsa-second-wait`, `max-lsa-wait`), and `lsa-arrival` in milliseconds. On FRR, `show ip ospf` reports `Initial SPF scheduling delay`, `Minimum hold time`, `Maximum hold time`, `Minimum LSA interval`, and `Minimum LSA arrival`, along with the total `SPF algorithm executed` counter.

## Before you start

- `ospf-convergence-bfd`: fast failure detection with BFD.

## Exponential SPF and LSA throttling

Inspect SR Linux `r1`'s default OSPF timers right now:

```on:r1
info from state network-instance default protocols ospf instance main timers
```

```text
lsa-generate { max-lsa-wait 5000  lsa-initial-wait 5000  lsa-second-wait 5000 }
spf-wait     { spf-max-wait 10000 spf-initial-wait 1000  spf-second-wait 1000 }
lsa-arrival 1000
```

SR Linux waits **5,000 ms (5 seconds)** just to re-originate a changed LSA (`MinLSInterval`) and another **1,000 ms** before running SPF. FRR (`show ip ospf`) starts SPF immediately (`0 ms`), yet still defaults to a **5,000 ms** `LSA minimum interval`.

```mermaid
flowchart LR
  E1["1st change<br/>wait 50 ms"] --> E2["2nd flap<br/>wait 200 ms"] --> E3["3rd flap<br/>wait 400 ms"] --> EM["Storm<br/>cap at 5000 ms"]
```

**Predict.** If a link flaps once cleanly, how long will `r1` wait before originating its updated Router-LSA and running SPF after Task 1? What if the link flaps 10 times in a row?

**Task 1.** Tune SPF and LSA throttle timers across all four routers (`50 / 200 / 5000 ms` SPF wait, `50 ms` initial LSA generation wait, and `100 ms` minimum LSA arrival):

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

All four routers now react to a single topology change in `50 ms` instead of sitting idle for `1,000–5,000 ms`, while automatically backing off to `5,000 ms` if a link flaps continuously. Notice the platform difference: FRR's `timers throttle lsa all 50` sets a fixed minimum LSA generation interval (`50 ms`), whereas SR Linux's `lsa-generate` uses a full three-stage exponential backoff (`50 / 200 / 5000 ms`).

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-convergence-throttling
```

## Security lens

- Without exponential backoff (or if `max-wait` is set too low), a compromised router or flapping access port can flood rapid LSA updates and force every router in the area into a continuous SPF CPU exhaustion attack.
- Notice it: `show ip ospf` (FRR) reports total `SPF algorithm executed` counts — a rapidly climbing counter signals a flap storm or flooding attack.
- Stop it: keep a reasonable `max-wait` (`5000 ms`), keep `lsa-arrival` below `lsa-second-wait`, and mark host-facing interfaces `passive` so user ports cannot trigger OSPF topology churn.

## Further consideration

1. Why should `lsa-arrival` (`100 ms`) always be equal to or smaller than your neighbor's `lsa-second-wait` (`200 ms`)? What happens if a neighbor sends a legitimate second update faster than your `lsa-arrival` window?
2. Even with `50 ms` SPF timers, `r1` and `r4` never update their FIBs at the exact same microsecond after `r1–r2` fails. Explain how a transient micro-loop can form between `r1` and `r3` for a few milliseconds, and how Loop-Free Alternates (LFA) or ordered FIB updates prevent it.

## Reference

- [RFC 2328 Appendix B](https://www.rfc-editor.org/rfc/rfc2328#appendix-B): Original `MinLSInterval` (`5 s`) and `MinLSArrival` (`1 s`) defaults
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `timers spf-wait`, `lsa-generate`, and `lsa-arrival`
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `timers throttle spf`, `timers throttle lsa all`, and `timers lsa min-arrival`
