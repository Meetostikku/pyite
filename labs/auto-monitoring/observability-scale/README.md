# When one Prometheus isn't enough

## Introduction

**The problem.** One Prometheus server is simple on purpose, and the `auto-observability` series used
exactly one. A network that depends on its monitoring soon asks more of it: history longer than one
disk holds, a second server so that one reboot doesn't leave the network unwatched, one view across
sites, one page rather than two when two servers see the same outage, and someone to notice when the
monitoring itself goes quiet. This lab adds each of those, and measures what each one costs.

**Where it came from.** The `auto-observability-primer` lesson tells how Prometheus started as
standalone servers on local disk. Long-term storage came later, through remote application programming interfaces (APIs). After Prometheus 1.0 the team experimented with a first iteration of remote APIs for pluggable long-term storage, and the 2.0 announcement promised to keep evolving them for long-term storage without giving up Prometheus's model of reliability through simplicity ([Announcing Prometheus 2.0](https://prometheus.io/blog/2017/11/08/announcing-prometheus-2-0/)).
The history of the storage layout and of federation's hierarchy is in Going deeper folds under the
Concepts that teach them.

**Where this lab fits.** This lab follows the five labs of the Observability with Prometheus and
Grafana series, ending with `auto-observability-alerts`, and keeps their routers and exporter. After
it, `auto-observability-capacity` uses the same kind of stack to plan link capacity, and
`auto-observability-troubleshooting` puts it to work on three tickets.

## Before you start

- `auto-observability-alerts`: alerting rules, `for:`, Alertmanager routes and the pager this lab builds on.
- `auto-observability-promql`: `rate()`, recording rules and the `prom` helper.
- How Prometheus labels a target's series and writes the up metric after each scrape, from the first lab of the series. Nothing about replicas, remote write or clustering is assumed.

## Scenario

The team's monitoring is one Prometheus on `mon1`, as the series `auto-observability` left it: it scrapes three FRRouting (FRR) routers every 5 seconds, records per-router traffic and alerts on a Border Gateway Protocol (BGP) session down. It has worked for a month, and now it worries people. Nobody knows how much disk a year of it needs. When `mon1` reboots, nothing watches the network. Its history is only as long as its disk. And if it died quietly at night, who would notice?

In this lab you grow it into a small monitoring system, measuring each step: retention sized from real numbers, a second replica on `mon2`, a long-term store on `store` fed by remote write, a federated site view, two clustered Alertmanagers that page once, and a dead man's switch that pages when the monitoring itself goes silent.

| Node | Role | Address | Interfaces |
|---|---|---|---|
| `mon1` | Prometheus replica `:9090`; Alertmanager `:9093` (Part 5) | `192.168.1.10/24` | `eth1` → `r1` |
| `mon2` | Prometheus replica `:9090` (Part 2); Alertmanager `:9093` (Part 5) | `192.168.2.10/24` | `eth1` → `r2` |
| `store` | long-term Prometheus `:9090` (Part 3), site view `:9091` (Part 4); `pager` `:9099` and `deadman` `:9098` | `192.168.3.10/24` | `eth1` → `r3` |
| `r1` | FRR; `node_exporter` `:9100`, `frr_metrics.py` `:9500` (BGP and Open Shortest Path First (OSPF) state); internal BGP (iBGP) to `r2` and `r3` | loopback `10.255.0.1/32` | `eth1` → `r2`; `eth2` → `r3`; `eth3` → `mon1` |
| `r2` | FRR; `node_exporter` `:9100` | loopback `10.255.0.2/32` | `eth1` → `r1`; `eth2` → `r3`; `eth3` → `mon2` |
| `r3` | FRR; `node_exporter` `:9100`; the router you break in Part 5 | loopback `10.255.0.3/32` | `eth1` → `r1`; `eth2` → `r2`; `eth3` → `store` |

Each monitoring host sits behind a different router, so every scrape, remote write, federation request, page and Alertmanager gossip message crosses the routed network, and you can watch them on its links. `pager` writes every message it receives, one JavaScript Object Notation (JSON) object per line, to `/var/log/pager.jsonl` on `store`; `deadman` is described in Part 6. Every tool runs from the lab's images (Prometheus 2.52, Alertmanager 0.27); nothing is downloaded.

## Concepts for this lab

### Why one Prometheus stops being enough

A single Prometheus server is simple on purpose. Its overview explains that each server is designed to be standalone, independent of network storage or other remote services, so it stays the system you can rely on during an outage when distributed infrastructure is broken. It scrapes its targets, keeps the samples on its own disk, evaluates its rules and sends alerts. Its documentation is frank about the cost: local storage is not clustered or replicated, so it is neither arbitrarily scalable nor durable ([Prometheus: storage](https://prometheus.io/docs/prometheus/latest/storage/)). Four things push a team past one server:

| Pressure | What breaks | The answer in this lab |
|---|---|---|
| **Disk and retention** | a year of samples doesn't fit, or costs too much | measure, then size retention (Part 1) |
| **Availability** | the one server reboots, and nobody is watching | two identical replicas (Part 2) |
| **Long-term history and one place to query** | each replica holds only its own weeks | remote write to a store (Part 3) |
| **Paging once, and knowing the pager works** | two replicas page twice; a dead pipeline pages nobody | clustered Alertmanagers, a Watchdog (Parts 5 and 6) |

Federation (Part 4) is the older answer to "one place to query", and it is worth knowing what it can and cannot do.

### The pieces of a Prometheus server's storage

Prometheus's storage documentation describes the layout. It keeps the last two hours or so in memory, in the **head block**. Every sample that reaches the head is first appended to the **write-ahead log** (WAL) on disk, in 128-megabyte (MB) segments, so a crash loses nothing: on restart Prometheus replays the WAL into memory.

About every two hours the head's oldest data is written out as an immutable **block**: a directory with compressed chunks, an index and metadata. That write-out is the **head compaction**; blocks are later merged into larger ones, which is compaction too.

Because a block is a directory, **retention** deletes whole blocks (a block is removed only once it is fully expired) once they are older than `--storage.tsdb.retention.time` (15 days by default), or once the blocks pass `--storage.tsdb.retention.size`; whichever triggers first wins.

The documentation gives the sizing rule:

$$\text{disk} = \text{retention in seconds} \times \text{samples per second} \times \text{bytes per sample}$$

with about 1–2 bytes per sample once compressed. Samples per second is something you measure, not guess: Prometheus counts every sample it appends in `prometheus_tsdb_head_samples_appended_total`.

The block layout arrived with Prometheus 2.0, in November 2017; `auto-observability-stack` tells why ("Where this storage came from").

### Replicas and the `replica` label

High availability (HA) in Prometheus is plain duplication. The Prometheus Frequently Asked Questions (FAQ)'s answer to whether Prometheus can be made highly available is to run identical servers on two or more separate machines; it doesn't say why it avoids leader election (choosing one server to be the active one). Two servers with the same scrape configuration scrape the same targets, each on its own schedule, and each keeps its own copy. Neither knows the other exists. If one dies, the other still has everything, and still evaluates every rule. The trade-off is double the scrape load on targets and slightly different sample timestamps between replicas.

Each replica sets an **external label**, `replica: mon1` or `replica: mon2`. External labels are added to anything the server sends outside itself: remote write, federation and alerts. Inside its own queries they don't appear. The label is what lets a store tell the two copies apart (two series, not one series with two conflicting values), and what a query layer (a program that answers one query from several Prometheus servers, such as Thanos) uses to merge them back into one.

### Remote write

**Remote write** sends a copy of every sample, as it is appended, to another system over the Hypertext Transfer Protocol (HTTP): a Protocol Buffers message, Snappy-compressed, POSTed to the receiver's Uniform Resource Locator (URL). Prometheus 2.52 can itself be the receiver when started with `--web.enable-remote-write-receiver`, which turns on `/api/v1/write`. Large sites point remote write at a store built for it (see "Going deeper: what large sites use" below).

Remote write doesn't keep its own separate disk buffer of samples. Per the Prometheus remote write tuning page, each destination starts a **queue that reads the WAL**: it follows the WAL as Prometheus writes it, splits the samples across **shards** (parallel senders), and retries a failed send with a backoff that starts at 30 ms and doubles up to 5 s. That design decides what an outage of the receiver costs:

- **Short outage:** the queue stops advancing in the WAL, retries, and when the receiver comes back it sends the backlog. Nothing is lost.
- **Long outage:** the WAL is truncated when the head is compacted, about every two hours. The documentation says failures are retried without loss of data unless the remote endpoint remains down for more than 2 hours. Samples the queue hadn't sent by then are gone.

### Federation

**Federation** is the pull alternative: one Prometheus scrapes another's `/federate` endpoint, with `match[]` selectors saying which series it wants. The answer is the **latest** sample of each matching series, like an exporter's `/metrics`. The documentation's use cases are hierarchical (a global Prometheus collects aggregates from per-site ones) and cross-service (one team pulls a few series of another's) ([Prometheus: federation](https://prometheus.io/docs/prometheus/latest/federation/)).

Because each scrape takes only the latest value, federation fits pre-aggregated series: a handful of recording-rule results per site. Pulling every raw series turns one scrape into a copy of the whole database every interval, and it loses every sample between the federating server's scrapes. Raw history belongs in remote write.

<details class="deeper"><summary>Going deeper: Borgmon's hierarchies</summary>

Google's Borgmon, whose design influenced Prometheus, built the same hierarchy as federation does, as Google's Site Reliability Engineering (SRE) book describes. A Borgmon can collect from other Borgmon, so teams built hierarchies that follow the service's topology, aggregating and summarizing at each level and strategically discarding some data on the way up. Typically a team ran one Borgmon per cluster and a pair at the global level, and the upper tier filtered what it pulled so the global Borgmon did not fill up with every per-task series ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).

</details>

### Alertmanager clustering

Two replicas evaluate the same rules, so one outage gives two copies of each alert. The Alertmanager documentation says not to load-balance between Prometheus and its Alertmanagers but to point Prometheus at a list of all of them. So every replica sends every alert to every Alertmanager. Without coordination, each Alertmanager would page.

Alertmanagers **cluster** by **gossip**, passing what each one knows to the others in small messages (the memberlist library does it), on port 9094: `--cluster.listen-address` is where it listens, `--cluster.peer` names another member to join through, and `--cluster.advertise-address` is the address it tells the others to use. They share two things: silences, and the **notification log**, a record of which notifications each has sent.

Each member takes a **position** in the cluster, and before sending a notification it waits position × `--cluster.peer-timeout` (15 s by default). The first member sends at once; the second waits 15 seconds, reads in the notification log that the first one sent it, and stays quiet ([Alertmanager: high availability](https://prometheus.io/docs/alerting/latest/high_availability/)).

<details class="deeper"><summary>Going deeper: how the Alertmanager cluster fails open</summary>

The Alertmanager high availability documentation lists its design goals: a single view of silences and alerts from any member, surviving a cluster split-brain (members that can't reach each other and act alone) by failing open (sending anyway), and at-least-once delivery. Members share silences and the notification log by gossip using HashiCorp's memberlist library, and the state is eventually consistent: all members converge given enough time and connectivity.

During a network partition, Alertmanager prefers to send duplicate notifications rather than miss critical alerts. The documentation says these goals prioritize operational reliability and alert delivery over strict exactly-once semantics. It does not compare gossip with a consensus protocol.

</details>

That only works if the two copies of an alert are the **same alert**. Alertmanager identifies an alert by its full label set. The replicas' external labels are added to alerts too, so `replica="mon1"` and `replica="mon2"` would make two different alerts and two pages. `alert_relabel_configs` drops the label from alerts only; the documentation names this exact use, an HA pair of Prometheus servers with different external labels sending identical alerts.

### Meta-monitoring: watching the watchers

Every alert you write assumes the monitoring itself works. If Prometheus stops, no `BGPPeerDown` can fire; if Alertmanager can't reach the pager, the pages it sends go nowhere. The failure is silence, and silence looks the same as "all is well".

Two habits close the gap:

- **Monitor the monitors.** Another Prometheus scrapes each server's own metrics: `up` (is it there at all), `prometheus_tsdb_head_series` (is it ingesting), `prometheus_config_last_reload_successful`, `prometheus_rule_evaluation_failures_total`. Here `store` does that for `mon1` and `mon2`, and alerts when one is down.
- **A dead man's switch.** A rule that always fires, conventionally named `Watchdog` (`expr: vector(1)`), is routed to an outside service that expects to hear it regularly and pages when it **stops**. It tests the whole path at once: rule evaluation, Prometheus to Alertmanager, Alertmanager to the network, the receiver. The prometheus-operator runbook describes Watchdog as an alert meant to ensure that the entire alerting pipeline is functional, and names PagerDuty's Dead Man's Snitch integration as one such receiver. In this lab, `deadman` on `store` plays that service.

The two cover each other: `store`'s alert is fast and names the broken server, but it travels through the same Alertmanagers; the dead man's switch is slow, but it needs nothing of the pipeline to work.

## Part 1 — Retention and the size of the TSDB, measured

**Why.** "Keep a year of metrics" is a disk order, and nobody can place it without numbers. Prometheus's sizing rule needs two: how many samples arrive per second, and how many bytes each one costs once compressed. Both can be measured on the running server.

**How.** Ask `mon1` what it ingests, and how much disk its write-ahead log takes:

```bash on:mon1
prom 'time() - process_start_time_seconds{job="prometheus"}'
prom 'prometheus_tsdb_head_series'
prom 'rate(prometheus_tsdb_head_samples_appended_total[1m])'
ls -la /var/lib/prometheus/wal
```

```text
instance=127.0.0.1:9090 job=prometheus  42.234999895095825
__name__=prometheus_tsdb_head_series instance=127.0.0.1:9090 job=prometheus  1042
instance=127.0.0.1:9090 job=prometheus type=float  133.80226000000002
instance=127.0.0.1:9090 job=prometheus type=histogram  0
total 92
drwxr-sr-x    2 root     promethe      4096 Dec 26 01:22 .
drwxr-sr-x    1 promethe promethe      4096 Dec 26 01:22 ..
-rw-r--r--    1 root     promethe     78685 Dec 26 01:23 00000000
```

Prometheus had been up for 42 seconds: 1,042 series, about 134 samples per second so far (a 1-minute rate over less than a minute of data), and one WAL segment of 78,685 bytes. Five minutes later the same rate says 226, which is the number to plan with.

| Metric | Meaning |
|---|---|
| `prometheus_tsdb_head_series` | series in the head block now: one per unique set of labels (`node_network_transmit_bytes_total{router="r1",device="eth2"}` is one) |
| `prometheus_tsdb_head_samples_appended_total` | a counter of every sample ever written; its `rate()` is samples per second |
| `ls -la …/wal` | the WAL's segment files and their sizes: a log of every sample since the last head compaction |

The WAL isn't what a year costs: it holds about two hours, uncompressed. Blocks are what retention keeps, and a fresh server has none yet, because the head is only written out as a block after about two hours. The admin Application Programming Interface (API)'s **snapshot** writes the head out as blocks right now, into `snapshots/`, without stopping anything. `promtool tsdb list` then reads each block's metadata: its time range, how many samples, series and chunks it holds, and its size.

**Predict:** compressed blocks average 1–2 bytes per sample, according to the documentation. A snapshot of a few minutes of data: will it be close to that, or well above it?

**Task 1.** On `mon1`, set retention to 30 days or 2 gigabytes (GB), whichever limit is reached first, turn on the admin API, restart Prometheus, take a snapshot and read its blocks.

```bash on:mon1
cat > /etc/default/prometheus <<'SH'
# Prometheus's command-line flags on mon1; promctl restart applies a change
FLAGS="--config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus --web.listen-address=0.0.0.0:9090 --rules.alert.resend-delay=10s --storage.tsdb.retention.time=30d --storage.tsdb.retention.size=2GB --web.enable-admin-api"
SH
promctl restart
curl -s http://127.0.0.1:9090/api/v1/status/flags | jq -r '.data | "retention.time \(."storage.tsdb.retention.time"), retention.size \(."storage.tsdb.retention.size")"'
curl -s -X POST http://127.0.0.1:9090/api/v1/admin/tsdb/snapshot
s=$(ls -t /var/lib/prometheus/snapshots | head -1)
promtool tsdb list -r /var/lib/prometheus/snapshots/$s
promtool tsdb list /var/lib/prometheus/snapshots/$s
ls -lR /var/lib/prometheus/snapshots/$s
prom 'rate(prometheus_tsdb_head_samples_appended_total[1m])'
```

`ls -t … | head -1` picks the newest snapshot. `promtool tsdb list` prints one line per block; `-r` makes sizes and times human-readable, without it you get exact bytes and milliseconds.

| Flag | Meaning |
|---|---|
| `--config.file`, `--storage.tsdb.path` | the configuration file and the data directory |
| `--web.listen-address=0.0.0.0:9090` | listen on every address, so `mon2` and `store` can reach it later |
| `--rules.alert.resend-delay=10s` | how often a firing alert is re-sent to Alertmanager (default 1 minute); lab-scaled, used in Part 6 |
| `--storage.tsdb.retention.time=30d` | delete blocks older than 30 days (default 15 days) |
| `--storage.tsdb.retention.size=2GB` | also delete the oldest blocks once blocks, WAL and head chunks pass 2 GB |
| `--web.enable-admin-api` | turn on `/api/v1/admin/…` (snapshots, deleting series); off by default because it can delete data |

`promctl` is this lab's small wrapper: it reads `FLAGS` from `/etc/default/prometheus` and starts, stops, restarts or reloads (SIGHUP) Prometheus with them. Restarting loses nothing: Prometheus replays the WAL on start.

```text
retention.time 30d, retention.size 2GiB
{"status":"success","data":{"name":"20261226T012723Z-5b10160972e46ee7"}}
BLOCK ULID                  MIN TIME                       MAX TIME                       DURATION     NUM SAMPLES  NUM CHUNKS   NUM SERIES   SIZE
01MAQZBBARS4JHS2V1DESVEBP1  2026-12-26 01:22:52 +0000 UTC  2026-12-26 01:27:22 +0000 UTC  4m29.998s    58697        1158         1158         208KiB910B
BLOCK ULID                  MIN TIME       MAX TIME       DURATION     NUM SAMPLES  NUM CHUNKS   NUM SERIES   SIZE
01MAQZBBARS4JHS2V1DESVEBP1  1798248172666  1798248442664  4m29.998s    58697        1158         1158         213902
/var/lib/prometheus/snapshots/20261226T012723Z-5b10160972e46ee7:
total 4
drwxr-sr-x    3 root     promethe      4096 Dec 26 01:27 01MAQZBBARS4JHS2V1DESVEBP1

/var/lib/prometheus/snapshots/20261226T012723Z-5b10160972e46ee7/01MAQZBBARS4JHS2V1DESVEBP1:
total 132
drwxr-sr-x    2 root     promethe      4096 Dec 26 01:27 chunks
-rw-r--r--    1 root     promethe    120374 Dec 26 01:27 index
-rw-r--r--    1 root     promethe       276 Dec 26 01:27 meta.json
-rw-r--r--    1 root     promethe         9 Dec 26 01:27 tombstones

/var/lib/prometheus/snapshots/20261226T012723Z-5b10160972e46ee7/01MAQZBBARS4JHS2V1DESVEBP1/chunks:
total 96
-rw-r--r--    1 root     promethe     93243 Dec 26 01:27 000001
instance=127.0.0.1:9090 job=prometheus type=float  226
instance=127.0.0.1:9090 job=prometheus type=histogram  0
```

### What happened

The flags now say 30 days and 2 GiB (Prometheus reads `2GB` as 2 × 2^30 bytes, and its metric `prometheus_tsdb_retention_limit_bytes` says 2147483648). The snapshot wrote the whole head, 4 minutes 30 seconds of it, as one block: 58,697 samples of 1,158 series in 213,902 bytes.

That is 3.6 bytes per sample, above the documentation's 1–2. The listing shows why: the `index`, the list of every series and its labels, is 120,374 bytes, more than half the block, because 1,158 series are listed whatever the block's length. The `chunks` file, the compressed samples themselves, is 93,243 bytes: 1.6 bytes per sample, inside the documented range. In a two-hour block, and much more so in the larger blocks Prometheus compacts them into, the index is a small share.

Now the sizing rule, with this server's numbers: 226 samples per second × 30 days (2,592,000 seconds) × 1.6 bytes ≈ 0.94 GB of blocks, plus the WAL. The 2 GB limit is above that, so time retention will normally be the one that triggers; size retention is the safety net if ingestion doubles. One more router like `r1` adds about 32 samples per second (162 per scrape every 5 seconds).

```show
title: Sizing mon1's disk from its own numbers
text: "The documentation's rule, filled in with this lab's measurements."
simplifies: "One block of the snapshot; the index, metadata and tombstone files are counted inside its size."
scene:
  type: terminal
  host: "mon1"
  prompt: "#"
  from: "auto-observability-scale, capture after Task 1 (Prometheus 2.52.0, promtool)"
simulate:
  - caption: "The snapshot's block: 58,697 samples in 213,902 bytes. Divided, 3.6 bytes per sample, more than the documentation's 1–2."
    run:
      cmd: promtool tsdb list /var/lib/prometheus/snapshots/$s
      out: "01MAQZBBARS4JHS2V1DESVEBP1  …  4m29.998s    58697        1158         1158         213902"
      hl: {"58697": info, "213902": info}
  - caption: "Half the block is the index, the list of 1,158 series. The compressed samples are the chunks file: 93,243 bytes, 1.6 bytes per sample."
    run:
      cmd: ls -lR /var/lib/prometheus/snapshots/$s
      out: "-rw-r--r--    1 root     promethe    120374 Dec 26 01:27 index\n-rw-r--r--    1 root     promethe     93243 Dec 26 01:27 000001"
      hl: {"120374": warn, "93243": ok}
  - caption: "The rate: 226 samples per second. 226 × 2,592,000 s × 1.6 bytes ≈ 0.94 GB for 30 days, under the 2 GB size limit."
    run:
      cmd: prom 'rate(prometheus_tsdb_head_samples_appended_total[1m])'
      out: "instance=127.0.0.1:9090 job=prometheus type=float  226"
      hl: {"226": ok}
```

```quiz
question: "Why does a snapshot of a few minutes cost more bytes per sample than the documentation's 1–2?"
choices:
  - text: "The block's index lists every series whatever the block's length, so a short block spreads it over few samples"
    correct: true
    why: "The chunks alone cost 1.6 bytes per sample here, inside the documented range; the index was more than half of the block."
  - text: "The snapshot copies the WAL uncompressed"
    why: "A snapshot writes blocks, compressed like any other block; the WAL isn't part of it."
  - text: "The admin API turns compression off"
    why: "It only adds endpoints; the storage format is unchanged."
```

```quiz
question: "mon1 has retention.time 30d and retention.size 2GB. A traffic increase means 2 GB is reached after 20 days. What does Prometheus keep?"
choices:
  - text: "About 20 days: whichever limit triggers first wins, and the oldest blocks go"
    correct: true
    why: "The documentation: with both set, whichever triggers first is used."
  - text: "30 days, and it stops ingesting at 2 GB"
    why: "Prometheus never stops ingesting for retention; it deletes old blocks."
  - text: "30 days; retention.size is only a warning"
    why: "Size retention deletes blocks just as time retention does."
```

## Part 2 — Two replicas of the same Prometheus

**Why.** `mon1` is a single point of failure. While it reboots for an upgrade, no rule is evaluated and no alert can fire. The Prometheus way to fix that is not a cluster but a twin: a second server, `mon2`, that does exactly the same work.

**How.** `mon2` already has a copy of `mon1`'s configuration, scrape jobs and rules; nobody ever started it. Each replica gets one difference, an **external label** naming it:

```yaml
global:
  scrape_interval: 5s
  evaluation_interval: 5s
  external_labels:
    replica: mon1        # mon2 on mon2
```

```show
title: Two replicas, one router
text: "Simulated. Both replicas scrape r1's exporters on their own schedule; neither knows the other exists."
simplifies: "Only r1's node_exporter scrape; the other targets and the replies' contents are left out."
simulate:
  - path: [mon1, r1]
    label: GET /metrics (mon1)
    color: "#1c7ed6"
    every: 5
    count: 3
  - path: [mon2, r2, r1]
    label: GET /metrics (mon2)
    color: "#e8590c"
    at: 1.3
    every: 5
    count: 3
```

**Predict:** both replicas scrape `r1` every 5 seconds. Will they read the same value of `r1`'s `eth2` byte counter at the same moment?

**Task 2.** On `mon1`, add the external label and reload. Then on `mon2`, write the same file (the block uses the host's name, so it is the same paste), give it `mon1`'s flags, and start it.

```bash on:mon1
cat > /etc/prometheus/prometheus.yml <<YML
global:
  scrape_interval: 5s
  evaluation_interval: 5s
  external_labels:
    replica: $(hostname)
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_config_files:
  - /etc/prometheus/scrape/*.yml
YML
promtool check config /etc/prometheus/prometheus.yml
promctl apply
```

```bash on:mon2
cat > /etc/prometheus/prometheus.yml <<YML
global:
  scrape_interval: 5s
  evaluation_interval: 5s
  external_labels:
    replica: $(hostname)
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_config_files:
  - /etc/prometheus/scrape/*.yml
YML
cat > /etc/default/prometheus <<'SH'
# Prometheus's command-line flags on mon2; promctl restart applies a change
FLAGS="--config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus --web.listen-address=0.0.0.0:9090 --rules.alert.resend-delay=10s --storage.tsdb.retention.time=30d --storage.tsdb.retention.size=2GB --web.enable-admin-api"
SH
promtool check config /etc/prometheus/prometheus.yml
promctl apply
```

`<<YML` without quotes lets the shell fill in `$(hostname)`. `scrape_config_files` reads the scrape jobs from separate files, so both replicas share `/etc/prometheus/scrape/routers.yml` unchanged. `promctl apply` reloads a running Prometheus and starts a stopped one.

Now compare what the two replicas saw, from `mon2`:

```bash on:mon2
prom 'up{job="routers"}'
for h in 192.168.1.10 192.168.2.10; do
  echo "$h $(curl -s --get --data-urlencode 'query=timestamp(up{job="routers",router="r1"})' http://$h:9090/api/v1/query | jq -r '.data.result[0].value[1]') $(curl -s --get --data-urlencode 'query=node_network_transmit_bytes_total{router="r1",device="eth2"}' http://$h:9090/api/v1/query | jq -r '.data.result[0].value[1]')"
done
```

`timestamp(…)` returns when the sample was scraped, in Unix seconds; the second query is the counter's value at that scrape. Then the series' recorded rate, as each replica computed it:

```bash on:mon2
for h in 192.168.1.10 192.168.2.10; do
  curl -s --get --data-urlencode 'query=instance_device:node_network_transmit_bits:rate1m{router="r1",device="eth2"}' http://$h:9090/api/v1/query | jq -c '.data.result[] | {metric, value}'
done
```

```text
__name__=up instance=10.255.0.3:9100 job=routers router=r3  1
__name__=up instance=10.255.0.2:9100 job=routers router=r2  1
__name__=up instance=10.255.0.1:9100 job=routers router=r1  1
192.168.1.10 1798248705.631 105044
192.168.2.10 1798248706.94 105044
{"metric":{"__name__":"instance_device:node_network_transmit_bits:rate1m","device":"eth2","instance":"10.255.0.1:9100","job":"routers","router":"r1"},"value":[1798248716.497,"1467.5442743372487"]}
{"metric":{"__name__":"instance_device:node_network_transmit_bits:rate1m","device":"eth2","instance":"10.255.0.1:9100","job":"routers","router":"r1"},"value":[1798248716.533,"1403.0545454545454"]}
```

### What happened

`mon2` scrapes all three routers. The two replicas scraped `r1` 1.3 seconds apart (….631 and ….94): each keeps its own schedule. Both read 105,044 bytes, because nothing left `r1 eth2` in between, but their rates differ, 1,467 against 1,403 bit/s: each replica's 1-minute window holds different scrapes. Neither is wrong. Two replicas are two independent samplers of the same counters, never identical copies, which is why a query layer that merges them picks one replica's series instead of averaging.

Notice what the queries didn't show: no `replica` label. External labels aren't stored with the series; a replica's own queries never see them. They are added when the series leave the server, which the next Part shows. On `r1`, `ss -tn` showed two established connections to `node_exporter`'s port 9100, one from `192.168.1.10` and one from `192.168.2.10`; `traceroute` from `mon2` reaches `r1` through `r2` (`192.168.2.1`).

```quiz
question: "Inside mon1's own queries, the series have no replica label. Where does replica: mon1 appear?"
choices:
  - text: "On everything mon1 sends out: remote write, federation and alerts"
    correct: true
    why: "External labels are added when the server talks to external systems, so a store or Alertmanager can tell the copies apart."
  - text: "On every series in mon1's database"
    why: "They aren't stored; mon1's own queries show the series without it."
  - text: "Only in Grafana"
    why: "Grafana reads queries; the label is added on the way out of Prometheus."
```

```quiz
question: "mon1 and mon2 report different rates for r1 eth2 (1,467 and 1,403 bit/s). Is one of them wrong?"
choices:
  - text: "No: each rate is computed from that replica's own scrapes, taken at other moments; both are true measurements"
    correct: true
    why: "Replicas are independent samplers of the same counter, which is why a query layer deduplicates them instead of averaging."
  - text: "Yes, mon2 started later, so its counter is behind"
    why: "The counter lives on r1; mon2 reads the same counter, just at other instants."
  - text: "Yes, they should be synchronized by Alertmanager"
    why: "Nothing synchronizes Prometheus replicas' scrapes; they are deliberately independent."
```

## Part 3 — A long-term store by remote write

**Why.** Each replica keeps 30 days on its own disk, and to see a whole year, or both replicas' data in one place, you need a store that outlives them. Here it is a third Prometheus, `store`, that accepts remote write. The real question this Part answers is what happens to samples while the store is down.

```show
title: "Remote write: live on r3–store"
text: "Live: remote write's HTTP POSTs to store:9090 on r3–store, after Task 3. Each one carries a batch of samples, Snappy-compressed Protocol Buffers."
live:
  link: r3:eth3
  filter: tcp port 9090
  label: POST /api/v1/write
  color: "#1c7ed6"
  after: 3
simulate:
  - path: [mon1, r1, r3, store]
    label: POST /api/v1/write
    color: "#1c7ed6"
    every: 2
    count: 3
  - path: [mon2, r2, r3, store]
    label: POST /api/v1/write
    color: "#1c7ed6"
    at: 1
    every: 2
    count: 3
```

**Task 3.** On `store`, start a Prometheus that accepts remote write, keeps 90 days, and scrapes the three Prometheus servers' own metrics. Then on `mon1` and on `mon2`, add `remote_write`.

```bash on:store
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['192.168.1.10:9090']
        labels: {monitor: mon1}
      - targets: ['192.168.2.10:9090']
        labels: {monitor: mon2}
      - targets: ['127.0.0.1:9090']
        labels: {monitor: store}
YML
cat > /etc/default/prometheus <<'SH'
# Prometheus's command-line flags on store; promctl restart applies a change
FLAGS="--config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus --web.listen-address=0.0.0.0:9090 --rules.alert.resend-delay=10s --storage.tsdb.retention.time=90d --web.enable-remote-write-receiver"
SH
promtool check config /etc/prometheus/prometheus.yml
promctl apply
```

`--web.enable-remote-write-receiver` turns on `/api/v1/write`. The `prometheus` job is meta-monitoring, which Part 6 uses: `store` scrapes each server's own `/metrics`, with a `monitor` label naming it.

```bash on:mon1
cat > /etc/prometheus/prometheus.yml <<YML
global:
  scrape_interval: 5s
  evaluation_interval: 5s
  external_labels:
    replica: $(hostname)
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_config_files:
  - /etc/prometheus/scrape/*.yml
remote_write:
  - url: http://192.168.3.10:9090/api/v1/write
YML
promtool check config /etc/prometheus/prometheus.yml
promctl reload
```

Paste the same block on `mon2`. Then, on `store`:

```bash on:store
prom 'count by (replica) (up{job="routers"})'
prom 'up{job="routers",router="r1"}'
```

```bash on:mon1
prom '{__name__=~"prometheus_remote_storage_.*"}'
prom 'rate(prometheus_remote_storage_samples_total[1m])'
```

```text
replica=mon1  3
replica=mon2  3
__name__=up instance=10.255.0.1:9100 job=routers replica=mon1 router=r1  1
__name__=up instance=10.255.0.1:9100 job=routers replica=mon2 router=r1  1
```

On `mon1`, the queue's own metrics (selected lines of `prom '{__name__=~"prometheus_remote_storage_.*"}'`) and its rate:

```text
__name__=prometheus_remote_storage_bytes_total instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  2224119
__name__=prometheus_remote_storage_samples_failed_total instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  0
__name__=prometheus_remote_storage_samples_pending instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  0
__name__=prometheus_remote_storage_samples_retried_total instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  14220
__name__=prometheus_remote_storage_samples_total instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  122430
__name__=prometheus_remote_storage_shard_capacity instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  10000
__name__=prometheus_remote_storage_shards instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  1
instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  246.6
```

### What happened

`store` holds every router series twice, once per replica, told apart by the `replica` label that each replica added on the way out. `mon1`'s queue has sent 122,430 samples in 2.2 MB, about 18 bytes per sample on the wire, against 1.6 on disk: each request carries every sample's full label set, Snappy-compressed. It sends about 247 samples per second, keeping up with the 237 `mon1` ingests, and none are pending.

`samples_retried_total` is already 14,220. That is from the minutes between `mon1`'s reload and `store`'s start: the queue tried, got "connection refused", backed off and tried again, and `samples_failed_total` stayed 0. On `r3`, `tcpdump` showed the writes arriving at `store` as ordinary Transmission Control Protocol (TCP) segments to port 9090, up to 1,448 bytes of payload each.

### The store goes down

**Predict:** `store` stops for a minute. `mon1` keeps scraping. When `store` comes back, will its graph of `r1` have a one-minute hole?

**Task 4.** On `store`, stop Prometheus. On `mon1`, watch the remote write queue while it is down, then start `store` again and look for the gap.

```bash on:store
promctl stop
```

```bash on:mon1
for i in 1 2 3; do
  sleep 15; echo "== $(date +%T)"
  prom '{__name__=~"prometheus_remote_storage_(samples_pending|samples_retried_total|samples_failed_total|shards)"}'
done
```

```text
== 01:40:46
__name__=prometheus_remote_storage_samples_failed_total instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  0
__name__=prometheus_remote_storage_samples_pending instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  4744
__name__=prometheus_remote_storage_samples_retried_total instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  24894
__name__=prometheus_remote_storage_shards instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  1
== 01:41:01
__name__=prometheus_remote_storage_samples_failed_total instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  0
__name__=prometheus_remote_storage_samples_pending instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  8302
__name__=prometheus_remote_storage_samples_retried_total instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  28452
__name__=prometheus_remote_storage_shards instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  1
== 01:41:17
__name__=prometheus_remote_storage_samples_failed_total instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  0
__name__=prometheus_remote_storage_samples_pending instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  11860
__name__=prometheus_remote_storage_samples_retried_total instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  32010
__name__=prometheus_remote_storage_shards instance=127.0.0.1:9090 job=prometheus remote_name=2b376f url=http://192.168.3.10:9090/api/v1/write  1
```

`store` was stopped at 01:40:27.

```bash on:store
promctl start
sleep 20
prom 'count_over_time(up{replica="mon1",job="routers",router="r1"}[2m])'
prom 'count_over_time(up{monitor="mon1",job="prometheus"}[2m])'
```

`count_over_time(…[2m])` counts the samples in the last 2 minutes: 24 if nothing is missing, at one every 5 seconds. The first query counts samples that came by remote write, the second samples `store` scraped itself.

```text
instance=10.255.0.1:9100 job=routers replica=mon1 router=r1  23
instance=192.168.1.10:9090 job=prometheus monitor=mon1  13
```

The second line was asked about half a minute after the first; its window covers the outage too. And on `mon1`, 50 seconds after the start (`prom '{__name__=~"prometheus_remote_storage_(samples_pending|samples_failed_total)"}'`, shortened):

```text
…samples_failed_total … 0
…samples_pending … 529
```

```show
title: A minute without the store, against the clock
text: "One row per part of the path, one column per moment of this run."
simplifies: "Four moments of the outage; the retries every few seconds and the samples' batches are left out."
scene:
  type: lanes
  from: "auto-observability-scale, Task 4 output in this README (Prometheus 2.52.0)"
  lanes: [{scr: mon1 scrapes}, {wal: "mon1's WAL"}, {q: queue}, {st: store}]
  slots: [{t0: "01:40:27"}, {t1: "01:41:17"}, {t2: "01:41:25"}, {t3: "01:42:14"}]
  items:
    - {id: s0, lane: st, at: t0, text: stopped, hidden: true}
    - {id: c1, lane: scr, at: t1, text: "scraping, 226/s", hidden: true}
    - {id: w1, lane: wal, at: t1, text: "every sample kept", hidden: true}
    - {id: q1, lane: q, at: t1, text: "11,860 pending, 0 failed", hidden: true}
    - {id: s2, lane: st, at: t2, text: started, hidden: true}
    - {id: q3, lane: q, at: t3, text: "529 pending", hidden: true}
    - {id: s3, lane: st, at: t3, text: "23 of 24 samples", hidden: true}
simulate:
  - caption: "01:40:27: store's Prometheus stops. mon1's next POST to /api/v1/write is refused."
    pins: {now: t0}
    add: [s0]
  - caption: "50 seconds later mon1 still scrapes and writes every sample to its WAL. The queue has 11,860 samples pending, retried with backoff, and none failed."
    pins: {now: t1}
    add: [c1, w1, q1]
  - caption: "01:41:25: store starts again, replays its own WAL and is ready in under a second."
    pins: {now: t2}
    add: [s2]
  - caption: "The queue catches up: 529 pending, and store has 23 of the 24 samples it should have for the last 2 minutes. No hole."
    pins: {now: t3}
    add: [q3, s3]
```

### What happened

No hole. While `store` was down for 58 seconds, `mon1`'s queue went on reading its WAL: `samples_pending` grew by about 3,560 every 15 seconds, which is 237 per second, exactly what `mon1` ingests. Each failed POST was retried, so `samples_retried_total` climbed, and `samples_failed_total` stayed 0. When `store` came back, the queue sent the backlog, and 20 seconds later `store` had 23 of the 24 samples of `r1`'s `up` for the 2 minutes that included the outage.

`store`'s own scrapes are different: for the minute it was down nobody scraped `mon1`'s `/metrics` on its behalf, so that series has only 13 of 24 samples. Remote write closes the gap because the sender keeps the data; scraping can't, because a scrape that didn't happen has nothing to resend.

How long can the store stay away? As long as the queue's position is still in the WAL. The documentation says remote write retries without loss of data unless the remote endpoint stays down for more than 2 hours, because the WAL is truncated after each head compaction. Past that, the unsent samples are gone from the queue, though `mon1`'s own blocks still have them.

```quiz
question: "store was down for one minute and came back with no gap. What would have happened after three hours down?"
choices:
  - text: "Samples older than the WAL's last truncation, about two hours, were never sent and are lost from store; mon1 still has them locally"
    correct: true
    why: "The queue reads the WAL; once a head compaction truncates it, unsent samples are gone from the queue, though mon1's own blocks keep them."
  - text: "Nothing: the queue keeps samples in memory until the store returns"
    why: "The queue holds only a bounded number of samples in memory (capacity 10,000 per shard here); the WAL is the real buffer."
  - text: "mon1 stops scraping to protect the queue"
    why: "Scraping never waits for remote write; ingestion carries on and the queue falls behind."
```

```quiz
question: "Why did mon1 and mon2 both send r1's series to store, and why don't they collide?"
choices:
  - text: "Each replica writes its own copy, and the replica external label makes them two different series"
    correct: true
    why: "Without the label, two writers would send different values for one series and store would reject one as out of order or duplicate."
  - text: "store merges them into one series automatically"
    why: "A plain Prometheus receiver stores what it gets; merging is what a query layer such as Thanos's querier adds."
  - text: "Only mon1 sends; mon2 is a standby"
    why: "Both replicas are active and both send, which is why store holds every router series twice, once per replica."
```

## Part 4 — Federation for a site view

**Why.** A site manager wants one small Prometheus with the totals per router for the whole site, cheap to keep for a long time. That is the use federation was made for: a Prometheus that scrapes other Prometheus servers' `/federate` endpoint and takes only the series it names.

**How.** `/federate?match[]=<selector>` answers with the latest sample of every series that matches, in the same text format as an exporter. Two selectors on `mon1`, compared from `store`:

```bash on:store
for m in '{__name__=~"router:.*"}' '{__name__=~".+"}'; do
  echo "$m: $(curl -s -G --data-urlencode "match[]=$m" http://192.168.1.10:9090/federate | grep -vc '^#') series, $(curl -s -G --data-urlencode "match[]=$m" http://192.168.1.10:9090/federate | wc -c) bytes"
done
curl -s -G --data-urlencode 'match[]={__name__=~"router:.*"}' http://192.168.1.10:9090/federate
```

`-G --data-urlencode` puts the selector in the URL's query string, encoded; `grep -vc '^#'` counts the lines that aren't `# TYPE` comments, one per series.

```text
{__name__=~"router:.*"}: 3 series, 393 bytes
{__name__=~".+"}: 1209 series, 184638 bytes
# TYPE router:node_network_transmit_bits:rate1m untyped
router:node_network_transmit_bits:rate1m{router="r1",instance="",replica="mon1"} 154947.63636363635 1798249908819
router:node_network_transmit_bits:rate1m{router="r2",instance="",replica="mon1"} 91645.65984217607 1798249908819
router:node_network_transmit_bits:rate1m{router="r3",instance="",replica="mon1"} 200135.2727272727 1798249908819
```

Each line is a series, its latest value and its timestamp in milliseconds. The `replica="mon1"` label is the external label, added on the way out, as for remote write.

```show
title: One scrape of /federate
text: "The site view asks mon1 only for the recording rules' per-router series."
simplifies: "One scrape; the HTTP headers and the TYPE lines are left out."
scene:
  type: ladder
  from: "auto-observability-scale, Part 4 output in this README (Prometheus 2.52.0)"
  parties: [{site: "store :9091 (site)"}, {mon1: "mon1 :9090"}]
simulate:
  - caption: "Every 15 seconds the site view sends one GET to mon1, naming the series it wants."
    send:
      - from: site
        to: mon1
        label: "GET /federate (router:*)"
  - caption: "mon1 answers with the latest sample of each matching series, with its replica external label: 3 series, 393 bytes."
    send:
      - from: mon1
        to: site
        label: "3 series, 393 bytes"
        pdu: {proto: text exposition, series: "router:…:rate1m × 3", labels: "router, replica=mon1"}
  - caption: "The same request for every series would return 1,209 series and 184,638 bytes every 15 seconds, and still only their latest samples."
    mark: {mon1: "all: 1209 series"}
```

**Task 5.** On `store`, start a second Prometheus, the site view, on port 9091. It federates the per-router aggregates from `mon1` every 15 seconds.

```bash on:store
mkdir -p /var/lib/prometheus-site
cat > /etc/prometheus/site.yml <<'YML'
global:
  scrape_interval: 15s
scrape_configs:
  - job_name: federate
    honor_labels: true
    metrics_path: /federate
    params:
      'match[]': ['{__name__=~"router:.*"}']
    static_configs:
      - targets: ['192.168.1.10:9090']
YML
cat > /etc/default/prometheus-site <<'SH'
# the site view's command-line flags; promctl restart site applies a change
PORT=9091
FLAGS="--config.file=/etc/prometheus/site.yml --storage.tsdb.path=/var/lib/prometheus-site --web.listen-address=0.0.0.0:9091"
SH
promtool check config /etc/prometheus/site.yml
promctl apply site
sleep 35
PROM=http://127.0.0.1:9091 prom 'router:node_network_transmit_bits:rate1m'
```

| Setting | Meaning |
|---|---|
| `metrics_path: /federate` | scrape the federation endpoint instead of `/metrics` |
| `params: 'match[]'` | the selector, sent as `?match[]=…`; several may be listed |
| `honor_labels: true` | keep the labels as `mon1` sends them (`router`, `replica`) instead of overwriting `job` and `instance` with the site view's own; the documentation recommends it for federation |
| `promctl apply site` | the wrapper with a name reads `/etc/default/prometheus-site` and runs a second Prometheus |
| `PROM=…:9091 prom …` | the `prom` helper asks the Prometheus at `$PROM` instead of `:9090` |

```text
__name__=router:node_network_transmit_bits:rate1m job=federate replica=mon1 router=r1  95686.4
__name__=router:node_network_transmit_bits:rate1m job=federate replica=mon1 router=r2  91236.30809513418
__name__=router:node_network_transmit_bits:rate1m job=federate replica=mon1 router=r3  140197.24353612858
```

And how many samples each server holds of `r1`'s series for the last minute, the site view first, then `mon1`:

```bash on:store
PROM=http://127.0.0.1:9091 prom 'count_over_time(router:node_network_transmit_bits:rate1m{router="r1"}[1m])'
PROM=http://192.168.1.10:9090 prom 'count_over_time(router:node_network_transmit_bits:rate1m{router="r1"}[1m])'
```

```text
job=federate replica=mon1 router=r1  4
router=r1  12
```

### What happened

The site view has the three per-router series, with `mon1`'s labels kept (`router`, `replica`) because of `honor_labels`, and `job="federate"` added, since the recorded series had no `job` of their own. The empty `instance=""` in `/federate`'s answer is how `mon1` says the aggregate belongs to no one target; an empty label is the same as no label, so it disappears.

The price shows in the sample counts: `mon1` records `r1`'s series 12 times a minute, the site view keeps 4, one per federation scrape. Federation copies a series' latest value at each scrape and nothing in between. For three aggregates a site manager graphs over months, that is fine.

For raw series it would be the wrong tool: the whole database, 1,209 series and 185 kilobytes (KB) here, sent every 15 seconds and still missing two samples in three. Raw history goes to a store by remote write, as in Part 3. This last point is reasoning from the measurements, not a documentation rule: the documentation presents federation for hierarchical and cross-service views.

```quiz
question: "The site view scrapes /federate every 15 s, mon1 records router:… every 5 s. What does the site view keep?"
choices:
  - text: "One sample in three: each scrape takes only the latest value, and the two in between are never fetched"
    correct: true
    why: "Federation is a scrape of current values; anything between two scrapes is lost to the federating server."
  - text: "All three, because /federate returns the last 15 seconds"
    why: "It returns the latest sample of each series, not a range."
  - text: "None, because honor_labels drops them"
    why: "honor_labels only decides whose labels win; the samples arrive."
```

```quiz
question: "Why not federate every series ({__name__=~\".+\"}) to build a global view?"
choices:
  - text: "Each scrape becomes a copy of the whole database, it grows with every target, and it still loses the samples between scrapes; remote write sends every sample instead"
    correct: true
    why: "Federation suits a few aggregates; raw history belongs in remote write to a store."
  - text: "/federate refuses selectors that match everything"
    why: "It accepts them, as the output above shows; it is just the wrong tool."
  - text: "Federated series can't be queried"
    why: "They are ordinary series in the federating server."
```

## Part 5 — Two Alertmanagers, one page

**Why.** Two replicas means two copies of every alert, and an Alertmanager that dies with its host means no pages at all. The answer is two Alertmanagers, clustered, each receiving every alert from both replicas, sending one notification between them.

```show
title: "Alertmanager gossip on r1–r2"
text: "Live: the two Alertmanagers' cluster traffic (TCP and UDP port 9094) crossing r1–r2, after Task 6. Simulate shows one outage reaching both and paging once."
live:
  link: r1:eth1
  filter: port 9094
  label: gossip
  color: "#2b8a3e"
  after: 6
simulate:
  - path: [mon1, r1, r2, mon2]
    label: gossip (UDP 9094)
    color: "#2b8a3e"
    every: 2
    count: 3
  - path: [mon1, r1, r3, store]
    label: one page
    color: "#c2255c"
    at: 3
    count: 1
```

**Predict:** with both Alertmanagers clustered and both replicas sending, how many lines will `r3`'s BGP outage put in the pager's log, and from which address?

**Task 6.** On `mon1` and on `mon2`, write Alertmanager's route to the pager on `store`, start Alertmanager clustered with the other host's, and point Prometheus at both Alertmanagers, dropping the `replica` label from alerts. Then break `r3`'s BGP session to `r1` for 50 seconds.

```bash on:mon1
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, router]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
receivers:
  - name: pager
    webhook_configs:
      - url: http://192.168.3.10:9099/
        send_resolved: true
YML
amtool check-config /etc/alertmanager/alertmanager.yml
case $(hostname) in
  mon1) me=192.168.1.10; peer=192.168.2.10 ;;
  mon2) me=192.168.2.10; peer=192.168.1.10 ;;
esac
cat > /etc/default/alertmanager <<SH
# Alertmanager's command-line flags on $(hostname); amctl restart applies a change
FLAGS="--config.file=/etc/alertmanager/alertmanager.yml --storage.path=/var/lib/alertmanager --web.listen-address=0.0.0.0:9093 --cluster.listen-address=$me:9094 --cluster.advertise-address=$me:9094 --cluster.peer=$peer:9094"
SH
amctl restart
cat > /etc/prometheus/prometheus.yml <<YML
global:
  scrape_interval: 5s
  evaluation_interval: 5s
  external_labels:
    replica: $(hostname)
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_config_files:
  - /etc/prometheus/scrape/*.yml
remote_write:
  - url: http://192.168.3.10:9090/api/v1/write
alerting:
  alert_relabel_configs:
    - action: labeldrop
      regex: replica
  alertmanagers:
    - static_configs:
        - targets: ['192.168.1.10:9093', '192.168.2.10:9093']
YML
promtool check config /etc/prometheus/prometheus.yml
promctl reload
```

Paste the same block on `mon2`: the `case` picks each host's own address and its peer's.

| Setting | Meaning |
|---|---|
| `--cluster.listen-address=$me:9094` | where this Alertmanager listens for its peers (default `0.0.0.0:9094`); here only on `eth1`, not the lab's management network |
| `--cluster.advertise-address` | the address it tells peers to reach it on |
| `--cluster.peer=$peer:9094` | a member to join through; repeat the flag for more |
| `alert_relabel_configs` / `labeldrop` `replica` | remove the `replica` label from alerts only (remote write keeps it), so both replicas' copies are the same alert |
| `alertmanagers: targets` | every Alertmanager, not a load balancer in front of them |

```bash on:mon1
curl -s http://127.0.0.1:9093/api/v2/status | jq -c '.cluster | {status, peers: [.peers[].address]}'
curl -s http://127.0.0.1:9090/api/v1/alertmanagers | jq -c '.data.activeAlertmanagers'
```

```text
{"status":"ready","peers":["192.168.1.10:9094","192.168.2.10:9094"]}
[{"url":"http://192.168.1.10:9093/api/v2/alerts"},{"url":"http://192.168.2.10:9093/api/v2/alerts"}]
```

Now the outage. On `r3`, shut the session, wait 50 seconds (`for:` is 20), and bring it back:

```on:r3
configure terminal
router bgp 65000
 neighbor 10.255.0.1 shutdown
end
```

```on:r3
configure terminal
router bgp 65000
 no neighbor 10.255.0.1 shutdown
end
```

```bash on:store
sleep 40
jq -c '{received, status, alertname, from, replica: .labels.replica}' /var/log/pager.jsonl
```

The pager records `from`, the address that posted each message, so you can see which Alertmanager sent it.

```text
{"received":"01:53:19","status":"firing","alertname":"BGPPeerDown","from":"192.168.1.10","replica":null}
{"received":"01:53:49","status":"resolved","alertname":"BGPPeerDown","from":"192.168.1.10","replica":null}
```

Then each Alertmanager's own count of notifications sent, and its position in the cluster:

```bash on:mon1
curl -s 127.0.0.1:9093/metrics | grep -E '^alertmanager_(notifications_total\{integration="webhook"|cluster_members|peer_position)'
```

```text
alertmanager_cluster_members 2
alertmanager_notifications_total{integration="webhook"} 2
alertmanager_peer_position 0
```

The same on `mon2`:

```text
alertmanager_cluster_members 2
alertmanager_notifications_total{integration="webhook"} 0
alertmanager_peer_position 1
```

### What happened

One firing line and one resolved line, both from `192.168.1.10`, `mon1`'s Alertmanager, and without a `replica` label. Four copies of the alert went in (two replicas, each sending to two Alertmanagers), and one page came out.

Two mechanisms did it. `alert_relabel_configs` removed `replica`, so `mon1`'s and `mon2`'s copies have identical labels and each Alertmanager sees one alert, not two. Then the cluster decided who sends: `mon1`'s Alertmanager is at `peer_position 0` and notified at once; `mon2`'s, at position 1, waited one peer timeout (15 seconds), found the notification already in the shared notification log, gossiped from `mon1`, and sent nothing (`notifications_total` 0). On `r1`, `tcpdump -ni eth1 port 9094` showed the gossip: User Datagram Protocol (UDP) messages of 110 and 19 bytes between `192.168.1.10` and `192.168.2.10` every 2 seconds.

In a trial run of the same outage with `alert_relabel_configs` removed from both replicas, the pager got two firing lines in the same second, both from `mon1`'s Alertmanager: one notification carrying two different alerts, `mon1`'s copy and `mon2`'s.

```quiz
question: "Without alert_relabel_configs, the two Alertmanagers are clustered but the pager gets two lines per page. Why?"
choices:
  - text: "The replica label makes mon1's and mon2's copies two different alerts, so there is nothing to deduplicate"
    correct: true
    why: "Alertmanager identifies an alert by its full label set; clustering only stops two members sending the same notification."
  - text: "Clustering only works with three members"
    why: "Two members gossip fine; the cluster status above says ready with 2 peers."
  - text: "Each Alertmanager has its own receiver"
    why: "Both use the same configuration and the same pager URL."
```

```quiz
question: "Why must Prometheus send every alert to both Alertmanagers instead of one behind a load balancer?"
choices:
  - text: "So any one Alertmanager can fail without losing an alert; the cluster, not Prometheus, makes sure only one of them notifies"
    correct: true
    why: "The Alertmanager documentation says to point Prometheus at all instances, not a load balancer."
  - text: "A load balancer would duplicate the alerts"
    why: "It would send each alert to one member; if that member fails before notifying, the alert is lost."
  - text: "Alertmanagers can't receive alerts from each other"
    why: "They gossip silences and the notification log, not alerts; that is why each needs every alert from Prometheus."
```

## Part 6 — Watching the watchers

**Why.** Every page so far depends on Prometheus, Alertmanager and the network all working. When the monitoring itself fails, it fails silently, and silence reads as "all is well". This Part adds two checks that don't depend on what they check.

**How.** First, a rule on both replicas that always fires, and a route that sends it every 30 seconds to `deadman` on `store` (lab-scaled; Implementation notes). `deadman` pages if 90 seconds pass without one. Second, `store` already scrapes the replicas' own metrics (Part 3); a rule there pages when one stops answering.

```show
title: The dead man's switch, against the clock
text: "One row per part of the pipeline, one column per moment of this run: both replicas' Prometheus stop, and come back."
simplifies: "Four moments of the run; the Watchdog's arrivals every 30 s and the rule evaluations are left out."
scene:
  type: lanes
  from: "auto-observability-scale, Task 7 output in this README (Prometheus 2.52.0, Alertmanager 0.27.0)"
  lanes: [{prom: Prometheus}, {wd: Watchdog}, {dm: deadman}, {meta: PrometheusDown}, {pager: pager}]
  slots: [{t0: "02:03:07"}, {t1: "02:03:22"}, {t2: "02:04:39"}, {t3: "02:05:52"}]
  items:
    - {id: p0, lane: prom, at: t0, text: stopped, hidden: true}
    - {id: w0, lane: wd, at: t0, text: "last arrival", hidden: true}
    - {id: m1, lane: meta, at: t1, text: "firing (mon1, mon2)", hidden: true}
    - {id: g1, lane: pager, at: t1, text: PrometheusDown, hidden: true}
    - {id: d2, lane: dm, at: t2, text: "90 s silent: pages", hidden: true}
    - {id: g2, lane: pager, at: t2, text: DeadMansSwitch, hidden: true}
    - {id: p3, lane: prom, at: t3, text: started, hidden: true}
    - {id: w3, lane: wd, at: t3, text: arrives, hidden: true}
    - {id: g3, lane: pager, at: t3, text: "all resolved", hidden: true}
simulate:
  - caption: "Both replicas' Prometheus have stopped. Alertmanager still holds their Watchdog until its endsAt, and sends it one last time at 02:03:07."
    pins: {now: t0}
    add: [p0, w0]
  - caption: "store's scrapes of mon1 and mon2 fail; after its 30-second for:, PrometheusDown pages for both at 02:03:22. It travels through the same Alertmanagers, which still run."
    pins: {now: t1}
    add: [m1, g1]
  - caption: "No Watchdog for 90 seconds: deadman pages DeadMansSwitch at 02:04:39, without any help from Prometheus or Alertmanager."
    pins: {now: t2}
    add: [d2, g2]
  - caption: "Three minutes after stopping, both start again. The Watchdog arrives at 02:05:52, and all three pages resolve in the same second."
    pins: {now: t3}
    add: [p3, w3, g3]
```

**Predict:** both replicas' Prometheus stop. Which page comes first, `store`'s `PrometheusDown` or the dead man's switch, and why?

**Task 7.** On `mon1` and on `mon2`, add the Watchdog rule and its route. On `store`, add the meta-monitoring alert. Then stop Prometheus on both replicas for three minutes, watch the pager, and start them again.

```bash on:mon1
cat > /etc/prometheus/rules/meta.yml <<'YML'
groups:
  - name: meta
    rules:
      - alert: Watchdog
        expr: vector(1)
        labels: {severity: none}
        annotations:
          summary: "Always firing: proves the whole alerting pipeline works"
YML
promtool check rules /etc/prometheus/rules/meta.yml
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, router]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
  routes:
    - matchers: ['alertname="Watchdog"']
      receiver: deadman
      group_wait: 0s
      group_interval: 15s
      repeat_interval: 30s
receivers:
  - name: pager
    webhook_configs:
      - url: http://192.168.3.10:9099/
        send_resolved: true
  - name: deadman
    webhook_configs:
      - url: http://192.168.3.10:9098/
        send_resolved: false
YML
amtool check-config /etc/alertmanager/alertmanager.yml
amctl reload
promctl reload
```

Paste the same block on `mon2`. `vector(1)` is an expression that always returns one series, so the alert fires at every evaluation. The child route catches it before the default receiver, and `repeat_interval: 30s` re-sends it every 30 seconds; `send_resolved: false` because a dead man's switch only cares about arrivals.

```bash on:store
cat > /etc/prometheus/rules/meta.yml <<'YML'
groups:
  - name: meta
    rules:
      - alert: PrometheusDown
        expr: up{job="prometheus"} == 0
        for: 30s
        labels: {severity: critical}
        annotations:
          summary: "store cannot scrape the Prometheus server on {{ $labels.monitor }}"
YML
promtool check rules /etc/prometheus/rules/meta.yml
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['192.168.1.10:9090']
        labels: {monitor: mon1}
      - targets: ['192.168.2.10:9090']
        labels: {monitor: mon2}
      - targets: ['127.0.0.1:9090']
        labels: {monitor: store}
alerting:
  alertmanagers:
    - static_configs:
        - targets: ['192.168.1.10:9093', '192.168.2.10:9093']
YML
promtool check config /etc/prometheus/prometheus.yml
promctl reload
sleep 20
curl -s http://127.0.0.1:9098/
```

`deadman` should now say `ok`: it has heard the Watchdog and started its clock. Then stop Prometheus on both replicas:

```bash on:mon1
promctl stop
```

Do the same on `mon2`. About three minutes later, start both again with `promctl start`, then read what `store` received:

```bash on:store
jq -c '{received, status, alertname, from, monitor: .labels.monitor}' /var/log/pager.jsonl | tail -n 8
curl -s http://127.0.0.1:9098/; tail -n 12 /var/log/deadman.log
```

```text
{"received":"02:01:19","status":"resolved","alertname":"BGPPeerDown","from":"192.168.1.10","monitor":null}
{"received":"02:01:19","status":"resolved","alertname":"BGPPeerDown","from":"192.168.1.10","monitor":null}
{"received":"02:03:22","status":"firing","alertname":"PrometheusDown","from":"192.168.1.10","monitor":"mon1"}
{"received":"02:03:22","status":"firing","alertname":"PrometheusDown","from":"192.168.1.10","monitor":"mon2"}
{"received":"02:04:39","status":"firing","alertname":"DeadMansSwitch","from":"127.0.0.1","monitor":null}
{"received":"02:05:52","status":"resolved","alertname":"PrometheusDown","from":"192.168.1.10","monitor":"mon1"}
{"received":"02:05:52","status":"resolved","alertname":"PrometheusDown","from":"192.168.1.10","monitor":"mon2"}
{"received":"02:05:52","status":"resolved","alertname":"DeadMansSwitch","from":"127.0.0.1","monitor":null}
{"state": "ok", "watchdogs_received": 11, "seconds_since_last": 7}
02:02:22 Watchdog from 192.168.1.10
02:03:07 Watchdog from 192.168.1.10
02:03:07 Watchdog from 192.168.2.10
02:05:52 Watchdog from 192.168.1.10
02:06:37 Watchdog from 192.168.2.10
02:06:37 Watchdog from 192.168.1.10
02:07:07 Watchdog from 192.168.2.10
02:07:37 Watchdog from 192.168.2.10
02:08:07 Watchdog from 192.168.2.10
02:08:37 Watchdog from 192.168.2.10
02:09:07 Watchdog from 192.168.2.10
```

The first two lines are the end of the Part 5 trial run without `alert_relabel_configs`.

```bash on:store
prom 'min_over_time(up{job="prometheus"}[10m])'
prom 'prometheus_tsdb_head_series{job="prometheus"}'
prom 'rate(prometheus_tsdb_head_samples_appended_total{job="prometheus"}[1m])'
```

```text
instance=127.0.0.1:9090 job=prometheus replica=mon1  1
instance=127.0.0.1:9090 job=prometheus replica=mon2  1
instance=127.0.0.1:9090 job=prometheus monitor=store  1
instance=192.168.2.10:9090 job=prometheus monitor=mon2  0
instance=192.168.1.10:9090 job=prometheus monitor=mon1  0
__name__=prometheus_tsdb_head_series instance=127.0.0.1:9090 job=prometheus replica=mon1  1295
__name__=prometheus_tsdb_head_series instance=127.0.0.1:9090 job=prometheus replica=mon2  1200
__name__=prometheus_tsdb_head_series instance=127.0.0.1:9090 job=prometheus monitor=store  4428
__name__=prometheus_tsdb_head_series instance=192.168.2.10:9090 job=prometheus monitor=mon2  1200
__name__=prometheus_tsdb_head_series instance=192.168.1.10:9090 job=prometheus monitor=mon1  1295
instance=127.0.0.1:9090 job=prometheus replica=mon1 type=float  226.03396802538768
instance=127.0.0.1:9090 job=prometheus replica=mon2 type=float  214.70503333333335
instance=127.0.0.1:9090 job=prometheus monitor=store type=float  866.090909090909
instance=192.168.2.10:9090 job=prometheus monitor=mon2 type=float  234.79999999999998
instance=192.168.1.10:9090 job=prometheus monitor=mon1 type=float  244.00887304992906
```

The `type=histogram` lines, all 0, are left out.

### What happened

`store`'s meta-monitoring paged first. Its scrapes of `mon1` and `mon2` failed, `up{job="prometheus"}` went to 0, and after 30 seconds of `for:` `PrometheusDown` fired for each, at 02:03:22. It was delivered by `mon1`'s Alertmanager (`from` `192.168.1.10`): Alertmanager is a separate process and kept running while Prometheus was stopped.

The dead man's switch came 77 seconds later. Alertmanager had sent the replicas' Watchdog at 02:03:07, its last: a firing alert stays active until its `endsAt`, which Prometheus sets four resend intervals ahead (40 seconds here), and nothing renewed it. 90 seconds after that last arrival, at 02:04:39, `deadman` paged on its own. That page needs nothing from Prometheus or Alertmanager, which is the point: had the Alertmanagers or the network to `store` failed instead, `PrometheusDown` would never have arrived, and `DeadMansSwitch` still would. When both replicas started again, the Watchdog arrived at 02:05:52, and all three pages resolved.

Two details in `deadman.log`. Most Watchdogs came from one Alertmanager, but at 02:03:07 and 02:06:37 both sent one in the same second: the cluster's deduplication isn't exact, which doesn't matter to a receiver that only counts arrivals. And the meta-monitoring queries show the monitors' own health: `min_over_time(up[10m])` remembers the outage (0 for `mon1` and `mon2`), each replica has about 1,200–1,300 head series and ingests about 230 samples per second, and `store`, with both replicas' copies and its own scrapes, ingests 866. Those are the series to put on a "monitoring of the monitoring" dashboard, next to `prometheus_tsdb_wal_corruptions_total` and `prometheus_tsdb_compactions_failed_total`, both 0 here.

```quiz
question: "Both mon1's and mon2's Prometheus stopped, and the dead man's switch paged. What failure could it catch that store's PrometheusDown alert never could?"
choices:
  - text: "Both Alertmanagers, or the network to the pager, failing: PrometheusDown travels through them, the dead man's switch notices their silence"
    correct: true
    why: "A check that uses the pipeline can't report the pipeline's death; one that waits for a heartbeat can."
  - text: "A BGP session going down"
    why: "That is BGPPeerDown's job, which only works while the pipeline does."
  - text: "store's own Prometheus failing"
    why: "store scrapes itself, but if it dies its rule dies with it; the Watchdog comes from mon1 and mon2."
```

```quiz
question: "Why did the dead man's switch page well after Prometheus stopped, rather than at once?"
choices:
  - text: "Alertmanager kept the Watchdog active until its endsAt passed (four resend intervals), and deadman then waited its 90 s deadline"
    correct: true
    why: "Each delay protects against false pages: a missed evaluation or one lost notification shouldn't page."
  - text: "deadman polls Prometheus every few minutes"
    why: "It doesn't poll; it waits for Alertmanager's webhook and pages when the posts stop."
  - text: "Prometheus sends a shutdown message that Alertmanager delays"
    why: "A stopping Prometheus sends nothing; Alertmanager simply stops hearing from it."
```

<details class="deeper"><summary>Going deeper: what large sites use (Thanos, Mimir, VictoriaMetrics)</summary>

This lab builds every piece out of plain Prometheus, so you can see each mechanism. At scale, the "store" and the query layer are usually a system built for the job. Three open-source ones are common. None of them runs in this lab; the descriptions come from each project's own documentation.

**Thanos** (Apache License 2.0, a Cloud Native Computing Foundation (CNCF) incubating project) was founded by the company Improbable ([thanos.io](https://thanos.io/)); the CNCF accepted it on 14 July 2019 and moved it to incubating on 19 August 2020 ([CNCF: Thanos](https://www.cncf.io/projects/thanos/)). It keeps the Prometheus servers you have and adds components around them:

- A **sidecar** next to each Prometheus backs up its blocks into an object storage bucket.
- A **querier** answers PromQL across all the sidecars and the bucket at once, and can deduplicate data collected from Prometheus HA pairs: told which label names the replica (`--query.replica-label replica`), it merges `mon1`'s and `mon2`'s copies into one series.
- A **compactor** compacts the bucket and downsamples old data: 5-minute resolution for blocks older than 40 hours, 1-hour resolution for blocks older than 10 days.

That is the answer to "a year of history" without a year of raw samples on any one disk.

**Grafana Mimir** (AGPL-3.0-only) describes itself as horizontally scalable, highly available, multi-tenant, long-term storage for Prometheus and OpenTelemetry metrics. Its getting-started guide points Prometheus at it with a `remote_write` block, exactly as you point `mon1` and `mon2` at `store` in Task 3 (in this lab's terms, `store` becomes a Mimir cluster). It keeps the data in object storage, and keeps each tenant (a team, a customer) apart.

Grafana also publishes a guide for migrating to Mimir from Cortex, an earlier project of the same kind. Tom Wilkie tells that history: he started Cortex at Weaveworks in 2016 with Julius Volz, a Prometheus co-founder, to build a scalable Prometheus-compatible system run as a software-as-a-service (SaaS) offering; it was accepted as a CNCF sandbox project on 20 September 2018. In March 2022 Grafana Labs announced Mimir, built by forking Cortex ([Wilkie, 2022](https://grafana.com/blog/2022/03/30/announcing-grafana-mimir/)).

**VictoriaMetrics** (Apache License 2.0, both versions) comes as a single-node binary or a cluster version. It accepts the Prometheus remote write protocol among others, and answers both PromQL and its own query language, MetricsQL.

The ideas you practice here carry over unchanged: replicas with a `replica` external label, remote write and its WAL-backed queue, Alertmanager clustering and a Watchdog. What these systems add is where the samples live (object storage instead of one disk), how long (years, downsampled), and who may query whose data (tenants).

</details>

## Implementation notes

- **Lab-scaled timings.** `--rules.alert.resend-delay=10s` (default 1 minute) makes Alertmanager notice within 40 seconds that the replicas stopped sending the Watchdog: an alert's `endsAt` is four resend intervals ahead. The Watchdog route repeats every 30 seconds and `deadman` waits 90; in production a repeat of a few minutes and a deadline of several repeats are common choices, set in the dead man's switch service.
- **Why `--cluster.advertise-address`.** Every container in the lab also has a management interface, `eth0`. Without an explicit advertise address, Alertmanager would pick an address to tell its peer, possibly that one. The flag pins the cluster to `eth1`, so the gossip crosses `r1–r2` like everything else.
- **`--storage.tsdb.retention.time` in 2.52.** In Prometheus 2.52 retention is a command-line flag. Later releases also accept it in the configuration file's `storage:` section; this lab uses the flag the pinned version documents.
- **`promctl` and `amctl`** are this lab's wrappers, not part of Prometheus: a file of flags in `/etc/default/` and a process ID file in `/run/`. A real host uses its service manager (systemd units, `systemctl reload prometheus`) for the same job.
- **A Prometheus receiver is not a long-term store.** `store` keeps 90 days on one disk, with no replication and no downsampling; it shows the mechanism. Large sites use the systems in the fold above.

## Summary

- One Prometheus server is standalone on purpose, and its local storage is neither replicated nor arbitrarily scalable. Disk, availability, long-term history and paging push a team past it.
- Disk is retention in seconds times samples per second times bytes per sample. You measured both numbers on mon1 and found that 30 days need about 0.94 GB of blocks.
- High availability is plain duplication: two identical servers scrape the same targets, each on its own schedule. The replica external label tells their copies apart once they leave the server.
- Remote write sends every sample to a store and reads from the write-ahead log. A one-minute outage of the store left no hole; one longer than about two hours loses the samples not yet sent.
- Federation copies only the latest sample of each series at each scrape, so it suits a few aggregates, not raw history.
- Every replica sends every alert to every Alertmanager, with the replica label dropped so the copies are the same alert. The cluster then sends one page.
- When monitoring fails, it fails silently. An alert that always fires and a dead man's switch turn that silence into a page.
- The store's own check paged first and named the broken servers. The dead man's switch came later, and needed nothing from the pipeline it was watching.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Head block | The most recent samples, about two hours, kept in memory | The pieces of a Prometheus server's storage |
| Write-ahead log | The log on disk that every sample is first appended to, replayed after a crash | The pieces of a Prometheus server's storage |
| Block | An immutable directory of older samples: compressed chunks, an index and metadata | The pieces of a Prometheus server's storage |
| Retention | The age or size limit past which whole blocks are deleted | The pieces of a Prometheus server's storage |
| Replica | One of two or more identical servers that scrape the same targets | Replicas and the replica label |
| External label | A label added to whatever a server sends out, and not stored with its own series | Replicas and the replica label |
| Remote write | Sending a copy of every sample to another system over HTTP | Remote write |
| Federation | One Prometheus scraping the latest samples of chosen series from another | Federation |
| Gossip | Cluster members passing what each one knows to the others in small messages | Alertmanager clustering |
| Notification log | The clustered Alertmanagers' shared record of which notifications were sent | Alertmanager clustering |
| Watchdog | A rule that always fires, to prove the alerting pipeline works | Meta-monitoring: watching the watchers |
| Dead man's switch | A service that expects a regular signal and pages when it stops | Meta-monitoring: watching the watchers |

## Verify

```console
labctl check auto-observability-scale
```

## Further consideration

1. `mon1` and `mon2` both remote-write to `store`, so `store` holds every series twice. What would you change so a dashboard on `store` shows one line per router, without losing the second copy when one replica is down?
2. The dead man's switch here runs on `store`, next to the pager. Where should it run in a real network, and who should it page, so that the failure it detects can't also silence it?
3. Size `mon1` for a year: start from the samples per second you measured in Task 1, add 200 more routers like `r1`, and decide whether retention, a store, or downsampling is the cheaper answer.
4. Federation and remote write both move data to a central place. Name one question each answers better than the other.

## Reference

- [Prometheus: overview](https://prometheus.io/docs/introduction/overview/): standalone servers independent of network storage or remote services during outages (Concepts)
- [Prometheus: storage](https://prometheus.io/docs/prometheus/latest/storage/): the head block and two-hour blocks, the WAL in 128 MB segments, `--storage.tsdb.retention.time` (default 15d) and `--storage.tsdb.retention.size` (whichever triggers first), the sizing formula and 1–2 bytes per sample, local storage not clustered or replicated (Concepts, Part 1)
- [Prometheus: command-line flags](https://prometheus.io/docs/prometheus/latest/command-line/prometheus/): `--web.enable-remote-write-receiver`, `--web.enable-admin-api`, `--rules.alert.resend-delay` (Tasks 1, 3, Implementation notes)
- [Prometheus: HTTP API](https://prometheus.io/docs/prometheus/latest/querying/api/): `POST /api/v1/admin/tsdb/snapshot`, `/api/v1/status/flags`, `/api/v1/status/config`, `query_range` (Tasks 1, 2)
- [Prometheus: configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/): `external_labels` added to series and alerts sent to external systems, `scrape_config_files`, `remote_write` and its `queue_config` (backoff 30 ms to 5 s), `honor_labels`, `alert_relabel_configs` for an HA pair with different external labels (Parts 2–5)
- [Prometheus: remote write tuning](https://prometheus.io/docs/practices/remote_write/): the queue reads the WAL, shards, retries without loss unless the endpoint is down for more than 2 hours, `prometheus_remote_storage_samples_pending` (Concepts, Part 3)
- [Prometheus remote write specification](https://prometheus.io/docs/specs/prw/remote_write_spec/): HTTP POST of Snappy-compressed Protocol Buffers, `Content-Encoding: snappy` (Concepts, Part 3)
- [Prometheus: federation](https://prometheus.io/docs/prometheus/latest/federation/): `/federate`, `match[]`, hierarchical and cross-service federation, `honor_labels` (Part 4)
- [Alertmanager README](https://github.com/prometheus/alertmanager#high-availability): `--cluster.listen-address` (default `0.0.0.0:9094`), `--cluster.peer`, `--cluster.peer-timeout` (15 s), point Prometheus at every Alertmanager, never a load balancer (Part 5)
- [Alertmanager: high availability](https://prometheus.io/docs/alerting/latest/high_availability/): gossip through HashiCorp memberlist, availability over strict consistency (fail-open during partitions, accepting occasional duplicates over missed alerts), eventually consistent silences and notification log, `wait_time = peer_position × peer_timeout` (Concepts, Part 5)
- [Prometheus `rules/alerting.go`](https://github.com/prometheus/prometheus/blob/main/rules/alerting.go): a firing alert's `endsAt`, four resend intervals ahead (Part 6, Implementation notes)
- [prometheus-operator runbook: Watchdog](https://runbooks.prometheus-operator.dev/runbooks/general/watchdog/): an always-firing alert to check the whole alerting pipeline, PagerDuty's Dead Man's Snitch integration (Concepts, Part 6)
- [Thanos](https://thanos.io/tip/thanos/quick-tutorial.md/) and [Thanos compactor](https://thanos.io/tip/components/compact.md/): sidecar backup to object storage, querier deduplication by replica label, downsampling at 40 hours (5 m) and 10 days (1 h), Apache License 2.0, CNCF incubating (Going deeper)
- [Grafana Mimir documentation](https://grafana.com/docs/mimir/latest/), [getting started](https://grafana.com/docs/mimir/latest/get-started/) and [GitHub](https://github.com/grafana/mimir): horizontally scalable, multi-tenant long-term storage, `remote_write` from Prometheus, object storage, AGPL-3.0-only, migration from Cortex (Going deeper)
- Fabian Reinartz, ["Announcing Prometheus 2.0"](https://prometheus.io/blog/2017/11/08/announcing-prometheus-2-0/), Prometheus blog, 8 November 2017: dynamic environments strained the 1.x storage; the new time series database began as an experiment in early 2017; a first iteration of remote APIs for pluggable long-term storage; "reliability through simplicity" (Introduction).
- Jamie Wilkinson, ["Practical Alerting from Time-Series Data"](https://sre.google/sre-book/practical-alerting/), chapter 10 of Google's *Site Reliability Engineering*, edited by Beyer, Jones, Petoff and Murphy, O'Reilly, 2016 ([Preface](https://sre.google/sre-book/preface/)): Borgmon collecting from Borgmon in hierarchies, one per cluster and a pair at the global level, upper tiers filtering what they stream (Concepts, Going deeper: Borgmon's hierarchies).
- [Wikipedia: Prometheus (software), History](https://en.wikipedia.org/wiki/Prometheus_(software)#History): the design was influenced by Borgmon (Going deeper: Borgmon's hierarchies).
- [Thanos home page](https://thanos.io/): founded by Improbable (Going deeper).
- [CNCF: Thanos](https://www.cncf.io/projects/thanos/): accepted to CNCF on 14 July 2019, incubating on 19 August 2020 (Going deeper).
- Tom Wilkie, ["Announcing Grafana Mimir"](https://grafana.com/blog/2022/03/30/announcing-grafana-mimir/), Grafana Labs blog, March 2022: Cortex started at Weaveworks in 2016 with Julius Volz; CNCF sandbox on 20 September 2018; Mimir built by forking Cortex (Going deeper).
- [VictoriaMetrics documentation](https://docs.victoriametrics.com/) and [GitHub](https://github.com/VictoriaMetrics/VictoriaMetrics): single-node and cluster versions, Prometheus remote write, PromQL and MetricsQL, Apache License 2.0 (Going deeper)
- Captures from this lab (Prometheus 2.52.0, Alertmanager 0.27.0, FRR 10.4, Dec 2026): every output block (dispatch capture 20261225-151325)
