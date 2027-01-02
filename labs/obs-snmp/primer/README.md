# Watching a network: five signals, and where SNMP fits

## Introduction

**What observability is, and the problem it solves.** A network that works is silent. You hear from it when a user calls: "the internet is slow", "I can't reach the file server". The first questions are always the same. Since when? Where? How bad? What else changed at that moment? **Observability** is everything you set up before the call so that you can answer them from data, not guesses.

A router or a switch gives off several kinds of evidence about itself. This area calls them **signals**, and there are five:

1. **Metrics:** numbers sampled over time, such as bytes received on an interface.
2. **Logs:** one line of text per event, such as "BGP neighbor 10.0.1.1 down".
3. **Flow records:** a summary of each conversation that crossed a device: who talked to whom, how much.
4. **Streaming telemetry:** the device sends its own state, on a schedule or as soon as it changes.
5. **Active probes:** a test you send on purpose, such as a ping every 10 seconds, to see what a user would see.

**What SNMP is.** The Simple Network Management Protocol (SNMP) is the oldest way to collect those signals, and the one this module is about. A **manager**, the collector, asks an **agent**, a program on the device, for values such as interface counters, and the agent can also send a message of its own when something changes (RFC 3411). The rest of this lesson says where that fits among the five signals.

**Where SNMP came from.** Some history explains the version names. SNMP's authors had earlier written the Simple Gateway Monitoring Protocol (SGMP) ([RFC 1028](https://www.rfc-editor.org/rfc/rfc1028.html), 1987), which describes itself as an interim response to immediate gateway monitoring needs. RFC 1157 (1990) says the Internet's two-prong strategy was SNMP in the short term, with the Open Systems Interconnection (OSI) network management framework to be examined for the long term.

The people are named in the RFCs. SGMP's authors were J. Davin of Proteon, J. Case of the University of Tennessee at Knoxville, M. Fedor of Cornell University and M. Schoffstall of Rensselaer Polytechnic Institute.

SGMP's design strategy was to minimize the number and complexity of management functions realized by the gateway itself ([RFC 1028 §2](https://www.rfc-editor.org/rfc/rfc1028.html)). On 21 March 1988, the Internet Activities Board (IAB) endorsed the recommendations of a review committee's report, recommended SNMP as the basis for network management in the short term, and urged the SNMP working group to be "extremely sensitive to the need to keep SNMP simple" ([RFC 1052](https://www.rfc-editor.org/rfc/rfc1052.html), V. Cerf, April 1988).

The first SNMP, RFC 1067, came in August 1988 from the same four authors, beside the first Structure of Management Information (SMI, RFC 1065) and Management Information Base (MIB, RFC 1066) by M. Rose and K. McCloghrie.

A second review group in 1989 found the requirements of SNMP and the OSI framework more different than anticipated, so the requirement that the SMI and MIB suit both was suspended.

RFC 1157, of May 1990, is the version now called SNMPv1, by J. Case (SNMP Research), M. Fedor and M. Schoffstall (Performance Systems International) and J. Davin (MIT Laboratory for Computer Science). It is not backward-compatible with SGMP, but says the original philosophy, design decisions and architecture remain intact ([RFC 1157 §2](https://www.rfc-editor.org/rfc/rfc1157.html#section-2)). Versions 2 and 3 followed; how they came about is in the fold "Going deeper: three versions, and what each one changed", under Where SNMP fits.

**Where it's used today.** SNMP was meant for the short term, and it is still in wide use. A 2002 workshop of the Internet Architecture Board found it widely deployed for basic monitoring, with core MIB modules such as the Interfaces MIB (IF-MIB) implemented on most networking devices ([RFC 3535 §2.1](https://www.rfc-editor.org/rfc/rfc3535.html#section-2.1)), but not widely used for configuring them (RFC 3535 §5). The Internet Engineering Task Force's (IETF) 2012 overview of its management standards still calls SNMP widely used for monitoring fault and performance data, and says counters of the bytes and packets going in and out of interfaces have been especially useful ([RFC 6632 §2.1.2](https://www.rfc-editor.org/rfc/rfc6632.html#section-2.1.2)). Newer tools read it too: Prometheus, the monitoring system of `auto-observability-primer`, recommends its SNMP exporter for bringing SNMP data in, starting with an IF-MIB module ([Prometheus SNMP Exporter](https://github.com/prometheus/snmp_exporter)); `tel-lab-compare` reads one interface counter through it.

**Where this lesson fits.** This is the first lesson of the Observability area, and of its first module, on SNMP. This reading lesson has nothing to run. It explains what each signal is good for and what it costs, how they're collected, and what is worth watching. Then it shows where SNMP, the oldest of them, fits, and what the rest of this module teaches about it. Next, `snmp-reading-mibs` explains the tree of values an agent serves; the five `snmp-scale-*` labs then poll, secure and extend two routers' agents, and `snmp-troubleshooting` closes the module with three tickets.

## Before you start

- `services-reading-management-plane` and `services-logging-snmp-frr`: syslog, a device's log lines sent to a collector, and a first use of SNMP: a Get (read one value), a walk (read a whole subtree) and a trap (a message the device sends) by hand.
- `ospf-adjacencies-hellos` and `bgp-reading-ibgp-and-best-path` (optional): what an Open Shortest Path First (OSPF) neighbor and a Border Gateway Protocol (BGP) session are, because this module's routers run both.

## The big picture

Each of the first questions from the Introduction has a signal that answers it best. "Since when?" is a timestamp, and a log line carries one. "How bad?" is a size, and a metric measures it. "Who is affected?" is a list of conversations, which flow records keep. "What does a user see?" is something only a test that behaves like a user can say. And "what else changed?" means comparing all of them on one time line. The rest of this lesson is about telling these apart, so that when a ticket comes in you know which data to open first, and what you'd need to have collected beforehand for the answer to exist at all.

That last point is the hard one. Evidence you didn't collect before the call is gone: a router doesn't keep last Tuesday's traffic, and a log line that was never sent can't be read later. So observability is a set of choices made in advance, under a budget: which signals, from which devices, how often, and kept for how long.

You might wonder why networks carry five separate signals instead of one that answers every question. The reason is a trade-off between detail and volume: the more detail you keep, the more you must store and move. Each signal keeps one kind of detail and drops the rest. Metrics drop individual conversations, so they stay compact enough to keep for a long time. Logs keep one line per event. Flow records summarize each conversation into a single record. Watching a real network means combining them, so one signal's blind spot is covered by another.

The labs in this module give you a small piece of that, on a network you can break. Here is what flows in it, before any of the area's other tools exist.

```show
title: The signals in this module's network
text: "pc1 sends traffic through r1, nms polls r1's counters, and r1 tells nms when a link changes: one metric by pull and one event by push."
simplifies: "Two of the five signals; logs, flow records, telemetry and probes come in the area's later modules. Values from the snmp-scale labs."
stage:
  nodes:
    pc1: {at: [80, 80], kind: host, label: pc1}
    r1: {at: [300, 80], label: r1}
    r2: {at: [520, 80], label: r2}
    nms: {at: [300, 260], kind: server, label: nms}
  links: [pc1-r1, {r1-r2: eth3}, {r1-nms: "UDP 161/162"}]
simulate:
  - caption: "pc1 sends nms a steady 8 Mbit/s stream of UDP across r1. This is the traffic the counters will count: every byte crosses r1's eth1."
    send:
      - {path: [pc1, r1, nms], label: "8 Mbit/s", color: "#e8590c"}
  - caption: "Pull: nms asks r1's agent, on UDP port 161, for its uptime and eth1's 64-bit byte counter, and gets two numbers back. Two such readings make a rate."
    send:
      - {path: [nms, r1], label: "Get", color: "#1c7ed6", pdu: {proto: SNMPv2c GetRequest, community: lab-ro, OIDs: "sysUpTime.0, ifHCInOctets"}}
      - {path: [r1, nms], label: "Response", color: "#2b8a3e", at: 0.5, pdu: {proto: SNMPv2c Response, sysUpTime: "155150", ifHCInOctets: "4585868848"}}
  - caption: "Push: r1's link to r2 goes down. r1 doesn't wait to be asked: it sends a linkDown trap to UDP port 162 on nms, and nothing comes back."
    links: {r1:r2: down}
    send:
      - {path: [r1, nms], label: "linkDown trap", color: "#c92a2a", pdu: {proto: SNMPv2-Trap, community: lab-trap, ifOperStatus: "down(2)"}}
  - caption: "That's two signals. The counter says how much crossed eth1; the trap says eth3 went down and when. Neither says whose traffic it was or what pc1's user felt: that needs the other three."
```

```quiz
question: "A user reports the network was slow for ten minutes yesterday. Nothing was being collected then. What can you still find out from the routers today?"
choices:
  - text: "Very little: their counters keep only a running total, so yesterday's ten minutes can't be told apart from the rest"
    correct: true
    why: "A counter is a total since some start, and a rate needs two readings taken at the time. Evidence not collected before the call is gone."
  - text: "Everything: a router keeps a history of its own traffic, and SNMP can read it"
    why: "The standard interface counters are running totals, not a history; a poller builds the history by reading them on a schedule."
  - text: "Only the logs, because every router stores all its log lines forever"
    why: "Only what a router wrote to its own disk or buffer is still there, if it kept anything, and log lines say what happened, not how much traffic was slow."
```

```mermaid
flowchart LR
  P["snmp-primer<br/>(this lesson)"] --> M["snmp-reading-mibs<br/>MIBs, tables, indexes"]
  M --> S1["snmp-scale-poll<br/>GetBulk, counters, rates"]
  S1 --> S2["snmp-scale-wrap<br/>32-bit wraps, restarts"]
  S2 --> S3["snmp-scale-v3<br/>users, keys, views"]
  S3 --> S4["snmp-scale-traps<br/>traps, informs, handlers"]
  S4 --> S5["snmp-scale-agentx<br/>OSPF and BGP MIBs"]
  S5 --> T["snmp-troubleshooting<br/>three tickets"]
```

The area goes on after this module: Prometheus and alerts (`auto-observability-primer`), then logs, flow records, streaming telemetry, service levels and a network operations center, one module each.

### Concepts for this lesson

- **Signal.** A kind of evidence a device gives off: a metric, a log line, a flow record, a telemetry update, a probe result.
- **Collector.** The program that receives or fetches a signal and stores it.
- **Manager and agent.** SNMP's names for the two ends: the agent is the program on the device that answers, and the manager is the collector that asks.
- **Pull.** The collector asks; the device answers. SNMP polling and Prometheus scraping are pull.
- **Push.** The device sends without being asked. Syslog, SNMP traps, flow export and most streaming telemetry are push.
- **Cardinality.** How many separate time series a metric makes: one per interface, per router, per label value.

## One failure, five views

Here is the same event, the link between two routers failing for a minute, as each signal would report it. Step through it, and notice that each signal answers a different question.

```show
title: One link failure, seen five ways
text: "The r1–r2 link fails at 10:00:00 and comes back a minute later. Each signal reports it in its own way, at its own time."
simplifies: "The timings are typical of each method's default settings, not measured here; a real network tunes each one."
stage:
  nodes:
    r1: {at: [140, 80], label: r1}
    r2: {at: [440, 80], label: r2}
    nms: {at: [140, 260], kind: server, label: collector}
    probe: {at: [440, 260], kind: host, label: probe}
  links: [{r1-r2: link}, r1-nms, nms-probe]
simulate:
  - caption: "10:00:00. The r1–r2 link fails. Nothing has been reported yet: every signal below is on its way."
    links: {r1:r2: down}
  - caption: "Push, within seconds: r1 sends an SNMP linkDown notification and a syslog line saying eth3 went down. They say what happened, once, and nothing more."
    links: {r1:r2: down}
    send:
      - {path: [r1, nms], label: "trap + log line", color: "#c92a2a", pdu: {proto: SNMP trap and syslog, says: "eth3 is down (an event)"}}
  - caption: "Push, on change: a streaming telemetry subscription for interface state sends 'oper-status down' as soon as the router sees it, with a timestamp from the router."
    links: {r1:r2: down}
    send:
      - {path: [r1, nms], label: "telemetry update", color: "#1c7ed6", pdu: {proto: gNMI update, says: "oper-status down at 10:00:00.2"}}
  - caption: "Pull, on the next poll: the collector reads r1's counters. eth3's byte counter stopped climbing. A metric says how much, not why."
    links: {r1:r2: down}
    send:
      - {path: [nms, r1], label: "poll", color: "#868e96"}
      - {path: [r1, nms], label: "counters", color: "#868e96", at: 0.5, pdu: {proto: SNMP response, says: "eth3 bytes: no change since last poll"}}
  - caption: "Flows, when the cache expires: r1 exports a record for each conversation that used the link before it failed: who, to whom, how many bytes. Flows say whose traffic was hit."
    links: {r1:r2: down}
    send:
      - {path: [r1, nms], label: "flow records", color: "#e8590c", pdu: {proto: IPFIX, flow: "10.1.1.5 → 172.16.2.9, 41 MB"}}
  - caption: "Active probe: the probe's ping to a server behind r2 fails three times in a row. Only the probe says what a user would see: no answer."
    links: {r1:r2: down}
    send:
      - {path: [probe, nms, r1, r2], label: "probe", color: "#c92a2a", drop: "no route"}
  - caption: "The link comes back. Every signal reports that too, in its own way. Together they tell the whole story: what happened, when, how much traffic it cost, whose, and what users saw."
```

No single signal tells the whole story. A log line says something happened but not how much traffic it cost. A metric says how much but not why. A flow record says whose traffic, but not what the user felt. A probe says what a user felt, but not where the fault is.

Notice also the order in which they arrive. The push signals, the trap, the log line and the telemetry update, come within moments of the failure. The metric waits for the next poll, and the flow records wait for the router to decide a conversation is over and export it. The probe reports on its own schedule. If you're woken by an alert, it was almost certainly raised by one of the fast signals; the slower ones are what you open next, to size the damage.

The timings in the card are typical of default settings, not fixed. Each one is a setting somebody chose: how often to poll, how long a flow may stay in the cache before it's exported, how often to probe. A shorter setting gets an answer sooner and costs more, which is the trade-off the next section counts.

```quiz
question: "In the card, which signal could tell you that the outage hit one particular client, 10.1.1.5, and how much of its traffic?"
choices:
  - text: "The flow records: each one names a source, a destination and a byte count"
    correct: true
    why: "A flow record summarizes one conversation, so it says whose traffic crossed the link before it failed and how much."
  - text: "The interface counters polled by SNMP"
    why: "A counter is one total for the whole interface; it can't split the bytes by who sent them."
  - text: "The linkDown trap"
    why: "The trap says which interface changed state and when, nothing about the traffic on it."
```

```quiz
question: "An alert woke you at 10:00:05 about the r1–r2 link. Which signal most likely raised it?"
choices:
  - text: "A push signal, such as the linkDown trap or the telemetry update, because they're sent when the change happens"
    correct: true
    why: "Push signals leave the device within moments of the change, so they arrive first."
  - text: "The polled counters, because SNMP polls every second by default"
    why: "Polls run on whatever interval the collector was given, often minutes; a counter that stops climbing is noticed only at the next poll."
  - text: "The flow records, because they're exported as soon as the link fails"
    why: "Flow records wait for the cache entry to expire or be flushed, so they come later than the events."
```

## Five signals, five questions

| Signal | Answers | Example from a router | Where this area teaches it |
|---|---|---|---|
| Metrics | how much, how fast, how full, over time | 8.3 Mbit/s received on eth1; 0 errors | this module (SNMP), `auto-observability-*` (Prometheus) |
| Logs | what happened, and when | a line saying BGP neighbor 10.0.1.1 went down, with its reason | `obs-logs` |
| Flow records | who talked to whom, how much | 10.1.1.5 → 172.16.2.9, TCP 443, 41 MB | `obs-flows` |
| Streaming telemetry | the device's state, as it changes or on a fast schedule | interface oper-status down, with the router's timestamp | `obs-telemetry` |
| Active probes | what a user sees: reachable, how slow | ping to the file server: 3 of 3 lost | `obs-slo` |

The table reads left to right: from a signal to what it's for. On call, you read it the other way, from a question to the signal that answers it. The card does that for the first questions of a ticket.

```show
title: From a question to the signal that answers it
text: "The questions you ask when a ticket comes in, each matched to the signal that answers it best."
simplifies: "One best answer per question; in practice a second signal usually confirms the first. The metric's value is from snmp-scale-poll."
scene:
  type: table
  from: "made to show the idea; the metric's rate is from snmp-scale-poll, net-snmp 5.9.4"
tables:
  "five signals":
    columns: [signal, travels by, "one answer it gives"]
    rows:
      - [metrics, "pull (poll, scrape)", "eth1 in: 8.28 Mbit/s"]
      - [logs, push, "BGP neighbor down, with reason"]
      - [flow records, push, "who sent the bytes, how many"]
      - [telemetry, push, "oper-status down, to the ms"]
      - [probes, "active test", "3 of 3 pings lost"]
simulate:
  - caption: "\"How bad is it?\" is a size: bits per second, errors per minute. Metrics answer it, as counters read twice and turned into a rate."
    mark: {"five signals": {metrics: info}}
  - caption: "\"Since when, and why?\" needs a moment and a reason. A log line has both: a timestamp from the device and the text of what happened."
    mark: {"five signals": {metrics: null, logs: info}}
  - caption: "\"Whose traffic?\" needs the conversations, not the total. Only flow records keep source, destination and bytes for each one."
    mark: {"five signals": {logs: null, "flow records": info}}
  - caption: "\"Exactly when did it change?\" Streaming telemetry sends the change as it happens, with the device's own timestamp, instead of waiting for a poll."
    mark: {"five signals": {"flow records": null, telemetry: info}}
  - caption: "\"What did users see?\" Every other signal is the device's own view. A probe tests the path the way a user would, so only it can say."
    mark: {"five signals": {telemetry: null, probes: info}}
```

### Picking a signal for a ticket

Take the ticket from the start of this lesson: "the internet was slow for ten minutes yesterday afternoon". Walk it through the five:

1. **Probes first, to confirm it.** If a probe to an outside address ran every minute, its round-trip times show whether the ten minutes were real, and when exactly they started and ended. Now you have a time window instead of "afternoon".
2. **Metrics next, to find where.** In that window, look at the utilization and discard counters of the links on the path to the internet. A link at 95% with discards climbing is a capacity problem; a link with errors climbing at normal load is a physical one.
3. **Flow records, to find who.** If one link was full, its flow records for the window say which conversations filled it: a backup job, a software update to every laptop, one host that shouldn't be sending that much.
4. **Logs, to find why.** Did a routing session drop and move traffic onto a smaller path? Did someone change a configuration at 14:02? Log lines answer with a timestamp you can line up against the window.
5. **Telemetry, when the details are too fast.** A five-minute poll smooths a 30-second spike into a small bump. A one-second telemetry stream shows it whole.

Each step narrowed the question for the next. That's why networks that are easy to troubleshoot collect several signals, not the best one: each is cheap at what it's good at, and expensive or blind at the rest.

### What each one costs

Every signal costs something on the device, on the wire and in storage. Some costs are worth knowing before you choose:

- **Metrics** are small, a number each, but they multiply: 50 interfaces with 20 counters each, on 400 routers, polled every minute, is 400,000 values a minute. Their **cardinality**, not their size, is what fills a database.
- **Logs** are cheap to send and expensive to keep: a busy firewall writes many lines per second, and every one is stored and searched.
- **Flow records** cost the router memory for its flow cache, and processing for every packet it counts, which is why many devices **sample**: they look at one packet in N.
- **Streaming telemetry** moves the work of choosing to the device: it sends only what was subscribed to, which costs the device less than many separate polls asking for the same data, but every update has to be encoded and sent.
- **Probes** add a little traffic of their own, and they only test the path they take.

<details class="deeper"><summary>Going deeper: events and numbers</summary>

Logs and traps are **events**: something happened at a moment. Metrics are **numbers** sampled at intervals: how much at each moment you looked. An event can be turned into a number (count the logins per minute), and a number can be turned into an event (alert when the rate crosses a threshold). Most monitoring systems do both: they store numbers, and they raise events from them.

The two kinds age differently. A number sampled every minute takes the same space whether the network is calm or on fire, so its storage is easy to plan: series × samples per day × days kept. Events come in bursts: a link that flaps sends two traps and two log lines per flap, and a failure that takes down fifty BGP sessions sends fifty lines in one second. A pipeline sized for the average day is full on the bad day, which is exactly the day you need it. `obs-logs` comes back to this.

</details>

```quiz
question: "You add one counter to an SNMP poller that already reads 20 counters on each of 50 interfaces, on 400 routers, every minute. How many more values does it store each minute?"
choices:
  - text: "20,000: one per interface on every router"
    correct: true
    why: "50 interfaces × 400 routers = 20,000 new time series, one value each per poll. Cardinality grows with every label, here the interface and the router."
  - text: "400: one per router"
    why: "An interface counter has one value per interface, so it multiplies by the interfaces too."
  - text: "1: one more counter"
    why: "One more counter name, but a separate series for every interface it's read on."
```

```quiz
question: "Why do many routers look at only one packet in N for their flow records?"
choices:
  - text: "Counting every packet into the flow cache costs memory and processing for every packet forwarded"
    correct: true
    why: "Flow records are built from the packets themselves, so the cost grows with the traffic; sampling cuts it, at the price of estimated rather than exact counts."
  - text: "The flow export protocol can carry only one record per N packets"
    why: "The export format has no such limit; sampling is about the router's own work."
  - text: "So that flow records match the interface counters exactly"
    why: "Sampling makes them match less exactly: sampled counts are estimates scaled up by N."
```

## Pull and push

How a signal reaches the collector matters as much as what it says.

```show
title: A link that fails between two polls
text: "A collector polls r1 every 5 minutes. The r1–r2 link fails for 90 seconds in between. What does each method see?"
simplifies: "One poll interval and one notification; a real collector polls many objects on many devices."
stage:
  nodes:
    r1: {at: [140, 100], label: r1}
    r2: {at: [440, 100], label: r2}
    nms: {at: [140, 260], kind: server, label: collector}
  links: [r1-r2, r1-nms]
simulate:
  - caption: "10:00. A poll: the link is up. The collector writes 'up' and waits 5 minutes."
    send:
      - {path: [nms, r1], label: "poll: link state?", color: "#868e96"}
      - {path: [r1, nms], label: "up", color: "#2b8a3e", at: 0.5}
  - caption: "10:02. The link fails. Pull sees nothing: no one is asking. Push: r1 sends a linkDown at once."
    links: {r1:r2: down}
    send:
      - {path: [r1, nms], label: "linkDown (push)", color: "#c92a2a"}
  - caption: "10:03:30. The link is back. Push: a linkUp. Pull still sees nothing."
    send:
      - {path: [r1, nms], label: "linkUp (push)", color: "#2b8a3e"}
  - caption: "10:05. The next poll: the link is up. The polled history shows up, up: the outage never happened. Only push recorded it. But if the linkDown had been lost on the way, no one would know either."
    send:
      - {path: [nms, r1], label: "poll: link state?", color: "#868e96"}
      - {path: [r1, nms], label: "up", color: "#2b8a3e", at: 0.5}
```

| | Pull (polling, scraping) | Push (traps, logs, export, telemetry) |
|---|---|---|
| Who decides when | the collector | the device |
| Sees a short event | only if it lasts across a poll, or leaves a counter behind | yes, when it happens |
| Knows the device is gone | yes: the poll gets no answer | only if something notices the silence |
| Cost of more detail | more polls, each a request the device must answer | more messages, sent whether or not anyone needs them |
| Lost messages | the next poll catches up | an event lost on the way is gone (unless it's retried) |

The two complement each other. Counters help pull: even if you miss the moment, a counter that counts errors or link changes keeps the evidence until the next poll. A missing answer helps too: a collector that polls knows at once when a device stops answering, which a push-only system can't tell from a quiet device.

Push isn't always as instant as it sounds, either. Something on the device has to notice the change before it can send anything. On many routers the interface driver reports a link change straight away.

net-snmp's agent, the one on this module's routers, instead checks its own interface table on a schedule and sends a trap when a test becomes true: `snmp-scale-traps` sets that check to every 5 seconds, because net-snmp's one-line shortcut, `linkUpDownNotifications yes`, checks only every 60 seconds. A link that is down for 30 seconds can come and go between two of those checks unseen. So "push" can hide a poll inside the device, with the same blind spot as any other poll.

Each half leaves a gap of its own. A poll-only collector sees nothing between two samples, so an event shorter than the poll interval can come and go unseen. A push-only receiver hears nothing from a device that has lost power or whose notifications are dropped on the way, and it can't tell that from a quiet device. Using both closes both gaps.

<details class="deeper"><summary>Going deeper: SNMP rides on UDP, and what that means</summary>

SNMP's standard transport is the User Datagram Protocol (UDP): an agent listens on UDP port 161 for requests, and a notification receiver on UDP port 162 ([RFC 3417 §3.2](https://www.rfc-editor.org/rfc/rfc3417.html#section-3.2)). There is no connection. Each request is one datagram, each response is one datagram, and the agent keeps nothing about the manager between them.

Why UDP and not the Transmission Control Protocol (TCP)? [RFC 1157 §3.2.4](https://www.rfc-editor.org/rfc/rfc1157.html#section-3.2.4) gives one reason: consistent with the goal of minimizing the complexity of the management agent, SNMP needs only an unreliable datagram service, and every message is one datagram (§3.1 lists lower agent development cost among the benefits of that goal). It gives no other reason. RFC 3411 still describes SNMP as typically based on a connectionless transport.

The price of that choice is that the transport itself offers no delivery guarantee. Three consequences follow that you'll meet in the labs:

- **A lost request is the manager's problem.** Nothing on the wire says "please resend". The manager waits, then tries again: `snmpget -t 2 -r 1` in `snmp-scale-poll` waits 2 seconds and retries once, then prints `Timeout: No Response`. A timeout says nothing about why, which is why `snmp-troubleshooting` starts from a capture.
- **Size is limited per datagram.** Every SNMP implementation over UDP must accept messages of at least 484 octets, and [RFC 3417](https://www.rfc-editor.org/rfc/rfc3417.html) recommends accepting up to 1472, which is what fits in one 1500-byte Ethernet frame after a 20-byte IPv4 header and an 8-byte UDP header. A GetBulk (one request for many values, taught in the polling lab) that would need a bigger response gets fewer values instead (RFC 3416 §4.2.3), and the manager asks again from where it ended.
- **A trap is fire-and-forget.** It's one datagram to port 162 with nothing sent back, so the sender can't know it arrived. An **inform** is the same notification with a response expected, and the sender sends it again, up to its retry count, until it gets one ([RFC 3416 §4.2.7](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.7), `snmp-scale-traps`).

</details>

```quiz
question: "A router dies completely at 10:02. The collector receives traps from it and also polls it every 5 minutes. What tells you first that it's gone?"
choices:
  - text: "The next poll, which gets no answer"
    correct: true
    why: "A dead router sends nothing, so push signals just go quiet; a poll that times out is positive evidence that the device stopped answering."
  - text: "A linkDown trap from the router"
    why: "A router that has died can't send anything. Its neighbors may report their own links, but not its death."
  - text: "Nothing: neither method can notice a dead device"
    why: "Polling can: a missing answer is the signal."
```

```quiz
question: "A link goes down and up within 3 seconds, between two 5-minute polls of its counters. Which polled value could still show that it happened?"
choices:
  - text: "A counter that counts changes or errors, because it keeps the total until the next poll"
    correct: true
    why: "A counter doesn't forget: the next poll finds it higher than the last, even though the event itself was never seen."
  - text: "The interface's current status, up or down"
    why: "At the next poll the link is up again, so its status looks as if nothing happened."
  - text: "None: a polled value can't show anything that happened between polls"
    why: "A current state can't, but a counter can."
```

## What to watch on a link and a router

There are thousands of things you could collect. Two well-known checklists say which matter first.

**The four golden signals**, from Google's Site Reliability Engineering (SRE) book, are for a service: **latency** (how long a request takes), **traffic** (how much demand), **errors** (how many requests fail), and **saturation** (how full the service is). **The USE method**, by Brendan Gregg, is for a resource: for every resource, check its **utilization**, **saturation** and **errors**.

A link is a resource, and a router is a service for packets. Applied to them:

| | On a link (one interface) | On a router |
|---|---|---|
| Utilization or traffic | bits per second against the link's speed: `ifHCInOctets`, `ifHCOutOctets`, `ifHighSpeed` | packets per second forwarded |
| Saturation | packets dropped because the queue was full: `ifOutDiscards` | CPU busy, memory use, route table size against its limit |
| Errors | bad frames received: `ifInErrors`, `ifOutErrors` | routing sessions that dropped: BGP and OSPF state changes |
| Latency | the time a probe across the link takes | the time a probe through the router takes |

The names in the table are objects you'll read with SNMP in this module: the interface counters in `snmp-scale-poll`, and the routing sessions in `snmp-scale-agentx`.

```show
title: Three numbers that tell a link's story
text: "One link's day, in three counters a poller reads every five minutes: traffic, discards, errors."
simplifies: "Shapes, not measured values: they show how the three signals read together."
stage:
  nodes:
    r1: {at: [140, 120], label: r1}
    r2: {at: [440, 120], label: r2}
  links: [{r1-r2: "1 Gbit/s"}]
simulate:
  - caption: "Morning: traffic climbs to 40% of the link. Discards and errors stay at 0. Utilization alone is fine."
    send:
      - {path: [r1, r2], label: "40%", color: "#2b8a3e"}
  - caption: "Noon: traffic reaches 95% for an hour, and ifOutDiscards starts counting: the queue is full and packets are dropped. That's saturation, and users feel it as slowness."
    send:
      - {path: [r1, r2], label: "95%, discards rising", color: "#e8590c"}
  - caption: "Afternoon: traffic is back to 30%, but ifInErrors counts a few hundred an hour. Errors at low load point at the cable or the optic, not at demand."
    send:
      - {path: [r1, r2], label: "30%, errors rising", color: "#c92a2a"}
  - caption: "Read together, the three numbers tell two different problems: one link that needs more capacity at noon, and one that needs a new cable."
```

### From a counter to "how full"

SNMP hands you a raw running total, not "this link is carrying 8.3 Mbit/s right now". [RFC 2578 §7.1.6](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.1.6) defines a Counter as a non-negative integer that only increases and wraps, with no defined initial value, and allows it to be read-only; the RFC doesn't say why it chose totals over rates. The effect is that the agent keeps no per-manager state: a capacity tool polling every five minutes and a dashboard polling every thirty seconds read the same counter and each computes a rate over its own window.

Utilization is a ratio, so it takes two things: the rate, and the link's capacity. The rate comes from two readings of a byte counter, as `snmp-scale-poll` works out by hand:

$$\text{bit/s} = \frac{(\text{octets}_2 - \text{octets}_1) \times 8}{(\text{sysUpTime}_2 - \text{sysUpTime}_1) / 100}$$

`sysUpTime` counts hundredths of a second, hence the 100. In that lab's run, two readings of r1's eth1 30.02 seconds apart differ by 31,067,660 bytes: 8,279,189 bit/s.

The capacity comes from the interface table too. Its definition, the Interfaces Management Information Base (IF-MIB; the next section says what a MIB is), has two speed columns: `ifSpeed`, a 32-bit gauge in bits per second, which can't say more than 4,294,967,295, about 4.3 Gbit/s; and `ifHighSpeed`, in units of 1,000,000 bits per second, added for faster links ([RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html)). Divide the rate by `ifHighSpeed` × 1,000,000 and you have the share of the link in use. For example, 8,279,189 bit/s on a link whose `ifHighSpeed` is 100 is about 8.3%.

Two cautions come with that number:

- **It's an average over the poll interval.** A link that is 100% busy for 30 seconds and idle for 4.5 minutes reads 10% on a 5-minute poll. Users felt the 30 seconds. Saturation counters, such as `ifOutDiscards`, are the check: if the average is low but discards climbed, the link was full for part of the interval.
- **The speed column is what the device believes.** On a link that negotiated a lower speed than expected, `ifHighSpeed` tells you the lower one, which is worth knowing in itself. Compare it with what the link is supposed to be.

The SRE book adds one more caution for latency: measure the latency of failed requests apart from that of successful ones, because a fast error pulls the average down and hides the slow successes.

```quiz
question: "A 1 Gbit/s link reads 12% utilization on a 5-minute poll, but users complain about slowness every few minutes. ifOutDiscards climbs steadily. What's the most likely story?"
choices:
  - text: "Short bursts fill the link and its queue, and the 5-minute average hides them"
    correct: true
    why: "Discards mean the output queue overflowed, which happens only when the link is full, if only for seconds; the average spreads those seconds over five minutes."
  - text: "The cable is faulty"
    why: "A bad cable shows as input errors on the receiving side, not as output discards on a lightly loaded link."
  - text: "Nothing is wrong: 12% is far from full"
    why: "The discards are dropped packets, which users do feel; the low average only says the link isn't full most of the time."
```

```quiz
question: "On r1's eth1, traffic is low but ifInErrors climbs by a few hundred an hour. Which kind of problem is that, in USE terms?"
choices:
  - text: "An errors problem, likely physical: a cable, an optic or a port, since it happens at low load"
    correct: true
    why: "Errors that don't follow the traffic point at the medium; errors from overload would rise and fall with utilization."
  - text: "A saturation problem: the link is too small"
    why: "Saturation shows as discards when the link is busy; this link is lightly used."
  - text: "A utilization problem that the poll interval is hiding"
    why: "Input errors are bad frames received, a different counter from the traffic; more capacity wouldn't stop them."
```

## Where SNMP fits

SNMP is the oldest of the five, and still the one almost every network device supports. It does three jobs:

- **Metrics by pull.** A **manager**, the collector, asks an **agent** on the device for values: counters, states, tables. Each value has an **object identifier (OID)**, a path of numbers in a tree, and a **Management Information Base (MIB)** module defines what each one means. The next lesson, `snmp-reading-mibs`, is about reading them.
- **Events by push.** The agent sends **notifications**, traps and informs, when something changes: a link, a routing session.
- **A security model.** SNMP version 3 adds users with signed and encrypted messages, and views that decide which part of the tree each user may see.

```show
title: A manager, an agent, and the tree between them
text: "nms polls r1's agent for one value, and r1's agent tells nms about a change without being asked."
simplifies: "One manager and one agent; the values are those of snmp-scale-poll."
stage:
  nodes:
    nms: {at: [100, 140], kind: server, label: "nms (manager)"}
    r1: {at: [420, 140], label: "r1 (agent)"}
  links: [{nms-r1: "UDP 161/162"}]
simulate:
  - caption: "nms asks r1 for one value by its OID: ifHCInOctets for eth1, the 64-bit count of bytes received. The request goes to UDP port 161."
    send:
      - {path: [nms, r1], label: "Get ifHCInOctets", color: "#1c7ed6", pdu: {proto: SNMPv2c GetRequest, OID: "1.3.6.1.2.1.31.1.1.1.6.<ifIndex>"}}
  - caption: "r1's agent reads the number from the kernel and answers. Two such answers, 30 seconds apart, make a rate."
    send:
      - {path: [r1, nms], label: "Response", color: "#2b8a3e", pdu: {proto: SNMPv2c Response, value: "Counter64: 4,585,868,848"}}
  - caption: "Later, a link goes down. r1 doesn't wait to be asked: it sends a linkDown notification to UDP port 162 on nms."
    send:
      - {path: [r1, nms], label: "linkDown", color: "#c92a2a", pdu: {proto: SNMPv2-Trap, trap: IF-MIB::linkDown}}
```

In the Networking course, `services-logging-snmp-frr` sent a Get and a trap by hand. This module starts past that, with what changes when you poll many interfaces on many routers for months:

| Lab | The question it answers |
|---|---|
| `snmp-scale-poll` | How do I read a whole table efficiently, and turn counters into rates? |
| `snmp-scale-wrap` | Why does a graph fall off a cliff, and when can I trust a rate? |
| `snmp-scale-v3` | How do I give each team its own access, safely? |
| `snmp-scale-traps` | How does a device tell me about a change, and how do I know I got it? |
| `snmp-scale-agentx` | How do I read OSPF and BGP state from the routing daemons? |
| `snmp-troubleshooting` | What does each SNMP error mean, and where do I look? |

<details class="deeper"><summary>Going deeper: three versions, and what each one changed</summary>

SNMP has three versions in use, and a device often speaks all three at once:

| Version | Defined in | Who you are | What it added |
|---|---|---|---|
| SNMPv1 | RFC 1157 (1990) | a **community**, a shared word sent in clear text | Get, GetNext, Set, Trap |
| SNMPv2c | RFC 1901 (1996), with the operations of RFC 3416 | the same community | GetBulk, informs, `Counter64`, error codes that say more |
| SNMPv3 | RFC 3411 to 3418 (2002) | a **user**, with signed and optionally encrypted messages | the User-based Security Model (USM, RFC 3414) and the View-based Access Control Model (VACM, RFC 3415) |

The "c" in v2c stands for community: it kept v1's community and took v2's new operations. Two of those operations matter for everything in this module. GetBulk reads a table in a few packets instead of one per value (`snmp-scale-poll`), and an SNMPv1 manager has to fall back to GetNext for it ([RFC 3584 §4.2.1](https://www.rfc-editor.org/rfc/rfc3584.html#section-4.2.1)). `Counter64` makes a byte counter last thousands of years on a fast link instead of seconds (`snmp-scale-wrap`), and SNMPv1 can't carry it at all (RFC 3584 §4.2.2.1).

SNMPv3 changed no operations: a v3 GetBulk is the same GetBulk. RFC 3410 says SNMPv3 can be thought of as SNMPv2 with additional security and administration capabilities ([RFC 3410 §5](https://www.rfc-editor.org/rfc/rfc3410.html#section-5)).

Version 3 replaced the community with users. Each message carries a user name and a security level; at `authNoPriv` it's signed with a key derived from the user's password, and at `authPriv` also encrypted. The lab `snmp-scale-v3` signs with a Hash-based Message Authentication Code (HMAC) over SHA-256 (RFC 7860) and encrypts with the Advanced Encryption Standard (AES) at 128 bits (RFC 3826), and gives each team a view of only the subtrees it needs.

**How the versions came about.** Party-based SNMPv2 (RFC 1441, 1993) added a new security model based on parties. Wikipedia's SNMP article says many people viewed it as overly complex and that it was not widely adopted ([Wikipedia: Simple Network Management Protocol](https://en.wikipedia.org/wiki/Simple_Network_Management_Protocol)); RFC 3410 §5 adds that the SNMPv2 framework that followed had no standards-based security of its own. Community-based SNMPv2 (SNMPv2c, RFC 1901, 1996) kept the v2 protocol and used v1's communities instead. SNMPv3 (RFC 3411 to 3418, 2002) separated message processing, security and access control into modular subsystems.

SNMPv2 and SNMPv2c came from the same four authors: J. Case, K. McCloghrie, M. Rose and S. Waldbusser wrote RFC 1441 in April 1993 and RFC 1901 in January 1996, the second published as Experimental ([RFC 1901](https://www.rfc-editor.org/rfc/rfc1901.html)). The SNMPv2 framework of RFCs 1902 to 1908 had no standards-based security of its own. It was associated with several: SNMPv2c, which had the most support within the Internet Engineering Task Force (IETF) but no security, and SNMPv2u (RFCs 1909 and 1910) and SNMPv2*, which had security but lacked consensus ([RFC 3410 §5](https://www.rfc-editor.org/rfc/rfc3410.html#section-5)).

An advisory team suggested converging the concepts of SNMPv2u and SNMPv2*, and the IETF's SNMPv3 Working Group was chartered to do it, with security and administration as its single most critical need ([RFC 3410 §5](https://www.rfc-editor.org/rfc/rfc3410.html#section-5)). Its architecture was published in January 1998 as [RFC 2271](https://www.rfc-editor.org/rfc/rfc2271.html), which replaced RFC 2261 to correct a clerical error in a number assignment, by D. Harrington, R. Presuhn and B. Wijnen, the same three who wrote RFC 3411 in December 2002.

</details>

<details class="deeper"><summary>Going deeper: what one poll of one router costs</summary>

`snmp-scale-poll` measures it. r1's interface extension table, `ifXTable`, has 18 columns for each of r1's 5 interfaces: 90 values. Read with GetNext, one value per request, it took 91 requests and 91 responses, 182 packets; the 91st answer was the first one past the table, which is how the walk knew it was done. Read with GetBulk asking for 10 values per response, it took 20 packets; asking for 50, 4 packets; asking for 5, 38.

Scale that to a real router. 400 interfaces × 18 columns is 7,200 values per poll. With GetNext, that's 7,200 round trips, and the poll can take no less than 7,200 times the round-trip time. With GetBulk at 25 values per response, it's 288 responses, if 25 values fit in one datagram; when they don't, the agent sends fewer and the manager asks again. Either way the agent has to look up and encode every value, so a poller that walks whole tables it doesn't graph costs the router's processor for nothing. The first saving at scale is reading only the columns you use.

</details>

### What SNMP is not good at

RFC 1157 §3.2.3 says SNMP's strategy is that monitoring network state in detail is done primarily by polling, with a limited number of traps to guide the polling. That design is behind the limits below, which are why the other signals exist:

- **Polling is slow and costly at scale.** Every value is asked for, one request at a time or in bulk, and the agent answers each one. Streaming telemetry (`obs-telemetry`) lets the device push what was subscribed to.
- **It knows counts, not conversations.** SNMP can say eth1 received 8 Mbit/s, not who sent them. Flow records (`obs-flows`) can.
- **It reports the device's view.** Only a probe (`obs-slo`) says what a user sees.

None of this makes SNMP obsolete. It's on nearly every device, it's well understood, and many tools still speak it. Most networks use it next to the others.

<details class="deeper"><summary>Going deeper: what a notification carries</summary>

Every SNMPv2 notification, trap or inform, starts with the same two variables ([RFC 3416 §4.2.6](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.6)): `sysUpTime.0`, the agent's clock when it happened, and `snmpTrapOID.0`, which notification it is, such as `IF-MIB::linkDown`. After them come the variables that notification is defined to carry. `linkDown` (RFC 2863) carries three columns of the interface that changed: `ifIndex`, `ifAdminStatus` and `ifOperStatus`. In `snmp-scale-traps`, taking r1's eth3 down produces one with `ifAdminStatus down(2)` and `ifOperStatus down(2)`.

Two things follow. First, the time in a notification is the agent's uptime, not a wall-clock time: the receiver stamps its own arrival time next to it, and the two can differ by the trip across the network. Second, a notification names the interface by its `ifIndex`, a number that only means something together with that agent's interface table, read at about the same time. The next lesson is about that table.

The two kinds differ only in what comes back. A trap (`SNMPv2-Trap`, type 7 among SNMP's message types, its protocol data units or PDUs) gets nothing. An inform (`InformRequest`, type 6) is answered with a `Response` (type 2), so the sender knows it arrived, and resends it when no answer comes. Routing daemons send their own notifications the same way: `bgpBackwardTransNotification` when a BGP session drops, in `snmp-scale-agentx`.

</details>

```quiz
question: "nms receives a linkDown trap that says ifIndex 13723. What does it need, to say which interface went down?"
choices:
  - text: "That agent's interface table, to look up which ifName has index 13723 on that router"
    correct: true
    why: "An ifIndex is a row number in one agent's table, given by the agent; the name is in the same row of ifXTable."
  - text: "Nothing: ifIndex 13723 is eth3 on every router"
    why: "Each agent numbers its own interfaces; the same number can be a different interface on another router, or after a restart."
  - text: "The MIB file for IF-MIB, which lists every interface by index"
    why: "The MIB file defines the columns, not the rows; the rows and their indexes exist only in the agent."
```

```quiz
question: "Your team wants to know which hosts filled the internet link at noon. Can SNMP's interface counters answer that?"
choices:
  - text: "No: they count all bytes on the interface together; flow records keep who sent them"
    correct: true
    why: "SNMP knows counts, not conversations. Flow records summarize each source and destination."
  - text: "Yes, if you poll the counters every second"
    why: "A faster poll gives a finer total, still a total for the whole interface."
  - text: "Yes, with SNMPv3, which adds per-host counters"
    why: "SNMPv3 adds security, not new counters; the objects are the same in every version."
```

```quiz
question: "r1's agent is changed to send informs to nms instead of traps. What does that change?"
choices:
  - text: "The router learns whether each notification arrived, and resends one that wasn't answered"
    correct: true
    why: "An inform expects a Response; a trap is sent once and never answered."
  - text: "Notifications arrive faster"
    why: "Both leave as soon as the agent decides to send; the inform just waits for an answer afterwards."
  - text: "Notifications are encrypted"
    why: "Encryption is SNMPv3's authPriv level, for traps and informs alike."
```

## Summary

- Observability is what you set up before the call: evidence nobody collected at the time is gone, because a router's counters keep only running totals.
- Each of the five signals answers its own question: metrics say how much, logs say what happened and when, flow records say whose traffic, streaming telemetry gives the device's state as it changes, and probes say what a user sees.
- With pull the collector decides when to ask, so it can miss an event between two polls; with push the device decides, so a dead device looks like a quiet one. Using both closes both gaps.
- Every signal costs something on the device, on the wire and in storage, and for metrics it's the number of separate time series that fills a database, not the size of each value.
- Read a link's utilization, discards and errors together: discards at high load point at capacity, and errors at low load point at the cable or the optic.
- A counter becomes a rate only from two readings and the time between them, and the result is an average over the poll interval that can hide short bursts.
- SNMP does three jobs: metrics by pull, events by push, and, in version 3, a security model with users and views.
- SNMP counts bytes but not conversations, and reports the device's view, not the user's, which is why networks use it next to the other signals.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Signal | A kind of evidence a device gives off, such as a metric or a log line | The big picture |
| Flow record | A summary of one conversation: who talked to whom, and how much | The big picture |
| Active probe | A test sent on purpose, to see what a user would see | The big picture |
| Cardinality | How many separate time series a metric makes | Concepts for this lesson |
| Pull | The collector asks and the device answers | Pull and push |
| Push | The device sends without being asked | Pull and push |
| Utilization | The rate on a link divided by the link's speed | What to watch on a link and a router |
| Saturation | How full a resource is; on a link, packets dropped because the queue was full | What to watch on a link and a router |
| Manager and agent | The collector that asks, and the program on the device that answers | Where SNMP fits |
| Object identifier (OID) | The path of numbers in a tree that names one value | Where SNMP fits |
| Management Information Base (MIB) module | The definition of what each value means | Where SNMP fits |
| Trap and inform | A notification sent once with no answer, and one that is resent until answered or out of retries | Pull and push |

## Check your understanding

1. A user says the network was slow for ten minutes yesterday afternoon. Which signal would you look at first, and which would you check next?
2. A collector polls every five minutes. A link failed for 90 seconds. Which signals could still show it, and how?
3. On a link with low traffic, the error counter is climbing. Is that a saturation problem or something else? What would you check?
4. Why might a push-only monitoring system fail to notice that a router has died?
5. Which of the five signals can tell you whose traffic was affected by an outage?

## Where you'll see this

- `snmp-scale-poll`, `snmp-scale-wrap`: metrics by pull, and what makes a rate trustworthy.
- `snmp-scale-traps`, `snmp-scale-agentx`: events by push, from the agent and from the routing daemons.
- `snmp-scale-v3`: SNMP's security model.
- `auto-observability-primer`: the same ideas with Prometheus, scraping and alerts.

## Reference

- [Google SRE book, Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/): the four golden signals (What to watch)
- [Brendan Gregg, The USE Method](https://www.brendangregg.com/usemethod.html): utilization, saturation and errors for every resource (What to watch)
- [RFC 3411](https://www.rfc-editor.org/rfc/rfc3411.html): SNMP's architecture, managers, agents and security (Introduction, Where SNMP fits)
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html): the interface counters named here, `ifSpeed` and `ifHighSpeed`, and `linkDown`'s variables (What to watch, Where SNMP fits)
- [RFC 3416 §3, §4.2.3, §4.2.6–4.2.7](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.3): the PDU types, GetBulk's cut-short responses, traps and informs (Pull and push, Where SNMP fits)
- [RFC 3417 §3.2](https://www.rfc-editor.org/rfc/rfc3417.html#section-3.2): SNMP over UDP, ports 161 and 162, message sizes of 484 and 1472 octets (Pull and push)
- [RFC 1157](https://www.rfc-editor.org/rfc/rfc1157.html), [RFC 1901](https://www.rfc-editor.org/rfc/rfc1901.html) and [RFC 3584 §4.2](https://www.rfc-editor.org/rfc/rfc3584.html#section-4.2): SNMPv1, SNMPv2c, and what a v1 manager can't use (Where SNMP fits)
- [RFC 1028](https://www.rfc-editor.org/rfc/rfc1028.html) §1 and [RFC 1441](https://www.rfc-editor.org/rfc/rfc1441.html): Simple Gateway Monitoring Protocol as an interim response, and the party-based SNMPv2 framework (Introduction, Where SNMP fits)
- [RFC 1157 §2, §3.1, §3.2.3, §3.2.4](https://www.rfc-editor.org/rfc/rfc1157.html): short-term SNMP and long-term OSI strategy, agent-simplicity goals, polling as the main monitoring strategy, only an unreliable datagram service is required (Introduction, Pull and push, Where SNMP fits)
- [RFC 2578 §7.1.6](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.1.6): counters have no defined initial value and are read-only or accessible-for-notify (What to watch)
- [Wikipedia: Simple Network Management Protocol](https://en.wikipedia.org/wiki/Simple_Network_Management_Protocol): history of the Simple Gateway Monitoring Protocol, the OSI management debate, and the evolution from SNMPv1 through SNMPv2c to SNMPv3 (Where SNMP fits)
- [RFC 3414](https://www.rfc-editor.org/rfc/rfc3414.html), [RFC 3415](https://www.rfc-editor.org/rfc/rfc3415.html), [RFC 7860](https://www.rfc-editor.org/rfc/rfc7860.html) and [RFC 3826](https://www.rfc-editor.org/rfc/rfc3826.html): SNMPv3's USM and VACM, HMAC-SHA-256 and AES (Where SNMP fits)
- [net-snmp snmpd.conf(5)](http://www.net-snmp.org/docs/man/snmpd.conf.html): `monitor` and `linkUpDownNotifications`, the agent's own checks (Pull and push)
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html): the syslog protocol (Five signals)
- [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html): IPFIX, flow records exported to a collector (Five signals)
- [gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): subscriptions on change and on a schedule (Five signals)
- [RFC 1028](https://www.rfc-editor.org/rfc/rfc1028.html), J. Davin, J. Case, M. Fedor and M. Schoffstall, November 1987: SGMP's authors and their affiliations, and its design strategy (§2) (Introduction)
- [RFC 1052](https://www.rfc-editor.org/rfc/rfc1052.html), V. Cerf, April 1988: the IAB meeting of 21 March 1988, SNMP as the short-term basis, and the call to keep SNMP simple (Introduction)
- [RFC 1067](https://www.rfc-editor.org/rfc/rfc1067.html), J. Case, M. Fedor, M. Schoffstall and J. Davin, August 1988: the first SNMP (Introduction)
- [RFC 1157 §2 and §7](https://www.rfc-editor.org/rfc/rfc1157.html#section-2), May 1990: its authors and their affiliations, RFC 1065 and RFC 1066 by M. Rose and K. McCloghrie (August 1988), the suspended compatibility requirement, and the break with SGMP (Introduction)
- [RFC 1109](https://www.rfc-editor.org/rfc/rfc1109.html), V. Cerf, August 1989: the second ad hoc network management review, held on 12 June 1989 (Introduction)
- [RFC 1441](https://www.rfc-editor.org/rfc/rfc1441.html) and [RFC 1901](https://www.rfc-editor.org/rfc/rfc1901.html), J. Case, K. McCloghrie, M. Rose and S. Waldbusser: party-based SNMPv2 (April 1993) and SNMPv2c (January 1996, Experimental) (Where SNMP fits)
- [RFC 3410 §5](https://www.rfc-editor.org/rfc/rfc3410.html#section-5), J. Case, R. Mundy, D. Partain and B. Stewart, December 2002: SNMPv2c, SNMPv2u and SNMPv2*, the advisory team, the SNMPv3 Working Group's charter, and SNMPv3 as SNMPv2 with security and administration added (Where SNMP fits)
- [RFC 2271](https://www.rfc-editor.org/rfc/rfc2271.html), D. Harrington, R. Presuhn and B. Wijnen, January 1998: an early SNMPv3 architecture, which obsoletes RFC 2261 (Where SNMP fits)
- [RFC 3535 §2.1 and §5](https://www.rfc-editor.org/rfc/rfc3535.html#section-2.1), J. Schoenwaelder, May 2003: the 2002 IAB Network Management Workshop; SNMP widely deployed for basic monitoring, IF-MIB on most networking devices, not widely used for configuration (Introduction)
- [RFC 6632 §2.1.2](https://www.rfc-editor.org/rfc/rfc6632.html#section-2.1.2), June 2012: SNMP widely used for monitoring fault and performance data, and the usefulness of interface byte and packet counters (Introduction)
- [Prometheus SNMP Exporter](https://github.com/prometheus/snmp_exporter): the recommended way to expose SNMP data to Prometheus, and its `if_mib` module (Introduction)
