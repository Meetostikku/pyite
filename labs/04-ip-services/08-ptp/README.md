# Precise time with PTP

## Before you start

Do `services-device-management` first: its Part 4 teaches the Network Time Protocol (NTP) and
the four timestamps. This lab starts from there.

## Scenario

A mobile operator is adding radio sites, and every radio must agree on the time to within a
microsecond and a half, or neighbouring cells interfere (ITU-T G.8271, from the International Telecommunication Union). The routers' NTP is good
to about a millisecond: a thousand times too coarse. You'll build the Precision Time Protocol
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

This section covers what the four Parts use. `services-reading-network-time` compares the Network
Time Protocol (NTP) and PTP in more depth.

### Clocks, offsets and why a microsecond is hard

Every computer counts time with its own oscillator, a crystal that ticks a little fast or slow
and drifts with temperature. Two clocks disagree in two ways: **offset**, how far apart they are
now, and **frequency** error, how fast that gap grows. Synchronising means measuring the offset
over the network, then steering the local clock's time and rate until both are near zero.

The hard part is the measurement. A message from master to slave takes some time to arrive; the
slave must subtract that **path delay** to know what time the master meant. Neither side can see
the delay directly, so both NTP and PTP time a round trip and assume each direction took half. Any
difference between the two directions, the **asymmetry**, turns into offset error, half of it.

### The messages

PTP version 2 (IEEE 1588-2008) uses two User Datagram Protocol (UDP) ports and several message
types:

| Message | Port | Kind | What it does |
|---|---|---|---|
| Sync | 319 | event, timestamped | master to slaves: "this is my time" |
| Follow_Up | 320 | general | master to slaves: the exact time the Sync left (two-step clocks) |
| Delay_Req | 319 | event | slave to master, to time the return path |
| Delay_Resp | 320 | general | master to slave: "your Delay_Req arrived at t4" |
| Pdelay_Req, Pdelay_Resp, Pdelay_Resp_Follow_Up | 319, 320 | event and general | neighbour-to-neighbour link delay (peer-to-peer mode) |
| Announce | 320 | general | "I can be the master, and here's how good my source is" |
| Signaling | 320 | general | requests and grants, such as for unicast |
| Management | 320 | general | what `pmc` uses to read and change data sets |

**Event** messages are the ones whose send and receive times are measured; **general** messages
only carry information. Every PTP message starts with a 34-byte header that holds, among others,
the message type, the **domain** number (several independent PTP systems can share a network),
a **correctionField** that transparent clocks add to, the sender's **port identity** (its clock
identity plus a port number) and a sequence number.

```figure
type: header
title: PTP version 2 common header (IEEE 1588-2008 §13.3), 34 bytes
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

### Data sets: how you read a clock

A PTP clock keeps its state in named **data sets**, and `pmc` reads them by name. The fields this
lab asks you to read:

| Data set | Field | Meaning |
|---|---|---|
| `PORT_DATA_SET` | `portState` | `LISTENING`, `UNCALIBRATED`, `SLAVE`, `MASTER`, `PASSIVE` or `FAULTY` |
| | `delayMechanism` | `1` end-to-end, `2` peer-to-peer |
| | `peerMeanPathDelay` | in peer-to-peer mode, the measured delay to the neighbour, in nanoseconds |
| `CURRENT_DATA_SET` | `stepsRemoved` | how many clocks between this one and the grandmaster |
| | `offsetFromMaster`, `meanPathDelay` | the latest measurements, in nanoseconds |
| `PARENT_DATA_SET` | `parentPortIdentity` | the port this clock listens to |
| | `grandmasterIdentity`, `grandmasterPriority1` | the clock at the top, and its priority |
| `DEFAULT_DATA_SET` | `priority1`, `clockClass`, `clockAccuracy` | this clock's own credentials for the BMCA |

A port's life follows a small state machine: it **listens** for Announces, picks the best master
with the Best Master Clock Algorithm (BMCA), measures as **uncalibrated** for a moment, then runs as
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
directly with **unicast negotiation** (§16.1). Which options a network uses, from message rates
to unicast or multicast, is fixed by a **profile**: the default profile in 1588 itself, the
International Telecommunication Union (ITU-T) telecom profiles such as G.8265.1 and G.8275.1, or
the power-industry and audio-video ones.

## Part 1 — Measuring the offset

### Why NTP isn't enough

NTP's sums are fine. Its trouble is where the timestamps are taken: in a program, after the
packet has waited in queues and the operating system. Each wait adds an unknown delay, and the
answer is only as good as the guess that both directions waited equally.

PTP keeps NTP's idea and fixes the timestamps. Ideally the network card stamps each packet as it
crosses the wire (**hardware timestamping**), so queues in software don't count. And because the
grandmaster sends to the slaves (not the other way round, as in NTP), one master can serve a
whole Local Area Network (LAN) with one stream of messages.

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

Why two messages for t1? A master can't easily write a packet's exact departure time into the
packet while it's leaving, so a **two-step** clock sends it afterwards in the **Follow_Up**
(IEEE 1588-2008 §9.5.10). The slave then has four times, two on each clock:

- path delay = ((t2 − t1) + (t4 − t3)) / 2
- offset = ((t2 − t1) − (t4 − t3)) / 2, the slave's time minus the master's

A worked example: t1 = 100.000000, t2 = 100.000060, t3 = 100.000500, t4 = 100.000460 seconds.
Then t2 − t1 = +60 µs and t4 − t3 = −40 µs, so the delay is 10 µs and the offset is +50 µs: the
slave is 50 µs ahead. The sums only work if the trip takes as long each way.

```show
title: One PTP exchange, end to end
text: "Simulated. Sync and Follow_Up go to every clock on the LAN; the slave's Delay_Req and the answer complete the four timestamps."
simulate:
  - {path: [gm, sw1, c1], label: "Sync · t1", color: "#1c7ed6", at: 0}
  - {path: [gm, sw1, c1], label: "Follow_Up (t1)", color: "#1c7ed6", at: 1.2}
  - {path: [c1, sw1, gm], label: "Delay_Req · t3", color: "#e8590c", at: 2.6}
  - {path: [gm, sw1, c1], label: "Delay_Resp (t4)", color: "#c2255c", at: 3.8}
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

Watch it settle, then ask `ptp4l` what it measured (also in **Tests**):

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

### What happened

c1's port listened, heard gm's Announce messages, and became a slave. The `master offset` and
`path delay` are in nanoseconds: an offset of about ±15 µs and a delay of about 15 µs, every
second. Neither is real. With software timestamps, each stamp is taken in the kernel, after a
variable wait, and the "error" you see is that wait. On hardware-timestamped cards the same
numbers are tens of nanoseconds.

### What if one direction is slower?

Press **What if: delay sw1 → c1 by 4 ms, one way only** in **Tests**, wait ten seconds, and read
c1's log again. Then press **What if: remove the delay**.

The path delay jumped to about 2,000,000 ns and the offset to about +2,000,000 ns. Sync now
takes 4 ms longer to arrive, but Delay_Req doesn't. PTP can't tell an asymmetric path from a
wrong clock, so it splits the difference: half the asymmetry becomes clock error. That's why
precise networks have every hop take part in PTP (Part 4).

## Part 2 — Choosing the grandmaster: BMCA

### The problem

Two clocks on site 1 could lead. If both did, the slaves would follow whichever they heard last.
Every PTP clock instead runs the **best master clock algorithm (BMCA)** on the same data, so they
all reach the same answer with no election messages (IEEE 1588-2008 §9.3).

### How clocks compare

Each master sends an **Announce** every 2 seconds describing its grandmaster. A clock compares
two Announces field by field, and the first difference decides (§9.3.4):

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
text: "Simulated. Nobody votes: each clock compares the Announces it hears."
tables:
  "c1: Announces heard":
    columns: [from, priority1, clockClass]
    rows:
      - [gm, 100, 248]
      - [gm2, 128, 248]
simulate:
  - caption: gm wins at the first field, priority1 100 against 128, so gm is the grandmaster and gm2 follows it too.
    send:
      - {path: [gm, sw1, c1], label: "Announce · p1 100", color: "#1c7ed6"}
  - caption: The operator lowers gm2's priority1. gm2's next Announce carries the new value.
    send:
      - {path: [gm2, sw1, c1], label: "Announce · p1 90", color: "#1c7ed6"}
    tables: {"c1: Announces heard": {set: [[gm2, 90, 248]]}}
  - caption: Every clock now ranks gm2 first, so each one follows gm2. gm stops leading the LAN by itself.
    send:
      - {path: [gm2, sw1, c1], label: "Sync", color: "#2b8a3e"}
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
  doc: https://juniper.net/documentation/en_US/junos13.1/topics/reference/command-summary/show-ptp-clock.html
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

## Part 3 — Beyond the LAN: unicast negotiation

### Why multicast stops at the router

PTP over IPv4 multicast uses two group addresses: **224.0.1.129** for everything, and
**224.0.0.107** for peer delay (Part 4). Linuxptp sends them with a Time To Live (TTL) of 1, and
r1 doesn't route multicast anyway. So site 2 hears nothing, which you can check:

```bash on:c2
timeout 5 tcpdump -lni eth1 udp port 319 or udp port 320
```

A slave behind a router has to ask a master by its address. Telecom networks do this with the
profile in G.8265.1 from the International Telecommunication Union (ITU-T): the slave sends a **Signaling** message with
`REQUEST_UNICAST_TRANSMISSION` for Announce, then Sync, then Delay_Resp, each for a duration; the
master answers `GRANT_UNICAST_TRANSMISSION` and streams to that one address until the grant
expires (IEEE 1588-2008 §16.1). The slave's **unicast master table** lists who to ask.

```show
title: Unicast negotiation
text: "Simulated. c2 asks gm for each kind of message; gm grants each one, then sends to c2 alone."
simulate:
  - {path: [c2, r1, gm], label: "Request: Announce", color: "#1c7ed6", at: 0}
  - {path: [gm, r1, c2], label: "Grant: Announce, 3600 s", color: "#2b8a3e", at: 1.4}
  - {path: [c2, r1, gm], label: "Request: Sync", color: "#1c7ed6", at: 2.8}
  - {path: [gm, r1, c2], label: "Grant: Sync", color: "#2b8a3e", at: 4.2}
  - {path: [gm, r1, c2], label: "Sync to 192.168.2.10", color: "#1c7ed6", at: 5.6}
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

```bash on:c2
pmc -u -b 0 'GET PORT_DATA_SET' 'GET PARENT_DATA_SET' 'GET CURRENT_DATA_SET'
```

```vendors
junos:
  cmd: show ptp port
  doc: https://juniper.net/documentation/en_US/junos12.3/topics/reference/command-summary/show-ptp-port.html
```

### What happened

c2's port went `SLAVE`, its parent is gm's port 2, and its grandmaster is gm2 with
`stepsRemoved 2`. gm takes gm2's time on one port and passes it on from the other: it's already a
**boundary clock**, the idea of Part 4. Every message crossed r1 as ordinary routed User Datagram
Protocol (UDP), and r1 added its own queueing delay to each one, which PTP can't see.

## Part 4 — Delay per link, and clocks in the path

### Whole path or one link at a time

So far, each slave measured the whole path to the master: **end-to-end (E2E)** delay. If the path
changes, the old measurement is wrong until the next Delay_Req. **Peer-to-peer** delay (`P2P` in the config)
measures each link separately: every port sends **Pdelay_Req** to its neighbour on 224.0.0.107,
which answers **Pdelay_Resp** (and Pdelay_Resp_Follow_Up for the exact time). A slave then adds
up the links (IEEE 1588-2008 §11.4). Peer delay only works when every device on the link speaks PTP:
224.0.0.107 is never forwarded, and on a LAN with several clocks the answers collide.

### Boundary and transparent clocks

Part 1's what-if showed the enemy: queues that differ by direction. Two kinds of switch fix it
(§10):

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/time-mgmt/topics/example/example-configure-ptp.html
```

```show
title: Peer delay on the c2–c3 cable
text: "Live on c2 eth2. Pdelay_Req from both ends to 224.0.0.107, and Sync from c2 once it leads."
live:
  link: c2:eth2
  filter: udp port 319 or udp port 320
```

```bash on:c3
pmc -u -b 0 'GET PORT_DATA_SET' 'GET PARENT_DATA_SET' 'GET CURRENT_DATA_SET'
```

### What happened

c3 had been sending Pdelay_Req since the lab started, with nobody answering. Now c2's eth2 answers,
so c3's `peerMeanPathDelay` is filled in (1,366 ns in one run: about a microsecond, almost all of
it software timestamping on this veth link), c2's
Announces arrive, and c3 goes `SLAVE`. Its parent is c2 port 2, but its grandmaster is still gm2,
`stepsRemoved 3`: gm2 → gm → c2 → c3. With peer delay, c3's `meanPathDelay` is 0, because the link
delay lives in the port data set instead.

What this lab can't show: hardware timestamping (veth links have none), transparent clocks with
real residence times, and the tens-of-nanoseconds accuracy that makes PTP worth its cost.

## Implementation notes

- **One shared clock.** Every container uses the kernel clock of the virtual machine that runs the
  lab. A normal `ptp4l` slave would steer it and move time for every lab on it. The lab's `ptp4l` is a wrapper that removes the
  CAP_SYS_TIME capability and adds `free_running 1`, so `ptp4l` measures only. A free-running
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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check services-ptp
```

## Further consideration

1. PTP needs symmetric paths. What in a real network makes the two directions differ (a new
   fibre route, a queue, a transceiver), and how would you notice from the PTP side?
2. A GPS antenna fails and the grandmaster's clockClass changes. What should happen in the BMCA,
   and why do telecom profiles let a clock that's lost GPS keep leading for a while ("holdover")?
3. You must carry time across a provider network that doesn't support PTP. What does that cost
   you, and what would you ask the provider for?
4. PTP has almost no security in 1588-2008: anyone on the LAN can send a better Announce. What
   could an attacker do with that, and what would you deploy to stop it?

## Reference
- [IEEE 1588-2008](https://standards.ieee.org/ieee/1588/4355/): PTPv2: two-step Sync and Follow_Up (§9.5.10), BMCA and the dataset comparison (§9.3), delay request-response and peer delay (§11.3, §11.4), boundary and transparent clocks (§10), unicast negotiation (§16.1) (all Parts)
- [ITU-T G.8265.1](https://www.itu.int/rec/T-REC-G.8265.1): the telecom profile with unicast negotiation (Part 3)
- IEEE 1588g-2022, an amendment to IEEE 1588-2019: adds "time transmitter" and "time receiver" as alternative terms (Part 1)
- [ITU-T G.8271](https://www.itu.int/rec/T-REC-G.8271): time and phase requirements for mobile networks, ±1.5 µs (Scenario)
- [RFC 5905 §8](https://www.rfc-editor.org/rfc/rfc5905#section-8): NTP's offset and delay, for comparison (Part 1)
- [IANA multicast addresses](https://www.iana.org/assignments/multicast-addresses/multicast-addresses.xhtml): 224.0.1.129 (PTP primary) and 224.0.0.107 (PTP peer delay) (Part 3)
- [linuxptp ptp4l documentation](https://linuxptp.nwtime.org/documentation/ptp4l/): `clientOnly`, `delay_mechanism`, `unicast_master_table`, `unicast_listen`, `udp_ttl`, `free_running`, the default intervals and addresses (all Parts)
- [linuxptp pmc documentation](https://linuxptp.nwtime.org/documentation/pmc/): management messages, GET and SET (Parts 1–4)
- [Junos: PTP boundary clock overview](https://www.juniper.net/documentation/us/en/software/junos/time-mgmt/topics/concept/ptp-boundary-clock-overview.html): a vendor's boundary clock, for comparison (Part 4)
