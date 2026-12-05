# Sub-second failure detection: BFD for IS-IS (RFC 6213)

## Scenario

All four routers now react to Link State Protocol Data Unit (LSP) changes in `50 ms` thanks to Request for Comments (RFC) 8405 Shortest Path First (SPF) backoff. However, if a silent Layer 2 failure drops frames on the active south path (`r1–r3–r4`) without dropping link carrier, Intermediate System to Intermediate System (IS-IS) still waits `27–30 seconds` for its Hello holdtime to expire. In this lab you bind Bidirectional Forwarding Detection (BFD) (`300 ms × 3 = 900 ms`) to IS-IS across `r1–r3` and `r3–r4`.

| Node | Platform | BFD-protected interfaces | BFD timer units |
|------|----------|--------------------------|-----------------|
| `r1` | Nokia Service Router Linux (SR Linux) | `ethernet-1/2.0` → `r3` | Microseconds (`300000` µs) |
| `r3` | SR Linux | `ethernet-1/1.0` → `r1`, `ethernet-1/2.0` → `r4` | Microseconds (`300000` µs) |
| `r4` | FRRouting (FRR) | `eth2` → `r3` | Milliseconds (`300` ms) |

## Concepts for this lab

In the previous lab (`isis-operations-convergence-spf-backoff-throttling`, and reading lesson `isis-reading-operations-security`), you cut SPF reaction time to `50 ms`. Fast SPF only helps *after* a router realizes a link is dead — this lab adds **sub-second silent-failure detection** with BFD.

**Why BFD beats fast IS-IS Hellos.** Imagine a Layer 2 transport switch or optical transponder between `r3` and `r4` starts silently dropping frames while keeping physical Ethernet carrier `up` on both routers. Because the ports stay `up`, IS-IS waits the full Hello holdtime (`27–30 s`) before declaring the neighbor dead and rerouting. Pushing IS-IS Hellos down to `100 ms` does not scale because the routing daemon processes Hellos in software alongside LSP flooding and SPF.

Instead, operators leave IS-IS Hellos conservative (`3–9 s`) and delegate sub-second detection to **BFD** (RFC 5880 / RFC 5881, User Datagram Protocol, UDP port `3784`, single-hop `TTL = 255`). BFD runs lightweight, fixed-format probes in a dedicated daemon (or hardware Application-Specific Integrated Circuit, ASIC), negotiating the transmit rate as `max(local_tx, remote_rx)` and declaring failure after `detection-multiplier` missed packets. With `300 ms` intervals and multiplier `3`, detection takes `300 ms × 3 = 900 ms` — **30× faster** than IS-IS holdtimes. Watch the unit difference between vendors: SR Linux takes **microseconds** (`300000`), whereas FRR takes **milliseconds** (`300`).

**Coordinating BFD with IS-IS: RFC 6213 TLV 148.** Without coordination, enabling BFD on `r3` while `r4` does not have BFD ready causes an endless flap: IS-IS comes `Up`, `r3` spawns a BFD session that times out, `r3` tears IS-IS down, and the cycle repeats. **RFC 6213 §3** solves this by adding **Type-Length-Value (TLV) 148 (*BFD-Enabled*)** to IS-IS Hellos, listing each Multi-Topology ID (MT-ID) and Network Layer Protocol Identifier (NLPID) pair that requires BFD. Both peers explicitly advertise BFD protection in their Hellos and hold the adjacency out of forwarding until BFD reaches `UP`.

**Step-by-step bring-up and `show` output.** Once Task 1 commits, IS-IS registers each active neighbor (`10.0.2.0` and `10.0.4.1` on `r3`) as a BFD client; BFD exchanges `Down → Init → Up` Control packets on UDP `3784` with `TTL = 255` and locks in `300 ms × 3 = 900 ms` detection. If three consecutive BFD probes are missed, BFD notifies IS-IS immediately, IS-IS tears down the adjacency and floods a new LSP within `10 ms`, and SPF reroutes in `50 ms`. On `r3`, `info from state bfd` displays `total-bfd-sessions 2`, `subscribed-protocols ISIS-0`, and `session-state UP`; on `r4`, `show bfd peers` reports `10.0.4.0` on `eth2` in status `up`.

```figure
type: header
title: "TLV 148 BFD-Enabled (RFC 6213 §2)"
fields:
  - {name: "Type", bits: 8, value: "148"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow: 3 for every topology and protocol pair"}
  - {name: "Reserved", bits: 4, value: 0, about: "Unused, sent as zero"}
  - {name: "MT ID", short: "MT-ID", bits: 12, about: "Multi-Topology ID that BFD protects; 0 is the default topology"}
  - {name: "NLPID", bits: 8, highlight: true, about: "Network Layer Protocol Identifier of the protected protocol: 0xcc IPv4, 0x8e IPv6"}
```

## Before you start

- `isis-reading-operations-security`: BFD timers, UDP 3784, and RFC 6213 TLV 148.
- `isis-operations-convergence-spf-backoff-throttling` and `routing-bfd`: SPF backoff timers and BFD Control sessions.

## Binding BFD to IS-IS (RFC 6213)

<details class="deeper"><summary>Going deeper: SR Linux vs FRR BFD units and JSON paths</summary>

SR Linux configures BFD timers in **microseconds** (`300000` = `300 ms`) and exposes sessions under `info from state bfd | as json` (`"session-state": "UP"`). FRR configures BFD profiles in **milliseconds** (`300`), spawns the BFD peer dynamically once IS-IS comes `Up`, and reports state via `show bfd peers` (or `show bfd peers json`, JavaScript Object Notation, JSON).

</details>

```show
title: BFD Control frames (UDP 3784) protecting the active south path r3–r4
text: After Task 1, Live mode animates real BFD Control packets on r3–r4 (every 300 ms). Simulate shows BFD keeping both ends verified.
live: {link: "r3:e1-2", filter: "udp port 3784", match: "Up", label: "BFD Up", color: "#2b8a3e"}
simulate:
  - {from: r3, to: r4, label: "BFD Control (Up, 300 ms)", at: 0, every: 1.2, count: 3, color: "#2b8a3e"}
  - {from: r4, to: r3, label: "BFD Control (Up, 300 ms)", at: 0.4, every: 1.2, count: 3, color: "#2b8a3e"}
```

**Predict.** Before enabling BFD on `r1–r3` and `r3–r4`, predict which TLV number appears in `r3`'s IS-IS Hellos once `include-bfd-tlv true` is set, and how many `UP` BFD sessions `r3` will report.

**Task 1.** Enable BFD (`300 ms` tx/rx, multiplier `3`) and IS-IS BFD tracking across the active south path — `r1–r3` (SR Linux ↔ SR Linux) and `r3–r4` (SR Linux ↔ FRR):

```on:r1
enter candidate
set / bfd subinterface ethernet-1/2.0 admin-state enable
set / bfd subinterface ethernet-1/2.0 desired-minimum-transmit-interval 300000
set / bfd subinterface ethernet-1/2.0 required-minimum-receive 300000
set / bfd subinterface ethernet-1/2.0 detection-multiplier 3
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast enable-bfd true
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast include-bfd-tlv true
commit now
```

```on:r3
enter candidate
set / bfd subinterface ethernet-1/1.0 admin-state enable
set / bfd subinterface ethernet-1/1.0 desired-minimum-transmit-interval 300000
set / bfd subinterface ethernet-1/1.0 required-minimum-receive 300000
set / bfd subinterface ethernet-1/1.0 detection-multiplier 3
set / bfd subinterface ethernet-1/2.0 admin-state enable
set / bfd subinterface ethernet-1/2.0 desired-minimum-transmit-interval 300000
set / bfd subinterface ethernet-1/2.0 required-minimum-receive 300000
set / bfd subinterface ethernet-1/2.0 detection-multiplier 3
set / network-instance default protocols isis instance core interface ethernet-1/1.0 ipv4-unicast enable-bfd true
set / network-instance default protocols isis instance core interface ethernet-1/1.0 ipv4-unicast include-bfd-tlv true
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast enable-bfd true
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast include-bfd-tlv true
commit now
```

```on:r4
configure terminal
bfd
 profile isis-fast
  detect-multiplier 3
  transmit-interval 300
  receive-interval 300
 exit
exit
interface eth2
 isis bfd
 isis bfd profile isis-fast
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     bfd interval 300 min_rx 300 multiplier 3
     isis bfd
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/iri-cr-book/iri_i1.html
eos:
  cmd: |
    interface Ethernet2
     bfd interval 300 min-rx 300 multiplier 3
     isis bfd
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Verify both BFD sessions are `UP` on `r3` and `r4`:

```on:r3
info from state bfd
```

```on:r4
show bfd peers
```

On `r3`, `total-bfd-sessions 2` shows both `10.0.2.0` (`r1`) and `10.0.4.1` (`r4`) with `subscribed-protocols ISIS-0` and `session-state UP`. On `r4`, `show bfd peers` reports `10.0.4.0` on `eth2` in status `up`. Open **Capture** on `r3–r4` with the **BFD** preset for `BFD Control` frames (UDP `3784`) and the **IS-IS** preset for TLV 148.

### What happened

IS-IS registered both neighbors as BFD clients. Because SR Linux takes microseconds (`300000`) while FRR takes milliseconds (`300`), both sides negotiated `300 ms × 3 = 900 ms` detection — shrinking silent-failure detection by 30× without overloading the IS-IS daemon.

> **Think about it:** What race condition does RFC 6213's `include-bfd-tlv true` prevent when BFD is enabled on one end of a link while the remote end has BFD misconfigured?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-operations-convergence-bfd-for-isis
```

Then continue with **Next lab ▶**.

## Security lens

- Unauthenticated single-hop BFD runs over UDP port `3784`; an on-link attacker who spoofs a `BFD Control` packet with state `Down` (or `AdminDown`) can tear down the IS-IS adjacency in milliseconds.
- Control-plane policing that accidentally rate-limits UDP `3784` during a traffic burst will drop BFD packets and bounce healthy backbone links.
- Notice it: `show bfd peers` on FRR or `info from state bfd` on SR Linux shows rapid `session-state` flaps and rising diagnostic `Control Detection Time Expired` counters.
- Stop it: enforce Generalized Time to Live (TTL) Security Mechanism (`TTL = 255`, RFC 5881) on single-hop BFD, prioritize UDP `3784` in control-plane queues, and authenticate BFD/IS-IS where untrusted Layer 2 gear sits in the path.

## Further consideration

1. With `300 ms` BFD and `50 ms` SPF `initial-wait`, `r3` detects a cut on `r3–r4` faster than `r1` updates its Forwarding Information Base (FIB). Explain how transient forwarding micro-loops form during non-synchronized convergence, and how Topology-Independent Loop-Free Alternate (TI-LFA) mitigates them.
2. Why do operators leave IS-IS Hello timers at `3–9 s` even after enabling `300 ms` BFD instead of lowering IS-IS Hellos too?

## Reference

- [RFC 6213 §3](https://www.rfc-editor.org/rfc/rfc6213#section-3): IS-IS BFD-Enabled TLV 148 for coordinating BFD and IS-IS adjacencies
- [RFC 5881](https://www.rfc-editor.org/rfc/rfc5881): BFD for Internet Protocol version 4 (IPv4) and IPv6 single hops (TTL 255)
- [Nokia SR Linux 25.10 BFD & IS-IS Guides](https://documentation.nokia.com/srlinux/): `bfd subinterface` and `enable-bfd` / `include-bfd-tlv`
- [FRRouting 10.4 IS-IS & BFD Documentation](https://docs.frrouting.org/en/latest/isisd.html): `bfd profile` and `isis bfd`
