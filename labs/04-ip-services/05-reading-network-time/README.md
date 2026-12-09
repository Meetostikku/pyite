# Agreeing on the time: NTP and PTP

Logs from two routers are only comparable if their clocks agree. Certificates fail if a clock is
far enough off. Mobile radio cells interfere if neighbours disagree by more than a microsecond and
a half, and trading systems must stamp every order to within a hundred microseconds. This lesson
explains how computers agree on the time across an Internet Protocol (IP) network, with the Network Time Protocol (NTP)
and the Precision Time Protocol (PTP). It has no commands; `services-device-management` and
`services-ptp` run both.

## Why clocks disagree

Every computer counts time with an **oscillator**, usually a quartz crystal, and no two run at
exactly the same rate. A typical crystal is off by up to around 20 parts per million (ppm), and the
error changes with temperature. 20 ppm doesn't sound like much: it's 1.7 seconds a day.

Two clocks differ in two ways:

- **Offset**: how far apart they are right now.
- **Frequency error**: how fast that gap grows.

Correcting the offset once isn't enough, because the frequency error opens it again. A
synchronised clock is **steered**: its offset is measured again and again, and both its time and
its rate are nudged until both errors stay near zero.

```show
title: Offset and frequency error
text: A router's clock runs 20 ppm fast. Its NTP server corrects it once, then keeps steering it.
simplifies: Round numbers; a real client corrects in small steps and estimates the rate from many samples.
stage:
  nodes:
    srv: {at: [40, 130], kind: host, label: time server}
    r1: {at: [420, 130], label: r1 (20 ppm fast)}
  links: [srv-r1]
tables:
  "r1: clock":
    columns: [item, value]
    rows:
      - [offset, "+1.7 s"]
      - [rate error, "+20 ppm"]
simulate:
  - caption: "r1 has been running alone for a day: 20 parts per million fast is 1.7 seconds ahead."
    send:
      - {from: srv, to: r1, label: "time reply", color: "#1c7ed6"}
  - caption: "Correct the offset once and r1 is right for a moment, but the rate error is still there: a day later it's 1.7 s ahead again."
    tables: {"r1: clock": {set: [[offset, "0 → +1.7 s next day"]]}}
  - caption: "Steering: r1 measures again and again and nudges its rate as well as its time. Both errors stay near zero."
    send:
      - {from: srv, to: r1, label: "time reply", color: "#2b8a3e"}
    tables: {"r1: clock": {set: [[offset, "≈ 0"], [rate error, "≈ 0 ppm"]]}}
```

Time itself has more than one scale. **UTC** (Coordinated Universal Time) is civil time and has
occasional leap seconds; **TAI** (International Atomic Time) never jumps and is 37 seconds ahead of
UTC since 2017. NTP counts seconds from 1900 in UTC. PTP counts from 1970 in TAI, so the two
protocols also have to agree on which scale they mean.

<details class="deeper"><summary>Going deeper: leap seconds, smearing and the 2036 rollover</summary>

A **leap second** is an extra second, 23:59:60, inserted at the end of a June or December when the
Earth's rotation has drifted far enough from atomic time. Twenty-seven have been added since 1972,
the last on 31 December 2016. NTP warns of one in advance with the two **Leap Indicator** bits of
every packet (`01`: the last minute of today has 61 seconds); PTP with the `leap61` flag in its
Announce messages. Software that met a 61-second minute has crashed real systems: the 2012 leap
second sent Linux servers at several large sites into a busy loop.

Some operators avoid the jump by **smearing**: Google's NTP servers, for example, run slightly slow
for the 24 hours around the leap (noon to noon UTC), so clients never see 23:59:60. Smearing is fine as long as *every* server a client
uses smears the same way. A client given one smeared and one unsmeared server sees them disagree by
up to a second and may call one a falseticker. In 2022 the General Conference on Weights and
Measures decided to widen the allowed gap between atomic time and the Earth's rotation by 2035, so
that no leap second is needed for at least a century.

NTP's timestamp holds seconds in 32 bits, so it wraps every 2^32 seconds, about 136 years: the
first **era** ends on 7 February 2036. NTPv4 handles it by assuming every timestamp is within 68
years of the local clock, which works as long as the clock is roughly right at boot.

</details>

```quiz
question: "An NTP client sets a router's clock exactly right once, then stops. What happens over the next day?"
choices:
  - text: "The clock drifts off again, because its oscillator still runs at the wrong rate"
    correct: true
    why: "Offset is fixed once; frequency error keeps opening the gap. That's why clocks are steered continuously."
  - text: "It stays right, because the offset was removed"
    why: "Removing the offset doesn't change how fast the crystal runs."
  - text: "It drifts only if the temperature changes"
    why: "Temperature changes the error, but even at a steady temperature the rate is a few ppm off."
```

```quiz
question: "Why does PTP count in TAI rather than UTC?"
choices:
  - text: "TAI never jumps, while UTC has occasional leap seconds"
    correct: true
    why: "A steady scale suits precise timing; the 37-second difference is applied when civil time is needed."
  - text: "TAI is more accurate than UTC"
    why: "Both are kept by atomic clocks; the difference is the leap seconds, not accuracy."
  - text: "UTC can't be carried over IP"
    why: "NTP carries UTC over IP every day."
```

## Measuring a clock you can't see

A client can't look at the server's clock. It can only send a message and get one back, and every
message takes time to cross the network. Both protocols solve this the same way: four timestamps,
two on each clock.

```mermaid
sequenceDiagram
  participant A as client (or slave)
  participant B as server (or master)
  Note over A: t1: request leaves (client's clock)
  A->>B: request
  Note over B: t2: request arrives (server's clock)
  Note over B: t3: reply leaves (server's clock)
  B->>A: reply carrying t2, t3
  Note over A: t4: reply arrives (client's clock)
```

From the four times:

- **Round-trip delay** = (t4 − t1) − (t3 − t2): the time away, minus the time the server held it.
- **Offset** = ((t2 − t1) + (t3 − t4)) ÷ 2: how far the server's clock is ahead of the client's.

A worked example, in seconds: t1 = 10.000, t2 = 10.105, t3 = 10.106, t4 = 10.011. The delay is
0.011 − 0.001 = 0.010 s. The offset is (0.105 + 0.095) ÷ 2 = 0.100 s: the server is 100 ms ahead,
so the client is 100 ms slow.

```show
title: Four timestamps, worked through
text: A client measures a server it can't see. The numbers are the worked example above.
simplifies: The server's clock is shown 100 ms ahead and the trip takes 5 ms each way, so the sum comes out exact.
stage:
  nodes:
    cli: {at: [40, 130], kind: host, label: client}
    srv: {at: [460, 130], kind: host, label: server}
  links: [cli-srv]
tables:
  "client: timestamps":
    columns: [stamp, value, whose clock]
    rows: []
simulate:
  - caption: "The request leaves at t1 = 10.000 on the client's clock."
    send:
      - path: [cli, srv]
        label: "request, t1"
        color: "#1c7ed6"
        pdu: {proto: NTP client request, Transmit (t1): "10.000"}
    tables: {"client: timestamps": {set: [[t1, "10.000", client]]}}
  - caption: "It arrives at t2 = 10.105 on the server's clock; the server replies at t3 = 10.106, carrying both."
    send:
      - path: [srv, cli]
        label: "reply, t2 t3"
        color: "#2b8a3e"
        pdu: {proto: NTP server reply, Originate (t1): "10.000", Receive (t2): "10.105", Transmit (t3): "10.106"}
        tag: [Receive (t2), Transmit (t3)]
    tables: {"client: timestamps": {set: [[t2, "10.105", server], [t3, "10.106", server]]}}
  - caption: "The reply arrives at t4 = 10.011. Delay = (0.011) − (0.001) = 10 ms. Offset = (0.105 + 0.095) ÷ 2 = 100 ms: the server is 100 ms ahead."
    tables: {"client: timestamps": {set: [[t4, "10.011", client], [result, "delay 10 ms, offset +100 ms", "-"]]}}
```

(PTP writes the same sum from the slave's side, with the master sending first:
offset = ((t2 − t1) − (t4 − t3)) ÷ 2, the slave minus the master. It's the same idea, signed the
other way round.)

### The one assumption

The offset formula assumes the trip took **as long each way**. If the request took 2 ms and the
reply 6 ms, the client can't tell that from a server whose clock is 2 ms off: the measured delay is
still 8 ms, and half the 4 ms difference, the **asymmetry**, becomes offset error. No protocol can
measure asymmetry from the endpoints alone. It comes from:

- queues that are fuller in one direction than the other, such as a busy upload;
- routes that differ by direction;
- links with different speeds each way;
- timestamps taken at different depths in each machine's software.

The whole craft of precise timing is removing those sources, one by one.

```show
title: Asymmetry hides in the offset
text: Same two clocks, now exactly in step, but the request takes 2 ms and the reply 6 ms.
simplifies: A single exchange; the busy uplink is drawn as one slow direction on one link.
stage:
  nodes:
    cli: {at: [40, 130], kind: host, label: client}
    srv: {at: [460, 130], kind: host, label: server (same time)}
  links: [{cli-srv: 2 ms / 6 ms}]
simulate:
  - caption: "Request: t1 = 0.000, arrives t2 = 0.002. The server answers at once, t3 = 0.002."
    send:
      - {from: cli, to: srv, label: "2 ms", color: "#1c7ed6", speed: 1}
  - caption: "The reply waits in a busy queue and arrives at t4 = 0.008. Total delay 8 ms, as measured."
    send:
      - {from: srv, to: cli, label: "6 ms", color: "#c92a2a", speed: 0.4}
  - caption: "Offset = ((0.002) + (0.002 − 0.008)) ÷ 2 = −2 ms. The clocks agree, yet the client concludes it's 2 ms fast: half the 4 ms asymmetry became offset error, and nothing at the endpoints can tell."
```

```quiz
question: "t1 = 50.000, t2 = 50.020, t3 = 50.021, t4 = 50.011. What is the round-trip delay?"
choices:
  - text: "10 ms: 11 ms away, minus 1 ms the server held it"
    correct: true
    why: "(t4 − t1) − (t3 − t2) = 0.011 − 0.001 = 0.010 s."
  - text: "11 ms: t4 − t1"
    why: "That includes the millisecond the server spent between receiving and replying."
  - text: "21 ms: t3 − t1"
    why: "t3 is on the server's clock and t1 on the client's; subtracting across clocks mixes in the offset."
```

```quiz
question: "Why can't NTP or PTP measure asymmetry from the two endpoints alone?"
choices:
  - text: "A slow return trip and a clock that's off give exactly the same four timestamps"
    correct: true
    why: "The formula assumes equal halves; any difference shows up as half its size in the offset."
  - text: "Because the timestamps are rounded"
    why: "Even perfect timestamps can't separate one-way delays without a shared clock."
  - text: "They can, by sending more packets"
    why: "More samples reduce noise, not a steady asymmetry; the bias stays."
```

## NTP

### A hierarchy of servers

NTP (Request for Comments, RFC, 5905) runs over the User Datagram Protocol (UDP), port 123. Servers form layers called
**strata**:

| Stratum | Meaning |
|---|---|
| 0 | a reference clock itself: a satellite receiver or an atomic clock (never on the network) |
| 1 | a server with a stratum 0 clock attached |
| 2 | a server that follows stratum 1 servers |
| … | each step adds one, up to 15 |
| 16 | not synchronised |

A lower stratum isn't necessarily more accurate, only closer to a reference; a nearby stratum 3
server can beat a distant stratum 1.

Every NTP message, request or reply, has the same 48-byte layout (RFC 5905 §7.3). The four
timestamps of the exchange travel in the last four fields: a reply carries the client's t1 back in
the Origin Timestamp, and adds t2 and t3. The fold below explains each field.

```figure
type: header
title: NTP packet header, a server reply
note: "Layout from RFC 5905 §7.3."
fields:
  - {name: Leap Indicator, short: LI, bits: 2, value: 0, about: "warns of a leap second at the end of today"}
  - {name: Version, short: VN, bits: 3, value: 4}
  - {name: Mode, bits: 3, value: 4, about: "3 client, 4 server"}
  - {name: Stratum, bits: 8, value: 2, about: "the sender's distance from a reference clock"}
  - {name: Poll, bits: 8, value: 6, about: "log2 of the poll interval: 6 is 64 s"}
  - {name: Precision, bits: 8, about: "log2 of the sender's clock resolution"}
  - {name: Root Delay, bits: 32, about: "round trip to the stratum 1 source"}
  - {name: Root Dispersion, bits: 32, about: "error budget to the stratum 1 source"}
  - {name: Reference ID, bits: 32, about: "the sender's own server, or a code such as GPS"}
  - {name: Reference Timestamp, bits: 64, about: "when the sender's clock was last set"}
  - {name: Origin Timestamp, bits: 64, highlight: true, about: "t1, echoed back from the request"}
  - {name: Receive Timestamp, bits: 64, highlight: true, about: "t2, request arrived at the server"}
  - {name: Transmit Timestamp, bits: 64, about: "t3, reply left the server"}
```

<details class="deeper"><summary>Going deeper: the 48-byte NTP packet</summary>

Every NTP request and reply is the same 48-byte structure (RFC 5905 §7.3), sent over UDP port 123:

| Field | Size | Meaning |
|---|---|---|
| `LI` | 2 bits | leap indicator: `00` none, `01` 61-second minute today, `10` 59-second, `11` unsynchronised |
| `VN` | 3 bits | version, 4 |
| Mode | 3 bits | `3` client, `4` server, `1` and `2` symmetric peers, `5` broadcast |
| Stratum | 8 bits | the sender's stratum; `0` in a reply marks a Kiss-o'-Death |
| Poll | 8 bits | log2 of the poll interval: `6` = 64 s |
| Precision | 8 bits | log2 of the clock's resolution: `-20` ≈ 1 µs |
| Root Delay | 32 bits | round trip from the sender all the way to its stratum 1 source |
| Root Dispersion | 32 bits | the sender's error budget to that source |
| Reference ID | 32 bits | stratum 1: a code like `GPS` (Global Positioning System); otherwise the IPv4 address of the sender's own server |
| Reference Timestamp | 64 bits | when the sender's clock was last set |
| Origin Timestamp | 64 bits | in a reply: the client's t1, echoed back |
| Receive Timestamp | 64 bits | t2 |
| Transmit Timestamp | 64 bits | t3 (in a request: t1) |

Each timestamp is 32 bits of seconds since 1900 and 32 bits of fraction, a resolution of about
232 picoseconds. The client checks that the reply's Origin Timestamp equals the t1 it sent; a reply
that doesn't match is a stray or a forgery and is dropped. That one check is all the protection
plain NTP has against a blind attacker.

A server that wants a client to back off answers with stratum 0 and a four-letter **Kiss-o'-Death**
code in the Reference ID, such as `RATE` (poll less often) or `DENY` (go away).

</details>

```show
title: Strata down a hierarchy
text: A satellite receiver feeds one server, which feeds another, which feeds a router.
simplifies: One server per stratum; real clients follow several.
stage:
  nodes:
    gps: {at: [40, 130], kind: host, label: GPS receiver (0)}
    s1: {at: [240, 130], kind: host, label: server (stratum 1)}
    s2: {at: [440, 130], kind: host, label: server (stratum 2)}
    r1: {at: [640, 130], label: r1 (stratum 3)}
  links: [{gps-s1: cable}, s1-s2, s2-r1]
simulate:
  - caption: "The receiver is stratum 0, a reference clock attached by cable, not on the network. The server it feeds is stratum 1."
    send:
      - {from: gps, to: s1, label: "pulse per second", color: "#2b8a3e"}
  - caption: "A server following stratum 1 over UDP port 123 reports stratum 2 in its replies."
    send:
      - path: [s1, s2]
        label: "NTP reply"
        color: "#1c7ed6"
        pdu: {proto: NTP server reply, Stratum: "1", Ref ID: GPS}
  - caption: "r1 follows it and becomes stratum 3. Each hop adds one; 16 means not synchronised."
    send:
      - path: [s2, r1]
        label: "NTP reply"
        color: "#1c7ed6"
        pdu: {proto: NTP server reply, Stratum: "2", Ref ID: stratum 1 server}
```

### How a client decides

An NTP client doesn't trust one answer. It:

1. **Polls** each configured server at an interval that starts at 64 seconds and can stretch to
   1,024 as the clock settles (the poll exponent, 6 to 10).
2. **Filters** each server's recent samples, preferring those with the smallest round-trip delay,
   since a short trip leaves less room for asymmetry.
3. **Selects**: compares servers and throws out any whose time can't be right given the others (a
   "falseticker"). With three or more servers, one bad clock is outvoted.
4. **Combines** the survivors and **disciplines** the local clock.

At start-up, `iburst` sends the first few polls about two seconds apart, so a client is
synchronised in seconds instead of minutes.

Correcting the clock is gentle. A small offset is **slewed**: the clock runs slightly fast or slow
until it catches up, so time never goes backwards under running programs. A large one, usually
only at boot, is **stepped** in one jump.

<details class="deeper"><summary>Going deeper: how NTP picks the truth among several servers</summary>

**Clock filter.** For each server, the client keeps the last eight samples and uses the one with the
lowest delay, since a sample that waited in a queue carries more asymmetry error. It also tracks
**jitter**, how much the samples disagree.

**Selection (an intersection algorithm).** Each server's answer is not a point but an interval:
its offset, plus or minus its **root distance** (half its root delay plus its root dispersion and
the error of this measurement). The true time must lie inside a correct server's interval. The
client looks for the largest group of servers whose intervals overlap; any server outside that
overlap is a **falseticker**. With three servers, one wrong one is outvoted; with two that disagree,
there's no majority, which is why "never configure exactly two servers" is standard advice. RFC 8633
recommends at least four, so that one can fail and three still remain.

**Clustering and combining.** The survivors are ranked by their jitter and root distance, outliers
are trimmed, and a weighted average of the rest gives the final offset. One survivor becomes the
**system peer**, the server the client reports as its source, and the client's stratum is that
server's plus one.

**Discipline.** The offset feeds a control loop, the same kind used in a car's cruise control,
that adjusts both the clock's time and its rate. Over hours it learns the crystal's frequency
error, stored by ntpd and chrony in a **drift file**, so after a reboot the clock is close to right
before the first poll. ntpd steps if the offset exceeds 128 ms and gives up if it exceeds 1,000 s
(the "panic threshold"); chrony steps only where `makestep` allows, usually just at start-up.

</details>

```show
title: Three servers outvote a falseticker
text: r1 polls three NTP servers. One of them is 2 seconds wrong.
simplifies: Offsets are rounded and only one sample per server is shown; the real algorithm uses confidence intervals.
stage:
  nodes:
    a: {at: [40, 40], kind: host, label: server A}
    b: {at: [40, 130], kind: host, label: server B}
    c: {at: [40, 220], kind: host, label: server C (wrong)}
    r1: {at: [380, 130], label: r1}
  links: [a-r1, b-r1, c-r1]
tables:
  "r1: samples":
    columns: [server, offset, verdict]
    rows: []
simulate:
  - caption: "r1 polls all three (every 64 s at first, up to 1,024 s as it settles) and keeps each one's lowest-delay samples."
    send:
      - {from: a, to: r1, label: "+3 ms", color: "#1c7ed6"}
      - {from: b, to: r1, label: "+4 ms", color: "#1c7ed6", at: 0.2}
      - {from: c, to: r1, label: "+2.0 s", color: "#c92a2a", at: 0.4}
    tables: {"r1: samples": {set: [[A, "+3 ms", "-"], [B, "+4 ms", "-"], [C, "+2000 ms", "-"]]}}
  - caption: "A and B agree; C's time can't be right if they are. C is a falseticker and is thrown out."
    tables: {"r1: samples": {set: [[A, "+3 ms", truechimer], [B, "+4 ms", truechimer], [C, "+2000 ms", falseticker]]}}
    ports: {r1:c: {text: rejected, tone: bad}}
  - caption: "r1 combines A and B and slews its clock about 3.5 ms, running slightly fast until it catches up, so time never goes backwards."
```

### How good it is

Over the Internet, NTP is typically good to a few milliseconds; on a quiet Local Area Network
(LAN), to tens or hundreds of microseconds. Its limit is where the timestamps are taken: in a
program, after the packet has waited in the operating system. NTP also trusts whatever answers on
port 123, so **Network Time Security (NTS)**, RFC 8915, adds authentication for clients that need
it.

```quiz
question: "An NTP client has only two servers, and they disagree by a second. What can it do?"
choices:
  - text: "Nothing reliable: it can't tell which one is wrong; a third server would outvote the bad one"
    correct: true
    why: "Selection needs a majority. With three or more, one falseticker is outvoted."
  - text: "Trust the one with the lower stratum"
    why: "Stratum is distance from a reference, not accuracy, and a broken stratum 1 is still broken."
  - text: "Average them"
    why: "Averaging a good and a bad clock gives a half-second error on every reading."
```

```quiz
question: "A router's clock is 40 ms slow while it runs. How does NTP fix it?"
choices:
  - text: "It slews: runs the clock slightly fast until it catches up, so time never goes backwards"
    correct: true
    why: "Stepping is for large offsets, usually only at boot."
  - text: "It steps the clock 40 ms forward at once"
    why: "Steps are reserved for large errors; small ones are slewed so programs see smooth time."
  - text: "It waits until the next reboot"
    why: "NTP disciplines the clock continuously while it runs."
```

```quiz
question: "Why does NTP choose a server's samples with the smallest round-trip delay?"
choices:
  - text: "A short trip leaves less room for asymmetry, so the offset is more trustworthy"
    correct: true
    why: "Asymmetry error is at most half the delay; small delay, small possible error."
  - text: "Because those samples arrive first"
    why: "Arrival order doesn't matter; the filter looks at the measured delay."
  - text: "Because long-delay samples are from the wrong server"
    why: "They're from the right server, just through busier queues."
```

## PTP

### Moving the timestamps down

PTP (Institute of Electrical and Electronics Engineers standard IEEE 1588) keeps the four-timestamp idea and attacks the timestamps. Ideally, the network
card stamps each packet as its first bit crosses the wire, **hardware timestamping**, so software
queues don't count at all. With hardware timestamps and PTP-aware switches, clocks agree to tens
of nanoseconds.

```show
title: Where the timestamp is taken
text: "The same reply arrives at a host twice: stamped by the network card, and stamped in software after queueing."
simplifies: One packet, two stamping points; the queueing time is a made-up example.
stage:
  nodes:
    gm: {at: [40, 130], kind: host, label: master}
    nic: {at: [280, 130], kind: switch, label: slave's network card}
    os: {at: [520, 130], kind: host, label: slave's software}
  links: [gm-nic, {nic-os: OS queue}]
simulate:
  - caption: "The Sync crosses the wire. Hardware timestamping stamps it as its first bit reaches the network card."
    send:
      - path: [gm, nic]
        label: "Sync"
        color: "#1c7ed6"
        pdu: {proto: PTP Sync, Stamped at: network card (hardware), Noise: tens of ns}
  - caption: "The packet then waits in the operating system's queues before the program sees it. A software stamp here includes that wait: tens of microseconds of noise."
    send:
      - path: [nic, os]
        label: "same Sync, later"
        color: "#c92a2a"
        speed: 0.4
        pdu: {proto: PTP Sync, Stamped at: program (software), Noise: tens of µs}
```

PTP also turns the exchange round. The **master** sends to its **slaves** (in IEEE 1588g-2022's
alternative terms, time transmitter and time receivers), so one master serves a whole LAN with one
stream of multicast messages to 224.0.1.129.

| Message | Direction | Purpose |
|---|---|---|
| Sync | master to slaves | "here is my time" (t1 at the master, t2 at the slave) |
| Follow_Up | master to slaves | the precise t1, for **two-step** clocks that can't write it into the Sync as it leaves |
| Delay_Req | slave to master | the return trip (t3 at the slave) |
| Delay_Resp | master to slave | "your Delay_Req arrived at t4" |
| Announce | master to all | the grandmaster's credentials, every 2 s by default |

Messages that are timestamped (Sync, Delay_Req, the peer-delay requests) go to UDP port 319;
the rest go to port 320.

<details class="deeper"><summary>Going deeper: the PTP header and timestamps</summary>

Every PTP message starts with the same 34-byte header (IEEE 1588-2008 §13.3):

| Field | Size | Meaning |
|---|---|---|
| messageType | 4 bits | `0` Sync, `1` Delay_Req, `2` Pdelay_Req, `3` Pdelay_Resp, `8` Follow_Up, `9` Delay_Resp, `0xA` Pdelay_Resp_Follow_Up, `0xB` Announce, `0xC` Signaling, `0xD` Management |
| versionPTP | 4 bits | `2` |
| messageLength | 2 bytes | the whole message |
| domainNumber | 1 byte | separate PTP "worlds" on one network; clocks ignore other domains |
| flagField | 2 bytes | `twoStepFlag`, `unicastFlag`, `leap61`, `leap59`, `currentUtcOffsetValid`, `ptpTimescale` and more |
| correctionField | 8 bytes | nanoseconds × 2^16, so fractions of a nanosecond fit; transparent clocks add residence time here |
| sourcePortIdentity | 10 bytes | the sender's 8-byte clockIdentity (often built from its Media Access Control, MAC, address) and a 2-byte port number |
| sequenceId | 2 bytes | pairs a Follow_Up with its Sync, a Delay_Resp with its Delay_Req |
| logMessageInterval | 1 byte | log2 of the sending interval: `0` = 1 s, `-3` = 8 per second |

A PTP timestamp is 10 bytes: 48 bits of seconds and 32 bits of nanoseconds, counted in TAI from
1970. The Announce message adds the grandmaster's `currentUtcOffset` (37), its priorities, its
clock quality (class, accuracy, variance), its identity, `stepsRemoved` (how many boundary clocks
away it is) and `timeSource` (`0x20` GPS, `0xA0` internal oscillator).

A **one-step** clock writes the exact departure time into the Sync as it leaves, which needs
hardware that can edit a packet on the fly. A **two-step** clock sends the Sync, notes when it
really left, and sends that time in a Follow_Up. The result is the same; two-step is easier to
build.

</details>

```show
title: One PTP exchange, two-step
text: A master and a slave on one LAN. The slave collects t1 to t4 and works out its offset.
simplifies: One exchange; Announce messages, which run every 2 s, are left out.
stage:
  nodes:
    gm: {at: [40, 130], kind: host, label: master}
    sl: {at: [460, 130], kind: host, label: slave}
  links: [gm-sl]
tables:
  "slave: timestamps":
    columns: [stamp, taken by, learned from]
    rows: []
simulate:
  - caption: "The master sends Sync to 224.0.1.129, UDP port 319, noting t1 as it leaves. The slave stamps t2 as it arrives."
    send:
      - path: [gm, sl]
        label: "Sync"
        color: "#1c7ed6"
        pdu: {proto: PTP Sync, Destination IP: 224.0.1.129, Dest port: "319", Two-step: "true"}
    tables: {"slave: timestamps": {set: [[t2, slave, own clock]]}}
  - caption: "A two-step master can't write t1 into the Sync as it leaves, so it sends it in a Follow_Up, port 320."
    send:
      - path: [gm, sl]
        label: "Follow_Up (t1)"
        color: "#1c7ed6"
        pdu: {proto: PTP Follow_Up, Dest port: "320", preciseOrigin: t1}
    tables: {"slave: timestamps": {set: [[t1, master, Follow_Up]]}}
  - caption: "The slave sends Delay_Req, stamping t3 as it leaves; the master stamps t4 as it arrives and returns it in Delay_Resp."
    send:
      - {from: sl, to: gm, label: "Delay_Req (t3)", color: "#e8590c"}
      - path: [gm, sl]
        label: "Delay_Resp (t4)"
        color: "#c2255c"
        at: 0.9
        pdu: {proto: PTP Delay_Resp, receiveTimestamp: t4}
    tables: {"slave: timestamps": {set: [[t3, slave, own clock], [t4, master, Delay_Resp]]}}
  - caption: "With all four, offset = ((t2 − t1) − (t4 − t3)) ÷ 2: the slave minus the master. The slave steers its clock by that."
```

### Choosing the grandmaster: BMCA

The clock at the top is the **grandmaster**. Every PTP clock runs the **Best Master Clock
Algorithm** (BMCA) on the Announce messages it hears, comparing them field by field; the first
difference decides, and lower wins:

1. **priority1**, set by the operator;
2. **clockClass**, how good the source is (6: locked to a satellite reference; 248: the default);
3. **clockAccuracy** (for example 0x21: within 100 ns; 0xFE: unknown);
4. **offsetScaledLogVariance**, how stable it is;
5. **priority2**, a second operator tie-break;
6. **clockIdentity**, unique per clock, as a last tie-break.

Because everyone runs the same comparison on the same data, they agree without an election. If the
grandmaster's Announces stop for three intervals (six seconds by default), the others rerun the
BMCA and follow the next best.

<details class="deeper"><summary>Going deeper: port states and how a slave locks</summary>

Each PTP port runs a small state machine (IEEE 1588-2008 §9.2). It starts `INITIALIZING`, then
`LISTENING` for Announces. If the BMCA says another clock is better, the port goes `UNCALIBRATED`
while it measures the offset, then `SLAVE` once it's synchronised. If this clock is the best, the
port becomes `PRE_MASTER` briefly and then `MASTER`, and starts sending Announce and Sync. A
port that hears a better master but shouldn't follow it (to avoid a loop in a boundary clock) is
`PASSIVE`. `FAULTY` and `DISABLED` cover errors and administrative shutdown.

Inside the slave, a **servo** turns each measured offset into a correction, much like NTP's
discipline but many times a second. linuxptp's ptp4l prints a line per Sync with the servo's state:
`s0` (unlocked, still measuring), `s1` (the clock was stepped once), `s2` (locked and slewing). A
healthy slave settles at `s2` with a small offset that stays near zero and a steady frequency
correction in parts per billion.

</details>

```show
title: The BMCA on three Announces
text: Three clocks on a LAN send Announces. Every clock compares them field by field; lower wins at the first difference.
simplifies: Only the fields that decide are shown; all three clocks run the same comparison and reach the same answer.
stage:
  nodes:
    a: {at: [40, 60], kind: host, label: clock A}
    b: {at: [40, 220], kind: host, label: clock B}
    c: {at: [480, 60], kind: host, label: clock C}
    sw: {at: [260, 140], kind: switch, label: LAN}
  links: [a-sw, b-sw, c-sw]
tables:
  "BMCA":
    columns: [clock, priority1, clockClass, clockAccuracy, result]
    rows:
      - [A, "128", "248", "0xFE", "-"]
      - [B, "128", "6", "0x21", "-"]
      - [C, "128", "248", "0x21", "-"]
simulate:
  - caption: "Each clock sends Announces with its credentials, every 2 s by default."
    send:
      - path: [b, sw, a]
        label: "Announce"
        color: "#1c7ed6"
        pdu: {proto: PTP Announce, priority1: "128", clockClass: "6", clockAccuracy: "0x21", priority2: "128"}
        tag: [priority1, clockClass]
      - {path: [a, sw, c], label: "Announce", color: "#1c7ed6", at: 0.3}
      - {path: [c, sw, b], label: "Announce", color: "#1c7ed6", at: 0.6}
  - caption: "priority1 ties at 128. The next field, clockClass, differs: B is 6 (locked to a satellite reference), the others 248. Lower wins: B is grandmaster."
    tables: {"BMCA": {set: [[B, "128", "6", "0x21", grandmaster]]}}
  - caption: "B's Announces stop for three intervals (6 s). The others rerun the BMCA: A and C tie on class 248, and C's clockAccuracy 0x21 beats A's 0xFE. C takes over."
    links: {b:sw: down}
    tables: {"BMCA": {set: [[B, "128", "6", "0x21", "silent"], [C, "128", "248", "0x21", grandmaster]]}}
```

### Clocks in the path

On a long path, every switch and router adds queueing that differs by direction. PTP's answer is to
make the devices in the path take part:

| Clock | What it does |
|---|---|
| **ordinary clock** | one PTP port: a grandmaster, or a slave at the edge |
| **boundary clock** | a slave on one port and a master on the others: each hop is a fresh, short exchange, so errors don't add up across the network |
| **transparent clock** | forwards PTP messages but measures how long each spent inside it, the **residence time**, and adds it to the message's correctionField, which the slave subtracts |

The delay itself can be measured two ways. **End-to-end** (E2E): each slave measures the whole path
to its master with Delay_Req. **Peer-to-peer**, or peer delay: each port measures only its own link to its
neighbour, with Pdelay_Req and Pdelay_Resp sent to 224.0.0.107, which is never forwarded. Peer delay
reacts faster when paths change, but every device on the link must speak PTP.

```show
title: A transparent clock corrects for its own queue
text: A Sync crosses a PTP-aware switch that measures how long the message waited inside it.
simplifies: One switch and one message; real transparent clocks do this for every event message.
stage:
  nodes:
    gm: {at: [40, 130], kind: host, label: grandmaster}
    tc: {at: [260, 130], kind: switch, label: transparent clock}
    sl: {at: [480, 130], kind: host, label: slave}
  links: [gm-tc, tc-sl]
simulate:
  - caption: "The Sync enters the switch with correctionField 0."
    send:
      - path: [gm, tc]
        label: "Sync"
        color: "#1c7ed6"
        pdu: {proto: PTP Sync, correctionField: 0 ns}
  - caption: "It waits 8 µs in a busy queue. The switch measures that residence time and adds it to correctionField as the Sync leaves."
    send:
      - path: [tc, sl]
        label: "Sync (+8 µs)"
        color: "#2b8a3e"
        pdu: {proto: PTP Sync, correctionField: 8000 ns}
        new: [correctionField]
  - caption: "The slave subtracts the correction, so the switch's queue, which would differ by direction, no longer counts as path delay."
```

### Profiles

1588 is a toolbox, and industries pick a **profile** that fixes the options: message rates,
multicast or unicast, which delay mechanism. Telecom networks use the International
Telecommunication Union (ITU-T) profiles: G.8265.1 for frequency over unicast across ordinary
routers, and G.8275.1 for phase and time with every node a boundary clock. Power grids, broadcast
studios and data centres have their own.

```quiz
question: "Two clocks both send priority1 128 and clockClass 248. One has clockAccuracy 0x21, the other 0xFE. Which is grandmaster?"
choices:
  - text: "The one with 0x21: the first field that differs decides, and lower wins"
    correct: true
    why: "priority1 and clockClass tie; clockAccuracy is next, and 0x21 (within 100 ns) is lower than 0xFE (unknown)."
  - text: "The one with 0xFE, because higher values win"
    why: "Every BMCA field is lower-is-better."
  - text: "The one with the lower clockIdentity"
    why: "clockIdentity is the last tie-break; clockAccuracy already decided."
```

```quiz
question: "Why does a boundary clock stop errors adding up across a long network?"
choices:
  - text: "It's a slave on one port and a master on the others, so each hop is a fresh, short exchange"
    correct: true
    why: "Each short exchange sees only one link's queueing, not the whole path's."
  - text: "It forwards PTP messages faster"
    why: "It doesn't forward Syncs at all; it terminates them and sends its own."
  - text: "It adds residence time to the correctionField"
    why: "That's a transparent clock."
```

```quiz
question: "A plain switch sits between two PTP devices using peer delay. What happens?"
choices:
  - text: "Peer delay fails on that link: Pdelay messages go to 224.0.0.107, are never forwarded, and the switch doesn't answer"
    correct: true
    why: "Each port measures only its own link, so the device at the other end must speak PTP."
  - text: "It works, but less accurately"
    why: "Nothing answers the Pdelay_Req, so there's no measurement at all."
  - text: "The switch forwards the Pdelay messages to the next device"
    why: "224.0.0.107 is link-local and is never forwarded."
```

## Choosing

| | NTP | PTP |
|---|---|---|
| Typical accuracy | milliseconds (Internet), tens of µs (LAN) | sub-µs, tens of ns with hardware support |
| Timestamps | in software | ideally in the network card |
| Who sends first | the client asks | the master sends to all |
| Network needs | any IP network | best with PTP-aware switches and routers |
| Used for | servers, routers, logs, certificates | mobile radio, trading, power grids, broadcast |

Most networks run both: NTP for every device's clock, PTP where a microsecond matters.

```quiz
question: "A mobile operator needs neighbouring radio cells within about a microsecond. Which fits?"
choices:
  - text: "PTP with hardware timestamps and PTP-aware switches and routers"
    correct: true
    why: "That reaches sub-microsecond, tens of nanoseconds with full hardware support."
  - text: "NTP over the Internet"
    why: "That's milliseconds, a thousand times too coarse."
  - text: "NTP on a quiet LAN"
    why: "Tens of µs at best, with software timestamps: still too coarse."
```

## What goes wrong

- **Asymmetry.** The error no endpoint can see: half of any one-way difference becomes offset.
- **A wrong grandmaster.** A misconfigured clock with a better priority1 wins the BMCA, and every
  slave follows it.
- **No master in reach.** PTP multicast has a Time To Live of 1 and stops at the first router;
  slaves behind it hear nothing unless they ask by unicast.
- **A bad server.** An NTP client with only two servers can't tell which one is wrong. Three or more
  let it outvote one.
- **Software timestamps.** Noise of tens of microseconds, which looks like a clock error but isn't.

```show
title: PTP multicast stops at the first router
text: A master on one LAN, and a slave behind a router that doesn't speak PTP.
simplifies: One router; in practice any PTP-unaware router in the path has the same effect.
stage:
  nodes:
    gm: {at: [40, 130], kind: host, label: master}
    r1: {at: [260, 130], label: r1}
    sl: {at: [480, 130], kind: host, label: slave}
  links: [gm-r1, r1-sl]
simulate:
  - caption: "The master's Sync goes to multicast 224.0.1.129 with a Time To Live (TTL) of 1."
    send:
      - path: [gm, r1, sl]
        label: "Sync (multicast)"
        color: "#c92a2a"
        drop: "TTL 1, not forwarded"
        pdu: {proto: PTP Sync, Destination IP: 224.0.1.129, TTL: "1"}
  - caption: "The slave hears nothing and stays unsynchronised. It asks by unicast instead: a request for Syncs addressed to the master."
    send:
      - {path: [sl, r1, gm], label: "unicast request", color: "#1c7ed6"}
  - caption: "Unicast messages are routed like any other packet, so the master's Syncs now reach the slave."
    send:
      - {path: [gm, r1, sl], label: "Sync (unicast)", color: "#2b8a3e"}
```

```quiz
question: "A misconfigured lab clock is set to priority1 1. What happens on the LAN?"
choices:
  - text: "It wins the BMCA and every slave follows it, however bad its time"
    correct: true
    why: "priority1 is compared first and lower wins; quality only matters on a tie."
  - text: "The slaves ignore it because its clockClass is poor"
    why: "clockClass is only read if priority1 ties."
  - text: "Nothing, because the current grandmaster keeps its role"
    why: "Every clock reruns the comparison on every Announce; there's no incumbency."
```

## Seen in a running lab

In `services-device-management`, r1 (SR Linux) takes its time from the NTP server on `noc`
(`192.168.2.10`), which runs chrony. The server's view lists r1 as a client and counts its requests,
r1's own state shows the server's stratum and poll interval, and a capture shows one request and its
reply with the timestamps this lesson explains. Captured a minute after the lab's NTP task:

```text
noc# chronyc -n clients
Hostname                      NTP   Drop Int IntL Last     Cmd   Drop Int  Last
===============================================================================
192.168.2.1                     4      0   1   -    53       0      0   -     -
noc# chronyc tracking
Reference ID    : 7F7F0101 ()
Stratum         : 8
...
System time     : 0.000000000 seconds fast of NTP time
...
Root delay      : 0.000000000 seconds
Root dispersion : 0.000000000 seconds
...
r1# info from state / system ntp
    admin-state enable
    oper-state up
    synchronized 192.168.2.10
    ...
    server 192.168.2.10 {
        iburst true
        ...
        stratum 8
        ...
        poll-interval 64
    }
noc# tcpdump -nni eth1 -vv udp port 123
04:41:32.215364 IP (tos 0x88, ttl 64, id 35105, offset 0, flags [DF], proto UDP (17), length 76)
    192.168.2.1.46392 > 192.168.2.10.123: [udp sum ok] NTPv4, Client, length 48
	Leap indicator:  (0), Stratum 0 (unspecified), poll 6 (64s), precision 32
	Root Delay: 0.000000, Root dispersion: 0.000000, Reference-ID: (unspec)
	  Reference Timestamp:  0.000000000
	  Originator Timestamp: 0.000000000
	  Receive Timestamp:    0.000000000
	  Transmit Timestamp:   556835758.443520219 (1917-08-24T20:35:58Z)
	...
04:41:32.215441 IP (tos 0x0, ttl 64, id 28812, offset 0, flags [DF], proto UDP (17), length 76)
    192.168.2.10.123 > 192.168.2.1.46392: [udp sum ok] NTPv4, Server, length 48
	Leap indicator:  (0), Stratum 8 (secondary reference), poll 6 (64s), precision -25
	Root Delay: 0.000000, Root dispersion: 0.000000, Reference-ID: 0x7f7f0101
	  Reference Timestamp:  4005780091.071050709 (2026-12-09T04:41:31Z)
	  Originator Timestamp: 556835758.443520219 (1917-08-24T20:35:58Z)
	  Receive Timestamp:    4005780092.215364390 (2026-12-09T04:41:32Z)
	  Transmit Timestamp:   4005780092.215421879 (2026-12-09T04:41:32Z)
	...
```

On noc, r1 (`192.168.2.1`, its address on this LAN) has sent 4 NTP packets, on average 2^1 = 2
seconds apart (the `Int` column is a power of two): that is the `iburst` start, a quick burst
instead of one packet per poll. noc itself isn't synchronised to any server. Its reference ID
`7F7F0101` is `127.127.1.1` in hex, and it serves its own clock at stratum 8 (`local stratum 8` in its
configuration), so its offset, root delay and root dispersion are all zero. r1 reports itself
synchronised to noc at stratum 8, polling every 64 seconds.

In the capture, the client request (mode Client) has stratum 0 and every timestamp zero except the
Transmit Timestamp, and even that is no real time (it decodes to 1917). r1's NTP client, chrony,
doesn't reveal its own clock in requests; it sends a random number there and remembers its real send
time (t1) itself. The server copies that number into the reply's Originator Timestamp, which lets
the client match reply to request. The reply's Receive Timestamp is t2 and its Transmit Timestamp
t3: 57 microseconds apart (`.215364` to `.215421`), the time noc took to answer. The client notes
t4 when the reply arrives, and has all four timestamps for the delay and offset sums.

In `services-ptp`, `ptp4l` logs, for each Sync it uses, the offset it measured from its master and the
mean path delay, the two outputs of the four-timestamp sum. Captured on c3 after the lab's Task 4,
which makes c2 a boundary clock that c3 can follow:

```text
c3# cat /var/log/ptp4l.log
ptp4l[84590.662]: port 1 (eth1): INITIALIZING to LISTENING on INIT_COMPLETE
...
ptp4l[84596.707]: selected local clock aac1ab.fffe.0049ee as best master
ptp4l[84636.143]: port 1 (eth1): new foreign master aac1ab.fffe.975371-2
ptp4l[84640.143]: selected best master clock aac1ab.fffe.6ed2b3
ptp4l[84640.143]: foreign master not using PTP timescale
ptp4l[84640.143]: port 1 (eth1): LISTENING to UNCALIBRATED on RS_SLAVE
ptp4l[84641.142]: port 1 (eth1): UNCALIBRATED to SLAVE on MASTER_CLOCK_SELECTED
ptp4l[84643.143]: master offset        458 s2 freq    +145 path delay       833
ptp4l[84645.143]: master offset        344 s2 freq      +0 path delay       948
ptp4l[84647.143]: master offset        448 s2 freq    +104 path delay      1052
ptp4l[84649.143]: master offset        376 s2 freq     -41 path delay      1041
ptp4l[84651.144]: master offset        407 s2 freq     +20 path delay      1051
...
```

The state lines tell the story. c3's port starts `LISTENING`, and with no one else to hear, c3 picks
its own clock as best master. Once c2 starts sending Announce messages, c3 hears a "foreign master"
(c2's clock ID, port 2), runs the best master comparison and selects the grandmaster that c2 passes
on (`...6ed2b3`, not c2's own ID: a boundary clock relays the grandmaster's identity). The port moves
to `UNCALIBRATED` and, a second later, `SLAVE`.

From then on each line is one measurement, here every
two seconds: `master offset` in nanoseconds, the servo state (`s2`, locked), the frequency correction
the servo asks for in parts per billion, and the mean `path delay` in nanoseconds, about one
microsecond on this virtual cable. The offsets wander by hundreds of nanoseconds even though, as the
lab's caveat says, every node shares one Linux clock and the true offset is zero: that wander is
timestamping noise from software timestamps in containers, and because the clock is shared, ptp4l
measures it but never corrects anything.

## Check your understanding

1. t1 = 50.000, t2 = 50.020, t3 = 50.021, t4 = 50.011 (seconds, NTP-style). What are the delay
   and offset?

   <details class="deeper"><summary>Answer</summary>

   Delay = (50.011 − 50.000) − (50.021 − 50.020) = 0.010 s. Offset = ((0.020) + (50.021 − 50.011)) ÷ 2
   = (0.020 + 0.010) ÷ 2 = 0.015 s: the server is 15 ms ahead.

   </details>

2. A slave's path to its master takes 1 ms one way and 5 ms back. How big is the offset error, and
   which way?

   <details class="deeper"><summary>Answer</summary>

   Half the asymmetry, 2 ms. The slave measures a mean delay of 3 ms, so it believes the Sync took
   3 ms when it took 1 ms. It computes an offset of (1 − 5) ÷ 2 = −2 ms, "I'm 2 ms behind", and
   moves its clock forward: it ends up 2 ms **ahead** of the master.

   </details>

3. Two clocks on a LAN both send Announces with priority1 128 and clockClass 248. One has
   clockAccuracy 0x21, the other 0xFE. Which becomes grandmaster?

   <details class="deeper"><summary>Answer</summary>

   The one with 0x21: priority1 and clockClass tie, and the first difference, clockAccuracy, is lower
   for it.

   </details>

4. Why does peer-to-peer delay need every device on the link to speak PTP, while end-to-end
   doesn't?

   <details class="deeper"><summary>Answer</summary>

   Peer-delay messages go to 224.0.0.107 and are never forwarded: each must be answered by the device
   at the other end of the link. A plain switch would neither answer nor pass them on. End-to-end
   messages travel the whole path, so plain devices in between just forward them, along with their
   queueing.

   </details>

## Where you'll see this

- `services-device-management`: NTP on a router, strata, and `iburst`.
- `services-ptp`: the four messages, the BMCA, unicast through a router, and a boundary clock.

## Reference

- [RFC 5905 §7.3](https://www.rfc-editor.org/rfc/rfc5905#section-7.3): the NTP packet header (figure)
- [RFC 5905](https://www.rfc-editor.org/rfc/rfc5905): NTP version 4: strata, timestamps, the offset and delay (§8), poll intervals, clock filter and selection
- [RFC 8915](https://www.rfc-editor.org/rfc/rfc8915): Network Time Security
- [chrony documentation](https://chrony-project.org/doc/4.5/chrony.conf.html): `iburst`, `makestep`, slewing and stepping
- [IEEE 1588-2008](https://standards.ieee.org/ieee/1588/4355/): PTP version 2: messages, the BMCA (§9.3), delay mechanisms (§11), boundary and transparent clocks (§10)
- [linuxptp ptp4l documentation](https://linuxptp.nwtime.org/documentation/ptp4l/): default intervals, timeouts and multicast addresses
- [IANA multicast addresses](https://www.iana.org/assignments/multicast-addresses/multicast-addresses.xhtml): 224.0.1.129 and 224.0.0.107
- [ITU-T G.8271](https://www.itu.int/rec/T-REC-G.8271), [G.8265.1](https://www.itu.int/rec/T-REC-G.8265.1), [G.8275.1](https://www.itu.int/rec/T-REC-G.8275.1): telecom timing requirements and PTP profiles
- [RFC 5905 §7.3, §10, §11](https://www.rfc-editor.org/rfc/rfc5905#section-7.3): the NTP packet, clock filter and selection algorithms
- [BIPM, CGPM 2022 Resolution 4](https://www.bipm.org/en/cgpm-2022/resolution-4): ending leap seconds by 2035
- [IERS Bulletin C](https://datacenter.iers.org/data/latestVersion/bulletinC.txt): leap seconds and the current TAI − UTC offset
- [RFC 8633 §3.2, §3.7.1](https://www.rfc-editor.org/rfc/rfc8633#section-3.2): how many servers, and the trouble with mixing smeared and unsmeared servers
- [Google Public NTP, leap smear](https://developers.google.com/time/smear): the 24-hour linear smear
- [LWN, Leaping seconds and looping servers](https://lwn.net/Articles/504744/) (2012): Linux busy loops after the June 2012 leap second
- [ntpd documentation](https://www.ntp.org/documentation/4.2.8-series/ntpd/): 128 ms step threshold; [RFC 5905 §11.3](https://www.rfc-editor.org/rfc/rfc5905#section-11.3): the 1,000 s panic threshold
- [chronyc(1)](https://chrony-project.org/doc/4.5/chronyc.html): `makestep`, source states; `clients` (the `Int` column is a power of two in seconds) and `tracking` (the reference ID of an IPv4 source is its address)
- [chrony news, release 2.3](https://chrony-project.org/news.html): "Don't reveal local time and synchronisation state in client packets" (the random Transmit Timestamp in r1's requests)
- [ptp4l(8)](https://linuxptp.nwtime.org/documentation/ptp4l/): servo and step-threshold options
