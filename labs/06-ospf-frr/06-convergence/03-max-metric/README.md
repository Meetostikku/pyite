# Graceful maintenance with stub-router max-metric (RFC 6987)

## Scenario

You now have fast failure detection and tuned timers across the Area 0 diamond, and `r2` (FRRouting (FRR)) is carrying all `h1 ↔ h2` transit traffic along the north path (`cost 20`). You have a maintenance window to upgrade `r2` without dropping packets or losing management access to `r2`'s loopback (`10.255.0.2`). In this lab you put `r2` into Request for Comments (RFC) 6987 stub-router `max-metric` mode so traffic drains cleanly onto the south path (`r1–r3–r4`, `cost 40`).

| Node | Platform | Role | Path cost to `r4`, before / after |
|------|----------|------|--------------------------|
| `r1` | FRR | West edge | north `20` → `65545`; south `40` |
| `r2` | FRR | North primary (draining) | transit links → `65535`; loopback stays `0` |
| `r3` | FRR | South backup (active during drain) | `r1–r3–r4` = `40` |
| `r4` | FRR | East edge | shifts return traffic to `r3` |

## Concepts for this lab

In `ospf-convergence-bfd-frr` and `ospf-convergence-throttling-frr` you optimized unplanned failure recovery; for the full operational toolkit, read `ospf-reading-convergence-and-operations`. This lab adds **make-before-break planned maintenance draining** using **RFC 6987 Stub Router Advertisement (`max-metric`)**.

### How RFC 6987 stub-router `max-metric` works

If you simply shut down `r2`'s interfaces for a software upgrade, packets already in flight drop while `r1` and `r4` detect the link cut and converge. Manually raising costs on every transit link of a core router with 40 interfaces is slow, error-prone, and tedious to roll back.

**RFC 6987** (obsoleting RFC 3137) gives you a single clean maintenance switch: **`max-metric router-lsa administrative`** in FRR (Nokia routers call the same switch `overload`, borrowing the Intermediate System to Intermediate System (IS-IS) term). Because all OSPF adjacencies stay `Full`, `r2` keeps forwarding in-flight packets while neighbors smoothly shift traffic to alternate paths — a **make-before-break** drain that avoids the loss a sudden shutdown causes. When enabled, `r2` re-originates its Open Shortest Path First (OSPF) Type 1 Router Link-State Advertisement (LSA) with:

- Every **transit link** (Point-to-Point and Transit Network) raised to **`65535` (`0xffff`, `MaxLinkMetric`)** — the maximum value of a 16-bit Router-LSA link metric.
- Every **stub link** (including `r2`'s loopback `10.255.0.2/32`) left at its **normal cost (`0`)**.

```mermaid
flowchart LR
  R1["r1"] -- "10" --> R2["r2 (max-metric)<br/>lo stub: cost 0"]
  R2 -- "65535" --> R4["r4"]
  R1 -- "20" --> R3["r3"]
  R3 -- "20" --> R4
```

Step through what changes inside `r2`'s Router-LSA when the switch is turned on:

```show
title: Transit links go to 65535, stub links stay put
text: r2's Router-LSA has two point-to-point links (r1, r4) and three stub links. The operator turns on max-metric router-lsa administrative.
simplifies: The sequence numbers are made up; the r1-side and r4-side floods are shown together.
tables:
  "r2's Router-LSA links":
    columns: [link, type, metric]
    rows:
      - [r1 10.255.0.1, point-to-point, 10]
      - [r4 10.255.0.4, point-to-point, 10]
      - [10.0.1.0/31, stub, 10]
      - [10.0.3.0/31, stub, 10]
      - [10.255.0.2/32, stub, 0]
simulate:
  - caption: r2 rewrites its own Router-LSA. Only the two point-to-point links, the ones other routers cross to go through r2, jump to 65535 (MaxLinkMetric, the largest 16-bit link metric).
    tables: {"r2's Router-LSA links": {set: [[r1 10.255.0.1, point-to-point, 65535], [r4 10.255.0.4, point-to-point, 65535]]}}
    ports: {r2:eth1: {text: max-metric, tone: warn}, r2:eth2: {text: max-metric, tone: warn}}
  - caption: It floods the new copy with a higher sequence number. Nothing else changes; the adjacencies stay Full and r2 keeps forwarding.
    send:
      - from: r2
        to: r1
        label: "LSU · r2 Router-LSA"
        color: "#2b8a3e"
        pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2, Seq: "0x80000007", P2P metric: 65535, Stub metric: unchanged}
        new: [Seq, P2P metric]
        tag: [P2P metric]
      - {from: r2, to: r4, label: "LSU · r2 Router-LSA", color: "#2b8a3e", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, P2P metric: 65535}, tag: [P2P metric]}
  - caption: The stub links, including the loopback 10.255.0.2/32 at cost 0, are left alone.
```

<details class="deeper"><summary>Going deeper: what RFC 6987 actually says, and what it can't do</summary>

RFC 6987 §2 sets two goals: make other routers route around the stub router, and still let them reach the prefixes directly connected to it. It notes that simply flushing the router's Router-LSA would meet the first goal but break the second, because without the LSA no router has a link back to it. So the router keeps its Router-LSA and sets the cost of every **non-stub** link (point-to-point, transit and virtual links, every type but 3) to MaxLinkMetric, `0xffff` (§3). Stub links, such as `r2`'s loopback, keep their cost.

Because `65535` is only a large cost, the router stays usable as a last resort, which the next card shows. RFC 8770 adds a stronger option for OSPFv2, the Router-LSA **H-bit**: an H-bit router must not be used for transit at all, and the bit takes effect only when every router in the area announces support for it. For OSPFv3, RFC 6987 §2.1 points to the Router-LSA's R-bit as a similar control.

The drain moves traffic while `r2` still forwards, so no packets are lost to a dead link. Packets can still be lost for a moment while routers recompute at slightly different times (micro-loops, RFC 5715); this lab's runs show whether any probes were lost here.

</details>

### Why transit drains while management stays reachable — and why `65535` is not `LSInfinity`

Think of putting a *"Local Traffic Only — Through Traffic Use Detour"* sign at the edge of town. From `r1`, any **through** traffic to `r4` via `r2` must cross `r2`'s outgoing `65535` transit link (`10 + 65535 = 65545`), so `r1` shifts `h1 ↔ h2` onto the south path (`20 + 20 = 40`). Meanwhile, Secure Shell (SSH) or ping to `r2`'s own loopback (`10.255.0.2/32`) enters `r2` via `r1`'s cost-`10` link and attaches to `r2`'s stub loopback (`0`) — total cost **`10`**, never touching a `65535` link!

Notice the key distinction from **`LSInfinity` (`0xffffff`, `16,777,215`)** used in 24-bit summary and external LSAs (which marks a prefix unreachable): `MaxLinkMetric` (`65535`) is **still usable as a last resort** if the south path fails during maintenance. Operators also pair this mechanism with boot-time timers (`max-metric router-lsa on-startup` in FRR) so a rebooting core router avoids attracting transit traffic until Border Gateway Protocol (BGP) has finished converging.

Step through the "last resort" case: the south path fails while `r2` is still draining:

```show
title: 65535 is expensive, not unreachable
text: r2 is in max-metric. h1's traffic with destination h2 uses the south path via r3, cost 50.
simplifies: Detection and SPF are compressed into one step.
start:
  ports:
    r2:eth1: {text: max-metric, tone: warn}
simulate:
  - caption: Traffic with destination 192.168.2.10 takes the south path at cost 50, avoiding 65555 through r2.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: The r3–r4 link fails during the maintenance window.
    links: {r3:eth2: down}
  - caption: The only path left crosses r2 at 10 + 65535 + 10 = 65555. That is still a valid metric, so r1 uses it and h1 keeps reaching h2.
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: Had r2 advertised LSInfinity (0xffffff, used only in 24-bit summary and external metrics), the path would count as unreachable. That is why RFC 6987 uses 65535.
```

### Reading `show ip ospf database router` during drain

In `show ip ospf database router 10.255.0.2`, compare the two link types inside `r2`'s Router-LSA: every `Link connected to: another Router (point-to-point)` shows `TOS 0 Metric: 65535`, while `Link connected to: Stub Network` (`10.255.0.2/32`) keeps `TOS 0 Metric: 0`. On `r1`, `show ip route 192.168.2.0/24` confirms the installed next hop shifted to `r3` (`10.0.2.1`), while `show ip route 10.255.0.2/32` still goes straight to `r2` at `metric 10`.

## Before you start

- `ospf-convergence-throttling-frr`: exponential Shortest Path First (SPF) and Link-State Advertisement (LSA) throttling.

## Graceful maintenance with stub-router `max-metric`

<details class="deeper"><summary>Going deeper: RFC 6987 on startup and after BGP</summary>

When a core router reboots, OSPF often converges seconds before Border Gateway Protocol (BGP) finishes receiving its full routing table — causing OSPF to attract transit traffic into a router whose BGP table is still empty (a classic transit black hole). FRR solves this with boot-time stub-router advertisement: `max-metric router-lsa on-startup <seconds>` advertises `65535` automatically for that long after `ospfd` starts, and `max-metric router-lsa on-shutdown <seconds>` drains the router before a planned stop. Other vendors offer similar boot-time options; check their documentation for the exact form.

</details>

Step through what Task 1 will do to `h1`'s traffic for `h2`:

```show
title: "Draining r2 with RFC 6987 max-metric (65535)"
text: "Simulate steps through r2 flooding a Router-LSA with transit metric 65535 and h1 → h2 moving onto the south path (r3). What happens to traffic for r2's own loopback is the Predict below."
simulate:
  - caption: "Before maintenance, h1's traffic with destination address 192.168.2.10 (h2) goes north through r2, the lowest-cost path."
    send:
      - {path: [h1, r1, r2, r4, h2], label: "h1 → h2 (north)", color: "#e8590c"}
  - caption: "max-metric is turned on. r2 re-floods its Router-LSA with every point-to-point transit link at 65535 and its stub links unchanged. The adjacencies stay Full and r2 keeps forwarding."
    send:
      - {from: r2, to: r1, label: "Router-LSA (transit cost 65535)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2, P2P metric: 65535, Stub metric: unchanged}, tag: [P2P metric]}
      - {from: r2, to: r4, label: "Router-LSA (transit cost 65535)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2, P2P metric: 65535, Stub metric: unchanged}, tag: [P2P metric]}
  - caption: "r1 runs SPF. Through r2, h2's subnet now costs 10 + 65535 + 10 = 65555; through r3 it costs 50. The south path wins, and h1's traffic drains off r2 without a single lost packet."
    send:
      - {path: [h1, r1, r3, r4, h2], label: "h1 → h2 drains via r3 (cost 50)", color: "#e8590c"}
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

Because `r2` flooded its new Router-LSA while all adjacencies stayed `Full`, `r1` and `r4` shifted `h1 ↔ h2` onto the south path (`10.0.2.1` / `10.0.4.1`, cost `40` to `r4`) while `r2` kept forwarding, so no traffic was sent into a dead link.

`show ip route 192.168.2.0/24` on `r1` now reads `metric 50` via `10.0.2.1`: the south path's `40` plus `r4`'s `10` for the `h2` subnet. Meanwhile, `r2`'s stub loopback `10.255.0.2/32` stayed at cost `0`, so `r1` reached `r2` directly at total cost `10` (`r1 → r2`). If the south path ever failed during maintenance, `r1` could even still fall back across `r2` at cost `65545` as a last resort.

Step through the drain on `r1`'s routing table, and the rollback:

```show
title: r1 moves transit traffic and keeps r2's loopback
text: The routes r1 installs before Task 1, during the drain, and after you remove max-metric.
simplifies: Only two of r1's routes are shown; the rollback step uses no max-metric router-lsa administrative.
tables:
  "r1 routes":
    columns: [prefix, next hop, metric]
    rows:
      - [192.168.2.0/24, "10.0.1.1 (r2)", 30]
      - [10.255.0.2/32, "10.0.1.1 (r2)", 10]
simulate:
  - caption: Before Task 1, h1's traffic with destination h2 goes north through r2, cost 20 to r4 plus 10 for the h2 subnet.
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: r2's new Router-LSA arrives with 65535 on its transit links. r1 runs SPF, the south path wins at 40, and the h2 route moves to r3 at metric 50.
    send: [{from: r2, to: r1, label: "LSU · P2P 65535", color: "#2b8a3e", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, P2P metric: 65535}, tag: [P2P metric]}]
    tables: {"r1 routes": {set: [[192.168.2.0/24, "10.0.2.1 (r3)", 50]]}}
    ports: {r2:eth1: {text: max-metric, tone: warn}}
  - caption: Traffic with destination r2's loopback still takes the direct r1–r2 link, at metric 10. It ends at r2, so it never crosses a 65535 link.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {path: [h1, r1, r2], label: "dst 10.255.0.2", color: "#1c7ed6", at: 0.3}
  - caption: Maintenance over, the operator removes max-metric. r2 re-floods its Router-LSA with normal costs and the h2 route moves back north.
    send: [{from: r2, to: r1, label: "LSU · P2P 10", color: "#2b8a3e", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, P2P metric: 10}, new: [P2P metric], tag: [P2P metric]}]
    tables: {"r1 routes": {set: [[192.168.2.0/24, "10.0.1.1 (r2)", 30]]}}
    ports: {r2:eth1: null}
```

```quiz
question: "While `r2` is in `max-metric`, why does `h1` still reach `r2`'s loopback at metric 10?"
choices:
  - text: "The loopback is a stub link that keeps its normal cost, and the path to it crosses only r1's cost-10 link"
    correct: true
    why: "RFC 6987 raises only transit links. Traffic that ends at r2 never leaves r2 on a 65535 link."
  - text: "max-metric doesn't apply to directly connected neighbors"
    why: "r1 sees r2's transit links at 65535 too; it just doesn't need them to reach a prefix that ends at r2."
  - text: "Ping uses ICMP, which ignores OSPF costs"
    why: "ICMP is forwarded like any IP packet using the routing table OSPF built."
```

```quiz
question: "Why is a drain with `max-metric` lossless, while shutting `r2`'s interfaces is not?"
choices:
  - text: "max-metric slows the drain so no packet is in flight"
    why: "It doesn't slow anything; it changes costs while r2 keeps forwarding."
  - text: "The adjacencies stay Full, so r2 keeps forwarding until everyone has moved to the south path"
    correct: true
    why: "Make-before-break: the new path is installed while the old one still works. A shutdown breaks the old path first."
  - text: "Neighbors buffer packets for r2 during the change"
    why: "Routers don't buffer for a neighbor; r2 simply keeps forwarding because nothing went down."
```

```quiz
question: "During the drain the `r3`–`r4` link also fails. What does `r1` do with traffic for `h2`?"
choices:
  - text: "Drops it, because 65535 means unreachable"
    why: "That's LSInfinity (0xffffff) in summary and external LSAs. MaxLinkMetric 65535 is a usable cost."
  - text: "Sends it through r2 at cost 65555 as a last resort"
    correct: true
    why: "The 65535 path is expensive but valid, so it is used when nothing better exists."
  - text: "Waits for r2 to leave max-metric"
    why: "OSPF never waits for a mode change; SPF simply picks the best path that exists now."
```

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
- [RFC 6987 §2–§3](https://www.rfc-editor.org/rfc/rfc6987#section-2): non-stub links at MaxLinkMetric; OSPFv3 R-bit alternative
- [RFC 8770](https://www.rfc-editor.org/rfc/rfc8770): Host Router (H-bit) support for OSPFv2
- [RFC 5715](https://www.rfc-editor.org/rfc/rfc5715): micro-loops during convergence
