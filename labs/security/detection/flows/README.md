# Flow records: who talked to whom

## Introduction

**Recap.** The detection series began in `security-detection-mirroring`, with where intrusion
detection came from. Suricata alerts when a rule matches, and `security-detection-central-logging`
collects those alerts in one place.

**What a flow record is and the problem it solves.** An alert only answers the questions you
thought of in advance. In an incident you also need the plain record of who talked to whom, on which
port, how much and for how long, for everything. That record is a **flow record**.

**Where it came from.** Flow records began as a way to make routers faster, not as a security tool.
In May 1996, Darren R. Kerr and Barry L. Bruins of Cisco filed the patent "Network flow switching
and flow data export". Its idea is that a router works out the routing and the access-control
decision once, for a flow's first packet, and caches that result for the rest of the flow
([US patent 6,243,667](https://patents.google.com/patent/US6243667B1/en)).

A cache entry per conversation already holds who talked to whom, how much and when. Exporting it is
the "flow data export" in the title, and that became NetFlow
([Wikipedia: NetFlow](https://en.wikipedia.org/wiki/NetFlow#History)).

Many operators came to rely on Cisco's proprietary NetFlow, and the Internet Engineering Task Force
(IETF) formed the Internet Protocol (IP) Flow Information Export (IPFIX) working group to define a
common standard for exporting flow information
([Wikipedia: IP Flow Information Export](https://en.wikipedia.org/wiki/IP_Flow_Information_Export)).

Its requirements, by Juergen Quittek, Tanja Zseby, Benoit Claise and Sebastian Zander, came out in
October 2004 as Request for Comments (RFC) 3917 ([RFC 3917](https://www.rfc-editor.org/rfc/rfc3917.html)). Simon Leinen's evaluation of
five candidate protocols, published the same month, recommended NetFlow version 9 as the base
([RFC 3955](https://www.rfc-editor.org/rfc/rfc3955.html)).

The result, RFC 7011, edited by Benoit Claise and Brian Trammell with Paul
Aitken, was published in September 2013 as Internet Standard 77
([RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html)).

**Where this lab fits.** The last of five labs in the detection series. You export IPFIX records
from the sensor to `log`, then find a scan in them and write a detector. `flow-primer` tells the
longer story of flow records. `security-reading-zero-trust` follows in this module.

## Before you start

- `security-detection-central-logging`: the central log server this lab sends flow records to.
- The first two labs of this series: the mirror that copies sw1's uplink to ids, and Suricata's scan rule
  with its threshold. This lab finds the same scan another way.
- How a Transmission Control Protocol (TCP) connection opens and closes, and what its flags mean.
- `flow-primer`: flow records in general, if you want the longer story first (not needed for this lab).

## Scenario

The sensor sees every frame on sw1's uplink, and Suricata alerts when a rule matches. But an alert
only answers the questions you thought of in advance. In an incident you also need the plain record
of who talked to whom, on which port, how much and for how long, for everything.

That record is a **flow record**. In this lab `ids` turns the mirrored traffic into flow records in
the Internet Protocol (IP) Flow Information Export (IPFIX) format and sends them to `log`, where a
collector writes them to a file. Then you find pc2's scan of srv1 in them, and write a detector.

| Node | Role | Address |
|---|---|---|
| `pc1` | monitoring server, checks `/admin/health` on srv1 every 5 seconds | `192.168.10.10` |
| `pc2` | staff laptop, compromised (runs the scan) | `192.168.10.20` |
| `sw1` | access switch, copies its uplink to ids | (none) |
| `ids` | Suricata on the sensor port eth1; the flow exporter in this lab | management `192.168.30.20` |
| `r1` | routes between the networks, no filters | `192.168.10.1`, `192.168.20.1`, `192.168.30.1`, `192.168.40.1` |
| `srv1` | web server | `192.168.20.10` |
| `log` | central log server (rsyslog); the flow collector in this lab | `192.168.40.10` |

Everything from the earlier labs is still running: the mirror on sw1, Suricata with its two rules
and tuning, and rsyslog shipping alerts from ids to log.

## Concepts for this lab

### What a flow is

The IPFIX standard, Request for Comments (RFC) 7011, defines a **flow** as a set of packets that pass
an observation point in a time interval and share some common properties. Those common properties
are the **flow key**. The usual key is the **five-tuple**:

| Key field | In this lab's records | Example |
|---|---|---|
| source address | `SRC_IP` | `192.168.10.10` |
| destination address | `DST_IP` | `192.168.20.10` |
| source port | `SRC_PORT` | `56448` |
| destination port | `DST_PORT` | `80` |
| protocol | `PROTOCOL` | `tcp` |

Every packet with the same five values belongs to the same flow. For each flow the exporter keeps a
few numbers, and those are what the record carries:

- **start and end**: the times of the flow's first and last packet;
- **packets and bytes**: how many of each the flow carried;
- **TCP flags**: for TCP flows, every flag seen on any packet of the
  flow, ORed together into one number.

Each of these is an **information element** with a number in the Internet Assigned Numbers Authority
(IANA) IPFIX registry, so any collector can read them: `sourceIPv4Address` is 8,
`destinationTransportPort` is 11, `packetDeltaCount` is 2, `octetDeltaCount` is 1,
`tcpControlBits` is 6, `flowStartMilliseconds` and `flowEndMilliseconds` are 152 and 153.

The TCP flags number adds up one bit per flag: finish (FIN), synchronize (SYN), reset (RST), push
(PSH) and acknowledgment (ACK), from the lowest bit up, in the order the TCP header lists them (RFC
9293 §3.1):

| FIN | SYN | RST | PSH | ACK |
|---|---|---|---|---|
| 1 | 2 | 4 | 8 | 16 |

So a flow that only ever carried a SYN has flags `2`. A whole web request, with SYN, PSH, ACK and
FIN, has 1 + 2 + 8 + 16 = `27`. Suricata wrote that same set as `"tcp_flags":"1b"` (hexadecimal 1b
is 27) for one of pc1's health checks in `security-detection-mirroring`. A reset adds 4.

```show
title: From packets to one flow record
text: "Step through one of pc1's health checks as the sensor sees it: six packets each way become two records, one per direction."
simplifies: "The packet counts are those Suricata counted for one health check in security-detection-mirroring; the handshake and close are drawn as single arrows."
simulate:
  - caption: "pc1 opens a connection to srv1 port 80. sw1 copies the SYN to ids. The exporter has no flow with this five-tuple, so it creates one: start time now, 1 packet, flags SYN."
    send:
      - {path: [pc1, sw1, r1, srv1], label: "SYN :80", color: "#e8590c"}
      - {from: sw1, to: ids, label: "copy", color: "#7048e8", at: 0.4}
  - caption: "Every later packet with the same five values is added to the same flow: the counters grow, the end time moves on, the flags are ORed in. Replies, with source and destination swapped, are counted as the other direction."
    send:
      - {path: [srv1, r1, sw1, pc1], label: "SYN-ACK, 404, FIN", color: "#2b8a3e"}
      - {path: [pc1, sw1, r1, srv1], label: "GET, ACK, FIN", color: "#e8590c", at: 0.3}
      - {from: sw1, to: ids, label: "copies", color: "#7048e8", at: 0.6}
  - caption: "Both sides sent FIN: the conversation is over. After a short timeout the exporter removes the flow from its memory and sends it as two records, pc1 to srv1 and srv1 to pc1, 6 packets each."
    send:
      - {path: [ids, r1, log], label: "IPFIX: 2 records", color: "#1c7ed6", pdu: {proto: IPFIX over UDP, Destination: "192.168.40.10:4739", Record 1: "pc1:56448 → srv1:80, 6 pkts, flags 27", Record 2: "srv1:80 → pc1:56448, 6 pkts, flags 27"}}
```

Flow records began in the 1990s as a way to make Cisco's routers faster, not as a security tool. A
router that remembers its decision for each conversation already holds who talked to whom, how much
and when, and exporting that memory became NetFlow, the forerunner of IPFIX. The Introduction tells
that story.

### A flow record, a packet capture and a log line

Three kinds of evidence, each with a different price:

| | Packet capture | Flow record | Log line |
|---|---|---|---|
| holds | every byte of every packet | who, to whom, which ports, when, how much | what one program decided to write |
| size | as big as the traffic | one short record per conversation | one line per event |
| covers | what the capture saw | every conversation the exporter saw | only what that program noticed |
| shows content | yes | no | sometimes |

A capture answers everything but is too big to keep for long.

A log line only says what one program cared about: Suricata's alert names one packet of the scan,
not all twelve.

A flow record is small enough to keep for every conversation, so weeks later you can still ask "did
anything on the staff local area network (LAN) talk to srv1 on port 3389 last Tuesday?" and get an
answer.

That is why the Center for Internet Security (CIS) Controls list it as its own safeguard. Safeguard
13.6, "Collect Network Traffic Flow Logs", asks you to collect flow logs and/or network traffic "to
review and alert upon" from network devices. It is a Detect safeguard for Implementation Groups 2 and 3.

### Exporter and collector

Two roles, usually on two machines:

- The **exporter** watches packets, keeps a table of the flows it is tracking (the **flow cache**),
  and sends a record when a flow ends. In this lab it's `pmacctd` on ids, with its `nfprobe` plugin,
  listening on the sensor port eth1.
- The **collector** receives records and stores them. In this lab it's `nfacctd` on log, writing
  a Comma-Separated Values (CSV) file. Both programs are part of pmacct, an open-source suite.

IPFIX messages carry version number 10, one up from Cisco's NetFlow version 9 (RFC 3954), which the
IPFIX working group chose as its base protocol. Both are **template-based**: the exporter first
sends a **template**, a list of which information elements each record holds and how long each is,
then sends data records that are just the values, in that order.

A collector can't read a data record until it has the template it refers to. Over the User Datagram
Protocol (UDP), templates can be lost like any datagram, so RFC 7011 makes exporters send each
active template again at regular intervals.

Why templates, when a fixed record layout would be simpler to read? NetFlow version 9's
specification gives three reasons. Before version 9, adding a field meant a new export format and a
new collector to parse it; with templates, new fields fit without changing the format. A collector
that doesn't understand a new field can still read the rest of the record. And an exporter can send
only the fields someone needs, which saves memory and bandwidth on both ends
([RFC 3954 §1](https://www.rfc-editor.org/rfc/rfc3954.html#section-1)).

The cost is the dependency just described: a collector that misses the template, or restarts after
it was sent, holds records it can't decode until the template comes round again.

This lab sends over UDP to port 4739, the IPFIX collector's default port.

<details class="deeper"><summary>Going deeper: IPFIX ports and transports</summary>

By default a collector listens on port 4739, over UDP, TCP or the Stream Control Transmission Protocol
(SCTP), and on 4740 for the secure versions (RFC 7011 §10.1). RFC 7011 allows UDP where exporter and
collector always talk over links you control, and calls it "not recommended" over
congestion-sensitive paths; it must not be used unless losing some messages is acceptable. The
sensor and the collector here are two hops apart on a network you run, which is the case UDP is
allowed for.
</details>

```mermaid
flowchart LR
  M[sw1 mirror] --> E1[ids eth1: pmacctd reads packets]
  E1 --> C[flow cache: one entry per five-tuple]
  C -- flow ends or times out --> X[nfprobe: IPFIX over UDP to 192.168.40.10:4739]
  X --> N[nfacctd on log]
  N --> F[/var/log/flows/flows.csv/]
```

### When a flow ends: inactive and active timeouts

A packet never says "this is the last one". The exporter decides when a flow is over, and RFC 5470
§5.1.1 gives the reasons:

| Reason | What happens | pmacct's name |
|---|---|---|
| **inactive** (idle) timeout | no packet for N seconds: the flow is over | `tcp`, `udp`, `icmp`, `general` |
| end seen | a TCP flow with FIN both ways, or a reset, gets a shorter timeout | `tcp.fin`, `tcp.rst` |
| **active** timeout | a flow still sending is cut after N seconds of life, and a new one starts | `maxlife` |
| resources | the cache is full, so a flow is sent early | `nfprobe_maxflows` |

The active timeout is what makes flows useful for something that's still happening. Without one, a
download that runs all day is reported only when it ends; with one, you get a record every few
minutes while it runs, each counting its share.

This lab uses short values: 10 seconds after a FIN or a reset, 60 seconds idle for other TCP, 30
for UDP and the Internet Control Message Protocol (ICMP), a 120-second active timeout, and an expiry
check every 5 seconds.

<details class="deeper"><summary>Going deeper: pmacct's default timeouts</summary>

pmacct's defaults are long: `tcp` 3600 seconds, `tcp.rst` 120, `tcp.fin` 300, `udp` and `icmp` 300,
`general` 3600, `maxlife` 604800 (a week), with an expiry check every 60 seconds (`expint`), and at
most 8192 flows in the cache (`nfprobe_maxflows`). With those, a lab would wait up to an hour for the
record of a connection nobody closed. `flow-edge-timeouts` measures both kinds of timeout on a
router's exporter.
</details>

```show
title: Two flows, two timeouts
text: "Step through a short request and a 20-second ping in this lab's exporter, with its short timeouts. Run pc2 pings srv1 for 20 seconds, then log: latest flow records, to see the ping's record."
simplifies: "Times are this lab's nfprobe_timeouts values; the expiry check every 5 seconds is folded into the waits."
scene:
  type: lanes
  from: "security-detection-flows, this lab's nfprobe_timeouts (tcp.fin=10, icmp=30, maxlife=120)"
  lanes: [{web: pc1 health check}, {ping: pc2 ping}]
  slots: [{t0: "0 s"}, {t1: "1 s"}, {t11: "11 s"}, {t19: "19 s"}, {t49: "49 s"}]
simulate:
  - caption: "At 0 s pc1's health check starts and finishes within the same second. pc2 starts a ping to srv1, one echo a second."
    pins: {now: t0}
    mark: {web.t0: {text: "SYN ... FIN", tone: info}, ping.t0: {text: "echo 1", tone: info}}
  - caption: "Both sides of the web flow have sent FIN, so it gets the tcp.fin timeout: 10 seconds."
    pins: {now: t1}
    mark: {web.t1: {text: "waiting 10 s", tone: warn}, ping.t1: {text: "echo 2", tone: info}}
  - caption: "At 11 s the web flow is exported: one record per direction. The ping is still going; each echo resets its idle clock."
    pins: {now: t11}
    mark: {web.t11: {text: exported, tone: ok}, ping.t11: {text: "echo 12", tone: info}}
  - caption: "At 19 s the ping sends its 20th and last echo. Its flow is now idle and waits for the icmp timeout, 30 seconds."
    pins: {now: t19}
    mark: {ping.t19: {text: "echo 20, last", tone: warn}}
  - caption: "At 49 s or a little later the ping flow is exported: start 0 s, end 19 s, 20 echo requests. Had it run past 120 s, maxlife would have cut it into several records."
    pins: {now: t49}
    mark: {ping.t49: {text: exported, tone: ok}}
```

### Sampling, and why this lab doesn't

On a fast link an exporter may look at only 1 packet in N and scale the counts up (RFC 5470
§5.3.1). A scan is made of one-packet flows, which sampling mostly misses, so this lab looks at every
packet.

<details class="deeper"><summary>Going deeper: what sampling does to a scan</summary>

pmacct's `sampling_rate` turns sampling on, and the collector's `nfacctd_renormalize` scales the
counts back up. Big flows survive it: `flow-edge-sampling` measures large flows within a few percent.
Small ones don't: a flow of one packet is seen with a chance of 1 in N, or not at all.

Sampled at 1 in 100, each of pc2's 12 SYNs has a 1 in 100 chance of being seen, so most runs would
show no trace of the scan at all.

This lab's link carries a handful of packets a second, so there is no reason to sample. On a real
network, decide what you want flows for before you turn sampling on: capacity planning tolerates it,
scan detection doesn't.
</details>

### What a scan looks like in flows

A normal client opens a few conversations to a few services, and each carries a few packets each
way. A scan is the opposite shape:

| Normal web request | SYN scan |
|---|---|
| a few flows from one client | many flows from one source |
| one destination port (80) | many destination ports on one host, or one port on many hosts |
| several packets each way | one or two packets each |
| flags 27 (SYN, PSH, ACK, FIN) | flags 2 (SYN) out; the reply is a reset |
| hundreds of bytes | 40 bytes |

No single record is suspicious: one SYN to port 22 is what every Secure Shell client sends. The
pattern across records is the signal, the same idea as the scan rule's threshold in
`security-detection-rules`, but worked out afterward from stored records instead of live.

### What flows can't tell you

- **No content.** A flow record holds header fields and counters, never the payload. It says pc2
  sent srv1 hundreds of bytes on port 80; it doesn't say which page.
- **Encrypted traffic still gives flows.** Transport Layer Security (TLS) runs on top of a reliable
  transport such as TCP (RFC 8446 §1), so the IP and TCP headers outside it, and with them every
  field of a flow record, stay readable. That's why flows keep their value as more traffic is
  encrypted.
- **Only what the exporter saw.** ids sees sw1's uplink, so traffic between pc1 and pc2 inside the
  staff LAN never reaches it, exactly as for Suricata.
- **Flow data is sensitive.** RFC 7011 §11 notes that flow records may be personally identifiable and
  privacy-sensitive, and that someone who can inject records can falsify what the collector believes.
  Protect the collector as you protect the log server.

## Part 1 — The collector

In this Part `log` gets ready to receive flow records. A collector that starts before the
exporter is the easy order: it is listening when the first template arrives.

```show
title: The collector needs the template first
text: "Step through the first IPFIX messages reaching nfacctd on log."
simplifies: "pmacct's exporter numbers its IPv4 templates from 1024; the data set is trimmed to one record."
simulate:
  - caption: "The exporter's first message holds a template set: template 1024 says each record holds an end and a start time, a byte count, a packet count, the five-tuple and the TCP flags, and how long each field is."
    send:
      - {path: [ids, r1, log], label: "IPFIX: template 1024", color: "#1c7ed6", pdu: {proto: IPFIX over UDP, Version: "10", Destination: "192.168.40.10:4739", Set: "template set, template 1024", Fields: "times, counters, five-tuple, flags"}}
  - caption: "Then data sets, which point at template 1024 by its number and hold only values. nfacctd decodes each record with the template and adds it to its print plugin's cache."
    send:
      - {path: [ids, r1, log], label: "IPFIX: data set 1024", color: "#1c7ed6", pdu: {proto: IPFIX over UDP, Set: "data set for template 1024", Record: "pc1:56448 → srv1:80, 6 pkts, flags 27"}}
  - caption: "Every 10 seconds (print_refresh_time) the print plugin writes its cache to /var/log/flows/flows.csv as CSV lines and empties the cache. A data set that arrives before its template can't be decoded."
```

**Predict.** nfacctd restarts while the exporter keeps sending data sets. What does it write until
the exporter next sends its template?

**Task 1.** Make `log` an IPFIX collector: listen on UDP 4739, keep one CSV line per flow, and write
the file every 10 seconds.

```bash on:log
mkdir -p /etc/pmacct /var/log/flows
cat > /etc/pmacct/nfacctd.conf <<'CONF'
daemonize: true
pidfile: /run/nfacctd.pid
logfile: /var/log/nfacctd.log
nfacctd_ip: 192.168.40.10
nfacctd_port: 4739
timestamps_secs: true
plugins: print[flows]
aggregate[flows]: src_host, dst_host, src_port, dst_port, tcpflags, proto, timestamp_start, timestamp_end
print_output[flows]: csv
print_output_file[flows]: /var/log/flows/flows.csv
print_output_file_append[flows]: true
print_refresh_time[flows]: 10
CONF
nfacctd -f /etc/pmacct/nfacctd.conf
ss -lunp | grep 4739
```

Each line of the configuration, in order:

| Line | Does |
|---|---|
| `daemonize: true` | runs nfacctd in the background |
| `pidfile`, `logfile` | where it writes its process ID and its own messages; read `/var/log/nfacctd.log` if nothing arrives |
| `nfacctd_ip`, `nfacctd_port` | the address and UDP port it listens on: log's own address, port 4739 |
| `timestamps_secs: true` | prints start and end to the second, easier to read than milliseconds |
| `plugins: print[flows]` | one output, the print plugin, given the name `flows`; the `[flows]` on the next lines applies them to it |
| `aggregate[flows]` | the fields that make two records "the same line"; with both timestamps in it, every flow keeps its own line |
| `print_output[flows]: csv` | writes CSV, with a header line naming the columns |
| `print_output_file[flows]` | the file; `print_output_file_append` adds to it instead of overwriting it on each write |
| `print_refresh_time[flows]: 10` | writes the cache out every 10 seconds (the default is 60) |

In `nfacctd -f /etc/pmacct/nfacctd.conf`, `-f` names the configuration file. In
`ss -lunp | grep 4739`, `-l` lists listening sockets, `-u` UDP only, `-n` numbers instead of names,
`-p` the process that owns each one; `grep 4739` keeps the line for the collector's port.

```text
UNCONN 0      0      192.168.40.10:4739      0.0.0.0:*    users:(("nfacctd",pid=412,fd=7))
```

### What happened

nfacctd is listening on 192.168.40.10, UDP 4739, and nothing has arrived: no exporter is sending
yet, so `/var/log/flows/flows.csv` doesn't exist. The columns are fixed now by the `aggregate` line.
pmacct writes them in its own order, not the order you listed them, and the header line will say:

```text
SRC_IP,DST_IP,SRC_PORT,DST_PORT,TCP_FLAGS,PROTOCOL,TIMESTAMP_START,TIMESTAMP_END,PACKETS,BYTES
```

`PACKETS` and `BYTES` are always there: they are the counters, not part of the key.

The answer to the Predict: nothing. A data set names its template by number, and a restarted
collector has forgotten every template. It drops data sets until the exporter sends the template
again, which RFC 7011 makes exporters do at regular intervals over UDP. Records sent in between are
lost, and a gap in the flow file is the only sign.

```quiz
question: "Why does every line in this lab's flow file stay a separate flow, instead of nfacctd adding pc1's health checks up into one line?"
choices:
  - text: "timestamp_start and timestamp_end are in the aggregate, and every flow has its own start and end"
    correct: true
    why: "nfacctd adds up records whose aggregate fields are all equal; with the timestamps in it, two health checks are never equal."
  - text: "nfacctd never adds records up"
    why: "Adding up is what aggregate is for; with only src_host and dst_host, every health check would be one line per write."
  - text: "Each health check uses a new source port, and ports are always kept apart"
    why: "Ports are kept apart only because src_port is in the aggregate; leave it out and they'd be added up."
```

## Part 2 — The exporter on the sensor

In this Part ids starts a second reader on its sensor port, next to Suricata. pmacctd reads the same
mirrored frames, keeps a flow cache, and sends each finished flow to log as IPFIX.

```show
title: The sensor exports what it sees
text: "After Task 2, watch the real IPFIX messages reach log, or step through them here."
live: {link: "log:eth1", filter: "udp port 4739", label: "IPFIX", color: "#1c7ed6", after: 2}
simulate:
  - caption: "pc1 checks srv1's health page, as it does every 5 seconds. sw1 copies the frames to ids eth1, where Suricata and pmacctd each read them."
    send:
      - {path: [pc1, sw1, r1, srv1], label: "GET /admin/health", color: "#e8590c"}
      - {from: sw1, to: ids, label: "copy", color: "#7048e8", at: 0.6}
  - caption: "10 seconds after both FINs, nfprobe exports the flow from ids's management address over r1 to log. The sensor port eth1 has no address, so the records leave from eth2."
    send:
      - {path: [ids, r1, log], label: "IPFIX: 2 records", color: "#1c7ed6", pdu: {proto: IPFIX over UDP, Source: "192.168.30.20", Destination: "192.168.40.10:4739", Records: "pc1 → srv1:80, srv1:80 → pc1"}}
```

**Predict.** The sensor port has no IP address. Which interface do the IPFIX messages leave from,
and what does r1 have to allow?

**Task 2.** Start pmacctd on ids: read the sensor port, track flows with short timeouts, and export
them as IPFIX to log.

```bash on:ids
mkdir -p /etc/pmacct
cat > /etc/pmacct/pmacctd.conf <<'CONF'
daemonize: true
pidfile: /run/pmacctd.pid
logfile: /var/log/pmacctd.log
pcap_interface: eth1
plugins: nfprobe
aggregate: src_host, dst_host, src_port, dst_port, proto
nfprobe_version: 10
nfprobe_receiver: 192.168.40.10:4739
nfprobe_source_ip: 192.168.30.20
nfprobe_timeouts: tcp=60:tcp.rst=10:tcp.fin=10:udp=30:icmp=30:general=60:maxlife=120:expint=5
CONF
pmacctd -f /etc/pmacct/pmacctd.conf
```

| Line | Does |
|---|---|
| `pcap_interface: eth1` | captures on the sensor port, the mirror's copy; pmacctd puts it in promiscuous mode by default (`promisc`) |
| `plugins: nfprobe` | the plugin that turns packets into NetFlow or IPFIX records and sends them |
| `aggregate` | the flow key: the five-tuple. With ports in it, nfprobe also sends TCP flags |
| `nfprobe_version: 10` | IPFIX (5 and 9 are the NetFlow versions) |
| `nfprobe_receiver` | the collector, `address:port` |
| `nfprobe_source_ip` | sends from ids's management address; it must be configured on one of ids's interfaces |
| `nfprobe_timeouts` | the timeouts from the Concepts, as `name=seconds` pairs separated by `:` |

Wait 30 seconds or so: a health check, 10 seconds of `tcp.fin` timeout, up to 5 to the next expiry
check, then up to 10 to nfacctd's next write. Then run **log: latest flow records** in **Tests**:

```text
SRC_IP,DST_IP,SRC_PORT,DST_PORT,TCP_FLAGS,PROTOCOL,TIMESTAMP_START,TIMESTAMP_END,PACKETS,BYTES
192.168.10.10,192.168.20.10,37696,80,27,tcp,2026-12-26 00:55:53.000000,2026-12-26 00:55:53.000000,6,409
192.168.20.10,192.168.10.10,80,37696,27,tcp,2026-12-26 00:55:53.000000,2026-12-26 00:55:53.000000,6,841
192.168.10.10,192.168.20.10,37704,80,27,tcp,2026-12-26 00:55:58.000000,2026-12-26 00:55:58.000000,7,461
192.168.20.10,192.168.10.10,80,37704,27,tcp,2026-12-26 00:55:58.000000,2026-12-26 00:55:58.000000,6,841
```

### What happened

Each health check is two lines, one per direction: pmacct's exporter tracks a conversation as one
flow internally and sends one record for each direction. Read the first line left to right: pc1, port
37696, talked to srv1 port 80 over TCP; the flags 27 say SYN, PSH, ACK and FIN were all seen, a whole
conversation; it started and ended in the same second; 6 packets, a few hundred bytes. The second line is
srv1's half: the same 6 packets the other way, more bytes, because it carries the reply page.

A new pair appears every 5 seconds, each with a new source port. Nothing here is an alert, just the
record of what the sensor saw.

The answer to the Predict: eth2, the management interface, because eth1 has no address and can't
send. The records go from 192.168.30.20 through r1 to 192.168.40.10, UDP 4739. r1 has no filters in
this lab, so it routes them like anything else. On a real network you'd allow exactly this, ids to
the collector on UDP 4739, and nothing else to the collector's flow port.

```quiz
question: "Suricata already writes flow events to eve.json on ids. What does exporting IPFIX to log add?"
choices:
  - text: "The records leave the sensor at once, in a standard format any IPFIX collector can read, next to the other logs"
    correct: true
    why: "As with the alerts in central-logging, a copy off the device survives the device; and IPFIX is an IETF standard, not one program's file format."
  - text: "IPFIX records include the packet payload, which eve.json flow events don't"
    why: "Neither carries payload; a flow record holds header fields and counters only."
  - text: "Suricata stops writing flow events once pmacctd runs"
    why: "Both read their own copy of the frames from eth1; neither affects the other."
```

## Part 3 — Read the flows, find the scan

In this Part you read the records the way an analyst does: first who talked to whom and how much,
then what doesn't fit. And then you turn what doesn't fit into a small detector.

```show
title: The scan in flow records
text: "Step through the records pc2's scan leaves in the flow file. Run Test your defense: pc2 scans srv1 to make the real ones."
simplifies: "Five of the scan's twelve ports, the forward records only; srv1's replies are described in the captions."
scene:
  type: table
  from: "security-detection-flows, Part 3 (output of a lab run)"
tables:
  "flows.csv, from pc2":
    columns: [dst port, flags, packets, bytes]
    rows: []
simulate:
  - caption: "pc2 sends a SYN to srv1 port 21. Nobody listens there, so srv1 answers with a reset. The forward record: one packet, flags 2 (SYN only), 40 bytes."
    tables: {"flows.csv, from pc2": {set: [["21", "2", "1", "40"]]}}
  - caption: "Port 22 is open: srv1 answers SYN-ACK, and pc2's own kernel, which never opened this connection, answers with a reset. Two packets, flags 6 (SYN and RST)."
    tables: {"flows.csv, from pc2": {set: [["22", "6", "2", "80"]]}}
    mark: {"flows.csv, from pc2": {"22": warn}}
  - caption: "Ports 23 and 25, closed, each from the same source port 40002. Each is its own flow, because the destination port is part of the key."
    tables: {"flows.csv, from pc2": {set: [["23", "2", "1", "40"], ["25", "2", "1", "40"]]}}
  - caption: "Port 80, the web server, is open too: two packets, flags 6, like port 22."
    tables: {"flows.csv, from pc2": {set: [["80", "6", "2", "80"]]}}
    mark: {"flows.csv, from pc2": {"80": warn}}
  - caption: "One source, one destination, many ports, one or two packets each, all in the same second: the shape of a scan. No single line says so; the lines together do."
    mark: {"flows.csv, from pc2": {"21": bad, "22": bad, "23": bad, "25": bad, "80": bad}}
```

**Who talked to whom.** Run **log: who talked to whom** in **Tests**. It adds the flow file up by
source, destination and protocol:

```bash on:log
awk -F, '$1 ~ /^[0-9]/ { k = $1 " -> " $2 " " $6; f[k]++; p[k] += $9; b[k] += $10 }
  END { for (k in f) printf "%-38s %5d flows %7d packets %9d bytes\n", k, f[k], p[k], b[k] }' \
  /var/log/flows/flows.csv | sort -k9 -nr
```

`awk -F,` splits each line at commas, so `$1` is `SRC_IP`, `$2` `DST_IP`, `$6` `PROTOCOL`, `$9`
`PACKETS` and `$10` `BYTES`. `$1 ~ /^[0-9]/` skips the header line. For each line it builds a key,
"source -> destination protocol", and adds 1 flow, the packets and the bytes to that key's totals.
`END` prints one line per key once the file is read, and `sort -k9 -nr` orders them by the 9th
word, the bytes, biggest first (`-n` numerically, `-r` reversed).

```text
192.168.20.10 -> 192.168.10.10 tcp        52 flows     311 packets     43680 bytes
192.168.10.10 -> 192.168.20.10 tcp        52 flows     343 packets     22880 bytes
```

pc1 to srv1 and back: all the sensor has seen since Task 2.

**Predict.** Now run **Test your defense: pc2 scans srv1**. What new lines will the summary show, and
what will be odd about the pc2 line compared with pc1's?

**Observe.** Wait 30 seconds, then run **log: who talked to whom** again, and look at pc2's records
themselves:

```bash on:log
grep '^192.168.10.20,' /var/log/flows/flows.csv
```

```text
192.168.10.20,192.168.20.10,40002,21,2,tcp,2026-12-26 00:55:59.000000,2026-12-26 00:55:59.000000,1,40
192.168.10.20,192.168.20.10,40002,22,6,tcp,2026-12-26 00:55:59.000000,2026-12-26 00:55:59.000000,2,80
192.168.10.20,192.168.20.10,40002,23,2,tcp,2026-12-26 00:55:59.000000,2026-12-26 00:55:59.000000,1,40
192.168.10.20,192.168.20.10,40002,25,2,tcp,2026-12-26 00:55:59.000000,2026-12-26 00:55:59.000000,1,40
192.168.10.20,192.168.20.10,40002,80,6,tcp,2026-12-26 00:55:59.000000,2026-12-26 00:55:59.000000,2,80
...
```

### What happened

The summary gained two lines: pc2 to srv1 with 12 flows, and srv1 to pc2 with 12. Compare pc2's line
with pc1's. pc1 averages six packets a flow; pc2 averages barely more than one. pc2's own records
show the rest of the shape:

- **one source port, many destination ports**: 40002 to 21, 22, 23, 25, 80 and on, 12 in all;
- **one or two packets each**: a lone SYN (flags 2, 40 bytes), or SYN and reset (flags 6) at an open port;
- **the same second** for all of them.

Look at srv1's side too: `grep '^192.168.20.10,192.168.10.20,'`. Each closed port answered with a
reset, as RFC 9293 §3.5.2 requires for a segment to a connection that doesn't exist, so those
records carry flags 20 (RST and ACK). An open port answers with a SYN-ACK instead, flags 18, as
ports 22, 80 and 443 do. From flows alone you know which of srv1's ports answered the scan.

Suricata's scan rule raised one alert for this, naming one packet (port 443, the 8th SYN). The flow
records hold all 12 attempts and srv1's 12 answers. The alert says "look here"; the flows say what
happened.

Now make the pattern a detector. The rule: a source that reached 10 or more ports on one host, with
flows of 3 packets or fewer, is scanning. The packet limit matters, as you'll see.

**Task 3.** On log, write `flowscan`: a script that reads the flow file and prints each source that
reached at least 10 ports on one destination with short flows.

```bash on:log
cat > /usr/local/bin/flowscan <<'SH'
#!/bin/sh
# flowscan: each source that reached at least MIN (default 10) ports on one destination,
# counting only TCP flows of 3 packets or fewer, from nfacctd's flow records
awk -F, -v min="${1:-10}" '
  $1 ~ /^[0-9]/ && $6 == "tcp" && $9 <= 3 {
    pair = $1 " -> " $2
    if (!seen[pair, $4]++) ports[pair]++
  }
  END { for (p in ports) if (ports[p] >= min) print p ": " ports[p] " ports" }
' /var/log/flows/flows.csv
SH
chmod +x /usr/local/bin/flowscan
flowscan
```

How it works:

| Piece | Does |
|---|---|
| `-v min="${1:-10}"` | the threshold: the script's first argument, or 10 if there is none |
| `$1 ~ /^[0-9]/` | skips the header line |
| `$6 == "tcp" && $9 <= 3` | only TCP flows of 3 packets or fewer |
| `pair = $1 " -> " $2` | the source and destination addresses |
| `seen[pair, $4]++` | remembers each destination port per pair; the `!` makes the next part run only the first time a port appears |
| `ports[pair]++` | so this counts distinct ports per pair, not flows |
| `END { ... }` | prints the pairs at or over the threshold |

`chmod +x` makes the file runnable, and `/usr/local/bin` is on the shell's path, so `flowscan` alone
runs it.

```text
192.168.10.20 -> 192.168.20.10: 12 ports
```

### What happened

One line: pc2 reached 12 ports on srv1. Two things didn't make the list, and both are the point of
the conditions.

srv1's replies to pc1 come from port 80 to a new source port of pc1's each time, so the pair
srv1 -> pc1 has a new destination port every 5 seconds: dozens of "ports" by now. Without
`$9 <= 3`, the detector would call srv1 a scanner of pc1. With it, those six-packet flows don't
count. The reverse records of the scan, srv1 -> pc2, all go to the one port 40002, so they count once.

This is a **detection over flow records**: the same pattern as Suricata's scan rule, worked from
data you keep anyway. It runs over any time range you have, and would find the scan even if it were
spread over an hour, too slow for the rule's 10-second threshold. That's
what CIS Safeguard 13.6 means by flow logs "to review and alert upon".

```quiz
question: "flowscan counts only TCP flows of 3 packets or fewer. What does that condition prevent here?"
choices:
  - text: "srv1's replies to pc1's health checks, each to a new port of pc1's, being reported as a scan of pc1"
    correct: true
    why: "Each reply flow goes to a new destination port, but carries six packets; the limit keeps whole conversations out of the count."
  - text: "pc2's scan being counted twice, once per direction"
    why: "The reverse records all go to port 40002, one port; they could never reach 10."
  - text: "Records with no packets at all"
    why: "Every flow record counts at least one packet; the condition is about long flows, not empty ones."
```

```quiz
question: "An attacker spreads the same 12 SYNs over 12 minutes, one a minute. What still sees it?"
choices:
  - text: "flowscan over the flow file, which counts distinct ports however far apart they were"
    correct: true
    why: "The script has no time window; all 12 records are in the file, so it still reports 12 ports."
  - text: "Suricata's scan rule, unchanged"
    why: "It needs 8 SYNs within 10 seconds from one source; one a minute never reaches the count."
  - text: "Nothing: flows that slow are never exported"
    why: "Each one-packet flow ends with srv1's reset and is exported 10 seconds later, like the fast ones."
```

> **Think about it:** flowscan has no time window at all. What would you add so it reports a scan from
> the last hour, and what would a window too short miss?
>
> *One answer:* compare each record's end time with the current time and skip the older ones. A window
> shorter than the scan sees only part of it, and may never count 10 ports. That is how the 12-minute
> scan in the quiz gets past Suricata's 10-second threshold.

## Implementation notes

What pmacct 1.7.8's source does, where this lab depends on it.

<details class="deeper"><summary>Going deeper: pmacct's exporter and print plugin</summary>

- pmacct's nfprobe plugin (in pmacct 1.7.8, the version in this lab's image) tracks a flow in both
  directions as one cache entry and exports one record per direction that carried traffic. A FIN in
  both directions, or a reset in either, gives the flow the shorter `tcp.fin` or `tcp.rst` timeout.
- `maxlife`, the active timeout, is checked when a packet arrives: a flow older than `maxlife` is cut
  at its next packet.
- With `nfprobe_version: 10`, nfprobe sends start and end as `flowStartMilliseconds` and
  `flowEndMilliseconds`; `timestamps_secs: true` on nfacctd only changes how they're printed.
- nfprobe exports TCP flags only when ports are part of its `aggregate`.
- The print plugin writes the CSV header once per file; with `print_output_file_append: true` it
  isn't repeated on later writes.
</details>

## Summary

- A flow is a set of packets with the same five-tuple. Its record holds start and end, packets, bytes
  and the TCP flags seen, but never the content.
- A capture holds everything and is too big to keep. A log line says only what one program noticed. A
  flow record is small enough to keep for every conversation.
- The exporter keeps a cache of flows and sends a record when one ends. The collector stores the
  records away from the sensor.
- IPFIX records are only values, so the collector needs the template first. Until it has one, it
  drops the data.
- An inactive timeout ends a flow that went quiet. An active timeout cuts one that is still sending,
  so you hear about it while it runs.
- You exported the mirrored traffic to log and read each health check as two records, one per
  direction.
- A scan is one source, many ports and one or two packets each. No single record shows it, but the
  records together do.
- Your detector counts distinct ports over short flows. It has no time window, so it also finds a scan
  too slow for Suricata's rule.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flow | packets that pass one point in a time interval and share the same key | What a flow is |
| Flow key, five-tuple | the shared properties: source and destination address and port, and protocol | What a flow is |
| Information element | a numbered field that any IPFIX collector can read | What a flow is |
| TCP flags | every flag seen on any packet of the flow, added into one number | What a flow is |
| Exporter | watches packets, tracks the flows and sends the records | Exporter and collector |
| Collector | receives the records and stores them | Exporter and collector |
| Flow cache | the exporter's table of flows it is still tracking | Exporter and collector |
| Template | the list of fields and lengths that a collector needs to read the data records | Exporter and collector |
| Inactive timeout | ends a flow after a time with no packet | When a flow ends: inactive and active timeouts |
| Active timeout | cuts a flow that is still sending after a set lifetime | When a flow ends: inactive and active timeouts |
| Sampling | looking at only 1 packet in N, which mostly misses a scan | Sampling, and why this lab doesn't |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-detection-flows
```

## Security lens

- Flow records are evidence: keep them off the sensor (as here) and for as long as your incident
  questions reach back. Weeks of flows cost little next to weeks of packets.
- The collector's port is a way in: anyone who can reach UDP 4739 can send false records. Accept
  only your exporters there, and on networks you don't control use the secure transports on 4740.
- Watch for silence here too: an exporter that stops sending looks exactly like a quiet network.
  A busy host with no flows for an hour is worth a question.

## Further consideration

1. Where else in this network would you export flows from, and what would you see there that the
   sensor on sw1's uplink can't?
2. The link to srv1 grows to 10 Gb/s and the exporter can't keep up. Would you sample, or export from
   fewer places? What does each choice cost the scan detector?
3. How long would you keep flow records, against Suricata's alerts and the full packet captures you
   might also keep? What question decides each?
4. flowscan looks for one source and many ports. What shape would a scan of one port across all of
   192.168.20.0/24 have, and how would you change the script to find it?

## Reference

- [RFC 7011: IPFIX Protocol Specification](https://www.rfc-editor.org/rfc/rfc7011.html): flow, flow key, exporter, collector and template definitions (§2); version number 10 (§3.1); template retransmission over UDP (§8); ports 4739 and 4740 (§10.1); UDP only on links you control, and loss tolerance (§10.3); confidentiality, false records, privacy-sensitive data (§11) (Concepts, Parts 1–2); Claise, Trammell and Aitken, September 2013, Internet Standard 77 (Introduction)
- [IANA IPFIX Information Elements registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml): element numbers 1, 2, 6, 8, 11, 152, 153; `tcpControlBits` set if any packet of the flow had that flag (Concepts)
- [RFC 5470: Architecture for IP Flow Information Export](https://www.rfc-editor.org/rfc/rfc5470.html): flow expiration on inactivity, for long-running flows and on resource limits (§5.1.1); sampling (§5.3.1) (Concepts)
- [Wikipedia: NetFlow](https://en.wikipedia.org/wiki/NetFlow#History): NetFlow began as a Cisco switching technology around 1996, invented by Kerr and Bruins (Introduction)
- [US patent 6,243,667, "Network flow switching and flow data export"](https://patents.google.com/patent/US6243667B1/en), Darren R. Kerr and Barry L. Bruins, Cisco, filed May 28, 1996: the first packet's decision cached for the whole flow (Introduction)
- [Wikipedia: IP Flow Information Export](https://en.wikipedia.org/wiki/IP_Flow_Information_Export): operators' reliance on NetFlow, the IPFIX working group's purpose (Introduction)
- [RFC 3917: Requirements for IPFIX](https://www.rfc-editor.org/rfc/rfc3917.html), Quittek, Zseby, Claise and Zander, October 2004 (Introduction)
- [RFC 3955: Evaluation of Candidate Protocols for IPFIX](https://www.rfc-editor.org/rfc/rfc3955.html), Leinen, October 2004: abstract, five candidates and the NetFlow v9 recommendation (Introduction)
- [RFC 3954: Cisco Systems NetFlow Services Export Version 9](https://www.rfc-editor.org/rfc/rfc3954.html): NetFlow v9, version number 9, the basis for IPFIX (Concepts); §1, the three advantages of templates (Concepts)
- [RFC 9293: Transmission Control Protocol](https://www.rfc-editor.org/rfc/rfc9293.html): the order of the control bits (§3.1), a reset for a segment to a connection that doesn't exist (§3.5.2) (Concepts, Part 3)
- [RFC 8446: TLS 1.3](https://www.rfc-editor.org/rfc/rfc8446.html): TLS needs a reliable, in-order transport beneath it (§1) (Concepts)
- [CIS Controls Assessment Specification, Control 13](https://cas.docs.cisecurity.org/en/latest/source/Controls13/): Safeguard 13.6, Collect Network Traffic Flow Logs: wording, Detect, Implementation Groups 2 and 3 (Concepts, Part 3)
- [pmacct CONFIG-KEYS (1.7.8)](https://github.com/pmacct/pmacct/blob/1.7.8/CONFIG-KEYS): `daemonize`, `pidfile`, `logfile`, `pcap_interface`, `promisc`, `plugins`, `aggregate` (primitives, `tcpflags`, `timestamp_start`, `timestamp_end`), `nfprobe_version`, `nfprobe_receiver`, `nfprobe_source_ip`, `nfprobe_timeouts` and its defaults, `nfprobe_maxflows`, `nfacctd_ip`, `nfacctd_port`, `timestamps_secs`, `print_output`, `print_output_file`, `print_output_file_append` (header not repeated), `print_refresh_time`, `sampling_rate`, `nfacctd_renormalize` (Concepts, Parts 1–2)
- [pmacct QUICKSTART (1.7.8)](https://github.com/pmacct/pmacct/blob/1.7.8/QUICKSTART): an nfprobe exporter and an nfacctd collector configured as a pair; the print plugin writing CSV to a file (Parts 1–2)
- [pmacct source, nfprobe plugin (1.7.8)](https://github.com/pmacct/pmacct/tree/1.7.8/src/nfprobe_plugin): one cache entry per conversation, a record per direction, the FIN and reset timeouts, when `maxlife` is checked, the IPFIX template's time fields and TCP flags (Implementation notes)
- [pmacct source, print plugin (1.7.8)](https://github.com/pmacct/pmacct/blob/1.7.8/src/print_plugin.c): the CSV column order, TCP flags as a number, protocol as a name (Part 1)
