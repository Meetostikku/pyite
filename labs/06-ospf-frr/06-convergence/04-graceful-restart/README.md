# Graceful Restart and Helper Mode (RFC 3623)

## Scenario

In the last lab you drained transit traffic off `r2` with `max-metric` for a full router reboot. Sometimes, however, only the Open Shortest Path First (OSPF) software process (`ospfd`) needs to reload while the forwarding plane keeps passing packets untouched. In this lab you enable Request for Comments (RFC) 3623 **Graceful Restart** and **Helper Mode** with strict Link-State Advertisement (LSA) checking on all four FRRouting (FRR) routers: `r1` and `r3` only help, while `r2` and `r4` can also restart gracefully themselves.

| Node | Platform | Graceful Restart Role |
|------|----------|-----------------------|
| `r1`, `r3` | FRR | Helper Mode + strict LSA checking |
| `r2`, `r4` | FRR | Restarting Router + Helper Mode + strict LSA checking + Opaque capability |

## Concepts for this lab

In `ospf-convergence-max-metric-frr` you drained transit traffic off `r2` for hardware maintenance; for the full convergence and operations overview, read `ospf-reading-convergence-and-operations`. This lab adds **RFC 3623 Graceful Restart**, **Type 9 Opaque Grace-LSAs**, **Helper Mode**, and **Strict LSA Checking**.

### Control plane vs forwarding plane during a reload

Modern routers separate the **control plane** (the `ospfd` software daemon that exchanges Hellos and runs Shortest Path First (SPF)) from the **forwarding plane** (the kernel or hardware Forwarding Information Base (FIB) that forwards packets). If `ospfd` restarts cleanly during a minor software patch while the FIB keeps forwarding packets (**Non-Stop Forwarding**), normal OSPF would tear down adjacencies and trigger unnecessary reconvergence across the whole network.

Whereas RFC 6987 `max-metric` moves traffic *off* a router before hardware work, **OSPF Graceful Restart (RFC 3623)** keeps traffic *on* the restarting router's live FIB by coordinating two roles — the **Restarting Router** and its neighboring **Helpers**:

1. **Grace-LSA (`Type 9 Opaque LSA`, link-local scope):** Before restarting (a **planned** restart) — or immediately upon waking up (an **unplanned** restart) — the restarting router sends a link-local Type 9 Grace-LSA (`Opaque Type = 3`, requiring **Opaque LSA capability**, RFC 5250). Its body carries three Type-Length-Value (TLV) fields: **Grace Period** (in seconds; RFC 3623 says it should not exceed 1800), **Graceful Restart Reason** (`0` unknown, `1` software restart, `2` software reload/upgrade, `3` switch to redundant control processor), and on multi-access links its **Internet Protocol (IP) Interface Address**.
2. **Helper Mode:** Neighbors with Helper Mode enabled validate the Grace-LSA (they must already be `Full`, and the requested grace period must fit within their supported cap) and keep advertising the restarting router as `Full` in their Router-LSAs and Network-LSAs while it reloads. The rest of the area sees zero topology change.
3. **Clean exit vs Strict LSA Checking (RFC 3623 §3.2):** Once `ospfd` comes back, resynchronizes its Link-State Database (LSDB) to `Full`, and flushes its Grace-LSA with `MaxAge = 3600`, Helpers exit Helper Mode cleanly. However, if any *other* link in the area fails while the restarting router's FIB is frozen — for example, `r3–r4` drops 10 seconds into `r2`'s 120-second reload — forwarding through `r2`'s stale FIB could form a routing loop. With **strict LSA checking** enabled, every Helper immediately aborts Helper Mode on any topology LSA change and removes `r2` from its Router-LSA so the network reconverges safely.

Step through a clean planned restart of `ospfd` on `r2`, with `r1` and `r4` as helpers:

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

Each of those three TLVs has the same layout: a type, a length, then a value padded to a multiple of four bytes.

```figure
type: header
title: One TLV inside the Grace-LSA body (RFC 3623 Appendix A)
fields:
  - {name: Type, bits: 16, highlight: true, about: "Which TLV: 1 Grace Period, 2 Restart Reason, 3 IP Interface Address"}
  - {name: Length, bits: 16, about: "Bytes in the Value, not counting padding"}
  - {name: Value, bits: var, about: "Grace period in seconds (4 bytes), reason code (1 byte), or interface address (4 bytes), padded to 4 bytes"}
```

<details class="deeper"><summary>Going deeper: the rules each side follows (RFC 3623 §2–§5, Appendix A)</summary>

**Before a planned restart (§2.1).** The restarting router makes sure its forwarding table is current and will survive the restart, then originates one Grace-LSA per OSPF interface with LS Age `0`. It deliberately does *not* flush its own LSAs, so they stay in every database while it is away. Receiving a Grace-LSA does not oblige a neighbor to help; the router restarts either way.

**The Grace-LSA's TLVs (Appendix A).** Grace Period (type 1, 4 bytes) and Restart Reason (type 2, 1 byte) must always be present; IP Interface Address (type 3, 4 bytes) is required on broadcast, non-broadcast multi-access (NBMA) and point-to-multipoint segments, where the helper uses it to tell which neighbor is restarting. The grace period runs from the LSA's age `0`, which is why a Grace-LSA never carries DoNotAge. The RFC says the period should not exceed LSRefreshTime (1800 s), so the restarting router's LSAs can't age out meanwhile, and suggests 120 s as a default.

**When a neighbor agrees to help (§3.1).** All of: it is `Full` with the restarting router on that segment; its retransmission list to that router holds no changed LSAs of types 1–5 or 7, only periodic refreshes; the grace period hasn't expired; local policy allows it (for example a maximum grace period, or "planned restarts only"); and it isn't restarting itself.

**When the helper stops (§3.2).** The Grace-LSA is flushed (success), the grace period expires, or the helper installs a changed LSA of types 1–5 or 7 that it would have flooded to the restarting router. That third rule is what FRR and SR Linux call strict LSA checking; the RFC allows an option to turn it off, at the risk of transient loops and black holes. On exit, the helper recalculates the Designated Router (DR), re-originates its Router-LSA (and Network-LSA if it is DR) from the adjacency's real state.

**The restarting router's side (§2.2, §2.3).** It finishes when every adjacency listed in its pre-restart Router-LSA is back, when it receives an LSA that contradicts that Router-LSA (a neighbor that no longer lists it), or when the grace period ends. Then it re-originates its LSAs, reruns SPF, this time installing the results, and removes stale forwarding entries.

**Unplanned restarts (§5).** After a crash the router sends its Grace-LSAs *before* its first Hello, with reason `0` (unknown) or `3` (switch to redundant control processor), so helpers can decide whether to trust a forwarding table that survived a crash.

</details>

### Reading `show ip ospf graceful-restart helper detail` on FRR

In `show ip ospf graceful-restart helper detail`, `Graceful restart helper support enabled` confirms Helper Mode is active, `Strict LSA check is enabled` confirms loop protection, `Helper supported for Planned and Unplanned Restarts` lists accepted restart triggers, and `Supported Graceful restart interval: 1800` shows the maximum grace period the Helper will honour. On a restarting-capable router (`r2`, `r4`), `show running-config` shows `graceful-restart` (the default grace period of `120` seconds is not printed) and `capability opaque` under `router ospf`; without `capability opaque` the router could not originate the Type 9 Grace-LSA at all.

Step through the same restart before Task 1, when `r1` isn't a helper:

```show
title: Without a helper, a restart is just a failure
text: Before Task 1, r1 has Helper Mode disabled. r2 restarts ospfd.
simplifies: Shown with r1 only; the dead-interval wait is compressed into one step.
simulate:
  - caption: r2's Grace-LSA reaches r1, but r1 isn't a helper, so it doesn't change r1's behaviour at all.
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

## Before you start

- `ospf-convergence-max-metric-frr`: RFC 6987 stub-router `max-metric` maintenance draining.

## Graceful Restart and Helper Mode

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

**Predict.** If `r2` enters Graceful Restart and another link (`r3–r4`) goes down 10 seconds later, what will Helper `r1` do with `strict-lsa-checking` enabled — and why?

**Task 1.** Enable RFC 3623 Graceful Restart Helper Mode with strict LSA checking on `r1` and `r3`, and enable Opaque LSA capability, Graceful Restart, and Helper Mode with strict LSA checking on `r2` and `r4`:

```on:r1
configure terminal
router ospf
 graceful-restart helper enable
 graceful-restart helper strict-lsa-checking
exit
end
```

```on:r3
configure terminal
router ospf
 graceful-restart helper enable
 graceful-restart helper strict-lsa-checking
exit
end
```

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

Verify Graceful Restart state on a helper (`r1`) and a restart-capable router (`r4`):

```on:r1
show ip ospf graceful-restart helper detail
```

```on:r4
show ip ospf graceful-restart helper detail
```

Before Task 1, `r4` reports `Graceful restart helper support disabled.` Notice that its second line already says `Strict LSA check is enabled.`: FRR turns strict checking on by default, so the `strict-lsa-checking` line in Task 1 states the default explicitly. After Task 1, `r4` shows:

```text
 Graceful restart helper support enabled.
 Strict LSA check is enabled.
 Helper supported for Planned and Unplanned Restarts.
 Supported Graceful restart interval: 1800(in seconds).
```

### What happened

Every router in the diamond can now act as an RFC 3623 Helper with strict LSA checking, and `r2` and `r4` also have both Opaque LSA capability and Graceful Restart enabled so they can originate Type 9 Grace-LSAs on a planned restart. Notice how Graceful Restart and RFC 6987 `max-metric` serve complementary goals: `max-metric` moves traffic *off* a router cleanly before touching hardware, whereas Graceful Restart keeps traffic *on* a router while only its control-plane daemon reloads.

<details class="deeper"><summary>Going deeper: restarting router versus helper</summary>

RFC 3623 gives a router two separate roles. A **restarting router** (`graceful-restart` in FRR) announces its restart with a Type 9 Grace-LSA, an opaque LSA, so it needs `capability opaque`. A **helper** (`graceful-restart helper enable`) keeps advertising the restarting neighbor as if nothing happened for the grace period. FRR 10.4 can do both; some platforms only help (Nokia SR Linux 25.10 implements Helper Mode only). This lab mirrors such a mixed network: `r1` and `r3` are configured as helpers only. With strict LSA checking, a helper aborts the grace period as soon as a topology change would change what it floods to the restarting router, because the restarting router's frozen forwarding table may then be wrong.

</details>

> **Think about it:** What happens if a router restarts **with Bidirectional Forwarding Detection (BFD) enabled** on its OSPF links? Look up the BFD **Control Plane Independent (`C`) bit** in RFC 5880 §4.1 and how software vs hardware BFD interacts with OSPF Graceful Restart.

Step through the Predict scenario after Task 1: `r3`–`r4` fails 10 seconds into `r2`'s restart:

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

```quiz
question: "Why must `r2` and `r4` have `capability opaque` but `r1` and `r3` don't need `graceful-restart`?"
choices:
  - text: "The Grace-LSA is a Type 9 opaque LSA, which only the restarting router originates"
    correct: true
    why: "Restarting needs opaque LSAs to announce the grace period. Helping only needs graceful-restart helper enable."
  - text: "Opaque capability is what makes a router a helper"
    why: "Helper Mode is its own switch. Opaque capability is about originating the Grace-LSA."
  - text: "r1 and r3 are ABRs, which can't restart gracefully"
    why: "This lab is a single area; r1 and r3 are simply configured as helpers only, like platforms that only help."
```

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-convergence-graceful-restart-frr
```

## Security lens

- Without authentication, an attacker on a link can send a forged Type 9 Grace-LSA with a 1800-second grace period right before killing a router, tricking Helpers into keeping a dead router in their Router-LSAs and black-holing traffic for up to 30 minutes.
- Notice it: `show ip ospf graceful-restart helper detail` (FRR) shows active helper sessions, their remaining grace time, and exit reasons.
- Stop it: authenticate OSPF packets, always keep `strict-lsa-checking` enabled, and cap the supported grace period to the shortest time your control plane actually needs to restart.

## Further consideration

1. Many large operators disable OSPF Graceful Restart on core routers and rely exclusively on **RFC 6987 `max-metric` + redundant paths** for maintenance. Why? Compare the blast radius of a stale FIB during an unplanned crash against a clean `max-metric` drain.
2. Why does RFC 3623 require `capability opaque` (RFC 5250) on both the restarting router and its helpers before a Grace-LSA can be exchanged?

## Reference

- [RFC 3623 §2–§3](https://www.rfc-editor.org/rfc/rfc3623#section-2): Graceful OSPF Restart — Grace-LSA (Type 9 Opaque), Helper Mode, and Strict LSA Checking
- [RFC 5250](https://www.rfc-editor.org/rfc/rfc5250): The OSPF Opaque LSA Option
- [RFC 5880 §4.1](https://www.rfc-editor.org/rfc/rfc5880#section-4.1): BFD Control Plane Independent (`C`) bit
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `graceful-restart` and `capability opaque`
- [RFC 3623 §2–§5 and Appendix A](https://www.rfc-editor.org/rfc/rfc3623#section-3.1): helper entry and exit rules, Grace-LSA TLVs, unplanned restarts
