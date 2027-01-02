# Precise time with PTP

## Introduction

**What it is.** The Precision Time Protocol (PTP) sets clocks the way the Network Time Protocol
(NTP) does, with timestamps sent both ways and a sum that cancels the trip, but it was written for a
few machines on a local network that must agree to within a microsecond. One clock, the
**grandmaster**, leads, and the clocks choose it among themselves.

**Where it came from.** PTP grew out of measurement and control equipment, not the Internet's
timekeepers: the standard of the Institute of Electrical and Electronics Engineers (IEEE), 1588,
was approved on September 12, 2002, aimed at "the clock synchronization requirements of
measurement and control systems", in the account of the National Institute of Standards and Technology (NIST) ([NIST, Introduction to IEEE 1588](https://www.nist.gov/el/intelligent-systems-division-73500/introduction-ieee-1588)).
John Eidson, who chaired the IEEE 1588 working group for the 2002 edition, set its target against
NTP's in a 2005 tutorial: sub-microsecond accuracy across a few subnets, against a few milliseconds
across the Internet ([Eidson, 2005](https://www.nist.gov/document/tutorial-basicpdf), pages 5 and 7; [IEEE Instrumentation and Measurement
Society](https://ieee-ims.org/contact/john-c-eidson)). `services-reading-network-time` tells the
story in full.

**Where this lab fits.** It follows `services-device-management`, whose Part 4 set up NTP, and
`services-reading-network-time`, which compared the two protocols. Here you build a PTP network,
watch the clocks choose a grandmaster and measure the offset. `services-troubleshooting` closes the
module.

## Before you start

- `services-device-management`: its Part 4 teaches the Network Time Protocol (NTP), the four
  timestamps, and the delay and offset sums. This lab starts from there.
- From the Basics module: the User Datagram Protocol (UDP), and how a router separates two local networks.

## Scenario

A mobile operator is adding radio sites. Every radio must agree on the time to within a
microsecond and a half, or neighboring time-division cells can interfere. That limit comes from G.8271, a
recommendation of the International Telecommunication Union's standards sector (ITU-T). The
routers' NTP is good to a few milliseconds (see Part 1): over a thousand times too coarse. You'll build the Precision Time Protocol
(PTP) instead, version 2 from the Institute of Electrical and Electronics Engineers (IEEE) standard
1588-2008, with linuxptp's `ptp4l` on Linux hosts.

| Node | Role | Interfaces |
|---|---|---|
| `gm` | grandmaster clock, priority1 100 | eth1 `192.168.1.10/24` (site 1 Local Area Network (LAN)); eth2 `192.168.4.10/24` → r1 |
| `gm2` | second clock that can lead, priority1 128 | eth1 `192.168.1.11/24` |
| `c1` | a clock on site 1 | eth1 `192.168.1.12/24` |
| `sw1` | site 1 switch (Linux bridge), knows nothing about time | — |
| `r1` | router between the sites (FRR) | eth1 `192.168.1.1/24`; eth2 `192.168.2.1/24`; eth3 `192.168.4.1/24` |
| `c2` | a clock on site 2, behind r1 | eth1 `192.168.2.10/24`; eth2 `192.168.3.1/24` → c3 |
| `c3` | a clock on its own cable to c2 | eth1 `192.168.3.10/24` |

At the start, `gm` and `gm2` run `ptp4l`, and `c3` runs it waiting for a master. Each host has a
helper, `ptp-run <config>`, that restarts `ptp4l` in the background and logs to
`/var/log/ptp4l.log`. Read it with `cat /usr/local/bin/ptp-run`. All the nodes share one Linux
clock, so `ptp4l` here measures and reports but never corrects (Implementation notes).

## Concepts for this lab

This section covers what the four Parts use. `services-reading-network-time` compares NTP and PTP
in more depth.

### Clocks, offsets and why a microsecond is hard

Every computer counts time with its own oscillator, a crystal that ticks a little fast or slow
and drifts with temperature. Two clocks disagree in two ways: **offset**, how far apart they are
now, and **frequency** error, how fast that gap grows. Synchronizing means measuring the offset
over the network, then steering the local clock's time and rate until both are near zero.

The hard part is the measurement. PTP calls the clock that gives the time the **master**, and a clock
that follows it a **slave** (Part 1 returns to the names). A message from master to slave takes some
time to arrive. The
slave must subtract that **path delay** to know what time the master meant. Neither side can see
the delay directly. So both NTP and PTP time a round trip and assume each direction took half. If
the two directions differ, that difference is the **asymmetry**, and half of it turns into offset
error.

### The messages

PTP version 2 (IEEE 1588-2008) uses two User Datagram Protocol (UDP) ports and several message
types:

| Message | Port | Kind | What it does |
|---|---|---|---|
| Sync | 319 | event, timestamped | master to slaves: "this is my time" |
| Follow_Up | 320 | general | master to slaves: the exact time the Sync left (two-step clocks) |
| Delay_Req | 319 | event | slave to master, to time the return path |
| Delay_Resp | 320 | general | master to slave: "your Delay_Req arrived at t4" |
| Pdelay_Req, Pdelay_Resp, Pdelay_Resp_Follow_Up | 319, 320 | event and general | neighbor-to-neighbor link delay (peer-to-peer mode) |
| Announce | 320 | general | "I can be the master, and here's how good my source is" |
| Signaling | 320 | general | requests and grants, such as for unicast |
| Management | 320 | general | what `pmc` uses to read and change data sets |

**Event** messages are the ones whose send and receive times are measured; **general** messages
only carry information. Every PTP message starts with a 34-byte header. Among other things, it
holds:

- the message type;
- the **domain** number, since several independent PTP systems can share a network;
- a **correctionField** that transparent clocks add to;
- the sender's **port identity**: its clock identity plus a port number;
- a sequence number.

```figure
type: header
title: PTP version 2 common header, 34 bytes
note: "Layout from IEEE 1588-2008 §13.3."
fields:
  - {name: Transport specific, short: TS, bits: 4, about: "Lets a profile mark its transport (0 for the default profile)"}
  - {name: Message type, short: Type, bits: 4, highlight: true, about: "Sync, Delay_Req, Follow_Up, Announce and the others"}
  - {name: Reserved, short: Rsv, bits: 4}
  - {name: Version PTP, short: Ver, bits: 4, value: 2, about: "PTP version 2"}
  - {name: Message length, bits: 16, about: "Whole message in bytes, header included"}
  - {name: Domain number, short: Domain, bits: 8, highlight: true, about: "Which independent PTP system this message belongs to"}
  - {name: Reserved, bits: 8}
  - {name: Reserved, short: Rsv, bits: 1}
  - {name: Profile specific 2, short: PS2, bits: 1, about: "Bit a profile may define for itself"}
  - {name: Profile specific 1, short: PS1, bits: 1, about: "Bit a profile may define for itself"}
  - {name: Reserved, short: Rsv, bits: 2}
  - {name: Unicast flag, short: Uni, bits: 1, about: "Sent as unicast, not multicast"}
  - {name: Two step flag, short: 2-step, bits: 1, about: "The exact send time follows in a Follow_Up message"}
  - {name: Alternate master flag, short: Alt, bits: 1, about: "Sent by a clock that is not the master"}
  - {name: Reserved, short: Rsv, bits: 2}
  - {name: Frequency traceable, short: FTr, bits: 1, about: "Frequency traces back to a primary reference"}
  - {name: Time traceable, short: TTr, bits: 1, about: "Time traces back to a primary reference"}
  - {name: PTP timescale, short: PTP, bits: 1, about: "The grandmaster counts in the PTP (TAI) timescale"}
  - {name: Current UTC offset valid, short: UTCv, bits: 1, about: "The UTC offset in Announce messages is valid"}
  - {name: Leap 59, short: L59, bits: 1, about: "The last minute of today has 59 seconds"}
  - {name: Leap 61, short: L61, bits: 1, about: "The last minute of today has 61 seconds"}
  - {name: Correction field, bits: 64, highlight: true, about: "Delay added by transparent clocks, in nanoseconds times 2^16"}
  - {name: Reserved, bits: 32}
  - {name: Clock identity, bits: 64, about: "Unique identity of the sending clock"}
  - {name: Port number, bits: 16, about: "Which port of that clock sent this"}
  - {name: Sequence ID, short: Seq, bits: 16, about: "Counts messages of one type from one port"}
  - {name: Control field, short: Ctrl, bits: 8, about: "Kept for version 1 compatibility; ignored in version 2"}
  - {name: Log message interval, short: Log int, bits: 8, about: "Base-2 logarithm of the send interval in seconds"}
```

<details class="deeper"><summary>Going deeper: the 10-byte timestamp and the correctionField</summary>

A PTP timestamp is 48 bits of seconds and 32 bits of nanoseconds since 1 January 1970, on the
International Atomic Time (TAI) scale, which has no leap seconds (Request for Comments (RFC) [8877 §4.3](https://www.rfc-editor.org/rfc/rfc8877.html#section-4.3)). The Announce message carries
`currentUtcOffset` (37 since 2017, [Wikipedia](https://en.wikipedia.org/wiki/International_Atomic_Time)), so a slave that needs civil time subtracts it.

Sub-nanosecond corrections don't fit in a whole-nanosecond timestamp, so they travel separately in
the header's 8-byte **correctionField**, in nanoseconds multiplied by 2^16. A slave always works
with *timestamp + correction*. Three things write into it:

- a **two-step** master's Follow_Up carries the precise t1, and any fractional part goes in the
  correction;
- a **transparent clock** adds each message's residence time, so a Sync that waited 3,200 ns in a
  switch arrives with 3,200 × 65,536 added;
- **asymmetry corrections** configured per port (`delayAsymmetry` in linuxptp) for a link known to
  be longer one way.

A worked example: the Sync's origin timestamp says 100.000000000, its correction is 3,200 ns of
switch residence, and the slave received it at 100.000013200 by its own clock. With a path delay of
10,000 ns measured, the offset is 13,200 − 3,200 − 10,000 = 0 ns.

</details>

### Data sets: how you read a clock

A PTP clock keeps its state in named **data sets**, and `pmc` reads them by name. The fields this
lab asks you to read:

| Data set | Field | Meaning |
|---|---|---|
| `PORT_DATA_SET` | `portState` | `LISTENING`, `UNCALIBRATED`, `SLAVE`, `MASTER`, `PASSIVE` or `FAULTY` |
| | `delayMechanism` | `1` end-to-end, `2` peer-to-peer |
| | `peerMeanPathDelay` | in peer-to-peer mode, the measured delay to the neighbor, in nanoseconds |
| `CURRENT_DATA_SET` | `stepsRemoved` | how many clocks between this one and the grandmaster |
| | `offsetFromMaster`, `meanPathDelay` | the latest measurements, in nanoseconds |
| `PARENT_DATA_SET` | `parentPortIdentity` | the port this clock listens to |
| | `grandmasterIdentity`, `grandmasterPriority1` | the clock at the top, and its priority |
| `DEFAULT_DATA_SET` | `priority1`, `clockClass`, `clockAccuracy` | this clock's own credentials for the Best Master Clock Algorithm (BMCA) |

A port's life follows a small state machine: it **listens** for Announces, picks the best master
with the BMCA, measures as **uncalibrated** for a moment, then runs as
**slave**. If it hears no better clock, it becomes **master** itself.

```mermaid
stateDiagram-v2
  [*] --> LISTENING
  LISTENING --> MASTER: no better clock heard
  LISTENING --> UNCALIBRATED: better master selected
  UNCALIBRATED --> SLAVE: offset measured
  SLAVE --> LISTENING: announce receipt timeout
  MASTER --> UNCALIBRATED: a better clock appears
```

### Kinds of clock

| Clock | Ports | Role |
|---|---|---|
| ordinary clock | one | a grandmaster or a slave at the edge (`c1`, `c3`) |
| boundary clock | two or more | slave on one port, master on the others: it restarts the timing chain at each hop (`gm` after Task 2, `c2` after Task 4) |
| transparent clock | many | a switch that forwards PTP and adds the time each message spent inside it to the correctionField |

### Multicast, unicast and profiles

By default PTP over IPv4 sends to multicast **224.0.1.129** (and **224.0.0.107** for peer delay),
with a Time To Live (TTL) of 1: it stays on one LAN. To cross a router, a slave asks a master
directly with **unicast negotiation** (§16.1).

A **profile** fixes which options a network uses, from message rates to unicast or multicast.
Examples are the default profile in 1588 itself, the ITU-T telecom profiles such as G.8265.1 and
G.8275.1, and the power-industry and audio-video ones.

## Part 1 — Measuring the offset

### Why NTP isn't enough

NTP's sums are fine. Its trouble is where a software NTP client takes the timestamps: in a program, after the
packet has waited in queues and the operating system. Each wait adds an unknown delay, and the
answer is only as good as the guess that both directions waited equally.

PTP keeps NTP's idea and fixes the timestamps. Ideally the network card stamps each packet as it
crosses the wire (**hardware timestamping**), so queues in software don't count. And because the
grandmaster sends to the slaves (not the other way round, as in NTP), one master can serve a
whole LAN with one stream of messages.

PTP was written for measurement and control systems, where a few machines on a local network must
agree to within a microsecond (see Introduction).

### Four messages, four timestamps

A **grandmaster** is the clock everyone follows. A clock that follows it is a **slave**. (The IEEE
1588g-2022 amendment added "time transmitter" and "time receiver" as alternative terms;
linuxptp's logs still say master and slave.)

```mermaid
sequenceDiagram
  participant G as gm (master)
  participant C as c1 (slave)
  G->>C: Sync (sent at t1)
  Note over C: t2: Sync arrives
  G->>C: Follow_Up: "it left at t1"
  Note over C: t3: Delay_Req leaves
  C->>G: Delay_Req
  G->>C: Delay_Resp: "it arrived at t4"
```

Why two messages for t1? Not every master can put an accurate departure time into the Sync
as it leaves, so a **two-step** clock sends it afterwards in the **Follow_Up**, as soon as possible
after the Sync (IEEE 1588-2008 §9.5.10; [Wikipedia](https://en.wikipedia.org/wiki/Precision_Time_Protocol)). The slave then has four times, two on each clock:

- path delay = ((t2 − t1) + (t4 − t3)) / 2
- offset = ((t2 − t1) − (t4 − t3)) / 2, the slave's time minus the master's

A worked example: t1 = 100.000000, t2 = 100.000060, t3 = 100.000500, t4 = 100.000460 seconds.
Then t2 − t1 = +60 µs and t4 − t3 = −40 µs, so the delay is 10 µs and the offset is +50 µs: the
slave is 50 µs ahead. The sums only work if the trip takes as long each way.

```show
title: The worked example, message by message
text: "Simulated with the worked example's textbook numbers above, not a measurement. The card after this one shows the same messages in a real run."
tables:
  "c1: timestamps":
    columns: [stamp, value (s), taken by]
    rows: []
simulate:
  - caption: "gm sends Sync to 224.0.1.129, UDP port 319, and notes when it left: t1. c1 stamps its arrival: t2 = 100.000060."
    send:
      - path: [gm, sw1, c1]
        label: "Sync"
        color: "#1c7ed6"
        pdu: {proto: PTP Sync, Destination IP: 224.0.1.129, Dest port: "319", Two-step: "true", Domain: "0"}
        tag: [Dest port, Two-step]
    tables: {"c1: timestamps": {set: [[t2, "100.000060", c1]]}}
  - caption: "Two-step: gm couldn't write t1 into the Sync as it left, so the Follow_Up, on port 320, carries it: t1 = 100.000000."
    send:
      - path: [gm, sw1, c1]
        label: "Follow_Up (t1)"
        color: "#1c7ed6"
        pdu: {proto: PTP Follow_Up, Dest port: "320", preciseOrigin: "100.000000 (t1)"}
        new: [preciseOrigin]
    tables: {"c1: timestamps": {set: [[t1, "100.000000", gm]]}}
  - caption: "c1 sends Delay_Req and stamps its departure: t3 = 100.000500. gm stamps its arrival t4 = 100.000460 and returns it in Delay_Resp."
    send:
      - {path: [c1, sw1, gm], label: "Delay_Req (t3)", color: "#e8590c"}
      - path: [gm, sw1, c1]
        label: "Delay_Resp (t4)"
        color: "#c2255c"
        at: 1.0
        pdu: {proto: PTP Delay_Resp, Dest port: "320", receiveTimestamp: "100.000460 (t4)"}
    tables: {"c1: timestamps": {set: [[t3, "100.000500", c1], [t4, "100.000460", gm]]}}
  - caption: "t2 − t1 = +60 µs, t4 − t3 = −40 µs. Delay = (60 − 40) ÷ 2 = 10 µs. Offset = (60 + 40) ÷ 2 = +50 µs: c1 is 50 µs ahead, and steers back."
    tables: {"c1: timestamps": {set: [[result, "delay 10 µs · offset +50 µs", "-"]]}}
```

```show
title: The same messages in a real run
text: "tcpdump on c1's eth1 while gm leads site 1, in a run of this lab. Times are from gm's Announce."
simplifies: "A few of the 14 seconds captured. tcpdump 4.99 didn't decode these PTP packets, so each type is read from its port and length (Sync 44 bytes on 319, Follow_Up 44 on 320, Delay_Resp 54, Announce 64). gm2's own Delay_Reqs are left out."
scene:
  type: ladder
  from: "services-ptp, tcpdump on c1 eth1 and pmc CURRENT_DATA_SET on c1"
  parties: [{gm: "gm (grandmaster)"}, {c1: "c1 (follows gm)"}]
simulate:
  - caption: "gm says who it is to 224.0.1.129, port 320: an Announce every 2 s (+0, +2.000, +4.001). c1 reads it and follows gm."
    send: [{from: gm, to: c1, label: "I lead: priority1 100 (Announce)", time: "+0 s", pdu: {proto: PTP Announce, Source IP: 192.168.1.10, Destination IP: 224.0.1.129, Dest port: "320"}, tag: [Dest port]}]
  - caption: "Once a second gm sends a Sync on port 319 (event: timestamped by both sides), then 49 µs later the Follow_Up on port 320 carrying when the Sync really left: t1."
    send:
      - {from: gm, to: c1, label: "Sync (c1 notes t2)", time: "+1.039608 s", pdu: {proto: PTP Sync, Source IP: 192.168.1.10, Dest port: "319"}, tag: [Dest port]}
      - {from: gm, to: c1, label: "Follow_Up: here is t1", time: "+1.039657 s", at: 0.6}
  - caption: "c1 sends its own Delay_Req (it notes t3), and gm answers 236 µs later with when it arrived: t4."
    send:
      - {from: c1, to: gm, label: "Delay_Req (c1 notes t3)", time: "+7.375729 s", pdu: {proto: PTP Delay_Req, Source IP: 192.168.1.12, Dest port: "319"}}
      - {from: gm, to: c1, label: "Delay_Resp: here is t4", time: "+7.375965 s", at: 0.6}
  - caption: "From the four timestamps c1 works out what pmc prints: meanPathDelay 21698 ns (about 22 µs one way, through the container's software switch) and offsetFromMaster −3823 ns."
    mark: {c1: {text: "delay 21.7 µs", tone: info}}
```

```show
title: One PTP exchange, end to end
text: "Simulated. Sync and Follow_Up go to every clock on the LAN; the slave's Delay_Req and the answer complete the four timestamps."
simulate:
  - caption: "gm sends one Sync to the multicast group 224.0.1.129, and sw1 delivers a copy to every clock on the LAN, c1 and gm2 alike. Each stamps its own arrival time t2."
    send:
      - {path: [gm, sw1, c1], label: "Sync · t1", color: "#1c7ed6", pdu: {proto: PTP Sync, Source IP: "192.168.1.10", Destination IP: "224.0.1.129", Dest port: "319"}, tag: [Destination IP, Dest port]}
      - {path: [gm, sw1, gm2], label: "Sync · t1", color: "#1c7ed6"}
  - caption: "The Follow_Up, on port 320, tells every listener the same t1. One stream of messages serves the whole LAN."
    send:
      - {path: [gm, sw1, c1], label: "Follow_Up (t1)", color: "#1c7ed6", pdu: {proto: PTP Follow_Up, Destination IP: "224.0.1.129", Dest port: "320", preciseOrigin: t1}, tag: [preciseOrigin]}
      - {path: [gm, sw1, gm2], label: "Follow_Up (t1)", color: "#1c7ed6"}
  - caption: "Only the slave measures the path back. c1 sends Delay_Req and stamps t3; gm stamps its arrival t4 and returns it in Delay_Resp. c1 now has all four timestamps."
    send:
      - {path: [c1, sw1, gm], label: "Delay_Req · t3", color: "#e8590c", pdu: {proto: PTP Delay_Req, Source IP: "192.168.1.12", Dest port: "319"}, tag: [Dest port]}
      - {path: [gm, sw1, c1], label: "Delay_Resp (t4)", color: "#c2255c", at: 1.2, pdu: {proto: PTP Delay_Resp, Dest port: "320", receiveTimestamp: t4}, tag: [receiveTimestamp]}
```

**Predict:** c1 and gm share one Linux clock, so the true offset is zero. Will `ptp4l` on c1
report zero?

**Task 1.** On `c1`, run PTP as a slave on eth1 with software timestamps, using the defaults:
multicast, end-to-end delay, domain 0.

```bash on:c1
cat > /etc/ptp/c1.cfg <<'CFG'
[global]
time_stamping       software
clientOnly          1
[eth1]
CFG
ptp-run /etc/ptp/c1.cfg
```

```show
title: PTP on the wire
text: "Live on c1 eth1, after Task 1. Event messages on udp 319, general messages on udp 320."
live:
  link: c1:eth1
  filter: udp port 319 or udp port 320
```

Watch it settle, then ask `ptp4l` what it measured (or run **c1: offset and path delay, live**
and **c1: who is my grandmaster?** in **Tests**):

```bash on:c1
tail -n 6 /var/log/ptp4l.log
pmc -u -b 0 'GET CURRENT_DATA_SET'
```

```text
ptp4l[36393.399]: port 1 (eth1): LISTENING to UNCALIBRATED on RS_SLAVE
ptp4l[36393.404]: port 1 (eth1): UNCALIBRATED to SLAVE on MASTER_CLOCK_SELECTED
ptp4l[36395.407]: master offset     -12548 s2 freq   -2706 path delay     18009
ptp4l[36397.408]: master offset     -10254 s2 freq    +855 path delay     17425
```

<details class="deeper"><summary>Going deeper: reading a ptp4l log line, and the servo</summary>

`master offset -12548 s2 freq -2706 path delay 18009` packs four numbers from one Sync:

| Field | Meaning |
|---|---|
| `master offset -12548` | this clock minus the master, in nanoseconds: 12.5 µs behind |
| `s2` | the servo's state: `s0` unlocked (still measuring the frequency), `s1` the clock was stepped once, `s2` locked and being slewed |
| `freq -2706` | the frequency correction applied, in parts per billion: the clock is being run 2.7 ppm slower |
| `path delay 18009` | the mean path delay just measured, in nanoseconds |

The servo is a **proportional-integral controller**. Each Sync, it applies a frequency change
proportional to the offset (to close the gap now) plus a share of the accumulated offset (to cancel
the crystal's steady frequency error). On a healthy hardware-timestamped slave the offset settles
close to zero and the frequency stays almost constant. A frequency that keeps wandering points at
temperature changes or a noisy path.

Two settings make ptp4l step the clock instead of steering it. At start-up, `first_step_threshold`
(20 µs) controls the first step. After that, an offset above `step_threshold` is stepped, but that
setting is off by default in ptp4l.

In this lab the frequency number moves because the "clock" is free-running and the noise is
software timestamping; on real hardware it's the one number that tells you how good your
oscillator is.

</details>

### What happened

c1's port listened, heard gm's Announce messages, and became a slave. The `master offset` and
`path delay` are in nanoseconds: offsets from under a microsecond up to tens of microseconds, and a
delay of tens of microseconds, changing from line to line. In our runs the offsets reached about
50 µs and the delays ran from about 15 to 55 µs; a busier host gives bigger
numbers.

Neither is real. With software timestamps, each stamp is taken in the kernel, after a
variable wait, and the "error" you see is that wait. On hardware-timestamped cards the same
numbers shrink to the sub-microsecond range that Eidson describes (see Introduction).

### What if one direction is slower?

Press **What if: delay sw1 → c1 by 4 ms, one way only** in **Tests**, wait ten seconds, and read
c1's log again. Then press **What if: remove the delay**.

The path delay jumped to about 2,000,000 ns and the offset to about +2,000,000 ns. Sync now
takes 4 ms longer to arrive, but Delay_Req doesn't. PTP can't tell an asymmetric path from a
wrong clock, so it splits the difference: half the asymmetry becomes clock error. That's why
precise networks have every hop take part in PTP (Part 4).

```show
title: 4 ms one way only
text: "Simulated. The what-if delays sw1 → c1 by 4 ms; nothing else changes, and the clocks still agree."
simulate:
  - caption: "Sync takes about 4 ms longer to reach c1, so t2 − t1 grows by 4 ms."
    send:
      - {path: [gm, sw1, c1], label: "Sync +4 ms", color: "#c92a2a", speed: 0.4}
  - caption: "Delay_Req goes c1 → gm on the normal path; t4 − t3 doesn't change."
    send:
      - {path: [c1, sw1, gm], label: "Delay_Req", color: "#e8590c"}
  - caption: "c1 computes a path delay of about 2 ms (the average) and an offset of about +2 ms: half the asymmetry becomes clock error, and c1 steers its clock 2 ms the wrong way."
    ports: {c1:eth1: {text: "offset ≈ +2 ms", tone: bad}}
```

```quiz
question: "c1 and gm share one Linux clock, yet ptp4l reports offsets of tens of microseconds. Why?"
choices:
  - text: "Software timestamps are taken in the kernel after a variable wait, and that wait shows up as error"
    correct: true
    why: "The true offset is zero. Hardware timestamps, taken as the packet crosses the wire, bring this below a microsecond."
  - text: "gm's clock really is that far off"
    why: "They're the same clock; nothing can be off between them."
  - text: "PTP can only reach tens of microseconds"
    why: "With hardware timestamping and PTP-aware switches, PTP gets below a microsecond."
```

```quiz
question: "Why does a two-step master send a Follow_Up after each Sync?"
choices:
  - text: "It can't write the Sync's exact departure time into the Sync while it's leaving, so it sends t1 afterwards"
    correct: true
    why: "A one-step clock stamps the Sync on the way out in hardware; a two-step clock reports it in the Follow_Up."
  - text: "To repeat the Sync in case it was lost"
    why: "The Follow_Up carries t1, not a copy of the Sync."
  - text: "To carry t4 to the slave"
    why: "t4 comes in the Delay_Resp, after the slave's Delay_Req."
```

```quiz
question: "Sync takes 4 ms longer than Delay_Req. What does c1 conclude?"
choices:
  - text: "That it's about 2 ms ahead, and it moves its clock wrong by that much"
    correct: true
    why: "PTP assumes equal halves, so half the 4 ms asymmetry becomes offset error. No endpoint can see it."
  - text: "That the path is asymmetric, and it corrects for it"
    why: "Endpoints can't measure asymmetry; that's why precise networks put PTP in every hop."
  - text: "Nothing: path delay absorbs it"
    why: "Path delay absorbs only the average; the difference lands in the offset."
```

## Part 2 — Choosing the grandmaster: BMCA

### The problem

Two clocks on site 1 could lead. If both did, the slaves would follow whichever they heard last.
Instead, every PTP clock runs the **BMCA** on the same data, so they all reach the same answer
with no election messages (IEEE 1588-2008, clause 9).

### How clocks compare

Each master sends an **Announce** every 2 seconds describing its grandmaster. A clock compares
two Announces field by field, and the first difference decides:

| Order | Field | Lower wins | gm | gm2 |
|---|---|---|---|---|
| 1 | priority1 | set by the operator | 100 | 128 |
| 2 | clockClass | how good its source is: 6 = locked to the Global Positioning System (GPS), 248 = default | 248 | 248 |
| 3 | clockAccuracy | 0x21 = within 100 ns; 0xfe = unknown | 0xfe | 0xfe |
| 4 | offsetScaledLogVariance | how stable it is | 0xffff | 0xffff |
| 5 | priority2 | a second operator tie-break | 128 | 128 |
| 6 | clockIdentity | from the Media Access Control (MAC) address, a last tie-break | … | … |

It's like choosing a team captain by a fixed list of rules, "most experience first, then
seniority, then alphabetical", so everyone who reads the list picks the same person.

```bash on:gm2
pmc -u -b 0 'GET DEFAULT_DATA_SET'
```

```show
title: BMCA when gm2 lowers its priority1
text: "Task 2 in a run of this lab: what pmc printed for the clocks, and c1's ptp4l log when gm2's priority1 went from 128 to 90."
simplifies: "Clock identities shortened to their last six digits; pmc's other fields are equal for both clocks (clockClass 248, accuracy 0xfe, priority2 128) and left out. Log times are ptp4l's seconds since its start."
scene:
  type: table
  from: "services-ptp, pmc GET DEFAULT_DATA_SET / PORT_DATA_SET and c1's /var/log/ptp4l.log"
tables:
  "site 1 clocks":
    columns: [clock, priority1, clockClass, port 1 state]
    rows:
      - ["gm (…01088c)", "100", "248", MASTER]
      - ["gm2 (…0bc9bd)", "128", "248", SLAVE]
  "c1: following":
    columns: [item, value]
    rows:
      - [grandmaster, "…01088c (gm)"]
      - [stepsRemoved, "1"]
simulate:
  - caption: "Before: gm and gm2 tie on clockClass, so the BMCA decides at the first field, priority1: 100 beats 128. gm leads; gm2 and c1 follow it."
    mark: {"site 1 clocks": {"gm (…01088c)": ok}}
  - caption: "The operator sets gm2's priority1 to 90. c1's log at 48065.962: new foreign master …0bc9bd. gm2 now announces itself as a candidate."
    tables: {"site 1 clocks": {set: [["gm2 (…0bc9bd)", "90", "248", SLAVE]]}}
    mark: {"site 1 clocks": {"gm2 (…0bc9bd)": info}}
  - caption: "gm compares too and gives way first (48068.965: MASTER to UNCALIBRATED, then SLAVE). gm2's port 1 becomes MASTER."
    tables: {"site 1 clocks": {set: [["gm (…01088c)", "100", "248", SLAVE], ["gm2 (…0bc9bd)", "90", "248", MASTER]]}}
    mark: {"site 1 clocks": {"gm2 (…0bc9bd)": ok, "gm (…01088c)": muted}}
  - caption: "c1 switches 4.0 s after it first heard gm2 (48069.964: selected best master …0bc9bd). Nobody voted; each clock ran the same comparison on the Announces it heard."
    tables: {"c1: following": {set: [[grandmaster, "…0bc9bd (gm2)"]]}}
    mark: {"c1: following": {grandmaster: ok}}
```

**Predict:** you're about to set gm2's priority1 to 90. How long until c1 follows gm2, and what
does gm do?

**Task 2.** Make `gm2` the grandmaster for maintenance on `gm`: give it priority1 90. A
management message changes the running clock; change the config too, so it survives a restart.

```bash on:gm2
pmc -u -b 0 'SET PRIORITY1 90'
sed -i 's/^priority1 .*/priority1           90/' /etc/ptp/gm2.cfg
```

```bash on:c1
pmc -u -b 0 'GET PARENT_DATA_SET'
```

```vendors
junos:
  cmd: show ptp clock
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.1/topics/reference/command-summary/show-ptp-clock.html
```

Ask every clock on the LAN at once, over the network, with **site 1: every clock's port state**
in **Tests**.

### What happened

Within one Announce interval, c1's `grandmasterPriority1` became 90 and `grandmasterIdentity`
changed to gm2's clock identity. gm's port on the LAN turned `SLAVE`: a clock that loses the BMCA
follows the winner. gm's second port, toward r1, stays `MASTER`, which you'll use next.

**What if the grandmaster dies?** Stop it with `kill $(pidof ptp4l)` on `gm2` and watch c1's log.
After three missed Announces (`announceReceiptTimeout` 3, 6 seconds), c1 logs
`ANNOUNCE_RECEIPT_TIMEOUT_EXPIRES`, reruns the BMCA, and follows gm. Start gm2 again with
`ptp-run /etc/ptp/gm2.cfg`: it wins back the role at its first Announce.

```show
title: The grandmaster goes silent
text: "Simulated, after Task 2. gm2 is grandmaster with priority1 90; gm (100) follows it. Then ptp4l on gm2 is killed."
tables:
  "c1: Announces heard":
    columns: [from, priority1, state]
    rows:
      - [gm2, "90", grandmaster]
      - [gm, "100", following gm2]
simulate:
  - caption: "gm2 sends Announces every 2 seconds. Every clock's BMCA ranks it first."
    send:
      - path: [gm2, sw1, c1]
        label: "Announce · p1 90"
        color: "#1c7ed6"
        pdu: {proto: PTP Announce, grandmasterPrio1: "90", clockClass: "248", stepsRemoved: "0"}
        tag: [grandmasterPrio1]
  - caption: "gm2 stops. c1 hears nothing for three Announce intervals: announceReceiptTimeout 3, 6 seconds."
    links: {gm2:eth1: down}
    tables: {"c1: Announces heard": {set: [[gm2, "90", silent]]}}
  - caption: "ANNOUNCE_RECEIPT_TIMEOUT_EXPIRES: c1 and gm rerun the BMCA without gm2. gm, priority1 100, is now best; its port turns MASTER and c1 follows it."
    tables: {"c1: Announces heard": {del: [gm2], set: [[gm, "100", grandmaster]]}}
    send:
      - {path: [gm, sw1, c1], label: "Announce · p1 100", color: "#2b8a3e"}
      - {path: [gm, sw1, c1], label: "Sync", color: "#2b8a3e", at: 0.8}
```

```quiz
question: "gm has priority1 100, gm2 128. You set gm2 to 90. Who leads the LAN, and what does gm do?"
choices:
  - text: "gm2 leads, and gm's LAN port turns SLAVE: a clock that loses the BMCA follows the winner"
    correct: true
    why: "priority1 is compared first and lower wins: 90 beats 100. No vote, no messages but Announces."
  - text: "gm keeps leading until it's restarted"
    why: "There's no incumbency; every clock reruns the comparison on every Announce."
  - text: "Both lead, and the slaves pick the nearer one"
    why: "Every clock runs the same BMCA on the same data, so they all pick gm2."
```

```quiz
question: "Two clocks tie on priority1 and clockClass, but one has clockAccuracy 0x21 and the other 0xfe. Which wins?"
choices:
  - text: "The one with 0x21: the first field that differs decides, and lower wins"
    correct: true
    why: "0x21 means within 100 ns; 0xfe means unknown."
  - text: "The one with 0xfe, because higher wins"
    why: "Every BMCA field is lower-is-better."
  - text: "Neither until clockIdentity breaks the tie"
    why: "clockIdentity is last; clockAccuracy already differs."
```

<details class="deeper"><summary>Going deeper: clockClass, holdover and the telecom BMCA</summary>

`clockClass` tells the network what the grandmaster's time is worth right now. The values you'll
meet (IEEE 1588-2008 and ITU-T G.8275.1):

| clockClass | Meaning |
|---|---|
| 6 | locked to a primary reference, such as GPS |
| 7 | was locked, now in **holdover** within specification |
| 135, 165 | a boundary clock in holdover, within (135) or beyond (165) specification (telecom profiles) |
| 140, 150, 160 | a grandmaster in holdover, out of specification (telecom profiles) |
| 248 | default: no claim about its source |
| 255 | slave-only: never becomes master |

**Holdover** is a clock running on its own oscillator after losing its reference. A good one (an
oven-controlled crystal or a rubidium clock) stays within specification far longer than a cheap
one. Moving from class 6 to 7 lets slaves keep following a clock that is still good, instead of
all jumping to a worse one the moment an antenna cable is cut.

Telecom networks replace the default BMCA with the **alternate BMCA** of G.8275.1. It ignores
priority1 (fixed at 128) and compares clockClass, accuracy, variance and priority2 as before, then
a per-port **localPriority** set by the operator, and then, for grandmasters of clockClass 127 or
better, `stepsRemoved`, so among equally good locked grandmasters the nearest one wins. (For clockClass above
127, the grandmaster identity decides first.) Each port can also be marked "never slave" (`masterOnly`), so time can't flow backward into
the core.

</details>

## Part 3 — Beyond the LAN: unicast negotiation

### Why multicast stops at the router

PTP over IPv4 multicast uses two group addresses: **224.0.1.129** for everything, and
**224.0.0.107** for peer delay (Part 4). Linuxptp sends them with a Time To Live (TTL) of 1, and
r1 doesn't route multicast anyway. So site 2 hears nothing, which you can check:

```bash on:c2
timeout 5 tcpdump -lni eth1 udp port 319 or udp port 320
```

```show
title: Site 2 hears nothing
text: "Simulated, before Task 3. gm's multicast reaches every clock on site 1 and stops at r1."
simulate:
  - caption: "gm's Announce and Sync go to 224.0.1.129 with a Time To Live of 1. sw1 delivers them to every clock on site 1."
    send:
      - path: [gm, sw1, c1]
        label: "Sync (multicast)"
        color: "#1c7ed6"
        pdu: {proto: PTP Sync, Destination IP: 224.0.1.129, TTL: "1"}
        tag: [Destination IP, TTL]
  - caption: "The copy that reaches r1 can't be routed: its TTL is 1, and r1 doesn't route multicast anyway. c2's tcpdump stays empty."
    send:
      - {path: [gm, sw1, r1], label: "Sync (multicast)", color: "#c92a2a", drop: "TTL 1, not routed"}
```

A slave behind a router has to ask a master by its address. Telecom networks do this with the
ITU-T profile in G.8265.1 (IEEE 1588-2008 §16.1):

1. The slave sends a **Signaling** message with `REQUEST_UNICAST_TRANSMISSION`, for Announce, then
   Sync, then Delay_Resp, each for a duration.
2. The master answers `GRANT_UNICAST_TRANSMISSION`.
3. The master streams to that one address until the grant expires.

The slave's **unicast master table** lists who to ask.

<details class="deeper"><summary>Going deeper: what a unicast grant contains</summary>

Each request is a Signaling message carrying a `REQUEST_UNICAST_TRANSMISSION` type-length-value
(TLV) field with three things: which message type it wants (Announce, Sync or Delay_Resp), the rate
as a log2 interval (`logInterMessagePeriod`, `0` = one a second, `-4` = sixteen a second) and a
**duration** in seconds. The master answers with `GRANT_UNICAST_TRANSMISSION` echoing what it
agreed to, possibly a lower rate, or a duration of 0, which linuxptp treats as a rejection (unicast_client.c). The slave renews each grant
before it expires; a master that reboots simply stops sending, and the slave asks again.

The order matters. The slave asks only for Announce first, from every master in its table, runs the
BMCA on the answers, and asks for Sync and Delay_Resp only from the winner. `logQueryInterval 2`
in Task 3's table sets how often it queries (every 4 seconds) until it gets a grant.

A master has a limit on how many grants it can serve, which is the real scaling cost: a grandmaster
sending 16 Syncs a second to 500 base stations is 8,000 unicast Syncs a second, plus Follow_Ups and
Delay_Resps.

</details>

```show
title: Unicast negotiation
text: "Task 3 in a run of this lab: tcpdump on c2's eth1. c2 is behind r1, so it asks gm (192.168.4.10) for messages by address."
simplifies: "16 seconds of capture; tcpdump 4.99 didn't decode PTP, so types and TLVs were read from the bytes. The grants for Sync and Delay_Resp came before the capture started and aren't shown."
scene:
  type: ladder
  from: "services-ptp, tcpdump -xx on c2 eth1 and pmc on c2 after Task 3"
  parties: [{c2: "c2 (192.168.2.10)"}, {gm: "gm (192.168.4.10)"}]
simulate:
  - caption: "c2 sends a Signaling message to gm's address, through r1 like any other packet. Its TLV, REQUEST_UNICAST_TRANSMISSION, asks for Announce messages for 3600 s."
    send: [{from: c2, to: gm, label: "send me Announces, 3600 s?", time: "+0 s", pdu: {proto: PTP Signaling, Destination IP: 192.168.4.10, Dest port: "320", TLV: REQUEST_UNICAST_TRANSMISSION, Message: Announce, Duration: 3600 s}, tag: [TLV, Duration]}]
  - caption: "0.3 ms later gm grants it (GRANT_UNICAST_TRANSMISSION, 3600 s), and 10 ms after that the first Announce arrives at c2's own address. They keep coming every 2 s."
    send:
      - {from: gm, to: c2, label: "granted, 3600 s", time: "+0.3 ms", pdu: {proto: PTP Signaling, TLV: GRANT_UNICAST_TRANSMISSION, Message: Announce, Duration: 3600 s}, tag: [TLV]}
      - {from: gm, to: c2, label: "Announce, to c2 alone", time: "+10.5 ms", at: 0.6}
  - caption: "c2 measures the path the same way as on the LAN: its Delay_Req goes to gm's address on port 319, and gm answers Delay_Resp 0.4 ms later."
    send:
      - {from: c2, to: gm, label: "Delay_Req", time: "+4.748 s", pdu: {proto: PTP Delay_Req, Destination IP: 192.168.4.10, Dest port: "319"}, tag: [Destination IP]}
      - {from: gm, to: c2, label: "Delay_Resp", time: "+4.748 s", at: 0.6}
  - caption: "pmc on c2: portState SLAVE, stepsRemoved 2, grandmaster …0bc9bd (gm2, after Task 2). gm passes gm2's time on from its second port, as a boundary clock."
    mark: {c2: {text: "SLAVE · 2 steps from gm2", tone: ok}}
```

**Predict:** gm is now a slave of gm2 on the LAN. When c2 asks gm for time, whose time will c2
follow, and what will `stepsRemoved` say?

**Task 3.** On `c2`, follow `gm` over unicast: list gm's address on r1's side, `192.168.4.10`, in
a unicast master table and use it on eth1.

```bash on:c2
cat > /etc/ptp/c2.cfg <<'CFG'
[global]
time_stamping       software
clientOnly          1
[unicast_master_table]
table_id            1
logQueryInterval    2
UDPv4               192.168.4.10
[eth1]
unicast_master_table 1
CFG
ptp-run /etc/ptp/c2.cfg
```

```show
title: Unicast PTP through r1
text: "Live on r1 eth2, after Task 3. Every message has a unicast address: 192.168.4.10 ↔ 192.168.2.10."
live:
  link: r1:eth2
  filter: udp port 319 or udp port 320
```

Read c2's state (the **c2: port states and the unicast messages** test in **Tests** also shows a
few seconds of the unicast messages):

```bash on:c2
pmc -u -b 0 'GET PORT_DATA_SET' 'GET PARENT_DATA_SET' 'GET CURRENT_DATA_SET'
```

```vendors
junos:
  cmd: show ptp port
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/reference/command-summary/show-ptp-port.html
```

### What happened

c2's port went `SLAVE`, its parent is gm's port 2, and its grandmaster is gm2 with
`stepsRemoved 2`. gm takes gm2's time on one port and passes it on from the other: it's already a
**boundary clock**, the idea of Part 4. Every message crossed r1 as ordinary routed UDP. r1 added
its own queueing delay to each one, which PTP can't see.

```show
title: Whose time c2 follows
text: "Simulated, after Task 3. c2 asks gm by unicast; gm is itself following gm2 on the LAN."
simulate:
  - caption: "gm2 is grandmaster on site 1. gm's LAN port (eth1) is a slave of it: stepsRemoved 1."
    send:
      - path: [gm2, sw1, gm]
        label: "Sync (multicast)"
        color: "#1c7ed6"
        pdu: {proto: PTP Sync, Source IP: 192.168.1.11, Destination IP: 224.0.1.129}
    ports: {gm:eth1: {text: SLAVE, tone: info}}
  - caption: "gm's port 2 (eth2, 192.168.4.10) is a master. It sends c2 unicast Syncs through r1 carrying gm2's time."
    ports: {gm:eth2: {text: MASTER, tone: ok}}
    send:
      - path: [gm, r1, c2]
        label: "Sync (unicast)"
        color: "#2b8a3e"
        pdu: {proto: PTP Sync, Source IP: 192.168.4.10, Destination IP: 192.168.2.10, Grandmaster: gm2}
        tag: [Destination IP, Grandmaster]
  - caption: "c2's parent is gm port 2, its grandmaster gm2, stepsRemoved 2. r1 forwarded every message as ordinary UDP and added queueing PTP can't see."
    ports: {c2:eth1: {text: "SLAVE · 2 steps", tone: ok}}
```

```quiz
question: "Why does c2 hear no PTP at all before Task 3?"
choices:
  - text: "PTP multicast goes to 224.0.1.129 with TTL 1, and r1 doesn't route multicast"
    correct: true
    why: "Multicast stays on site 1's LAN. A slave behind a router must ask a master by unicast."
  - text: "c2 isn't running ptp4l"
    why: "Even with ptp4l running, no multicast reaches site 2; tcpdump on c2 shows nothing at all."
  - text: "r1 filters UDP ports 319 and 320"
    why: "r1 forwards unicast PTP fine after Task 3; the issue is multicast."
```

```quiz
question: "c2 follows gm by unicast while gm follows gm2 on the LAN. What is c2's grandmaster?"
choices:
  - text: "gm2, with stepsRemoved 2: gm passes gm2's time on, acting as a boundary clock"
    correct: true
    why: "gm is a slave on one port and a master on the other, so c2 gets gm2's time through it."
  - text: "gm, because c2 asked gm"
    why: "gm is c2's parent, not its grandmaster; the grandmaster is the clock at the top."
  - text: "r1, because every message crossed it"
    why: "r1 only routes the UDP packets; it doesn't take part in PTP."
```

```quiz
question: "In unicast negotiation, what does the master's GRANT_UNICAST_TRANSMISSION do?"
choices:
  - text: "Agrees to stream one kind of message (Announce, Sync or Delay_Resp) to that one address for a set duration"
    correct: true
    why: "The slave asks for each kind separately; when the grant expires, it must ask again."
  - text: "Makes the slave the grandmaster"
    why: "The BMCA chooses grandmasters; a grant only sets up delivery."
  - text: "Turns on multicast routing in r1"
    why: "Unicast PTP needs no multicast; every message is addressed to one clock."
```

## Part 4 — Delay per link, and clocks in the path

### Whole path or one link at a time

So far, each slave measured the whole path to the master: **end-to-end (E2E)** delay. If the path
changes, the old measurement is wrong until the next Delay_Req.

**Peer-to-peer** delay (`P2P` in the config) measures each link separately. Every port sends
**Pdelay_Req** to its neighbor on 224.0.0.107. The neighbor answers **Pdelay_Resp** (and
Pdelay_Resp_Follow_Up for the exact time). A slave then adds up the links (IEEE 1588-2008, clause 11).
Peer delay only works when every device on the link understands the peer mechanism ([Meinberg](https://blog.meinbergglobal.com/2013/09/19/end-end-versus-peer-peer/)).

224.0.0.107 is in the Local Network Control Block, which is not forwarded off the link ([RFC 5771 §4](https://www.rfc-editor.org/rfc/rfc5771.html#section-4)), and on a segment with several clocks one request gets several answers, a case the mechanism can't sort out.

```show
title: End-to-end versus peer delay
text: "Simulated. c3 measures its delay to the clock above it two ways."
simulate:
  - caption: "End-to-end: a slave's Delay_Req travels the whole path to its master, through every switch and router, picking up each one's queueing."
    send:
      - {path: [c3, c2, r1, gm], label: "Delay_Req (E2E)", color: "#e8590c"}
  - caption: "Peer delay: c3 sends Pdelay_Req to 224.0.0.107 on its own cable only. The next device must answer; it's never forwarded."
    send:
      - path: [c3, c2]
        label: "Pdelay_Req"
        color: "#1c7ed6"
        pdu: {proto: PTP Pdelay_Req, Destination IP: 224.0.0.107, Dest port: "319"}
        tag: [Destination IP]
  - caption: "c2 answers with Pdelay_Resp (and Pdelay_Resp_Follow_Up for the exact time). c3 now knows this one link's delay; a slave adds the links up."
    send:
      - path: [c2, c3]
        label: "Pdelay_Resp"
        color: "#2b8a3e"
        pdu: {proto: PTP Pdelay_Resp, Destination IP: 224.0.0.107, requestReceipt: t2 at c2}
      - {path: [c2, c3], label: "Pdelay_Resp_Follow_Up", color: "#2b8a3e", at: 0.8}
```

### Boundary and transparent clocks

Part 1's what-if showed the enemy: queues that differ by direction. Two kinds of switch fix it
(IEEE 1588-2008, clause 9 and clause 10):

- A **boundary clock** is a slave on one port and a master on the others. Each hop is a fresh,
  short PTP exchange, so queues behind it don't add up.
- A **transparent clock** forwards PTP messages but measures how long each one waited inside it,
  the **residence time**, and adds it to the message's **correctionField**. The slave subtracts it.

```show
title: A transparent clock in the path
text: "Simulated. linuxptp can't do this with software timestamps on this lab: the residence time would include the same unknown waits."
start:
  ports:
    sw1:eth2: {text: "TC", tone: info}
simulate:
  - caption: gm sends Sync with correctionField 0. A transparent sw1 stamps it as it arrives.
    send:
      - {path: [gm, sw1], label: "Sync · corr 0", color: "#1c7ed6"}
  - caption: The Sync waits 800 ns in sw1's queue. sw1 stamps it as it leaves and adds 800 ns to the correctionField.
    send:
      - {path: [sw1, c1], label: "Sync · corr 800 ns", color: "#1c7ed6"}
  - caption: c1 subtracts the correction, so sw1's queue no longer counts as path delay.
    ports:
      c1:eth1: {text: "−800 ns", tone: ok}
```

**Predict:** after Task 4, how many steps removed will c3 be from gm2, and who will be c3's
parent?

**Task 4.** Make `c2` a boundary clock: still a unicast slave on eth1, and a master on eth2 for
`c3` with peer-to-peer delay. A boundary clock must be allowed to lead, so `clientOnly` goes.

```bash on:c2
cat > /etc/ptp/c2.cfg <<'CFG'
[global]
time_stamping       software
[unicast_master_table]
table_id            1
logQueryInterval    2
UDPv4               192.168.4.10
[eth1]
unicast_master_table 1
[eth2]
delay_mechanism     P2P
CFG
ptp-run /etc/ptp/c2.cfg
```

```vendors
junos:
  cmd: |
    set protocols ptp clock-mode boundary
    set protocols ptp slave interface ge-0/1/0.0 unicast-mode transport ipv4
    set protocols ptp slave interface ge-0/1/0.0 unicast-mode clock-source 192.168.4.10 local-ip-address 192.168.2.10
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/time-mgmt/topics/example/example-configure-ptp.html
```

```show
title: Peer delay on the c2–c3 cable
text: "Live on c2 eth2. Pdelay_Req from both ends to 224.0.0.107, and Sync from c2 once it leads."
live:
  link: c2:eth2
  filter: udp port 319 or udp port 320
```

Read c3's state (or run **c3: parent and steps removed** in **Tests**):

```bash on:c3
pmc -u -b 0 'GET PORT_DATA_SET' 'GET PARENT_DATA_SET' 'GET CURRENT_DATA_SET'
```

### What happened

c3 had been sending Pdelay_Req since the lab started, with nobody answering. Now c2's eth2 answers.
So c3's `peerMeanPathDelay` is filled in: 1,366 ns in one run, about a microsecond, almost all of
it software timestamping on this veth link. c2's Announces arrive, and c3 goes `SLAVE`. Its parent
is c2 port 2, but its grandmaster is still gm2, `stepsRemoved 3`: gm2 → gm → c2 → c3. With peer delay, c3's `meanPathDelay` is 0, because the link
delay lives in the port data set instead.

```show
title: A chain of boundary clocks
text: "Simulated, after Task 4. Each hop is its own short PTP exchange; nobody measures the whole path."
simulate:
  - caption: "gm2 leads site 1. gm follows it on eth1 (step 1)."
    send:
      - {path: [gm2, sw1, gm], label: "Sync", color: "#1c7ed6"}
    ports: {gm:eth1: {text: "slave · 1", tone: info}}
  - caption: "gm serves c2 by unicast through r1 (step 2). c2's eth1 is a slave."
    send:
      - {path: [gm, r1, c2], label: "Sync (unicast)", color: "#1c7ed6"}
    ports: {c2:eth1: {text: "slave · 2", tone: info}}
  - caption: "c2's eth2 is now a master with peer delay. It answers c3's Pdelay_Req at last, and sends its own Announces and Syncs."
    send:
      - {path: [c3, c2], label: "Pdelay_Req", color: "#1c7ed6"}
      - {path: [c2, c3], label: "Pdelay_Resp", color: "#2b8a3e", at: 0.6}
      - path: [c2, c3]
        label: "Sync"
        color: "#2b8a3e"
        at: 1.2
        pdu: {proto: PTP Sync, Grandmaster: gm2, stepsRemoved: "3 at c3"}
    ports: {c2:eth2: {text: MASTER, tone: ok}}
  - caption: "c3 goes SLAVE: parent c2 port 2, grandmaster gm2, stepsRemoved 3."
    ports: {c3:eth1: {text: "slave · 3", tone: ok}}
```

What this lab can't show: hardware timestamping (veth links have none), transparent clocks with
real residence times, and the sub-microsecond accuracy that makes PTP worth its cost.

<details class="deeper"><summary>Going deeper: where the remaining nanoseconds go, and PTP security</summary>

With hardware timestamping and boundary clocks at every hop, the error that's left comes from the
physical layer:

- the two fibers of a pair are rarely exactly the same length;
- the transceivers' transmit and receive paths can differ;
- a wavelength-division multiplexing system can send the two directions on different colors, with
  different speeds in the glass.

A 1-meter difference in fiber length is about 5 ns of delay and 2.5 ns of offset ([Napatech](https://docs.napatech.com/r/Time-Stamping-and-Time-Synchronization/Specifying-Compensation-for-a-PTP-Delay-Asymmetry)). Once a link's asymmetry is known, you configure a correction for it (delayAsymmetry in linuxptp).

PTP 1588-2008 has no finished security protocol: its Annex K was an experimental one that was never
formalized ([RFC 7384 §1](https://www.rfc-editor.org/rfc/rfc7384.html#section-1)). So any host on the LAN can send an Announce with priority1 0
and become grandmaster. Or it can delay Sync messages one way to shift every slave's clock without
touching their content. Defenses in practice:

- filter PTP so only known grandmaster ports may send Announce;
- mark edge ports `masterOnly`;
- encrypt and authenticate links with the Media Access Control security standard (MACsec);
- monitor every slave's offset and grandmaster identity for sudden changes.

IEEE 1588-2019 adds an optional authentication TLV ([PTP security guide](https://nhimg.org/ptp-time-synchronisation-security-guide)).

</details>

```quiz
question: "Why does peer delay need every device on the link to speak PTP, while end-to-end doesn't?"
choices:
  - text: "Pdelay messages go to 224.0.0.107, which is never forwarded, so the device at the other end must answer"
    correct: true
    why: "That's why c3's Pdelay_Req went unanswered until c2's eth2 became a PTP port."
  - text: "Peer delay uses TCP, which plain switches block"
    why: "It's UDP like the rest of PTP; the issue is that nobody else answers."
  - text: "End-to-end delay is measured by the switches"
    why: "End-to-end is measured by the slave alone; switches in between just forward."
```

```quiz
question: "Why does a chain of boundary clocks keep errors from adding up?"
choices:
  - text: "Each hop is a fresh, short exchange, so a queue on one hop doesn't affect the measurement on the next"
    correct: true
    why: "c3 measures only the c2–c3 cable; r1's queues are c2's problem, not c3's."
  - text: "Boundary clocks forward Syncs faster"
    why: "A boundary clock doesn't forward Syncs at all; it ends them and sends its own."
  - text: "Boundary clocks add residence time to the correctionField"
    why: "That's a transparent clock."
```

```quiz
question: "A transparent switch holds a Sync for 800 ns. What does the slave do with that?"
choices:
  - text: "Subtracts the 800 ns the switch added to correctionField, so the queue doesn't count as path delay"
    correct: true
    why: "The switch measures its own residence time; the slave removes it from the sums."
  - text: "Adds it to its clock"
    why: "It's removed, not added; the wait isn't part of the link delay or the offset."
  - text: "Ignores it, because only boundary clocks matter"
    why: "correctionField exists exactly so slaves can use it."
```

## Implementation notes

- **One shared clock.** Every container uses the kernel clock of the virtual machine that runs the
  lab. A normal `ptp4l` slave would steer it and move time for every lab on it. The lab's `ptp4l`
  is a wrapper that removes the CAP_SYS_TIME capability and adds `free_running 1`, so `ptp4l`
  measures only. A free-running
  port reports `SLAVE` only after `SET SYNCHRONIZATION_UNCERTAIN_NP 0`, which `ptp-run` sends.
- **Software timestamps on veth.** Offsets of ±10–30 µs here are timestamp noise in the kernel,
  not clock error. linuxptp prints `foreign master not using PTP timescale` because a software
  grandmaster runs on Coordinated Universal Time (UTC), not PTP's International Atomic Time (TAI)
  timescale.
- **Why gm has its own cable to r1.** Unicast PTP through the Linux bridge sw1 gets two software
  transmit timestamps for one packet (one per veth it crosses), and `ptp4l` faults
  (`error on fda[0]`). Multicast and routed paths get one. So unicast stays off the bridge.
- **gm is a boundary clock.** It runs `ptp4l` on two ports, and a clock with more than one PTP port
  is a boundary clock by definition (an ordinary clock has exactly one). While gm wins the BMCA it's
  master on both; after Task 2 it's slave on the LAN and master toward r1.
- **Traffic** is a few PTP messages a second per clock.

## Summary

- PTP measures the same four timestamps as NTP. It gains its accuracy by taking them closer to the
  wire, ideally in the network card.
- A master sends Sync and, if it is two-step, a Follow_Up with the exact departure time. The slave
  measures the way back with Delay_Req and Delay_Resp.
- The sums assume the trip takes as long each way. Half of any difference becomes clock error: your
  4 ms delay in one direction gave a 2 ms offset.
- With software timestamps you saw offsets of tens of microseconds between nodes that share one
  clock. That is timestamp noise, not clock error.
- Every clock runs the same comparison on the same Announces, so all pick the same grandmaster with
  no election. You moved the role by lowering priority1.
- PTP multicast stays on its own network. A slave behind a router asks a master by address and gets
  a grant for a set time.
- A boundary clock is a slave on one port and a master on the others, and each hop is a fresh,
  short exchange. You built a chain of them three steps long.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Grandmaster | The clock everyone follows | Four messages, four timestamps |
| Offset | How far apart two clocks are now | Clocks, offsets and why a microsecond is hard |
| Path delay | The time a message takes to cross the network, taken as half the round trip | Clocks, offsets and why a microsecond is hard |
| Asymmetry | The difference between the two directions, half of which becomes offset error | Clocks, offsets and why a microsecond is hard |
| Hardware timestamping | The network card stamps each packet as it crosses the wire | Why NTP isn't enough |
| Two-step clock | A clock that sends the Sync's exact departure time afterwards, in a Follow_Up | Four messages, four timestamps |
| Best Master Clock Algorithm (BMCA) | The field-by-field comparison of Announces in which the first difference decides and lower wins | How clocks compare |
| Unicast negotiation | A slave asks a master by address for a stream of messages, for a set duration | Why multicast stops at the router |
| Peer-to-peer delay | Each port measures only the link to its neighbor | Whole path or one link at a time |
| Boundary clock | A slave on one port and a master on the others | Boundary and transparent clocks |
| Transparent clock | A switch that adds the time a message waited inside it to the correctionField | Boundary and transparent clocks |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check services-ptp
```

## Further consideration

1. PTP needs symmetric paths. What in a real network makes the two directions differ (a new
   fiber route, a queue, a transceiver), and how would you notice from the PTP side?
2. A GPS antenna fails and the grandmaster's clockClass changes. What should happen in the BMCA,
   and why do telecom profiles let a clock that's lost GPS keep leading for a while ("holdover")?
3. You must carry time across a provider network that doesn't support PTP. What does that cost
   you, and what would you ask the provider for?
4. PTP has almost no security in 1588-2008: anyone on the LAN can send a better Announce. What
   could an attacker do with that, and what would you deploy to stop it?

## Reference

- [IEEE 1588-2008](https://standards.ieee.org/ieee/1588/4355/): PTPv2: two-step Sync and Follow_Up (§9.5.10), BMCA (clause 9), boundary and transparent clocks (clauses 9 and 10), delay mechanisms (clause 11), unicast negotiation (§16.1) (all Parts). Clause list: [IEEE 802.1 overview of IEEE 1588 version 2, 2008](https://www.ieee802.org/1/files/public/docs2008/as-garner-1588v2-summary-0908.pdf)
- [ITU-T G.8265.1](https://www.itu.int/rec/T-REC-G.8265.1): the telecom profile with unicast negotiation (Part 3)
- IEEE 1588g-2022, an amendment to IEEE 1588-2019: adds "time transmitter" and "time receiver" as alternative terms (Part 1)
- [ITU-T G.8271](https://www.itu.int/rec/T-REC-G.8271): time and phase requirements for mobile networks; the ±1.5 µs figure is the time-division radio requirement (Scenario)
- [RFC 5905 §8](https://www.rfc-editor.org/rfc/rfc5905.html#section-8): NTP's offset and delay, for comparison (Part 1)
- [IANA multicast addresses](https://www.iana.org/assignments/multicast-addresses/multicast-addresses.xhtml): 224.0.1.129 (PTP primary) and 224.0.0.107 (PTP peer delay) (Part 3)
- [linuxptp ptp4l documentation, ptp4l(8)](https://linuxptp.nwtime.org/documentation/ptp4l/): `clientOnly`, `delay_mechanism`, `unicast_master_table`, `unicast_listen`, `udp_ttl`, `free_running`, the default intervals and addresses (all Parts); `step_threshold` (default 0.0) and `first_step_threshold` (20 µs) (Part 1 fold)
- [linuxptp pmc documentation](https://linuxptp.nwtime.org/documentation/pmc/): management messages, GET and SET (Parts 1–4)
- [ITU-T G.8275.1](https://www.itu.int/rec/T-REC-G.8275.1): the full-timing-support profile, the alternate BMCA and clockClass values (Part 2)
- [Junos: PTP boundary clock overview](https://networkingdocs.hpe.com/documentation/us/en/software/junos/time-mgmt/topics/concept/ptp-boundary-clock-overview.html): a vendor's boundary clock, for comparison (Part 4)
- [linuxptp telecom.c](https://github.com/richardcochran/linuxptp/blob/master/telecom.c): the G.8275 dataset comparison, priority1 ignored, localPriority, the class-127 rule (Part 2)
- [Meinberg, The PTP authentication TLV](https://blog.meinbergglobal.com/2020/06/04/the-ptp-authentication-tlv): the authentication TLV added in IEEE 1588-2019 (Part 4 fold)
- [RFC 7384 §1](https://www.rfc-editor.org/rfc/rfc7384.html#section-1): Annex K of IEEE 1588-2008 as an experimental security protocol that was never formalized (Part 4 fold)
- [IEEE 1588 PTP security guide (nhimg.org)](https://nhimg.org/ptp-time-synchronisation-security-guide): the 2019 integrated security is optional; a rogue grandmaster wins the BMCA with better Announce values (Part 4 fold)
- [RFC 8877 §4.3](https://www.rfc-editor.org/rfc/rfc8877.html#section-4.3): the PTP epoch (1 January 1970 TAI), no leap seconds, 32-bit nanoseconds (Concepts fold)
- linuxptp source msg.h, ddt.h, tmv.h and unicast_client.c ([GitHub](https://github.com/richardcochran/linuxptp)): the 34-byte header layout, the 48-bit seconds field, the correctionField shifted by 16 bits, and the unicast request order and zero-duration rejection (Concepts, Part 3 fold)
- [Wikipedia, International Atomic Time](https://en.wikipedia.org/wiki/International_Atomic_Time): TAI minus UTC has been 37 seconds since 1 January 2017 (Concepts fold)
- [Wikipedia, Precision Time Protocol](https://en.wikipedia.org/wiki/Precision_Time_Protocol): not every master can timestamp the Sync itself, so a Follow_Up carries the time (Part 1)
- [Calnex, G.8275.1 one-page summary](https://calnexsolutions.atlassian.net/wiki/spaces/GDW/pages/10485787/ITU-T+G.8275.1+PTP+Profile+-+FTS+One-Page+Summary): clockClass 6, 7, 135, 140, 165, 248 and 255 (Part 2 fold)
- [Meinberg, End-to-end versus peer-to-peer](https://blog.meinbergglobal.com/2013/09/19/end-end-versus-peer-peer/): peer delay needs every device to support the peer mechanism (Part 4)
- [RFC 5771 §4](https://www.rfc-editor.org/rfc/rfc5771.html#section-4): the Local Network Control Block (224.0.0.0/24) is not forwarded off the link (Part 4)
- [Napatech, PTP delay asymmetry compensation](https://docs.napatech.com/r/Time-Stamping-and-Time-Synchronization/Specifying-Compensation-for-a-PTP-Delay-Asymmetry): 5 ns per meter of fiber, 2.5 ns of asymmetry per meter (Part 4 fold)
- [YangModels, ieee1588-ptp-tt.yang](https://github.com/YangModels/yang/blob/main/standard/ieee/published/1588/ieee1588-ptp-tt.yang): cites IEEE 1588g-2022 §4.4 for the timeTransmitter and timeReceiver terms (Part 1)
- [NIST, Introduction to IEEE 1588](https://www.nist.gov/el/intelligent-systems-division-73500/introduction-ieee-1588): the committee's start in 2001, approval on September 12, 2002, publication in November 2002, measurement and control as the target (Introduction)
- John C. Eidson, ["Tutorial on IEEE 1588"](https://www.nist.gov/document/tutorial-basicpdf), Agilent Technologies, October 10, 2005, pages 5 and 7: IEEE 1588 against NTP and GPS in spatial extent and target accuracy (Introduction)
- [IEEE Instrumentation and Measurement Society, John C. Eidson](https://ieee-ims.org/contact/john-c-eidson): chair of the IEEE 1588 working group for the 2002 and 2008 editions (Introduction)
