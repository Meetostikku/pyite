# Export flows from the edge router and collect them

## Introduction

**What flow export is.** An interface counter says how busy a link is, not whose traffic fills it. Flow export answers that: a router keeps a tally per conversation and sends the tallies, flow records, to a collector. `flow-primer` tells how it came to be, from Cisco's NetFlow to the Internet Engineering Task Force's IP Flow Information Export (IPFIX) standard, and `flow-reading-ipfix` takes one message apart byte by byte. This lab is where you turn it on.

**Where it came from: why UDP, and what it costs.** NetFlow version 9's specification, Request for Comments (RFC) 3954, chose the User Datagram Protocol (UDP) for efficiency at an exporter sending high volumes of export packets, and advises a dedicated link to the collector where congestion matters, since UDP doesn't slow down when the path is congested ([RFC 3954](https://www.rfc-editor.org/rfc/rfc3954.html) §3.3). IPFIX keeps UDP as an option, but RFC 7011 adds that its traffic "must be separately contained or provisioned" ([RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html) §10.1). A lost datagram is lost records, and the collector can see the gap by comparing sequence numbers.

**Where it's used today.** The two programs in this lab are open source. softflowd describes itself as a flow-based network monitor that tracks the flows it sees on an interface and reports them as NetFlow ([softflowd 1.1.0 README](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/README)); this lab uses its IPFIX export. nfdump is a collection of tools for collecting, storing, processing and analyzing NetFlow, IPFIX, sFlow and packet-capture data ([nfdump](https://github.com/phaag/nfdump)). On network equipment it's built in: the list of devices that can export sFlow, quoted in `flow-primer`, covers switches and routers from many vendors ([sFlow.org, network equipment](https://sflow.org/products/network.php)).

**Where this lab fits.** This is the first hands-on lab of the flow module and the first of four steps in the `flow-edge` series: this lab, then `flow-edge-timeouts`, `flow-edge-sampling` and `flow-edge-analysis`, each starting where the one before ended. `flow-troubleshooting` closes the module on the same network.

## Before you start

- `flow-primer`: what a flow is, the flow cache, export to a collector, and what flow records can and can't tell you.
- `flow-reading-ipfix`: an IP Flow Information Export (IPFIX) message byte by byte, templates first, then data records.
- `bgp-primer`: Border Gateway Protocol (BGP) sessions between autonomous systems. This site's edge router has external BGP sessions to two Internet Service Providers (ISPs). You don't change them here.
- iperf3: a tool that sends data for a set time and reports how much it sent. You run it once and read its last lines.

## Scenario

A small company's site has one edge router, `edge`, with two customers' local area networks (LANs) behind it and two providers in front: `isp1` and `isp2`, each in its own autonomous system (AS). `edge` and `core` are the company's own routers, in AS 65000; the company's flow collector, `collector`, sits on `core`'s LAN.

The network team can see from `edge`'s interface counters how busy each link is, but not whose traffic it is. Your job: turn on flow export on `edge`'s link to `isp1`, collect the records, and check that they add up.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| cli1 | customer A's host | | eth1 192.168.11.10/24 → edge |
| cli2 | customer B's host | | eth1 192.168.12.10/24 → edge |
| edge | FRRouting (FRR), AS 65000, the exporter (softflowd) | 10.255.0.1 | eth1 192.168.11.1/24 → cli1, eth2 192.168.12.1/24 → cli2, eth3 10.0.1.0/31 → isp1, eth4 10.0.2.0/31 → isp2, eth5 10.0.0.0/31 → core |
| core | FRR, AS 65000 | 10.255.0.2 | eth1 10.0.0.1/31 → edge, eth2 192.168.50.1/24 → collector |
| collector | the flow collector (nfcapd, nfdump) | | eth1 192.168.50.10/24 |
| isp1 | FRR, AS 65101 | 10.255.1.1 | eth1 10.0.1.1/31 → edge, eth2 203.0.113.1/24 → srv1, eth3 10.0.12.0/31 → isp2 |
| isp2 | FRR, AS 65102, with a host of its own on 198.51.100.1 | 10.255.2.1 | eth1 10.0.2.1/31 → edge, eth2 10.0.12.1/31 → isp1 |
| srv1 | a server at one of isp1's customers, iperf3 server | | eth1 203.0.113.10/24 → isp1 |

`edge` learns 203.0.113.0/24 from `isp1` and 198.51.100.0/24 from `isp2`, so traffic from either customer to `srv1` leaves on eth3, and traffic to 198.51.100.1 leaves on eth4. Every node keeps Coordinated Universal Time (UTC).

## Concepts for this lab

**Exporter and collector.** Flow export has two halves. The **exporter** watches packets and keeps the flow cache; here it's **softflowd**, a small program on `edge`'s Linux that captures one interface's packets with libpcap, the same capture library `tcpdump` uses. The **collector** receives the records and stores them; here it's **nfcapd**, from the nfdump tools, which writes what arrives to files, and **nfdump**, which reads those files and answers questions.

Nothing on `edge`'s forwarding changes: softflowd sees a copy of each packet, and the router forwards the original as before. Records travel over the User Datagram Protocol (UDP), on port 4739.

```mermaid
flowchart LR
  P["packets on eth3"] -->|"copies, libpcap"| S["softflowd on edge<br/>flow cache"]
  S -->|"IPFIX over UDP 4739<br/>templates, then records"| N["nfcapd on collector"]
  N -->|"a file every 10 s"| F["/var/lib/flows/nfcapd.YYYYMMDDhhmmss"]
  F --> D["nfdump: filter, add up, sort"]
```

**What softflowd sends.** softflowd's default format is NetFlow version 5, so this lab starts it with `-v 10`, which is IPFIX ([softflowd manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8)). As `flow-reading-ipfix` showed, the first messages carry **templates**, the layout of the records that follow, and a collector can't read a data record until it has the template it refers to.

**When a record is sent.** A flow stays in the cache while it's busy. softflowd sends its record when the flow is finished (for the Transmission Control Protocol (TCP), after both sides' FIN, or finish, flags; for anything else, after an **idle timeout** with no packets) or when it has been open for the **active timeout**, softflowd's `maxlife`, whichever comes first.

The defaults are long: `maxlife` is 604,800 seconds, a week. This lab sets 60 seconds, and `tcp.fin=1`, a one-second timeout after a connection's FINs. Even so, in this lab's trial runs a finished connection's record reached the collector 15 to 45 seconds after its last packet, so expect to wait up to a minute.

softflowd checks its cache for flows to expire every `expint` seconds, 60 by default; here 5. The next lab, `flow-edge-timeouts`, turns these levers further.

**nfcapd's files.** nfcapd keeps one file open, `nfcapd.current.<pid>`, and every `-t` seconds closes it under the time its period started, `nfcapd.YYYYMMDDhhmmss` here (`nfcapd -h` in nfdump 1.7.10: "set the interval to rotate nfcapd files"; the default is 300 seconds, and this lab uses 10, so you don't wait).

nfdump reads the closed files: a record shows up in nfdump's answers at the next rotation after it arrives.

## Part 1 — The collector

Start with the end that receives. Until something listens on the collector's port, records sent to it are simply dropped there.

**Task 1.** On `collector`, start nfcapd on UDP 4739, the IPFIX port, writing to `/var/lib/flows`, with a new file every 10 seconds:

```bash on:collector
nfcapd -D -w /var/lib/flows -p 4739 -t 10 -P /run/nfcapd.pid
pgrep -a nfcapd
ss -lun | grep 4739
```

| Option | Meaning |
|---|---|
| `-D` | run in the background, as a daemon |
| `-w /var/lib/flows` | the folder for its files |
| `-p 4739` | the UDP port to listen on (IPFIX's registered port) |
| `-t 10` | close the current file and start a new one every 10 seconds |
| `-P /run/nfcapd.pid` | write its process ID there, so you can stop it later |

```text
80 nfcapd
UNCONN 0      0            0.0.0.0:4739       0.0.0.0:*
```

`ss` shows the socket as `UNCONN`: UDP has no connections, so a listening UDP socket is just open. nfcapd receives NetFlow v5, v9 and IPFIX on the same port, and tells them apart by the version number at the start of each message.

```show
title: "nfcapd's folder, file by file"
text: "What /var/lib/flows holds a few seconds after Task 1, and what each name means."
simplifies: "Names from this lab's trial run; the numbers in yours follow the time you started."
scene: {type: table, from: "flow-edge-export trial, nfcapd 1.7.3 with -t 10 (Dec 24)"}
tables:
  "/var/lib/flows":
    columns: [file, holds]
    rows:
      - ["nfcapd.20261224052920", "05:29:20 to 05:29:30"]
      - ["nfcapd.20261224052930", "05:29:30 to 05:29:40"]
      - ["nfcapd.current.79", "now, still open"]
simulate:
  - caption: "Each closed file is named after the start of its 10 seconds. nfdump -R /var/lib/flows reads them all."
    mark: {"/var/lib/flows": {"nfcapd.20261224052920": {holds: info}, "nfcapd.20261224052930": {holds: info}}}
  - caption: "The open file ends in nfcapd's process ID. A record that has just arrived is in here, and shows up in nfdump's answers when the file closes."
    mark: {"/var/lib/flows": {"nfcapd.current.79": {holds: warn}}}
```

```quiz
question: "softflowd has just sent its first records to the collector, but `nfdump -R /var/lib/flows` doesn't show them yet. What is the most likely reason?"
choices:
  - text: "They are in `nfcapd.current.<pid>`, the file nfcapd still has open, and nfdump shows them when that file closes"
    correct: true
    why: "nfdump reads the closed files. With `-t 10`, the open file closes within 10 seconds, and the records show up at that rotation."
  - text: "nfcapd isn't really listening: `ss` shows its socket as `UNCONN`"
    why: "UDP has no connections, so a listening UDP socket always shows as `UNCONN`. nfcapd is listening on 4739."
  - text: "nfcapd only takes NetFlow version 5 on that port, and softflowd sends IPFIX"
    why: "nfcapd receives NetFlow v5, v9 and IPFIX on the same port, and tells them apart by the version number at the start of each message."
```

## Part 2 — The exporter

Now start softflowd on `edge`, watching eth3, the link to `isp1`. The Border Gateway Protocol (BGP) session to `isp1` crosses that link every few seconds, so there is something to see at once.

**Task 2.** On `edge`, in the shell:

```bash on:edge
softflowd -i eth3 -n 192.168.50.10:4739 -v 10 \
  -t maxlife=60 -t tcp.fin=1 -t expint=5 -p /run/softflowd-eth3.pid -c /run/softflowd-eth3.ctl
softflowctl -c /run/softflowd-eth3.ctl statistics
```

| Option | Meaning |
|---|---|
| `-i eth3` | capture this interface's packets, both directions |
| `-n 192.168.50.10:4739` | send records to the collector |
| `-v 10` | in IPFIX (version 10), not the default NetFlow v5 |
| `-t maxlife=60` | the active timeout: a record at least every 60 seconds for a long flow |
| `-t tcp.fin=1` | expire a closed TCP connection one second after its FINs, instead of 300 |
| `-t expint=5` | look for flows to expire every 5 seconds |
| `-p`, `-c` | its process ID file and its control socket, for `softflowctl` |

```text
softflowd[183]: Accumulated statistics since 2026-12-24T05:28:54 UTC:
Number of active flows: 0
Packets processed: 0
Fragments: 0
Ignored packets: 0 (0 non-IP, 0 too short)
Flows expired: 0 (0 forced)
Flows exported: 0 (0 records) in 0 packets (0 failures)
Packets received by libpcap: 10
Packets dropped by libpcap: 0
Packets dropped by interface: 0
```

Eight seconds after it started, libpcap has handed softflowd 10 packets, the BGP keepalives in both directions, but nothing has been exported yet: a BGP session is one long TCP flow, and its first record waits for the active timeout. **Packets dropped by libpcap** is the line to watch on a busy link: packets the capture couldn't keep up with are missing from every count.

```show
title: The exporter's records, on their way to the collector
text: "After Task 2: softflowd's IPFIX messages cross core's link to the collector, templates first and then data. Run Task 3 to see a burst when the transfer's record goes out."
live:
  link: core:eth2
  filter: udp port 4739
  label: IPFIX
  color: "#1c7ed6"
simulate:
  - caption: "softflowd on edge watches eth3, the link to isp1. The BGP session's keepalives cross it every few seconds, in both directions."
    send:
      - {from: edge, to: isp1, label: BGP keepalive, color: "#868e96"}
      - {from: isp1, to: edge, label: BGP keepalive, color: "#868e96", at: 0.8}
  - caption: "The keepalives go into the flow cache as one long TCP flow. Nothing is exported yet: the flow hasn't ended, and its first record waits for the active timeout, maxlife=60."
    ports: {edge:eth3: {text: "1 flow in cache", tone: info}}
  - caption: "softflowd sends its templates to the collector on UDP 4739: the layout its data records will use."
    send: [{path: [edge, core, collector], label: IPFIX template, color: "#1c7ed6"}]
  - caption: "When a flow ends or times out, its record leaves the cache in an IPFIX data message, across core's link to the collector."
    send: [{path: [edge, core, collector], label: IPFIX data, color: "#1c7ed6"}]
    ports: {edge:eth3: null}
```

```quiz
question: "Eight seconds after softflowd started on eth3, libpcap has handed it 10 packets of the BGP session to `isp1`, but `Flows exported` is 0. Why?"
choices:
  - text: "The BGP session is one long TCP flow that hasn't ended, so its first record waits for the active timeout, 60 seconds here"
    correct: true
    why: "A record leaves the cache when its flow ends or times out. The session goes on, and `maxlife=60` cuts its first record a minute after it entered the cache."
  - text: "The collector isn't reachable from `edge`"
    why: "softflowd hasn't tried to send anything yet: 0 records in 0 packets, with 0 failures. Nothing has timed out to be sent."
  - text: "libpcap dropped the packets before softflowd saw them"
    why: "`Packets dropped by libpcap` is 0. The packets arrived; their flow just isn't due yet."
```

## Part 3 — One transfer, two counts

A flow record is only useful if it's right. Check it against a sender that counts for itself: `iperf3` reports how much it sent.

**Task 3.** On `cli1`, send to `srv1` for 10 seconds at 20 megabits per second (Mbit/s):

```bash on:cli1
iperf3 -c 203.0.113.10 -b 20M -t 10
```

```text
[  5]   0.00-10.00  sec  23.9 MBytes  20.0 Mbits/sec    0             sender
[  5]   0.00-10.00  sec  23.9 MBytes  20.0 Mbits/sec                  receiver
```

iperf3 counts its own data, without headers, and its MBytes are 1,048,576 bytes each: 23.9 MBytes is about 25.06 million bytes (iperf3 rounds to a tenth), close to the 25,000,000 that 20 Mbit/s for 10 seconds would carry. Then wait. In this lab's trial runs, the transfer's record reached the collector 25 to 45 seconds after the transfer ended, and nfdump shows it once nfcapd has closed that file. On `collector`, about a minute later:

```bash on:collector
nfdump -R /var/lib/flows -N -q -o 'fmt:%ts %td %sap -> %dap %pkt %byt' 'src ip 192.168.11.10 and dst ip 203.0.113.10'
```

```text
2026-12-24 05:29:02.280            9.967    192.168.11.10:41838 ->     203.0.113.10:5201      2675 25156201
```

| nfdump option | Meaning |
|---|---|
| `-R /var/lib/flows` | read every file in the folder |
| `-N` | print numbers in full, not as 25.2 M |
| `-q` | no header and no summary |
| `-o 'fmt:…'` | your own columns: `%ts` start, `%td` duration, `%sap`/`%dap` address and port, `%pkt` packets, `%byt` bytes |
| `'src ip … and dst ip …'` | a filter, in nfdump's own syntax, close to `tcpdump`'s |

Read the record against iperf3's count:

- **Bytes: 25,156,201 against about 25.06 million.** The record counts whole Internet Protocol (IP) packets: each one's IP and TCP headers on top of the data. So the record is about 0.4% higher, which is the headers. In an earlier trial at higher rates, with fuller packets, softflowd's bytes were 0.06–0.12% over iperf3's.
- **Packets: 2,675.** That's far fewer than 25,000,000 bytes in 1,448-byte segments would need, about 17,000. In a container, Linux's Generic Receive Offload (GRO) has glued consecutive segments into larger ones before libpcap sees them, so the packet count is of those larger packets, not of what crossed a real wire. Bytes come out right; packet counts in this lab don't match the wire.
- **Duration: 9.967 seconds,** from the first packet to the last, close to iperf3's 10.
- **The port.** `5201` is iperf3's server port. iperf3 opens a second, small connection first for its control messages, so a looser filter also shows a record of a few packets, from another source port, to 5201.

```show
title: "One transfer, counted twice"
text: "Step through Task 3's two counts of the same 10 seconds: iperf3's on cli1, and the flow record's on the collector."
simplifies: "Numbers from this lab's trial run; yours differ a little."
scene: {type: table, from: "flow-edge-export trial: iperf3 3.17 on cli1, softflowd 1.1.0 on edge, nfdump 1.7.3 (Dec 24)"}
tables:
  "cli1 to srv1":
    columns: [count, iperf3, record]
    rows:
      - ["bytes", "about 25.06 M", "25,156,201"]
      - ["packets", "(not shown)", "2,675"]
      - ["seconds", "10.00", "9.967"]
simulate:
  - caption: "Bytes agree within about 0.4%: the record adds each packet's IP and TCP headers to the data iperf3 counted."
    mark: {"cli1 to srv1": {"bytes": {record: ok}}}
  - caption: "2,675 packets is far fewer than the roughly 17,000 segments the data needs: GRO glued them together before libpcap saw them. Packet counts in containers don't match the wire."
    mark: {"cli1 to srv1": {"packets": {record: warn}}}
  - caption: "The duration runs from the first packet the exporter saw to the last."
    mark: {"cli1 to srv1": {"seconds": {record: info}}}
```

One direction only: this record is cli1 to srv1. srv1's acknowledgments back to cli1 are a separate flow with the source and destination swapped, because the flow key includes direction. Ask for both, added up by their addresses:

```bash on:collector
nfdump -R /var/lib/flows -N -q -A srcip,dstip -o 'fmt:%sa -> %da %fl %pkt %byt' 'host 203.0.113.10'
```

`-A srcip,dstip` adds up records that share those fields; `%fl` is how many records went into each line. A long transfer, cut into several records by the active timeout, comes back together this way.

```quiz
question: "softflowd's record says 25,156,201 bytes; iperf3 says it sent 23.9 MBytes, about 25.06 million. Which is right?"
choices:
  - text: "Both: the record counts whole IP packets, headers included, and iperf3 counts only its data"
    correct: true
    why: "A flow record's octet count is of the packets as the exporter saw them, from the IP header on. The difference of about 0.4% is the IP and TCP headers."
  - text: "iperf3: the exporter counted some packets twice"
    why: "softflowd sees each packet once per interface it captures on. Here only eth3, and the difference is the size of the headers."
  - text: "The record: iperf3 doesn't count retransmitted data"
    why: "There were 0 retransmissions in this run (the column after the rate), so that isn't the gap here."
```

```quiz
question: "cli1's transfer was about 25 million bytes, which in 1,448-byte segments is about 17,000 packets, but its record says 2,675 packets. Why so few?"
choices:
  - text: "In the container, Generic Receive Offload (GRO) glued consecutive segments into larger packets before libpcap saw them"
    correct: true
    why: "softflowd counts the packets libpcap hands it. GRO had already merged them, so the bytes are right and the packet count isn't the wire's."
  - text: "softflowd sampled the link and counted only some of the packets"
    why: "Task 2 starts softflowd without `-s`, so it meters every packet libpcap hands it. The count is low because the packets themselves were merged."
  - text: "iperf3's `-b 20M` sends fewer, larger packets"
    why: "`-b` sets the rate, not the packet size. The data still leaves cli1 in TCP segments; what changed their number is GRO, on the way to libpcap."
```

```quiz
question: "The filter `src ip 192.168.11.10 and dst ip 203.0.113.10` shows one record. Where are srv1's acknowledgments to cli1?"
choices:
  - text: "In a record of their own, with source and destination swapped, because the flow key includes direction"
    correct: true
    why: "Each direction is its own flow. The filter `host 203.0.113.10` with `-A srcip,dstip` shows both lines."
  - text: "Counted into the same record, since they belong to the same connection"
    why: "A flow record is one direction of a conversation. softflowd keeps both directions of a connection in one cache entry, but writes srv1's packets to cli1 out as their own record, with the addresses and ports swapped."
  - text: "Nowhere: softflowd on eth3 only captures packets leaving `edge`"
    why: "`-i eth3` captures the interface's packets in both directions, so srv1's packets arriving on eth3 are metered too."
```

## Summary

- You started a collector and an exporter, and checked one transfer's flow record against the sender's own count.
- The exporter works on copies of the packets, so turning it on doesn't change how the router forwards them.
- softflowd's defaults are NetFlow v5 and an active timeout of a week. This lab sets IPFIX and 60 seconds.
- A record takes time to show up: the flow has to end or time out, the exporter has to check its cache, and nfdump reads only the files nfcapd has closed.
- A record's bytes come out a little above the sender's count, because the record includes each packet's IP and TCP headers.
- In a container, a record's packet count doesn't match the wire, because GRO joins segments before the exporter sees them.
- Each direction of a conversation is a flow of its own, and nfdump can add records up by the fields you choose.
- Packets that libpcap drops are missing from every count, so watch that line of the exporter's statistics on a busy link.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Exporter | The program that watches packets, keeps the flow cache and sends records; here softflowd | Concepts for this lab |
| Collector | The server that receives records and stores them; here nfcapd | Concepts for this lab |
| libpcap | The packet-capture library softflowd uses to get copies of an interface's packets | Concepts for this lab |
| Active timeout | How long a flow may be open before a record is sent anyway | Concepts for this lab |
| Idle timeout | How long a flow may go without packets before its record is sent | Concepts for this lab |
| File rotation | nfcapd closing its current file and starting a new one at a set interval | Concepts for this lab |
| Flow statistics | The exporter's own counts of packets, drops, active flows and flows exported | Part 2 — The exporter |
| Generic Receive Offload (GRO) | Linux joining consecutive segments into larger ones before a capture sees them | Part 3 — One transfer, two counts |
| Aggregation | Adding up records that share chosen fields | Part 3 — One transfer, two counts |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check flow-edge-export
```

## Security lens

- **What flow records show:** every conversation on the watched link, its addresses, ports, sizes and times, but no payload. That's often enough to spot a host that suddenly sends far more than usual, or talks to a port it never used before.
- **What they cost to protect:** the records themselves are sensitive: who talked to whom is private data. IPFIX over UDP isn't encrypted, so keep the collector on a management network, as here behind `core`, and limit who can reach UDP 4739 on it.
- **What an attacker could do:** anyone who can send UDP to the collector can inject records that look like `edge`'s, and nfcapd will store them. Request for Comments (RFC) 7011 §11 describes encrypted, authenticated transports for IPFIX; softflowd doesn't offer them, so the network has to keep strangers away from the collector's port.

## Further consideration

1. softflowd here captures on eth3 only. What would you miss about traffic between `cli1` and `cli2`, and where would you have to watch to see it?
2. The packet count in a container is of GRO's larger packets. On a hardware router that counts in its forwarding chips, would you expect bytes, packets, or both to match the wire?
3. The record arrived 25 to 45 seconds after the transfer ended, and nfcapd closes files every 10 seconds. With the default 300-second rotation, how stale could nfdump's newest answer be?

## Reference

- [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html): IPFIX, its messages, templates and security (Parts 2 and 3); UDP only on contained or provisioned paths (§10.1, Introduction).
- [RFC 3954](https://www.rfc-editor.org/rfc/rfc3954.html): NetFlow version 9; why it exports over UDP, and the dedicated link it advises (§3.3, Introduction).
- [softflowd 1.1.0 manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8): `-i`, `-n`, `-v`, `-t` and its timeouts, `softflowctl` (Part 2).
- [nfdump](https://github.com/phaag/nfdump): nfcapd and nfdump, its filters and `-A` aggregation; `nfcapd -h` and `nfdump -h` (1.7.10) for `-t`, `-w`, `-p` and `-o fmt:` (Parts 1 and 3); its README for what the tools collect (Introduction).
- [softflowd 1.1.0 README](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/README): what softflowd is, a flow-based network monitor reporting NetFlow (Introduction).
- [sFlow.org, network equipment](https://sflow.org/products/network.php): the devices listed as able to export sFlow (Introduction).
- [iperf3](https://software.es.net/iperf/invoking.html): `-c`, `-b` and `-t` (Part 3).
