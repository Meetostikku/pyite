# Mirroring a port to an IDS

## Introduction

**What an intrusion detection system is and the problem it solves.** Firewalls and segmentation decide what may cross the
network. Some of what they allow still shouldn't happen: a staff laptop on a server's admin pages, a
scan, a host talking to something it never talks to. An intrusion detection system (IDS) reads a
copy of the traffic and raises an alert when it sees one.

**Where it came from.** Watching for intrusions began with host records, not network taps. In 1980
James P. Anderson described tools to help administrators review audit trails. In 1986 Dorothy E.
Denning, assisted by Peter G. Neumann, published a model of an intrusion detection system that
formed the basis for many later ones. It led to an early system, the Intrusion Detection Expert
System (IDES), which combined rules for known attacks with statistics for unusual behavior
([Wikipedia: Intrusion detection system](https://en.wikipedia.org/wiki/Intrusion_detection_system#Development)).

Her paper, "An Intrusion-Detection Model", appeared in the Institute of Electrical and Electronics
Engineers (IEEE) Transactions on Software Engineering in February 1987
([Denning, 1987](https://doi.org/10.1109/TSE.1987.232894)).

Suricata itself is younger. It is developed by the Open Information Security Foundation (OISF), a
non-profit that has looked after it since 2009
([Suricata: What is Suricata](https://docs.suricata.io/en/latest/what-is-suricata.html)), and its
first standard release came in July 2010
([Wikipedia: Suricata](https://en.wikipedia.org/wiki/Suricata_(software))).

**Where this lab fits.** The first of five labs in the detection series of the Network security
module, after the access control series. You copy a switch uplink to a sensor port, then start
Suricata on it. `security-detection-rules` writes its first rules, `security-detection-tuning`
quiets the noise, `security-detection-central-logging` ships the alerts, and
`security-detection-flows` turns the traffic into flow records.

## Before you start

- `security-reading-threat-model`: threats, layers and zones, and why you need to see what happens.
- `security-firewalls-stateful`: stateless rules and connection tracking, the firewall this lab compares an intrusion detection system (IDS) with.

You should also know how a switch chooses the port a frame leaves by, and what a web request looks like.

## Scenario

The firewall and segmentation labs decide what may cross the network. This series watches what
does cross it. A sensor that reads a copy of the traffic can notice things the policy allowed but
that shouldn't have happened:

- a staff laptop on a server's admin pages;
- a scan;
- a host talking to something it never talks to.

In this lab you give the sensor its copy, then start the sensor.

| Node | Role | Interface | Address |
|---|---|---|---|
| `pc1` | monitoring server, checks srv1's `/admin/health` page every 5 seconds | eth1 | `192.168.10.10` |
| `pc2` | staff laptop, which you'll later play as compromised | eth1 | `192.168.10.20` |
| `sw1` | access switch: eth2 pc1, eth4 pc2, eth1 uplink to r1; eth3 to the sensor | | |
| `ids` | Suricata: eth1 is the sensor port, eth2 its management address | eth1, eth2 | none, `192.168.30.20` |
| `r1` | router | eth1–eth4 | `192.168.10.1`, `.20.1`, `.30.1`, `.40.1` |
| `srv1` | web server, Transmission Control Protocol (TCP) port 80 | eth1 | `192.168.20.10` |
| `log` | central log server (the last lab) | eth1 | `192.168.40.10` |

## Concepts for this lab

### IDS, IPS and firewall

| | Firewall | Intrusion detection system (IDS) | Intrusion prevention system (IPS) |
|---|---|---|---|
| sits | in the path | beside the path, on a copy | in the path |
| decides by | addresses, ports, connection state | rules over the whole conversation: protocol fields, content, patterns over time | the same rules as an IDS |
| when it matches | drops or allows | raises an alert | drops, and alerts |
| if it fails | traffic stops (or, badly built, flows unchecked) | nothing happens to traffic | traffic stops, unless it fails open |

An IDS can't stop anything, and that's its strength too. A wrong rule or a crash never takes the
network down, so you can run strict, experimental rules on it. Suricata, the open-source engine in
this series, runs either way; here it's an IDS.

IDSs are commonly sorted by how they detect. The two best-known methods are signatures, which match
known attacks, and anomalies, which stand out against a baseline of normal behavior
([Wikipedia: Intrusion detection system](https://en.wikipedia.org/wiki/Intrusion_detection_system)).
Suricata's rules are the first kind.

```show
title: The same rule, as an IDS and as an IPS
text: "pc2 requests srv1's admin page and a rule matches. Run Test your defense: pc2 requests srv1's admin page to watch the real request reach srv1, whatever the sensor thinks of it."
live: {link: "srv1:eth1", filter: "HTTP", match: "GET", color: "#e8590c"}
simulate:
  - caption: As an IDS, the sensor reads a copy. The request reaches srv1 anyway; the sensor writes an alert.
    send:
      - {path: [pc2, sw1, r1, srv1], label: "GET /admin", color: "#c92a2a"}
      - {from: sw1, to: ids, label: "copy: alert", color: "#7048e8", at: 0.7}
  - caption: An IPS would sit in the path, where r1 is. It can drop the request, but every packet now waits for it, and if it fails, the path fails.
    send:
      - {from: pc2, to: sw1, label: "GET /admin", color: "#c92a2a"}
      - {from: sw1, to: r1, label: "GET /admin", color: "#c92a2a", at: 0.7, drop: "IPS: drop"}
```

### Getting a copy: port mirroring

A switch only sends a frame towards its destination, so a sensor plugged into a spare port sees
nothing. **Port mirroring** copies the frames of one or more ports to a monitor port. Cisco calls it
Switched Port Analyzer (SPAN), Juniper an analyzer; a network tap is the hardware version.

On Linux the traffic control (tc) subsystem does it. A `clsact` queueing discipline gives an
interface an ingress and an egress hook, and the `mirred` action copies (`mirror`) or moves
(`redirect`) a frame to another interface.

```mermaid
flowchart LR
  pc1 -- eth2 --> BR((br0 on sw1))
  pc2 -- eth4 --> BR
  BR -- eth1 --> r1
  E1{{"eth1 ingress and egress hooks: matchall, mirred mirror"}} -.copy.-> E3[eth3] --> ids[ids eth1: sensor]
  BR --- E1
```

Mirroring the uplink (eth1) in both directions gives the sensor everything that leaves the staff
Local Area Network (LAN) and everything that comes back. What a mirror misses is worth knowing:

- traffic that never crosses the mirrored port: pc1 to pc2 stays inside sw1;
- frames the switch drops before the hook, and anything when the monitor port is oversubscribed (two
  1 Gb/s directions into one 1 Gb/s monitor port);
- the content of encrypted sessions: HTTP Secure (HTTPS) shows the server name, not the page. It shows
  the certificate too, unless the session uses Transport Layer Security (TLS) 1.3, which encrypts it
  (Request for Comments (RFC) 8446, [§1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2)).

<details class="deeper"><summary>Going deeper: mirror ports, taps and what each one loses</summary>

A mirror is a feature of the switch, and Cisco's Catalyst configuration guides spell out what that
means for one vendor's switches:

- **Copies are dropped before real traffic.** A packet can be forwarded normally but dropped from
  monitoring when the destination port is oversubscribed; the guides' example is a 10 Mb/s port
  monitoring a 100 Mb/s one. An egress packet dropped by congestion is missing from egress SPAN too.
- **The destination port stops being a normal port.** It carries only monitored traffic, can't also be
  a source, and can't be shared by two sessions.
- **Limits are per platform.** The number of sessions and destination ports differs between switch
  families, even within one vendor, so check the guide for your model.

Remote SPAN (RSPAN) carries mirrored traffic in a dedicated Virtual LAN (VLAN) to a sensor on another switch.
Whichever method you use, the sensor's own drop counters and the switch's are the only way to know
the copy is complete.
</details>

### A sensor port has no address

ids's eth1 is up, in promiscuous mode, and has no Internet Protocol (IP) address. Nothing can connect to it, and it
never answers what it sees, so an attacker on the staff network can't find or attack the sensor
through the port it listens on. Management goes over eth2, a separate network.

<details class="deeper"><summary>Going deeper: how Suricata turns frames into alerts</summary>

A busy sensor spreads the work over several worker threads, and every packet of a flow has to reach
the same thread, or no thread sees the whole conversation. With `AF_PACKET` capture on Linux,
Suricata's default `cluster_flow` mode has the kernel hash each packet by its five-tuple (protocol,
addresses and ports), and the hash is symmetric, so both directions of a flow land on the same
thread (Suricata's packet capture documentation).

Inside a thread, Suricata decodes the headers, tracks the flow, reassembles TCP streams and parses
the application protocol. That's why an `http` rule in the next lab sees decoded requests on any
port, and why alerts and protocol records come out together in `eve.json`.

When the threads can't keep up, the kernel drops packets before Suricata sees them, which
`capture.kernel_drops` in Suricata's statistics counts (Security lens). A sensor that drops is blind
exactly when traffic is heaviest.
</details>

## Part 1 — Copy the uplink

In this Part `sw1` copies everything on its uplink to the sensor's port. Step through one health check being copied in both directions:

```show
title: A mirror on the uplink
text: After Task 1, run pc2 browses srv1 to watch the copy reach the sensor port for real, or step through the copy here.
live: {link: "ids:eth1", filter: "tcp port 80", label: "copy of :80", color: "#7048e8"}
simulate:
  - caption: Before Task 1, pc1's health check crosses sw1 and r1 to srv1. The sensor sees nothing.
    send:
      - {path: [pc1, sw1, r1, srv1], label: "GET /admin/health", color: "#e8590c", pdu: {proto: HTTP GET, Source: 192.168.10.10, Destination: "192.168.20.10:80", URI: /admin/health, User-Agent: curl/8.14.1}}
  - caption: After Task 1, the egress hook on eth1 copies the request to eth3 as it leaves for r1.
    ports: {sw1:eth1: {text: "mirrored", tone: info}}
    send:
      - {path: [pc1, sw1, r1, srv1], label: "GET /admin/health", color: "#e8590c", pdu: {proto: HTTP GET, Source: 192.168.10.10, Destination: "192.168.20.10:80", URI: /admin/health, User-Agent: curl/8.14.1}}
      - {from: sw1, to: ids, label: "copy", color: "#7048e8", at: 0.7}
  - caption: The reply enters sw1 on eth1, and the ingress hook copies it too.
    send:
      - {path: [srv1, r1, sw1, pc1], label: "404", color: "#c2255c"}
      - {from: sw1, to: ids, label: "copy", color: "#7048e8", at: 1.4}
```

**Predict.** After mirroring eth1 both ways, pc1 pings pc2. Will the sensor see it?

**Task 1.** Mirror sw1's uplink, both directions, to eth3:

```bash on:sw1
tc qdisc replace dev eth1 clsact
tc filter replace dev eth1 ingress pref 1 matchall action mirred egress mirror dev eth3
tc filter replace dev eth1 egress pref 1 matchall action mirred egress mirror dev eth3
tc -s filter show dev eth1 ingress
```

```vendors
junos:
  cmd: show forwarding-options analyzer
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/command-summary/show-forwarding-options-analyzer.html
ios-xe:
  cmd: |
    monitor session 1 source interface gigabitethernet1/0/1 both
    monitor session 1 destination interface gigabitethernet1/0/3
    show monitor
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/nmgmt/b_1715_nmgmt_9300_cg/configuring_span_and_rspan.html
```

```text
filter protocol all pref 1 matchall chain 0 handle 0x1
  not_in_hw (rule hit 415)
	action order 1: mirred (Egress Mirror to device eth3) pipe
	Sent 56673 bytes 415 pkt (dropped 0, overlimits 0 requeues 0)
```

Run **ids: what the sensor port receives** in **Tests**:

```text
04:49:52.462746 LLDP, length 366: r1
04:49:52.585005 IP 192.168.10.10.49202 > 192.168.20.10.80: Flags [S], seq 3625307174, win 56760, options [mss 9460,sackOK,TS val 2218536107 ecr 0,nop,wscale 7], length 0
04:49:52.585045 IP 192.168.20.10.80 > 192.168.10.10.49202: Flags [S.], seq 1628435497, ack 3625307175, win 56688, options [mss 9460,sackOK,TS val 3286910014 ecr 2218536107,nop,wscale 7], length 0
04:49:52.585088 IP 192.168.10.10.49202 > 192.168.20.10.80: Flags [P.], seq 1:90, ack 1, win 444, options [nop,nop,TS val 2218536107 ecr 3286910014], length 89: HTTP: GET /admin/health HTTP/1.1
```

### What happened

Both directions arrive: pc1's synchronize (SYN) packet and srv1's SYN-ACK (synchronize and
acknowledge), then the Hypertext Transfer Protocol (HTTP) request with its path. The Link Layer
Discovery Protocol (LLDP) frame from r1 shows the copy is everything on the wire, not only IP.

`pipe` in the filter means the frame carries on to r1 after being copied. `mirror` copies;
`redirect` would have stolen the frame.

The counter (`rule hit 415`) counts every frame copied on that hook since the filter was added. It
starts at 0. With pc1's health checks it grows by about one frame a second (23 after 20 seconds in a
test run). So the 415 here is from a filter a few minutes old.

The answer to the Predict: no. pc1 to pc2 is switched between eth2 and eth4 and never touches eth1.
To see it you'd mirror the access ports, at the cost of seeing every uplink frame twice.

```quiz
question: "You mirror sw1's eth1 both ways. Which traffic does the sensor miss?"
choices:
  - text: "pc1 talking to pc2, because it's switched between two access ports and never crosses eth1"
    correct: true
    why: "A mirror only copies what crosses the mirrored port's hooks."
  - text: "srv1's replies, because only egress is copied"
    why: "Both hooks are mirrored: ingress copies the replies arriving from r1."
  - text: "Nothing: a mirror copies everything the switch forwards"
    why: "It copies what crosses the mirrored interface, nothing else."
```

## Part 2 — Start the sensor

### The problem

tcpdump shows packets. An IDS reassembles them into conversations, decodes the protocols, and
writes what it saw as events, before a single rule is loaded. Suricata writes them to `eve.json`,
one JSON (JavaScript Object Notation) object per line: `flow` when a connection ends, `http` for
each request, `dns` for each query, `alert` when a rule matches, `stats` every few seconds.

```show
title: From packets to events
text: "Suricata reassembles the copied packets and writes events. After Task 1, watch the real copies of pc1's health check reach the sensor port."
live: {link: "ids:eth1", filter: "HTTP", label: "copy", color: "#7048e8"}
simulate:
  - caption: The sensor receives the copy of the three-way handshake, and Suricata creates a flow for pc1 to srv1 port 80.
    send:
      - {from: sw1, to: ids, label: "SYN, SYN-ACK, ACK", color: "#7048e8"}
  - caption: The request arrives. Suricata decodes HTTP and writes an http event with the URL, user agent and, once the reply is seen, the status.
    send:
      - {from: sw1, to: ids, label: "GET /admin/health", color: "#7048e8"}
      - {from: sw1, to: ids, label: "HTTP 404", color: "#7048e8", at: 0.8}
  - caption: About 60 seconds after the connection closes, Suricata writes a flow event with packet and byte counts both ways.
    send:
      - {from: sw1, to: ids, label: "FIN, ACK", color: "#7048e8"}
```

**Predict.** With no rules loaded, will `eve.json` stay empty?

**Task 2.** Start Suricata on the sensor port, in the background (`-D`), with one capture thread
(`--runmode=single`) and only the lab's own rule file, which is empty for now:

```bash on:ids
suricata -c /etc/suricata/suricata.yaml --af-packet=eth1 --runmode=single -S /etc/suricata/rules/local.rules -D
sleep 3; tail -3 /var/log/suricata/suricata.log
```

```text
[95 - Suricata-Main] 2026-12-07 04:46:19 Info: detect: 0 signatures processed. 0 are IP-only rules, 0 are inspecting packet payload, 0 inspect application layer, 0 are decoder event only
[95 - Suricata-Main] 2026-12-07 04:46:19 Info: unix-manager: unix socket '/var/run/suricata/suricata-command.socket'
[95 - Suricata-Main] 2026-12-07 04:46:19 Notice: threads: Threads created -> W: 1 FM: 1 FR: 1   Engine started.
```

Wait about a minute and a half. Then run **ids: Suricata event types**, and look at the last http
event.

Why wait? The http events appear as each request is seen. A flow event is written only after its
connection has been closed for the lab's `flow-timeouts` `tcp` `closed` value, 60 seconds, plus the
flow manager's next pass. In a test run, each flow event came 64 to 70 seconds after its connection
ended. At the one-minute mark the list had `fileinfo`, `http` and `stats`, and no `flow` yet.

The last http event:

```bash on:ids
jq -c 'select(.event_type=="http")' /var/log/suricata/eve.json | tail -1
```

```text
{"timestamp":"2026-12-07T04:49:52.585469+0000","flow_id":260783734484909,"in_iface":"eth1","event_type":"http","src_ip":"192.168.10.10","src_port":49202,"dest_ip":"192.168.20.10","dest_port":80,"proto":"TCP","pkt_src":"wire/pcap","tx_id":0,"http":{"hostname":"192.168.20.10","url":"/admin/health","http_user_agent":"curl/8.14.1","http_content_type":"text/html","http_method":"GET","protocol":"HTTP/1.1","status":404,"length":335}}
```

And a flow event:

```text
{"timestamp":"2026-12-07T04:49:49.155837+0000","flow_id":2048735507720728,"in_iface":"eth1","event_type":"flow","src_ip":"192.168.10.10","src_port":56448,"dest_ip":"192.168.20.10","dest_port":80,"proto":"TCP","app_proto":"http","flow":{"pkts_toserver":6,"pkts_toclient":6,"bytes_toserver":493,"bytes_toclient":925,"start":"2026-12-07T04:48:47.542544+0000","end":"2026-12-07T04:48:47.543383+0000","age":0,"state":"closed","reason":"timeout","alerted":false},"tcp":{"tcp_flags":"1b","tcp_flags_ts":"1b","tcp_flags_tc":"1b","syn":true,"fin":true,"psh":true,"ack":true,"state":"closed","ts_max_regions":1,"tc_max_regions":1}}
```

### What happened

No rules, and still a record of every conversation: the answer to the Predict is no.

The http event has what a web server's access log would have: method, Uniform Resource Locator
(URL), user agent, status. But a device that doesn't run the web server wrote it, so an attacker on
srv1 can't erase it.

The flow event is the conversation's summary: who, how many packets and bytes each way, and
`app_proto: http`. Suricata worked that out from the content, not the port. Both events share a
`flow_id`, so you can join an alert to its flow later.

These records alone answer many incident questions ("did anything on the staff LAN talk to srv1 on
port 22 last week?"). Rules, in the next lab, add a judgment: "this one is bad".

```quiz
question: "Suricata has no rules loaded. What does it write to eve.json?"
choices:
  - text: "Protocol and flow events for what it sees: http requests, flows, statistics"
    correct: true
    why: "Protocol logging doesn't need rules; only alert events do."
  - text: "Nothing until a rule matches"
    why: "Only alert events need rules; protocol logging runs from the start."
  - text: "An alert for every packet, since nothing is marked safe"
    why: "Suricata alerts only when a rule matches; with no rules it never alerts."
```

## Summary

- A firewall sits in the path and decides. An IDS reads a copy beside the path and can only raise an
  alert, so a wrong rule or a crash never stops traffic.
- A switch sends a frame only toward its destination, so a sensor needs a mirror to see anything.
- You mirrored the uplink in both directions. The sensor saw everything that left the staff network
  and nothing that stayed inside the switch.
- A mirror drops copies silently when the monitor port is oversubscribed, so check the drop counters
  before you trust a quiet sensor.
- A sensor port has no address, so nothing can connect to it. Management goes over another network.
- With no rules loaded, Suricata already writes protocol, flow and statistics events. Only alerts need
  rules.
- The record comes from a device that doesn't run the server, so an attacker on the server can't erase
  it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| IDS | reads a copy of the traffic and raises alerts | IDS, IPS and firewall |
| IPS | sits in the path and can drop what its rules match | IDS, IPS and firewall |
| Signature | a rule that matches a known attack | IDS, IPS and firewall |
| Anomaly | behavior that stands out against a baseline | IDS, IPS and firewall |
| Port mirroring (SPAN) | copying the frames of one or more ports to a monitor port | Getting a copy: port mirroring |
| Oversubscription | more copied traffic than the monitor port can carry | Getting a copy: port mirroring |
| Sensor port | the interface that only listens and has no address | A sensor port has no address |
| Event | one record Suricata writes: a request, a flow, an alert or statistics | Part 2 — Start the sensor |
| Flow event | the summary of one conversation, written after it ends | Part 2 — Start the sensor |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-detection-mirroring
```

## Security lens

- A sensor is a high-value target: it sees everything. Keep its management interface on its own
  network, and the sensor port without an address.
- Mirrors drop silently when oversubscribed. Watch the sensor's own drop counters (`capture.kernel_drops`
  in the stats events) before trusting that "no alert" means "nothing happened".
- Most traffic is encrypted; plan detection around what stays visible (addresses, ports, server
  names, timing, volumes) and around logs from the endpoints themselves.

## Further consideration

1. A 10 Gb/s uplink runs at 6 Gb/s each way. Can you mirror both directions to a 10 Gb/s sensor
   port, and what will you lose if you do?
2. Where would you place a single sensor in the firewall series' topology to see attacks from the
   Internet on the published web server, and what would it miss?
3. Your switch can mirror the uplink or the access ports, not both. Which attacks in this lab's
   Scenario would each choice catch?

## Reference

- [Suricata user guide: Packet capture](https://docs.suricata.io/en/latest/performance/packet-capture.html): `cluster_flow` symmetric flow hashing (fold)
- [Cisco: Configuring SPAN and RSPAN, Catalyst 3650 (IOS XE 3SE)](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst3650/software/release/3se/network_management/configuration_guide/b_nm_3se_3650_cg/configuring_span_and_rspan.html) and [Catalyst 9500 (IOS XE 17.13)](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-13/configuration_guide/nmgmt/b_1713_nmgmt_9500_cg/configuring_span_and_rspan.html): oversubscribed destinations, destination-port rules, per-platform limits (fold)
- [tc-mirred(8)](https://man7.org/linux/man-pages/man8/tc-mirred.8.html): `mirror` and `redirect` (Part 1)
- [tc-matchall(8)](https://man7.org/linux/man-pages/man8/tc-matchall.8.html): match every packet (Part 1)
- [Suricata user guide: suricata.yaml, flow time-outs](https://docs.suricata.io/en/latest/configuration/suricata-yaml.html#flow-time-outs): `closed` and the other per-protocol flow timeouts (Part 2)
- [Suricata user guide: EVE JSON output](https://docs.suricata.io/en/latest/output/eve/eve-json-output.html): event types (Part 2)
- [Wikipedia: Intrusion detection system, Development](https://en.wikipedia.org/wiki/Intrusion_detection_system#Development): Anderson (1980), Denning and Neumann (1986), IDES (Introduction); the introduction and the signature-based and anomaly-based sections: the two best-known detection approaches (Concepts)
- Dorothy E. Denning, "An Intrusion-Detection Model", IEEE Transactions on Software Engineering SE-13(2), February 1987 ([publisher record, DOI link](https://doi.org/10.1109/TSE.1987.232894)) (Introduction)
- [Suricata user guide: What is Suricata](https://docs.suricata.io/en/latest/what-is-suricata.html): OISF, a non-profit, stewarding Suricata since 2009 (Introduction)
- [Wikipedia: Suricata (software)](https://en.wikipedia.org/wiki/Suricata_(software)): first standard release July 2010 (Introduction)
- [RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2): TLS 1.3 encrypts every handshake message after the ServerHello, the certificate included (Concepts)
- [Suricata user guide: command-line options](https://docs.suricata.io/en/latest/command-line-options.html): `--af-packet`, `--runmode`, `-S` (Part 2)
