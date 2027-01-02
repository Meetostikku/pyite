# Polling interface tables with GetBulk

## Introduction

**Recap.** `snmp-primer` told the story of the Simple Network Management Protocol (SNMP) and its three versions, and `snmp-reading-mibs` showed how a Management Information Base (MIB) names each value and lays out a table. This lab is the first hands-on one of the module: it reads those tables from live routers.

**What polling is, and the problem it solves.** A traffic graph is a series of readings of the same counters, taken on a schedule: every few minutes, a poller asks each router for the byte counters of every interface. On a router with a handful of interfaces that is a few values. On hundreds of routers with hundreds of interfaces each, the cost of asking for one value at a time, a request and a response each, becomes the cost of monitoring. SNMP's answer is an operation that reads many rows of a table in one request, GetBulk, and this lab measures what it saves.

**Where GetBulk and the tools came from.** The GetBulkRequest was already defined in April 1993, in the protocol operations of party-based SNMPv2, the first SNMPv2 design (`snmp-primer`), by J. Case, K. McCloghrie, M. Rose and S. Waldbusser ([Request for Comments (RFC) 1448 §4.2.3](https://www.rfc-editor.org/rfc/rfc1448.html)).

net-snmp's roots go back to 1992 at Carnegie Mellon University (CMU), where the network group led by Steve Waldbusser wrote an SNMP suite with a library, simple commands and an agent. Wes Hardaker, a system administrator at the University of California, Davis, extended that agent and released it in 1995 as ucd-snmp; in late 2000 the project took the name Net-SNMP and moved to SourceForge, and version 5.0 followed in April 2002 ([Net-SNMP: History](http://www.net-snmp.org/about/history.html)).

**Where it's used today.** Reading interface counters on a schedule is still SNMP's most common job: the Internet Engineering Task Force's (IETF) 2012 overview of its management standards says counters have been especially useful for the bytes and packets going in and out of interfaces ([RFC 6632 §2.1.2](https://www.rfc-editor.org/rfc/rfc6632.html#section-2.1.2)). Prometheus's SNMP exporter, which `tel-lab-compare` uses, walks devices with SNMPv2 GetBulk by default, asks for 25 values per request unless told otherwise, and falls back to GetNext for SNMPv1 ([Prometheus SNMP Exporter](https://github.com/prometheus/snmp_exporter), [its generator's documentation](https://github.com/prometheus/snmp_exporter/blob/main/generator/README.md)).

**Where this lab fits.** This is lab 1 of the five-lab series `snmp-scale`, and the first hands-on lab of the SNMP module. It opens the agents to the management station, reads a whole table two ways, and turns two readings into a rate. The next lab, `snmp-scale-wrap`, asks what happens to that rate when a counter wraps or an agent restarts.

## Before you start

- `services-logging-snmp-frr` (or `services-logging-snmp`): SNMP Get and walk, communities, and how a MIB names values. This series starts past them.
- `snmp-reading-mibs`: how a MIB module describes a table, its index and its counter columns.

The five labs of this series refer to each other by number: lab 1 is this one, lab 2 is about counter width, lab 3 about SNMPv3, lab 4 about traps and informs, and lab 5 about AgentX.

## Scenario

Your team is moving monitoring off a spreadsheet of hand-run commands. Two FRRouting (FRR) routers, `r1` and `r2`, run net-snmp's agent. `nms` is the management station: it will poll their interface tables every few minutes and draw traffic graphs. Today `nms` can only reach `r1`'s agent, and nobody knows what one full poll of an interface table costs. By the end, `nms` polls both routers, reads a whole table in a handful of packets, and turns two counter readings into a traffic rate that you can check against what `pc1` is really sending.

| Node | Role | Interfaces |
|---|---|---|
| `pc1` | office host, sends a steady 8 Mbit/s to `nms` | eth1 `192.168.1.10/24` → r1 |
| `r1` | router AS65001, SNMP agent | eth1 `192.168.1.1/24` → pc1; eth2 `192.168.2.1/24` → nms; eth3 `10.0.1.0/31` → r2; lo `10.255.0.1` |
| `r2` | router AS65002, SNMP agent | eth1 `10.0.1.1/31` → r1; lo `10.255.0.2` |
| `nms` | management station: net-snmp tools, `snmptrapd` | eth1 `192.168.2.10/24` → r1 |

`r1` and `r2` run Open Shortest Path First (OSPF) between them and an eBGP session (AS65001 to AS65002). The test secret in this lab is the SNMP community `lab-ro`.

## Concepts for this lab

### An agent answers whoever its configuration allows

SNMP has two roles, defined in Request for Comments (RFC) 3411. The **manager** asks, and the **agent** on each device answers. Here the agent is net-snmp's `snmpd`, a Linux program on each FRR router, so it is configured in `/etc/snmp/snmpd.conf`, not in FRR. Before an agent sends a single byte back, it checks whether it is listening on the destination address and whether the caller's community and source address match its rules; these two lines set that boundary:

| Line | What it does | Example |
|---|---|---|
| `agentAddress` | which address and User Datagram Protocol (UDP) port `snmpd` listens on | `udp:161` (every address) or `udp:127.0.0.1:161` (only the router itself) |
| `rocommunity` | a read-only community, and from which source it is accepted | `rocommunity lab-ro 192.168.2.10` |

A community is a shared word sent in clear text in every SNMPv1 and SNMPv2c packet, so it isn't a password. The source address after it narrows who may use it.

An agent that doesn't accept a request says nothing at all: the manager sees a timeout, never "access denied". That silence is what the standard specifies: when authentication fails, the entity notes the failure, possibly generates a trap, and discards the datagram ([RFC 1157 §4.1](https://www.rfc-editor.org/rfc/rfc1157.html#section-4.1)), and RFC 3584 §5.2.1 applies the same rule to an unknown community. The RFCs don't say why.

The effect is that a legitimate engineer cannot tell a wrong community or blocked source from a dead link without looking at a capture, as you will see in Part 1. Lab 3 replaces communities with SNMPv3 users.

### Walking a table: GetNext, one row at a time

A table in a MIB is a set of columns, and each cell's Object Identifier (OID) is the column's OID plus the row's index. The interface tables are indexed by **ifIndex**, a number the agent gives each interface (RFC 2863). A manager doesn't know which indexes exist, because they are not necessarily contiguous (RFC 2863 §3.1.5), so it **walks**.

The manager sends a GetNextRequest for the column, gets back the first cell and its OID, then asks for the next one after that, until the answer is outside the column ([RFC 3416 §4.2.2](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.2)). The agent only has to find the next name in lexicographic order, so it needs no notion of where a table ends. The cost is that every value takes a request and a response.

### GetBulk: many GetNexts in one request

SNMPv2 added the **GetBulkRequest**, whose stated purpose is the efficient and rapid retrieval of large tables (RFC 3416 §4.2.3). A single request asks for several GetNext steps in a row. It carries two numbers:

| Field | Meaning | net-snmp option |
|---|---|---|
| non-repeaters (N) | the first N OIDs in the request get one GetNext each | `-Cn` (default 0) |
| max-repetitions (M) | each remaining OID gets up to M GetNexts, all in one response | `-Cr` (default 10) |

So one request can bring back N + M × R values, where R is the number of remaining OIDs. `snmpbulkwalk` repeats that until it leaves the table. Because max-repetitions is an upper bound, if the full answer would overflow the maximum message size, the agent drops values from the end and sends what fits instead of failing with a tooBig error ([RFC 3416 §4.2.3](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.3)). GetBulk doesn't exist in SNMPv1: a manager talking SNMPv1 has to fall back to GetNext (RFC 3584 §4.2.1).

### A counter is only useful as a difference

`ifHCInOctets` counts every byte an interface has received since some moment nobody knows. [RFC 2578 §7.1.6](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.1.6) says a counter has no defined starting value, so "a single value of a Counter has (in general) no information content". The RFC doesn't say why counters are totals and not rates. The effect is that the agent holds nothing per poller: any number of managers can read the same counter on their own schedules.

The rate is the difference between two readings divided by the time between them. The time comes from `sysUpTime`, the agent's own clock in hundredths of a second, read in the same request as the counter, so both come from the same response. Lab 2 covers what happens when a counter wraps or restarts.

## Part 1 — A second agent, for one manager only

### The idea

`r2`'s agent listens only on `127.0.0.1` and accepts `lab-ro` only from the router itself, so `nms` gets a timeout. You'll open it to `nms`, and only to `nms`. Requests from `nms` to `r2` cross `r1` (OSPF gives `nms` a route to `10.255.0.2`), so the r1–r2 link carries them.

```show
title: nms asks r2 for its name, across r1
text: "Watch r1–r2 with the SNMP preset while you run the get below. Before Task 1 you'll see only the request; after it, the response too."
live:
  link: r1:eth3
  filter: SNMP
tables:
  "r2: snmpd":
    columns: [setting, now]
    rows:
      - [listens on, 127.0.0.1 only]
      - [lab-ro accepted from, the router itself]
simulate:
  - caption: "nms sends a get for sysName.0 to 10.255.0.2, r2's loopback. OSPF gives nms a route there, so the request crosses r1 and the r1–r2 link."
    send: [{path: [nms, r1, r2], label: get sysName.0, color: "#1c7ed6"}]
  - caption: "Task 1's goal: r2's agent listens on every address, and accepts lab-ro only from nms, 192.168.2.10."
    tables: {"r2: snmpd": {set: [[listens on, "udp:161, every address"], [lab-ro accepted from, 192.168.2.10 (nms)]]}}
  - caption: "Then the same get is answered, back along the same path."
    send:
      - {path: [nms, r1, r2], label: get sysName.0, color: "#1c7ed6"}
      - {path: [r2, r1, nms], label: "sysName.0 = r2", color: "#2b8a3e", at: 1.6}
```

**Predict.** Before you change anything, run this on `nms`. What will it print, and how long will it take?

```bash on:nms
snmpget -v2c -c lab-ro -t 2 -r 1 10.255.0.2 sysName.0
```

It waits `-t 2` seconds, tries once more (`-r 1`), and prints `Timeout: No Response from 10.255.0.2.` The request reached `r2`, but nothing on `r2` listens on that address.

**Task 1.** On `r2`, make the agent listen on every address and accept the community `lab-ro` only from `nms`. Edit the two lines, then restart `snmpd`:

```bash on:r2
sed -i -e 's/^agentAddress .*/agentAddress  udp:161/' \
       -e 's/^rocommunity lab-ro .*/rocommunity lab-ro 192.168.2.10/' /etc/snmp/snmpd.conf
snmpd-ctl restart
```

- `sed -i` edits the file in place; each `-e` replaces one whole line.
- `udp:161` means UDP port 161 on every address of `r2`.
- `192.168.2.10` after the community is the only source allowed to use it.
- `snmpd-ctl` is this lab's service command for `snmpd` (the lab writes it at start; `cat /usr/local/bin/snmpd-ctl` shows it).

Run the same `snmpget` on `nms` again, and then from `pc1`:

```bash on:pc1
snmpget -v2c -c lab-ro -t 2 -r 1 10.255.0.2 sysName.0
```

### What happened

`nms` now gets `SNMPv2-MIB::sysName.0 = STRING: r2`, and `pc1` still gets a timeout, though it knows the community. The agent checked the request's source address against the `rocommunity` line and dropped it without a reply. A timeout therefore means one of four things: no route, nothing listening, a wrong community, or the wrong source. That is why the troubleshooting lab starts from a capture: a request that leaves `nms` and gets no response points at the agent's configuration, and a request that never arrives points at the path.

```quiz
question: "pc1 sends a correct community to r2's agent and gets a timeout. Why no error message?"
choices:
  - text: "An SNMPv1 or v2c agent stays silent for a request it doesn't accept, so the manager only sees a timeout"
    correct: true
    why: "The agent drops requests whose community or source it doesn't accept; nothing goes back."
  - text: "pc1's request never reached r2"
    why: "It did: r1 routes it there. The live card on r1–r2 shows it arriving."
  - text: "The agent answered with an authorizationError that snmpget hides"
    why: "snmpget prints errors it receives. In v2c there is nothing to receive here."
```

## Part 2 — One table, two ways to read it

### The idea

The interface extension table `ifXTable` ([RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html)) holds `ifName`, the 64-bit counters and the speed of every interface. On `r1` it has 18 columns of 5 interfaces each: 90 values. How many packets does reading it cost?

```show
title: GetNext against GetBulk, for r1's ifXTable
text: "Numbers from a run of this lab: 90 values, captured on nms eth1."
simplifies: "Three of the requests in each walk are drawn; the counts in the captions are the whole walk."
scene:
  type: ladder
  parties: [{nms: "nms (manager)"}, {r1: "r1 (agent)"}]
  from: "snmp-scale-poll, net-snmp 5.9.4, tcpdump on nms eth1"
simulate:
  - caption: "snmpwalk sends a GetNextRequest for the table and gets one value back: lo's ifName, with its full OID."
    send:
      - {from: nms, to: r1, label: "GetNext ifXTable", pdu: {proto: SNMP GetNextRequest, OID: "1.3.6.1.2.1.31.1.1"}}
      - {from: r1, to: nms, label: "ifName.1 = lo", pdu: {proto: SNMP Response, OID: "ifName.1", Value: lo}}
  - caption: "It asks for the next OID after that one, and gets eth0's name. One round trip per value."
    send:
      - {from: nms, to: r1, label: "GetNext ifName.1"}
      - {from: r1, to: nms, label: "ifName.13717 = eth0"}
  - caption: "The whole table took 91 requests and 91 responses: 182 packets. The 91st answer is outside the table, which is how the walk knows it is done."
    mark: {nms: "182 packets"}
  - caption: "snmpbulkwalk asks once with max-repetitions 10 and gets ten values back in one response."
    send:
      - {from: nms, to: r1, label: "GetBulk N=0 M=10", pdu: {proto: SNMP GetBulkRequest, Non-repeaters: "0", Max-repetitions: "10", OID: "1.3.6.1.2.1.31.1.1"}, new: [Max-repetitions]}
      - {from: r1, to: nms, label: "10 values"}
  - caption: "The same 90 values took 10 requests and 10 responses: 20 packets. With max-repetitions 50 it took 4 packets; with 5, it took 38."
    mark: {nms: "20 packets"}
```

**Task 2.** On `nms`, read `r1`'s whole `ifXTable` with GetBulk, 25 values per response, and keep the result in `/root/r1-ifxtable.txt` for the next Parts:

```bash on:nms
snmpbulkwalk -v2c -c lab-ro -Cr25 192.168.2.1 IF-MIB::ifXTable > /root/r1-ifxtable.txt
grep -E 'ifName|ifHCInOctets' /root/r1-ifxtable.txt
```

- `-Cr25` sets max-repetitions to 25 (the default is 10).
- `IF-MIB::ifXTable` is the table's name; net-snmp turns it into `1.3.6.1.2.1.31.1.1` using the MIB files in `/usr/share/snmp/mibs`.

**Observe.** Open **Capture** on r1–nms (`r1 eth2`) with the **SNMP** preset and run the walk again, then the same walk with `snmpwalk` (GetNext). Count the packets each one sends.

### What happened

The values are the same; the cost isn't. GetNext pays one round trip per value, so on a router with 400 interfaces and 18 columns, a single poll is about 7,200 round trips. GetBulk packs up to M values into each response, limited by the response's size: an answer that would be too big to send is cut short, and the manager asks again from where it ended ([RFC 3416 §4.2.3](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.3)). A large M saves round trips, but makes each response bigger and the agent's work per request longer.

Look at your file's indexes: `ifName.13719 = STRING: eth1`, or another number. The agent gives each interface an `ifIndex` when it starts. [RFC 2863 §3.1.5](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.5) only asks that it "remain constant at least from one re-initialization" of the agent to the next. In this lab they are the Linux kernel's interface numbers, which change on every start. That's why a poller reads `ifName` first and maps names to indexes, every time it starts, rather than storing `13719` in its configuration.

<details class="deeper"><summary>Going deeper: tuning max-repetitions and the cost of overshoot</summary>

Setting max-repetitions too low wastes round trips; setting it very high has two effects. First, a response is bounded by message size: over UDP, [RFC 3417 §3.2](https://www.rfc-editor.org/rfc/rfc3417.html#section-3.2) requires an entity to accept messages up to 484 octets and recommends up to 1,472 octets (what fits in a 1,500-byte Ethernet frame after a 20-byte IPv4 header and an 8-byte UDP header). When a response would exceed the limit, RFC 3416 §4.2.3 removes variable bindings from the end, so a request for 200 repetitions can return fewer. The RFC also lets a responder cut short a request with many repetitions that needs significantly more processing time than a normal request.

Second, the agent has no idea where your table or column ends; it only knows lexicographic OID order. If a router has 5 interfaces and you ask for max-repetitions 50 on a single column, the agent walks past all 5 rows into the next columns and returns the extra values, which the manager discards. That wasted work and those wasted bytes are called **overshoot**.

</details>

```quiz
question: "A poller sends GetBulk with non-repeaters 1, max-repetitions 20 and three OIDs: sysUpTime, ifName, ifHCInOctets. At most how many values can come back?"
choices:
  - text: "41: one for the non-repeater (the object after sysUpTime, which is sysUpTime.0), then 20 each for the two columns"
    correct: true
    why: "N + M × R = 1 + 20 × 2."
  - text: "60: 20 for each of the three OIDs"
    why: "Non-repeaters 1 means the first OID gets a single GetNext."
  - text: "20 in all"
    why: "Max-repetitions applies to each repeating OID, not to the whole response."
```

```quiz
question: "Why read ifName on every start, instead of keeping ifIndex 13719 in the poller's configuration?"
choices:
  - text: "The agent may number interfaces differently after it restarts, so 13719 could be another interface or none"
    correct: true
    why: "RFC 2863 only promises ifIndex stays the same until the agent is re-initialized."
  - text: "ifIndex values are secret and need SNMPv3"
    why: "They're ordinary values any reader of the table sees."
  - text: "GetBulk can't read a single index"
    why: "It can; the issue is that the index itself may change."
```

## Part 3 — From two readings to a rate

### The idea

`pc1` sends `nms` a steady stream: iperf3, UDP, 8 Mbit/s of payload in 1,200-byte datagrams. Every datagram crosses `r1`'s eth1, so `ifHCInOctets` for eth1 climbs by every byte of it. Read the counter twice, 30 seconds apart, and the difference is the traffic.

What will the counter show: 8 Mbit/s, or more? Each datagram is 1,200 bytes of data plus an 8-byte UDP header, a 20-byte IPv4 header and a 14-byte Ethernet header: 1,242 bytes. Linux counts the frame without its checksum, so expect 8 × 1,242 ÷ 1,200 ≈ 8.28 Mbit/s. In a 30-second reading of this lab, `pc1`'s own eth1 sent 31,055,310 bytes in 25,007 frames: 8,281,416 bit/s.

```show
title: Two polls, one rate
text: "The arithmetic a poller does every interval, on readings from a run of this lab."
simplifies: "Two polls of one counter; a real poller reads many interfaces in one GetBulk."
scene:
  type: terminal
  host: "nms"
  prompt: "#"
  from: "snmp-scale-poll, net-snmp 5.9.4, 30 s apart"
simulate:
  - caption: "The first poll asks for the agent's uptime and eth1's 64-bit byte counter in one request. -Ot prints the uptime as raw hundredths of a second."
    run:
      cmd: "snmpget -v2c -c lab-ro -Oqvt 192.168.2.1 sysUpTime.0 IF-MIB::ifHCInOctets.13719"
      out: |
        155150
        4585868848
      hl: {"4585868848": info}
  - caption: "Thirty seconds later, the same request."
    run:
      cmd: "snmpget -v2c -c lab-ro -Oqvt 192.168.2.1 sysUpTime.0 IF-MIB::ifHCInOctets.13719"
      out: |
        158152
        4616936508
      hl: {"4616936508": info}
  - caption: "Bytes are the difference of the counters, 31,067,660; seconds are the difference of the uptimes, which count hundredths: 3,002, so 30.02 s. Bits per second are bytes × 8 ÷ seconds: about 8.3 Mbit/s, as predicted."
    run:
      cmd: "echo $(( (4616936508 - 4585868848) * 8 * 100 / (158152 - 155150) ))"
      out: "8279189"
      hl: {"8279189": ok}
```

**Task 3.** On `nms`, poll `r1`'s eth1 twice, 30 seconds apart, and write its input rate in bits per second, a plain number, to `/root/r1-eth1-bps.txt`. Find eth1's index in your table file first:

```bash on:nms
i=$(awk -F'[. ]' '/ifName\./ && $NF=="eth1" {print $2}' /root/r1-ifxtable.txt); echo "eth1 is ifIndex $i"
set -- $(snmpget -v2c -c lab-ro -Oqvt 192.168.2.1 sysUpTime.0 IF-MIB::ifHCInOctets.$i); t1=$1 c1=$2
sleep 30
set -- $(snmpget -v2c -c lab-ro -Oqvt 192.168.2.1 sysUpTime.0 IF-MIB::ifHCInOctets.$i); t2=$1 c2=$2
echo $(( (c2 - c1) * 8 * 100 / (t2 - t1) )) | tee /root/r1-eth1-bps.txt
```

- `awk -F'[. ]'` splits each line at dots and spaces, so in `IF-MIB::ifName.13719 = STRING: eth1` field 2 is the index and the last field the name.
- `-Oqvt` prints only the values (`q`, `v`), and TimeTicks as a plain number of hundredths (`t`), so the shell can do arithmetic with them.
- `set --` puts the two values into `$1` and `$2`.
- The last line multiplies by 100 because the uptimes are in hundredths of a second.

### What happened

You should see about 8,280,000. The agent didn't measure a rate; it only handed out a total, and your two readings made the rate. Every poller works this way, and three things follow from it:

1. **The interval is the resolution.** A 5-minute poll shows a 10-second burst as a slightly higher 5-minute average. Lab 2's counter wraps and `obs-telemetry`'s 1-second streams come back to this.
2. **Time must come from the same place as the counter.** `nms`'s own clock says when the response arrived, after a network delay that varies. `sysUpTime` says when the agent read it, which is why both values come from one request.
3. **A missed poll costs nothing.** The next reading still has the whole total, so the rate over the longer gap is still right. That is the difference between polling a counter and receiving events: lose a trap and the event is gone (lab 4).

```quiz
question: "Two polls 60 s apart read ifHCInOctets 1,000,000 and 8,500,000. What is the average rate?"
choices:
  - text: "1 Mbit/s"
    correct: true
    why: "7,500,000 bytes × 8 ÷ 60 s = 1,000,000 bit/s."
  - text: "125 kbit/s"
    why: "That is bytes per second; multiply by 8 for bits."
  - text: "8.5 Mbit/s"
    why: "A single reading means nothing; the rate comes from the difference."
```

## Summary

- An agent answers only when it listens on the destination address and accepts both the community and the source; you opened r2's agent to one manager, and every other host still gets silence.
- A timeout means no route, nothing listening, a wrong community or a wrong source, and a capture tells a path problem from a configuration problem.
- A GetNext walk costs one round trip per value: 182 packets for the 90 values of r1's interface extension table, against 20 packets for GetBulk with max-repetitions 10.
- One GetBulk brings back at most N + M × R values, and the agent sends fewer when the response would be too big.
- An ifIndex can change when the agent restarts, so a poller reads the interface names first and maps them to indexes on every start.
- A single counter reading says nothing; the rate is the difference of two readings times 8, divided by the seconds between them, taken from the agent's own uptime in the same request.
- The rate you measured, about 8.28 Mbit/s, is higher than the 8 Mbit/s of payload because the counter includes each packet's headers.
- The poll interval sets the resolution, and a missed poll costs nothing, because the next reading still has the whole total.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Manager | The side that asks for values, here the management station | An agent answers whoever its configuration allows |
| Agent | The program on each device that answers | An agent answers whoever its configuration allows |
| Community | A shared word sent in clear text in every SNMPv1 and SNMPv2c packet | An agent answers whoever its configuration allows |
| Walk | Reading a table by asking for the next object until the answer is outside it | Walking a table: GetNext, one row at a time |
| ifIndex | The number the agent gives each interface, and the index of the interface tables | Walking a table: GetNext, one row at a time |
| GetNext | A request for the first object after a given OID | Walking a table: GetNext, one row at a time |
| GetBulk | One request for many GetNext steps in a row | GetBulk: many GetNexts in one request |
| Non-repeaters (N) | How many OIDs at the start of the request get one GetNext each | GetBulk: many GetNexts in one request |
| Max-repetitions (M) | The most GetNexts each remaining OID gets in one response | GetBulk: many GetNexts in one request |
| Overshoot | Values past the end of the table that the agent returns and the manager discards | Part 2 |
| sysUpTime | The agent's own clock, in hundredths of a second | A counter is only useful as a difference |

## Verify

```console
labctl check snmp-scale-poll
```

## Implementation notes

<details class="deeper"><summary>Going deeper: net-snmp on FRR, and other vendors</summary>

- On FRR routers the agent is net-snmp's `snmpd`, a separate Linux program, as on Cumulus Linux and SONiC. FRR itself has no SNMP agent; lab 5 shows how its daemons plug their own MIBs into `snmpd` through AgentX.
- net-snmp reads the interface counters from the Linux kernel, the same numbers `ip -s link` shows; `hostnet-monitoring` reads them that way.
- On Nokia SR Linux, SNMP is configured under `system snmp` with access groups and a network instance to listen in; on Cisco routers with `snmp-server community`. The protocol on the wire is the same, which is the point of a standard.

</details>

## Security lens

- A community travels in clear text in every request (Part 1's capture shows it). Anyone on the path can read it and reuse it. Lab 3 moves to SNMPv3.
- The source restriction is the only thing keeping `pc1` out today. Check it from a host that should be refused (`snmpget` from `pc1` must time out), not only from the one that should work.
- An agent that answers every address also answers on interfaces facing users. Listen only where managers are, or filter UDP 161 in front of it (`services-acls-frr`).
- A full table walk is cheap for the manager and not for the agent. Many managers walking big tables with a huge max-repetitions can load a router's processor; give each manager its own interval and limits.

## Further consideration

1. Your poller reads 18 columns of 400 interfaces from 300 routers every 5 minutes. Which of those columns do you actually graph, and how much of the polling could you drop?
2. A device answers a GetBulk with fewer values than max-repetitions asked for. What might it be telling you, and how should a poller react?

## Reference

- [RFC 3416 §4.2.2–4.2.3](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.3): GetNextRequest, GetBulkRequest, non-repeaters and max-repetitions, cut-short responses (Concepts, Part 2)
- [RFC 3417 §3.2](https://www.rfc-editor.org/rfc/rfc3417.html#section-3.2): SNMP over UDP, 484-octet minimum and 1,472-octet recommended message size (Part 2)
- [RFC 1157 §4.1](https://www.rfc-editor.org/rfc/rfc1157.html#section-4.1): on an authentication failure the entity discards the datagram (Concepts)
- [RFC 3584 §5.2.1](https://www.rfc-editor.org/rfc/rfc3584.html#section-5.2.1): an unmatched community is an authentication failure (Concepts)
- [RFC 3584 §4.2.1](https://www.rfc-editor.org/rfc/rfc3584.html#section-4.2.1): SNMPv1 managers downgrade GetBulk to GetNext (Concepts)
- [RFC 2863 §3.1.5](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.5): ifIndex constant only between re-initializations; ifXTable (Part 2)
- [RFC 2578 §7.1.6](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.1.6): a counter has no defined initial value (Concepts, Part 3)
- [RFC 3411](https://www.rfc-editor.org/rfc/rfc3411.html): managers and agents (Concepts)
- [net-snmp snmpbulkwalk(1)](http://www.net-snmp.org/docs/man/snmpbulkwalk.html): `-Cr` and `-Cn`, their defaults (Part 2)
- [net-snmp snmpd.conf(5)](http://www.net-snmp.org/docs/man/snmpd.conf.html): `agentAddress`, `rocommunity` with a source (Part 1)
- [RFC 1448 §4.2.3](https://www.rfc-editor.org/rfc/rfc1448.html), J. Case, K. McCloghrie, M. Rose and S. Waldbusser, April 1993: the GetBulkRequest as party-based SNMPv2 defined it (Introduction)
- [Net-SNMP: History](http://www.net-snmp.org/about/history.html), net-snmp project site: CMU SNMP in 1992 under Steve Waldbusser, ucd-snmp from Wes Hardaker in 1995, the rename to Net-SNMP in late 2000 and version 5.0 in April 2002 (Introduction)
- [RFC 3410 §5](https://www.rfc-editor.org/rfc/rfc3410.html#section-5): RFCs 1441 to 1452 as party-based SNMPv2 (Introduction)
- [RFC 6632 §2.1.2](https://www.rfc-editor.org/rfc/rfc6632.html#section-2.1.2), June 2012: SNMP counters especially useful for interface bytes and packets (Introduction)
- [Prometheus SNMP Exporter](https://github.com/prometheus/snmp_exporter) and [its generator README](https://github.com/prometheus/snmp_exporter/blob/main/generator/README.md): default walks with SNMPv2 GETBULK, `max_repetitions` 25 by default, GETNEXT for version 1 (Introduction)
