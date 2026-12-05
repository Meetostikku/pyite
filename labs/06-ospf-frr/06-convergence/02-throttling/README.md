# Exponential SPF and LSA throttling

## Scenario

In the last lab you bound Bidirectional Forwarding Detection (BFD) to Open Shortest Path First (OSPF) on the north path so link cuts are detected quickly. Yet fast detection is wasted if routers still sit on legacy 1–5 second **Link-State Advertisement (LSA)** origination and **Shortest Path First (SPF)** scheduling delays. In this lab you tune three-stage exponential SPF throttling and LSA pacing on all four FRRouting (FRR) routers.

| Node | Platform | Default SPF delay / LSA minimum interval | Target Timers |
|------|----------|------------------------------------------|---------------|
| `r1`–`r4` | FRR | `0 ms` (hold `50`, max `5000`) / `5000 ms` | SPF `50/200/5000`, LSA `50`, arrival `100 ms` |

## Concepts for this lab

In `ospf-convergence-bfd-frr` you shrank failure detection from `40 s` down to under a second; for the full five-stage convergence budget, read `ospf-reading-convergence-and-operations`. This lab tunes stages 2 and 4 — **LSA origination**, **LSA arrival**, and **SPF scheduling** — using **exponential throttling**.

### Why legacy RFC 2328 timers bottleneck failover

Fast detection is only step one of convergence: **detection + LSA origination + flooding + SPF calculation + Forwarding Information Base (FIB) update**. Legacy Request for Comments (RFC) 2328 Appendix B defaults (`MinLSInterval = 5000 ms`, `MinLSArrival = 1000 ms`) were written in the 1990s for slow Central Processing Units (CPUs); today they force routers to sit idle for seconds before re-originating a changed LSA or accepting a rapid update.

Setting every timer to `0 ms` is equally dangerous: a faulty optic flapping 50 times per second would flood nonstop LSAs and lock the CPU in back-to-back SPF runs. Modern OSPF solves both problems at once using **three-stage exponential throttling** (`initial-wait`, `second-wait`, `max-wait`). In FRR the three numbers of `timers throttle spf <delay> <initial-hold> <max-hold>` play those roles for SPF:

1. **First event:** SPF runs after **`delay` (`50 ms`)**: fast enough for sub-second convergence on a clean link cut while still batching simultaneous neighbor notifications into one SPF run.
2. **Second rapid event:** waits **`initial-hold` (`200 ms`)**.
3. **Continued flapping:** doubles the wait (`400 → 800 → 1600 → 3200 ms`) up to **`max-hold` (`5000 ms`)**, shielding the CPU until the link stabilizes. Once the topology stays quiet past the hold window, the timer automatically resets to `delay` (`50 ms`) so the next clean outage is fast again.

For LSA origination FRR uses one fixed number instead of a backoff: `timers throttle lsa all <ms>` is the minimum time between two originations of the same LSA (`MinLSInterval`), and `timers lsa min-arrival <ms>` is the receive-side limit (`MinLSArrival`).

```mermaid
flowchart LR
  A["50 ms<br/>delay"] --> B["200 ms<br/>initial-hold"] --> C["400 ms"] --> D["800 ms"] --> E["1600 ms"] --> F["3200 ms"] --> G["5000 ms<br/>max-hold"]
```

The waits are for repeated SPF triggers while the topology keeps changing: each wait doubles until it reaches the cap, and a quiet period resets the next wait to 50 ms.

### Why the arrival limit must stay below your neighbor's origination interval

The **`min-arrival`** timer (`MinLSArrival`) is a receiver-side rate limit: if a neighbor sends two updates for the same LSA faster than your arrival window, your router discards the second update! For example, if `r2` sends a second legitimate Router-LSA `200 ms` after the first while `r1` still uses the legacy `1000 ms` arrival limit, `r1` drops it, and `r1` keeps the stale copy until `r2` retransmits after its **`RxmtInterval` (`5 s`)**. Keeping **`min-arrival` (`100 ms`)** at or below the fastest rate your neighbors originate the same LSA prevents that 5-second stall. (FRR's own origination interval here is `50 ms`; two changes that close together are batched by the SPF delay anyway.)

### Reading `show ip ospf` timers on FRR

`show ip ospf` reports the SPF throttle as `Initial SPF scheduling delay` (the `delay`), `Minimum hold time between consecutive SPFs` (the `initial-hold`), `Maximum hold time between consecutive SPFs` (the `max-hold`), and `Hold time multiplier is currently N` (how far the backoff has doubled right now; `1` or `2` when quiet). `LSA minimum interval` and `LSA minimum arrival` are the two LSA timers. `SPF algorithm last executed ... ago` and `Last SPF duration` show when SPF last ran and how long it took (microseconds on a lab this size).

## Before you start

- `ospf-convergence-bfd-frr`: fast failure detection with BFD.

## Exponential SPF and LSA throttling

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

FRR starts SPF immediately (`0 ms` delay) but then holds off further runs, and it will not re-originate the same LSA more often than every **5,000 ms** (`MinLSInterval` from Request for Comments (RFC) 2328 Appendix B). It also ignores a new copy of an LSA that arrives within **1,000 ms** of the last (`MinLSArrival`). Other implementations pick other defaults (Nokia waits `1000 ms` before SPF; Cisco throttles SPF and LSAs exponentially), so mixed networks converge unevenly until you align them.

```mermaid
flowchart LR
  E1["1st change<br/>wait 50 ms"] --> E2["2nd flap<br/>wait 200 ms"] --> E3["3rd flap<br/>wait 400 ms"] --> EM["Storm<br/>cap at 5000 ms"]
```

**Predict.** If a link flaps once cleanly, how long will `r1` wait before running SPF after Task 1? What if the link flaps 10 times in a row?

**Task 1.** Tune SPF and LSA timers on all four routers (`50 / 200 / 5000 ms` SPF throttle, `50 ms` minimum LSA interval, and `100 ms` minimum LSA arrival). The commands are the same on every router:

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

All four routers now re-originate a changed LSA after `50 ms` instead of waiting up to `5,000 ms`, accept a fresh copy of an LSA after `100 ms` instead of `1,000 ms`, and still back off SPF to `5,000 ms` if a link flaps continuously. `show ip ospf` on `r1` now reports `Initial SPF scheduling delay 50`, `Minimum hold time ... 200`, `LSA minimum interval 50 msecs` and `LSA minimum arrival 100 msecs`.

Notice what FRR does and doesn't throttle: `timers throttle spf` is a real three-stage exponential backoff (`50 / 200 / 5000 ms`), but `timers throttle lsa all 50` sets one fixed minimum interval between two originations of the same LSA. Some vendors back off LSA generation exponentially too (Nokia's `lsa-generate 50 200 5000`, in the vendor tabs); in FRR the SPF backoff is what protects the CPU during a flap storm.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-convergence-throttling-frr
```

## Security lens

- Without exponential backoff (or if `max-wait` is set too low), a compromised router or flapping access port can flood rapid LSA updates and force every router in the area into a continuous SPF CPU exhaustion attack.
- Notice it: `show ip ospf` reports total `SPF algorithm executed` counts — a rapidly climbing counter signals a flap storm or flooding attack.
- Stop it: keep a reasonable SPF `max-wait` (`5000 ms`), keep `timers lsa min-arrival` short (`100 ms`) so a real failover update is never ignored for long, and mark host-facing interfaces `passive` so user ports cannot trigger OSPF topology churn.

## Further consideration

1. Here a neighbor may re-originate an LSA every `50 ms` (`timers throttle lsa all 50`), but each router ignores a new copy that arrives within `100 ms` of the last (`timers lsa min-arrival 100`). What happens to a legitimate second update that arrives inside that window, and how long until RFC 2328's retransmission delivers it anyway?
2. Even with `50 ms` SPF timers, `r1` and `r4` never update their FIBs at the exact same microsecond after `r1–r2` fails. Explain how a transient micro-loop can form between `r1` and `r3` for a few milliseconds, and how Loop-Free Alternates (LFA) or ordered FIB updates prevent it.

## Reference

- [RFC 2328 Appendix B](https://www.rfc-editor.org/rfc/rfc2328#appendix-B): Original `MinLSInterval` (`5 s`) and `MinLSArrival` (`1 s`) defaults
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `timers throttle spf`, `timers throttle lsa all`, and `timers lsa min-arrival`
