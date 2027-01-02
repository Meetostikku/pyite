<!-- only: srl -->
# One link's counter three ways: SNMP, an exporter and gNMI
<!-- /only -->
<!-- only: frr -->
# One counter, three pipelines: SNMP, a 15-second scrape and a 1-second scrape
<!-- /only -->

## Introduction

**Where the story starts.** The module's reading, `tel-primer`, tells where streaming telemetry came from and why an interval decides what a graph can show. The first lab of this series, `tel-lab-pipeline`, built the pipeline into Prometheus. This lab asks what three pipelines side by side can see of one short burst.

**The problem this lab solves.** A graph that looks calm can still hide a link that was full for ten seconds. Whether it does depends on how often the number behind it is read, because every tool here, the Simple Network Management Protocol (SNMP), an exporter and, on SR Linux, the gRPC Network Management Interface (gNMI), reads the same kind of number: a counter.

**Why routers send counters, and why they're 64 bits.** A counter that only grows is what lets a slow poller still get every byte: miss a reading, and the next one still holds the total. That only works as long as the counter doesn't **wrap** (pass its highest value and start again from zero) between two readings, and the Interfaces Group Management Information Base (MIB), Request for Comments (RFC) 2863, explains why the 32-bit ones stopped being enough. At 1 gigabit per second (Gbit/s), back-to-back full-size packets can wrap a 32-bit octet counter in 34 seconds, and requiring polls fast enough never to miss a wrap was becoming a problem.

The authors rejected scaling the counter, say counting in 1,024-byte blocks, because on a quiet interface the count would tick so rarely that traffic would look bursty and mislead. They added 64-bit "high capacity" counters instead, required for octets above 20 million bits per second and for packets too from 650 million ([RFC 2863 §3.1.6](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.6)). RFC 2863, which defines the interface counters this lab reads, is by K. McCloghrie and F. Kastenholz and was published in June 2000 ([RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html)).

**Where this lab fits.** This is the second of three labs in the `tel-lab` series, in the Observability area's telemetry module. It starts where the first lab ended, adds SNMP beside it, sends one burst of known size and length, and turns the sample interval into a lever. The next lab, `tel-lab-events`, moves from counters to states and pages.

## Before you start

<!-- only: srl -->
- `tel-lab-pipeline`: gnmic, a client for the gRPC Network Management Interface (gNMI), as a collector with a Prometheus output, and r1's exporters scraped beside it. This lab starts with that pipeline in place.
- `snmp-primer` and `snmp-scale-wrap`: the Simple Network Management Protocol (SNMP), the Interfaces MIB (IF-MIB) and its 64-bit `ifHCInOctets`, and turning two polls of a counter into a rate.
- `tel-primer`, *Cadence against cardinality* and *Streaming push against scraped pull*: a faster sample interval adds samples, not series, and a scraped router is only read when Prometheus asks.
<!-- /only -->
<!-- only: frr -->
**This is the FRR version of `tel-lab-compare`.** FRRouting (FRR) has no gRPC Network Management Interface (gNMI) server, so the third pipeline here is not a gNMI subscription with a 1-second sample but the closest FRR gets: the same exporter, scraped every second.

What a learner on FRR only can't see in this lab: a **subscription** (asked for once, then pushed by the router at its own pace), **on-change** updates, and the **router's timestamp** on each sample, which `tel-lab-compare` uses to place a burst to the millisecond. The SR Linux version, `tel-lab-compare`, runs the same burst against gNMI.

- `tel-pipeline-frr`: the exporters on these routers, the scrape jobs and the `router` label. This lab starts where it ended, without its filter.
- `snmp-scale`: the Simple Network Management Protocol (SNMP), its counters, `ifHCOutOctets`, and why a rate needs two polls.
- `auto-observability-promql`: `rate()` and `irate()`, the two functions of PromQL, Prometheus's query language, that turn a counter into a rate.
<!-- /only -->

## Scenario

<!-- only: srl -->
A customer behind `srl1` complains that their transfers to `srv1` stall in short bursts, and the dashboards show nothing. Three tools in the network can count the bytes on the `srl1`–`r1` link, the link every customer packet crosses: SNMP on `r1`, `r1`'s node_exporter, and gNMI from `srl1`. Your job: put all three in Prometheus, send a burst of known size and length, and find out which tools can see it.
<!-- /only -->
<!-- only: frr -->
The team still polls its routers with SNMP every 30 seconds, as it has for years, and now scrapes the same routers every 15 seconds. A customer behind `r1` says their uploads "stall for a few seconds now and then", and both graphs look calm. Is the link quiet, or are the graphs too slow to show it?

The network is `tel-pipeline-frr`'s: three FRR routers in their own autonomous systems (AS), with external Border Gateway Protocol (eBGP) sessions between them, `cli1` behind `r1`, `srv1` behind `r2`, and `collector` behind `r3`. Each router's node_exporter now runs with only its network and textfile collectors, and every router runs net-snmp's agent, `snmpd`. On `collector`, Prometheus scrapes both exporters every 15 seconds, and snmp_exporter is running, but nothing asks it yet.
<!-- /only -->

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
<!-- only: srl -->
| cli1 | a customer's host, iperf3 client | | eth1 192.168.1.10/24 → srl1 |
| srl1 | SR Linux, autonomous system (AS) 65001, a gNMI target | 10.255.0.1 | e1-1 192.168.1.1/24 → cli1, e1-2 10.0.1.0/31 → r1, e1-3 172.16.1.1/24 → collector |
| r1 | FRRouting (FRR), AS 65000, node_exporter, frr_exporter and snmpd | 10.255.0.3 | eth1 10.0.1.1/31 → srl1, eth2 10.0.2.0/31 → srl2, eth3 172.16.3.1/24 → collector |
| srl2 | SR Linux, AS 65002, a gNMI target | 10.255.0.2 | e1-1 10.0.2.1/31 → r1, e1-2 192.168.2.1/24 → srv1, e1-3 172.16.2.1/24 → collector |
| srv1 | a server, iperf3 server | | eth1 192.168.2.10/24 → srl2 |
| collector | gnmic, Prometheus, Alertmanager, Grafana, snmp_exporter | | eth1 172.16.1.10/24 → srl1, eth2 172.16.2.10/24 → srl2, eth3 172.16.3.10/24 → r1 |
<!-- /only -->
<!-- only: frr -->
| r1 | FRR, AS 65001; node_exporter :9100, frr_exporter :9342, snmpd on User Datagram Protocol (UDP) port 161 | 10.255.0.1 | eth1 192.168.11.1/24 → cli1, eth2 10.0.12.0/31 → r2, eth3 10.0.13.0/31 → r3 |
| r2 | FRR, AS 65002; the same | 10.255.0.2 | eth1 192.168.22.1/24 → srv1, eth2 10.0.12.1/31 → r1, eth3 10.0.23.0/31 → r3 |
| r3 | FRR, AS 65003; the same | 10.255.0.3 | eth1 10.0.13.1/31 → r1, eth2 10.0.23.1/31 → r2, eth3 192.168.100.1/24 → collector |
| cli1 | the customer's host, iperf3 client | | eth1 192.168.11.10/24 |
| srv1 | a server behind r2, iperf3 server | | eth1 192.168.22.10/24 |
| collector | Prometheus 2.52 (:9090), snmp_exporter 0.26 (127.0.0.1:9116), Grafana 11.0 (:3000) | | eth1 192.168.100.10/24 |
<!-- /only -->

<!-- only: srl -->
The same bytes cross `srl1`'s ethernet-1/2 outbound and `r1`'s eth1 inbound: one link, two ends. On `r1`, SNMP and node_exporter both read the Linux kernel's counter for eth1; gNMI reads `srl1`'s counter for its end.
<!-- /only -->
<!-- only: frr -->
The counter you'll follow is one: the bytes `r1` has sent on eth2, towards `r2`. Every packet from `cli1` to `srv1` crosses it.
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
**A rate is two values and the time between them.** None of the three tools sends a rate. Each sends a counter, the bytes since the interface came up, and a rate is worked out afterwards: the difference between two values over the time between them. So a rate is always an average over the interval between two values. A 10-second burst inside a 30-second interval comes out a third as big, spread over 30 seconds. The burst is still in the byte count; the interval decides whether the rate can show it.
<!-- /only -->
<!-- only: frr -->
**A rate is two samples apart.** A counter only goes up. To get bits per second you take two samples, subtract, and divide by the time between them. PromQL's `irate()` does exactly that with the last two samples in its range; `rate()` averages over the whole range ([functions](https://prometheus.io/docs/prometheus/latest/querying/functions/#irate)). Whatever happened between the two samples, the result is the average over that time.

So the interval is a lens. A 10-second burst at 20 megabits per second (Mbit/s) is 25 megabytes (MB). Inside one 15-second interval with nothing else, it shows as 25 MB × 8 ÷ 15 s, about 13 Mbit/s; inside a 30-second interval, about 7. Only an interval shorter than the burst shows its real height. That's the whole lab in one sentence; the rest is measuring it.
<!-- /only -->

<!-- only: srl -->
**Three cadences.**
<!-- /only -->
<!-- only: frr -->
**Three pipelines for one counter.**
<!-- /only -->

<!-- only: srl -->
| Pipeline | Who decides when a value is read | This lab |
<!-- /only -->
<!-- only: frr -->
| Pipeline | How the number gets to Prometheus | Interval here |
<!-- /only -->
|---|---|---|
<!-- only: srl -->
| SNMP through snmp_exporter | Prometheus's scrape interval: at each scrape, snmp_exporter walks the agent and answers | 30 s |
| node_exporter on `r1` | Prometheus's scrape interval: each scrape reads the kernel's counters | 15 s (from `tel-lab-pipeline`) |
| gNMI from `srl1` | the subscription's sample interval: the router sends on its own clock | 1 s, and a lever in Runs |
<!-- /only -->
<!-- only: frr -->
| SNMP | Prometheus asks snmp_exporter; snmp_exporter walks r1's interface tables over SNMP and turns the answer into a page | 30 s |
| node_exporter | Prometheus scrapes r1's node_exporter, which reads the kernel's counters | 15 s |
| node-fast | the same node_exporter, in a second job scraped every second | 1 s |
<!-- /only -->

<!-- only: srl -->
**snmp_exporter.** Prometheus can't speak SNMP. snmp_exporter (0.26.0 here) sits between them: Prometheus asks it over the Hypertext Transfer Protocol (HTTP) for `/snmp?target=172.16.3.1&module=if_mib&auth=lab_ro`, and at that moment snmp_exporter walks the target with SNMP and turns what it gets into Prometheus metrics. The **module** says which objects to walk (`if_mib`, IF-MIB's interface tables, comes with it); the **auth** says how to log in, here SNMP version 2c with the community `lab-ro` ([snmp_exporter](https://github.com/prometheus/snmp_exporter)). Nothing is polled between scrapes.
<!-- /only -->
<!-- only: frr -->
`ifHCOutOctets` and node_exporter's `node_network_transmit_bytes_total` count the same thing: bytes sent on the interface, as the Linux kernel counts them. `ifHCOutOctets` is the 64-bit counter in the Interfaces Group MIB's extension table, required for fast interfaces so it doesn't wrap (RFC 2863, [§3.1.6](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.6)); net-snmp reads it from the kernel too.
<!-- /only -->

<!-- only: srl -->
**The router's timestamps.** gnmic's Prometheus output keeps only the newest value of each series, and by default hands it to Prometheus without a timestamp, so Prometheus stamps it with its own scrape time.

With `export-timestamps: true`, each value carries the time the router put on it ([gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/)). Without it, a rate is worked out against Prometheus's scrape times, not the times the router counted the bytes: any delay between the two (gnmic's, the network's, the scrape's) moves bytes from one interval into the next. In this lab's dispatch capture (the recorded output of a test run), a 5-second sample with timestamps off gave a peak of 21.1 megabits per second (Mbit/s) over 5.0 s, against 21.3 with them on: on one quiet lab host, the delays were small.

The scraped exporters have no such option: their pages carry no timestamps.
<!-- /only -->
<!-- only: frr -->
**snmp_exporter.** Prometheus can't speak SNMP. snmp_exporter can: Prometheus sends it a Hypertext Transfer Protocol (HTTP) request naming a target, a **module** (which tables to walk and how to name them) and an **auth** (the community or SNMPv3 user), and it answers with a page. Without parameters it uses "the default auth (`public_v2`) and default module (`if_mib`)" ([snmp_exporter](https://github.com/prometheus/snmp_exporter#running)). The router's address goes in the request, not in the address Prometheus connects to, so the scrape job uses `relabel_configs` to move it there.
<!-- /only -->

## Part 1 — SNMP, every 30 seconds

<!-- only: srl -->
`r1` runs net-snmp's `snmpd`, which answers the community `lab-ro` from the collector's address only.
<!-- /only -->
<!-- only: frr -->
Ask snmp_exporter by hand first, so you know what Prometheus will get:
<!-- /only -->

<!-- only: srl -->
**Task 1.** Start snmp_exporter and have Prometheus scrape it for `r1` every 30 seconds:
<!-- /only -->
<!-- only: frr -->
```sh on:collector
curl -s 'http://127.0.0.1:9116/snmp?target=10.255.0.1&module=if_mib&auth=public_v2' \
  | grep -E '^(ifHCOutOctets|ifOperStatus|snmp_scrape_(duration_seconds|pdus_returned|packets_sent))' | grep -E 'eth2|snmp_scrape'
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```text
ifHCOutOctets{ifAlias="",ifDescr="eth2",ifIndex="99",ifName="eth2"} 4873
ifOperStatus{ifAlias="",ifDescr="eth2",ifIndex="99",ifName="eth2"} 1
snmp_scrape_duration_seconds{module="if_mib"} 0.045000722
snmp_scrape_packets_sent{module="if_mib"} 10
snmp_scrape_pdus_returned{module="if_mib"} 202
```
<!-- /only -->

<!-- only: srl -->
```text
ifHCInOctets{ifAlias="",ifDescr="eth0",ifIndex="588",ifName="eth0"} 18630
ifHCInOctets{ifAlias="",ifDescr="eth1",ifIndex="597",ifName="eth1"} 20044
ifHCInOctets{ifAlias="",ifDescr="eth2",ifIndex="601",ifName="eth2"} 20242
ifHCInOctets{ifAlias="",ifDescr="eth3",ifIndex="606",ifName="eth3"} 29003
ifHCInOctets{ifAlias="",ifDescr="lo",ifIndex="1",ifName="lo"} 528
```
<!-- /only -->
<!-- only: frr -->
One request to snmp_exporter became 10 SNMP packets to r1 and 202 values back, in 45 milliseconds (in this lab's dispatch capture, the recorded output of a test run, of Dec 24, 2026, run 20261224-181706; yours will differ). The labels come from the MIB: `ifName` is the interface's name, `ifIndex` the number SNMP knows it by.
<!-- /only -->

<!-- only: srl -->
| In the scrape job | Meaning |
<!-- /only -->
<!-- only: frr -->
```show
title: One SNMP scrape, two protocols
text: "Prometheus speaks HTTP to snmp_exporter on its own host; snmp_exporter speaks SNMP to r1. The values are r1's, the time is Prometheus's."
simplifies: "The SNMP walk is drawn as one request and one answer; snmp_exporter sent 10 packets in the capture."
scene:
  type: ladder
  from: "tel-compare-frr dispatch capture 20261224-181706 (Windows), snmp_exporter 0.26, Dec 24"
  parties: [{prom: Prometheus}, {snmpx: snmp_exporter}, {r1: "r1 snmpd"}]
simulate:
  - caption: "Every 30 s, Prometheus asks snmp_exporter for a page about 10.255.0.1, with the if_mib module and the public_v2 auth."
    send: [{from: prom, to: snmpx, label: "GET /snmp?target=10.255.0.1"}]
  - caption: "snmp_exporter walks r1's interface tables over SNMP: GetBulk requests to UDP 161, answers back."
    send: [{from: snmpx, to: r1, label: "GetBulk ifXTable, ifTable"}, {from: r1, to: snmpx, label: "202 values"}]
  - caption: "It turns the answer into a page: ifHCOutOctets with ifName=\"eth2\" and the rest. Prometheus stamps every line with the time it asked."
    send: [{from: snmpx, to: prom, label: "192 samples, no timestamps"}]
```

**Task 1.** Add a job `snmp` to `/etc/prometheus/prometheus.yml` that scrapes r1 through snmp_exporter every 30 seconds, then reload:

```sh on:collector
cat >> /etc/prometheus/prometheus.yml <<'YML'
  - job_name: snmp
    scrape_interval: 30s
    scrape_timeout: 10s
    metrics_path: /snmp
    params: {module: [if_mib], auth: [public_v2]}
    static_configs:
      - {targets: ['10.255.0.1'], labels: {router: r1}}
    relabel_configs:
      - {source_labels: [__address__], target_label: __param_target}
      - {source_labels: [__param_target], target_label: instance}
      - {target_label: __address__, replacement: '127.0.0.1:9116'}
YML
reload-prom
```

| Line | Meaning |
<!-- /only -->
|---|---|
<!-- only: srl -->
| `metrics_path: /snmp` | snmp_exporter's page for SNMP targets, not its own `/metrics` |
| `params` | added to the request: which module, which auth, which device |
| `targets: ["127.0.0.1:9116"]` | Prometheus talks to snmp_exporter; snmp_exporter talks to `r1` |
| `scrape_interval: 30s` | how often the walk happens at all |
<!-- /only -->
<!-- only: frr -->
| `metrics_path`, `params` | the request is `GET /snmp?module=if_mib&auth=public_v2` |
| `__address__ → __param_target` | the router's address becomes the `target` parameter of the request |
| `__param_target → instance` | the series are labeled with the router, not with snmp_exporter's address |
| `replacement: '127.0.0.1:9116'` | what Prometheus actually connects to: snmp_exporter on this host |
<!-- /only -->

<!-- only: srl -->
snmp_exporter's `if_mib` module names each interface with `ifName` from the same walk, so a query can say `ifName="eth1"` instead of an `ifIndex` that may change when the router restarts (`snmp-scale-wrap`). The ifIndex values above, 588 to 606, are from this lab's dispatch capture; yours will differ.
<!-- /only -->
<!-- only: frr -->
After 30 seconds, `prom 'ifHCOutOctets{ifName="eth2"}'` answers. **What happened.** The scrape is the same pull as every other job, with one more hop: Prometheus to snmp_exporter over HTTP, snmp_exporter to the router over SNMP. Each scrape walks the tables again, whether or not anything changed. `scrape_samples_scraped{job="snmp"}` was 192 in the capture: every interface's every column, because the `if_mib` module asks for all of them.
<!-- /only -->

<!-- only: srl -->
In that capture, one scrape returned 192 samples, and over 10 minutes a scrape took between 17 and 366 milliseconds.

```show
title: One SNMP scrape, two protocols
text: "After Task 1: every 30 seconds, snmp_exporter on the collector walks r1's IF-MIB. The SNMP requests and responses cross r1's telemetry link; Prometheus's own request to snmp_exporter stays inside the collector."
live:
  link: collector:eth3
  filter: udp port 161
  label: SNMP
  color: "#2b8a3e"
simulate:
  - caption: "Every 30 seconds, Prometheus asks snmp_exporter, on the collector itself at 127.0.0.1:9116, for r1 with the if_mib module and the lab_ro auth. That request never leaves the collector."
  - caption: "snmp_exporter walks r1's IF-MIB over SNMP, on r1's telemetry link. r1's snmpd answers the community lab-ro only from the collector's address."
    send:
      - {path: [collector, r1], label: SNMP request, color: "#2b8a3e"}
      - {path: [r1, collector], label: SNMP response, color: "#2b8a3e", at: 0.8}
  - caption: "The walk is several requests and answers. In the lab's capture, one scrape returned 192 samples and took between 17 and 366 milliseconds."
    send:
      - {path: [collector, r1], label: next request, color: "#2b8a3e"}
      - {path: [r1, collector], label: more values, color: "#2b8a3e", at: 0.8}
  - caption: "snmp_exporter hands Prometheus one page: ifHCInOctets and the rest, each interface labeled with its ifName."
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Prometheus scrapes the snmp job at 127.0.0.1:9116. Why does the series' instance label say 10.255.0.1?"
choices:
  - text: "snmp_exporter rewrites the label in its answer"
    why: "snmp_exporter's page has no instance label; Prometheus adds it."
  - text: "The job's relabel_configs copied the target into instance before replacing __address__"
    correct: true
    why: "Target relabeling runs before the scrape: the second rule copies __param_target to instance, the third points __address__ at snmp_exporter."
  - text: "Prometheus resolves 127.0.0.1 to the router's address"
    why: "127.0.0.1 is the collector itself; nothing resolves it to r1."
```
<!-- /only -->

## Part 2 — A one-second pipeline

<!-- only: srl -->
`tel-lab-pipeline`'s collector samples every 10 seconds. For this question, run a second collector for the one link, every second.
<!-- /only -->
<!-- only: frr -->
On SR Linux, `tel-lab-compare` subscribes to the counter with a 1-second sample interval: the router sends it every second, with its own timestamp, until the subscription ends. The nearest thing on FRR is to ask every second.
<!-- /only -->

<!-- only: srl -->
**Task 2.** On `collector`:
<!-- /only -->
<!-- only: frr -->
**Task 2.** Add a second job for r1's node_exporter, `node-fast`, scraped every second. Its timeout can't be longer than its interval, and the default is 10 seconds, so it needs one of its own:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```sh on:collector
cat >> /etc/prometheus/prometheus.yml <<'YML'
  - job_name: node-fast
    scrape_interval: 1s
    scrape_timeout: 900ms
    static_configs:
      - {targets: ['10.255.0.1:9100'], labels: {router: r1}}
YML
reload-prom
```
<!-- /only -->

<!-- only: srl -->
```text
gnmic_in_octets{interface_name="ethernet-1/2",source="srl1",subscription_name="link"} 37348 1798180910693
gnmic_out_octets{interface_name="ethernet-1/2",source="srl1",subscription_name="link"} 33323 1798180910693
```
<!-- /only -->
<!-- only: frr -->
```show
title: A sample every second
text: "Live: r1's node_exporter answering. After Task 2, the node-fast job's scrape crosses r3–collector every second, and the node job's every 15 s among them."
live:
  link: collector:eth1
  filter: tcp port 9100 and host 10.255.0.1
  label: scrape r1
  color: "#e8590c"
```
<!-- /only -->

<!-- only: srl -->
The number after the value is the exposition format's optional timestamp, in milliseconds since 1970 ([Prometheus exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/)): `srl1`'s own time for that sample. Prometheus stores it as the sample's time instead of its scrape time. This collector has its own port (9805) and its own Prometheus job, so its numbers can't be mixed up with the pipeline's.
<!-- /only -->
<!-- only: frr -->
Now r1's node_exporter is scraped by two jobs, `node` every 15 seconds and `node-fast` every second. Each scrape is independent: two jobs, two sets of series that differ only in their `job` label.
<!-- /only -->

<!-- only: srl -->
```show
title: A sample every second
text: "After Task 2: the fast collector's updates from srl1, one a second, beside the pipeline's every 10 seconds, on the same telemetry link."
live:
  link: collector:eth1
  filter: tcp port 57400
  label: gNMI
  color: "#1c7ed6"
```
<!-- /only -->
<!-- only: frr -->
[Open Grafana](web:collector:3000) (user `admin`, password `pyite-lab`, this lab's own test login) and open **Dashboards → Lab → One counter, three pipelines**: one panel, three lines for r1 eth2, one per pipeline.

> **Predict:** before you send anything, which line will be flattest? Write down the peak you expect each line to show for a 10-second burst at 20 Mbit/s.

**What happened.** Nothing yet, on the graph: the link only carries BGP keepalives. But Prometheus now stores r1's 238 node_exporter samples 16 times every 15 seconds instead of once. That's the cost, and Part 4 comes back to it.

```quiz
question: "The node-fast job scrapes every second. What does it still not give you that a 1-second gNMI sample does?"
choices:
  - text: "A value every second"
    why: "It does: one sample per second, if each scrape finishes in time."
  - text: "The router's own timestamp on each value"
    correct: true
    why: "Prometheus stamps each sample with the time it started the scrape; network or collector jitter moves it. gNMI carries the time the router read the value."
  - text: "The same counter"
    why: "It's the same kernel counter SR Linux's or SNMP's would be on this host."
```
<!-- /only -->

## Part 3 — One burst, three answers

<!-- only: srl -->
**Task 3.** On `cli1`, send 20 Mbit/s to `srv1` for 10 seconds:
<!-- /only -->
<!-- only: frr -->
**Task 3.** Send the burst: 10 seconds at 20 Mbit/s from `cli1` to `srv1`, across r1–r2. (The **Tests** entry *Burst* runs the same.)
<!-- /only -->

<!-- only: srl -->
```bash on:cli1
iperf3 -c 192.168.2.10 -b 20M -t 10
```
<!-- /only -->
<!-- only: frr -->
```sh on:cli1
iperf3 -c 192.168.22.10 -b 20M -t 10 | tail -3
```
<!-- /only -->

<!-- only: srl -->
Wait about 40 seconds, so SNMP's next scrape after the burst has happened, then on `collector`:
<!-- /only -->
<!-- only: frr -->
Then give the SNMP job its next poll (up to 30 seconds), and ask each pipeline for the highest rate it showed. `peaks` is the lab's helper: for each pipeline, `max_over_time(irate(...)[3m:1s])`, the highest two-sample rate in the last three minutes, in Mbit/s:
<!-- /only -->

<!-- only: srl -->
```bash on:collector
peaks 3
```
<!-- /only -->
<!-- only: frr -->
```sh on:collector
sleep 30; peaks 3
```
<!-- /only -->

<!-- only: srl -->
`peaks` is this lab's helper: for each pipeline, it reads the values Prometheus stored for the link in the last 3 minutes and prints the highest rate between two of them (a value repeated by a faster scrape doesn't count as new). From this lab's dispatch capture (Dec 24, 2026, run 20261224-222905):
<!-- /only -->
<!-- only: frr -->
```show
title: The same 10-second burst, three ways
text: "One burst at 20 Mbit/s, about 25 MB, read by three pipelines. Each shows the bytes between two of its own samples, divided by the time between them."
simplifies: "One captured run's numbers; the samples' exact times decide how a burst falls into the intervals."
scene: {type: terminal, host: "collector", prompt: "#", from: "tel-compare-frr dispatch capture 20261224-181706 (Windows), Prometheus 2.52, iperf3, Dec 24"}
simulate:
  - caption: "iperf3 sent 23.9 MB in 10 s at 20.0 Mbit/s: the truth to compare against."
    run:
      cmd: "iperf3 -c 192.168.22.10 -b 20M -t 10 | tail -3"
      out: |
        [  5]   0.00-10.00  sec  23.9 MBytes  20.0 Mbits/sec                  receiver

        iperf Done.
      hl: {"20.0 Mbits/sec": ok}
  - caption: "The 1-second job saw the burst at its real height: 20.06 against iperf3's 20.0."
    run:
      cmd: "peaks 3"
      out: |
        snmp_30s 6.72 Mbit/s
        node_15s 13.45 Mbit/s
        node_fast 20.06 Mbit/s
      hl: {"node_fast 20.06 Mbit/s": ok}
  - caption: "The 15-second job: the whole burst fell between two of its samples, 25,213,508 bytes apart, so its bytes are spread over 15 s. 25.21 MB × 8 ÷ 15 s = 13.45."
    run:
      hl: {"node_15s 13.45 Mbit/s": warn}
  - caption: "SNMP, every 30 s: the same bytes over twice the time, a third of the truth. On this graph the customer's stall would look like a calm afternoon."
    run:
      hl: {"snmp_30s 6.72 Mbit/s": bad}
```
<!-- /only -->

<!-- only: srl -->
```text
SNMP (snmp_exporter)     6 values, peak    5.6 Mbit/s over 30.0 s
node_exporter on r1     12 values, peak   11.6 Mbit/s over 15.0 s
gNMI from srl1          76 values, peak   21.9 Mbit/s over  1.0 s
{"snmp": 5.6, "node": 11.6, "gnmi": 21.9}
```
<!-- /only -->
<!-- only: frr -->
**What happened.** The bytes were the same in every pipeline; the 15-second job's two samples around the burst differ by 25,213,508 bytes, and SNMP's two by the same 25,213,508, because both read the same kernel counter. What differed is how long each pipeline divided by.
<!-- /only -->

<!-- only: srl -->
iperf3 reported 23.9 MBytes at 20.0 Mbit/s at the receiver for those 10 seconds (`0.00-10.00 sec`). Read the three against it:
<!-- /only -->
<!-- only: frr -->
A sample interval longer than the event can't show its height, only its total. That's why the SR Linux version samples every second, and why `tel-primer` calls cadence a trade against cardinality: the 1-second line was the only true one, and it cost the most.
<!-- /only -->

<!-- only: srl -->
- **SNMP, 5.6 Mbit/s over 30 s.** 20 Mbit/s for 10 s spread evenly over 30 s would be about 6.7; 5.6 means this burst fell across two 30-second intervals, most of it in one. SNMP can only say "part of the link was used, sometime in those 30 seconds". The four later bursts in the same capture each gave 7.0.
- **node_exporter, 11.6 over 15 s.** The burst fell across two 15-second intervals, so neither holds all of it. That's luck of timing: the five bursts in the capture gave 11.6, 14.0, 9.7, 13.7 and 11.9.
- **gNMI, 21.9 over 1 s.** A little above iperf3's 20 Mbit/s, for one second: iperf3 sends in bursts within each second, and a one-second sample sees them. In the capture, 11 one-second rates were above 1 Mbit/s: the lowest 2.2 (the burst's edge), the highest 21.9, 19.1 on average.
<!-- /only -->
<!-- only: frr -->
Look at the dashboard too. The 1-second line rises and falls with the burst; the 15-second line is a lower, wider bump; the SNMP line is lower and wider still. `rate()` over a minute, the usual choice on a dashboard, would flatten even the 1-second line.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "A 4-second burst at 20 Mbit/s falls inside one 15-second interval of the node job. What peak does that job show, roughly?"
choices:
  - text: "About 20 Mbit/s"
    why: "Only an interval no longer than the burst shows its height; this one is almost four times longer."
  - text: "About 5 Mbit/s"
    correct: true
    why: "4 s × 20 Mbit/s = 80 Mbit of data, spread over 15 s: about 5.3 Mbit/s."
  - text: "Nothing at all, because the burst ended before the next scrape"
    why: "The counter kept the bytes; the next scrape sees them all, averaged over the interval."
```
<!-- /only -->

## Part 4 — The lever: the sample interval

<!-- only: srl -->
Push alone doesn't make the burst visible; the cadence does. Open the **Runs** tab. Each run sets the fast collector's sample interval, sends the same 10-second, 20 Mbit/s burst at 5 seconds, and reads the peaks at the end. Run it at 1 s and pin it, then at 5, 10 and 30 seconds.
<!-- /only -->
<!-- only: frr -->
The burst was in every pipeline's byte count; the interval between two samples decided how high it could look. On FRR the sample interval is the scrape interval, so the lever is a job's `scrape_interval`.
<!-- /only -->

<!-- only: srl -->
In this lab's dispatch capture, gNMI's peak was 21.9 Mbit/s at 1 s, 21.3 at 5 s, 14.4 at 10 s and 7.0 at 30 s. At 30 s it fell to SNMP's level, 7.0 in the same run: same counter, same arithmetic, same interval.
<!-- /only -->
<!-- only: frr -->
**Measure it.** Open the **Runs** tab. The levers are the burst's length (2, 10 or 30 s, at 20 Mbit/s) and the node-fast job's interval (1, 2 or 5 s). Each run sends the burst 5 seconds in and reads `peaks` at the end of its 75-second window. Try these three, and compare with the captures' peaks, in Mbit/s:
<!-- /only -->

<!-- only: srl -->
Faster sampling costs: every sample is a message on the telemetry link and a value in Prometheus. 1 s against 30 s is 30 times the samples for this one counter.
<!-- /only -->
<!-- only: frr -->
| Burst | node-fast's interval | node-fast | node, 15 s | SNMP, 30 s |
|---|---|---|---|---|
| 2 s | 1 s | 20.06 | 2.75 | 1.37 |
| 30 s | 1 s | 21.12 | 20.14 | 18.7 |
| 10 s | 5 s | 20.06 | 11.48 | 5.77 |
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
With the 30-second burst, every pipeline had an interval full of traffic, but SNMP's 30-second intervals straddle the burst's edges. With the 10-second burst, one 5-second interval fell wholly inside it. When does a slower pipeline catch up with the truth?
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```show
title: "The peak against the sample interval"
text: "Each pipeline's peak for one burst at 20 Mbit/s, with the fast job at 1 s or 5 s, from two dispatch captures. Your Runs tab measures your own."
simplifies: "One burst per row; where the samples fall around the burst moves each number by up to an interval."
scene: {type: table, from: "tel-compare-frr dispatch captures 20261224-181706 and 20261224-222926, peaks, Dec 24"}
tables:
  "peak, by pipeline":
    columns: [burst and fast job, fast job, 15 s job, SNMP 30 s]
    rows:
      - ["10 s burst, fast at 1 s", "20.06 Mbit/s", "13.45 Mbit/s", "6.72 Mbit/s"]
      - ["10 s burst, fast at 5 s", "20.06 Mbit/s", "11.48 Mbit/s", "5.77 Mbit/s"]
      - ["2 s burst, fast at 1 s", "20.06 Mbit/s", "2.75 Mbit/s", "1.37 Mbit/s"]
simulate:
  - caption: "An interval no longer than the burst shows its height: the fast job read 20.06, at 1 s and at 5 s, against iperf3's 20.0."
    mark: {"peak, by pipeline": {"10 s burst, fast at 1 s": {"fast job": ok}, "10 s burst, fast at 5 s": {"fast job": ok}}}
  - caption: "At 15 s and 30 s the same bytes are spread over a longer interval, so the peak is lower, and it moves with where the samples fell."
    mark: {"peak, by pipeline": {"10 s burst, fast at 5 s": {"15 s job": warn, "SNMP 30 s": bad}}}
  - caption: "A 2-second burst: the 1-second job still shows its height; the 15-second job a seventh of it, SNMP a fifteenth."
    mark: {"peak, by pipeline": {"2 s burst, fast at 1 s": {"fast job": ok, "15 s job": bad, "SNMP 30 s": bad}}}
```
<!-- /only -->

## Part 5 — What a fast pull costs

<!-- only: srl -->
On `r1`, every scrape is work: frr_exporter opens each FRR daemon's socket and asks for its state, whether anything changed or not. To see it, add a job that scrapes frr_exporter every second, beside the 15-second one.
<!-- /only -->
<!-- only: frr -->
The 1-second job asks r1's node_exporter for the same 238 samples as the 15-second job, 15 times as often. node_exporter builds the whole page each time, reading every interface's counters and `/sys/class/net`, and Prometheus stores every sample. In a capture (run 20261224-222926), r1's node_exporter used 1.21 seconds of processor time in the minute after Task 2 with both jobs scraping it (`increase(process_cpu_seconds_total{job="node",router="r1"}[1m])`), about 2 % of one processor.
<!-- /only -->

<!-- only: srl -->
**Task 4.** On `collector`:
<!-- /only -->
<!-- only: frr -->
You don't need every sample every second. node_exporter accepts `collect[]` parameters in the request's Uniform Resource Locator (URL) and then runs only the collectors named ([node_exporter](https://github.com/prometheus/node_exporter#filtering-enabled-collectors)). A job's `params` become exactly such parameters, as the snmp job's `module` and `auth` did. So the fast job can ask for `netdev` alone, the byte and packet counters, while the 15-second job keeps the rest.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
**Task 4.** Give the `node-fast` job a `params` line asking for the netdev collector only. In `/etc/prometheus/prometheus.yml`, under `- job_name: node-fast`:
<!-- /only -->

<!-- only: srl -->
`scrape_timeout` can't be longer than the interval, and its default is 10 s, so a 1-second job needs it set ([Prometheus configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/)). `frr_scrape_duration_seconds` is frr_exporter's own measure of each collector, and `process_cpu_seconds_total` is its own processor time, which both jobs share.
<!-- /only -->
<!-- only: frr -->
```yaml
    params: {"collect[]": [netdev]}
```
<!-- /only -->

<!-- only: srl -->
In this lab's dispatch capture (run 20261224-222905), one exporter on `r1` with two Border Gateway Protocol (BGP) peers, scraped for a minute at each interval:
<!-- /only -->
<!-- only: frr -->
Then `reload-prom`, and compare both jobs' pages:
<!-- /only -->

<!-- only: srl -->
| Scrape interval | Scrapes | Average scrape | Longest | frr_exporter's processor ticks |
|---|---|---|---|---|
| 15 s | 4 | 6.27 ms | 8.85 ms | 6 |
| 5 s | 12 | 16.55 ms | 52.39 ms | 20 |
| 1 s | 60 | 6.64 ms | 18.21 ms | 80 |
<!-- /only -->
<!-- only: frr -->
```sh on:collector
reload-prom; sleep 5
prom 'scrape_samples_scraped{job=~"node|node-fast"}'
```
<!-- /only -->

<!-- only: srl -->
Average and longest are from `avg_over_time` and `max_over_time` of `scrape_duration_seconds`, rounded to two places. Ticks are user plus system time from frr_exporter's `/proc/<pid>/stat`, a little over a minute each, in the kernel's clock ticks.
<!-- /only -->
<!-- only: frr -->
```show
title: "A fast scrape, and what it costs r1"
text: "Both jobs scrape the same node_exporter on r1. After Task 4 the fast one asks for netdev only."
simplifies: "Before Task 4, every job that scrapes r1; after it, both node jobs on all three routers."
scene: {type: terminal, host: "collector", prompt: "#", from: "tel-compare-frr dispatch capture 20261224-181706 (Windows), Dec 24"}
simulate:
  - caption: "Before Task 4: the 1-second job brings the same 238 samples as the 15-second job, every second."
    run:
      cmd: "prom 'scrape_samples_scraped{router=\"r1\"}'"
      out: |
        __name__=scrape_samples_scraped instance=10.255.0.1:9100 job=node router=r1  238
        __name__=scrape_samples_scraped instance=10.255.0.1:9342 job=frr router=r1  83
        __name__=scrape_samples_scraped instance=10.255.0.1 job=snmp router=r1  192
        __name__=scrape_samples_scraped instance=10.255.0.1:9100 job=node-fast router=r1  238
      hl: {"job=node-fast router=r1  238": warn}
  - caption: "After Task 4 and reload-prom: the fast job's request carries collect[]=netdev, and the page shrinks to 134. The 15-second job is unchanged."
    run:
      cmd: "reload-prom; sleep 5; prom 'scrape_samples_scraped{job=~\"node|node-fast\"}'"
      out: |
        Prometheus reloaded
        __name__=scrape_samples_scraped instance=10.255.0.1:9100 job=node router=r1  238
        __name__=scrape_samples_scraped instance=10.255.0.2:9100 job=node router=r2  238
        __name__=scrape_samples_scraped instance=10.255.0.3:9100 job=node router=r3  238
        __name__=scrape_samples_scraped instance=10.255.0.1:9100 job=node-fast router=r1  134
      hl: {"job=node-fast router=r1  134": ok}
```
<!-- /only -->

<!-- only: srl -->
Every scrape answered (`min_over_time(up)` stayed 1), so FRR keeps up with a 1-second scrape at this size. Before the 1-second minute, `rate(process_cpu_seconds_total{job="r1-frr-1s"}[1m])` read 0.00695: about 0.7% of one processor.
<!-- /only -->
<!-- only: frr -->
**What happened.** The fast job's page went from 238 samples to 134, and in the capture r1's node_exporter dropped from 1.21 seconds of processor time per minute to 0.49. This is the cut at the source from `tel-pipeline-frr`, made per job: each pipeline asks for what it needs at the cadence it needs.
<!-- /only -->

<!-- only: srl -->
What grows with the router is the work per scrape: the BGP collector asks bgpd about every peer, and the README warns that counting advertised prefixes, off by default, runs one command per peer, one after another ([frr_exporter](https://github.com/tynany/frr_exporter)).
<!-- /only -->
<!-- only: frr -->
gNMI does the same with a path per subscription, and goes further: one counter of one interface, if that's all you want. On FRR, a collector is as fine as the cut gets.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
frr_exporter's pages are smaller still, 83 samples on r1, and its BGP collector took 1.0 to 14.6 milliseconds per scrape over five minutes in this lab's capture; it reads each FRR daemon's socket rather than running vtysh ([frr_exporter](https://github.com/tynany/frr_exporter#sending-commands-to-frr)). Scraping it every second is possible. Whether its numbers change often enough to be worth it is the question `tel-events-frr` asks.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why does the fast job's change leave the node job's 238 samples alone?"
choices:
  - text: "collect[] only works on the first job that scrapes a target"
    why: "Each scrape is its own request; any job may send any parameters."
  - text: "The parameter is part of each job's own request, so node_exporter runs fewer collectors only for the node-fast scrapes"
    correct: true
    why: "node_exporter reads collect[] from each request, so the 15-second job, which sends none, still gets every collector it runs."
  - text: "node_exporter caches the full page for 15 seconds"
    why: "node_exporter builds the page at each request; it caches nothing between scrapes."
```
<!-- /only -->

## Implementation notes

<!-- only: srl -->
- **srl1's own time on each sample.** The fast collector sets `export-timestamps: true`, so gnmic's page carries srl1's timestamp after each value (Part 2), and Prometheus stores that as the sample's time instead of its scrape time ([gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/), [exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/)). In this lab's dispatch capture, a 5-second sample gave 21.1 Mbit/s with the timestamps off and 21.3 with them on.
- **One value per series between scrapes.** gnmic's output keeps only the newest value, so a 1-second sample needs a 1-second scrape: that's why `gnmic-fast` is scraped every second. Scraped every 15 seconds, it would store one sample in fifteen.
- **Two ends of one link.** gNMI counts srl1's ethernet-1/2; SNMP and node_exporter count r1's eth1, both from the Linux kernel's counter. The ends agreed within 0.3% in the capture (Part 3).
- **On FRR.** `tel-compare-frr` has no gNMI: its fast pipeline is a 1-second scrape of node_exporter, cut down with `collect[]`, and every sample carries Prometheus's scrape time.
<!-- /only -->
<!-- only: frr -->
- **FRR against SR Linux.** In `tel-lab-compare`, SR Linux pushes the counter at the sample interval with its own timestamp, so a burst is placed by the router's clock, not the collector's. Here every sample carries Prometheus's scrape time. At a 1-second interval, a scrape that starts late moves a sample, and `irate()` divides by the gap Prometheus measured: that's how the 30-second burst in the capture read 21.12 at 1 s against iperf3's 20.0.
- **SNMP's own costs.** The SNMP job walks every interface column at each poll; in the capture it took 45 ms, 10 packets and 202 values for one router. snmp_exporter's generator builds smaller modules (only the columns you want), the SNMP equivalent of `collect[]`.
- **Two counters, one source.** On these Linux routers `ifHCOutOctets` and `node_network_transmit_bytes_total` read the same kernel counter, so they agree to the byte when sampled at the same moment.
<!-- /only -->

## Summary

<!-- only: srl -->
- None of the three tools sends a rate. Each sends a counter, and a rate is always an average over the interval between two readings.
- You sent one 10-second burst at 20 Mbit/s and read it three ways: 5.6 Mbit/s by SNMP every 30 seconds, 11.6 by node_exporter every 15, and 21.9 by gNMI every second.
- All three agreed on the bytes within 0.3%. Only the way the bytes are cut into intervals differed.
- Push alone doesn't show a burst; the cadence does. Sampled every 30 seconds, gNMI gave the same 7.0 Mbit/s as SNMP.
- snmp_exporter walks the router only when Prometheus asks, so the scrape interval decides how often the SNMP agent is read.
- With timestamps exported, each gNMI sample carries the router's own time; without them, delays on the way move bytes from one interval into the next.
- gnmic's page holds one value per series, so a 1-second sample needs a 1-second scrape to be stored.
- A faster scrape costs the router nearly in proportion: 15 times the scrapes cost about 13 times the exporter's processor ticks.
<!-- /only -->
<!-- only: frr -->
- A rate is worked out from two samples of a counter, so it is the average over the time between them, whatever happened in between.
- You sent one 10-second burst at 20 Mbit/s and read it three ways: 6.72 Mbit/s by SNMP every 30 seconds, 13.45 by a 15-second scrape and 20.06 by a 1-second scrape.
- The bytes were the same in every pipeline, because SNMP and node_exporter read the same kernel counter. Only the time each one divided by differed.
- A sample interval longer than an event shows the event's total, not its height.
- snmp_exporter translates: Prometheus names the router in the request, and snmp_exporter walks it over SNMP at that moment.
- On FRR the sample interval is the scrape interval, so the nearest thing to a 1-second gNMI sample is a second job that scrapes every second.
- A faster scrape costs the router and the store; asking for one collector only cut the fast job's page from 238 samples to 134.
- Every sample here carries Prometheus's scrape time, so a scrape that starts late changes the rate worked out from it.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
<!-- only: srl -->
| Counter | A total that only grows, here the bytes since the interface came up | Concepts for this lab |
| Rate | The difference between two counter values over the time between them | Concepts for this lab |
<!-- /only -->
<!-- only: frr -->
| Counter | A total that only goes up, here the bytes sent on an interface | Concepts for this lab |
| Rate | Two samples of a counter, subtracted, over the time between them | Concepts for this lab |
<!-- /only -->
| Wrap | What happens when a counter passes its highest value and starts again from zero | Concepts for this lab |
| High-capacity counter | A 64-bit counter, added because 32-bit ones wrap too fast on fast links | Concepts for this lab |
<!-- only: srl -->
| Sample interval | How often the router sends a value on a gNMI subscription | Concepts for this lab |
| snmp_exporter | A program that walks an SNMP agent when Prometheus asks and answers with metrics | Concepts for this lab |
| Module | In snmp_exporter, which objects to walk | Concepts for this lab |
| Auth | In snmp_exporter, how to log in to the agent | Concepts for this lab |
| Exported timestamp | The router's own time, sent to Prometheus beside each value | Part 2 |
| Peak | The highest rate between two stored values | Part 3 |
| Scrape timeout | How long Prometheus waits for a page; it can't be longer than the interval | Part 5 |
<!-- /only -->
<!-- only: frr -->
| snmp_exporter | A program that walks an SNMP agent when Prometheus asks and answers with a page | Concepts for this lab |
| Module | In snmp_exporter, which tables to walk and how to name them | Concepts for this lab |
| Auth | In snmp_exporter, the community or SNMPv3 user | Concepts for this lab |
| Target relabeling | Rules that move the router's address into the request before the scrape | Part 1 |
| Scrape timeout | How long Prometheus waits for a page; it can't be longer than the interval | Part 2 |
| Peak | The highest two-sample rate in the last minutes | Part 3 |
| Collector filter | A request parameter that makes node_exporter run only the collectors named | Part 5 |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check tel-lab-compare
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check tel-compare-frr
```
<!-- /only -->

## Security lens

<!-- only: srl -->
- **SNMP version 2c sends its community in clear text.** Anyone who can capture the telemetry link reads `lab-ro`, as Part 1's live view shows. It's read-only and limited to the collector's address in `snmpd.conf`, but SNMPv3 with authentication and privacy (`snmp-scale-v3`) is what a production network uses.
<!-- /only -->
<!-- only: frr -->
- **SNMP version 2c sends its community in clear text.** Every router answers the read-only community `public` from the collector's local area network (LAN) only (`rocommunity public 192.168.100.0/24` in its `snmpd.conf`), but anyone who can capture a link the polls cross reads it. SNMPv3 with authentication and privacy (`snmp-scale-v3`) is what a production network uses.
<!-- /only -->
- **A faster sample is more for an attacker to learn too.** One-second byte counts of a customer's link show when they work, when they back up and how much: telemetry data deserves the same care as flow records.
<!-- only: srl -->
- **A scrape every second is a load you put on the router.** Keep the rates in this lab's measurement in mind before turning a fleet's scrape interval down, and let only the collector reach the exporters.
<!-- /only -->
<!-- only: frr -->
- **A scrape every second is a load you put on the router, and anyone who can reach the exporter can add one.** node_exporter and frr_exporter answer any request on the router's loopback, with no login. Let only the collector reach ports 9100 and 9342.
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. snmp_exporter walks `r1` at the moment Prometheus asks. If two Prometheus servers scrape it for redundancy, how many walks does `r1` answer, and how does gNMI's dial-in subscription compare?
2. The burst was 10 seconds. How short would it have to be for gNMI at 1 s to understate it the way SNMP did at 30 s?
3. `peaks` uses the highest rate between two stored values. A Grafana panel with `rate(x[1m])` shows something else for the same samples. Which, and why does a dashboard usually look calmer than `peaks`?
<!-- /only -->
<!-- only: frr -->
1. The customer's stalls last a few seconds. Which interval would you need to see them, and would you keep it on every interface of every router?
2. A 1-second scrape that takes 0.9 s on a busy router times out. What would the graph and `up` show, and how would that differ from a gNMI subscription falling behind?
3. Could you keep a 30-second SNMP poll and still find bursts, by asking for something other than the byte counter?
4. Where would you put the fast job's samples if you only needed them for a day?
<!-- /only -->

## Reference

<!-- only: srl -->
- [snmp_exporter](https://github.com/prometheus/snmp_exporter): the `/snmp` page, `module`, `auth`, the `if_mib` module (Part 1).
- [gnmic Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/): `export-timestamps`, one value per series kept (Parts 2 and 4).
- [Prometheus exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/): the optional timestamp on a sample line (Part 2).
- [Prometheus configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/): `scrape_interval` (default 1 m), `scrape_timeout` (default 10 s) (Part 5).
- [frr_exporter](https://github.com/tynany/frr_exporter): its collectors and the cost of per-peer options (Part 5).
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html): IF-MIB and its 64-bit counters (Part 1); §3.1.6, why 32-bit counters wrap too fast, the rejected scaled counters and the speed thresholds (Introduction); its authors and date (Introduction).
- [iperf3](https://software.es.net/iperf/invoking.html): `-c`, `-b` and `-t` (Part 3).
<!-- /only -->
<!-- only: frr -->
- [Prometheus functions](https://prometheus.io/docs/prometheus/latest/querying/functions/#irate): `irate()` uses the last two samples, `rate()` and `increase()` (Concepts, Parts 3 and 4)
- [Prometheus configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/#scrape_config): `metrics_path`, `params`, `relabel_configs`, `scrape_timeout` (Parts 1, 2 and 5)
- [snmp_exporter](https://github.com/prometheus/snmp_exporter#running): the `target`, `module` and `auth` parameters, the defaults `if_mib` and `public_v2`, relabeling the target (Part 1)
- [RFC 2863 §3.1.6](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.6): when 64-bit counters such as `ifHCOutOctets` are required, why 32-bit counters wrap too fast, the rejected scaled counters (Introduction); its authors and date (Introduction)
- [node_exporter](https://github.com/prometheus/node_exporter#filtering-enabled-collectors): `collect[]` parameters, the netdev collector (Part 5)
- [frr_exporter](https://github.com/tynany/frr_exporter#sending-commands-to-frr): reading FRR's daemon sockets (Part 5)
- [gNMI specification §2.2.1](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md#221-timestamps): the target's timestamps (Before you start, Implementation notes)
- Measured in dispatch captures of this lab on Dec 24, 2026 (run 20261224-181706 on the Windows test laptop, run 20261224-222926 on the Linux test laptop): the snmp_exporter scrape (45 ms, 10 packets, 202 values, 192 samples), the bursts' peaks (SNMP, 15 s and 1 s; 10 s: 6.72, 13.45 and 20.06 Mbit/s; 2 s: 1.37, 2.75 and 20.06; 30 s: 18.7, 20.14 and 21.12; 10 s with node-fast at 5 s: 5.77, 11.48 and 20.06), the bytes between samples (25,213,508), the node-fast job's 238 and 134 samples, frr_exporter's BGP collector (1.0–14.6 ms), and node_exporter's processor time (1.21 s and 0.49 s a minute)
<!-- /only -->
