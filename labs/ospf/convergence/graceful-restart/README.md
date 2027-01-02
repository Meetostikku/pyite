# Graceful Restart and Helper Mode (RFC 3623)

## Introduction

**Convergence in brief.** When a neighbor goes away, Open Shortest Path First (OSPF) floods the
change and moves traffic to other paths. The first lab of this series, `ospf-convergence-bfd`, makes
that fast, and `ospf-adjacencies-hellos` tells OSPF's story.

**The problem: a restart that isn't a failure.** Many routers keep forwarding packets while their
routing software restarts. Normal OSPF can't know that: it sees the neighbor vanish and routes
around it, although the packets would have gone through. **Graceful Restart** lets the restarting
router ask its neighbors, its helpers, to keep using it for a while.

**Where it came from.** OSPF normally routes around a restarting router; Graceful Restart describes
when it is safe not to (Request for Comments (RFC) 3623 §1). John Moy, who wrote the OSPF version 2
standard, and two co-authors published it in November 2003.

**Where this lab fits.** This is the last of four labs in the convergence series, after `bfd`,
`throttling` and `max-metric`. It restarts OSPF on `r2` with its neighbors helping. The module's
last lab, `ospf-troubleshooting`, follows.

## Before you start

<!-- only: srl -->
- `ospf-convergence-max-metric`: how a Request for Comments (RFC) 6987 stub router uses `max-metric` to move traffic off itself before maintenance.
<!-- /only -->
<!-- only: frr -->
- `ospf-convergence-max-metric-frr`: how a Request for Comments (RFC) 6987 stub router uses `max-metric` to move traffic off itself before maintenance.
<!-- /only -->
- From the earlier labs on Open Shortest Path First (OSPF): what a Full adjacency is, how the dead interval removes a silent neighbor, and how Link-State Advertisements (LSAs) are flooded.

## Scenario

In the last lab you drained transit traffic off `r2` with `max-metric` for a full router reboot. Sometimes, though, only the Open Shortest Path First (OSPF) software process (`ospfd`) needs to reload. The forwarding plane keeps passing packets untouched.

<!-- only: srl -->
In this lab you enable RFC 3623 **Graceful Restart** and **Helper Mode** with strict Link-State Advertisement (LSA) checking. You do it on all four routers: two Nokia SR Linux and two FRRouting (FRR).
<!-- /only -->
<!-- only: frr -->
In this lab you enable RFC 3623 **Graceful Restart** and **Helper Mode** with strict Link-State Advertisement (LSA) checking on all four FRRouting (FRR) routers. `r1` and `r3` only help; `r2` and `r4` can also restart gracefully themselves.
<!-- /only -->

| Node | Platform | Graceful Restart Role |
|------|----------|-----------------------|
<!-- only: srl -->
| `r1`, `r3` | SR Linux | Helper Mode + strict LSA checking |
<!-- /only -->
<!-- only: frr -->
| `r1`, `r3` | FRR | Helper Mode + strict LSA checking + Opaque capability |
<!-- /only -->
| `r2`, `r4` | FRR | Restarting Router + Helper Mode + strict LSA checking + Opaque capability |

## Concepts for this lab

<!-- only: srl -->
In `ospf-convergence-max-metric` you drained transit traffic off `r2` for hardware maintenance. This lab adds four ideas: **RFC 3623 Graceful Restart**, **Type 9 Opaque Grace-LSAs**, **Helper Mode** and **Strict LSA Checking**. For the full convergence and operations overview, read `ospf-reading-convergence-and-operations`.
<!-- /only -->
<!-- only: frr -->
In `ospf-convergence-max-metric-frr` you drained transit traffic off `r2` for hardware maintenance. This lab adds four ideas: **RFC 3623 Graceful Restart**, **Type 9 Opaque Grace-LSAs**, **Helper Mode** and **Strict LSA Checking**. For the full convergence and operations overview, read `ospf-reading-convergence-and-operations`.
<!-- /only -->

### Control plane vs forwarding plane during a reload

Modern routers have two separate halves:

- The **control plane** is the `ospfd` software daemon. It exchanges Hellos and runs Shortest Path First (SPF).
- The **forwarding plane** is the kernel or hardware Forwarding Information Base (FIB). It forwards the packets.

Say `ospfd` restarts cleanly during a minor software patch, while the FIB keeps forwarding packets (**Non-Stop Forwarding**). Normal OSPF would still tear down the adjacencies, and the whole network would reconverge for nothing.

RFC 6987 `max-metric` moves traffic *off* a router before hardware work. **OSPF Graceful Restart (RFC 3623)** does the opposite: it keeps traffic *on* the restarting router's live FIB. It works by coordinating two roles, the **Restarting Router** and its neighboring **Helpers**:

1. **Grace-LSA (`Type 9 Opaque LSA`, link-local scope).** The restarting router sends a link-local Type 9 Grace-LSA (`Opaque Type = 3`). It sends it before restarting (a **planned** restart) or right after waking up (an **unplanned** restart). This needs **Opaque LSA capability** (RFC 5250), which is support for a general-purpose container that lets OSPF be extended. The body carries three Type-Length-Value (TLV) fields:
   - **Grace Period**, in seconds. RFC 3623 says it should not exceed 1800.
   - **Graceful Restart Reason**: `0` unknown, `1` software restart, `2` software reload/upgrade, `3` switch to redundant control processor.
   - On multi-access links, its **Internet Protocol (IP) Interface Address**.
2. **Helper Mode.** Neighbors with Helper Mode enabled check the Grace-LSA. They must already be `Full`, and the requested grace period must fit within their supported cap. Then they keep advertising the restarting router as `Full` in their Router-LSAs and Network-LSAs while it reloads. The rest of the area sees no topology change at all.
3. **Clean exit vs Strict LSA Checking (RFC 3623 §3.2).** The normal ending: `ospfd` comes back, resynchronizes its Link-State Database (LSDB) to `Full`, and flushes its Grace-LSA with `MaxAge = 3600`. The Helpers then exit Helper Mode cleanly.

   The risky case: some *other* link in the area changes while the restarting router's FIB is frozen. That FIB can't react, so forwarding through it could loop. **Strict LSA checking** is the Helper's rule for that case: a changed topology LSA ends Helper Mode. The task below puts this rule to work.

Step through a clean planned restart of `ospfd` on `r2`, with `r1` and `r4` as helpers:

<!-- only: srl -->
```show
title: Grace-LSA, helpers hold steady, resync, flush
text: r2 is about to restart its OSPF daemon. Its kernel FIB keeps forwarding the whole time.
simplifies: The 120 s grace period and the database exchange are compressed into single steps; only r1's side is shown in detail.
start:
  ports:
    r1:e1-2: {text: r2 Full, tone: ok}
    r4:eth1: {text: r2 Full, tone: ok}
simulate:
  - caption: Before stopping, r2 sends a Grace-LSA on each link. It is a Type 9 opaque LSA with link-local scope, so it reaches r1 and r4 and goes no further.
    send:
      - from: r2
        to: r1
        label: "Grace-LSA · 120 s"
        color: "#2b8a3e"
        pdu: {proto: OSPF LS Update, LSA: Grace-LSA (Type 9), Opaque Type: 3, Scope: link-local, Grace Period: 120 s, Reason: 1 software restart}
        tag: [Grace Period, Reason]
      - {from: r2, to: r4, label: "Grace-LSA · 120 s", color: "#2b8a3e", pdu: {proto: OSPF LS Update, LSA: Grace-LSA (Type 9), Grace Period: 120 s}, tag: [Grace Period]}
  - caption: r1 and r4 check the request (r2 is Full, 120 s is within their 1800 s cap) and enter Helper Mode.
    ports: {r1:e1-2: {text: helping r2 · 120 s, tone: info}, r4:eth1: {text: helping r2 · 120 s, tone: info}}
  - caption: ospfd on r2 restarts and sends no Hellos for a while. The helpers ignore their dead timers and keep listing r2 as Full in their Router-LSAs, so r3 sees no change. Traffic keeps crossing r2's FIB.
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
    ports: {r2:eth1: {text: ospfd restarting, tone: warn}}
  - caption: r2 comes back, forms Full again and resynchronizes its database. It then flushes the Grace-LSA by sending it with age 3600 (MaxAge).
    send: [{from: r2, to: r1, label: "Grace-LSA · MaxAge", color: "#2b8a3e", pdu: {proto: OSPF LS Update, LSA: Grace-LSA (Type 9), LS Age: 3600 (MaxAge)}, new: [LS Age], tag: [LS Age]}]
    ports: {r2:eth1: null}
  - caption: The helpers exit Helper Mode cleanly. No LSA anywhere else in the area changed during the restart.
    ports: {r1:e1-2: {text: r2 Full, tone: ok}, r4:eth1: {text: r2 Full, tone: ok}}
```

The same restart in the order it really happened on the `r2`–`r4` link, in one run of this lab (the "Try it" part below shows how):

```show
title: One real restart, read down the r2–r4 link
text: r2 announces the restart, stops ospfd and comes back, while r4 keeps it Full. Times from the Grace-LSA.
simplifies: Only the packets the restart turns on; the Hellos every 10 s and the rest of the database exchange are left out. r1's side is read from its neighbor detail, not from a capture.
scene:
  type: ladder
  from: "ospf-convergence-graceful-restart Try it, capture on r4 eth1, FRR 10.4.1 (README output)"
  parties: [{r1: "r1 (SR Linux helper)"}, {r2: "r2 (restarting)"}, {r4: "r4 (FRR helper)"}]
start: {mark: {r1: {text: "r2 Full", tone: ok}, r2: {text: "ospfd running", tone: ok}, r4: {text: "r2 Full", tone: ok}}}
simulate:
  - caption: "r2 says it is about to restart: a Grace-LSA, a link-local opaque LSA (type 9) asking for 120 s of grace, reason 1, a software restart. Its age is 1 s, so the grace period starts now."
    send:
      - {from: r2, to: r4, label: "grace, please: back in 120 s", time: "0 s", pdu: {proto: OSPF LS Update, LSA: Grace-LSA (type 9), Opaque Type: "3 (graceful restart)", Grace Period: 120 s, Reason: "1 (software restart)", LS seq: "0x80000004", LS Age: 1 s}, tag: [Grace Period, Reason]}
    mark: {r2: {text: "announced the restart", tone: info}}
  - caption: "r4 acknowledges it, and we stop ospfd on r2 about now. r2's kernel keeps forwarding with the routes it already has."
    send:
      - {from: r4, to: r2, label: "got it (LS Acknowledge)", time: "+1.0 s"}
    mark: {r2: {text: "ospfd stopped", tone: warn}}
  - caption: "No Hellos come from r2, but r4 is helping: about 10 s in, its helper detail lists 1 neighbor in graceful restart, 109 s of grace left, and r2 stays Full with its old uptime. r1 keeps the same Router-LSA, so nobody hears that r2 went away."
    mark: {r4: {text: "helping: 109 s left", tone: info}, r1: {text: "helping, r2 Full", tone: info}}
  - caption: "The new ospfd starts and sends Hellos, and the two swap Database Descriptions. r2 asks for its own Grace-LSA back in an LS Request: it re-learns from r4 what it said before the restart."
    send:
      - {from: r2, to: r4, label: "Hello from the new ospfd", time: "+6.4 s"}
      - {from: r2, to: r4, label: "Database Description"}
      - {from: r4, to: r2, label: "Database Description"}
      - {from: r2, to: r4, label: "LS Request: my own Grace-LSA"}
    mark: {r2: {text: "resyncing", tone: warn}, r1: {text: "init, then full", tone: info}}
  - caption: "Back in sync, r2 flushes the Grace-LSA: the same LSA again with age 3600, MaxAge. That tells the helpers the restart is over."
    send:
      - {from: r2, to: r4, label: "flush the Grace-LSA (age 3600)", time: "+12.0 s", pdu: {proto: OSPF LS Update, LSA: Grace-LSA (type 9), LS Age: "3600 (MaxAge)"}, new: [LS Age], tag: [LS Age]}
    mark: {r2: {text: "ospfd running", tone: ok}}
  - caption: "r4 leaves Helper Mode. Its next reading says Last Helper exit Reason: Successful graceful restart."
    mark: {r4: {text: "restart done", tone: ok}, r1: {text: "r2 Full", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Grace-LSA, helpers hold steady, resync, flush
text: r2 is about to restart its OSPF daemon. Its kernel FIB keeps forwarding the whole time.
simplifies: The 120 s grace period and the database exchange are compressed into single steps; only r1's side is shown in detail.
start:
  ports:
    r1:eth2: {text: r2 Full, tone: ok}
    r4:eth1: {text: r2 Full, tone: ok}
simulate:
  - caption: Before stopping, r2 sends a Grace-LSA on each link. It is a Type 9 opaque LSA with link-local scope, so it reaches r1 and r4 and goes no further.
    send:
      - from: r2
        to: r1
        label: "Grace-LSA · 120 s"
        color: "#2b8a3e"
        pdu: {proto: OSPF LS Update, LSA: Grace-LSA (Type 9), Opaque Type: 3, Scope: link-local, Grace Period: 120 s, Reason: 1 software restart}
        tag: [Grace Period, Reason]
      - {from: r2, to: r4, label: "Grace-LSA · 120 s", color: "#2b8a3e", pdu: {proto: OSPF LS Update, LSA: Grace-LSA (Type 9), Grace Period: 120 s}, tag: [Grace Period]}
  - caption: r1 and r4 check the request (r2 is Full, 120 s is within their 1800 s cap) and enter Helper Mode.
    ports: {r1:eth2: {text: helping r2 · 120 s, tone: info}, r4:eth1: {text: helping r2 · 120 s, tone: info}}
  - caption: ospfd on r2 restarts and sends no Hellos for a while. The helpers ignore their dead timers and keep listing r2 as Full in their Router-LSAs, so r3 sees no change. Traffic keeps crossing r2's FIB.
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
    ports: {r2:eth1: {text: ospfd restarting, tone: warn}}
  - caption: r2 comes back, forms Full again and resynchronizes its database. It then flushes the Grace-LSA by sending it with age 3600 (MaxAge).
    send: [{from: r2, to: r1, label: "Grace-LSA · MaxAge", color: "#2b8a3e", pdu: {proto: OSPF LS Update, LSA: Grace-LSA (Type 9), LS Age: 3600 (MaxAge)}, new: [LS Age], tag: [LS Age]}]
    ports: {r2:eth1: null}
  - caption: The helpers exit Helper Mode cleanly. No LSA anywhere else in the area changed during the restart.
    ports: {r1:eth2: {text: r2 Full, tone: ok}, r4:eth1: {text: r2 Full, tone: ok}}
```
<!-- /only -->

Each of those three TLVs has the same layout: a type, a length, then a value padded to a multiple of four bytes.

```figure
type: header
title: One TLV inside the Grace-LSA body
note: "Layout from RFC 3623 Appendix A."
fields:
  - {name: Type, bits: 16, highlight: true, about: "Which TLV: 1 Grace Period, 2 Restart Reason, 3 IP Interface Address"}
  - {name: Length, bits: 16, about: "Bytes in the Value, not counting padding"}
  - {name: Value, bits: var, about: "Grace period in seconds (4 bytes), reason code (1 byte), or interface address (4 bytes), padded to 4 bytes"}
```

**Why isn't this simply how OSPF works?** RFC 3623 says plain OSPF routes around a restarting router on purpose, because a router whose database is out of step could cause loops or black holes. Staying on the path is safe only if the topology holds still and the forwarding table survives. When a change is detected, the restart goes back to being an ordinary one ([RFC 3623 §1](https://www.rfc-editor.org/rfc/rfc3623.html#section-1)).

<details class="deeper"><summary>Going deeper: the rules each side follows (RFC 3623 §2–§5, Appendix A)</summary>

**Before a planned restart (§2.1).** The restarting router makes sure its forwarding table is current and will survive the restart, then originates one Grace-LSA per OSPF interface with LS Age `0`. It deliberately does *not* flush its own LSAs, so they stay in every database while it is away. Receiving a Grace-LSA does not oblige a neighbor to help; the router restarts either way.

**The Grace-LSA's TLVs (Appendix A).** Grace Period (type 1, 4 bytes) and Restart Reason (type 2, 1 byte) must always be present; IP Interface Address (type 3, 4 bytes) is required on broadcast, non-broadcast multi-access (NBMA) and point-to-multipoint segments, where the helper uses it to tell which neighbor is restarting. The grace period runs from the LSA's age `0`, which is why a Grace-LSA never carries DoNotAge. The RFC says the period should not exceed LSRefreshTime (1800 s), so the restarting router's LSAs can't age out meanwhile, and suggests 120 s as a default.

**When a neighbor agrees to help (§3.1).** All of: it is `Full` with the restarting router on that segment; its retransmission list to that router holds no changed LSAs of types 1–5 or 7, only periodic refreshes; the grace period hasn't expired; local policy allows it (for example a maximum grace period, or "planned restarts only"); and it isn't restarting itself.

**When the helper stops (§3.2).** The Grace-LSA is flushed (success), the grace period expires, or the helper installs a changed LSA of types 1–5 or 7 that it would have flooded to the restarting router. That third rule is what FRR and SR Linux call strict LSA checking; the RFC allows an option to turn it off, at the risk of transient loops and black holes. On exit, the helper recalculates the Designated Router (DR), re-originates its Router-LSA (and Network-LSA if it is DR) from the adjacency's real state.

**The restarting router's side (§2.2, §2.3).** It finishes when every adjacency listed in its pre-restart Router-LSA is back, when it receives an LSA that contradicts that Router-LSA (a neighbor that no longer lists it), or when the grace period ends. Then it re-originates its LSAs, reruns SPF, this time installing the results, and removes stale forwarding entries.

**Unplanned restarts (§5).** After a crash the router sends its Grace-LSAs *before* its first Hello, with reason `0` (unknown) or `3` (switch to redundant control processor), so helpers can decide whether to trust a forwarding table that survived a crash.

**Where the Opaque LSA comes from.** RFC 2370 added it in 1998, as a general-purpose container, so that OSPF could be extended later ([RFC 2370 §1](https://www.rfc-editor.org/rfc/rfc2370.html#section-1.0)).

</details>

### Reading `show ip ospf graceful-restart helper detail` on FRR

`show ip ospf graceful-restart helper detail` has four lines to read:

| Line | What it tells you |
|---|---|
| `Graceful restart helper support enabled` | Helper Mode is active |
| `Strict LSA check is enabled` | loop protection is on |
| `Helper supported for Planned and Unplanned Restarts` | which restart triggers the Helper accepts |
| `Supported Graceful restart interval: 1800` | the longest grace period the Helper will honor |

<!-- only: srl -->
On SR Linux, `info from state network-instance default protocols ospf instance main graceful-restart` confirms `helper-mode true` and `strict-lsa-checking true`.

Step through the same command on `r4`, once after Task 1 and once while `r2` restarts:

```show
title: Reading r4's helper detail, before and during a restart
text: r4 (FRR) after Task 1, then about 10 s after r2's Grace-LSA in the "Try it" part.
simplifies: Two readings from one run, trimmed to the lines the table above explains and the active neighbor.
scene: {type: terminal, host: "r4 (FRR 10.4.1)", prompt: "r4#", from: "ospf-convergence-graceful-restart, r4 after Task 1 and during Try it (README output)"}
simulate:
  - caption: "After Task 1, r4 is ready to help: helper support is on, and strict LSA checking is on, so a topology change ends the help."
    run:
      cmd: show ip ospf graceful-restart helper detail
      out: |
         Graceful restart helper support enabled.
         Strict LSA check is enabled.
      hl: {"Graceful restart helper support enabled.": ok, "Strict LSA check is enabled.": ok}
  - caption: "It accepts planned and unplanned restarts, and the longest grace it will grant is 1800 s, the most RFC 3623 suggests. r2 asks for 120 s, well inside that."
    run:
      cmd: ""
      out: |
         Helper supported for Planned and Unplanned Restarts.
         Supported Graceful restart interval: 1800(in seconds).
      hl: {"Planned and Unplanned": info, "1800": info}
  - caption: "During r2's restart, the same command lists who r4 is helping: one neighbor, r2 (10.255.0.2 at 10.0.3.0), restarting for a software reason, with 109 s of its 120 s grace left."
    run:
      cmd: show ip ospf graceful-restart helper detail
      out: |
         Number of Active neighbours in graceful restart: 1
         Neighbour 1 :
           Address  : 10.0.3.0
           Routerid : 10.255.0.2
           Received Grace period : 120(in seconds).
           Actual Grace period : 120(in seconds)
           Remaining GraceTime:109(in seconds).
           Graceful restart reason: Software restart.
      hl: {"Number of Active neighbours in graceful restart: 1": info, "Remaining GraceTime:109(in seconds).": warn}
```
<!-- /only -->
<!-- only: frr -->
On a restarting-capable router (`r2`, `r4`), `show running-config` shows `graceful-restart` and `capability opaque` under `router ospf`. (The default grace period of `120` seconds is not printed.) Without `capability opaque` the router could not originate the Type 9 Grace-LSA at all.
<!-- /only -->

Step through the same restart before Task 1, when `r1` isn't a helper:

<!-- only: srl -->
```show
title: Without a helper, a restart is just a failure
text: Before Task 1, r1 (SR Linux) has Helper Mode disabled. r2 restarts ospfd.
simplifies: Shown with r1 only; the dead-interval wait is compressed into one step.
simulate:
  - caption: r2's Grace-LSA reaches r1, but r1 isn't a helper, so it doesn't change r1's behavior at all.
    send:
      - from: r2
        to: r1
        label: "Grace-LSA · 120 s"
        color: "#2b8a3e"
        pdu: {proto: OSPF LS Update, LSA: Grace-LSA (Type 9), Grace Period: 120 s}
        tag: [Grace Period]
    ports: {r1:e1-2: {text: helper disabled, tone: muted}}
  - caption: r2's Hellos stop while ospfd restarts. When r1's dead interval expires, r1 drops r2 and floods a new Router-LSA without it.
    ports: {r1:e1-2: {text: r2 Down, tone: bad}}
    send:
      - {from: r1, to: r3, label: "LSU · r1 without r2", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Removed: r2 link}, tag: [Removed]}
  - caption: The whole area runs SPF and traffic moves south, even though r2's FIB could have kept forwarding. When r2 returns, everything reconverges a second time.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Without a helper, a restart is just a failure
text: Before Task 1, r1 has Helper Mode disabled. r2 restarts ospfd.
simplifies: Shown with r1 only; the dead-interval wait is compressed into one step.
simulate:
  - caption: r2's Grace-LSA reaches r1, but r1 isn't a helper, so it doesn't change r1's behavior at all.
    send:
      - from: r2
        to: r1
        label: "Grace-LSA · 120 s"
        color: "#2b8a3e"
        pdu: {proto: OSPF LS Update, LSA: Grace-LSA (Type 9), Grace Period: 120 s}
        tag: [Grace Period]
    ports: {r1:eth2: {text: helper disabled, tone: muted}}
  - caption: r2's Hellos stop while ospfd restarts. When r1's dead interval expires, r1 drops r2 and floods a new Router-LSA without it.
    ports: {r1:eth2: {text: r2 Down, tone: bad}}
    send:
      - {from: r1, to: r3, label: "LSU · r1 without r2", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Removed: r2 link}, tag: [Removed]}
  - caption: The whole area runs SPF and traffic moves south, even though r2's FIB could have kept forwarding. When r2 returns, everything reconverges a second time.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
```
<!-- /only -->

## Turn on Graceful Restart and Helper Mode

```mermaid
sequenceDiagram
  participant R2 as r2 (Restarting)
  participant R1 as r1 (Helper)
  R2->>R1: Type 9 Grace-LSA (Grace Period 120 s)
  Note over R2: ospfd restarts (FIB keeps forwarding!)
  Note over R1: Keeps r2 as Full in Router-LSA
  R2->>R1: Resync LSDB → flush Grace-LSA
  Note over R1: Exits Helper Mode cleanly
```

**Predict.** Say `r2` enters Graceful Restart, and another link (`r3–r4`) goes down 10 seconds later. With `strict-lsa-checking` enabled, what will Helper `r1` do, and why?

**Task 1.** Enable RFC 3623 Graceful Restart on all four routers:

<!-- only: srl -->
- On SR Linux (`r1`, `r3`): Helper Mode with strict LSA checking.
- On FRR (`r2`, `r4`): Opaque LSA capability, Graceful Restart, and Helper Mode with strict LSA checking.
<!-- /only -->
<!-- only: frr -->
- On `r1` and `r3`: Opaque LSA capability, and Helper Mode with strict LSA checking.
- On `r2` and `r4`: Opaque LSA capability, Graceful Restart, and Helper Mode with strict LSA checking.
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols ospf instance main graceful-restart helper-mode true
set / network-instance default protocols ospf instance main graceful-restart strict-lsa-checking true
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router ospf
 capability opaque
 graceful-restart helper enable
 graceful-restart helper strict-lsa-checking
exit
end
```
<!-- /only -->

<!-- only: srl -->
```on:r3
enter candidate
set / network-instance default protocols ospf instance main graceful-restart helper-mode true
set / network-instance default protocols ospf instance main graceful-restart strict-lsa-checking true
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
router ospf
 capability opaque
 graceful-restart helper enable
 graceful-restart helper strict-lsa-checking
exit
end
```
<!-- /only -->

```on:r2
configure terminal
router ospf
 capability opaque
 graceful-restart
 graceful-restart helper enable
 graceful-restart helper strict-lsa-checking
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     nsf ietf
     nsf ietf helper
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: /configure router "Base" ospf 0 graceful-restart helper-disable false
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r4
configure terminal
router ospf
 capability opaque
 graceful-restart
 graceful-restart helper enable
 graceful-restart helper strict-lsa-checking
exit
end
```

<!-- only: srl -->
Verify Graceful Restart state on both SR Linux and FRR:
<!-- /only -->
<!-- only: frr -->
Verify Graceful Restart state on a helper (`r1`) and a restart-capable router (`r4`):
<!-- /only -->

<!-- only: srl -->
```on:r1
info from state network-instance default protocols ospf instance main graceful-restart
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf graceful-restart helper detail
```
<!-- /only -->

```on:r4
show ip ospf graceful-restart helper detail
```

<!-- only: srl -->
On `r4`, you should see:
<!-- /only -->
<!-- only: frr -->
Before Task 1, `r4` reports `Graceful restart helper support disabled.` Notice that its second line already says `Strict LSA check is enabled.` FRR turns strict checking on by default, so the `strict-lsa-checking` line in Task 1 states the default explicitly. After Task 1, `r4` shows:
<!-- /only -->

```text
 Graceful restart helper support enabled.
 Strict LSA check is enabled.
 Helper supported for Planned and Unplanned Restarts.
 Supported Graceful restart interval: 1800(in seconds).
```

### What happened

<!-- only: srl -->
Every router in the diamond can now act as an RFC 3623 Helper with strict LSA checking. The FRR routers (`r2`, `r4`) also have Opaque LSA capability and Graceful Restart enabled, so they can originate Type 9 Grace-LSAs on a planned restart.
<!-- /only -->
<!-- only: frr -->
Every router in the diamond can now act as an RFC 3623 Helper with strict LSA checking, and all four have Opaque LSA capability. `r1` and `r3` need it to *receive* the Grace-LSA. We left it off `r1` once: `r2`'s Grace-LSA never appeared on the `r1`–`r2` link, so `r1` dropped and re-formed the adjacency instead of helping. `r2` and `r4` also have Graceful Restart enabled, so they can originate Type 9 Grace-LSAs on a planned restart.
<!-- /only -->

Notice how Graceful Restart and RFC 6987 `max-metric` serve complementary goals. `max-metric` moves traffic *off* a router cleanly before you touch hardware. Graceful Restart keeps traffic *on* a router while only its control-plane daemon reloads.

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: SR Linux vs FRR Graceful Restart roles</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: restarting router versus helper</summary>
<!-- /only -->

<!-- only: srl -->
SR Linux 25.10 implements RFC 3623 **Helper Mode** (`helper-mode` + `strict-lsa-checking`); FRR 10.4 implements both **Restarting Router** mode (`graceful-restart`, requiring `capability opaque`) and **Helper Mode** (`graceful-restart helper enable`).
<!-- /only -->
<!-- only: frr -->
RFC 3623 gives a router two separate roles:

- A **restarting router** (`graceful-restart` in FRR) announces its restart with a Type 9 Grace-LSA. That is an opaque LSA, so it needs `capability opaque`.
- A **helper** (`graceful-restart helper enable`, plus `capability opaque` so it receives the Grace-LSA) keeps advertising the restarting neighbor as if nothing happened, for the grace period.

FRR 10.4 can do both. Some platforms only help (Nokia SR Linux 25.10 implements Helper Mode only: its Yet Another Next Generation (YANG) model, srl_nokia-ospf.yang, has just helper-mode and `strict-lsa-checking`). This lab mirrors such a mixed network: `r1` and `r3` are configured as helpers only.

With strict LSA checking, a helper aborts the grace period as soon as a topology change would change what it floods to the restarting router. The restarting router's frozen forwarding table may then be wrong.
<!-- /only -->

</details>

### Try it: a planned restart of `r2`

The checks only read configuration. To see Graceful Restart work, restart `r2`'s OSPF daemon yourself. This part is optional and has no check.

<!-- only: srl -->
**1. Turn off Bidirectional Forwarding Detection (BFD) for OSPF on the `r2` links.** The first lab of this series put `ip ospf bfd` on `r2` and `r4`, and `enable-bfd` on `r1`'s link to `r2`. Those lines are still here. When we kept them, the graceful restart failed every time. This is what happened:
<!-- /only -->
<!-- only: frr -->
**1. Turn off Bidirectional Forwarding Detection (BFD) for OSPF on the `r2` links.** The first lab of this series put `ip ospf bfd` on both of `r2`'s links and on `r1`'s and `r4`'s links to `r2`. Those lines are still here. When we kept them, the restart was not graceful:
<!-- /only -->

<!-- only: srl -->
1. Right after the Grace-LSA, `r2`'s BFD session to `r1` went down.
2. `r2` dropped `r1` in the same second (`Full -> Deleted (InactivityTimer)`: FRR's `ospfd` turns a BFD Down into that event).
3. `r2` flooded a new Router-LSA without its `r1` link.
4. Strict LSA checking on `r4` saw a changed Router-LSA, so `r4` left Helper Mode at once with `Last Helper exit Reason :Topology Change`.
5. When `ospfd` stopped, `r4`'s own BFD session went down too, and `r4` deleted `r2` as a neighbor.
<!-- /only -->
<!-- only: frr -->
- As soon as `ospfd` stopped on `r2`, its BFD sessions went down too.
- `r4` deleted `r2` as a neighbor instead of helping it.
- `show ip ospf graceful-restart helper detail` on `r4` then printed `Number of Active neighbours in graceful restart: 1` with no `Neighbour 1` block. It never showed a helper exit, and the count went up by one with each further try (FRR 10.4.1).
<!-- /only -->

<!-- only: srl -->
The *Think about it* box below asks why. Remove BFD from OSPF on the three routers:
<!-- /only -->
<!-- only: frr -->
The *Think about it* box below asks why BFD and Graceful Restart clash. Remove BFD from OSPF on the three routers:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/2.0 failure-detection enable-bfd false
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
interface eth2
 no ip ospf bfd
 no ip ospf bfd profile north
exit
end
```
<!-- /only -->

```on:r2
configure terminal
interface eth1
 no ip ospf bfd
exit
interface eth2
 no ip ospf bfd
exit
end
```

```on:r4
configure terminal
interface eth1
 no ip ospf bfd
exit
end
```

<!-- only: srl -->
**Then send traffic through `r2`, and save its configuration.** If you did the previous lab, `r2` still has `max-metric router-lsa administrative`, so `h1`→`h2` goes south through `r3`. Remove it, then save.
<!-- /only -->
<!-- only: frr -->
Removing BFD resets the OSPF adjacencies once. Wait until `show ip ospf neighbor` on `r2` shows both neighbors `Full` again before you go on.
<!-- /only -->

<!-- only: srl -->
Why save? FRR's `watchfrr` starts the new `ospfd` from the saved configuration. In our first try we skipped `write memory`. The new `ospfd` came back without the Task 1 lines (no `graceful-restart`, no `capability opaque`), so that restart wasn't graceful.
<!-- /only -->
<!-- only: frr -->
**2. Send traffic through `r2`, and save its configuration.** If you did the previous lab, `r2` still has `max-metric router-lsa administrative`, so `h1`→`h2` goes south through `r3`. Remove it, then save.
<!-- /only -->

<!-- only: srl -->
`write memory` may print `Error renaming /etc/frr/frr.conf to /etc/frr/frr.conf.sav: Resource busy` before `[OK]`. The lab mounts `frr.conf` into the container as a single file, so `vtysh` can't keep a backup copy. It still writes the configuration (`Integrated configuration saved to /etc/frr/frr.conf`).
<!-- /only -->
<!-- only: frr -->
Why save? FRR's `watchfrr` starts the new `ospfd` from the saved configuration. In our first try we skipped `write memory`. The new `ospfd` came back without the Task 1 lines (no `graceful-restart`, no `capability opaque`), so that restart wasn't graceful. Saving also keeps step 1's BFD change in the new `ospfd`.

`write memory` prints `Error renaming /etc/frr/frr.conf to /etc/frr/frr.conf.sav: Resource busy` before `[OK]`. The lab mounts `frr.conf` into the container as a single file, so `vtysh` can't keep a backup copy. It still writes the configuration (`Integrated configuration saved to /etc/frr/frr.conf`).
<!-- /only -->

```on:r2
configure terminal
router ospf
 no max-metric router-lsa administrative
exit
end
write memory
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

<!-- only: srl -->
The second and third hops should be `10.0.1.1` (`r2`) and `10.0.3.1` (`r4`). Wait until `show ip ospf neighbor` on `r2` shows both neighbors `Full` before you go on.
<!-- /only -->
<!-- only: frr -->
The second and third hops should be `10.0.1.1` (`r2`) and `10.0.3.1` (`r4`).
<!-- /only -->

<!-- only: srl -->
**2. Keep this card active:**
<!-- /only -->
<!-- only: frr -->
**3. Keep this card active:**
<!-- /only -->

```show
title: Grace-LSA on the r2–r4 link
text: Live. Keep this card active, then announce the restart and stop ospfd on r2. Expect r2's LS Update with the Grace-LSA, r4's LS Acknowledge, the database exchange when the new ospfd starts, and the flush with age 3600.
live: {link: "r4:eth1", filter: "proto 89", match: "LS Update|LS Acknowledge|DB Description", label: "Grace-LSA", color: "#2b8a3e"}
```

<!-- only: srl -->
**3. Announce the restart, then stop `ospfd` within the 120 s grace period.** `graceful-restart prepare ip ospf` sends the Grace-LSAs. The FRR documentation says `ospfd` must then be restarted within the grace period, or the graceful restart fails.
<!-- /only -->
<!-- only: frr -->
**4. Announce the restart, then stop `ospfd` within the 120 s grace period.** `graceful-restart prepare ip ospf` sends the Grace-LSAs. The FRR documentation says `ospfd` must then be restarted within the grace period, or the graceful restart fails.
<!-- /only -->

```on:r2
graceful-restart prepare ip ospf
```

```bash on:r2
kill -TERM $(pidof ospfd)
```

<!-- only: srl -->
**4. Within a few seconds, look at the helper on `r4`:**
<!-- /only -->
<!-- only: frr -->
**5. Within a few seconds, look at the helper on `r4`:**
<!-- /only -->

```on:r4
show ip ospf graceful-restart helper detail
```

This is what we captured on `r4:eth1` in one run (sequence numbers differ in yours). The first packet is `r2`'s Grace-LSA:

```text
10.0.3.0 > 224.0.0.5: OSPFv2, LS-Update, length 64
  Router-ID 10.255.0.2, Backbone Area, Authentication Type: none (0), 1 LSA
  Advertising Router 10.255.0.2, seq 0x80000004, age 1s, length 16
    Link Local Opaque LSA (9), Opaque-Type Graceful restart LSA (3), Opaque-ID 0
    Options: [External, Opaque]
    Grace Period TLV (1), length 4, value: 120s
    Graceful restart Reason TLV (2), length 1, value: Software Restart (1)
```

How the bytes add up:

- The OSPF packet is 64 bytes: the 24-byte OSPF header, a 4-byte LSA count, and one 36-byte LSA.
- `tcpdump`'s `length 16` is the LSA body after its 20-byte header: two TLVs of 8 bytes each.
- RFC 3623 Appendix A defines reason `1` as software restart.

One more rule matters here. RFC 5250 §3 floods opaque LSAs only to opaque-capable neighbors. A neighbor is opaque-capable only if it sets the O-bit in its Database Description packets. So a helper needs opaque capability too, or the Grace-LSA never reaches it.

```figure
type: header
title: The Grace-LSA body we captured from r2 (16 bytes)
fields:
  - {name: Type, bits: 16, value: 1, about: "Grace Period TLV"}
  - {name: Length, bits: 16, value: 4, about: "4 bytes of value"}
  - {name: Grace Period, bits: 32, value: 120, highlight: true, about: "Seconds, counted from the LSA's age 0; FRR's default"}
  - {name: Type, bits: 16, value: 2, about: "Restart Reason TLV"}
  - {name: Length, bits: 16, value: 1, about: "1 byte of value"}
  - {name: Reason, bits: 8, value: 1, highlight: true, about: "1 = software restart (planned)"}
  - {name: Padding, bits: 24, value: 0, about: "Pads the value to a multiple of 4 bytes"}
```

About 10 s after the Grace-LSA, `r4` was helping:

```text
 Number of Active neighbours in graceful restart: 1
 Neighbour 1 :
   Address  : 10.0.3.0
   Routerid : 10.255.0.2
   Received Grace period : 120(in seconds).
   Actual Grace period : 120(in seconds)
   Remaining GraceTime:109(in seconds).
   Graceful restart reason: Software restart.
```

<!-- only: srl -->
`Last Helper exit Reason` describes the previous helper session. It can still say `Topology Change` from an earlier try while the new session is active. In our run with BFD removed, `r4` kept `r2` `Full` with its old uptime (3m12s) during the restart. After `r2` came back, the exit reason read `Successful graceful restart`.

The SR Linux helper `r1` shows it differently, in `show network-instance default protocols ospf neighbor detail`:

- Its neighbor `r2` on `ethernet-1/2.0` read `init` for a moment, when the new `ospfd`'s first Hello arrived.
- Then it read `full` again, with a fresh `Up Time`.
- Afterwards it showed `GR Restart Reason: sw-restart` and a `GR Helper Age`.

`r1`'s own Router-LSA kept the same sequence number through the restart (we captured the database exchange on `r4:eth1`). So `r1` never advertised `r2` as gone.

**Trying again?** Wait a few minutes between restarts. `watchfrr` restarts a daemon at once the first time, but it backs off when the daemon keeps dying. `show watchfrr` on `r2` reports `Min Restart Interval: 60` and `Max Restart Interval: 600`. After several quick tries ours showed `ospfd Down, restarting in 4 seconds (120s backoff interval)`. A 120 s wait is as long as the whole grace period, so a restart like that can't be graceful.

<!-- /only -->
Times from the capture, measured from the Grace-LSA:

| Time | What happened |
|---|---|
| 0 s | `r2` floods the Grace-LSA above, age 1 s |
| 1.0 s | `r4` acknowledges it with an LS Acknowledge. We stopped `ospfd` about now. |
| 6.4 s | The new `ospfd` sends Hellos and the two routers exchange Database Description packets. `r2` sends an LS Request that includes its own Grace-LSA: it re-learns from its neighbor what it advertised before the restart. |
| 12.0 s | `r2` floods the Grace-LSA again with age 3600 (MaxAge): the flush |
| next reading | `r4`: `Last Helper exit Reason :Successful graceful restart` |

How long the new `ospfd` took to start varied: about 5 s in that run and about 15 s in another. A ping from `h1` to `h2` every 0.1 s through `r2` lost 0 of 400 during a restart. On its own that doesn't prove much. This diamond has a second path through `r3`, so traffic could survive a restart without a helper. The helper's own report above is the evidence.

> **Think about it:** What happens if a router restarts **with BFD enabled** on its OSPF links? Look up the BFD **Control Plane Independent (`C`) bit** in RFC 5880 §4.1 and how software vs hardware BFD interacts with OSPF Graceful Restart.

Step through the Predict scenario after Task 1: `r3`–`r4` fails 10 seconds into `r2`'s restart:

<!-- only: srl -->
```show
title: Strict LSA checking aborts Helper Mode on a topology change
text: r1 and r4 are helping r2, which is restarting with a frozen FIB. Then the r3–r4 link fails.
simplifies: Detection, flooding and SPF are compressed; only r1's decision is shown in detail.
start:
  ports:
    r1:e1-2: {text: helping r2, tone: info}
    r4:eth1: {text: helping r2, tone: info}
    r2:eth1: {text: ospfd restarting, tone: warn}
simulate:
  - caption: The r3–r4 link goes down. r4 originates a new Router-LSA without r3, a real topology change.
    links: {r3:e1-2: down}
    send:
      - {from: r4, to: r2, label: "LSU · r4 without r3", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Removed: r3 link}, tag: [Removed]}
  - caption: r2's FIB was frozen before the change and cannot react to it, so forwarding through r2 might now loop or black-hole. With strict LSA checking, a changed topology LSA that r2 would have to receive ends Helper Mode.
    ports: {r1:e1-2: {text: helper aborted, tone: bad}, r4:eth1: {text: helper aborted, tone: bad}}
  - caption: r1 stops pretending. It floods a Router-LSA without r2, and the area recomputes as if r2 had failed.
    send:
      - {from: r1, to: r3, label: "LSU · r1 without r2", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Removed: r2 link}, tag: [Removed]}
  - caption: "With both r2 and r3–r4 gone there is no path to h2 until r2 is Full again: a short, visible outage instead of traffic trusting a stale FIB."
    send: [{path: [h1, r1], label: "dst 192.168.2.10", color: "#e8590c", drop: no route}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Strict LSA checking aborts Helper Mode on a topology change
text: r1 and r4 are helping r2, which is restarting with a frozen FIB. Then the r3–r4 link fails.
simplifies: Detection, flooding and SPF are compressed; only r1's decision is shown in detail.
start:
  ports:
    r1:eth2: {text: helping r2, tone: info}
    r4:eth1: {text: helping r2, tone: info}
    r2:eth1: {text: ospfd restarting, tone: warn}
simulate:
  - caption: The r3–r4 link goes down. r4 originates a new Router-LSA without r3, a real topology change.
    links: {r3:eth2: down}
    send:
      - {from: r4, to: r2, label: "LSU · r4 without r3", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Removed: r3 link}, tag: [Removed]}
  - caption: r2's FIB was frozen before the change and cannot react to it, so forwarding through r2 might now loop or black-hole. With strict LSA checking, a changed topology LSA that r2 would have to receive ends Helper Mode.
    ports: {r1:eth2: {text: helper aborted, tone: bad}, r4:eth1: {text: helper aborted, tone: bad}}
  - caption: r1 stops pretending. It floods a Router-LSA without r2, and the area recomputes as if r2 had failed.
    send:
      - {from: r1, to: r3, label: "LSU · r1 without r2", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Removed: r2 link}, tag: [Removed]}
  - caption: "With both r2 and r3–r4 gone there is no path to h2 until r2 is Full again: a short, visible outage instead of traffic trusting a stale FIB."
    send: [{path: [h1, r1], label: "dst 192.168.2.10", color: "#e8590c", drop: no route}]
```
<!-- /only -->

```quiz
question: "`r3`–`r4` fails 10 seconds into `r2`'s graceful restart. What do the helpers do with strict LSA checking enabled?"
choices:
  - text: "Keep helping until the 120 s grace period ends"
    why: "That's what happens without strict checking, and it risks forwarding through r2's stale FIB."
  - text: "Abort Helper Mode at once and stop advertising r2 as Full"
    correct: true
    why: "A topology change means r2's frozen FIB may be wrong, so RFC 3623 §3.2 has helpers give up and let the network reconverge."
  - text: "Ask r2 to recompute its FIB"
    why: "r2's OSPF daemon is restarting and can't compute anything yet; the helpers can only stop covering for it."
```

<!-- only: srl -->
```quiz
question: "Why must `r2` and `r4` have `capability opaque` but `r1` and `r3` don't need `graceful-restart`?"
choices:
  - text: "The Grace-LSA is a Type 9 opaque LSA, which only the restarting router originates"
    correct: true
    why: "Restarting needs opaque LSAs to announce the grace period. A helper must also receive opaque LSAs (RFC 5250 §3), and SR Linux already advertises that: r2 shows r1's options as 66 *|O|-|-|-|-|E|-, with the O-bit set. So on r1 and r3 the helper-mode switch is enough."
  - text: "Opaque capability is what makes a router a helper"
    why: "Helper Mode is its own switch. Opaque capability is about originating the Grace-LSA."
  - text: "r1 and r3 are ABRs, which can't restart gracefully"
    why: "This lab is a single area. r1 and r3 run SR Linux, which implements Helper Mode only."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why do `r2` and `r4` need `graceful-restart` but `r1` and `r3` don't?"
choices:
  - text: "Only a restarting router originates the Grace-LSA; a helper only has to receive it"
    correct: true
    why: "graceful-restart lets a router announce its own restart. Helping needs graceful-restart helper enable, plus capability opaque so the opaque Grace-LSA is flooded to it at all (RFC 5250 §3)."
  - text: "Opaque capability is what makes a router a helper"
    why: "Helper Mode is its own switch. Opaque capability only lets the router send and receive opaque LSAs such as the Grace-LSA."
  - text: "r1 and r3 are ABRs, which can't restart gracefully"
    why: "This lab is a single area; r1 and r3 are simply configured as helpers only, like platforms that only help."
```
<!-- /only -->

```quiz
question: "How far does `r2`'s Grace-LSA travel?"
choices:
  - text: "Only to its directly connected neighbors, r1 and r4"
    correct: true
    why: "Type 9 opaque LSAs have link-local scope. Only the routers that must help need to hear it."
  - text: "Through the whole area, so every router knows not to reconverge"
    why: "That would be Type 10 (area scope). Others don't need it, because the helpers keep their own LSAs unchanged."
  - text: "Through the whole AS, like an external LSA"
    why: "That would be Type 11. A restart only matters to the restarting router's neighbors."
```

## Summary

- A router's OSPF software can restart while its forwarding table keeps passing packets. Plain OSPF would still drop the
  adjacencies and route around it.
- With Graceful Restart, the restarting router announces itself in a Grace-LSA. Its neighbors, the helpers, keep
  advertising it as Full, so the rest of the area sees no change.
- The Grace-LSA has link-local scope, so only direct neighbors hear it. It carries the grace period and the reason.
- A helper agrees only if it is Full with the restarting router and the grace period fits its own cap.
- Strict LSA checking ends the help as soon as a topology LSA changes, because a frozen forwarding table can't react
  and traffic could loop.
- Graceful Restart keeps traffic on a router while its software reloads. Max-metric moves traffic off a router before
  hardware work.
- You made all four routers helpers with strict LSA checking, and enabled Graceful Restart itself on r2 and r4.
- In the optional restart, Bidirectional Forwarding Detection had to come off r2's links first. With it on, r4 dropped
  r2 instead of helping it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Control plane | The routing software, which exchanges Hellos and runs SPF | Control plane vs forwarding plane during a reload |
| Forwarding plane | The kernel or hardware table that forwards the packets | Control plane vs forwarding plane during a reload |
| Non-Stop Forwarding | The forwarding table keeps passing packets while the routing software restarts | Control plane vs forwarding plane during a reload |
| Restarting Router | The router that announces its restart and comes back within the grace period | Control plane vs forwarding plane during a reload |
| Helper | A neighbor that keeps advertising the restarting router as Full | Control plane vs forwarding plane during a reload |
| Grace-LSA | The link-local Type 9 Opaque LSA that announces a restart | Control plane vs forwarding plane during a reload |
| Opaque LSA | A general-purpose LSA container that lets OSPF be extended | Control plane vs forwarding plane during a reload |
| Grace period | How long, in seconds, the helpers are asked to wait; at most 1800 | Control plane vs forwarding plane during a reload |
| Strict LSA checking | The helper's rule that a changed topology LSA ends the help | Control plane vs forwarding plane during a reload |
| Planned and unplanned restart | The Grace-LSA goes out before the restart, or right after waking up | Control plane vs forwarding plane during a reload |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-convergence-graceful-restart
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-convergence-graceful-restart-frr
```
<!-- /only -->

## Security lens

- Without authentication, an attacker on a link can send a forged Type 9 Grace-LSA with a 1800-second grace period, right before killing a router. The Helpers can then keep a dead router in their Router-LSAs and black-hole traffic until the grace period ends, up to 30 minutes (RFC 3623, Security Considerations: a false Grace-LSA lets an attacker spoof a router that has been withdrawn from service).
- Notice it: `show ip ospf graceful-restart helper detail` (FRR) shows active helper sessions, their remaining grace time, and exit reasons.
<!-- only: srl -->
- Stop it: authenticate OSPF packets, always keep `strict-lsa-checking` enabled, and cap the supported grace period to the shortest time your control plane actually needs to restart.
<!-- /only -->
<!-- only: frr -->
- Stop it: authenticate OSPF packets, always keep strict-lsa-checking enabled, and cap the supported grace period to the shortest time your control plane actually needs to restart.
<!-- /only -->

## Further consideration

1. Why might an operator disable OSPF Graceful Restart on core routers and rely only on **RFC 6987 `max-metric` + redundant paths** for maintenance? RFC 3623 §5 itself doubts that a router can guarantee the sanity of its forwarding table across an unplanned restart. Compare the blast radius of a stale FIB during an unplanned crash against a clean `max-metric` drain.
2. Why does RFC 3623 require `capability opaque` (RFC 5250) on both the restarting router and its helpers before a Grace-LSA can be exchanged?

## Reference

- [RFC 3623 §2–§5 and Appendix A](https://www.rfc-editor.org/rfc/rfc3623.html#section-2): Graceful OSPF Restart: Grace-LSA (Type 9 Opaque) and its TLVs, Helper Mode entry and exit rules (§3.1, §3.2), Strict LSA Checking, unplanned restarts
- [RFC 3623 §5 and Security Considerations](https://www.rfc-editor.org/rfc/rfc3623.html#section-5): doubts about unplanned restarts; the risk of a false Grace-LSA; Appendix B: the suggested 120-second default
- [RFC 5250 §3](https://www.rfc-editor.org/rfc/rfc5250.html#section-3): The OSPF Opaque LSA Option; opaque LSAs are flooded only to neighbors that set the O-bit in their Database Description packets
- [RFC 5880 §4.1](https://www.rfc-editor.org/rfc/rfc5880.html#section-4.1): BFD Control Plane Independent (`C`) bit
<!-- only: srl -->
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `graceful-restart`
- [Nokia SR Linux 25.10 Yet Another Next Generation (YANG) model, srl_nokia-ospf.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): the `graceful-restart` container has only helper-mode and strict-lsa-checking
<!-- /only -->
<!-- only: frr -->
- [Nokia SR Linux 25.10 YANG, srl_nokia-ospf.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): the `graceful-restart` container has only helper-mode and strict-lsa-checking
<!-- /only -->
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): graceful-restart, `capability opaque`, and `graceful-restart prepare ip ospf` (restart `ospfd` within the grace period; default grace period 120 s)
- Live output from this lab series (Dec 2026): `r2`'s Grace-LSA captured on `r4:eth1`, `r4`'s helper detail during and after the restart, the 0-of-400 ping, and the missing `write memory` try
- J. Moy, P. Pillay-Esnault and A. Lindem, ["Graceful OSPF Restart"](https://www.rfc-editor.org/rfc/rfc3623.html), RFC 3623, November 2003: why OSPF normally avoids a restarting router, and when it is safe not to (§1) (Introduction)
- R. Coltun, ["The OSPF Opaque LSA Option"](https://www.rfc-editor.org/rfc/rfc2370.html), RFC 2370, July 1998: Opaque LSAs as a way to extend OSPF (Going deeper: the rules each side follows)
