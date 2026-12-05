# Graceful maintenance with stub-router max-metric (RFC 6987)

## Scenario

You now have fast failure detection and tuned timers across the Area 0 diamond, and `r2` (FRRouting (FRR)) is carrying all `h1 ↔ h2` transit traffic along the north path (`cost 20`). You have a maintenance window to upgrade `r2` without dropping packets or losing management access to `r2`'s loopback (`10.255.0.2`). In this lab you put `r2` into Request for Comments (RFC) 6987 stub-router `max-metric` mode so traffic drains cleanly onto the south path (`r1–r3–r4`, `cost 40`).

| Node | Platform | Role | Path Cost Before / After |
|------|----------|------|--------------------------|
| `r1` | FRR | West edge | north `20` → `65545`; south `40` |
| `r2` | FRR | North primary (draining) | transit links → `65535`; loopback stays `0` |
| `r3` | FRR | South backup (active during drain) | `r1–r3–r4` = `40` |
| `r4` | FRR | East edge | shifts return traffic to `r3` |

## Concepts for this lab

In `ospf-convergence-bfd-frr` and `ospf-convergence-throttling-frr` you optimized unplanned failure recovery; for the full operational toolkit, read `ospf-reading-convergence-and-operations`. This lab adds **make-before-break planned maintenance draining** using **RFC 6987 Stub Router Advertisement (`max-metric`)**.

### How RFC 6987 stub-router `max-metric` works

If you simply shut down `r2`'s interfaces for a software upgrade, packets already in flight drop while `r1` and `r4` detect the link cut and converge. Manually raising costs on every transit link of a core router with 40 interfaces is slow, error-prone, and tedious to roll back.

**RFC 6987** (obsoleting RFC 3137) gives you a single clean maintenance switch: **`max-metric router-lsa administrative`** in FRR (Nokia routers call the same switch `overload`, borrowing the Intermediate System to Intermediate System (IS-IS) term). Because all OSPF adjacencies stay `Full`, `r2` keeps forwarding in-flight packets while neighbors smoothly shift traffic to alternate paths — a **make-before-break** drain with zero packet loss. When enabled, `r2` re-originates its Open Shortest Path First (OSPF) Type 1 Router Link-State Advertisement (LSA) with:

- Every **transit link** (Point-to-Point and Transit Network) raised to **`65535` (`0xffff`, `MaxLinkMetric`)** — the maximum value of a 16-bit Router-LSA link metric.
- Every **stub link** (including `r2`'s loopback `10.255.0.2/32`) left at its **normal cost (`0`)**.

```mermaid
flowchart LR
  R1["r1"] -- "10" --> R2["r2 (max-metric)<br/>lo stub: cost 0"]
  R2 -- "65535" --> R4["r4"]
  R1 -- "20" --> R3["r3"]
  R3 -- "20" --> R4
```

### Why transit drains while management stays reachable — and why `65535` is not `LSInfinity`

Think of putting a *"Local Traffic Only — Through Traffic Use Detour"* sign at the edge of town. From `r1`, any **through** traffic to `r4` via `r2` must cross `r2`'s outgoing `65535` transit link (`10 + 65535 = 65545`), so `r1` shifts `h1 ↔ h2` onto the south path (`20 + 20 = 40`). Meanwhile, Secure Shell (SSH) or ping to `r2`'s own loopback (`10.255.0.2/32`) enters `r2` via `r1`'s cost-`10` link and attaches to `r2`'s stub loopback (`0`) — total cost **`10`**, never touching a `65535` link!

Notice the key distinction from **`LSInfinity` (`0xffffff`, `16,777,215`)** used in 24-bit summary and external LSAs (which marks a prefix unreachable): `MaxLinkMetric` (`65535`) is **still usable as a last resort** if the south path fails during maintenance. Operators also pair this mechanism with boot-time timers (`max-metric router-lsa on-startup` in FRR) so a rebooting core router avoids attracting transit traffic until Border Gateway Protocol (BGP) has finished converging.

### Reading `show ip ospf database router` during drain

In `show ip ospf database router 10.255.0.2`, compare the two link types inside `r2`'s Router-LSA: every `Link connected to: another Router (point-to-point)` shows `TOS 0 Metric: 65535`, while `Link connected to: Stub Network` (`10.255.0.2/32`) keeps `TOS 0 Metric: 0`. On `r1`, `show ip route 192.168.2.0/24` confirms the installed next hop shifted to `r3` (`10.0.2.1`), while `show ip route 10.255.0.2/32` still goes straight to `r2` at `metric 10`.

## Before you start

- `ospf-convergence-throttling-frr`: exponential Shortest Path First (SPF) and Link-State Advertisement (LSA) throttling.

## Graceful maintenance with stub-router `max-metric`

<details class="deeper"><summary>Going deeper: RFC 6987 on startup and after BGP</summary>

When a core router reboots, OSPF often converges seconds before Border Gateway Protocol (BGP) finishes receiving its full routing table — causing OSPF to attract transit traffic into a router whose BGP table is still empty (a classic transit black hole). FRR solves this with boot-time stub-router advertisement: `max-metric router-lsa on-startup <seconds>` advertises `65535` automatically for that long after `ospfd` starts, and `max-metric router-lsa on-shutdown <seconds>` drains the router before a planned stop. Other vendors offer the same (Cisco `max-metric router-lsa on-startup wait-for-bgp`, Nokia `overload-on-boot`).

</details>

```show
title: "Draining r2 with RFC 6987 max-metric (65535)"
text: "Simulate shows r2 flooding a Router-LSA with transit metric 65535, draining h1 → h2 cleanly onto the south path (r3) while r2's loopback remains reachable."
simulate:
  - {from: r2, to: r1, label: "Router-LSA (transit cost 65535)", at: 0, color: "#2b8a3e"}
  - {from: r2, to: r4, label: "Router-LSA (transit cost 65535)", at: 0.05, color: "#2b8a3e"}
  - {path: [h1, r1, r3, r4, h2], label: "h1 → h2 drains via r3 (cost 40)", at: 1.3, color: "#e8590c"}
  - {path: [h1, r1, r2], label: "SSH/ping to r2 lo still works!", at: 2.5, color: "#1c7ed6"}
```

**Predict.** When `r2` advertises transit links at cost `65535`, `r1`'s cost to `r4` via `r2` becomes `10 + 65535 = 65545`, versus `40` via `r3`. Will `h1` still be able to ping `r2`'s loopback `10.255.0.2`?

**Task 1.** Put `r2` into RFC 6987 administrative stub-router mode:

```on:r2
configure terminal
router ospf
 max-metric router-lsa administrative
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     max-metric router-lsa
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: /configure router "Base" ospf 0 overload
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

Inspect `r2`'s Router-LSA on `r4`, check `r1`'s route to `192.168.2.0/24`, and test both `h1 → h2` and `h1 → 10.255.0.2`:

```on:r4
show ip ospf database router 10.255.0.2
```

```on:r1
show ip route 192.168.2.0/24
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
ping -c 2 10.255.0.2
```

In `show ip ospf database router 10.255.0.2`, notice `65535` on both point-to-point transit links while the stub links keep their normal cost:

```text
   Number of Links: 5

    Link connected to: another Router (point-to-point)
     (Link ID) Neighboring Router ID: 10.255.0.1
     (Link Data) Router Interface address: 10.0.1.1
      Number of TOS metrics: 0
       TOS 0 Metric: 65535

    Link connected to: Stub Network
     (Link ID) Net: 10.0.1.0
     (Link Data) Network Mask: 255.255.255.254
      Number of TOS metrics: 0
       TOS 0 Metric: 10

    Link connected to: another Router (point-to-point)
     (Link ID) Neighboring Router ID: 10.255.0.4
     (Link Data) Router Interface address: 10.0.3.0
      Number of TOS metrics: 0
       TOS 0 Metric: 65535

    Link connected to: Stub Network
     (Link ID) Net: 10.0.3.0
     (Link Data) Network Mask: 255.255.255.254
      Number of TOS metrics: 0
       TOS 0 Metric: 10

    Link connected to: Stub Network
     (Link ID) Net: 10.255.0.2
     (Link Data) Network Mask: 255.255.255.255
      Number of TOS metrics: 0
       TOS 0 Metric: 0
```

Run **Traceroute h1 → h2** and **Ping h1 → r2 loopback (10.255.0.2)** in the **Tests** panel.

### What happened

Because `r2` flooded its new Router-LSA while all adjacencies stayed `Full`, `r1` and `r4` shifted `h1 ↔ h2` onto the south path (`10.0.2.1` / `10.0.4.1`, cost `40` to `r4`) seamlessly with zero dropped packets.

`show ip route 192.168.2.0/24` on `r1` now reads `metric 50` via `10.0.2.1`: the south path's `40` plus `r4`'s `10` for the `h2` subnet. Meanwhile, `r2`'s stub loopback `10.255.0.2/32` stayed at cost `0`, so `r1` reached `r2` directly at total cost `10` (`r1 → r2`). If the south path ever failed during maintenance, `r1` could even still fall back across `r2` at cost `65545` as a last resort.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-convergence-max-metric-frr
```

## Security lens

- Leaving `max-metric` enabled by mistake after maintenance — or an attacker enabling it on primary core nodes — forces all traffic onto smaller backup paths, causing congestion or bypassing security inspection appliances placed on the primary path.
- Notice it: `show ip ospf database router 10.255.0.2` shows `TOS 0 Metric: 65535` on transit links.
- Stop it: restrict router configuration privileges, audit active `max-metric` / `overload` states in monitoring, and verify traffic returns to primary paths at the end of every maintenance window.

## Further consideration

1. Why does RFC 6987 use 16-bit `MaxLinkMetric` (`65535`) for transit links instead of simply removing the transit links from the Router-LSA?
2. How does `max-metric router-lsa on-startup` prevent a BGP transit black hole after a core router reboots?

## Reference

- [RFC 6987](https://www.rfc-editor.org/rfc/rfc6987): OSPF Stub Router Advertisement (`0xffff` / `65535` transit link metric)
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `max-metric router-lsa`
