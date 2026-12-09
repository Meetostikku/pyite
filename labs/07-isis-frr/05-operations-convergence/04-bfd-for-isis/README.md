# Sub-second failure detection: BFD for IS-IS (RFC 6213)

## Scenario

All four routers now react to Link State Protocol Data Unit (LSP) changes in `50 ms` thanks to Request for Comments (RFC) 8405 Shortest Path First (SPF) backoff. However, if a silent Layer 2 failure drops frames on the south path (`r1–r3–r4`) without dropping link carrier, Intermediate System to Intermediate System (IS-IS) still waits `27–30 seconds` for its Hello holdtime to expire. The south path carries all `h1 ↔ h2` traffic right now only because `r2` is still in overload from the first lab of this series: by metric alone the north path (`10 + 10 + 10 = 30`) beats the south (`30 + 10 + 10 = 50`), so the north path is the primary one once `r2` leaves overload. In this lab you bind Bidirectional Forwarding Detection (BFD) (`300 ms × 3 = 900 ms`) to IS-IS across `r1–r3` and `r3–r4`.

| Node | BFD-protected interfaces | BFD profile |
|------|--------------------------|-------------|
| `r1` | `eth2` → `r3` | `isis-fast`: `300 ms` × `3` |
| `r3` | `eth1` → `r1`, `eth2` → `r4` | `isis-fast`: `300 ms` × `3` |
| `r4` | `eth2` → `r3` | `isis-fast`: `300 ms` × `3` |
| `r2` | none (north path, idle) | — |

## Concepts for this lab

In the previous lab (`isis-operations-convergence-spf-backoff-throttling-frr`, and reading lesson `isis-reading-operations-security`), you cut Shortest Path First (SPF) reaction time to `50 ms`. Fast SPF only helps *after* a router realizes a link is dead — this lab adds **sub-second silent-failure detection** with Bidirectional Forwarding Detection (BFD).

**Why BFD beats fast IS-IS Hellos.** Imagine a Layer 2 transport switch or optical transponder between `r3` and `r4` starts silently dropping frames while keeping physical Ethernet carrier `up` on both routers. Because the ports stay `up`, IS-IS waits the full Hello holdtime (`30 s` with FRR's defaults) before declaring the neighbor dead and rerouting. Pushing IS-IS Hellos down to `100 ms` does not scale because the routing daemon processes Hellos in software alongside Link State Protocol Data Unit (LSP) flooding and SPF.

Step through a silent failure on `r3–r4` with IS-IS Hellos alone:

```show
title: A silent failure, detected by Hellos only
text: A device between r3 and r4 starts dropping every frame, but both Ethernet ports stay up.
simplifies: Times squeezed into steps; only r3's side is followed.
start:
  ports:
    r3:eth2: {text: "carrier up", tone: ok}
    r4:eth2: {text: "carrier up", tone: ok}
tables:
  "r3's adjacency to r4":
    columns: [field, value]
    rows:
      - [state, Up]
      - [hold timer, "30 s"]
simulate:
  - caption: The transponder fails silently. r4's Hellos stop arriving, but carrier stays up, so nothing tells r3 the link is gone.
    send: [{from: r4, to: r3, label: IIH, color: "#c92a2a", drop: "lost in transit", pdu: {proto: IS-IS P2P IIH, Holding Time: 30 s}}]
  - caption: r3 keeps forwarding traffic for h2 into the dead link while the hold timer counts down.
    send: [{path: [h1, r1, r3], label: "dst 192.168.2.10", color: "#c92a2a", drop: "r3–r4 silently dead"}]
    tables: {"r3's adjacency to r4": {set: [[hold timer, "12 s left"]]}}
  - caption: Only when the 30 s hold time runs out does r3 declare r4 down, flood a new LSP and let SPF reroute. Everything sent in between was lost.
    ports: {r3:eth2: {text: "adj Down after 30 s", tone: bad}}
    tables: {"r3's adjacency to r4": {set: [[state, Down], [hold timer, expired]]}}
```

Instead, operators leave IS-IS Hellos conservative (`3–9 s`) and delegate sub-second detection to **BFD** (Request for Comments, RFC 5880 / RFC 5881, User Datagram Protocol, UDP port `3784`, single-hop `TTL = 255`). BFD runs lightweight, fixed-format probes in a dedicated daemon (`bfdd` in FRR) or in hardware, negotiating the transmit rate as `max(local_tx, remote_rx)` and declaring failure after `detect-multiplier` missed packets. With `300 ms` intervals and multiplier `3`, detection takes `300 ms × 3 = 900 ms` — **30× faster** than IS-IS holdtimes. FRR's BFD timers are in **milliseconds** (`transmit-interval 300`); some other vendors take microseconds, so read the units on any platform you configure.

Step through the same failure with BFD at `300 ms × 3`:

```show
title: BFD notices in 900 ms
text: bfdd on r3 and r4 exchange BFD Control packets every 300 ms on UDP port 3784.
simplifies: Three intervals squeezed into steps; real packets flow in both directions all the time.
tables:
  "r3's BFD session to r4":
    columns: [field, value]
    rows:
      - [state, Up]
      - [packets missed, "0 of 3"]
simulate:
  - caption: While the link works, each side sends a small fixed-format Control packet every 300 ms, with destination port 3784 and TTL 255.
    send:
      - {from: r3, to: r4, label: BFD Control, color: "#2b8a3e", pdu: {proto: BFD Control, State: Up, Detect Mult: "3", Min Tx: 300 ms, Min Rx: 300 ms, Dst port: UDP 3784, TTL: "255"}, tag: [State]}
      - {from: r4, to: r3, label: BFD Control, color: "#2b8a3e", at: 0.4, pdu: {proto: BFD Control, State: Up, Detect Mult: "3", Min Tx: 300 ms, Min Rx: 300 ms, Dst port: UDP 3784, TTL: "255"}, tag: [State]}
  - caption: The link fails silently. r4's packets stop arriving. After one, then two missed intervals the session is still Up.
    send: [{from: r4, to: r3, label: BFD Control, color: "#c92a2a", drop: "lost in transit", pdu: {proto: BFD Control, State: Up}}]
    tables: {"r3's BFD session to r4": {set: [[packets missed, "2 of 3"]]}}
  - caption: The third miss, 900 ms after the failure, takes the session Down. bfdd tells isisd at once, which drops the adjacency and floods a new LSP without waiting for the 30 s hold time.
    ports: {r3:eth2: {text: "BFD down, adj Down", tone: bad}}
    tables: {"r3's BFD session to r4": {set: [[state, Down], [packets missed, "3 of 3"]]}}
    send: [{from: r3, to: r1, label: "LSP r3 (no r4)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, IS Reach: r1 30}, new: [IS Reach]}]
```

**Coordinating BFD with IS-IS: RFC 6213 Type-Length-Value (TLV) 148.** Without coordination, each router has to guess whether its neighbor runs BFD. RFC 6213 §2 describes the costly wrong guess: IS-IS Hellos don't ride in IPv4, so they can keep flowing while IPv4 forwarding to the neighbor is broken. A restarting router whose BFD session can't come up can't tell "no BFD there" from "BFD can't get through", so it brings the adjacency up anyway and sends traffic into the broken path. Guessing the other way (a session that never comes up counts as a failure) flaps the adjacency. **RFC 6213 §3** solves this by adding **Type-Length-Value (TLV) 148 (*BFD-Enabled*)** to IS-IS Hellos, listing each Multi-Topology ID (MT-ID) and Network Layer Protocol Identifier (NLPID) pair that requires BFD. Both peers explicitly advertise BFD protection in their Hellos and hold the adjacency out of forwarding until BFD reaches `Up`.

Step through the flap TLV 148 prevents, in a what-if where only `r3` has BFD on `r3–r4`:

```show
title: BFD on one end only
text: A what-if, with isis bfd on r3 eth2 but not on r4 eth2.
simplifies: The cycle is drawn once; without coordination it repeats for as long as the mismatch lasts.
simulate:
  - caption: Without coordination, r3's adjacency comes Up on Hellos alone, and r3 asks bfdd for a session to r4.
    ports: {r3:eth2: {text: "adj Up", tone: ok}}
    send: [{from: r3, to: r4, label: "BFD Control (Down)", color: "#1c7ed6", pdu: {proto: BFD Control, State: Down}, tag: [State]}]
  - caption: r4 runs no BFD and never answers, so r3's session never reaches Up. An implementation that treats that as a failure drops IS-IS, the Hellos bring it back, and the cycle starts again; one that ignores it leaves the link silently unprotected.
    ports: {r3:eth2: {text: "adj flapping", tone: bad}}
  - caption: With RFC 6213, each Hello carries TLV 148 saying "I want BFD for IPv4 in MT-ID 0". r3 can see r4 doesn't offer it, so the two ends agree on what to expect instead of flapping. On FRR, that is why you enable isis bfd on both ends, as Task 1 does.
    send:
      - {from: r3, to: r4, label: "IIH + TLV 148", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, BFD-Enabled: "MT 0, NLPID 0xcc"}, tag: [BFD-Enabled]}
      - {from: r4, to: r3, label: "IIH, no TLV 148", color: "#1c7ed6", at: 0.4, pdu: {proto: IS-IS P2P IIH, BFD-Enabled: none}, tag: [BFD-Enabled]}
```

**Step-by-step bring-up and `show` output.** Once Task 1 is applied, IS-IS registers each active neighbor (`10.0.2.0` and `10.0.4.1` on `r3`) as a BFD client; BFD exchanges `Down → Init → Up` Control packets on UDP `3784` with `TTL = 255` and locks in `300 ms × 3 = 900 ms` detection. If three consecutive BFD probes are missed, BFD notifies IS-IS immediately, IS-IS tears down the adjacency and floods a new LSP, and SPF reroutes in `50 ms`. On `r3`, `show bfd peers brief` lists two sessions in status `up`; on `r4`, `show bfd peers` reports `10.0.4.0` on `eth2` with `Status: up` and `Peer Type: dynamic`.

Step through the session coming Up on `r3–r4` after Task 1:

```show
title: Down, Init, Up
text: IS-IS on r3 and r4 asks bfdd for a session as soon as the adjacency is Up.
simplifies: One packet per state change; real packets keep flowing every 300 ms.
tables:
  "BFD session r3–r4":
    columns: [router, state]
    rows:
      - [r3, Down]
      - [r4, Down]
simulate:
  - caption: r3 starts sending Control packets with State Down. It has heard nothing from r4 yet.
    send: [{from: r3, to: r4, label: "BFD Down", color: "#1c7ed6", pdu: {proto: BFD Control, State: Down, My Discr: r3 id, Your Discr: "0"}, tag: [State]}]
  - caption: r4 hears r3, moves to Init, and replies with r3's discriminator echoed back.
    send: [{from: r4, to: r3, label: "BFD Init", color: "#1c7ed6", pdu: {proto: BFD Control, State: Init, My Discr: r4 id, Your Discr: r3 id}, new: [State, Your Discr], tag: [State]}]
    tables: {"BFD session r3–r4": {set: [[r4, Init]]}}
  - caption: r3 sees r4 heard it and goes Up; its next packet says Up, and r4 follows. Detection is now 300 ms × 3 = 900 ms in each direction.
    send:
      - {from: r3, to: r4, label: "BFD Up", color: "#2b8a3e", pdu: {proto: BFD Control, State: Up, My Discr: r3 id, Your Discr: r4 id}, new: [State], tag: [State]}
      - {from: r4, to: r3, label: "BFD Up", color: "#2b8a3e", at: 0.5, pdu: {proto: BFD Control, State: Up, My Discr: r4 id, Your Discr: r3 id}, new: [State], tag: [State]}
    tables: {"BFD session r3–r4": {set: [[r3, Up], [r4, Up]]}}
    ports: {r3:eth2: {text: "BFD up", tone: ok}, r4:eth2: {text: "BFD up", tone: ok}}
```

```figure
type: header
title: "TLV 148 BFD-Enabled"
note: "Layout from RFC 6213 §2."
fields:
  - {name: "Type", bits: 8, value: "148"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow: 3 for every topology and protocol pair"}
  - {name: "Reserved", bits: 4, value: 0, about: "Unused, sent as zero"}
  - {name: "MT ID", short: "MT-ID", bits: 12, about: "Multi-Topology ID that BFD protects; 0 is the default topology"}
  - {name: "NLPID", bits: 8, highlight: true, about: "Network Layer Protocol Identifier of the protected protocol: 0xcc IPv4, 0x8e IPv6"}
```

<details class="deeper"><summary>Going deeper: what a BFD session is, packet by packet, and how TLV 148 gates IS-IS</summary>

A BFD session is two routers sending each other small control packets at an agreed rate, over UDP
port 3784 for single-hop sessions (RFC 5881). Each packet is 24 bytes and carries, among others:

| Field | Size | What it does |
|---|---|---|
| State | 2 bits | AdminDown, Down, Init or Up |
| Detect Mult | 1 byte | how many packets may be missed (3 here) |
| My Discriminator | 4 bytes | the sender's session number |
| Your Discriminator | 4 bytes | the neighbor's number, echoed (0 until known) |
| Desired Min TX Interval | 4 bytes (µs) | how fast the sender wants to send |
| Required Min RX Interval | 4 bytes (µs) | how fast it can receive |

The session comes up with its own three-way handshake (RFC 5880 §6.2): Down → Init when a packet
saying Down arrives, Init → Up when one saying Init or Up arrives. The rate each side uses is the
slower of its own transmit wish and the neighbor's receive limit, so a slow line card slows the
whole session safely. Detection time is that rate times the *neighbor's* Detect Mult.

The **Time to Live (TTL) 255** rule (RFC 5881 §5) is a cheap anti-spoofing check: a single-hop BFD packet must arrive with TTL 255 when BFD authentication is off, which only a sender on the same link can produce, because every router hop
lowers it.

BFD only *reports*. When the session goes Down, IS-IS drops the adjacency at once instead of
waiting for its Holding Time; everything after that (new LSP, SPF) is ordinary IS-IS. A link that
flaps BFD repeatedly therefore causes repeated SPF runs, which is why SPF backoff and BFD are tuned
together.

**How TLV 148 gates the adjacency** (RFC 6213 §3). BFD is *required* for a topology and protocol
pair only when both ends list it in TLV 148. When it is required, the adjacency may not move from
Initializing to Up until the BFD session is Up, and goes Down whenever the session does. While the
neighbor isn't usable, a point-to-point router keeps advertising three-way state Down in its Hellos
(RFC 5303), and a router on a shared Local Area Network (LAN) leaves the neighbor's Media Access Control (MAC) address out of its TLV 6, so the neighbor
sees the hold as well. Turning BFD on for a running adjacency doesn't tear it down at once: RFC 6213 §4 suggests the router stop refreshing the Holding Time until BFD comes up, so the adjacency survives if BFD is Up before the Holding Time runs out.

</details>

## Before you start

- `isis-reading-operations-security`: BFD and RFC 6213.
- `isis-operations-convergence-spf-backoff-throttling-frr` and `routing-bfd`: SPF backoff timers and BFD Control sessions.

## Binding BFD to IS-IS (RFC 6213)

<details class="deeper"><summary>Going deeper: how FRR ties BFD to IS-IS</summary>

In FRRouting (FRR), BFD runs in its own daemon, `bfdd`. A `bfd` / `profile` block holds the timers, in **milliseconds**. `isis bfd` on an interface asks `bfdd` for a session to each IS-IS neighbor on that link, and `isis bfd profile` picks the timers. You never type a peer address: `bfdd` creates the peer when the adjacency comes `Up`, and `show bfd peers` (or `show bfd peers json`, JavaScript Object Notation, JSON) lists it. When BFD declares the session `down`, `isisd` drops the adjacency at once instead of waiting for the hold time.

</details>

Here is the steady state Task 1 builds on `r3–r4`, once both ends run BFD:

```show
title: BFD Control frames (UDP 3784) protecting r3–r4, the path in use while r2 is in overload
text: After Task 1, Live mode animates real BFD Control packets on r3–r4 (every 300 ms). Simulate shows BFD keeping both ends verified.
live: {link: "r3:eth2", filter: "udp port 3784", match: "Up", label: "BFD Up", color: "#2b8a3e"}
start:
  ports:
    r3:eth2: {text: BFD Up, tone: ok}
    r4:eth2: {text: BFD Up, tone: ok}
simulate:
  - caption: r3 sends a BFD Control packet out eth2 with destination address 10.0.4.1 and destination port 3784. It says State Up and asks for one packet every 300 ms, with a multiplier of 3.
    send:
      - {from: r3, to: r4, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", pdu: {proto: BFD Control, Source IP: 10.0.4.0, Destination IP: 10.0.4.1, Dst port: "3784", State: Up, Min TX/RX: 300/300 ms, Detect mult: "3"}, tag: [State, Min TX/RX]}
  - caption: r4 does the same in the other direction, with destination address 10.0.4.0. Each side now knows the other is alive and forwarding, which a Hello every 3 s can't prove as quickly.
    send:
      - {from: r4, to: r3, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", pdu: {proto: BFD Control, Source IP: 10.0.4.1, Destination IP: 10.0.4.0, Dst port: "3784", State: Up, Min TX/RX: 300/300 ms, Detect mult: "3"}, tag: [State, Min TX/RX]}
  - caption: This repeats every 300 ms in both directions. If three in a row go missing, 900 ms, bfdd declares the session down and isisd drops the adjacency at once instead of waiting out the 30 s hold time.
    send:
      - {from: r3, to: r4, label: "BFD Control (Up)", color: "#2b8a3e"}
      - {from: r4, to: r3, label: "BFD Control (Up)", color: "#2b8a3e", at: 0.3}
      - {from: r3, to: r4, label: "BFD Control (Up)", color: "#2b8a3e", at: 0.6}
      - {from: r4, to: r3, label: "BFD Control (Up)", color: "#2b8a3e", at: 0.9}
```

**Predict.** Before enabling BFD, predict how long `r1` would keep forwarding into a silently broken `r1–r3` link today, how long it will take with `300 ms × 3`, and how many BFD peers `r3` will list.

**Task 1.** Enable BFD (`300 ms` tx/rx, multiplier `3`) and IS-IS BFD tracking on both links of the south path, which carries the traffic while `r2` is in overload, `r1–r3` and `r3–r4`:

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

On `r3`, both south-path sessions are up, one per IS-IS neighbor, and `show isis neighbor detail` ends each neighbor with `BFD is active, status Up`:

```text
SessionId  LocalAddress                             PeerAddress                             Status
=========  ============                             ===========                             ======
3549711386 10.0.2.1                                 10.0.2.0                                up
890509431  10.0.4.0                                 10.0.4.1                                up
```

```on:r4
show bfd peers
```

`r4` shows the timers both ends agreed on:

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

Here is that north-path failure, step by step:

```show
title: The link BFD doesn't watch
text: A what-if after Task 1, with r2 out of overload again, so traffic uses the north path, the primary one by metric, when r2–r4 fails silently.
simplifies: Times squeezed into steps; r2's view only.
start:
  ports:
    r3:eth1: {text: "BFD up", tone: ok}
    r3:eth2: {text: "BFD up", tone: ok}
simulate:
  - caption: r2–r4 fails silently. r2 has no BFD session to r4, so only the IS-IS hold timer can notice.
    ports: {r2:eth2: {text: "no BFD", tone: warn}}
    send: [{path: [h1, r1, r2], label: "dst 192.168.2.10", color: "#c92a2a", drop: "r2–r4 silently dead"}]
  - caption: Traffic on the north path is lost for up to the 30 s hold time, however fast the south path's BFD is.
    ports: {r2:eth2: {text: "lost up to 30 s", tone: bad}}
  - caption: BFD protects only the links it runs on. It belongs on every link that carries traffic, primary paths first.
```

```quiz
question: "A transponder between r3 and r4 starts dropping frames silently, with carrier still up. Before Task 1, how long until r3 reroutes?"
choices:
  - text: "Up to the IS-IS hold time, about 30 s with FRR's defaults"
    correct: true
    why: "Nothing at the physical layer changes, so only missing Hellos reveal the failure, and r3 waits for the whole hold time."
  - text: "At once, because the interface goes down"
    why: "Carrier stays up in a silent failure; the interface never goes down. That is exactly the case BFD is for."
  - text: "50 ms, thanks to the SPF backoff from the previous lab"
    why: "SPF backoff only starts once something triggers it. Here nothing does until the hold time expires."
```

```quiz
question: "Why not just send IS-IS Hellos every 100 ms instead of running BFD?"
choices:
  - text: "isisd handles Hellos in software alongside flooding and SPF, so very fast Hellos don't scale; BFD is light and can run in its own daemon or hardware"
    correct: true
    why: "BFD packets are small and fixed-format, and bfdd does nothing else, so it can keep a 300 ms rhythm even while isisd is busy."
  - text: "IS-IS Hellos can't be sent faster than 1 s"
    why: "Some platforms allow sub-second Hellos; the problem is the load and the risk of false failures, not a hard limit."
  - text: "Fast Hellos can't detect a silent failure"
    why: "They would detect it, just at a high cost in processing on every router."
```

```quiz
question: "What does TLV 148 in an IS-IS Hello say?"
choices:
  - text: "Which topology and protocol pairs the sender wants BFD to protect, such as MT-ID 0 with NLPID 0xcc"
    correct: true
    why: "Both ends can see whether the other expects BFD, so neither has to guess: BFD gates the adjacency only when both ends ask for it (RFC 6213 §3.1)."
  - text: "The BFD timers the sender wants to use"
    why: "Timers are negotiated by BFD itself in its Control packets, not carried in IS-IS."
  - text: "The UDP port of the BFD session"
    why: "Single-hop BFD always uses UDP 3784; TLV 148 carries only topology and protocol."
```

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
- [RFC 6213 §2–§4](https://www.rfc-editor.org/rfc/rfc6213#section-2): the problem TLV 148 solves and how it gates the adjacency
- [RFC 5880 §4.1, §6.2, §6.8.2, §6.8.4](https://www.rfc-editor.org/rfc/rfc5880#section-4.1): BFD Control packet format, session state machine, timer negotiation and detection time
- [RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881#section-5): TTL 255 when BFD authentication is off
