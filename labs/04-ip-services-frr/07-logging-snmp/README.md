# Watching devices: syslog and SNMP

## Before you start

Do `services-device-management-frr` first: this lab reuses its picture of a router's management
plane as ordinary Linux programs, and its point that log timestamps are only as good as the clock.

## Scenario

Last month a link to the office failed at 2 a.m. and nobody knew until staff arrived at 8. The
router had written the failure into its own log, where nobody was looking. You'll fix that: `r1`
will send its log messages to a central server, answer questions about its counters, and report
a failed link the moment it happens.

`r1` is a Linux router running FRR. Its monitoring is the standard Linux kit, as on Cumulus Linux
or SONiC: the system logger `syslogd` collects every program's messages (FRR's included) and
forwards them, and net-snmp's agent `snmpd` answers SNMP questions. `nms` is the Network
Management System (NMS): a small syslog receiver and net-snmp's tools and trap receiver. `pc1` is
a user in the office.

| Node | Role | Interfaces |
|---|---|---|
| `pc1` | office user | eth1 `192.168.1.10/24`, gateway `.1` |
| `r1` | the router you watch (FRR on Linux) | eth1 `192.168.1.1/24` → pc1; eth2 `192.168.2.1/24` → nms |
| `nms` | log server (udp 514) and Simple Network Management Protocol (SNMP) manager and trap receiver (udp 162) | eth1 `192.168.2.10/24` |

The test secrets in this lab: SNMP communities `lab-ro` and `lab-trap`, and the SNMPv3 user `mon`
with passwords `mon-auth-pass` and `mon-priv-pass`.

## Concepts for this lab

This section covers what the Parts use. `services-reading-management-plane` goes deeper into
syslog, the Simple Network Management Protocol (SNMP) and how they compare with streaming telemetry.

### Two ways to know what a router is doing

There are two ways to find out what's happening on five hundred routers, and real networks use
both:

| | **Push**: the router tells you | **Pull**: you ask the router |
|---|---|---|
| What | events: "link down", "login failed" | numbers: counters, states, tables |
| Protocols here | syslog, SNMP traps | SNMP Get, GetNext |
| When it arrives | the moment it happens | when the manager next polls |
| If a packet is lost | the event is gone | the next poll gets the current value anyway |

Both run over the User Datagram Protocol (UDP), with no connection: cheap, and fine when the
network is healthy, which is exactly when you don't need them most.

### Syslog: one line per event

**Syslog** sends each log message as one UDP datagram to port 514 (Request for Comments, RFC, 5426),
with no reply and no retry. The receiver doesn't acknowledge anything, so the sender never knows
whether anyone heard. The message starts with a **priority value (PRI)** that packs two numbers into one:
`PRI = facility × 8 + severity` (RFC 5424 §6.2.1). To unpack it, divide by 8: the whole part is
the facility and the remainder is the severity. `<181>` is 22 remainder 5: `local6`, notice.

The eight severities, most severe first: `0` emergency, `1` alert, `2` critical, `3` error,
`4` warning (a disk filling up), `5` notice (a service started), `6` informational (a routine
event, such as a neighbour coming up), `7` debug (detailed traces for developers, normally
switched off).

A filter "informational and above" means numbers **0 to 6**: lower numbers are more severe, which
trips everyone up once.

### SNMP: managers, agents and a tree of numbers

In SNMP the monitoring server is the **manager** and each router runs an **agent** that answers on
UDP port 161 and sends traps to the manager's port 162 (RFC 3411). Every value the agent can give
has an **Object Identifier** (OID), a path of numbers through one worldwide tree; a **Management
Information Base** (MIB) defines a branch of it. A single value ends in `.0`; a row of a table ends
in its index, such as the interface number `ifIndex`.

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

```show
title: Polling versus a trap
text: "Simulated. The manager polls once a minute; a failure in between is only seen at the next poll, unless the agent sends a trap."
simulate:
  - {from: nms, to: r1, label: "GetRequest ifOperStatus", color: "#1c7ed6", at: 0}
  - {from: r1, to: nms, label: "Response: up", color: "#2b8a3e", at: 0.8}
  - {from: r1, to: pc1, label: "link fails", color: "#c92a2a", at: 2}
  - {from: r1, to: nms, label: "Trap: linkDown, ifIndex 16351", color: "#c92a2a", at: 2.4}
  - {from: nms, to: r1, label: "next GetRequest", color: "#1c7ed6", at: 4}
  - {from: r1, to: nms, label: "Response: down", color: "#2b8a3e", at: 4.8}
```

### Counters, and turning them into a graph

Most of what an NMS draws comes from **counters**: numbers that only go up, such as
`ifHCInOctets`, bytes received on an interface. A counter alone means nothing; the rate is the
difference between two polls divided by the time between them. The `HC` ("high capacity") counters
are 64 bits wide; the old 32-bit ones wrap round to zero after 4,294,967,295 bytes, which a 10 Gbit/s
link fills in under four seconds.

### Three versions, three kinds of protection

| Version | Who may ask | Protection |
|---|---|---|
| SNMPv1, v2c | anyone who knows the **community** string | none: the community is in clear text in every packet |
| SNMPv3, `authNoPriv` | a named user with an authentication key | each packet signed, replays refused |
| SNMPv3, `authPriv` | the same | signed and encrypted |

SNMPv3's **User-based Security Model** (USM, RFC 3414) also adds discovery: before the first real
request, the manager sends an empty one and the agent answers with a **Report** carrying its engine
ID, boot count and clock, which every later message must match.

## Part 1 — Syslog: every message, one place

### The problem

Every router keeps a log: interfaces going up and down, logins, protocol neighbours lost. On one
router you can read it. On five hundred you can't, and the log you need is on the router that just
crashed. The answer is old and simple: send a copy of every message, as it's written, to a server
that keeps them all.

**Syslog** is that copy. Each message is one User Datagram Protocol (UDP) packet to port 514, with
no reply and no retry (Request for Comments (RFC) 5426). It's like a ship's radio operator reading
out each event as it happens: cheap and instant, but if nobody's listening, or the message is lost
in noise, it's gone.

### Two programs, one pipe

On a Linux router, logging is two jobs done by two programs:

1. **Each program writes its messages to the local logger.** FRR's daemons (`zebra`, `bgpd`,
   `ospfd` and the rest) can write to a file, to the screen, or to syslog. You choose with FRR's
   `log syslog <level>` and `log facility <name>` commands.
2. **The system logger, `syslogd`, collects every program's messages** from the local socket
   `/dev/log`, writes them to `/var/log/messages`, and, if told to, forwards each one to a remote
   server. On `r1` that's BusyBox's small `syslogd`; Cumulus Linux and SONiC use `rsyslog`, which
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

### What a message says

A message starts with a number in angle brackets, the **PRI** (Priority value). It packs two things into
one number: PRI = facility × 8 + severity (RFC 5424 §6.2.1).

- The **facility** says which part of the system wrote it: `auth` (4) for logins, `user` (1) for
  ordinary programs, `local0` to `local7` (16 to 23) for whatever the owner chooses. You'll put FRR
  on `local6`, so a server can sort routing messages from everything else.
- The **severity** says how bad it is, from 0 (emergency) to 7 (debug). Each program chooses the
  severity of each message it writes.

Severities 0 to 3 (emergency, alert, critical, error) are the ones that page someone at night.
A filter like "informational and above" means severities 0 to 6: everything except debug.

BusyBox `syslogd` forwards in the older Berkeley Software Distribution (BSD) format (RFC 3164): a
line of text, each part separated by a space. One message from `r1`, taken apart:

| Part | In this message | Meaning |
|---|---|---|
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

<details class="deeper"><summary>Going deeper: the two syslog formats</summary>

The BSD format (RFC 3164) is `<PRI>Mmm dd hh:mm:ss host tag: text`, with no year and no time zone;
many senders, BusyBox among them, leave out the host too. RFC 5424 adds a version number, a full
timestamp with time zone and fractions of a second, the host name, the program and process as
separate fields, and optional structured data in square brackets. `rsyslog` sends RFC 5424 when
you ask it to, which is why most production Linux routers forward in that format.

</details>

```show
title: Log messages leaving r1
text: "Live on r1 eth2, after Task 1. One packet per message, all one way: nms never answers."
live:
  link: r1:eth2
  filter: udp port 514
  label: syslog
```

**Task 1.** On `r1`, send every log message to `192.168.2.10` over UDP port 514, and have FRR log
to syslog at severity informational and above, with facility `local6`.

First the system logger. BusyBox `syslogd` takes its settings on the command line, so stop it and
start it again with `-R` (remote server) and `-L` (keep a local copy too):

```bash on:r1
pkill -x syslogd; while pgrep -x syslogd >/dev/null; do sleep 0.2; done
syslogd -L -R 192.168.2.10:514 -O /var/log/messages
```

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/network-mgmt/topics/topic-map/system-logging-on-a-single-chassis-system.html
ios-xe:
  cmd: |
    logging host 192.168.2.10
    logging trap informational
    logging facility local6
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/syst-mgmt/b-system-management/m_sm-message-logging.html
```

`show logging` lists each FRR daemon with `Syslog logging: level informational, facility local6`.
Send a test message with the standard `logger` tool, then read what arrived, or press **nms: the
last log messages** in **Tests**:

```bash on:r1
logger -p local6.notice "r1: remote logging to nms is on"
```

```bash on:nms
tail -n 5 /var/log/remote.log
```

```text
02:47:27 from 192.168.2.1: <181>Dec  1 02:47:27 root: r1: remote logging to nms is on
```

`<181>` is 22 × 8 + 5: `local6`, notice, the facility and severity you asked `logger` for.

**Predict:** you're about to pull the pc1–r1 cable. What will arrive at `nms`?

Pull it, wait five seconds, and put it back. Right-click the link on the topology, or:

```console
labctl link services-logging-snmp-frr pc1:eth1 down
labctl link services-logging-snmp-frr pc1:eth1 up
```

```bash on:nms
tail -n 5 /var/log/remote.log
```

### What happened

Nothing new arrived. The link went down and up, and `zebra`, FRR's interface manager, noticed
both, but FRR writes interface changes only as **debug** messages, and only when you switch that
debug on. Your filter, informational and above, drops severity 7. Other routers decide
differently: SR Linux and Cisco routers write a link going down as a warning (severity 4) without
being asked. Which events a device logs, and at what severity, is the vendor's choice, so check
before you build alarms on syslog.

Turn the debug on, let severity 7 through, and pull the cable again:

```on:r1
configure terminal
log syslog debugging
end
debug zebra events
```

```bash on:nms
grep -E "ZEBRA_INTERFACE_(UP|DOWN)" /var/log/remote.log
```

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

## Part 2 — SNMP: asking for numbers

### The problem

Logs tell you what happened. They don't tell you how full a link is, or how fast its error counter
is climbing. For that, a monitoring server asks every router, every minute or so, for its
counters, and draws graphs.

**SNMP** is the protocol for those questions (RFC 3411 §3). The NMS is the **manager**; each router
runs an **agent** on UDP port 161. The manager sends a **GetRequest** naming the values it wants,
and the agent answers with a **Response** (RFC 3416 §4.2).

### How a value is named

Every value has an address in one worldwide tree, an **Object Identifier (OID)**. A **Management
Information Base (MIB)** is a document that defines one branch of that tree: what each value means
and its type. For example, `sysName.0` from SNMPv2-MIB (RFC 3418) is:

| Number | 1 | 3 | 6 | 1 | 2 | 1 | 1 | 5 | 0 |
|---|---|---|---|---|---|---|---|---|---|
| Name | iso | org | dod | internet | mgmt | mib-2 | system | sysName | the one instance |

A value that exists once ends in `.0`. A table row ends in its index instead: the Interfaces MIB
(IF-MIB, RFC 2863) numbers interfaces by `ifIndex`, so `ifName.16351` is one interface's name.

A **walk** reads a whole branch. The manager sends **GetNextRequest** ("what comes after this
OID?") again and again until the answers leave the branch. It's like reading a phone book by
asking, each time, "who's the next name after this one?"

```mermaid
sequenceDiagram
  participant N as nms (manager)
  participant R as r1 (agent)
  N->>R: GetNext ifName
  R->>N: ifName.1 = lo
  N->>R: GetNext ifName.1
  R->>N: ifName.2 = gre0
  Note over N,R: … until the next OID is outside ifName
```

### Who may ask: communities

SNMP version 2c (RFC 1901) has one check: the request carries a **community** string, and the
agent answers only if it knows it. An agent that doesn't know the community stays silent: no error,
just a timeout.

### r1's agent

FRR doesn't answer SNMP itself. On `r1`, net-snmp's agent `snmpd` does, reading
`/etc/snmp/snmpd.conf`. The lab started it with a short file taken from net-snmp's example
configuration; read it:

```bash on:r1
cat /etc/snmp/snmpd.conf
```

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

```vendors
ios-xe:
  cmd: snmp-server community lab-ro RO
  doc: https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9500-series-switches/224891-configure-snmpv2c-v3-on-catalyst-9000.html
```

Ask four values, then walk two branches (also in **Tests**):

```bash on:nms
snmpget -v2c -c lab-ro 192.168.2.1 sysName.0 sysUpTime.0 sysDescr.0 sysLocation.0
snmpget -v2c -c lab-ro -On 192.168.2.1 sysName.0
snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName
snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifHCInOctets
```

```text
SNMPv2-MIB::sysName.0 = STRING: r1
DISMAN-EVENT-MIB::sysUpTimeInstance = Timeticks: (416) 0:00:04.16
SNMPv2-MIB::sysDescr.0 = STRING: Linux r1 6.8.0-151-generic #151-Ubuntu SMP PREEMPT_DYNAMIC … aarch64
SNMPv2-MIB::sysLocation.0 = STRING: comms room
.1.3.6.1.2.1.1.5.0 = STRING: r1
IF-MIB::ifName.1 = STRING: lo
IF-MIB::ifName.2 = STRING: gre0
IF-MIB::ifName.3 = STRING: gretap0
IF-MIB::ifName.4 = STRING: erspan0
IF-MIB::ifName.5 = STRING: tunl0
IF-MIB::ifName.6 = STRING: pimreg
IF-MIB::ifName.7 = STRING: pim6reg
IF-MIB::ifName.16348 = STRING: eth0
IF-MIB::ifName.16351 = STRING: eth1
IF-MIB::ifName.16352 = STRING: eth2
```

### What happened

`-On` shows the OID as numbers: `.1.3.6.1.2.1.1.5.0`, the path in the table above. net-snmp printed
names because it has the MIB files; r1 only ever sent numbers. `sysUpTime` counts hundredths of a
second since the agent started: 4 seconds, because you just restarted it. `sysDescr` is the Linux
kernel's own description (`uname -a`).

The walk has ten rows, not two. On Linux, `ifIndex` is the kernel's interface number, the one
`ip link` prints first. `lo` is always 1. Rows 2 to 7 are tunnel and multicast devices the kernel
creates on its own (FRR's Protocol Independent Multicast (PIM) daemon adds the two `reg` ones). `eth0` to `eth2` have large numbers because
the kernel numbers interfaces across the whole machine, and the lab's host has made many
interfaces before these. Check one on `r1`:

```bash on:r1
cat /sys/class/net/eth1/ifindex
ip -s link show eth1
```

`16351`, and the `RX: bytes` under it is the number SNMP returns as `ifHCInOctets.16351`: the agent
reads the kernel's own counter. That 64-bit byte counter is what an NMS asks for twice, subtracts,
and divides by the interval to draw a traffic graph.

### What if you guess the community?

Be an attacker on the operations network. Press **nms: SNMP get with the community public** in
**Tests**. r1 answers `STRING: r1`. You never configured `public`: it's in net-snmp's example
configuration, and Task 2 opened the agent on an address anyone on `192.168.2.0/24` (and anyone
routed to it) can reach. Now ask for something outside the view:

```bash on:nms
snmpget -v2c -c public 192.168.2.1 IF-MIB::ifName.1
```

```text
IF-MIB::ifName.1 = No Such Object available on this agent at this OID
```

The view `systemonly` limits `public` to the `system` group, so it can't read interfaces. That
still tells an attacker the router's name, its exact kernel version and where it is. `public` is
the default on many devices, and scanners try it first. Keep this in mind for Part 4.

## Part 3 — Traps: the router speaks first

### The problem

Polling every minute means a failure can go unseen for a minute. Polling every second, on five
hundred routers, is a lot of questions with the same answer. So SNMP also lets the agent speak
first: a **trap** is a message the agent sends, unasked, to UDP port 162 when something happens
(RFC 3416 §4.2.6).

A trap carries a list of values. The first two are always the same (RFC 3416 §4.2.6):

| Value | What it says | Example |
|---|---|---|
| `sysUpTime.0` | when, in the agent's own uptime | `(1501) 0:00:15.01` |
| `snmpTrapOID.0` | which event, as an OID | `IF-MIB::linkDown` |
| then the event's own values | the details | `ifName.16351 = eth1` |

A trap gets no reply, so a lost one is lost for good. An **InformRequest** is the acknowledged
version; the agent resends until the manager answers.

### How net-snmp notices a link change

Routers with their own SNMP agent send `linkDown` the instant the hardware reports it. net-snmp is
a general agent for any Linux machine, so it does it differently: it **polls its own interface
table** and sends a trap when a value changes. That's the `iquerySecName` and `rouser internalUser`
lines: the agent asks itself questions, as the user `internalUser`. The one line
`linkUpDownNotifications yes` stands for four longer ones that check every 60 seconds:

| Line | What it does |
|---|---|
| `notificationEvent linkDownTrap linkDown ifIndex ifAdminStatus ifOperStatus ifName` | an event called `linkDownTrap`: send a `linkDown` trap carrying these four values |
| `monitor -r 5 -S -e linkDownTrap "link down" ifOperStatus != 1` | every 5 seconds (`-r 5`), check `ifOperStatus` on every interface; when it stops being `up(1)`, fire `linkDownTrap` |

`-S` skips the very first check when the agent starts, so you don't get a trap for every interface
that was already down at start-up (the tunnel devices always are). `!= 1` rather than `== 2`
matters on Linux: when the far end of a cable goes, the near end can report `lowerLayerDown(7)`
instead of `down(2)`, and both are failures.

```show
title: A failed link becomes a trap
text: "Simulated. The cable to pc1 fails; within five seconds r1 tells nms without being asked."
simulate:
  - {from: nms, to: r1, label: "GetRequest (every minute)", color: "#1c7ed6", at: 0}
  - {from: r1, to: nms, label: "Response", color: "#2b8a3e", at: 1}
  - {from: r1, to: pc1, label: "link fails", color: "#c92a2a", at: 2.5}
  - {from: r1, to: nms, label: "Trap: linkDown", color: "#c92a2a", at: 3}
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

**Predict:** besides the event's name, what will the linkDown trap need to carry for the NMS to
know *which* link failed?

Pull the pc1–r1 cable again, wait ten seconds, put it back, then press **nms: the traps received**
in **Tests**, or:

```bash on:nms
grep -oE "snmpTrapOID.0 = OID: [A-Za-z0-9:-]+" /var/log/snmptraps.log
grep linkDown /var/log/snmptraps.log | tail -n 1 | tr '\t' '\n'
```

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

### What happened

The restart itself sent the first trap: `coldStart`, the standard "I've just started, and my
counters began again from zero". An NMS uses it to know that a sudden drop in a counter is a
restart, not traffic going backwards. From now on every restart also sends `nsNotifyShutdown`
first, net-snmp's own "I'm stopping"; you'll see the pair after Task 4.

The linkDown trap carries the ifIndex `16351` and the name `eth1`, and admin `up` with operational
`down`: nobody shut it, it failed. That's exactly what the 2 a.m. outage needed. It came within 5
seconds of the pull, because that's how often the agent checks; with `linkUpDownNotifications yes`
it could have been a minute. A linkUp trap followed when the cable went back. The last value,
`snmpTrapEnterprise`, says which kind of agent sent it (`netSnmpAgentOIDs.10` is net-snmp on
Linux).

## Part 4 — SNMPv3, and what comes after MIBs

### The problem

Look at an SNMPv2c packet:

```bash on:nms
timeout 4 tcpdump -lni eth1 -A -c 2 udp port 161 & sleep 1; snmpget -v2c -c lab-ro 192.168.2.1 sysName.0; wait
```

`C="lab-ro"` is right there in the decode. The community is a password sent in the clear in every
packet, and anyone who captures one can use it. SNMPv1 and v2c have no other protection.

### The fix: users, keys and encryption

SNMPv3's **User-based Security Model (USM)** replaces the community with a named user and two keys
(RFC 3414):

| Security level | What it adds | Protects against |
|---|---|---|
| `noAuthNoPriv` | a user name only | nothing |
| `authNoPriv` | a hash-based message authentication code (HMAC) on every packet | forged or altered requests, replays |
| `authPriv` | encryption of the request, here Advanced Encryption Standard (AES) (RFC 3826) | anyone reading the values |

The authentication key signs each packet with Secure Hash Algorithm (SHA) 256 (RFC 7860). Each
packet also carries the agent's engine ID, boot count and time, so a captured packet can't be
replayed later (RFC 3414 §3.2). The first exchange you'll see is the manager learning those values.

### Where net-snmp keeps its users

net-snmp splits SNMPv3 users across two files:

- `/etc/snmp/snmpd.conf`, which you write, says what a user may do: `rouser mon priv` means `mon`
  may read, and only with `authPriv`.
- `/var/lib/net-snmp/snmpd.conf`, which the agent owns, holds the keys. You add a `createUser`
  line there with the passwords; when `snmpd` starts it turns them into keys, deletes your line
  and writes a `usmUser` line with the keys instead, so the passwords don't stay on disk.

Because `snmpd` rewrites that second file when it stops, stop it first, then edit, then start.

**Predict:** after Task 4, will `snmpget -l authNoPriv` (signed but not encrypted) as `mon` work?

**Task 4.** On `r1`, remove every v2c community, the factory `public` included, and add the
SNMPv3 user `mon` (HMAC-SHA-256, password `mon-auth-pass`; AES-128, password `mon-priv-pass`),
allowed to read with `authPriv` only.

```bash on:r1
snmpd-ctl stop
sed -i '/^ *rocommunity/d' /etc/snmp/snmpd.conf
echo 'rouser mon priv' >> /etc/snmp/snmpd.conf
echo 'createUser mon SHA-256 mon-auth-pass AES mon-priv-pass' >> /var/lib/net-snmp/snmpd.conf
snmpd-ctl start
grep -E 'usmUser|createUser' /var/lib/net-snmp/snmpd.conf | cut -c1-80
```

```vendors
ios-xe:
  cmd: |
    snmp-server group AuthPrivGroup v3 priv
    snmp-server user mon AuthPrivGroup v3 auth sha mon-auth-pass priv aes 128 mon-priv-pass
  doc: https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9500-series-switches/224891-configure-snmpv2c-v3-on-catalyst-9000.html
```

```text
# Only "createUser" tokens should be placed here by snmpd administrators.
usmUser 1 3 0x80001f8880780e3b6a3a350e6b00000000 "mon" "mon" NULL .1.3.6.1.6.3.1
```

The `createUser` line is gone; the `usmUser` line holds `mon`'s keys, tied to this agent's engine
ID (`0x80001f88…`). Now ask, three ways:

```bash on:nms
timeout 4 tcpdump -lni eth1 -c 4 udp port 161 & sleep 1; snmpget -v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass 192.168.2.1 sysName.0; wait
snmpget -v3 -l authNoPriv -u mon -a SHA-256 -A mon-auth-pass 192.168.2.1 sysName.0
snmpget -v2c -c public -t 1 -r 0 192.168.2.1 sysName.0
```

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

### What happened

The capture shows four packets. First, an empty request with no user (`U=""`) and a **Report**
back carrying r1's engine ID (`E=_80_00_1f_88…`, the same one as in the `usmUser` line): discovery.
Then the real request: `U="mon"`, flags `apr` (authenticated, private, report wanted), and
`[!scoped PDU]`, because tcpdump can't decrypt the body. The `authNoPriv` request got
`authorizationError`: `rouser mon priv` demands encryption, so a merely signed request is refused.
And `public` now times out: no community is left.

### MIBs and YANG

A MIB names a value for SNMP. Newer routers describe their state and configuration in **YANG**
models (Yet Another Next Generation, RFC 7950) instead. FRR does too: its management daemon,
`mgmtd`, answers questions by YANG path. The same interface, both ways:

```on:r1
show mgmt get-data /frr-interface:lib/interface[name="eth1"]/state
```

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

```bash on:nms
snmpget -v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass 192.168.2.1 IF-MIB::ifName.16351 IF-MIB::ifOperStatus.16351
```

| | SNMP and MIBs | YANG with gRPC Network Management Interface (gNMI) or Network Configuration Protocol (NETCONF) |
|---|---|---|
| Names | numbers: `.1.3.6.1.2.1.31.1.1.1.1.16351` | paths: `/frr-interface:lib/interface[name="eth1"]/state` |
| Coverage | what someone wrote a MIB for | what the vendor modelled, usually everything |
| Getting data | the manager polls | the router streams changes, as often as asked |
| Changing config | rarely used | the normal way, with transactions |

Both say interface 16351 is `eth1`. SNMP isn't going away: every device and monitoring tool speaks
it. But for new automation, YANG models and streaming are where vendors put their effort;
`17-automation` teaches them.

## Implementation notes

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
- **Silent rejections.** A wrong community gets no answer at all (a timeout), while a wrong SNMPv3
  key gets a Report naming the error. net-snmp prints the first as `Timeout` and the second as
  `Authentication failure`.
- **Other systems.** SR Linux and Cisco routers send RFC 5424 or their own format, log link changes
  as warnings without any debug, and send `linkDown` from the interface driver instead of polling.
  SR Linux also ships a factory `public` community, like net-snmp's example file.
- **The receivers.** `nms` runs a 15-line Python syslog receiver (`cat $(which syslog-recv)`) that
  writes each message exactly as it arrived, and net-snmp's `snmptrapd`.
- **Traffic** is a few hundred syslog packets and a handful of SNMP requests.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check services-logging-snmp-frr
```

## Further consideration

1. Syslog over UDP loses messages when a link is congested, which is exactly when you need them.
   What do syslog over TCP and over Transport Layer Security (TLS) (RFC 5425) fix, and what new
   problem does a reliable transport bring when the server is slow?
2. FRR only logs link changes as debug, and net-snmp polls every 5 seconds. What would you check
   before trusting either to page someone, and what could you add so a single lost message or trap
   doesn't mean a missed outage?
3. Your NMS polls 500 routers every 60 seconds. What decides the poll interval, and what do you
   miss between polls that streaming telemetry would show?
4. The SNMPv3 passwords for `mon` are the same on every router. What does an attacker who steals one
   router's `/var/lib/net-snmp/snmpd.conf` gain, and how would you rotate them?

## Reference

- [RFC 5424 §6.2.1](https://www.rfc-editor.org/rfc/rfc5424#section-6.2.1): the PRI, facilities and severities (Part 1)
- [RFC 3164 §4.1](https://www.rfc-editor.org/rfc/rfc3164#section-4.1): the BSD syslog format that BusyBox sends (Part 1)
- [RFC 5426 §3](https://www.rfc-editor.org/rfc/rfc5426#section-3): syslog over UDP, port 514, one message per datagram, no acknowledgement (Part 1)
- [FRR documentation: logging commands](https://docs.frrouting.org/en/latest/basic.html#basic-config-commands): `log syslog`, `log facility`, `show logging` (Part 1)
- [BusyBox syslogd](https://busybox.net/downloads/BusyBox.html#syslogd): `-R` remote logging, `-L` local copy (Part 1)
- [RFC 3411 §3](https://www.rfc-editor.org/rfc/rfc3411#section-3): the SNMP architecture, managers and agents (Part 2)
- [RFC 3416 §4.2](https://www.rfc-editor.org/rfc/rfc3416#section-4.2): Get, GetNext, Response, Trap (SNMPv2-Trap) and InformRequest, and the first two trap values (Parts 2 and 3)
- [RFC 3418](https://www.rfc-editor.org/rfc/rfc3418): SNMPv2-MIB, `sysName`, `sysUpTime`, `snmpTrapOID`, `coldStart` (Parts 2 and 3)
- [RFC 2863 §3.1.5 and §6](https://www.rfc-editor.org/rfc/rfc2863#section-6): IF-MIB, `ifIndex`, `ifName`, the 64-bit counters, linkDown and linkUp (Parts 2 and 3)
- [RFC 1901](https://www.rfc-editor.org/rfc/rfc1901): community-based SNMPv2 (Part 2)
- [snmpd.conf(5)](https://www.net-snmp.org/docs/man/snmpd.conf.html): `agentAddress`, `view`, `rocommunity`, `rouser`, `trap2sink`, `notificationEvent`, `monitor`, `createUser` (Parts 2–4)
- [RFC 3414 §3.2 and §5](https://www.rfc-editor.org/rfc/rfc3414#section-3.2): USM, security levels, engine ID discovery and timeliness (Part 4)
- [RFC 3826](https://www.rfc-editor.org/rfc/rfc3826): AES for USM privacy (Part 4)
- [RFC 7860](https://www.rfc-editor.org/rfc/rfc7860): HMAC-SHA-2 for USM authentication (Part 4)
- [RFC 7950 §1](https://www.rfc-editor.org/rfc/rfc7950#section-1): YANG (Part 4)
- [FRR documentation: mgmtd](https://docs.frrouting.org/en/latest/mgmtd.html): the management daemon and `show mgmt get-data` (Part 4)
- [net-snmp documentation](https://www.net-snmp.org/docs/man/): `snmpget`, `snmpwalk`, `snmptrapd` (Parts 2–4)
