# LSP lifetime, refresh, purges, and RFC 6232 POI

## Scenario

`r2` is now cleanly drained with the Overload (`OL`) bit so `h1 ↔ h2` traffic crosses the south path (`r1–r3–r4`), and `r1` has on-boot overload protection configured. Every router is still running default Link State Protocol Data Unit (LSP) timers (`1200 s` lifetime, `600 s` or `900 s` refresh) without purge attribution. In this lab you extend LSP lifetime and refresh timers across all four routers and enable Request for Comments (RFC) 6232 Purge Originator Identification (POI).

| Node | Platform | Default lifetime / refresh | Target lifetime / refresh |
|------|----------|----------------------------|---------------------------|
| `r1`, `r3` | Nokia Service Router Linux (SR Linux) | `1200 s` / `600 s` | `3600 s` / `1800 s` + POI |
| `r2`, `r4` | FRRouting (FRR) | `1200 s` / `900 s` | `3600 s` / `1800 s` + POI |

## Concepts for this lab

In the previous lab (`isis-operations-convergence-overload-bit`, and reading lesson `isis-reading-operations-security`), you drained `r2` safely with the Overload bit. This lab tunes **LSP aging and refresh timers** and adds **purge attribution**.

**Countdown lifetime vs Open Shortest Path First (OSPF) age.** Unlike OSPF Link-State Advertisements (LSAs) — which count **up** from `0` to `3600 s` — Intermediate System to Intermediate System (IS-IS) LSPs carry a 16-bit **`Remaining Lifetime`** (maximum `65535 s`, default `1200 s`) that counts **down** toward `0` independently on every router (International Organization for Standardization, ISO/IEC 10589 §7.3.16). Before an LSP hits zero, its owner increments the sequence number and floods a fresh copy every `lsp-refresh-interval` (default `900 s` on FRR, `600 s` on SR Linux), resetting every neighbor's countdown back to `max-lsp-lifetime`.

On a large backbone with hundreds of LSPs, refreshing every 10–15 minutes generates steady background flooding and Central Processing Unit (CPU) churn. Operators therefore raise lifetime to **`3600 s`** and refresh to **`1800 s`**. Always keep `lsp-refresh` strictly below `lsp-lifetime` by a wide safety margin (at least `300 s`, typically half): if a refresh ever arrives after `Remaining Lifetime` reaches `0`, neighbors purge the router's LSP and drop all its routes.

Step through one LSP's life on a neighbor, with SR Linux's defaults on `r1`:

```show
title: r1.00-00 counting down on r2
text: r2's copy of r1's LSP, with SR Linux's default lifetime 1200 s and refresh 600 s.
simplifies: Seconds squeezed into steps; the refresh is drawn as one LSP on r1–r2.
tables:
  "r2's copy of r1.00-00":
    columns: [field, value]
    rows:
      - [Sequence, "0x00000002"]
      - [Remaining Lifetime, "1200 s"]
simulate:
  - caption: r2 installs r1's LSP with Remaining Lifetime 1200 and counts it down on its own clock, second by second.
    tables: {"r2's copy of r1.00-00": {set: [[Remaining Lifetime, "1200 s, counting down"]]}}
  - caption: 600 s later the copy has 600 s left. r1's refresh timer fires first; that 600 s gap is the safety margin.
    tables: {"r2's copy of r1.00-00": {set: [[Remaining Lifetime, "600 s left"]]}}
  - caption: r1 floods a fresh copy with the sequence number one higher and the lifetime back at 1200. Nothing in it changed except those two fields.
    send: [{from: r1, to: r2, label: "LSP r1 refresh", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, Sequence: "0x00000003", Lifetime: 1200 s}, new: [Sequence, Lifetime], tag: [Sequence, Lifetime]}]
    tables: {"r2's copy of r1.00-00": {set: [[Sequence, "0x00000003"], [Remaining Lifetime, "1200 s again"]]}}
  - caption: If the refresh were ever later than the lifetime, r2's copy would reach 0 first, r2 would purge it, and every route through r1 would vanish until the refresh arrived. That's why refresh must stay well below lifetime.
    tables: {"r2's copy of r1.00-00": {set: [[Remaining Lifetime, "if 0: purged, routes lost"]]}}
```

**Purges, ZeroAgeLifetime, and RFC 6232 POI (Type-Length-Value, TLV 13).** When a router withdraws an LSP early (for example, after a pseudonode handover or interface removal) or an LSP's countdown expires, it floods a **purge** — just the LSP header with `Remaining Lifetime = 0` and no TLVs (with POI, TLV 13 and the hostname). SR Linux shows and re-floods purges with checksum `0`; FRR writes a computed checksum. Every neighbor retains that zero-lifetime header for **`ZeroAgeLifetime` (`60 s`)** before deleting it from the Link-State Database (LSDB), preventing stale copies still in flight from reinstalling the dead LSP. SR Linux 25.10 holds a received purge longer: in `isis-broadcast-dis-dis-election-preemption` it counted a purged pseudonode down from about 1,200 s, while FRR dropped it after 60 s.

Historically, ISO 10589 purges never identified who sent them: if a buggy or compromised router purged *another* router's LSP, the entire domain dropped routes while logs showed no culprit. **RFC 6232 §3** closed that gap with **TLV 13 (*Purge Originator Identification, POI*)**, stamping the purging router's 6-byte System ID (and optionally the forwarding neighbor's System ID) onto every `Remaining Lifetime = 0` purge.

Step through a purge with and without TLV 13, using a what-if in which `r3` purges an LSP that isn't its own:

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

**What you see in `show` output.** After Task 1, `show network-instance default protocols isis summary` on `r1` reports `LSP Lifetime: 3600` and `LSP Refresh: 1800` instead of the `1200 / 600` defaults, while `show isis database` on `r2` shows `Holdtime` on every newly regenerated LSP jumping from `~1200` to `~3600` and counting down steadily from there. Whenever any router later purges an LSP (for instance, during a Designated Intermediate System (DIS) handover or shutdown), captures and `show isis database detail` display TLV 13 naming the exact System ID that initiated the purge.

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
deliberate, since the originator may be dead, but it means a router with a broken clock or a bad
checksum check can delete other routers' LSPs domain-wide. Before RFC 6232, the purge looked the same
whoever sent it.

**What TLV 13 carries.** The Purge Originator Identification TLV holds a count byte and one or two System IDs (RFC 6232 §3): the router that *inserted the TLV*, normally the one that created the purge, and, when a router adds POI to a purge that arrived without one, also the neighbor it *received the purge from*. A router that supports it adds the
TLV to every purge it originates, and also adds its Dynamic Hostname TLV so the purge names itself
in plain text. Routers that don't understand TLV 13 still flood it untouched, because it is just a
TLV.

**With authentication on.** RFC 5304 allowed only the authentication TLV in a purge, which would have
forbidden POI. RFC 6233 relaxes that so an authenticated purge may also carry POI and the hostname.

**Limits.** The lifetime is a 16-bit field, so 65,535 s is the ceiling. FRR accepts
`max-lsp-lifetime` 350–65535 and refuses a `lsp-refresh-interval` that is not at least 300 s
shorter, so flooding delay and jitter can never let a live LSP expire. ISO 10589 also asks routers to
jitter each refresh (send it up to 25 % early) so the LSPs of routers that booted together don't
all refresh in the same second.

**Background load, worked out.** 500 routers at the default 900 s refresh produce about 0.56 LSP
refreshes per second arriving at every router, each flooded on every link and each triggering a
checksum check (SPF is needed only when the content changed). At 1800 s that halves. It is small
per router, which is why the change matters most on very large flat Level 2 domains.

</details>

## Before you start

- `isis-reading-operations-security`: LSP countdown lifetimes, refresh intervals, ZeroAgeLifetime, and RFC 6232 POI.
- `isis-operations-convergence-overload-bit`: the IS-IS overload bit and reload safety.

## Extending LSP lifetime and enabling RFC 6232 POI

```mermaid
flowchart LR
  O["Originate LSP<br/>Lifetime = 3600 s"] -->|"counts down 1800 s"| R["Refresh LSP<br/>Seq++, reset to 3600 s"]
  R -->|"normal operation"| O
  O -->|"explicit withdrawal"| P["Flood Purge<br/>Lifetime=0<br/>+ TLV 13 (POI)"]
  P -->|"60 s ZeroAgeLifetime"| D["Delete from LSDB"]
```

**Predict.** Before applying Task 1 across all four routers, predict what `Holdtime` will jump to in `show isis database` once LSPs regenerate, and why `lsp-refresh` must always stay strictly below `lsp-lifetime` (by at least `300 s`).

**Task 1.** Standardize LSP lifetime to `3600 s`, refresh interval to `1800 s`, and enable **RFC 6232 POI (TLV 13)** on all four routers:

```on:r1
enter candidate
set / network-instance default protocols isis instance core poi-tlv true
set / network-instance default protocols isis instance core timers lsp-lifetime 3600
set / network-instance default protocols isis instance core timers lsp-refresh interval 1800
commit now
```

```on:r3
enter candidate
set / network-instance default protocols isis instance core poi-tlv true
set / network-instance default protocols isis instance core timers lsp-lifetime 3600
set / network-instance default protocols isis instance core timers lsp-refresh interval 1800
commit now
```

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

```on:r1
show network-instance default protocols isis summary
```

```on:r2
show isis database
```

On `r1`, `LSP Lifetime` reads `3600` and `LSP Refresh` reads `1800`. On `r2`, newly regenerated LSPs count down from `~3600` instead of `1200`.

### What happened

Raising `lsp-lifetime` and `lsp-refresh` tripled the gap between routine refreshes while keeping an 1800-second safety margin against missed updates. Enabling `poi-tlv` / `purge-originator` guarantees any future purge carries TLV 13 naming the exact System ID that injected it.

Step through the new timers on one LSP after Task 1:

```show
title: Lifetime 3600 s, refresh 1800 s
text: r2's copy of r1.00-00 after Task 1.
simplifies: Seconds squeezed into steps.
tables:
  "r2's copy of r1.00-00":
    columns: [field, value]
    rows:
      - [Holdtime, "~1200"]
      - [refreshes per hour, "6"]
simulate:
  - caption: r1 regenerates its LSP with the new maximum lifetime, so r2's Holdtime column jumps to about 3600.
    send: [{from: r1, to: r2, label: "LSP r1, lifetime 3600", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, Lifetime: 3600 s}, new: [Lifetime], tag: [Lifetime]}]
    tables: {"r2's copy of r1.00-00": {set: [[Holdtime, "3503 and falling"]]}}
  - caption: r1 now refreshes every 1800 s instead of 600 s, so each LSP is flooded twice an hour instead of six times. Across hundreds of LSPs that is a lot less background flooding.
    tables: {"r2's copy of r1.00-00": {set: [[refreshes per hour, "2"]]}}
  - caption: Each refresh arrives with about 1800 s still left on the old copy, a wide margin if one refresh frame is lost.
    send: [{from: r1, to: r2, label: "LSP r1 refresh", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, Sequence: +1, Lifetime: 3600 s}, new: [Sequence]}]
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

**A side effect on SR Linux.** On SR Linux 25.10.1, committing a new `timers lsp-lifetime` reset every IS-IS adjacency on that router. In one run the commit on `r1` finished at 23:28:24.90 and both of `r1`'s adjacencies show `Last transition` 23:28:24.900Z. `r2` (FRR) saw it too: `show isis neighbor detail` reported the `r1` adjacency's last flap 10 s before, while its adjacency to `r4` was untouched. Committing only `lsp-refresh interval` or `poi-tlv` did not reset anything. While `r3` (on the `h1` to `h2` path) took the same lifetime change, a ping from `h1` to `h2` every 50 ms got 160 replies out of 200, about 2 s of loss while the routes were recomputed. We did not find this documented by Nokia; it is what this lab shows. On a production SR Linux network, change `lsp-lifetime` in a maintenance window. On FRR, `max-lsp-lifetime` did not reset `r2`'s or `r4`'s adjacencies.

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
    why: "POI only identifies; it authenticates nothing. Stopping forgeries needs HMAC authentication, a later lab."
  - text: "A new, longer lifetime for the purged LSP"
    why: "A purge always has lifetime 0. POI adds who sent it, nothing else."
```

```quiz
question: "IS-IS counts Remaining Lifetime down; OSPF counts LSA age up. What happens when an IS-IS copy reaches 0?"
choices:
  - text: "The router purges it, keeps the empty header for 60 s (ZeroAgeLifetime), then deletes it"
    correct: true
    why: "Holding the header stops a delayed older copy from bringing the dead LSP back."
  - text: "The router resets it to 1200 s and keeps using it"
    why: "Only the originator can refresh an LSP. A neighbor never extends someone else's copy."
  - text: "The router asks the originator for a new copy with a PSNP"
    why: "PSNPs request LSPs listed in a CSNP that the router lacks; an expired copy is purged, not requested."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-operations-convergence-lsp-lifetime-poi
```

Then continue with **Next lab ▶**.

## Security lens

- Without RFC 6232 POI and cryptographic authentication, any compromised router can forge a `Remaining Lifetime = 0` purge for another router's LSP, briefly tearing down that router's routes across the entire domain while leaving no trace of who sent the purge.
- Setting `lsp-refresh-interval` close to or above `max-lsp-lifetime` causes legitimate LSPs to expire out of neighbors' LSDBs before refresh arrives, triggering periodic domain-wide outages.
- Notice it: `show isis database` lists a purged copy (`Holdtime` 0) of an active router's LSP, or `show isis database detail` / captures reveal TLV 13 naming an unexpected purge originator. Do not rely on `Chksum 0x0000` alone: FRR recomputes the checksum when it packs a purge, so FRR purges carry a non-zero checksum.
- Stop it: enable RFC 6232 POI across all routers, keep `lsp-refresh` at half of `lsp-lifetime`, and authenticate all LSPs (RFC 5304).

## Further consideration

1. Why do operators raise `max-lsp-lifetime` to `3600 s` (or even `65535 s`) on stable carrier backbones, and what is the downside if a router crashes silently without purging its LSP?
2. RFC 6232 POI stamps the originator's System ID onto a purge, yet an attacker with root access on a router could forge TLV 13 too. Why is POI still valuable alongside RFC 5304 authentication?

## Reference

- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip) §7.3.16 and Table 2: MaxAge (1200 s), ZeroAgeLifetime (60 s) and the 16-bit Remaining Lifetime field
- [RFC 6232 §3](https://www.rfc-editor.org/rfc/rfc6232#section-3): Purge Originator Identification (POI) TLV 13 format and generation rules
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `poi-tlv`, `lsp-lifetime`, and `lsp-refresh`
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `max-lsp-lifetime`, `lsp-refresh-interval`, and `purge-originator`
- [RFC 6233](https://www.rfc-editor.org/rfc/rfc6233): POI and hostname TLVs allowed in authenticated purges
- [FRR isisd source, isis_lsp.c `lsp_purge()`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lsp.c): FRR purges by clearing the LSP body and setting Remaining Lifetime to 0 (adding POI and hostname TLVs when `purge-originator` is on); `lsp_pack_pdu()` then computes a fresh checksum, so FRR purges carry a non-zero checksum
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux defaults LSP lifetime 1200 s, LSP refresh 600 s with half-lifetime
- [FRR isisd source, isis_lsp.c `lsp_rem_lifetime()`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lsp.c) and [isis_misc.c `isis_jitter()`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_misc.c): FRR starts its own LSPs up to `MAX_AGE_JITTER` (5%) below `max-lsp-lifetime`; `lsp_pack_pdu()` recomputes the checksum, so purges are not zero-checksum
- Live output from this lab (Dec 2026): `r2`'s `show isis database` before and after Task 1, SR Linux `show network-instance default protocols isis adjacency` and FRR `show isis neighbor detail` around an `lsp-lifetime` commit, and a 50 ms ping from `h1` to `h2` during the change on `r3`
- [FRR isisd source, isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): FRR defaults: MaxAge 1200 s, ZeroAgeLifetime 60 s, LSP refresh 900 s
- [FRR 10.4.1 frr-isisd.yang](https://github.com/FRRouting/frr/blob/frr-10.4.1/yang/frr-isisd.yang): defaults: Hello padding `always`, LSP refresh 900 s, max-lsp-lifetime 1200 s and at least refresh + 300 s, lsp-gen-interval 30 s, spf-interval 1 s
- [SR Linux 25.10.1 YANG, srl_nokia-isis.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang): defaults: Hello interval 9 s (3 s while DIS), multiplier 3, route preference L1/L2 internal 15/18 and external 160/165, LSP refresh = half the 1200 s lifetime (600 s), Hello padding disabled
