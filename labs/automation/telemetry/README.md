<!-- only: srl -->
# Streaming telemetry
<!-- /only -->
<!-- only: frr -->
# Telemetry with Prometheus and BMP
<!-- /only -->

## Introduction

**The problem.** Traditional monitoring uses **polling**: a server asks each router for its counters every 5 minutes using Simple Network Management Protocol (SNMP) or Command-Line Interface (CLI) scripts. Polling fails in two ways:

- **Invisible short faults.** A link that drops for 10 seconds between two 5-minute polls looks completely healthy at both timestamps.
- **Smoothed-out bursts.** A 20-second microburst that saturates a link gets averaged across 300 seconds, hiding packet drops.

**Where it came from.** Polling goes back to the Simple Network Management Protocol's 1990
specification, Request for Comments (RFC) 1157, whose authors are J. Case, M. Fedor, M. Schoffstall
and J. Davin ([RFC 1157](https://www.rfc-editor.org/rfc/rfc1157.html)). The Concepts section says
why it chose polling. `auto-reading-gnmi-telemetry` tells how network operators later pushed for the
opposite, routers that stream their data to whoever subscribed.

**Where this lab fits.** It is the module's third lab, after `auto-gnmi`, and it turns the reading
`auto-reading-gnmi-telemetry` into running collectors: values on a fixed cadence, events the moment
they happen, and one declarative pipeline. The SR Linux version streams with the gRPC Network
Management Interface (gNMI) `Subscribe`. FRRouting (FRR) has no gNMI server, so its version,
`auto-telemetry-frr`, uses Prometheus and the BGP Monitoring Protocol (BMP) instead.
`auto-reading-config-as-code` and `auto-config-as-code` come next.

## Before you start

<!-- only: srl -->
- `auto-gnmi`: the gRPC Network Management Interface (gNMI) over gRPC, `Capabilities`, `Get`, `Set`,
  and `JSON_IETF` encoding.
- `auto-reading-gnmi-telemetry`: deeper dive into `Subscribe` modes (`ONCE`, `POLL`, `STREAM`), `sync_response`, router timestamps, and cadence sizing.
- `auto-primer`: overview of polling versus streaming telemetry and subscribe modes.
<!-- /only -->
<!-- only: frr -->
- `auto-gnmi-frr`: model-driven get and set on FRRouting (FRR), and how they map to the gRPC Network Management Interface (gNMI).
- `auto-reading-gnmi-telemetry`: deeper dive into gNMI `Subscribe` modes (`ONCE`, `POLL`, `STREAM`), `sync_response`, router timestamps, and cadence sizing.
- `auto-primer`: overview of polling versus streaming telemetry.
- Border Gateway Protocol (BGP) basics: two peers hold a session and send each other routes over it, and a session that goes down takes its routes with it ([Request for Comments (RFC) 4271 §1 and §3](https://www.rfc-editor.org/rfc/rfc4271.html)).
- `inet-bmp-monitoring` (optional): the BGP Monitoring Protocol (BMP) message by message.
<!-- /only -->

## Scenario

<!-- only: srl -->
An operations host, `collector`, monitors the Nokia SR Linux router `r1` (`192.168.1.1:57400`). `r1` forwards traffic to its peer `r2` over `e1-2` (`10.0.1.0/31`). Both routers run SR Linux because it has a full Yet Another Next Generation (YANG) model and a gRPC Network Management Interface (gNMI) streaming server. FRRouting (FRR) has no native gNMI server; its twin lab, `auto-telemetry-frr`, uses Prometheus and BGP Monitoring Protocol (BMP) instead.
<!-- /only -->
<!-- only: frr -->
An operations host, `collector`, monitors the FRR router `r1` (`192.168.1.1`). `r1` runs a Border Gateway Protocol (BGP) session to its peer `r2` over `eth2` (`10.0.1.0/31`). The two routers sit in different autonomous systems (AS 65001 and AS 65002), so this is external BGP (eBGP).
<!-- /only -->

<!-- only: srl -->
Unlike in `auto-gnmi`, `r1`'s gNMI server is already on, in `network-instance default` on port `57400`. Nothing is subscribing to `r1`'s counters or link state yet.
<!-- /only -->
<!-- only: frr -->
FRR has no gNMI server, so it can't stream Yet Another Next Generation (YANG) paths the way the SR Linux twin, `auto-telemetry`, does. Instead, you build the pipeline FRR operators actually run, from three open-source pieces:
<!-- /only -->

<!-- only: srl -->
In this lab you replace periodic polling with gNMI `Subscribe`, in three steps:
<!-- /only -->
<!-- only: frr -->
- **Exporters on `r1`** (already running): `node_exporter` on port `9100` publishes the Linux kernel's interface counters, and `frr_exporter` on port `9342` publishes FRR's BGP state. Both are tiny web servers that answer "what are your numbers right now?"
- **Prometheus on `collector`**: a time-series database that *scrapes* (fetches) those pages on a fixed timer and stores every sample.
- **BMP**: a protocol built into FRR's `bgpd` that *pushes* BGP events to a collector the moment they happen. `pmbmpd` (from the pmacct project) on `collector` receives them and logs each message as JavaScript Object Notation (JSON).
<!-- /only -->

<!-- only: srl -->
1. Stream interface counters on a fixed cadence (`sample` mode).
2. Catch a brief link flap within moments (`on-change` mode).
3. Combine both in one declarative YAML Ain't Markup Language (YAML) collector file, using `target-defined` mode.
<!-- /only -->
<!-- only: frr -->
Nothing is collecting yet. In this lab you replace five-minute polling, in three steps:

1. Scrape `r1`'s interface counters every 2 seconds (Part 1).
2. Catch a 2-second BGP session flap the moment it happens, with BMP (Part 2).
3. Describe the whole collection pipeline in one declarative YAML Ain't Markup Language (YAML) file (Part 3).
<!-- /only -->

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
<!-- only: srl -->
| `collector` | telemetry collector (`gnmic`) | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | gNMI target (SR Linux) | `system0` `10.255.0.1/32` | `e1-1` `192.168.1.1/24` → `collector`; `e1-2` `10.0.1.0/31` → `r2` |
| `r2` | peer router (SR Linux) | `system0` `10.255.0.2/32` | `e1-1` `10.0.1.1/31` → `r1` |
<!-- /only -->
<!-- only: frr -->
| `collector` | Prometheus, `pmbmpd` (BMP collector), `prom` query helper | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | FRR router: `node_exporter` `:9100`, `frr_exporter` `:9342`, BMP | `lo` `10.255.0.1/32` | `eth1` `192.168.1.1/24` → `collector`; `eth2` `10.0.1.0/31` → `r2` |
| `r2` | BGP peer (FRR, AS 65002) | `lo` `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `r1` |
<!-- /only -->

## Concepts for this lab

### Why polling misses events

<!-- only: srl -->
**Streaming telemetry** turns this around. The collector asks once, and the router then **pushes** updates as events happen or timers tick. No request is needed per update.
<!-- /only -->
<!-- only: frr -->
There are two ways out, and this lab uses both:
<!-- /only -->

<!-- only: srl -->
Polling was a choice, made for good reasons in its time. SNMP's 1990 specification, Request for Comments (RFC) 1157, set out to minimize the number and complexity of functions in each device's agent, which reduces the cost of developing agent software. It says detailed monitoring is done mainly by the management station polling, with a few unsolicited messages (traps) guiding when and where to poll, and that limiting those messages fits its goals of simplicity and low management traffic ([RFC 1157 §3.1, §3.2.3](https://www.rfc-editor.org/rfc/rfc1157.html)). The price is the blind spot between polls.
<!-- /only -->
<!-- only: frr -->
- **Poll much faster.** Prometheus scrapes every few seconds instead of every five minutes. It is still polling: the collector asks, and the router answers. That is why it is called **pull**. It is cheap, because an exporter only prints counters it already has, and the collector does the work of storing them.
- **Let the router push.** With **streaming telemetry**, one long-lived connection joins collector and router, and the router **pushes** updates as events happen or timers tick. No request is needed per update. gNMI `Subscribe` (OpenConfig gNMI spec §3.5) does this for any YANG path. BMP (Request for Comments (RFC) 7854) does it for one subject, BGP, and FRR supports it.
<!-- /only -->

<!-- only: srl -->
The alternative this lab uses is a publish/subscribe framework, with network elements themselves streaming structured data. At the North American Network Operators' Group (NANOG) meeting in San
Francisco in 2015, Anees Shaikh and Joshua George of Google proposed a publish/subscribe framework,
with network elements themselves streaming structured data
([Shaikh and George, NANOG 64, 2015](https://research.google/pubs/sdn-in-the-management-plane-openconfig-and-streaming-telemetry/)).
<!-- /only -->
<!-- only: frr -->
For the full gNMI protocol walkthrough, see `auto-reading-gnmi-telemetry`.
<!-- /only -->

<!-- only: srl -->
In gNMI this is the `Subscribe` Remote Procedure Call (RPC) (OpenConfig gNMI spec §3.5). The collector opens one long-lived gRPC stream to the router. That stream runs over Hypertext Transfer Protocol version 2 (HTTP/2), inside Transport Layer Security (TLS), on one Transmission Control Protocol (TCP) connection. The router fills each update straight from its operational state tree. For the full protocol walkthrough, see `auto-reading-gnmi-telemetry`.
<!-- /only -->
<!-- only: frr -->
Polling itself was a deliberate choice in SNMP's 1990 specification, RFC 1157. It set out to minimize the functions in each device's agent, which reduces the cost of developing agent software, and it says detailed monitoring is done mainly by the management station polling, with a few unsolicited messages (traps) guiding it, to keep things simple and management traffic low ([RFC 1157 §3.1, §3.2.3](https://www.rfc-editor.org/rfc/rfc1157.html)). The two tools in this lab are later answers to the blind spot that choice leaves; the fold below says where each came from.

<details class="deeper"><summary>Going deeper: where Prometheus and BMP came from</summary>

**Where Prometheus came from.** Prometheus began at SoundCloud as a colleague's "ambitious pet
project" in 2012. SoundCloud had moved to hundreds of microservices with many thousands of
instances, and its existing monitoring, mostly based on StatsD and Graphite, had run into serious
limitations.

In a January 2015 SoundCloud blog post, Julius Volz and Björn Rabenstein listed what they had
needed: a multi-dimensional data model, operational simplicity, scalable and decentralized
collection, and a powerful query language
([Volz and Rabenstein, SoundCloud, 2015](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud)).
Prometheus joined the Cloud Native Computing Foundation in 2016 as its second hosted project, after
Kubernetes ([Prometheus overview](https://prometheus.io/docs/introduction/overview/)). Google's Site
Reliability Engineering book notes that Prometheus shares many similarities with Borgmon, Google's
internal monitoring system
([Google SRE book, ch. 10](https://sre.google/sre-book/practical-alerting/)).

**Where BMP came from.** BMP, the BGP Monitoring Protocol, was published as RFC 7854 in June 2016 by
John Scudder (Juniper Networks, editor), Rex Fernando (Cisco Systems) and Stephen Stuart (Google).
Its introduction names the problem: researchers and operators wanted the contents of routers' BGP
Routing Information Bases and a view of the updates a router receives, standard protocol mechanisms
couldn't provide that, and before BMP the data could only be obtained through screen scraping.

BMP gives a monitoring station ongoing access to the routes a router received from each peer, plus
periodic statistics. Its abstract states the design goals: keep BMP simple, useful, easily
implemented and minimally service affecting
([RFC 7854, Abstract and §1](https://www.rfc-editor.org/rfc/rfc7854.html#section-1)).

</details>
<!-- /only -->

<!-- only: srl -->
Compare it with `Get`, which is one request and one response:
<!-- /only -->
<!-- only: frr -->
### Subscribe modes, and what plays each part here
<!-- /only -->

<!-- only: srl -->
1. The collector sends one `SubscribeRequest`. It holds a `SubscriptionList`: the encoding, the list mode, an optional path `prefix`, and one or more `Subscription` paths, each with its own interval in nanoseconds.
2. The router answers with an ongoing sequence of `SubscribeResponse` messages on the same stream.
3. Each response carries a `Notification`: a 64-bit nanosecond `timestamp`, the changed path-value pairs, and any deleted paths.
<!-- /only -->
<!-- only: frr -->
gNMI's `Subscribe` sets a mode at two levels (gNMI spec §3.5.1.5). The first says how long the stream lives; the second says when each path is sent. Each mode has a counterpart in this lab, or a reason it doesn't:
<!-- /only -->

<!-- only: srl -->
The "Going deeper" fold at the end of Concepts lists these messages field by field.
<!-- /only -->
<!-- only: frr -->
1. **SubscriptionList mode**:
   - **`ONCE`**: one complete snapshot, then close. Here: a single `curl` of an exporter's `/metrics` page.
   - **`POLL`**: a fresh snapshot each time the collector asks. Here: exactly what a Prometheus scrape is, on a timer.
   - **`STREAM`**: keep the connection open and push continuously. Here: BMP's single long-lived Transmission Control Protocol (TCP) session from `r1` to the collector.
2. **Stream subscription mode** (per path inside `STREAM`):
   - **`sample`**: push the value at a fixed interval, whether it changed or not. Designed for **counters** (`in-packets`, `in-octets`) that change with every packet. Here: Prometheus's `scrape_interval`, except that the collector, not the router, keeps the timer.
   - **`on-change`**: push the current state once, mark the end of that snapshot with **`sync_response`**, then push **only** when something changes. Designed for **state** (`oper-state`, BGP session state). Here: BMP first sends every peer that is up and every route. Then it sends an **End-of-RIB** marker, which ends the Routing Information Base (RIB) snapshot: BMP's `sync_response`. After that it sends only changes: `peer_down`, `peer_up`, route updates and withdrawals.
   - **`target-defined`**: let the router choose per leaf: `sample` for counters and `on-change` for state. **No counterpart here.** An exporter has no idea which of its numbers are counters you want sampled and which are states you'd want pushed. In Part 3 you make that choice yourself, per job, in the collector's file.
<!-- /only -->

<!-- only: srl -->
### Subscribe modes: stream, sample, on-change, and target-defined
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant C as collector (pmbmpd)
  participant R as r1 (bgpd, BMP)
  R->>C: TCP connect to port 1790 (the router dials out)
  R->>C: Initiation, peer_up 10.0.1.1, routes
  R->>C: End-of-RIB (snapshot complete)
  Note over R: r1–r2 link goes down for 2 s
  R->>C: peer_down 10.0.1.1 (reason)
  Note over R: link recovers, BGP re-forms
  R->>C: peer_up 10.0.1.1, routes again
```
<!-- /only -->

<!-- only: srl -->
A `SubscribeRequest` sets a mode at two levels (gNMI spec §3.5.1.5). The first says how long the stream lives; the second says when each path is sent.
<!-- /only -->
<!-- only: frr -->
### Timestamps, snapshots, and cadence versus load
<!-- /only -->

<!-- only: srl -->
1. **SubscriptionList mode** (the whole request):
   - **`ONCE`**: send one complete snapshot of all requested paths, then `sync_response`, then close the stream.
   - **`POLL`**: keep the stream open, and send a fresh snapshot only when the collector sends a `Poll` message.
   - **`STREAM`**: keep the stream open and push updates for as long as it lasts.
2. **Stream subscription mode** (each path inside `STREAM`):
   - **`sample`**: push the value at a fixed interval (`--sample-interval 2s`), whether it changed or not. It suits **counters** (`in-packets`, `in-octets`, `out-discarded-packets`), which grow with every packet.
   - **`on-change`**: push the current value once, then a **`sync_response`** marker to say that snapshot is complete. After that, push **only** when the value changes. It suits **state** (`oper-state`, Border Gateway Protocol (BGP) `session-state`).
   - **`target-defined`**: let the router choose per leaf: `sample` for counters and `on-change` for state.
<!-- /only -->
<!-- only: frr -->
**Who holds the clock matters.** Every gNMI notification carries a 64-bit nanosecond **`timestamp`**. The **router** stamps it with the moment it sampled the leaf. So a rate (`delta octets / delta time`) stays accurate even if the management network delays a packet.
<!-- /only -->

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant C as collector
  participant R as r1 (gNMI)
  C->>R: Subscribe (STREAM, on-change: oper-state)
  R->>C: Initial snapshot: oper-state = up
  R->>C: sync_response (snapshot complete)
  Note over R: link flaps down for 2 s
  R->>C: Update: oper-state = down
  Note over R: link recovers
  R->>C: Update: oper-state = up
```
<!-- /only -->
<!-- only: frr -->
A worked example:
<!-- /only -->

<!-- only: srl -->
### Router timestamps, sync_response, and cadence versus load
<!-- /only -->
<!-- only: frr -->
| Sample | Router time | `in-octets` |
|---|---|---|
| first | `t1` | 1,000,000 |
| second | `t1` + exactly 2 s | 1,250,000 |
<!-- /only -->

<!-- only: srl -->
**Who holds the clock matters.** Every `SubscribeResponse` carries a 64-bit nanosecond **`timestamp`**. The **router** stamps it with the moment it sampled the leaf, not the moment the collector received it. So a rate (`delta octets / delta time`) stays accurate even if the management network delays a packet.
<!-- /only -->
<!-- only: frr -->
With the router's timestamps the rate is `(250,000 × 8) / 2.0 s = 1.0` megabits per second. Now say congestion delays the second answer by 400 milliseconds. A collector that used its own arrival clock would divide by `2.4 s` and report `0.83` megabits per second. That is a 17% error from jitter alone.
<!-- /only -->

<!-- only: srl -->
A worked example on `ethernet-1/2`:
<!-- /only -->
<!-- only: frr -->
Prometheus uses the collector's clock. Exporters publish plain numbers with no timestamps. Prometheus stamps each sample with the moment *it started the scrape*. On a fast, quiet management Local Area Network (LAN), and with `rate()` averaging over several samples, the error is small. Part 1 shows where that jitter appears. BMP's per-peer messages do carry a router timestamp (RFC 7854 §4.2), and `pmbmpd` records its own arrival time next to it. You compare the two in Part 2.
<!-- /only -->

<!-- only: srl -->
| Sample | Router timestamp (s) | `in-octets` |
|---|---|---|
| first | `1796069702.053922958` | 1,000,000 |
| second, exactly 2 s later | `1796069704.053922958` | 1,250,000 |
<!-- /only -->
<!-- only: frr -->
**Snapshots before changes.** When a collector restarts and subscribes `on-change` to 500 interfaces, the router first sends the current state of every port. Only updates *after* the snapshot's end marker (gNMI's `sync_response`, BMP's End-of-RIB) are live transitions. A collector that ignores the marker pages on-call engineers about ports that were shut down weeks ago.
<!-- /only -->

<!-- only: srl -->
With `r1`'s timestamps the rate is `(250,000 × 8) / 2.0 s = 1.0` megabits per second. Now say congestion on the management network delays the second packet by 400 milliseconds. A collector that used its own arrival clock would divide by `2.4 s` and report `0.83` megabits per second. That is a 17% error from jitter alone.
<!-- /only -->
<!-- only: frr -->
**Silence is ambiguous.** A healthy `on-change` stream can stay quiet for hours. gNMI defines **`heartbeat_interval`** to force periodic proof-of-life updates. BMP has optional periodic statistics reports (`bmp stats interval`). Pull has the opposite property: every missed scrape shows at once, because Prometheus records `up = 0` for that target.
<!-- /only -->

<!-- only: srl -->
**Snapshot first, then changes.** Say a collector restarts and subscribes `on-change` to 500 interfaces. `r1` first sends the current `oper-state` of every port, then `sync_response: true` (gNMI spec §3.5.1.4). Only updates *after* `sync_response` are live transitions. A collector that respects this marker doesn't page the on-call engineer about ports that were shut down weeks ago.
<!-- /only -->
<!-- only: frr -->
**Cadence costs.** Every sample costs the router Central Processing Unit (CPU) time. It also costs bandwidth on the management LAN and storage on the collector. Take 400 leaf switches with 64 ports each: 25,600 ports. Sampling them every second means 25,600 snapshots per second, 10 times the load of sampling every 10 seconds. The design rule is the same for pull and push:
<!-- /only -->

<!-- only: srl -->
**Silence is ambiguous.** A healthy `on-change` stream can stay silent for hours. gNMI defines two optional controls for this (gNMI spec §3.5.1.5.2):
<!-- /only -->
<!-- only: frr -->
- Put **state** on change-driven delivery: no traffic when quiet, and near-instant when something breaks.
- Give **counters** a **sample** interval that catches the bursts you care about without overloading the router or the collector.
<!-- /only -->

<!-- only: srl -->
- **`heartbeat_interval`** makes an `on-change` path resend its value at that interval, as proof of life, even when nothing changes.
- **`suppress_redundant`** lets a `sample` subscription skip a counter whose value has not moved since the last tick.
<!-- /only -->
<!-- only: frr -->
## Part 1 — Sampling counters on a fixed cadence
<!-- /only -->

<!-- only: srl -->
**What the collector writes.** The router sends binary Protocol Buffers (protobuf) messages. With `--format event`, `gnmic` flattens each notification into a JavaScript Object Notation (JSON) event object. The YANG list key `[name=ethernet-1/2]` becomes a label, `tags.interface_name`. The router's address becomes `tags.source`. The leaf values sit in a `values` map, ready for a time-series database.
<!-- /only -->
<!-- only: frr -->
### What an exporter publishes
<!-- /only -->

<!-- only: srl -->
**Cadence costs.** Every sample costs the router Central Processing Unit (CPU) time to build the update. It also costs bandwidth on the management Local Area Network (LAN) and storage writes on the collector. Take 400 leaf switches with 64 ports each: 25,600 ports. Sampling them every second means 25,600 snapshots per second, 10 times the load of sampling every 10 seconds. The design rule:
<!-- /only -->
<!-- only: frr -->
`node_exporter` on `r1` turns the Linux kernel's interface counters into a plain-text page. Fetch it once (gNMI's `ONCE`, by hand):
<!-- /only -->

<!-- only: srl -->
- Put **state** on `on-change`: no traffic when quiet, and an update as soon as the router sees something break.
- Give **counters** a `sample` interval that catches the bursts you care about without overloading the router or the collector.
<!-- /only -->
<!-- only: frr -->
```bash on:collector
curl -s http://192.168.1.1:9100/metrics | grep -E '^# (HELP|TYPE) node_network_receive_packets_total'
curl -s http://192.168.1.1:9100/metrics | grep 'device="eth2"' | grep -E 'receive_(packets|bytes)_total|carrier_changes'
```
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: the Subscribe messages, field by field</summary>
<!-- /only -->
<!-- only: frr -->
```text
# HELP node_network_receive_packets_total Network device statistic receive_packets.
# TYPE node_network_receive_packets_total counter
node_network_carrier_changes_total{device="eth2"} 2
node_network_receive_bytes_total{device="eth2"} 4569
node_network_receive_packets_total{device="eth2"} 35
```
<!-- /only -->

<!-- only: srl -->
The modes above are just numbers in a few Protocol Buffers messages, and knowing them explains some
surprises. Task 1's subscription, written out with the field names and numbers from `gnmi.proto`:
<!-- /only -->
<!-- only: frr -->
This is the Prometheus exposition format. Each line has three parts:
<!-- /only -->

<!-- only: srl -->
| Message | Field (number) | Task 1 value | Notes |
|---|---|---|---|
| `SubscribeRequest` | `subscribe` (1) | a `SubscriptionList` | the other choice, `poll` (3), is only for `POLL` mode |
| `SubscriptionList` | `mode` (5) | `STREAM` = `0` | `ONCE` = `1`, `POLL` = `2` |
| `SubscriptionList` | `subscription` (2) | one `Subscription` | repeat it for more paths in the same stream |
| `Subscription` | `path` (1) | `/interface[name=ethernet-1/2]/statistics` | a structured `Path`, as in `auto-gnmi` |
| `Subscription` | `mode` (2) | `SAMPLE` = `2` | `TARGET_DEFINED` = `0`, `ON_CHANGE` = `1` |
| `Subscription` | `sample_interval` (3) | `2000000000` | nanoseconds: `--sample-interval 2s` |
| `Subscription` | `suppress_redundant` (4), `heartbeat_interval` (5) | not set | see "Router timestamps" above |
<!-- /only -->
<!-- only: frr -->
- a **metric name**, such as `node_network_receive_packets_total`;
- **labels** in braces, such as `device="eth2"`: the counterpart of the YANG list key `[name=eth2]`;
- a value.
<!-- /only -->

<!-- only: srl -->
Two values are worth knowing by heart. `STREAM` and `TARGET_DEFINED` are both `0`, the value a
Protocol Buffers field has when nobody sets it, so a client that forgets to set either mode still gets a
stream in which the router picks the mode per leaf. And a `sample_interval` of `0` doesn't mean
"never": the specification (§3.5.1.5.2) tells the router to send at the lowest interval it can,
while an interval it can't support must be rejected with `InvalidArgument`.
<!-- /only -->
<!-- only: frr -->
`# TYPE ... counter` says the number only ever goes up, so the useful thing is its rate, not its value. There is no timestamp on the line. The whole page has 344 metrics, because `r1` started `node_exporter` with only its network collectors.
<!-- /only -->

<!-- only: srl -->
Every message the router sends back is a `SubscribeResponse` holding exactly one of two things:
`update` (1), a `Notification` with the 64-bit `timestamp` (1), an optional `prefix` (2), the
changed values in `update` (4) and any deleted paths in `delete` (5); or `sync_response` (3), a bare
`true`. That is why `sync_response` arrives as a message of its own rather than as a flag on the last
snapshot (§3.5.1.4). Each `Update` can also carry `duplicates` (4), the number of updates the
router coalesced because the client was too slow to keep up (§2.1). Notifications may also arrive
out of timestamp order, and the specification forbids a client to assume they won't (§3.5.1.4):
another reason to compute rates from the router's `timestamp`, sorted, rather than from arrival order.
<!-- /only -->
<!-- only: frr -->
```show
title: Counters sampled every 2 seconds
text: "Live: scrapes on collector–r1 (TCP 9100) once Task 1 starts Prometheus."
live:
  link: collector:eth1
  filter: tcp port 9100 or tcp port 9342
  label: "Prometheus scrapes"
  color: "#1c7ed6"
simulate:
  - caption: "Prometheus reads prometheus.yml: one job, r1-interfaces, target 192.168.1.1:9100, every 2 s."
    ports: {collector:eth1: {text: "scrape 2s", tone: info}}
  - caption: "Every 2 seconds the collector asks and r1 answers with the whole page. Prometheus stamps each sample with its own clock."
    send:
      - {from: collector, to: r1, label: "GET /metrics (t=0s)", color: "#1c7ed6"}
      - {from: r1, to: collector, label: "344 metrics", color: "#2b8a3e", at: 0.4}
      - {from: collector, to: r1, label: "GET /metrics (t=2s)", color: "#1c7ed6", at: 0.8}
      - {from: r1, to: collector, label: "344 metrics", color: "#2b8a3e", at: 1.2}
    ports: {collector:eth1: {text: "scraping", tone: ok}}
```

```show
title: Three samples, two seconds apart
text: "What Prometheus stored for r1's eth2 receive counter after Task 1, while five pings crossed r1–r2."
simplifies: "Three of the six samples the query returned, one per step; the query's URL encoding is shown as \"...\"."
scene: {type: terminal, host: "collector", prompt: "#", from: "auto-telemetry-frr Task 1, Prometheus and node_exporter on FRR 10.4.1 (a run of this lab, Dec 21)"}
simulate:
  - caption: "The first sample: Prometheus's own clock at the scrape, in Unix seconds, then the counter: 59 packets received on eth2 so far."
    run:
      cmd: "curl ... 'query=node_network_receive_packets_total{device=\"eth2\"}[12s]' ... | jq ..."
      out: "1797893168.036  59"
      hl: {"1797893168.036": info}
  - caption: "About 2 seconds later, the next scrape: 60. The time ends in .043, not .036, because it is the collector's clock when the scrape started."
    run:
      out: "1797893170.043  60"
      hl: {"1797893170.043": info, "60": ok}
  - caption: "And 2 seconds on: 66, as the pings arrive. Prometheus asks on its own timer and stores a sample whether or not the counter moved."
    run:
      out: "1797893172.040  66"
      hl: {"1797893172.040": info, "66": ok}
```

**Predict:** If no traffic crosses `r1–r2` for a while, will Prometheus still store a new sample of `eth2`'s receive counter every 2 seconds, or only when the counter changes?

**Task 1.** On `collector`, write `/etc/prometheus/prometheus.yml` with a 2-second `scrape_interval` and one job, `r1-interfaces`, that scrapes `192.168.1.1:9100`. Start Prometheus with its web interface on `127.0.0.1:9090`. Wait 10 seconds, and confirm the samples are arriving. To watch the counter climb, you can run **Send 5 pings across r1–r2** from **Tests** while it runs.

```bash on:collector
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 2s
scrape_configs:
  - job_name: r1-interfaces
    static_configs:
      - targets: ['192.168.1.1:9100']
YML
prometheus --config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus \
  --web.listen-address=127.0.0.1:9090 >/var/log/prometheus.log 2>&1 &
sleep 10
curl -s http://127.0.0.1:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.job)  \(.scrapeUrl)  \(.health)"'
```

```text
r1-interfaces  http://192.168.1.1:9100/metrics  up
```

Now look at the raw samples Prometheus stored for `eth2` over the last 12 seconds, as `timestamp value` pairs:

```bash on:collector
curl -s --get --data-urlencode 'query=node_network_receive_packets_total{device="eth2"}[12s]' \
  http://127.0.0.1:9090/api/v1/query | jq -r '.data.result[0].values[] | "\(.[0])  \(.[1])"'
prom 'rate(node_network_receive_packets_total{device="eth2"}[10s])'
```

```text
1796155716.038  43
1796155718.049  45
1796155720.038  46
1796155722.044  49
1796155724.041  53
1796155726.038  55
device=eth2 instance=192.168.1.1:9100 job=r1-interfaces  1.251721116535236
```

`prom` is a small helper on `collector`: it sends one query in PromQL, Prometheus's query language, and prints each answer as its labels and value.

### What happened

Prometheus stored a sample every 2 seconds, whether or not the counter had moved. The counter went 43, 45, 46 and so on, partly from the pings and partly from BGP keepalives.

Now look at the timestamps. They are Prometheus's own clock at the start of each scrape, in Unix seconds to the millisecond. In this run they wander by up to 11 ms (`.038`, `.049`, `.038`, `.044`). That is the collector-side jitter the Concepts section warned about. `rate()` divides the change in the counter by the change in those timestamps. Here the jitter is small and averaged away; on a congested management network it would not be.

Prometheus also added two labels of its own, `job` and `instance`. They keep the same metric from a thousand routers apart.

Your timestamps may instead be exactly 2 seconds apart, with the same fraction every time. Prometheus 2.52 does that to compress better: when a scrape starts no more than 2 ms late (and at most 1% of the interval), it stamps the sample with the scheduled time instead (`--scrape.timestamp-tolerance`, a hidden flag). Only a scrape delayed by more than that, as on a busy collector, keeps its real start time and shows the jitter.

<details class="deeper"><summary>Going deeper: what a scrape is, and how rate() turns counters into a rate</summary>

**A scrape is one Hypertext Transfer Protocol (HTTP) GET request.** Every `scrape_interval`, Prometheus sends `GET /metrics` to each
target and gives up after `scrape_timeout` (default 10 s, and never longer than the interval). The
exporter builds the page at that moment. Prometheus then writes, besides every metric on the page,
a few series of its own per target: `up` (1 or 0), `scrape_duration_seconds` and
`scrape_samples_scraped`. If a scrape fails, `up` is 0 and nothing from the page is written. A series
that stops appearing is marked **stale** at the next scrape, so a graph shows a gap instead of
the last value. The defaults when nothing is set are a 1-minute interval and a 10-second timeout.

**Metric types** in the `# TYPE` line tell the reader how to use a number. A **counter** only goes
up (bytes, packets, carrier changes). A **gauge** goes up and down (`node_network_up`, a
temperature). A **histogram** and a **summary** describe distributions. Only counters make sense
with `rate()`.

**What `rate(x[10s])` computes.** It takes every sample of `x` in the last 10 seconds, adds up the
increases between neighbors, treats any decrease as a counter reset (the new value is the
increase since the reset), extrapolates a little towards the window's edges, and divides by the
window length in seconds. Two consequences:

- The window must hold **at least two samples**, so it must be longer than the scrape interval;
  four intervals is the usual rule. With a 2-second scrape, `[10s]` holds about five.
- A reset is handled only if Prometheus *saw* the lower value. A counter that resets and climbs
  back past its old value between two scrapes looks like a small, wrong increase.

A rate from Prometheus is per second; multiply byte rates by 8 for bits per second.
<!-- /only -->

</details>

<!-- only: srl -->
## Part 1 — Sampling counters on a fixed cadence
<!-- /only -->
<!-- only: frr -->
> **Think about it:** gNMI counters carry the router's timestamp; Prometheus samples carry the collector's. Name one situation where that difference would change a graph or an alert, and one where it wouldn't matter.
<!-- /only -->

<!-- only: srl -->
### Pushing counters on a timer
<!-- /only -->
<!-- only: frr -->
```quiz
question: "No traffic crosses r1–r2. Does Prometheus still store a sample of eth2's receive counter every 2 seconds?"
choices:
  - text: "Yes; scraping is on a fixed cadence whether the value changed or not"
    correct: true
    why: "Sampling records the value at each interval, which is what makes rates possible."
  - text: "No; it stores only changed values"
    why: "That's on-change behavior, which BMP gives you in Part 2."
  - text: "No; node_exporter stops answering when idle"
    why: "It answers every scrape."
```
<!-- /only -->

<!-- only: srl -->
Interface counters (`in-packets`, `out-octets`, `in-discarded-packets`) change with every packet. Subscribing to them `on-change` would flood the collector. Instead, `sample` mode tells `r1` to read the counter subtree on a steady timer and push each snapshot over the open gRPC stream.

With `--format event`, `gnmic` turns each `SubscribeResponse` into flat JSON events. Each event has a nanosecond timestamp, tags (`source`, `interface_name`, `subscription-name`) and a `values` map, ready for a time-series database or `jq`.

```show
title: Counters sampled every 2 seconds
text: "Live: gNMI stream packets on collector–r1 (TCP 57400) while Task 1 subscribes to ethernet-1/2 statistics."
live:
  link: collector:eth1
  filter: tcp port 57400
  label: "gNMI Subscribe"
  color: "#1c7ed6"
simulate:
  - caption: "collector sends one SubscribeRequest (mode: STREAM, sample: 2s) for /interface[name=ethernet-1/2]/statistics."
    send:
      - {from: collector, to: r1, label: "Subscribe sample 2s", color: "#1c7ed6"}
    ports: {r1:e1-1: {text: "stream open", tone: info}}
  - caption: "Every 2 seconds, r1 pushes a fresh counter snapshot over the same HTTP/2 stream — no new request needed."
    send:
      - {from: r1, to: collector, label: "sample #1 (t=0s)", color: "#2b8a3e"}
      - {from: r1, to: collector, label: "sample #2 (t=2s)", color: "#2b8a3e", at: 0.8}
      - {from: r1, to: collector, label: "sample #3 (t=4s)", color: "#2b8a3e", at: 1.6}
    ports: {r1:e1-1: {text: "pushing 2s", tone: ok}}
```

```show
title: Three samples, two seconds apart
text: "What Task 1 wrote to /tmp/sample-counters.json while five pings crossed r1–r2."
simplifies: "Each sample is 18 events, one per counter; only in-packets and out-packets are kept, and the tags are left out."
scene: {type: terminal, host: "collector", prompt: "#", from: "auto-telemetry Task 1, gnmic 0.49.0 against SR Linux r1"}
simulate:
  - caption: "The first sample. Every event in it carries the same timestamp: r1 read all 18 counters at one moment."
    run:
      cmd: "cat /tmp/sample-counters.json"
      out: |
        "timestamp": 1797707342116545399,
          "/interface/statistics/in-packets": "6"
        "timestamp": 1797707342116545399,
          "/interface/statistics/out-packets": "8"
      hl: {"1797707342116545399": info}
  - caption: "2.000 seconds later by r1's clock, the next sample: the pings have moved both counters."
    run:
      out: |
        "timestamp": 1797707344117406692,
          "/interface/statistics/in-packets": "8"
        "timestamp": 1797707344117406692,
          "/interface/statistics/out-packets": "10"
      hl: {"1797707344117406692": info, "\"8\"": ok}
  - caption: "And again 2 seconds on. No request was sent between samples; r1 pushes on its timer."
    run:
      out: |
        "timestamp": 1797707346120573110,
          "/interface/statistics/in-packets": "12"
        "timestamp": 1797707346120573110,
          "/interface/statistics/out-packets": "14"
      hl: {"1797707346120573110": info, "\"12\"": ok}
```

**Predict:** If no traffic crosses `r1–r2` during a 6-second `sample` subscription with `--sample-interval 2s`, will `r1` stay silent or still push samples every 2 seconds?

**Task 1.** On `collector`, subscribe to `/interface[name=ethernet-1/2]/statistics` on `r1` in `sample` mode, every 2 seconds, for 6 seconds. Save the events (`--format event`) to `/tmp/sample-counters.json`. To watch `in-packets` and `out-packets` climb, you can run **Send 5 pings across r1–r2** from **Tests** while it runs.

```bash on:collector
timeout 6 gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  subscribe \
  --path /interface[name=ethernet-1/2]/statistics \
  --mode stream --stream-mode sample --sample-interval 2s \
  --format event > /tmp/sample-counters.json || true
head -n 25 /tmp/sample-counters.json
```

Sample output from `/tmp/sample-counters.json`:

```text
[
  {
    "name": "default-1796069702",
    "timestamp": 1796069702053922958,
    "tags": {
      "interface_name": "ethernet-1/2",
      "source": "192.168.1.1:57400",
      "subscription-name": "default-1796069702"
    },
    "values": {
      "/interface/statistics/in-packets": "8"
    }
  },
  ...
]
```

Every field in the `gnmic` event structure maps to a telemetry pipeline concept:

| Field | Meaning |
|---|---|
| `name` / `tags.subscription-name` | Name of the subscription (`default-<epoch>` when not named explicitly in a YAML file) |
| `timestamp` | 64-bit nanosecond epoch stamped by `r1` when the counter was sampled |
| `tags.interface_name` | YANG list key (`ethernet-1/2`) extracted into a metric label for grouping |
| `tags.source` | Target router address (`192.168.1.1:57400`) |
| `values` | Map of leaf paths to values; 64-bit counters (`"8"`) are quoted strings per Request for Comments (RFC) 7951 §6.1 |

### What happened

You sent one `SubscribeRequest`, and `r1` pushed several counter snapshots 2 seconds apart. It did so even while the link was idle, because `sample` mode sends on its timer, changed or not. Every event carries `r1`'s own nanosecond `timestamp`, not the collector's arrival time. So jitter on the network between `r1` and `collector` doesn't distort a rate you compute from them.

<details class="deeper"><summary>Going deeper: turning sampled counters into a rate, and the traps on the way</summary>

A counter is a running total since some starting point, so a single sample says nothing about load.
A collector keeps the previous sample of each counter and computes:

```text
rate (bit/s) = (in-octets now − in-octets before) × 8 / (timestamp now − timestamp before)
```

with both timestamps from the router (gNMI specification §2.1 says the timestamp is when the
device collected the value from its source). Three things break that sum in practice:

- **Resets.** A line card reboot, a process restart or a `clear` command sets the counter back to
  zero, and the difference goes negative. Collectors treat any drop as a reset: they take the new
  value as the increase since the reset. Prometheus's `rate()` does exactly that.
- **Bundled timestamps.** The specification (§3.5.2.1) lets a router put several leaves into one
  Notification with one timestamp. For counters it must not hide a precise hardware timestamp
  that way; but if two counters were really read at slightly different moments, a rate from them
  carries that error.
- **Sampling artifacts.** A router that refreshes a counter from its hardware only every few
  seconds returns the newest reading when asked. If your sample interval isn't a whole multiple of
  that refresh, some samples cover one refresh period and others two, so a constant flow shows up as
  alternating spikes and dips. Choose sample intervals that are whole multiples of the platform's
  internal refresh.

`carrier-transitions`, one of the leaves you'll see in Part 3, is a counter of a different kind: it
counts events, not bytes. Its rate (transitions per minute) is a better flap detector than reading
`oper-state` at intervals.

</details>

> **Think about it:** The router's `timestamp` protects a rate from network jitter. What could still make it wrong? Think about the router's own clock, and how many routers feed one graph.

```quiz
question: "No traffic crosses r1–r2 during a sample subscription at 2 s. What does r1 send?"
choices:
  - text: "A sample every 2 seconds anyway, because sample mode emits on its timer"
    correct: true
    why: "Sample mode doesn't care whether values changed."
  - text: "Nothing, because the counters didn't change"
    why: "That's on-change behavior."
  - text: "One sample, then silence"
    why: "Sampling continues for the whole subscription."
```

```quiz
question: "Why is every event stamped with r1's own nanosecond timestamp?"
choices:
  - text: "So rates computed from the samples aren't distorted by jitter on the way to the collector"
    correct: true
    why: "The sample time is when r1 read the counter, not when the collector got it."
  - text: "So the collector can sort events alphabetically"
    why: "Timestamps order events in time; accuracy of rates is the point."
  - text: "Because the collector has no clock"
    why: "It has one, but its clock measures arrival."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why can the sample timestamps wander by several milliseconds?"
choices:
  - text: "They are Prometheus's own clock at the start of each scrape, not the router's"
    correct: true
    why: "Collector-side timing jitter lands in the timestamps."
  - text: "r1's clock is drifting"
    why: "r1 doesn't stamp these samples at all."
  - text: "The counter changes during the scrape"
    why: "That changes the value, not the timestamp."
```
<!-- /only -->

## Part 2 — On-change events

### Catching a 2-second fault that polling would miss

<!-- only: srl -->
In real outages, links often flap for just a few seconds. That is long enough to drop routing adjacencies and reset TCP sessions, yet short enough to vanish between two 5-minute SNMP polls. An **`on-change`** subscription fixes this. `r1` sends the current state once, followed by `sync_response`. Then it stays silent until the leaf changes, and pushes the new value at once.
<!-- /only -->
<!-- only: frr -->
In real outages, links often flap for just a few seconds. That is long enough to drop routing adjacencies and reset TCP sessions, yet short enough to vanish between two 5-minute SNMP polls. A change-driven stream fixes this. `r1` sends its current state once. Then it stays silent until something changes, and pushes the change at once.
<!-- /only -->

<!-- only: srl -->
```show
title: On-change catches a 2-second flap
text: "Task 2's on-change stream, with a Get of the same leaf just before and just after it, as a poller would do."
simplifies: "Times are r1's timestamps (UTC), cut to milliseconds; the two Gets are 8 seconds apart here, not 5 minutes."
scene:
  type: lanes
  from: "auto-telemetry Task 2, gnmic 0.49.0 against SR Linux r1"
  lanes: [{r1: r1 ethernet-1/2}, {stream: on-change stream}, {poll: Get (a poll)}]
  slots: [{t1: "19:09:17.360"}, {t2: "19:09:17.423"}, {t3: "19:09:19.524"}, {t4: "19:09:21.685"}, {t5: "19:09:25.583"}]
simulate:
  - caption: "A Get reads oper-state: up. Then the on-change subscription opens and r1 sends the current value once."
    pins: {now: t2}
    mark: {poll.t1: {text: up, tone: ok}, stream.t2: {text: "up (snapshot)", tone: ok}, r1.t1: {text: up, tone: ok}}
  - caption: "ethernet-1/2 is disabled. Within milliseconds r1 pushes down, stamped with its own clock."
    pins: {now: t3}
    mark: {r1.t3: {text: admin disable, tone: bad}, stream.t3: {text: down, tone: bad}}
  - caption: "2.16 seconds later it is enabled again, and r1 pushes up."
    pins: {now: t4}
    mark: {r1.t4: {text: admin enable, tone: ok}, stream.t4: {text: up, tone: ok}}
  - caption: "The second Get reads up again. The poller saw up both times; only the stream saw the outage. The file holds three events."
    pins: {now: t5}
    mark: {poll.t5: {text: up, tone: ok}, stream.t5: {text: "3 events in file", tone: info}}
```
<!-- /only -->
<!-- only: frr -->
For BGP, FRR has that stream built in: BMP. `r1`'s `bgpd` dials out to a collector on TCP port 1790 (the port is your choice), and sends:
<!-- /only -->

<!-- only: srl -->
### What if a link flaps for only two seconds?
<!-- /only -->
<!-- only: frr -->
- **Peer Up** and **Peer Down** notifications, with the reason a session went down;
- **Route Monitoring**: the routes each peer sent, here after `r1`'s inbound policy (`post-policy`);
- optional **Statistics** reports on a timer.
<!-- /only -->

<!-- only: srl -->
**Predict:** Starting with `ethernet-1/2` up, you open an `on-change` subscription to `/interface[name=ethernet-1/2]/oper-state`, disable `ethernet-1/2` for 2 seconds, and re-enable it. How many events in total (including the initial sync) should `/tmp/onchange-events.json` contain?
<!-- /only -->
<!-- only: frr -->
`pmbmpd` on `collector` logs each one as a line of JSON in `/tmp/bmp-events.json`.
<!-- /only -->

<!-- only: srl -->
**Task 2.** On `collector`, start an 8-second `on-change` subscription to `/interface[name=ethernet-1/2]/oper-state`, writing to `/tmp/onchange-events.json`. While it runs, flap `r1`'s `ethernet-1/2` down for 2 seconds and back up. The block below does that with `gnmic set`; you can also right-click `r1–r2` in the topology and use **Take link down** / **Bring link up**. Then read the captured events.
<!-- /only -->
<!-- only: frr -->
```show
title: On-change catches a 2-second flap
text: "Simulated. r1 streams its BGP state to collector over one TCP session, then pushes only changes."
start:
  ports:
    r1:eth2: {text: "BGP up", tone: ok}
tables:
  "collector: /tmp/bmp-events.json":
    columns: [event, peer]
    rows:
      - ["peer_up (snapshot)", 10.0.1.1]
      - ["End-of-RIB", 10.0.1.1]
simulate:
  - caption: "What-if fault: r1's eth2 is shut down for 2 seconds. bgpd drops the session and pushes peer_down at once."
    links: {r1:eth2: down}
    ports: {r1:eth2: {text: "BGP down", tone: bad}}
    send:
      - {from: r1, to: collector, label: "peer_down", color: "#c92a2a"}
    tables:
      "collector: /tmp/bmp-events.json":
        set:
          - ["peer_down", 10.0.1.1]
  - caption: "eth2 comes back, BGP re-forms within a couple of seconds, and r1 pushes peer_up and the routes again."
    links: {r1:eth2: up}
    ports: {r1:eth2: {text: "BGP up", tone: ok}}
    send:
      - {from: r1, to: collector, label: "peer_up + routes", color: "#2b8a3e"}
    tables:
      "collector: /tmp/bmp-events.json":
        set:
          - ["peer_up", 10.0.1.1]
```
<!-- /only -->

<!-- only: srl -->
```bash on:collector
rm -f /tmp/onchange-events.json
timeout 8 gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  subscribe \
  --path /interface[name=ethernet-1/2]/oper-state \
  --mode stream --stream-mode on-change \
  --format event > /tmp/onchange-events.json &
SUB_PID=$!
sleep 2
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --update-path /interface[name=ethernet-1/2]/admin-state --update-value '"disable"' >/dev/null
sleep 2
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --update-path /interface[name=ethernet-1/2]/admin-state --update-value '"enable"' >/dev/null
wait "$SUB_PID" || true
cat /tmp/onchange-events.json
```
<!-- /only -->
<!-- only: frr -->
### What if the session flaps for only two seconds?
<!-- /only -->

<!-- only: srl -->
Sample output from `/tmp/onchange-events.json` (timestamps ~2.0 s apart):
<!-- /only -->
<!-- only: frr -->
**Predict:** You connect `r1` to the BMP collector, then shut `r1`'s `eth2` down for 2 seconds and bring it back. Which BMP messages for peer `10.0.1.1` arrive at the collector, in what order, and roughly how far apart?
<!-- /only -->

<!-- only: srl -->
```text
[
  {
    "name": "default-1796069709",
    "timestamp": 1796069709146254709,
    "tags": { "interface_name": "ethernet-1/2", "source": "192.168.1.1:57400", ... },
    "values": { "/interface/oper-state": "up" }
  }
]
[
  {
    "name": "default-1796069709",
    "timestamp": 1796069711151687773,
    "tags": { "interface_name": "ethernet-1/2", "source": "192.168.1.1:57400", ... },
    "values": { "/interface/oper-state": "down" }
  }
]
[
  {
    "name": "default-1796069709",
    "timestamp": 1796069713202961258,
    "tags": { "interface_name": "ethernet-1/2", "source": "192.168.1.1:57400", ... },
    "values": { "/interface/oper-state": "up" }
  }
]
```
<!-- /only -->
<!-- only: frr -->
**Task 2.** Three steps:

1. On `collector`, start `pmbmpd` listening on `192.168.1.10:1790` and logging JSON to `/tmp/bmp-events.json`.
2. On `r1`, add a BMP target that connects to it and monitors IPv4 unicast routes post-policy.
3. Flap `r1`'s `eth2` down for 2 seconds and back up. Use `r1`'s shell as below, or right-click `r1–r2` in the topology and use **Take link down** / **Bring link up**. Then read the events.

```bash on:collector
cat > /etc/pmacct/pmbmpd.conf <<'CONF'
bmp_daemon_ip: 192.168.1.10
bmp_daemon_port: 1790
bmp_daemon_msglog_file: /tmp/bmp-events.json
bmp_daemon_msglog_output: json
CONF
pmbmpd -f /etc/pmacct/pmbmpd.conf >/var/log/pmbmpd.log 2>&1 &
```

```on:r1
configure terminal
router bgp 65001
 bmp targets collector
  bmp monitor ipv4 unicast post-policy
  bmp connect 192.168.1.10 port 1790 min-retry 1000 max-retry 2000
 exit
exit
end
show bmp
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     bmp server 1
      address 192.168.1.10 port-number 1790
      activate
     neighbor 10.0.1.1 bmp-activate server 1
    !
    show ip bgp bmp server 1
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_bgp_monitoring_protocol.html
junos:
  cmd: |
    set routing-options bmp station collector connection-mode active
    set routing-options bmp station collector station-address 192.168.1.10
    set routing-options bmp station collector station-port 1790
    # which RIB view to send (pre- or post-policy) is the route-monitoring statement
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-monitoring-protocol.html
sros:
  cmd: |
    # MD-CLI; BMP and each station are disabled by default
    configure bmp admin-state enable
    configure bmp station "collector" admin-state enable
    configure bmp station "collector" connection station-address ip-address 192.168.1.10
    configure bmp station "collector" connection station-address port 1790
    configure router bgp monitor admin-state enable
    configure router bgp monitor station "collector"
    # without route-monitoring, only peer-up and peer-down messages are sent
  doc: https://documentation.nokia.com/sr/25-3/7750-sr/pdf/Unicast_Routing_Protocols_Guide_25.3.R1.pdf
```

```text
  Targets "collector":
    Route Mirroring disabled
    Route Monitoring IPv4 unicast post-policy 
    Listeners:

    Outbound connections:
 remote              state                       timer      local      
 ----------------------------------------------------------------------
 192.168.1.10:1790   Up      192.168.1.10:1790   00:00:03   (unspec)   

    1 connected clients:
 remote              uptime     MonSent   MirrSent   MirrLost   ByteSent   ByteQ   ByteQKernel   
 ------------------------------------------------------------------------------------------------
 192.168.1.10:1790   00:00:03   5         0          0          949        0       0             
```

`r1` dialled out and is connected (`Up`), and has already sent 5 route-monitoring messages: the initial snapshot. Now the flap. `date` marks when each command ran:

```bash on:r1
date +%T.%N | cut -c1-12; vtysh -c 'configure terminal' -c 'interface eth2' -c 'shutdown'
sleep 2
date +%T.%N | cut -c1-12; vtysh -c 'configure terminal' -c 'interface eth2' -c 'no shutdown'
```

```text
20:08:59.
20:09:01.
```

Wait a few seconds for BGP to re-form, then read the log on `collector`, one line per message:

```bash on:collector
jq -c '{seq, bmp_msg_type, peer_ip, ip_prefix, log_type, timestamp_arrival}' /tmp/bmp-events.json
```

```text
{"seq":0,"bmp_msg_type":null,"peer_ip":null,"ip_prefix":null,"log_type":null,"timestamp_arrival":null}
{"seq":1,"bmp_msg_type":"init","peer_ip":null,"ip_prefix":null,"log_type":null,"timestamp_arrival":"2026-12-01 20:08:56.005662"}
{"seq":2,"bmp_msg_type":"peer_up","peer_ip":"0.0.0.0","ip_prefix":null,"log_type":null,"timestamp_arrival":"2026-12-01 20:08:56.005691"}
{"seq":3,"bmp_msg_type":"peer_up","peer_ip":"10.0.1.1","ip_prefix":null,"log_type":null,"timestamp_arrival":"2026-12-01 20:08:56.005723"}
{"seq":4,"bmp_msg_type":"route_monitor","peer_ip":"0.0.0.0","ip_prefix":"10.255.0.1/32","log_type":"update","timestamp_arrival":"2026-12-01 20:08:56.005741"}
{"seq":5,"bmp_msg_type":"route_monitor","peer_ip":"10.0.1.1","ip_prefix":"10.255.0.2/32","log_type":"update","timestamp_arrival":"2026-12-01 20:08:56.005773"}
{"seq":6,"bmp_msg_type":"route_monitor","peer_ip":"10.0.1.1","ip_prefix":null,"log_type":"end-of-rib","timestamp_arrival":"2026-12-01 20:08:56.005793"}
{"seq":7,"bmp_msg_type":"route_monitor","peer_ip":"10.0.1.1","ip_prefix":null,"log_type":"end-of-rib","timestamp_arrival":"2026-12-01 20:08:56.005807"}
{"seq":8,"bmp_msg_type":"route_monitor","peer_ip":"0.0.0.0","ip_prefix":null,"log_type":"end-of-rib","timestamp_arrival":"2026-12-01 20:08:56.005820"}
{"seq":9,"bmp_msg_type":"peer_down","peer_ip":"10.0.1.1","ip_prefix":null,"log_type":null,"timestamp_arrival":"2026-12-01 20:08:59.118975"}
{"seq":10,"bmp_msg_type":"peer_up","peer_ip":"10.0.1.1","ip_prefix":null,"log_type":null,"timestamp_arrival":"2026-12-01 20:09:01.161490"}
{"seq":11,"bmp_msg_type":"route_monitor","peer_ip":"10.0.1.1","ip_prefix":"10.255.0.2/32","log_type":"update","timestamp_arrival":"2026-12-01 20:09:02.262936"}
{"seq":12,"bmp_msg_type":"route_monitor","peer_ip":"10.0.1.1","ip_prefix":"10.255.0.1/32","log_type":"withdraw","timestamp_arrival":"2026-12-01 20:09:02.319720"}
```

On `r1`, BGP agrees: the session to `10.0.1.1` is only seconds old (output trimmed to the neighbor line).

```on:r1
show bgp ipv4 unicast summary
```

```vendors
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65002        30        31        4    0    0 00:00:08            1        2 N/A
```

And the `peer_down` message in full:

```bash on:collector
grep peer_down /tmp/bmp-events.json | jq .
```

```text
{
  "event_type": "log",
  "seq": 9,
  "timestamp": "2026-12-01 20:08:58.813318",
  "timestamp_arrival": "2026-12-01 20:08:59.118975",
  "bmp_router": "192.168.1.1",
  "bmp_router_port": 35960,
  "bmp_msg_type": "peer_down",
  "peer_ip": "10.0.1.1",
  "peer_asn": 65002,
  "peer_type": 0,
  "peer_type_str": "Global Instance Peer",
  "reason_type": 2,
  "reason_str": "The local system closed the session without a notification message",
  "reason_loc_code": 0
}
```
<!-- /only -->

### What happened

<!-- only: srl -->
`/tmp/onchange-events.json` holds exactly three events, each stamped to the nanosecond by `r1`:
<!-- /only -->
<!-- only: frr -->
**The snapshot.** Messages 1 to 8 arrived in the same millisecond:
<!-- /only -->

<!-- only: srl -->
1. the initial snapshot, `"up"`;
2. the change to `"down"`, two seconds later;
3. the recovery to `"up"`, two seconds after that.
<!-- /only -->
<!-- only: frr -->
- `init`: who `r1` is;
- `peer_up` for each peer (`0.0.0.0` stands for `r1`'s own routes, the "local RIB");
- each peer's routes;
- End-of-RIB markers: BMP's `sync_response`.
<!-- /only -->

<!-- only: srl -->
Between those changes, `r1` sent no updates at all. A 5-minute poll would have seen `"up"` before and `"up"` after, and reported 100% uptime.
<!-- /only -->
<!-- only: frr -->
**The changes.** From there on, every message is a change:
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: what on-change promises, and what it doesn't</summary>
<!-- /only -->
<!-- only: frr -->
| Message | Arrived | Matches |
|---|---|---|
| `peer_down` | `20:08:59.119` | the same second as `shutdown` |
| `peer_up` | `20:09:01.161` | two seconds later, right after `no shutdown` |
| `route_monitor`: an update, then a withdraw | `20:09:02.263`, `20:09:02.320` | the routes after BGP re-formed |
<!-- /only -->

<!-- only: srl -->
The specification's words (§3.5.1.5.2) are that, after the initial updates, values "SHOULD only be
transmitted when their value changes". Reading that carefully:
<!-- /only -->
<!-- only: frr -->
So the answer to the prediction: down, then up, about 2 seconds apart, then route updates. Between events, `r1` sent no BMP messages at all. A 5-minute poll would have seen an established session before and after, and reported 100% uptime.
<!-- /only -->

<!-- only: srl -->
- **The timestamp is the collection time.** The Notification is stamped with when the router
  collected the value from its source (§2.1), not when it was sent. Your three events were 2.0 s apart because
  that is when `r1` saw the transitions.
- **Every value change is a candidate, not a guarantee.** If a leaf flips down and up faster than
  the router's own internal event processing, the collector may see only the last value, or
  nothing. Faults shorter than a link hold-down (debounce) timer, where a platform has one
  configured, never reach the model at all: such a timer deliberately delays reporting a link going
  up or down, trading detection speed for stability.
- **Deletes are explicit.** When a node disappears (a subinterface is removed, a BGP neighbor is
  deconfigured), the specification (§3.5.2.3) requires an explicit `delete` for its path. A
  collector that ignores deletes keeps reporting ghost interfaces.
- **`updates_only`** (§3.5.1.2). A client that sets this field gets `sync_response` first and no initial
  snapshot: useful for watching configuration changes, useless for building a current picture.
<!-- /only -->
<!-- only: frr -->
**The reason.** The `peer_down` message also says *why*: reason 2, "the local system closed the session without a notification message". That is what `bgpd` does when the interface under a directly connected eBGP session goes down. A polled "session state" value can't tell you that.
<!-- /only -->

<!-- only: srl -->
`heartbeat_interval` on an on-change subscription makes the router resend the current value
anyway at that interval. Without it, silence means either "nothing changed" or "the stream is
dead"; with it, silence longer than the heartbeat means the stream is dead.
<!-- /only -->
<!-- only: frr -->
**The two clocks.** Now compare `timestamp`, stamped by `r1` in the BMP per-peer header, with `timestamp_arrival`, `pmbmpd`'s clock. FRR 10.4 fills the router timestamp coarsely. Every value ends in the same `.813318` fraction, and here it even reads slightly *before* the `shutdown` command. The router clock is the right idea (Concepts), but only as good as the router's implementation. For this lab, `timestamp_arrival` is the better record.

Did Part 1's 2-second scrape notice the flap too? Prometheus is still scraping, so ask it for every sample of `eth2`'s up/down state in the last 3 minutes:

```bash on:collector
curl -s --get --data-urlencode 'query=node_network_up{device="eth2"}[3m]' http://127.0.0.1:9090/api/v1/query \
  | jq -r '[.data.result[0].values[] | .[1]] | join(" ")'
```

```text
1 1 1 1 1 1 1 1 1 1 1 1 0 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1
```

Exactly one sample out of 29 caught `eth2` down. A 2-second outage under a 2-second scrape is a coin toss; under a 15-second scrape it would usually vanish. Counters remember what gauges forget, though: `node_network_carrier_changes_total` went up by 2 (down and up), so a sampled counter still proves *that* something happened, if not exactly when.

<details class="deeper"><summary>Going deeper: the BMP message format, byte by byte</summary>

BMP runs over one TCP connection from the router to the collector. RFC 7854 (§3.2) assigns no
port number; the collector listens on whatever port it is configured with, which is why you chose
1790. Every message starts with a 6-byte **common
header**: version (1 byte, `3`), message length (4 bytes, including this header) and message type
(1 byte):

| Type | Message | When it is sent |
|---|---|---|
| 4 | Initiation | first, once: the router's name and description (your `init`) |
| 3 | Peer Up | for each established session, with both BGP OPEN messages inside |
| 0 | Route Monitoring | a BGP UPDATE as received from (or, with RFC 8671, sent to) a peer |
| 2 | Peer Down | when a session ends, with a reason code |
| 1 | Statistics Report | on a timer: counters such as prefixes rejected by policy |
| 5 | Termination | last, if the router closes the session cleanly |
| 6 | Route Mirroring | verbatim copies of BGP messages, for debugging |

Every message about a peer (all but Initiation and Termination) then carries a 42-byte
**per-peer header**: peer type (1: global, route distinguisher (RD) instance, local instance, Loc-RIB), flags (1:
including `V` for an IPv6 peer address and `L` for post-policy), an RD (8), the
peer address (16), its AS (4), its BGP identifier (4), and the **timestamp** as seconds (4) and
microseconds (4). That timestamp is where `pmbmpd`'s `timestamp` field comes from.

Route Monitoring carries real BGP UPDATE messages, unchanged, so a BMP collector reuses a BGP
parser. The end of the initial dump for each peer and address family is a BGP End-of-RIB marker
(an empty UPDATE, RFC 4724), which is why the log shows `end-of-rib` entries. Peer Down reason
codes are: 1, local system closed with a NOTIFICATION; 2, local system closed without one (your
flap; the message then carries the BGP finite state machine event code that caused it); 3, remote system closed with
a NOTIFICATION; 4, remote system closed without one; 5, the router stops reporting this peer for configuration reasons.
RFC 9069 added the Loc-RIB peer type, which reports the router's own best routes after its
decision process.
<!-- /only -->

</details>

<!-- only: srl -->
> **Think about it:** What happens if a flapping optical transceiver bounces up and down 50 times per second while 10 collectors hold `on-change` subscriptions? How can hold-timers or damping protect the control plane?
<!-- /only -->
<!-- only: frr -->
> **Think about it:** What happens if a flapping link bounces 50 times per second while BMP is streaming to 3 collectors? How do BGP's own hold timers and route-flap damping protect `r1`'s control plane and the collectors?
<!-- /only -->

<!-- only: srl -->
```quiz
question: "With ethernet-1/2 up, you subscribe on change and flap it down for 2 s. How many events arrive?"
choices:
  - text: "Three: the initial up, down, and up again"
    correct: true
    why: "The snapshot plus one event per change; nothing in between."
  - text: "Two: down and up"
    why: "The subscription starts with a snapshot of the current value."
  - text: "Four, one every 2 seconds"
    why: "That's sample mode at 2 s; on-change sends only on changes."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "What marks the end of the BMP snapshot, like gNMI's sync_response?"
choices:
  - text: "The End-of-RIB markers after the initial peer_up and route messages"
    correct: true
    why: "Everything after them is a change."
  - text: "The init message"
    why: "init comes first and says who the router is."
  - text: "The first peer_down"
    why: "peer_down is a live event, after the snapshot."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "What would a 5-minute SNMP poll have reported for this flap?"
choices:
  - text: "Up before and up after, 100% uptime"
    correct: true
    why: "The outage fell between two polls and was never seen."
  - text: "Down for five minutes"
    why: "The poll only sees the instant it asks, and both instants were up."
  - text: "A 2-second outage"
    why: "Polling can't see anything between polls."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "What can BMP's peer_down tell you that a polled session state can't?"
choices:
  - text: "Exactly when the session dropped and why, such as reason 2, closed without a notification"
    correct: true
    why: "An event carries the reason; a poll only sees the state at its instant."
  - text: "The session's configured hold time"
    why: "That's configuration, readable either way."
  - text: "The number of BGP neighbors"
    why: "A poll can count neighbors just as well."
```
<!-- /only -->

## Part 3 — One declarative collection pipeline

### Mixing counters and state at different cadences

<!-- only: srl -->
On the command line, `gnmic` applies one `--stream-mode` to every path you give it. Production collectors are described in a declarative YAML file instead. The file binds several subscriptions, each with its own mode and cadence, to one or more targets. It also sends the stream to an output: a file, Prometheus, Kafka or InfluxDB.
<!-- /only -->
<!-- only: frr -->
Production collectors are described in a file, not typed as commands. In Prometheus, `prometheus.yml` lists every **job** (a kind of target), its scrape interval, and every target in it. Change the file and tell Prometheus to reload, and the whole pipeline changes. No router is touched.
<!-- /only -->

<!-- only: srl -->
In **`target-defined`** mode (gNMI spec §3.5.1.5.2), the collector lets the router choose the stream mode for each leaf. SR Linux serves state leaves such as `oper-state` `on-change`, and counter leaves on a sample interval.
<!-- /only -->
<!-- only: frr -->
Because nothing here is `target-defined`, the cadence choice is yours:
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart LR
  CFG["/etc/gnmic/telemetry.yaml"] --> G["gnmic collector"]
  G -->|"if-counters (sample 3s)<br/>if-state (target-defined)"| R1["r1 :57400"]
  R1 -->|"event stream"| G
  G --> OUT["/tmp/telemetry-stream.json"]
```
<!-- /only -->
<!-- only: frr -->
- **Interface counters** change constantly and are cheap to read: scrape them every 3 seconds.
- **BGP state** changes rarely. `frr_exporter` runs `vtysh` commands on `r1` to answer each scrape, so it costs `r1` more. Every 5 seconds is plenty, since BMP already pushes the session events as they happen.
<!-- /only -->

<!-- only: srl -->
```show
title: One declarative file drives the whole pipeline
text: "/etc/gnmic/telemetry.yaml from Task 3: who to ask, what to ask for, and where the events go."
simplifies: "The login lines (username, password, skip-verify, encoding) are left out of the tree."
scene:
  type: tree
  from: "auto-telemetry Task 3: telemetry.yaml, gnmic 0.49.0 output against SR Linux r1"
  nodes:
    - {id: file, label: telemetry.yaml}
    - {id: targets, parent: file, label: "targets:"}
    - {id: r1, parent: targets, label: "r1: 192.168.1.1:57400"}
    - {id: subs, parent: file, label: "subscriptions:"}
    - {id: cnt, parent: subs, label: "if-counters"}
    - {id: cntp, parent: cnt, label: ".../statistics"}
    - {id: st, parent: subs, label: "if-state"}
    - {id: stp, parent: st, label: ".../oper-state"}
    - {id: outs, parent: file, label: "outputs:"}
    - {id: fo, parent: outs, label: "file-out"}
simulate:
  - caption: "targets: one router, under the name r1. That name becomes the source tag on every event."
    mark: {r1: {text: "source: r1", tone: info}}
  - caption: "subscriptions: two, each with its own mode. if-counters samples every 3 s; if-state lets r1 choose (target-defined)."
    mark: {cnt: {text: sample 3s, tone: info}, st: {text: r1 picks the mode, tone: info}}
  - caption: "outputs: file-out writes each event as one JSON line to /tmp/telemetry-stream.json."
    mark: {fo: {text: "JSON lines (event)", tone: info}}
  - caption: "In 7 seconds: if-counters wrote 3 lines, 3.0 s apart; if-state wrote 1, the initial up, because r1 sends oper-state on change."
    mark: {cnt: {text: 3 events, tone: ok}, st: {text: "1 event (up)", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
`frr_exporter` publishes FRR's state in the same format:
<!-- /only -->

<!-- only: srl -->
**Predict:** Look at `/etc/gnmic/telemetry.yaml` below. Each JSON event written to `/tmp/telemetry-stream.json` will include `"name": "if-counters"` or `"name": "if-state"`. Where do those names come from, and why are they useful?
<!-- /only -->
<!-- only: frr -->
```bash on:collector
curl -s http://192.168.1.1:9342/metrics | grep -E '^frr_bgp_peer_(state|uptime_seconds|prefixes_received_count_total)\{'
```
<!-- /only -->

<!-- only: srl -->
**Task 3.** On `collector`, create `/etc/gnmic/telemetry.yaml` for target `r1` (`192.168.1.1:57400`). It needs two subscriptions and one output:
<!-- /only -->
<!-- only: frr -->
```text
frr_bgp_peer_prefixes_received_count_total{afi="ipv4",local_as="65001",peer="10.0.1.1",peer_as="65002",safi="unicast",vrf="default"} 1
frr_bgp_peer_state{afi="ipv4",local_as="65001",peer="10.0.1.1",peer_as="65002",safi="unicast",vrf="default"} 1
frr_bgp_peer_uptime_seconds{afi="ipv4",local_as="65001",peer="10.0.1.1",peer_as="65002",safi="unicast",vrf="default"} 20
```
<!-- /only -->

<!-- only: srl -->
| Name | Kind | Settings |
|---|---|---|
| `if-counters` | subscription | `sample` every `3s`, path `/interface[name=ethernet-1/2]/statistics` |
| `if-state` | subscription | `target-defined`, path `/interface[name=ethernet-1/2]/oper-state` |
| `file-out` | output | `file`, `event` format, to `/tmp/telemetry-stream.json` |
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  CFG["/etc/prometheus/prometheus.yml"] --> P["Prometheus<br/>(collector)"]
  P -->|"r1-interfaces, every 3 s"| NE["r1 :9100<br/>node_exporter"]
  P -->|"r1-bgp, every 5 s"| FE["r1 :9342<br/>frr_exporter"]
  R1["r1 bgpd"] -->|"BMP push, on change"| B["pmbmpd<br/>(collector)"]
```
<!-- /only -->

<!-- only: srl -->
Then run `gnmic --config /etc/gnmic/telemetry.yaml subscribe` for 7 seconds and read the output.
<!-- /only -->
<!-- only: frr -->
```show
title: One declarative file drives the whole pipeline
text: "Simulated. Prometheus reloads prometheus.yml and scrapes two exporters on r1 at different cadences."
simulate:
  - caption: "pkill -HUP prometheus: Prometheus rereads prometheus.yml and now has two jobs."
    ports: {collector:eth1: {text: "2 jobs", tone: info}}
  - caption: "r1-interfaces is scraped every 3 s on :9100, r1-bgp every 5 s on :9342; every sample is labeled with its job."
    send:
      - {from: collector, to: r1, label: "r1-interfaces (3s)", color: "#e8590c"}
      - {from: collector, to: r1, label: "r1-bgp (5s)", color: "#1c7ed6", at: 0.6}
    ports: {collector:eth1: {text: "both up", tone: ok}}
```
<!-- /only -->

<!-- only: srl -->
```bash on:collector
cat > /etc/gnmic/telemetry.yaml <<'EOF'
username: admin
password: NokiaSrl1!
skip-verify: true
encoding: json_ietf

targets:
  r1:
    address: 192.168.1.1:57400

subscriptions:
  if-counters:
    paths:
      - /interface[name=ethernet-1/2]/statistics
    stream-mode: sample
    sample-interval: 3s
  if-state:
    paths:
      - /interface[name=ethernet-1/2]/oper-state
    stream-mode: target-defined

outputs:
  file-out:
    type: file
    filename: /tmp/telemetry-stream.json
    format: event
EOF

rm -f /tmp/telemetry-stream.json
timeout 7 gnmic --config /etc/gnmic/telemetry.yaml subscribe || true
tail -n 10 /tmp/telemetry-stream.json
```
<!-- /only -->
<!-- only: frr -->
**Predict:** After the reload, which labels let you tell an `up` sample from `node_exporter` apart from an `up` sample from `frr_exporter`?
<!-- /only -->

<!-- only: srl -->
Sample lines from `/tmp/telemetry-stream.json`:
<!-- /only -->
<!-- only: frr -->
**Task 3.** On `collector`, rewrite `/etc/prometheus/prometheus.yml` with two jobs: `r1-interfaces` (`192.168.1.1:9100`, every 3 seconds) and `r1-bgp` (`192.168.1.1:9342`, every 5 seconds). Reload Prometheus, wait about 12 seconds, and confirm that both targets are up and that `r1`'s BGP peer `10.0.1.1` is reported up.
<!-- /only -->

<!-- only: srl -->
```text
[{"name":"if-state","timestamp":1796069718144479258,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-state"},"values":{"/srl_nokia-interfaces:interface/oper-state":"up"}}]
[{"name":"if-counters","timestamp":1796069718153955980,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-counters"},"values":{"/srl_nokia-interfaces:interface/statistics/carrier-transitions":"1","/srl_nokia-interfaces:interface/statistics/in-packets":"14","/srl_nokia-interfaces:interface/statistics/out-packets":"13",...}}]
[{"name":"if-counters","timestamp":1796069721153923752,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-counters"},"values":{"/srl_nokia-interfaces:interface/statistics/carrier-transitions":"1","/srl_nokia-interfaces:interface/statistics/in-packets":"15","/srl_nokia-interfaces:interface/statistics/out-packets":"15",...}}]
```
<!-- /only -->
<!-- only: frr -->
```bash on:collector
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 3s
scrape_configs:
  - job_name: r1-interfaces
    static_configs:
      - targets: ['192.168.1.1:9100']
  - job_name: r1-bgp
    scrape_interval: 5s
    static_configs:
      - targets: ['192.168.1.1:9342']
YML
pkill -HUP -x prometheus
sleep 12
curl -s http://127.0.0.1:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.job)  \(.scrapeUrl)  \(.health)  \(.scrapeInterval)"'
prom 'up{job=~"r1-interfaces|r1-bgp"} == 1 or frr_bgp_peer_state{peer="10.0.1.1"} == 1'
```
<!-- /only -->

<!-- only: srl -->
Notice two details in the output:
<!-- /only -->
<!-- only: frr -->
```text
r1-bgp  http://192.168.1.1:9342/metrics  up  5s
r1-interfaces  http://192.168.1.1:9100/metrics  up  3s
instance=192.168.1.1:9100 job=r1-interfaces  1
instance=192.168.1.1:9342 job=r1-bgp  1
afi=ipv4 instance=192.168.1.1:9342 job=r1-bgp local_as=65001 peer=10.0.1.1 peer_as=65002 safi=unicast vrf=default  1
```
<!-- /only -->

<!-- only: srl -->
- `"if-state"` sent **once**, at the initial sync (`oper-state: "up"`), and then stayed silent. That shows SR Linux chose `on-change` for `oper-state` under `target-defined`.
- `"if-counters"` fired every 3.000 seconds (`...718153955980`, `...721153923752`). Each event carries every counter under `statistics` in one JSON object. The paths have the `srl_nokia-interfaces:` module prefix because the file sets `encoding: json_ietf`. And `carrier-transitions: "1"` still remembers the link flap from Task 2.
<!-- /only -->
<!-- only: frr -->
Two more queries tie the three parts together:

```bash on:collector
prom 'frr_bgp_peer_uptime_seconds'
prom 'node_network_carrier_changes_total{device="eth2"}'
```

```text
afi=ipv4 instance=192.168.1.1:9342 job=r1-bgp local_as=65001 peer=10.0.1.1 peer_as=65002 safi=unicast vrf=default  28
device=eth2 instance=192.168.1.1:9100 job=r1-interfaces  4
```
<!-- /only -->

### What happened

<!-- only: srl -->
`gnmic` carried both `if-counters` and `if-state` over one gRPC connection to `r1`, and wrote JSON lines to `/tmp/telemetry-stream.json`. Each event is tagged with:
<!-- /only -->
<!-- only: frr -->
`pkill -HUP` made Prometheus reread its file without losing the samples it already had. `/var/log/prometheus.log` shows `Completed loading of configuration file`. It now runs two jobs, each at its own cadence.
<!-- /only -->

<!-- only: srl -->
- its subscription name, from your file (`"name": "if-counters"` or `"name": "if-state"`);
- the target, by the name you gave it in `targets:` (`"source": "r1"`);
- the interface key (`"interface_name": "ethernet-1/2"`);
- `r1`'s nanosecond timestamp.
<!-- /only -->
<!-- only: frr -->
The `job` and `instance` labels keep each `up` series apart: that answers the prediction. `up` is a metric Prometheus writes *itself* for every target on every scrape: `1` when the scrape worked, `0` when it didn't. That is pull's built-in proof of life, the thing an `on-change` stream needs heartbeats for.
<!-- /only -->

<!-- only: srl -->
Those tags let later processors send state to alerting and counters to metrics. In production, you swap `type: file` for `type: prometheus` or `type: kafka`. The same YAML file then feeds a fleet-wide monitoring pipeline, without a single change on the routers.
<!-- /only -->
<!-- only: frr -->
The BGP session uptime is only 28 seconds, because the session re-formed in Part 2. That's another way polling can reveal a fault it never saw: a counter of time that reset. And `eth2`'s carrier-change counter is 4: two at boot, two from your flap.
<!-- /only -->

<!-- only: srl -->
#### What `collector` printed
<!-- /only -->
<!-- only: frr -->
In production you keep exactly this shape and scale it:
<!-- /only -->

<!-- only: srl -->
The first 7 seconds of Task 3's pipeline. The collector writes each event as one line of JSON:
<!-- /only -->
<!-- only: frr -->
- hundreds of targets in the file, or discovered automatically;
- alerting rules on top (`up == 0`, `frr_bgp_peer_state == 0`);
- BMP feeding a route-analytics system.
<!-- /only -->

<!-- only: srl -->
```text
collector# rm -f /tmp/telemetry-stream.json; timeout 7 gnmic --config /etc/gnmic/telemetry.yaml subscribe || true
received signal 'terminated'. terminating...
collector# cat /tmp/telemetry-stream.json
[{"name":"if-state","timestamp":1796793366857506523,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-state"},"values":{"/srl_nokia-interfaces:interface/oper-state":"up"}}]
[{"name":"if-counters","timestamp":1796793366868394189,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-counters"},"values":{"/srl_nokia-interfaces:interface/statistics/carrier-transitions":"1",...,"/srl_nokia-interfaces:interface/statistics/in-packets":"16",...,"/srl_nokia-interfaces:interface/statistics/out-packets":"15",...}}]
[{"name":"if-counters","timestamp":1796793369867904941,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-counters"},"values":{"/srl_nokia-interfaces:interface/statistics/carrier-transitions":"1",...,"/srl_nokia-interfaces:interface/statistics/in-packets":"16",...,"/srl_nokia-interfaces:interface/statistics/out-packets":"15",...}}]
[{"name":"if-counters","timestamp":1796793372868787734,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-counters"},"values":{"/srl_nokia-interfaces:interface/statistics/carrier-transitions":"1",...,"/srl_nokia-interfaces:interface/statistics/in-packets":"17",...,"/srl_nokia-interfaces:interface/statistics/out-packets":"15",...}}]
```

Each line is one event, tagged with the subscription that produced it. `if-state` appears once: the
initial snapshot of `oper-state`. Under `target-defined`, `r1` chose on-change for that leaf, and it
didn't change in 7 seconds, so nothing followed. `if-counters` arrives every 3 seconds: read
as seconds, the nanosecond timestamps are `...366.868`, `...369.868` and `...372.869`. Every
sample carries all 18 counters under `statistics` (trimmed here to three), whether they changed or
not. That is the cost of `sample` mode: between the second and third samples only
`in-packets` (and `in-octets` and `in-discarded-packets`) moved. No line in this output marks the
`sync_response`; the first event of each subscription is its initial snapshot, which that marker
would close.
<!-- /only -->
<!-- only: frr -->
None of it needs router configuration beyond the exporters and the BMP target.
<!-- /only -->

<details class="deeper"><summary>Going deeper: dial-in versus dial-out telemetry</summary>

<!-- only: srl -->
gNMI `Subscribe` is **dial-in**: the collector opens the TCP/TLS connection to each router's port `57400`. Some platforms also support **dial-out**, where the router opens the connection to a collector address (for example Cisco Model-Driven Telemetry over gRPC dial-out). Dial-in keeps router configurations clean: no collector Internet Protocol (IP) addresses hardcoded on every router. Dial-out makes firewalls easier to cross when routers sit behind Network Address Translation (NAT).
<!-- /only -->
<!-- only: frr -->
Prometheus scraping and gNMI `Subscribe` are both **dial-in**: the collector opens the TCP connection to each router. BMP is **dial-out**: `r1` connected to the collector (`bmp connect 192.168.1.10`), as does Cisco's Model-Driven Telemetry gRPC dial-out.

- Dial-in keeps router configurations clean: no collector Internet Protocol (IP) addresses hardcoded on every router. It also lets the collector notice silence.
- Dial-out makes firewalls easier to cross when routers sit behind Network Address Translation (NAT), and lets a new router announce itself.

FRR can do both for BMP: `bmp listener` makes `r1` wait for collectors to dial in instead.
<!-- /only -->

</details>

<!-- only: srl -->
```quiz
question: "Why does each event carry name: if-counters or name: if-state?"
choices:
  - text: "gnmic tags every event with the subscription that produced it, so later processors can route them"
    correct: true
    why: "Counters and states can go to different places, metrics and alerts."
  - text: "r1 names its own messages"
    why: "The names come from the collector's YAML, not the router."
  - text: "They are YANG module names"
    why: "They're subscription names you chose in telemetry.yaml."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Both jobs produce an up series. Which labels tell them apart?"
choices:
  - text: "job and instance"
    correct: true
    why: "Prometheus attaches them to every series it scrapes, including the up it writes itself."
  - text: "__name__"
    why: "Both are named up."
  - text: "router"
    why: "This lab doesn't set a router label; job and instance differ."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "What does target-defined mode let r1 do for oper-state?"
choices:
  - text: "Choose per leaf: send states on change and sample counters on a timer"
    correct: true
    why: "The router picks the best mode for each leaf."
  - text: "Stop sending until the collector polls"
    why: "Target-defined is still a stream."
  - text: "Decide which collector receives the data"
    why: "The collector still dials in; the mode is about when to send."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "The BGP session uptime reads 28 seconds. What does that reveal?"
choices:
  - text: "The session reset recently, even if no poll caught it down"
    correct: true
    why: "A time counter that reset is evidence of a fault a poll may have missed."
  - text: "The exporter restarted"
    why: "Uptime is BGP's own counter, reported by FRR."
  - text: "Prometheus lost samples"
    why: "Prometheus reports what the exporter shows."
```
<!-- /only -->

## Implementation notes

<!-- only: srl -->
- **SR Linux `target-defined` defaults.** On SR Linux 25.10, `target-defined` sends operational state leaves (`oper-state`, BGP `session-state`) `on-change`, and statistics containers on a default sample interval. That matches the OpenConfig gNMI specification.
- **Native versus OpenConfig paths.** This lab subscribes to SR Linux native paths (`/interface[name=ethernet-1/2]/...`). On OpenConfig targets (such as Junos) the `gnmic` commands and YAML stay the same; only the path strings change (`/interfaces/interface[name=...]/state/counters`).
- **Why SR Linux, not FRR.** FRR does not ship a gNMI streaming server. Monitoring FRR relies on SNMP, BMP, or external exporters that scrape `vtysh`. The FRR twin, `auto-telemetry-frr`, builds that pipeline.
<!-- /only -->
<!-- only: frr -->
- **No gNMI on FRR.** FRR does not ship a gNMI or gRPC streaming server, and the image's FRR is built without its gRPC module, so this version uses the open-source tools FRR operators run instead: Prometheus with `node_exporter` and `frr_exporter` for sampling, and BMP with pmacct's `pmbmpd` for change-driven BGP events. The SR Linux version, `auto-telemetry`, runs real gNMI `Subscribe` with `gnmic`.
- **No `target-defined` equivalent.** Exporters don't say which values are counters and which are states; the scrape interval is chosen per job in `prometheus.yml`.
- **Timestamps.** Prometheus stamps samples with the collector's scrape time. FRR 10.4's BMP per-peer timestamps are coarse (see Part 2); `pmbmpd` adds its own `timestamp_arrival`.
- **Interface state.** `node_network_up` is `1` when Linux reports the interface's operational state as up. FRR's `shutdown` takes the link down administratively, which takes it down operationally too; `node_network_carrier` (the cable itself) stays `1`.
- **Exporters on `r1`.** `r1`'s `init` script starts both exporters on `192.168.1.1` only, and removes `r1`'s management default route so all collection stays on the lab's collector LAN.
<!-- /only -->

## Summary

<!-- only: srl -->
- Polling every five minutes hides short faults and averages out bursts. With streaming telemetry
  the collector subscribes once and the router pushes updates.
- You subscribed to interface counters in sample mode, and the router sent them on its timer even
  when nothing had changed.
- Counters suit sampling on a timer, and states suit delivery on change. In target-defined mode the
  router makes that choice for each value.
- You caught a two-second link flap with an on-change subscription, which delivered the down and the
  up with nothing in between. A five-minute poll would have reported no outage.
- A stream starts with a snapshot, and a marker says when it is complete. Only what follows the
  marker is a live change.
- The router stamps each value when it collects it, so a slow management network does not distort a
  rate computed from those timestamps.
- One file described the whole pipeline, and the subscription names in each event kept counters and
  state apart without any change on the router.
<!-- /only -->
<!-- only: frr -->
- Polling every five minutes hides short faults and averages out bursts. The two ways out are to
  poll much faster or to let the router push.
- You built both. Prometheus scraped interface counters from an exporter every few seconds, and BMP
  pushed BGP events from the router as they happened.
- Counters suit sampling on a timer, and states suit delivery on change. No exporter makes that
  choice for you, so you set it per job in the collector's file.
- You caught a two-second BGP flap with BMP, which delivered the session going down, the reason, and
  the session coming back. A five-minute poll would have reported no outage.
- A sampled up/down value can miss a short fault, but a counter of changes still proves that
  something happened.
- A push stream starts with a snapshot and marks where it ends. Only what follows the marker is a
  live change.
- Prometheus stamps samples with the collector's clock, and gNMI and BMP carry the router's. The
  router's clock is the better idea, but it is only as good as the router's implementation.
- One file described the whole pipeline, and its labels kept the two jobs apart without any change
  on the router.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Polling | Asking each router for its values again and again on a timer | Why polling misses events |
<!-- only: srl -->
| Streaming telemetry | The collector asks once and the router then pushes updates | Why polling misses events |
| Subscribe | The gNMI call that opens one long-lived stream from router to collector | Why polling misses events |
| Stream mode | Keeps the stream open and pushes updates for as long as it lasts | Subscribe modes: stream, sample, on-change, and target-defined |
| Sample | Push the value at a fixed interval, whether it changed or not; suits counters | Subscribe modes: stream, sample, on-change, and target-defined |
| On change | Push the current value once, then only changes; suits states | Subscribe modes: stream, sample, on-change, and target-defined |
| Target defined | The router chooses sample or on change for each value | Subscribe modes: stream, sample, on-change, and target-defined |
| Sync response | The marker that says the first snapshot is complete | Subscribe modes: stream, sample, on-change, and target-defined |
| Router timestamp | The moment the router sampled a value, in nanoseconds | Router timestamps, sync_response, and cadence versus load |
| Heartbeat interval | Resends an unchanged value at an interval, as proof of life | Router timestamps, sync_response, and cadence versus load |
| Cadence | How often samples are taken, traded against load on router, network and collector | Router timestamps, sync_response, and cadence versus load |
<!-- /only -->
<!-- only: frr -->
| Pull | The collector asks and the router answers, as in a Prometheus scrape | Why polling misses events |
| Streaming telemetry | One long-lived connection on which the router pushes updates | Why polling misses events |
| Sample | Take the value at a fixed interval, whether it changed or not; suits counters | Subscribe modes, and what plays each part here |
| On change | Send the current state once, then only changes; suits states | Subscribe modes, and what plays each part here |
| End-of-RIB | The marker that ends the first snapshot of routes in BMP | Subscribe modes, and what plays each part here |
| Cadence | How often samples are taken, traded against load on router, network and collector | Timestamps, snapshots, and cadence versus load |
| Exporter | A tiny web server that publishes current values as a plain-text page | What an exporter publishes |
| Label | A name and value on a metric that says which device or interface it belongs to | What an exporter publishes |
| BMP | A protocol that pushes BGP session and route events to a collector | Catching a 2-second fault that polling would miss |
| Job | A kind of target in the Prometheus file, with its own scrape interval | Mixing counters and state at different cadences |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check auto-telemetry
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check auto-telemetry-frr
```
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. You manage 400 data-center leaves, each with 64 ports. Compare the message rate of subscribing to every port's full `/statistics` container at 1 s versus 10 s versus 30 s. How do you decide which paths deserve a 1 s cadence?
2. An `on-change` stream disconnects silently because a firewall timed out the idle TCP session. How does the collector detect a dead silent stream, and what role do gRPC keepalives or `heartbeat_interval` play?
3. Why does gNMI include a `sync_response` message at the end of the initial `on-change` snapshot? What bug happens in a collector that forgets to wait for `sync_response` before triggering alerts?
4. When a link flaps and recovers in 500 ms, `on-change` delivers both events while a 5-minute poll sees nothing. What kind of fault is *still* invisible to interface `oper-state` on-change telemetry (think about silent packet drops or routing loops)?
<!-- /only -->
<!-- only: frr -->
1. You manage 400 data-center leaves, each with 64 ports. Compare the load on routers and on Prometheus of scraping every port's counters every 1 s versus 10 s versus 30 s. How do you decide which metrics deserve a 1-second cadence?
2. A BMP session goes silent. How does the collector tell "nothing is happening in BGP" from "the BMP session died"? What does Prometheus's `up` metric give you here that a pure push stream doesn't?
3. Why does BMP send End-of-RIB markers after the initial dump? What bug happens in a route-analytics system that treats every message after a collector restart as a new event?
4. When a BGP session flaps and recovers in 500 ms, BMP delivers both events while a 5-minute poll sees nothing. What kind of fault is *still* invisible to both BMP and interface counters (think about silent packet drops or a routing loop)?
<!-- /only -->

## Reference

<!-- only: srl -->
- [OpenConfig gNMI Specification §2.1, §3.5, §3.5.1.2, §3.5.1.5.2, §3.5.2.1, §3.5.2.3](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): timestamps (time collected), `updates_only`, `sample_interval` 0 and `InvalidArgument`, `heartbeat_interval`, bundling, explicit deletes, `Subscribe` RPC, `stream`/`once`/`poll`, `sample`/`on-change`/`target-defined`, and `sync_response` (Concepts, Parts 1–3).
- [gnmi.proto](https://github.com/openconfig/gnmi/blob/master/proto/gnmi/gnmi.proto): `SubscribeRequest`, `SubscriptionList`, `Subscription`, `SubscribeResponse`, `Notification` and `Update` field numbers; `Mode` and `SubscriptionMode` values (Going deeper: field by field)
- [Prometheus `promql/functions.go`, `extrapolatedRate`](https://github.com/prometheus/prometheus/blob/main/promql/functions.go): how `rate()` handles counter resets (Going deeper).
- [RFC 7951 §6.1](https://www.rfc-editor.org/rfc/rfc7951.html#section-6.1): JSON encoding of 64-bit counter leaves as strings (Part 1).
- [gnmic Subscribe & Configuration Reference](https://gnmic.openconfig.net/): `--stream-mode`, `--sample-interval`, `--format event`, and YAML `targets`/`subscriptions`/`outputs` (Parts 1–3).
- [Nokia SR Linux Telemetry & gNMI Documentation](https://documentation.nokia.com/srlinux/): SR Linux streaming telemetry modes and path schema (Parts 1–3).
<!-- /only -->
<!-- only: frr -->
- [RFC 7854](https://www.rfc-editor.org/rfc/rfc7854.html): BMP: Initiation, Peer Up/Down, Route Monitoring and per-peer header timestamps (Concepts, Part 2); §3.2, §4.1–§4.9: no assigned port, common header, message types, per-peer header, Statistics (type 0: prefixes rejected by inbound policy), Peer Down reasons, End-of-RIB at the end of the initial dump (Going deeper).
- [Prometheus `promql/functions.go`, `extrapolatedRate`](https://github.com/prometheus/prometheus/blob/main/promql/functions.go): reset handling, extrapolation, division by the range (Going deeper).
- [Prometheus v2.52.0 `scrape/scrape.go`](https://github.com/prometheus/prometheus/blob/v2.52.0/scrape/scrape.go) and [`cmd/prometheus/main.go`](https://github.com/prometheus/prometheus/blob/v2.52.0/cmd/prometheus/main.go): scrape timestamps aligned to the schedule within `min(interval/100, 2ms)`, hidden flags `--scrape.adjust-timestamps` and `--scrape.timestamp-tolerance` (Part 1).
- [RFC 8671](https://www.rfc-editor.org/rfc/rfc8671.html) and [RFC 9069](https://www.rfc-editor.org/rfc/rfc9069.html): BMP Adj-RIB-Out and Loc-RIB monitoring (Part 2, Going deeper).
- [OpenConfig gNMI Specification §3.5](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): `Subscribe` modes and `sync_response`, for comparison (Concepts).
- [FRR BMP documentation](https://docs.frrouting.org/en/latest/bmp.html): `bmp targets`, `bmp monitor`, `bmp connect`, `show bmp` (Part 2).
- [Prometheus configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/) and [querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/): `scrape_configs`, `scrape_interval` (default 1m), `scrape_timeout` (default 10s), PromQL selectors, `rate()` (Parts 1 and 3, Going deeper).
- [node_exporter](https://github.com/prometheus/node_exporter) and [frr_exporter](https://github.com/tynany/frr_exporter): the exporters on `r1` (Parts 1 and 3).
- [pmacct](http://www.pmacct.net/): `pmbmpd`, the BMP collector (Part 2).
<!-- /only -->
- J. Case, M. Fedor, M. Schoffstall, J. Davin, ["RFC 1157: A Simple Network Management Protocol (SNMP)"](https://www.rfc-editor.org/rfc/rfc1157.html), May 1990: §3.1 (minimize the functions of the management agent), §3.2.3 (monitoring mainly by polling, a limited number of traps guiding it, for simplicity and low traffic) (Introduction; Concepts: why polling misses events).
<!-- only: srl -->
- A. Shaikh and J. George, ["SDN in the Management Plane: OpenConfig and Streaming Telemetry"](https://research.google/pubs/sdn-in-the-management-plane-openconfig-and-streaming-telemetry/), NANOG 64, San Francisco 2015: a publish/subscribe framework for telemetry, streaming structured data from network elements (Concepts: why polling misses events).
<!-- /only -->
<!-- only: frr -->
- J. Volz and B. Rabenstein, ["Prometheus: Monitoring at SoundCloud"](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud), SoundCloud Backstage Blog, January 26, 2015: hundreds of services, limits of StatsD and Graphite, the four wanted features, a colleague's pet project in 2012 (Going deeper: where Prometheus and BMP came from).
- [Prometheus documentation, Overview](https://prometheus.io/docs/introduction/overview/): originally built at SoundCloud, since 2012; joined the Cloud Native Computing Foundation in 2016 as the second hosted project, after Kubernetes (Going deeper: where Prometheus and BMP came from).
- J. Wilkinson, ["Practical Alerting from Time-Series Data"](https://sre.google/sre-book/practical-alerting/), Chapter 10 of Google's *Site Reliability Engineering* book: Prometheus shares many similarities with Borgmon (Going deeper: where Prometheus and BMP came from).
- J. Scudder (editor, Juniper Networks), R. Fernando (Cisco Systems), S. Stuart (Google), ["RFC 7854: BGP Monitoring Protocol (BMP)"](https://www.rfc-editor.org/rfc/rfc7854.html), June 2016: Abstract (design goals; screen scraping before BMP) and §1 (access to RIB contents and updates not possible with standard mechanisms; Adj-RIB-In on an ongoing basis and periodic statistics) (Going deeper: where Prometheus and BMP came from).
<!-- /only -->
