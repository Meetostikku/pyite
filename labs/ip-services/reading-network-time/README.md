# Agreeing on the time: NTP and PTP

## Introduction

**Why time matters.** Logs from two routers are only comparable if their clocks agree. Certificates fail if a clock is
far enough off. Time-division mobile radio cells need phase accuracy of about a microsecond and
a half (class 4 in [G.8271, per Calnex's summary](https://calnexsolutions.atlassian.net/wiki/spaces/GDW/pages/9437354/ITU-T+G.8271+%28General%29+One-Page+Summary)).
European Union rules require the fastest algorithmic traders to timestamp
events to within 100 microseconds of Coordinated Universal Time ([Meinberg's summary](https://blog.meinbergglobal.com/2016/07/26/mifid-ii-faq-meinberg/)).

**What this lesson covers.** This lesson
explains how computers agree on the time across an Internet Protocol (IP) network. It covers the
Network Time Protocol (NTP) and the Precision Time Protocol (PTP). It has no commands;
`services-device-management` and `services-ptp` run both.

**Where NTP came from.** NTP dates from 1985, when the early Internet's way of asking for the
time couldn't tell how long the answer had taken to arrive. "Where NTP came from", at the start of
the NTP section, tells that story, because the rest of the section builds on the timestamps it
introduces.

**Where PTP came from.** PTP grew out of measurement and control equipment, not the
Internet's timekeepers. The National Institute of Standards and Technology (NIST) tells the story:
by November 2000 there was "sufficient interest in starting a standardization activity on clock
synchronization", and a committee of engineers "from the automation, robotics, test and
measurement, and time keeping industry" first met in April 2001. With IEEE sponsorship, the
standard was approved on September 12, 2002 and published that November.

Its target was "the
clock synchronization requirements of measurement and control systems", with accuracies "often in
the sub-microsecond range" ([NIST, Introduction to IEEE 1588](https://www.nist.gov/el/intelligent-systems-division-73500/introduction-ieee-1588)).

John Eidson, who chaired the IEEE 1588 working group for the 2002 edition, compared the protocols in a
2005 tutorial. IEEE 1588 targets "groups of relatively stable components, locally networked (a few
subnets)", with sub-microsecond accuracy; NTP targets "autonomous systems widely dispersed on the
Internet", with accuracy of a few milliseconds, and the Global Positioning System (GPS) targets "autonomous, widely dispersed
systems" ([Eidson, 2005](https://www.nist.gov/document/tutorial-basicpdf), pages 5 and 7; [IEEE Instrumentation and Measurement
Society](https://ieee-ims.org/contact/john-c-eidson)).

**Where this lesson fits.** It follows `services-reading-management-plane`, whose logs only line up
when clocks agree. `services-device-management` then sets up NTP on a router, and `services-ptp`
builds a PTP network and measures it.

## Before you start

- The IP services primer: what NTP is for, and what a stratum is.
- From the Basics module: IP addresses, UDP and its ports, and the difference between unicast and
  multicast.

## Why clocks disagree

Every computer counts time with an **oscillator**, usually a quartz crystal, and no two run at
exactly the same rate. A clock that runs off by 20 parts per million (ppm) is 1.7 seconds a day wrong (20 ppm is this lesson's example; NTP itself assumes a frequency tolerance of 15 ppm, "about 1.3 s per day", [RFC 5905 §9.2](https://www.rfc-editor.org/rfc/rfc5905.html#section-9.2)). A few ppm doesn't sound like much, but it adds up.

Two clocks differ in two ways:

- **Offset**: how far apart they are right now.
- **Frequency error**: how fast that gap grows.

Correcting the offset once isn't enough, because the frequency error opens it again. A
synchronized clock is **steered**: its offset is measured again and again, and both its time and
its rate are nudged until both errors stay near zero.

```play
show: next
say: >-
  Every computer counts time with an oscillator, usually a quartz crystal, and no two crystals run at exactly
  the same rate. A typical crystal is off by up to around 20 parts per million, and the error changes with
  temperature. That doesn't sound like much, but it's 1.7 seconds a day. So two clocks differ in two ways.
  The offset is how far apart they are right now: here, r1 is 1.7 seconds ahead. The frequency error, the
  rate error on this card, is how fast that gap grows. Correct the offset once, and r1 is right for a moment.
  But the rate error is still there, so a day later it's 1.7 seconds ahead again. That's why a synchronized
  clock is steered. Its offset is measured again and again, and both its time and its rate are nudged until
  both errors stay near zero.
card: [{still: 0}, ~, ~, ~, ~, ~, 2, ~, 3, ~]
mark:
  - "r1 (20 ppm fast)"
  - [rate error, "+20 ppm"]
  - [offset, "+1.7 s"]
  - [offset, rate error]
  - [offset, "+1.7 s"]
  - [rate error, "+20 ppm"]
  - [offset, "0 → +1.7 s next day"]
  - [offset, "0 → +1.7 s next day", rate error, "+20 ppm"]
  - [time server, "r1 (20 ppm fast)"]
  - [offset, "≈ 0", rate error, "≈ 0 ppm"]
```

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

```play
zoom: next
say: >-
  Time itself has more than one scale. UTC, Coordinated Universal Time, is civil time, and it has occasional
  leap seconds. TAI, International Atomic Time, never jumps, and it has been 37 seconds ahead of UTC since
  2017. NTP counts seconds from 1900, in UTC. PTP counts from 1970, in TAI, so the two protocols also have to
  agree on which scale they mean.
mark:
  - [UTC (Coordinated Universal Time), TAI (International Atomic Time)]
  - [UTC (Coordinated Universal Time), "civil time, with occasional leap seconds"]
  - [TAI (International Atomic Time), "never jumps; 37 seconds ahead of UTC since 2017"]
  - [UTC (Coordinated Universal Time), "NTP, in seconds from 1900"]
  - [TAI (International Atomic Time), "PTP, from 1970"]
```

| Time scale | What it is | Who counts in it |
|---|---|---|
| UTC (Coordinated Universal Time) | civil time, with occasional leap seconds | NTP, in seconds from 1900 |
| TAI (International Atomic Time) | never jumps; 37 seconds ahead of UTC since 2017 | PTP, from 1970 |

<details class="deeper"><summary>Going deeper: leap seconds, smearing and the 2036 rollover</summary>

A **leap second** is an extra second, 23:59:60, inserted at the end of a June or December when the
Earth's rotation has drifted far enough from atomic time. Twenty-seven have been added since 1972,
the last on 31 December 2016. NTP warns of one in advance with the two **Leap Indicator** bits of
every packet (`01`: the last minute of today has 61 seconds); PTP with the `leap61` flag in its
Announce messages. Software that met a 61-second minute has crashed real systems: at the June 2012 leap
second, a Linux kernel bug made timers expire in a loop and load spiked on affected servers ([LWN](https://lwn.net/Articles/504744/)).

Some operators avoid the jump by **smearing**. Google's NTP servers, for example, smear
over 24 hours around the leap (noon to noon UTC, [Google](https://developers.google.com/time/smear)), so clients never see 23:59:60. Smearing is
fine as long as *every* server a client uses smears the same way.

A client given one smeared and one unsmeared server sees them disagree
and may be unable to pick a correct source ([RFC 8633 §3.2](https://www.rfc-editor.org/rfc/rfc8633.html#section-3.2)). In 2022 the General Conference on Weights and
Measures decided to widen the allowed gap between atomic time and the Earth's rotation in or before
2035, and asked for a new limit that keeps UTC continuous for at least a century ([CGPM 2022 Resolution 4](https://www.bipm.org/en/cgpm-2022/resolution-4)).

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

```play
zoom: next
say: >-
  A client can't look at the server's clock. It can only send a message and get one back, and every message
  takes time to cross the network. Both NTP and PTP solve this the same way: four timestamps, two on each
  clock. The request leaves the client at t1, on the client's clock. It arrives at the server at t2, on the
  server's clock. The server's reply leaves at t3, again on the server's clock, and carries t2 and t3 back.
  The reply arrives at the client at t4, on the client's clock.
mark:
  - [client (or slave), server (or master)]
  - [request, "reply carrying t2, t3"]
  - ["t1: request leaves (client's clock)", "t2: request arrives (server's clock)", "t3: reply leaves (server's clock)", "t4: reply arrives (client's clock)"]
  - ["t1: request leaves (client's clock)", request]
  - "t2: request arrives (server's clock)"
  - ["t3: reply leaves (server's clock)", "reply carrying t2, t3"]
  - "t4: reply arrives (client's clock)"
```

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

```play
zoom: next
say: >-
  From the four times come two numbers. The round-trip delay is the time away, t4 minus t1, minus the time
  the server held it, t3 minus t2. The offset is t2 minus t1, plus t3 minus t4, all divided by two. It says
  how far the server's clock is ahead of the client's.
mark:
  - [Round-trip delay, Offset]
  - [Round-trip delay, (t4 − t1) − (t3 − t2), "the time away, minus the time the server held it"]
  - [Offset, ((t2 − t1) + (t3 − t4)) ÷ 2]
  - [Offset, ((t2 − t1) + (t3 − t4)) ÷ 2, how far the server's clock is ahead of the client's]
```

| Result | Formula | In words |
|---|---|---|
| **Round-trip delay** | (t4 − t1) − (t3 − t2) | the time away, minus the time the server held it |
| **Offset** | ((t2 − t1) + (t3 − t4)) ÷ 2 | how far the server's clock is ahead of the client's |

A worked example, in seconds: t1 = 10.000, t2 = 10.105, t3 = 10.106, t4 = 10.011. The delay is
0.011 − 0.001 = 0.010 s. The offset is (0.105 + 0.095) ÷ 2 = 0.100 s: the server is 100 ms ahead,
so the client is 100 ms slow.

```play
show: next
say: >-
  Here's a worked example, in seconds. The request leaves at t1, 10.000 on the client's clock. It arrives at
  t2, 10.105 on the server's clock, and the server replies at t3, 10.106, carrying both back. So the client
  now holds t1, t2 and t3. The reply arrives at t4, 10.011 on the client's clock. The delay is the time
  away, 0.011 seconds, minus the millisecond the server held it: 0.010 seconds, or 10 milliseconds. The
  offset is 0.105 plus 0.095, divided by two: 0.100 seconds. So the server is 100 milliseconds ahead, and
  the client is 100 milliseconds slow.
card: [{still: 0}, 1, 2, ~, 3, ~, ~, ~]
mark:
  - [client, server]
  - client
  - server
  - [t1, "10.000", t2, "10.105", t3, "10.106", client, server]
  - (none)
  - [t4, "10.011", result, "delay 10 ms, offset +100 ms"]
  - [result, "delay 10 ms, offset +100 ms"]
  - [result, "delay 10 ms, offset +100 ms"]
```

```show
title: Four timestamps, worked through
text: "A client measures a server it can't see. The numbers are the worked example's textbook values, not a measurement; the next card is a real exchange."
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

```play
show: next
say: >-
  Here's one real exchange, captured with tcpdump in a run of the services-device-management lab. r1 asks
  noc on UDP port 123. Its Transmit field reads a date in 1929: that's not r1's clock, but a value r1 can
  recognize, so its real t1 never leaves r1. noc stamps when the request arrived, t2, and when its answer
  left, t3, 0.8 milliseconds later. It copies r1's value back as the Originator, so r1 can match the answer
  to its question. r1 adds its own t1 and t4, and works out the delay and the offset. One sample isn't
  enough to trust, so the next requests come two seconds apart: that's iburst.
card: [{still: 0}, 1, ~, 2, ~, 3, ~]
mark:
  - ["r1 (client)", "noc (stratum 8)"]
  - "r1 (client)"
  - "what time is it? (client, poll 64 s)"
  - "t2 .435746, t3 .436559 (server)"
  - "t2 .435746, t3 .436559 (server)"
  - "1 sample"
  - "1 sample"
```

```show
title: One NTP exchange in a real run
text: "tcpdump -vv on noc in a run of services-device-management (Task 4): r1's first request and noc's answer, with the timestamps they carry."
simplifies: "Two packets of the first four, trimmed to stratum and timestamps, shown as UTC to the microsecond. t4, when the answer reaches r1, is only on r1, so it isn't shown."
scene:
  type: ladder
  from: "services-device-management, tcpdump 4.99 -vv on noc eth1 after Task 4"
  parties: [{r1: "r1 (client)"}, {noc: "noc (stratum 8)"}]
simulate:
  - caption: "r1 asks UDP port 123 on noc. Its Transmit field reads 1929-03-30: not r1's clock but a value r1 can recognize, so its real t1 never leaves r1."
    send: [{from: r1, to: noc, label: "what time is it? (client, poll 64 s)", pdu: {proto: NTPv4 client, Dest port: "123", Stratum: 0 (unspecified), Transmit: "1929-03-30T12:01:03Z"}, tag: [Transmit]}]
  - caption: "noc stamps when the request arrived (t2 = 15:29:12.435746) and when its answer left (t3 = .436559), 0.8 ms later, and copies r1's value back as Originator, so r1 can match the answer to its question."
    send: [{from: noc, to: r1, label: "t2 .435746, t3 .436559 (server)", pdu: {proto: NTPv4 server, Stratum: "8", Originator: "1929-03-30T12:01:03Z", Receive (t2): "15:29:12.435746", Transmit (t3): "15:29:12.436559"}, new: [Receive (t2), Transmit (t3)], tag: [Receive (t2), Transmit (t3)]}]
  - caption: "r1 adds its own t1 and t4 and works out the delay and the offset (the formula on the card before). One sample isn't enough to trust; the next requests come two seconds apart (iburst)."
    mark: {r1: {text: "1 sample", tone: info}}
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

```play
show: next
think: 4
wait: 1
say: >-
  The offset formula rests on one assumption: the trip took as long each way. Here the two clocks are
  exactly in step, but the request takes 2 milliseconds and the reply 6. The request leaves at t1, 0.000,
  and arrives at t2, 0.002. The server answers at once, so t3 is 0.002 too. The reply waits in a busy queue
  and arrives at t4, 0.008: a total delay of 8 milliseconds, measured correctly. The clocks agree, so what
  offset will the client compute?
card: [{still: 0}, ~, 1, ~, 2, ~]
mark: [[client, server (same time)], [server (same time), 2 ms / 6 ms], client, server (same time), client, ~]
```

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

```play
show: Asymmetry hides in the offset
say: >-
  Minus 2 milliseconds. The client concludes it's 2 milliseconds fast, though the clocks agree: half the 4
  millisecond asymmetry became offset error. Nothing at the endpoints can tell, so no protocol can measure
  asymmetry from the endpoints alone.
card: [3, ~, ~]
mark: [client, [client, 2 ms / 6 ms], [client, server (same time)]]
```

```play
zoom: next
say: >-
  Asymmetry comes from four places. Queues that are fuller in one direction than the other, such as a busy
  upload. Routes that differ by direction. Links with different speeds each way. And timestamps taken at
  different depths in each machine's software. The whole craft of precise timing is removing those sources,
  one by one.
mark:
  - [queues fuller in one direction, routes that differ by direction, links with different speeds each way, timestamps taken at different depths in each machine's software]
  - queues fuller in one direction
  - routes that differ by direction
  - links with different speeds each way
  - timestamps taken at different depths in each machine's software
  - [queues fuller in one direction, routes that differ by direction, links with different speeds each way, timestamps taken at different depths in each machine's software]
```

```mermaid
flowchart LR
  q[queues fuller in one direction] --> a[asymmetry: half becomes offset error]
  r[routes that differ by direction] --> a
  l[links with different speeds each way] --> a
  t[timestamps taken at different depths in each machine's software] --> a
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

### Where NTP came from

On the early-1980s Internet, a computer could ask another for the time with the **Time Protocol**
(RFC 868, 1983). The answer was a single number, whole seconds since 1900, with nothing to measure
how long it had taken to arrive. David Mills, who had published his first clock-synchronization
protocol in 1981 (RFC 778), later recalled that time across the Internet of those years was good
to hundreds of milliseconds.

```play
show: next
say: >-
  Where did NTP come from? On the early Internet, a computer could ask another for the time with the Time
  Protocol, RFC 868, from 1983. The answer was a single number, whole seconds since 1900, with nothing to
  measure how long it had taken to arrive. David Mills later recalled that time across the Internet of the
  early 1980s was good to hundreds of milliseconds. In September 1985, his RFC 958 defined the Network Time
  Protocol: the request carries t1, and the reply brings t1 back with the server's t2 and t3, so the client
  can measure the trip and correct for it. A few primary servers took their time by wire or radio from
  national time standards, and everyone else followed them. By 1997, a survey found over 38,000 NTP servers
  and clients.
card: [{still: 0}, 1, ~, 2, 3, 4, 5]
mark: [(none), [client, server], ["Time Protocol, RFC 868 (1983)", "whole seconds, trip not measured"], ["early 1980s", "hundreds of milliseconds"], ["NTP, RFC 958 (1985)", "delay and offset measured"], [radio clock, primary server], ["1997 survey", "over 38,000 NTP servers and clients"]]
```

```show
title: From whole seconds to measured trips
text: A client asks a server for the time, first with the 1983 Time Protocol, then with the 1985 Network Time Protocol.
simplifies: One client and one server stand for the early Internet; the radio clock stands for any wired or radio link to a national time standard.
stage:
  nodes:
    ref: {at: [40, 130], kind: host, label: radio clock}
    srv: {at: [300, 130], kind: host, label: primary server}
    cli: {at: [560, 130], kind: host, label: client}
  links: [ref-srv, srv-cli]
tables:
  "the client's time":
    columns: [source, what it gets]
    rows: []
simulate:
  - caption: "Time Protocol (1983): the client asks, and the reply is whole seconds since 1900. Nothing measures the trip."
    send:
      - {from: cli, to: srv, label: "what time is it?", color: "#1c7ed6"}
      - {from: srv, to: cli, label: seconds since 1900, color: "#c92a2a", at: 1.2}
    tables: {"the client's time": {set: [["Time Protocol, RFC 868 (1983)", "whole seconds, trip not measured"]]}}
  - caption: "Mills recalled that time across the early-1980s Internet was good to hundreds of milliseconds."
    tables: {"the client's time": {set: [[early 1980s, hundreds of milliseconds]]}}
  - caption: "NTP (RFC 958, 1985): the request carries t1, the reply brings t1, t2 and t3, and the client notes t4. Delay and offset follow."
    send:
      - {from: cli, to: srv, label: t1, color: "#1c7ed6"}
      - {from: srv, to: cli, label: "t1, t2, t3", color: "#2b8a3e", at: 1.2}
    tables: {"the client's time": {set: [["NTP, RFC 958 (1985)", "delay and offset measured"]]}}
  - caption: "A few primary servers take their time by wire or radio from national standards; other hosts follow them."
    send:
      - {from: ref, to: srv, label: national standard, color: "#868e96"}
  - caption: "By 1997, a survey found over 38,000 NTP servers and clients. Today NTP is typically good to a few milliseconds over the Internet."
    tables: {"the client's time": {set: [[1997 survey, "over 38,000 NTP servers and clients"]]}}
```

In September 1985, Mills's RFC 958 defined the **Network Time Protocol (NTP)**. Its design
decision: **every message carries timestamps, so the client measures the round trip and corrects
for it, and a few servers tied to national time standards serve everyone else**. RFC 958 already
gives the delay and offset formulas of the last Part.

Its primary reference clocks were
synchronized by wire or radio; hosts that took time from them over NTP were secondary references.
A host could even report its source as "eyeball-and-wristwatch". That split grew into the strata
below, and NTP kept the Time Protocol's count of seconds from 1900.

```play
zoom: next
say: >-
  So the design decision was this. Every message carries timestamps, so the client measures the round trip
  and corrects for it. And a few servers tied to national time standards serve everyone else. RFC 958
  already gives the delay and offset formulas of the last Part. Hosts that took their time from the primary
  clocks over NTP were secondary references, and that split grew into the strata below.
mark: [(none), ["every message carries timestamps", "the client measures the round trip and corrects for it"], ["primary reference clocks: by wire or radio to national standards", "secondary references: hosts that follow them over NTP"], "the client measures the round trip and corrects for it", ["secondary references: hosts that follow them over NTP", "today: the strata"]]
```

```mermaid
flowchart LR
  T["every message carries timestamps"] --> M["the client measures the round trip and corrects for it"]
  P["primary reference clocks: by wire or radio to national standards"] --> S["secondary references: hosts that follow them over NTP"]
  S --> N["today: the strata"]
```

### A hierarchy of servers

NTP (Request for Comments (RFC) 5905) runs over the User Datagram Protocol (UDP), port 123.
Servers form layers called **strata**:

```play
zoom: next
say: >-
  NTP servers form layers called strata. Stratum 0 is a reference clock itself, a satellite receiver or an
  atomic clock, and it's never on the network. A server with a stratum 0 clock attached is stratum 1. A
  server that follows stratum 1 servers is stratum 2. Each step adds one, up to 15, and 16 means not
  synchronized. A lower stratum isn't necessarily more accurate, only closer to a reference: a nearby stratum
  3 server can beat a distant stratum 1.
mark:
  - ["0", "1", "2", "…", "16"]
  - ["0", "a reference clock itself: a satellite receiver or an atomic clock (never on the network)"]
  - ["1", "a server with a stratum 0 clock attached"]
  - ["2", "a server that follows stratum 1 servers"]
  - ["…", "each step adds one, up to 15", "16", "not synchronized"]
  - ["1", "a server with a stratum 0 clock attached", "…", "each step adds one, up to 15"]
```

| Stratum | Meaning |
|---|---|
| 0 | a reference clock itself: a satellite receiver or an atomic clock (never on the network) |
| 1 | a server with a stratum 0 clock attached |
| 2 | a server that follows stratum 1 servers |
| … | each step adds one, up to 15 |
| 16 | not synchronized |

```play
show: Strata down a hierarchy
say: >-
  Follow one chain down the hierarchy. A GPS receiver is stratum 0: a reference clock, attached by cable,
  not on the network. The server it feeds is stratum 1. A server following it over UDP port 123 reports
  stratum 2 in its replies. r1 follows that server, and becomes stratum 3. Each hop adds one.
card: [{still: 0}, 1, ~, 2, 3, ~]
mark:
  - [GPS receiver (0), server (stratum 1), server (stratum 2), r1 (stratum 3)]
  - GPS receiver (0)
  - server (stratum 1)
  - server (stratum 2)
  - r1 (stratum 3)
  - [server (stratum 1), server (stratum 2), r1 (stratum 3)]
```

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

The fields this lesson uses most:

```play
zoom: next
say: >-
  Every NTP message, request or reply, has the same 48-byte layout, and travels over UDP port 123. Mode says
  who sent it: 3 for a client, 4 for a server. Stratum is the sender's distance from a reference clock. Poll
  is the poll interval as a power of two: 6 means 64 seconds. A reply carries the client's t1 back, in the
  Origin Timestamp. And it adds t2, in the Receive Timestamp, and t3, in the Transmit Timestamp.
mark:
  - (none)
  - [Mode, "3 client, 4 server"]
  - [Stratum, the sender's distance from a reference clock]
  - [Poll, "log2 of the poll interval: 6 is 64 s"]
  - [Origin Timestamp, "t1, echoed back from the request"]
  - [Receive Timestamp, "t2, request arrived at the server", Transmit Timestamp, "t3, reply left the server"]
```

| Field | In a reply |
|---|---|
| Mode | 3 client, 4 server |
| Stratum | the sender's distance from a reference clock |
| Poll | log2 of the poll interval: 6 is 64 s |
| Origin Timestamp | t1, echoed back from the request |
| Receive Timestamp | t2, request arrived at the server |
| Transmit Timestamp | t3, reply left the server |

<details class="deeper"><summary>Going deeper: the 48-byte NTP packet</summary>

Every NTP request and reply is the same 48-byte structure (RFC 5905 §7.3), sent over UDP port 123:

| Field | Size | Meaning |
|---|---|---|
| `LI` | 2 bits | leap indicator: `00` none, `01` 61-second minute today, `10` 59-second, `11` unsynchronized |
| `VN` | 3 bits | version, 4 |
| Mode | 3 bits | `3` client, `4` server, `1` and `2` symmetric peers, `5` broadcast |
| Stratum | 8 bits | the sender's stratum; `0` in a reply marks a Kiss-o'-Death |
| Poll | 8 bits | log2 of the poll interval: `6` = 64 s |
| Precision | 8 bits | log2 of the clock's resolution: `-20` ≈ 1 µs |
| Root Delay | 32 bits | round trip from the sender all the way to its stratum 1 source |
| Root Dispersion | 32 bits | the sender's error budget to that source |
| Reference ID | 32 bits | stratum 1: a code like `GPS` (Global Positioning System); otherwise the IPv4 address of the server the sender follows |
| Reference Timestamp | 64 bits | when the sender's clock was last set |
| Origin Timestamp | 64 bits | in a reply: the client's t1, echoed back |
| Receive Timestamp | 64 bits | t2 |
| Transmit Timestamp | 64 bits | t3 (in a request: t1) |

Each timestamp is 32 bits of seconds since 1900 and 32 bits of fraction, a resolution of about
232 picoseconds. The client checks that the reply's Origin Timestamp equals the t1 it sent; a reply
that doesn't match is dropped ([RFC 5905 §8](https://www.rfc-editor.org/rfc/rfc5905.html#section-8)). That check is the basic protection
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
    gps: {at: [40, 60], kind: host, label: GPS receiver (0)}
    s1: {at: [400, 60], kind: host, label: server (stratum 1)}
    s2: {at: [400, 230], kind: host, label: server (stratum 2)}
    r1: {at: [40, 230], label: r1 (stratum 3)}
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
  - caption: "r1 follows it and becomes stratum 3. Each hop adds one; 16 means not synchronized."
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

At start-up, `iburst` sends a quick burst of requests instead of one, so a client is
synchronized sooner ([chrony](https://chrony-project.org/doc/4.5/chrony.conf.html)).

```play
zoom: next
say: >-
  An NTP client doesn't trust one answer. It polls each configured server, every 64 seconds at first,
  stretching to 1,024 as the clock settles. It filters each server's recent samples, preferring those with
  the smallest round-trip delay, since a short trip leaves less room for asymmetry. It selects: it compares
  servers, and throws out any whose time can't be right given the others, a falseticker. Then it combines
  the survivors, and disciplines the local clock. At start-up, iburst sends the first few polls about two
  seconds apart, so a client is synchronized in seconds instead of minutes.
mark:
  - (none)
  - [1. Poll, "each server, every 64 s at first, stretching to 1,024 s"]
  - [2. Filter, "each server's samples: prefer the smallest round-trip delay"]
  - [3. Select, "throw out any server whose time can't be right (a falseticker)"]
  - [4. Combine, "the survivors, and discipline the local clock"]
  - [at start-up, "iburst: the first few polls about 2 s apart"]
```

| Step | What the client does |
|---|---|
| 1. Poll | each server, every 64 s at first, stretching to 1,024 s |
| 2. Filter | each server's samples: prefer the smallest round-trip delay |
| 3. Select | throw out any server whose time can't be right (a falseticker) |
| 4. Combine | the survivors, and discipline the local clock |
| at start-up | `iburst`: the first few polls about 2 s apart |

<details class="deeper"><summary>Going deeper: how NTP picks the truth among several servers</summary>

**Clock filter.** For each server, the client keeps the last eight samples and uses the one with the
lowest delay, since a sample that waited in a queue carries more asymmetry error. It also tracks
**jitter**, how much the samples disagree.

**Selection (an intersection algorithm).** Each server's answer is not a point but an interval:
its offset, plus or minus its **root distance**. The root distance is half its root delay, plus its
root dispersion and the error of this measurement. The true time must lie inside a correct
server's interval. The client looks for the largest group of servers whose intervals overlap; any
server outside that overlap is a **falseticker**. With three servers, one wrong one is outvoted.

With two that disagree, there's no majority. That is why configuring exactly two servers is discouraged. RFC 8633 §3.2
recommends at least four, so that one can fail and three still remain.

**Clustering and combining.** The survivors are ranked by their jitter and root distance, outliers
are trimmed, and a weighted average of the rest gives the final offset. One survivor becomes the
**system peer**, the server the client reports as its source, and the client's stratum is that
server's plus one.

**Discipline.** The offset feeds a feedback control loop
that adjusts both the clock's time and its rate. Over hours it learns the crystal's frequency
error, stored by ntpd and chrony in a **drift file**, so after a reboot the clock is close to right
before the first poll. ntpd steps if the offset exceeds 128 ms and gives up if it exceeds 1,000 s
(the "panic threshold"); chrony steps only where `makestep` allows, usually just at start-up.

</details>

```play
show: next
say: >-
  Here r1 polls three servers, and one of them, C, is 2 seconds wrong. r1 keeps each one's lowest-delay
  samples. A is 3 milliseconds ahead, B is 4, and C is 2,000. A and B agree, and C's time can't be right if
  they are. So C is a falseticker, and it's thrown out. With three or more servers, one bad clock is
  outvoted. r1 combines A and B, and slews its clock about 3.5 milliseconds.
card: [{still: 0}, 1, ~, 2, ~, ~, 3]
mark:
  - [server A, server B, server C (wrong)]
  - r1
  - [A, "+3 ms", B, "+4 ms", C, "+2000 ms"]
  - [A, "+3 ms", B, "+4 ms"]
  - [C, "+2000 ms", falseticker]
  - [truechimer, falseticker]
  - r1
```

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
  - caption: "r1 combines A and B and slews its clock about 3.5 ms, running slightly fast until it catches up, with no jump."
```

Correcting the clock is gentle. A small offset is **slewed**: the clock runs slightly fast or slow
until it catches up, with no jump. A large one, usually only at boot, is **stepped** in one jump.

```play
zoom: next
say: >-
  Correcting the clock is gentle. A small offset is slewed: the clock runs slightly fast or slow until it
  catches up, with no jump. A large one, usually only at boot, is stepped, in one jump.
mark:
  - (none)
  - [small, slewed, "runs slightly fast or slow until it catches up, with no jump"]
  - ["large, usually only at boot", stepped, in one jump]
```

| Offset | Correction | How |
|---|---|---|
| small | **slewed** | runs slightly fast or slow until it catches up, with no jump |
| large, usually only at boot | **stepped** | in one jump |

### How good it is

Over the Internet, NTP is typically good to a few milliseconds ([Eidson, 2005](https://www.nist.gov/document/tutorial-basicpdf)); on a fast Local Area Network
(LAN), within a few hundred microseconds ([RFC 5905 §1](https://www.rfc-editor.org/rfc/rfc5905.html#section-1)). A software client takes its timestamps in a
program, after the packet has waited in the operating system, which adds noise. NTP also trusts whatever answers on
port 123, so **Network Time Security (NTS)**, RFC 8915, adds authentication for clients that need
it.

```play
zoom: next
say: >-
  How good is it? Over the Internet, NTP is typically good to a few milliseconds. On a fast LAN, it's good to a
  few hundred microseconds. A source of noise is where the timestamps are taken: in a program, after the packet
  has waited in the operating system. NTP also trusts whatever answers on port 123, so Network Time Security,
  NTS, defined in RFC 8915, adds authentication for clients that need it.
mark:
  - (none)
  - [over the Internet, a few milliseconds]
  - [on a fast LAN, a few hundred microseconds]
  - [a source of noise, "timestamps taken in a program, after the packet has waited in the operating system"]
  - [security, "it trusts whatever answers on port 123; Network Time Security (NTS), RFC 8915, adds authentication"]
```

| NTP | How good, and why |
|---|---|
| over the Internet | a few milliseconds |
| on a fast LAN | a few hundred microseconds |
| a source of noise | timestamps taken in a program, after the packet has waited in the operating system |
| security | it trusts whatever answers on port 123; Network Time Security (NTS), RFC 8915, adds authentication |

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
  - text: "It slews: runs the clock slightly fast until it catches up, with no jump"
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

PTP (Institute of Electrical and Electronics Engineers standard IEEE 1588) keeps the
four-timestamp idea and works on where the timestamps are taken. Ideally, the network card stamps
each packet as its first bit crosses the wire. This is **hardware timestamping**, and with it
software queues don't count at all. With hardware timestamps and PTP-aware switches, clocks can agree to well under
a microsecond.

PTP was written for measurement and control systems, where a few machines on a local network must
agree to within a microsecond (see Introduction).

```play
show: next
say: >-
  PTP, the Precision Time Protocol, standard IEEE fifteen eighty-eight, keeps the four-timestamp idea, and works
  on where the timestamps are taken. Ideally, the network card stamps each packet as its first bit crosses the
  wire. That's hardware timestamping, and with it, software queues don't count at all. A software stamp is taken
  later, after the packet has waited in the operating system's queues: tens of microseconds of noise. With
  hardware timestamps and PTP-aware switches, clocks agree to below a microsecond.
card: [{still: 0}, 1, ~, 2, ~]
mark:
  - [master, slave's network card, slave's software]
  - slave's network card
  - slave's network card
  - [OS queue, slave's software]
  - slave's network card
```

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
        pdu: {proto: PTP Sync, Stamped at: network card (hardware), Noise: sub-microsecond}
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

```play
zoom: next
say: >-
  PTP also turns the exchange round. The master sends to its slaves, so one master serves a whole LAN, with
  one stream of multicast messages to 224.0.1.129. A Sync says: here is my time. t1 is when it leaves the
  master, and t2 is when it reaches the slave. A two-step clock can't write the precise t1 into the Sync as
  it leaves, so it sends it next, in a Follow Up. The slave sends a Delay Request back, and it leaves at
  t3. The master answers with a Delay Response: your request arrived at t4. And an Announce carries the
  grandmaster's credentials, every 2 seconds by default.
mark:
  - (none)
  - [master to slaves, "master to slaves, after the Sync", master to all]
  - [Sync, master to slaves, '"here is my time" (t1 at the master, t2 at the slave)']
  - [Sync, master to slaves, '"here is my time" (t1 at the master, t2 at the slave)']
  - [Follow_Up, "master to slaves, after the Sync", "the precise t1, for two-step clocks that can't write it into the Sync as it leaves"]
  - [Delay_Req, slave to master, the return trip (t3 at the slave)]
  - [Delay_Resp, master to slave, '"your Delay_Req arrived at t4"']
  - [Announce, master to all, "the grandmaster's credentials, every 2 s by default"]
```

| Message | Direction | Purpose |
|---|---|---|
| Sync | master to slaves | "here is my time" (t1 at the master, t2 at the slave) |
| Follow_Up | master to slaves, after the Sync | the precise t1, for **two-step** clocks that can't write it into the Sync as it leaves |
| Delay_Req | slave to master | the return trip (t3 at the slave) |
| Delay_Resp | master to slave | "your Delay_Req arrived at t4" |
| Announce | master to all | the grandmaster's credentials, every 2 s by default |

Messages that are timestamped (Sync, Delay_Req, the peer-delay requests) go to UDP port 319;
the rest go to port 320.

<details class="deeper"><summary>Going deeper: the PTP header and timestamps</summary>

Every PTP message starts with the same 34-byte header (IEEE 1588-2008, clause 13):

| Field | Size | Meaning |
|---|---|---|
| messageType | 4 bits | `0` Sync, `1` Delay_Req, `2` Pdelay_Req, `3` Pdelay_Resp, `8` Follow_Up, `9` Delay_Resp, `0xA` Pdelay_Resp_Follow_Up, `0xB` Announce, `0xC` Signaling, `0xD` Management |
| versionPTP | 4 bits | `2` |
| messageLength | 2 bytes | the whole message |
| domainNumber | 1 byte | separate PTP "worlds" on one network; clocks ignore other domains |
| flagField | 2 bytes | `twoStepFlag`, `unicastFlag`, `leap61`, `leap59`, `currentUtcOffsetValid`, `ptpTimescale` and more |
| correctionField | 8 bytes | nanoseconds × 2^16, so fractions of a nanosecond fit; transparent clocks add residence time here |
| sourcePortIdentity | 10 bytes | the sender's 8-byte clockIdentity (often built from its Media Access Control (MAC) address) and a 2-byte port number |
| sequenceId | 2 bytes | pairs a Follow_Up with its Sync, a Delay_Resp with its Delay_Req |
| logMessageInterval | 1 byte | log2 of the sending interval: `0` = 1 s, `-3` = 8 per second |

A PTP timestamp is 10 bytes: 48 bits of seconds and 32 bits of nanoseconds, counted in TAI from
1970. The Announce message adds the grandmaster's `currentUtcOffset` (37), its priorities, its
clock quality (class, accuracy, variance), its identity, `stepsRemoved` (how many boundary clocks
away it is) and `timeSource` (a code for the kind of clock; for example `0x20` is GPS and `0xA0` is an internal oscillator, which is linuxptp's default; [RFC 8173](https://www.rfc-editor.org/rfc/rfc8173.html) lists the codes).

A **one-step** clock writes the exact departure time into the Sync as it leaves, which needs
hardware that can edit a packet on the fly. A **two-step** clock sends the Sync, notes when it
really left, and sends that time in a Follow_Up. The result is the same; two-step is easier to
build ([Wikipedia](https://en.wikipedia.org/wiki/Precision_Time_Protocol)).

</details>

```play
show: next
say: >-
  Here's a real exchange from a run of the services-ptp lab: a master, gm, and a slave, c1, on one LAN. gm
  announces itself to 224.0.1.129, on UDP port 320, every 2 seconds, and c1 follows it. Once a second, gm
  sends a Sync on port 319, the port for messages that are timestamped. 49 microseconds later comes the
  Follow Up, on port 320, carrying when the Sync really left: t1. c1 sends its own Delay Request, and notes
  when it left: t3. gm answers 236 microseconds later, with when it arrived: t4. From the four timestamps,
  c1 works out a mean path delay of about 22 microseconds, and an offset from its master of minus 3,823
  nanoseconds.
card: [{still: 0}, 1, 2, ~, 3, ~, 4]
mark:
  - ["gm (grandmaster)", "c1 (follows gm)"]
  - "I lead: priority1 100 (Announce)"
  - "Sync (c1 notes t2)"
  - "Follow_Up: here is t1"
  - "Delay_Req (c1 notes t3)"
  - "Delay_Resp: here is t4"
  - "delay 21.7 µs"
```

```show
title: One PTP exchange, two-step
text: "A master (gm) and a slave (c1) on one LAN: tcpdump on c1's eth1 in a run of services-ptp. Times are from gm's Announce."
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

### Choosing the grandmaster: BMCA

The clock at the top is the **grandmaster**. Every PTP clock runs the **Best Master Clock
Algorithm** (BMCA) on the Announce messages it hears, comparing them field by field; the first
difference decides, and lower wins:

```play
zoom: next
say: >-
  The clock at the top is the grandmaster. Every PTP clock runs the Best Master Clock Algorithm, the BMCA,
  on the Announce messages it hears. It compares them field by field: the first difference decides, and
  lower wins. First comes priority1, set by the operator. Then clock class, how good the source is: 6 means
  locked to a satellite reference, and 248 is the default. Then clock accuracy, and then offset scaled log
  variance, how stable it is. Then priority2, a second operator tie-break, and last, the clock identity,
  unique per clock. Because everyone runs the same comparison on the same data, they agree without an
  election.
mark:
  - (none)
  - (none)
  - [priority1, clockClass, clockAccuracy, offsetScaledLogVariance, priority2, clockIdentity]
  - ["1", priority1, set by the operator]
  - ["2", clockClass, "how good the source is (6: locked to a satellite reference; 248: the default)"]
  - ["3", clockAccuracy, "for example 0x21: within 100 ns; 0xFE: unknown", "4", offsetScaledLogVariance, how stable it is]
  - ["5", priority2, a second operator tie-break, "6", clockIdentity, "unique per clock, as a last tie-break"]
  - [priority1, clockClass, clockAccuracy, offsetScaledLogVariance, priority2, clockIdentity]
```

| Order | Field | What it is |
|---|---|---|
| 1 | priority1 | set by the operator |
| 2 | clockClass | how good the source is (6: locked to a satellite reference; 248: the default) |
| 3 | clockAccuracy | for example 0x21: within 100 ns; 0xFE: unknown |
| 4 | offsetScaledLogVariance | how stable it is |
| 5 | priority2 | a second operator tie-break |
| 6 | clockIdentity | unique per clock, as a last tie-break |

Because everyone runs the same comparison on the same data, they agree without an election. If the
grandmaster's Announces stop for three intervals (six seconds by default), the others rerun the
BMCA and follow the next best.

<details class="deeper"><summary>Going deeper: port states and how a slave locks</summary>

Each PTP port runs a small state machine (IEEE 1588-2008, clause 9). It starts `INITIALIZING`, then
`LISTENING` for Announces. If the BMCA says another clock is better, the port goes `UNCALIBRATED`
while it measures the offset, then `SLAVE` once it's synchronized. If this clock is the best, the
port becomes `PRE_MASTER` briefly and then `MASTER`, and starts sending Announce and Sync. A
port that hears a better master but shouldn't follow it (to avoid a loop in a boundary clock) is
`PASSIVE`. `FAULTY` and `DISABLED` cover errors and administrative shutdown.

Inside the slave, a **servo** turns each measured offset into a correction, much like NTP's
discipline but many times a second. linuxptp's ptp4l prints a line per Sync with the servo's state:
`s0` (unlocked, still measuring), `s1` (the clock was stepped once), `s2` (locked and slewing). A
healthy slave settles at `s2` with a small offset that stays near zero and a steady frequency
correction in parts per billion.

</details>

```play
show: next
say: >-
  Here's the BMCA in a run of the services-ptp lab: two clocks, gm and gm2, on one LAN, with c1 following.
  Both are clock class 248, so the BMCA decides at the first field, priority1: 100 beats 128. gm leads, and
  gm2 and c1 follow it. Then the operator sets gm2's priority1 to 90. gm2 now announces itself as a
  candidate. gm compares too, and gives way: its port goes from MASTER to SLAVE, and gm2's port becomes
  MASTER. c1 switches to gm2 4.0 seconds after it first heard it. Nobody voted: each clock ran the same
  comparison on the Announces it heard.
card: [{still: 0}, 1, ~, 2, ~, 3, 4, ~]
mark:
  - ["gm (…01088c)", "gm2 (…0bc9bd)", "…01088c (gm)"]
  - ["100", "128", "248"]
  - [MASTER, SLAVE, "…01088c (gm)"]
  - "gm2 (…0bc9bd)"
  - ["gm2 (…0bc9bd)", "90"]
  - ["gm (…01088c)", "gm2 (…0bc9bd)"]
  - [grandmaster, "…0bc9bd (gm2)"]
  - [grandmaster, "…0bc9bd (gm2)"]
```

```show
title: The BMCA on two Announces, in a lab run
text: "Task 2 in a run of services-ptp: two clocks, gm and gm2, on one LAN, with c1 following. Here is what pmc printed, and c1's ptp4l log when gm2's priority1 went from 128 to 90."
simplifies: "No lab clock has a satellite reference, so both are clockClass 248 and this run decides on priority1; a clock with clockClass 6 would win at the next field. Clock identities shortened to their last six digits; pmc's other fields are equal for both clocks (clockClass 248, accuracy 0xfe, priority2 128) and left out. Log times are ptp4l's seconds since its start."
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

### Clocks in the path

On a long path, every switch and router adds queueing that differs by direction. PTP's answer is to
make the devices in the path take part:

```play
zoom: next
say: >-
  On a long path, every switch and router adds queueing that differs by direction. PTP's answer is to make
  the devices in the path take part. An ordinary clock has one PTP port: a grandmaster, or a slave at the
  edge. A boundary clock is a slave on one port and a master on the others, so each hop is a fresh, short
  exchange, and errors don't add up across the network. A transparent clock forwards PTP messages, but
  measures how long each spent inside it, the residence time. It adds that to the message's
  correctionField, which the slave subtracts.
mark:
  - (none)
  - [ordinary clock, boundary clock, transparent clock]
  - [ordinary clock, "one PTP port: a grandmaster, or a slave at the edge"]
  - [boundary clock, "a slave on one port and a master on the others: each hop is a fresh, short exchange, so errors don't add up across the network"]
  - [transparent clock, "forwards PTP messages but measures how long each spent inside it, the residence time, and adds it to the message's correctionField, which the slave subtracts"]
  - [transparent clock, "forwards PTP messages but measures how long each spent inside it, the residence time, and adds it to the message's correctionField, which the slave subtracts"]
```

| Clock | What it does |
|---|---|
| **ordinary clock** | one PTP port: a grandmaster, or a slave at the edge |
| **boundary clock** | a slave on one port and a master on the others: each hop is a fresh, short exchange, so errors don't add up across the network |
| **transparent clock** | forwards PTP messages but measures how long each spent inside it, the **residence time**, and adds it to the message's correctionField, which the slave subtracts |

```play
show: next
say: >-
  Here a Sync enters a transparent clock with correctionField 0. It waits 8 microseconds in a busy queue,
  and the switch adds that residence time to correctionField as the Sync leaves. The slave subtracts the
  correction, so the switch's queue no longer counts as path delay.
card: [1, 2, 3]
mark: [transparent clock, transparent clock, slave]
```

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

The delay itself can be measured two ways:

```play
zoom: next
say: >-
  The delay itself can be measured two ways. End-to-end: each slave measures the whole path to its master,
  with Delay Request. Peer delay: each port measures only its own link to its neighbor, with peer delay
  requests and responses, sent to 224.0.0.107, which is never forwarded. Peer delay reacts faster when
  paths change, but every device on the link must speak PTP.
mark:
  - [End-to-end (E2E), "Peer-to-peer, or peer delay"]
  - [End-to-end (E2E), "each slave: the whole path to its master", Delay_Req]
  - ["Peer-to-peer, or peer delay", "each port: only its own link to its neighbor", "Pdelay_Req and Pdelay_Resp, to 224.0.0.107, never forwarded"]
  - ["Peer-to-peer, or peer delay", "each port: only its own link to its neighbor", "Pdelay_Req and Pdelay_Resp, to 224.0.0.107, never forwarded"]
```

| Delay mechanism | Who measures what | Messages |
|---|---|---|
| **End-to-end** (E2E) | each slave: the whole path to its master | Delay_Req |
| **Peer-to-peer**, or peer delay | each port: only its own link to its neighbor | Pdelay_Req and Pdelay_Resp, to 224.0.0.107, never forwarded |

Peer delay settles faster after a path change ([IEEE 1588 overview](https://www.ieee802.org/1/files/public/docs2008/as-garner-1588v2-summary-0908.pdf)), but every device on the link must speak PTP.


### Profiles

1588 is a toolbox, and industries pick a **profile** that fixes the options: message rates,
multicast or unicast, which delay mechanism. Telecom networks use the profiles of the
International Telecommunication Union's standards sector (ITU-T):

- G.8265.1 for frequency, over unicast across ordinary routers;
- G.8275.1 for phase and time, with every node a boundary clock.

Power grids, broadcast studios and data centers have their own.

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

```play
zoom: next
say: >-
  Here are the two side by side. NTP is typically good to milliseconds over the Internet, and hundreds of
  microseconds on a fast LAN. PTP reaches below a microsecond with hardware timestamps. NTP takes its timestamps
  in software; PTP, ideally, in the network card. With NTP, the client asks; with PTP, the master sends to all.
  NTP runs on any IP network, while PTP works best with PTP-aware switches and routers. NTP keeps servers,
  routers, logs and certificates on time; PTP serves mobile radio, trading, power grids and broadcast. Most
  networks run both: NTP for every device's clock, PTP where a microsecond matters. So which one fits a mobile
  operator whose neighboring radio cells must agree within about a microsecond?
think: 4
wait: 1
mark:
  - (none)
  - [Typical accuracy, "milliseconds (Internet), hundreds of µs (fast LAN)"]
  - [Typical accuracy, "sub-µs, with hardware timestamps"]
  - [Timestamps, in software, ideally in the network card]
  - [Who sends first, the client asks, the master sends to all]
  - [Network needs, any IP network, best with PTP-aware switches and routers]
  - [Used for, "servers, routers, logs, certificates", "mobile radio, trading, power grids, broadcast"]
  - [Used for, "servers, routers, logs, certificates", "mobile radio, trading, power grids, broadcast"]
  - (none)
```

| | NTP | PTP |
|---|---|---|
| Typical accuracy | milliseconds (Internet), hundreds of µs (fast LAN) | sub-µs, with hardware timestamps |
| Timestamps | in software | ideally in the network card |
| Who sends first | the client asks | the master sends to all |
| Network needs | any IP network | best with PTP-aware switches and routers |
| Used for | servers, routers, logs, certificates | mobile radio, trading, power grids, broadcast |

A network can run both: NTP for every device's clock, PTP where a microsecond matters.

```play
zoom: same
say: >-
  PTP, with hardware timestamps and PTP-aware switches and routers. That reaches below a microsecond. NTP over
  the Internet is milliseconds, a thousand times too coarse. Even on a fast LAN, its software timestamps leave
  hundreds of microseconds: still too coarse.
mark:
  - ["sub-µs, with hardware timestamps", ideally in the network card, best with PTP-aware switches and routers]
  - [Typical accuracy, "sub-µs, with hardware timestamps"]
  - "milliseconds (Internet), hundreds of µs (fast LAN)"
  - ["milliseconds (Internet), hundreds of µs (fast LAN)", in software]
```

```quiz
question: "A mobile operator needs neighboring radio cells within about a microsecond. Which fits?"
choices:
  - text: "PTP with hardware timestamps and PTP-aware switches and routers"
    correct: true
    why: "With both, clocks can agree to well under a microsecond."
  - text: "NTP over the Internet"
    why: "That's milliseconds, a thousand times too coarse."
  - text: "NTP on a quiet LAN"
    why: "A fast LAN gets within a few hundred microseconds: still too coarse."
```

## What goes wrong

```play
zoom: next
say: >-
  Here are five things that go wrong. Asymmetry: the error no endpoint can see, because half of any one-way
  difference becomes offset. A wrong grandmaster: a misconfigured clock with a better priority1 wins the BMCA,
  and every slave follows it. No master in reach: PTP multicast has a Time To Live of 1, and stops at the first
  router. A bad server: an NTP client with only two servers can't tell which one is wrong, and three or more let
  it outvote one. And software timestamps: noise from the wait before each stamp, tens of microseconds in this
  lab's runs, which looks like a clock error, but isn't.
mark:
  - [Asymmetry, A wrong grandmaster, No master in reach, A bad server, Software timestamps]
  - [Asymmetry, "the error no endpoint can see: half of any one-way difference becomes offset"]
  - [A wrong grandmaster, "a misconfigured clock with a better priority1 wins the BMCA, and every slave follows it"]
  - [No master in reach, "PTP multicast has a Time To Live of 1 and stops at the first router; slaves behind it hear nothing unless they ask by unicast"]
  - [A bad server, "an NTP client with only two servers can't tell which one is wrong; three or more let it outvote one"]
  - [Software timestamps, "noise from the wait before each stamp (tens of microseconds in this lab's runs), which looks like a clock error but isn't"]
```

| What goes wrong | What happens |
|---|---|
| **Asymmetry** | the error no endpoint can see: half of any one-way difference becomes offset |
| **A wrong grandmaster** | a misconfigured clock with a better priority1 wins the BMCA, and every slave follows it |
| **No master in reach** | PTP multicast has a Time To Live of 1 and stops at the first router; slaves behind it hear nothing unless they ask by unicast |
| **A bad server** | an NTP client with only two servers can't tell which one is wrong; three or more let it outvote one |
| **Software timestamps** | noise from the wait before each stamp (tens of microseconds in this lab's runs), which looks like a clock error but isn't |

```play
show: next
say: >-
  Here's the no-master case. The master's Sync goes to multicast 224.0.1.129, with a Time To Live of 1.
  The router doesn't forward it, so the slave hears nothing, and stays unsynchronized. So the slave asks by
  unicast instead: a request for Syncs, addressed to the master. Unicast messages are routed like any
  other packet, so the master's Syncs now reach the slave.
card: [{still: 0}, 1, ~, 2, 3]
mark: [[master, r1, slave], master, ["TTL 1, not forwarded", slave], slave, [r1, slave]]
```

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
  - caption: "The slave hears nothing and stays unsynchronized. It asks by unicast instead: a request for Syncs addressed to the master."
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
(`192.168.2.10`), which runs chrony. Three views show it, captured a minute after the lab's NTP
task:

- the server's view lists r1 as a client and counts its requests;
- r1's own state shows the server's stratum and poll interval;
- a capture shows one request and its reply, with the timestamps this lesson explains.

```play
zoom: next
say: >-
  Here's NTP in a run of the services-device-management lab: r1 takes its time from the NTP server on noc,
  which runs chrony. On noc, the client list shows r1, at 192.168.2.1, with 4 NTP packets sent, on average
  2 to the power 1, so two seconds apart. That's the iburst start: a quick burst, instead of one packet per
  poll. noc itself isn't synchronized to any server. Its reference ID is 127.127.1.1, written in hex, and it
  serves its own clock at stratum 8. So its offset, root delay and root dispersion are all zero.
mark:
  - "noc# chronyc -n clients"
  - "192.168.2.1                     4      0   1"
  - "192.168.2.1                     4      0   1"
  - "Reference ID    : 7F7F0101 ()"
  - ["Reference ID    : 7F7F0101 ()", "Stratum         : 8"]
  - ["System time     : 0.000000000 seconds fast of NTP time", "Root delay      : 0.000000000 seconds", "Root dispersion : 0.000000000 seconds"]
```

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
```

```play
zoom: next
say: >-
  r1 reports itself synchronized to noc, at 192.168.2.10. It sees the server at stratum 8, with iburst on,
  polling every 64 seconds.
mark:
  - [oper-state up, synchronized 192.168.2.10]
  - [stratum 8, iburst true, poll-interval 64]
```

```text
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
```

On noc, r1 (`192.168.2.1`, its address on this LAN) has sent 4 NTP packets, on average 2^1 = 2
seconds apart (the `Int` column is a power of two). That is the `iburst` start, a quick burst
instead of one packet per poll. noc itself isn't synchronized to any server. Its reference ID
`7F7F0101` is `127.127.1.1` in hex.

It serves its own clock at stratum 8 (`local stratum 8` in its
configuration), so its offset, root delay and root dispersion are all zero. r1 reports itself
synchronized to noc at stratum 8, polling every 64 seconds.

```play
zoom: next
say: >-
  A capture on noc shows one request and its reply. The client request, mode Client, has stratum 0, and
  every timestamp zero except the Transmit Timestamp. Even that is no real time: it decodes to 1917. r1's
  NTP client, chrony, doesn't reveal its own clock in requests. It sends a random number there, and
  remembers its real send time, t1, itself.
mark:
  - "noc# tcpdump -nni eth1 -vv udp port 123"
  - ["NTPv4, Client, length 48", "Stratum 0 (unspecified)", "556835758.443520219"]
  - "1917-08-24T20:35:58Z"
  - "556835758.443520219"
  - "556835758.443520219"
```

```text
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
```

```play
zoom: next
say: >-
  The server copies that number into the reply's Originator Timestamp, which lets the client match reply to
  request. The reply's Receive Timestamp is t2, and its Transmit Timestamp is t3. They're 57 microseconds
  apart, the time noc took to answer. The client notes t4 when the reply arrives, and has all four
  timestamps for the delay and offset sums.
mark:
  - "Originator Timestamp: 556835758.443520219"
  - ["Receive Timestamp:    4005780092.215364390", "Transmit Timestamp:   4005780092.215421879"]
  - ["4005780092.215364390", "4005780092.215421879"]
  - ["Originator Timestamp: 556835758.443520219", "4005780092.215364390", "4005780092.215421879"]
```

```text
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

In the capture, the client request (mode Client) has stratum 0 and every timestamp zero except the
Transmit Timestamp, and even that is no real time (it decodes to 1917). r1's NTP client, chrony,
doesn't reveal its own clock in requests; it sends a random number there and remembers its real send
time (t1) itself.

The server copies that number into the reply's Originator Timestamp, which lets
the client match reply to request. The reply's Receive Timestamp is t2 and its Transmit Timestamp
t3: 57 microseconds apart (`.215364` to `.215421`), the time noc took to answer. The client notes
t4 when the reply arrives, and has all four timestamps for the delay and offset sums.

In `services-ptp`, `ptp4l` logs, for each Sync it uses, the offset it measured from its master and the
mean path delay, the two outputs of the four-timestamp sum. Captured on c3 after the lab's Task 4,
which makes c2 a boundary clock that c3 can follow:

```play
zoom: next
say: >-
  In the services-ptp lab, ptp4l logs, for each Sync it uses, the offset it measured from its master, and
  the mean path delay. This is c3, after the lab makes c2 a boundary clock that c3 can follow. c3's port
  starts listening, and with no one else to hear, c3 picks its own clock as best master. Once c2 starts
  sending Announce messages, c3 hears a foreign master: c2's clock ID, port 2. It runs the best master
  comparison, and selects the grandmaster that c2 passes on, not c2's own ID: a boundary clock relays the
  grandmaster's identity. The port moves to UNCALIBRATED, and a second later, to SLAVE. From then on, each
  line is one measurement, here every two seconds. It holds the master offset in nanoseconds, the servo
  state, s2 for locked, the frequency correction in parts per billion, and the mean path delay, about one
  microsecond on this virtual cable. The offsets wander by hundreds of nanoseconds. Yet every node shares
  one Linux clock, and the true offset is zero. That wander is timestamping noise from software timestamps
  in containers. Because the clock is shared, ptp4l measures it, but never corrects anything.
mark:
  - [master offset, path delay]
  - "c3# cat /var/log/ptp4l.log"
  - ["INITIALIZING to LISTENING on INIT_COMPLETE", "selected local clock aac1ab.fffe.0049ee as best master"]
  - "new foreign master aac1ab.fffe.975371-2"
  - "selected best master clock aac1ab.fffe.6ed2b3"
  - ["LISTENING to UNCALIBRATED on RS_SLAVE", "UNCALIBRATED to SLAVE on MASTER_CLOCK_SELECTED"]
  - master offset
  - [master offset, s2, freq, path delay]
  - master offset
  - master offset
  - master offset
  - master offset
```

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

From then on each line is one measurement, here every two seconds. It holds:

- `master offset` in nanoseconds;
- the servo state (`s2`, locked);
- the frequency correction the servo asks for, in parts per billion;
- the mean `path delay` in nanoseconds, about one microsecond on this virtual cable.

The offsets wander by hundreds of nanoseconds. Yet, as the lab's caveat says, every node shares one
Linux clock and the true offset is zero. That wander is timestamping noise from software timestamps
in containers. Because the clock is shared, ptp4l measures it but never corrects anything.

## Summary

- Two clocks differ in offset, how far apart they are now, and in frequency, how fast that gap
  grows. So a clock must be steered all the time, not set once.
- NTP and PTP both take four timestamps, two on each clock, and work out the round-trip delay and
  the offset from them.
- The offset formula assumes the trip takes as long each way. Half of any asymmetry becomes offset
  error, and no protocol can see it from the endpoints alone.
- NTP servers form strata. A client polls several, prefers the samples with the smallest delay,
  throws out falsetickers and then disciplines its clock.
- With three or more servers one wrong clock is outvoted. With two that disagree, the client cannot
  tell which one is wrong.
- PTP moves the timestamps toward the wire. With hardware timestamps and PTP-aware switches, clocks
  can agree to well under a microsecond.
- PTP clocks choose a grandmaster with the BMCA, field by field, and lower wins. A misconfigured
  priority1 can therefore hand every slave a bad clock.
- Use NTP for every device's clock and PTP where a microsecond matters. A network can run both.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Offset | How far apart two clocks are right now | Why clocks disagree |
| Frequency error | How fast the gap between two clocks grows | Why clocks disagree |
| UTC and TAI | Civil time, with occasional leap seconds; atomic time, which never jumps | Why clocks disagree |
| Round-trip delay | The time away, minus the time the server held the message | Measuring a clock you can't see |
| Asymmetry | The difference between the two directions, half of which becomes offset error | The one assumption |
| Stratum | A server's distance from a reference clock; 16 means not synchronized | A hierarchy of servers |
| Falseticker | A server whose time can't be right given the others | How a client decides |
| Slew and step | Running the clock slightly fast or slow until it catches up, or one jump | How a client decides |
| Hardware timestamping | The network card stamps each packet as its first bit crosses the wire | Moving the timestamps down |
| Grandmaster | The clock at the top, chosen by the BMCA | Choosing the grandmaster: BMCA |
| Boundary clock | A slave on one port and a master on the others | Clocks in the path |
| Transparent clock | A device that adds its own residence time to a message's correctionField | Clocks in the path |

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

- Jon Postel and Ken Harrenstien, ["Time Protocol"](https://www.rfc-editor.org/rfc/rfc868.html), RFC 868, 1983: the time as one 32-bit number of seconds since 1900 (Where NTP came from)
- David L. Mills, ["Network Time Protocol (NTP)"](https://www.rfc-editor.org/rfc/rfc958.html), RFC 958, September 1985: evolved from the Time Protocol; originate, receive and transmit timestamps; the delay and offset formulas (§5.2); a few primary reference clocks synchronized by wire or radio to national standards, secondary references; the "eyeball-and-wristwatch" clock type (Appendix B) (Where NTP came from)
- David L. Mills, ["A Brief History of NTP Time: Confessions of an Internet Timekeeper"](https://www.eecis.udel.edu/~mills/database/memos/hist.txt), later in ACM Computer Communication Review 2003: RFC 778 in 1981, accuracy of hundreds of milliseconds in the early 1980s, the 1997 survey of over 38,000 NTP servers and clients (Where NTP came from)
- [RFC 5905](https://www.rfc-editor.org/rfc/rfc5905.html) ([§7.3](https://www.rfc-editor.org/rfc/rfc5905.html#section-7.3), [§11.3](https://www.rfc-editor.org/rfc/rfc5905.html#section-11.3)): NTP version 4: the packet header (§7.3, figure), strata, timestamps, the offset and delay (§8), poll intervals, the clock filter and selection algorithms (§10, §11), the 1,000 s panic threshold (§11.3)
- [RFC 8915](https://www.rfc-editor.org/rfc/rfc8915.html): Network Time Security
- [chrony documentation](https://chrony-project.org/doc/4.5/chrony.conf.html): `iburst`, `makestep`, slewing and stepping
- [IEEE 1588-2008](https://standards.ieee.org/ieee/1588/4355/): PTP version 2: messages, the BMCA (clause 9), delay mechanisms (clause 11), boundary and transparent clocks (clauses 9 and 10), message formats (clause 13); [clause list](https://www.ieee802.org/1/files/public/docs2008/as-garner-1588v2-summary-0908.pdf)
- [linuxptp ptp4l documentation, ptp4l(8)](https://linuxptp.nwtime.org/documentation/ptp4l/): default intervals, timeouts and multicast addresses; servo and step-threshold options
- [IANA multicast addresses](https://www.iana.org/assignments/multicast-addresses/multicast-addresses.xhtml): 224.0.1.129 and 224.0.0.107
- [Calnex, ITU-T G.8271 one-page summary](https://calnexsolutions.atlassian.net/wiki/spaces/GDW/pages/9437354/ITU-T+G.8271+%28General%29+One-Page+Summary): class 4, 1.5 µs, for time-division radio (intro); [ITU-T G.8271](https://www.itu.int/rec/T-REC-G.8271), [G.8265.1](https://www.itu.int/rec/T-REC-G.8265.1), [G.8275.1](https://www.itu.int/rec/T-REC-G.8275.1): telecom timing requirements and PTP profiles
- [CGPM 2022 Resolution 4](https://www.bipm.org/en/cgpm-2022/resolution-4): the allowed UT1-UTC gap to be increased in or before 2035, for continuity of UTC for at least a century
- [IERS Bulletin C](https://datacenter.iers.org/data/latestVersion/bulletinC.txt): leap seconds and the current TAI − UTC offset
- [RFC 8633 §3.2, §3.7.1](https://www.rfc-editor.org/rfc/rfc8633.html#section-3.2): how many servers, and the trouble with mixing smeared and unsmeared servers
- [Google Public NTP, leap smear](https://developers.google.com/time/smear): the 24-hour linear smear from noon to noon UTC
- [Meinberg, MiFID II FAQ](https://blog.meinbergglobal.com/2016/07/26/mifid-ii-faq-meinberg/): the 100 microsecond divergence limit for high-frequency algorithmic trading under the European Union's clock-synchronization standard (Introduction)
- [RFC 5905 §4 and §9.2](https://www.rfc-editor.org/rfc/rfc5905.html#section-9.2): the 15 ppm default frequency tolerance, about 1.3 seconds a day (Why clocks disagree)
- [IEEE 802.1 overview of IEEE 1588 version 2, 2008](https://www.ieee802.org/1/files/public/docs2008/as-garner-1588v2-summary-0908.pdf): the clause list of IEEE 1588-2008, and transparent clocks and peer delay (PTP)
- [Wikipedia, Precision Time Protocol](https://en.wikipedia.org/wiki/Precision_Time_Protocol): one-step clocks need no Follow_Up (PTP)
- linuxptp source (msg.h, ds.h): message type codes, flag bits, the timeSource default (PTP fold)
- [LWN, Leaping seconds and looping servers](https://lwn.net/Articles/504744/) (2012): timers re-arming in a loop after the June 2012 leap second
- [ntpd documentation](https://www.ntp.org/documentation/4.2.8-series/ntpd/): 128 ms step threshold
- [chronyc(1)](https://chrony-project.org/doc/4.5/chronyc.html): `makestep`, source states; `clients` (the `Int` column is a power of two in seconds) and `tracking` (the reference ID of an IPv4 source is its address)
- [chrony news, release 2.3](https://chrony-project.org/news.html): "Don't reveal local time and synchronization state in client packets" (the random Transmit Timestamp in r1's requests)
- [NIST, Introduction to IEEE 1588](https://www.nist.gov/el/intelligent-systems-division-73500/introduction-ieee-1588): the committee's start in 2001, approval on September 12, 2002, publication in November 2002, measurement and control as the target (Introduction)
- John C. Eidson, ["Tutorial on IEEE 1588"](https://www.nist.gov/document/tutorial-basicpdf), Agilent Technologies, October 10, 2005, pages 5 and 7: IEEE 1588 against NTP and GPS in spatial extent and target accuracy (Introduction)
- [IEEE Instrumentation and Measurement Society, John C. Eidson](https://ieee-ims.org/contact/john-c-eidson): chair of the IEEE 1588 working group for the 2002 and 2008 editions (Introduction)
