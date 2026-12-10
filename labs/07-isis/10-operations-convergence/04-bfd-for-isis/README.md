# Sub-second failure detection: BFD for IS-IS (RFC 6213)

## Scenario

All four routers now react to Link State Protocol Data Unit (LSP) changes in `50 ms` thanks to Request for Comments (RFC) 8405 Shortest Path First (SPF) backoff. However, if a silent Layer 2 failure drops frames on the active south path (`r1–r3–r4`) without dropping link carrier, Intermediate System to Intermediate System (IS-IS) still waits `27–30 seconds` for its Hello holdtime to expire. In this lab you bind Bidirectional Forwarding Detection (BFD) to IS-IS across `r1–r3` and `r3–r4`, asking for `300 ms × 3 = 900 ms`.

The SR Linux routers here run BFD no faster than once a second, so detection in this lab is up to `3 s` (you'll see why under Task 1). Faster detection only helps if there is another path to move to: with `r2` still drained by Lab 1's overload bit, a south-path failure leaves `h1` and `h2` with no path at all, and the Explore part shows that run next to the ones where the north path is back in service.

| Node | Platform | BFD-protected interfaces | BFD timer units |
|------|----------|--------------------------|-----------------|
| `r1` | Nokia Service Router Linux (SR Linux) | `ethernet-1/2.0` → `r3` | Microseconds (`300000` µs) |
| `r3` | SR Linux | `ethernet-1/1.0` → `r1`, `ethernet-1/2.0` → `r4` | Microseconds (`300000` µs) |
| `r4` | FRRouting (FRR) | `eth2` → `r3` | Milliseconds (`300` ms) |

## Concepts for this lab

In the previous lab (`isis-operations-convergence-spf-backoff-throttling`, and reading lesson `isis-reading-operations-security`), you cut SPF reaction time to `50 ms`. Fast SPF only helps *after* a router realizes a link is dead — this lab adds **sub-second silent-failure detection** with BFD.

**Why BFD beats fast IS-IS Hellos.** Imagine a Layer 2 transport switch or optical transponder between `r3` and `r4` starts silently dropping frames while keeping physical Ethernet carrier `up` on both routers. Because the ports stay `up`, IS-IS waits the full Hello holdtime (`27–30 s`) before declaring the neighbor dead and rerouting. Pushing IS-IS Hellos down to `100 ms` does not scale because the routing daemon processes Hellos in software alongside LSP flooding and SPF.

Step through a silent failure on `r3–r4` with IS-IS Hellos alone:

```show
title: A silent failure, detected by Hellos only
text: A device between r3 and r4 starts dropping every frame, but both Ethernet ports stay up.
simplifies: Times squeezed into steps; only r3's side is followed.
start:
  ports:
    r3:e1-2: {text: "carrier up", tone: ok}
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
    ports: {r3:e1-2: {text: "adj Down after 30 s", tone: bad}}
    tables: {"r3's adjacency to r4": {set: [[state, Down], [hold timer, expired]]}}
```

Instead, operators leave IS-IS Hellos conservative (`3–9 s`) and delegate sub-second detection to **BFD** (RFC 5880 / RFC 5881, User Datagram Protocol, UDP port `3784`, single-hop `TTL = 255`). BFD runs lightweight, fixed-format probes in a dedicated daemon (or hardware Application-Specific Integrated Circuit, ASIC), negotiating the transmit rate as `max(local_tx, remote_rx)` and declaring failure after `detection-multiplier` missed packets. With `300 ms` intervals and multiplier `3`, detection takes `300 ms × 3 = 900 ms` — **30× faster** than IS-IS holdtimes. Watch the unit difference between vendors: SR Linux takes **microseconds** (`300000`), whereas FRR takes **milliseconds** (`300`).

Step through the same failure with BFD at `300 ms × 3`:

```show
title: BFD notices in 900 ms
text: r3 (SR Linux, 300000 microseconds) and r4 (FRR, 300 ms) exchange BFD Control packets on UDP port 3784.
simplifies: Three intervals squeezed into steps, at Task 1's 300 ms; the Explore runs below show SR Linux in this lab sending only once a second, so real detection there takes up to 3 s.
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
  - caption: The third miss, 900 ms after the failure, takes the session Down. BFD tells IS-IS at once, which drops the adjacency and floods a new LSP without waiting for the 30 s hold time.
    ports: {r3:e1-2: {text: "BFD down, adj Down", tone: bad}}
    tables: {"r3's BFD session to r4": {set: [[state, Down], [packets missed, "3 of 3"]]}}
    send: [{from: r3, to: r1, label: "LSP r3 (no r4)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, IS Reach: r1 30}, new: [IS Reach]}]
```

**Coordinating BFD with IS-IS: RFC 6213 Type-Length-Value (TLV) 148.** Without coordination, each router has to guess whether its neighbor runs BFD. RFC 6213 §2 describes the costly wrong guess: IS-IS Hellos don't ride in IPv4, so they can keep flowing while IPv4 forwarding to the neighbor is broken. A restarting router whose BFD session can't come up can't tell "no BFD there" from "BFD can't get through", so it brings the adjacency up anyway and sends traffic into the broken path. Guessing the other way (a session that never comes up counts as a failure) flaps the adjacency. **RFC 6213 §3** solves this by adding **Type-Length-Value (TLV) 148 (*BFD-Enabled*)** to IS-IS Hellos, listing each Multi-Topology ID (MT-ID) and Network Layer Protocol Identifier (NLPID) pair that requires BFD. Both peers explicitly advertise BFD protection in their Hellos and hold the adjacency out of forwarding until BFD reaches `UP`.

Step through the flap TLV 148 prevents, in a what-if where only `r3` has BFD on `r3–r4`:

```show
title: BFD on one end only
text: A what-if, with BFD for IS-IS on r3 e1-2 but not on r4 eth2.
simplifies: The cycle is drawn once; without coordination it repeats for as long as the mismatch lasts.
simulate:
  - caption: Without coordination, r3's adjacency comes Up on Hellos alone, and r3 asks its BFD process for a session to r4.
    ports: {r3:e1-2: {text: "adj Up", tone: ok}}
    send: [{from: r3, to: r4, label: "BFD Control (Down)", color: "#1c7ed6", pdu: {proto: BFD Control, State: Down}, tag: [State]}]
  - caption: r4 runs no BFD and never answers, so r3's session never reaches Up. An implementation that treats that as a failure drops IS-IS, the Hellos bring it back, and the cycle starts again; one that ignores it leaves the link silently unprotected.
    ports: {r3:e1-2: {text: "adj flapping", tone: bad}}
  - caption: With RFC 6213, each Hello carries TLV 148 saying "I want BFD for IPv4 in MT-ID 0". r3 can see r4 doesn't offer it, so the two ends agree on what to expect instead of flapping. That is why Task 1 sets include-bfd-tlv true on the SR Linux ends and isis bfd on FRR, on both ends of each link.
    send:
      - {from: r3, to: r4, label: "IIH + TLV 148", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, BFD-Enabled: "MT 0, NLPID 0xcc"}, tag: [BFD-Enabled]}
      - {from: r4, to: r3, label: "IIH, no TLV 148", color: "#1c7ed6", at: 0.4, pdu: {proto: IS-IS P2P IIH, BFD-Enabled: none}, tag: [BFD-Enabled]}
```

**Step-by-step bring-up and `show` output.** Once Task 1 commits, IS-IS registers each active neighbor (`10.0.2.0` and `10.0.4.1` on `r3`) as a BFD client; BFD exchanges `Down → Init → Up` Control packets on UDP `3784` with `TTL = 255`. Configured at `300 ms × 3`, detection would be `900 ms`; in this lab SR Linux runs its sessions at `1000 ms` (`active-transmit-interval 1000000`), so it is `3 s`. If three consecutive BFD probes are missed, BFD notifies IS-IS immediately, IS-IS tears down the adjacency and floods a new LSP within `10 ms`, and SPF reroutes in `50 ms`. On `r3`, `info from state bfd` displays `total-bfd-sessions 2`, `subscribed-protocols ISIS-0`, and `session-state UP`; on `r4`, `show bfd peers` reports `10.0.4.0` on `eth2` in status `up`.

Step through the session coming Up on `r3–r4` after Task 1:

```show
title: Down, Init, Up
text: IS-IS on r3 and r4 asks BFD for a session as soon as the adjacency is Up.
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
  - caption: r3 sees r4 heard it and goes Up; its next packet says Up, and r4 follows. Detection is now three times the agreed interval in each direction, 900 ms at 300 ms, or 3 s in this lab, where SR Linux sends once a second.
    send:
      - {from: r3, to: r4, label: "BFD Up", color: "#2b8a3e", pdu: {proto: BFD Control, State: Up, My Discr: r3 id, Your Discr: r4 id}, new: [State], tag: [State]}
      - {from: r4, to: r3, label: "BFD Up", color: "#2b8a3e", at: 0.5, pdu: {proto: BFD Control, State: Up, My Discr: r4 id, Your Discr: r3 id}, new: [State], tag: [State]}
    tables: {"BFD session r3–r4": {set: [[r3, Up], [r4, Up]]}}
    ports: {r3:e1-2: {text: "BFD up", tone: ok}, r4:eth2: {text: "BFD up", tone: ok}}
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

- `isis-reading-operations-security`: BFD timers, UDP 3784, and RFC 6213 TLV 148.
- `isis-operations-convergence-spf-backoff-throttling` and `routing-bfd`: SPF backoff timers and BFD Control sessions.

## Binding BFD to IS-IS (RFC 6213)

<details class="deeper"><summary>Going deeper: SR Linux vs FRR BFD units and JSON paths</summary>

SR Linux configures BFD timers in **microseconds** (`300000` = `300 ms`) and exposes sessions under `info from state bfd | as json` (`"session-state": "UP"`). FRR configures BFD profiles in **milliseconds** (`300`), spawns the BFD peer dynamically once IS-IS comes `Up`, and reports state via `show bfd peers` (or `show bfd peers json`, JavaScript Object Notation, JSON).

</details>

Once Task 1 is in, BFD runs beside IS-IS on the south path. Step through what it keeps doing on `r3`–`r4` while nothing is wrong:

```show
title: BFD Control frames (UDP 3784) protecting the active south path r3–r4
text: After Task 1, Live mode animates real BFD Control packets on r3–r4. Simulate steps through the steady keepalive and what a run of missed packets would mean.
live: {link: "r3:e1-2", filter: "udp port 3784", match: "Up", label: "BFD Up", color: "#2b8a3e"}
simulate:
  - caption: "r3 and r4 each send BFD Control packets with State Up, UDP destination port 3784 and TTL 255, asking for a 300 ms interval. (SR Linux in this lab won't go faster than once a second, as the runs below show.)"
    send:
      - {from: r3, to: r4, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", pdu: {proto: "BFD Control", State: "Up", "Min Tx": "300 ms", "Detect Mult": "3"}, tag: [State, "Min Tx"]}
      - {from: r4, to: r3, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", at: 0.4, pdu: {proto: "BFD Control", State: "Up", "Min Tx": "300 ms", "Detect Mult": "3"}, tag: [State, "Min Tx"]}
  - caption: "Every packet that arrives restarts the receiver's detection timer. IS-IS Hellos still run every few seconds, but it's these small packets that prove, many times between Hellos, that r3–r4 is passing traffic both ways."
    send:
      - {from: r3, to: r4, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", pdu: {proto: "BFD Control", State: "Up", "Min Tx": "300 ms"}, tag: [State]}
      - {from: r4, to: r3, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", at: 0.4, pdu: {proto: "BFD Control", State: "Up", "Min Tx": "300 ms"}, tag: [State]}
  - caption: "If three in a row stop arriving, BFD declares the session Down and tells IS-IS at once. IS-IS drops the r3–r4 adjacency and floods new LSPs, without waiting for its own holding time to run out."
    send:
      - {from: r4, to: r3, label: "BFD Control (lost)", color: "#c92a2a", drop: "3 missed: Down"}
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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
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

IS-IS registered both neighbors as BFD clients. SR Linux takes microseconds (`300000`) while FRR takes milliseconds (`300`), so both ends asked for `300 ms`. In `info from state bfd` on `r3`, though, both sessions show `active-transmit-interval 1000000` and `active-receive-interval 1000000`, and `r4`'s `show bfd peers` lists `r3`'s remote timers as `1000ms`: SR Linux in this lab runs BFD once a second. Detection is therefore `1 s × 3 = 3 s` rather than `900 ms`, still about 10× faster than the 27–30 s hold time, without overloading the IS-IS daemon.

> **Think about it:** What race condition does RFC 6213's `include-bfd-tlv true` prevent when BFD is enabled on one end of a link while the remote end has BFD misconfigured?

```quiz
question: "A transponder between r3 and r4 starts dropping frames silently, with carrier still up. Before Task 1, how long until r3 reroutes?"
choices:
  - text: "Up to the IS-IS hold time, 27 to 30 s here"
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
  - text: "the IS-IS daemon handles Hellos in software alongside flooding and SPF, so very fast Hellos don't scale; BFD is light and can run in its own daemon or hardware"
    correct: true
    why: "BFD packets are small and fixed-format, and the BFD process (or hardware) does nothing else, so it keeps its rhythm even while IS-IS is busy."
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

## Explore: break r3–r4 and measure it

### Change one thing, run, compare

You bound BFD to IS-IS by hand. Now measure what it buys. Open the **Viewer** and its **Experiments** tab. Along
the top is a strip of levers for this lab:

| Lever | What it sets | The commands it types |
|---|---|---|
| **Failure** | What breaks a second into the run: `r3–r4` *goes silent* (every frame dropped, both interfaces stay up, as when a switch or optical box in the middle fails), or the cable is pulled (both interfaces go down) | nothing: the run puts it in and repairs it |
| **BFD on r1–r3–r4** | Task 1's BFD for IS-IS, on or off | `r1`, `r3`: `... ipv4-unicast enable-bfd true` (and `include-bfd-tlv`); `r4`: `isis bfd`, `isis bfd profile isis-fast` (or the `no` forms) |
| **North path r1–r2–r4** | What the north path is while the south one carries the traffic. *Drained*: Lab 1's overload bit on `r2`. *Backup*: the bit cleared and the north metric raised to 50, so the south path (cost 40) stays in use and the north one (cost 60) waits behind it. *Primary*: the bit cleared, metric 10, so the north path (cost 20) carries the traffic | `r2`: `set-overload-bit` (or `no set-overload-bit`); `r1`: `... interface ethernet-1/1.0 level 2 metric 50`; `r4`: `interface eth1`, `isis metric 50` |

**▶ Run** sets the levers, waits until the `r3–r4` adjacency and its BFD session are up again, then
starts a probe: `h1` pings `h2` about 100 times a second. A second later the failure goes in, and the
run follows IS-IS until traffic is back, then repairs the link. **Commands run** shows every line it
typed. **Reset** puts back the series' design: BFD on, `r2` drained.

A run gives four tiles: **Downtime** (from the last answer before the gap to the first one after it),
**Detected in** (from the failure to the first router declaring its neighbour down), **Flooded to all**
(from the first copy of the new LSP on any link to the last router receiving it, matched by its LSP ID
and sequence number) and **Probes lost**. Under them is a verdict in plain words (open **Why**).

Then comes the **event strip**: one lane for the probe and one per router, on a time axis that grows by tens.
■ is an adjacency going down, ▲ a new LSP sent, ● a router receiving it, ➜ a route changing, ✔
traffic back. The list under the strip says where each event was measured: `r4`'s FRR log and routes,
and the recorder's captures on every link. `r1` and `r3` run SR Linux, which keeps its logs and routes
out of reach; the strip shows when they noticed by the first new LSP they sent. **Pin this run** keeps a
run: the next one is drawn grey under it, and every tile says "pinned: …".

```show
title: BFD against the hold time, on a silent failure
text: "Simulated, with the numbers of runs 1 and 2 below: the north path is the backup, and r3–r4 stops carrying frames while both interfaces stay up."
start:
  ports:
    r3:e1-2: {text: "BFD up", tone: ok}
    r4:eth2: {text: "BFD up", tone: ok}
tables:
  "Runs":
    columns: [run, detected in, downtime, probes lost]
    rows:
      - [BFD on, "–", "–", "–"]
      - [BFD off, "–", "–", "–"]
simulate:
  - caption: h1's probe crosses the south path, r1–r3–r4 (cost 40); the north path, with its metric raised to 50 per link, waits behind it (cost 60). BFD packets cross r3–r4 once a second in each direction, and IS-IS Hellos every few seconds.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "probe", color: "#e8590c"}
      - {from: r3, to: r4, label: "BFD Up", color: "#1c7ed6", at: 0.3, pdu: {proto: "BFD Control", State: "Up"}}
      - {from: r4, to: r3, label: "BFD Up", color: "#1c7ed6", at: 0.6, pdu: {proto: "BFD Control", State: "Up"}}
  - caption: Something between r3 and r4 starts dropping every frame. Both interfaces stay up, so neither router is told; the probe's packets are lost.
    links: {r3:e1-2: blocked}
    send:
      - {path: [h1, r1, r3, r4], label: "probe", color: "#e8590c", drop: "silent link"}
      - {from: r4, to: r3, label: "BFD Up", color: "#1c7ed6", at: 0.4, drop: "silent link", pdu: {proto: "BFD Control", State: "Up"}}
  - caption: Three BFD packets in a row never arrive. BFD declares the session down and tells IS-IS at once. In run 1, r3 sent its new LSP 2.73 s after the failure; r4 logged the neighbour down at 2.90 s.
    ports: {r3:e1-2: {text: "BFD down", tone: bad}, r4:eth2: {text: "BFD down", tone: bad}}
    tables: {"Runs": {set: [[BFD on, "2.73 s", "…", "…"]]}}
  - caption: r3 and r4 each flood a new LSP without the r3–r4 adjacency. It reaches every router in about 2.5 ms.
    send:
      - {from: r3, to: r1, label: "LSP r3", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00"}}
      - {from: r1, to: r2, label: "LSP r3", color: "#1c7ed6", at: 0.4, pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00"}}
      - {from: r2, to: r4, label: "LSP r3", color: "#1c7ed6", at: 0.8, pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00"}}
  - caption: The routers run SPF and move to the north path. r4's route back toward h1 now points at r2; traffic is back 3.13 s after the failure.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "probe", color: "#2b8a3e"}
    tables: {"Runs": {set: [[BFD on, "2.73 s", "3.13 s", "277"]]}}
  - caption: Run 2, BFD off. Now only the Hellos can tell. r4 waits out the hold time from the last Hello it heard, 25.2 s after the failure, and only then floods and reroutes.
    ports: {r3:e1-2: {text: "hold time", tone: warn}, r4:eth2: {text: "hold time", tone: warn}}
    tables: {"Runs": {set: [[BFD off, "25.2 s", "25.4 s", "2,252"]]}}
```

**Predict:** with the north path drained, as Lab 1 left it, where can the traffic go when `r3–r4`
fails? And with BFD off, how long will a silent failure last?

1. **Reset**, set **North path** to Backup, then **▶ Run**. **Pin this run**.
2. **BFD on r1–r3–r4** Off, **▶ Run**. (It takes about half a minute.)
3. **BFD** On, **Failure** Pull the r3–r4 cable, **▶ Run**.
4. **Failure** silent again, **North path** Drained, **▶ Run**. (It runs its full 45 seconds.)
5. **North path** Primary, **▶ Run**.

Pick any earlier run from the list to read it again, and pin a different one to compare against.
**Reset** when you're done, so the checks see the finished design.

### What happened

| Run | Levers | Detected in | Flooded to all | Downtime | Probes lost |
|---|---|---|---|---|---|
| 1 | Silent, BFD on, north backup | 2.73 s (BFD; `r3`'s new LSP shows it) | 2.6 ms | 3.13 s | 277 |
| 2 | Silent, BFD off, north backup | 25.2 s (hold time, `r4`) | 2.4 ms | 25.4 s | 2,252 |
| 3 | Cable pulled, BFD on, north backup | 4.5 ms (interface down, `r4`) | 2.3 ms | 73 ms | 5 |
| 4 | Silent, BFD on, north drained | 2.65 s (BFD, `r4`) | 1.9 ms | never back in the 45 s run | 4,028 |
| 5 | Silent, BFD on, north primary | 2.78 s (BFD, `r4`) | 2.2 ms | none | 0 |

Run 1 against run 2 is this lab in one line: BFD noticed the failure in 2.73 s; without it the hold
time took 25.2 s. The hold time counts from the last Hello heard, so it ran out 25.2 s after the
failure, not the full 27–30 s.

BFD took 2.7 s, not the 900 ms of Task 1's `300 ms × 3`. Look at `show bfd peers` on `r4`: under
**Remote timers**, `r3` sends and wants to receive every 1000 ms. SR Linux in this lab will not run BFD
faster than once a second, and each end declares the session down after three missed packets at the
other side's pace. So detection here is up to 3 s; with both ends at 300 ms it would be up to 900 ms.

Run 3 is the cable pull. Both interfaces lost carrier, so `r4` knew in 4.5 ms whatever BFD was doing,
and traffic was back in 73 ms: the new LSPs reached every router in 2.3 ms, and the routers' 50 ms
SPF wait from the previous lab did the rest.

Run 4 is the design as Lab 1 left it. BFD noticed in 2.65 s and `r4` removed its route toward `h1` 60
ms later, but no other route came: `r2` still had its overload bit set, so the others leave it out of
every path for transit traffic. With the south path down there was no path at all. The verdict says
so: traffic never came back. Fast detection is no use without somewhere to go.

Run 5 shows the other side: with `r2` back in service the north path is cheaper (cost 20 against 40),
so the probe never crossed `r3–r4`. BFD still noticed the failure, and IS-IS still flooded it, but no
traffic was lost.

In every run the flood took a few milliseconds. Detection, and a path to move to, are what decide the
downtime.

```quiz
question: "In run 4 (silent failure, BFD on, north path drained) BFD noticed in 2.65 s. Why did traffic never come back?"
choices:
  - text: "r2 still had its overload bit set, so with r3–r4 down no router could build a path through r2"
    correct: true
    why: "Overload removes r2 from every transit path. The south path was gone and the north path was forbidden, so there was nowhere to move to."
  - text: "BFD failed to tell IS-IS about the failure"
    why: "BFD did its job; r4 removed its route toward h1 60 ms later. What was missing was an alternative path."
  - text: "The new LSPs never reached r1"
    why: "The flood took about 2 ms in every run. The LSDBs agreed; they just held no usable path."
```

```quiz
question: "Task 1 asks for 300 ms × 3 = 900 ms, yet run 1 detected the failure in 2.73 s. Why?"
choices:
  - text: "SR Linux in this lab sends BFD no faster than once a second, and each end declares the session down after three missed packets at the other side's pace"
    correct: true
    why: "show bfd peers on r4 lists r3's remote timers as 1000 ms. Three missed packets at that rate is up to 3 s."
  - text: "BFD waits for the IS-IS hold time before acting"
    why: "BFD runs independently of the hold time; run 2, with BFD off, is the one that waited 25.2 s."
  - text: "The SPF backoff added two seconds"
    why: "The previous lab set the first SPF wait to 50 ms. The time went into detection, not SPF."
```

```quiz
question: "Run 3 pulled the cable instead. Why was downtime only 73 ms, with or without BFD's help?"
choices:
  - text: "Both interfaces lost carrier, so r4 knew in 4.5 ms; flooding and the 50 ms SPF wait did the rest"
    correct: true
    why: "A hard failure is reported by the interface itself. BFD matters for silent failures, where carrier stays up."
  - text: "BFD runs faster when a cable is pulled"
    why: "BFD's rate doesn't change; the interface going down simply beat it."
  - text: "The north path was primary in run 3"
    why: "Run 3 used the north path as backup, like runs 1 and 2; traffic still had to move."
```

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
- [RFC 6213 §2–§4](https://www.rfc-editor.org/rfc/rfc6213#section-2): the problem TLV 148 solves and how it gates the adjacency
- [RFC 5880 §4.1, §6.2, §6.8.2, §6.8.4](https://www.rfc-editor.org/rfc/rfc5880#section-4.1): BFD Control packet format, session state machine, timer negotiation and detection time
- [RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881#section-5): TTL 255 when BFD authentication is off
