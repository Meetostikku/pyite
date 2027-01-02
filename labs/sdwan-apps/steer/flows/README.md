# Seeing each application's flows: IPFIX from the edge

## Introduction

**Where the series is.** The `apps-steer` labs taught `br1` to recognize applications and to send each one
out of the exit that suits it; `apps-steer-saas-paths` ended with the video app sent through head office and
the payroll app still direct. Every one of those decisions can be read on `br1`, but only while it happens.

**What this lab does.** It gives the network team history: flow records, one per flow in each direction,
exported by `br1` and kept on a collector, that can be added up by application and by exit. The format is IP
Flow Information Export (IPFIX). The lab also shows what the records can't say.

**Where it came from.** IPFIX grew out of a vendor format, Cisco's NetFlow version 9, and keeps its template
model as an Internet Engineering Task Force (IETF) standard; its current specification, Request for Comments
(RFC) 7011, was edited by Benoit Claise and Brian Trammell in September 2013. `apps-reading-breakout`, in its
fold on which IPFIX fields carry the class, tells the story of the templates.

**Where this lab fits.** It is the last of six labs in the `apps-steer` series of `sdwan-apps`, after
`apps-steer-saas-paths`. `apps-troubleshooting` follows, on the same network.

## Before you start

- `apps-steer-saas-paths`: this lab starts where it ended, with `br1`'s broadband 40 ms slow, the video app
  sent through head office and the payroll app still direct.
- `flow-primer` and `flow-edge-export`, in `obs-flows`: what a flow record is, the exporter's flow cache, and
  softflowd, nfcapd and nfdump on a plain router.
- Network Address Translation (NAT): a broken-out flow leaves with the branch's public address. The breakout lab of this series built that.

## Scenario

`br1` now decides, per application, which way each flow leaves. The network team can read every decision on
`br1` itself (`conntrack`, `saas-pick status`), but only while it happens, one flow at a time. The questions
they get are about totals and history: "how much of the branch's traffic is the video app?", "did payroll
really go out of the broadband all afternoon?". They want **flow records**: one line per flow, kept on a
collector, that they can add up by application and by exit.

`br1` exports them, and `ids`, the classifier next to it, collects them:

| Node | Does | Where |
|---|---|---|
| `br1` | exports IP Flow Information Export (IPFIX) records with softflowd, from two interfaces | staff Local Area Network (LAN) `eth1`; broadband `eth3`; to `ids` over `eth4` (`10.1.9.1`) |
| `ids` | collects with nfcapd, reads with nfdump | `10.1.9.2`, one folder per interface |

| Name | Address | Leaves by (from `apps-steer-saas-paths`) |
|---|---|---|
| `video.example` | `192.0.2.10` | head office, through `wgm` (the broadband is too slow for its 20 ms limit) |
| `payroll.example` | `192.0.2.18` | `br1`'s broadband, with Network Address Translation (NAT) |
| `docs.example` | `192.0.2.26` | `br1`'s broadband, with NAT |
| `news.example` | `192.0.2.53` | head office (not SaaS) |

## Concepts for this lab

### A flow, an observation point, a record

RFC 7011 §2, the IPFIX protocol, defines a **Flow** as "a set of packets or
frames passing an Observation Point in the network during a certain time interval", all sharing "a set of
common properties". Here the common properties are the usual five: source and destination address, source
and destination port, protocol.

An **exporter** keeps a cache of the flows it sees and, when one ends or has
lasted long enough, sends a **flow record** to a **collector**: the five fields plus counters (packets,
bytes) and the first and last packet's times. Each record covers one direction: a connection is two records.

An IPFIX exporter describes its records with **templates**: a template lists a record's fields, so a new field doesn't
need a new version of the protocol. The idea comes from Cisco's NetFlow version 9 (see the Introduction). Task 1's softflowd
speaks IPFIX (version 10), so every record it sends is
described by a template the collector reads first.

The **Observation Point** is where the exporter looks, and it decides what the record says:

| softflowd on | Sees | Source address in the records |
|---|---|---|
| `eth1`, the staff LAN | every flow of every app, whichever way it then leaves | the laptop's own, `10.1.0.10` (before NAT) |
| `eth3`, the broadband | only what leaves directly, plus the tunnel `wgi` as one encrypted User Datagram Protocol (UDP) flow | `br1`'s public `203.0.113.2` (after NAT) |

So two exporters answer "which way": an app whose flows are on `eth1` and also on `eth3` left directly; one
that is on `eth1` only went into a tunnel. `flow-edge-export` showed what a record is worth against the
sender's own count; here the records are read for what they say about applications.

### What a record can't say

A record holds header fields and counters, nothing of the payload. The Internet Assigned Numbers Authority (IANA) keeps the registry of IPFIX Information
Elements, the fields a record can have. It
has an element for the Type of Service (ToS) byte (`ipClassOfService`, 5) and for an application
(`applicationId`, 95, and `applicationName`, 96, from RFC 6759), which an exporter fills only if it has
classified the traffic itself.

Those elements exist because ports alone mislead: RFC 6759 notes that
applications use "port obfuscation" and that port registries "do not accurately reflect how certain ports are
'commonly' used today" ([RFC 6759 §1](https://www.rfc-editor.org/rfc/rfc6759.html#section-1)).

The registry has no element for the Transport Layer Security (TLS) server name. softflowd classifies nothing: in its records an
application is an address and a port, and `br1`'s own class (the ct mark) isn't there either. Mapping
addresses back to apps is the reader's job, with the same lists the edge uses.

## Part 1: the staff LAN's flows

```show
title: Records from the staff LAN port
text: Step through softflowd on br1's eth1 sending records to nfcapd on ids.
simulate:
  - caption: pc1 opens the four sites. softflowd on eth1 sees each connection's packets, with pc1's own address, before br1 classifies or NATs them.
    send:
      - {from: pc1, to: br1, label: "HTTPS × 4", color: "#1971c2"}
    ports: {br1:eth1: {text: "softflowd", tone: info}}
  - caption: A connection that has ended becomes two records, one per direction. softflowd sends them as IPFIX over UDP to ids, port 4739, templates first.
    send:
      - {from: br1, to: ids, label: "IPFIX → 4739", color: "#1c7ed6"}
  - caption: nfcapd writes what arrives into /var/lib/flows/lan, a new file every 10 seconds. nfdump reads the closed files.
    ports: {ids:eth1: {text: "nfcapd · lan", tone: ok}}
```

**Task 1.** On `ids`, start a collector for the staff LAN's records; then on `br1`, an exporter on `eth1`:

```bash on:ids
mkdir -p /var/lib/flows/lan /var/lib/flows/wan
nfcapd -D -w /var/lib/flows/lan -p 4739 -t 10 -P /run/nfcapd-lan.pid
```

```bash on:br1
softflowd -i eth1 -n 10.1.9.2:4739 -v 10 -t maxlife=60 -t tcp.fin=1 -t expint=5 \
  -p /run/softflowd-eth1.pid -c /run/softflowd-eth1.ctl
```

| Option | Meaning |
|---|---|
| `nfcapd -D -w /var/lib/flows/lan -p 4739 -t 10 -P …` | in the background, into this folder, on UDP 4739 (IPFIX's port), a new file every 10 seconds, its process ID in that file |
| `softflowd -i eth1` | capture the staff LAN port's packets, both directions |
| `-n 10.1.9.2:4739 -v 10` | send records to `ids` in IPFIX (version 10) |
| `-t maxlife=60` | a long flow gets a record at least every 60 seconds |
| `-t tcp.fin=1 -t expint=5` | a closed connection's record goes a second after its FINs (the Transmission Control Protocol (TCP) finish flags); the cache is checked every 5 seconds |
| `-p`, `-c` | its process ID file and control socket, one per softflowd, for `softflowctl` |

Give it a minute: the first records go once the first connections have closed, and `nfcapd` closes a file
every 10 seconds. Then on `br1`, ask the exporter what it has done:

```bash on:br1
softflowctl -c /run/softflowd-eth1.ctl statistics
```

```text
softflowd[908]: Accumulated statistics since 2026-12-26T01:28:02 UTC:
Number of active flows: 28
Packets processed: 5484
…
Flows expired: 251 (0 forced)
Flows exported: 251 (497 records) in 42 packets (0 failures)
…
Expired flow reasons:
       tcp =         0   tcp.rst =         0   tcp.fin =       156
       udp =        94      icmp =         1   general =         0
```

251 flows ended and went out as 497 records, two per flow (one per direction) less a few one-way ones, in 42
UDP packets: an IPFIX message carries many records. 156 ended with their FINs, 94 were UDP flows that went
quiet. The 28 still active have no record yet; that is why a flow table always lags.

On `ids`, the collector's files, then the staff laptop's HTTP Secure (HTTPS) flows, added up per destination:

```bash on:ids
ls /var/lib/flows/lan | tail -3
nfdump -R /var/lib/flows/lan -N -q -A dstip,dstport -o 'fmt:%da %dp %fl %byt' \
  'src ip 10.1.0.10 and proto tcp and dst port 443'
```

```text
nfcapd.20261226013210
nfcapd.20261226013220
nfcapd.current.145
      192.0.2.26    443    48    59856
      192.0.2.53    443    48    62312
      192.0.2.18    443    48    60000
      192.0.2.10    443    48    62883
```

| Option | Meaning |
|---|---|
| `-R /var/lib/flows/lan` | read every closed file in the folder (`nfcapd.current.*` is the one still being written) |
| `-N -q` | plain numbers (no `1.2 M`), no header or summary |
| `-A dstip,dstport` | aggregate: add up all records with the same destination address and port into one line |
| `-o 'fmt:%da %dp %fl %byt'` | print destination address, port, number of flows, bytes |
| `'src ip 10.1.0.10 and …'` | a filter, in nfdump's own language (close to `tcpdump`'s): only the laptop's requests to port 443 |

Each app, 48 connections, about 60 kilobytes (KB) sent. One payroll connection is two records:

```bash on:ids
nfdump -R /var/lib/flows/lan -N -q -o 'fmt:%ts %td %pr %sap -> %dap %pkt %byt' 'host 192.0.2.18' | tail -4
```

```text
2026-12-26 01:32:16.724            0.199 6            10.1.0.10:52760 ->       192.0.2.18:443         10     1250
2026-12-26 01:32:16.724            0.199 6           192.0.2.18:443   ->        10.1.0.10:52760        7     2590
2026-12-26 01:32:22.262            0.187 6            10.1.0.10:50584 ->       192.0.2.18:443         10     1250
2026-12-26 01:32:22.262            0.187 6           192.0.2.18:443   ->        10.1.0.10:50584        8     2642
```

`%ts` is the first packet's time, `%td` the duration (0.199 s), `%pr` the protocol (6, TCP), `%sap` and
`%dap` address and port. Ten packets up, seven or eight down: a handshake, a TLS exchange and a small page.

Which application is the most traffic? Add up per protocol and port, biggest first:

```bash on:ids
nfdump -R /var/lib/flows/lan -N -q -A proto,dstport -O bytes -o 'fmt:%pr %dp %fl %pkt %byt' 'src ip 10.1.0.10'
```

```text
17      6000     5     2463  2531964
6        443   192     2021   245051
17        53   117      234    19266
```

`-O bytes` sorts by bytes. Not the SaaS apps: the sync tool's uploads to `srv` (UDP 6000), 2.5 megabytes (MB) in five
records (one long flow, a record every 60 s with `maxlife`), ten times all of the laptop's HTTPS requests.
The web is many short flows; a bulk transfer is one long one. Then the Domain Name System (DNS, UDP 53): 117 lookups.

## Part 2: what left by the broadband

```show
title: A second observation point, after NAT
text: Step through what softflowd on br1's eth3 sees of the same traffic.
simulate:
  - caption: payroll's flows leave by eth3 with NAT. The second exporter records them with br1's public address.
    send:
      - {path: [pc1, br1, inet, payroll], label: "payroll · direct", color: "#2b8a3e"}
    ports: {br1:eth3: {text: "softflowd", tone: info}}
  - caption: video's flows go into wgm, on eth2. eth3's exporter never sees them.
    send:
      - {path: [pc1, br1, mpls, hq, inet, video], label: "video · via hq", color: "#e8590c"}
  - caption: Records from eth3 go to port 4740, so nfcapd keeps them in their own folder, /var/lib/flows/wan.
    send:
      - {from: br1, to: ids, label: "IPFIX → 4740", color: "#1c7ed6"}
```

**Task 2.** On `ids`, a second collector; on `br1`, a second exporter, on the broadband:

```bash on:ids
nfcapd -D -w /var/lib/flows/wan -p 4740 -t 10 -P /run/nfcapd-wan.pid
```

```bash on:br1
softflowd -i eth3 -n 10.1.9.2:4740 -v 10 -t maxlife=60 -t tcp.fin=1 -t expint=5 \
  -p /run/softflowd-eth3.pid -c /run/softflowd-eth3.ctl
```

After a minute, on `br1`:

```bash on:br1
softflowctl -c /run/softflowd-eth3.ctl statistics
```

```text
softflowd[1529]: Accumulated statistics since 2026-12-26T01:32:52 UTC:
Number of active flows: 11
Packets processed: 4027
…
Flows exported: 90 (180 records) in 12 packets (0 failures)
…
Per-protocol statistics:     Octets      Packets   Avg Life    Max Life
            tcp (6):         148551          914       0.12s       0.18s
           udp (17):         751080         3069      29.40s      58.77s
```

On `ids`, the last HTTPS flows that left by the broadband:

```bash on:ids
nfdump -R /var/lib/flows/wan -N -q -o 'fmt:%ts %sap -> %dap %pkt %byt' \
  'src ip 203.0.113.2 and proto tcp and dst port 443' | tail -12
```

```text
2026-12-26 01:34:29.431      203.0.113.2:51780 ->       192.0.2.10:443          4      216
2026-12-26 01:34:29.521      203.0.113.2:54138 ->       192.0.2.18:443          4      216
2026-12-26 01:34:30.918      203.0.113.2:58986 ->       192.0.2.53:443         10     1247
2026-12-26 01:34:31.613      203.0.113.2:44416 ->       192.0.2.10:443          4      216
2026-12-26 01:34:31.700      203.0.113.2:37668 ->       192.0.2.18:443          4      216
2026-12-26 01:34:32.906      203.0.113.2:55558 ->       192.0.2.18:443         10     1250
2026-12-26 01:34:33.096      203.0.113.2:56624 ->       192.0.2.26:443         10     1247
2026-12-26 01:34:33.790      203.0.113.2:44418 ->       192.0.2.10:443          4      216
2026-12-26 01:34:33.875      203.0.113.2:37678 ->       192.0.2.18:443          4      216
2026-12-26 01:34:35.965      203.0.113.2:44432 ->       192.0.2.10:443          4      216
2026-12-26 01:34:36.052      203.0.113.2:37686 ->       192.0.2.18:443          4      216
2026-12-26 01:34:36.097      203.0.113.2:58990 ->       192.0.2.53:443         10     1247
```

Every address now has `br1`'s public `203.0.113.2`: these records are after NAT. Two kinds of flow are mixed
here. Every two seconds, a pair of 4-packet, 216-byte flows to video and payroll: `saas-pick`'s probes
(handshake, then close, no data), which time each app over the broadband whichever way the app's users are
sent. And 10-packet flows of about 1,250 bytes, like the laptop's on `eth1`: real requests. So count only
flows with more than five packets:

```bash on:ids
nfdump -R /var/lib/flows/wan -N -q -A dstip,dstport -o 'fmt:%da %dp %fl %pkt %byt' \
  'src ip 203.0.113.2 and proto tcp and dst port 443 and packets > 5'
nfdump -R /var/lib/flows/wan -N -q -A dstip,dstport -o 'fmt:%da %dp %fl %pkt %byt' \
  'src ip 203.0.113.2 and proto tcp and dst port 443 and packets < 6'
```

```text
      192.0.2.26    443    21      210    26187
      192.0.2.53    443    23      230    28681
      192.0.2.18    443    21      210    26250
      192.0.2.18    443    54      216    11664
      192.0.2.10    443    54      216    11664
```

```bash on:br1
saas-pick status | head -4
```

```text
running
01:35:25
video.example 192.0.2.10 (limit 20 ms): direct 58.2 ms, hq 15.5 ms -> hq
payroll.example 192.0.2.18 (limit 200 ms): direct 43.7 ms, hq 11.6 ms -> direct
```

### What happened

Payroll and docs are in both folders: they left the branch directly. Video is in the LAN folder and, on the
broadband, only as probes: its users' flows went into the tunnel, as `saas-pick` says. The records answer
"which way" without asking `br1`, and they still do next week.

The news site is on the broadband too, 23 real flows, although `pc1`'s news goes through head office. They are
`gst1`'s: the guest segment breaks out (`apps-steer-breakout`, Task 3), and after NAT a guest's flow and a
staff flow carry the same address. Nothing exports on the guest port `eth6`, so only the after-NAT view has
them. To tell "who" apart, export before NAT, where the inside addresses still are.

## Part 3: what the records don't say

```show
title: Three things a record leaves out
text: Step through what the collector can't learn from the records it has.
simulate:
  - caption: The tunnel wgi to head office crosses eth3 as WireGuard over UDP 51822. Whatever is inside, the record shows one flow each way.
    send:
      - {path: [br1, inet, hq], label: "wgi · UDP 51822", color: "#868e96"}
    ports: {br1:eth3: {text: "1 flow, encrypted", tone: warn}}
  - caption: br1's class lives in conntrack (ct mark). softflowd reads packets, not conntrack, so the class isn't in the record.
    ports: {br1:eth1: {text: "no ct mark", tone: warn}}
  - caption: The server name is in the TLS ClientHello. A standard record has no field for it; the reader maps addresses back to apps.
    ports: {ids:eth1: {text: "address → app", tone: info}}
```

The tunnel first. On `ids`:

```bash on:ids
nfdump -R /var/lib/flows/wan -N -q -A srcip,dstip,dstport -o 'fmt:%sa %da %dp %fl %pkt %byt' 'proto udp and port 51822'
```

```text
    198.51.100.2      203.0.113.2  51822     2     5962  1480244
     203.0.113.2     198.51.100.2  51822     2      186    25324
```

1.48 MB came in from head office's public address in two records of one long flow, and nothing says which
applications that was. A record of encrypted traffic counts it; it can't open it. To see inside, export from
the inside of the tunnel (`wgi` itself) or before the traffic enters it, as `eth1` does.

Then the class. `br1` classes the SaaS apps by address (the sets from `apps-steer-dns-sets`), and a reader of
the records can only do the same, with the same list:

```bash on:ids
nfdump -R /var/lib/flows/lan -N -q -A dstip -o 'fmt:%da %fl %byt' \
  'src ip 10.1.0.10 and dst ip in [ 192.0.2.10 192.0.2.18 192.0.2.26 ]'
```

```text
      192.0.2.26    81   101007
      192.0.2.10    81   105831
      192.0.2.18    81   101250
```

`dst ip in [ … ]` matches a list of addresses. That is the SaaS class as the collector sees it, as long as the
list is today's: the sets on `br1` change with each DNS answer, the list in a query doesn't.

Last, what a record holds. One record, every field:

```bash on:ids
nfdump -R /var/lib/flows/lan -o raw -c 1 'proto tcp and dst port 443' | head -32
```

```text
Flow Record: 
…
  first        =     1798248485030 [2026-12-26 01:28:05.030]
  last         =     1798248485040 [2026-12-26 01:28:05.040]
  received at  =     1798248499186 [2026-12-26 01:28:19.186]
  proto        =                 6 TCP
  tcp flags    =              0x1b ...AP.SF
  src port     =             46772
  dst port     =               443
  src tos      =                 0
…
  in packets   =                11
  in bytes     =              1300
  src addr     =         10.1.0.10
  dst addr     =        192.0.2.10
…
  end reason   =              0x03 end of Flow detected
  ip exporter  =          10.1.9.1
```

Addresses, ports, protocol, the TCP flags seen (acknowledgment (ACK), push (PSH), synchronize (SYN), FIN), counters, times, why it ended, who
exported it. No server name, no Uniform Resource Locator (URL), no class, nothing of the payload. The `received at` time is 14 s after
the flow: a record arrives after its flow ends, plus the exporter's and the collector's delays.

`src tos = 0` is not a field left empty. It is the Type of Service byte this HTTPS flow carried, and `pc1`'s
browser marks nothing. The sync tool marks its packets Expedited Forwarding (EF, `0xb8`), and its record says
so:

```bash on:ids
nfdump -R /var/lib/flows/lan -o raw -c 1 'proto udp and dst port 6000' | grep 'src tos'
```

```text
  src tos      =               184
```

184 is `0xb8` in decimal, as `tcpdump -v` on `br1`'s `eth1` shows it on the wire (`IP (tos 0xb8, …) 10.1.0.10.46000 >
10.0.0.10.6000`).

### What happened

Flow records answer volume and path questions well and cheaply: who, to which address and port, how much,
which way. They don't answer "which application" by themselves; for that you need a name list kept with the
records (here the addresses), an exporter that classifies (`applicationName`, RFC 6759), or the edge's own
logs (`sni-sets`, the DNS log), which a team keeps beside the records.

## Summary

- A flow record holds the five fields that identify a flow, its packet and byte counts and its times. A TCP connection makes two records, one per direction.
- Where the exporter looks decides what the record says. On the staff LAN it shows the laptop's own address; on the broadband, after NAT, it shows the branch's.
- Two exporters answer which way an app left: its real flows appear at both places if it broke out, and only on the LAN if it went into a tunnel.
- The records also hold the exit picker's probes. You told them from real requests by their packet count.
- After NAT a guest's flow and a staff flow look alike. To tell who sent a flow, export before NAT.
- The tunnel appears as one encrypted flow. A record counts it but can't say which applications are inside.
- A standard record has no server name and not the edge's class, so the reader maps addresses to applications with a list that must match the time of the records.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flow | The packets that pass one point during some time and share the same common properties | A flow, an observation point, a record |
| Observation point | The place where the exporter looks at packets | A flow, an observation point, a record |
| Exporter | The program that keeps a cache of flows and sends their records | A flow, an observation point, a record |
| Collector | The program that receives the records and stores them | A flow, an observation point, a record |
| Flow record | One flow's five fields, counters and times | A flow, an observation point, a record |
| Template | The list of a record's fields, sent before the records so the collector can read them | A flow, an observation point, a record |
| Information Element | One numbered field a record can have, listed in IANA's registry | What a record can't say |
| Aggregation | Adding up all records that share chosen fields into one line | Part 1: the staff LAN's flows |

## Verify

```console
labctl check apps-steer-flows
```

## Security lens

- Flow records are a record of who talked to whom, when and how much: per laptop, here `10.1.0.10`. Keep them
  only as long as capacity planning and investigations need, and limit who can read the collector.
- IPFIX over UDP has no protection of its own: anyone who can send packets to `ids` port 4739 can write
  records, and anyone on the path can read them. RFC 7011 §11 calls for TLS or Datagram TLS (DTLS) where that matters; here
  the export crosses only `br1`–`ids`, a link of its own.
- Records are good evidence of what left the branch, and by which exit. A flow on `eth3` to an address that
  isn't in a SaaS set either is a guest's or went around head office's web filter:
  `nfdump -R /var/lib/flows/wan -q 'proto tcp and not dst ip in [ 192.0.2.10 192.0.2.18 192.0.2.26 ]'`
  is a query worth running every day, with an exporter on the guest port so the two can be told apart.

## Further consideration

1. The broadband's records show the tunnel `wgi` as one UDP flow. What would you export, and from where,
   to see which applications are inside it?
2. A record names an address and a port, not an application. How would you keep the address-to-app mapping
   for last month's records, when the SaaS addresses have changed since?

## Reference

- [RFC 7011 §2](https://www.rfc-editor.org/rfc/rfc7011.html#section-2): IPFIX Protocol Specification (Claise, Trammell and Aitken, September 2013), Flow, Observation Point, Exporter, Collector (Concepts); current IPFIX specification, September 2013 (Introduction)
- [RFC 7011 §11](https://www.rfc-editor.org/rfc/rfc7011.html#section-11): IPFIX security, TLS and DTLS (Security lens)
- [IANA IPFIX Information Elements](https://www.iana.org/assignments/ipfix/ipfix.xhtml): `ipClassOfService` (5), `applicationId` (95), `applicationName` (96); no element for a TLS server name (Concepts)
- [RFC 6759](https://www.rfc-editor.org/rfc/rfc6759.html): application IDs in IPFIX (Claise, Aitken and Ben-Dvora, November 2012), §1 (why ports mislead) (Concepts)
- [RFC 3954 §1](https://www.rfc-editor.org/rfc/rfc3954.html#section-1): Cisco Systems NetFlow Services Export Version 9 (Claise, October 2004), why templates (Introduction, Concepts)
- [softflowd(8), v1.1.0](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8): `-i`, `-n`, `-v 10`, `-t`, `-p`, `-c` (Tasks 1 and 2)
- [nfdump(1)](https://github.com/phaag/nfdump/blob/v1.7.3/man/nfdump.1), 1.7.3: `-R`, `-A`, `-o fmt:`, filters (Parts 1 to 3)
- `obs-flows`, the Observability area's flow module: exporters, timeouts, sampling and analysis in depth
- Lab runs of the `apps-steer` series on Dec 25: the softflowd, nfcapd and nfdump outputs above
- Lab run on Dec 26 (dispatch capture): the sync tool's `src tos = 184` and `tcpdump -v` on `br1`'s `eth1` (`tos 0xb8` for UDP 6000, `tos 0x0` for the HTTPS flows)
