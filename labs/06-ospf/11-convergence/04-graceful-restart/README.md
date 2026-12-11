# Graceful Restart and Helper Mode (RFC 3623)

## Scenario

In the last lab you drained transit traffic off `r2` with `max-metric` for a full router reboot. Sometimes, however, only the Open Shortest Path First (OSPF) software process (`ospfd`) needs to reload while the forwarding plane keeps passing packets untouched. In this lab you enable Request for Comments (RFC) 3623 **Graceful Restart** and **Helper Mode** with strict Link-State Advertisement (LSA) checking across all four Nokia SR Linux and FRRouting (FRR) routers.

| Node | Platform | Graceful Restart Role |
|------|----------|-----------------------|
| `r1`, `r3` | SR Linux | Helper Mode + strict LSA checking |
| `r2`, `r4` | FRR | Restarting Router + Helper Mode + strict LSA checking + Opaque capability |

## Concepts for this lab

In `ospf-convergence-max-metric` you drained transit traffic off `r2` for hardware maintenance; for the full convergence and operations overview, read `ospf-reading-convergence-and-operations`. This lab adds **RFC 3623 Graceful Restart**, **Type 9 Opaque Grace-LSAs**, **Helper Mode**, and **Strict LSA Checking**.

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

<details class="deeper"><summary>Going deeper: the rules each side follows (RFC 3623 §2–§5, Appendix A)</summary>

**Before a planned restart (§2.1).** The restarting router makes sure its forwarding table is current and will survive the restart, then originates one Grace-LSA per OSPF interface with LS Age `0`. It deliberately does *not* flush its own LSAs, so they stay in every database while it is away. Receiving a Grace-LSA does not oblige a neighbor to help; the router restarts either way.

**The Grace-LSA's TLVs (Appendix A).** Grace Period (type 1, 4 bytes) and Restart Reason (type 2, 1 byte) must always be present; IP Interface Address (type 3, 4 bytes) is required on broadcast, non-broadcast multi-access (NBMA) and point-to-multipoint segments, where the helper uses it to tell which neighbor is restarting. The grace period runs from the LSA's age `0`, which is why a Grace-LSA never carries DoNotAge. The RFC says the period should not exceed LSRefreshTime (1800 s), so the restarting router's LSAs can't age out meanwhile, and suggests 120 s as a default.

**When a neighbor agrees to help (§3.1).** All of: it is `Full` with the restarting router on that segment; its retransmission list to that router holds no changed LSAs of types 1–5 or 7, only periodic refreshes; the grace period hasn't expired; local policy allows it (for example a maximum grace period, or "planned restarts only"); and it isn't restarting itself.

**When the helper stops (§3.2).** The Grace-LSA is flushed (success), the grace period expires, or the helper installs a changed LSA of types 1–5 or 7 that it would have flooded to the restarting router. That third rule is what FRR and SR Linux call strict LSA checking; the RFC allows an option to turn it off, at the risk of transient loops and black holes. On exit, the helper recalculates the Designated Router (DR), re-originates its Router-LSA (and Network-LSA if it is DR) from the adjacency's real state.

**The restarting router's side (§2.2, §2.3).** It finishes when every adjacency listed in its pre-restart Router-LSA is back, when it receives an LSA that contradicts that Router-LSA (a neighbor that no longer lists it), or when the grace period ends. Then it re-originates its LSAs, reruns SPF, this time installing the results, and removes stale forwarding entries.

**Unplanned restarts (§5).** After a crash the router sends its Grace-LSAs *before* its first Hello, with reason `0` (unknown) or `3` (switch to redundant control processor), so helpers can decide whether to trust a forwarding table that survived a crash.

</details>

### Reading `show ip ospf graceful-restart helper detail` on FRR

In `show ip ospf graceful-restart helper detail`, `Graceful restart helper support enabled` confirms Helper Mode is active, `Strict LSA check is enabled` confirms loop protection, `Helper supported for Planned and Unplanned Restarts` lists accepted restart triggers, and `Supported Graceful restart interval: 1800` shows the maximum grace period the Helper will honour. On SR Linux, `info from state network-instance default protocols ospf instance main graceful-restart` confirms `helper-mode true` and `strict-lsa-checking true`.

Step through the same restart before Task 1, when `r1` isn't a helper:

```show
title: Without a helper, a restart is just a failure
text: Before Task 1, r1 (SR Linux) has Helper Mode disabled. r2 restarts ospfd.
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
    ports: {r1:e1-2: {text: helper disabled, tone: muted}}
  - caption: r2's Hellos stop while ospfd restarts. When r1's dead interval expires, r1 drops r2 and floods a new Router-LSA without it.
    ports: {r1:e1-2: {text: r2 Down, tone: bad}}
    send:
      - {from: r1, to: r3, label: "LSU · r1 without r2", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Removed: r2 link}, tag: [Removed]}
  - caption: The whole area runs SPF and traffic moves south, even though r2's FIB could have kept forwarding. When r2 returns, everything reconverges a second time.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
```

## Before you start

- `ospf-convergence-max-metric`: RFC 6987 stub-router `max-metric` maintenance draining.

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

**Task 1.** Enable RFC 3623 Graceful Restart Helper Mode with strict LSA checking on SR Linux (`r1`, `r3`), and enable Opaque LSA capability, Graceful Restart, and Helper Mode with strict LSA checking on FRR (`r2`, `r4`):

```on:r1
enter candidate
set / network-instance default protocols ospf instance main graceful-restart helper-mode true
set / network-instance default protocols ospf instance main graceful-restart strict-lsa-checking true
commit now
```

```on:r3
enter candidate
set / network-instance default protocols ospf instance main graceful-restart helper-mode true
set / network-instance default protocols ospf instance main graceful-restart strict-lsa-checking true
commit now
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

Verify Graceful Restart state on both SR Linux and FRR:

```on:r1
info from state network-instance default protocols ospf instance main graceful-restart
```

```on:r4
show ip ospf graceful-restart helper detail
```

On `r4`, you should see:

```text
 Graceful restart helper support enabled.
 Strict LSA check is enabled.
 Helper supported for Planned and Unplanned Restarts.
 Supported Graceful restart interval: 1800(in seconds).
```

### What happened

Every router in the diamond can now act as an RFC 3623 Helper with strict LSA checking, and the FRR routers (`r2`, `r4`) have both Opaque LSA capability and Graceful Restart enabled so they can originate Type 9 Grace-LSAs on a planned restart. Notice how Graceful Restart and RFC 6987 `max-metric` serve complementary goals: `max-metric` moves traffic *off* a router cleanly before touching hardware, whereas Graceful Restart keeps traffic *on* a router while only its control-plane daemon reloads.

<details class="deeper"><summary>Going deeper: SR Linux vs FRR Graceful Restart roles</summary>

SR Linux 25.10 implements RFC 3623 **Helper Mode** (`helper-mode` + `strict-lsa-checking`); FRR 10.4 implements both **Restarting Router** mode (`graceful-restart`, requiring `capability opaque`) and **Helper Mode** (`graceful-restart helper enable`).

</details>

### Try it: a planned restart of `r2`

The checks only read configuration. To see Graceful Restart work, restart `r2`'s OSPF daemon yourself. This part is optional and has no check.

**1. Turn off Bidirectional Forwarding Detection (BFD) for OSPF on the `r2` links.** The first lab of this series put `ip ospf bfd` on `r2` and `r4`, and `enable-bfd` on `r1`'s link to `r2`, and those lines are still here. When we kept them, the graceful restart failed every time. Right after the Grace-LSA, `r2`'s BFD session to `r1` went down, and `r2` dropped `r1` in the same second (`Full -> Deleted (InactivityTimer)`: FRR's `ospfd` turns a BFD Down into that event). `r2` then flooded a new Router-LSA without its `r1` link. Strict LSA checking on `r4` saw a changed Router-LSA, so `r4` left Helper Mode at once with `Last Helper exit Reason :Topology Change`. When `ospfd` stopped, `r4`'s own BFD session went down too, and `r4` deleted `r2` as a neighbour. The *Think about it* box below asks why. Remove BFD from OSPF on the three routers:

```on:r1
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/2.0 failure-detection enable-bfd false
commit now
```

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

**Then send traffic through `r2`, and save its configuration.** If you did the previous lab, `r2` still has `max-metric router-lsa administrative`, so `h1`→`h2` goes south through `r3`. Remove it, then save: FRR's `watchfrr` starts the new `ospfd` from the saved configuration. In our first try we skipped `write memory`, and the new `ospfd` came back without the Task 1 lines (no `graceful-restart`, no `capability opaque`), so that restart wasn't graceful. `write memory` may print `Error renaming /etc/frr/frr.conf to /etc/frr/frr.conf.sav: Resource busy` before `[OK]`: the lab mounts `frr.conf` into the container as a single file, so `vtysh` can't keep a backup copy, but it still writes the configuration (`Integrated configuration saved to /etc/frr/frr.conf`).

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

The second and third hops should be `10.0.1.1` (`r2`) and `10.0.3.1` (`r4`). Wait until `show ip ospf neighbor` on `r2` shows both neighbours `Full` before you go on.

**2. Keep this card active:**

```show
title: Grace-LSA on the r2–r4 link
text: Live. Keep this card active, then announce the restart and stop ospfd on r2. Expect r2's LS Update with the Grace-LSA, r4's LS Acknowledge, the database exchange when the new ospfd starts, and the flush with age 3600.
live: {link: "r4:eth1", filter: "proto 89", match: "LS Update|LS Acknowledge|DB Description", label: "Grace-LSA", color: "#2b8a3e"}
```

**3. Announce the restart, then stop `ospfd` within the 120 s grace period.** `graceful-restart prepare ip ospf` sends the Grace-LSAs; the FRR documentation says `ospfd` must then be restarted within the grace period, or the graceful restart fails.

```on:r2
graceful-restart prepare ip ospf
```

```bash on:r2
kill -TERM $(pidof ospfd)
```

**4. Within a few seconds, look at the helper on `r4`:**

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

The OSPF packet is 64 bytes: the 24-byte OSPF header, a 4-byte LSA count, and one 36-byte LSA. `tcpdump`'s `length 16` is the LSA body after its 20-byte header: two TLVs of 8 bytes each. RFC 3623 Appendix A defines reason `1` as software restart. RFC 5250 §3 floods opaque LSAs only to opaque-capable neighbours, and a neighbour is opaque-capable only if it sets the O-bit in its Database Description packets. So a helper needs opaque capability too, or the Grace-LSA never reaches it.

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

`Last Helper exit Reason` describes the previous helper session, so it can still say `Topology Change` from an earlier try while the new session is active. In our run with BFD removed, `r4` kept `r2` `Full` with its old uptime (3m12s) during the restart, and after `r2` came back the exit reason read `Successful graceful restart`. The SR Linux helper `r1` shows it differently: in `show network-instance default protocols ospf neighbor detail` its neighbour `r2` on `ethernet-1/2.0` read `init` for a moment when the new `ospfd`'s first Hello arrived, then `full` again with a fresh `Up Time`, and afterwards `GR Restart Reason: sw-restart` and a `GR Helper Age`. `r1`'s own Router-LSA kept the same sequence number through the restart (we captured the database exchange on `r4:eth1`), so `r1` never advertised `r2` as gone.

**Trying again?** Wait a few minutes between restarts. `watchfrr` restarts a daemon at once the first time, but it backs off when the daemon keeps dying: `show watchfrr` on `r2` reports `Min Restart Interval: 60` and `Max Restart Interval: 600`. After several quick tries ours showed `ospfd Down, restarting in 4 seconds (120s backoff interval)`. A 120 s wait is as long as the whole grace period, so a restart like that can't be graceful.

Times from the capture, measured from the Grace-LSA:

| Time | What happened |
|---|---|
| 0 s | `r2` floods the Grace-LSA above, age 1 s |
| 1.0 s | `r4` acknowledges it with an LS Acknowledge. We stopped `ospfd` about now. |
| 6.4 s | The new `ospfd` sends Hellos and the two routers exchange Database Description packets. `r2` sends an LS Request that includes its own Grace-LSA: it re-learns what it advertised before the restart from its neighbour. |
| 12.0 s | `r2` floods the Grace-LSA again with age 3600 (MaxAge): the flush |
| next reading | `r4`: `Last Helper exit Reason :Successful graceful restart` |

How long the new `ospfd` took to start varied: about 5 s in that run and about 15 s in another. A ping from `h1` to `h2` every 0.1 s through `r2` lost 0 of 400 during a restart. On its own that doesn't prove much: this diamond has a second path through `r3`, so traffic could survive a restart without a helper. The helper's own report above is the evidence.

> **Think about it:** What happens if a router restarts **with Bidirectional Forwarding Detection (BFD) enabled** on its OSPF links? Look up the BFD **Control Plane Independent (`C`) bit** in RFC 5880 §4.1 and how software vs hardware BFD interacts with OSPF Graceful Restart.

Step through the Predict scenario after Task 1: `r3`–`r4` fails 10 seconds into `r2`'s restart:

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
    why: "Restarting needs opaque LSAs to announce the grace period. A helper must also receive opaque LSAs (RFC 5250 §3), and SR Linux already advertises that: r2 shows r1's options as 66 *|O|-|-|-|-|E|-, with the O-bit set. So on r1 and r3 the helper-mode switch is enough."
  - text: "Opaque capability is what makes a router a helper"
    why: "Helper Mode is its own switch. Opaque capability is about originating the Grace-LSA."
  - text: "r1 and r3 are ABRs, which can't restart gracefully"
    why: "This lab is a single area. r1 and r3 run SR Linux, which implements Helper Mode only."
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
labctl check ospf-convergence-graceful-restart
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
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `graceful-restart`
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `graceful-restart` and `capability opaque`
- [RFC 3623 §2–§5 and Appendix A](https://www.rfc-editor.org/rfc/rfc3623#section-3.1): helper entry and exit rules, Grace-LSA TLVs, unplanned restarts
- [RFC 5250 §3](https://www.rfc-editor.org/rfc/rfc5250#section-3): opaque LSAs are flooded only to neighbours that set the O-bit in their Database Description packets
- [FRR OSPFv2: `graceful-restart prepare ip ospf`](https://docs.frrouting.org/en/latest/ospfd.html): restart `ospfd` within the grace period; default grace period 120 s
- Live output from this lab series (Dec 2026): `r2`'s Grace-LSA captured on `r4:eth1`, `r4`'s helper detail during and after the restart, the 0-of-400 ping, and the missing `write memory` try
