# Joining the signals: time, labels and a timeline back to the first cause

## Introduction

**The problem.** When something breaks, every signal in the network sees part of it. A router's interface counters climb. A routing daemon writes a log line. A Simple Network Management Protocol (SNMP) agent sends a trap, a message no one asked it for. The flow records show traffic taking a new path. A probe starts failing, and in the end someone is paged. Each of these lives in its own store, written by its own program, on its own schedule. None of them, alone, says what happened.

To find out, you put them side by side, and two things let you do that. The first is **time**: every record says when, and if the clocks agree, "what happened just before this?" has an answer. The second is **labels**: if the metric and the log line both say `host="r1"` and `device="eth4"`, one query can move from one to the other. Get either wrong and the evidence lies: a log line from a router whose clock is 45 seconds slow appears *before* the cause, and a dashboard that calls the router `r1` in one panel and `192.168.101.1:9100` in the next can't be joined at all.

A third thing keeps the evidence readable while it's happening: alerts that know the topology. One failed link can raise a link alert, two Border Gateway Protocol (BGP) alerts and a service alert. If the link alert is firing, the others are consequences, and Alertmanager can hold them back so one failure pages once.

**Where it came from.** Correlation rests on older work: clocks that agree, and records that name each device the same way. The Network Time Protocol (NTP) is one of the older protocols still in daily use. David L. Mills published its first specification, Request for Comments (RFC) 958, in September 1985: a protocol evolved from the Time Protocol and the Internet Control Message Protocol (ICMP) Timestamp message, and meant to replace both ([RFC 958 §1](https://www.rfc-editor.org/rfc/rfc958.html#section-1)). That first version specified only the data formats and messages, not the algorithms that filter samples and steer the clock.

Version 4 (Mills, then at the University of Delaware, with Martin, Burbank and Kasch, June 2010) is the full specification. It says it overcomes significant shortcomings of version 3, among them a new clock discipline algorithm, more responsive to the frequency changes of a computer's clock hardware ([RFC 5905 §1](https://www.rfc-editor.org/rfc/rfc5905.html#section-1)).

The histories of syslog's timestamp and of Loki's labels explain formats this lesson teaches, so each is told in a "Going deeper" fold where its format comes up, as is the much older question of what "before" means across computers.

**Where it's used today.** Today's open-source tools build both join keys in: Grafana's Explore keeps the shared labels when you switch a query from metrics to logs, and its Correlations link a result in one data source to a query in another ([Grafana: Logs in Explore](https://grafana.com/docs/grafana/latest/explore/logs-integration/), [Grafana: Correlations](https://grafana.com/docs/grafana/latest/administration/correlations/)). Large services work the same way: Google's Site Reliability Engineering (SRE) book argues for paging on symptoms and keeping white-box telemetry for debugging the cause ([Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/)), which is the walk from a page back to its cause that this lesson teaches.

**Where this lesson fits.** This is the first lesson of "One outage, every signal", the Observability module that joins every earlier signal on one network. It comes after the module on alerting on service level objectives (SLOs), whose `slo-web-alert-design` lab taught routing, grouping and inhibition. This lesson has nothing to run. It covers time as the join key, whose clock stamps each signal, labels shared across stores, inhibition, and how to build a timeline from a page back to the first cause, with a recorded outage from the `noc-incident` lab, on the r2–r4 link, worked through. The labs that follow build that network and break it: `noc-stack` puts every pipeline on one network with shared labels, `noc-incident` runs the outage, and `noc-troubleshooting` works tickets that need two signals to agree.

## Before you start

- `snmp-primer`: the five signals, and what each one answers.
- `auto-observability-primer` and `auto-observability`: Prometheus samples and labels, alerts going from pending to firing, and Alertmanager's routing tree.
- The earlier modules of this area: logs, flow records, streaming telemetry and alerting on service level objectives (SLOs). This lesson uses what each one stamps and labels, not how it is set up.
- Basic Border Gateway Protocol (BGP): a session between two routers, kept up by keepalive messages and ended when the hold time passes without one.

## The big picture

The picture below shows where each record is stamped and where it goes.

```mermaid
flowchart LR
  R["r1, r2<br/>(router clocks)"] -->|"gNMI, syslog,<br/>traps, flow records"| N["noc<br/>(collector clock)"]
  T["NTP server"] -.->|"sets"| R
  T -.->|"sets"| N
  N --> P["Prometheus<br/>stamps at scrape"]
  N --> L["Loki<br/>log lines"]
  P --> A["Alertmanager<br/>group, inhibit"]
  P --> G["Grafana<br/>one time range"]
  L --> G
  A --> PG["page"]
```

The card below walks the same picture on this module's own network, as the `noc-stack` and `noc-incident` labs build it: four routers, a probe, a web server, and one host, `noc`, that runs every collector. Each step is one pipeline; the table fills in whose clock stamps that pipeline's records and where its `host` label comes from.

```show
title: Five pipelines into one noc
text: "The r2–r4 link starts losing packets. Step through how each of this module's pipelines tells noc, and what it stamps on the record."
simplifies: "r3 (the backup path) and the users cli1 and cli2 are left out; noc's management links are drawn as one link per device. Ports, intervals and labels are the labs' own (noc.sh)."
stage:
  nodes:
    r1: {at: [150, 120], label: "r1 · exports flows"}
    r2: {at: [450, 120], label: "r2 · primary"}
    r4: {at: [750, 120], label: "r4 · web1's site"}
    web1: {at: [950, 120], kind: server, label: web1}
    probe1: {at: [150, 320], kind: host, label: probe1}
    noc: {at: [450, 320], kind: server, label: "noc · every pipeline"}
  links:
    - r1-r2
    - r2-r4
    - r4-web1
    - r1-probe1
    - r1-noc
    - r2-noc
    - r4-noc
    - probe1-noc
start:
  ports: {r2:r4: {text: losing packets, tone: bad}}
tables:
  "on noc: each record's time and host":
    columns: [pipeline, "whose clock", "host label from"]
    rows:
      - [syslog, "-", "-"]
      - [traps, "-", "-"]
      - [flow records, "-", "-"]
      - [router metrics, "-", "-"]
      - [web1 probe, "-", "-"]
simulate:
  - caption: "r2 writes a log line and sends it to noc on UDP port 514. rsyslog names the sender from its address, and Alloy keeps the time r2 wrote in the line: r2's clock."
    send:
      - {from: r2, to: noc, label: syslog, color: "#c92a2a", pdu: {proto: syslog, says: "time from r2's clock"}}
    tables: {"on noc: each record's time and host": {set: [[syslog, "r2 (the router)", "rsyslog's sender table"]]}}
  - caption: "r2 sends an SNMP trap to noc on UDP port 162. A trap carries only r2's uptime, so noc's trap handler stamps it with the time noc received it."
    send:
      - {from: r2, to: noc, label: trap, color: "#c92a2a", pdu: {proto: SNMP trap, says: "sysUpTime, not a time of day"}}
    tables: {"on noc: each record's time and host": {set: [[traps, "noc (at receipt)", "the inventory"]]}}
  - caption: "r1 exports flow records to noc on UDP port 4739. Each line Loki stores is stamped with the flow's end time, from r1's clock."
    send:
      - {from: r1, to: noc, label: IPFIX, color: "#e8590c", pdu: {proto: IPFIX, says: "flow end time, r1's clock"}}
    tables: {"on noc: each record's time and host": {set: [[flow records, "r1 (the exporter)", "the inventory"]]}}
  - caption: "Every 5 s, Prometheus on noc scrapes each router's node_exporter (port 9100) and frr_exporter (port 9342). The values carry no time; Prometheus stamps them at the scrape, with noc's clock."
    send:
      - {from: noc, to: r2, label: scrape, color: "#1c7ed6"}
      - {from: r2, to: noc, label: metrics, color: "#1c7ed6", at: 0.8, pdu: {proto: HTTP, says: "counters, no timestamps"}}
    tables: {"on noc: each record's time and host": {set: [[router metrics, "noc (Prometheus)", "the inventory"]]}}
  - caption: "probe1 fetches web1's page every 5 s, along the path users take, and Prometheus scrapes the result. Some fetches fail on the lossy link: this is the signal that pages."
    send:
      - {path: [probe1, r1, r2, r4, web1], label: HTTP GET, color: "#e8590c", drop: "lost on r2–r4"}
      - {from: probe1, to: noc, label: probe result, color: "#1c7ed6", at: 2.5}
    tables: {"on noc: each record's time and host": {set: [[web1 probe, "noc (Prometheus)", "host=probe1, service=web1"]]}}
  - caption: "Five records about one fault, stamped by three different clocks (r1, r2 and noc), each with a host label naming its device. The labels say where; only clocks that agree can say in what order."
```

### Concepts for this lesson

- **Correlation.** Putting records from different signals side by side to see which events belong to one incident and in what order they happened.
- **Join key.** The value two records must share to be put together: here a time range, and labels such as `host` and `device`.
- **Clock offset.** How far one clock is from another, or from Coordinated Universal Time (UTC), at a given moment.
- **Event time and receive time.** When a device says something happened, against when the collector got the record. They differ by the transport's delay, any queueing, and the two clocks' offset.
- **Inhibition.** Alertmanager muting the notifications of some alerts while another alert, their likely cause, is firing.
- **Timeline.** Every source's records about one incident in one list, ordered by event time, with the clock each time came from.
- **First cause.** The earliest change in the timeline that explains the rest. Everything after it that it explains is a consequence.

```quiz
question: "On noc, a syslog line from r2 and a Prometheus sample about r2 both carry `host=\"r2\"`. What else has to be true before you can say which came first?"
choices:
  - text: "The clocks that stamped them have to agree"
    correct: true
    why: "The log line's time is r2's clock and the sample's is Prometheus's, on noc. Putting one before the other trusts both clocks."
  - text: "They have to be in the same store"
    why: "Grafana puts Loki and Prometheus on one time range. The join needs shared labels and comparable times, not one database."
  - text: "The log line has to reach noc before the scrape"
    why: "Arrival order isn't event order: a line can be queued, and a record can carry a time from a clock that is off."
```

## Time is the join key

Two records belong together if they happened at about the same moment on related devices. So every timeline is only as good as the clocks behind it. A router, a collector and a probe are three computers with three clocks. Each clock runs a little fast or slow, and left alone they drift apart.

The **Network Time Protocol (NTP)**, version 4 in Request for Comments (RFC) 5905, keeps them together (its history is in the Introduction). A client asks a server for the time, and from four timestamps it works out two numbers:

- **T1**: when the client sent the request, by the client's clock.
- **T2**: when the server received it, by the server's clock.
- **T3**: when the server sent the reply, by the server's clock.
- **T4**: when the client received the reply, by the client's clock.

RFC 5905 §8 gives the **offset** of the server's clock relative to the client's as θ = ½ [(T2 − T1) + (T3 − T4)], and the **round-trip delay** as δ = (T4 − T1) − (T3 − T2). The client then steers its own clock by the offset, a little at a time, using several samples and several servers. RFC 5905 also defines the **dispersion**, the largest error the measurement may have, and the **jitter**, how much the offsets vary from one sample to the next.

```show
title: One NTP exchange, worked through
text: "Four timestamps, two numbers. A worked example: the client's clock is 50 ms behind the server's, and the packets take 10 ms each way."
simplifies: "One exchange; real clients filter several samples from several servers before they adjust anything."
scene:
  type: table
  from: "worked example for this lesson; formulas from RFC 5905 §8"
tables:
  "one exchange (ms after 10:00:00)":
    columns: [stamp, "whose clock", value]
    rows:
      - [T1, client, "0"]
      - [T2, server, "60"]
      - [T3, server, "61"]
      - [T4, client, "21"]
  "what the client works out":
    columns: [quantity, formula, result]
    rows:
      - [offset θ, "½[(T2−T1)+(T3−T4)]", "½(60 + 40) = 50 ms"]
      - [delay δ, "(T4−T1)−(T3−T2)", "21 − 1 = 20 ms"]
simulate:
  - caption: "The client sends at T1 = 0 by its own clock. The request takes 10 ms, and the server's clock is 50 ms ahead, so the server stamps it T2 = 60."
    mark: {"one exchange (ms after 10:00:00)": {T1: info, T2: info}}
  - caption: "The server replies 1 ms later, T3 = 61. The reply takes 10 ms; by the client's clock, which is 50 ms behind, it arrives at T4 = 21."
    mark: {"one exchange (ms after 10:00:00)": {T3: info, T4: info}}
  - caption: "Offset: (60 − 0) + (61 − 21) is 100, halved is 50 ms. The client is 50 ms behind, and now it knows."
    mark: {"what the client works out": {offset θ: ok}}
  - caption: "Delay: 21 ms in all, less the 1 ms the server held the packet, is 20 ms round trip."
    mark: {"what the client works out": {delay δ: ok}}
  - caption: "The formula splits the delay evenly between the two directions. If the request had taken 18 ms and the reply 2 ms, the same arithmetic gives 58 ms: 8 ms wrong, half the difference between the two ways."
    tables: {"what the client works out": {set: [[offset θ, "½[(T2−T1)+(T3−T4)]", "58 ms if 18 ms out, 2 back"]]}}
    mark: {"what the client works out": {offset θ: warn}}
```

That last step is why NTP works best close by. The client can't see how the round trip splits between the two directions, so a path that is slower one way than the other shows up as offset error. RFC 5905 §1 gives the scale: typical primary servers are precise within a few tens of microseconds, typical clients on fast local area networks (LANs) within a few hundred microseconds, and with long poll intervals of up to 36 hours, within a few tens of milliseconds.

For correlation, that's the number to keep in mind. With every device synchronized to a nearby server, two records a second apart are in the right order. Two records a millisecond apart, from two devices, may not be. And a device that isn't synchronized at all can be off by any amount: seconds after a reboot, minutes after weeks of drift, hours if its time zone is set wrong and its logs carry no offset.

**Stratum** says how far a server is from a reference clock: a primary server, synchronized to a reference traceable to UTC such as a GPS receiver, is stratum 1; a server that synchronizes to it is stratum 2, and so on, one more per step. RFC 5905 uses stratum 16 for "unsynchronized". On a Linux host running chrony, `chronyc tracking` shows the stratum and the current offset between the system clock and NTP time. Checking every device's offset is the first step of building any timeline you mean to trust.

<details class="deeper"><summary>Going deeper: what chrony reports, and an alert on the clock itself</summary>

`chronyc tracking` prints a few lines about how the local clock is doing. The chronyc manual describes each one; these are the ones a timeline leans on:

- **System time**: the current offset between NTP time and the system clock. chronyd normally *slews* the clock, running it a little fast or slow until the offset is gone, so a large offset can take a long time to correct.
- **Last offset**: the estimated offset at the last clock update. Positive means the local clock was ahead of its sources.
- **RMS offset**: a long-term average of the offset. A clock whose last offset is small but whose RMS offset is large is noisy, and its records deserve wider error bars.
- **Stratum**: how many hops this computer is from a reference clock.
- **Root delay** and **root dispersion**: the total network delay to the stratum 1 server, and the error accumulated along the chain. Together they say how wrong the clock could be, which matters more than how wrong chrony thinks it is.
- **Leap status**: Normal, Insert second, Delete second, or Not synchronised. The last one is the line to look for: a clock that isn't synchronized can be off by any amount.

`chronyc sources` lists each server chrony uses. Its **Reach** column is an 8-bit record of the last eight polls, in octal: 377 means all eight were answered. **LastRx** is how long ago the last good sample came in, and **Last sample** is the measured offset, with its margin of error after `+/-`.

Slewing is gentle; *stepping* is not. `makestep` makes chrony jump the clock by the whole correction at once, and the manual warns that jumps can seriously upset software that doesn't expect them. For a timeline, a step is a seam: every record after it moves by the step's size at once, so two records that straddle the step can't be compared without knowing it.

The fix after an incident, NTP on every device, is only half the job: you also want to know when a clock stops being right. node_exporter's `timex` collector reads the kernel's clock state (the `adjtimex(2)` system call) and exports, among others, `node_timex_offset_seconds` ("time offset in between local system and reference clock") and `node_timex_sync_status` (1 when the clock is synchronized to a reliable server, 0 when not). An alert on the second one, or on the absolute value of the first over a threshold you choose, catches a drifting router before it rewrites an incident's story. This module's labs don't need it: every container reads the virtual machine's one clock (see Implementation notes).

</details>

<details class="deeper"><summary>Going deeper: the order that matters is the causal one</summary>

The difficulty of ordering events across computers is old, and one well-known paper took it on: Leslie Lamport's "Time, Clocks and the Ordering of Events in a Distributed System" (Communications of the Association for Computing Machinery (ACM) 21, 7, July 1978). In his own notes on the paper, Lamport traces its origin to a note by Paul Johnson and Bob Thomas, "The Maintenance of Duplicate Databases", which he believes first used message timestamps in a distributed algorithm.

What he took from special relativity is that different observers can disagree about which of two events came first: there is only a partial order, in which one event precedes another if and only if it can causally affect it. Timestamps can then give a total order that is consistent with that causal order ([Lamport, publications page](https://lamport.azurewebsites.net/pubs/pubs.html#time-clocks)).

For a timeline, that is a useful discipline. Some orders are fixed by cause, whatever the clocks say: a message is received after it was sent, and a session can't drop because of errors that hadn't started yet. Others aren't: two records from two devices, with nothing passing between them, can be ordered only as finely as the two clocks agree. So when the clocks put an effect before its cause, as in the slow-clock example below, trust the cause and suspect the clock.

</details>

```quiz
question: "An NTP client's request crosses a congested uplink and takes 30 ms; the reply takes 2 ms. The two clocks are in fact identical, and the server replies at once. What offset does the client compute?"
choices:
  - text: "0 ms: the clocks agree"
    why: "The client can't see the split between the two directions. The formula assumes it is even, so an uneven path shows up as offset."
  - text: "14 ms"
    correct: true
    why: "T1 = 0, T2 = T3 = 30, T4 = 32: half of (30 + −2) is 14 ms. The error is half the difference between the two directions, (30 − 2) / 2."
  - text: "28 ms"
    why: "28 ms is the whole difference between the two directions. The formula halves it."
  - text: "32 ms"
    why: "32 ms is the round-trip delay, δ, not the offset."
```

```quiz
question: "r1 and r2 both synchronize to a nearby NTP server on the local network. Their log lines about one event are 0.2 ms apart. Can you trust their order?"
choices:
  - text: "Yes: both clocks are synchronized"
    why: "Synchronized means close, not equal. RFC 5905 puts typical clients on a fast LAN within a few hundred microseconds, more than the 0.2 ms gap."
  - text: "No: at that gap, the order may come from the clocks' error, not the events"
    correct: true
    why: "Two clocks each a few hundred microseconds off can differ by more than 0.2 ms, so either order is possible. A second apart, the order would be safe."
  - text: "Only if both clocks are at the same stratum"
    why: "Stratum counts hops to a reference clock. Two clocks at the same stratum can still be off by different amounts."
```

## Whose clock stamps each signal

Every signal carries a time, but not always the time of the event, and not always from the same clock. Before you put two signals side by side, ask three questions of each: who stamped it, what does the stamp mean, and how fine is it?

- **SNMP polling.** A Get or GetBulk response carries the values and nothing else: RFC 3416's protocol data units (PDUs) have a request ID, an error status and index, and the variable bindings, but no time field. The time a polled value belongs to is the time the poller received it. Through Prometheus's `snmp_exporter`, that's the moment of the scrape. A value polled every 30 seconds says the counter was this high *somewhere in the last 30 seconds*.
- **SNMP traps.** The first variable binding of every SNMPv2 trap is `sysUpTime.0` (RFC 3416 §4.2.6): the time, in hundredths of a second, since the agent's network management part last restarted (RFC 3418). It's not a time of day. To put a trap on a calendar, a receiver uses the moment it received it, or adds the uptime to a boot time it learned another way.
- **Syslog.** A collected line has two times, the sender's and the collector's.
  - RFC 5424's TIMESTAMP is written by the originator, from its own clock, with up to six digits after the second and an offset from UTC.
  - The `timeQuality` structured data element can say whether that clock is synchronized (`isSynced`) and how far off it may be (`syncAccuracy`, in microseconds).
  - The collector adds its own time on arrival: rsyslog keeps the sender's time as `timereported` and the moment it received the message as `timegenerated`. Its documentation calls the sender's time "a hint rather than an absolute truth when correlating events".
- **Flow records.** The exporter's clock stamps them, and they arrive late.
  - An Internet Protocol Flow Information Export (IPFIX) record stamps the flow with the exporter's clock: `flowStartMilliseconds` and `flowEndMilliseconds` are the absolute times of the first and last packet (IANA's IPFIX registry, elements 152 and 153).
  - The message header's Export Time, in whole seconds, is when the message left the exporter (RFC 7011 §3.1).
  - NetFlow version 9 stamps `FIRST_SWITCHED` and `LAST_SWITCHED` in milliseconds of the exporter's uptime instead, and the collector turns them into times of day with the header's uptime and UNIX seconds (RFC 3954).
  - A record only arrives after the flow ends, or when the active timeout cuts a long one, so it shows up well after the traffic it describes.
- **Prometheus.** Exporters shouldn't put timestamps on what they expose ("let Prometheus take care of that", in Prometheus's guide to writing exporters), so a scraped sample carries the time Prometheus gives it, by the Prometheus server's clock, in milliseconds. A target that does expose its own timestamps is believed by default (`honor_timestamps: true`).
- **gNMI telemetry.** Every gRPC Network Management Interface (gNMI) Notification has a `timestamp`: the time the device collected the data, or generated the notification, in nanoseconds since 1970 (the gNMI specification, §2.1 and §2.2.1). That's the router's clock, as fine as it gets, and only as right as the router's NTP.

Syslog's time isn't always this good. The older format, RFC 3164's, stamps the sender's local time as month, day and hours:minutes:seconds, with no year, no time zone and nothing below a second ([RFC 3164 §4.1.2](https://www.rfc-editor.org/rfc/rfc3164.html#section-4.1.2)). This module's routers still send it (the noc-stack lab's pipeline table), so their lines place an event only to the second. The fold below tells how RFC 5424 came to replace it.

<details class="deeper"><summary>Going deeper: how syslog got a real timestamp</summary>

**Syslog's timestamp.** RFC 3164 (Lonvick, August 2001) wrote the older format down from existing practice. Its §5.1 describes how administrators patched the year in on their collectors, and notes that none of those fixes tells which time zone a record was in ([RFC 3164 §5.1](https://www.rfc-editor.org/rfc/rfc3164.html#section-5.1)). RFC 5424 (Gerhards, Adiscon, March 2009) replaced it. Its stated reason was that work on reliable and secure syslog lacked a standard, transport-independent message format to build on (§1); its TIMESTAMP, taken from RFC 3339, brought the UTC offset and the fractions of a second (§6.2.3).

</details>

```show
title: Whose clock stamps each signal
text: "The same outage reaches the noc host through six pipelines. Each carries a time, but not from the same clock."
simplifies: "One row per pipeline as this area's labs collect it; other collectors may add their own receive time."
scene:
  type: table
  from: "RFC 3416, 3418, 5424, 7011, 3954; IANA IPFIX registry; Prometheus docs; gNMI spec §2"
tables:
  "the clock behind each time":
    columns: [signal, "stamped by", "what the time is", finest]
    rows:
      - [SNMP poll, "poller (Prometheus)", "when the reply came", "1 ms"]
      - [SNMP trap, "agent, then receiver", "agent uptime; receipt", "0.01 s uptime"]
      - [syslog, "router, then rsyslog", "TIMESTAMP; timegenerated", "1 µs"]
      - [IPFIX, exporter, "first and last packet", "1 ms"]
      - [Prometheus, "Prometheus server", "the scrape", "1 ms"]
      - [gNMI, router, "data collected", "1 ns"]
simulate:
  - caption: "SNMP polling: the reply has no time in it. The poller's clock decides, and the value belongs to a whole polling interval, not an instant."
    mark: {"the clock behind each time": {SNMP poll: {"stamped by": warn}}}
  - caption: "A trap carries the agent's uptime, not a time of day. Its place on the calendar comes from the receiver."
    mark: {"the clock behind each time": {SNMP trap: {"what the time is": warn}}}
  - caption: "Syslog carries two times once it is collected: the router's TIMESTAMP and rsyslog's time of receipt. They should be close; when they aren't, one clock is wrong or the message was queued."
    mark: {"the clock behind each time": {syslog: info}}
  - caption: "Flow records carry the exporter's times of the first and last packet. They are right about the traffic, but arrive late: at the end of the flow, or at the active timeout."
    mark: {"the clock behind each time": {IPFIX: info}}
  - caption: "gNMI carries the router's own time to the nanosecond. Precise is not the same as right: it's only as good as the router's NTP."
    mark: {"the clock behind each time": {gNMI: {finest: ok, "stamped by": warn}}}
```

### When the clocks disagree

Put the router-stamped signals (syslog, gNMI, flow records) next to the collector-stamped ones (SNMP polls, Prometheus, trap receipts), and any offset between the two clocks moves one group against the other. A router that is two minutes slow writes its BGP log line two minutes "earlier" than it happened, which can put it before the interface errors that caused it. A timeline built that way says the session dropped first and the errors followed: the wrong story, told with real data.

The fix, during the incident, is to compare each source's event time with its receive time. RFC 5424 §7.1.4 suggests that when a message says `isSynced="0"`, the collector or relay may use its own time instead for correlating messages from different senders. The fix afterward is NTP on every device, and an alert on the offset itself.

```show
title: A slow clock rewrites the story
text: "Three records about one failure. A worked example: r2's clock runs two minutes slow, so its log line seems to come first."
simplifies: "Three records; the transport delay is under a second and left out."
scene:
  type: table
  from: "worked example for this lesson, not a lab run"
tables:
  "ordered by the time in the record":
    columns: [record, "time in record", "noc received", "stamped by"]
    rows:
      - ["r2 log: BGP Down", "09:59:33", "10:01:33", "r2 (2 min slow)"]
      - ["r1 errors (gNMI)", "10:00:04", "10:00:04", r1]
      - ["r1 log: BGP Down", "10:01:31", "10:01:31", r1]
simulate:
  - caption: "Sorted by the time each record carries, r2's BGP session went down first, half a minute before r1 saw any errors. Nothing on the link could explain that."
    mark: {"ordered by the time in the record": {"r2 log: BGP Down": bad}}
  - caption: "The noc host received r2's line at 10:01:33, two minutes after the time inside it. Every other source is within a second of its receive time."
    mark: {"ordered by the time in the record": {"r2 log: BGP Down": {"noc received": warn}, "r1 errors (gNMI)": {"noc received": ok}, "r1 log: BGP Down": {"noc received": ok}}}
  - caption: "Corrected by r2's offset, its line is at 10:01:33: errors first, then, 87 s later, both ends of the session dropping two seconds apart. The order makes sense again."
    tables: {"ordered by the time in the record": {set: [["r2 log: BGP Down", "10:01:33 (corrected)", "10:01:33", "r2 (2 min slow)"]]}}
    mark: {"ordered by the time in the record": {"r2 log: BGP Down": ok}}
```

<details class="deeper"><summary>Going deeper: event time and receive time in Prometheus and Loki</summary>

The two stores in this module treat time differently, and the difference decides where a wrong clock shows up.

**Prometheus** stamps what it scrapes. In this module it scrapes every 5 seconds (`scrape_interval: 5s` in `noc`'s `prometheus.yml`), and every sample gets the Prometheus server's time at the scrape. A target that exposes its own timestamps is believed by default (`honor_timestamps: true`), and then the target's clock decides instead.

Prometheus's storage is strict about order: its `out_of_order_time_window` setting, "how old an out-of-order/out-of-bounds sample can be", is 0 seconds by default, so a sample older than what Prometheus already holds is refused, not stored in the past. With Prometheus doing the stamping, that never happens; with targets sending old timestamps of their own, it can, and the samples are missing instead of misplaced.

**Loki** stores whatever time the shipper gives each line, and in this module the shipper, Grafana Alloy, is told which time to use per pipeline:

- **syslog**: `use_incoming_timestamp = true` in the `loki.source.syslog` listener, the time the router wrote. rsyslog passes the router's `timereported` on to Alloy, so a router whose clock is off puts its lines in the wrong place in Loki, quietly.
- **traps**: the handler `trap-to-loki` writes `ts=` with noc's time at receipt, and the `stage.timestamp` step of Alloy's `loki.process` uses it.
- **flows**: `flow2loki` writes `ts=` with each record's end time (nfdump's `%te`), r1's clock.

Without those settings Alloy stamps a line with the time it read it (the syslog listener's `use_incoming_timestamp` is false by default), which is right about noc and wrong about the event. Loki accepts lines out of order within a stream (the `unordered_writes` option, true by default; Loki 3's reference, the version in this module, marks the option deprecated), but rejects lines older than `reject_old_samples_max_age`: one week by default, and 168 hours (the same week) in this module's `loki.yaml`. So a router a few minutes slow lands in the wrong place, and a router more than a week slow isn't stored at all.

Step 4 of the timeline method below, comparing event time and receive time, needs both times somewhere. In this module that's the archive rsyslog writes on noc, `/var/log/remote/<host>.log`: each line starts with `timegenerated` (when noc received it), then `reported=` and the router's own time. Two times a second apart are transport; two minutes apart is a clock.

</details>

```quiz
question: "In this module, Alloy keeps the router's time on syslog lines and stamps trap lines with noc's time at receipt. r2's clock is two minutes slow. Which of r2's records lands out of place in Loki?"
choices:
  - text: "Its syslog lines, two minutes early"
    correct: true
    why: "use_incoming_timestamp keeps the time r2 wrote, from r2's slow clock. The line is stored two minutes before it happened."
  - text: "Its traps, two minutes early"
    why: "A trap carries only r2's uptime. trap-to-loki stamps it with noc's clock when it arrives, so its place is right."
  - text: "Neither: Loki stamps every line when it arrives"
    why: "Loki stores the time the shipper gives it. Here Alloy is told to use the router's time for syslog."
```

```quiz
question: "SNMP polls of r1 every 30 seconds show its error counter flat at 10:00:00 and higher at 10:00:30. When did the errors start?"
choices:
  - text: "At 10:00:30"
    why: "10:00:30 is when the poller saw the change, not when it happened. The reply carries no time of its own."
  - text: "At some moment in those 30 seconds"
    correct: true
    why: "A polled value belongs to its whole polling interval. To place it closer, you need a finer signal, such as gNMI's router-stamped updates."
  - text: "At the time in r1's GetResponse"
    why: "SNMP's response PDU has a request ID, error fields and the values, but no time field."
```

## Labels: the second join key

Time says *when*; labels say *where*. A Prometheus series and a Loki stream are each named by a set of labels, and Loki follows the same rules for label names as Prometheus. If both stores use the same names and values for the same things, you can move from one to the other with the same selector.

Grafana's Explore does this for you: when you switch a query from Prometheus to Loki, Grafana's documentation says, it "retains the labels from your query that exist in the logs" and uses them to query the log streams. Grafana's **Correlations** go further: a link from a field in one data source's results to a query in another, set up once and offered on every result.

That only works if the labels agree, and by default they often don't:

- **Different names for the same device.** Prometheus's `instance` label is the target's address and port, such as `192.168.101.1:9100`. The syslog pipeline names the sender by its host name, `r1`. Add a `host` label to both, with the same value, and keep `instance` for what it is.
- **Different names for the same interface.** SNMP's interface table indexes interfaces by `ifIndex`, a number; node_exporter, gNMI paths and log lines use the name, `eth4`. Map the index to the name when you collect (`ifName` in IF-MIB, the Management Information Base (MIB) module for interfaces), and give it the same label name everywhere. node_exporter already calls it `device`, so in this module an interface is `device="eth4"`.
- **A label only one side has.** A metric labeled `site` can't be joined to logs that aren't. Choose the few labels every pipeline sets: in this module's labs, `host` on every pipeline, `device` on node_exporter's interface metrics and their alerts, and `link` on the flow lines (`r1-eth4 (to r2)`).

Keep the shared set small. Loki's documentation is direct about it: prefer fewer labels with bounded values, because Loki "performs very poorly" when labels have high cardinality (many different values). An interface name is a good label; a peer's address that changes per session, or a flow's port number, belongs in the line, where LogQL, Loki's query language, can filter on it.

Loki was designed for this kind of join: sharing Prometheus's labels was one of its founding goals (the fold below tells that story). Loki's overview describes the result: it indexes only each stream's labels, not the contents of its lines, and a small index with highly compressed chunks lowers the cost ([Loki overview](https://grafana.com/docs/loki/latest/get-started/overview/)). Each new label value is one more stream for that index to hold.

<details class="deeper"><summary>Going deeper: why Loki shares Prometheus's labels</summary>

**Loki's labels.** Shared labels were one of Loki's founding goals. In a Grafana Labs post of December 2018, Goutham Veeramachaneni describes the team's aim: tag the logs with the same metadata Prometheus puts on the metrics, so that you can switch between the two seamlessly. Its agent, Promtail, took the same relabeling configuration as Prometheus to make the metadata match ([Veeramachaneni, 2018](https://grafana.com/blog/2018/12/12/loki-prometheus-inspired-open-source-logging-for-cloud-natives/)). The same post names two other goals: logs should be cheap, and the search kept simple, just grep. Promtail has since been retired: Grafana's documentation gives its end of life as March 2, 2026, and says all future feature development happens in Grafana Alloy, the shipper this module uses ([Promtail agent](https://grafana.com/docs/loki/latest/send-data/promtail/)). Alloy keeps the idea: its `loki.relabel` component rewrites each line's labels with relabeling rules (`source_labels`, `target_label`, `regex`, `action`), the same fields Prometheus's `relabel_configs` use ([loki.relabel](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.relabel/), [Prometheus configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/)).

</details>

```show
title: Making a metric and a log line join
text: "r1 and its eth4, the r1–r2 link, as three pipelines label them, before and after adding shared labels."
simplifies: "Two series and one stream; other labels are left out. The SNMP row is an example (this module's routers are read by node_exporter); the other two are as noc-stack collects them."
scene:
  type: table
  from: "noc-stack's noc.sh (noc-render, rsyslog senders); the SNMP row is an example"
tables:
  "labels as collected":
    columns: [store, series or stream, host, device]
    rows:
      - [Prometheus, "ifInErrors (SNMP)", "-", "-"]
      - [Prometheus, "node_qdisc_drops_total", "-", "-"]
      - [Loki, "syslog from r1", "-", "-"]
simulate:
  - caption: "As collected, the SNMP series knows r1 by its address and the interface by an ifIndex number. node_exporter names the interface eth4, but knows r1 only as 192.168.101.1:9100. The log stream knows only the sender's address. No selector matches all three."
    tables: {"labels as collected": {set: [[Prometheus, "ifInErrors (SNMP)", "instance 192.168.101.1", "ifIndex only"], [Prometheus, "node_qdisc_drops_total", "instance …:9100", eth4], [Loki, "syslog from r1", "sender 192.168.101.1", "-"]]}}
    mark: {"labels as collected": {"ifInErrors (SNMP)": {host: bad, device: bad}, "node_qdisc_drops_total": {host: bad}, "syslog from r1": {host: warn}}}
  - caption: "Labeling at collection adds host=r1 to every pipeline: noc-render puts it on the scrape targets, and rsyslog's sender table turns the address into the name. The SNMP index is mapped to its ifName and labeled device=eth4, node_exporter's name."
    tables: {"labels as collected": {set: [[Prometheus, "ifInErrors (SNMP)", r1, eth4], [Prometheus, "node_qdisc_drops_total", r1, eth4], [Loki, "syslog from r1", r1, "-"]]}}
    mark: {"labels as collected": {"ifInErrors (SNMP)": ok, "node_qdisc_drops_total": ok, "syslog from r1": ok}}
  - caption: "Now {host=\"r1\"} selects all three, and {host=\"r1\", device=\"eth4\"} narrows the metrics. The interface stays out of the log stream's labels: it's in the line, and LogQL can filter on it there."
    mark: {"labels as collected": {"syslog from r1": {device: muted}}}
```

```quiz
question: "In this module, noc-render gives r1's two scrape targets, `192.168.101.1:9100` (node_exporter) and `192.168.101.1:9342` (frr_exporter), the label `host=\"r1\"`. Why not join on `instance` instead?"
choices:
  - text: "instance is one exporter's address and port: r1 has two of them, and its log lines have neither"
    correct: true
    why: "The two exporters give r1 two instance values, and Loki's streams name the sender r1. A host label with one value per device matches all of them."
  - text: "Loki doesn't allow a label called instance"
    why: "Loki follows Prometheus's label naming rules, so it could. The values still wouldn't match: log lines don't come from a port."
  - text: "Prometheus needs a host label to scrape a target"
    why: "Prometheus scrapes by address. host is an extra label, added only so that other stores can be joined."
```

```quiz
question: "You often look for the log lines about one BGP peer. Should the peer's address be a Loki label?"
choices:
  - text: "Yes: every field you search on should be a label"
    why: "Every new label value makes a new stream. Loki's documentation warns that it performs very poorly with high-cardinality labels."
  - text: "No: keep it in the line and filter on it with LogQL"
    correct: true
    why: "Select the stream by a few bounded labels, such as host, then filter the lines for the address. The search stays fast and the index stays small."
  - text: "Only if Prometheus has a label with the same name"
    why: "Matching names help a join, but they don't make a high-cardinality label cheap in Loki."
```

## Alerts that know the topology

When the r1–r2 link fails, five alerts may be true at once. In this module's rule names: `LinkDown` for r1 eth4 and for r2 eth1, the two ends of the link; `BGPPeerDown` on r1, for its session to r2, and on r2, for its session to r1; and, if users lost enough fetches before the traffic moved to r3, `SLOFastBurn`, the service alert that pages when web1 fails too often. Five notifications for one fault is four too many, and at 03:00 the person reading them has to work out which is the cause.

Alertmanager has two tools for this. **Grouping** puts alerts with the same values of chosen labels (`group_by`) into one notification; the Prometheus documentation's example is a network partition that would otherwise send hundreds of alerts. **Inhibition** mutes alerts while another one is firing: in the documentation's words, "suppressing notifications for certain alerts if certain other alerts are already firing". An inhibition rule has three parts:

- `source_matchers`: the alert that must be firing, here `LinkDown`.
- `target_matchers`: the alerts to mute while it fires, here `BGPPeerDown`.
- `equal`: labels whose values must match between the two. With `equal: [host]`, r1's `LinkDown` mutes only r1's `BGPPeerDown`, and r2's mutes only r2's: a BGP session down on r3 or r4 might be a separate fault, and it still pages.

```yaml
inhibit_rules:
  - source_matchers: ['alertname="LinkDown"']
    target_matchers: ['alertname="BGPPeerDown"']
    equal: [host]
```

This is topology in the alerting config: someone has to know that a router's BGP sessions run over that router's links, and every alert has to carry the label that says which router. In this module every router alert does: `host` comes from the inventory (see the fold below). `SLOFastBurn` does too, but its `host` is `probe1`, the probe target's label, so no rule matching on `host` could tie it to a router's link even if the target matchers named it.

`host` is a coarse key. r1's `LinkDown` for eth4 also mutes `BGPPeerDown` for r1's session to r3, which runs over eth5 and could fail for another reason at the same time. A finer rule needs a finer label, such as a `link` on every alert involved. The configuration reference adds two cautions:

- A label missing from both alerts counts as equal, so `equal: [link]` in this module, where no alert has a `link` label, would let *every* `LinkDown` mute *every* `BGPPeerDown`.
- An alert that matches both the source and target sides can't inhibit alerts that also match both.

Inhibition only mutes the notification: the inhibited alerts still fire, and they still belong in the timeline.

Muting the service alert is a choice, not a rule. If users are affected and the link alert pages the network team, the service owner may still want to know. Which alerts page whom is alert design, the subject of `slo-web-alert-design`; this lesson needs only that a muted alert is still evidence.

Google's Site Reliability Engineering (SRE) book gives that choice its terms. Its chapter on monitoring, by Rob Ewaschuk, separates the symptom (what's broken) from the cause (why), and argues for spending much more effort on catching symptoms than causes, while calling white-box telemetry essential for debugging ([Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/)). It adds that in a layered system one person's symptom is another person's cause. Here, a link that drops packets is the network team's symptom and the web1 owner's cause. An inhibition rule writes one team's view of cause and effect into the configuration, so it's worth knowing whose view it is.

```show
title: One link down, fewer notifications
text: "Five alerts about one failure of the r1–r2 link, and what Alertmanager does with the inhibition rule above. The outage is an example; the rule names and labels are this module's."
simplifies: "Each alert's labels are cut to alertname and host. Every alert here is its own group, because this module groups by alertname and host."
scene:
  type: table
  from: "alert rules (noc.yml) and Alertmanager config in noc-incident's noc.sh; the outage is an example"
tables:
  "alerts about the r1–r2 link":
    columns: [alert, host, state, notification]
    rows:
      - ["LinkDown r1", "r1 (eth4)", firing, "-"]
      - ["LinkDown r2", "r2 (eth1)", firing, "-"]
      - ["BGPPeerDown r1", r1, firing, "-"]
      - ["BGPPeerDown r2", r2, firing, "-"]
      - [SLOFastBurn, probe1, firing, "-"]
simulate:
  - caption: "Without the rule, all five alerts fire and all five notify. Five notifications, one fault."
    tables: {"alerts about the r1–r2 link": {set: [["LinkDown r1", "r1 (eth4)", firing, sent], ["LinkDown r2", "r2 (eth1)", firing, sent], ["BGPPeerDown r1", r1, firing, sent], ["BGPPeerDown r2", r2, firing, sent], [SLOFastBurn, probe1, firing, sent]]}}
    mark: {"alerts about the r1–r2 link": {"LinkDown r1": warn, "LinkDown r2": warn, "BGPPeerDown r1": warn, "BGPPeerDown r2": warn, SLOFastBurn: warn}}
  - caption: "With the rule, each LinkDown matches the source side. Each BGPPeerDown matches the target side and has the same host as a firing LinkDown, so both are muted."
    tables: {"alerts about the r1–r2 link": {set: [["BGPPeerDown r1", r1, firing, inhibited], ["BGPPeerDown r2", r2, firing, inhibited]]}}
    mark: {"alerts about the r1–r2 link": {"LinkDown r1": ok, "LinkDown r2": ok, "BGPPeerDown r1": muted, "BGPPeerDown r2": muted}}
  - caption: "SLOFastBurn isn't a target, and its host is probe1: it still pages. That's the choice this rule makes."
    mark: {"alerts about the r1–r2 link": {SLOFastBurn: {notification: info}}}
  - caption: "The muted alerts are still firing. Alertmanager's view and the timeline keep them; only the notifications stop."
    mark: {"alerts about the r1–r2 link": {"BGPPeerDown r1": {state: info}, "BGPPeerDown r2": {state: info}}}
  - caption: "If the link never goes down, as when it only drops packets, LinkDown never fires and nothing is muted. Inhibition helps with the faults you can name in advance."
    tables: {"alerts about the r1–r2 link": {set: [["LinkDown r1", "r1 (eth4)", inactive, "-"], ["LinkDown r2", "r2 (eth1)", inactive, "-"], ["BGPPeerDown r1", r1, firing, sent], ["BGPPeerDown r2", r2, firing, sent]]}}
    mark: {"alerts about the r1–r2 link": {"LinkDown r1": {state: muted}, "LinkDown r2": {state: muted}, "BGPPeerDown r1": warn, "BGPPeerDown r2": warn}}
```

That last step is the outage worked below: a link that stays up but drops packets. No `LinkDown` fires, which is why the `noc-incident` lab's rule uses a different source alert, and why the timeline, not the alerts, has to find the cause.

<details class="deeper"><summary>Going deeper: where the topology in an inhibition rule comes from</summary>

An inhibition rule is only as good as the labels it compares, and Alertmanager knows nothing about the network: every bit of topology has to arrive on the alerts as labels.

In this module the labels come from one file. `/etc/noc/inventory` on noc has one line per device (its name, its management address, its roles), and `noc-render` writes every program's list from it: Prometheus's scrape targets, each with `host` set to the device's name; rsyslog's sender table, which turns a management address into the same name; and the trap handler and `flow2loki` read the file themselves. So `host="r2"` means the same router in every store, because no program was configured by hand.

The rule above uses `LinkDown` as its source. The `noc-incident` lab's fault is the one in the last step of the card, a link that drops packets but stays up, so its source alert is `LinkOutputDrops` instead, built from node_exporter's queue-drop counter. While that fires on a router, the lab's rule mutes the same router's `BGPPeerDown` and `LinkDown` (`equal: [host]`). The alerts all carry `host`, so the rule needs nothing new.

But a `host` rule is shaped differently from a `link` rule: it mutes every session alert on that router, whichever link the session uses. Matching by link would need a `link` label on every alert involved, added by someone who knows which interfaces face each other: for example, a label in the alert rule, or a relabeling step fed from an inventory that names the links.

Grouping uses the same labels. This module's Alertmanager groups by `[alertname, host]`, waits 5 seconds (`group_wait`) before the first notification of a new group, 30 seconds (`group_interval`) before telling about new alerts in a group it has already notified, and 4 hours (`repeat_interval`) before repeating one that hasn't changed. Inhibited alerts stay visible: Alertmanager's API lists them with `inhibited=true`, and each says which alert inhibits it (`inhibitedBy`), which is how the `noc-incident` lab checks that its rule worked.

</details>

```quiz
question: "With the rule above, `LinkDown` fires for r1 eth4, the r1–r2 link. At the same moment r1's BGP session to r3, over eth5, goes down for an unrelated reason. Does its `BGPPeerDown` reach the pager?"
choices:
  - text: "No: it has the same host as the firing LinkDown, so it is muted"
    correct: true
    why: "equal: [host] compares only the router. r1's LinkDown mutes every BGPPeerDown on r1, whichever link the session uses: the cost of a coarse key."
  - text: "Yes: the session runs over another link"
    why: "The rule can't see links, only the labels it compares. Telling the two links apart would need a link label on both alerts."
  - text: "Yes: inhibition only works within one Alertmanager group"
    why: "Inhibition doesn't depend on grouping. It compares the source and target alerts' labels, whatever group each is in."
```

```quiz
question: "During an outage, Alertmanager inhibits r2's `BGPPeerDown`. Does it belong in the timeline?"
choices:
  - text: "No: inhibited alerts are dropped by Alertmanager"
    why: "Inhibition only stops the notification. Prometheus still has the alert firing, and Alertmanager lists it as inhibited."
  - text: "Yes: it still fired, and its start time is evidence"
    correct: true
    why: "A muted consequence is still a row in the story: when the session dropped tells you how long the cause took to break it."
  - text: "Only once it resolves"
    why: "An alert is evidence from the moment it starts firing, whether or not anyone was paged."
```

## A timeline from the page back to the first cause

A page tells you that something is wrong and roughly since when. It doesn't tell you why, and it's rarely the *first* thing to happen: an alert waits for its `for:` duration before it fires ("pending" until then, in Prometheus's alerting rules), and a burn-rate alert waits for enough of the error budget to go (the budget is the share of failures the SLO allows, and the burn rate is how fast it's being spent). So you start at the page and walk backward:

1. **Fix the window.** Take the page's start time and look from a few minutes before it to now, in every source, with one shared time range (one Grafana dashboard, or Explore panes with the same range).
2. **Narrow the place.** The page's labels say which service or path. Follow the path to the devices and links it crosses, and filter every source by their `host` label, and the metrics by `device`.
3. **List every change.** From each source, write down each change in that window and place: a counter that started climbing, a log line, a trap, traffic that moved, an alert that went pending. Note whose clock stamped each one.
4. **Check the clocks.** For each source, compare event time and receive time. If one is off, correct it, or mark its rows as uncertain.
5. **Order them, and ask "what explains this?"** of each row, from the latest back. The earliest row that explains the rows after it is the first cause; the rest are consequences.

Then check the answer against the signals that should agree. Drops on a link should show at both of its ends. A BGP session that went down should show in both routers' traps and log lines, and in frr_exporter's peer state. If one source disagrees, find out why before you trust the story.

The outage below shows the method on a real run: the `noc-incident` lab's test run of Dec 24, through PYITE's lab tester, as that lab's README records it. The lab's drill puts 30% packet loss on the r2–r4 link, the primary path between the users behind r1 and `web1` behind r4, and three minutes later makes it lose every packet. Every clock in the lab is the virtual machine's, so the times line up; a run of your own will have other times and the same order.

```show
title: The r2–r4 outage, from the page back to the cause
text: "The noc-incident test run of Dec 24. Every source's records about the drill, in UTC, with whose clock each time came from."
simplifies: "One row per record the lab's README lists, cut to a few words; the probe's time is the first scrape that showed failures."
scene:
  type: table
  from: "noc-incident test run (Dec 24): timeline and pager.jsonl on noc"
tables:
  "timeline, UTC":
    columns: [time, source, "what it shows", "stamped by"]
    rows:
      - ["16:43:44", drill, "drill start", noc]
      - ["16:43:46", drill, "30% loss on r2–r4", r2]
      - ["16:43:47", probe, "web1 fetches failing", "noc (Prometheus)"]
      - ["16:44:04", page, "LinkOutputDrops r2 eth2, r4 eth1", "noc (pager)"]
      - ["16:44:07", page, "SLOFastBurn", "noc (pager)"]
      - ["16:46:46", drill, "loss now 100%", r2]
      - ["16:46:53", trap, "bgpBackwardTransition r2, r4", "noc (receipt)"]
      - ["16:47:04", page, "BGPPeerDown r2, r4", "noc (pager)"]
      - ["16:47:10", flow, "r1's traffic now via r3 (eth5)", r1]
      - ["16:47:44", page, "SLOFastBurn resolved", "noc (pager)"]
simulate:
  - caption: "Start at the page, 16:44:07: SLOFastBurn, with host=probe1. It says only that web1 is failing for users. The window starts a few minutes before it."
    mark: {"timeline, UTC": {"16:44:07": bad}}
  - caption: "The probe: web1's fetches have failed since 16:43:47, but only some of them. A dead link fails them all; a link that fails some is losing packets."
    mark: {"timeline, UTC": {"16:43:47": warn}}
  - caption: "The flow records: until 16:47:10, r1's bytes stay on r1-eth4, toward r2. The traffic hasn't moved, so the trouble is on the path through r2, and BGP hasn't noticed."
    mark: {"timeline, UTC": {"16:47:10": muted}}
  - caption: "Interface metrics: LinkOutputDrops paged 3 s before SLOFastBurn, for both ends of one link, r2 eth2 and r4 eth1. The queue drops began with the loss, at 16:43:46: the earliest record that explains the page."
    mark: {"timeline, UTC": {"16:44:04": ok, "16:43:46": ok}}
  - caption: "Run forward and the rest follows. The loss reaches every packet at 16:46:46; 7 s later the traps say both ends' hold timers expired; r1 moves the traffic to r3; the page resolves over the longer path. All consequences."
    mark: {"timeline, UTC": {"16:46:53": muted, "16:47:04": muted, "16:47:10": muted, "16:47:44": muted}}
  - caption: "The first cause is the loss on the r2–r4 link. The drill rows say what made it: in the lab you know there was a change; on a real network you'd only know if someone recorded it."
    mark: {"timeline, UTC": {"16:43:44": info, "16:43:46": ok, "16:46:46": info}}
```

Look at what each source added. The probe saw trouble first, within a second of the loss, because `probe1` fetches every 5 seconds and gives up after 1; it said *users are hurting* and, by failing only some fetches, *packets are being lost*. The queue-drop metrics said *where*: both ends of the r2–r4 link, each side counting what it sends. The flow records said the traffic hadn't moved yet, which ruled out a routing change, and later showed where it went.

The traps said *why* the sessions ended, `last_error="04 00"`, Hold Timer Expired (RFC 4271): no keepalive had got through for the 9-second hold time.

The page came 21 seconds after the loss began, quick because the lab had run for under a minute, so the 5-minute window held few good fetches to outweigh; the lab's README notes an earlier run, started 7 minutes in, that paged after 111 seconds.

The fix goes where the first cause is, here the link (in the lab, the queue that drops; on a real network, a cable, an optic or a port), and the proof is the same timeline run forward: drops stop, the sessions come back, r1's traffic returns to r1-eth4, the burn rate falls.

<details class="deeper"><summary>Going deeper: changes as a signal</summary>

Google's SRE book puts it plainly: "SRE has found that roughly 70% of outages are due to changes in a live system." So one of the first questions after any page is *what changed?* A configuration pushed, a software release, a maintenance window, a cable moved. Yet a change rarely shows up in the metrics, logs or traps as a change: you see its effects, and you have to guess the cause, unless someone wrote the change down where the timeline can read it.

Grafana's **annotations** are one place to write it. Its documentation describes them as a way "to mark points on a visualization with rich events": a vertical line on every graph, with a text and tags, or a shaded region from a start time to an end time.

You can add one by hand on a panel, or from a script or a pipeline through Grafana's HTTP API, `POST /api/annotations`, with `time` (and `timeEnd`, for a region) in milliseconds since 1970, a `text` and `tags`. An annotation with no dashboard or panel belongs to the whole organization and appears on any dashboard whose annotation query asks for its tags. A dashboard can also draw annotations from a query on any data source, so a Loki query for configuration-change log lines puts every change on every graph, at the time the line carries.

The `noc-incident` lab has a change of its own: `drill start` on noc writes the drill's number and its start time, and the routers start the fault when they see it. That's why its timeline begins with rows for the drill, before any signal moved. Treat a change event like any other row: it has a clock (here noc's and r2's), and it is a *candidate* first cause, the first one to test, not proof. A change at 10:00 and errors at 10:01 are a strong hint; errors that started at 09:55 rule the change out.

</details>

<details class="deeper"><summary>Going deeper: BMP, the BGP event stream</summary>

In the recorded outage, the BGP resets showed up as traps from r2 and r4 and as each router's log lines, each in its own format, and none of them said which routes went away.

The **BGP Monitoring Protocol (BMP)**, RFC 7854, gives a collector one stream for all of it: the router and the collector keep a Transmission Control Protocol (TCP) connection open (which side opens it is set in the configuration, §3.2), and the router pushes a **Peer Up** message when a session comes up, a **Peer Down** when one ends, and **Route Monitoring** messages carrying the BGP UPDATEs themselves, so the collector sees every route a peer announced or withdrew. The `inet-bmp-monitoring` lab builds a BMP session and reads each message type; this lesson only needs what BMP adds to a timeline.

- **The why, in the message.** A Peer Down carries a reason code (RFC 7854 §4.9): the local system closed the session with a NOTIFICATION (1) or without one (2), the remote system closed it with a NOTIFICATION (3) or without one, including the transport going away (4), or (5) the router simply stopped monitoring that peer because of a configuration change. Code 5 matters for a timeline: it isn't a session failure at all, and the peer may still be up.
- **The when, from the router's clock.** Every message about a peer (all but Initiation and Termination) has a per-peer header with a timestamp: "the time when the encapsulated routes were received", in seconds and microseconds since 1970 (§4.2). Precision depends on the implementation, and zero means the router didn't say. Like syslog and gNMI, it's the router's time, as right as the router's NTP.
- **The what-next.** Route Monitoring shows which prefixes were withdrawn and which routes replaced them, which in the recorded outage only the flow records could show, and only after the traffic had moved.

This module doesn't run BMP; its routers report BGP through logs, traps and frr_exporter. Where BMP is available, it's the source to ask first about routing, because one stream from each router answers when, why and what changed.

</details>

```quiz
question: "In the recorded run the loss began at 16:43:46 and the page came at 16:44:07. Why 21 seconds later, and not at once?"
choices:
  - text: "Both burn-rate windows had to be over 14.4% errors, and the 5-minute window fills slowly"
    correct: true
    why: "SLOFastBurn needs the 25-second and the 5-minute error ratios over the line together. The short one crosses within seconds; the long one has to outweigh its good fetches."
  - text: "Prometheus evaluates the rules only once a minute"
    why: "This module evaluates them every 5 seconds. The wait is in the data the windows hold, not in the evaluation."
  - text: "Alertmanager holds a new page for repeat_interval first"
    why: "repeat_interval spaces out repeats of a page already sent. A new group waits only group_wait, 5 seconds in this module."
```

```quiz
question: "gNMI shows errors climbing on r1 eth4, but the SNMP error series you selected for the same interface stays flat. What do you do first?"
choices:
  - text: "Trust gNMI: it's stamped to the nanosecond"
    why: "A finer stamp doesn't make a value right. Two sources that should agree and don't mean something in the evidence is wrong."
  - text: "Check that the SNMP series really is eth4: its ifIndex mapped to the right ifName, and its polls arriving"
    correct: true
    why: "A wrong ifIndex-to-name map, or a poll that stopped, makes a flat line for the wrong reason. Find why they disagree before trusting either."
  - text: "Leave SNMP out of the timeline"
    why: "A source that disagrees is a question to answer, not a row to delete. Its disagreement may be the clue."
```

### After the outage

Once service is back, the timeline is the most useful thing the incident leaves behind. A **postmortem** turns it into a written record: in the terms of Google's Site Reliability Engineering (SRE) book, the incident, its impact, what was done to mitigate or resolve it, its causes and the follow-up actions that keep it from happening again, written to find the contributing causes without blaming any person or team ([Postmortem Culture](https://sre.google/sre-book/postmortem-culture/)).

Running postmortems, along with paging, on-call and incident response, belongs to the IT operations area, whose postmortem module (`ops-postmortem`) comes later in the course. What this area adds is the evidence: a timeline with every source, every clock checked, and the first cause told apart from its consequences.

## Summary

- Records from different signals are put together on two join keys: time, which says when, and labels, which say where.
- An NTP client works out its clock's offset from four timestamps. The formula assumes the delay is the same both ways, so an uneven path shows up as offset error, half the difference between the two directions.
- Every signal carries a time, but not from the same clock. The router stamps syslog, gNMI updates and flow records; the collector stamps SNMP polls, Prometheus scrapes and the receipt of a trap.
- A wrong clock moves a router's records against everyone else's and can put a consequence before its cause. Compare each source's event time with its receive time before you trust the order.
- Metrics and logs join only if every pipeline uses the same label names and values for the same device. Keep the shared set small, and leave high-cardinality values in the log line.
- Grouping puts related alerts into one notification, and inhibition mutes the consequences while the cause's alert fires. A muted alert still fires and still belongs in the timeline.
- To find the first cause, start at the page and work backward: fix the window, narrow the place, list every change, check the clocks, then ask what explains each row.
- In the recorded outage the first cause was the packet loss on the r2–r4 link. The BGP resets and the move to the path through r3 were consequences.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Join key | The value two records must share to be put together: a time range, or a label | The big picture |
| Event time | When the device says something happened, by its own clock | The big picture |
| Receive time | When the collector got the record, by the collector's clock | The big picture |
| Clock offset | How far one clock is from another, or from UTC, at a given moment | Time is the join key |
| Round-trip delay | The time the request and reply spent on the path, without the server's holding time | Time is the join key |
| Stratum | How many steps a server is from a reference clock; stratum 1 is synchronized to the reference itself | Time is the join key |
| Cardinality | How many different values a label has; Loki performs poorly when it is high | Labels: the second join key |
| Grouping | Putting alerts with the same values of chosen labels into one notification | Alerts that know the topology |
| Inhibition | Muting some alerts' notifications while another alert, their likely cause, is firing | Alerts that know the topology |
| Timeline | Every source's records about one incident in one list, ordered by event time, with each time's clock | A timeline from the page back to the first cause |
| First cause | The earliest change in the timeline that explains the rest | A timeline from the page back to the first cause |
| Postmortem | The written record of an incident, its impact, its causes and the follow-up actions, without blame | After the outage |

## Check your understanding

1. An NTP client stamps T1 = 0 ms and T4 = 30 ms; the server stamps T2 = 25 ms and T3 = 26 ms. What are the offset and the round-trip delay? Which way is the client's clock off?
2. A Get response from an SNMP agent has no time in it. Where does the time of a polled value come from, and how precise is it with a 60-second poll?
3. A syslog line arrives with `[timeQuality tzKnown="1" isSynced="0"]` and a TIMESTAMP two minutes before rsyslog's `timegenerated`. What do you suspect, and which time do you use in the timeline?
4. Your Prometheus series for r1 has `instance="192.168.101.1:9116"` and its Loki stream has `hostname="r1"`. What would you change so that one selector finds both?
5. An inhibition rule mutes `BGPPeerDown` while `LinkDown` fires, with `equal: [link]`. In this module no alert has a `link` label. What happens to every `BGPPeerDown` when any link goes down, and why?
6. In the recorded `noc-incident` run, why is the loss on the r2–r4 link, and not the BGP reset, the first cause? Which records showed it before the page?

## Where you'll see this

- `noc-stack`: every pipeline on one network, with a shared `host` label from one inventory, node_exporter's `device` for interfaces, and one dashboard per router for the same time range.
- `noc-incident`: the outage in this lesson's timeline, which you run yourself, from the SLO page back to the loss on the r2–r4 link.
- `noc-troubleshooting`: incidents that need two signals to agree, one of them an alert that keeps firing and clearing again.
- `slo-web-alert-design` (the module before this one): routing, grouping and the inhibition rule above, tested with `amtool`.
- `inet-bmp-monitoring`: a BMP session from a router to a collector, and each message type, including Peer Down and its reason.

## Implementation notes

- Every container in a PYITE lab reads one wall clock, the virtual machine's: Linux time namespaces offset only the monotonic and boot-time clocks, not the time of day ([time_namespaces(7)](https://man7.org/linux/man-pages/man7/time_namespaces.7.html)). So the clocks in a lab agree unless a lab sets an offset on purpose, and a real network's drift has to be made, not waited for.
- rsyslog keeps both times on every message: `timereported`, from the sender's header, and `timegenerated`, set when rsyslog received it. A template that writes both lets you compare them later ([timereported](https://docs.rsyslog.com/doc/reference/properties/message-timereported.html), [timegenerated](https://docs.rsyslog.com/doc/reference/properties/message-timegenerated.html)).
- Prometheus's `timestamp()` function returns each sample's timestamp, and `time()` the query's evaluation time, which helps when you need to see how old a series' last sample is ([PromQL functions](https://prometheus.io/docs/prometheus/latest/querying/functions/)).

## Reference

- [RFC 5905](https://www.rfc-editor.org/rfc/rfc5905.html): NTP version 4; accuracy (§1), stratum (§3), offset, delay, dispersion and jitter (§4, §8)
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html): syslog TIMESTAMP (§6.2.3), `timeQuality` and its use for correlation (§7.1)
- [RFC 3416](https://www.rfc-editor.org/rfc/rfc3416.html): SNMP PDUs, and `sysUpTime.0` first in every trap (§4.2.6)
- [RFC 3418](https://www.rfc-editor.org/rfc/rfc3418.html): `sysUpTime`, in hundredths of a second
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html): IF-MIB, `ifIndex`, `ifName` and `ifCounterDiscontinuityTime`
- [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html): IPFIX Export Time (§3.1) and record times relative to it (§5.1)
- [IANA IPFIX Information Elements](https://www.iana.org/assignments/ipfix/ipfix.xhtml): `flowStartMilliseconds` (152), `flowEndMilliseconds` (153), `flowActiveTimeout` (36)
- [RFC 3954](https://www.rfc-editor.org/rfc/rfc3954.html): NetFlow version 9, `FIRST_SWITCHED` and `LAST_SWITCHED` in exporter uptime
- [gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): Notification `timestamp` (§2.1) in nanoseconds since 1970 (§2.2.1)
- [Prometheus: writing exporters](https://prometheus.io/docs/instrumenting/writing_exporters/): leave timestamps to Prometheus
- [Prometheus configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/): `honor_timestamps`, `honor_labels`, and the TSDB's `out_of_order_time_window` (default 0 s)
- [Prometheus alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): `for:` and the pending state
- [Alertmanager concepts](https://prometheus.io/docs/alerting/latest/alertmanager/): grouping and inhibition
- [Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): `inhibit_rule`, `source_matchers`, `target_matchers`, `equal`
- [Grafana: Logs in Explore](https://grafana.com/docs/grafana/latest/explore/logs-integration/): switching from metrics to logs keeps the shared labels
- [Grafana: Correlations](https://grafana.com/docs/grafana/latest/administration/correlations/): links from one data source's results to a query in another
- [chronyc manual](https://chrony-project.org/doc/4.5/chronyc.html): `tracking` (system time, last and RMS offset, stratum, root delay and dispersion, leap status), `sources` (Reach, LastRx, Last sample) and `makestep`
- [Google SRE book: Postmortem Culture](https://sre.google/sre-book/postmortem-culture/): what a postmortem records, and blameless postmortems
- [Loki: understand labels](https://grafana.com/docs/loki/latest/get-started/labels/): label naming as in Prometheus, and keeping cardinality low
- [node_exporter timex collector](https://github.com/prometheus/node_exporter/blob/master/collector/timex.go): `node_timex_offset_seconds`, `node_timex_sync_status`
- [Loki configuration](https://grafana.com/docs/loki/latest/configure/): `reject_old_samples`, `reject_old_samples_max_age` (default one week)
- [Loki 3.4 configuration](https://grafana.com/docs/loki/v3.4.x/configure/): `unordered_writes` (default true, deprecated)
- [Grafana Alloy: loki.source.syslog](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.syslog/): `use_incoming_timestamp` (default false) and the `__syslog_message_*` labels
- [Promtail agent](https://grafana.com/docs/loki/latest/send-data/promtail/): end of life March 2, 2026; future development in Alloy
- [RFC 7854](https://www.rfc-editor.org/rfc/rfc7854.html): BMP; per-peer header timestamp (§4.2), Peer Down reason codes (§4.9)
- [Grafana: annotate visualizations](https://grafana.com/docs/grafana/latest/dashboards/build-dashboards/annotate-visualizations/): annotations by hand and from data source queries
- [Grafana annotations HTTP API](https://grafana.com/docs/grafana/latest/developers/http_api/annotations/): `POST /api/annotations`, `time` and `timeEnd` in milliseconds, organization annotations
- [Google SRE book: Introduction](https://sre.google/sre-book/introduction/): roughly 70% of outages are due to changes in a live system
- [RFC 958](https://www.rfc-editor.org/rfc/rfc958.html), Network Time Protocol, D. L. Mills, September 1985: evolved from the Time Protocol and ICMP Timestamp; formats only, no algorithms (§1)
- RFC 5905, header and §1: authors (Mills, Martin, Burbank, Kasch), June 2010, and what version 4 changed from version 3 (see the RFC 5905 entry above for the link)
- Leslie Lamport, "Time, Clocks and the Ordering of Events in a Distributed System", Communications of the ACM 21, 7 (July 1978), 558-565; Lamport's notes on it, the origin in Johnson and Thomas's note, and the partial causal order: [Lamport's publications page](https://lamport.azurewebsites.net/pubs/pubs.html#time-clocks)
- [RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html), The BSD syslog Protocol, C. Lonvick, August 2001: TIMESTAMP with no year or zone (§4.1.2), patching the year in on collectors (§5.1)
- RFC 5424, header and §1: R. Gerhards (Adiscon), March 2009, obsoletes RFC 3164, and why a new standard was needed (see the RFC 5424 entry above for the link)
- Goutham Veeramachaneni, [Loki: Prometheus-inspired, open source logging for cloud natives](https://grafana.com/blog/2018/12/12/loki-prometheus-inspired-open-source-logging-for-cloud-natives/), Grafana Labs blog, December 2018: the goals (cheap logs, simple search, the same metadata as Prometheus) and Promtail's relabeling
- [Loki overview](https://grafana.com/docs/loki/latest/get-started/overview/): only the labels are indexed, not the log contents
- Rob Ewaschuk, [Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/), Google SRE book, chapter 6: symptoms versus causes, paging on symptoms, one person's symptom is another's cause
- This module's labs, `noc-stack` and `noc-incident`: `noc.sh` (inventory, `noc-render`, rsyslog, Alloy, Loki, Prometheus and Alertmanager configs), the source of the big picture card and the "Going deeper" values
