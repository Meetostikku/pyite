# Watching devices: syslog and SNMP

## Before you start

Do `services-device-management` first: this lab reuses its idea of a router managed in the
`default` network instance, and its point that log timestamps are only as good as the clock.

## Scenario

Last month a link to the office failed at 2 a.m. and nobody knew until staff arrived at 8. The
router had written the failure into its own log, where nobody was looking. You'll fix that: `r1`
will send its log messages to a central server, answer questions about its counters, and report
a failed link the moment it happens.

`r1` is an SR Linux router. `nms` is the Network Management System (NMS): a small syslog receiver
and net-snmp's tools and trap receiver. `pc1` is a user in the office.

| Node | Role | Interfaces |
|---|---|---|
| `pc1` | office user | eth1 `192.168.1.10/24`, gateway `.1` |
| `r1` | the router you watch (SR Linux) | e1-1 `192.168.1.1/24` → pc1; e1-2 `192.168.2.1/24` → nms |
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
`4` warning (a link going down on `r1`), `5` notice (the link coming back), `6` informational (a
neighbour discovered, or a command typed at `r1`'s command line: `<182>`), `7` debug (detailed
traces for developers, normally switched off).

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
  - {from: r1, to: nms, label: "Trap: linkDown, ifIndex 16382", color: "#c92a2a", at: 2.4}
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

### What a message says

A message starts with a number in angle brackets, the **PRI** (Priority value). It packs two things into
one number: PRI = facility × 8 + severity (RFC 5424 §6.2.1).

- The **facility** says which part of the system wrote it: `auth` (4) for logins, `local0` to
  `local7` (16 to 23) for whatever the vendor chooses. SR Linux writes its own subsystems as
  `local6`.
- The **severity** says how bad it is, from 0 (emergency) to 7 (debug).

| Severity | Name | An example you'll see |
|---|---|---|
| 4 | warning | `Interface ethernet-1/1 is now down` |
| 5 | notice | `Interface ethernet-1/1 is now up` |
| 6 | informational | `LLDP remote peer added on interface ethernet-1/1` |

Severities 0 to 3 (emergency, alert, critical, error) are the ones that page someone at night.
A filter like "informational and above" means severities 0 to 6: everything except debug.

A syslog message is a line of text, not fixed-size fields: each part is separated by a space, and
`-` stands for "nothing here". One message from `r1`, taken apart (RFC 5424 §6):

| Part | In this message | Meaning |
|---|---|---|
| priority | `<180>` | facility × 8 + severity: 22 × 8 + 4 |
| version | `1` | the RFC 5424 format |
| timestamp | `2026-11-30T20:30:15.898847+00:00` | date, time to the microsecond, time zone |
| host name | `r1` | who sent it |
| app name | `sr_net_inst_mgr` | which program |
| process and message IDs | `-` `-` | process and message type, not given |
| structured data | `-` | optional `[name key="value"]` blocks, none here |
| message | `netinst\|2796\|…\|W: …` | the text, in SR Linux's own layout |

<details class="deeper"><summary>Going deeper: the two syslog formats</summary>

The older Berkeley Software Distribution (BSD) format (RFC 3164) is `<PRI>Mmm dd hh:mm:ss host tag: text`, with no year and no time
zone. RFC 5424 adds a version number, a full timestamp with time zone and fractions of a second,
and optional structured data in square brackets (`-` means none). SR Linux sends RFC 5424.

</details>

```show
title: Log messages leaving r1
text: "Live on r1 e1-2, after Task 1. One packet per message, all one way: nms never answers."
live:
  link: r1:e1-2
  filter: udp port 514
  label: syslog
```

**Task 1.** On `r1`, send log messages to `192.168.2.10` over UDP port 514, through the `default`
network instance: facility `local6` and facility `auth`, severity informational and above.

```on:r1
enter candidate
set / system logging network-instance default
set / system logging remote-server 192.168.2.10 transport udp
set / system logging remote-server 192.168.2.10 remote-port 514
set / system logging remote-server 192.168.2.10 facility local6 priority match-above informational
set / system logging remote-server 192.168.2.10 facility auth priority match-above informational
commit now
```

```vendors
junos:
  cmd: set system syslog host 192.168.2.10 any info
  doc: https://www.juniper.net/documentation/us/en/software/junos/network-mgmt/topics/topic-map/system-logging-on-a-single-chassis-system.html
```

Read what arrives, or press **nms: the last log messages** in **Tests**:

```bash on:nms
tail -n 5 /var/log/remote.log
```

```text
02:49:57 from 192.168.2.1: <182>1 2026-11-30T02:49:57.754857+00:00 r1 sr_cli - - -  debug|7253|7253|00003|I: common    |root|15|srl running / | info from state / system logging remote-server *
02:49:57 from 192.168.2.1: <181>1 2026-11-30T02:49:57.760681+00:00 r1 sr_aaa_mgr - - -  aaa|2632|3619|00024|N: Closed session 15 for user root from host <empty> in network-instance <base>
```

**Predict:** you're about to pull the pc1–r1 cable. Which PRI number will the message
`Interface ethernet-1/1 is now down` carry?

Pull it, wait five seconds, and put it back. Right-click the link on the topology, or:

```console
labctl link services-logging-snmp pc1:eth1 down
labctl link services-logging-snmp pc1:eth1 up
```

```bash on:nms
grep -E "now (down|up)" /var/log/remote.log | tail -n 6
```

### What happened

The down message arrived as `<180>`: 180 = 22 × 8 + 4, so facility 22 (`local6`) and severity 4
(warning). The up message is `<181>`, a notice: good news is less urgent than bad. The `1` after the
PRI is the RFC 5424 version, then a timestamp with microseconds and time zone, the host name `r1`
and the program that wrote it, `sr_chassis_mgr`. One cable pull wrote three messages, one per layer
(interface, subinterface, network instance), plus a fourth from Link Layer Discovery Protocol
(LLDP) losing its neighbour.

You'll also see a warning from `sr_grpc_server` every second. That's real-world noise: central
logging only helps if someone filters it, by severity, by program, or by text.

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

A value that exists once ends in `.0`. A table row ends in its index instead: the Interfaces MIB (IF-MIB, RFC 2863)
numbers interfaces by `ifIndex`, so `ifName.16382` is one interface's name.

A **walk** reads a whole branch. The manager sends **GetNextRequest** ("what comes after this
OID?") again and again until the answers leave the branch. It's like reading a phone book by
asking, each time, "who's the next name after this one?"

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

### Who may ask: communities

SNMP version 2c (RFC 1901) has one check: the request carries a **community** string, and the
agent answers only if it knows it. An agent that doesn't know the community stays silent: no error,
just a timeout.

```show
title: An SNMP get on the wire
text: "Live on r1 e1-2, after Task 2. A GetRequest from nms and a Response from r1, on udp 161."
live:
  link: r1:e1-2
  filter: udp port 161
  label: SNMP
```

**Predict:** r1 has interfaces ethernet-1/1 and ethernet-1/2. When you walk `ifName`, which
index numbers do you expect, and how many rows?

**Task 2.** On `r1`, run the SNMP agent in the `default` network instance and give it a read-only
community `lab-ro`.

```on:r1
enter candidate
set / system snmp access-group lab-ro security-level no-auth-no-priv
set / system snmp access-group lab-ro community-entry ro community lab-ro
set / system snmp network-instance default admin-state enable
commit now
```

```vendors
ios-xe:
  cmd: snmp-server community lab-ro RO
  doc: https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9500-series-switches/224891-configure-snmpv2c-v3-on-catalyst-9000.html
```

Ask three values, then walk two branches (also in **Tests**):

```bash on:nms
snmpget -v2c -c lab-ro 192.168.2.1 sysName.0 sysUpTime.0 sysDescr.0
snmpget -v2c -c lab-ro -On 192.168.2.1 sysName.0
snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName | head -n 4
snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifHCInOctets | head -n 4
```

```text
SNMPv2-MIB::sysName.0 = STRING: r1
DISMAN-EVENT-MIB::sysUpTimeInstance = Timeticks: (8200) 0:01:22.00
.1.3.6.1.2.1.1.5.0 = STRING: r1
IF-MIB::ifName.1 = STRING: ethernet-1/1.0
IF-MIB::ifName.16382 = STRING: ethernet-1/1
```

### What happened

`-On` shows the OID as numbers: `.1.3.6.1.2.1.1.5.0`, the path in the table above. net-snmp printed
names because it has the MIB files; r1 only ever sent numbers. `sysUpTime` counts hundredths of a
second since the agent started. In the walk, ifIndex numbers aren't 1, 2, 3, and there are about 60 rows: SR Linux lists every
port the hardware model has, and builds each index from the slot, port and subinterface. `ifHCInOctets` is a 64-bit byte counter; the NMS asks twice,
subtracts, and divides by the interval to draw a graph.

### What if you guess the community?

Be an attacker on the operations network. Press **nms: SNMP get with the community public** in
**Tests**. r1 answers. You never configured `public`: SR Linux ships an access group,
`SNMPv2-RO-Community`, with that community, and Task 2 opened the agent in `default`, where anyone
can reach it.

```on:r1
info / system snmp access-group SNMPv2-RO-Community
```

`public` is the default on many devices, and scanners try it first. Read-only still leaks your
interface names, addresses and neighbours. Keep this in mind for Part 4.

## Part 3 — Traps: the router speaks first

### The problem

Polling every minute means a failure can go unseen for a minute. Polling every second, on five
hundred routers, is a lot of questions with the same answer. So SNMP also lets the agent speak
first: a **trap** is a message the agent sends, unasked, to UDP port 162 when something happens
(RFC 3416 §4.2.6).

A trap carries a list of values. The first two are always the same (RFC 3416 §4.2.6):

| Value | What it says | Example |
|---|---|---|
| `sysUpTime.0` | when, in the agent's own uptime | `(7100) 0:01:11.00` |
| `snmpTrapOID.0` | which event, as an OID | `IF-MIB::linkDown` |
| then the event's own values | the details | `ifName.16382 = ethernet-1/1` |

A trap gets no reply, so a lost one is lost for good. An **InformRequest** is the acknowledged
version; the agent resends until the manager answers.

```show
title: A failed link becomes a trap
text: "Simulated. The cable to pc1 fails; r1 tells nms without being asked."
simulate:
  - {from: nms, to: r1, label: "GetRequest (every minute)", color: "#1c7ed6", at: 0}
  - {from: r1, to: nms, label: "Response", color: "#2b8a3e", at: 1}
  - {from: r1, to: pc1, label: "link fails", color: "#c92a2a", at: 2.5}
  - {from: r1, to: nms, label: "Trap: linkDown", color: "#c92a2a", at: 3}
```

**Task 3.** On `r1`, send traps to `192.168.2.10` through the `default` network instance, with the
community `lab-trap` that `nms` accepts.

```on:r1
enter candidate
set / system snmp trap-group nms network-instance default
set / system snmp trap-group nms destination nms address 192.168.2.10
set / system snmp trap-group nms destination nms security-level no-auth-no-priv
set / system snmp trap-group nms destination nms community-entry lab community lab-trap
commit now
```

```show
title: Traps on the wire
text: "Live on r1 e1-2, after Task 3. Pull the pc1–r1 cable and watch udp 162."
live:
  link: r1:e1-2
  filter: udp port 162
  label: Trap
```

**Predict:** besides the event's name, what will the linkDown trap need to carry for the NMS to
know *which* link failed?

Pull the pc1–r1 cable again, wait five seconds, put it back, then press **nms: the traps received**
in **Tests**, or:

```bash on:nms
tail -n 6 /var/log/snmptraps.log
```

```text
2026-11-30 02:50:23 192.168.2.1 [UDP: [192.168.2.1]:50005->[192.168.2.10]:162]:
DISMAN-EVENT-MIB::sysUpTimeInstance = Timeticks: (7100) 0:01:11.00	SNMPv2-MIB::snmpTrapOID.0 = OID: IF-MIB::linkDown	IF-MIB::ifIndex.16382 = INTEGER: 16382	IF-MIB::ifAdminStatus.16382 = INTEGER: up(1)	IF-MIB::ifOperStatus.16382 = INTEGER: down(2)	IF-MIB::ifName.16382 = STRING: ethernet-1/1
```

### What happened

The first trap, `warmStart`, came the moment you committed: the agent saying "I restarted". The
linkDown trap carries the ifIndex `16382`, and admin `up` with operational `down`: someone didn't
shut it, it failed. That's exactly what the 2 a.m. outage needed. A linkUp trap followed when the
cable went back. The syslog message from Part 1 said the same thing, in text meant for people; the
trap says it in OIDs meant for software.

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

**Predict:** after Task 4, will `snmpget -l authNoPriv` (signed but not encrypted) as `mon` work?

**Task 4.** On `r1`, add an access group `lab-v3` at security level `auth-priv` with user `mon`
(HMAC-SHA-256, password `mon-auth-pass`; AES-128, password `mon-priv-pass`), and remove every v2c
community, including the factory one.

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

```vendors
ios-xe:
  cmd: |
    snmp-server group AuthPrivGroup v3 priv
    snmp-server user mon AuthPrivGroup v3 auth sha mon-auth-pass priv aes 128 mon-priv-pass
  doc: https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9500-series-switches/224891-configure-snmpv2c-v3-on-catalyst-9000.html
```

```bash on:nms
timeout 4 tcpdump -lni eth1 -c 4 udp port 161 & sleep 1; snmpget -v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass 192.168.2.1 sysName.0; wait
snmpget -v3 -l authNoPriv -u mon -a SHA-256 -A mon-auth-pass 192.168.2.1 sysName.0
snmpget -v2c -c public -t 1 -r 0 192.168.2.1 sysName.0
```

### What happened

The capture shows four packets. First, an empty request with no user (`U=""`) and a **Report**
back carrying r1's engine ID: discovery. Then the real request: `U="mon"` and `[!scoped PDU]`,
because tcpdump can't decrypt the body. The `authNoPriv` request got
`authorizationError`: the group demands encryption, so a merely signed request is refused. And
`public` now times out.

### MIBs and YANG

A MIB names a value for SNMP. Newer routers describe all their state and configuration in **YANG**
models (Yet Another Next Generation, RFC 7950), which SR Linux's own command line reads. The same byte counter, both ways:

```on:r1
info from state / interface ethernet-1/1 statistics in-octets | as json
```

```bash on:nms
snmpget -v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass 192.168.2.1 IF-MIB::ifHCInOctets.16382
```

| | SNMP and MIBs | YANG with gRPC Network Management Interface (gNMI) |
|---|---|---|
| Names | numbers: `.1.3.6.1.2.1.31.1.1.1.6.16382` | paths: `/interface[name=ethernet-1/1]/statistics/in-octets` |
| Coverage | what someone wrote a MIB for | everything the router has |
| Getting data | the manager polls | the router streams changes, as often as asked |
| Changing config | rarely used | the normal way, with transactions |

SNMP isn't going away: every device and monitoring tool speaks it. But for new automation, YANG
models and gNMI streaming are where vendors put their effort; `17-automation` teaches them.

## Implementation notes

- **The factory community.** SR Linux 25.10 has `access-group SNMPv2-RO-Community` with community
  `public` in its default configuration. It's harmless while SNMP runs only in `mgmt`; turning on
  `system snmp network-instance default` exposes it on every routed interface.
- **Syslog format.** `info from state / system logging remote-server *` shows
  `format RSYSLOG_SyslogProtocol23Format`: SR Linux relays through rsyslog, and that is rsyslog's
  name for RFC 5424.
- **ifIndex.** SR Linux numbers interfaces by slot, port and subinterface, so they're large and
  have gaps. Never store an ifIndex as an interface's name; walk `ifName` to map them.
- **Silent rejections.** A wrong community gets no answer at all (a timeout), while a wrong SNMPv3
  key gets a Report naming the error. net-snmp prints the first as `Timeout` and the second as
  `Authentication failure`.
- **The receivers.** `nms` runs a 15-line Python syslog receiver (`cat $(which syslog-recv)`) that
  writes each message exactly as it arrived, and net-snmp's `snmptrapd`.
- **Traffic** is a few hundred syslog packets and a handful of SNMP requests.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check services-logging-snmp
```

## Further consideration

1. Syslog over UDP loses messages when a link is congested, which is exactly when you need them.
   What do syslog over TCP and over Transport Layer Security (TLS) (RFC 5425) fix, and what new
   problem does a reliable transport bring when the server is slow?
2. Your NMS polls 500 routers every 60 seconds. What decides the poll interval, and what do you
   miss between polls that streaming telemetry would show?
3. Traps can be lost and informs cost a reply each. For a link failure, which would you use, and
   what would you do so a lost trap doesn't mean a missed outage?
4. The SNMPv3 passwords for `mon` are the same on every router. What does an attacker who steals one
   router's configuration gain, and how would you rotate them?

## Reference

- [RFC 5424 §6.2.1](https://www.rfc-editor.org/rfc/rfc5424#section-6.2.1): the PRI, facilities and severities, the message header (Part 1)
- [RFC 3164 §4.1](https://www.rfc-editor.org/rfc/rfc3164#section-4.1): the older BSD syslog format (Part 1)
- [RFC 5426 §3](https://www.rfc-editor.org/rfc/rfc5426#section-3): syslog over UDP, port 514, one message per datagram, no acknowledgement (Part 1)
- [RFC 3411 §3](https://www.rfc-editor.org/rfc/rfc3411#section-3): the SNMP architecture, managers and agents (Part 2)
- [RFC 3416 §4.2](https://www.rfc-editor.org/rfc/rfc3416#section-4.2): Get, GetNext, Response, Trap (SNMPv2-Trap) and InformRequest, and the first two trap values (Parts 2 and 3)
- [RFC 3418](https://www.rfc-editor.org/rfc/rfc3418): SNMPv2-MIB, `sysName`, `sysUpTime`, `snmpTrapOID` (Parts 2 and 3)
- [RFC 2863 §3.1.5 and §6](https://www.rfc-editor.org/rfc/rfc2863#section-6): IF-MIB, `ifIndex`, `ifName`, the 64-bit counters, linkDown and linkUp (Parts 2 and 3)
- [RFC 1901](https://www.rfc-editor.org/rfc/rfc1901): community-based SNMPv2 (Part 2)
- [RFC 3414 §3.2 and §5](https://www.rfc-editor.org/rfc/rfc3414#section-3.2): USM, security levels, engine ID discovery and timeliness (Part 4)
- [RFC 3826](https://www.rfc-editor.org/rfc/rfc3826): AES for USM privacy (Part 4)
- [RFC 7860](https://www.rfc-editor.org/rfc/rfc7860): HMAC-SHA-2 for USM authentication (Part 4)
- [RFC 7950 §1](https://www.rfc-editor.org/rfc/rfc7950#section-1): YANG (Part 4)
- [SR Linux 25.7 Configuration Basics: Logging](https://documentation.nokia.com/srlinux/25-7/books/config-basics/logg.html): remote servers, facilities and priorities, local6, RFC 5424 format (Part 1)
- [SR Linux 25.7 System Management: SNMP](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/snmp.html): network instances, access groups, communities, SNMPv3 users and trap groups (Parts 2–4)
- [net-snmp documentation](https://www.net-snmp.org/docs/man/): `snmpget`, `snmpwalk`, `snmptrapd` (Parts 2–4)
