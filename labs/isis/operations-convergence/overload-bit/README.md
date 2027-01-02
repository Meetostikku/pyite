# Maintenance and reload safety: the Overload Bit (OL)

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol: every
router floods a Link State Protocol Data Unit (LSP) describing its links, and the others compute their
paths through it (`isis-primer`). The earlier series brought up adjacencies, levels and a second
address family; this series is about running an IS-IS network day to day.

**Where the overload bit came from.** A flag in a router's own LSP tells the others to route to it,
but not through it. IS-IS's designers added it for a router that had run out of memory for its
database, as `isis-reading-operations-security` tells. Operators found a second use: keeping traffic
off a router during maintenance or just after a reload. Request for Comments (RFC) 3277, by Danny
McPherson in April 2002, wrote that use down and notes that similar mechanisms were defined for Open
Shortest Path First (OSPF) only after the IS-IS one had proved useful ([RFC 3277 §3](https://www.rfc-editor.org/rfc/rfc3277.html#section-3)).

**Where this lab fits.** This is the first lab in the IS-IS operations, convergence, and security series. The reading lesson `isis-reading-operations-security` covers all five mechanisms in depth; everything this lab needs is taught below. It is the first of five labs on one diamond. After it,
`lsp-lifetime-poi` tunes how long LSPs live, `spf-backoff-throttling` slows down recalculation under
churn, `bfd-for-isis` detects failures faster, and `hmac-md5-auth` authenticates every IS-IS packet.

## Before you start

<!-- only: srl -->
- `isis-reading-operations-security`: the overload bit, Link State Protocol Data Unit (LSP) lifetimes, Shortest Path First (SPF) backoff, Bidirectional Forwarding Detection (BFD), and authentication.
- `isis-levels-area-summarization` and `routing-bfd`: Level 2 IS-IS Link-State Databases (LSDBs), wide metrics, and BFD.
<!-- /only -->
<!-- only: frr -->
- `isis-reading-operations-security`: the overload bit, Link State Protocol Data Unit (LSP) lifetimes, Shortest Path First (SPF) backoff, Bidirectional Forwarding Detection (BFD) and authentication.
- `isis-levels-area-summarization-frr` and `routing-bfd`: Level 2 IS-IS Link-State Databases (LSDBs), wide metrics, and BFD.
<!-- /only -->

## Scenario

<!-- only: srl -->
A four-router Level 2 Intermediate System to Intermediate System (IS-IS) diamond (`r1–r4`) connects hosts `h1` (`192.168.1.10/24`) and `h2` (`192.168.2.10/24`) across Nokia Service Router Linux (SR Linux) and FRRouting (FRR). At startup, the north path (`r1–r2–r4`, metric `20`) carries active traffic while the south path (`r1–r3–r4`, metric `40`) is backup. In this lab you use the IS-IS overload bit to drain transit traffic cleanly off `r2`, without losing management access to `r2`. You also configure reload protection on `r1`.
<!-- /only -->
<!-- only: frr -->
A four-router Level 2 Intermediate System to Intermediate System (IS-IS) diamond (`r1–r4`) connects hosts `h1` (`192.168.1.10/24`) and `h2` (`192.168.2.10/24`) on four FRRouting (FRR) routers. At startup, the north path (`r1–r2–r4`, metric `20`) carries active traffic while the south path (`r1–r3–r4`, metric `40`) is backup. In this lab you use the IS-IS overload bit to drain transit traffic cleanly off `r2`, without losing management access to `r2`. You also configure reload protection on `r1`.
<!-- /only -->

| Node | Platform | Role | Loopback | Transit interfaces |
|------|----------|------|----------|--------------------|
<!-- only: srl -->
| `r1` | SR Linux | West edge | `10.255.0.1/32` | `e1-1` → r2 (m10), `e1-2` → r3 (m30) |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | West edge | `10.255.0.1/32` | `eth1` → r2 (m10), `eth2` → r3 (m30) |
<!-- /only -->
| `r2` | FRR | North transit (draining) | `10.255.0.2/32` | `eth1` → r1 (m10), `eth2` → r4 (m10) |
<!-- only: srl -->
| `r3` | SR Linux | South transit (backup) | `10.255.0.3/32` | `e1-1` → r1 (m30), `e1-2` → r4 (m10) |
<!-- /only -->
<!-- only: frr -->
| `r3` | FRR | South transit (backup) | `10.255.0.3/32` | `eth1` → r1 (m30), `eth2` → r4 (m10) |
<!-- /only -->
| `r4` | FRR | East edge | `10.255.0.4/32` | `eth1` → r2 (m10), `eth2` → r3 (m10) |

## Concepts for this lab

**Problem one: taking a router out of service.** Sometimes a core router such as `r2` must leave the traffic path, for example for an Operating System (OS) upgrade. You want customer traffic to move away first without loss, and you still want to log in to `r2`. The obvious tools both hurt:
- **Shutting interfaces** drops packets hard. It also cuts off Secure Shell (SSH) access to `r2`'s loopback (`10.255.0.2/32`).
- **Raising metrics** means editing *both* ends of every attached link, on the neighbors too (`r1` and `r4`). On a router with dozens of peers that is slow and error-prone.

**Problem two: a router that comes back too early.** Request for Comments (RFC) 3277 describes it. When a router reloads, IS-IS can come back within seconds, before Border Gateway Protocol (BGP) has learned its external routes ([RFC 3277 §1](https://www.rfc-editor.org/rfc/rfc3277.html#section-1)). How long that takes depends on the number of peers and prefixes, the processor and the platform. Without reload protection, neighbors send transit traffic to the rebooted router at once. It drops every BGP destination until its table finishes loading.

Step through that reload problem on this lab's diamond:

<!-- only: srl -->
```show
title: A reloaded router attracts traffic before it is ready
text: A what-if, with r2 rebooting while it carries BGP routes that IS-IS doesn't.
simplifies: BGP is only a label here; this lab runs no BGP.
tables:
  "r2 after the reload":
    columns: [protocol, state]
    rows:
      - [IS-IS, down]
      - [BGP table, empty]
simulate:
  - caption: r2 reboots. Its IS-IS adjacencies to r1 and r4 come Up within seconds. It floods a normal Link State Protocol Data Unit (LSP), so the Shortest Path First (SPF) run on r1 and r4 puts r2 straight back on the cheapest path.
    send:
      - {from: r2, to: r1, label: "LSP r2, OL=0", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, ATT/P/OL: 0/0/0}, tag: [ATT/P/OL]}
      - {from: r2, to: r4, label: "LSP r2, OL=0", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, ATT/P/OL: 0/0/0}, tag: [ATT/P/OL]}
    tables: {"r2 after the reload": {set: [[IS-IS, "Up after seconds"]]}}
  - caption: BGP takes longer to relearn its table; how long depends on the number of peers and prefixes and on the platform. Meanwhile transit traffic arrives at r2 for destinations r2 doesn't know yet, and r2 drops it.
    send: [{path: [h1, r1, r2], label: "dst outside the IGP", color: "#c92a2a", drop: "r2: BGP table not loaded"}]
    tables: {"r2 after the reload": {set: [[BGP table, "still loading"]]}}
  - caption: Setting OL = 1 for those first minutes keeps neighbors from sending transit traffic through r2 until it is ready; that is the on-boot guard you configure on r1 in Task 1.
```
<!-- /only -->
<!-- only: frr -->
```show
title: A reloaded router attracts traffic before it is ready
text: A what-if, with r2 rebooting while it carries BGP routes that IS-IS doesn't.
simplifies: BGP is only a label here; this lab runs no BGP.
tables:
  "r2 after the reload":
    columns: [protocol, state]
    rows:
      - [IS-IS, down]
      - [BGP table, empty]
simulate:
  - caption: r2 reboots. Its IS-IS adjacencies to r1 and r4 come Up within seconds. It floods a normal Link State Protocol Data Unit (LSP), so the Shortest Path First (SPF) run on r1 and r4 puts r2 straight back on the cheapest path.
    send:
      - {from: r2, to: r1, label: "LSP r2, OL=0", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, ATT/P/OL: 0/0/0}, tag: [ATT/P/OL]}
      - {from: r2, to: r4, label: "LSP r2, OL=0", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, ATT/P/OL: 0/0/0}, tag: [ATT/P/OL]}
    tables: {"r2 after the reload": {set: [[IS-IS, "Up after seconds"]]}}
  - caption: BGP takes longer to relearn its table; how long depends on the number of peers and prefixes and on the platform. Meanwhile transit traffic arrives at r2 for destinations r2 doesn't know yet, and r2 drops it.
    send: [{path: [h1, r1, r2], label: "dst outside the IGP", color: "#c92a2a", drop: "r2: BGP table not loaded"}]
    tables: {"r2 after the reload": {set: [[BGP table, "still loading"]]}}
  - caption: Setting OL = 1 for those first minutes keeps neighbors from sending transit traffic through r2 until it is ready; that is the on-startup guard you configure on r1 in Task 1.
```
<!-- /only -->

**The fix: the overload bit.** Think of closing a highway's through-lanes for roadwork while keeping the town exit open. Through-traffic detours around the town, yet service crews can still drive straight in. A router with the overload bit set gets the same treatment: other routers stop sending transit traffic through it, but they can still reach the router itself.

**When to clear it is up to the vendor.** RFC 3277 leaves the trigger to the implementer. It suggests two: a number of seconds after booting, or a number of BGP prefixes learned. It also names the drawback. If the restarting router is the only way to reach some routers, setting the bit cuts them off, and the network may converge more slowly than without it ([RFC 3277 §3](https://www.rfc-editor.org/rfc/rfc3277.html#section-3)).

<!-- only: srl -->
**Where the bit lives.** Each router describes its links and prefixes in an LSP. International Organization for Standardization (ISO) standard ISO/IEC 10589 §9.8 places the **Overload (OL) bit** in the 8-bit flags byte of the LSP header. It is bit 3 of 8 in the standard's numbering (mask `0x04`). It is set in a router's own LSPs, not in pseudonode LSPs (the ones that stand for a shared Local Area Network, or LAN). FRR shows it as `ATT/P/OL = 0/0/1`; SR Linux shows an `overload` flag.
<!-- /only -->
<!-- only: frr -->
**Where the bit lives.** Each router describes its links and prefixes in an LSP. International Organization for Standardization (ISO) standard ISO/IEC 10589 §9.8 places the **Overload (OL) bit** in the 8-bit flags byte of the LSP header. It is bit 3 of 8 in the standard's numbering (mask `0x04`). It is set in a router's own LSPs, not in pseudonode LSPs (the ones that stand for a shared Local Area Network, or LAN). FRR's `show isis database` shows it as `ATT/P/OL = 0/0/1`.
<!-- /only -->

SPF is the calculation each router runs over all the LSPs to find its best paths. The bit changes how that calculation treats the router.

```figure
type: header
title: "LSP flags byte, with the overload bit set on r2"
note: "Layout from ISO/IEC 10589."
width: 8
fields:
  - {name: "Partition Repair", short: "P", bits: 1, about: "Whether the router supports repairing a partitioned Level 1 area"}
  - {name: "ATT Error", bits: 1, about: "Attached via the error metric; IP routers do not use it"}
  - {name: "ATT Expense", bits: 1, about: "Attached via the expense metric; IP routers do not use it"}
  - {name: "ATT Delay", bits: 1, about: "Attached via the delay metric; IP routers do not use it"}
  - {name: "ATT Default", bits: 1, about: "Attached via the default metric: this router reaches other areas through Level 2"}
  - {name: "LSP Database Overload", short: "OL", bits: 1, value: 1, highlight: true, about: "Overload: other routers must not send transit traffic through this router"}
  - {name: "IS Type", bits: 2, about: "Level of the originating router: 1 means Level 1, 3 means Level 2"}
```

<details class="deeper"><summary>Going deeper: r2's LSP header, byte by byte</summary>

The flags byte sits at the end of a fixed LSP header, right before the first Type-Length-Value (TLV) field. RFC 1142 §9.8 (the text of ISO/IEC 10589) gives the fields after the common IS-IS header; this is `r2`'s LSP as captured on `r1` just after `set-overload-bit`:

```figure
type: header
title: r2.00-00 after set-overload-bit, as captured
note: "Field layout from RFC 1142 §9.8 (ISO/IEC 10589). Values from tcpdump on r1 in a run of this lab; lifetime, sequence number and checksum differ in every run."
fields:
  - {name: PDU Length, bits: 16, value: 112, about: "whole PDU in bytes, header included"}
  - {name: Remaining Lifetime, bits: 16, value: "1181 s", about: "counts down; at 0 the LSP has expired"}
  - {name: LSP ID, bits: 64, value: "0000.0000.0002.00-00", about: "system ID, pseudonode ID 00 (a router, not a LAN), fragment 00"}
  - {name: Sequence Number, bits: 32, value: "0x00000002", about: "a higher number replaces the older copy everywhere"}
  - {name: Checksum, bits: 16, value: "0x313a", about: "covers the LSP from the LSP ID to the end, not the lifetime"}
  - {name: P / ATT / OL / IS Type, short: Flags, bits: 8, value: "0x07", highlight: true, about: "P 0, ATT 0000, OL 1, IS Type 3 (Level 2)"}
```

The bytes were `00 70 04 9d 00 00 00 00 00 02 00 00 00 00 00 02 31 3a 07`. Read the last one bit by bit: the standard numbers the bits 8 (high) to 1 (low). Bit 8 is P, bits 7 to 4 are the four ATT bits, bit 3 is "LSP Database Overload" (the overload bit, mask `0x04`), and bits 1–2 are the IS Type, `3` for a Level 2 router.

Before the change `r2` sent `0x03`; overload adds `0x04`, giving `0x07`. `tcpdump` decodes it as `Flags: [ Overload bit set, L2 IS ]`, and `show isis database` prints the same three bits as `ATT/P/OL 0/0/1`.

The LSP's contents didn't change otherwise: the same TLV 22 neighbors (`r1` and `r4` at metric 10) and TLV 135 prefixes are still in it. That is the point of the bit. `r2` keeps describing its links honestly, and each receiver's SPF decides not to use them for transit.

</details>

Walk through what happens step by step when `r2` runs `set-overload-bit` (RFC 3787 §4):
1. `r2` increments its LSP sequence number and floods `r2.00-00` with `OL = 1` to `r1` and `r4`.
<!-- only: srl -->
2. Both `r1` and `r4` rerun SPF (Dijkstra's algorithm). When it visits `r2` and sees `OL = 1`, it **won't follow `r2`'s outgoing Type-Length-Value (TLV) 22 neighbor links** any further. All `h1 ↔ h2` transit traffic moves, in both directions, onto the south backup path (`r1–r3–r4`, metric `50`).
<!-- /only -->
<!-- only: frr -->
2. Both `r1` and `r4` rerun SPF (Dijkstra's algorithm). When it visits `r2` and sees `OL = 1`, it **won't follow `r2`'s outgoing Type-Length-Value (TLV) 22 neighbor links** any further. All `h1 ↔ h2` transit traffic moves, in both directions, onto the south backup path (`r1–r3–r4`, cost `30 + 10 + 10 = 50` against `30` via `r2`).
<!-- /only -->
3. SPF **still installs `r2`'s own directly attached TLV 135 prefixes** (`10.255.0.2/32`). Management pings and SSH to `r2` keep working without interruption.

Step through those three steps on the lab topology:

```show
title: r2 sets the overload bit
text: r2 runs set-overload-bit. Watch r1's routes and the two paths.
simplifies: LSP floods drawn once per neighbor; r4's SPF run mirrors r1's.
tables:
  "r1's routes":
    columns: [prefix, next hop, cost]
    rows:
      - [192.168.2.0/24, "10.0.1.1 (r2)", "30"]
      - [10.255.0.2/32, "10.0.1.1 (r2)", "20"]
simulate:
  - caption: Before Task 1, h1's traffic for h2 crosses r2, the cheaper north path at 10 + 10 + 10 = 30.
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: r2 raises its sequence number and floods r2.00-00 with OL = 1 to r1 and r4.
    ports: {r2:eth1: {text: OL=1, tone: warn}, r2:eth2: {text: OL=1, tone: warn}}
    send:
      - {from: r2, to: r1, label: "LSP r2, OL=1", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, Sequence: +1, ATT/P/OL: 0/0/1}, new: [Sequence, ATT/P/OL], tag: [LSP ID, ATT/P/OL]}
      - {from: r2, to: r4, label: "LSP r2, OL=1", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, Sequence: +1, ATT/P/OL: 0/0/1}, new: [Sequence, ATT/P/OL], tag: [LSP ID, ATT/P/OL]}
  - caption: SPF on r1 still reaches r2, but won't continue through r2's TLV 22 links. The only way to r4 is south, at 30 + 10 + 10 = 50. r4 does the same for traffic back toward h1, so both directions move.
    tables: {"r1's routes": {set: [[192.168.2.0/24, "10.0.2.1 (r3)", "50"]]}}
    send:
      - {path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {path: [h2, r4, r3, r1, h1], label: "dst 192.168.1.10", color: "#c2255c", at: 0.5}
  - caption: r2's own prefixes still hang off vertex r2, so 10.255.0.2/32 stays installed. A ping or SSH session with destination address 10.255.0.2 still reaches r2 for the upgrade work.
    send: [{path: [h1, r1, r2], label: "dst 10.255.0.2", color: "#2b8a3e"}]
```

**Stricter than OSPF.** Open Shortest Path First (OSPF) has a similar tool, Stub Router Advertisement ([RFC 6987](https://www.rfc-editor.org/rfc/rfc6987.html), `max-metric 65535`). It only makes the router expensive, so OSPF still transits it as a last resort when no other path exists. RFC 3277 §3 notes the same contrast: with the IS-IS bit, no transit paths are calculated through the router. IS-IS `OL = 1` is a strict transit exclusion.

If `r1–r3` were down, so that `r2` were the *only* path to `r4`, IS-IS would still refuse to transit `r2`. It would rather drop the traffic than risk forwarding it into a router whose tables are incomplete.

Step through that last-resort case, with `r1–r3` down:

<!-- only: srl -->
```show
title: Overload with no other way round
text: A what-if, with r2 in overload and the r1–r3 link down.
simplifies: The OSPF half is described in the caption only; this lab runs IS-IS.
start:
  ports:
    r2:eth1: {text: OL=1, tone: warn}
    r2:eth2: {text: OL=1, tone: warn}
simulate:
  - caption: r1–r3 fails. The only physical path from r1 to r4 now goes through r2.
    links: {r1:e1-2: down}
  - caption: IS-IS SPF still refuses to transit an overloaded router, so r1 has no route to 192.168.2.0/24 and drops h1's traffic. OSPF's max-metric would only make r2 expensive, and with no alternative OSPF would still use it.
    send: [{path: [h1, r1], label: "dst 192.168.2.10", color: "#c92a2a", drop: "r1: no route (r2 overloaded)"}]
  - caption: r2's own loopback is still reachable, because overload never hides a router's own prefixes.
    send: [{path: [h1, r1, r2], label: "dst 10.255.0.2", color: "#2b8a3e"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Overload with no other way round
text: A what-if, with r2 in overload and the r1–r3 link down.
simplifies: The OSPF half is described in the caption only; this lab runs IS-IS.
start:
  ports:
    r2:eth1: {text: OL=1, tone: warn}
    r2:eth2: {text: OL=1, tone: warn}
simulate:
  - caption: r1–r3 fails. The only physical path from r1 to r4 now goes through r2.
    links: {r1:eth2: down}
  - caption: IS-IS SPF still refuses to transit an overloaded router, so r1 has no route to 192.168.2.0/24 and drops h1's traffic. OSPF's max-metric would only make r2 expensive, and with no alternative OSPF would still use it.
    send: [{path: [h1, r1], label: "dst 192.168.2.10", color: "#c92a2a", drop: "r1: no route (r2 overloaded)"}]
  - caption: r2's own loopback is still reachable, because overload never hides a router's own prefixes.
    send: [{path: [h1, r1, r2], label: "dst 10.255.0.2", color: "#2b8a3e"}]
```
<!-- /only -->

<!-- only: srl -->
**Manual maintenance vs `on-boot` reload protection.** You use `OL = 1` in two complementary ways in production:
<!-- /only -->
<!-- only: frr -->
**Manual maintenance vs on-startup reload protection.** You use `OL = 1` in two complementary ways in production:
<!-- /only -->
- **Manual drain (`set-overload-bit` on `r2`):** you set it before an upgrade, and one command moves transit traffic off `r2` in both directions. You clear it (`no set-overload-bit`) once the upgrade finishes.
<!-- only: srl -->
- **Automatic reload guard (`overload on-boot timeout 180` on `r1`):** holds `OL = 1` for `180 s` whenever `r1` boots. That gives BGP time to converge before neighbors send transit traffic through `r1`.
<!-- /only -->
<!-- only: frr -->
- **Automatic reload guard (`set-overload-bit on-startup 180` on `r1`):** holds `OL = 1` for `180 s` whenever IS-IS starts on `r1`. That gives BGP time to converge before neighbors send transit traffic through `r1`.
<!-- /only -->

<!-- only: srl -->
Step through the on-boot guard you will configure on `r1`:
<!-- /only -->
<!-- only: frr -->
Step through the on-startup guard you will configure on `r1`:
<!-- /only -->

<!-- only: srl -->
```show
title: overload on-boot timeout 180
text: A what-if, with r1 (SR Linux) rebooting after Task 1.
simplifies: The 180 s are squeezed into steps; h1 is drawn as the only host behind r1.
start:
  ports:
    r1:e1-1: Up
    r1:e1-2: Up
simulate:
  - caption: r1 boots. Its first LSP carries OL = 1, so r2, r3 and r4 won't route transit traffic through r1, while h1's own subnet behind r1 stays reachable.
    ports: {r1:e1-1: {text: "OL=1 (180 s)", tone: warn}, r1:e1-2: {text: "OL=1 (180 s)", tone: warn}}
    send:
      - {from: r1, to: r2, label: "LSP r1, OL=1", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, ATT/P/OL: 0/0/1}, tag: [ATT/P/OL]}
      - {from: r1, to: r3, label: "LSP r1, OL=1", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, ATT/P/OL: 0/0/1}, tag: [ATT/P/OL]}
  - caption: During those 180 s, BGP on a real router would finish loading its table.
    ports: {r1:e1-1: {text: "OL=1 (90 s left)", tone: warn}, r1:e1-2: {text: "OL=1 (90 s left)", tone: warn}}
  - caption: When the timer runs out, r1 floods a new LSP with OL = 0 and becomes a normal transit router again. No one has to remember to clear it.
    ports: {r1:e1-1: {text: OL=0, tone: ok}, r1:e1-2: {text: OL=0, tone: ok}}
    send:
      - {from: r1, to: r2, label: "LSP r1, OL=0", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, ATT/P/OL: 0/0/0}, new: [ATT/P/OL], tag: [ATT/P/OL]}
      - {from: r1, to: r3, label: "LSP r1, OL=0", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, ATT/P/OL: 0/0/0}, new: [ATT/P/OL], tag: [ATT/P/OL]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: set-overload-bit on-startup 180
text: A what-if, with IS-IS restarting on r1 after Task 1.
simplifies: The 180 s are squeezed into steps; h1 is drawn as the only host behind r1.
start:
  ports:
    r1:eth1: Up
    r1:eth2: Up
simulate:
  - caption: IS-IS starts on r1. Its first LSP carries OL = 1, so r2, r3 and r4 won't route transit traffic through r1, while h1's own subnet behind r1 stays reachable.
    ports: {r1:eth1: {text: "OL=1 (180 s)", tone: warn}, r1:eth2: {text: "OL=1 (180 s)", tone: warn}}
    send:
      - {from: r1, to: r2, label: "LSP r1, OL=1", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, ATT/P/OL: 0/0/1}, tag: [ATT/P/OL]}
      - {from: r1, to: r3, label: "LSP r1, OL=1", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, ATT/P/OL: 0/0/1}, tag: [ATT/P/OL]}
  - caption: During those 180 s, BGP on a real router would finish loading its table.
    ports: {r1:eth1: {text: "OL=1 (90 s left)", tone: warn}, r1:eth2: {text: "OL=1 (90 s left)", tone: warn}}
  - caption: When the timer runs out, r1 floods a new LSP with OL = 0 and becomes a normal transit router again. No one has to remember to clear it.
    ports: {r1:eth1: {text: OL=0, tone: ok}, r1:eth2: {text: OL=0, tone: ok}}
    send:
      - {from: r1, to: r2, label: "LSP r1, OL=0", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, ATT/P/OL: 0/0/0}, new: [ATT/P/OL], tag: [ATT/P/OL]}
      - {from: r1, to: r3, label: "LSP r1, OL=0", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, ATT/P/OL: 0/0/0}, new: [ATT/P/OL], tag: [ATT/P/OL]}
```
<!-- /only -->


<details class="deeper"><summary>Going deeper: the exact Overload rules, and where they surprise people</summary>

RFC 3787 §4 pins down what the bit means for Internet Protocol (IP) routers:

- It is set in the router's own LSP **number 0** (fragment 0 of `r2.00`). A bit set in another
  fragment means nothing.
- It **SHOULD NOT** be set in a pseudonode LSP, and receivers ignore it there. An overloaded Designated Intermediate System (DIS) therefore doesn't cut its shared LAN in two: the other routers still reach each other through the
  pseudonode, which is not overloaded.
- Receivers treat the overloaded router's IP prefixes as **directly connected** to it: reachable,
  but never via a path that continues through it. So an overloaded router should be careful what it
  advertises: a default route or a redistributed prefix it originates still attracts traffic to
  itself.

**On-startup overload, precisely.** RFC 3277 describes the restart blackhole: IS-IS usually finishes first, Border Gateway Protocol needs longer, and in between the router attracts transit traffic for
destinations it hasn't learned yet. With `set-overload-bit on-startup 180` (FRR) the router
originates its first LSP with OL already set and clears it after 180 s. A timer is a guess; RFC 3277 §3 lists a BGP prefix count as another possible trigger.

**Per topology.** With Multi-Topology the header bit covers only MT-ID 0. IPv6 (MT-ID 2) has its
own **O** bit in the TLV 229 topology entry ([RFC 5120 §4](https://www.rfc-editor.org/rfc/rfc5120.html#section-4)), so a router can be drained for one family and not the other,
and forgetting the second bit is an easy mistake during maintenance.

</details>

## Draining transit traffic with the Overload Bit

**Predict.** Run **Traceroute h1 → h2** first and confirm it crosses `r2`. Concepts showed where the traffic goes; now predict how the move feels to `h1`. Start **Steady ping h1 → h2 (30 s)** in **Tests**, and apply the `r2` part of Task 1 while it runs. Will any replies go missing during the switch, and why?

<!-- only: srl -->
**Task 1.** Place `r2` (FRR) into immediate maintenance with `set-overload-bit`, and configure `on-boot` overload protection (`timeout 180` seconds) on `r1` (SR Linux):
<!-- /only -->
<!-- only: frr -->
**Task 1.** Place `r2` into immediate maintenance with `set-overload-bit`, and configure on-startup overload protection (`180` seconds) on `r1`:
<!-- /only -->

```on:r2
configure terminal
router isis core
 set-overload-bit
exit
end
```

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols isis instance core overload on-boot set-bit true
set / network-instance default protocols isis instance core overload on-boot timeout 180
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router isis core
 set-overload-bit on-startup 180
exit
end
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    router isis core
     set-overload-bit
     set-overload-bit on-startup 180
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-l1.html
eos:
  cmd: |
    router isis core
     set-overload-bit
     set-overload-bit on-startup 180
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Inspect `r2`'s LSDB flag, `r1`'s route to `192.168.2.0/24`, and run both **Traceroute h1 → h2** and **Ping overloaded r2 loopback from h1**:

```on:r2
show isis database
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
ping -c 3 10.255.0.2
```

What to look for:
- `show isis database` on `r2`: `r2.00-00` shows `0/0/1` under `ATT/P/OL`, and its `SeqNumber` went up by `1`.
- `r1`'s route to `192.168.2.0/24`: the next hop moved from `r2` (`10.0.1.1`, metric `30`) to `10.0.2.1` (`r3`, metric `50`).
- **Traceroute h1 → h2** now crosses `r3`.
- `ping 10.255.0.2` still gets `0% packet loss`. `r2`'s loopback stays installed as a leaf route, so you can still manage `r2` while no customer transit traffic crosses it.
- The summary line of **Steady ping h1 → h2 (30 s)** tells you whether your prediction about lost replies held.

<!-- only: srl -->
On `r1`, `overload on-boot timeout 180` is now in the configuration, so any future reboot holds `OL = 1` for 180 seconds, to give BGP time to settle.
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: when FRR's on-startup timer runs</summary>
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: SR Linux overload on-boot timer vs FRR on-startup</summary>

Committing `overload on-boot` on a running SR Linux node starts the timer at the commit. In our run `r1` had booted about 20 s before Task 1. `OL = 1` appeared in `r1.00-00` at once and stayed for about 180 s after the commit; it was still set 201 s after boot. So the bit was held for the whole timeout, not for what was left of 180 s since boot.

FRR's `set-overload-bit on-startup <N>` triggers on process startup instead. Setting `on-boot` on edge router `r1`, rather than on backup transit `r3`, avoids overloading both transit paths at once right after lab startup.
<!-- /only -->
<!-- only: frr -->
FRR's `set-overload-bit on-startup <N>` acts when the IS-IS process starts. Configuring it on a running router changes nothing until the next restart of `isisd` or the router, which then sets `OL = 1` for the configured time. Setting on-startup overload on edge router `r1`, rather than on backup transit `r3`, avoids overloading both transit paths at once right after lab startup.
<!-- /only -->

</details>
<!-- only: frr -->

Step through what that one flag did, as your traceroute and ping saw it:

```show
title: Overload bit drains h1 ↔ h2 off r2 while keeping r2's loopback reachable
text: After Task 1, r2 floods r2.00-00 with OL=1. Transit traffic shifts cleanly to r3 while management traffic still reaches r2 (10.255.0.2).
simulate:
  - caption: set-overload-bit makes r2 raise its sequence number and flood r2.00-00 with OL = 1 to both neighbors. Its links and adjacencies stay Up.
    send:
      - {from: r2, to: r1, label: "L2 LSP r2.00-00 (OL=1)", color: "#c92a2a", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, ATT/P/OL: 0/0/1}, new: [ATT/P/OL], tag: [ATT/P/OL]}
      - {from: r2, to: r4, label: "L2 LSP r2.00-00 (OL=1)", color: "#c92a2a", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, ATT/P/OL: 0/0/1}, new: [ATT/P/OL], tag: [ATT/P/OL]}
    ports: {r2:eth1: {text: OL = 1, tone: warn}, r2:eth2: {text: OL = 1, tone: warn}}
  - caption: SPF on r1 and r4 won't go through an overloaded router, so h1's traffic for 192.168.2.10 leaves r1 out of egress interface eth2 and crosses r3 (metric 50), in both directions.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "Transit h1→h2 via r3", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}}
  - caption: r2 is still a leaf in everyone's tree, so its own prefixes stay reachable. h1's ping to r2's loopback 10.255.0.2 still crosses r1–r2, which is what keeps management access during maintenance.
    send:
      - {path: [h1, r1, r2], label: "Mgmt ping 10.255.0.2 (ok!)", color: "#2b8a3e", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 10.255.0.2}}
```
<!-- /only -->

### What happened

One command on `r2` flooded `r2.00-00` with `OL = 1`. `r1` and `r4` kept `r2` as a leaf vertex, so `10.255.0.2/32` stayed installed, but they took `r2` out of every transit path. `h1 ↔ h2` traffic moved onto `r3` in both directions. No link went down and no neighbor's metric was edited.
<!-- only: srl -->

Step through the drain from `r2`'s one command to the two pings:

```show
title: Overload bit drains h1 ↔ h2 off r2 while keeping r2's loopback reachable
text: After Task 1, r2 floods r2.00-00 with OL=1. Transit traffic shifts cleanly to r3 while management traffic still reaches r2 (10.255.0.2).
simulate:
  - caption: "set-overload-bit makes r2 re-originate its LSP, r2.00-00, with the overload (OL) bit set, ATT/P/OL = 0/0/1. It floods to r1 and r4. Its adjacencies stay Up and no metric changes."
    send:
      - {from: r2, to: r1, label: "L2 LSP r2.00-00 (OL=1)", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "ATT/P/OL": "0/0/1"}, new: ["ATT/P/OL"], tag: ["ATT/P/OL"]}
      - {from: r2, to: r4, label: "L2 LSP r2.00-00 (OL=1)", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "ATT/P/OL": "0/0/1"}, new: ["ATT/P/OL"], tag: ["ATT/P/OL"]}
  - caption: "r1 and r4 rerun SPF. An overloaded router is never used as a transit hop, so h1's traffic with destination address 192.168.2.10 moves to the south path via r3, and r4's replies do the same."
    send:
      - {path: [h1, r1, r3, r4, h2], label: "Transit h1→h2 via r3", color: "#e8590c", pdu: {proto: ICMP Echo request, Dst address: 192.168.2.10}}
  - caption: "r2 is still a leaf in everyone's SPF tree, so its own prefixes stay reachable. h1's ping with destination address 10.255.0.2 still reaches r2, ready for the operator to work on it."
    send:
      - {path: [h1, r1, r2], label: "Mgmt ping 10.255.0.2 (ok!)", color: "#2b8a3e", pdu: {proto: ICMP Echo request, Dst address: 10.255.0.2}}
```
<!-- /only -->

> **Think about it:** IS-IS drops transit traffic rather than use an overloaded `r2` as the last path, while OSPF's `max-metric router-lsa 65535` would still use it. In which maintenance situations would you want OSPF's last-resort behavior, and when is the strict IS-IS rule the safer one?

```quiz
question: "After Task 1, why can h1 still ping 10.255.0.2 while its traffic for h2 avoids r2?"
choices:
  - text: "Overload stops SPF going through r2, but r2's own prefixes still hang off r2 as leaves"
    correct: true
    why: "SPF reaches vertex r2 and installs what r2 advertises; it only refuses to follow r2's links on to other routers."
  - text: "Pings are exempt from the overload bit"
    why: "The overload bit acts on routes, not on packet types. The loopback is reachable because it belongs to r2 itself."
  - text: "r2's loopback is reached through r3"
    why: "The loopback route still points at r2 directly over r1–r2; only transit through r2 was removed."
```

```quiz
question: "With r2 in overload and r1–r3 down, what happens to h1's traffic for h2?"
choices:
  - text: "It is dropped: IS-IS never transits an overloaded router, even as the last path"
    correct: true
    why: "The overload bit removes r2 from transit paths entirely. OSPF's max-metric only makes a router expensive, so OSPF would still use it."
  - text: "It goes through r2, because r2 is the only path left"
    why: "That's OSPF's max-metric behavior. IS-IS overload is a strict exclusion, not a high cost."
  - text: "It goes through r2's loopback instead"
    why: "A loopback is a leaf, not a path to other routers. Traffic for h2 has to transit r2, which overload forbids."
```

<!-- only: srl -->
```quiz
question: "Why use an overload on-boot timer on a router that also runs BGP?"
choices:
  - text: "IS-IS converges in seconds but BGP takes longer, and overload keeps transit traffic away until BGP is ready"
    correct: true
    why: "Without it, neighbors route through the rebooted router as soon as IS-IS is Up and it drops destinations BGP hasn't relearned yet."
  - text: "It makes IS-IS adjacencies come up faster after a reload"
    why: "Adjacencies form at the normal speed; overload only changes how others use the router in SPF."
  - text: "It stops the router from receiving LSPs while it boots"
    why: "The router floods and receives LSPs normally; it just advertises OL = 1 in its own LSP."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why use set-overload-bit on-startup on a router that also runs BGP?"
choices:
  - text: "IS-IS converges in seconds but BGP takes longer, and overload keeps transit traffic away until BGP is ready"
    correct: true
    why: "Without it, neighbors route through the rebooted router as soon as IS-IS is Up and it drops destinations BGP hasn't relearned yet."
  - text: "It makes IS-IS adjacencies come up faster after a reload"
    why: "Adjacencies form at the normal speed; overload only changes how others use the router in SPF."
  - text: "It stops the router from receiving LSPs while it boots"
    why: "The router floods and receives LSPs normally; it just advertises OL = 1 in its own LSP."
```
<!-- /only -->

## Summary

- The overload bit is a flag in a router's own LSP. Other routers stop sending transit traffic through that router but can still reach its own prefixes.
- One command moves traffic off the router in both directions, with no link shut down and no metric edited on a neighbor.
- A rebooted router can attract traffic before BGP has learned its routes, and it drops what it can't forward. Setting the bit at startup keeps transit traffic away until a timer or another trigger clears it.
- IS-IS never uses an overloaded router for transit, even when no other path exists. OSPF's stub router advertisement only makes the router expensive, so OSPF still uses it as a last resort.
- The bit doesn't change the links and prefixes in the LSP. Each receiving router's SPF decides not to continue through the overloaded one.
- In a Multi-Topology network each topology has its own overload bit, so a router can be drained for IPv4 and still carry IPv6.
<!-- only: srl -->
- You drained r2. Traffic between h1 and h2 moved to the path through r3, h1 could still ping r2's loopback, and r1 is now set to hold the bit for 180 seconds.
<!-- /only -->
<!-- only: frr -->
- You drained r2. Traffic between h1 and h2 moved to the path through r3, h1 could still ping r2's loopback, and r1 will now set the bit for 180 seconds when it restarts.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Overload bit (OL) | The LSP flag that keeps transit traffic away while the router itself stays reachable | Concepts for this lab |
| Transit traffic | Traffic that passes through a router toward somewhere else | Concepts for this lab |
| Drain | To move transit traffic off a router before maintenance | Concepts for this lab |
| LSP flags byte | The byte in the LSP header that holds the partition repair, attached, overload and IS Type bits | Concepts for this lab |
| Stub Router Advertisement | OSPF's similar tool, which sets the router's link metrics to 65535 but still allows last-resort transit | Concepts for this lab |
| Startup overload | Setting the bit when the router starts, so that BGP has time to converge | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-operations-convergence-overload-bit
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-operations-convergence-overload-bit-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

- An attacker who injects a forged LSP with `OL = 1` for a backbone router can force all transit traffic off that node. That congests the backup links, or blackholes traffic if no alternate path exists.
- Leaving `set-overload-bit` forgotten on a router after maintenance silently halves backbone capacity until the backup path fails.
<!-- only: srl -->
- Notice it: `show isis database` on FRR shows `ATT/P/OL` as `0/0/1`, or `show network-instance default protocols isis database` on SR Linux flags `overload`.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show isis database` shows `ATT/P/OL` as `0/0/1` on a router nobody scheduled for maintenance.
<!-- /only -->
- Stop it: authenticate LSPs (RFC 5304, Lab 5 of this series) and alert on any router advertising `OL = 1` outside a scheduled maintenance window.

## Further consideration

<!-- only: srl -->
1. A fixed `on-boot timeout 180` is a guess. If BGP converges in 25 seconds, you waste 155 seconds of capacity; if BGP takes 240 seconds, you still blackhole traffic for 60 seconds. How do event-driven triggers (like `on-startup wait-for-bgp`) interact with BGP End-of-RIB markers (RFC 4724), and what failsafe timeout must you still keep?
<!-- /only -->
<!-- only: frr -->
1. A fixed `on-startup 180` is a guess. If BGP converges in 25 seconds, you waste 155 seconds of capacity; if BGP takes 240 seconds, you still blackhole traffic for 60 seconds. How do event-driven triggers (like `on-startup wait-for-bgp`) interact with BGP End-of-RIB markers (RFC 4724), and what failsafe timeout must you still keep?
<!-- /only -->
2. Why does IS-IS still allow packets destined to an overloaded router's *own* prefixes (`10.255.0.2/32`) while excluding it from transit paths?

## Reference

- Radia Perlman, Ross Callon and Michael Shand, ["Routing Architecture"](https://www.zx.net.nz/mirror/digital/DTJ/www.hpl.hp.com/hpjournal/dtj/vol5num1/vol5num1art5.pdf), Digital Technical Journal vol. 5 no. 1, 1993: the overload flag as the designers' answer to a router without room for its LSP database (§8) (Introduction)
- [RFC 3277](https://www.rfc-editor.org/rfc/rfc3277.html): IS-IS Transient Blackhole Avoidance — the reload blackhole (§1), overload bit on startup; suggested triggers, and the drawback when the router is the only path (§3); by Danny McPherson, April 2002; OSPF's similar mechanisms came only after the IS-IS one proved useful (§3; Introduction)
- [RFC 1142 §9.8 and §7.2.5](https://www.rfc-editor.org/rfc/rfc1142.html) (the ISO/IEC 10589 text): LSP header fields and the P/ATT/overload/IS Type bit numbering (§9.8, Going deeper: r2's LSP header); Overload, IS Type and Area Addresses are read only from LSP number 0 (§7.2.5)
- Packet capture of this lab (tcpdump on `r1`, December 2026): `r2.00-00` with flags `0x07` after `set-overload-bit` (Going deeper: r2's LSP header)
- [RFC 3787 §4](https://www.rfc-editor.org/rfc/rfc3787.html#section-4): Operational recommendations for the overload bit
<!-- only: srl -->
- [Nokia SR Linux 25.7 IS-IS guide](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): overload options (immediate, `overload on-boot`)
<!-- /only -->
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `set-overload-bit`
- [RFC 5120 §4](https://www.rfc-editor.org/rfc/rfc5120.html#section-4): per-topology overload (O) bit
- [RFC 6987](https://www.rfc-editor.org/rfc/rfc6987.html): OSPF stub router advertisement (max-metric)
<!-- only: srl -->
- Live output from this lab (December 2026, SR Linux 25.10.1): `r1`'s `last-booted` time, the Task 1 commit, and `r1.00-00`'s `ATT/P/OL` on `r2` until the on-boot overload cleared
<!-- /only -->
