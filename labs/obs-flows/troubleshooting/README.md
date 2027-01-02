# Flow troubleshooting: the empty collector, the shrunken link and the missing replies

## Introduction

**What this lab is about.** A flow record is made and carried in stages: packets cross an interface, an exporter meters them, its messages travel to a collector, and the collectors store the records and add to them. A report that looks wrong can be wrong at any of those stages, and each stage leaves its own evidence. This lab practices finding which one, hop by hop.

**Recap.** `flow-primer` tells the story of flow export, from Cisco's NetFlow to the Internet Engineering Task Force's IP Flow Information Export (IPFIX) standard, and `flow-reading-ipfix` takes one message apart. The `flow-edge` series built this network in four steps: `flow-edge-export`, `flow-edge-timeouts`, `flow-edge-sampling` and `flow-edge-analysis`.

**Where this lab fits.** It closes the flow module, on the `flow-edge` series' network, with three tickets to work through.

## Before you start

- The `flow-edge` series, all four steps: softflowd on `edge`, nfcapd and nfdump, the active and idle timeouts, sampling, and nfacctd with the Border Gateway Protocol (BGP), which adds autonomous system (AS) numbers to records. This lab's network is that series' network after its last step, without Task 3's routing policy, and with three things broken.
- `flow-reading-ipfix`: templates, data sets and their set IDs, and the options record that announces a sampling rate.

## Scenario

The site's flow records have been running for a while. Three tickets are open:

1. **"nfdump shows nothing."** After maintenance on the collector, nfcapd came up a minute after the exporters. Since then, `nfdump` finds no records from them, though the links are busy and nfcapd writes a new file every 10 seconds.
2. **"The link to isp2 is a hundred times quieter in the AS report."** nfacctd's report (`flowtop`) shows customer B sending a tiny fraction of what `edge`'s interface counters show on eth4.
3. **"srv1 never answers."** Records show cli1's traffic to srv1, at one of `isp1`'s customers, but nothing coming back from srv1, though cli1 pings srv1 without loss.

| Node | Role |
|---|---|
| `edge` | FRRouting (FRR), AS 65000; softflowd on eth3 (the link to `isp1`) and on eth4 (the link to `isp2`, sampled 1 packet in 100), both sending Internet Protocol (IP) Flow Information Export (IPFIX) to the collector |
| `core` | FRR, AS 65000; reflects `edge`'s BGP routes to nfacctd |
| `collector` | nfcapd on User Datagram Protocol (UDP) port 4739, repeating every datagram to nfacctd on UDP 2100; nfacctd (pmacct) adds AS numbers from BGP and writes `/var/lib/pmacct/talkers.csv` |
| `cli1`, `cli2` | customer A and customer B; each pings a host behind one of the providers, once a second, all the time |
| `isp1`, `isp2`, `srv1` | the two providers and a server at one of `isp1`'s customers |

Each ticket is closed when the records the team looks for are where they look for them, and the fix is in the place that was wrong: don't stop sampling on eth4, and don't send the exporters straight to nfacctd around nfcapd.

## Concepts for this lab

### Follow the record one hop at a time

A flow record is made and carried in stages, and each has its own evidence:

| Hop | Where to look |
|---|---|
| the packets cross the interface | on `edge`: `ip -s link show eth4` (the interface's counters), `tcpdump -ni eth3` |
| the exporter meters them | its command line: `tr '\0' ' ' < /proc/$(cat /run/softflowd-eth3.pid)/cmdline`; `softflowctl -c /run/softflowd-eth3.ctl statistics` and `dump-flows` |
| the exporter sends messages | on `collector`: `tcpdump -ni eth1 udp port 4739`, and the set IDs in the messages |
| nfcapd stores them | `ls -lt /var/lib/flows`, and `nfdump -r` on the newest files |
| nfacctd adds AS numbers | `/var/log/nfacctd.log`, `/etc/pmacct/nfacctd.conf`, `flowtop` |

Start where the ticket says the records are wrong, and walk back towards the packets. The fault is between the last hop where the numbers were right and the first where they weren't.

```show
title: "A record's path, and where each ticket starts"
text: "The stages a flow record goes through in this network. Each ticket starts at the right-hand end; finding the stage where it goes wrong is the ticket."
simplifies: "Where each record goes wrong is not shown: finding it is the ticket."
scene:
  type: lanes
  from: "flow-troubleshooting: the path of one flow record, after the flow-edge series"
  lanes: [{rec: one flow}]
  slots: [{pkt: interface}, {exp: softflowd}, {wire: "UDP 4739"}, {nfc: nfcapd}, {nfa: nfacctd}]
simulate:
  - caption: "The packets cross one of edge's interfaces. Its counters see every one."
    pins: {now: pkt}
    mark: {rec.pkt: {text: "counted", tone: info}}
  - caption: "softflowd captures the packets its filter lets through, samples them if told to, and keeps a cache entry per flow."
    pins: {now: exp}
    mark: {rec.exp: {text: "filtered? sampled?", tone: warn}}
  - caption: "When the entry expires, its record goes out over UDP, with templates now and then."
    pins: {now: wire}
    mark: {rec.wire: {text: "data and templates", tone: info}}
  - caption: "nfcapd can read a data set only with its template; it stores the records and repeats every datagram to nfacctd."
    pins: {now: nfa}
    mark: {rec.nfc: {text: "decoded?", tone: warn}, rec.nfa: {text: "scaled? AS numbers", tone: warn}}
```

### Four ways records go wrong

- **Sent but unreadable.** Messages arrive, but the collector can't decode their data sets: it has no template for them. Evidence: a capture shows messages with data set IDs (256 and up) and no template set (ID 2); the collector stores nothing from them. Over UDP, an exporter must resend its templates "at regular intervals" (Request for Comments (RFC) 7011 §8.4); how regular is the exporter's choice.
- **Read but not scaled.** A sampled exporter's counts are samples. A collector that doesn't apply the announced rate shows the traffic smaller by exactly that rate. Evidence: two collectors, or a collector and the interface counters, disagree by a round factor.
- **Never metered.** The exporter never saw the packets: a packet filter, the wrong interface, or the traffic takes another path. Evidence: the packets are on the interface (`tcpdump`), but no record ever has them.
- **Never delivered.** The exporter sends to the wrong address or port, or something on the way drops the UDP. Evidence: the exporter's statistics show records sent, but a capture on the collector's link shows none of them.

## Part 1 — Ticket 1: nfdump shows nothing new

### Where to look

1. On `collector`: `ls -lt /var/lib/flows | head`. Are new files being written? Read the newest with `nfdump -r <file> -q`. Compare with nfacctd's file: `tail -3 /var/lib/pmacct/talkers.csv`.
2. Does anything arrive at all? `tcpdump -ni eth1 -c 5 udp port 4739`.
3. What do the messages carry? A message's sets each start with a set ID: 2 is a template set, 3 an options template set, 256 and up a data set. Wireshark's dissector (`cflow`) shows them; so does the live card below.
4. Line what you captured up with RFC 7011's rules for decoding a data set (Concepts, and Reference). Then see what `softflowctl` on `edge` can do: it lists its commands when you give it an unknown one.

```show
title: "What reaches the collector from edge"
text: "Watch the collector's link to core: which messages arrive on UDP 4739 from edge, and how often."
live:
  link: collector:eth1
  filter: udp port 4739
  label: IPFIX from edge
  color: "#e8590c"
```

**Task 1.** Make nfcapd store new records again, from both exporters, without restarting the exporters or nfcapd.


## Part 2 — Ticket 2: the link a hundred times quieter

<!-- leak-ok: 9300 (the test flow's port, given to the learner, not the fault) -->

### Where to look

1. On `edge`: how much has eth4 carried? `ip -s link show eth4`, twice, a minute apart.
2. On `cli2`, send a flow whose size you know: `flowgen 198.51.100.1 20000 200 9300 2000`, 20,000 packets.
3. On `collector`, a minute later: nfdump's count (`nfdump -R /var/lib/flows -N -q -o 'fmt:%pkt' 'dst port 9300'`) and nfacctd's (`flowtop dst_port dst_port=9300`). Do the two collectors agree? By what factor?
4. If the two collectors disagree, read the configuration and log of each one against its own documentation (Reference). Which settings touch sampled records?

```show
title: "One flow, three counts"
text: "Step through the three places that count the same 20,000 packets, and what each one counts."
simplifies: "The method; this card doesn't show which count is wrong here, which is the ticket."
scene: {type: table, from: "flow-troubleshooting, Ticket 2: the method"}
tables:
  "one flow of 20,000 packets on eth4":
    columns: [counted by, counts]
    rows:
      - ["eth4's counters", "every packet on the link"]
      - ["softflowd -s 100", "about 1 packet in 100"]
      - ["nfcapd, nfdump", "samples, scaled or not"]
      - ["nfacctd", "samples, scaled or not"]
simulate:
  - caption: "The interface counts every packet. It's the truth to compare with, for all traffic on the link together."
    mark: {"one flow of 20,000 packets on eth4": {"eth4's counters": {counts: ok}}}
  - caption: "The exporter meters about one packet in a hundred, and says so in an options record."
    mark: {"one flow of 20,000 packets on eth4": {"softflowd -s 100": {counts: info}}}
  - caption: "Both collectors read the same records. Compare their counts with each other, and with the interface."
    mark: {"one flow of 20,000 packets on eth4": {"nfcapd, nfdump": {counts: warn}, "nfacctd": {counts: warn}}}
```

**Task 2.** Make nfacctd's report estimate eth4's traffic as nfdump does, while eth4 stays sampled at 1 in 100. Then send the 20,000-packet flow from `cli2` again.


## Part 3 — Ticket 3: srv1 never answers

### Where to look

1. On `collector`: which records involve srv1? `nfdump -R /var/lib/flows -N -q 'host 203.0.113.10' | tail`. Which directions are there?
2. On `edge`: do srv1's replies cross eth3? `tcpdump -ni eth3 -c 6 icmp`.
3. On `edge`: how were the two exporters started? Their command lines: `tr '\0' ' ' < /proc/$(cat /run/softflowd-eth3.pid)/cmdline`, and the same for eth4. softflowd's manual explains every part of one (Reference).
4. `softflowctl -c /run/softflowd-eth3.ctl dump-flows`: which flows are in its cache right now?

```show
title: "Both directions on edge's link to isp1"
text: "Watch cli1's pings to srv1 cross eth3, and srv1's replies come back on the same link."
live:
  link: edge:eth3
  filter: icmp and host 203.0.113.10
  label: cli1 and srv1
  color: "#1c7ed6"
```

A flow is one direction of a conversation: an exporter keyed on the 5-tuple makes one record for cli1 to srv1 and another for srv1 to cli1 (RFC 7011 §2 calls a flow "a set of packets or frames passing an Observation Point" with common properties). A report missing one direction is missing half of every conversation.

**Task 3.** Make the records show srv1's traffic back to the site, with eth3's exporter still on eth3.


## Summary

- A flow record passes five hops: the interface, the exporter, the wire, nfcapd and nfacctd. Each leaves its own evidence.
- Start where the report looks wrong and walk back towards the packets. The fault is between the last hop where the numbers were right and the first where they weren't.
- Records go wrong in four ways: sent but unreadable, read but not scaled, never metered, and never delivered.
- Each of the four has evidence of its own, so check a hop before you change anything on it.
- Compare two counts of the same traffic, such as two collectors, or a collector and the interface counters. One number alone can't show that it's wrong.
- Fix the hop that was wrong. A change that goes around it leaves the fault in place.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hop | One stage a record goes through, with its own evidence | Follow the record one hop at a time |
| Interface counters | The router's own count of the packets on a link | Follow the record one hop at a time |
| Exporter statistics | What the exporter says it has metered and sent | Follow the record one hop at a time |
| Set ID | The number that says what a set in an IPFIX message holds | Four ways records go wrong |
| Sent but unreadable | The messages arrive, but the collector can't decode their data | Four ways records go wrong |
| Read but not scaled | The collector doesn't apply a sampled exporter's announced rate | Four ways records go wrong |
| Never metered | The exporter never saw the packets | Four ways records go wrong |
| Never delivered | The records were sent but didn't reach the collector | Four ways records go wrong |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check flow-troubleshooting
```

## Security lens

- **A silent collector is a finding.** Records that stop arriving look like quiet links. Alert on a collector that stores nothing new for longer than its exporters' active timeout.
- **Sampling hides.** A sampled link's records are estimates, and even a good estimate can't see a single short connection. Know which links are sampled, at what rate, and how each report turns samples back into totals, before you trust a number from them.
- **Exporter settings are configuration.** How an exporter is started decides what the records can ever show. Review it like a firewall rule: traffic it leaves out is traffic nobody will see in an investigation.

## Further consideration

1. After Ticket 1, how would you notice the same symptom within minutes next time, and what would you change so a collector restart never costs you records?
2. In Ticket 2, the counts disagreed by a round factor. Which faults give a round factor like that, and which wouldn't?
3. In Ticket 3, one direction of every conversation was missing. Which places between the packets and the report can lose one direction, and how would you tell them apart?

## Reference

- [RFC 7011, IPFIX](https://www.rfc-editor.org/rfc/rfc7011.html): §2, what a flow is; §3.3.2, set IDs; §8, template management; §9, the collecting process (Concepts, Part 1).
- [softflowd 1.1.0 manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8): its command line, every part of it (Parts 2 and 3).
- [softflowctl(8), softflowd 1.1.0](https://raw.githubusercontent.com/irino/softflowd/softflowd-v1.1.0/softflowctl.8): its commands (Part 1).
- [softflowd 1.1.0, ipfix.c](https://raw.githubusercontent.com/irino/softflowd/softflowd-v1.1.0/ipfix.c): how softflowd builds and sends its messages (Part 1).
- [pmacct 1.7.8, configuration keys](https://github.com/pmacct/pmacct/blob/1.7.8/CONFIG-KEYS): nfacctd's configuration keys (Part 2).
- [nfcapd(1), nfdump 1.7.10](https://github.com/phaag/nfdump/blob/v1.7.10/man/nfcapd.1): `-R`, `-A`, `-4` and `-s` (Parts 1 and 2).
