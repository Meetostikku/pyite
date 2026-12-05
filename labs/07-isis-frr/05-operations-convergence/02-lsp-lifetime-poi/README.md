# LSP lifetime, refresh, purges, and RFC 6232 POI

## Scenario

`r2` is now cleanly drained with the Overload (`OL`) bit so `h1 ↔ h2` traffic crosses the south path (`r1–r3–r4`), and `r1` has on-startup overload protection configured. Every router is still running default Link State Protocol Data Unit (LSP) timers (`1200 s` lifetime, `900 s` refresh) without purge attribution. In this lab you extend LSP lifetime and refresh timers across all four routers and enable Request for Comments (RFC) 6232 Purge Originator Identification (POI).

| Node | Platform | Default lifetime / refresh | Target lifetime / refresh |
|------|----------|----------------------------|---------------------------|
| `r1`–`r4` | FRRouting (FRR) | `1200 s` / `900 s` | `3600 s` / `1800 s` + POI |

## Concepts for this lab

In the previous lab (`isis-operations-convergence-overload-bit-frr`, and reading lesson `isis-reading-operations-security`), you drained `r2` safely with the Overload bit. This lab tunes **Link State Protocol Data Unit (LSP) aging and refresh timers** and adds **purge attribution**.

**Countdown lifetime vs Open Shortest Path First (OSPF) age.** Unlike OSPF Link-State Advertisements (LSAs) — which count **up** from `0` to `3600 s` — Intermediate System to Intermediate System (IS-IS) LSPs carry a 16-bit **`Remaining Lifetime`** (maximum `65535 s`, default `1200 s`) that counts **down** toward `0` independently on every router (International Organization for Standardization, ISO/IEC 10589 §7.3.16). Before an LSP hits zero, its owner increments the sequence number and floods a fresh copy every `lsp-refresh-interval` (default `900 s` on FRR), resetting every neighbor's countdown back to `max-lsp-lifetime`.

On a large backbone with hundreds of LSPs, refreshing every 15 minutes generates steady background flooding and Central Processing Unit (CPU) churn. Operators therefore raise lifetime to **`3600 s`** (Request for Comments, RFC 3787 §6) and refresh to **`1800 s`**. Always keep `lsp-refresh-interval` strictly below `max-lsp-lifetime` by a wide safety margin (at least `300 s`, typically half): if a refresh ever arrives after `Remaining Lifetime` reaches `0`, neighbors purge the router's LSP and drop all its routes.

**Purges, ZeroAgeLifetime, and RFC 6232 POI (Type-Length-Value, TLV 13).** When a router withdraws an LSP early (for example, after a pseudonode handover or interface removal) or an LSP's countdown expires, it floods a **purge** — just the LSP header with `Remaining Lifetime = 0` and the body removed. Every neighbor retains that zero-lifetime header for **`ZeroAgeLifetime` (`60 s`)** before deleting it from the Link-State Database (LSDB), preventing stale copies still in flight from reinstalling the dead LSP.

Historically, ISO 10589 purges never identified who sent them: if a buggy or compromised router purged *another* router's LSP, the entire domain dropped routes while logs showed no culprit. **RFC 6232 §3** closed that gap with **TLV 13 (*Purge Originator Identification, POI*)**, stamping the purging router's 6-byte System ID (and optionally the forwarding neighbor's System ID) onto every `Remaining Lifetime = 0` purge. In FRR you turn it on with `purge-originator` under `router isis`.

**What you see in `show` output.** After Task 1, `show running-config isisd` on `r1` shows the timers FRR now uses, and `show isis database` on `r2` shows `Holdtime` on every newly regenerated LSP jumping from `~1200` to `~3600` and counting down steadily from there. Whenever any router later purges an LSP (for instance, during a Designated Intermediate System (DIS) handover or shutdown), captures display TLV 13 naming the exact System ID that initiated the purge.

```figure
type: header
title: "TLV 13 Purge Originator Identification (RFC 6232 §3)"
fields:
  - {name: "Type", bits: 8, value: "13"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow: 7 with one System ID, 13 with two"}
  - {name: "Number of System IDs", bits: 8, about: "1 means the originator only; 2 adds the neighbor the purge came from"}
  - {name: "System ID of Purge Originator", short: "Originator System ID", bits: 48, highlight: true, about: "The router that purged the LSP"}
  - {name: "System ID of Sender", bits: 48, about: "Present only when the count is 2: the neighbor the purge was received from"}
```

## Before you start

- `isis-reading-operations-security`: LSP lifetime, refresh, purges and POI.
- `isis-operations-convergence-overload-bit-frr`: the IS-IS overload bit and reload safety.

## Extending LSP lifetime and enabling RFC 6232 POI

```mermaid
flowchart LR
  O["Originate LSP<br/>Lifetime = 3600 s"] -->|"counts down 1800 s"| R["Refresh LSP<br/>Seq++, reset to 3600 s"]
  R -->|"normal operation"| O
  O -->|"explicit withdrawal"| P["Flood Purge<br/>Lifetime=0, no TLVs<br/>+ TLV 13 (POI)"]
  P -->|"60 s ZeroAgeLifetime"| D["Delete from LSDB"]
```

In large networks, refreshing hundreds of LSPs every 10–15 minutes creates steady background churn; operators routinely raise lifetime to **`3600 s`** (RFC 3787 §6) and refresh to **`1800 s`**.

To delete an LSP early, a router floods a **purge** (`Remaining Lifetime = 0`, body removed), held in every Link-State Database (LSDB) for `ZeroAgeLifetime (60 s)`. Historically, purges never named who sent them — making a rogue router purging *another* router's LSP almost impossible to track down. **RFC 6232** added **Type-Length-Value (TLV) 13 (*Purge Originator Identification, POI*)**, stamping the purging router's System ID onto every `Lifetime = 0` purge.

**Predict.** Before applying Task 1 across all four routers, predict what `Holdtime` will jump to in `show isis database` once LSPs regenerate, and why `lsp-refresh` must always stay strictly below `lsp-lifetime` (by at least `300 s`).

**Task 1.** Standardize LSP lifetime to `3600 s`, refresh interval to `1800 s`, and enable **RFC 6232 POI (TLV 13)** on all four routers (the same lines on each):

```on:r1
configure terminal
router isis core
 max-lsp-lifetime 3600
 lsp-refresh-interval 1800
 purge-originator
exit
end
```

```on:r3
configure terminal
router isis core
 max-lsp-lifetime 3600
 lsp-refresh-interval 1800
 purge-originator
exit
end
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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/iri-cr-book/iri-m1.html
eos:
  cmd: |
    router isis core
     timers lsp lifetime 3600
     timers lsp refresh 1800
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Verify the updated timers on `r1` and observe the new `Holdtime` (~`3600 s`) in `r2`'s LSDB:

```on:r1
show running-config isisd
```

```on:r2
show isis database
```

FRR shows the two timers on one line, `lsp-timers gen-interval 30 refresh-interval 1800 max-lifetime 3600`, next to `purge-originator`. In `r2`'s database every Holdtime now starts near 3600 and counts down:

```text
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  120   0x00000003  0x7b3d    3503    0/0/0
r2.00-00             *    112   0x00000003  0x2f3b    3463    0/0/1
r3.00-00                  112   0x00000002  0x81bd    3534    0/0/0
r4.00-00                  120   0x00000002  0xb713    3480    0/0/0
```

### What happened

Raising `lsp-lifetime` and `lsp-refresh` tripled the gap between routine refreshes while keeping an 1800-second safety margin against missed updates. Enabling `purge-originator` guarantees any future purge carries TLV 13 naming the exact System ID that injected it.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-operations-convergence-lsp-lifetime-poi-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Without RFC 6232 POI and cryptographic authentication, any compromised router can forge a `Remaining Lifetime = 0` purge for another router's LSP, briefly tearing down that router's routes across the entire domain while leaving no trace of who sent the purge.
- Setting `lsp-refresh-interval` close to or above `max-lsp-lifetime` causes legitimate LSPs to expire out of neighbors' LSDBs before refresh arrives, triggering periodic domain-wide outages.
- Notice it: `show isis database` shows purged headers (`PduLen` 27, holding time in parentheses) for routers that are still up, or `show isis database detail` / captures reveal TLV 13 naming an unexpected purge originator.
- Stop it: enable RFC 6232 POI across all routers, keep `lsp-refresh` at half of `lsp-lifetime`, and authenticate all LSPs (RFC 5304).

## Further consideration

1. Why does RFC 3787 recommend raising `max-lsp-lifetime` to `3600 s` (or even `65535 s`) on stable carrier backbones, and what is the downside if a router crashes silently without purging its LSP?
2. RFC 6232 POI stamps the originator's System ID onto a purge, yet an attacker with root access on a router could forge TLV 13 too. Why is POI still valuable alongside RFC 5304 authentication?

## Reference

- [RFC 3787 §6](https://www.rfc-editor.org/rfc/rfc3787#section-6): Extended LSP lifetime and refresh recommendations
- [RFC 6232 §3](https://www.rfc-editor.org/rfc/rfc6232#section-3): Purge Originator Identification (POI) TLV 13 format and generation rules
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `max-lsp-lifetime`, `lsp-refresh-interval`, and `purge-originator`
