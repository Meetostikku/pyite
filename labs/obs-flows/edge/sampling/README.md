# Sampling: 1 packet in 10, and what it gets right

## Introduction

**Recap.** An exporter that meters every packet pays for each packet in time and for each flow in memory. Sampling meters only some of them and lets the collector scale the counts back up. `flow-primer` shows sFlow, which samples one packet in N by design, and `flow-reading-ipfix` tells how the Internet Engineering Task Force wrote sampling down for IP Flow Information Export (IPFIX) in the Packet Sampling (PSAMP) Requests for Comments (RFCs), and how packet sampling differs from flow selection.

**The problem: why sample, and why a fixed pattern is a risk.** The Packet Sampling (PSAMP) framework asks that selectors be "simple enough to be implemented ubiquitously at maximal line rate" ([RFC 5474](https://www.rfc-editor.org/rfc/rfc5474.html) §4.1). A fixed pattern is what RFC 5475 calls systematic sampling, and it warns that systematic sampling "always involves the risk of biasing the results" when the traffic has a pattern of its own that lines up with the sampler's ([RFC 5475](https://www.rfc-editor.org/rfc/rfc5475.html) §5.1). Random sampling, it says, can give unbiased estimates, at the cost of generating random numbers (§5.2).

**Where it's used today.** sFlow, built into switches and routers from many vendors ([sFlow.org, network equipment](https://sflow.org/products/network.php)), works this way all the time: its agent copies the headers of one packet in N and keeps no flow cache ([sFlow version 5](https://sflow.org/sflow_version_5.txt) §3.1).

**Where this lab fits.** The third of four steps in the `flow-edge` series, after `flow-edge-export` and `flow-edge-timeouts`, and before `flow-edge-analysis`. Here the exporter samples, and you measure what the estimate gets right.

## Before you start

- `flow-edge-timeouts`: softflowd's timeouts, and reading a record's times with nfdump. This step starts where it ended.
- `flow-reading-ipfix`: packet sampling against flow selection, and the options record that announces a sampling rate.

## Scenario

The site's link to `isp2` is about to be upgraded, and the team wants flow records from it too. On a fast link, metering every packet costs the exporter time per packet and memory per flow. An exporter can **sample** instead: meter one packet in N, and let the collector scale up. Before trusting sampled numbers, you want to know what they get right. Your job: export from `edge`'s eth4 at 1 in 10, send traffic whose true size you know, and compare.

| Node | Role in this step |
|---|---|
| edge | a second softflowd, on eth4 (the link to `isp2`), sampling 1 packet in 10 |
| cli2 | sends a mix of flows of known size to 198.51.100.1, a host in `isp2`'s network |
| collector | nfcapd stores the records; nfdump scales and reads them |

`cli2`'s traffic to 198.51.100.0/24 leaves `edge` on eth4, because `edge` learns that prefix from `isp2` over the Border Gateway Protocol (BGP). The exporter on eth3 from the last two steps keeps running and doesn't see this traffic.

## Concepts for this lab

**Systematic count-based sampling.** softflowd's `-s 10` takes one packet, skips the next 9, takes one, and so on, across every packet on the interface, whatever flow it belongs to ([softflowd manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8)). Request for Comments (RFC) [5475](https://www.rfc-editor.org/rfc/rfc5475.html) calls this **systematic count-based** sampling: a fixed pattern, not random.

Only the packets taken reach the flow cache; a flow none of whose packets was taken never has a record at all.

**Telling the collector.** An IP Flow Information Export (IPFIX) exporter that samples says so in an **options record**: a record about the exporter itself, not about a flow. softflowd's carries `samplingPacketInterval` 1 and `samplingPacketSpace` 9, "take 1, skip 9", as `flow-reading-ipfix` showed. nfcapd reads it, and nfdump multiplies every count from that exporter by 10: in this lab's runs every sampled count came out a multiple of 10. The numbers you read are estimates already.

**What to expect.** A flow of P packets gives about P/10 samples. Scaled back up, a large flow's estimate is close, because a few samples more or less hardly matter against thousands. A flow of 5 packets gives 0 or 1 samples, so its estimate is 0 or 10: always wrong, either nothing or twice the truth. Added up over many small flows, though, the misses and the doubles balance. This step measures all three.

## Part 1 — A sampling exporter on eth4

A second softflowd needs its own process ID file and control socket, so the two don't step on each other.

**Task 1.** On `edge`:

```bash on:edge
softflowd -i eth4 -n 192.168.50.10:4739 -v 10 -s 10 \
  -t maxlife=60 -t udp=10 -t expint=5 -p /run/softflowd-eth4.pid -c /run/softflowd-eth4.ctl
pgrep -af softflowd
```

| Option | Meaning |
|---|---|
| `-i eth4` | the link to `isp2` |
| `-s 10` | sample: meter 1 packet in 10 |
| `-t udp=10` | end a quiet User Datagram Protocol (UDP) flow after 10 seconds, so this step's records come quickly |
| `-p /run/softflowd-eth4.pid`, `-c /run/softflowd-eth4.ctl` | this exporter's own files; the eth3 one keeps `-eth3` |

Both exporters send to the same collector on the same port. Each IPFIX message's header carries an Observation Domain ID ([RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html) §3.1), and nfcapd keeps track of each exporter it hears from; nfdump adds all their records together unless you filter.

```show
title: "cli2's traffic on edge's link to isp2"
text: "During Task 2, every packet of cli2's mix crosses this link. softflowd on eth4 meters one in ten of them."
live:
  link: edge:eth4
  filter: udp and host 198.51.100.1
  label: the mix
  color: "#e8590c"
simulate:
  - caption: "cli2's mix goes out through edge to 198.51.100.1, isp2's loopback: every packet crosses edge's eth4."
    send:
      - {path: [cli2, edge, isp2], label: packet 1, color: "#e8590c"}
      - {path: [cli2, edge, isp2], label: packet 2, color: "#868e96", at: 0.4}
      - {path: [cli2, edge, isp2], label: packet 3, color: "#868e96", at: 0.8}
  - caption: "The second softflowd, on eth4 with -s 10, keeps one count for the whole interface: it takes one packet and skips the next nine, whatever flow they belong to."
    ports: {edge:eth4: {text: "-s 10: 1 in 10", tone: info}}
  - caption: "Only the sampled packets reach its flow cache. Both exporters' records go to the same collector and port; each IPFIX header carries an Observation Domain ID."
    send:
      - {path: [edge, core, collector], label: IPFIX (eth3), color: "#1c7ed6"}
      - {path: [edge, core, collector], label: IPFIX (eth4), color: "#e8590c", at: 0.6}
```

```quiz
question: "softflowd on eth4 runs with `-s 10`, and two flows' packets cross the link interleaved. Which packets reach the flow cache?"
choices:
  - text: "Every tenth packet on the interface, whichever flow it belongs to"
    correct: true
    why: "Systematic count-based sampling takes one packet and skips the next 9, across all the interface's packets. A flow gets as many samples as its packets happen to fall on."
  - text: "One in ten of each flow's packets, counted flow by flow"
    why: "softflowd keeps one count for the whole interface, not one per flow, so a flow of 5 packets may get one sample or none."
  - text: "Every packet of one flow in ten"
    why: "That is flow selection, a different technique, which `flow-reading-ipfix` sets against packet sampling. `-s` samples packets."
```

## Part 2 — Flows of known size

`flowgen` on `cli2` sends UDP flows with exact packet counts. Its `--mix` sends 200 small flows of 5 packets each, to ports 10000 to 10199, then 4 large flows of 20,000 packets each, to ports 9001 to 9004, all of 200-byte packets:

**Task 2.** On `cli2`, send the mix. It takes about 45 seconds:

```bash on:cli2
flowgen --mix 198.51.100.1
```

```text
sent 200 flows of 5 packets (ports 10000-10199) and 4 flows of 20000 packets (ports 9001-9004), 81000 packets, 18468000 bytes at the IP layer, to 198.51.100.1
```

Nothing listens on those ports at 198.51.100.1, so `isp2` answers with Internet Control Message Protocol (ICMP) "port unreachable" messages. They are flows of their own, the other way, and don't change the counts here.

Give the last records half a minute, then on `collector`, the large flows, added up by destination port:

```bash on:collector
nfdump -R /var/lib/flows -N -q -A dstport -o 'fmt:%dp %pkt %byt %fl' 'src ip 192.168.12.10 and proto udp and dst port >= 9001 and dst port <= 9004'
```

```text
  9001    19990  4557720     1
  9002    20000  4560000     1
  9003    20020  4564560     1
  9004    19580  4464240     1
```

Each was 20,000 packets and 4,560,000 bytes (20,000 × 228). The estimates are 19,580 to 20,020 packets: within 2.1% for all four, and one exactly right. Every number is a multiple of 10, because each is a count of samples times 10.

Now the small flows:

```bash on:collector
nfdump -R /var/lib/flows -N -q -A dstport -o 'fmt:%dp %pkt' 'src ip 192.168.12.10 and proto udp and dst port >= 10000 and dst port <= 10199' | head -5
nfdump -R /var/lib/flows -N -q -A dstport -o 'fmt:%dp %pkt' 'src ip 192.168.12.10 and proto udp and dst port >= 10000 and dst port <= 10199' | awk '{n++; t+=$2} END {print n, "small flows with a record,", t, "packets in all"}'
```

```text
 10000       10
 10001       10
 10002       10
 10004       10
 10006       10
101 small flows with a record, 1010 packets in all
```

Every small flow is wrong. 101 of the 200 have a record, each estimated at 10 packets, twice the truth; the other 99, ports 10003 and 10005 among them, have no record at all: none of their packets was taken. But add them up: 1,010 estimated against 1,000 sent, 1% off.

```show
title: "Estimates against the truth"
text: "Step through Task 2's results: the large flows, one small flow, and the small flows added up."
simplifies: "Numbers from this lab's trial run; which small flows get a record changes from run to run."
scene: {type: table, from: "flow-edge-sampling trial: softflowd 1.1.0 -s 10, nfdump 1.7.3 (Dec 24)"}
tables:
  "packets: estimate and truth":
    columns: [flows, estimate, truth]
    rows:
      - ["port 9001", "19,990", "20,000"]
      - ["port 9004", "19,580", "20,000"]
      - ["port 10000", "10", "5"]
      - ["port 10003", "no record", "5"]
      - ["all 200 small", "1,010", "1,000"]
simulate:
  - caption: "A large flow gives about 2,000 samples. A few more or less hardly move the estimate: 19,990 for 20,000."
    mark: {"packets: estimate and truth": {"port 9001": {estimate: ok}}}
  - caption: "The worst of the four was 2.1% low. Close enough to rank talkers or to see a link fill up."
    mark: {"packets: estimate and truth": {"port 9004": {estimate: ok}}}
  - caption: "A flow of 5 packets gives one sample or none. With one, it's scaled up to 10: twice the truth."
    mark: {"packets: estimate and truth": {"port 10000": {estimate: warn}}}
  - caption: "With none, the flow never reaches the cache. As far as the collector knows, it never happened."
    mark: {"packets: estimate and truth": {"port 10003": {estimate: bad}}}
  - caption: "Added up, the doubles and the misses balance: 1,010 against 1,000. Sampling estimates totals well, and single small flows not at all."
    mark: {"packets: estimate and truth": {"all 200 small": {estimate: ok}}}
```

The exporter's own count shows the rate it worked at. On `edge`:

```bash on:edge
softflowctl -c /run/softflowd-eth4.ctl statistics | head -4
```

```text
softflowd[217]: Accumulated statistics since 2026-12-24T05:32:29 UTC:
Number of active flows: 0
Packets processed: 8068
Packets non-sampled: 72608
```

8,068 packets metered, 72,608 skipped: 80,676 in all, and 8,068 is one in ten of them. That's fewer than the 81,000 the mix sent: some packets never reached softflowd. The next lines of the same output count the packets libpcap and the interface dropped, the first place to look when an exporter's totals come out low.

```quiz
question: "With sampling at 1 in 10, a host makes a single short connection of 3 packets to an address it never talked to before. What will the collector most likely show?"
choices:
  - text: "No record at all: with 3 packets, it's more likely that none was taken than that one was"
    correct: true
    why: "Each packet has a 1-in-10 chance of being taken, so most 3-packet flows leave no record, and one that does is shown as 10 packets. Sampled records can't answer 'did this host ever connect?'"
  - text: "A record of 3 packets: the collector scales the count back exactly"
    why: "Scaling multiplies the samples taken by 10. A 3-packet flow comes out as 0 or 10 (or 20, rarely), never 3."
  - text: "A record of 30 packets"
    why: "That would need all 3 packets taken. The count is samples times 10, and a 3-packet flow rarely gives more than one sample."
```

```quiz
question: "softflowd on eth4 metered 8,068 packets and skipped 72,608, 80,676 in all, but the mix sent 81,000. Where do you look first?"
choices:
  - text: "At the next lines of `softflowctl statistics`: the packets libpcap and the interface dropped"
    correct: true
    why: "Packets that never reached softflowd are in neither count. The drop counters say whether the capture or the interface lost them."
  - text: "At the sampling rate: it drifted away from 1 in 10"
    why: "8,068 is one in ten of 80,676. The rate held; it's the packets reaching softflowd that came out short."
  - text: "At the collector: it lost some of the records"
    why: "These counts are softflowd's own, made before anything was exported. Records lost on the way couldn't change them."
```

## Part 3 — What sampled records are for

| Question | Sampled at 1 in 10 | Why |
|---|---|---|
| Which hosts use the most of the link? | answered well | large flows come out within a few percent |
| How much traffic went to `isp2` this hour? | answered well | totals balance over many flows |
| Did this host ever talk to that address? | can't say no | a small flow is missed more often than not |
| How many connections did a host open? | badly | small flows are missed or counted wrong |

The rule of thumb that follows: sampled flow records answer "how much" and "who most", over many packets, and can't be trusted for "whether" or "how many", flow by flow. A site that needs every connection, for security or for billing per connection, meters every packet on the links where that matters and samples only where the volume forces it.

Two things the collector must get right. It must apply the rate, as nfdump did here from softflowd's options record; a collector that never learns the rate shows the link ten times quieter than it is. And it must know which exporter sampled: here eth3's records are unsampled and eth4's are 1 in 10, both in the same files.

```show
title: "Sampled records: what to ask them"
text: "Step through the four questions and how far 1-in-10 sampling takes you with each."
simplifies: "Judgments from this step's two measurements: large flows within 2.1%, small-flow totals within 1%."
scene: {type: table, from: "flow-edge-sampling trial: softflowd 1.1.0 -s 10, nfdump 1.7.3 (Dec 24)"}
tables:
  "questions":
    columns: [question, answer]
    rows:
      - ["top talkers", "well"]
      - ["traffic per hour", "well"]
      - ["did host A connect?", "can't say no"]
      - ["connections per host", "badly"]
simulate:
  - caption: "Many packets per flow: the estimate settles close to the truth."
    mark: {"questions": {"top talkers": {answer: ok}, "traffic per hour": {answer: ok}}}
  - caption: "One flow of a few packets: most likely no record, and a record is a guess of 10."
    mark: {"questions": {"did host A connect?": {answer: bad}, "connections per host": {answer: warn}}}
```

```quiz
question: "A collector never learns eth4's sampling rate: it reads the data records, but not softflowd's options record. What does its report for the link show?"
choices:
  - text: "The link about ten times quieter than it is"
    correct: true
    why: "The records count only the packets taken, one in ten. Without the rate, nothing multiplies them by 10."
  - text: "The same totals, because the records carry the true counts"
    why: "softflowd meters only the sampled packets. The rate in the options record is what lets nfdump scale them up."
  - text: "No records at all, since data records can't be read without the rate"
    why: "Data records are read with their template. The rate is in a separate options record, about the exporter, so without it the counts are simply not scaled."
```

```quiz
question: "The security team wants an alert whenever a host on `cli2`'s LAN connects to an address it never used before, on the link to `isp2`. Which data can do that?"
choices:
  - text: "Records that meter every packet on that link, or another source such as a firewall's connection log"
    correct: true
    why: "Each connection must leave a record. At 1 in 10, a flow of a few packets leaves none more often than not."
  - text: "The 1-in-10 records, since nfdump scales them up"
    why: "Scaling fixes totals, not missing flows. In Task 2, 99 of the 200 small flows had no record at all."
  - text: "The 1-in-10 records, added up per hour"
    why: "The small flows' total came out within 1%, but a total can't say which single connection was missed."
```

## Summary

- You ran a second exporter that samples 1 packet in 10, sent it flows of known size, and compared the collector's estimates with the truth.
- Systematic count-based sampling takes one packet and skips a fixed number, across the whole interface, whatever flow each packet belongs to.
- The exporter announces its rate in an options record, and nfdump multiplies the counts by it, so the numbers you read are already estimates.
- Large flows give many samples and come out close: within 2.1% for the four flows of 20,000 packets.
- A flow of 5 packets comes out as nothing or as 10. Many small flows added up still come out close to the true total.
- A fixed pattern risks bias when the traffic has a pattern that lines up with it. Random sampling can give unbiased estimates.
- Use sampled records for how much and who most, never to prove that a connection didn't happen or to count connections.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Packet sampling | Metering only some of an interface's packets, to save the exporter work | Concepts for this lab |
| Systematic count-based sampling | A fixed pattern: take one packet, skip the next N − 1, and repeat | Concepts for this lab |
| Bias | An estimate that is off because the sampler's pattern lines up with one in the traffic | Concepts for this lab |
| Options record | A record about the exporter itself; here it carries the sampling rate | Concepts for this lab |
| Estimate | The samples taken, multiplied by the sampling rate | Concepts for this lab |
| Observation Domain ID | A number carried in each IPFIX message's header | Part 1 — A sampling exporter on eth4 |
| Non-sampled packets | The packets the exporter saw and skipped, counted in its statistics | Part 2 — Flows of known size |
| Top talkers | The hosts that use the most of a link, a question sampled records answer well | Part 3 — What sampled records are for |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check flow-edge-sampling
```

## Security lens

- **What sampling hides:** a scan or a single short connection to a bad address may leave no record at all. Don't build detections that need to see every connection on sampled data.
- **What an attacker could do:** keep each connection small. Many tiny flows are mostly missed one by one, though their total still shows up as traffic.
- **How you'd use this:** sample on the busiest links for capacity and top-talker reports; meter every packet, or use another source such as a firewall's connection log, where you need each connection.

## Further consideration

1. 101 of the 200 small flows had a record, though each had only a 1-in-10 chance per packet. With systematic sampling across all the interface's packets, why might a flow of 5 packets sent 1 millisecond apart be taken more often than random sampling would suggest?
2. At 1 in 1,000, roughly how many packets does a flow need before you'd trust its estimate to within a few percent?
3. Both exporters send to the same collector. How would you make sure a report adds eth3's unsampled records and eth4's sampled ones correctly?

## Reference

- [RFC 5475](https://www.rfc-editor.org/rfc/rfc5475.html): packet selection techniques, systematic count-based sampling and its risk of bias (§5.1), random sampling (§5.2) (Concepts, Introduction).
- [RFC 5474](https://www.rfc-editor.org/rfc/rfc5474.html): the PSAMP framework, its requirement that selectors run at line rate (§4.1, Introduction).
- [RFC 5476](https://www.rfc-editor.org/rfc/rfc5476.html): Packet Sampling (PSAMP) and reporting the selector in options records (Concepts).
- [sFlow version 5](https://sflow.org/sflow_version_5.txt): packet sampling with no flow cache (§3.1, Introduction).
- [sFlow.org, network equipment](https://sflow.org/products/network.php): the devices listed as able to export sFlow (Introduction).
- [softflowd 1.1.0 manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8): `-s`, and `softflowctl statistics` (Parts 1 and 2).
- [nfdump](https://github.com/phaag/nfdump): nfdump and its `-A` aggregation (Part 2).
