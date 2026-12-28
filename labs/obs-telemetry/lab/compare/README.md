# One link's counter three ways: SNMP, an exporter and gNMI

## Before you start

- `tel-lab-pipeline`: gnmic, a client for the gRPC Network Management Interface (gNMI), as a collector with a Prometheus output, and r1's exporters scraped beside it. This lab starts with that pipeline in place.
- `snmp-primer` and `snmp-scale-wrap`: the Simple Network Management Protocol (SNMP), the Interfaces MIB (IF-MIB) and its 64-bit `ifHCInOctets`, and turning two polls of a counter into a rate.
- `tel-primer`, *Cadence against cardinality* and *Streaming push against scraped pull*: a faster sample interval adds samples, not series, and a scraped router is only read when Prometheus asks.

## Scenario

A customer behind `srl1` complains that their transfers to `srv1` stall in short bursts, and the dashboards show nothing. Three tools in the network can count the bytes on the `srl1`–`r1` link, the link every customer packet crosses: SNMP on `r1`, `r1`'s node_exporter, and gNMI from `srl1`. Your job: put all three in Prometheus, send a burst of known size and length, and find out which tools can see it.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| cli1 | a customer's host, iperf3 client | | eth1 192.168.1.10/24 → srl1 |
| srl1 | SR Linux, autonomous system (AS) 65001, a gNMI target | 10.255.0.1 | e1-1 192.168.1.1/24 → cli1, e1-2 10.0.1.0/31 → r1, e1-3 172.16.1.1/24 → collector |
| r1 | FRRouting (FRR), AS 65000, node_exporter, frr_exporter and snmpd | 10.255.0.3 | eth1 10.0.1.1/31 → srl1, eth2 10.0.2.0/31 → srl2, eth3 172.16.3.1/24 → collector |
| srl2 | SR Linux, AS 65002, a gNMI target | 10.255.0.2 | e1-1 10.0.2.1/31 → r1, e1-2 192.168.2.1/24 → srv1, e1-3 172.16.2.1/24 → collector |
| srv1 | a server, iperf3 server | | eth1 192.168.2.10/24 → srl2 |
| collector | gnmic, Prometheus, Alertmanager, Grafana, snmp_exporter | | eth1 172.16.1.10/24 → srl1, eth2 172.16.2.10/24 → srl2, eth3 172.16.3.10/24 → r1 |

The same bytes cross `srl1`'s ethernet-1/2 outbound and `r1`'s eth1 inbound: one link, two ends. On `r1`, SNMP and node_exporter both read the Linux kernel's counter for eth1; gNMI reads `srl1`'s counter for its end.

## Concepts for this lab

**A rate is two values and the time between them.** None of the three tools sends a rate. Each sends a counter, the bytes since the interface came up, and a rate is worked out afterwards: the difference between two values over the time between them. So a rate is always an average over the interval between two values. A 10-second burst inside a 30-second interval comes out a third as big, spread over 30 seconds. The burst is still in the byte count; the interval decides whether the rate can show it.

**Why routers send counters, and why they're 64 bits.** A counter that only grows is what lets a slow poller still get every byte: miss a reading, and the next one still holds the total. That only works as long as the counter doesn't **wrap** (pass its highest value and start again from zero) between two readings, and the Interfaces Group Management Information Base (MIB), Request for Comments (RFC) 2863, explains why the 32-bit ones stopped being enough. At 1 gigabit per second (Gbit/s), back-to-back full-size packets can wrap a 32-bit octet counter in 34 seconds, and requiring polls fast enough never to miss a wrap was becoming a problem.

The authors rejected scaling the counter, say counting in 1,024-byte blocks, because on a quiet interface the count would tick so rarely that traffic would look bursty and mislead. They added 64-bit "high capacity" counters instead, required for octets above 20 million bits per second and for packets too from 650 million ([RFC 2863 §3.1.6](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.6)).

**Three cadences.**

| Pipeline | Who decides when a value is read | This lab |
|---|---|---|
| SNMP through snmp_exporter | Prometheus's scrape interval: at each scrape, snmp_exporter walks the agent and answers | 30 s |
| node_exporter on `r1` | Prometheus's scrape interval: each scrape reads the kernel's counters | 15 s (from `tel-lab-pipeline`) |
| gNMI from `srl1` | the subscription's sample interval: the router sends on its own clock | 1 s, and a lever in Runs |

**snmp_exporter.** Prometheus can't speak SNMP. snmp_exporter (0.26.0 here) sits between them: Prometheus asks it over the Hypertext Transfer Protocol (HTTP) for `/snmp?target=172.16.3.1&module=if_mib&auth=lab_ro`, and at that moment snmp_exporter walks the target with SNMP and turns what it gets into Prometheus metrics. The **module** says which objects to walk (`if_mib`, IF-MIB's interface tables, comes with it); the **auth** says how to log in, here SNMP version 2c with the community `lab-ro` ([snmp_exporter](https://github.com/prometheus/snmp_exporter)). Nothing is polled between scrapes.

**The router's timestamps.** gnmic's Prometheus output keeps only the newest value of each series, and by default hands it to Prometheus without a timestamp, so Prometheus stamps it with its own scrape time.

With `export-timestamps: true`, each value carries the time the router put on it ([gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/)). Without it, a rate is worked out against Prometheus's scrape times, not the times the router counted the bytes: any delay between the two (gnmic's, the network's, the scrape's) moves bytes from one interval into the next. In this lab's dispatch capture (the recorded output of a test run), a 5-second sample with timestamps off gave a peak of 21.1 megabits per second (Mbit/s) over 5.0 s, against 21.3 with them on: on one quiet lab host, the delays were small.

The scraped exporters have no such option: their pages carry no timestamps.

## Part 1 — SNMP, every 30 seconds

`r1` runs net-snmp's `snmpd`, which answers the community `lab-ro` from the collector's address only.

**Task 1.** Start snmp_exporter and have Prometheus scrape it for `r1` every 30 seconds:

```bash on:collector
svc start snmp_exporter
curl -s '127.0.0.1:9116/snmp?module=if_mib&auth=lab_ro&target=172.16.3.1' | grep '^ifHCInOctets'
cat > /etc/prometheus/scrape.d/snmp.yml <<'YML'
scrape_configs:
  - job_name: r1-snmp
    scrape_interval: 30s
    metrics_path: /snmp
    params: {module: [if_mib], auth: [lab_ro], target: ["172.16.3.1"]}
    static_configs: [{targets: ["127.0.0.1:9116"], labels: {source: r1}}]
YML
prom-reload
```

```text
ifHCInOctets{ifAlias="",ifDescr="eth0",ifIndex="588",ifName="eth0"} 18630
ifHCInOctets{ifAlias="",ifDescr="eth1",ifIndex="597",ifName="eth1"} 20044
ifHCInOctets{ifAlias="",ifDescr="eth2",ifIndex="601",ifName="eth2"} 20242
ifHCInOctets{ifAlias="",ifDescr="eth3",ifIndex="606",ifName="eth3"} 29003
ifHCInOctets{ifAlias="",ifDescr="lo",ifIndex="1",ifName="lo"} 528
```

| In the scrape job | Meaning |
|---|---|
| `metrics_path: /snmp` | snmp_exporter's page for SNMP targets, not its own `/metrics` |
| `params` | added to the request: which module, which auth, which device |
| `targets: ["127.0.0.1:9116"]` | Prometheus talks to snmp_exporter; snmp_exporter talks to `r1` |
| `scrape_interval: 30s` | how often the walk happens at all |

snmp_exporter's `if_mib` module names each interface with `ifName` from the same walk, so a query can say `ifName="eth1"` instead of an `ifIndex` that may change when the router restarts (`snmp-scale-wrap`). The ifIndex values above, 588 to 606, are from this lab's dispatch capture; yours will differ.

In that capture, one scrape returned 192 samples, and over 10 minutes a scrape took between 17 and 366 milliseconds.

```show
title: One SNMP scrape, two protocols
text: "After Task 1: every 30 seconds, snmp_exporter on the collector walks r1's IF-MIB. The SNMP requests and responses cross r1's telemetry link; Prometheus's own request to snmp_exporter stays inside the collector."
live:
  link: collector:eth3
  filter: udp port 161
  label: SNMP
  color: "#2b8a3e"
```

```quiz
question: "r1 restarts, and its interfaces come back with new ifIndex values. Which query still follows r1's eth1?"
choices:
  - text: "One on ifName=\"eth1\""
    correct: true
    why: "snmp_exporter's if_mib module labels each interface with ifName from the same walk, so the label follows the interface whatever index it gets."
  - text: "One on ifIndex=\"597\", the index in the capture"
    why: "An ifIndex can change when the router restarts, and in this lab the indexes differ from one deploy to the next. 597 may then be nothing, or another interface."
  - text: "Either: ifIndex and ifName always change together"
    why: "ifName comes from the interface's own name, eth1, which stays. The index is only a number the agent hands out."
```

## Part 2 — A one-second pipeline

`tel-lab-pipeline`'s collector samples every 10 seconds. For this question, run a second collector for the one link, every second.

**Task 2.** On `collector`:

```bash on:collector
cat > /etc/gnmic/fast.yaml <<'YML'
username: admin
password: NokiaSrl1!
skip-verify: true
encoding: json_ietf
targets:
  srl1: {address: "172.16.1.1:57400"}
subscriptions:
  link:
    paths:
      - "/interface[name=ethernet-1/2]/statistics/out-octets"
      - "/interface[name=ethernet-1/2]/statistics/in-octets"
    stream-mode: sample
    sample-interval: 1s
outputs:
  prom:
    type: prometheus
    listen: 127.0.0.1:9805
    metric-prefix: gnmic
    export-timestamps: true
    event-processors: [short-names]
processors:
  short-names:
    event-strings:
      value-names: [".*"]
      transforms:
        - path-base:
            apply-on: name
YML
gnmic-ctl start fast
cat > /etc/prometheus/scrape.d/gnmic-fast.yml <<'YML'
scrape_configs:
  - job_name: gnmic-fast
    scrape_interval: 1s
    static_configs: [{targets: ["127.0.0.1:9805"]}]
YML
prom-reload
sleep 15
curl -s 127.0.0.1:9805/metrics | grep -v '^#'
```

```text
gnmic_in_octets{interface_name="ethernet-1/2",source="srl1",subscription_name="link"} 37348 1798180910693
gnmic_out_octets{interface_name="ethernet-1/2",source="srl1",subscription_name="link"} 33323 1798180910693
```

The number after the value is the exposition format's optional timestamp, in milliseconds since 1970 ([Prometheus exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/)): `srl1`'s own time for that sample. Prometheus stores it as the sample's time instead of its scrape time. This collector has its own port (9805) and its own Prometheus job, so its numbers can't be mixed up with the pipeline's.

```show
title: A sample every second
text: "After Task 2: the fast collector's updates from srl1, one a second, beside the pipeline's every 10 seconds, on the same telemetry link."
live:
  link: collector:eth1
  filter: tcp port 57400
  label: gNMI
  color: "#1c7ed6"
```

## Part 3 — One burst, three answers

**Task 3.** On `cli1`, send 20 Mbit/s to `srv1` for 10 seconds:

```bash on:cli1
iperf3 -c 192.168.2.10 -b 20M -t 10
```

Wait about 40 seconds, so SNMP's next scrape after the burst has happened, then on `collector`:

```bash on:collector
peaks 3
```

`peaks` is this lab's helper: for each pipeline, it reads the values Prometheus stored for the link in the last 3 minutes and prints the highest rate between two of them (a value repeated by a faster scrape doesn't count as new). From this lab's dispatch capture (Dec 24, 2026, run 20261224-222905):

```text
SNMP (snmp_exporter)     6 values, peak    5.6 Mbit/s over 30.0 s
node_exporter on r1     12 values, peak   11.6 Mbit/s over 15.0 s
gNMI from srl1          76 values, peak   21.9 Mbit/s over  1.0 s
{"snmp": 5.6, "node": 11.6, "gnmi": 21.9}
```

iperf3 reported 23.9 MBytes at 20.0 Mbit/s at the receiver for those 10 seconds (`0.00-10.00 sec`). Read the three against it:

- **SNMP, 5.6 Mbit/s over 30 s.** 20 Mbit/s for 10 s spread evenly over 30 s would be about 6.7; 5.6 means this burst fell across two 30-second intervals, most of it in one. SNMP can only say "part of the link was used, sometime in those 30 seconds". The four later bursts in the same capture each gave 7.0.
- **node_exporter, 11.6 over 15 s.** The burst fell across two 15-second intervals, so neither holds all of it. That's luck of timing: the five bursts in the capture gave 11.6, 14.0, 9.7, 13.7 and 11.9.
- **gNMI, 21.9 over 1 s.** A little above iperf3's 20 Mbit/s, for one second: iperf3 sends in bursts within each second, and a one-second sample sees them. In the capture, 11 one-second rates were above 1 Mbit/s: the lowest 2.2 (the burst's edge), the highest 21.9, 19.1 on average.

All three agree on the bytes: over the 3 minutes, `r1`'s eth1 counted 26,194,298 by SNMP and 26,194,430 by node_exporter, and `srl1`'s ethernet-1/2 counted 26,264,522 by gNMI, within 0.3% of each other. What differs is only how the bytes are cut into intervals.

```show
title: "The same 10-second burst, three ways"
text: "Step through each pipeline's answer for one 10-second burst of 20 Mbit/s, from this lab's dispatch capture."
simplifies: "Peaks from one burst; the node_exporter peak changed from burst to burst with where it fell between two scrapes."
scene: {type: table, from: "tel-lab-compare dispatch capture 20261224-222905 (Windows), Dec 24"}
tables:
  "peak rate for the burst":
    columns: [pipeline, interval, peak]
    rows:
      - ["iperf3 on cli1", "10 s", "20.0 Mbit/s"]
      - ["SNMP, snmp_exporter", "30 s", "5.6 Mbit/s"]
      - ["node_exporter on r1", "15 s", "11.6 Mbit/s"]
      - ["gNMI from srl1", "1 s", "21.9 Mbit/s"]
simulate:
  - caption: "The truth: 20 Mbit/s for 10 seconds, 23.9 MBytes by iperf3's count."
    mark: {"peak rate for the burst": {"iperf3 on cli1": {peak: info}}}
  - caption: "SNMP: 30-second intervals hold the burst, so its rate is under a third of it. The burst is there; its shape isn't."
    mark: {"peak rate for the burst": {"SNMP, snmp_exporter": {peak: bad}}}
  - caption: "node_exporter: the burst fell across two 15-second intervals. Another burst gave 14.0."
    mark: {"peak rate for the burst": {"node_exporter on r1": {peak: warn}}}
  - caption: "gNMI every second: the burst is visible second by second, iperf3's own unevenness included."
    mark: {"peak rate for the burst": {"gNMI from srl1": {peak: ok}}}
```

```quiz
question: "SNMP showed a peak of 5.6 Mbit/s for a burst iperf3 sent at 20 Mbit/s. Where are the missing bytes?"
choices:
  - text: "In the counter: the 30-second intervals averaged them over the quiet seconds around the burst"
    correct: true
    why: "Over the 3 minutes, SNMP counted 26,194,298 bytes on r1's eth1, within 0.3% of the other two. A rate is bytes over time, and the burst was only 10 of an interval's 30 seconds, split across two intervals."
  - text: "SNMP lost them: its polls drop under load"
    why: "A lost poll would leave a gap, not a smaller rate. The byte counts agree, so nothing was lost."
  - text: "On srl1: gNMI counts srl1's end of the link, SNMP r1's"
    why: "Both ends saw the same bytes, within 0.3%. The difference in the peak comes from the interval, not from which end counted."
```

## Part 4 — The lever: the sample interval

Push alone doesn't make the burst visible; the cadence does. Open the **Runs** tab. Each run sets the fast collector's sample interval, sends the same 10-second, 20 Mbit/s burst at 5 seconds, and reads the peaks at the end. Run it at 1 s and pin it, then at 5, 10 and 30 seconds.

In this lab's dispatch capture, gNMI's peak was 21.9 Mbit/s at 1 s, 21.3 at 5 s, 14.4 at 10 s and 7.0 at 30 s. At 30 s it fell to SNMP's level, 7.0 in the same run: same counter, same arithmetic, same interval.

Faster sampling costs: every sample is a message on the telemetry link and a value in Prometheus. 1 s against 30 s is 30 times the samples for this one counter.

```show
title: "The peak against the sample interval"
text: "The same 10-second burst of 20 Mbit/s, sampled at four intervals, from this lab's dispatch capture. Your Runs tab measures your own."
simplifies: "One burst per interval; iperf3 sent 23.9 MBytes each time, and SNMP counted 26.19 million bytes on r1's eth1 over 3 minutes each time."
scene: {type: table, from: "tel-lab-compare dispatch capture 20261224-222905 (Windows), Dec 24"}
tables:
  "gNMI peak":
    columns: [sample interval, peak, SNMP same run]
    rows:
      - ["1 s", "21.9 Mbit/s", "5.6 Mbit/s"]
      - ["5 s", "21.3 Mbit/s", "7.0 Mbit/s"]
      - ["10 s", "14.4 Mbit/s", "7.0 Mbit/s"]
      - ["30 s", "7.0 Mbit/s", "7.0 Mbit/s"]
simulate:
  - caption: "1 s: shorter than the burst, so the burst's own shape shows, iperf3's unevenness too."
    mark: {"gNMI peak": {"1 s": {peak: ok}}}
  - caption: "5 s: two intervals cover the burst; the peak is the burst's average rate."
    mark: {"gNMI peak": {"5 s": {peak: info}}}
  - caption: "10 s: the burst shares an interval with quiet seconds, and the peak falls toward what SNMP sees."
    mark: {"gNMI peak": {"10 s": {peak: warn}}}
  - caption: "30 s: the same interval as SNMP, and the same answer."
    mark: {"gNMI peak": {"30 s": {peak: bad}}}
```

```quiz
question: "You sample at 1 s, but Prometheus scrapes gnmic's output every 15 s, and export-timestamps is off. How many of each 15 seconds' values does Prometheus store, and with whose time?"
choices:
  - text: "One, the newest, stamped with Prometheus's scrape time"
    correct: true
    why: "gnmic's Prometheus output keeps only the newest value of each series. A scrape reads one value per series, and without export-timestamps Prometheus uses its own time."
  - text: "Fifteen, each with srl1's time"
    why: "The output isn't a queue: each new sample replaces the last one, so fourteen are gone before the scrape. With export-timestamps on, the one Prometheus gets carries srl1's time, but it's still one."
  - text: "Fifteen, stamped with the scrape time"
    why: "The output keeps one value per series between scrapes, not a history."
```

## Part 5 — What a fast pull costs

On `r1`, every scrape is work: frr_exporter opens each FRR daemon's socket and asks for its state, whether anything changed or not. To see it, add a job that scrapes frr_exporter every second, beside the 15-second one.

**Task 4.** On `collector`:

```bash on:collector
cat > /etc/prometheus/scrape.d/r1-frr-1s.yml <<'YML'
scrape_configs:
  - job_name: r1-frr-1s
    scrape_interval: 1s
    scrape_timeout: 1s
    static_configs: [{targets: ["172.16.3.1:9342"], labels: {source: r1}}]
YML
prom-reload
sleep 65
prom 'avg_over_time(scrape_duration_seconds{job=~"r1-frr.*"}[1m])'
prom 'max_over_time(frr_scrape_duration_seconds{job="r1-frr-1s"}[1m])'
prom 'rate(process_cpu_seconds_total{job="r1-frr-1s"}[1m])'
```

`scrape_timeout` can't be longer than the interval, and its default is 10 s, so a 1-second job needs it set ([Prometheus configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/)). `frr_scrape_duration_seconds` is frr_exporter's own measure of each collector, and `process_cpu_seconds_total` is its own processor time, which both jobs share.

In this lab's dispatch capture (run 20261224-222905), one exporter on `r1` with two Border Gateway Protocol (BGP) peers, scraped for a minute at each interval:

| Scrape interval | Scrapes | Average scrape | Longest | frr_exporter's processor ticks |
|---|---|---|---|---|
| 15 s | 4 | 6.27 ms | 8.85 ms | 6 |
| 5 s | 12 | 16.55 ms | 52.39 ms | 20 |
| 1 s | 60 | 6.64 ms | 18.21 ms | 80 |

Average and longest are from `avg_over_time` and `max_over_time` of `scrape_duration_seconds`, rounded to two places. Ticks are user plus system time from frr_exporter's `/proc/<pid>/stat`, a little over a minute each, in the kernel's clock ticks.

Every scrape answered (`min_over_time(up)` stayed 1), so FRR keeps up with a 1-second scrape at this size. Before the 1-second minute, `rate(process_cpu_seconds_total{job="r1-frr-1s"}[1m])` read 0.00695: about 0.7% of one processor.

What grows with the router is the work per scrape: the BGP collector asks bgpd about every peer, and the README warns that counting advertised prefixes, off by default, runs one command per peer, one after another ([frr_exporter](https://github.com/tynany/frr_exporter)).

```show
title: "A fast scrape, and what it costs r1"
text: "frr_exporter scraped for a minute at each interval, from this lab's dispatch capture."
simplifies: "One small router with two BGP peers; a router with hundreds of peers does more work per scrape."
scene: {type: table, from: "tel-lab-compare dispatch capture 20261224-222905 (Windows), Dec 24"}
tables:
  "one minute of scrapes":
    columns: [interval, scrapes, avg scrape, exporter ticks]
    rows:
      - ["15 s", "4", "6.27 ms", "6"]
      - ["5 s", "12", "16.55 ms", "20"]
      - ["1 s", "60", "6.64 ms", "80"]
simulate:
  - caption: "15 times the scrapes, about 13 times the exporter's processor ticks: the cost grows with the scrape rate, nearly one for one."
    mark: {"one minute of scrapes": {"1 s": {"exporter ticks": warn}}}
  - caption: "Every one of the 60 scrapes answered: up stayed 1 all minute. At this size, FRR keeps up."
    mark: {"one minute of scrapes": {"1 s": {scrapes: ok}}}
```

```quiz
question: "A team wants to scrape frr_exporter every second on 200 routers, each with hundreds of BGP peers. What does this lab's measurement say about the cost?"
choices:
  - text: "It grows with the scrape rate and with the work per scrape, and the work per scrape grows with the peers"
    correct: true
    why: "Here 15 times the scrapes cost about 13 times the exporter's processor ticks. Each scrape asks bgpd about every peer, so a router with hundreds of peers does more per scrape, 60 times a minute."
  - text: "Nothing that matters: the 1-second scrape took 6.64 ms on average"
    why: "That was one router with two peers. The ticks still grew nearly one for one with the scrape rate, and the work per scrape grows with the router."
  - text: "It stays the same, because the exporter caches answers between scrapes"
    why: "frr_exporter reads each daemon's socket at every scrape; nothing in this lab is cached. That's why the ticks grew with the scrapes."
```

## Implementation notes

- **srl1's own time on each sample.** The fast collector sets `export-timestamps: true`, so gnmic's page carries srl1's timestamp after each value (Part 2), and Prometheus stores that as the sample's time instead of its scrape time ([gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/), [exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/)). In this lab's dispatch capture, a 5-second sample gave 21.1 Mbit/s with the timestamps off and 21.3 with them on.
- **One value per series between scrapes.** gnmic's output keeps only the newest value, so a 1-second sample needs a 1-second scrape: that's why `gnmic-fast` is scraped every second. Scraped every 15 seconds, it would store one sample in fifteen.
- **Two ends of one link.** gNMI counts srl1's ethernet-1/2; SNMP and node_exporter count r1's eth1, both from the Linux kernel's counter. The ends agreed within 0.3% in the capture (Part 3).
- **On FRR.** `tel-compare-frr` has no gNMI: its fast pipeline is a 1-second scrape of node_exporter, cut down with `collect[]`, and every sample carries Prometheus's scrape time.

## Summary

- None of the three tools sends a rate. Each sends a counter, and a rate is always an average over the interval between two readings.
- You sent one 10-second burst at 20 Mbit/s and read it three ways: 5.6 Mbit/s by SNMP every 30 seconds, 11.6 by node_exporter every 15, and 21.9 by gNMI every second.
- All three agreed on the bytes within 0.3%. Only the way the bytes are cut into intervals differed.
- Push alone doesn't show a burst; the cadence does. Sampled every 30 seconds, gNMI gave the same 7.0 Mbit/s as SNMP.
- snmp_exporter walks the router only when Prometheus asks, so the scrape interval decides how often the SNMP agent is read.
- With timestamps exported, each gNMI sample carries the router's own time; without them, delays on the way move bytes from one interval into the next.
- gnmic's page holds one value per series, so a 1-second sample needs a 1-second scrape to be stored.
- A faster scrape costs the router nearly in proportion: 15 times the scrapes cost about 13 times the exporter's processor ticks.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Counter | A total that only grows, here the bytes since the interface came up | Concepts for this lab |
| Rate | The difference between two counter values over the time between them | Concepts for this lab |
| Wrap | What happens when a counter passes its highest value and starts again from zero | Concepts for this lab |
| High-capacity counter | A 64-bit counter, added because 32-bit ones wrap too fast on fast links | Concepts for this lab |
| Sample interval | How often the router sends a value on a gNMI subscription | Concepts for this lab |
| snmp_exporter | A program that walks an SNMP agent when Prometheus asks and answers with metrics | Concepts for this lab |
| Module | In snmp_exporter, which objects to walk | Concepts for this lab |
| Auth | In snmp_exporter, how to log in to the agent | Concepts for this lab |
| Exported timestamp | The router's own time, sent to Prometheus beside each value | Part 2 |
| Peak | The highest rate between two stored values | Part 3 |
| Scrape timeout | How long Prometheus waits for a page; it can't be longer than the interval | Part 5 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tel-lab-compare
```

## Security lens

- **SNMP version 2c sends its community in clear text.** Anyone who can capture the telemetry link reads `lab-ro`, as Part 1's live view shows. It's read-only and limited to the collector's address in `snmpd.conf`, but SNMPv3 with authentication and privacy (`snmp-scale-v3`) is what a production network uses.
- **A faster sample is more for an attacker to learn too.** One-second byte counts of a customer's link show when they work, when they back up and how much: telemetry data deserves the same care as flow records.
- **A scrape every second is a load you put on the router.** Keep the rates in this lab's measurement in mind before turning a fleet's scrape interval down, and let only the collector reach the exporters.

## Further consideration

1. snmp_exporter walks `r1` at the moment Prometheus asks. If two Prometheus servers scrape it for redundancy, how many walks does `r1` answer, and how does gNMI's dial-in subscription compare?
2. The burst was 10 seconds. How short would it have to be for gNMI at 1 s to understate it the way SNMP did at 30 s?
3. `peaks` uses the highest rate between two stored values. A Grafana panel with `rate(x[1m])` shows something else for the same samples. Which, and why does a dashboard usually look calmer than `peaks`?

## Background

RFC 2863, which defines the interface counters this lab reads, is by K. McCloghrie and F. Kastenholz and was published in June 2000 ([RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html)).

## Reference

- [snmp_exporter](https://github.com/prometheus/snmp_exporter): the `/snmp` page, `module`, `auth`, the `if_mib` module (Part 1).
- [gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/): `export-timestamps`, one value per series kept (Parts 2 and 4).
- [Prometheus exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/): the optional timestamp on a sample line (Part 2).
- [Prometheus configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/): `scrape_interval` (default 1 m), `scrape_timeout` (default 10 s) (Part 5).
- [frr_exporter](https://github.com/tynany/frr_exporter): its collectors and the cost of per-peer options (Part 5).
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html): IF-MIB and its 64-bit counters (Part 1); §3.1.6, why 32-bit counters wrap too fast, the rejected scaled counters and the speed thresholds (Concepts); its authors and date (Background).
- [iperf3](https://software.es.net/iperf/invoking.html): `-c`, `-b` and `-t` (Part 3).
