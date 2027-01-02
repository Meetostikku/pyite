# A network's logs: from a router's line to a store you can search

## Introduction

**What a network's logs are, and the problem.** Every device in a network writes down what it does: a Border Gateway Protocol (BGP) session that went down, a login that failed, a fan that slowed, a configuration that changed. Each line is small, and most are never read. But when something breaks at 03:12, the lines from 03:11 are often the only record of what happened first. A network's logs are worth what you can find in them, later, quickly.

To find them later, they have to leave the device. A router keeps only a small log of its own, and loses it when it restarts. Worse, if a router crashes or loses reachability during an outage, you cannot log in to read its local copy at the exact moment you need it most. So devices send their lines to a **relay** close by, and the relay forwards them to a **collector** that stores them. The store keeps them for a set time, the **retention period**, and you search them there.

**Syslog: send here, store there.** This split between generating a message and storing it is the idea behind syslog. Request for Comments (RFC) 5424, which defines the current message format, names an **originator** that generates the content of a message, a **relay** that forwards it, and a **collector** that gathers it for further analysis ([RFC 5424 §3](https://www.rfc-editor.org/rfc/rfc5424.html#section-3)).

**Where syslog came from.** Syslog replaced an older habit. Eric Allman wrote syslog as a side project of sendmail, the mail program he wrote for people at the University of California, Berkeley. He recalls the problem plainly: each program that needed to log wrote a file of its own, and those files were scattered around the filesystem ([Allman, "Sendmail"](https://aosabook.org/en/v1/sendmail.html)). Berkeley's Unix, the Berkeley Software Distribution (BSD), had its syslog daemon from 1983 ([rsyslog: Origins](https://docs.rsyslog.com/doc/about/origins.html)), and the protocol was carried to many other operating systems and network devices.

**Its specifications.** For years there was no authoritative specification, only working programs: RFC 5424 says the BSD syslog format "has never been formally standardized" ([RFC 5424 Appendix A.1](https://www.rfc-editor.org/rfc/rfc5424.html#appendix-A.1)). In August 2001 Chris Lonvick of Cisco Systems wrote down the behavior he observed as RFC 3164, which names Allman as "the original inventor and author of the syslog daemon and protocol" ([RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html)). Rainer Gerhards of the company Adiscon wrote its replacement, RFC 5424, published in March 2009 ([RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html)).

**rsyslog.** The same Rainer Gerhards is the author of rsyslog. It began in 2004 as a copy (a **fork**) of sysklogd, then the standard syslog daemon on Linux ([rsyslog: History](https://docs.rsyslog.com/doc/about/history.html)). He first tried to extend sysklogd itself, but found that project's focus was on stability more than on new features, and its maintainers not eager to accept big changes. He also wanted the Unix world to have a second strong choice beside syslog-ng, because "a monoculture always scares me a bit" ([Gerhards, 2007](https://rainer.gerhards.net/2007/08/why-doesworld-need-another-syslogd.html)). The queue engine behind its disk-assisted queues was released on January 31, 2008 ([rsyslog: History](https://docs.rsyslog.com/doc/about/history.html)).

**Loki.** Loki was started at Grafana Labs in 2018 and announced at KubeCon Seattle, a Kubernetes conference ([Grafana Loki](https://grafana.com/oss/loki/)). In a December 2018 post on Grafana's blog, written to go with a conference talk, Goutham Veeramachaneni describes what drove his team to it. They read their services' logs with Kubernetes' own command-line tool, and lost them for good whenever a pod (a group of containers) or its machine was terminated. The logging products they explored were too expensive or didn't scale well, and did far more than the "select + grep" the team needed. So they built their own. Matching metadata between metrics and logs was critical to them, so their log agent takes the same relabeling configuration as Prometheus ([Veeramachaneni, 2018](https://grafana.com/blog/2018/12/12/loki-prometheus-inspired-open-source-logging-for-cloud-natives/)).

**Where it's used today.** By 2001 its value to operations had already carried syslog to many operating systems and networked devices ([RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html), Abstract), and both router platforms in this module's labs speak it today. FRRouting (FRR) hands its lines to the router's own syslog daemon, which sends them on ([FRR: extended logging targets](https://docs.frrouting.org/en/latest/extlog.html)). Nokia's SR Linux sends to a remote server itself, over Transport Layer Security (TLS) on port 6514 if you configure it ([SR Linux 25.7: Logging](https://documentation.nokia.com/srlinux/25-7/books/config-basics/logg.html)). On the storing side, the section "Where the tools are going" below covers what the labs run now: Grafana Alloy and Loki 3.

**Where this lesson fits.** This is the first lesson of the module *Logs from a network*, in the Observability area, and it has nothing to run. It shows who sends, what one line is worth, why there's a relay in the middle, what keeping logs costs, how logs differ from metrics, and how Loki, the log store in this module's labs, decides what to index. The next lesson, `syslog-reading-formats`, takes one line apart field by field. After it come the four labs of the `syslog-pipeline` series (`syslog-pipeline-collect`, `syslog-pipeline-transport`, `syslog-pipeline-parse` and `syslog-pipeline-metrics`), the tickets of `syslog-troubleshooting`, and the optional `syslog-opensearch`, which puts the same lines in a second kind of store.

## Before you start

- `snmp-primer`: the five signals (metrics, logs, flow records, streaming telemetry and active probes), and what a log is for among them.
- `logs-journal-syslog`: rsyslog, a syslog server for Linux, on one host, with a rule that forwards, and `logger`, which writes a test line.
- `services-logging-snmp`: a router sending its first syslog message to a server.

## The big picture

The diagram is the path this module builds, and the card below steps one line along it.

```mermaid
flowchart LR
  R1["r1, r2, r3 (FRR)<br/>srl1 (SR Linux)"] -->|"syslog"| RE["relay<br/>rsyslog, disk queue"]
  RE -->|"UDP, TCP or TLS"| C["logs<br/>rsyslog receiver"]
  C --> L["Loki<br/>labels + lines"]
  L --> G["Grafana<br/>search, dashboards"]
  L --> P["Prometheus<br/>metrics from logs"]
```

```show
title: One line's trip through this module's lab
text: "Step through where a line from r1 goes in syslog-pipeline, from the router to the store, with the lab's own addresses and ports."
simplifies: "One line from r1; r2, r3 and srl1 send the same way on their own log LANs."
stage:
  nodes:
    r1: {at: [100, 70], label: r1}
    r2: {at: [260, 70], label: r2}
    r3: {at: [420, 70], label: r3}
    srl1: {at: [580, 70], label: srl1}
    relay: {at: [340, 200], kind: server, label: relay}
    logs: {at: [340, 330], kind: server, label: logs}
  links: [r1-relay, r2-relay, r3-relay, srl1-relay, relay-logs]
tables:
  "the line":
    columns: [property, value]
    rows:
      - [where, r1]
      - [format, "RFC 3164"]
      - [host name, none]
      - [labels, none]
simulate:
  - caption: "BGP on r1 writes a line. FRR hands it to BusyBox syslogd on r1, which keeps a copy in /var/log/messages and sends it to the relay, 192.168.11.1, over UDP 514."
    send:
      - {path: [r1, relay], label: "UDP 514", color: "#2b8a3e"}
    tables: {"the line": {set: [[where, relay]]}}
  - caption: "The relay names the sender from its address (192.168.11.2 is r1), rewrites the line as RFC 5424 with that name, and keeps a copy per sender."
    tables: {"the line": {set: [[format, "RFC 5424"], [host name, r1]]}}
  - caption: "The relay forwards it to logs, 192.168.20.10: over UDP, TCP or TLS on 6514, depending on the rule you write in syslog-pipeline-collect and -transport."
    send:
      - {path: [relay, logs], label: "UDP, TCP or TLS", color: "#1c7ed6"}
    tables: {"the line": {set: [[where, "logs: rsyslog"]]}}
  - caption: "On logs, rsyslog writes the line to /var/log/remote/r1.log and passes it to Grafana Alloy over TCP on 127.0.0.1:1514."
    tables: {"the line": {set: [[where, "logs: Alloy"]]}}
  - caption: "Alloy turns host, app, severity and facility into labels and pushes the line to Loki on 127.0.0.1:3100. It can now be found next to every other router's lines."
    tables: {"the line": {set: [[where, "logs: Loki"], [labels, "host, app, …"]]}}
```

```quiz
question: "BusyBox syslogd on r1 already keeps every line in `/var/log/messages`. Why send each line on as well?"
choices:
  - text: "So the lines outlive r1, and can be searched next to the other routers' lines in one place"
    correct: true
    why: "A router's own copy is small and goes with the router when it restarts or fails. A line's value is in being put beside other devices' lines from the same moment, which needs one store."
  - text: "Because BusyBox can't write files, only send"
    why: "It can: the lab starts it with -O /var/log/messages. The problem is where that file lives, not whether it exists."
  - text: "Because Loki can only read lines that arrive over UDP"
    why: "Loki reads what Alloy pushes to it over HTTP; the transport to the relay doesn't matter to Loki."
```

```quiz
question: "BusyBox on r1 sends no host name in its lines, yet Loki shows them with `host=\"r1\"`. Where does the name come from?"
choices:
  - text: "The relay looks up the packet's source address, 192.168.11.2, in its table and writes r1 into the RFC 5424 line"
    correct: true
    why: "The relay's rsyslog names each sender with lookup(\"senders\", $fromhost-ip). Alloy then copies the RFC 5424 HOSTNAME field into the host label."
  - text: "Alloy reads the source address of each packet"
    why: "Alloy gets every line from rsyslog on the same machine, over 127.0.0.1. By then the source address is logs' own."
  - text: "Loki asks the Domain Name System for r1's address"
    why: "Loki never looks at addresses: it stores the labels it is given."
```

### Concepts for this lesson

- **Sender.** A device or program that writes log lines and sends them on: a router, a switch, a server, a firewall.
- **Relay.** A syslog server that receives from many senders and forwards to a collector, often rewriting on the way.
- **Collector.** The server that receives the logs and writes them into a store.
- **Log store.** A database built for log lines: Loki or OpenSearch in this module.
- **Retention.** How long the store keeps lines before it deletes them.
- **Label.** In Loki, a name and value attached to a group of lines, such as `host="r1"`, used to find them fast.
- **Stream.** In Loki, all the lines that share exactly the same labels.

## Who sends, and what one line is worth

In a network, nearly everything can send syslog. They differ in what their lines tell you:

- **Routers and switches** write about the control plane: adjacencies and sessions coming up and going down, interfaces changing state, a neighbor sending something it shouldn't. In this module that's FRRouting (FRR) on `r1` to `r3` and Nokia's SR Linux on `srl1`.
- **Servers** write about services and users: a daemon that failed, a disk filling, logins.
- **Security devices** write a line per decision: a firewall's dropped packets, an intrusion detection alert. These are the loudest senders by far.
- **The log pipeline itself**: a relay whose queue is filling, a collector refusing lines. If you don't watch these, you won't know when logs stop arriving.

A single line is worth little. `neighbor 10.0.12.2 Down` tells you one session went down on one router. The same line from two routers in the same second tells you the link between them failed, not one router. The same line from every router a minute after a change tells you the change did it. A log's value is in **putting lines side by side**: the same moment, from several devices, in one place. That needs two things: every line has an accurate time with its zone, and every line reaches the same store.

```show
title: One failure, three routers, one story
text: "The r1–r2 link fails. Three routers write about it, and only the lines put side by side say what happened."
simplifies: "Three routers and one relay; the lines are shortened."
stage:
  nodes:
    r1: {at: [120, 80], label: r1}
    r2: {at: [340, 80], label: r2}
    r3: {at: [560, 80], label: r3}
    relay: {at: [340, 220], kind: server, label: relay}
    logs: {at: [340, 340], kind: server, label: logs}
  links: [{r1-r2: link}, r2-r3, r1-relay, r2-relay, r3-relay, relay-logs]
simulate:
  - caption: "10:00:00. The r1–r2 link fails. Each router knows only its own part of it."
    links: {r1:r2: down}
  - caption: "r1 and r2 each write that their BGP session with the other went down, within the same second, and send the line to the relay."
    links: {r1:r2: down}
    send:
      - {path: [r1, relay], label: "r1: peer r2 Down", color: "#c92a2a"}
      - {path: [r2, relay], label: "r2: peer r1 Down", color: "#c92a2a"}
  - caption: "r3 writes that a route through r2 changed: it heard the news from r2 a moment later."
    links: {r1:r2: down}
    send:
      - {path: [r3, relay], label: "r3: best path changed", color: "#e8590c"}
  - caption: "The relay forwards all three to logs. Searched together by time, they say: the r1–r2 link failed at 10:00:00, and r3 rerouted. No single line says that."
    links: {r1:r2: down}
    send:
      - {path: [relay, logs], label: "3 lines, one story", color: "#1c7ed6"}
```

What makes the side-by-side view possible is the **time** each line carries, written by the sender when the event happened, not the time it reached the store. The collector in this module's lab keeps it that way. Grafana Alloy, the program there that labels each line and pushes it to Loki, is told `use_incoming_timestamp = true` in its syslog listener, so Loki files each line under the time the sender wrote.

The trade-off is trust: if a router's clock drifts, its lines land in the wrong place in the story, and nothing downstream can tell. Because lines are ordered by that time, a router whose clock runs behind can stamp its reaction earlier than the failure it reacts to, flipping cause and effect.

That's why clocks matter as much as transport. Every sender should be synchronized to the same time source, and every line should say which zone its time is in. The next lesson shows that only one of the two syslog formats can say so.

Which senders to collect first? Start where the questions will be. For a network team that's the control plane of every router and switch, and the log pipeline's own health. Firewall decision logs answer a security team's questions, and they're often so many that they get a pipeline of their own.

```quiz
question: "r1 and r2 both log `peer Down` for their shared session, but r2's clock runs 40 seconds slow. What do you see when you put their lines side by side?"
choices:
  - text: "Two session drops 40 seconds apart, which look like two separate events"
    correct: true
    why: "Each line carries the time its sender wrote. With one clock wrong, one event becomes two, and the order of cause and effect can flip."
  - text: "The store corrects r2's time to the time the line arrived"
    why: "This module's collector keeps the sender's time on purpose (use_incoming_timestamp: true). Nothing corrects a sender's clock after the fact."
  - text: "Nothing: the text is the same, so the store merges the two lines"
    why: "A log store keeps every line. Two lines from two hosts stay two lines, each at its own time."
```

```quiz
question: "Which sender's logs tell you that the other senders' logs have stopped arriving?"
choices:
  - text: "The log pipeline's own: the relay's queue and the collector's errors"
    correct: true
    why: "A router that can't reach the relay keeps sending into the void and says nothing about it. Only the relay and collector see that lines aren't flowing."
  - text: "The routers': they log a warning when the relay doesn't answer"
    why: "Over UDP there's no answer to miss. A router sends and forgets."
  - text: "The firewalls': they log every packet, including syslog"
    why: "Some do log decisions, but only if a syslog packet crosses them, and no firewall knows what the collector stored."
```

## Why a relay in the middle

A router could send straight to the collector, and in a tiny lab that works. RFC 5426 §4.3 says the User Datagram Protocol (UDP) lacks congestion control, allows UDP syslog only on managed networks whose path has been provisioned for it (by rate limiting or capacity reservations), and says the Transport Layer Security (TLS) transport (RFC 5425) should be used everywhere else ([RFC 5426 §4.3](https://www.rfc-editor.org/rfc/rfc5426.html#section-4.3)).

Most networks put a relay close to the senders anyway. That extra hop buys four things, at the cost of one more server to monitor and keep running:

- **Distance and loss.** Syslog over UDP has no answer and no retry. A relay in the same site as the routers keeps the lossy hop short and local. From the relay to a collector in a data center, the relay can use Transmission Control Protocol (TCP) or TLS, which the routers may not support.
- **Waiting.** When the collector is down for maintenance, a router has nowhere to put its lines. A relay with a **disk-assisted queue** keeps them in memory, spills them to disk when memory fills, and sends them all once the collector is back (rsyslog's queues are described in its [queue documentation](https://docs.rsyslog.com/doc/concepts/queues.html)). rsyslog's documentation calls in-memory queues very fast and a pure disk queue by far the slowest mode, so a disk-assisted queue works in memory first and uses the disk only when the queue grows past its high watermark, a set fill level (the fold below has the details).
- **Rewriting.** Devices send different formats. A relay can parse the old RFC 3164 format, fill in a host name from the packet's source address, set the time to Coordinated Universal Time (UTC) and forward everything as RFC 5424. The collector sees one format.
- **Filtering.** A relay can drop what nobody needs (debug lines left on by mistake) before it travels and before anyone pays to store it.

The relay in this module's labs runs rsyslog. It was started to fix what the standard Linux syslog daemon of its day lacked, such as transport over TCP, precise times and output to a database ([rsyslog: History](https://docs.rsyslog.com/doc/about/history.html)).

```show
title: The collector goes away for a minute
text: "The relay keeps forwarding while logs is up, queues while it's down, and catches up when it's back."
simplifies: "One router and one queue; the lab measures the real numbers in syslog-pipeline-transport."
stage:
  nodes:
    r1: {at: [120, 160], label: r1}
    relay: {at: [340, 160], kind: server, label: relay}
    logs: {at: [560, 160], kind: server, label: logs}
  links: [r1-relay, relay-logs]
tables:
  "relay's queue":
    columns: [part, state]
    rows:
      - [memory, empty]
      - [disk, empty]
simulate:
  - caption: "Normal: r1 sends to the relay, the relay forwards to logs over TCP, and its queue stays empty."
    send:
      - {path: [r1, relay, logs], label: "lines", color: "#2b8a3e"}
  - caption: "logs stops. The relay can't connect. r1 keeps sending: it has no idea anything changed."
    links: {relay:logs: down}
    send:
      - {path: [r1, relay], label: "lines", color: "#2b8a3e"}
    tables: {"relay's queue": {set: [[memory, filling]]}}
  - caption: "The memory part of the queue fills, and the relay writes the rest to disk. Nothing is lost, as long as the disk has room."
    links: {relay:logs: down}
    send:
      - {path: [r1, relay], label: "lines", color: "#2b8a3e"}
    tables: {"relay's queue": {set: [[memory, full], [disk, filling]]}}
  - caption: "logs is back. The relay sends everything it kept, oldest first, then carries on as before. The lines arrive late, with their original times."
    send:
      - {path: [relay, logs], label: "the backlog", color: "#1c7ed6"}
    tables: {"relay's queue": {set: [[memory, empty], [disk, empty]]}}
```

<details class="deeper"><summary>Going deeper: inside rsyslog's disk-assisted queue, and why one line can arrive twice</summary>

**Two queues in one.** A disk-assisted queue is an in-memory queue with a disk queue behind it. rsyslog's [queue documentation](https://docs.rsyslog.com/doc/concepts/queues.html) puts the switch at a **high watermark**: once the queue holds `queue.highWatermark` messages, rsyslog starts writing messages to disk, and keeps writing until the queue is down to `queue.lowWatermark`. Below that, messages stay in memory. The disk is used only while the queue is under pressure.

**How big.** A disk-assisted queue has no size limit unless you set `queue.maxDiskSpace`; without it, the limit is the free space on the disk. In `syslog-pipeline-transport`, 1,000 numbered lines queued during an outage became a spool file of 493,783 bytes and a 562-byte index file (`.qi`), about 494 bytes a line with rsyslog's own bookkeeping.

**Restarts.** `queue.saveOnShutdown="on"` writes the memory part to disk when rsyslog is stopped in an orderly way. The documentation is plain about the limit: it can't run after a kill, an out-of-memory kill, a crash or a power loss. The disk part survives all of those; the memory part doesn't. In the same lab, a relay holding 1,000 lines in a memory-only queue lost all of them in a restart; with the disk-assisted queue it found them on disk and started again "with 1000 messages".

**Full is a choice.** When a queue fills, rsyslog can discard messages of a chosen severity or worse past `queue.discardMark`. The default discards nothing. Instead rsyslog slows down whoever is putting messages in, and after `queue.timeoutEnqueue` drops the newest. Slowing the sender works for a local program, and the documentation calls it "highly undesirable" for UDP input, which can't be slowed: it's just lost.

**At least once.** When the connection breaks, the message in flight may already have reached the receiver without rsyslog knowing. It sends it again when the receiver is back. In the lab's measured outage, 1,000 lines arrived as 1,001: every number, one twice. The documentation calls disk-queue durability "a configuration tradeoff, not an unconditional guarantee". Count duplicates as normal, and count gaps as the problem.

</details>

```quiz
question: "logs is down for a minute. r1 sends to the relay over UDP, and the relay forwards over TCP with a disk-assisted queue. What does logs end up with?"
choices:
  - text: "Every line, late, under the times r1 wrote, and possibly one line twice"
    correct: true
    why: "The relay's hop is up, so nothing is lost there; the queue holds what it can't send and delivers it when logs is back. The line in flight when the connection broke may be sent again."
  - text: "A gap of one minute, because r1 uses UDP"
    why: "UDP is only lossy on the hop it's used on. Here that's r1 to the relay, which never went down; the outage was behind the relay, where the queue is."
  - text: "Every line, stamped with the time it reached logs"
    why: "The collector keeps the time the sender wrote. The lines arrive late, but they're filed under when they happened."
```

```quiz
question: "A branch office's routers only send syslog over UDP, and the collector is in a data center across a wide-area link. What does a relay in the branch change?"
choices:
  - text: "The lossy UDP hop becomes a short local one; the long hop can use TCP or TLS and a queue that outlasts an outage"
    correct: true
    why: "The relay speaks what the routers speak on the short hop, and something better on the long one. A wide-area outage is then the relay's queue's problem, not a loss."
  - text: "Nothing, unless the routers are reconfigured to send TCP"
    why: "The routers' hop stays UDP, but it is short and local. The relay's own forwarding is what changes, and it needs nothing from the routers."
  - text: "It makes UDP reliable by acknowledging each datagram"
    why: "Syslog over UDP has no acknowledgments, relay or not. The relay shortens the path that has none."
```

## What keeping logs costs

A log store's size is simple arithmetic: lines per second, times the size of a line, times how long you keep them. As a worked example, take one line the relay in this module's lab sent: 153 bytes on the wire, a BGP session going down in RFC 5424 with structured data. Suppose 200 devices each send one line a second on average:

- per day: 200 × 86,400 × 153 bytes ≈ **2.6 GB**
- kept 90 days: about **238 GB**, before the store compresses it

```show
title: One line a second, kept for a month and for three
text: "Step through the worked example: 200 devices, one 153-byte line a second each, kept for the lab's 31 days and for 90."
simplifies: "Raw bytes only: no compression, no copies, no index."
scene:
  type: table
  from: "153-byte line from the syslog-pipeline trial; 744h from syslog-pipeline-parse"
tables:
  "200 devices × 153 bytes a second":
    columns: [kept for, raw size]
    rows:
      - ["1 second", "30.6 kB"]
      - ["1 day", "2.6 GB"]
      - ["31 days (744h)", "82 GB"]
      - ["90 days", "238 GB"]
simulate:
  - caption: "Every second, 200 lines of 153 bytes: 30,600 bytes, about 30.6 kilobytes."
    mark: {"200 devices × 153 bytes a second": {"1 second": info}}
  - caption: "A day has 86,400 seconds: 2,643,840,000 bytes, about 2.6 gigabytes, before anything is compressed."
    mark: {"200 devices × 153 bytes a second": {"1 day": info}}
  - caption: "syslog-pipeline-parse keeps lines 744 hours, 31 days: about 82 GB of raw lines."
    mark: {"200 devices × 153 bytes a second": {"31 days (744h)": ok}}
  - caption: "A rule that asks for 90 days nearly triples it, to about 238 GB. Retention multiplies everything, so it's the first number to argue about."
    mark: {"200 devices × 153 bytes a second": {"90 days": warn}}
```

Then add copies for safety, and an index. How much each store compresses, and how big its index is, depends on the store and the data: in `syslog-opensearch` you'll measure the same lines in Loki and in OpenSearch on the lab's own disk, rather than take a vendor's number.

Three things change the bill much more than the store does:

- **What you keep.** Debug lines left on by one router can outweigh all the others. A filter at the relay drops those lines before storage, so they are never indexed or kept.
- **How long you keep it.** Retention is usually set by a rule you have to follow (security policy, an audit standard, a contract), not by curiosity. Keep what the rule asks; keep the rest for less time.
- **How you index it.** OpenSearch's documentation says its inverted index (the first fold below explains it) lets it quickly find the documents that contain your words ([OpenSearch: Intro](https://docs.opensearch.org/latest/getting-started/intro/)). Loki's says a small index and highly compressed **chunks** (groups of lines stored together) significantly lower its cost, and that it indexes only labels, so you narrow the search by label first ([Loki overview](https://grafana.com/docs/loki/latest/get-started/overview/)). That's the difference between OpenSearch and Loki, below.

Size isn't the only cost. Lines have to be written as fast as they arrive, and a burst is the time they matter most: a link flap makes every router on both sides log at once. A store sized for the average day falls behind in the one minute you'll later want to read. Loki's limits are per stream (in current Loki, 3 MB a second for each stream with bursts to 15 MB, per its [configuration reference](https://grafana.com/docs/loki/latest/configure/)), which is one more reason streams are chosen with care, below.

<details class="deeper"><summary>Going deeper: why full-text indexes cost more than label-only indexes</summary>

OpenSearch builds an **inverted index** for each analyzed field: a lookup table from each term to the documents that contain it, so a search for a word reads that list instead of every document. Loki's documentation contrasts this with its own design: Loki indexes only a small set of labels, compresses the log lines into chunks, and stores them in low-cost object storage, which keeps the index small and makes Loki cheaper to operate ([Loki overview](https://grafana.com/docs/loki/latest/get-started/overview/)).

You pay for that at query time: Loki selects streams by their labels, then fetches, decompresses and scans the matching chunks, which is why Grafana's documentation says a well-chosen set of labels with low **cardinality** (few different values) is key to fast queries.

</details>

<details class="deeper"><summary>Going deeper: what this module's Loki refuses, and when it deletes</summary>

**Too old to take.** The lab's Loki is set with `reject_old_samples: true` and `reject_old_samples_max_age: 168h`: a line whose time is more than a week old is refused. That meets the relay's queue in an unexpected way. A relay that held lines through a long outage, or a file replayed weeks later, delivers lines with their original times, and Loki turns the oldest away. Lines come with the time their sender wrote, so "old" means old by the sender's clock.

**Kept, then deleted.** In `syslog-pipeline-parse` you set `retention_period: 744h` for everything, and a `retention_stream` with `period: 24h` for FRR's update lines. Retention in Loki is applied by its **compactor**, the part that looks after what is already stored ([Loki: retention](https://grafana.com/docs/loki/latest/operations/storage/retention/)), which the lab runs every `compaction_interval: 10m`. It doesn't delete at once: it marks chunks past their period, and deletes them `retention_delete_delay` later, 2 hours in the lab. So a line can outlive its period by up to the compaction interval plus the delay.

**Retention is per stream.** The compactor decides by a chunk's labels, never by its text. Lines you want to keep for different periods have to be in different streams, which is why the parse lab adds a `kind` label before it adds retention.

</details>

```quiz
question: "199 routers send one line a second each. One more router was left with debugging on and sends 50 a second. About what share of the feed is that one router?"
choices:
  - text: "About a fifth"
    correct: true
    why: "50 of 199 + 50 = 249 lines a second is 20%. One forgotten setting costs as much storage as fifty routers, which is why filtering at the relay pays first."
  - text: "Half a percent, one router in 200"
    why: "That counts routers, not lines. Storage grows with lines."
  - text: "Half, because it sends 50 times more than each of the others"
    why: "50 times one router is still far less than 199 routers together: 50 against 199."
```

```quiz
question: "A security policy asks for a year of login and configuration-change lines, and the network team only reads BGP lines from the last week. What's the cheapest store that meets both?"
choices:
  - text: "Keep the policy's lines a year and the rest for less, by giving them different streams and retention"
    correct: true
    why: "Retention multiplies everything it covers. Applying the longest rule only to the lines it names keeps most of the feed short-lived."
  - text: "Keep everything a year: retention costs the same whatever is kept"
    why: "Storage is lines × size × days. A year of everything is about 50 times a week of everything."
  - text: "Keep everything a week, and the policy's lines in the routers' own logs"
    why: "A router's own log is small and lost on restart: it can't meet a year's rule."
```

## Logs and metrics

A **metric** is a number sampled over time: bytes per second on eth1, the count of BGP sessions up. A **log** is an event, written once, in words: "neighbor 10.0.12.2 Down, hold timer expired". They answer different questions:

| Question | Signal |
|---|---|
| How busy is the link, and is it getting busier? | metric |
| Why did the session go down? | log |
| How many sessions went down this hour, per router? | either: a count of log lines, kept as a metric |
| Is anything wrong right now? | metric, with an alert |
| What happened first? | logs, from several devices, side by side |

The third row is where they meet. Prometheus's documentation says recording rules precompute frequently needed or expensive expressions, that querying the stored result is often much faster, and that this matters most for dashboards, which run the same expression on every refresh ([Prometheus: recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/)).

So a log store can count lines that match a pattern on a fixed schedule, per router, per five minutes, and send the count to Prometheus as a metric: then you graph it, keep it for months, and alert on it like any other number. The trade-off is that the metric drops the per-event detail (which peer, which reason), so you still keep the logs for investigation. In `syslog-pipeline-metrics` you'll do exactly that with Loki's **ruler**, the part of Loki that runs queries on a schedule, and link the graph back to the lines.

```show
title: The same hour, as a number and as lines
text: "One router's BGP sessions over an hour: the metric says how many were up, the log says what happened to each one that wasn't."
simplifies: "Shapes and lines made to show the idea, not measured."
scene:
  type: table
  from: "made to show the idea; syslog-pipeline-metrics builds this from real lines"
tables:
  "r1, 10:00 to 11:00":
    columns: [time, "metric: sessions up", "log line"]
    rows:
      - ["10:00", "4", ""]
      - ["10:17:42", "3", "peer 10.0.12.2 Down (hold timer)"]
      - ["10:18:15", "4", "peer 10.0.12.2 Up"]
      - ["10:40:03", "3", "peer 10.0.13.3 Down (notify)"]
      - ["11:00", "3", ""]
simulate:
  - caption: "The metric, sampled every minute: 4, dropping to 3 twice. It says when and how many, and it's cheap to keep for a year."
    mark: {"r1, 10:00 to 11:00": {"10:17:42": {"metric: sessions up": warn}, "10:40:03": {"metric: sessions up": warn}}}
  - caption: "The log says which peer, and why: the first went down because its hold timer expired, then came back."
    mark: {"r1, 10:00 to 11:00": {"10:17:42": {"log line": info}, "10:18:15": {"log line": ok}}}
  - caption: "The second peer went down by notification and stayed down. The metric shows one session missing; only the log says which and why."
    mark: {"r1, 10:00 to 11:00": {"10:40:03": {"log line": bad}}}
  - caption: "A short drop between two samples would be missed by the metric. The log line is written whenever it happens."
    mark: {"r1, 10:00 to 11:00": {"10:18:15": {"metric: sessions up": muted}}}
```

<details class="deeper"><summary>Going deeper: how a line becomes a number in this module's lab</summary>

In `syslog-pipeline-metrics`, Loki's ruler runs a query in LogQL, Loki's query language, on a schedule and writes the answer to Prometheus. The rule is:

```text
sum by (host, state) (count_over_time({kind="session"} |= "ADJCHANGE" | regexp "in vrf \\S+ (?P<state>Up|Down)" [5m]))
```

Read from the inside out: pick the streams labeled `kind="session"` from the index; keep the lines that contain `ADJCHANGE`; pull the word `Up` or `Down` out of each into a label `state`; count the lines in the last 5 minutes; add the counts up per router and state. The group's `interval: 30s` makes the ruler run it every 30 seconds, and each answer goes to Prometheus by remote write as the metric `bgp:session_changes:count5m`. In the lab's measured run, one answer was 4 for `host="r1", state="Down"`: four Downs on r1 in five minutes.

Two things are lost on the way, on purpose. The peer and the reason aren't labels of the metric, so a graph says "how many", never "which". And a 30-second step can't say when, inside the 30 seconds, a line came. The lines are still in Loki for both.

</details>

```quiz
question: "A BGP session goes down and comes back up within 20 seconds, between two one-minute samples of the sessions-up metric. What do you see afterward?"
choices:
  - text: "The metric shows nothing; the two log lines show the drop and the recovery, with their times"
    correct: true
    why: "A sampled metric only knows the value at each sample. A log line is written when the event happens, however short it was."
  - text: "The metric shows a dip to 3 at the next sample"
    why: "At the next sample the session is up again, so the metric reads 4. The dip happened between samples."
  - text: "Neither, because the session recovered"
    why: "The router logs both the Down and the Up as they happen. Recovering doesn't remove a line."
```

```quiz
question: "You keep `bgp:session_changes:count5m` in Prometheus for a year. Six months from now someone asks which peer caused a spike. Where do you look?"
choices:
  - text: "In the log store, if its retention still covers that day: the metric never had the peer"
    correct: true
    why: "The metric was counted by host and state only. Which peer, and why, stayed in the lines, and the lines last only as long as the log store keeps them."
  - text: "In the metric's labels"
    why: "The rule summed by host and state; the peer was never a label of the metric."
  - text: "Nowhere: once lines are counted, they're deleted"
    why: "Counting reads the lines and leaves them in Loki. Only retention deletes them."
```

## Labels and lines: how Loki keeps logs

Many logging tools index the full contents of every line. Loki, which Grafana describes as inspired by Prometheus, takes the opposite approach. Loki doesn't index the text of a line. It indexes only a few **labels** attached to each line, such as `host="r1"` and `app="bgpd"`, and stores the lines in compressed chunks, one set of chunks per **stream**: all the lines with exactly the same labels ([Loki: labels](https://grafana.com/docs/loki/latest/get-started/labels/)). A query picks streams by their labels first, then reads and scans only those streams' chunks.

The design follows from the "select + grep" need the Introduction tells of: pick some logs, then search their text ([Veeramachaneni, 2018](https://grafana.com/blog/2018/12/12/loki-prometheus-inspired-open-source-logging-for-cloud-natives/)).

Because every distinct combination of label values creates its own stream, getting labels wrong builds a huge index and flushes thousands of tiny chunks, which Grafana's documentation says reduces performance ([Loki: labels](https://grafana.com/docs/loki/latest/get-started/labels/)). Three rules keep Loki fast and small:

- **Few labels, with few values.** Loki's documentation says to keep labels bounded, ideally to tens of values each, and Loki refuses a line with more than 15 labels by default ([label best practices](https://grafana.com/docs/loki/latest/get-started/labels/bp-labels/), [`max_label_names_per_series`](https://grafana.com/docs/loki/latest/configure/)).
- **Every new combination is a new stream.** Labels multiply. 200 hosts and 6 apps make at most 1,200 streams. Add a `peer` label with 50 peers per router and it's up to 60,000, each with its own small chunks, which is slower to write and to search, not faster.
- **What changes from line to line stays in the line.** A peer's address, a user name, a request ID: you find them with a filter or a parser at query time (`|= "10.0.12.2"`, `| pattern ...`), not with a label.

```show
title: One line, split into labels and text
text: "How the collector in this module's lab hands one BGP line to Loki: a few labels to find it by, and the rest kept as text."
simplifies: "The labels shown are the ones this module's labs use; a real setup may add a site or a role."
scene:
  type: table
  from: "syslog-pipeline-collect, rsyslog on logs to Loki; label advice from Loki's documentation"
tables:
  "one line in Loki":
    columns: [part, value, "indexed?"]
    rows:
      - [host, r1, "yes, a label"]
      - [app, bgpd, "yes, a label"]
      - [severity, notice, "yes, a label"]
      - [peer, "10.0.12.2", "no, in the text"]
      - [text, "neighbor 10.0.12.2 Down", "no, searched in chunks"]
simulate:
  - caption: "Three labels, each with a handful of values: about as many streams as hosts × apps × severities that actually occur."
    mark: {"one line in Loki": {host: ok, app: ok, severity: ok}}
  - caption: "The peer's address changes from line to line. As a label it would multiply the streams; in the text, a query finds it with a filter."
    mark: {"one line in Loki": {peer: warn}}
  - caption: "A query such as {host=\"r1\", app=\"bgpd\"} |= \"Down\" picks one stream by its labels, then reads only that stream's chunks for the word."
    mark: {"one line in Loki": {host: info, app: info, text: info}}
```

<details class="deeper"><summary>Going deeper: Loki's chunks and its index</summary>

Loki keeps two kinds of thing ([Loki architecture](https://grafana.com/docs/loki/latest/get-started/architecture/)). The **index** is "a table of contents": for each set of labels, where its lines are. A **chunk** holds the lines of one stream for a stretch of time. Inside a chunk, lines are grouped into **blocks**, and each block is stored compressed.

A line's path: the **ingester**, the part of Loki that receives lines, adds it to the open chunk for its stream, in memory. In Loki 3.7, the version in these labs, a block is cut and compressed when it reaches about 256 kilobytes uncompressed (`chunk_block_size: 262144`), and a chunk is aimed at about 1.5 megabytes compressed (`chunk_target_size: 1572864`), gzip by default ([Loki configuration](https://grafana.com/docs/loki/latest/configure/); the values are the labs' Loki 3.7's own, read from its `/config`). A chunk is written to storage when it's full, when its stream has been quiet for `chunk_idle_period` (30 minutes), or when it's `max_chunk_age` old (2 hours). Until then, a query asks the ingester for it.

That's why many small streams cost more than a few big ones: each has its own open chunk in memory, flushed half-empty when it goes idle, and its own index entries. The lab's index is of the type TSDB (time series database), schema v13, with a new index table every 24 hours (`schema_config` on `logs`); the architecture page says new storage features are built only for TSDB.

</details>

<details class="deeper"><summary>Going deeper: counting the streams in this module's lab</summary>

**Measured.** After `syslog-pipeline-collect`, Loki on `logs` held five streams: one per FRR router, and two for `srl1`, whose lines came at two severities. After Task 2 of `syslog-pipeline-parse` added a `kind` label, the measured run counted 18 streams: `app` with 8 values, `host` 4, `severity` 3, `kind` 2 and `facility` 2, and Loki 3's `service_name` with the same 8 values as `app`. `logcli series --analyze-labels` prints that breakdown, and it's the first thing to read when Loki grows faster than the network.

**The multiplication is an upper bound.** 4 hosts × 8 apps × 3 severities × 2 kinds × 2 facilities would be 384, but a stream only exists for a combination a line actually used. Bounded labels keep the upper bound small, so the real count can't surprise you.

**The limit on labels.** Loki refuses a line with too many label names. Loki's default is 15 ([Loki: labels](https://grafana.com/docs/loki/latest/get-started/labels/)), and the labs' Loki 3.7 runs with that (`max_label_names_per_series: 15` in its `/config`; Loki 2.9, which earlier versions of these labs ran, defaulted to 30). The labs use five (`job`, `host`, `app`, `severity`, `facility`), add `kind`, and Loki 3 adds `service_name`: seven in all. The best-practices page also asks to keep active streams per tenant (one separate user of a shared Loki) under 100,000.

</details>

OpenSearch works the other way: it indexes the words of the lines you send it, so a search for a word finds the matching documents quickly. Neither is better everywhere. In `syslog-opensearch` you'll send the same lines to both and measure the difference.

```quiz
question: "On logs you run `{app=\"bgpd\"} |= \"10.0.12.2\"`. Which part of the query uses Loki's index?"
choices:
  - text: "The selector `{app=\"bgpd\"}`: it picks the BGP streams; the filter then reads their chunks for the address"
    correct: true
    why: "Loki indexes labels only. The selector narrows the search to a few streams; the line filter is a text search inside them."
  - text: "The filter `|= \"10.0.12.2\"`: Loki indexes addresses"
    why: "Loki doesn't index the text of a line at all. That's OpenSearch's way."
  - text: "Both, because Loki indexes every word of the lines it selects"
    why: "Only the labels are indexed. Everything after the selector reads lines."
```

```quiz
question: "A colleague wants a `user` label on login lines so that searches by user name are fast. What happens to Loki?"
choices:
  - text: "A new stream for every user, each with its own chunks and index entries, growing as users come and go"
    correct: true
    why: "Every new label value is a new stream. User names are many and unbounded, which is what Loki's label guidance says to avoid. A filter on the text finds a user without it."
  - text: "Searches get faster and nothing else changes"
    why: "Each stream costs memory for its open chunk and entries in the index. Many small streams make writing and searching slower."
  - text: "Loki refuses the label, because user names aren't allowed as labels"
    why: "Loki accepts any label value. Its limits are on the number of label names and streams, not on what the values mean."
```

## Where the tools are going

This module's labs run Grafana Alloy 1.22 and Loki 3.7, as packaged in Alpine Linux 3.25. Earlier versions of these labs ran Promtail and Loki 2.9, and much of what you'll read about Loki elsewhere still describes that pair, so here is what changed and what didn't.

**Promtail is finished.** Grafana's [Promtail page](https://grafana.com/docs/loki/latest/send-data/promtail/) says Promtail reached end of life on March 2, 2026: no more updates, and all new work goes into **Grafana Alloy**. It tells Promtail users to move to Alloy "or another supported client", and points to a migration tool that converts a Promtail configuration. That's why the labs' collector now runs Alloy.

Grafana describes [Alloy](https://grafana.com/docs/alloy/latest/introduction/) as an open source telemetry collector, built from components that each do one job and are connected in a configuration file. Its [`loki.source.syslog`](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.syslog/) component does the job Promtail's syslog listener did: it accepts RFC 5424 or RFC 3164 over TCP or UDP, and offers the same `__syslog_message_hostname`, `__syslog_message_app_name`, `__syslog_message_severity` and `__syslog_message_facility` fields to turn into labels. The migration tool is a command, `alloy convert --source-format=promtail`, which Grafana calls best-effort ([Migrate from Promtail](https://grafana.com/docs/alloy/latest/set-up/migrate/from-promtail/)): the labs' Alloy configuration started from its output, then got comments and names that say what each part does.

**Loki 3 has two new ways in.** The [Loki 3.0 release notes](https://grafana.com/docs/loki/latest/release-notes/v3-0/) add **structured metadata**, enabled by default, and use it for a native endpoint for the OpenTelemetry Protocol (OTLP).

[Structured metadata](https://grafana.com/docs/loki/latest/get-started/labels/structured-metadata/) is a way to attach values to a line without indexing them: the page's examples are a process ID, a thread ID or a Kubernetes pod name, values with too many values to be labels and not in the text. It needs the TSDB index and schema v13, which the labs use. The labs' Loki configuration sets `allow_structured_metadata: false`, and nothing in them uses structured metadata.

With [OTLP ingestion](https://grafana.com/docs/loki/latest/send-data/otel/), Loki receives logs from an OpenTelemetry Collector, such as Alloy, at `/otlp`, keeps a default list of 17 resource attributes, such as `service.name`, as labels, and stores the other resource attributes as structured metadata.

**And one label of its own.** Loki 3 adds a `service_name` label to each stream. It looks for one of a list of labels, and if it finds none it uses `unknown_service` ([Loki 3.0 upgrade notes](https://grafana.com/docs/loki/latest/setup/upgrade/)). In these labs it finds `app`, so `service_name` always equals `app`: you'll see it in every label list, and it adds no streams.

What doesn't change is everything this lesson is about: what a line is worth, why a relay sits in the middle, what retention costs, and why labels must stay few. Syslog from routers still needs a syslog listener, whichever program provides it.

```show
title: These labs' log tools, before and now
text: "Step through what the labs ran before and what they run now, row by row."
simplifies: "Only what a learner of these labs would notice; Loki 3 changed much else."
scene:
  type: table
  from: "syslog-pipeline logs.sh (Alpine 3.20, then 3.25); Grafana's Promtail, Alloy and Loki 3 pages"
tables:
  "labs before and now":
    columns: [piece, before, now]
    rows:
      - [shipper, "Promtail 2.9.4", "Grafana Alloy 1.22"]
      - [store, "Loki 2.9.4", "Loki 3.7"]
      - [index, "TSDB, schema v13", "TSDB, schema v13"]
      - [service_name, "none", "copied from app"]
      - [metadata, "off", "off (Loki 3 default: on)"]
      - [OTLP, "not used", "native at /otlp, unused"]
simulate:
  - caption: "Promtail reached end of life on March 2, 2026. Grafana Alloy does the same job, and its loki.source.syslog listens for syslog from rsyslog as Promtail did."
    mark: {"labs before and now": {shipper: {now: warn}}}
  - caption: "The labs' index didn't change: TSDB with schema v13 was already the one Loki 3 builds on."
    mark: {"labs before and now": {index: ok}}
  - caption: "Loki 3 adds service_name to every stream. Here it is a copy of app, so it adds no streams."
    mark: {"labs before and now": {service_name: info}}
  - caption: "Structured metadata keeps values beside a line without indexing them. Loki 3 turns it on by default; the labs' configuration has it off."
    mark: {"labs before and now": {metadata: info}}
  - caption: "OTLP ingest lets an OpenTelemetry Collector, such as Alloy, send logs straight to Loki. Routers' syslog still needs a syslog listener in front."
    mark: {"labs before and now": {OTLP: info}}
```

```quiz
question: "After a move to Loki 3, a program's process ID should travel with each line so you can tell two runs apart, but it isn't in the text. Where does Grafana's documentation suggest it goes?"
choices:
  - text: "Structured metadata: kept with the line, not indexed"
    correct: true
    why: "A process ID changes with every run, too many values for a label. Structured metadata is Loki 3's place for exactly that kind of value."
  - text: "A label, because Loki 3 lifts the limit on label values"
    why: "Loki 3 still indexes labels and still asks for them to stay bounded. A new value per run is a new stream per run."
  - text: "Nowhere: Loki keeps only the line and its labels"
    why: "Loki 3 enables structured metadata by default, for exactly this. These labs' configuration turns it off, but that's a setting, not a limit of Loki."
```

```quiz
question: "Promtail has reached end of life, and these labs moved from it to Alloy. What had to change in how the routers send their logs?"
choices:
  - text: "Nothing on the routers or the relay: only the program on logs that turns syslog into Loki pushes is replaced"
    correct: true
    why: "Promtail sat behind rsyslog on logs. Alloy's loki.source.syslog now takes the same RFC 5424 lines from rsyslog, on the same port; the routers and the relay were left as they were."
  - text: "The routers must send OTLP instead of syslog"
    why: "OTLP is a new way into Loki, not a requirement. The routers here speak syslog, and a syslog listener still receives it."
  - text: "The relay must be removed, because Alloy receives from the routers directly"
    why: "Alloy can listen for syslog, but the relay's reasons (short lossy hop, queue, rewriting, filtering) don't depend on which shipper runs on logs."
```


## Summary

- A log line is worth little alone. Put beside other devices' lines from the same moment, it shows what happened first, so every line needs an accurate time and one common store.
- Senders pass their lines to a relay close by, and the relay forwards them to a collector, which stores them.
- A relay keeps the lossy hop short, holds lines while the collector is away, rewrites formats and filters, at the cost of one more server to run and monitor.
- With a disk-assisted queue, lines from an outage arrive late but under their original times, and one of them may arrive twice.
- Storage is lines per second, times the size of a line, times the days you keep it. What you keep, how long and how you index it change the bill more than the choice of store.
- A metric is a number sampled over time and says how many and when; a log line is written once per event and says which one and why. Lines can be counted into a metric, which drops the detail.
- Loki indexes only labels and compresses the lines, so labels must be few and bounded. Values that change from line to line stay in the line.
- OpenSearch indexes the words of the lines, so a word is found quickly, and the index costs more.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Relay | A syslog server that receives from many senders and forwards to a collector | Why a relay in the middle |
| Collector | The server that receives the logs and writes them into a store | Concepts for this lesson |
| Disk-assisted queue | A queue in memory that spills to disk when it fills past its high watermark | Why a relay in the middle |
| At least once | A queue's delivery promise: a line may arrive twice after a broken connection | Why a relay in the middle |
| Retention | How long the store keeps lines before it deletes them | What keeping logs costs |
| Inverted index | A lookup table from each word to the documents that contain it | What keeping logs costs |
| Metric | A number sampled over time | Logs and metrics |
| Ruler | The part of Loki that runs queries on a schedule and can write the answers as a metric | Logs and metrics |
| Label | A name and value attached to a group of lines, and the only thing Loki indexes | Labels and lines: how Loki keeps logs |
| Stream | All the lines that share exactly the same labels | Labels and lines: how Loki keeps logs |
| Chunk | The lines of one stream for a stretch of time, stored compressed | Labels and lines: how Loki keeps logs |
| Structured metadata | Values kept beside a line without being indexed | Where the tools are going |

## Check your understanding

1. r1 and r2 both log "BGP session down" at 10:00:00, r3 logs a route change at 10:00:01. What can you say from all three that you couldn't from any one?
2. Give two reasons to put a relay in a branch office, between its routers and a central collector.
3. A feed is 300 devices, 2 lines a second each, 200 bytes a line. About how much is that per day? And for 30 days?
4. Which of these would you make a Loki label: the router's name, the BGP peer's address, the program name, the line's severity, the user who logged in? Why?
5. You want an alert when any router logs more than three session drops in five minutes. Which signal do you start from, and what does it become?

## Where you'll see this

- `syslog-reading-formats`: one line, field by field, and the three transports.
- `syslog-pipeline-collect`: the routers, the relay and Loki, end to end.
- `syslog-pipeline-transport`: the relay's queue holding lines while `logs` is down.
- `syslog-pipeline-parse`: why the peer belongs in the line, counted in streams, and retention per stream.
- `syslog-pipeline-metrics`: lines counted into a metric, and an alert.
- `syslog-opensearch`: the same lines in Loki and in OpenSearch.

## Reference

- [Eric Allman, "Sendmail"](https://aosabook.org/en/v1/sendmail.html), in *The Architecture of Open Source Applications*, Volume 1: why Allman wrote syslog, as a side project of sendmail (Introduction)
- [rsyslog: Origins of rsyslog (1983–2003)](https://docs.rsyslog.com/doc/about/origins.html): BSD's syslog daemon and sysklogd (Introduction)
- [rsyslog: History of rsyslog](https://docs.rsyslog.com/doc/about/history.html): what sysklogd lacked, the 2004 fork, and the queue engine of 2008 (Introduction)
- [Rainer Gerhards, "why does the world need another syslogd?"](https://rainer.gerhards.net/2007/08/why-doesworld-need-another-syslogd.html), 2007: why he forked sysklogd (Introduction)
- [Grafana Loki](https://grafana.com/oss/loki/), Grafana Labs: where and when Loki was started and announced (Introduction)
- [Goutham Veeramachaneni, "Loki: Prometheus-inspired, open source logging for cloud natives"](https://grafana.com/blog/2018/12/12/loki-prometheus-inspired-open-source-logging-for-cloud-natives/), Grafana Labs blog, December 2018: the problem Loki was built for, and why its agent relabels as Prometheus does (Introduction)
- [RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html): the legacy BSD syslog protocol, its author and date, how widely it spread (Abstract, Introduction) and Eric Allman as its inventor (Acknowledgements)
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html): the syslog protocol, its author and date, its originators, relays and collectors (§3, §4.1), and the BSD format never having been standardized (Appendix A.1)
- [FRR: extended logging targets](https://docs.frrouting.org/en/latest/extlog.html): FRR's lines go to the router's own syslog daemon (Introduction)
- [SR Linux 25.7: Logging](https://documentation.nokia.com/srlinux/25-7/books/config-basics/logg.html): remote servers, and TLS on port 6514 (Introduction)
- [RFC 5425](https://www.rfc-editor.org/rfc/rfc5425.html): syslog over TLS, the TLS transport recommended in RFC 5426 §4.3
- [Prometheus: recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/): precomputing expensive expressions, dashboards
- [Loki overview](https://grafana.com/docs/loki/latest/get-started/overview/): Loki indexes only labels, compressed chunks, low-cost object storage, and a small index lowering cost
- [OpenSearch: Intro](https://docs.opensearch.org/latest/getting-started/intro/): the inverted index, and finding documents that contain your words quickly
- [RFC 5426](https://www.rfc-editor.org/rfc/rfc5426.html): transmission of syslog over UDP, congestion control and managed-network restrictions (§4.3)
- [rsyslog: queues](https://docs.rsyslog.com/doc/concepts/queues.html): memory, disk and disk-assisted queues, watermarks and shutdown behavior
- [Loki: labels](https://grafana.com/docs/loki/latest/get-started/labels/): streams, and why few labels
- [Loki: label best practices](https://grafana.com/docs/loki/latest/get-started/labels/bp-labels/): bounded values, active streams
- [Loki: retention](https://grafana.com/docs/loki/latest/operations/storage/retention/): the compactor and `retention_period`
- [Loki: configuration](https://grafana.com/docs/loki/latest/configure/): per-stream rate limits, label limits
- [Loki configuration](https://grafana.com/docs/loki/latest/configure/): chunk sizes, idle period and age, `max_label_names_per_series`, `allow_structured_metadata`
- [Loki architecture](https://grafana.com/docs/loki/latest/get-started/architecture/): the index, chunks and blocks, TSDB
- [Promtail](https://grafana.com/docs/loki/latest/send-data/promtail/): end of life, March 2, 2026, and the move to Alloy
- [Grafana Alloy: introduction](https://grafana.com/docs/alloy/latest/introduction/) and [`loki.source.syslog`](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.syslog/): the labs' shipper and its syslog listener
- [Grafana Alloy: migrate from Promtail](https://grafana.com/docs/alloy/latest/set-up/migrate/from-promtail/): `alloy convert --source-format=promtail`, best-effort
- [Loki 3.0 upgrade notes](https://grafana.com/docs/loki/latest/setup/upgrade/): the `service_name` label and `unknown_service`
- [Loki 3.0 release notes](https://grafana.com/docs/loki/latest/release-notes/v3-0/): structured metadata on by default, OTLP
- [Loki: structured metadata](https://grafana.com/docs/loki/latest/get-started/labels/structured-metadata/) and [OpenTelemetry ingestion](https://grafana.com/docs/loki/latest/send-data/otel/)
