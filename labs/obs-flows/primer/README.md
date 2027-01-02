# Flow records: who talked to whom, and how much

## Introduction

**The problem flow records solve.** An interface counter tells you that a link carried 800 Mbit/s at 14:00. It can't tell you whose traffic that was. To answer "who is using this link?", a router has to look at the packets themselves and keep a tally per conversation: from this address and port, to that address and port, so many packets, so many bytes, from this moment to that one. That tally is a **flow record**, and the router sends its records to a **collector** that stores them and answers questions from them.

**Where it came from: the flow cache and NetFlow.** Cisco's patent behind the cache, filed on May 28, 1996 by Darren R. Kerr and Barry L. Bruins, is titled "Network flow switching and flow data export". Its core idea: a router works out how to handle the first packet of a flow, caches that decision, and applies it to the packets that follow ([US patent 6,243,667](https://patents.google.com/patent/US6243667B1/en)). Kentik's Avi Freedman says the cache came first: NetFlow began as a byproduct of a Cisco effort to run access control lists (ACLs) faster. Export came later, at the request of operators who "were mostly limited to looking at SNMP totals", the Simple Network Management Protocol's interface counters ([Kentik, 2016](https://www.kentik.com/blog/netflow-sflow-and-flow-extensibility-part-1/)). That is the gap this lesson opened with.

**From NetFlow v9 to IPFIX.** The Internet Engineering Task Force (IETF) and its IP Flow Information Export (IPFIX) Working Group first wrote down what flow export had to do: [Request for Comments (RFC) 3917](https://www.rfc-editor.org/rfc/rfc3917.html) (October 2004), by J. Quittek, T. Zseby, B. Claise and S. Zander, lists the uses, from usage-based accounting to attack detection (§3). It also weighed five submitted protocols against those requirements, NetFlow v9 among them. The evaluation, by S. Leinen, recommended v9 ([RFC 3955](https://www.rfc-editor.org/rfc/rfc3955.html) §5.1). For a carrier-grade accounting protocol, it said, one of three other candidates would probably have been the choice (§5).

The first IPFIX standard was [RFC 5101](https://www.rfc-editor.org/rfc/rfc5101.html) in January 2008; RFC 7011, edited by B. Claise of Cisco and B. Trammell, replaced it in September 2013 while staying interoperable with it (RFC 7011 §1.1). Its header lists it as Internet Standard 77.

**sFlow.** RFC 3176, from September 2001, is by P. Phaal, S. Panchen and N. McKee of InMon Corporation ([RFC 3176](https://www.rfc-editor.org/rfc/rfc3176.html)). Version 5 (July 2004) is by Peter Phaal of InMon and Marc Lavine of Foundry Networks ([sFlow version 5](https://sflow.org/sflow_version_5.txt)).

**Where it's used today.** Flow export is built into network equipment from many vendors: sFlow.org's list of devices that can export sFlow runs from Arista, Aruba and Cisco switches and routers to Dell, D-Link and many more ([sFlow.org, network equipment](https://sflow.org/products/network.php)). On the receiving side, nfdump, the collector in this module's labs, describes itself as tools for collecting, storing, processing and analyzing NetFlow, IPFIX, sFlow and packet-capture data ([nfdump](https://github.com/phaag/nfdump)). Defenders read the same feeds to spot floods: FastNetMon, an open-source detector of Distributed Denial of Service (DDoS) attacks, takes NetFlow, IPFIX and sFlow, finds hosts sending or receiving large volumes of traffic, and can react with a Border Gateway Protocol (BGP) announcement ([FastNetMon](https://github.com/pavel-odintsov/fastnetmon)).

**Where this lesson fits.** This reading opens the Observability area's flow module, after the logs module (`obs-logs`). This lesson has nothing to run. It shows what a flow is, how a cache builds a record, what NetFlow and IPFIX send and why templates matter, how sFlow differs, and what flow records can and can't tell you. Every output in it comes from a trial run on PYITE's own images: softflowd, a small exporter program, on an FRRouting (FRR) router, sending IPFIX to nfcapd, a collector program. The next lesson, `flow-reading-ipfix`, takes one IPFIX message apart byte by byte. After it, the `flow-edge` series builds the network the card below follows, in four steps (`flow-edge-export`, `flow-edge-timeouts`, `flow-edge-sampling`, `flow-edge-analysis`), and `flow-troubleshooting` closes the module.

## Before you start

- `snmp-primer`: the five signals, and where flow records sit among them.
- `basics-packets`: addresses, ports and the protocol number in a packet's headers.
- `services-logging-snmp`: a device sending what it sees to a server that collects it.
- How a Transmission Control Protocol (TCP) connection ends: the FIN flag closes it in order, and the RST flag breaks it off.
- What an autonomous system (AS) is: a network under one routing policy, with a number that the Border Gateway Protocol (BGP) uses to name it. You don't need to have set up BGP.

## The big picture

The router keeps its tallies in a table in memory, the **flow cache**. Every packet that crosses a watched interface is looked up in the cache by its Internet Protocol (IP) addresses, ports and protocol, and counted against the matching entry. When an entry is finished, or has been open long enough, the router turns it into a record and sends it on.

The formats for sending them are **NetFlow**, Cisco's, in versions 5 and 9, and **IP Flow Information Export (IPFIX)**, the Internet Engineering Task Force (IETF) standard built on NetFlow version 9 (Request for Comments (RFC) [7011](https://www.rfc-editor.org/rfc/rfc7011.html) §3.1). A different design, **sFlow**, keeps no cache at all: it copies the headers of one packet in N and sends them straight away.

```mermaid
flowchart LR
  C["cli1, cli2<br/>(hosts)"] -->|"packets"| E["edge (FRR)<br/>softflowd: flow cache"]
  E -->|"packets"| S["srv1, isp1, isp2"]
  E -->|"IPFIX over UDP 4739<br/>flow records"| COL["collector<br/>nfcapd, nfacctd"]
  CORE["core (FRR)"] -->|"BGP routes"| COL
  COL --> Q["nfdump, Grafana<br/>top talkers, by AS"]
```

The card below follows one transfer through the network the labs build, `flow-edge`, from the packets to the answer. The byte counts are from a recorded run of its last step, `flow-edge-analysis`.

```show
title: From packets to "whose traffic was it?"
text: "cli1 sends to srv1 through edge. softflowd on edge counts the packets and sends records to the collector, which adds routes from core and answers by Autonomous System."
simplifies: "The flow-edge network with cli2 and isp2 left out of the picture; their traffic is in the last table row. nfcapd, which hands the records on to nfacctd, is drawn as one collector."
stage:
  nodes:
    cli1: {at: [80, 120], kind: host, label: cli1}
    edge: {at: [300, 120], label: "edge (softflowd)"}
    isp1: {at: [520, 120], label: isp1}
    srv1: {at: [720, 120], kind: host, label: srv1}
    core: {at: [300, 290], label: core}
    collector: {at: [540, 290], kind: server, label: collector}
  links: [cli1-edge, edge-isp1, isp1-srv1, edge-core, core-collector]
tables:
  "collector: bytes by destination AS":
    columns: [destination AS, packets, bytes]
    rows:
      - ["—", "—", "no records yet"]
simulate:
  - caption: "cli1, 192.168.11.10, sends an iperf3 transfer to srv1, 203.0.113.10. edge forwards it out of eth3 to isp1, as any router would."
    send:
      - {path: [cli1, edge, isp1, srv1], label: "data", color: "#e8590c"}
  - caption: "softflowd on edge reads a copy of every packet on eth3 and counts it in its flow cache, by addresses, ports and protocol. Counting doesn't change where the packets go."
    send:
      - {path: [cli1, edge, isp1, srv1], label: "data", color: "#e8590c"}
  - caption: "When the flow's entry expires, edge sends a record, IPFIX over UDP to port 4739, to the collector at 192.168.50.10. It crosses core like any other packet."
    send:
      - {path: [edge, core, collector], label: "record", color: "#1c7ed6", pdu: {proto: IPFIX data record, source: "192.168.11.10", destination: "203.0.113.10:5201", protocol: TCP}}
  - caption: "core peers the Border Gateway Protocol (BGP) with nfacctd on the collector and sends it edge's routes. nfacctd learns that 203.0.113.0/24 lies in AS 65101, isp1's."
    send:
      - {path: [core, collector], label: "BGP routes", color: "#2b8a3e"}
  - caption: "nfacctd adds the AS to each record, and the module's flowtop script adds the records up by destination AS. cli1's transfer: 25,530,359 bytes to AS 65101."
    tables: {"collector: bytes by destination AS": {del: ["—"], set: [["65101", "2,804", "25,530,359"]]}}
  - caption: "cli2's transfer to isp2's network, in the same run, shows up as AS 65102. The question 'whose traffic?' now has an answer per network, which no interface counter gives."
    tables: {"collector: bytes by destination AS": {set: [["65101", "2,804", "25,530,359"], ["65102", "1,320", "12,148,600"]]}}
```

### Concepts for this lesson

- **Flow.** The packets that pass one point in the network during some time and share the same key fields, such as the same addresses, ports and protocol.
- **Flow key.** The fields that decide which flow a packet belongs to. The classic key is five fields, the **5-tuple**.
- **Flow record.** What the exporter sends about one flow: its key, and what it measured, such as bytes, packets and first and last time.
- **Flow cache.** The exporter's table of flows still being counted, one entry per key.
- **Exporter.** The device or program that meters packets and sends records: here, softflowd on the router `edge`.
- **Collector.** The server that receives records and stores them: here, nfcapd, and pmacct's nfacctd.
- **Template.** In NetFlow v9 and IPFIX, a description of a record's fields, sent ahead of the records that use it.
- **Active timeout.** How long a flow may stay in the cache while still busy before a record is sent anyway.
- **Idle timeout.** How long a flow may go without a packet before it's counted as finished. It's also called the **inactive timeout**; softflowd and IPFIX say idle, and so does this module's text.

```quiz
question: "The interface counter on edge's eth3 shows 20 Mbit/s. What can flow records from edge add that the counter can't?"
choices:
  - text: "Which addresses, ports and protocols made up those 20 Mbit/s, and how many bytes each"
    correct: true
    why: "A flow record keeps a tally per key (addresses, ports, protocol), so the collector can split the link's traffic by conversation. The counter has one total per interface."
  - text: "Whether the packets reached srv1"
    why: "A record counts what passed one point, edge's eth3. It knows nothing about what happened after that; a probe answers that question."
  - text: "What the packets carried"
    why: "A record holds header fields and counts, never payload. For contents you need a packet capture."
```

## What a flow is: the key fields

[RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html) §2 defines a flow as "a set of packets or frames passing an Observation Point in the network during a certain time interval" that share some common properties. The properties chosen are the **flow key**. The usual key is the 5-tuple: source address, destination address, source port, destination port and protocol. The RFC notes that this key "groups together all packets belonging to a single direction of communication on a single socket".

So a flow is one direction of one conversation. A Transmission Control Protocol (TCP) connection between a client and a server is two flows: client to server, and server to client. Everything else in the record is measured, not part of the key: the bytes and packets counted, the time of the first and last packet, the TCP flags seen. An exporter can add fields it learns from forwarding the packet, such as the interface it came in on, and a collector can add more, such as the Autonomous System (AS) each address belongs to, from the Border Gateway Protocol (BGP).

Here is one real 10-second `iperf3` transfer, from a client at 198.51.100.10 through a router running softflowd to a server at 203.0.113.20. `iperf3` opened two TCP connections: a small one, and the one that carried the data. That's four flows.

```show
title: One iperf3 run, seen as flows
text: "Two TCP connections, each in two directions: four flows, each with its own key and its own counts."
simplifies: "Each flow's counts are the sum of the records the exporter sent for it; the flags, times and interfaces are left out."
scene:
  type: table
  from: "flow trial Dec 23: softflowd 1.1.0 on pyite/frr, nfdump 1.7.3, iperf3 in pyite/host"
tables:
  "one iperf3 run, as flows":
    columns: [flow, source, destination, packets, bytes]
    rows:
      - [data out, "198.51.100.10:51012", "203.0.113.20:5201", "586", "25,066,021"]
      - [data back, "203.0.113.20:5201", "198.51.100.10:51012", "280", "14,580"]
      - [small out, "198.51.100.10:51008", "203.0.113.20:5201", "16", "1,358"]
      - [small back, "203.0.113.20:5201", "198.51.100.10:51008", "12", "973"]
simulate:
  - caption: "The data connection, client to server: its key is the 5-tuple 198.51.100.10 port 51012 to 203.0.113.20 port 5201, protocol TCP. Every packet with exactly that key is counted here."
    mark: {"one iperf3 run, as flows": {data out: {source: info, destination: info}}}
  - caption: "The same connection in the other direction has the key swapped, so it's a flow of its own: the server's acknowledgments, 280 packets and only 14,580 bytes."
    mark: {"one iperf3 run, as flows": {data back: info}}
  - caption: "A second, small connection from another client port, 51008. A different port means a different key, so two more flows."
    mark: {"one iperf3 run, as flows": {small out: muted, small back: muted}}
  - caption: "iperf3 said it sent 25,034,752 bytes of data. The flows count 25,066,021: 0.12% more, because a flow's byte count includes each packet's IP and TCP headers, which iperf3 doesn't count."
    mark: {"one iperf3 run, as flows": {data out: {bytes: ok}}}
  - caption: "586 packets for 25 million bytes is about 42,800 bytes a packet, far above the link's 1,500. The exporter counted packets after the Linux kernel had joined them, so packets here aren't wire packets."
    mark: {"one iperf3 run, as flows": {data out: {packets: warn}}}
```

The byte count matching to within a header's worth is what makes flow records trustworthy for "how much". The registry of IPFIX fields, kept by the Internet Assigned Numbers Authority (IANA), defines the byte counter, `octetDeltaCount`, as including "IP header(s) and IP payload" ([IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml)).

The packet count is a different story in containers. Linux's Generic Receive Offload (GRO) glues consecutive segments of one flow into one large segment before a capture program sees them, so an exporter that captures with libpcap, the packet-capture library, counts the glued segments (`tcp-segments-latency-offloads` shows GRO in a capture). In PYITE's trial T3 (softflowd 1.1.0 on an FRR router, nfdump 1.7.3) the records averaged 43,790 bytes a packet. In the labs, read bytes; treat packets with care.

<details class="deeper"><summary>Going deeper: choosing the key, and keeping both directions in one record</summary>

**A coarser key.** The 5-tuple is a choice, not a law. softflowd's `-T` sets its key ([softflowd manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8)): `full`, the default, is addresses, ports and protocol; `proto` drops the ports; `ip` keeps only the two addresses; `vlan` adds the virtual LAN (VLAN) ID to `full`, and `ether` adds the Ethernet addresses as well. A coarser key means fewer cache entries and fewer records, "at the cost of some detail being lost", as the manual puts it. With `-T ip`, the iperf3 run above would fold its two connections into one flow per direction, and the ports could no longer tell the data connection from the small one.

**One entry, two directions.** softflowd's cache doesn't hold two independent entries for the two directions of a conversation. One entry keeps both endpoints and a separate byte and packet counter for each direction, and at expiry it writes the entry out as two records, one per direction, leaving out a direction that carried nothing ([ipfix.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/ipfix.c), `ipfix_flow_to_flowset`). That's why the two directions of a connection always leave the cache together, in the same message.

**Biflows.** [RFC 5103](https://www.rfc-editor.org/rfc/rfc5103.html) defines a **biflow**: one record that carries both directions. The forward direction uses the normal elements, and each reverse field is the same element number with the enterprise bit set and enterprise number 29305, which RFC 5103 §6.1 reserves for "reverse" elements. Its `biflowDirection` element says how the exporter chose which end is the source: arbitrarily (0), the initiator (1), the reverse of that (2), or the end outside a defined perimeter (3) (§6.3).

softflowd sends biflows with `-b`, IPFIX only, and builds the reverse fields with that same 29305. This module doesn't use `-b`: one record per direction is what nfdump and nfacctd read most simply, and what RFC 5103 calls a **uniflow**.

</details>

```quiz
question: "cli1 runs one iperf3 test to srv1, and iperf3 opens two TCP connections. How many flow records does softflowd write for it, with its default key?"
choices:
  - text: "Four: each connection in each direction"
    correct: true
    why: "The default key is the 5-tuple, and a flow record covers one direction of it. softflowd keeps each connection in one cache entry, but writes each direction as its own record: two connections, two directions, four records."
  - text: "Two: one per TCP connection"
    why: "Two is how many cache entries softflowd keeps, one per connection. Without `-b`, it writes each entry out as two records, one per direction, because the two directions have their addresses and ports swapped."
  - text: "One: all the packets are between cli1 and srv1"
    why: "Only a key of the two addresses alone (softflowd's `-T ip`) would fold the connections together, and even then each direction is its own record. The default key includes the ports and protocol."
```

```quiz
question: "A record of a 10-second transfer says 586 packets and 25,066,021 bytes. The link carries frames of at most 1,500 bytes. Which number do you use?"
choices:
  - text: "The bytes: they match what the application sent, plus headers"
    correct: true
    why: "The byte count came within 0.12% of iperf3's own count, the difference being IP and TCP headers. The packet count is of segments the kernel had already joined."
  - text: "The packets: a packet count can't be wrong"
    why: "softflowd counts what libpcap hands it, and Generic Receive Offload had glued segments together first. 25 million bytes in 586 packets is about 42,800 bytes a packet, which no 1,500-byte link carries."
  - text: "Neither: a record's counters are only estimates"
    why: "Without sampling, a flow cache counts every byte it sees. The bytes here are exact for what passed edge."
```

## The flow cache: how a record is made

The exporter's **metering process** looks at each packet, works out its key, and finds the entry for that key in the cache. No entry means a new flow: it creates one. An entry means a known flow: it adds the packet's bytes, adds one to its packets and moves its last-seen time on. A record is sent only when the entry **expires**. NetFlow v9 ([RFC 3954](https://www.rfc-editor.org/rfc/rfc3954.html) §3.2) and the IPFIX architecture ([RFC 5470](https://www.rfc-editor.org/rfc/rfc5470.html) §5.1.1) give the same reasons:

- **End of flow.** The exporter sees the end, such as a TCP FIN or RST flag.
- **Idle.** No packet for this key within the idle timeout. For the User Datagram Protocol (UDP), which has no end marker, this is the usual way a flow ends.
- **Active.** The flow is still busy but has been in the cache longer than the active timeout. The exporter sends a record and keeps counting, so a long transfer arrives as several records.
- **Resources.** The cache is full, or a counter is about to overflow, so a flow is expired early.

The cache came first and export later, when operators who could see only interface totals asked for it ([Kentik, 2016](https://www.kentik.com/blog/netflow-sflow-and-flow-extensibility-part-1/)). The Introduction tells that story.

Neither specification says how long the timeouts should be. RFC 3954 §3.2 says each SHOULD be configurable at the exporter, and RFC 5470 §5.1.1 leaves the active timeout to a configurable "periodicity or expiration policy". Neither says why it sets no value, so each exporter ships its own defaults. The trade-off is plain from the mechanism: a short active timeout means earlier news and finer time slices, at the cost of more records for the exporter to send and the collector to store.

The two timeouts are the exporter's most important settings. softflowd's defaults, from its own help output, are 3,600 seconds for an open TCP connection, 300 for UDP and 604,800, a whole week, for a flow's maximum life, its active timeout ([softflowd manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8)). With that default, a backup that runs for six hours sends its first record only after it ends. The trial below set the active timeout to 4 seconds, so a 10-second transfer comes out in pieces.

```show
title: One transfer through the flow cache
text: "cli1 sends to srv1 through edge for 10 seconds. edge counts every packet against one cache entry and sends a record each time the entry expires."
simplifies: "Node names as in flow-edge; the addresses, times and counts are from the Dec 23 trial (198.51.100.10 to 203.0.113.20, not the lab's 192.168.11.10 to 203.0.113.10), with a 4-second active timeout. Only the data flow, client to server, is shown."
stage:
  nodes:
    cli1: {at: [80, 140], kind: host, label: cli1}
    edge: {at: [320, 140], label: "edge (softflowd)"}
    srv1: {at: [560, 140], kind: host, label: srv1}
    collector: {at: [320, 300], kind: server, label: collector}
  links: [cli1-edge, edge-srv1, edge-collector]
tables:
  "edge's flow cache":
    columns: [key, packets, bytes, state]
    rows:
      - ["51012 → 5201", "—", "—", "no entry"]
simulate:
  - caption: "23:31:02.003. The first packet of the transfer reaches edge. No entry has its key, so edge creates one and starts counting."
    send:
      - {path: [cli1, edge, srv1], label: "data", color: "#2b8a3e"}
    tables: {"edge's flow cache": {set: [["51012 → 5201", "counting", "counting", "new"]]}}
  - caption: "Each further packet with the same key is added to the entry. edge forwards the packets as usual; counting doesn't change where they go."
    send:
      - {path: [cli1, edge, srv1], label: "data", color: "#2b8a3e"}
    tables: {"edge's flow cache": {set: [["51012 → 5201", "counting", "counting", "active"]]}}
  - caption: "23:31:07. The entry has been open longer than the 4-second active timeout. edge sends a record of what it counted so far and starts the entry again from zero."
    send:
      - {path: [edge, collector], label: "record 1", color: "#1c7ed6", pdu: {proto: IPFIX data record, key: "198.51.100.10:51012 → :5201", packets: "300", bytes: "12,664,469", end reason: "2, active timeout"}}
    tables: {"edge's flow cache": {set: [["51012 → 5201", "0", "0", "restarted"]]}}
  - caption: "23:31:12. The transfer is still running, and edge cuts the entry again after 4.9 seconds: a second record. softflowd labels this one idle timeout; flow-reading-ipfix shows why."
    send:
      - {path: [edge, collector], label: "record 2", color: "#1c7ed6", pdu: {proto: IPFIX data record, key: "198.51.100.10:51012 → :5201", packets: "279", bytes: "12,204,204"}}
    tables: {"edge's flow cache": {set: [["51012 → 5201", "0", "0", "restarted"]]}}
  - caption: "Both ends send FIN. edge sees the end of the connection, and after its short FIN timeout sends the last record and removes the entry."
    send:
      - {path: [edge, collector], label: "record 3", color: "#1c7ed6", pdu: {proto: IPFIX data record, key: "198.51.100.10:51012 → :5201", packets: "7", bytes: "197,348", end reason: "3, end of flow"}}
    tables: {"edge's flow cache": {set: [["51012 → 5201", "—", "—", "removed"]]}}
  - caption: "The collector has three records for one connection. Added up they give the whole transfer, but it learned about the first byte only 5 seconds after it was sent."
    tables: {"edge's flow cache": {set: [["51012 → 5201", "586 in all", "25,066,021", "3 records sent"]]}}
```

That delay is the price of a cache: a record can't leave before its flow expires. The `flow-edge-timeouts` lab gives you both timeouts as levers and measures what they do.

<details class="deeper"><summary>Going deeper: where the meter sits, ingress and egress, and what softflowd puts in the direction fields</summary>

**The observation point.** RFC 7011 §2 calls the place where packets are metered the **observation point**: a line with a probe on it, a shared Ethernet segment, a single port of a router, or a set of a router's interfaces. On a router the meter usually sits on an interface, and it can watch the packets arriving there (**ingress**) or leaving (**egress**). IANA's `flowDirection` element (61) says which: 0 for ingress, 1 for egress. `ingressInterface` (10) and `egressInterface` (14) carry the interface index, the `ifIndex` of the Interfaces Management Information Base (MIB), that the packets came in on and went out of ([IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml)).

**Counting a packet twice.** A packet that crosses a router arrives on one interface and leaves on another. If both interfaces meter ingress and egress, the same packet is counted at each of the two points it passes, in two records, and a collector that adds up everything from that router counts the traffic twice. A design picks one direction per interface, or the collector filters by `flowDirection` and interface before adding.

**softflowd is a different kind of meter.** It reads a copy of every packet on one interface through libpcap, both directions at once. In the labs, one softflowd on `edge`'s eth3 sees cli1's data leaving for isp1 and srv1's replies coming back, and a second on eth4 sees only eth4's traffic.

The fields that name a direction mean less than they would on a router's hardware meter. Both interface fields get the same number: the index given as `-i 3:eth3`, or 0 when, as in the labs, only the name is given ([softflowd.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.c)). And `flowDirection` is the record's place in softflowd's pair: 0 for the direction whose source address is the numerically lower one, 1 for the other ([ipfix.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/ipfix.c)). In this module, tell directions apart by the addresses, not by these fields.

</details>

<details class="deeper"><summary>Going deeper: when the cache is full</summary>

A flow cache is memory, and memory runs out. softflowd tracks at most 8,192 flows by default, "slightly less than 800k of working data", and `-m` changes the limit. Past it, "the flows which have least recently seen traffic are forcibly expired" ([softflowd manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8)). That's the **resources** reason for expiry from the list above, and IPFIX's `flowEndReason` has a value for it: 5, lack of resources ([IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml)).

softflowd 1.1.0 sends 5 only for its 2 GiB expiry, though: a flow pushed out of a full cache keeps the reason it last had ([softflowd.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.c)). Its own count is in `softflowctl statistics`, on the `maxflows` line under "Expired flow reasons".

Nothing is lost when that happens: the evicted flow's counts leave as a record, and if more packets come, a new entry starts. What changes is the shape of the data. A cache under pressure cuts flows into more, shorter records, and the collector sees more records per conversation than the timeouts alone explain.

Many short flows at once, such as a scan of many addresses or a flood of spoofed sources, are what fill a cache: each new key needs an entry. So a sudden rise in forced expiries is a signal worth watching on its own. Sampling (`flow-reading-ipfix`) is the other answer to a cache that can't keep up: meter fewer packets, so fewer keys reach the cache.

</details>

```quiz
question: "In the trial, softflowd ran with a 4-second active timeout. When did the collector first hear about the 10-second transfer?"
choices:
  - text: "About 5 seconds after it started, when the entry passed the active timeout"
    correct: true
    why: "The first record covered 23:31:02.003 to 07.044 and reached the collector at 07.047, 3 ms later. A busy flow sends its first record at the active timeout, not when it ends."
  - text: "When the first packet reached edge"
    why: "A flow cache sends nothing until an entry expires. The first packet only creates the entry."
  - text: "Only when the transfer ended with FIN"
    why: "That's what happens with softflowd's default active timeout of a week. With 4 seconds, the busy flow was cut into records while it ran."
```

```quiz
question: "A host makes one Domain Name System lookup over UDP: one query, one answer. What ends that flow's entry in softflowd's cache?"
choices:
  - text: "The inactive (idle) timeout: no more packets with that key arrive"
    correct: true
    why: "UDP has no end marker, so the exporter can only wait. softflowd's UDP idle timeout defaults to 300 seconds, so the record leaves about five minutes after the answer."
  - text: "The answer packet, which ends the exchange"
    why: "The exporter can't know an answer is the last packet; only TCP's FIN or RST mark an end it can see."
  - text: "The active timeout"
    why: "The active timeout cuts flows that are still busy. A flow of two packets is quiet long before that, so the idle timeout ends it first."
```

## Export: from the cache to a collector

Expired records are gathered into **export messages** and sent to the collector, usually over the User Datagram Protocol (UDP). IPFIX collectors listen on port 4739 by default. RFC 7011 requires every implementation to support the Stream Control Transmission Protocol (SCTP), and allows UDP and TCP (§10.1). softflowd can use any of the three (`-P`); given none, it sent UDP in the trial. UDP has no retries, so a lost message is lost records; each message carries a **sequence number** so the collector can count what went missing (§10.3.2).

Why UDP, when it loses records? RFC 3954 gives NetFlow v9's reason: UDP was used "to achieve efficiency in terms of processing at the Exporter while handling high volumes of Export Packets" ([RFC 3954](https://www.rfc-editor.org/rfc/rfc3954.html) §3.3). The same section says what that costs: UDP doesn't back off when the network is congested, so in a network where that matters, the exporter should reach its collector over a dedicated link, where a burst of export traffic hurts nothing else.

When the IETF wrote down what a standard had to do, it asked for more. A congestion-aware transport had to be supported, and the collector had to be told of lost records well enough to "gauge the number of flow records lost" ([RFC 3917](https://www.rfc-editor.org/rfc/rfc3917.html) §6.3.1, §6.3.2). IPFIX's sequence number is that gauge (RFC 7011 §3.1), and its mandatory SCTP is the answer to the first demand.

A collector does two jobs: it receives and stores, and it answers questions. In this module, `nfcapd` receives and writes the records into files, a new one at a set interval (`-t`, 60 seconds in the trial), and `nfdump` reads those files: list the records, filter them, add them up per address or port, sort the top talkers ([nfdump](https://github.com/phaag/nfdump)). pmacct's `nfacctd` is a second collector, used in `flow-edge-analysis`: it also peers BGP with a router, so it can add each address's AS number to the records it stores ([pmacct QUICKSTART](https://github.com/pmacct/pmacct/blob/master/QUICKSTART)).

```show
title: The collector puts the pieces back together
text: "nfdump reads what nfcapd stored for the transfer above: three records, then the same three added up into one flow."
simplifies: "Column spacing narrowed and the summary lines cut short; the dates are UTC."
scene:
  type: terminal
  host: "collector: nfdump"
  prompt: "$"
  from: "flow trial Dec 23: softflowd 1.1.0 on pyite/frr, nfcapd and nfdump 1.7.3"
simulate:
  - caption: "Filter on the client's port 51012 to see that flow's records. -N prints plain numbers instead of 12.7 M."
    run:
      cmd: nfdump -R /tmp/nf -N -o "fmt:%ts %td %sap -> %dap %pkt %byt" "src port 51012"
      out: |
        Date first seen          Duration  Src IP Addr:Port        Dst IP Addr:Port   Packets    Bytes
        2026-12-23 23:31:02.003     5.041  198.51.100.10:51012 ->  203.0.113.20:5201      300 12664469
        2026-12-23 23:31:07.045     4.868  198.51.100.10:51012 ->  203.0.113.20:5201      279 12204204
        2026-12-23 23:31:11.914     0.092  198.51.100.10:51012 ->  203.0.113.20:5201        7   197348
        Summary: total flows: 3, total bytes: 25066021, total packets: 586
      hl: {"5.041": info, "4.868": info}
  - caption: "Each record covers its own stretch of time: 5.0 s, then 4.9 s, then the last 0.09 s with the FIN. The first record starts at 02.003, when the transfer began."
    run:
      hl: {"23:31:02.003": ok, "23:31:07.045": ok, "23:31:11.914": ok}
  - caption: "-a aggregates records with the same key into one line: the whole transfer, 10.003 seconds, 586 packets, 25,066,021 bytes, from 3 records."
    run:
      cmd: nfdump -R /tmp/nf -N -a -o "fmt:%ts %td %sap -> %dap %pkt %byt %fl" "src port 51012"
      out: |
        Date first seen          Duration  Src IP Addr:Port        Dst IP Addr:Port   Packets    Bytes Flows
        2026-12-23 23:31:02.003    10.003  198.51.100.10:51012 ->  203.0.113.20:5201      586 25066021     3
      hl: {"25066021": ok, "10.003": ok}
```

The collector is also where loss shows up. Records lost on the way are simply missing from the files, so a sum over a period comes out low. nfcapd counts the gaps it sees in sequence numbers and logs them as "Sequence Errors" with each file it writes.

<details class="deeper"><summary>Going deeper: IPFIX over SCTP and TCP, and when UDP is acceptable</summary>

The labs send IPFIX over UDP because softflowd and nfcapd do it by default, but RFC 7011 makes SCTP the one transport every implementation must have, together with its extension for partial reliability, PR-SCTP ([RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html) §10.1; PR-SCTP is [RFC 3758](https://www.rfc-editor.org/rfc/rfc3758.html)). The three transports trade loss against blocking differently.

SCTP is there because of NetFlow's history. The IETF's evaluation of the candidate protocols called NetFlow's "biggest issue" that it "could not resolve itself to mandate a reliable (and congestion-friendly) transport", and called a mapping onto TCP or partially reliable SCTP a necessary step in preparing the IPFIX specification ([RFC 3955](https://www.rfc-editor.org/rfc/rfc3955.html) §5, §5.1).

RFC 7011 then prefers SCTP to TCP "due to its ability to limit back pressure on Exporters and its message-versus-stream orientation" (§10.1). In plain terms: an SCTP exporter can give up on old data records instead of stalling behind them, and each IPFIX message stays one message, where TCP would hand the collector a stream of bytes to cut up. The same evaluation noted a side benefit of a reliable transport: templates would no longer need to be resent at intervals.

- **UDP** (§10.3) has no connection, no retries and no congestion control. RFC 7011 says it "MUST NOT be used unless the application can tolerate some loss", and that it fits a dedicated or over-provisioned link to the collector. Each message has to fit in one datagram within the path's maximum transmission unit, 512 bytes when that isn't known. The exporter can't tell whether the collector is even there; it may send copies to several collectors instead.
- **SCTP** (§10.2) gives an association with several streams and congestion control. Messages that hold only data records may be sent partially reliably: under pressure the exporter may stop retrying them. Templates must go reliably and in order (§8.3). Records dropped either way still show in the sequence numbers.
- **TCP** (§10.4) is reliable and congestion-controlled, but a slow collector slows the exporter. When its buffers fill, it can block or drop records, and the drops "MUST be accounted for". After a broken connection the exporter reconnects, by default at most once a minute.

With SCTP or TCP, templates live as long as the session: the end of a session withdraws them, and they're sent again on the next (§8.1). Secured IPFIX runs Transport Layer Security over TCP, or Datagram Transport Layer Security over UDP and SCTP, on port 4740 (§11). softflowd chooses with `-P udp|tcp|sctp`.

</details>

```quiz
question: "edge exports IPFIX over UDP, and one message is lost on its way to the collector. What happens to the records in it?"
choices:
  - text: "They're gone; the collector can count how many from the sequence numbers, but can't get them back"
    correct: true
    why: "UDP has no retries, and an exporter doesn't keep records it has sent. The next message's sequence number jumps by the lost records, so the collector knows the size of the gap."
  - text: "softflowd sends the message again when it gets no acknowledgment"
    why: "Over UDP nothing acknowledges a message, so the exporter never learns it was lost. Retries need a reliable transport such as SCTP or TCP."
  - text: "Nothing: the next record of each flow still holds the totals"
    why: "Records carry delta counts, each covering only its own stretch of time. A lost record's bytes aren't in any other record."
```

```quiz
question: "One 10-second transfer reached the collector as three records. How does nfdump get the transfer's total bytes?"
choices:
  - text: "It adds the three records' byte counts"
    correct: true
    why: "Each record counts only the bytes since the flow's last record, so the total is the sum: 12,664,469 + 12,204,204 + 197,348 = 25,066,021, as `nfdump -a` printed."
  - text: "It takes the last record's count, the running total"
    why: "A running total would be a total counter. softflowd sends delta counters, so the last record holds only the last 0.09 seconds."
  - text: "It takes the largest count"
    why: "The largest record holds only one of the three stretches of time; it's about half of the transfer."
```

## NetFlow v5, NetFlow v9 and IPFIX

**NetFlow version 5** sends a fixed record: every record has the same 48 bytes in the same order, behind a 24-byte header. Its addresses are 32 bits, so it carries IPv4 only, its AS fields are 16 bits, and its times are milliseconds since the exporter started up. softflowd's v5 code shows the layout, and that it "doesn't do IPv6" ([softflowd netflow5.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/netflow5.c)). A fixed record is simple to read, and impossible to extend: [RFC 3954](https://www.rfc-editor.org/rfc/rfc3954.html) §1 says that with earlier NetFlow versions, a new field meant a new version of the export format and a new collector.

**NetFlow version 9** ([RFC 3954](https://www.rfc-editor.org/rfc/rfc3954.html), 2004, Informational) fixed that with **templates**. Before sending records, the exporter sends a template: "the records with this template ID have these fields, of these lengths, in this order". Then it sends records that are just values, packed back to back. A collector that has the template can read the records, even with fields it has never seen before. Version 9 added IPv6 addresses, 4-byte AS numbers and a list of field types that can grow (RFC 3954 §8).

Why would the IETF build its standard on one vendor's format? Its evaluation of the candidates gave two reasons: the goal was "to standardize existing practice", and NetFlow had stayed simple, since a collector only has to "sit there and receive data" ([RFC 3955](https://www.rfc-editor.org/rfc/rfc3955.html) §5). What v9 lacked, security and a congestion-aware transport, became the work list. The Introduction has the rest of the story.

**IPFIX** ([RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html), 2013, Standards Track) is the IETF's protocol built on version 9. Its version number is 10, "incrementing by one the version used in" NetFlow v9 (§3.1). It keeps templates and changes what's around them:

- **Field names and numbers live in a public registry.** Each field is an **information element** with a number, a name, a type and a definition in the Internet Assigned Numbers Authority (IANA) registry: number 8 is `sourceIPv4Address`, number 1 is `octetDeltaCount` ([IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml)). A vendor can add its own fields, marked with its enterprise number, without a clash (§3.2).
- **Absolute time stamps.** NetFlow v9's `FIRST_SWITCHED` is the router's uptime in milliseconds when the first packet was seen (RFC 3954 §8). IPFIX can send `flowStartMilliseconds`, the time itself, so the collector doesn't need to know when the router booted.
- **Transport.** SCTP, TCP or UDP on port 4739, and secured versions on port 4740 (§10.1).
- **The sequence number counts records**, not messages, so a collector can tell how many records it missed (§3.1).

```show
title: Three ways to send a flow record
text: "NetFlow v5's fixed record against the template-based NetFlow v9 and IPFIX."
simplifies: "Only the differences this module uses; options templates and security are left out."
scene:
  type: table
  from: "RFC 3954, RFC 7011, IANA IPFIX registry, softflowd 1.1.0 netflow5.c"
tables:
  "NetFlow v5, v9 and IPFIX":
    columns: [property, NetFlow v5, NetFlow v9, IPFIX]
    rows:
      - [version field, "5", "9", "10"]
      - [record layout, "fixed, 48 bytes", "template", "template"]
      - [defined in, "the vendor's format", "RFC 3954, Informational", "RFC 7011, Standards Track"]
      - [IPv6, "no", "yes", "yes"]
      - [AS number size, "16 bits", "2 or 4 bytes", "4 bytes"]
      - [flow times, "ms since exporter start", "ms since exporter start", "absolute, e.g. ms"]
      - [sequence counts, "flows", "export packets", "data records"]
simulate:
  - caption: "NetFlow v5 has one layout. A collector reads byte 0 to 47 of every record the same way, and no new field can ever be added."
    mark: {"NetFlow v5, v9 and IPFIX": {record layout: {NetFlow v5: warn}}}
  - caption: "Templates: the exporter says what its records contain, and the collector reads them by that description. Both v9 and IPFIX work this way."
    mark: {"NetFlow v5, v9 and IPFIX": {record layout: {NetFlow v9: ok, IPFIX: ok}}}
  - caption: "A 16-bit AS field can't hold a 4-byte AS number such as 4200000001. v9 allows 4 bytes; IPFIX's bgpSourceAsNumber is 32 bits."
    mark: {"NetFlow v5, v9 and IPFIX": {AS number size: {NetFlow v5: bad, IPFIX: ok}}}
  - caption: "v5 and v9 time a flow by the exporter's uptime, so the collector must also know when the exporter started. IPFIX can send the time itself."
    mark: {"NetFlow v5, v9 and IPFIX": {flow times: {IPFIX: ok, NetFlow v9: warn, NetFlow v5: warn}}}
  - caption: "The sequence number counts different things in each, so a collector counting loss must know which version it's reading."
    mark: {"NetFlow v5, v9 and IPFIX": {sequence counts: info}}
```

The v5 row "sequence counts: flows" is from softflowd's v5 code, which advances the header's `flow_sequence` by the number of records sent. Both template formats are still common; softflowd sends either (`-v 9` or `-v 10`), and nfcapd reads v5, v9 and IPFIX on the same port. softflowd's default is v5, so the labs start it with `-v 10`: this module uses IPFIX.

<details class="deeper"><summary>Going deeper: NetFlow v9 and IPFIX, field by field</summary>

The two template formats look alike on the wire, and a collector that reads both still has to know which one it has, because the same places hold different things ([RFC 3954](https://www.rfc-editor.org/rfc/rfc3954.html) §5; [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html) §3).

- **The header.** NetFlow v9's is 20 bytes: version 9, a **Count** of the records in the packet (templates included), the router's **sysUpTime** in milliseconds, the time in seconds, a sequence number and a **Source ID**. IPFIX's is 16 bytes: version 10, the message's **length** in bytes instead of a record count, the export time, the sequence number and the **Observation Domain ID**. There's no uptime in it, which is why IPFIX can send absolute flow times.
- **What the sequence number counts.** v9: export packets sent. IPFIX: data records sent before this message, modulo 2^32; template records don't count (RFC 7011 §3.1).
- **Set IDs.** v9 marks a template FlowSet with ID 0 and an options template FlowSet with 1. IPFIX uses 2 and 3 and leaves 0 and 1 unused, so the two can't be confused. In both, a data set's ID is its template's, 256 or more.
- **Field numbers.** IPFIX information elements 1 to 127 are the same as NetFlow v9's field types ([RFC 7012](https://www.rfc-editor.org/rfc/rfc7012.html) §4): 1 is bytes, 8 the IPv4 source address, 61 the direction, in both. Beyond that the two part ways. v9 has no way to mark a vendor's own field; it only reserves some numbers as proprietary (RFC 3954 §8). IPFIX adds the enterprise bit and enterprise numbers, and variable-length fields (`flow-reading-ipfix`).
- **Options scope.** A v9 options template scopes its values to a System, Interface, Line Card, Cache or Template, by type number (RFC 3954 §6.1). In IPFIX the scope is any information element, such as `meteringProcessId` or `observationDomainId`.
- **Sampling fields.** v9 reports a sampling rate with `SAMPLING_INTERVAL` (34) and `SAMPLING_ALGORITHM` (35): 1 deterministic, 2 random. IANA marks both deprecated for IPFIX, replaced by `samplingPacketInterval` (305) and `selectorAlgorithm` (304), whose values aren't the same ([IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml)). softflowd follows that: its v9 options record carries 34 and 35, and its IPFIX one carries the newer elements ([ipfix.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/ipfix.c)).

</details>

```quiz
question: "A collector has to report traffic per peer AS, and one peer uses the 4-byte AS number 4200000001. Which export formats can carry that number in the record itself?"
choices:
  - text: "NetFlow v9 and IPFIX, whose AS fields can be 4 bytes long"
    correct: true
    why: "v9 lets the template give an AS field 2 or 4 bytes, and IPFIX's `bgpSourceAsNumber` is 32 bits. Either holds 4200000001."
  - text: "All three, NetFlow v5 included"
    why: "v5's AS fields are 16 bits, so the largest number they hold is 65,535. A 4-byte AS number doesn't fit."
  - text: "None: an AS number can only be added at the collector"
    why: "An exporter with a BGP table can fill the AS fields itself. softflowd has none, which is why this module's collector adds them, but that's this exporter, not the format."
```

```quiz
question: "A NetFlow v9 record says FIRST_SWITCHED = 86,400,000. What does the collector need to turn that into a time of day?"
choices:
  - text: "The export packet's header: the router's uptime and the clock time when the packet was sent"
    correct: true
    why: "FIRST_SWITCHED is the router's uptime in milliseconds at the first packet, here one day after boot. The header's sysUpTime and seconds tell the collector when the router booted."
  - text: "Nothing: it's milliseconds since 1970"
    why: "That's IPFIX's `flowStartMilliseconds`. v9's time fields count from the exporter's start, not from 1970."
  - text: "The template, which says the time zone"
    why: "A template says which fields a record has and how long each is. It carries no clock and no time zone."
```

## Templates: records that describe themselves

A data record on its own is a run of bytes. Only the template says that its first 4 bytes are a source address and bytes 24 to 27 a byte count. So a collector that hasn't got the template can't read the records, and over UDP nothing guarantees that the template arrived. RFC 7011 deals with that in one rule: an exporter using UDP "MUST periodically retransmit each active Template at regular intervals" (§8.4). How often is left to the exporter's configuration.

That cost is worth paying for what templates buy, and RFC 3954 names three gains ([RFC 3954](https://www.rfc-editor.org/rfc/rfc3954.html) §1):

- A new field no longer means a new export format and a new collector.
- A collector that doesn't know what a new field means can still cut the record correctly, because the template gives every field's length.
- An exporter can send only the fields it needs, which "helps to reduce the exported flow data volume" and saves memory at both ends.

The price is the dependency this section is about: the data is unreadable without its description, so the description has to arrive first and keep arriving. RFC 3955 §5 pointed out that a reliable transport would end the need to resend templates; over UDP the repetition stays.

softflowd 1.1.0 sends its templates in the first message, then again every 16 messages: the constant `IPFIX_DEFAULT_TEMPLATE_INTERVAL` is 16 in its [ipfix.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/ipfix.c). The trial's capture shows exactly that.

```show
title: Templates first, then again every 16 messages
text: "The first messages softflowd sent in the trial, as captured on the collector's interface."
simplifies: "Messages 3 to 16 are shown as one line; each held one data set and no template."
scene:
  type: ladder
  parties: [{edge: "edge (softflowd)"}, {collector: "collector (nfcapd)"}]
  from: "flow trial Dec 23: softflowd 1.1.0 -v 10, tcpdump on the collector, tshark 4.2.2"
simulate:
  - caption: "Message 1 carries the templates: four template records (IDs 1024, 1025, 2048, 2049), one options template, then the data records that use template 1024."
    send:
      - {from: edge, to: collector, label: "msg 1: templates + data", time: "23:31:07.047", pdu: {proto: IPFIX message, sets: "2, 2, 2, 2, 3, 256, 1024", length: "568 bytes"}, new: [sets]}
    mark: {collector: {text: "has template 1024", tone: ok}}
  - caption: "Message 2 is data only: one set with ID 1024. The set's ID is the template's ID, which is how the collector knows how to read it."
    send:
      - {from: edge, to: collector, label: "msg 2: data (set 1024)", time: "23:31:12.938", pdu: {proto: IPFIX message, sets: "1024", length: "120 bytes"}}
  - caption: "Messages 3 to 16 carry data only. A collector that starts in this stretch, or lost message 1, has data it can't read yet."
    send:
      - {from: edge, to: collector, label: "msgs 3–16: data only", time: "23:31:14.292"}
  - caption: "Message 17, 37 seconds after the first, carries every template again. From here a collector that missed them can read the records."
    send:
      - {from: edge, to: collector, label: "msg 17: templates + data", time: "23:31:44.390", pdu: {proto: IPFIX message, sets: "2, 2, 2, 2, 3, 256, 1024", length: "568 bytes"}}
    mark: {collector: {text: "templates refreshed", tone: info}}
```

Counting in messages, not seconds, means the refresh comes quickly when traffic is busy and slowly when it's quiet. In the trial, 16 messages took 37 seconds. On a router exporting one message a minute, it would take 16 minutes. RFC 7011 lets a collector keep data records that arrive before their template "for a short period of time" and decode them later (§9.3), but doesn't require it. The tickets in `flow-troubleshooting` give you practice at following records from the exporter to the collector.

```quiz
question: "nfcapd restarts two seconds after softflowd sent message 17, the one with the templates. When can it read edge's records again?"
choices:
  - text: "When the templates come again, 16 messages later: tens of seconds on a busy exporter, many minutes on a quiet one"
    correct: true
    why: "softflowd repeats its templates every 16 messages. The restarted collector has lost them, and until they come back it holds data sets with template IDs it doesn't know."
  - text: "At once: each record says what its fields are"
    why: "That's NetFlow v5's fixed layout. In IPFIX a data record is only values; without its template the collector can't cut it into fields."
  - text: "Only after softflowd restarts and sends message 1 again"
    why: "Over UDP an exporter has to repeat its templates while it runs (RFC 7011 §8.4). softflowd does, every 16 messages."
```

```quiz
question: "In the trial, softflowd's templates came 37 seconds apart. Why could the same softflowd take 16 minutes on another router?"
choices:
  - text: "It counts messages, not seconds, and a quieter router sends fewer messages"
    correct: true
    why: "Every 16 messages is 37 seconds at one message every 2.3 seconds, and 16 minutes at one a minute. The refresh follows the traffic."
  - text: "The collector asks for templates less often when it's busy"
    why: "Over UDP the collector can't ask for anything; the exporter decides on its own when to repeat."
  - text: "UDP's retransmission timer backs off"
    why: "UDP has no retransmission and no timer. The repeat is the exporter's own rule."
```

## sFlow: sampling packets instead of keeping a cache

sFlow takes a different path. The sFlow agent in a switch or router keeps no flow cache. Its packet sampling is a counter: it counts down with each packet, and when it reaches zero it copies the start of that packet, by default up to 128 bytes of headers, resets the counter to a random value, and goes on ([sFlow version 5](https://sflow.org/sflow_version_5.txt) §3.1, and the `sFlowFsMaximumHeaderSize` default of 128 in its MIB).

Over time one packet in N is sampled, N being the sampling rate. The samples go to the collector at once: the agent "may at most delay a sample by 1 second" before sending it. Alongside the samples, the agent sends each interface's counters at a fixed interval, typically every 20 to 120 seconds.

So the collector receives a stream of sampled packet headers, not records. It builds flows from them: 37 sampled packets with the same 5-tuple at a rate of 1 in 1,000 stand for about 37,000 packets. Each sample also carries the sampling rate and the sample pool, the number of packets the agent could have sampled, so the collector can scale up correctly. The current spec is sFlow version 5, from sFlow.org (2004); [RFC 3176](https://www.rfc-editor.org/rfc/rfc3176.html) (2001, Informational) describes the older version 4. sFlow sends over UDP to port 6343 by default.

The version 5 spec explains the choice. Its overview says the design addresses three things: accurate monitoring "at Gigabit speeds and higher", one collector for "tens of thousands of agents", and an "extremely low cost" agent ([sFlow version 5](https://sflow.org/sflow_version_5.txt) §1).

The mechanism is light: a counter that decrements with each packet, plus two running totals, Total_Packets and Total_Samples (§3.1). That fits the cost goal, though the spec doesn't spell out the link. What sFlow gives up for that is exactness: every traffic total built from packet samples is an estimate.

Why a random countdown rather than a fixed "every Nth packet"? The spec requires that every packet have "an equal chance of being sampled" (§3.1), and its Appendix B says the random skip is there so that sampling "will not synchronize with periodicity within the packet stream". A fixed pattern that happened to line up with a repeating pattern in the traffic would keep sampling, or keep missing, the same kind of packet. The counters ride along cheaply as well: since packet samples produce a steady stream of datagrams, the agent may add interface counters to them "opportunistically" (§3.2).

```show
title: A flow cache against sFlow
text: "The two designs side by side: what the device keeps, what it sends, and when."
simplifies: "Each column is the design as specified; a real device may sample before its flow cache too, as the next lesson shows."
scene:
  type: table
  from: "RFC 7011, RFC 5470, sFlow version 5 (sflow.org)"
tables:
  "flow cache or sFlow":
    columns: [property, "flow cache (IPFIX)", "sFlow"]
    rows:
      - [looks at, "every packet, or a sample", "1 packet in N, at random"]
      - [keeps, "an entry per flow", "a countdown and counters"]
      - [sends, "one record per flow", "packet headers + counters"]
      - [sends when, "the flow expires", "within 1 second"]
      - [fields, "what the template lists", "the header bytes themselves"]
      - [default UDP port, "4739", "6343"]
simulate:
  - caption: "A flow cache needs memory for every flow at once. A router with a million concurrent flows needs a million entries; sFlow needs a countdown per sampled interface."
    mark: {"flow cache or sFlow": {keeps: {"flow cache (IPFIX)": warn, "sFlow": ok}}}
  - caption: "sFlow's samples arrive within a second. A flow record arrives when the flow expires, which for a long flow means at its active timeout."
    mark: {"flow cache or sFlow": {sends when: {"sFlow": ok, "flow cache (IPFIX)": warn}}}
  - caption: "Without sampling, a flow cache counts every byte: totals are exact. sFlow's totals are estimates from 1 packet in N."
    mark: {"flow cache or sFlow": {looks at: {"flow cache (IPFIX)": ok, "sFlow": warn}}}
  - caption: "sFlow sends raw headers, so the collector can decode any protocol in them later. A record holds only the fields its template chose."
    mark: {"flow cache or sFlow": {fields: info}}
```

Which one you use is mostly decided by what your devices support. This module's routers are FRR containers with no sFlow agent, so its labs use IPFIX from softflowd. The next lesson, `flow-reading-ipfix`, shows what sampling does to an IPFIX record, and how the error of a sampled estimate shrinks as the samples add up.

```quiz
question: "A switch samples sFlow at 1 in 1,000. The collector has 37 samples with the same 5-tuple in the last minute. What does it report for that flow?"
choices:
  - text: "About 37,000 packets: each sample stands for 1,000"
    correct: true
    why: "The collector scales up by the sampling rate carried in each sample. 37 samples at 1 in 1,000 is an estimate of 37,000 packets, with some error either way."
  - text: "37 packets"
    why: "That's only what was sampled. Reported unscaled, the flow would look a thousand times smaller than it was."
  - text: "Nothing yet: it must wait for the flow to expire on the switch"
    why: "An sFlow agent keeps no flow cache, so nothing expires. The samples arrive within a second, and the collector builds flows from them."
```

```quiz
question: "A link fills for 2 seconds at 14:02. Which design lets the collector see that soonest, and why?"
choices:
  - text: "sFlow: samples leave the agent within a second, with no cache to wait for"
    correct: true
    why: "The agent may delay a sample by at most 1 second, so the burst's samples reach the collector almost at once."
  - text: "IPFIX with softflowd's default timeouts"
    why: "With an active timeout of a week and a TCP idle timeout of an hour, the records can arrive long after the burst, and spread its bytes over the whole flow."
  - text: "Both the same: both send what they see right away"
    why: "Only sFlow does. A flow cache sends a record when the flow expires."
```

## What flow records answer, and what they don't

Flow records answer the questions about **who, how much and which way**:

- **Who is using the link.** The top source and destination addresses by bytes over the last hour: one `nfdump` command.
- **What kind of traffic.** By destination port and protocol: web, backup, name lookups.
- **Which customer or peer.** With BGP at the collector, by source and destination AS, and by the next hop or interface the traffic left on. In `flow-edge-analysis` you'll watch a customer's traffic move from `isp1` to `isp2` after a policy change.
- **What changed.** The same question asked of last Tuesday and of today.

And they can't tell you some things at all:

- **What was in the packets.** A record holds header fields, never payload.
- **Exactly when.** A record has a first and last time; what happened between them is one number. And it arrives late: up to the active timeout after the traffic, as the cache card above showed.
- **Loss and delay.** A record counts what passed one point. It doesn't know whether those packets arrived, or how long they took.
- **Wire packets, in these labs.** As the first card showed, a container exporter counts glued segments. softflowd 1.1.0 also expires a flow early once either direction passes 2^31 bytes ([softflowd.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.c), "Flows over 2 GiB traffic"). In trial T3 (softflowd 1.1.0 on an FRR router, nfdump 1.7.3), a long transfer at about 18 Gbit/s came out as records of about 2,147,500,000 bytes each.

```show
title: Is a flow record the right signal?
text: "Five questions about a link, and whether flow records answer them."
simplifies: "One signal per question; in a real incident you use several together (obs-noc)."
scene:
  type: table
  from: "RFC 7011 and the IANA registry (record fields); the flow trial and trial T3"
tables:
  "the question and the signal":
    columns: [question, "flow records?", "or use"]
    rows:
      - ["Who filled the link at 14:00?", "yes: addresses, bytes", "—"]
      - ["Which AS sent it?", "yes, with BGP at the collector", "—"]
      - ["What was in the packets?", "no: headers only", "a packet capture"]
      - ["Second by second, when?", "no: first and last time", "metrics, telemetry"]
      - ["Did the packets arrive?", "no: counted at one point", "probes"]
simulate:
  - caption: "Who and how much is what flow records are for: sum the bytes per address for 14:00 to 14:05 and sort."
    mark: {"the question and the signal": {"Who filled the link at 14:00?": ok}}
  - caption: "The record has addresses; BGP says which AS each address belongs to. The collector joins them, in flow-edge-analysis."
    mark: {"the question and the signal": {"Which AS sent it?": ok}}
  - caption: "No payload is ever in a record. If you need the contents, you need a capture of the packets themselves."
    mark: {"the question and the signal": {"What was in the packets?": bad}}
  - caption: "A record's bytes are spread over its whole duration. A one-second burst inside a five-minute record is invisible; a metric or telemetry at one-second intervals shows it."
    mark: {"the question and the signal": {"Second by second, when?": warn}}
  - caption: "A record counts what passed the exporter. Whether it reached the far end is a probe's question, in obs-slo."
    mark: {"the question and the signal": {"Did the packets arrive?": warn}}
```

```quiz
question: "A video call stuttered for 3 seconds at 14:02. Its flow's 5-minute record shows a normal average rate. What do you conclude?"
choices:
  - text: "The record can't show a 3-second dip; look at per-second metrics or probes for that minute"
    correct: true
    why: "A record has one byte count for its whole duration, so a short dip inside it is averaged away. Finer time needs another signal."
  - text: "The network was fine, so the problem is the call software"
    why: "The record only says the average was normal. It can't rule out a dip, or loss after edge."
  - text: "The record is wrong, because a stutter must lower the bytes"
    why: "A 3-second dip lowers a 5-minute total by very little. The record is right; it just answers a coarser question."
```

```quiz
question: "softflowd sends a record of 2,147,500,000 bytes, and the next record of the same transfer starts right after it. Why was the flow cut there?"
choices:
  - text: "softflowd 1.1.0 expires a flow once either direction passes 2^31 bytes"
    correct: true
    why: "2^31 is 2,147,483,648. softflowd expires the flow early, as lack of resources, and a new entry carries on counting."
  - text: "The active timeout happened to fall there"
    why: "Records cut by time would hold different byte counts at different speeds. A cut at the same byte count each time is a size limit."
  - text: "A packet was lost, which ends the flow"
    why: "A flow cache doesn't see loss. Only an end marker, a timeout or a resource limit ends an entry."
```

## Summary

- A flow is the packets that pass one point and share the same key, usually the 5-tuple, so one TCP connection is two flows, one in each direction.
- An exporter counts packets in its flow cache and sends a record only when the entry expires: at the end of the flow, at the idle timeout, at the active timeout, or when resources run out.
- A long transfer arrives as several records. Each counts only its own stretch of time, so the collector adds them up to get the whole.
- Without sampling, a record's bytes are exact for what passed the exporter. In these labs its packets aren't wire packets, because the kernel joins segments before the exporter sees them.
- Export over UDP has no retries: a lost message is lost records, and the sequence numbers let the collector count how many.
- NetFlow v5 sends one fixed record. NetFlow v9 and IPFIX describe their records with templates, so a new field needs no new format, but a collector can't read a record until it has the template.
- sFlow keeps no flow cache: it sends the headers of one packet in N within a second, and every total built from those samples is an estimate.
- Flow records answer who, how much and which way. They can't say what the packets carried, what happened inside a record's time span, or whether the packets arrived.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flow | The packets that pass one point during some time and share the same key fields | What a flow is: the key fields |
| Flow key | The fields that decide which flow a packet belongs to | What a flow is: the key fields |
| 5-tuple | The usual key: source and destination address, source and destination port, and protocol | What a flow is: the key fields |
| Flow record | What the exporter sends about one flow: its key and what it measured | Concepts for this lesson |
| Flow cache | The exporter's table of flows still being counted | The flow cache: how a record is made |
| Active timeout | How long a busy flow may stay in the cache before a record is sent anyway | The flow cache: how a record is made |
| Idle (inactive) timeout | How long a flow may go without a packet before it counts as finished | The flow cache: how a record is made |
| Exporter | The device or program that meters packets and sends records | Concepts for this lesson |
| Collector | The server that receives records, stores them and answers questions from them | Export: from the cache to a collector |
| Sequence number | The number in each message that lets the collector count missing records | Export: from the cache to a collector |
| Template | A description of a record's fields and their lengths, sent ahead of the records | Templates: records that describe themselves |
| Sampling rate | The N in one packet in N, which the collector multiplies by | sFlow: sampling packets instead of keeping a cache |

## Check your understanding

1. A client opens one TCP connection to a web server and downloads a page. How many flows does a 5-tuple exporter see, and why?
2. A flow record says 12,664,469 bytes and the application says it sent 12,640,000 bytes in that time. Which is larger, and what explains the difference?
3. A database backup runs for three hours. softflowd runs with its default timeouts. When does the collector first hear about the backup, and what setting changes that?
4. Why can a NetFlow v9 or IPFIX collector read a record with a field it has never seen before, when a NetFlow v5 collector couldn't?
5. A collector restarts and for ten minutes shows no records from one router, then everything is normal. What was it waiting for?
6. Your switches offer sFlow at 1 in 2,048 and your routers offer IPFIX. Which would you use to find who caused a 30-second burst, and which to bill a customer for every byte?

<details class="deeper"><summary>Answers</summary>

1. Two. The 5-tuple covers one direction, so client to server is one flow, and server to client, with the addresses and ports swapped, is the other.
2. The record's count is larger, by 24,469 bytes. It includes each packet's IP and TCP headers, and the application counts only its own data.
3. Only after the backup ends. softflowd's default active timeout is a week, so nothing cuts the flow while it runs. A shorter active timeout makes the backup report while it's still going.
4. The template gives the length of every field, so the collector can cut the record correctly and step over a field it doesn't know. NetFlow v5 has one fixed layout, so a new field meant a new version of the format and a new collector.
5. The templates. Over UDP the exporter repeats them only at intervals, and softflowd does it every 16 messages, so on a quiet router the wait can be many minutes. Until they come, the collector can't read the data records.
6. sFlow for the burst: its samples arrive within a second, and the sender of a large burst shows up in many of them. IPFIX without sampling for the bill: the flow cache counts every byte, where sFlow's totals are estimates.

</details>

## Where you'll see this

- `flow-reading-ipfix`: one IPFIX message byte by byte, templates, timeouts and sampling.
- `flow-edge-export`: softflowd on `edge`, IPFIX to `nfcapd`, the template set first in a capture, and one `iperf3` transfer's bytes in the record.
- `flow-edge-timeouts`: the active and idle timeouts as levers, and when the collector learns about a flow.
- `flow-edge-sampling`: 1-in-N sampling on crafted flows, scaled back and compared with the truth.
- `flow-edge-analysis`: `nfacctd` with BGP to `core`, top talkers by AS, and traffic moving to `isp2`.
- `flow-troubleshooting`: three tickets on a site's flow records, worked hop by hop from the packets to the collectors.

## Implementation notes

- In this module softflowd runs on the FRR routers (it's installed in `pyite/frr` and started by the lab), capturing each interface with libpcap and exporting with `-v 10`. It meters in software, on the copies of packets the Linux kernel hands it, which is why GRO shows in its packet counts ([softflowd manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8)).
- softflowd's timeouts are set with `-t name=seconds`: `tcp`, `tcp.rst`, `tcp.fin`, `udp`, `icmp`, `general` and `maxlife` (the active timeout). `softflowctl statistics` prints how many flows expired for each reason.
- In the trial, nfcapd logged 8 sequence errors for 26 messages although tcpdump on the collector captured all 26. softflowd 1.1.0's IPFIX sequence numbers include the records of the message itself, while RFC 7011 §3.1 counts only the records sent before it; tshark warns about them too. Don't read a small number of sequence errors from softflowd as loss without checking.

## Reference

- [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html): IPFIX, its editors, STD 77 and the changes since RFC 5101 (header, §1.1), its terms (§2), the message header and what the sequence number is for (§3.1), templates per session and over UDP (§8.1, §8.3, §8.4), transports and ports, and why SCTP over TCP (§10, §10.1), security (§11) (Introduction for its history)
- [RFC 7012](https://www.rfc-editor.org/rfc/rfc7012.html): the IPFIX information model; elements 1–127 shared with NetFlow v9 (§4)
- [RFC 5103](https://www.rfc-editor.org/rfc/rfc5103.html): biflows, reverse elements and enterprise number 29305 (§6.1), `biflowDirection` (§6.3)
- [RFC 3758](https://www.rfc-editor.org/rfc/rfc3758.html): PR-SCTP, SCTP's partial reliability
- [RFC 3917](https://www.rfc-editor.org/rfc/rfc3917.html): Requirements for IP Flow Information Export (Quittek, Zseby, Claise, Zander, October 2004); its applications (§3), congestion awareness (§6.3.1), indicating lost records (§6.3.2)
- [RFC 3955](https://www.rfc-editor.org/rfc/rfc3955.html): Evaluation of Candidate Protocols for IPFIX (Leinen, October 2004); five candidates (§1), NetFlow's strengths and its transport gap (§5), the recommendation of NetFlow v9 (§5.1) (also Introduction)
- [RFC 5101](https://www.rfc-editor.org/rfc/rfc5101.html): the first IPFIX protocol specification, January 2008, obsoleted by RFC 7011 (Introduction)
- [US patent 6,243,667](https://patents.google.com/patent/US6243667B1/en): "Network flow switching and flow data export", Darren R. Kerr and Barry L. Bruins, Cisco Systems, filed May 28, 1996 (Introduction)
- [NetFlow, sFlow, and Flow Extensibility, Part 1](https://www.kentik.com/blog/netflow-sflow-and-flow-extensibility-part-1/) (Avi Freedman, Kentik blog, March 28, 2016): NetFlow's origin in faster ACLs, and export requested by operators (also Introduction)
- [RFC 5470](https://www.rfc-editor.org/rfc/rfc5470.html): the IPFIX architecture, and why a flow expires (§5.1.1)
- [RFC 3954](https://www.rfc-editor.org/rfc/rfc3954.html): NetFlow version 9, what templates buy (§1), flow expiration (§3.2), why UDP and the dedicated link (§3.3), the header (§5), options templates (§6.1), field types (§8)
- [IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml): information elements, set IDs, version numbers
- [sFlow version 5](https://sflow.org/sflow_version_5.txt) (Phaal, InMon, and Lavine, Foundry Networks, July 2004): its design goals (§1), packet and counter sampling (§3), random skip counts (Appendix B), the datagram, UDP port 6343
- [RFC 3176](https://www.rfc-editor.org/rfc/rfc3176.html): sFlow version 4, the original description (Phaal, Panchen, McKee, InMon, September 2001) (also Introduction)
- [softflowd 1.1.0](https://github.com/irino/softflowd/tree/softflowd-v1.1.0): the exporter, its timeouts and its manual (`-T`, `-m`, `-b`, `-P`); `ipfix.c` (records per direction, `flowDirection`), `softflowd.c` (interface index, expiry reasons)
- [nfdump](https://github.com/phaag/nfdump): nfcapd and nfdump, and what the tools collect: NetFlow, IPFIX, sFlow and packet captures (README; Introduction)
- [sFlow.org, network equipment](https://sflow.org/products/network.php): the devices listed as able to export sFlow (Introduction)
- [FastNetMon](https://github.com/pavel-odintsov/fastnetmon): an open-source DDoS detector that reads NetFlow, IPFIX and sFlow, and can act with BGP announcements (README; Introduction)
- [pmacct QUICKSTART](https://github.com/pmacct/pmacct/blob/master/QUICKSTART): nfacctd and its BGP daemon
