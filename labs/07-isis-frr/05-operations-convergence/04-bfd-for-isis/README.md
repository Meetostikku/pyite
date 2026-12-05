# Sub-second failure detection: BFD for IS-IS (RFC 6213)

## Scenario

All four routers now react to Link State Protocol Data Unit (LSP) changes in `50 ms` thanks to Request for Comments (RFC) 8405 Shortest Path First (SPF) backoff. However, if a silent Layer 2 failure drops frames on the active south path (`r1–r3–r4`) without dropping link carrier, Intermediate System to Intermediate System (IS-IS) still waits `27–30 seconds` for its Hello holdtime to expire. In this lab you bind Bidirectional Forwarding Detection (BFD) (`300 ms × 3 = 900 ms`) to IS-IS across `r1–r3` and `r3–r4`.

| Node | BFD-protected interfaces | BFD profile |
|------|--------------------------|-------------|
| `r1` | `eth2` → `r3` | `isis-fast`: `300 ms` × `3` |
| `r3` | `eth1` → `r1`, `eth2` → `r4` | `isis-fast`: `300 ms` × `3` |
| `r4` | `eth2` → `r3` | `isis-fast`: `300 ms` × `3` |
| `r2` | none (north path, idle) | — |

## Concepts for this lab

In the previous lab (`isis-operations-convergence-spf-backoff-throttling-frr`, and reading lesson `isis-reading-operations-security`), you cut Shortest Path First (SPF) reaction time to `50 ms`. Fast SPF only helps *after* a router realizes a link is dead — this lab adds **sub-second silent-failure detection** with Bidirectional Forwarding Detection (BFD).

**Why BFD beats fast IS-IS Hellos.** Imagine a Layer 2 transport switch or optical transponder between `r3` and `r4` starts silently dropping frames while keeping physical Ethernet carrier `up` on both routers. Because the ports stay `up`, IS-IS waits the full Hello holdtime (`30 s` with FRR's defaults) before declaring the neighbor dead and rerouting. Pushing IS-IS Hellos down to `100 ms` does not scale because the routing daemon processes Hellos in software alongside Link State Protocol Data Unit (LSP) flooding and SPF.

Instead, operators leave IS-IS Hellos conservative (`3–9 s`) and delegate sub-second detection to **BFD** (Request for Comments, RFC 5880 / RFC 5881, User Datagram Protocol, UDP port `3784`, single-hop `TTL = 255`). BFD runs lightweight, fixed-format probes in a dedicated daemon (`bfdd` in FRR) or in hardware, negotiating the transmit rate as `max(local_tx, remote_rx)` and declaring failure after `detect-multiplier` missed packets. With `300 ms` intervals and multiplier `3`, detection takes `300 ms × 3 = 900 ms` — **30× faster** than IS-IS holdtimes. FRR's BFD timers are in **milliseconds** (`transmit-interval 300`); some other vendors take microseconds, so read the units on any platform you configure.

**Coordinating BFD with IS-IS: RFC 6213 TLV 148.** Without coordination, enabling BFD on `r3` while `r4` does not have BFD ready causes an endless flap: IS-IS comes `Up`, `r3` spawns a BFD session that times out, `r3` tears IS-IS down, and the cycle repeats. **RFC 6213 §3** solves this by adding **Type-Length-Value (TLV) 148 (*BFD-Enabled*)** to IS-IS Hellos, listing each Multi-Topology ID (MT-ID) and Network Layer Protocol Identifier (NLPID) pair that requires BFD. Both peers explicitly advertise BFD protection in their Hellos and hold the adjacency out of forwarding until BFD reaches `Up`.

**Step-by-step bring-up and `show` output.** Once Task 1 is applied, IS-IS registers each active neighbor (`10.0.2.0` and `10.0.4.1` on `r3`) as a BFD client; BFD exchanges `Down → Init → Up` Control packets on UDP `3784` with `TTL = 255` and locks in `300 ms × 3 = 900 ms` detection. If three consecutive BFD probes are missed, BFD notifies IS-IS immediately, IS-IS tears down the adjacency and floods a new LSP, and SPF reroutes in `50 ms`. On `r3`, `show bfd peers brief` lists two sessions in status `up`; on `r4`, `show bfd peers` reports `10.0.4.0` on `eth2` with `Status: up` and `Peer Type: dynamic`.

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

- `isis-reading-operations-security`: BFD and RFC 6213.
- `isis-operations-convergence-spf-backoff-throttling-frr` and `routing-bfd`: SPF backoff timers and BFD Control sessions.

## Binding BFD to IS-IS (RFC 6213)

<details class="deeper"><summary>Going deeper: how FRR ties BFD to IS-IS</summary>

In FRRouting (FRR), BFD runs in its own daemon, `bfdd`. A `bfd` / `profile` block holds the timers, in **milliseconds**. `isis bfd` on an interface asks `bfdd` for a session to each IS-IS neighbor on that link, and `isis bfd profile` picks the timers. You never type a peer address: `bfdd` creates the peer when the adjacency comes `Up`, and `show bfd peers` (or `show bfd peers json`, JavaScript Object Notation, JSON) lists it. When BFD declares the session `down`, `isisd` drops the adjacency at once instead of waiting for the hold time.

</details>

```show
title: BFD Control frames (UDP 3784) protecting the active south path r3–r4
text: After Task 1, Live mode animates real BFD Control packets on r3–r4 (every 300 ms). Simulate shows BFD keeping both ends verified.
live: {link: "r3:eth2", filter: "udp port 3784", match: "Up", label: "BFD Up", color: "#2b8a3e"}
simulate:
  - {from: r3, to: r4, label: "BFD Control (Up, 300 ms)", at: 0, every: 1.2, count: 3, color: "#2b8a3e"}
  - {from: r4, to: r3, label: "BFD Control (Up, 300 ms)", at: 0.4, every: 1.2, count: 3, color: "#2b8a3e"}
```

**Predict.** Before enabling BFD, predict how long `r1` would keep forwarding into a silently broken `r1–r3` link today, how long it will take with `300 ms × 3`, and how many BFD peers `r3` will list.

**Task 1.** Enable BFD (`300 ms` tx/rx, multiplier `3`) and IS-IS BFD tracking on both links of the active south path, `r1–r3` and `r3–r4`:

```on:r1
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

```on:r3
configure terminal
bfd
 profile isis-fast
  detect-multiplier 3
  transmit-interval 300
  receive-interval 300
 exit
exit
interface eth1
 isis bfd
 isis bfd profile isis-fast
exit
interface eth2
 isis bfd
 isis bfd profile isis-fast
exit
end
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
show bfd peers brief
show isis neighbor detail
```

```on:r4
show bfd peers
```

Both south-path sessions are up, one per IS-IS neighbor, and `r4` shows the timers both ends agreed on:

```text
SessionId  LocalAddress                             PeerAddress                             Status
=========  ============                             ===========                             ======
1721126232 10.0.4.0                                 10.0.4.1                                up
2933731183 10.0.2.1                                 10.0.2.0                                up
```

```text
	peer 10.0.4.0 local-address 10.0.4.1 vrf default interface eth2
		Status: up
		Peer Type: dynamic
		Local timers:
			Detect-multiplier: 3
			Receive interval: 300ms
			Transmission interval: 300ms
```

`Peer Type: dynamic` means IS-IS asked for this session; nobody configured a BFD peer by hand.

### What happened

IS-IS registered each south-path neighbor as a BFD client, and `bfdd` built one session per neighbor with the `isis-fast` timers: `300 ms × 3 = 900 ms` detection. That shrinks silent-failure detection about 30 times compared with the `27–30 s` hold time, without making the IS-IS daemon send faster Hellos.

> **Think about it:** BFD is enabled on `r1–r3` and `r3–r4` but not on `r1–r2`. If `r2–r4` fails silently, how long does traffic that uses the north path keep disappearing, and what does that tell you about where BFD belongs?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-operations-convergence-bfd-for-isis-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Unauthenticated single-hop BFD runs over UDP port `3784`; an on-link attacker who spoofs a `BFD Control` packet with state `Down` (or `AdminDown`) can tear down the IS-IS adjacency in milliseconds.
- Control-plane policing that accidentally rate-limits UDP `3784` during a traffic burst will drop BFD packets and bounce healthy backbone links.
- Notice it: `show bfd peers` shows rapid status flaps and rising diagnostic `Control Detection Time Expired` counters.
- Stop it: enforce Generalized Time to Live (TTL) Security Mechanism (`TTL = 255`, RFC 5881) on single-hop BFD, prioritize UDP `3784` in control-plane queues, and authenticate BFD/IS-IS where untrusted Layer 2 gear sits in the path.

## Further consideration

1. With `300 ms` BFD and `50 ms` SPF `initial-wait`, `r3` detects a cut on `r3–r4` faster than `r1` updates its Forwarding Information Base (FIB). Explain how transient forwarding micro-loops form during non-synchronized convergence, and how Topology-Independent Loop-Free Alternate (TI-LFA) mitigates them.
2. Why do operators leave IS-IS Hello timers at `3–9 s` even after enabling `300 ms` BFD instead of lowering IS-IS Hellos too?

## Reference

- [RFC 6213 §3](https://www.rfc-editor.org/rfc/rfc6213#section-3): IS-IS BFD-Enabled TLV 148 for coordinating BFD and IS-IS adjacencies
- [RFC 5881](https://www.rfc-editor.org/rfc/rfc5881): BFD for Internet Protocol version 4 (IPv4) and IPv6 single hops (TTL 255)
- [FRRouting BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `bfd`, `profile`, `show bfd peers`
- [FRRouting 10.4 IS-IS & BFD Documentation](https://docs.frrouting.org/en/latest/isisd.html): `bfd profile` and `isis bfd`
