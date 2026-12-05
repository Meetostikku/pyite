# IS-IS operations, convergence, BFD, and authentication

Getting Intermediate System to Intermediate System (IS-IS) adjacencies up is only half of running a backbone. In production, you also need to take routers down for upgrades without dropping traffic, stop flapping optics from burning 100% Central Processing Unit (CPU), detect silent link failures in milliseconds with Bidirectional Forwarding Detection (BFD), and prevent anyone on a wire from injecting fake Link State Protocol Data Units (LSPs). This lesson covers the five operational mechanisms that harden an IS-IS domain.

## Draining transit traffic: the Overload Bit (OL)

Suppose you need to upgrade software on transit router `r2`. Shutting its interfaces causes an immediate hit and cuts off Secure Shell (SSH) access to `r2`'s loopback. Raising interface metrics works, but requires editing both ends of every link. Worse, when `r2` finishes rebooting, IS-IS converges in milliseconds while Border Gateway Protocol (BGP) may still need a minute to re-learn full tables — so peers start sending transit traffic into `r2` before `r2` knows how to forward it (a **transient blackhole**, Request for Comments, RFC 3277).

The **Overload (OL) bit** solves both maintenance and reload safety with a single bit in the flags byte of a router's non-pseudonode LSP header (`ATT/P/OL = 0/0/1`). Originally invented for routers that ran out of memory to hold a full Link-State Database (LSDB), operators now set it deliberately (RFC 3787 §4):
- When Shortest Path First (SPF) sees `OL = 1` on `r2.00-00`, it **refuses to traverse `r2`'s outgoing Type-Length-Value (TLV) 22 links** — so no transit traffic crosses `r2`.
- SPF **still installs `r2`'s own TLV 135 prefixes** (such as loopback `10.255.0.2/32`), so SSH and telemetry to `r2` keep working normally.
- Configuring **on-boot / on-startup overload** (for example, `180 s` or `wait-for-bgp`) automatically holds `OL = 1` after a reboot until BGP or Label Distribution Protocol (LDP) finishes converging.

**Contrast with OSPF:** Open Shortest Path First (OSPF) Stub Router Advertisement (RFC 6987) advertises transit links at maximum cost `65535`, so OSPF *will* still use the router as a last resort if no alternate path exists. IS-IS's `OL = 1` is stricter: if `r2` is the *only* path to a remote destination, IS-IS excludes `r2` from transit completely and drops that route. Forgetting to clear `OL = 1` after maintenance is a classic outage cause.

## LSP lifetime, refresh, purges, and RFC 6232 POI

Unlike OSPF Link-State Advertisements (LSAs) — which count *up* from `0` to `3600 s` — IS-IS LSPs carry a 16-bit **`Remaining Lifetime`** counting **down** from `max-lsp-lifetime` (default `1200 s`) to `0` (International Organization for Standardization, ISO/IEC 10589 §7.3.16).

```mermaid
flowchart LR
  O["Originate LSP<br/>Lifetime = 3600 s"] -->|"counts down 1800 s"| R["Refresh LSP<br/>Seq++, reset 3600 s"]
  R --> O
  O -->|"withdraw early"| P["Purge: Lifetime = 0<br/>Checksum = 0 + TLV 13"]
  P -->|"ZeroAgeLifetime (60 s)"| D["Delete from LSDB"]
```

- **Refresh interval:** Before an LSP approaches zero, its owner increments the Sequence Number and re-floods it every `lsp-refresh-interval` (default `900 s` on FRRouting, `600 s` on Nokia Service Router Linux). On large backbones, operators raise `max-lsp-lifetime` to **`3600 s`** (or higher, RFC 3787 §6) and `lsp-refresh-interval` to **`1800 s`** to cut background flooding by 3× while keeping a wide safety margin. Always keep `lsp-refresh` well below `max-lsp-lifetime` (at least `300 s` lower), or LSPs expire before refreshes arrive.
- **Purges and ZeroAgeLifetime:** To withdraw an LSP early (for instance, an old pseudonode LSP after a Designated Intermediate System (DIS) handover), a router floods a **purge** (`Remaining Lifetime = 0`, `Checksum = 0`). Every router retains that purged header for **`ZeroAgeLifetime` (`60 s`)** before deleting it so a delayed copy cannot reinstall it.
- **RFC 6232 Purge Originator Identification (POI):** Historically, a purge carried only the *victim's* LSP ID, never who sent it. If a buggy or rogue router purged someone else's LSP, operators had no idea which box caused the outage. **RFC 6232 §3** added **TLV 13 (*POI*)**, stamping the purging router's 6-byte System ID onto every `Remaining Lifetime = 0` purge so captures and LSDB logs name the culprit immediately.

## Fast convergence without meltdown: SPF backoff and LSP throttling

Operators want two opposite things from SPF: react in **tens of milliseconds** to a single fiber cut, yet refuse to thrash the CPU and Forwarding Information Base (FIB) if a dying optic flaps 20 times in 5 seconds.

**RFC 8405** (*SPF Back-Off Delay Algorithm*) achieves both with a three-state finite state machine (implemented by FRR's `spf-delay-ietf`):

```mermaid
stateDiagram-v2
  [*] --> QUIET
  QUIET --> SHORT_WAIT: First event (SPF in INITIAL_SPF_DELAY, 50 ms)
  SHORT_WAIT --> SHORT_WAIT: More events before TIME_TO_LEARN (SPF in 200 ms)
  SHORT_WAIT --> LONG_WAIT: TIME_TO_LEARN expires (SPF in 5000 ms)
  SHORT_WAIT --> QUIET: No events for HOLDDOWN (10 s)
  LONG_WAIT --> QUIET: No events for HOLDDOWN (10 s)
```

- **`QUIET` → `SHORT_WAIT`:** The first topology event starts the `TIME_TO_LEARN` timer (for example, `500 ms`) and schedules SPF after `INITIAL_SPF_DELAY` (`50 ms`) — fast enough for sub-second failover, yet long enough to coalesce LSPs from both ends of a cut link.
- **`SHORT_WAIT`:** Additional events before `TIME_TO_LEARN` expires schedule SPF after `SHORT_SPF_DELAY` (`200 ms`), absorbing multi-link Shared Risk Link Group (SRLG) failures cleanly.
- **`LONG_WAIT`:** If events keep arriving past `TIME_TO_LEARN`, the router enters `LONG_WAIT` and slows SPF to `LONG_SPF_DELAY` (`5000 ms`) until the network stays silent for `HOLDDOWN_INTERVAL` (`10 s`).

Note a real vendor difference: FRR's `spf-delay-ietf` runs RFC 8405's exact three-step table (`50 / 200 / 5000 ms`), whereas SR Linux's `timers spf initial-wait / second-wait / max-wait` runs classic exponential backoff (`50 → 200 → 400 → 800 → … → 5000 ms`). **LSP generation throttling** applies the same backoff before a router originates and floods new versions of its own LSP. Keeping backoff timers aligned across all routers in an area prevents transient micro-loops caused by one router converging 950 ms ahead of its neighbor.

## Sub-second failure detection: BFD for IS-IS (RFC 6213)

Fast SPF only helps *after* a router realizes a link is dead. If a silent Layer 2 switch failure drops frames without dropping physical carrier, IS-IS waits its full Hello Holding Time (`27–30 s`) before tearing down the adjacency. Shrinking IS-IS Hellos to `100 ms` does not scale because the routing daemon processes Hellos in software alongside LSPs and SPF.

Instead, operators leave IS-IS Hellos conservative (`3–9 s`) and bind **Bidirectional Forwarding Detection (BFD)** (RFC 5880 / RFC 5881, User Datagram Protocol, UDP port `3784`, single-hop Time to Live `TTL = 255`) to IS-IS. At a `300 ms` transmit/receive interval with detection multiplier `3`, BFD detects a silent failure in `900 ms` — **30× faster** than IS-IS Hellos — and can be offloaded to line-card hardware.

**RFC 6213 §3** adds **TLV 148 (*BFD-Enabled*)** to IS-IS Hellos, listing each `(MT-ID, NLPID)` pair that requires BFD. Without TLV 148, if `r3` enabled BFD while `r4` forgot, `r3` could bring the IS-IS adjacency up and then tear it down repeatedly when BFD failed to come up. With TLV 148, both sides know explicitly whether BFD is required before declaring the adjacency usable.

## Cryptographic authentication (RFC 5304 and RFC 5310)

Without authentication, any host on an Ethernet segment can inject a spoofed Hello, a forged LSP with low metrics, or a `Remaining Lifetime = 0` purge that tears down a router's routes across the entire domain.

**RFC 5304** replaces cleartext passwords with **Hash-based Message Authentication Code using Message Digest 5 (HMAC-MD5)** carried in **TLV 10 (*Authentication*)** with Authentication Type **`54` (`0x36`)** followed by a 16-byte digest.

```figure
type: header
title: "TLV 10 Authentication, HMAC-MD5 (RFC 5304 §2)"
fields:
  - {name: "Type", bits: 8, value: "10"}
  - {name: "Length", bits: 8, value: "17", about: "Bytes that follow: 1 for the type plus 16 for the digest"}
  - {name: "Authentication Type", bits: 8, value: 54, highlight: true, about: "54 (0x36) means HMAC-MD5"}
  - {name: "Authentication Value", short: "HMAC-MD5 Digest", bits: 128, about: "Keyed hash of the PDU; computed with this field, the lifetime and the checksum zeroed"}
```

IS-IS separates authentication into two scopes:
- **Per-link Hello authentication:** protects Intermediate System Hellos (IIHs) on an individual interface so neighboring routers can use different link keys.
- **Area / domain-wide LSP & SNP authentication:** protects LSPs, Complete Sequence Numbers PDUs (CSNPs), and Partial Sequence Numbers PDUs (PSNPs) across the whole Level 1 area or Level 2 domain. Every router in the level must share the same key because LSPs flood hop by hop untouched.

**How RFC 5304 signs an aging LSP:** An LSP's `Remaining Lifetime` ticks down every second at every router, and its `Checksum` changes with the PDU. If routers hashed the raw bytes on the wire, every LSP's signature would fail one second after origination! **RFC 5304 §2** solves this by **zeroing three mutable fields** — `Remaining Lifetime`, `Checksum`, and the 16-byte digest slot inside TLV 10 — before computing HMAC-MD5. Every receiver performs the exact same zeroing before verifying the digest.

**Limitation and RFC 5310:** RFC 5304 has two weaknesses: MD5 is cryptographically aged, and TLV 10 Type 54 has **no Key ID field**, so rotating a shared secret requires temporarily relaxing verification (such as SR Linux's `check-received loose` mode) or bouncing adjacencies. **RFC 5310** fixes both with **TLV 10 Type `3`**, adding a 2-byte **Key ID** and supporting **HMAC-SHA-256** keychains for hitless key rollover.

## Check your understanding

1. Transit router `r2` sets `OL = 1` for maintenance. Can an operator still SSH to `r2`'s loopback `10.255.0.2/32`, and what happens to transit traffic if `r2` is the *only* path to a remote subnet?

   <details class="deeper"><summary>Answer</summary>

   SSH to `10.255.0.2/32` still works because SPF still installs an overloaded router's own TLV 135 prefixes. However, IS-IS excludes `r2` from all transit calculations, so if `r2` is the *only* path to a remote subnet, that subnet becomes unreachable (unlike OSPF's RFC 6987 max-metric, which still uses the router as a last resort).

   </details>

2. Why must `lsp-refresh-interval` always be set substantially lower than `max-lsp-lifetime` (for example, `1800 s` vs `3600 s`)?

   <details class="deeper"><summary>Answer</summary>

   Because `Remaining Lifetime` counts down toward `0` on every router. If the refresh interval is too close to or larger than `max-lsp-lifetime`, the LSP expires (`0`) and is purged from neighbors' LSDBs before the originator's refresh arrives.

   </details>

3. A link protected by BFD (`300 ms` tx/rx, multiplier `3`) suffers a silent switch drop without losing physical carrier. Roughly how long does it take BFD to notify IS-IS compared to default IS-IS Hellos (`27–30 s`)?

   <details class="deeper"><summary>Answer</summary>

   About `900 ms` (`300 ms × 3`) — roughly 30× faster than waiting `27–30 s` for the IS-IS Hello Holding Time to expire.

   </details>

4. Why does RFC 5304 zero out `Remaining Lifetime` and `Checksum` before computing an LSP's HMAC-MD5 digest?

   <details class="deeper"><summary>Answer</summary>

   Because `Remaining Lifetime` decrements every second as the LSP sits in each router's LSDB and floods across hops. Zeroing those mutable fields ensures every router in the domain hashes the exact same immutable bytes.

   </details>

## Where you'll see this

- `isis-operations-convergence-overload-bit`: draining `r2` with `OL = 1` and configuring `on-boot` reload protection on `r1`.
- `isis-operations-convergence-lsp-lifetime-poi`: raising LSP lifetime to `3600 s`, refresh to `1800 s`, and enabling RFC 6232 POI (TLV 13).
- `isis-operations-convergence-spf-backoff-throttling`: configuring RFC 8405 SPF backoff (`50 / 200 / 5000 ms`) and LSP generation throttling across SR Linux and FRR.
- `isis-operations-convergence-bfd-for-isis`: binding `300 ms × 3` BFD sessions to IS-IS with RFC 6213 TLV 148.
- `isis-operations-convergence-hmac-md5-auth`: enabling strict RFC 5304 HMAC-MD5 authentication (TLV 10 type 54) across all PDUs on SR Linux and FRR.
- `isis-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
