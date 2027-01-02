# LSP lifetime, refresh, purges, and RFC 6232 POI

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol: every
router floods a Link State Protocol Data Unit (LSP) describing its links (`isis-primer`), and
`isis-reading-operations-security` walks through the tools for running it. In `overload-bit` you
drained traffic off a router without touching its links.

**Every LSP has an expiry clock.** An LSP is the packet in which a router describes its links and prefixes. Each copy of it, on every router, carries a countdown. If the owner stops refreshing it, the copy eventually runs out and is thrown away, so a dead router's information can't linger forever.

**Where it came from.** The countdown and its 20-minute maximum come from the International
Organization for Standardization (ISO) standard for IS-IS ([Request for Comments (RFC) 1142 §7.3.21](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.21)).
A way for a purge to name its sender came much later, with RFC 6232 in May 2011; a fold in Concepts
tells the field experience behind it.

**Where this lab fits.** This lab tunes **how long an LSP lives and how often it is refreshed**, and adds **purge attribution**: a purge that names its sender. It is the second of five labs in the operations series,
after `overload-bit`; `spf-backoff-throttling` comes next.

## Before you start

<!-- only: srl -->
- `isis-reading-operations-security`: Link State Protocol Data Unit (LSP) countdown lifetimes, refresh intervals, ZeroAgeLifetime, and Request for Comments (RFC) 6232 Purge Originator Identification (POI).
- `isis-operations-convergence-overload-bit`: the Intermediate System to Intermediate System (IS-IS) overload bit and reload safety.
<!-- /only -->
<!-- only: frr -->
- `isis-reading-operations-security`: Link State Protocol Data Unit (LSP) lifetime, refresh, purges and Request for Comments (RFC) 6232 Purge Originator Identification (POI).
- `isis-operations-convergence-overload-bit-frr`: the Intermediate System to Intermediate System (IS-IS) overload bit and reload safety.
<!-- /only -->

## Scenario

<!-- only: srl -->
`r2` is now cleanly drained with the Overload (`OL`) bit, so `h1 ↔ h2` traffic crosses the south path (`r1–r3–r4`). `r1` has on-boot overload protection configured. Every router still runs the default LSP timers (`1200 s` lifetime, `600 s` or `900 s` refresh), and no purge says who sent it. In this lab you extend the LSP lifetime and refresh timers on all four routers and enable RFC 6232 POI.
<!-- /only -->
<!-- only: frr -->
`r2` is now cleanly drained with the Overload (`OL`) bit, so `h1 ↔ h2` traffic crosses the south path (`r1–r3–r4`). `r1` has on-startup overload protection configured. Every router still runs the default LSP timers (`1200 s` lifetime, `900 s` refresh), and no purge says who sent it. In this lab you extend the LSP lifetime and refresh timers on all four routers and enable RFC 6232 POI.
<!-- /only -->

| Node | Platform | Default lifetime / refresh | Target lifetime / refresh |
|------|----------|----------------------------|---------------------------|
<!-- only: srl -->
| `r1`, `r3` | Nokia Service Router Linux (SR Linux) | `1200 s` / `600 s` | `3600 s` / `1800 s` + POI |
| `r2`, `r4` | FRRouting (FRR) | `1200 s` / `900 s` | `3600 s` / `1800 s` + POI |
<!-- /only -->
<!-- only: frr -->
| `r1`–`r4` | FRRouting (FRR) | `1200 s` / `900 s` | `3600 s` / `1800 s` + POI |
<!-- /only -->

## Concepts for this lab

**How the clock works.** The field is a 16-bit **`Remaining Lifetime`**: at most `65535 s`, `1200 s` by default (International Organization for Standardization, ISO/IEC 10589 §7.3.21, which fixes MaxAge at 20 minutes: [RFC 1142 §7.3.21](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.21)). It counts **down** toward `0`, on every router independently.

Open Shortest Path First (OSPF) does the opposite: its Link-State Advertisements (LSAs) count their age **up** from `0` to MaxAge, which is 1 hour (`3600 s`; [RFC 2328 §12.1.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-12) and Appendix B).

<!-- only: srl -->
Before an IS-IS LSP reaches zero, its owner raises the sequence number, which marks a newer version, and floods a fresh copy. It does that every refresh interval (default `900 s` on FRR, `600 s` on SR Linux; see Reference), and each refresh resets every neighbor's countdown to the maximum lifetime.
<!-- /only -->
<!-- only: frr -->
Before an IS-IS LSP reaches zero, its owner raises the sequence number, which marks a newer version, and floods a fresh copy. It does that every `lsp-refresh-interval` (default `900 s` on FRR), and each refresh resets every neighbor's countdown to `max-lsp-lifetime`.
<!-- /only -->

**Why tune it.** Every refresh floods each router's LSPs again, so a longer refresh interval means less steady background flooding (the fold below works out an example). This lab raises the lifetime to **`3600 s`** and the refresh to **`1800 s`**.

<!-- only: srl -->
Keep the refresh well below the lifetime: ISO/IEC 10589 only requires it to be shorter than MaxAge ([RFC 1142 §7.3.21](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.21)), FRR refuses a refresh less than `300 s` below the lifetime, and SR Linux's default is half the lifetime ([SR Linux IS-IS guide](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html)). If a refresh ever arrives after `Remaining Lifetime` reaches `0`, neighbors purge the router's LSP and drop all its routes.
<!-- /only -->
<!-- only: frr -->
Keep `lsp-refresh-interval` well below `max-lsp-lifetime`: ISO/IEC 10589 only requires the refresh to be shorter than MaxAge ([RFC 1142 §7.3.21](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.21)), and FRR refuses a refresh less than `300 s` below the lifetime ([FRR model, written in Yet Another Next Generation (YANG)](https://github.com/FRRouting/frr/blob/frr-10.4.1/yang/frr-isisd.yang)). If a refresh ever arrives after `Remaining Lifetime` reaches `0`, neighbors purge the router's LSP and drop all its routes.
<!-- /only -->

<!-- only: srl -->
Step through one LSP's life on a neighbor, with SR Linux's defaults on `r1`:
<!-- /only -->
<!-- only: frr -->
Step through one LSP's life on a neighbor, with FRR's defaults:
<!-- /only -->

<!-- only: srl -->
```show
title: r1.00-00 counting down on r2
text: r2's copy of r1's LSP in one run of this lab, before Task 1. r1's summary read LSP Lifetime 1200, LSP Refresh 600.
simplifies: Five readings of r2's show isis database, about 35 s apart; only r1's row is shown.
scene:
  type: lanes
  from: "isis-operations-convergence-lsp-lifetime-poi, r2 show isis database + capture on r2 eth1"
  lanes: [{seq: "sequence"}, {hold: "time left on r2"}]
  slots: [{a: "+0 s"}, {b: "+38 s"}, {c: "+76 s"}, {d: "+112 s"}, {e: "+147 s"}]
simulate:
  - caption: r2 holds r1's LSP, version 0x00000007, with 1133 s left (the Holdtime column). r2 counts it down on its own clock.
    pins: {now: a}
    mark: {seq.a: {text: "0x00000007", tone: info}, hold.a: {text: "1133 s", tone: ok}}
  - caption: Nothing arrives from r1, so the same copy just counts down, about one second per second.
    pins: {now: c}
    mark: {seq.b: {text: "0x00000007", tone: muted}, hold.b: {text: "1095 s", tone: ok}, seq.c: {text: "0x00000007", tone: muted}, hold.c: {text: "1060 s", tone: ok}}
  - caption: Still the same version, 1024 s left.
    pins: {now: d}
    mark: {seq.d: {text: "0x00000007", tone: muted}, hold.d: {text: "1024 s", tone: warn}}
  - caption: At +121 s r1 flooded a new version, 0x00000008, with its lifetime back at 1200. r2 replaced its copy, and 26 s later it reads 1167. In this run the new version came because r1's overload-on-boot timer ended. r1's 600 s refresh resets the clock the same way.
    pins: {now: e}
    mark: {seq.e: {text: "0x00000008", tone: ok}, hold.e: {text: "1167 s", tone: ok}}
  - caption: With refresh 600 and lifetime 1200, each refresh arrives with about 600 s still left on the old copy. If one ever came after 0, r2 would purge the copy and drop the routes through r1.
```
<!-- /only -->
<!-- only: frr -->
```show
title: r1.00-00 counting down on r2
text: r2's copy of r1's LSP in one run of this lab, before Task 1, with FRR's default lifetime and refresh.
simplifies: Five readings of r2's show isis database, about 32 s apart; only r1's row is shown.
scene:
  type: lanes
  from: "isis-operations-convergence-lsp-lifetime-poi-frr, r2 show isis database, pyite/frr image"
  lanes: [{seq: "sequence"}, {hold: "time left on r2"}]
  slots: [{a: "+0 s"}, {b: "+32 s"}, {c: "+64 s"}, {d: "+95 s"}, {e: "+127 s"}]
simulate:
  - caption: r2 holds r1's LSP, version 0x00000003, with 1152 s left (the Holdtime column). r2 counts it down on its own clock.
    pins: {now: a}
    mark: {seq.a: {text: "0x00000003", tone: info}, hold.a: {text: "1152 s", tone: ok}}
  - caption: Nothing arrives from r1, so the same copy just counts down, one second per second.
    pins: {now: c}
    mark: {seq.b: {text: "0x00000003", tone: muted}, hold.b: {text: "1120 s", tone: ok}, seq.c: {text: "0x00000003", tone: muted}, hold.c: {text: "1088 s", tone: ok}}
  - caption: Still the same version, 1057 s and then 1025 s left. Over 127 s the copy lost exactly 127 s.
    pins: {now: e}
    mark: {seq.d: {text: "0x00000003", tone: muted}, hold.d: {text: "1057 s", tone: ok}, seq.e: {text: "0x00000003", tone: muted}, hold.e: {text: "1025 s", tone: warn}}
  - caption: r1 refreshes before the copy runs out, flooding the same LSP with the sequence number one higher and a fresh lifetime. With FRR's default refresh 900 s and lifetime 1200 s, each refresh arrives with about 300 s still left on the old copy. If one ever came after 0, r2 would purge the copy and drop the routes through r1.
```
<!-- /only -->

<!-- only: srl -->
**Purges: deleting an LSP on purpose.** Sometimes an LSP must go before its clock runs out, for example after an interface removal or a pseudonode handover, when another router takes over the LSP that stands for a shared Local Area Network (LAN). Then the router floods a **purge**. A purge is just the LSP header with `Remaining Lifetime = 0` and no Type-Length-Value (TLV) fields. With POI on, it carries TLV 13 and the hostname. A copy whose countdown expires is purged the same way. SR Linux shows and re-floods purges with checksum `0`; FRR writes a computed checksum.
<!-- /only -->
<!-- only: frr -->
**Purges: deleting an LSP on purpose.** Sometimes an LSP must go before its clock runs out, for example after an interface removal or a pseudonode handover, when another router takes over the LSP that stands for a shared Local Area Network (LAN). Then the router floods a **purge**: just the LSP header with `Remaining Lifetime = 0` and the body removed. A copy whose countdown expires is purged the same way.
<!-- /only -->

**ZeroAgeLifetime.** Every neighbor keeps that zero-lifetime header for **`ZeroAgeLifetime` (`60 s`)** before deleting it from its Link-State Database (LSDB). ISO/IEC 10589 asks only that the header be kept until the zero-lifetime LSP has been safely propagated to all neighbors ([RFC 1142 §7.3.21](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.21)).

<!-- only: srl -->
SR Linux 25.10 holds a received purge longer: in `isis-broadcast-dis-dis-election-preemption` it counted a purged pseudonode down from about 1,200 s, while FRR dropped it after 60 s. A purge FRR sends itself, when a copy it holds runs out, stays longer still: in one run of this lab, `r2` still listed an expired `r4.00-00` more than 3 minutes after purging it, its Holdtime in parentheses counting down from about 3600.

<!-- /only -->
**Who sent this purge?** Originally, ISO 10589 purges never said who sent them. If a router purged *another* router's LSP, the purge flooded through the whole area and nothing recorded which router started it ([RFC 6232 §1](https://www.rfc-editor.org/rfc/rfc6232.html#section-1)).

<details class="deeper"><summary>Going deeper: where purge attribution came from</summary>

Fang Wei, Yue Qin and Zhenqiang Li of China Mobile wrote RFC 6232 in May 2011 with Tony Li of Cisco and Jie Dong of Huawei. They cite field experience: routers had been seen purging LSPs they shouldn't have. Every case came from a fault in an implementation, or from an implementation older than a correction to the standard, which still purged an LSP when it received a corrupted copy ([RFC 6232 §1](https://www.rfc-editor.org/rfc/rfc6232.html#section-1)).

</details>

<!-- only: srl -->
**RFC 6232 §3** closed that gap with **TLV 13 (*Purge Originator Identification, POI*)**. A router that generates a purge (an LSP with `Remaining Lifetime = 0`) SHOULD stamp its own 6-byte System ID into it, and a router that receives a purge without TLV 13 SHOULD add one carrying its own System ID and that of the neighbor it received the purge from.
<!-- /only -->
<!-- only: frr -->
**RFC 6232 §3** closed that gap with Type-Length-Value (TLV) 13, **Purge Originator Identification (POI)**. A router that generates a purge (an LSP with `Remaining Lifetime = 0`) SHOULD stamp its own 6-byte System ID into it, and a router that receives a purge without TLV 13 SHOULD add one carrying its own System ID and that of the neighbor it received the purge from. In FRR you turn it on with `purge-originator` under `router isis`.
<!-- /only -->

The need came from the field: faulty implementations had been seen purging LSPs that they should not have purged ([RFC 6232 §1](https://www.rfc-editor.org/rfc/rfc6232.html#section-1)).

Step through a purge with and without TLV 13, using a what-if in which `r3` purges an LSP that isn't its own:

<!-- only: srl -->
```show
title: Who sent this purge?
text: A what-if, with a buggy r3 flooding a purge of r4.00-00.
simplifies: Only the flood toward r1 and r2 is drawn; r4 would re-originate its LSP with a higher sequence number straight away.
tables:
  "What r1 can tell from the purge":
    columns: [case, purged LSP, sent by]
    rows:
      - [without POI, "-", "-"]
      - [with POI, "-", "-"]
simulate:
  - caption: Without POI, the purge is just r4.00-00's header with Remaining Lifetime 0 and no TLVs. r1 drops r4's routes and keeps the purged header, but nothing in the frame says that r3 sent it.
    send: [{from: r3, to: r1, label: "purge r4.00-00", color: "#c92a2a", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 0 s, Checksum: "0", TLVs: none}, tag: [LSP ID, Lifetime]}]
    tables: {"What r1 can tell from the purge": {set: [[without POI, r4.00-00, unknown]]}}
  - caption: With POI enabled (poi-tlv on SR Linux, purge-originator on FRR), the purge carries TLV 13 with r3's System ID, and r1 floods it on toward r2 unchanged. (A router that relays a purge without TLV 13 adds one with its own System ID and the neighbor it came through.)
    send:
      - {from: r3, to: r1, label: "purge + TLV 13", color: "#c92a2a", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 0 s, POI originator: 0000.0000.0003}, new: [POI originator], tag: [LSP ID, POI originator]}
      - {from: r1, to: r2, label: "purge + TLV 13", color: "#c92a2a", at: 0.6, pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 0 s, POI originator: 0000.0000.0003}, tag: [LSP ID, POI originator]}
    tables: {"What r1 can tell from the purge": {set: [[with POI, r4.00-00, "r3 (0000.0000.0003)"]]}}
  - caption: r4 sees its own LSP purged by someone else, so it floods a new copy with a higher sequence number and its routes come back. The capture now points straight at r3 as the router to investigate.
    send: [{from: r4, to: r3, label: "LSP r4 (seq + 1)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 3600 s}}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Who sent this purge?
text: A what-if, with a buggy r3 flooding a purge of r4.00-00.
simplifies: Only the flood toward r1 and r2 is drawn; r4 would re-originate its LSP with a higher sequence number straight away.
tables:
  "What r1 can tell from the purge":
    columns: [case, purged LSP, sent by]
    rows:
      - [without POI, "-", "-"]
      - [with POI, "-", "-"]
simulate:
  - caption: Without POI, the purge is just r4.00-00's header with Remaining Lifetime 0. r1 drops r4's routes and holds the header for 60 s, but nothing in the frame says that r3 sent it.
    send: [{from: r3, to: r1, label: "purge r4.00-00", color: "#c92a2a", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 0 s, TLVs: none}, tag: [LSP ID, Lifetime]}]
    tables: {"What r1 can tell from the purge": {set: [[without POI, r4.00-00, unknown]]}}
  - caption: With purge-originator configured, the purge carries TLV 13 with r3's System ID, and r1 floods it on toward r2 unchanged. (A router that relays a purge without TLV 13 adds one with its own System ID and the neighbor it came through.)
    send:
      - {from: r3, to: r1, label: "purge + TLV 13", color: "#c92a2a", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 0 s, POI originator: 0000.0000.0003}, new: [POI originator], tag: [LSP ID, POI originator]}
      - {from: r1, to: r2, label: "purge + TLV 13", color: "#c92a2a", at: 0.6, pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 0 s, POI originator: 0000.0000.0003}, tag: [LSP ID, POI originator]}
    tables: {"What r1 can tell from the purge": {set: [[with POI, r4.00-00, "r3 (0000.0000.0003)"]]}}
  - caption: r4 sees its own LSP purged by someone else, so it floods a new copy with a higher sequence number and its routes come back. The capture now points straight at r3 as the router to investigate.
    send: [{from: r4, to: r3, label: "LSP r4 (seq + 1)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Lifetime: 3600 s}}]
```
<!-- /only -->

<!-- only: srl -->
Once POI is on, look at any purge, for instance one sent during a Designated Intermediate System (DIS) handover or a shutdown. Captures and `show isis database detail` show TLV 13 naming the System ID that started the purge. This is the TLV:
<!-- /only -->
<!-- only: frr -->
Once POI is on, look at any purge, for instance one sent during a Designated Intermediate System (DIS) handover or a shutdown. Captures show TLV 13 naming the System ID that started the purge. This is the TLV:
<!-- /only -->

```figure
type: header
title: "TLV 13 Purge Originator Identification"
note: "Layout from RFC 6232 §3."
fields:
  - {name: "Type", bits: 8, value: "13"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow: 7 with one System ID, 13 with two"}
  - {name: "Number of System IDs", bits: 8, about: "1 means the originator only; 2 adds the neighbor the purge came from"}
  - {name: "System ID of Purge Originator", short: "Originator System ID", bits: 48, highlight: true, about: "The router that purged the LSP"}
  - {name: "System ID of Sender", bits: 48, about: "Present only when the count is 2: the neighbor the purge was received from"}
```

<details class="deeper"><summary>Going deeper: who may purge, what POI carries, and the limits on the two timers</summary>

**Any router may purge.** ISO/IEC 10589 §7.3.16.4 lets *every* router act when its copy of an LSP
reaches Remaining Lifetime 0, not just the originator: it keeps the header, floods it with lifetime 0
so everyone else drops the LSP too, and deletes it after ZeroAgeLifetime (60 s). That is
deliberate, since the originator may be dead, but it means a router with an implementation fault can
delete other routers' LSPs domain-wide (RFC 6232 §1 reports such faults in the field). Before RFC 6232, the purge looked the same
whoever sent it.

**What TLV 13 carries.** The Purge Originator Identification TLV holds a count byte and one or two System IDs (RFC 6232 §3): the router that *inserted the TLV*, normally the one that created the purge, and, when a router adds POI to a purge that arrived without one, also the neighbor it *received the purge from*. A router that supports it should add the
TLV to every purge it originates, and should also add its Dynamic Hostname TLV so the purge names itself
in plain text (RFC 6232 §4).

**With authentication on.** RFC 5304 allowed only the authentication TLV in a purge, which would have
forbidden POI. RFC 6233 relaxes that so an authenticated purge may also carry POI and the hostname.

**Limits.** The lifetime is a 16-bit field, so 65,535 s is the ceiling. FRR accepts
`max-lsp-lifetime` 350–65535 and refuses a `lsp-refresh-interval` that is not at least 300 s
shorter, so flooding delay and jitter can never let a live LSP expire. ISO 10589 also applies 25 % jitter to periodic PDUs, so
each refresh goes out up to a quarter early so the LSPs of routers that booted together don't
all refresh in the same second.

**Background load, worked out.** 500 routers at the default 900 s refresh produce about 0.56 LSP
refreshes per second arriving at every router, each flooded on every link and each triggering a
checksum check (SPF is needed only when the content changed). At 1800 s that halves. It is small
per router.

</details>

## Extending LSP lifetime and enabling RFC 6232 POI

<!-- only: srl -->
```mermaid
flowchart LR
  O["Originate LSP<br/>Lifetime = 3600 s"] -->|"counts down 1800 s"| R["Refresh LSP<br/>Seq++, reset to 3600 s"]
  R -->|"normal operation"| O
  O -->|"explicit withdrawal"| P["Flood Purge<br/>Lifetime=0<br/>+ TLV 13 (POI)"]
  P -->|"60 s ZeroAgeLifetime"| D["Delete from LSDB"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  O["Originate LSP<br/>Lifetime = 3600 s"] -->|"counts down 1800 s"| R["Refresh LSP<br/>Seq++, reset to 3600 s"]
  R -->|"normal operation"| O
  O -->|"explicit withdrawal"| P["Flood Purge<br/>Lifetime=0, no TLVs<br/>+ TLV 13 (POI)"]
  P -->|"60 s ZeroAgeLifetime"| D["Delete from LSDB"]
```
<!-- /only -->

<!-- only: srl -->
**Predict.** You know the `Holdtime` will jump to about `3600`. Before applying Task 1, predict two finer things. Will the SR Linux and FRR routers start their new LSPs at exactly the same `Holdtime`? And will changing a timer disturb any adjacency or traffic?
<!-- /only -->
<!-- only: frr -->
**Predict.** You know the `Holdtime` will jump to about `3600`. Before applying Task 1, predict a finer point. Will all four routers start their new LSPs at exactly `3600`, or will the values differ? And why might an implementation want them to differ?
<!-- /only -->

<!-- only: srl -->
**Task 1.** Standardize LSP lifetime to `3600 s`, refresh interval to `1800 s`, and enable **RFC 6232 POI (TLV 13)** on all four routers:
<!-- /only -->
<!-- only: frr -->
**Task 1.** Standardize LSP lifetime to `3600 s`, refresh interval to `1800 s`, and enable **RFC 6232 POI (TLV 13)** on all four routers (the same lines on each):
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols isis instance core poi-tlv true
set / network-instance default protocols isis instance core timers lsp-lifetime 3600
set / network-instance default protocols isis instance core timers lsp-refresh interval 1800
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router isis core
 max-lsp-lifetime 3600
 lsp-refresh-interval 1800
 purge-originator
exit
end
```
<!-- /only -->

<!-- only: srl -->
```on:r3
enter candidate
set / network-instance default protocols isis instance core poi-tlv true
set / network-instance default protocols isis instance core timers lsp-lifetime 3600
set / network-instance default protocols isis instance core timers lsp-refresh interval 1800
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
router isis core
 max-lsp-lifetime 3600
 lsp-refresh-interval 1800
 purge-originator
exit
end
```
<!-- /only -->

```on:r2
configure terminal
router isis core
 max-lsp-lifetime 3600
 lsp-refresh-interval 1800
 purge-originator
exit
end
```

```on:r4
configure terminal
router isis core
 max-lsp-lifetime 3600
 lsp-refresh-interval 1800
 purge-originator
exit
end
```

```vendors
ios-xe:
  cmd: |
    router isis core
     max-lsp-lifetime 3600
     lsp-refresh-interval 1800
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-l1.html
eos:
  cmd: |
    router isis core
     timers lsp lifetime 3600
     timers lsp refresh 1800
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Verify the updated timers on `r1` and observe the new `Holdtime` (~`3600 s`) in `r2`'s LSDB:

<!-- only: srl -->
```on:r1
show network-instance default protocols isis summary
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show running-config isisd
```
<!-- /only -->

```on:r2
show isis database
```

<!-- only: srl -->
On `r1`, the summary reports `LSP Lifetime` `3600` and `LSP Refresh` `1800`, instead of the `1200 / 600` defaults. On `r2`, `show isis database` shows each newly regenerated LSP's `Holdtime` jump from `~1200` to `~3600`, then count down steadily.
<!-- /only -->
<!-- only: frr -->
FRR shows the two timers on one line, `lsp-timers gen-interval 30 refresh-interval 1800 max-lifetime 3600`, next to `purge-originator`. In `r2`'s database every `Holdtime` jumped from `~1200` to near `3600` and counts down from there:

```text
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  120   0x00000004  0x793e    3380    0/0/0
r2.00-00             *    112   0x00000005  0x2b3d    3509    0/0/1
r3.00-00                  112   0x00000003  0x7fbe    3401    0/0/0
r4.00-00                  120   0x00000003  0xb514    3497    0/0/0
```

The four values differ, partly because the routers regenerated at different moments. FRR's `lsp_rem_lifetime()` starts each new LSP between `3420` and `3600`: it subtracts a random jitter of up to 5% (`MAX_AGE_JITTER`) so that LSPs do not all expire together. A `Holdtime` a little below `3600` is normal, not a sign of a lost refresh.
<!-- /only -->

### What happened

<!-- only: srl -->
Raising `lsp-lifetime` and `lsp-refresh` tripled the gap between routine refreshes on SR Linux (`600 s` to `1800 s`) and doubled it on FRR (`900 s` to `1800 s`). It kept an 1800-second safety margin against missed updates. Enabling `poi-tlv` / `purge-originator` guarantees that any future purge carries TLV 13, naming the exact System ID that injected it.
<!-- /only -->
<!-- only: frr -->
Raising `lsp-lifetime` and `lsp-refresh` doubled the gap between routine refreshes (from `900 s` to `1800 s`). It kept an 1800-second safety margin against missed updates. Enabling `purge-originator` guarantees that any future purge carries TLV 13, naming the exact System ID that injected it.
<!-- /only -->

Step through the new timers on one LSP after Task 1:

<!-- only: srl -->
```show
title: Lifetime 3600 s, refresh 1800 s
text: r2's database a few seconds after Task 1, in this lab's measured run.
simplifies: The header lines only; the "Area core" banner and the LSP count are left out.
scene: {type: terminal, host: "r2 (FRR 10.4)", prompt: "r2#", from: "isis-operations-convergence-lsp-lifetime-poi, Task 1 run (README, Measured)"}
simulate:
  - caption: Every router regenerated its own LSP with the new lifetime and a new sequence number. The two SR Linux LSPs, r1 and r3, start at exactly 3600, so a few seconds later they read 3594 and 3593.
    run:
      cmd: show isis database
      out: |
        LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
        r1.00-00                  146   0x0000000f  0x335b    3594    0/0/0
        r2.00-00             *    112   0x00000006  0x293e    3441    0/0/1
        r3.00-00                  134   0x00000013  0xe791    3593    0/0/0
        r4.00-00                  120   0x00000007  0x7550    3358    0/0/0
      hl: {"3594": ok, "3593": ok, "3441": info, "3358": info}
  - caption: The two FRR LSPs, r2 and r4 (3441 and 3358), read lower. FRR takes a random jitter off the lifetime of each LSP it builds, so its LSPs don't all expire together. A lower FRR Holdtime is normal, not a lost refresh.
  - caption: Before Task 1 every Holdtime here sat a little under 1200, and r1's summary read LSP Lifetime 1200, LSP Refresh 600. Now each LSP is refreshed every 1800 s, twice an hour instead of up to six times.
```

#### Measured: Task 1 in this lab

Before Task 1, `r1`'s summary read `LSP Lifetime 1200` and `LSP Refresh 600`, and every `Holdtime` in `r2`'s database sat a little under `1200`. After Task 1 all four routers regenerated their own LSPs with a new sequence number, and `r2`'s database looked like this a few seconds later:

```text
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  146   0x0000000f  0x335b    3594    0/0/0
r2.00-00             *    112   0x00000006  0x293e    3441    0/0/1
r3.00-00                  134   0x00000013  0xe791    3593    0/0/0
r4.00-00                  120   0x00000007  0x7550    3358    0/0/0
```

The two vendors start the countdown differently:

| Router | Starts its own LSP at | Why |
|---|---|---|
| `r1`, `r3` (SR Linux) | exactly `3600` | the configured `lsp-lifetime` |
| `r2`, `r4` (FRR) | between `3420` and `3600` | `lsp_rem_lifetime()` subtracts a random jitter of up to 5% (`MAX_AGE_JITTER`) so that LSPs do not all expire together |

So an FRR `Holdtime` a little below the SR Linux ones is normal, not a sign of a lost refresh.

**A side effect on SR Linux.** On SR Linux 25.10.1, committing a new `timers lsp-lifetime` reset every IS-IS adjacency on that router.

In one run the commit on `r1` finished at 23:28:24.90 and both of `r1`'s adjacencies show `Last transition` 23:28:24.900Z. `r2` (FRR) saw it too: `show isis neighbor detail` reported the `r1` adjacency's last flap 10 s before, while its adjacency to `r4` was untouched. Committing only `lsp-refresh interval` or `poi-tlv` did not reset anything.

We also made the same lifetime change on `r3`, which is on the `h1` to `h2` path. Meanwhile a ping from `h1` to `h2` every 50 ms got 160 replies out of 200: about 2 s of loss while the routes were recomputed. We did not find this documented by Nokia; it is what this lab shows. On a production SR Linux network, change `lsp-lifetime` in a maintenance window. On FRR, `max-lsp-lifetime` did not reset `r2`'s or `r4`'s adjacencies.
<!-- /only -->
<!-- only: frr -->
```show
title: Lifetime 3600 s, refresh 1800 s
text: r2's database 5 s after Task 1, in one run of this lab.
simplifies: The header lines only; the "Area core" banner and the LSP count are left out.
scene: {type: terminal, host: "r2 (FRR)", prompt: "r2#", from: "isis-operations-convergence-lsp-lifetime-poi-frr, after Task 1, pyite/frr image"}
simulate:
  - caption: Every router regenerated its own LSP with the new lifetime and a new sequence number. r1's copy went from 0x00000003, with 1025 s left at the last reading before, to 0x00000004 with 3443.
    run:
      cmd: show isis database
      out: |
        LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
        r1.00-00                  120   0x00000004  0x793e    3443    0/0/0
        r2.00-00             *    112   0x00000004  0x2d3c    3587    0/0/1
        r3.00-00                  112   0x00000003  0x7fbe    3443    0/0/0
        r4.00-00                  120   0x00000003  0xb514    3444    0/0/0
      hl: {"3443": ok, "3444": ok, "3587": info}
  - caption: None of them starts at exactly 3600. The capture on r2 eth1 shows r1's new LSP arriving with Remaining Lifetime 3451 and r2 sending its own with 3594. FRR takes a jitter off the lifetime of each LSP it builds, so its LSPs don't all expire together. A Holdtime under 3600 is normal, not a lost refresh.
  - caption: Before Task 1 every Holdtime here sat under 1200. Now each LSP is refreshed every 1800 s, twice an hour instead of four times.
```
<!-- /only -->

```quiz
question: "Why must lsp-refresh-interval stay well below max-lsp-lifetime?"
choices:
  - text: "If a copy's lifetime reaches 0 before the refresh arrives, neighbors purge it and drop the router's routes"
    correct: true
    why: "The countdown runs on every router independently. The refresh has to land, with margin for a lost frame, before any copy expires."
  - text: "Otherwise the sequence number would wrap around"
    why: "A 32-bit sequence number takes thousands of years to wrap at these intervals; that isn't the reason."
  - text: "FRR refuses to start IS-IS if they are close"
    why: "The rule protects routing, not the configuration parser; the danger is expired LSPs in the network."
```

```quiz
question: "What does TLV 13 (POI) add to a purge?"
choices:
  - text: "The System ID of the router that purged the LSP, and optionally the neighbor it came through"
    correct: true
    why: "A purge otherwise carries only the purged LSP's own ID, which names the victim, not the culprit."
  - text: "A signature that stops forged purges from being accepted"
    why: "POI only identifies; it authenticates nothing. Stopping forgeries needs Hash-based Message Authentication Code (HMAC) authentication, a later lab."
  - text: "A new, longer lifetime for the purged LSP"
    why: "A purge always has lifetime 0. POI adds who sent it, nothing else."
```

```quiz
question: "IS-IS counts Remaining Lifetime down; OSPF counts LSA age up. What happens when an IS-IS copy reaches 0?"
choices:
  - text: "The router purges it, keeps the empty header for 60 s (ZeroAgeLifetime), then deletes it"
    correct: true
    why: "The router keeps the empty header long enough for the purge to reach all its neighbors (ISO/IEC 10589 §7.3.21)."
  - text: "The router resets it to 1200 s and keeps using it"
    why: "Only the originator can refresh an LSP. A neighbor never extends someone else's copy."
  - text: "The router asks the originator for a new copy with a Partial Sequence Number PDU (PSNP)"
    why: "PSNPs request LSPs that a Complete Sequence Number PDU (CSNP) lists and the router lacks; an expired copy is purged, not requested."
```

## Summary

- Every copy of an LSP counts down its Remaining Lifetime. If the owner stops refreshing it, the copy runs out and is discarded, so a dead router's information can't stay forever.
<!-- only: srl -->
- The owner refreshes its LSP with a higher sequence number long before the lifetime runs out. The defaults are 1200 seconds for the lifetime, with a refresh every 600 seconds on SR Linux and 900 on FRR.
<!-- /only -->
<!-- only: frr -->
- The owner refreshes its LSP with a higher sequence number long before the lifetime runs out. FRR's defaults are 1200 seconds for the lifetime and 900 for the refresh.
<!-- /only -->
- A longer refresh interval means less steady flooding, but it must stay well below the lifetime. FRR requires a gap of at least 300 seconds.
- A purge withdraws an LSP by flooding only its header with a lifetime of 0. Routers keep that header for a while, so that the purge can reach every neighbor.
- Any router may purge an LSP whose lifetime has run out in its database, not only the owner. A faulty router can therefore remove another router's LSP.
- RFC 6232 adds TLV 13, which records the System ID of the router that generated the purge.
<!-- only: srl -->
- You set a lifetime of 3600 seconds and a refresh of 1800 on all four routers, and turned POI on. On SR Linux, changing the lifetime reset that router's adjacencies, so make the change in a maintenance window.
<!-- /only -->
<!-- only: frr -->
- You set a lifetime of 3600 seconds and a refresh of 1800 on all four routers, and turned POI on. The new lifetimes started a little below 3600 because of FRR's jitter.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Remaining Lifetime | The 16-bit LSP field that counts down in seconds, 1200 by default | Concepts for this lab |
| Refresh interval | How often the owner floods a fresh copy of its LSP | Concepts for this lab |
| MaxAge | The standard's 20-minute limit on an LSP's life | Concepts for this lab |
| Purge | An LSP header flooded with a lifetime of 0, to withdraw the LSP | Concepts for this lab |
| ZeroAgeLifetime | The 60 seconds that the standard keeps a purged header | Concepts for this lab |
| Purge Originator Identification (POI) | TLV 13, which names the router that generated a purge | Concepts for this lab |
<!-- only: srl -->
| Lifetime jitter | The random cut of up to 5 percent that FRR takes off the lifetime of each LSP it builds | Measured: Task 1 in this lab |
<!-- /only -->
<!-- only: frr -->
| Lifetime jitter | The random cut of up to 5 percent that FRR takes off the lifetime of each LSP it builds | Extending LSP lifetime and enabling RFC 6232 POI |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-operations-convergence-lsp-lifetime-poi
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-operations-convergence-lsp-lifetime-poi-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

- Without RFC 6232 POI and cryptographic authentication, any compromised router can forge a `Remaining Lifetime = 0` purge for another router's LSP. That briefly tears down the victim's routes across the whole domain, and leaves no trace of who sent the purge.
- Setting `lsp-refresh-interval` close to or above `max-lsp-lifetime` lets legitimate LSPs expire out of neighbors' LSDBs before the refresh arrives. The result is periodic domain-wide outages.
<!-- only: srl -->
- Notice it: `show isis database` lists a purged copy (`Holdtime` 0) of an active router's LSP, or `show isis database detail` / captures reveal TLV 13 naming an unexpected purge originator. Do not rely on `Chksum 0x0000` alone: FRR recomputes the checksum when it packs a purge, so FRR purges carry a non-zero checksum.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show isis database` shows purged headers (`PduLen` 27, holding time in parentheses) for routers that are still up. Or `show isis database detail` / captures reveal TLV 13 naming an unexpected purge originator.
<!-- /only -->
- Stop it: enable RFC 6232 POI across all routers, keep `lsp-refresh` at half of `lsp-lifetime`, and authenticate all LSPs (RFC 5304).

## Further consideration

1. What does raising `max-lsp-lifetime` to `3600 s` (or even `65535 s`) change for the other routers if a router crashes silently without purging its LSP?
2. RFC 6232 POI stamps the originator's System ID onto a purge, yet an attacker with root access on a router could forge TLV 13 too. Why is POI still valuable alongside RFC 5304 authentication?

## Reference

- [RFC 1142 §7.3.16 and §7.3.21](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.21) (the ISO/IEC 10589 text): purge handling (§7.3.16.4), MaxAge (20 minutes), ZeroAgeLifetime (1 minute), the refresh interval rule (§7.3.21) and the 25 percent jitter parameter (§10)
- [RFC 2328 §12.1.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-12): OSPF LS age counts up to MaxAge (1 hour, Appendix B)
- [RFC 6232 §3](https://www.rfc-editor.org/rfc/rfc6232.html#section-3): Purge Originator Identification (POI) TLV 13 format and generation rules; field experience of improper purges and their causes (§1)
<!-- only: srl -->
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `poi-tlv`, `lsp-lifetime`, and `lsp-refresh`
<!-- /only -->
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `max-lsp-lifetime`, `lsp-refresh-interval`, and `purge-originator`
- [RFC 6233](https://www.rfc-editor.org/rfc/rfc6233.html): POI and hostname TLVs allowed in authenticated purges
<!-- only: srl -->
- [FRR isisd source, isis_lsp.c `lsp_purge()` and `lsp_rem_lifetime()`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lsp.c) and [isis_misc.c `isis_jitter()`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_misc.c): FRR purges by clearing the LSP body and setting Remaining Lifetime to 0 (adding POI and hostname TLVs when `purge-originator` is on); `lsp_pack_pdu()` then computes a fresh checksum, so FRR purges carry a non-zero checksum; FRR starts its own LSPs up to `MAX_AGE_JITTER` (5%) below `max-lsp-lifetime`
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux defaults LSP lifetime 1200 s, LSP refresh 600 s with half-lifetime
- Live output from this lab (Dec 2026): `r2`'s `show isis database` before and after Task 1, SR Linux `show network-instance default protocols isis adjacency` and FRR `show isis neighbor detail` around an `lsp-lifetime` commit, and a 50 ms ping from `h1` to `h2` during the change on `r3`
<!-- /only -->
<!-- only: frr -->
- [FRR isisd source, isis_lsp.c `lsp_purge()` and `lsp_rem_lifetime()`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lsp.c): FRR starts its own LSPs up to `MAX_AGE_JITTER` (5%) below `max-lsp-lifetime` (Task 1); FRR purges by clearing the LSP body and setting Remaining Lifetime to 0 (adding POI and hostname TLVs when `purge-originator` is on); `lsp_pack_pdu()` then computes a fresh checksum, so FRR purges carry a non-zero checksum
<!-- /only -->
- [FRR isisd source, isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): FRR defaults: MaxAge 1200 s, ZeroAgeLifetime 60 s, LSP refresh 900 s
- [FRR 10.4.1 frr-isisd.yang](https://github.com/FRRouting/frr/blob/frr-10.4.1/yang/frr-isisd.yang): defaults: Hello padding `always`, LSP refresh 900 s, max-lsp-lifetime 1200 s and at least refresh + 300 s, lsp-gen-interval 30 s, spf-interval 1 s
<!-- only: srl -->
- [SR Linux 25.10.1 YANG, srl_nokia-isis.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang): defaults: Hello interval 9 s (3 s while DIS), multiplier 3, route preference L1/L2 internal 15/18 and external 160/165, LSP refresh = half the 1200 s lifetime (600 s), Hello padding disabled
<!-- /only -->
