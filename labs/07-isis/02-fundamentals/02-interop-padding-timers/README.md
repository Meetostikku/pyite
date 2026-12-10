# SR Linux ↔ FRR interoperability: padding, MTU, and timers

## Scenario

`r1` and `r3` (both Nokia Service Router Linux, SR Linux) now have a clean Level 2 Intermediate System to Intermediate System (IS-IS) adjacency over `r1–r3`. Next you bring up `r2`, which runs FRRouting (FRR) and connects to `r1` on `r1–r2`. In this lab you solve the real interoperability trap between SR Linux and FRR — hello padding against port Maximum Transmission Unit (MTU) — and verify that mismatched hello timers still converge cleanly.

| Node | Platform | Loopback | NET | Transit interfaces |
|------|----------|----------|-----|--------------------|
| `r1` | SR Linux | `10.255.0.1/32` (`system0`) | `49.0001.0000.0000.0001.00` | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3 |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |

## Concepts for this lab

In the previous lab (`isis-fundamentals-below-ip-three-way`, and reading lesson `isis-reading-framing-adjacencies-lsps`), you saw IS-IS run directly over Layer 2 Ethernet with Network Entity Titles (NETs) and the Request for Comments (RFC) 5303 three-way handshake (Type-Length-Value, TLV 240). This lab introduces three interoperability mechanisms that matter the moment you connect two different router vendors.

**Hello padding as a live MTU test (TLV 8).** Open Shortest Path First (OSPF) catches a Maximum Transmission Unit (MTU) mismatch by comparing a 2-byte `Interface MTU` integer in Database Description packets. IS-IS has no MTU field in its Hellos. Instead, Hellos are stuffed with zero-filled **Padding TLVs (TLV 8)** up to the full interface MTU. International Organization for Standardization (ISO) standard ISO/IEC 10589 requires this for every Local Area Network (LAN) Hello but only for the first point-to-point Hello (§8.4.1, §8.2.3); RFC 3719 §6 recommends padding point-to-point Hellos until the adjacency is Up, and FRR pads every Hello by default. Because each TLV's 1-byte Length field holds at most `255` bytes, the router appends as many 255-byte TLV 8 blocks as needed to fill the frame — for example, padding a 52-byte Hello to `9500` bytes requires 37 Padding TLVs.

Step through one padded Hello being built and crossing a link that can carry it:

```show
title: Building a padded Hello
text: Two FRR routers whose links both carry 9500-byte frames.
simplifies: A stage of two routers, not the lab's SR Linux link; the padding is shown as one block of 37 TLVs.
stage:
  nodes:
    fa: {at: [80, 130], label: "FRR · MTU 9500"}
    fb: {at: [480, 130], label: "FRR · MTU 9500"}
  links: [fa-fb]
tables:
  "fa's Hello":
    columns: [part, bytes]
    rows:
      - [Hello fields and TLVs, "52"]
simulate:
  - caption: fa builds a normal point-to-point Hello. With its header and TLVs it is 52 bytes, tiny next to the 9500-byte MTU.
  - caption: fa appends Padding TLVs (TLV 8). Each can hold at most 255 bytes of zeros, so it takes 37 of them to bring the Hello up to the full MTU.
    tables: {"fa's Hello": {set: [["37 × TLV 8 (zeros)", "≈ 9445"], ["total Hello (PDU)", "9497"]]}}
  - caption: fa sends it. Over 1500 bytes the 802.3 Length field can't express the size, so the frame uses EtherType 0x8870 instead.
    send: [{from: fa, to: fb, label: "IIH 9514 B (0x8870)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "PDU length": "9514 bytes"}}]
  - caption: The frame fits fb's 9500-byte MTU, so fb's IS-IS process receives it. That is proof that full-size frames cross this link in this direction, so big LSPs won't be lost later.
    ports: {fb:fa: {text: full size ok, tone: ok}}
```

If the wire or the far end's port cannot accept full-sized frames, the padded Hello is dropped at the physical interface before the IS-IS daemon ever sees it — preventing an adjacency from forming over a link that would later blackhole large Link State Protocol Data Units (LSPs) and user traffic. When only one side pads to a larger MTU, the failure is asymmetric: the oversized sender receives its peer's small Hellos and sits stuck in `Initializing`, while the receiver sees zero neighbors and a steadily climbing physical `in-error-packets` counter.

```figure
type: stack
title: A padded point-to-point Hello from r2 (FRRouting) toward r1, padded to the 9500-byte link MTU
layers:
  - {name: Ethernet, bytes: 14, note: "802.3 length, or EtherType 0x8870 once over 1500 B", about: "Destination, source and length (or EtherType) fields"}
  - {name: LLC, bytes: 3, note: "FE FE 03", about: "Logical Link Control header: DSAP, SSAP and Control"}
  - {name: P2P IIH header, bytes: 20, note: "common header + Hello fields", about: "Point-to-Point Intermediate System Hello fixed fields"}
  - {name: TLV 240, bytes: var, note: "three-way state", about: "Point-to-point three-way adjacency, RFC 5303"}
  - {name: Other TLVs, bytes: var, note: "area, protocols, address", about: "Area addresses, supported protocols and interface address"}
  - {name: TLV 8 padding, bytes: var, highlight: true, note: "255-byte blocks of zeros", about: "Padding TLVs repeated until the frame fills the MTU"}
```

**Asymmetric Holding Times.** Unlike OSPF — where mismatched Hello or Dead intervals prevent an adjacency from ever forming — **IS-IS hello timers do not need to match**. Every Point-to-Point Intermediate System Hello (P2P IIH) stamps the sender's own **Holding Time** (calculated locally as `hello-interval × multiplier`) in its 2-byte fixed header field. Each neighbor simply starts a countdown from whatever Holding Time it received from its peer. In this lab, SR Linux sends a Hello every `9 s` with a `27 s` Holding Time (`9 × 3`), while FRR sends one every `3 s` with a `30 s` Holding Time (`3 × 10`). In `show isis neighbor` on FRR you see `Holdtime` tick down from `27`, while SR Linux's `Remaining holdtime` ticks down from `30` and resets every three seconds.

Here are the two countdowns side by side:

```show
title: Each router counts down from its neighbor's Holding Time
text: r1 (SR Linux) sends every 9 s with 27 s; r2 (FRR) sends every 3 s with 30 s.
simplifies: A few Hellos shown out of many; the timers are shown in a table instead of ticking.
tables:
  "Hold timers on r1–r2":
    columns: [router, timer for, starts at, reset every]
    rows:
      - [r1, r2, "-", "-"]
      - [r2, r1, "-", "-"]
simulate:
  - caption: r2's Hello carries Holding Time 30 (3 × 10). r1 starts its timer for r2 at 30.
    send: [{from: r2, to: r1, label: "IIH hold 30", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}}]
    tables: {"Hold timers on r1–r2": {set: [[r1, r2, "30 s", "3 s"]]}}
  - caption: r1's Hello carries Holding Time 27 (9 × 3). r2 starts its timer for r1 at 27.
    send: [{from: r1, to: r2, label: "IIH hold 27", color: "#2b8a3e", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}]
    tables: {"Hold timers on r1–r2": {set: [[r2, r1, "27 s", "9 s"]]}}
  - caption: r2 sends three Hellos for every one of r1's. Each resets the receiver's timer long before it runs out, so nothing is ever declared dead, though the two routers never agreed on a timer.
    send:
      - {from: r2, to: r1, label: "IIH hold 30", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}}
      - {from: r2, to: r1, label: "IIH hold 30", color: "#1c7ed6", at: 0.7, pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}}
      - {from: r2, to: r1, label: "IIH hold 30", color: "#1c7ed6", at: 1.4, pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}}
      - {from: r1, to: r2, label: "IIH hold 27", color: "#2b8a3e", at: 1.6, pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}
```

**Dynamic Hostname (TLV 137) and Wide Metrics (RFC 5305).** Every router can advertise its human-readable hostname in **TLV 137** (RFC 5301 §3) inside its LSP so neighbors print `r1` instead of `0000.0000.0001` in `show` output. Because TLV 137 rides in the LSP rather than the Hello, the friendly name appears only after database synchronization begins. Both ends must also agree on **wide metrics** (RFC 5305, TLVs 22 and 135): a narrow-only router ignores wide TLVs during Shortest Path First (SPF), leaving the adjacency `Up` with an empty routing table. Both SR Linux 25.10 and FRR 10.4 default to wide, and writing `metric-style wide` explicitly protects against older narrow-metric defaults (RFC 3787 §5).

Step through where the name comes from, and what a narrow-only router would make of the same LSP:

```show
title: The name arrives with the LSP
text: r1–r2 has just come Up. Watch r2's neighbor list and route table.
simplifies: One LSP from r1 shown; the last step is a "what if r2 were narrow-only", not what this lab does.
tables:
  "r2's view of r1":
    columns: [item, value]
    rows:
      - [neighbor shown as, "0000.0000.0001"]
      - [IS-IS routes, none yet]
simulate:
  - caption: The Hellos carry only System IDs, so at first r2 can only show r1 as 0000.0000.0001.
    ports: {r2:eth1: {text: Up, tone: ok}}
  - caption: Database sync starts and r1's LSP arrives. It carries TLV 137 with the hostname r1, plus wide TLVs 22 (neighbors) and 135 (prefixes).
    send: [{from: r1, to: r2, label: "LSP: TLV 137 r1, 22, 135", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r1.00-00", TLVs: "TLV 137 r1, 22, 135"}}]
    tables: {"r2's view of r1": {set: [[neighbor shown as, r1], [IS-IS routes, "from TLV 22 + 135"]]}}
  - caption: Suppose r2 spoke narrow metrics only. It would skip TLVs 22 and 135 as unknown, so SPF would find no links and no prefixes. The adjacency stays Up, but the route table stays empty. That's why the lab writes metric-style wide explicitly.
    ports: {r2:eth1: {text: "Up, but no routes", tone: warn}}
    tables: {"r2's view of r1": {set: [[IS-IS routes, "none (narrow-only)"]]}}
```

<details class="deeper"><summary>Going deeper: what padding costs, how the Holding Time is really used, and where they bite</summary>

**Padding is a test, not a measurement.** A padded Hello proves that frames of the padded size
cross the link in the direction it was sent, nothing more. It can't tell you the far end's MTU, and
it only tests the size the *sender* believes in. That is why both ends must pad: each direction is
tested by the Hellos flowing in it. The rule comes from ISO/IEC 10589, which pads every Hello on a shared Local Area Network, LAN (§8.4.1), but only the first point-to-point Hello (§8.2.3), to the larger of the link MTU and the largest LSP the router may originate. RFC 3719 §6 points out that one padded Hello can be lost silently and recommends padding until the adjacency is Up; FRR, by default, pads them all.

**Padding has a cost.** At FRR's default 3 s Hello on a 9500-byte MTU, each direction carries about
25 kbit/s of zeros. That is nothing on a 10G core link and real money on a slow or metered circuit,
which is why vendors offer a middle way: pad only while the adjacency forms (FRR
`isis hello padding during-adjacency-formation`), or pad only the first few Hellos. The risk of
the middle way: an MTU that shrinks *after* the adjacency is up (a provider reroutes your circuit
over a path with smaller frames) is no longer caught by IS-IS, and shows up later as lost LSPs or
lost large data packets.

**The Holding Time field.** It is 16 bits of seconds, so up to 65,535. The receiver restarts its
countdown from the *received* value on every valid Hello; when it reaches zero the adjacency goes
Down, the router floods a new LSP without that neighbor and reruns SPF. ISO 10589 also asks every
router to **jitter** its Hello timer (send each Hello up to 25 % early) so routers that booted
together don't send in lockstep. That is why the gaps between Hellos in a capture are not exactly
equal.

**Choosing timers.** Detection time is the neighbor's Holding Time, so with SR Linux's 27 s or
FRR's 30 s a silently dead link (a cable fine at Layer 1 but a stuck forwarding chip) blackholes
traffic for up to half a minute. Cutting Hellos to 1 s helps but costs processor time on every adjacency and
still can't go below 1 s on FRR or SR Linux; Bidirectional Forwarding Detection (BFD) does sub-second detection instead
(`isis-operations-convergence-bfd-for-isis`).

</details>

## Before you start

- `isis-reading-framing-adjacencies-lsps`: IS-IS framing, hello padding, and asymmetric holdtimes.
- `isis-fundamentals-below-ip-three-way`: NETs, point-to-point circuits, and the three-way handshake.

## Padding, MTU, and asymmetric timers

In this lab, containerlab creates every virtual Ethernet link with a Linux MTU of **9500 bytes**, so FRR pads its P2P IIHs to a **9514-byte Ethernet frame** (9497-byte Protocol Data Unit, PDU + 3-byte Logical Link Control, LLC + 14-byte Ethernet). SR Linux's `ethernet-1/1` physical port defaults to **9232 bytes**, and SR Linux turns hello padding **off** by default.

Because `9514 > 9232`, SR Linux drops FRR's padded Hellos at the physical port **before the IS-IS daemon even sees them**. On `r1`, `in-error-packets` climbs once every 3 seconds while `pdu IIH received` stays frozen. Meanwhile, `r1`'s tiny unpadded Hellos (a 43-byte PDU: TLV 240 stays at 5 bytes because `r1` hears nobody) reach `r2` fine, leaving `r2` stuck in `Initializing` (waiting for `r1` to echo `0000.0000.0002` in TLV 240) while `r1` shows zero neighbors.

```mermaid
sequenceDiagram
  participant r1 as r1 (SR Linux, port MTU 9232)
  participant r2 as r2 (FRR, veth MTU 9500)
  r1->>r2: 43-byte unpadded P2P IIH (arrives!)
  Note over r2: Enters Initializing
  r2--xr1: 9514-byte padded P2P IIH (dropped at port: in-error-packets++)
  Note over r1: Never hears r2 (0 adjacencies)
```

Lowering FRR's interface MTU below `9232` (such as `9000` or `1500`) fixes the drop, and disabling padding (`no isis hello padding`) fixes it too by shrinking FRR's Hello to 52 bytes. In this lab we disable padding on FRR to match SR Linux's default. Both ends still require matching `point-to-point` circuit types and wide metrics.

Step through the stuck state on `r1–r2` and the fix you are about to apply, with `r1`'s counters:

```show
title: Padding against SR Linux's 9232-byte port
text: r2 pads its Hellos to 9514 bytes on the wire; r1's ethernet-1/1 port accepts 9232.
simplifies: Three-second Hello rhythm squeezed into steps; the counters show the trend, not exact values.
start:
  ports:
    r1:e1-1: {text: no neighbor, tone: muted}
    r2:eth1: {text: Down, tone: muted}
tables:
  "r1 ethernet-1/1 counters":
    columns: [counter, value]
    rows:
      - [in-error-packets, "0"]
      - [pdu IIH received, "0"]
simulate:
  - caption: r1 sends its small, unpadded 43-byte Hello. It fits, so r2 hears r1 and moves to Initializing.
    send: [{from: r1, to: r2, label: IIH 43 B, color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "PDU length": "43 bytes"}}]
    ports: {r2:eth1: {text: Initializing, tone: warn}}
  - caption: r2's reply is padded to 9514 bytes. r1's port drops it in hardware, so in-error-packets rises and the IS-IS daemon's IIH counter doesn't move.
    send: [{from: r2, to: r1, label: IIH 9514 B, color: "#c92a2a", drop: "frame > MTU 9232", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "PDU length": "9497 bytes (9514-byte frame)"}}]
    ports: {r1:e1-1: {text: in-errors rising, tone: bad}}
    tables: {"r1 ethernet-1/1 counters": {set: [[in-error-packets, "1, 2, 3…"]]}}
  - caption: Every 3 seconds the same thing happens. r2 stays in Initializing waiting to see 0000.0000.0002 echoed, and r1 shows zero adjacencies.
    send: [{from: r2, to: r1, label: IIH 9514 B, color: "#c92a2a", drop: "frame > MTU 9232", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "PDU length": "9497 bytes (9514-byte frame)"}}]
  - caption: Task 1 turns padding off on r2. Its next Hello is a plain 52-byte frame, which passes r1's port and reaches the IS-IS daemon.
    send: [{from: r2, to: r1, label: IIH 52 B, color: "#2b8a3e", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "PDU length": "52 bytes"}}]
    tables: {"r1 ethernet-1/1 counters": {set: [[pdu IIH received, "rising"]]}}
  - caption: r1 echoes r2's System ID, r2 goes Up, and r1 follows. The error counter stops climbing.
    send: [{from: r1, to: r2, label: "IIH: Up, nbr 0002", color: "#2b8a3e", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "3-way state": "Up", Neighbor: "0002"}}]
    ports: {r1:e1-1: {text: Up, tone: ok}, r2:eth1: {text: Up, tone: ok}}
```

<details class="deeper"><summary>Going deeper: EtherType 0x8870, tcpdump filters, and vendor defaults</summary>

Institute of Electrical and Electronics Engineers (IEEE) 802.3's 2-byte Length field can only encode payload lengths up to `1500` (`0x05dc`); values `≥ 1536` (`0x0600`) mean Ethernet II EtherType. When FRR pads a Hello to 9500 bytes, it writes EtherType **`0x8870`** (*Jumbo LLC*) in bytes 12–13 of the Ethernet header.

Because `tcpdump`/`tshark`'s `isis` capture filter only matches standard 802.3 frames (`length ≤ 1500`), FRR's jumbo padded Hellos are invisible under the `isis` filter unless you capture by destination Media Access Control (MAC) address (`ether dst 09:00:2b:00:00:05`). Lowering `r2`'s `eth1` MTU to `9000` still sends `0x8870` frames and SR Linux accepts every single one — proving the drop at `9500` is strictly SR Linux's `9232`-byte port MTU, not `0x8870`.

| Behaviour | Nokia SR Linux 25.10 | FRRouting 10.4 |
|---|---|---|
| **Hello padding & port MTU** | `hello-padding disable`; default port MTU `9232` bytes | `isis hello padding` enabled; pads to kernel MTU (`9500` on veths) |
| **Hello / hold timers** | `9 s` interval, multiplier `3` (`27 s` hold) | `3 s` interval, holddown `10` (`30 s` hold) |
| **Metric style default** | `wide` only (TLVs 22 & 135) | `wide` (TLVs 22 & 135) |

</details>

**Predict.** Before configuring `r2`, predict whether `r1` and `r2` will come up despite their `9 s` vs `3 s` hello intervals, what `Remaining holdtime` each router will show for the other, and what name `r2` will print instead of `0000.0000.0001`.

**Task 1.** On `r2` (FRR), enable IS-IS Level 2 (`router isis core`) with NET `49.0001.0000.0000.0002.00`, `is-type level-2-only`, `metric-style wide`, passive `lo`, and point-to-point transit links with `no isis hello padding`:

```on:r2
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis network point-to-point
 no isis hello padding
exit
interface eth2
 ip router isis core
 isis network point-to-point
 no isis hello padding
exit
router isis core
 net 49.0001.0000.0000.0002.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
exit
end
```

```vendors
ios-xe:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0002.00
     is-type level-2-only
     metric-style wide
    interface GigabitEthernet1
     ip router isis core
     isis network point-to-point
     no isis hello padding
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
eos:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0002.00
     is-type level-2
    interface Ethernet1
     isis enable core
     isis network point-to-point
     no isis hello padding
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Check both sides of `r1–r2`:

```on:r2
show isis neighbor
show ip route isis
```

```on:r1
show network-instance default protocols isis adjacency
```

On `r2`, `show isis neighbor` prints `System Id` (`r1`, resolved from TLV 137), `Interface` (`eth1`), `L` (`2` for Level 2), `State` (`Up`), `Holdtime` (counting down from `27`, resetting every `9 s`), and `SNPA` (the Subnetwork Point of Attachment, normally the neighbor's Media Access Control address; on point-to-point circuits FRR doesn't track it and prints the placeholder `2020.2020.2020`). Within about 30 seconds (an FRR router that has just built its LSP waits before building the next one, so run `show ip route isis` again if it is empty), `r2` installs IS-IS routes (`I>*`, Administrative Distance `115`) to `10.255.0.1/32` (metric `10`) and `10.255.0.3/32` (metric `20`). On `r1`, `0000.0000.0002` shows `up` with `Remaining holdtime` counting down from `30` (resetting every `3 s`). Open **Capture** on `r1–r2` with the **IS-IS** preset to watch `r2` send three `P2P HELLO` frames for every one from `r1`.

### What happened

Disabling padding shrank `r2`'s Hello from a 9514-byte frame to a 52-byte Hello in an ordinary 802.3 frame, so it passed `r1`'s 9232-byte port MTU into `sr_isis_mgr` cleanly. Both sides completed the RFC 5303 handshake despite asymmetric timers because each tracks the `Holding Time` sent by its peer. Notice `r2` displayed the friendly name `r1` instead of `0000.0000.0001`: that comes from **Dynamic Hostname TLV 137** (RFC 5301 §3), packed into every router's Link State PDU (LSP).

Step through the two Hello rhythms now running on `r1`–`r2`:

```show
title: Asymmetric P2P Hellos on r1–r2 (SR Linux ↔ FRR)
text: After Task 1, Live mode shows FRR sending P2P Hellos every 3 s while SR Linux sends every 9 s. Simulate steps through how each side keeps its own countdown.
live: {link: "r1:e1-1", filter: "isis", match: HELLO, label: "P2P HELLO", color: "#1c7ed6"}
tables:
  "Remaining holdtime":
    columns: [router, for neighbor, seconds]
    rows:
      - [r1, r2, "–"]
      - [r2, r1, "–"]
simulate:
  - caption: "r2 (FRR) sends a Hello with Holding Time 30 s: its 3-second interval times a holddown of 10. r1 starts counting down from r2's number, 30, not from its own."
    send:
      - {from: r2, to: r1, label: "P2P IIH (hold 30 s)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}, tag: ["Holding Time"]}
    tables: {"Remaining holdtime": {set: [[r1, r2, "30"]]}}
  - caption: "r1 (SR Linux) sends its Hello with Holding Time 27 s: 9 seconds times 3. r2 starts counting down from 27."
    send:
      - {from: r1, to: r2, label: "P2P IIH (hold 27 s)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}, tag: ["Holding Time"]}
    tables: {"Remaining holdtime": {set: [[r2, r1, "27"]]}}
  - caption: "Three seconds later r2's next Hello arrives and r1 resets r2's countdown to 30, so on r1 it never drops much below 27. r2's countdown for r1 is down to 24."
    send:
      - {from: r2, to: r1, label: "P2P IIH (hold 30 s)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}, tag: ["Holding Time"]}
    tables: {"Remaining holdtime": {set: [[r1, r2, "30"], [r2, r1, "24"]]}}
  - caption: "r1's Hellos come only every 9 seconds, so r2's countdown for r1 falls to about 18 before the next one resets it to 27. Neither ever reaches 0, so the adjacency stays Up. Unlike OSPF, IS-IS never requires the two timers to match."
    send:
      - {from: r1, to: r2, label: "P2P IIH (hold 27 s)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}, tag: ["Holding Time"]}
    tables: {"Remaining holdtime": {set: [[r2, r1, "27"]]}}
```

> **Think about it:** On a production Wide Area Network (WAN) link where both routers have matching 9000-byte MTUs, what real-world failure does keeping hello padding enabled catch before user traffic breaks?

```quiz
question: "Before Task 1, which router showed the other in `Initializing`, and why?"
choices:
  - text: "r2 showed r1 in Initializing: r1's small Hellos reached r2, but r2's padded ones never reached r1"
    correct: true
    why: "r2 heard r1, so it moved to Initializing and waited for r1 to echo its System ID. r1 never heard r2, so it could never echo it."
  - text: "r1 showed r2 in Initializing, because r1 is the one with the smaller MTU"
    why: "r1 dropped every one of r2's Hellos at the port, so r1's IS-IS never heard r2 at all and showed no neighbor."
  - text: "Both showed Initializing, because their hello timers differ"
    why: "Timer differences never stop an IS-IS adjacency. The stuck state comes from the dropped padded Hellos."
```

```quiz
question: "Both ends of a Wide Area Network link are set to MTU 9000, but a provider switch in the middle only carries 1500-byte frames. What does hello padding do here?"
choices:
  - text: "It stops the adjacency from forming, because the padded Hellos can't cross the switch"
    correct: true
    why: "A full-size Hello fails the same way a big LSP or a big user packet would. You find the problem at bring-up instead of when large traffic starts disappearing."
  - text: "Nothing: both routers agree on 9000, so the adjacency comes up"
    why: "Both routers' settings match, but the path between them doesn't. Only a real full-size frame can prove the path, which is what padding sends."
  - text: "It makes the routers negotiate down to 1500"
    why: "IS-IS never negotiates MTU; it has no MTU field to negotiate with. The padded Hello either arrives or it doesn't."
```

```quiz
question: "r1 sends Hellos every 9 s with Holding Time 27 s. How long can r1 go silent before r2 drops the adjacency?"
choices:
  - text: "27 s, the Holding Time r1 put in its own Hellos"
    correct: true
    why: "r2 counts down from the Holding Time each of r1's Hellos carries, so r1 decides how long r2 waits for it."
  - text: "30 s, r2's own Holding Time"
    why: "30 s is what r2 advertises, so it is how long r1 waits for r2, not the other way round."
  - text: "9 s, one missed Hello"
    why: "One lost Hello is normal. The adjacency survives until the whole Holding Time passes with no Hello."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-fundamentals-interop-padding-timers
```

Then continue with **Next lab ▶**.

## Security lens

- Disabling hello padding hides MTU mismatches, which an attacker or misconfigured transit switch can exploit to silently drop large data frames while tiny 52-byte Hellos keep the adjacency `Up`.
- Because IS-IS trusts whatever `Holding Time` a peer stamps in its Hello, a spoofed Hello with a `1 s` holdtime can make a neighbor flap continuously.
- Notice it: `show isis neighbor` on FRR or `info from state interface ethernet-1/1 statistics` on SR Linux shows flapping holdtimes or rising `in-error-packets` on oversized frames.
- Stop it: align interface MTUs end to end so padding can stay enabled on production links, and authenticate Hellos (covered in `isis-operations-convergence`).

## Further consideration

1. FRR ran `3 s` hellos / `30 s` holdtime while SR Linux ran `9 s` / `27 s`. Why do production networks leave IS-IS hello timers conservative and delegate sub-second failure detection to Bidirectional Forwarding Detection (BFD) instead?
2. On a carrier link crossing a third-party Layer 2 circuit, would you keep `isis hello padding` enabled or disable it, and what trade-off are you accepting either way?

## Reference

- Live capture from this lab (SR Linux 25.10.1, FRR 10.4.1, Dec 9 2026) on `r2:eth1` with `r2` padding: `r1`'s P2P IIH `length 43`, `r2`'s `length 9497`; `r1`'s `in-error-packets` 0 → 5 → 9 over 21 s
- [RFC 3787 §5](https://www.rfc-editor.org/rfc/rfc3787#section-5): migrating from narrow to wide metrics
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip) §8.2.3, §8.4.1: Hello padding; §9.7: the point-to-point Hello
- [RFC 5301 §3](https://www.rfc-editor.org/rfc/rfc5301#section-3): Dynamic Hostname TLV 137 mapping System IDs to hostnames
- [RFC 5303 §3](https://www.rfc-editor.org/rfc/rfc5303#section-3): P2P three-way handshake state transitions
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis hello padding` and `metric-style wide`
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): Default port MTU (9232) and `hello-padding disable`
- [pcap-filter(7)](https://www.tcpdump.org/manpages/pcap-filter.7.html): the `isis` primitive (`iso proto isis`) matches OSI packets; [libpcap gencode.c](https://github.com/the-tcpdump-group/libpcap/blob/master/gencode.c) (`LLCSAP_ISONS`): on Ethernet it requires a length field of at most 1500 and the `FE FE` LLC header, so 0x8870 jumbo frames don't match
- [RFC 3719 §6](https://www.rfc-editor.org/rfc/rfc3719#section-6): ISO/IEC 10589 pads only the first point-to-point Hello; pad until the adjacency is Up
- [FRR 10.4.1 frr-isisd.yang](https://github.com/FRRouting/frr/blob/frr-10.4.1/yang/frr-isisd.yang): defaults: Hello padding `always`, LSP refresh 900 s, max-lsp-lifetime 1200 s and at least refresh + 300 s, lsp-gen-interval 30 s, spf-interval 1 s
- [FRR isisd source, isis_adjacency.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_adjacency.c): a point-to-point adjacency has no SNPA; FRR fills it with spaces, printed as `2020.2020.2020`
- [SR Linux 25.10.1 YANG, srl_nokia-isis.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang): defaults: Hello interval 9 s (3 s while DIS), multiplier 3, route preference L1/L2 internal 15/18 and external 160/165, LSP refresh = half the 1200 s lifetime (600 s), Hello padding disabled
