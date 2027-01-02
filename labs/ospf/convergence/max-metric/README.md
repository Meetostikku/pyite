# Graceful maintenance with stub-router max-metric (RFC 6987)

## Introduction

**Convergence in brief.** When a router leaves the network, Open Shortest Path First (OSPF) notices,
floods the change and moves traffic to other paths, but packets in flight are lost while that
happens. The first lab of this series, `ospf-convergence-bfd`, measures that, and
`ospf-adjacencies-hellos` tells OSPF's story.

**The problem: maintenance should not look like a failure.** If you simply switch off a router for
an upgrade, the network treats it as a failure and loses traffic until it converges. It is better to
move the traffic away first, while the router still forwards, and only then take it down. A **stub
router** advertises its links in its Link-State Advertisement (LSA) at the largest cost, so other routers stop sending transit traffic
through it, but can still reach the router itself.

**Where it came from: maintenance wasn't the only reason.** The first version of this idea, Request for Comments (RFC) 3137 in 2001, starts its list with a router in trouble: one with a very high processor load, or too little memory to hold every LSA. Graceful introduction and removal comes next ([RFC 3137 §1](https://www.rfc-editor.org/rfc/rfc3137.html#section-1)).

**Where this lab fits.** This is the third of four labs in the convergence series, after `bfd` and
`throttling`. It drains `r2` before an upgrade. The last lab of the series, `graceful-restart`,
covers the case where only the routing software restarts.

## Before you start

<!-- only: srl -->
- `ospf-convergence-throttling`: how a router times its Shortest Path First (SPF) runs and its new Link-State Advertisements (LSAs) after a change.
<!-- /only -->
<!-- only: frr -->
- `ospf-convergence-throttling-frr`: how a router times its Shortest Path First (SPF) runs and its new Link-State Advertisements (LSAs) after a change.
<!-- /only -->
- From the earlier labs on the Open Shortest Path First (OSPF) database: what a Router-LSA lists, and how SPF adds up link costs.

## Scenario

You now have fast failure detection and tuned timers across the Area 0 diamond. `r2` (FRRouting (FRR)) carries all `h1 ↔ h2` transit traffic along the north path (`cost 20`).

You have a maintenance window to upgrade `r2`. You must not drop packets, and you must not lose management access to `r2`'s loopback (`10.255.0.2`). In this lab you put `r2` into Request for Comments (RFC) 6987 stub-router `max-metric` mode. Traffic then drains cleanly onto the south path (`r1–r3–r4`, `cost 40`).

| Node | Platform | Role | Path cost to `r4`, before / after |
|------|----------|------|--------------------------|
<!-- only: srl -->
| `r1` | Nokia SR Linux | West edge | north `20` → `65545`; south `40` |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | West edge | north `20` → `65545`; south `40` |
<!-- /only -->
| `r2` | FRR | North primary (draining) | transit links → `65535`; loopback stays `0` |
<!-- only: srl -->
| `r3` | Nokia SR Linux | South backup (active during drain) | `r1–r3–r4` = `40` |
<!-- /only -->
<!-- only: frr -->
| `r3` | FRR | South backup (active during drain) | `r1–r3–r4` = `40` |
<!-- /only -->
| `r4` | FRR | East edge | shifts return traffic to `r3` |

## Concepts for this lab

<!-- only: srl -->
In `ospf-convergence-bfd` and `ospf-convergence-throttling` you sped up recovery from *unplanned* failures. This lab is about *planned* maintenance: draining a router make-before-break with **RFC 6987 Stub Router Advertisement (`max-metric`)**. For the full operational toolkit, read `ospf-reading-convergence-and-operations`.
<!-- /only -->
<!-- only: frr -->
In `ospf-convergence-bfd-frr` and `ospf-convergence-throttling-frr` you sped up recovery from *unplanned* failures. This lab is about *planned* maintenance: draining a router make-before-break with **RFC 6987 Stub Router Advertisement (`max-metric`)**. For the full operational toolkit, read `ospf-reading-convergence-and-operations`.
<!-- /only -->

### How RFC 6987 stub-router `max-metric` works

Say you simply shut down `r2`'s interfaces for a software upgrade. Packets already in flight drop while `r1` and `r4` detect the link cut and converge. You could raise the cost on every transit link by hand instead. On a core router with 40 interfaces that is slow, error-prone and tedious to roll back.

<!-- only: srl -->
**RFC 6987** (obsoleting RFC 3137) gives you a single clean maintenance switch: **`max-metric router-lsa administrative`** on FRR, or **`overload active`** on SR Linux.
<!-- /only -->
<!-- only: frr -->
**RFC 6987** (obsoleting RFC 3137) gives you a single clean maintenance switch: **`max-metric router-lsa administrative`** in FRR. Nokia routers call the same switch `overload`, borrowing the Intermediate System to Intermediate System (IS-IS) term.
<!-- /only -->

All Open Shortest Path First (OSPF) adjacencies stay `Full`. So `r2` keeps forwarding in-flight packets while its neighbors shift traffic to other paths. The new path is ready before the old one goes away: a **make-before-break** drain, without the loss a sudden shutdown causes.

When the switch is on, `r2` re-originates its OSPF Type 1 Router-LSA with:

- Every **transit link** (Point-to-Point and Transit Network; the RFC says every non-stub link, so virtual links too) raised to **`65535` (`0xffff`, `MaxLinkMetric`)**. That is the largest value a 16-bit Router-LSA link metric can hold.
- Every **stub link** (including `r2`'s loopback `10.255.0.2/32`) left at its **normal cost (`0`)**.

```mermaid
flowchart LR
  R1["r1"] -- "10" --> R2["r2 (max-metric)<br/>lo stub: cost 0"]
  R2 -- "65535" --> R4["r4"]
  R1 -- "20" --> R3["r3"]
  R3 -- "20" --> R4
```

Step through what changes inside `r2`'s Router-LSA when the switch is turned on:

<!-- only: srl -->
```show
title: Transit links go to 65535, stub links stay put
text: "r2's Router-LSA read on r4 before and after Task 1 turns on max-metric router-lsa administrative, then the effect on r1's routes."
simplifies: "FRR's TOS lines are left out of each link, and SR Linux's route rows keep only the prefix, owner, active, metric, preference and next-hop columns."
scene: {type: terminal, host: "r4, r2 (FRR) and r1 (SR Linux)", prompt: "#", from: "ospf-convergence-max-metric before and after Task 1 (throwaway run, Dec 21)"}
simulate:
  - caption: "Before: r2's Router-LSA has sequence 80000005 and five links. The point-to-point link to r1 costs 10."
    run:
      cmd: show ip ospf database router 10.255.0.2
      out: |2
          LS Seq Number: 80000005
          Length: 84
           Number of Links: 5
            Link connected to: another Router (point-to-point)
             (Link ID) Neighboring Router ID: 10.255.0.1
               TOS 0 Metric: 10
      hl: {"80000005": info, "TOS 0 Metric: 10": ok}
  - caption: "After Task 1: a new copy, 80000006, same length. The link to r1 now costs 65535, the largest a 16-bit link metric can hold."
    run:
      cmd: show ip ospf database router 10.255.0.2
      out: |2
          LS Seq Number: 80000006
          Length: 84
            Link connected to: another Router (point-to-point)
             (Link ID) Neighboring Router ID: 10.255.0.1
               TOS 0 Metric: 65535
      hl: {"80000006": info, "65535": warn}
  - caption: "The other point-to-point link, to r4, goes to 65535 too. Those two are the links other routers would cross to go through r2."
    run:
      cmd: ""
      out: |2
            Link connected to: another Router (point-to-point)
             (Link ID) Neighboring Router ID: 10.255.0.4
               TOS 0 Metric: 65535
      hl: {"65535": warn}
  - caption: "The stub links keep their costs: the /31 subnets at 10 and r2's own loopback, 10.255.0.2/32, at 0. Reaching r2 itself costs the same as before."
    run:
      cmd: ""
      out: |2
            Link connected to: Stub Network
             (Link ID) Net: 10.255.0.2
               TOS 0 Metric: 0
            Link connected to: Stub Network
             (Link ID) Net: 10.0.1.0
               TOS 0 Metric: 10
      hl: {"Metric: 0": ok, "Metric: 10": ok}
  - caption: "r2 itself says why: it is originating a stub (maximum-distance) Router-LSA, switched on by hand and kept until switched off."
    run:
      cmd: show ip ospf
      out: |2
            Originating stub / maximum-distance Router-LSA
              Administratively activated (indefinitely)
            Number of fully adjacent neighbors in this area: 2
      hl: {"Originating stub / maximum-distance Router-LSA": warn, "fully adjacent neighbors in this area: 2": ok}
  - caption: "On r1, before Task 1: the route to h2's LAN, 192.168.2.0/24, ran through r2 (10.0.1.1) at metric 30."
    run:
      cmd: show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
      out: |
        | 192.168.2.0/24 | ospfv2 | True | 30 | 10 | 10.0.1.1 | ethernet-1/2.0 |
      hl: {"10.0.1.1": muted}
  - caption: "After: the same route runs through r3 (10.0.2.1) at metric 50. Through r2 it would now cost more than 65535, so r1 takes the longer way round."
    run:
      cmd: show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
      out: |
        | 192.168.2.0/24 | ospfv2 | True | 50 | 10 | 10.0.2.1 | ethernet-1/3.0 |
      hl: {"50 | 10 | 10.0.2.1": ok}
  - caption: "And r2's own loopback is still reached directly through r2, at metric 10: drained for transit, not gone."
    run:
      cmd: show network-instance default route-table ipv4-unicast prefix 10.255.0.2/32
      out: |
        | 10.255.0.2/32 | ospfv2 | True | 10 | 10 | 10.0.1.1 | ethernet-1/2.0 |
      hl: {"10.255.0.2/32": ok}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Transit links go to 65535, stub links stay put
text: r2's Router-LSA has two point-to-point links (r1, r4) and three stub links. The operator turns on max-metric router-lsa administrative.
simplifies: The r1-side and r4-side floods are shown together; the sequence number is from one run.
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
  - caption: It floods the new copy with the next sequence number (0x80000007 became 0x80000008 in one run). Nothing else changes; the adjacencies stay Full and r2 keeps forwarding.
    send:
      - from: r2
        to: r1
        label: "LSU · r2 Router-LSA"
        color: "#2b8a3e"
        pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2, Seq: "0x80000008", P2P metric: 65535, Stub metric: unchanged}
        new: [Seq, P2P metric]
        tag: [P2P metric]
      - {from: r2, to: r4, label: "LSU · r2 Router-LSA", color: "#2b8a3e", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, P2P metric: 65535}, tag: [P2P metric]}
  - caption: The stub links, including the loopback 10.255.0.2/32 at cost 0, are left alone.
```
<!-- /only -->

<!-- only: srl -->
Each of those links is a 12-byte record inside the Router-LSA (RFC 2328 §A.4.2). Here is the record for the link to `r1`, decoded from the Link State Update (LSU) `r2` sent in one run of this lab. Only the last two bytes changed:
<!-- /only -->
<!-- only: frr -->
Each of those links is a 12-byte record inside the Router-LSA (RFC 2328 §A.4.2). Here is the record for the link to `r1`, decoded from the Link State Update (LSU) `r2` sent in one run. Only the last two bytes changed:
<!-- /only -->

```figure
type: header
title: One link record in r2's Router-LSA during the drain
note: "Layout from RFC 2328 A.4.2."
fields:
  - {name: Link ID, bits: 32, value: 10.255.0.1, about: "For a point-to-point link: the neighbor's Router ID"}
  - {name: Link Data, bits: 32, value: 10.0.1.1, about: "For a point-to-point link: r2's own interface address"}
  - {name: Type, bits: 8, value: 1, about: "1 point-to-point, 2 transit network, 3 stub network, 4 virtual link"}
  - {name: "# TOS", bits: 8, value: 0, short: TOS, about: "Number of extra Type of Service metrics: always 0 today"}
  - {name: Metric, bits: 16, value: "0xffff (65535)", highlight: true, about: "The link's cost; MaxLinkMetric during the drain, 10 before it"}
```

The metric field is 16 bits, so `0xffff` is the largest cost a router link can carry. The `Type` byte is what RFC 6987 keys on. Every record whose type is not `3` (stub) gets `0xffff`. The type-3 records for the two `/31`s and the loopback keep `10`, `10` and `0`.

**The drain needs a second path.** RFC 3137, the first version of this idea, warns that the method gives real benefits only where the network has some redundancy ([RFC 3137 §1](https://www.rfc-editor.org/rfc/rfc3137.html#section-1)). In this lab, the path through the other router is that redundancy.

<details class="deeper"><summary>Going deeper: what RFC 6987 actually says, and what it can't do</summary>

RFC 6987 §2 sets two goals: make other routers route around the stub router, and still let them reach the prefixes directly connected to it. It notes that simply flushing the router's Router-LSA would meet the first goal but break the second, because without the LSA no router has a link back to it. So the router keeps its Router-LSA and sets the cost of every **non-stub** link (point-to-point, transit and virtual links, every type but 3) to MaxLinkMetric, `0xffff` (§3). Stub links, such as `r2`'s loopback, keep their cost.

Because `65535` is only a large cost, the router stays usable as a last resort, which the next card shows. RFC 8770 adds a stronger option for OSPFv2, the Router-LSA **H-bit**: an H-bit router must not be used for transit at all, and the bit takes effect only when every router in the area announces support for it. For OSPFv3, RFC 6987 §2.1 points to the Router-LSA's R-bit as a similar control.

The drain moves traffic while `r2` still forwards, so no packets are lost to a dead link. Packets can still be lost for a moment while routers recompute at slightly different times (micro-loops, RFC 5715); in one run of this lab a ping at five packets a second lost none of its packets across the drain (Task 1).

Two more details from the RFCs. First, very old OSPF routers (RFC 1247) discarded link records with cost `0xffff` instead of using them; RFC 6987 §4 notes that mixing them with modern ones causes no loops, only a difference in the last-resort case. Second, `0xffff` does nothing for a stub router's own **Type 2** external routes, because a Type 2 external metric counts before the path cost. RFC 8770 §6 therefore updates RFC 6987: a stub router advertises the Type 2 metric of its self-originated external LSAs as `LSInfinity - 1`.

</details>

### Why transit drains while management stays reachable, and why `65535` is not `LSInfinity`

Think of a *"Local Traffic Only: Through Traffic Use Detour"* sign at the edge of town. Through traffic takes the detour; traffic for the town itself still drives in.

- **Through traffic.** From `r1`, any traffic to `r4` via `r2` must leave `r2` on a `65535` transit link (`10 + 65535 = 65545`). So `r1` shifts `h1 ↔ h2` onto the south path (`20 + 20 = 40`).
- **Traffic for `r2` itself.** Secure Shell (SSH) or ping to `r2`'s own loopback (`10.255.0.2/32`) crosses `r1`'s cost-`10` link and ends at `r2`'s stub loopback (`0`). The total cost is **`10`**; it never touches a `65535` link.

Don't confuse `MaxLinkMetric` with **`LSInfinity` (`0xffffff`, `16,777,215`)**. `LSInfinity` is used in the 24-bit metrics of summary and external LSAs, and it marks a prefix unreachable. `MaxLinkMetric` (`65535`) is only a very high cost. It is **still usable as a last resort** if the south path fails during maintenance.

<!-- only: srl -->
Operators also pair this mechanism with boot-time timers (`on-startup` on FRR, `overload-on-boot` on SR Linux). Then a rebooting router stays out of the transit path for a set time. FRR's documentation says this allows OSPF to converge fully first without affecting routes other routers already use (see the fold below).
<!-- /only -->
<!-- only: frr -->
Operators also pair this mechanism with a boot-time timer (`max-metric router-lsa on-startup` in FRR). Then a rebooting router stays out of the transit path for a set time. FRR's documentation says this allows OSPF to converge fully first without affecting routes other routers already use (see the fold below).
<!-- /only -->

Step through the "last resort" case: the south path fails while `r2` is still draining:

<!-- only: srl -->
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
    links: {r3:e1-2: down}
  - caption: The only path left crosses r2 at 10 + 65535 + 10 = 65555. That is still a valid metric, so r1 uses it and h1 keeps reaching h2.
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: Had r2 advertised LSInfinity (0xffffff, used only in 24-bit summary and external metrics), the path would count as unreachable. That is why RFC 6987 uses 65535.
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

### Reading `show ip ospf database router` during drain

In `show ip ospf database router 10.255.0.2`, compare the two link types inside `r2`'s Router-LSA:

- every `Link connected to: another Router (point-to-point)` shows `TOS 0 Metric: 65535`;
- `Link connected to: Stub Network` (`10.255.0.2/32`) keeps `TOS 0 Metric: 0`.

<!-- only: srl -->
On `r1`, `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24` shows the active next hop and metric for `h2`'s subnet.
<!-- /only -->
<!-- only: frr -->
On `r1`, `show ip route 192.168.2.0/24` shows the installed next hop, and `show ip route 10.255.0.2/32` shows how `r1` reaches `r2` itself.
<!-- /only -->

## Drain r2 for maintenance

<details class="deeper"><summary>Going deeper: max-metric at boot and before a shutdown</summary>

A router that has just booted may not be ready to carry transit traffic even with all its adjacencies `Full`. The cure is to advertise itself as a stub for a while after it starts, so that OSPF can converge fully first (FRR 10.4 documentation).

FRR's `max-metric router-lsa on-startup <5-86400>` does that for a fixed number of seconds after `ospfd` starts. `max-metric router-lsa on-shutdown <5-100>` drains the router for a few seconds before `ospfd` stops (FRR 10.4 OSPFv2 documentation). The FRR timer is a fixed number of seconds; it does not wait for any other protocol.
<!-- only: srl -->

SR Linux calls stub-router mode `overload`, borrowing the Intermediate System to Intermediate System (IS-IS) term. Its OSPF instance has an `overload` container with three settings:

- `active`, the switch used in the what-if below;
- `overload-on-boot`, with a `timeout`;
- `overload-include-stub`, which would raise the stub links too.

(Source: the SR Linux 25.10 Yet Another Next Generation (YANG) data model, read with `tree` in this lab.)
<!-- /only -->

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
  - caption: "r1 runs SPF. Through r2, h2's subnet now costs 10 + 65535 + 10 = 65555; through r3 it costs 50. The south path wins, and h1's traffic drains off r2 while r2 keeps forwarding, so nothing is sent into a dead link."
    send:
      - {path: [h1, r1, r3, r4, h2], label: "h1 → h2 drains via r3 (cost 50)", color: "#e8590c"}
```

**Predict.** Using the link costs above, work out what `r1`'s route table will show once `r2` drains. Which next hop and metric for `192.168.2.0/24`? Which for `r2`'s loopback `10.255.0.2/32`? Check your numbers against the output after Task 1.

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

Now look at the result in three places: `r2`'s Router-LSA on `r4`, `r1`'s route to `192.168.2.0/24`, and both `h1 → h2` and `h1 → 10.255.0.2`:

```on:r4
show ip ospf database router 10.255.0.2
```

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 192.168.2.0/24
```
<!-- /only -->

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
ping -c 2 10.255.0.2
```

<!-- only: srl -->
In `show ip ospf database router 10.255.0.2`, notice `65535` on the point-to-point transit link while the stub links stay untouched:
<!-- /only -->
<!-- only: frr -->
In `show ip ospf database router 10.255.0.2`, notice `65535` on both point-to-point transit links while the stub links keep their normal cost:
<!-- /only -->

<!-- only: srl -->
```text
    Link connected to: another Router (point-to-point)
     (Link ID) Neighboring Router ID: 10.255.0.4
     (Link Data) Router Interface address: 10.0.3.0
       TOS 0 Metric: 65535

    Link connected to: Stub Network
     (Link ID) Net: 10.255.0.2
     (Link Data) Network Mask: 255.255.255.255
       TOS 0 Metric: 0
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

Run **Traceroute h1 → h2** and **Ping h1 → r2 loopback (10.255.0.2)** in the **Tests** panel.

### What one run showed

A capture on the `r1`–`r2` link (`proto ospf`) at the moment of the change held two packets: one LSU from `r2`, and a second later `r1`'s Link State Acknowledgment. The LSU, decoded by `tcpdump -vv`:

<!-- only: srl -->
```text
10.0.1.1 > 224.0.0.5: OSPFv2, LS-Update, length 112
  Router-ID 10.255.0.2, Backbone Area, 1 LSA
  Advertising Router 10.255.0.2, seq 0x80000006, age 1s, length 64
    Router LSA (1), LSA-ID: 10.255.0.2
      Neighbor Router-ID: 10.255.0.1, Interface Address: 10.0.1.1
        topology default (0), metric 65535
      Stub Network: 10.0.1.0, Mask: 255.255.255.254
        topology default (0), metric 10
      Neighbor Router-ID: 10.255.0.4, Interface Address: 10.0.3.0
        topology default (0), metric 65535
      Stub Network: 10.0.3.0, Mask: 255.255.255.254
        topology default (0), metric 10
      Stub Network: 10.255.0.2, Mask: 255.255.255.255
        topology default (0), metric 0
```
<!-- /only -->
<!-- only: frr -->
```text
10.0.1.1 > 224.0.0.5: OSPFv2, LS-Update, length 112
  Advertising Router 10.255.0.2, seq 0x80000008, age 1s, length 64
    Router LSA (1), LSA-ID: 10.255.0.2
      Stub Network: 10.255.0.2, Mask: 255.255.255.255
        topology default (0), metric 0
      Neighbor Router-ID: 10.255.0.1, Interface Address: 10.0.1.1
        topology default (0), metric 65535
      Stub Network: 10.0.1.0, Mask: 255.255.255.254
        topology default (0), metric 10
      Neighbor Router-ID: 10.255.0.4, Interface Address: 10.0.3.0
        topology default (0), metric 65535
      Stub Network: 10.0.3.0, Mask: 255.255.255.254
        topology default (0), metric 10
```
<!-- /only -->

<!-- only: srl -->
(Some header lines cut.) A ping from `h1` to `h2` ran through the change at five packets a second. It reported `60 packets transmitted, 60 received, 0% packet loss`. `r1`'s routes afterwards:
<!-- /only -->
<!-- only: frr -->
(Some header lines cut; the sequence number depends on how often `r2` has re-originated its LSA, and the link order can differ between runs.)
A ping from `h1` to `h2` ran through the change at five packets a second. It reported `40 packets transmitted, 40 received, 0% packet loss`. `r1`'s routes afterwards:
<!-- /only -->

<!-- only: srl -->
```text
| 192.168.2.0/24 | 0 | ospfv2 | ospf_mgr | True | default | 50 | 10 | 10.0.2.1 | ethernet-1/3.0 |
| 10.255.0.2/32  | 0 | ospfv2 | ospf_mgr | True | default | 10 | 10 | 10.0.1.1 | ethernet-1/2.0 |
```
<!-- /only -->
<!-- only: frr -->
```text
r1# show ip route 192.168.2.0/24
  Known via "ospf", distance 110, metric 50, best
  * 10.0.2.1, via eth3, weight 1
r1# show ip route 10.255.0.2/32
  Known via "ospf", distance 110, metric 10, best
  * 10.0.1.1, via eth2, weight 1
```
<!-- /only -->

<!-- only: srl -->
(Columns trimmed.) Before Task 1 the first line read metric `30` via `10.0.1.1`.
<!-- /only -->
<!-- only: frr -->
Before Task 1 the first route read `metric 30` via `10.0.1.1`. `show ip ospf route` on `r1` also lists `10.0.3.0/31 [20] via 10.0.1.1`. The `r2`–`r4` link's own subnet is a stub link of `r2`, so it is still reached through `r2` at `10 + 10`.
<!-- /only -->

The traceroute now goes south:

<!-- only: srl -->
```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.947 ms
 2  10.0.2.1  4.376 ms
 3  10.0.4.1  4.276 ms
 4  192.168.2.10  4.299 ms
```
<!-- /only -->
<!-- only: frr -->
```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.474 ms
 2  10.0.2.1  0.050 ms
 3  10.0.4.1  0.027 ms
 4  192.168.2.10  0.028 ms
```
<!-- /only -->

**What if the south path fails during the drain?** Right-click the `r3`–`r4` link and choose **Take link down (pull the cable)**, then check `r1`'s route again:

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 192.168.2.0/24
```
<!-- /only -->

In our run the route moved back to `10.0.1.1` at metric `65555` (`10 + 65535 + 10`). `h1` still reached `h2` through `r2`: the last resort the cards above described. Choose **Bring link up** on `r3`–`r4`; the route returns to the south path at `50`.
<!-- only: srl -->

**What if `r1` (SR Linux) goes into overload?** SR Linux names the same switch `overload active`. Turn it on and look at `r1`'s Router-LSA from `r4`. Then turn it off again, so the checks stay as the lab expects:

```on:r1
enter candidate
network-instance default protocols ospf instance main overload active true
commit now
```

```on:r4
show ip ospf database router 10.255.0.1
```

In our run `r1`'s two point-to-point links (to `10.255.0.2` and `10.255.0.3`) went from `10` and `20` to `65535`. Its stub links kept `10`, `20`, `0` (loopback) and `16` (`192.168.1.0/24`). That is the same RFC 6987 encoding as FRR. Undo it:

```on:r1
enter candidate
network-instance default protocols ospf instance main overload active false
commit now
```
<!-- /only -->


### What happened

<!-- only: srl -->
`r2` flooded its new Router-LSA while all adjacencies stayed `Full`. `r1` and `r4` shifted `h1 ↔ h2` onto the south path (`10.0.2.1` / `10.0.4.1`, cost `50` to `192.168.2.0/24` on `r1`). All the while `r2` kept forwarding, so no traffic was sent into a dead link.
<!-- /only -->
<!-- only: frr -->
`r2` flooded its new Router-LSA while all adjacencies stayed `Full`. `r1` and `r4` shifted `h1 ↔ h2` onto the south path (`10.0.2.1` / `10.0.4.1`, cost `40` to `r4`). All the while `r2` kept forwarding, so no traffic was sent into a dead link.
<!-- /only -->

<!-- only: srl -->
`r2`'s stub loopback `10.255.0.2/32` stayed at cost `0`, so `r1` reached `r2` directly at total cost `10` (`r1 → r2`). And if the south path failed during maintenance, `r1` could still fall back across `r2` as a last resort: `65545` to `r4` and `65555` to the `h2` subnet, as the what-if above showed.
<!-- /only -->
<!-- only: frr -->
`show ip route 192.168.2.0/24` on `r1` now reads `metric 50` via `10.0.2.1`: the south path's `40` plus `r4`'s `10` for the `h2` subnet. `r2`'s stub loopback `10.255.0.2/32` stayed at cost `0`, so `r1` reached `r2` directly at total cost `10` (`r1 → r2`). And if the south path failed during maintenance, `r1` could still fall back across `r2` as a last resort: `65545` to `r4` and `65555` to the `h2` subnet, as the what-if above showed.
<!-- /only -->

<!-- only: srl -->
Step through the drain from `r1`'s point of view, and the rollback:
<!-- /only -->
<!-- only: frr -->
Step through the drain on `r1`'s routing table, and the rollback:
<!-- /only -->

<!-- only: srl -->
```show
title: r1 moves transit traffic and keeps r2's loopback
text: What r1 chooses before Task 1, during the drain, and after you remove max-metric.
simplifies: Only two of r1's routes are shown, by path cost; the rollback uses no max-metric router-lsa administrative.
tables:
  "r1 routes":
    columns: [prefix, next hop, path cost]
    rows:
      - [192.168.2.0/24, "10.0.1.1 (r2)", 20 to r4]
      - [10.255.0.2/32, "10.0.1.1 (r2)", 10]
simulate:
  - caption: Before Task 1, h1's traffic with destination h2 goes north through r2, cost 20 to r4.
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: r2's new Router-LSA arrives with 65535 on its transit links. r1 runs SPF; the south path to r4 wins at 40 against 65545, so the h2 route moves to r3.
    send: [{from: r2, to: r1, label: "LSU · P2P 65535", color: "#2b8a3e", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, P2P metric: 65535}, tag: [P2P metric]}]
    tables: {"r1 routes": {set: [[192.168.2.0/24, "10.0.2.1 (r3)", 40 to r4]]}}
    ports: {r2:eth1: {text: max-metric, tone: warn}}
  - caption: Traffic with destination r2's loopback still takes the direct r1–r2 link, at cost 10. It ends at r2, so it never crosses a 65535 link.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {path: [h1, r1, r2], label: "dst 10.255.0.2", color: "#1c7ed6", at: 0.3}
  - caption: Maintenance over, the operator removes max-metric. r2 re-floods its Router-LSA with normal costs and the h2 route moves back north.
    send: [{from: r2, to: r1, label: "LSU · P2P 10", color: "#2b8a3e", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, P2P metric: 10}, new: [P2P metric], tag: [P2P metric]}]
    tables: {"r1 routes": {set: [[192.168.2.0/24, "10.0.1.1 (r2)", 20 to r4]]}}
    ports: {r2:eth1: null}
```
<!-- /only -->
<!-- only: frr -->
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

<!-- /only -->
```quiz
question: "While `r2` is in `max-metric`, why does `h1` still reach `r2`'s loopback at metric 10?"
choices:
  - text: "The loopback is a stub link that keeps its normal cost, and the path to it crosses only r1's cost-10 link"
    correct: true
    why: "RFC 6987 raises only non-stub links. Traffic that ends at r2 never leaves r2 on a 65535 link."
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

<!-- only: frr -->
## Explore: when a drain comes too late

### Why

Task 1 drained `r2` and then waited. Nothing depended on how long. In a real maintenance window someone types the
drain, glances at a dashboard, and starts the work. If `r2` fails a moment after the drain, did the drain have time to
work? That depends on something you set in the last lab: how long each router waits before it runs SPF.

A drain is only a new Router-LSA from `r2`. It moves no traffic until `r1` and `r4` have it **and** have run SPF on
it. With FRR's default SPF wait (`timers throttle spf 0 50 5000`: the first SPF at once), that's a few milliseconds. With
a slow first wait, the drain sits in their databases, unused, for that long.

### How

Open the **Viewer** and its **Experiments** tab. The strip on top has three levers:

| Lever | What it sets | The commands it types |
|---|---|---|
| **Failure** | What breaks a second into the run: `r2` *freezes* (its links stay up, as when its software hangs; Bidirectional Forwarding Detection (BFD) from this series' first lab notices in under a second), or the `r1–r2` cable is pulled (the carrier goes at once) | nothing: the run puts it in and repairs it |
| **Drain r2** | *Before the run* (Task 1), *10 s before the failure*, *0.5 s before the failure*, or *not drained* | `r2`: `router ospf`, `max-metric router-lsa administrative` (or the `no` form before the run); the 10 s and 0.5 s choices type it that long before the failure, while the probe runs |
| **SPF wait** | FRR's default (SPF at once), or a slow `2 s` first wait, on all four routers | under `router ospf`: `no timers throttle spf`, or `timers throttle spf 2000 2000 10000` |

**▶ Run** sets the levers and waits until the network has settled. Then `h1` pings `h2` about 100 times a second, and a
second later the failure goes in. A drain on a timer goes in that long before the failure; its mark on the event strip
sits a little earlier than that, because the strip counts from when the command-line interface (CLI) starts taking the commands. **Reset** puts
back Task 1's design: `r2` drained, FRR's default SPF wait.

```show
title: "A drain 0.5 s before r2 freezes, with a 2 s SPF wait"
text: "Why a late drain still loses traffic when the routers wait before SPF: the order of events, as the runs below measured it."
simplifies: "One run's order of events; times rounded from the table below."
scene:
  type: lanes
  from: "this lab's Runs on FRR 10.4, 2026-12-31: run 3 below (3 runs)"
  lanes: [{r2: "r2"}, {r1: "r1 and r4"}, {pr: "h1's probe"}]
  slots: [{drain: "-0.5 s"}, {freeze: "0 s"}, {bfd: "+0.6 s"}, {spf: "+1.5 s"}]
simulate:
  - caption: "The drain goes in. r2 floods a Router-LSA with 65535 on its transit links. r1 and r4 receive it and schedule an SPF 2 s later."
    pins: {now: drain}
    mark: {r2.drain: {text: "max-metric", tone: warn}, r1.drain: {text: "SPF in 2 s", tone: warn}, pr.drain: {text: "via r2", tone: info}}
  - caption: "r2 freezes half a second later. r1 and r4 still route through it: the drain is in their databases, but no SPF has used it yet."
    pins: {now: freeze}
    mark: {r2.freeze: {text: frozen, tone: bad}, r1.freeze: {text: "still via r2", tone: warn}, pr.freeze: {text: "probes lost", tone: bad}}
  - caption: "BFD notices after about 0.6 s and OSPF drops r2 as a neighbor. That's one more change for the SPF that is already waiting."
    pins: {now: bfd}
    mark: {r1.bfd: {text: "neighbor down", tone: warn}, pr.bfd: {text: "probes lost", tone: bad}}
  - caption: "The SPF runs 2 s after the drain arrived, about 1.5 s after the freeze. The routes move to r3 and the probe gets answers again."
    pins: {now: spf}
    mark: {r1.spf: {text: "via r3", tone: ok}, pr.spf: {text: "back", tone: ok}}
```

**Predict.** With FRR's default SPF wait, does a drain 0.5 s before the freeze save the probe? With a 2 s SPF wait? And
how does a drain 0.5 s before the freeze compare with no drain at all?

1. **Reset**, set **Failure** to *r2 freezes* and **Drain r2** to *Not drained*, **▶ Run**. **Pin this run**.
2. **Drain r2** *Drained 0.5 s before the failure*, **▶ Run**.
3. **SPF wait** *2 s before the first SPF*, **▶ Run**. Compare it with the pinned run.
4. **Drain r2** *Not drained* (SPF wait still 2 s), **▶ Run**; then *Drained 10 s before the failure*, **▶ Run**.
5. **Failure** *Pull the r1–r2 cable*, **Drain r2** *Drained 0.5 s before the failure* (SPF wait still 2 s), **▶ Run**.
6. **Reset** when you're done, so the checks see Task 1's design.

Each case below was run 3 times on our test machine (FRR 10.4 on a Linux laptop that was running other lab tests
at the same time); the cells give the lowest and highest of the three. Yours will differ in the milliseconds, not in the
pattern.

| Run | Levers | Detected in | Downtime | Probes lost |
|---|---|---|---|---|
| 1 | Freeze, not drained, default SPF | 568–670 ms (BFD) | 0.71–0.83 s | 59–65 |
| 2 | Freeze, drained 0.5 s before, default SPF | 588–723 ms (BFD) | 0 | 0 |
| 3 | Freeze, drained 0.5 s before, 2 s SPF | 516–818 ms (BFD) | 1.55–1.74 s | 132–136 |
| 4a | Freeze, not drained, 2 s SPF | 544–801 ms (BFD) | 2.65–2.88 s | 199–233 |
| 4b | Freeze, drained 10 s before, 2 s SPF | 471–664 ms (BFD) | 0 | 0 |
| 5 | Cable pulled, drained 0.5 s before, 2 s SPF | 33–57 ms (carrier) | 1.68–1.84 s | 131–143 |

Drained before the run or 10 s before with the default SPF wait, the freeze also lost nothing (3 runs each).

### What happened

Run 1 is the freeze with nothing prepared: BFD noticed in well under a second, OSPF dropped `r2` as a neighbor, and
with the default SPF wait the routes moved at once. What was lost was the detection time.

Run 2 shows how quickly a drain works when nobody waits: half a second ahead was plenty. `r1` and `r4` had run SPF on
`r2`'s new Router-LSA long before the freeze, so nothing the probe used went through `r2` when it stopped.

Run 3 is the same drain with a 2 s SPF wait. The drain reached `r1` and `r4` in time, but it sat in their databases:
their first route change came 1.48–1.52 s after the freeze, about 2 s after the drain. The neighbor going down at
+0.6 s didn't bring that SPF forward; it was one more change for the SPF already scheduled.

Runs 4a and 4b frame it. With no drain, the routers waited for the failure to be detected and then 2 s more, so the
first route change came at 2.56–2.81 s. With the drain 10 s ahead, the SPF had long run. A late drain is better than
none (about a second less), but only a drain older than the SPF wait loses nothing.

Run 5 pulls the cable instead. The carrier told `r1` in tens of milliseconds, yet the downtime barely changed: the time
was spent waiting for SPF, not for detection.

So before work starts on a drained router, check that the others have moved: on `r1`, `show ip route 192.168.2.0/24`
names `10.0.2.1`, as in Task 1. That's the wait Task 1 made by hand, and the one a run makes before it starts when `r2` is drained before the run.

```quiz
question: "In run 3, r1 had r2's drained Router-LSA before r2 froze. Why did the probe still lose traffic?"
choices:
  - text: "r1 had not run SPF on it yet: with a 2 s first wait, its routes still pointed at r2 when r2 froze"
    correct: true
    why: "A new LSA changes nothing until SPF runs on it; r1's first route change came about 2 s after the drain."
  - text: "max-metric takes 2 s to flood"
    why: "The routes moved about 2 s after the drain: the SPF wait you set, not the flooding."
  - text: "BFD was slower with the drain"
    why: "Detection took about the same time in every freeze; the difference is when SPF ran."
```
<!-- /only -->

## Summary

- Shutting down a router's interfaces for an upgrade drops packets until its neighbors converge. RFC 6987 offers one
  switch that moves the traffic away first.
- The router raises the cost of its transit links to 65,535, the largest a Router-LSA link can carry, and leaves its
  stub links alone.
- The adjacencies stay Full, and the router keeps forwarding while others move to the new path. That is
  make-before-break.
- The router itself stays reachable, because its loopback is a stub link that keeps its normal cost.
- 65,535 is a very high cost, not "unreachable". If the other path fails, traffic still crosses the draining router as a
  last resort.
- The method helps only where the network has a second path.
- You drained r2. On r1 the route to h2's subnet moved from metric 30 through r2 to metric 50 through r3, the ping lost
  nothing in our run, and r2's loopback stayed at metric 10.
<!-- only: frr -->
- A drain works only once the other routers have run SPF on it. With a 2 s SPF wait, a drain half a second before a
  failure still lost about 1.6 s of traffic in our runs; one 10 s ahead lost nothing.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Stub router | A router that tells others to route around it while its own prefixes stay reachable | How RFC 6987 stub-router max-metric works |
| Drain | Moving transit traffic off a router before work on it starts | How RFC 6987 stub-router max-metric works |
| Make-before-break | The new path is ready before the old one goes away | How RFC 6987 stub-router max-metric works |
| Transit link | A link other routers can cross, point-to-point or transit network; raised to 65,535 | How RFC 6987 stub-router max-metric works |
| Stub link | A prefix attached to the router, such as its loopback; it keeps its cost | How RFC 6987 stub-router max-metric works |
| MaxLinkMetric | 65,535, the largest value of the 16-bit link metric in a Router-LSA | How RFC 6987 stub-router max-metric works |
| H-bit | The stronger RFC 8770 option: the router must not be used for transit at all | How RFC 6987 stub-router max-metric works |
| LSInfinity | 16,777,215, the 24-bit metric that marks a prefix unreachable in summary and external LSAs | Why transit drains while management stays reachable, and why 65535 is not LSInfinity |
| Last resort | A path that is used only when nothing cheaper is left | Why transit drains while management stays reachable, and why 65535 is not LSInfinity |
| Startup timer | A setting that keeps a rebooting router out of the transit path for a set time | Why transit drains while management stays reachable, and why 65535 is not LSInfinity |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-convergence-max-metric
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-convergence-max-metric-frr
```
<!-- /only -->

## Security lens

- Someone may leave `max-metric` on by mistake after maintenance, or an attacker may turn it on for primary core nodes. Either way, all traffic is forced onto smaller backup paths. That can cause congestion, or bypass security inspection appliances placed on the primary path.
- Notice it: `show ip ospf database router 10.255.0.2` shows `TOS 0 Metric: 65535` on transit links.
- Stop it: restrict router configuration privileges, audit active `max-metric` / `overload` states in monitoring, and verify traffic returns to primary paths at the end of every maintenance window.

## Further consideration

1. Why does RFC 6987 use 16-bit `MaxLinkMetric` (`65535`) for transit links instead of simply removing the transit links from the Router-LSA?
2. `max-metric router-lsa on-startup` uses a fixed timer, not a signal from the Border Gateway Protocol (BGP). How would you choose its length for a core router that carries a full Internet table, and what goes wrong if it is too short?

## Reference

- [RFC 6987](https://www.rfc-editor.org/rfc/rfc6987.html): OSPF Stub Router Advertisement: non-stub links at MaxLinkMetric `0xffff` (`65535`) and the OSPFv3 R-bit alternative (§2–§3); RFC 1247 routers discard MaxLinkMetric links (§4)
<!-- only: srl -->
- [Nokia SR Linux 25.10 YANG, srl_nokia-ospf.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): the OSPF `overload` container: active, `overload-on-boot` (timeout), overload-include-stub
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): overload and overload-on-boot
<!-- /only -->
- [RFC 8770 §5, §6](https://www.rfc-editor.org/rfc/rfc8770.html#section-6): Host Router (H-bit) for OSPFv2, only when every router supports it; Type 2 external metric LSInfinity - 1
- [RFC 2328 §A.4.2](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): Router-LSA link record (Link ID, Link Data, Type, metric)
- [FRR 10.4 OSPFv2: max-metric](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `max-metric router-lsa` with `administrative`, `on-startup (5-86400)`, `on-shutdown (5-100)`
<!-- only: srl -->
- Live output from this lab (Dec 2026): `r2`'s LSU (seq `0x80000005` to `0x80000006`), `r1`'s routes before and after, the lossless ping, the traceroute, and the `r3`–`r4` failure during the drain and `r1`'s `overload active`
<!-- /only -->
<!-- only: frr -->
- Live output from this lab (Dec 2026): `r2`'s LSU and `r1`'s acknowledgment, `r1`'s routes before and after, the lossless ping, the traceroute, and the `r3`–`r4` failure during the drain
<!-- /only -->
- [RFC 5715](https://www.rfc-editor.org/rfc/rfc5715.html): micro-loops during convergence
- A. Retana, L. Nguyen, R. White, A. Zinin and D. McPherson, ["OSPF Stub Router Advertisement"](https://www.rfc-editor.org/rfc/rfc3137.html), RFC 3137, June 2001: the situations it was written for, and the need for redundancy (§1) (Introduction)
