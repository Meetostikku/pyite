# Watching devices: syslog and SNMP

## Before you start

<!-- only: srl -->
- `services-device-management`: a router can be managed in the `default` network instance, and log
  timestamps are only as good as the clock.
<!-- /only -->
<!-- only: frr -->
- `services-device-management-frr`: a router's management plane is a set of ordinary Linux programs,
  and log timestamps are only as good as the clock.
<!-- /only -->
- From the Basics module: the User Datagram Protocol (UDP) sends datagrams to a port, with no
  connection and no retransmission.

## Scenario

Last month a link to the office failed at 2 a.m. and nobody knew until staff arrived at 8. The
router had written the failure into its own log, where nobody was looking. You'll fix that: `r1`
will send its log messages to a central server, answer questions about its counters, and report
a failed link the moment it happens.

<!-- only: srl -->
`r1` is an SR Linux router. `nms` is the Network Management System (NMS): a small syslog receiver
and net-snmp's tools and trap receiver. `pc1` is a user in the office.
<!-- /only -->
<!-- only: frr -->
`r1` is a Linux router running FRR. Its monitoring is the standard Linux kit, as on Cumulus Linux
([NVIDIA](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux/Monitoring-and-Troubleshooting/Simple-Network-Management-Protocol-SNMP/)). The system logger `syslogd` collects every program's messages (FRR's included) and
forwards them. net-snmp's agent `snmpd` answers Simple Network Management Protocol (SNMP)
questions. `nms` is the Network Management System (NMS): a small syslog receiver and net-snmp's
tools and trap receiver. `pc1` is a user in the office.
<!-- /only -->

| Node | Role | Interfaces |
|---|---|---|
| `pc1` | office user | eth1 `192.168.1.10/24`, gateway `.1` |
<!-- only: srl -->
| `r1` | the router you watch (SR Linux) | e1-1 `192.168.1.1/24` → pc1; e1-2 `192.168.2.1/24` → nms |
| `nms` | log server (udp 514) and Simple Network Management Protocol (SNMP) manager and trap receiver (udp 162) | eth1 `192.168.2.10/24` |
<!-- /only -->
<!-- only: frr -->
| `r1` | the router you watch (FRR on Linux) | eth1 `192.168.1.1/24` → pc1; eth2 `192.168.2.1/24` → nms |
| `nms` | log server (udp 514) and SNMP manager and trap receiver (udp 162) | eth1 `192.168.2.10/24` |
<!-- /only -->

The test secrets in this lab: SNMP communities `lab-ro` and `lab-trap`, and the SNMPv3 user `mon`
with passwords `mon-auth-pass` and `mon-priv-pass`.

## Concepts for this lab

This section covers what the Parts use. `services-reading-management-plane` goes deeper into
syslog, SNMP and how they compare with streaming telemetry.

### Two ways to know what a router is doing

There are two ways to find out what's happening on five hundred routers, and you use
both:

| | **Push**: the router tells you | **Pull**: you ask the router |
|---|---|---|
| What | events: "link down", "login failed" | numbers: counters, states, tables |
| Protocols here | syslog, SNMP traps | SNMP Get, GetNext |
| When it arrives | the moment it happens | when the manager next polls |
| If a packet is lost | the event is gone | the next poll gets the current value anyway |

(An SNMP **trap** is a message the router sends unasked when something happens; Part 3 sets one up.)

Both run over the User Datagram Protocol (UDP), with no connection. That's cheap, and fine while
the network is healthy. The catch: a healthy network is exactly when you need them least.

### Syslog: one line per event

**Syslog** sends each log message as one UDP datagram to port 514, with no reply and no retry. The
standard is Request for Comments (RFC) 5426. The receiver doesn't acknowledge anything, so the
sender never knows whether anyone heard.

The message starts with a **priority value (PRI)** that packs two numbers into one:
`PRI = facility × 8 + severity` (RFC 5424 §6.2.1). To unpack it, divide by 8. The whole part is the
facility and the remainder is the severity. `<181>` is 22 remainder 5: `local6`, notice. Part 1
takes a real message apart.

The eight severities, most severe first: `0` emergency, `1` alert, `2` critical, `3` error,
<!-- only: srl -->
`4` warning (a link going down on `r1`), `5` notice (the link coming back), `6` informational (a
neighbor discovered, or a command typed at `r1`'s command line: `<182>`), `7` debug (detailed
traces for developers, normally switched off).
<!-- /only -->
<!-- only: frr -->
`4` warning (a disk filling up), `5` notice (a service started), `6` informational (a routine
event, such as a neighbor coming up), `7` debug (detailed traces for developers, normally
switched off).
<!-- /only -->

A filter "informational and above" means numbers **0 to 6**. Lower numbers are more severe, which
trips everyone up once.

### SNMP: managers, agents and a tree of numbers

In SNMP the monitoring server is the **manager**, and each router runs an **agent** (RFC 3411). The
agent answers on UDP port 161 and sends traps to the manager's port 162.

SNMP's designers kept the agent's job small on purpose (see Background).
The operations below are that small set.

Every value the agent can give has an **Object Identifier (OID)**: a path of numbers through one
worldwide tree. A **Management Information Base (MIB)** defines a branch of it. A single value ends
in `.0`. A row of a table ends in its index, such as the interface number `ifIndex`. Part 2 shows
how a name like `sysName.0` maps onto the tree.

The manager uses a handful of operations (RFC 3416):

| Operation | Who sends it | What it does |
|---|---|---|
| GetRequest | manager | read the named OIDs |
| GetNextRequest | manager | read the next OID after the one named: repeated, it **walks** a branch |
| GetBulkRequest | manager | many GetNexts in one request (version 2c and 3) |
| Response | agent | the values, or an error |
| SNMPv2-Trap | agent | an event, unasked, no reply |
| InformRequest | agent | an event that the manager must acknowledge |
| Report | agent | in version 3: discovery, or why a request was refused |

A trap always begins with two values: `sysUpTime.0` (when, in the agent's uptime, in hundredths of
a second) and `snmpTrapOID.0` (which event). The rest identify what it's about.

<!-- only: srl -->
```show
title: Polling versus a trap
text: "Simulated. The manager polls once a minute; a failure in between is only seen at the next poll, unless the agent sends a trap."
simulate:
  - caption: "The manager, nms, polls r1's agent on UDP port 161 for the status of ethernet-1/1 (ifIndex 16382). The agent answers: up."
    send:
      - {from: nms, to: r1, label: "GetRequest ifOperStatus", color: "#1c7ed6", pdu: {proto: SNMP GetRequest, Source IP: "192.168.2.10", Destination IP: "192.168.2.1", Dst port: UDP 161, OID: ifOperStatus.16382}, tag: [OID]}
      - {from: r1, to: nms, label: "Response: up", color: "#2b8a3e", at: 0.8, pdu: {proto: SNMP Response, OID: ifOperStatus.16382, Value: up(1)}, tag: [Value]}
  - caption: "Half a minute later the pc1–r1 link fails. Without traps, nms won't find out until its next poll. With traps, r1's agent sends a linkDown to nms's UDP port 162 at once, unasked."
    links: {r1:e1-1: down}
    ports: {r1:e1-1: {text: down, tone: bad}}
    send:
      - {from: r1, to: nms, label: "Trap: linkDown, ifIndex 16382", color: "#c92a2a", pdu: {proto: SNMPv2-Trap, Dst port: UDP 162, sysUpTime.0: "(7100) 0:01:11", snmpTrapOID.0: IF-MIB::linkDown, ifIndex: "16382"}, tag: [snmpTrapOID.0, ifIndex]}
  - caption: "The next poll confirms it: down. Polling would have reported the failure up to a minute late; the trap reported it in about a second."
    send:
      - {from: nms, to: r1, label: "next GetRequest", color: "#1c7ed6"}
      - {from: r1, to: nms, label: "Response: down", color: "#2b8a3e", at: 0.8, pdu: {proto: SNMP Response, OID: ifOperStatus.16382, Value: down(2)}, tag: [Value]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Polling versus a trap
text: "Simulated. The manager polls once a minute; a failure in between is only seen at the next poll, unless the agent sends a trap."
simulate:
  - caption: "The manager, nms, polls r1's agent on UDP port 161 for the status of eth1 (ifIndex 16351). The agent answers: up."
    send:
      - {from: nms, to: r1, label: "GetRequest ifOperStatus", color: "#1c7ed6", pdu: {proto: SNMP GetRequest, Source IP: "192.168.2.10", Destination IP: "192.168.2.1", Dst port: UDP 161, OID: ifOperStatus.16351}, tag: [OID]}
      - {from: r1, to: nms, label: "Response: up", color: "#2b8a3e", at: 0.8, pdu: {proto: SNMP Response, OID: ifOperStatus.16351, Value: up(1)}, tag: [Value]}
  - caption: "Half a minute later the pc1–r1 link fails. Without traps, nms won't find out until its next poll. With traps, r1's agent sends a linkDown to nms's UDP port 162, unasked."
    links: {r1:eth1: down}
    ports: {r1:eth1: {text: down, tone: bad}}
    send:
      - {from: r1, to: nms, label: "Trap: linkDown, ifIndex 16351", color: "#c92a2a", pdu: {proto: SNMPv2-Trap, Dst port: UDP 162, snmpTrapOID.0: IF-MIB::linkDown, ifIndex: "16351"}, tag: [snmpTrapOID.0, ifIndex]}
  - caption: "The next poll confirms it: down. Polling alone would have reported the failure up to a minute late."
    send:
      - {from: nms, to: r1, label: "next GetRequest", color: "#1c7ed6"}
      - {from: r1, to: nms, label: "Response: down", color: "#2b8a3e", at: 0.8, pdu: {proto: SNMP Response, OID: ifOperStatus.16351, Value: down(2)}, tag: [Value]}
```
<!-- /only -->

### Counters, and turning them into a graph

Most of what an NMS draws comes from **counters**: numbers that only go up, such as
`ifHCInOctets`, bytes received on an interface. A counter alone means nothing. The rate is the
difference between two polls divided by the time between them. The `HC` ("high capacity") counters
are 64 bits wide. The old 32-bit ones wrap round to zero after 4,294,967,295 bytes, which a
10 Gbit/s link fills in under four seconds.

<details class="deeper"><summary>Going deeper: counter arithmetic, wraps and resets</summary>

**A worked rate.** At 10:00:00 the NMS reads `ifHCInOctets` = 81,920,334; at 10:01:00 it reads
89,420,334. The difference is 7,500,000 bytes in 60 seconds: 125,000 bytes per second, or
1 Mbit/s (× 8 bits). Graphs of "interface utilization" divide that by the interface speed
(`ifHighSpeed`, in Mbit/s).

**Wraps.** A counter that reaches its maximum starts again at 0. A poller that sees a smaller value
than last time assumes one wrap and adds 2^32 (or 2^64).

That's right only if the counter wrapped
*once*. A 32-bit byte counter on a busy 10 Gbit/s link wraps several times a minute, and no
arithmetic can recover how many. That's why the Interfaces MIB (RFC 2863 §3.1.6) says interfaces
faster than 20 Mbit/s must offer 64-bit byte counters. At a full 10 Gbit/s, a 64-bit byte counter
wraps after 2^64 × 8 ÷ 10^10 seconds, about 470 years.

**Resets.** A counter also returns to 0 when the agent or the interface restarts. A poller that
treats that as a wrap draws a huge false spike. The guard is to read `sysUpTime` with every poll
(it goes backwards on a restart) or `ifCounterDiscontinuityTime` (it changes when an interface's
counters were reset).

**Types matter.** SNMP marks each value's type. `Counter32` and `Counter64` only go up and are
meaningless alone. `Gauge32` (such as `ifHighSpeed`) is a current level you can graph directly.
`TimeTicks` counts hundredths of a second.

</details>

### Three versions, three kinds of protection

| Version | Who may ask | Protection |
|---|---|---|
| SNMPv1, v2c | anyone who knows the **community** string | none: the community is in clear text in every packet |
| SNMPv3, `authNoPriv` | a named user with an authentication key | each packet signed, replays refused |
| SNMPv3, `authPriv` | the same | signed and encrypted |

SNMPv3's **User-based Security Model (USM)** (RFC 3414) also adds discovery. Before the first real
request, the manager sends an empty one. The agent answers with a **Report** carrying its engine
ID. The manager then learns its boot count and clock, and every later authenticated message must match them (RFC 3414 §4). Part 4 sets it up.

## Part 1 — Syslog: every message, one place

### The problem

Every router keeps a log: interfaces going up and down, logins, protocol neighbors lost. On one
router you can read it. On five hundred you can't, and the log you need is on the router that just
crashed. The answer is old and simple: send a copy of every message, as it's written, to a server
that keeps them all.

**Syslog** is that copy. Each message is one UDP packet to port 514, with no reply and no retry
(RFC 5426). It's like a ship's radio operator reading
out each event as it happens: cheap and instant, but if nobody's listening, or the message is lost
in noise, it's gone.

<!-- only: srl -->
Syslog has an older format, RFC 3164, and the newer one this lab's router sends, RFC 5424. Both start
with the same PRI, so the arithmetic above works for both (RFC 5424, Appendix A.1; see Background).
<!-- /only -->
<!-- only: frr -->
This lab's router sends the older of syslog's two formats, RFC 3164; the newer one is RFC 5424. Both
start with the same PRI, so the arithmetic above works for both (RFC 5424, Appendix A.1; see
Background).

### Two programs, one pipe

On a Linux router, logging is two jobs done by two programs:

1. **Each program writes its messages to the local logger.** FRR's daemons (`zebra`, `bgpd`,
   `ospfd` and the rest) can write to a file, to the screen, or to syslog. You choose with FRR's
   `log syslog <level>` and `log facility <name>` commands.
2. **The system logger, `syslogd`, collects every program's messages** from the local socket
   `/dev/log`, writes them to `/var/log/messages`, and, if told to, forwards each one to a remote
   server. On `r1` that's BusyBox's small `syslogd`; Cumulus Linux uses `rsyslog` ([NVIDIA](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-513/Monitoring-and-Troubleshooting/Syslog/)), which
   does the same job with more filters.

```mermaid
flowchart LR
  Z["zebra, bgpd, … (FRR)<br/>log syslog informational"] --> D["/dev/log"]
  O["other programs<br/>(sshd, logger, …)"] --> D
  D --> S["syslogd"]
  S --> F["/var/log/messages<br/>(on r1)"]
  S -->|"udp 514"| N["nms<br/>/var/log/remote.log"]
```

Both steps matter. If FRR doesn't log to syslog, `syslogd` has nothing of FRR's to forward. If
`syslogd` doesn't forward, every message stays on `r1`.

```show
title: From zebra to nms
text: "Inside r1: FRR's daemons and other programs write to the local logger, and syslogd forwards a copy."
simplifies: "r1's programs are drawn as separate boxes; really they're processes on one machine, talking through the /dev/log socket."
stage:
  nodes:
    zebra: {at: [40, 40], kind: host, label: zebra (FRR)}
    logger: {at: [40, 220], kind: host, label: logger / sshd}
    sysl: {at: [280, 130], kind: switch, label: syslogd on r1}
    nms: {at: [520, 130], kind: host, label: nms 192.168.2.10}
  links: [{zebra-sysl: /dev/log}, {logger-sysl: /dev/log}, {sysl-nms: udp 514}]
simulate:
  - caption: "logger writes a local6.notice message to /dev/log. syslogd keeps a copy in /var/log/messages (-L) and forwards one to nms (-R)."
    send:
      - {from: logger, to: sysl, label: "local6.notice", color: "#1c7ed6"}
      - path: [sysl, nms]
        label: "<181>"
        color: "#1c7ed6"
        at: 0.8
        pdu: {proto: Syslog (RFC 3164), Dest port: "514", PRI: "<181>", Tag: "root:", Message: "r1: remote logging to nms is on"}
        tag: [PRI, Tag]
  - caption: "zebra writes only if FRR's log syslog level allows it. At informational, a debug message is never written, so syslogd has nothing to forward."
    send:
      - {from: zebra, to: sysl, label: "debug", color: "#c92a2a", drop: "log syslog informational"}
  - caption: "If syslogd ran without -R, every message would stop here, in r1's own file. Both steps must be on."
    ports: {sysl:nms: {text: needs -R, tone: warn}}
```
<!-- /only -->

### What a message says

A message starts with a number in angle brackets, the **PRI**. It packs two things into one
number: PRI = facility × 8 + severity (RFC 5424 §6.2.1).

<!-- only: srl -->
- The **facility** says which part of the system wrote it: `auth` (4) for logins, `local0` to
  `local7` (16 to 23) for whatever the vendor chooses. SR Linux writes its own subsystems as
  `local6`.
- The **severity** says how bad it is, from 0 (emergency) to 7 (debug).

| Severity | Name | An example you'll see |
|---|---|---|
| 4 | warning | `Interface ethernet-1/1 is now down` |
| 5 | notice | `Interface ethernet-1/1 is now up` |
| 6 | informational | `LLDP remote peer added on interface ethernet-1/1` |
<!-- /only -->
<!-- only: frr -->
- The **facility** says which part of the system wrote it: `auth` (4) for logins, `user` (1) for
  ordinary programs, `local0` to `local7` (16 to 23) for whatever the owner chooses. You'll put FRR
  on `local6`, so a server can sort routing messages from everything else.
- The **severity** says how bad it is, from 0 (emergency) to 7 (debug). Each program chooses the
  severity of each message it writes.
<!-- /only -->

Severities 0 to 3 (emergency, alert, critical, error) are the ones that page someone at night.
A filter like "informational and above" means severities 0 to 6: everything except debug.

<!-- only: srl -->
```show
title: Which messages leave r1
text: "Simulated, after Task 1. r1 writes three messages; the remote-server filter, informational and above, decides which are copied to nms."
tables:
  "r1: log":
    columns: [PRI, severity, sent to nms]
    rows: []
simulate:
  - caption: "An interface goes down: facility local6 (22), severity warning (4). PRI = 22 × 8 + 4 = 180. 4 is at or above informational, so a copy goes to UDP port 514 on nms."
    send:
      - path: [r1, nms]
        label: "<180> now down"
        color: "#1c7ed6"
        pdu: {proto: Syslog (RFC 5424), Source IP: 192.168.2.1, Destination IP: 192.168.2.10, Dest port: "514", PRI: "<180>", Message: Interface ethernet-1/1 is now down}
        tag: [PRI, Dest port]
    tables: {"r1: log": {set: [["<180>", "4 warning", "yes"]]}}
  - caption: "An LLDP neighbor is added: local6, informational (6). PRI 182. Still within 0 to 6, so it's sent."
    send:
      - path: [r1, nms]
        label: "<182> LLDP peer added"
        color: "#1c7ed6"
        pdu: {proto: Syslog (RFC 5424), PRI: "<182>", Facility: 22 (local6), Severity: 6 (info)}
        tag: [PRI]
    tables: {"r1: log": {set: [["<182>", "6 informational", "yes"]]}}
  - caption: "A debug line (severity 7, PRI 183) stays in r1's local log: the filter stops below informational."
    tables: {"r1: log": {set: [["<183>", "7 debug", "no, filtered"]]}}
  - caption: "nms never answers. If one of those UDP packets were lost, neither side would know."
```

```show
title: What reached nms, by priority code (PRI)
text: "After Task 1 and one cable pull: every priority code (PRI) that arrived in nms's /var/log/remote.log, counted with grep and uniq -c."
simplifies: "Counts are from one run a few minutes long; most of the <180> lines are the sr_grpc_server warning that repeats every second."
scene:
  type: table
  from: "services-logging-snmp, SR Linux 25.10 to nms; grep -oE '<[0-9]+>' | uniq -c"
tables:
  "r1: what it sends to nms":
    columns: [source (facility), lowest level sent]
    rows:
      - [local6, match-above informational]
      - [auth, match-above informational]
  "nms: priority codes received":
    columns: [code (PRI), "facility × 8 + severity", meaning, lines]
    rows: []
simulate:
  - caption: "r1 copies local6 and auth messages to nms if they are informational (6) or more severe."
    mark: {"r1: what it sends to nms": {local6: info}}
  - caption: "<180>: 22 × 8 + 4, local6 warning. 85 lines, from the cable pull and the gRPC server's repeating warning."
    tables: {"nms: priority codes received": {set: [["<180>", "22 × 8 + 4", "local6, warning", "85"]]}}
  - caption: "<181>: local6 notice, the up messages. <182>: local6 informational, such as the LLDP peer lines."
    tables: {"nms: priority codes received": {set: [["<181>", "22 × 8 + 5", "local6, notice", "12"], ["<182>", "22 × 8 + 6", "local6, informational", "22"]]}}
  - caption: "No <183> (local6 debug) arrived at all: the filter stops below informational, so debug lines stay on r1."
    tables: {"nms: priority codes received": {set: [["<183>", "22 × 8 + 7", "local6, debug", "0"]]}}
    mark: {"nms: priority codes received": {"<183>": muted}}
```

A syslog message is a line of text, not fixed-size fields: each part is separated by a space, and
`-` stands for "nothing here". One message from `r1`, taken apart (RFC 5424 §6):
<!-- /only -->
<!-- only: frr -->
BusyBox `syslogd` forwards in the older Berkeley Software Distribution (BSD) format (RFC 3164): a
line of text, each part separated by a space. One message from `r1`, taken apart:
<!-- /only -->

| Part | In this message | Meaning |
|---|---|---|
<!-- only: srl -->
| priority | `<180>` | facility × 8 + severity: 22 × 8 + 4 |
| version | `1` | the RFC 5424 format |
| timestamp | `2026-11-30T20:30:15.898847+00:00` | date, time to the microsecond, time zone |
| host name | `r1` | who sent it |
| app name | `sr_net_inst_mgr` | which program |
| process and message IDs | `-` `-` | process and message type, not given |
| structured data | `-` | optional `[name key="value"]` blocks, none here |
| message | `netinst\|2796\|…\|W: …` | the text, in SR Linux's own layout |
<!-- /only -->
<!-- only: frr -->
| priority | `<181>` | facility × 8 + severity: 22 × 8 + 5 |
| timestamp | `Dec  1 02:47:27` | month, day and time; no year, no time zone, no fractions of a second |
| tag | `root:` | who wrote it: a program name and often its process ID, such as `zebra[42]:` |
| message | `r1: remote logging to nms is on` | the text |

There's no host name in it: BusyBox leaves it out when it forwards. `nms` knows the sender only
from the packet's source address, which its receiver writes before each line (`from 192.168.2.1`).

```mermaid
block-beta
  columns 4
  P["#60;181#62;<br/>priority: facility 22 × 8 + severity 5"] T["Dec  1 02:47:27<br/>timestamp: no year or time zone"] G["root:<br/>tag: who wrote it"] M["r1: remote logging to nms is on<br/>message: the text"]
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: the two syslog formats</summary>

<!-- only: srl -->
The older Berkeley Software Distribution (BSD) format (RFC 3164) is
`<PRI>Mmm dd hh:mm:ss host tag: text`, with no year and no time zone. RFC 5424 adds a version number, a full timestamp with time zone and fractions of a second,
and optional structured data in square brackets (`-` means none). SR Linux sends RFC 5424.
<!-- /only -->
<!-- only: frr -->
The BSD format (RFC 3164) is `<PRI>Mmm dd hh:mm:ss host tag: text`, with no year and no time zone.
Many senders, BusyBox among them, leave out the host too. RFC 5424 adds:

- a version number;
- a full timestamp with time zone and fractions of a second;
- the host name, and the program and process as separate fields;
- optional structured data in square brackets.

`rsyslog` can send RFC 5424 when you ask it to.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: losing log messages, and noticing</summary>

Over UDP, a syslog message is lost without a trace when a queue overflows, a link drops, or the
server is busy. Three things help:

- **Sequence numbers.** RFC 5424 defines a structured-data element `[meta sequenceId="1234"]`
  that counts messages from 1 upward. A gap at the server proves loss. Not every sender includes it.
- **A reliable transport.** Syslog over the Transmission Control Protocol, TCP (RFC 6587), or over
  Transport Layer Security, TLS (RFC 5425, port 6514), gets an
  acknowledgment for every byte. The new risk: if the server stops reading, the sender's buffer
  fills, and it must either drop messages or block the program that's logging. A sender can keep a
  disk queue.
- **Two servers.** Where a device can send every message to two destinations, one lost copy isn't the only copy.

Rate is the other problem. One flapping interface can flood a log. A device can limit
its own output, and a log server can keep counts per host and program so a sudden burst stands out
instead of hiding everything else.

</details>

<!-- only: srl -->
```show
title: Log messages leaving r1
text: "Live on r1 e1-2, after Task 1. One packet per message, all one way: nms never answers."
live:
  link: r1:e1-2
  filter: udp port 514
  label: syslog
```
<!-- /only -->
<!-- only: frr -->
```show
title: Log messages leaving r1
text: "Live on r1 eth2, after Task 1. One packet per message, all one way: nms never answers."
live:
  link: r1:eth2
  filter: udp port 514
  label: syslog
```
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `r1`, send log messages to `192.168.2.10` over UDP port 514, through the `default`
network instance: facility `local6` and facility `auth`, severity informational and above.
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `r1`, send every log message to `192.168.2.10` over UDP port 514, and have FRR log
to syslog at severity informational and above, with facility `local6`.
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / system logging network-instance default
set / system logging remote-server 192.168.2.10 transport udp
set / system logging remote-server 192.168.2.10 remote-port 514
set / system logging remote-server 192.168.2.10 facility local6 priority match-above informational
set / system logging remote-server 192.168.2.10 facility auth priority match-above informational
commit now
```
<!-- /only -->
<!-- only: frr -->
First the system logger. BusyBox `syslogd` takes its settings on the command line, so stop it and
start it again with `-R` (remote server) and `-L` (keep a local copy too):
<!-- /only -->

<!-- only: srl -->
```vendors
junos:
  cmd: set system syslog host 192.168.2.10 any info
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/network-mgmt/topics/topic-map/system-logging-on-a-single-chassis-system.html
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
pkill -x syslogd; while pgrep -x syslogd >/dev/null; do sleep 0.2; done
syslogd -L -R 192.168.2.10:514 -O /var/log/messages
```
<!-- /only -->

<!-- only: srl -->
Read what arrives, or press **nms: the last log messages** in **Tests**:
<!-- /only -->
<!-- only: frr -->
Restart `syslogd` **before** you change FRR's logging: a program that was already writing to the
old `syslogd` keeps its old connection, and its messages go nowhere until it reconnects. Then
FRR:

```on:r1
configure terminal
log syslog informational
log facility local6
end
show logging
```

```vendors
junos:
  cmd: set system syslog host 192.168.2.10 any info
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/network-mgmt/topics/topic-map/system-logging-on-a-single-chassis-system.html
ios-xe:
  cmd: |
    logging host 192.168.2.10
    logging trap informational
    logging facility local6
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-1/configuration_guide/sys_mgmt/b_171_sys_mgmt_9300_cg/configuring_system_message_logs.html
```

`show logging` lists each FRR daemon with `Syslog logging: level informational, facility local6`.
Send a test message with the standard `logger` tool, then read what arrived, or press **nms: the
last log messages** in **Tests**:

```bash on:r1
logger -p local6.notice "r1: remote logging to nms is on"
```
<!-- /only -->

```bash on:nms
tail -n 5 /var/log/remote.log
```

<!-- only: srl -->
```text
02:49:57 from 192.168.2.1: <182>1 2026-11-30T02:49:57.754857+00:00 r1 sr_cli - - -  debug|7253|7253|00003|I: common    |root|15|srl running / | info from state / system logging remote-server *
02:49:57 from 192.168.2.1: <181>1 2026-11-30T02:49:57.760681+00:00 r1 sr_aaa_mgr - - -  aaa|2632|3619|00024|N: Closed session 15 for user root from host <empty> in network-instance <base>
```
<!-- /only -->
<!-- only: frr -->
```text
02:47:27 from 192.168.2.1: <181>Dec  1 02:47:27 root: r1: remote logging to nms is on
```
<!-- /only -->

<!-- only: srl -->
**Predict:** you're about to pull the pc1–r1 cable. How many messages will one pull write at
`nms`, and why more than one?
<!-- /only -->
<!-- only: frr -->
`<181>` is 22 × 8 + 5: `local6`, notice, the facility and severity you asked `logger` for.

**Predict:** you're about to pull the pc1–r1 cable. What will arrive at `nms`?
<!-- /only -->

Pull it, wait five seconds, and put it back. Right-click the link on the topology, or:

<!-- only: srl -->
```console
labctl link services-logging-snmp pc1:eth1 down
labctl link services-logging-snmp pc1:eth1 up
```
<!-- /only -->
<!-- only: frr -->
```console
labctl link services-logging-snmp-frr pc1:eth1 down
labctl link services-logging-snmp-frr pc1:eth1 up
```
<!-- /only -->

<!-- only: srl -->
```bash on:nms
grep -E "now (down|up)" /var/log/remote.log | tail -n 6
```
<!-- /only -->
<!-- only: frr -->
```bash on:nms
tail -n 5 /var/log/remote.log
```
<!-- /only -->

### What happened

<!-- only: srl -->
The down message arrived as `<180>`: 180 = 22 × 8 + 4, so facility 22 (`local6`) and severity 4
(warning). The up message is `<181>`, a notice: good news is less urgent than bad. The `1` after the
PRI is the RFC 5424 version. Then come a timestamp with microseconds and time zone, the host name
`r1`, and the program that wrote it, `sr_chassis_mgr`.
<!-- /only -->
<!-- only: frr -->
Nothing new arrived. The link went down and up, and `zebra`, FRR's interface manager, noticed
both. But FRR writes interface changes only as **debug** messages, and only when you switch that
debug on. Your filter, informational and above, drops severity 7.
<!-- /only -->

<!-- only: srl -->
One cable pull wrote three messages, one per layer (interface, subinterface, network instance).
A fourth came from Link Layer Discovery Protocol (LLDP) losing its neighbor.
<!-- /only -->
<!-- only: frr -->
Other routers decide differently: SR Linux writes a link going down as a warning
(severity 4) without being asked, and Cisco's Internetwork Operating System (IOS) logs %LINK-3-UPDOWN at severity 3
([Cisco](https://www.cisco.com/c/en/us/support/docs/optical/synchronous-optical-network-sonet/16152-posupdown-16152.html)). Which events a device logs, and at what severity, is the
vendor's choice. Check before you build alarms on syslog.
<!-- /only -->

<!-- only: srl -->
You'll also see a warning from `sr_grpc_server` every second. That's real-world noise: central
logging only helps if someone filters it, by severity, by program, or by text.
<!-- /only -->
<!-- only: frr -->
Turn the debug on, let severity 7 through, and pull the cable again:
<!-- /only -->

<!-- only: srl -->
```show
title: One cable pull, four messages
text: "Simulated. The pc1–r1 cable fails; each layer that notices writes its own line."
simulate:
  - caption: "The cable fails at r1's e1-1."
    links: {"r1:e1-1": down}
  - caption: "The interface, the subinterface and the network instance each log the event: three warnings, PRI 180, from two programs: sr_chassis_mgr for the interface and subinterface, sr_net_inst_mgr for the network instance."
    send:
      - {path: [r1, nms], label: "<180> ethernet-1/1 down", color: "#1c7ed6"}
      - {path: [r1, nms], label: "<180> ethernet-1/1.0 down", color: "#1c7ed6", at: 0.4}
      - {path: [r1, nms], label: "<180> netinst: if down", color: "#1c7ed6", at: 0.8}
  - caption: "LLDP loses its neighbor and logs a fourth line. When the cable comes back, the up messages arrive as <181>, notices."
    links: {"r1:e1-1": up}
    send:
      - {path: [r1, nms], label: "LLDP peer removed", color: "#1c7ed6"}
      - path: [r1, nms]
        label: "<181> now up"
        color: "#2b8a3e"
        at: 0.6
        pdu: {proto: Syslog (RFC 5424), PRI: "<181>", Facility: 22 (local6), Severity: 5 (notice), App: sr_chassis_mgr}
        tag: [PRI, Severity]
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
log syslog debugging
end
debug zebra events
```
<!-- /only -->

<!-- only: srl -->
```show
title: The cable pull in nms's log
text: "grep for the down, up and LLDP lines in nms's /var/log/remote.log, after one pull of the pc1–r1 cable."
simplifies: "Each line is cut to its PRI, program and message; the receive time, r1's address, the RFC 5424 timestamp and SR Linux's own prefix are left out, and long messages end with …"
scene:
  type: terminal
  host: "root@nms"
  prompt: "#"
  from: "services-logging-snmp, SR Linux 25.10 to rsyslog on nms, labctl link pc1:eth1 down/up"
simulate:
  - caption: "The cable fails at 19:12:34. Three warnings in the same millisecond: the interface, the subinterface and the network instance, from two programs."
    run:
      cmd: grep -E "now (down|up)|LLDP" /var/log/remote.log | tail -n 8
      out: |
        <180> sr_chassis_mgr  W: Interface ethernet-1/1 is now down for reason: lower-layer-down
        <180> sr_chassis_mgr  W: The subinterface ethernet-1/1.0 is now down for reason: port-down
        <180> sr_net_inst_mgr W: The interface ethernet-1/1.0 in network-instance default is now down …
      hl: {"is now down for reason: lower-layer-down": bad}
  - caption: "The fourth line is LLDP losing its neighbor: informational, <182>."
    run:
      out: |
        <182> sr_lldp_mgr     I: LLDP remote peer removed on interface ethernet-1/1: System pc1 …
      hl: {"LLDP remote peer removed": warn}
  - caption: "Nine seconds later the cable is back: the same three layers say 'now up' as notices, <181>, and LLDP finds pc1 again."
    run:
      out: |
        <181> sr_chassis_mgr  N: Interface ethernet-1/1 is now up
        <181> sr_chassis_mgr  N: The subinterface ethernet-1/1.0 is now up
        <181> sr_net_inst_mgr N: The interface ethernet-1/1.0 in network-instance default is now up
        <182> sr_lldp_mgr     I: LLDP remote peer added on interface ethernet-1/1: System pc1 …
      hl: {"<181>": ok}
```
<!-- /only -->
<!-- only: frr -->
```bash on:nms
grep -E "ZEBRA_INTERFACE_(UP|DOWN)" /var/log/remote.log
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "The up message arrived as <181>. What does that number say?"
choices:
  - text: "Facility 22 (local6), severity 5 (notice)"
    correct: true
    why: "181 = 22 × 8 + 5. Good news is less urgent than bad: the down message was 4, a warning."
  - text: "Facility 18, severity 1 (alert)"
    why: "That reads the digits. PRI is facility × 8 + severity, so divide by 8."
  - text: "Severity 181, very low priority"
    why: "Severity only goes from 0 to 7; PRI packs facility and severity together."
```
<!-- /only -->
<!-- only: frr -->
```text
02:50:01 from 192.168.2.1: <183>Dec  1 02:50:01 zebra[42]: [SBFM4-2P25V] MESSAGE: ZEBRA_INTERFACE_DOWN eth1 vrf default(0)
02:50:11 from 192.168.2.1: <183>Dec  1 02:50:11 zebra[42]: [V6YM8-PV4KB] MESSAGE: ZEBRA_INTERFACE_UP eth1 vrf default(0)
```

`<183>` is 22 × 8 + 7: `local6`, debug. The tag is `zebra[42]`, the program and its process ID,
and `[SBFM4-2P25V]` is FRR's unique ID for that message, the same on every FRR router, so a
server can match on it instead of the wording. Now run `wc -l /var/log/remote.log` on `nms`: one
cable pull also sent a burst of other debug lines about the routing table being updated. That's
why debug stays off in production. Put it back:

```on:r1
no debug zebra events
configure terminal
log syslog informational
end
```

The real answer to "tell me when a link fails" is the next two Parts: SNMP watches interface
state as a number, and sends a trap when it changes.

```show
title: A cable pull that logs nothing, then debug
text: "Simulated, after Task 1. The pc1–r1 cable fails twice: first with FRR at informational, then with debug zebra events on."
simulate:
  - caption: "The cable fails at r1's eth1. zebra notices, but FRR writes interface changes only as debug messages, and only when that debug is on. Nothing reaches nms."
    links: {"r1:eth1": down}
  - caption: "The cable returns. With log syslog debugging and debug zebra events, the next pull is written at severity 7."
    links: {"r1:eth1": up}
  - caption: "Pull again: zebra's ZEBRA_INTERFACE_DOWN arrives as <183>, local6 debug, with FRR's message ID. A burst of other debug lines follows, which is why debug stays off in production."
    links: {"r1:eth1": down}
    send:
      - path: [r1, nms]
        label: "<183> INTERFACE_DOWN"
        color: "#1c7ed6"
        pdu: {proto: Syslog (RFC 3164), PRI: "<183>", Severity: 7 (debug), Tag: "zebra[42]:", Msg ID: "[SBFM4-2P25V]", Message: ZEBRA_INTERFACE_DOWN eth1}
        tag: [PRI, Message]
      - {path: [r1, nms], label: "debug burst", color: "#868e96", at: 0.6}
```

```quiz
question: "zebra's message arrived as <183>. What does that number say?"
choices:
  - text: "Facility 22 (local6), severity 7 (debug)"
    correct: true
    why: "183 = 22 × 8 + 7. You set local6 with log facility, and interface changes are debug in FRR."
  - text: "Facility 18, severity 3 (error)"
    why: "That reads the digits. PRI is facility × 8 + severity, so divide by 8."
  - text: "Severity 183, the lowest priority"
    why: "Severity only goes from 0 to 7; PRI packs facility and severity together."
```

```quiz
question: "After Task 1 you pulled the pc1–r1 cable and nothing new arrived at nms. Why?"
choices:
  - text: "FRR writes interface changes only as debug messages, and r1 was logging informational and above"
    correct: true
    why: "Which events a device logs, and at what severity, is the vendor's choice. SR Linux logs the same event as a warning."
  - text: "syslogd wasn't forwarding"
    why: "It was: logger's test message arrived. The message was never written in the first place."
  - text: "nms drops messages about interfaces"
    why: "nms writes everything it receives; nothing was sent."
```
<!-- /only -->

```quiz
question: "nms is down for a minute while r1 sends syslog over UDP. What happens to those messages?"
choices:
  - text: "They're lost for good: syslog over UDP has no reply and no retry"
    correct: true
    why: "Like a radio operator with nobody listening. TCP or TLS transports add reliability."
  - text: "r1 queues them and resends when nms answers"
    why: "Nothing tells r1 that nms is down: it never expects an answer."
  - text: "nms asks r1 for the missing ones later"
    why: "nms doesn't know they existed; there are no sequence numbers to spot a gap."
```
<!-- only: srl -->

```quiz
question: "The remote server filter is local6, informational and above. Which message is NOT sent?"
choices:
  - text: "A local6 debug message, severity 7"
    correct: true
    why: "Informational and above means 0 to 6; debug, 7, stays local."
  - text: "A local6 warning, severity 4"
    why: "4 is more severe than informational (lower number), so it passes."
  - text: "An auth login message at informational"
    why: "Task 1 also sends facility auth at informational and above."
```
<!-- /only -->

## Part 2 — SNMP: asking for numbers

### The problem

Logs tell you what happened. They don't tell you how full a link is, or how fast its error counter
is climbing. For that, a monitoring server asks every router, every minute or so, for its
counters, and draws graphs.

**SNMP** is the protocol for those questions (RFC 3411 §3). The NMS is the **manager**; each router
runs an **agent** on UDP port 161. The manager sends a **GetRequest** naming the values it wants,
and the agent answers with a **Response** (RFC 3416 §4.2).

```show
title: One SNMP question and its answer
text: "Simulated, after Task 2. nms asks r1 for its name."
simulate:
  - caption: "nms, the manager, sends a GetRequest to UDP port 161 on r1, naming the OID it wants and carrying the community."
    send:
      - path: [nms, r1]
        label: "GetRequest sysName.0"
        color: "#1c7ed6"
        pdu: {proto: SNMPv2c GetRequest, Destination IP: 192.168.2.1, Dest port: "161", Community: lab-ro, OID: .1.3.6.1.2.1.1.5.0}
        tag: [Community, OID]
  - caption: "r1's agent knows the community, finds the value and answers with a Response: the same OID and its value."
    send:
      - path: [r1, nms]
        label: "Response: r1"
        color: "#2b8a3e"
        pdu: {proto: SNMPv2c Response, Source port: "161", OID: .1.3.6.1.2.1.1.5.0, Value: "STRING: r1"}
        tag: [Value]
```

### How a value is named

Every value has an address in one worldwide tree, its **OID**. A **MIB** is a document that defines
one branch of that tree: what each value means and its type. For example, `sysName.0` from SNMPv2-MIB (RFC 3418) is:

| Number | 1 | 3 | 6 | 1 | 2 | 1 | 1 | 5 | 0 |
|---|---|---|---|---|---|---|---|---|---|
| Name | iso | org | dod | internet | mgmt | mib-2 | system | sysName | the one instance |

<!-- only: srl -->
A value that exists once ends in `.0`. A table row ends in its index instead. The Interfaces MIB
(IF-MIB, RFC 2863) numbers interfaces by `ifIndex`, so `ifName.16382` is one interface's name.
<!-- /only -->
<!-- only: frr -->
A value that exists once ends in `.0`. A table row ends in its index instead: the Interfaces MIB
(IF-MIB, RFC 2863) numbers interfaces by `ifIndex`, so `ifName.16351` is one interface's name.
<!-- /only -->

A **walk** reads a whole branch. The manager sends **GetNextRequest** ("what comes after this
OID?") again and again until the answers leave the branch. It's like reading a phone book by
asking, each time, "who's the next name after this one?"

<details class="deeper"><summary>Going deeper: how a walk knows where it is, and the interface tables</summary>

OIDs are ordered **lexicographically**, number by number: `1.3.6.1.2.1.2.2.1.2.1` comes before
`1.3.6.1.2.1.2.2.1.2.2`, which comes before `1.3.6.1.2.1.2.2.1.3.1`. GetNext returns the first
OID *after* the one asked, whatever branch it's in. So a walk of a table goes down one column for
every row, then on to the next column. The manager stops when the returned OID no longer starts
with the branch it asked for. When there's nothing after it at all, the agent answers
`endOfMibView`.

**GetBulk** asks for many GetNexts at once: `max-repetitions` 20 returns the next 20 OIDs in one
Response, so a 60-row column is three round trips instead of sixty. A large `max-repetitions` can
make a Response too big for one UDP datagram. The agent then truncates it, and some old agents
answer `tooBig`.

The interface data lives in two tables, both indexed by `ifIndex`:

| Table | OID | Useful columns |
|---|---|---|
| `ifTable` (the original) | `1.3.6.1.2.1.2.2` | `ifDescr`, `ifType`, `ifAdminStatus`, `ifOperStatus`, 32-bit `ifInOctets`, `ifInErrors` |
| `ifXTable` (RFC 2863) | `1.3.6.1.2.1.31.1.1` | `ifName`, 64-bit `ifHCInOctets` and `ifHCOutOctets`, `ifHighSpeed`, `ifAlias` (the description you typed) |

`ifAdminStatus` is what the operator asked for (`1` up, `2` down); `ifOperStatus` is what the
link is doing (`1` up, `2` down, `5` dormant, `7` lowerLayerDown). Admin up with oper down is the
"something broke" combination monitoring systems alarm on.

</details>

### Who may ask: communities

SNMP version 2c (RFC 1901) has one check: the request carries a **community** string, and the
agent answers only if it knows it. An agent that doesn't know the community stays silent: no error,
just a timeout.

The community sits near the front of every message, in the clear. An SNMP message isn't a grid of
fixed-size fields like the headers of earlier labs. It's written in the **Basic Encoding Rules**
(RFC 3417 §8), where every value is a small type-length-value triple:

- one byte for the type: `02` an integer, `04` a string of bytes, `30` a sequence;
- then the length;
- then the value.

A version 2c message is a sequence of three things (RFC 1901 §3): the version, the community, and
the request itself, called a Protocol Data Unit (PDU). This is the `snmpget … sysName.0` you'll send in Task 2:

```figure
type: header
title: An SNMPv2c GetRequest from nms to r1, asking for sysName.0
note: "Message from RFC 1901 §3, PDU from RFC 3416 §3, encoded with the Basic Encoding Rules as RFC 3417 §8 says. Carried in one UDP datagram to port 161."
fields:
  - {name: Message sequence, short: Seq, bytes: var, value: "0x30 + length", about: "type 0x30 (sequence) and the length of everything after it"}
  - {name: version, bytes: 3, value: "1 (v2c)", about: "02 01 01: an integer, 1 byte long, value 1. Version 1 is 0."}
  - {name: community, bytes: 8, value: "lab-ro", highlight: true, about: "04 06 then the six letters: readable by anyone on the path"}
  - {name: PDU type and length, short: PDU, bytes: var, value: "0xa0", about: "0xa0 is GetRequest ([0]); GetNext 0xa1, Response 0xa2, GetBulk 0xa5, SNMPv2-Trap 0xa7"}
  - {name: request-id, bytes: var, about: "chosen by the manager; the Response carries the same number back"}
  - {name: error-status, bytes: 3, value: 0, about: "always 0 in a request; noError(0), tooBig(1), genErr(5) … in a Response"}
  - {name: error-index, bytes: 3, value: 0, about: "in a Response, which variable binding the error is about"}
  - {name: variable-bindings, bytes: var, value: "sysName.0 = NULL", highlight: true, about: "OID and value pairs; a request sends NULL as each value"}
```

The agent answers with the same layout: type `0xa2` (Response), the same request-id, and the
variable bindings filled in with values. The request-id is how `snmpget` matches an answer to its
question. It's also how it spots a duplicate when it has retransmitted after a timeout, since UDP
itself does neither (RFC 3416 §4.1).

The community is checked before the PDU is processed. A receiver whose check fails notes the
failure, may send an `authenticationFailure` trap, and discards the datagram (RFC 1157 §4.1, which
RFC 1901 keeps). That's why a wrong guess gets no answer at all, not an error.

```show
title: A wrong community gets silence
text: "Simulated, after Task 2. Two requests: one with lab-ro, one with a guess."
simulate:
  - caption: "With the community lab-ro, r1 answers."
    send:
      - {path: [nms, r1], label: "GetRequest · lab-ro", color: "#1c7ed6"}
      - {path: [r1, nms], label: "Response", color: "#2b8a3e", at: 0.8}
  - caption: "With a community r1 doesn't know, the agent sends nothing back: no error, no hint. The manager waits and times out."
    send:
      - path: [nms, r1]
        label: "GetRequest · guess"
        color: "#c92a2a"
        drop: "unknown community"
        pdu: {proto: SNMPv2c GetRequest, Community: secret123, OID: sysName.0}
        tag: [Community]
```

<!-- only: srl -->
```show
title: An SNMP get on the wire
text: "Live on r1 e1-2, after Task 2. A GetRequest from nms and a Response from r1, on udp 161."
live:
  link: r1:e1-2
  filter: udp port 161
  label: SNMP
```
<!-- /only -->
<!-- only: frr -->
### r1's agent
<!-- /only -->

<!-- only: srl -->
**Predict:** r1 has interfaces ethernet-1/1 and ethernet-1/2. When you walk `ifName`, which
index numbers do you expect, and how many rows?
<!-- /only -->
<!-- only: frr -->
FRR doesn't answer SNMP itself. On `r1`, net-snmp's agent `snmpd` does, reading
`/etc/snmp/snmpd.conf`. The lab started it with a short file taken from net-snmp's example
configuration; read it:
<!-- /only -->

<!-- only: srl -->
**Task 2.** On `r1`, run the SNMP agent in the `default` network instance and give it a read-only
community `lab-ro`.
<!-- /only -->
<!-- only: frr -->
```bash on:r1
cat /etc/snmp/snmpd.conf
```
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / system snmp access-group lab-ro security-level no-auth-no-priv
set / system snmp access-group lab-ro community-entry ro community lab-ro
set / system snmp network-instance default admin-state enable
commit now
```
<!-- /only -->
<!-- only: frr -->
| Line | What it does |
|---|---|
| `agentAddress udp:127.0.0.1:161` | listen only on the router itself: nobody outside can ask yet |
| `view systemonly included .1.3.6.1.2.1.1` | a **view**: a set of OID branches, here the `system` group (and the host uptime) |
| `rocommunity public default -V systemonly` | community `public`, read-only, from any address, limited to that view |
| `sysLocation`, `sysContact` | two values you can read back over SNMP |
| `iquerySecName`, `rouser internalUser`, `linkUpDownNotifications yes` | the agent's own checks of itself; Part 3 uses them |

`snmpd` reads its file only when it starts, so every change below ends with a restart. The lab
gives you a small helper for that, `snmpd-ctl stop|start|restart`, which waits until the old
process has gone before starting the new one.

```show
title: An SNMP get on the wire
text: "Live on r1 eth2, after Task 2. A GetRequest from nms and a Response from r1, on udp 161."
live:
  link: r1:eth2
  filter: udp port 161
  label: SNMP
```

**Predict:** r1 has interfaces eth1 and eth2. When you walk `ifName`, which index numbers do you
expect, and how many rows?

**Task 2.** On `r1`, have `snmpd` listen on `192.168.2.1` as well as `127.0.0.1`, and give it a
read-only community `lab-ro` that only the operations network `192.168.2.0/24` may use.

```bash on:r1
sed -i 's|^agentAddress.*|agentAddress  udp:127.0.0.1:161,udp:192.168.2.1:161|' /etc/snmp/snmpd.conf
echo 'rocommunity lab-ro 192.168.2.0/24' >> /etc/snmp/snmpd.conf
snmpd-ctl restart
```
<!-- /only -->

```vendors
ios-xe:
  cmd: snmp-server community lab-ro RO
  doc: https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9500-series-switches/224891-configure-snmpv2c-v3-on-catalyst-9000.html
```

<!-- only: srl -->
Ask three values, then walk two branches (also in **Tests**):
<!-- /only -->
<!-- only: frr -->
Ask four values, then walk two branches (also in **Tests**):
<!-- /only -->

<!-- only: srl -->
```bash on:nms
snmpget -v2c -c lab-ro 192.168.2.1 sysName.0 sysUpTime.0 sysDescr.0
snmpget -v2c -c lab-ro -On 192.168.2.1 sysName.0
snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName | head -n 4
snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifHCInOctets | head -n 4
```
<!-- /only -->
<!-- only: frr -->
```bash on:nms
snmpget -v2c -c lab-ro 192.168.2.1 sysName.0 sysUpTime.0 sysDescr.0 sysLocation.0
snmpget -v2c -c lab-ro -On 192.168.2.1 sysName.0
snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName
snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifHCInOctets
```
<!-- /only -->

<!-- only: srl -->
```text
SNMPv2-MIB::sysName.0 = STRING: r1
DISMAN-EVENT-MIB::sysUpTimeInstance = Timeticks: (8200) 0:01:22.00
.1.3.6.1.2.1.1.5.0 = STRING: r1
IF-MIB::ifName.1 = STRING: ethernet-1/1.0
IF-MIB::ifName.16382 = STRING: ethernet-1/1
```
<!-- /only -->
<!-- only: frr -->
```text
SNMPv2-MIB::sysName.0 = STRING: r1
DISMAN-EVENT-MIB::sysUpTimeInstance = Timeticks: (405) 0:00:04.05
SNMPv2-MIB::sysDescr.0 = STRING: Linux r1 6.8.0-151-generic #151-Ubuntu SMP PREEMPT_DYNAMIC … aarch64
SNMPv2-MIB::sysLocation.0 = STRING: comms room
.1.3.6.1.2.1.1.5.0 = STRING: r1
IF-MIB::ifName.1 = STRING: lo
IF-MIB::ifName.17714 = STRING: eth0
IF-MIB::ifName.17716 = STRING: eth1
IF-MIB::ifName.17718 = STRING: eth2
```
<!-- /only -->

### What happened

`-On` shows the OID as numbers: `.1.3.6.1.2.1.1.5.0`, the path in the table above. net-snmp printed
names because it has the MIB files; r1 only ever sent numbers. `sysUpTime` counts hundredths of a
<!-- only: srl -->
second since the agent started.
<!-- /only -->
<!-- only: frr -->
second since the agent started: 4 seconds, because you just restarted it. `sysDescr` is the Linux
kernel's own description (`uname -a`).
<!-- /only -->

<!-- only: srl -->
In the walk, ifIndex numbers aren't 1, 2, 3, and there are about 60 rows. SR Linux lists every port
the hardware model has, and builds each index from the slot, port and subinterface.
`ifHCInOctets` is a 64-bit byte counter. The NMS asks twice, subtracts, and divides by the interval
to draw a graph.
<!-- /only -->
<!-- only: frr -->
The walk has four rows, not two: `lo` and the management interface `eth0` count too. On Linux,
`ifIndex` is the kernel's interface number, the one `ip link` prints first. `lo` is always 1.
<!-- /only -->

<!-- only: srl -->
```show
title: Walking ifName
text: "Simulated. nms reads the ifName branch with repeated GetNext requests."
tables:
  "nms: walk result":
    columns: [OID, value]
    rows: []
simulate:
  - caption: "GetNext ifName: 'what comes after the branch itself?' r1 answers with the first row, ifName.1."
    send:
      - path: [nms, r1]
        label: "GetNext ifName"
        color: "#1c7ed6"
        pdu: {proto: SNMPv2c GetNextRequest, OID: IF-MIB::ifName}
      - {path: [r1, nms], label: "ifName.1", color: "#2b8a3e", at: 0.8}
    tables: {"nms: walk result": {set: [[ifName.1, ethernet-1/1.0]]}}
  - caption: "GetNext ifName.1: the next row is ifName.16382. The indexes aren't 1, 2, 3: SR Linux builds them from slot, port and subinterface."
    send:
      - path: [nms, r1]
        label: "GetNext ifName.1"
        color: "#1c7ed6"
        pdu: {proto: SNMPv2c GetNextRequest, OID: IF-MIB::ifName.1}
      - {path: [r1, nms], label: "ifName.16382", color: "#2b8a3e", at: 0.8}
    tables: {"nms: walk result": {set: [[ifName.16382, ethernet-1/1]]}}
  - caption: "And so on, about 60 rows, until the answer's OID is outside ifName: the walk stops there."
    send:
      - {path: [nms, r1], label: "GetNext …", color: "#1c7ed6"}
      - {path: [r1, nms], label: "next branch: stop", color: "#868e96", at: 0.8}
```
<!-- /only -->
<!-- only: frr -->
`eth0` to `eth2` have large numbers because the kernel numbers interfaces across the whole
machine, and the lab's host has made many interfaces before these. That count grows every time a
lab starts, so your numbers differ from the ones here. eth1 was `17716` in this run, `16351` in the
run the trap samples further down come from, and `9904` in another.
<!-- /only -->

<!-- only: srl -->
```show
title: GetNext by hand, then the walk
text: "On nms: two GetNext requests typed by hand, then the snmpwalk that repeats them for you."
simplifies: "The walk is cut to its first six rows; it printed 62."
scene:
  type: terminal
  host: "root@nms"
  prompt: "#"
  from: "services-logging-snmp, net-snmp on nms against SR Linux 25.10"
simulate:
  - caption: "GetNext on the branch itself: 'what comes after ifName?' r1 answers with the first row."
    run:
      cmd: snmpgetnext -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName
      out: "IF-MIB::ifName.1 = STRING: ethernet-1/1.0"
      hl: {"ifName.1": ok}
  - caption: "GetNext on the row it just got gives the next one. The index jumps to 16382: SR Linux builds it from slot, port and subinterface."
    run:
      cmd: snmpgetnext -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName.1
      out: "IF-MIB::ifName.16382 = STRING: ethernet-1/1"
      hl: {"ifName.16382": ok}
  - caption: "snmpwalk does the same in a loop, until the answer's OID is outside ifName."
    run:
      cmd: snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName | head -n 6
      out: |
        IF-MIB::ifName.1 = STRING: ethernet-1/1.0
        IF-MIB::ifName.16382 = STRING: ethernet-1/1
        IF-MIB::ifName.32769 = STRING: ethernet-1/2.0
        IF-MIB::ifName.49150 = STRING: ethernet-1/2
        IF-MIB::ifName.81918 = STRING: ethernet-1/3
        IF-MIB::ifName.114686 = STRING: ethernet-1/4
      hl: {"ifName.32769": info}
  - caption: "62 rows in all: SR Linux lists every port the hardware model has, used or not."
    run:
      cmd: snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName | wc -l
      out: "62"
      hl: {"62": warn}
```
<!-- /only -->
<!-- only: frr -->
Once that count passes 65535, the lab moves `eth1` and `eth2` to free low numbers before FRR
starts, because FRR's IPv6 multicast can't use larger ones. `eth0` keeps its number. Then the walk
reads `ifName.1` lo, `.2` eth1, `.3` eth2 and `.80954` eth0, as in our runs on Dec 10. Check one
on `r1`:
<!-- /only -->

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant N as nms (manager)
  participant R as r1 (agent)
  N->>R: GetNext ifName
  R->>N: ifName.1 = ethernet-1/1.0
  N->>R: GetNext ifName.1
  R->>N: ifName.16382 = ethernet-1/1
  Note over N,R: … until the next OID is outside ifName
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
cat /sys/class/net/eth1/ifindex
ip -s link show eth1
```

The first command prints `17716` in this run (yours is likely different). The `RX: bytes` under
the second is the number SNMP returns as `ifHCInOctets.17716`: the agent reads the kernel's own
counter. That 64-bit byte counter is what an NMS asks for twice, subtracts, and divides by the
interval to draw a traffic graph.

```show
title: Walking ifName on a Linux router
text: "Simulated. nms reads the ifName branch with repeated GetNext requests."
tables:
  "nms: walk result":
    columns: [OID, value]
    rows: []
simulate:
  - caption: "GetNext ifName: r1 answers with the first row, ifName.1. On Linux, ifIndex is the kernel's interface number, and lo is always 1."
    send:
      - path: [nms, r1]
        label: "GetNext ifName"
        color: "#1c7ed6"
        pdu: {proto: SNMPv2c GetNextRequest, OID: IF-MIB::ifName}
      - {path: [r1, nms], label: "ifName.1 = lo", color: "#2b8a3e", at: 0.8}
    tables: {"nms: walk result": {set: [[ifName.1, lo]]}}
  - caption: "GetNext ifName.1: the next row is ifName.17714, eth0. The host has numbered many interfaces before r1's."
    send:
      - {path: [nms, r1], label: "GetNext ifName.1", color: "#1c7ed6"}
      - {path: [r1, nms], label: "ifName.17714 = eth0", color: "#2b8a3e", at: 0.8}
    tables: {"nms: walk result": {set: [[ifName.17714, eth0]]}}
  - caption: "GetNext ifName.17714, then again: eth1 (17716) and eth2 (17718)."
    send:
      - path: [nms, r1]
        label: "GetNext ifName.17714"
        color: "#1c7ed6"
        pdu: {proto: SNMPv2c GetNextRequest, OID: IF-MIB::ifName.17714}
      - {path: [r1, nms], label: "ifName.17716 = eth1", color: "#2b8a3e", at: 0.8}
    tables: {"nms: walk result": {set: [[ifName.17716, eth1], [ifName.17718, eth2]]}}
  - caption: "The next answer is outside ifName, so the walk stops: four rows."
    send:
      - {path: [nms, r1], label: "GetNext ifName.17718", color: "#1c7ed6"}
      - {path: [r1, nms], label: "next branch: stop", color: "#868e96", at: 0.8}
```

```mermaid
sequenceDiagram
  participant N as nms (manager)
  participant R as r1 (agent)
  N->>R: GetNext ifName
  R->>N: ifName.1 = lo
  N->>R: GetNext ifName.1
  R->>N: ifName.17714 = eth0
  Note over N,R: … until the next OID is outside ifName
```
<!-- /only -->

### What if you guess the community?

Be an attacker on the operations network. Press **nms: SNMP get with the community public** in
<!-- only: srl -->
**Tests**. r1 answers. You never configured `public`: SR Linux ships an access group,
`SNMPv2-RO-Community`, with that community, and Task 2 opened the agent in `default`, where anyone
can reach it.
<!-- /only -->
<!-- only: frr -->
**Tests**. r1 answers `STRING: r1`. You never configured `public`: it's in net-snmp's example
configuration, and Task 2 opened the agent on an address anyone on `192.168.2.0/24` (and anyone
routed to it) can reach. Now ask for something outside the view:
<!-- /only -->

<!-- only: srl -->
```on:r1
info / system snmp access-group SNMPv2-RO-Community
```
<!-- /only -->
<!-- only: frr -->
```bash on:nms
snmpget -v2c -c public 192.168.2.1 IF-MIB::ifName.1
```
<!-- /only -->

<!-- only: srl -->
`public` is a well-known default community. Read-only still leaks your
interface names, addresses and neighbors. Keep this in mind for Part 4.
<!-- /only -->
<!-- only: frr -->
```text
IF-MIB::ifName.1 = No Such Object available on this agent at this OID
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "snmpwalk IF-MIB::ifName returns ifName.1, ifName.16382 and about 60 rows. How did nms get them?"
choices:
  - text: "With repeated GetNext requests, each asking for the OID after the last answer, until one fell outside ifName"
    correct: true
    why: "A walk is a chain of GetNexts; the manager doesn't need to know the indexes in advance."
  - text: "With one GetRequest for the whole table"
    why: "A Get names exact OIDs; the manager doesn't know 16382 exists until a GetNext reveals it."
  - text: "r1 pushed the table after Task 2"
    why: "Agents only push traps; table reads are always the manager asking."
```
<!-- /only -->
<!-- only: frr -->
The view `systemonly` limits `public` to the `system` group, so it can't read interfaces. That
still tells an attacker the router's name, its exact kernel version and where it is. `public` is
a well-known default community. Keep this in mind for Part 4.

```show
title: What public can and can't read
text: "Simulated, after Task 2. An attacker on the operations network tries the factory community."
simulate:
  - caption: "GetRequest sysName.0 with community public. It's in net-snmp's example file, limited to the view systemonly, and the agent now listens on 192.168.2.1. r1 answers."
    send:
      - path: [nms, r1]
        label: "GetRequest · public"
        color: "#c92a2a"
        pdu: {proto: SNMPv2c GetRequest, Community: public, OID: sysName.0}
        tag: [Community, OID]
      - {path: [r1, nms], label: "STRING: r1", color: "#2b8a3e", at: 0.8}
  - caption: "GetRequest ifName.1 with public. ifName is outside the systemonly view, so r1 answers No Such Object."
    send:
      - path: [nms, r1]
        label: "GetRequest ifName.1"
        color: "#c92a2a"
        pdu: {proto: SNMPv2c GetRequest, Community: public, OID: IF-MIB::ifName.1}
      - {path: [r1, nms], label: "noSuchObject", color: "#868e96", at: 0.8}
  - caption: "Even the view leaks r1's name, its exact kernel version (sysDescr) and its location. Task 4 removes public."
```

```quiz
question: "snmpwalk IF-MIB::ifName returns four rows, from ifName.1 (lo) to ifName.17718 (eth2). How did nms get them?"
choices:
  - text: "With repeated GetNext requests, each asking for the OID after the last answer, until one fell outside ifName"
    correct: true
    why: "A walk is a chain of GetNexts; the manager doesn't need to know the indexes in advance."
  - text: "With one GetRequest for the whole table"
    why: "A Get names exact OIDs; the manager doesn't know 17716 exists until a GetNext reveals it."
  - text: "r1 pushed the table after Task 2"
    why: "Agents only push traps; table reads are always the manager asking."
```

```quiz
question: "In the walk above, eth1's ifIndex is 17716. Where does that number come from?"
choices:
  - text: "The Linux kernel's own interface number, the one ip link prints and /sys/class/net/eth1/ifindex holds"
    correct: true
    why: "net-snmp reads the kernel's table; the host had numbered many interfaces before these."
  - text: "snmpd numbers interfaces from 16000 upward"
    why: "lo is 1 and eth0 to eth2 got whatever the kernel handed out; the agent just reports the kernel's numbers."
  - text: "FRR assigns it"
    why: "FRR uses the kernel's interfaces; neither FRR nor snmpd chooses the index."
```
<!-- /only -->

```quiz
question: "nms sends a GetRequest with the wrong community. What does it get back?"
choices:
  - text: "Nothing: the agent stays silent and the request times out"
    correct: true
    why: "An SNMPv2c agent gives no error for an unknown community, so a guesser learns nothing from the reply."
  - text: "An error saying the community is wrong"
    why: "That would confirm the agent exists and help a guesser; v2c just stays quiet."
  - text: "The value, with a warning"
    why: "The community is the only check in v2c; without it, there's no answer at all."
```
<!-- only: srl -->

```quiz
question: "You never configured public, yet r1 answered it. Why?"
choices:
  - text: "SR Linux ships an access group with the community public, and Task 2 opened the agent where anyone can reach it"
    correct: true
    why: "Factory defaults count. Scanners try public first; Task 4 deletes it."
  - text: "Every SNMP agent accepts any community for read-only access"
    why: "The wrong-community test showed silence; only known communities are answered."
  - text: "public is a keyword meaning 'no authentication'"
    why: "It's an ordinary community string; it works only because one is configured."
```
<!-- /only -->

## Part 3 — Traps: the router speaks first

### The problem

Polling every minute means a failure can go unseen for a minute. Polling every second, on five
hundred routers, is a lot of questions with the same answer. So SNMP also lets the agent speak
first: a **trap** is a message the agent sends, unasked, to UDP port 162 when something happens
(RFC 3416 §4.2.6).

<!-- only: srl -->
```show
title: A failed link becomes a trap
text: "Simulated. The cable to pc1 fails; r1 tells nms without being asked."
simulate:
  - caption: "nms polls r1 once a minute on UDP port 161, and r1 answers. Between polls, nms knows nothing."
    send:
      - {from: nms, to: r1, label: "GetRequest (every minute)", color: "#1c7ed6", pdu: {proto: SNMP GetRequest, Destination IP: "192.168.2.1", Dst port: UDP 161}, tag: [Dst port]}
      - {from: r1, to: nms, label: "Response", color: "#2b8a3e", at: 1}
  - caption: "The pc1–r1 cable fails, seconds after a poll. r1 doesn't wait to be asked: its agent sends a trap to nms's UDP port 162 straight away."
    links: {r1:e1-1: down}
    ports: {r1:e1-1: {text: down, tone: bad}}
    send:
      - {from: r1, to: nms, label: "Trap: linkDown", color: "#c92a2a", pdu: {proto: SNMPv2-Trap, Source IP: "192.168.2.1", Destination IP: "192.168.2.10", Dst port: UDP 162, snmpTrapOID.0: IF-MIB::linkDown}, tag: [Dst port, snmpTrapOID.0]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A failed link becomes a trap
text: "Simulated. The cable to pc1 fails; a few seconds later r1 tells nms without being asked."
simulate:
  - caption: "nms polls r1 once a minute on UDP port 161, and r1 answers. Between polls, nms knows nothing."
    send:
      - {from: nms, to: r1, label: "GetRequest (every minute)", color: "#1c7ed6", pdu: {proto: SNMP GetRequest, Destination IP: "192.168.2.1", Dst port: UDP 161}, tag: [Dst port]}
      - {from: r1, to: nms, label: "Response", color: "#2b8a3e", at: 1}
  - caption: "The pc1–r1 cable fails, seconds after a poll. r1 doesn't wait to be asked: its agent sends a trap to nms's UDP port 162 (on this router a few seconds later, as the next section explains)."
    links: {r1:eth1: down}
    ports: {r1:eth1: {text: down, tone: bad}}
    send:
      - {from: r1, to: nms, label: "Trap: linkDown", color: "#c92a2a", pdu: {proto: SNMPv2-Trap, Source IP: "192.168.2.1", Destination IP: "192.168.2.10", Dst port: UDP 162, snmpTrapOID.0: IF-MIB::linkDown}, tag: [Dst port, snmpTrapOID.0]}
```
<!-- /only -->

A trap carries a list of values. The first two are always the same (RFC 3416 §4.2.6):

| Value | What it says | Example |
|---|---|---|
<!-- only: srl -->
| `sysUpTime.0` | when, in the agent's own uptime | `(7100) 0:01:11.00` |
<!-- /only -->
<!-- only: frr -->
| `sysUpTime.0` | when, in the agent's own uptime | `(1501) 0:00:15.01` |
<!-- /only -->
| `snmpTrapOID.0` | which event, as an OID | `IF-MIB::linkDown` |
<!-- only: srl -->
| then the event's own values | the details | `ifName.16382 = ethernet-1/1` |
<!-- /only -->
<!-- only: frr -->
| then the event's own values | the details | `ifName.16351 = eth1` |
<!-- /only -->

A trap gets no reply, so a lost one is lost for good. An **InformRequest** is the acknowledged
version: the manager answers with a Response, and the agent can resend if it doesn't see one (RFC 3416 §4.2.7).

<details class="deeper"><summary>Going deeper: the standard traps, and version 1's different shape</summary>

The generic events every agent may send have fixed OIDs under `1.3.6.1.6.3.1.1.5` (RFC 3418 and
RFC 2863):

| Trap | OID ending | Meaning | Extra values |
|---|---|---|---|
| `coldStart` | `.1` | the agent started, its configuration may have changed | none |
| `warmStart` | `.2` | the agent restarted, configuration unchanged | none |
| `linkDown` | `.3` | an interface's operational status left `up` | `ifIndex`, `ifAdminStatus`, `ifOperStatus` |
| `linkUp` | `.4` | an interface came up | the same three |
| `authenticationFailure` | `.5` | a request arrived with a wrong community | none |

<!-- only: srl -->
The admin status in a linkDown is what tells you *why*: admin `down` means someone shut it, admin
<!-- /only -->
<!-- only: frr -->
The admin status in a `linkDown` is what tells you *why*: admin `down` means someone shut it, admin
<!-- /only -->
`up` with oper `down` means it failed.

SNMPv1 traps (RFC 1157) have a different layout: an `enterprise` OID, the agent's address inside
the message, a `generic-trap` number from 0 to 6 (coldStart is 0, linkDown 2, and 6 means "see the
specific number") and a `specific-trap` number. RFC 3584 defines how to translate between the two,
which is why net-snmp prints a v1 linkDown and a v2c one the same way.

A trap is sent once. Over UDP, on a network that's failing, that's when it's most likely to be lost,
so a periodic poll should back up traps: it catches whatever a lost trap
missed.

</details>

```show
title: Trap versus inform
text: "Simulated. The same linkDown event sent two ways, and the first copy is lost both times."
simulate:
  - caption: "A trap goes to UDP port 162 on nms. It's lost on the way, and r1 never knows: no reply was expected."
    send:
      - {path: [r1, nms], label: "Trap: linkDown", color: "#c92a2a", drop: "lost"}
  - caption: "An InformRequest is also lost, but r1 is waiting for an answer. When none comes, it resends."
    send:
      - {path: [r1, nms], label: "Inform: linkDown", color: "#1c7ed6", drop: "lost"}
      - {path: [r1, nms], label: "Inform (resent)", color: "#1c7ed6", at: 1.2}
  - caption: "nms answers with a Response, and r1 stops resending. The cost: r1 must keep each inform until it's acknowledged."
    send:
      - {path: [nms, r1], label: "Response", color: "#2b8a3e"}
```

<!-- only: srl -->
**Task 3.** On `r1`, send traps to `192.168.2.10` through the `default` network instance, with the
community `lab-trap` that `nms` accepts.
<!-- /only -->
<!-- only: frr -->
### How net-snmp notices a link change
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / system snmp trap-group nms network-instance default
set / system snmp trap-group nms destination nms address 192.168.2.10
set / system snmp trap-group nms destination nms security-level no-auth-no-priv
set / system snmp trap-group nms destination nms community-entry lab community lab-trap
commit now
```
<!-- /only -->
<!-- only: frr -->
A router's SNMP agent can send `linkDown` as the interface's operational status changes (RFC 2863 §3.1.15). net-snmp is
a general agent for any Linux machine, and in this lab it does it differently: it **polls its own interface
table** and sends a trap when a value changes. That's the `iquerySecName` and `rouser internalUser`
lines: the agent asks itself questions, as the user `internalUser`. The one line
`linkUpDownNotifications yes` stands for four longer ones that check every 60 seconds:
<!-- /only -->

<!-- only: srl -->
```show
title: Traps on the wire
text: "Live on r1 e1-2, after Task 3. Pull the pc1–r1 cable and watch udp 162."
live:
  link: r1:e1-2
  filter: udp port 162
  label: Trap
```
<!-- /only -->
<!-- only: frr -->
| Line | What it does |
|---|---|
| `notificationEvent linkDownTrap linkDown ifIndex ifAdminStatus ifOperStatus ifName` | an event called `linkDownTrap`: send a `linkDown` trap carrying these four values |
| `monitor -r 5 -S -e linkDownTrap "link down" ifOperStatus != 1` | every 5 seconds (`-r 5`), check `ifOperStatus` on every interface; when it stops being `up(1)`, fire `linkDownTrap` |

`-S` skips the very first check when the agent starts, so you don't get a trap for every interface
that was already down at start-up. `!= 1` rather than `== 2`
matters on Linux: when the far end of a cable goes, the near end can report `lowerLayerDown(7)`
instead of `down(2)`, and both are failures.

```show
title: net-snmp watches its own interface table
text: "Simulated, after Task 3. The agent checks ifOperStatus every 5 seconds and turns a change into a trap."
tables:
  "r1 agent: ifOperStatus":
    columns: [ifIndex, ifName, ifOperStatus]
    rows:
      - ["16351", eth1, up(1)]
      - ["16352", eth2, up(1)]
simulate:
  - caption: "The pc1–r1 cable fails. The kernel knows at once, but net-snmp hasn't looked yet."
    links: {"r1:eth1": down}
  - caption: "At its next check, at most 5 seconds later (monitor -r 5), the agent asks itself, as internalUser, and finds eth1 is no longer up(1): the linkDown event fires."
    tables: {"r1 agent: ifOperStatus": {set: [["16351", eth1, down(2)]]}}
  - caption: "It sends a trap to UDP port 162 on nms with community lab-trap, carrying the four values notificationEvent named."
    send:
      - path: [r1, nms]
        label: "Trap: linkDown"
        color: "#c92a2a"
        pdu: {proto: SNMPv2-Trap, Dest port: "162", Community: lab-trap, sysUpTime.0: (1501) 0:00:15.01, snmpTrapOID.0: IF-MIB::linkDown, ifIndex: "16351", ifAdminStatus: up(1), ifOperStatus: down(2), ifName: eth1}
        tag: [snmpTrapOID.0, ifName, ifOperStatus]
  - caption: "The cable comes back; at the next check ifOperStatus is up(1) again, and a linkUp trap follows."
    links: {"r1:eth1": up}
    tables: {"r1 agent: ifOperStatus": {set: [["16351", eth1, up(1)]]}}
    send:
      - {path: [r1, nms], label: "Trap: linkUp", color: "#2b8a3e"}
```

**Task 3.** On `r1`, send SNMPv2c traps to `192.168.2.10` with the community `lab-trap` that `nms`
accepts, and replace `linkUpDownNotifications` with link traps checked every 5 seconds.

```bash on:r1
echo 'trap2sink 192.168.2.10 lab-trap' >> /etc/snmp/snmpd.conf
sed -i '/^linkUpDownNotifications/d' /etc/snmp/snmpd.conf
cat >> /etc/snmp/snmpd.conf <<'CONF'
notificationEvent linkUpTrap   linkUp   ifIndex ifAdminStatus ifOperStatus ifName
notificationEvent linkDownTrap linkDown ifIndex ifAdminStatus ifOperStatus ifName
monitor -r 5 -S -e linkUpTrap   "link up"   ifOperStatus == 1
monitor -r 5 -S -e linkDownTrap "link down" ifOperStatus != 1
CONF
snmpd-ctl restart
```

```vendors
ios-xe:
  cmd: |
    snmp-server host 192.168.2.10 version 2c lab-trap
    snmp-server enable traps snmp linkdown linkup
  doc: https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9500-series-switches/224891-configure-snmpv2c-v3-on-catalyst-9000.html
```

```show
title: Traps on the wire
text: "Live on r1 eth2, after Task 3. Pull the pc1–r1 cable and watch udp 162."
live:
  link: r1:eth2
  filter: udp port 162
  label: Trap
```
<!-- /only -->

**Predict:** besides the event's name, what will the linkDown trap need to carry for the NMS to
know *which* link failed?

<!-- only: srl -->
Pull the pc1–r1 cable again, wait five seconds, put it back, then press **nms: the traps received**
<!-- /only -->
<!-- only: frr -->
Pull the pc1–r1 cable again, wait ten seconds, put it back, then press **nms: the traps received**
<!-- /only -->
in **Tests**, or:

<!-- only: srl -->
```bash on:nms
tail -n 6 /var/log/snmptraps.log
```
<!-- /only -->
<!-- only: frr -->
```bash on:nms
grep -oE "snmpTrapOID.0 = OID: [A-Za-z0-9:-]+" /var/log/snmptraps.log
grep linkDown /var/log/snmptraps.log | tail -n 1 | tr '\t' '\n'
```
<!-- /only -->

<!-- only: srl -->
```text
2026-11-30 02:50:23 192.168.2.1 [UDP: [192.168.2.1]:50005->[192.168.2.10]:162]:
DISMAN-EVENT-MIB::sysUpTimeInstance = Timeticks: (7100) 0:01:11.00	SNMPv2-MIB::snmpTrapOID.0 = OID: IF-MIB::linkDown	IF-MIB::ifIndex.16382 = INTEGER: 16382	IF-MIB::ifAdminStatus.16382 = INTEGER: up(1)	IF-MIB::ifOperStatus.16382 = INTEGER: down(2)	IF-MIB::ifName.16382 = STRING: ethernet-1/1
```
<!-- /only -->
<!-- only: frr -->
```text
snmpTrapOID.0 = OID: SNMPv2-MIB::coldStart
snmpTrapOID.0 = OID: IF-MIB::linkDown
snmpTrapOID.0 = OID: IF-MIB::linkUp
DISMAN-EVENT-MIB::sysUpTimeInstance = Timeticks: (1501) 0:00:15.01
SNMPv2-MIB::snmpTrapOID.0 = OID: IF-MIB::linkDown
IF-MIB::ifIndex.16351 = INTEGER: 16351
IF-MIB::ifAdminStatus.16351 = INTEGER: up(1)
IF-MIB::ifOperStatus.16351 = INTEGER: down(2)
IF-MIB::ifName.16351 = STRING: eth1
SNMPv2-MIB::snmpTrapEnterprise.0 = OID: NET-SNMP-MIB::netSnmpAgentOIDs.10
```
<!-- /only -->

### What happened

<!-- only: srl -->
The first trap, `warmStart`, came the moment you committed: the agent saying "I restarted". The
linkDown trap carries the ifIndex `16382`, and admin `up` with operational `down`: someone didn't
shut it, it failed. That's exactly what the 2 a.m. outage needed. A linkUp trap followed when the
cable went back.
<!-- /only -->
<!-- only: frr -->
The restart itself sent the first trap: `coldStart`, the standard "I've just started, and my
counters began again from zero". An NMS uses it to know that a sudden drop in a counter is a
restart, not traffic going backwards. From now on every restart also sends `nsNotifyShutdown`
first, net-snmp's own "I'm stopping"; you'll see the pair after Task 4.
<!-- /only -->

<!-- only: srl -->
In our run `r1` also sent linkDown and linkUp for the subinterface (`ifIndex.1`, `ethernet-1/1.0`).
The traps reached `nms` five seconds apart, so the last one arrived about ten seconds after the
cable was back: give `tail` a moment. The syslog message from Part 1 said the same thing, in text
meant for people. The trap says it in OIDs meant for software.
<!-- /only -->
<!-- only: frr -->
The linkDown trap carries the ifIndex `16351` and the name `eth1`, and admin `up` with operational
`down`: nobody shut it, it failed. That's exactly what the 2 a.m. outage needed.
<!-- /only -->

<!-- only: srl -->
```show
title: The linkDown trap, field by field
text: "Simulated, after Task 3. The pc1–r1 cable fails; r1 tells nms without being asked."
simulate:
  - caption: "The cable to pc1 fails. Between nms's polls, nothing would notice for up to a minute."
    links: {"r1:e1-1": down}
  - caption: "r1 sends a trap to UDP port 162 with community lab-trap. The first two values say when and what; the rest say which link and how."
    send:
      - path: [r1, nms]
        label: "Trap: linkDown"
        color: "#c92a2a"
        pdu: {proto: SNMPv2-Trap, Dest port: "162", Community: lab-trap, sysUpTime.0: (7100) 0:01:11.00, snmpTrapOID.0: IF-MIB::linkDown, ifIndex: "16382", ifAdminStatus: up(1), ifOperStatus: down(2)}
        tag: [snmpTrapOID.0, ifIndex, ifOperStatus]
  - caption: "Admin up, operational down: nobody shut it, it failed. When the cable returns, a linkUp trap follows."
    links: {"r1:e1-1": up}
    send:
      - path: [r1, nms]
        label: "Trap: linkUp"
        color: "#2b8a3e"
        pdu: {proto: SNMPv2-Trap, snmpTrapOID.0: IF-MIB::linkUp, ifIndex: "16382", ifOperStatus: up(1)}
        tag: [snmpTrapOID.0, ifIndex]
```
<!-- /only -->
<!-- only: frr -->
It came a few
seconds after the pull (1 to 6 s in our runs), because the agent checks every 5 seconds
(`monitor -r 5`). With `linkUpDownNotifications yes` it could have been a minute. A linkUp trap
followed when the cable went back. The last value,
`snmpTrapEnterprise`, says which kind of agent sent it (`netSnmpAgentOIDs.10` is net-snmp on
Linux).
<!-- /only -->

```quiz
question: "The linkDown trap says ifAdminStatus up and ifOperStatus down. What does that tell the NMS?"
choices:
  - text: "Nobody shut the interface; it failed"
    correct: true
    why: "Admin is what was configured, operational is what's happening. Up and down together means a fault."
  - text: "Someone typed shutdown on it"
    why: "Then ifAdminStatus would be down(2)."
  - text: "The trap is corrupt, since the two disagree"
    why: "They often disagree; that's what makes the pair useful."
```

<!-- only: srl -->
```quiz
question: "Why does the trap carry ifIndex 16382, not just the name linkDown?"
choices:
  - text: "The event's name says what happened; the ifIndex says which interface it happened to"
    correct: true
    why: "snmpTrapOID.0 names the event; the event's own values carry the details."
  - text: "16382 is the trap's sequence number"
    why: "Traps have no sequence numbers; 16382 is ethernet-1/1's ifIndex, as the walk showed."
  - text: "16382 is how long r1 has been up"
    why: "That's sysUpTime.0, the first value in every trap."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why did the linkDown trap arrive seconds after the pull, not instantly?"
choices:
  - text: "net-snmp notices by polling its own interface table, here every 5 seconds (monitor -r 5)"
    correct: true
    why: "A router's own agent can trap the instant hardware reports it; net-snmp is a general Linux agent that checks. With linkUpDownNotifications it could be a minute."
  - text: "Traps are queued and sent in batches"
    why: "Each trap is sent as soon as the event fires; the delay is in noticing."
  - text: "nms polls for traps every 5 seconds"
    why: "The manager never polls for traps; the agent sends them unasked."
```
<!-- /only -->

```quiz
question: "A trap is lost on the way to nms. What happens?"
choices:
  - text: "It's gone: traps get no reply, so r1 never resends"
    correct: true
    why: "An InformRequest is the acknowledged version: the manager answers it with a Response."
  - text: "r1 resends it after a timeout"
    why: "That's an inform. A trap is fire-and-forget."
  - text: "nms polls r1 to ask for it"
    why: "nms doesn't know a trap was sent; it only finds the state at its next poll."
```

## Part 4 — SNMPv3, and what comes after MIBs

### The problem

Look at an SNMPv2c packet:

```bash on:nms
timeout 4 tcpdump -lni eth1 -A -c 2 udp port 161 & sleep 1; snmpget -v2c -c lab-ro 192.168.2.1 sysName.0; wait
```

`C="lab-ro"` is right there in the decode. The community is a password sent in the clear in every
packet, and anyone who captures one can use it. SNMPv1 and v2c have no other protection.

RFC 3410 calls the community scheme "a known fundamental weakness" of SNMPv1. SNMPv3 was the answer
([RFC 3410 §5](https://www.rfc-editor.org/rfc/rfc3410.html#section-5); see Background).

```show
title: The community crosses in clear text
text: "Simulated. An eavesdropper on the operations network copies one SNMPv2c request."
simulate:
  - caption: "nms asks r1 for sysName.0. The community lab-ro is in the packet, as plain text."
    send:
      - path: [nms, r1]
        label: "GetRequest · lab-ro"
        color: "#c92a2a"
        pdu: {proto: SNMPv2c GetRequest, Community: lab-ro (clear text), OID: sysName.0}
        tag: [Community]
  - caption: "Anyone who captured it now sends their own requests with lab-ro, and r1 answers them like nms."
    send:
      - {path: [nms, r1], label: "attacker · lab-ro", color: "#c92a2a"}
      - {path: [r1, nms], label: "Response", color: "#2b8a3e", at: 0.8}
```

### The fix: users, keys and encryption

SNMPv3's **USM** replaces the community with a named user and two keys (RFC 3414):

| Security level | What it adds | Protects against |
|---|---|---|
| `noAuthNoPriv` | a user name only | nothing |
| `authNoPriv` | a hash-based message authentication code (HMAC) on every packet | forged or altered requests, replays |
| `authPriv` | encryption of the request, here Advanced Encryption Standard (AES) (RFC 3826) | anyone reading the values |

The authentication key signs each packet with Secure Hash Algorithm (SHA) 256 (RFC 7860). Each
packet also carries the agent's engine ID, boot count and time, so a captured packet can't be
replayed later (RFC 3414 §3.2). The first exchange you'll see is the manager learning those values.

<!-- only: frr -->
### Where net-snmp keeps its users

net-snmp splits SNMPv3 users across two files:

- `/etc/snmp/snmpd.conf`, which you write, says what a user may do: `rouser mon priv` means `mon`
  may read, and only with `authPriv`.
- `/var/lib/net-snmp/snmpd.conf`, which the agent owns, holds the keys. You add a `createUser`
  line there with the passwords; when `snmpd` starts it turns them into keys, deletes your line
  and writes a `usmUser` line with the keys instead, so the passwords don't stay on disk.

Because `snmpd` rewrites that second file when it stops, stop it first, then edit, then start.

<!-- /only -->
**Predict:** after Task 4, will `snmpget -l authNoPriv` (signed but not encrypted) as `mon` work?

<!-- only: srl -->
**Task 4.** On `r1`, add an access group `lab-v3` at security level `auth-priv` with user `mon`
(HMAC-SHA-256, password `mon-auth-pass`; AES-128, password `mon-priv-pass`), and remove every v2c
community, including the factory one.
<!-- /only -->
<!-- only: frr -->
**Task 4.** On `r1`, remove every v2c community, the factory `public` included, and add the
SNMPv3 user `mon` (HMAC-SHA-256, password `mon-auth-pass`; AES-128, password `mon-priv-pass`),
allowed to read with `authPriv` only.
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / system snmp access-group lab-v3 security-level auth-priv
set / system snmp access-group lab-v3 security-entry mon user mon
set / system snmp access-group lab-v3 security-entry mon authentication protocol hmac-sha2-256 password mon-auth-pass
set / system snmp access-group lab-v3 security-entry mon privacy protocol cfb128-aes-128 password mon-priv-pass
delete / system snmp access-group lab-ro
delete / system snmp access-group SNMPv2-RO-Community
commit now
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
snmpd-ctl stop
sed -i '/^ *rocommunity/d' /etc/snmp/snmpd.conf
echo 'rouser mon priv' >> /etc/snmp/snmpd.conf
echo 'createUser mon SHA-256 mon-auth-pass AES mon-priv-pass' >> /var/lib/net-snmp/snmpd.conf
snmpd-ctl start
grep -E 'usmUser|createUser' /var/lib/net-snmp/snmpd.conf | cut -c1-80
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    snmp-server group AuthPrivGroup v3 priv
    snmp-server user mon AuthPrivGroup v3 auth sha mon-auth-pass priv aes 128 mon-priv-pass
  doc: https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9500-series-switches/224891-configure-snmpv2c-v3-on-catalyst-9000.html
```

<!-- only: frr -->
```text
# Only "createUser" tokens should be placed here by snmpd administrators.
usmUser 1 3 0x80001f8880780e3b6a3a350e6b00000000 "mon" "mon" NULL .1.3.6.1.6.3.1
```

The `createUser` line is gone; the `usmUser` line holds `mon`'s keys, tied to this agent's engine
ID (`0x80001f88…`). Now ask, three ways:

<!-- /only -->
```bash on:nms
timeout 4 tcpdump -lni eth1 -c 4 udp port 161 & sleep 1; snmpget -v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass 192.168.2.1 sysName.0; wait
snmpget -v3 -l authNoPriv -u mon -a SHA-256 -A mon-auth-pass 192.168.2.1 sysName.0
snmpget -v2c -c public -t 1 -r 0 192.168.2.1 sysName.0
```
<!-- only: frr -->

```text
SNMPv2-MIB::sysName.0 = STRING: r1
IP 192.168.2.10.55635 > 192.168.2.1.161:  F=r U="" E= C="" GetRequest(14)
IP 192.168.2.1.161 > 192.168.2.10.55635:  F= U="" E=_80_00_1f_88_80_78_0e_3b_6a_3a_35_0e_6b_00_00_00_00 C="" Report(31)  .1.3.6.1.6.3.15.1.1.4.0=1
IP 192.168.2.10.55635 > 192.168.2.1.161:  F=apr U="mon" [!scoped PDU]bd_d7_ab_52_95_68_…
IP 192.168.2.1.161 > 192.168.2.10.55635:  F=ap U="mon" [!scoped PDU]64_fd_ae_15_df_76_…
Error in packet
Reason: authorizationError (access denied to that object)
Timeout: No Response from 192.168.2.1.
```
<!-- /only -->

### What happened

The capture shows four packets. First, an empty request with no user (`U=""`) and a **Report**
<!-- only: srl -->
back carrying r1's engine ID: discovery. Then the real request: `U="mon"` and `[!scoped PDU]`,
because tcpdump can't decrypt the body. The `authNoPriv` request got
`authorizationError`: the group demands encryption, so a merely signed request is refused. And
`public` now times out.
<!-- /only -->
<!-- only: frr -->
back carrying r1's engine ID (`E=_80_00_1f_88…`, the same one as in the `usmUser` line): discovery.
Then the real request: `U="mon"`, flags `apr` (authenticated, private, report wanted), and
`[!scoped PDU]`, because tcpdump can't decrypt the body. The `authNoPriv` request got
`authorizationError`: `rouser mon priv` demands encryption, so a merely signed request is refused.
And `public` now times out: no community is left.
<!-- /only -->

<!-- only: srl -->
```show
title: An SNMPv3 get, after Task 4
text: "Simulated. The four packets tcpdump showed, and the signed-only request that was refused."
simulate:
  - caption: "Discovery: nms sends an empty request with no user. r1 answers with a Report carrying its engine ID, boot count and time."
    send:
      - {path: [nms, r1], label: "request, U=\"\"", color: "#1c7ed6"}
      - path: [r1, nms]
        label: "Report"
        color: "#1c7ed6"
        at: 0.8
        pdu: {proto: SNMPv3 Report, Engine ID: r1's engine ID, Engine boots: "1", Engine time: seconds since boot}
        tag: [Engine ID]
  - caption: "The real request: user mon, signed with HMAC-SHA-256 over those engine values, the body encrypted with AES. tcpdump shows only [!scoped PDU]."
    send:
      - path: [nms, r1]
        label: "GetRequest (authPriv)"
        color: "#2b8a3e"
        pdu: {proto: SNMPv3 GetRequest, User: mon, Security level: authPriv, Body: encrypted (AES-128)}
        tag: [User, Security level]
      - {path: [r1, nms], label: "Response (encrypted)", color: "#2b8a3e", at: 0.8}
  - caption: "A request that is signed but not encrypted (authNoPriv) is refused with authorizationError: group lab-v3 demands auth-priv."
    send:
      - {path: [nms, r1], label: "GetRequest (authNoPriv)", color: "#c92a2a"}
      - {path: [r1, nms], label: "authorizationError", color: "#c92a2a", at: 0.8}
```
<!-- /only -->
<!-- only: frr -->
```show
title: An SNMPv3 get, after Task 4
text: "Simulated. The four packets tcpdump showed, and the signed-only request that was refused."
simulate:
  - caption: "Discovery: nms sends an empty request with no user. r1 answers with a Report carrying its engine ID, boot count and time."
    send:
      - {path: [nms, r1], label: "request, U=\"\"", color: "#1c7ed6"}
      - path: [r1, nms]
        label: "Report"
        color: "#1c7ed6"
        at: 0.8
        pdu: {proto: SNMPv3 Report, Engine ID: r1's engine ID, Engine boots: "1", Engine time: seconds since boot}
        tag: [Engine ID]
  - caption: "The real request: user mon, signed with HMAC-SHA-256 over those engine values, the body encrypted with AES. tcpdump shows only [!scoped PDU]."
    send:
      - path: [nms, r1]
        label: "GetRequest (authPriv)"
        color: "#2b8a3e"
        pdu: {proto: SNMPv3 GetRequest, User: mon, Security level: authPriv, Body: encrypted (AES-128)}
        tag: [User, Security level]
      - {path: [r1, nms], label: "Response (encrypted)", color: "#2b8a3e", at: 0.8}
  - caption: "A request that is signed but not encrypted (authNoPriv) is refused with authorizationError: rouser mon priv demands encryption."
    send:
      - {path: [nms, r1], label: "GetRequest (authNoPriv)", color: "#c92a2a"}
      - {path: [r1, nms], label: "authorizationError", color: "#c92a2a", at: 0.8}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: what happens in the four SNMPv3 packets</summary>

1. **Discovery request.** The manager doesn't yet know the agent's engine ID, boot count or time,
   so it sends a request with an empty user name and no security.
2. **Report.** The agent answers with a Report carrying `usmStatsUnknownEngineIDs` and its own
   engine ID, boots and time. The manager now **localizes** the user's keys: it turns each password
   into a key with the chosen hash, then hashes that with the engine ID (RFC 3414 §2.6). The same
   password gives a different key on every router.
3. **The real request.** It carries the engine ID, boots and time, the user name `mon`, an HMAC
   over the whole message, and, at `authPriv`, the PDU encrypted with AES-128 in cipher feedback
   mode using a fresh salt.
4. **Response.** The agent checks the HMAC, checks the time is within 150 seconds of its own, and
   decrypts. Any failure increments a counter (`usmStatsWrongDigests`, `usmStatsNotInTimeWindows`,
   `usmStatsDecryptionErrors`) and comes back as a Report naming it. That's why a wrong v3
   password gives a precise error where a wrong community gives silence.

The **View-based Access Control Model (VACM)** (RFC 3415) then decides what the user may see. Users
belong to groups. Each group has a read view, a write view and a notify view, each a set of OID
subtrees. A monitoring user can get a read view of `1.3.6.1.2.1` and nothing to write.

</details>

### MIBs and YANG

<!-- only: srl -->
A MIB names a value for SNMP. Newer routers describe all their state and configuration in **YANG**
models (Yet Another Next Generation, RFC 7950), which SR Linux's own command line reads. The same byte counter, both ways:
<!-- /only -->
<!-- only: frr -->
A MIB names a value for SNMP. Newer routers describe their state and configuration in **YANG**
models (Yet Another Next Generation, RFC 7950) instead. FRR does too: its management daemon,
`mgmtd`, answers questions by YANG path. The same interface, both ways:
<!-- /only -->

<!-- only: srl -->
```on:r1
info from state / interface ethernet-1/1 statistics in-octets | as json
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show mgmt get-data /frr-interface:lib/interface[name="eth1"]/state
```
<!-- /only -->

<!-- only: srl -->
```bash on:nms
snmpget -v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass 192.168.2.1 IF-MIB::ifHCInOctets.16382
```
<!-- /only -->
<!-- only: frr -->
```text
{
  "frr-interface:lib": {
    "interface": [
      {
        "name": "eth1",
        "state": {
          "if-index": 16351,
          "mtu": 9500,
          "speed": 10000,
          …
```
<!-- /only -->

<!-- only: srl -->
| | SNMP and MIBs | YANG with gRPC Network Management Interface (gNMI) |
<!-- /only -->
<!-- only: frr -->
Then ask SNMP for the same interface. Replace `<if-index>` with the `if-index` mgmtd just printed
for eth1 (`16351` in the sample above; yours is likely different):

```bash on:nms
snmpget -v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass 192.168.2.1 IF-MIB::ifName.<if-index> IF-MIB::ifOperStatus.<if-index>
```

| | SNMP and MIBs | YANG with gRPC Network Management Interface (gNMI) or Network Configuration Protocol (NETCONF) |
<!-- /only -->
|---|---|---|
<!-- only: srl -->
| Names | numbers: `.1.3.6.1.2.1.31.1.1.1.6.16382` | paths: `/interface[name=ethernet-1/1]/statistics/in-octets` |
| Coverage | what someone wrote a MIB for | everything the router has |
<!-- /only -->
<!-- only: frr -->
| Names | numbers: `.1.3.6.1.2.1.31.1.1.1.1.16351` | paths: `/frr-interface:lib/interface[name="eth1"]/state` |
| Coverage | what someone wrote a MIB for | what the vendor modeled |
<!-- /only -->
| Getting data | the manager polls | the router streams changes, as often as asked |
| Changing config | rarely used | the normal way, with transactions |

<!-- only: srl -->
SNMP isn't going away: RFC 3535 found it works reasonably well for monitoring. For new automation, `automation` teaches YANG
models and gNMI streaming.
<!-- /only -->
<!-- only: frr -->
Both say interface 16351 is `eth1`. SNMP isn't going away: RFC 3535 found it works reasonably well
for monitoring. For new automation, `automation` teaches YANG models and streaming.
<!-- /only -->

```quiz
question: "Why can't someone replay a captured SNMPv3 request an hour later?"
choices:
  - text: "Each signed packet carries the agent's engine boots and time, so an old one falls outside the accepted window"
    correct: true
    why: "That's why discovery comes first: the manager learns those values before signing."
  - text: "Because the community changes every hour"
    why: "SNMPv3 has no community; it uses users and keys."
  - text: "Because UDP packets expire"
    why: "UDP has no expiry; the protection is in USM's timeliness check."
```

<!-- only: srl -->
```quiz
question: "After Task 4, a request signed but not encrypted (authNoPriv) as mon gets authorizationError. Why?"
choices:
  - text: "The access group lab-v3 demands auth-priv, so a request below that level is refused"
    correct: true
    why: "The security level is a minimum. Signed alone isn't enough when the group requires encryption."
  - text: "mon's authentication password is wrong"
    why: "The same password worked in the authPriv request; the level is what's short."
  - text: "SNMPv3 doesn't support authNoPriv"
    why: "It does; this group simply doesn't allow it."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After Task 4, a request signed but not encrypted (authNoPriv) as mon gets authorizationError. Why?"
choices:
  - text: "rouser mon priv demands encryption, so a request below that level is refused"
    correct: true
    why: "The security level is a minimum. Signed alone isn't enough when the group requires encryption."
  - text: "mon's authentication password is wrong"
    why: "The same password worked in the authPriv request; the level is what's short."
  - text: "SNMPv3 doesn't support authNoPriv"
    why: "It does; this user's rouser line simply doesn't allow it."
```
<!-- /only -->

```quiz
question: "What can YANG with gNMI do that SNMP with MIBs can't?"
choices:
  - text: "Reach everything the router models, by readable paths, with the router streaming changes"
    correct: true
    why: "MIBs cover only what someone wrote a MIB for, and SNMP data arrives only when the manager polls."
  - text: "Read the same byte counter"
    why: "Both can: you read in-octets both ways above. The difference is coverage, naming and streaming."
  - text: "Work without a network"
    why: "Both are network protocols; gNMI runs over gRPC on TCP."
```

## Implementation notes

<!-- only: srl -->
- **The factory community.** SR Linux 25.10 has `access-group SNMPv2-RO-Community` with community
  `public` in its default configuration. It's harmless while SNMP runs only in `mgmt`; turning on
  `system snmp network-instance default` exposes it on every routed interface.
- **Syslog format.** `info from state / system logging remote-server *` shows
  `format RSYSLOG_SyslogProtocol23Format`: SR Linux relays through rsyslog, and that is rsyslog's
  name for the format of the draft that became RFC 5424 ([rsyslog](https://docs.rsyslog.com/doc/reference/templates/templates-reserved-names.html), [SR Linux](https://documentation.nokia.com/srlinux/24-7/books/config-basics/logg.html)).
- **ifIndex.** SR Linux numbers interfaces by slot, port and subinterface, so they're large and
  have gaps. Never store an ifIndex as an interface's name; walk `ifName` to map them.
<!-- /only -->
<!-- only: frr -->
- **The pieces on r1.** BusyBox `syslogd` (Alpine's system logger) and net-snmp 5.9's `snmpd`.
  `snmpd-ctl` is a few lines of shell made for this lab (`cat $(which snmpd-ctl)`), not part of
  net-snmp; a real router would use its service manager (`systemctl restart snmpd`).
- **A shorter snmpd.conf.** net-snmp's full example file also checks processes, disks and load
  (`proc`, `disk`, `load`, `defaultMonitors`). With net-snmp 5.9.4 on this lab's kernel they crash the agent
  every few restarts, so `r1` starts with the access lines and leaves those out. `snmpd` also
  writes `unexpected header length in /proc/net/snmp` to the log at start: a newer kernel added
  fields that this version doesn't know. It's harmless.
- **Restart syslogd first.** BusyBox `syslogd` takes its settings only on the command line, so a
  change means a restart, and programs already logging lose their connection until they
  reconnect. Restart it before you configure FRR's logging, not after.
- **ifIndex.** Linux numbers interfaces across the whole machine; in a lab of containers they're
  large and have gaps, and they change when the lab is rebuilt. Never store an ifIndex as an
  interface's name; walk `ifName` to map them.
<!-- /only -->
- **Silent rejections.** A wrong community gets no answer at all (a timeout), while a wrong SNMPv3
  key gets a Report naming the error. net-snmp prints the first as `Timeout` and the second as
  `Authentication failure`.
<!-- only: frr -->
- **Other systems.** SR Linux logs a link going down as a warning without any debug, and Cisco IOS
  logs it at severity 3, not 4. SR Linux also ships a factory `public` community, like net-snmp's example file.
<!-- /only -->
- **The receivers.** `nms` runs a 15-line Python syslog receiver (`cat $(which syslog-recv)`) that
  writes each message exactly as it arrived, and net-snmp's `snmptrapd`.
- **Reading 64-bit counters.** `Counter64` exists only in SNMPv2c and v3. A v1 request for
  `ifHCInOctets` gets an error (`noSuchName`) or is skipped in a walk (RFC 3584 §4.2.2.1). A
  monitoring template set to v1 shows empty 64-bit columns.
- **Traffic** is a few hundred syslog packets and a handful of SNMP requests.

## Summary

- Push and pull answer different questions. Syslog and traps tell you about an event as it happens,
  and SNMP polling fetches numbers on a schedule.
- A syslog message starts with its PRI, facility × 8 + severity. A lower severity number is more
  serious.
<!-- only: srl -->
- You sent the router's log to a central server and saw one cable pull arrive as several messages,
  one per layer.
<!-- /only -->
<!-- only: frr -->
- You sent the router's log to a central server and found that a cable pull wrote nothing at your
  chosen level, because FRR logs interface changes only as debug messages.
<!-- /only -->
- Syslog over UDP and SNMP traps get no reply, so a lost message is lost for good. Back up traps
  with a periodic poll.
- An SNMP agent names every value by an OID, and a walk asks for the next one again and again until
  the answers leave the branch.
- Counters only go up. A rate is the difference between two polls divided by the time between them,
  and fast links need the 64-bit counters.
- A community string crosses the network in clear text, and a default one answers strangers. You
  replaced it with an SNMPv3 user whose requests are signed and encrypted.
- MIBs cover what someone wrote a MIB for. YANG models give readable paths, and a router can stream
  them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Syslog | One UDP datagram per log message, sent to a server with no reply and no retry | Syslog: one line per event |
| Facility | Which part of the system wrote the message | What a message says |
| Severity | How bad it is, from 0 (emergency) to 7 (debug) | What a message says |
| Priority value (PRI) | Facility × 8 + severity, in angle brackets at the start of a message | Syslog: one line per event |
| Manager and agent | The monitoring server that asks, and the program on the router that answers | SNMP: managers, agents and a tree of numbers |
| Object Identifier (OID) | A path of numbers that names one value in a worldwide tree | SNMP: managers, agents and a tree of numbers |
| Management Information Base (MIB) | A document that defines one branch of the tree | How a value is named |
| Walk | Repeated GetNext requests that read a whole branch | How a value is named |
| Community | The clear-text string that is SNMPv2c's only check | Who may ask: communities |
| Trap and inform | An event the agent sends unasked; an inform is acknowledged by the manager | SNMP: managers, agents and a tree of numbers |
| User-based Security Model (USM) | SNMPv3's named users, with one key to sign and one to encrypt | The fix: users, keys and encryption |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check services-logging-snmp
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check services-logging-snmp-frr
```
<!-- /only -->

## Further consideration

1. Syslog over UDP loses messages when a link is congested, which is exactly when you need them.
   What do syslog over the Transmission Control Protocol (TCP) and over Transport Layer Security
   (TLS) (RFC 5425) fix, and what new
   problem does a reliable transport bring when the server is slow?
<!-- only: srl -->
2. Your NMS polls 500 routers every 60 seconds. What decides the poll interval, and what do you
<!-- /only -->
<!-- only: frr -->
2. FRR only logs link changes as debug, and net-snmp polls every 5 seconds. What would you check
   before trusting either to page someone, and what could you add so a single lost message or trap
   doesn't mean a missed outage?
3. Your NMS polls 500 routers every 60 seconds. What decides the poll interval, and what do you
<!-- /only -->
   miss between polls that streaming telemetry would show?
<!-- only: srl -->
3. Traps can be lost and informs cost a reply each. For a link failure, which would you use, and
   what would you do so a lost trap doesn't mean a missed outage?
<!-- /only -->
4. The SNMPv3 passwords for `mon` are the same on every router. What does an attacker who steals one
<!-- only: srl -->
   router's configuration gain, and how would you rotate them?
<!-- /only -->
<!-- only: frr -->
   router's `/var/lib/net-snmp/snmpd.conf` gain, and how would you rotate them?
<!-- /only -->

## Background

**Syslog** is older than its standards. RFC 3164 (August 2001) credits Eric Allman as "the original
inventor and author of the syslog daemon and protocol", first developed on the Berkeley Software
Distribution (BSD) implementations of the Transmission Control Protocol and Internet Protocol, and it calls itself a description of "the observed
behavior of the syslog protocol" rather than a design ([RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html)).

<!-- only: srl -->
The format this lab's router sends came later: RFC 5424 (March 2009, Rainer Gerhards), written
<!-- /only -->
<!-- only: frr -->
The newer format came later: RFC 5424 (March 2009, Rainer Gerhards), written
<!-- /only -->
because efforts to standardize reliable and secure syslog "suffer from the lack of a
Standards-Track and transport-independent RFC", and without one each other standard would need to
define its own packet format and transport ([RFC 5424 §1](https://www.rfc-editor.org/rfc/rfc5424.html#section-1)). It kept the old PRI
value, so the arithmetic in this lab works for both formats (Appendix A.1).

**SNMP** was chosen in April 1988 as a short-term answer. The Internet Activities Board, in a review
chaired by Vinton Cerf, recommended it because "The software is available and in operation", while
a larger framework from the International Organization for Standardization (ISO) was meant for the
long term; the board urged keeping SNMP simple ([RFC 1052](https://www.rfc-editor.org/rfc/rfc1052.html)).

Its authors, Jeffrey Case, Mark Fedor, Martin Schoffstall and James Davin, made that a design goal:
SNMP "explicitly minimizes the number and complexity of management functions realized by the
management agent itself" ([RFC 1157 §3.1](https://www.rfc-editor.org/rfc/rfc1157.html#section-3.1)).

**From SNMPv1 to v3.** The first SNMPv2 (RFCs 1441 to 1452, around 1993 to 1995) had a "party-based"
security model, but it and a rival, SNMPv2u, were declared Historic or never reached the standards
track. Of the candidates, community-based v2c "had the most support within the IETF but
had no security and administration". SNMPv3 was the working group's answer to that gap ([RFC 3410
§3.4, §5 and §8](https://www.rfc-editor.org/rfc/rfc3410.html#section-5)).

**From MIBs to YANG.** The turn has a date. At a workshop of the Internet Architecture Board in June 2002, operators
and protocol developers agreed that "SNMP works reasonably well for device monitoring" but "is not
widely used today for network device configuration" ([RFC 3535 §2.1 and §5](https://www.rfc-editor.org/rfc/rfc3535.html#section-2.1),
May 2003). The Network Configuration Protocol (NETCONF) working group formed on that workshop's
directions, and NETCONF and YANG "address many of the issues raised" there ([RFC 6244 §1 and §3.2](https://www.rfc-editor.org/rfc/rfc6244.html#section-1)).

## Reference

- [RFC 3584](https://www.rfc-editor.org/rfc/rfc3584.html): translating between SNMPv1 and v2 traps (Part 3)
- [RFC 3415](https://www.rfc-editor.org/rfc/rfc3415.html): VACM, groups and views (Part 4)
- [RFC 6587](https://www.rfc-editor.org/rfc/rfc6587.html) and [RFC 5425](https://www.rfc-editor.org/rfc/rfc5425.html): syslog over TCP and TLS (Part 1)
<!-- only: srl -->
- [RFC 5424 §6.2.1](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.1): the PRI, facilities and severities, the message header (Part 1)
- [RFC 3164 §4.1](https://www.rfc-editor.org/rfc/rfc3164.html#section-4.1): the older BSD syslog format (Part 1)
<!-- /only -->
<!-- only: frr -->
- [RFC 5424 §6.2.1](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.1): the PRI, facilities and severities (Part 1)
- [RFC 3164 §4.1](https://www.rfc-editor.org/rfc/rfc3164.html#section-4.1): the BSD syslog format that BusyBox sends (Part 1)
<!-- /only -->
- [RFC 5426 §3](https://www.rfc-editor.org/rfc/rfc5426.html#section-3): syslog over UDP, port 514, one message per datagram, no acknowledgment (Part 1)
<!-- only: frr -->
- [FRR documentation: logging commands](https://docs.frrouting.org/en/latest/basic.html#basic-config-commands): `log syslog`, `log facility`, `show logging` (Part 1)
- [BusyBox syslogd](https://busybox.net/downloads/BusyBox.html#syslogd): `-R` remote logging, `-L` local copy (Part 1)
<!-- /only -->
- [RFC 3411 §3](https://www.rfc-editor.org/rfc/rfc3411.html#section-3): the SNMP architecture, managers and agents (Part 2)
- [RFC 3416 §4.2](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2): Get, GetNext, GetBulk, Response, Trap (SNMPv2-Trap) and InformRequest, and the first two trap values (Concepts, Parts 2 and 3)
<!-- only: srl -->
- [RFC 3418](https://www.rfc-editor.org/rfc/rfc3418.html): SNMPv2-MIB, `sysName`, `sysUpTime`, `snmpTrapOID`, and the standard traps (Parts 2 and 3)
<!-- /only -->
<!-- only: frr -->
- [RFC 3418](https://www.rfc-editor.org/rfc/rfc3418.html): SNMPv2-MIB, `sysName`, `sysUpTime`, `snmpTrapOID`, `coldStart` and the other standard traps (Parts 2 and 3)
<!-- /only -->
- [RFC 2863 §3.1.5 and §6](https://www.rfc-editor.org/rfc/rfc2863.html#section-6): IF-MIB, `ifIndex`, `ifName`, the 64-bit counters, linkDown and linkUp (Parts 2 and 3)
- [RFC 1901 §3](https://www.rfc-editor.org/rfc/rfc1901.html#section-3): community-based SNMPv2, and the v2c message wrapper: version 1, community (Part 2)
- [RFC 1157 §4.1](https://www.rfc-editor.org/rfc/rfc1157.html#section-4.1): version 1 is 0; a failed community check discards the datagram (Part 2)
- [RFC 3416 §3 and §4.1](https://www.rfc-editor.org/rfc/rfc3416.html#section-3): PDU types [0]–[8], request-id, error-status, error-index, variable bindings (Part 2)
- [RFC 3417 §8](https://www.rfc-editor.org/rfc/rfc3417.html#section-8): SNMP messages are encoded with the Basic Encoding Rules (Part 2)
<!-- only: frr -->
- [snmpd.conf(5)](https://www.net-snmp.org/docs/man/snmpd.conf.html): `agentAddress`, `view`, `rocommunity`, `rouser`, `trap2sink`, `notificationEvent`, `monitor`, `createUser` (Parts 2–4)
<!-- /only -->
- [RFC 3414 §3.2 and §5](https://www.rfc-editor.org/rfc/rfc3414.html#section-3.2): USM, security levels, engine ID discovery, timeliness and key localization (Concepts, Part 4 and its fold)
- [RFC 3826](https://www.rfc-editor.org/rfc/rfc3826.html): AES in CFB mode for USM privacy (Part 4 and its fold)
- [RFC 7860](https://www.rfc-editor.org/rfc/rfc7860.html): HMAC-SHA-2 for USM authentication (Part 4)
- [RFC 7950 §1](https://www.rfc-editor.org/rfc/rfc7950.html#section-1): YANG (Part 4)
<!-- only: srl -->
- [SR Linux 25.7 Configuration Basics: Logging](https://documentation.nokia.com/srlinux/25-7/books/config-basics/logg.html): remote servers, facilities and priorities, local6, RFC 5424 format (Part 1)
- [SR Linux 25.7 System Management: SNMP](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/snmp.html): network instances, access groups, communities, SNMPv3 users and trap groups (Parts 2–4)
<!-- /only -->
<!-- only: frr -->
- [FRR documentation: mgmtd](https://docs.frrouting.org/en/latest/mgmtd.html): the management daemon and `show mgmt get-data` (Part 4)
<!-- /only -->
- [net-snmp documentation](https://www.net-snmp.org/docs/man/): `snmpget`, `snmpwalk`, `snmptrapd` (Parts 2–4)
- [RFC 2863 §3.1.6](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.6): which interfaces need 64-bit counters (Concepts fold)
- [RFC 5424 §7.3.1](https://www.rfc-editor.org/rfc/rfc5424.html#section-7.3.1): the `meta sequenceId` element (Part 1)
- C. Lonvick, ["The BSD syslog Protocol"](https://www.rfc-editor.org/rfc/rfc3164.html), RFC 3164, August 2001: Eric Allman as the inventor (Acknowledgements), the BSD origin, observed behavior (Part 1)
- R. Gerhards, ["The Syslog Protocol"](https://www.rfc-editor.org/rfc/rfc5424.html), RFC 5424, March 2009, §1 and Appendix A.1: why a Standards-Track format, the PRI kept (Part 1)
- V. Cerf, ["IAB Recommendations for the Development of Internet Network Management Standards"](https://www.rfc-editor.org/rfc/rfc1052.html), RFC 1052, April 1988: SNMP for the short term, kept simple (Concepts)
- J. Case, M. Fedor, M. Schoffstall and J. Davin, [RFC 1157 §3.1](https://www.rfc-editor.org/rfc/rfc1157.html#section-3.1), May 1990: minimizing the agent's functions (Concepts)
- J. Case, R. Mundy, D. Partain and B. Stewart, ["Introduction and Applicability Statements for Internet-Standard Management Framework"](https://www.rfc-editor.org/rfc/rfc3410.html), RFC 3410, December 2002, §3.4, §5 and §8: the community weakness, party-based SNMPv2, v2c and v2u (Part 4)
- J. Schoenwaelder, ["Overview of the 2002 IAB Network Management Workshop"](https://www.rfc-editor.org/rfc/rfc3535.html), RFC 3535, May 2003, §2.1 and §5: SNMP for monitoring, not configuration (Part 4)
- P. Shafer, ["An Architecture for Network Management Using NETCONF and YANG"](https://www.rfc-editor.org/rfc/rfc6244.html), RFC 6244, June 2011, §1 and §3.2: NETCONF's origin in the 2002 workshop (Part 4)
- [RFC 3416 §4.2.7](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.7): InformRequest is a confirmed notification (Part 3)
- [RFC 3414 §2.2.3, §3.2 and §4](https://www.rfc-editor.org/rfc/rfc3414.html#section-4): the 150-second time window, the usmStats counters and discovery (Part 4)
- [RFC 3417 §3.2](https://www.rfc-editor.org/rfc/rfc3417.html#section-3.2): agent port 161, notification port 162 (Concepts)
- [rsyslog reserved template names](https://docs.rsyslog.com/doc/reference/templates/templates-reserved-names.html): RSYSLOG_SyslogProtocol23Format (Implementation notes)
<!-- only: frr -->
- [Cumulus Linux documentation: Syslog](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-513/Monitoring-and-Troubleshooting/Syslog/) and [SNMP](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux/Monitoring-and-Troubleshooting/Simple-Network-Management-Protocol-SNMP/): rsyslog and the net-snmp agent on Cumulus Linux (Concepts, Part 1)
- [Cisco, Troubleshooting Line Protocol is Down on POS interfaces](https://www.cisco.com/c/en/us/support/docs/optical/synchronous-optical-network-sonet/16152-posupdown-16152.html): %LINK-3-UPDOWN and %LINEPROTO-5-UPDOWN log lines (Part 1)
- [FRR documentation](https://docs.frrouting.org/en/latest/basic.html): the default log facility is daemon; log unique-id (Part 1)
<!-- /only -->
