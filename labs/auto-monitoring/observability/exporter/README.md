# Write your own exporter

## Introduction

**What an exporter is for.** Prometheus only reads numbers that someone publishes as a page in its
format. Interface counters come for free from `node_exporter`, but the state a network engineer cares
about most, whether a routing session is up and how many routes it carries, lives inside the routing
daemons. An exporter is the small translator between the two, and this lab has you write one.

**Where it came from.** The `auto-observability-primer` lesson tells how Prometheus grew out of
SoundCloud's needs and Google's Borgmon. The page of numbers itself goes back to Google, as its Site Reliability Engineering (SRE) book tells. Google's programs exported their internal state through an older method called varz, which was formalized for Borgmon, Google's internal monitoring system, so that one Hypertext Transfer Protocol (HTTP) fetch collects all of a target's metrics. A varz page listed plain-text keys and values, one per line; a later extension added labels to a variable, for tables of values and histograms ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)). Prometheus's text format, dated April 2014, has the same shape: one line per number, labels in braces ([Prometheus: exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/)).

**Where this lab fits.** This is the third lab of the Observability with Prometheus and Grafana
series. After `auto-observability-stack` and `auto-observability-promql` worked with interface
counters, this lab adds Border Gateway Protocol (BGP) and Open Shortest Path First (OSPF) state. The
metrics you create here are what `auto-observability-dashboards` draws and what
`auto-observability-alerts` pages on when a BGP session breaks.

## Before you start

- `auto-observability-promql`: queries, labels and recording rules on the same stack, and the difference between a counter and a gauge.
- Basic Border Gateway Protocol (BGP) and Open Shortest Path First (OSPF): routers keep BGP sessions with their peers and OSPF adjacencies with their neighbors. The states this lab reads are explained in Part 1.
- Enough Python and shell to follow a 50-line script; you paste it, you don't write it from nothing.

## Scenario

Prometheus on `monitor` scrapes `node_exporter` on all three FRRouting (FRR) routers and records bits per second per interface (labs 1 and 2). But `node_exporter` only knows what Linux knows: interfaces and their counters. Whether `r1`'s BGP sessions to its two internal BGP (iBGP) peers are up, how many prefixes each peer sent, and whether OSPF neighbors are `Full` (fully adjacent) live inside FRR's daemons, where no exporter looks.

In this lab you write one: a small Python exporter on `r1` that turns FRR's JavaScript Object Notation (JSON) output into metrics. Then you meet the shell-script alternative, `node_exporter`'s textfile collector, on `r2`.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `monitor` | Prometheus `127.0.0.1:9090`, Grafana, helper `prom` | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | FRR; `node_exporter` `:9100`; your exporter `:9500` (Task 1) | `10.255.0.1/32` | `eth1` → `r2`; `eth2` → `r3`; `eth3` → `monitor` |
| `r2` | FRR; `node_exporter` `:9100` with the textfile collector (Task 3) | `10.255.0.2/32` | `eth1` → `r1`; `eth2` → `r3` |
| `r3` | FRR; `node_exporter` `:9100` | `10.255.0.3/32` | `eth1` → `r1`; `eth2` → `r2` |

## Concepts for this lab

### What an exporter is

Many routing daemons, databases and appliances do not speak Prometheus's exposition format, and Prometheus's own documentation says exporters exist for systems where it is not feasible to instrument them directly ([Prometheus: exporters and integrations](https://prometheus.io/docs/instrumenting/exporters/)). An **exporter** solves that as a translator with a tiny web server. When Prometheus asks `GET /metrics` over the Hypertext Transfer Protocol (HTTP), it collects numbers from something that doesn't speak Prometheus (a router daemon, a database, a power supply) and answers in the exposition format from lab 1.

Hundreds exist; `frr_exporter`, already installed on these routers, is the community one for FRR. Writing your own teaches what they all do, and you will need to when the number you care about is one nobody exports.

### Collect at scrape time

The exporter here runs `vtysh`, FRR's command shell, **when it is scraped**, not on its own timer. Prometheus's exporter guidelines say metrics should only be pulled from the application when Prometheus scrapes them, not on the exporter's own timers, and that exporters should not set timestamps on the metrics they expose; the guidelines point to the Pushgateway (a go-between that programs push metrics to and Prometheus scrapes) for anyone who thinks they need timestamps ([Prometheus: writing exporters](https://prometheus.io/docs/instrumenting/writing_exporters/)). The page doesn't spell out the reason behind that rule.

Collecting on demand means every sample is fresh at the moment Prometheus stamps it, the scrape interval lives in one place (`prometheus.yml`), and an exporter nobody scrapes costs nothing. The trade-off: a slow collection makes a slow scrape, so the exporter reports how long it took (`frr_metrics_collect_seconds`), and Prometheus gives up after `scrape_timeout` (10 seconds by default, never longer than the scrape interval). The guidelines call caching acceptable only for a metric that is particularly expensive to retrieve (more than a minute), and say to note it in the help text; service-level batch jobs push into the Pushgateway instead.

### Names, types and labels for protocol state

Poor metric design rarely breaks on day one; it breaks months later when a dashboard cannot sum across routers or a high-cardinality label (one with very many values) exhausts Prometheus's memory. A good metric is one Prometheus can aggregate and an engineer can read without the source code:

- **Name** it `<namespace>_<subsystem>_<what>_<unit>`: `frr_bgp_peer_prefixes_received`. Counters end in `_total`, units are base units (`_seconds`, `_bytes`).
- **State is a gauge of 0 or 1**, not a string. `frr_bgp_peer_up 1` can be summed ("how many sessions are up?") and alerted on (`== 0`); `state="Established"` as a label would make a new series every time the state changed.
- **Events are counters.** "How often did this session drop?" is `frr_bgp_peer_drops_total`, so `increase(...[10m])` counts flaps (sessions that drop and come back) even when every scrape happened to see the session up. Google's Site Reliability Engineering (SRE) book gives the reason: counters don't lose meaning when events occur between sampling intervals, while a gauge is likely to miss them ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).
- **Labels identify, values measure.** `peer` and `interface` are labels because they say *which*. Anything that changes all the time (uptime, a counter value, a timestamp) must never be a label: each new value would be a new series.
- **Don't add what Prometheus adds.** The `router` label comes from the scrape job (lab 1), so the exporter doesn't repeat it.

### Where the numbers come from

FRR prints most `show` commands as JSON when you add `json`. The exporter reads two:

| Command | Field | Becomes |
|---|---|---|
| `show bgp ipv4 unicast summary json` | `.peers[<peer>].state` | `frr_bgp_peer_up{peer}` (1 if `Established`) |
| | `.peers[<peer>].pfxRcd` | `frr_bgp_peer_prefixes_received{peer}` |
| | `.peers[<peer>].connectionsDropped` | `frr_bgp_peer_drops_total{peer}` |
| | `.peers[<peer>].remoteAs` | label `peer_as` |
| `show ip ospf neighbor json` | `.neighbors[<router-id>][].converged` | `frr_ospf_neighbor_full{neighbor,interface}` (1 if `Full`) |

### The textfile collector

Sometimes a whole exporter is too much: one number from a shell script, or a nightly job's result. `node_exporter`'s **textfile collector** reads every `*.prom` file in a folder at each scrape and publishes its lines next to its own. Something else (a loop, cron) writes the file. Two rules keep it safe:

- **Write to a temporary file and `mv` it into place.** Redirecting straight into the live file truncates it first and lets a concurrent scrape read an empty or half-written file, whereas a rename is atomic: a scrape sees the old file or the new one, never a mix.
- **Watch the file's age.** This is the trade-off of decoupling collection from scraping. Because node_exporter happily serves the same file forever, a crashed script does not fail the scrape. Only `node_textfile_mtime_seconds` betrays that the number stopped updating.

```mermaid
flowchart LR
  subgraph r1
    V1["vtysh … json"] --> X["frr_metrics.py :9500"]
  end
  subgraph r2
    S["loop every 15 s"] -->|"mv *.prom"| F["textfile folder"]
    F --> N["node_exporter :9100"]
  end
  X -->|scrape| P["Prometheus"]
  N -->|scrape| P
```

## Part 1 — An exporter for BGP and OSPF

### What FRR says

Look at the JSON the exporter will read, on `r1`:

```on:r1
show bgp ipv4 unicast summary json
show ip ospf neighbor json
```

```vendors
ios-xe:
  cmd: show ip bgp summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```text
  "peers":{
    "10.255.0.2":{
      "hostname":"r2",
      "remoteAs":65000,
      "pfxRcd":1,
      "state":"Established",
      "peerState":"OK",
      "connectionsEstablished":1,
      "connectionsDropped":0,
…
  "neighbors":{
    "10.255.0.2":[
      {
        "nbrState":"Full/-",
        "converged":"Full",
        "ifaceAddress":"10.0.1.1",
        "ifaceName":"eth1:10.0.1.0",
```

(Trimmed to the fields the exporter uses.) `ifaceName` joins the interface and `r1`'s own address on it; the exporter keeps the part before the colon.

<details class="deeper"><summary>Going deeper: what the BGP and OSPF fields really mean</summary>

**BGP `state`.** A BGP session moves through the finite state machine of
Request for Comments (RFC) 4271 §8.2.2: `Idle` (not trying, or backing off after an error), `Connect` (waiting for its own
Transmission Control Protocol (TCP) connection to port 179), `Active` (waiting for the peer to connect), `OpenSent` (its own Open message sent, waiting for the peer's),
`OpenConfirm` (Open messages exchanged, waiting for the first KEEPALIVE), and `Established`, the
only state in which routes are exchanged. That is why the exporter maps exactly one state to 1.
A session stuck in `Active` usually means the peer can't be reached or refuses the connection.

**What ends a session here.** The routers peer over loopbacks, so a session survives one failed link as long as OSPF finds another path. It ends either when the
peer's loopback becomes unreachable or when no KEEPALIVE arrives within the **hold time**. With
`frr defaults traditional`, as on these routers, FRR uses a 60-second keepalive and a 180-second
hold time; `frr defaults datacenter` uses 3 and 9 seconds.

**`pfxRcd`** is the number of prefixes received from the peer (the `PfxRcd` column of `show bgp summary`).
**`connectionsDropped`** counts how many times an established session ended: a counter in all
but name, which is why the exporter publishes it as `_total`.

**OSPF `converged`.** FRR's JSON splits the neighbor state from the role: `nbrState` is
`Full/-` (state, then the designated-router role, `-` on point-to-point links), and `converged`
is just the state. `Full` means the two link-state databases are synchronized (RFC 2328 §10.1).

</details>

**Predict:** while `r3`'s BGP session is down, which of the three BGP metrics change, and which one remembers that it happened after the session is back?

**Task 1.** On `r1`, write the exporter to `/usr/local/bin/frr_metrics.py`, start it listening on `10.255.0.1:9500`, and fetch its page. Paste this in `r1`'s Linux shell:

```sh on:r1
cat > /usr/local/bin/frr_metrics.py <<'PY'
#!/usr/bin/env python3
"""frr_metrics: publish FRR's BGP and OSPF state as Prometheus metrics."""
import json, subprocess, time
from http.server import BaseHTTPRequestHandler, HTTPServer

def vtysh(cmd):
    out = subprocess.run(["vtysh", "-c", cmd], capture_output=True, text=True, timeout=5).stdout
    return json.loads(out or "{}")

def collect():
    start = time.monotonic()
    lines = []
    def metric(name, kind, about, samples):
        lines.append(f"# HELP {name} {about}")
        lines.append(f"# TYPE {name} {kind}")
        for labels, value in samples:
            lbl = ",".join(f'{k}="{v}"' for k, v in labels.items())
            lines.append(f"{name}{{{lbl}}} {value}" if lbl else f"{name} {value}")
    peers = vtysh("show bgp ipv4 unicast summary json").get("peers", {})
    metric("frr_bgp_peer_up", "gauge", "1 if the BGP session is Established, else 0.",
           [({"peer": p, "peer_as": d.get("remoteAs")}, int(d.get("state") == "Established"))
            for p, d in peers.items()])
    metric("frr_bgp_peer_prefixes_received", "gauge", "Prefixes accepted from the peer.",
           [({"peer": p}, d.get("pfxRcd", 0)) for p, d in peers.items()])
    metric("frr_bgp_peer_drops_total", "counter", "Times an Established session to the peer went down.",
           [({"peer": p}, d.get("connectionsDropped", 0)) for p, d in peers.items()])
    nbrs = vtysh("show ip ospf neighbor json").get("neighbors", {})
    metric("frr_ospf_neighbor_full", "gauge", "1 if the OSPF neighbor is Full, else 0.",
           [({"neighbor": rid, "interface": n["ifaceName"].split(":")[0]}, int(n["converged"] == "Full"))
            for rid, ns in nbrs.items() for n in ns])
    metric("frr_metrics_collect_seconds", "gauge", "Time spent asking FRR during this scrape.",
           [({}, round(time.monotonic() - start, 4))])
    return "\n".join(lines) + "\n"

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/metrics":
            self.send_error(404)
            return
        body = collect().encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4")
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args):
        pass

HTTPServer(("10.255.0.1", 9500), Handler).serve_forever()
PY
chmod +x /usr/local/bin/frr_metrics.py
pkill -f "python3 /usr/local/bin/frr_metrics"
sleep 1
nohup /usr/local/bin/frr_metrics.py >/var/log/frr_metrics.log 2>&1 &
sleep 3
wget -qO- http://10.255.0.1:9500/metrics
```

```text
# HELP frr_bgp_peer_up 1 if the BGP session is Established, else 0.
# TYPE frr_bgp_peer_up gauge
frr_bgp_peer_up{peer="10.255.0.2",peer_as="65000"} 1
frr_bgp_peer_up{peer="10.255.0.3",peer_as="65000"} 1
# HELP frr_bgp_peer_prefixes_received Prefixes accepted from the peer.
# TYPE frr_bgp_peer_prefixes_received gauge
frr_bgp_peer_prefixes_received{peer="10.255.0.2"} 1
frr_bgp_peer_prefixes_received{peer="10.255.0.3"} 1
# HELP frr_bgp_peer_drops_total Times an Established session to the peer went down.
# TYPE frr_bgp_peer_drops_total counter
frr_bgp_peer_drops_total{peer="10.255.0.2"} 0
frr_bgp_peer_drops_total{peer="10.255.0.3"} 0
# HELP frr_ospf_neighbor_full 1 if the OSPF neighbor is Full, else 0.
# TYPE frr_ospf_neighbor_full gauge
frr_ospf_neighbor_full{neighbor="10.255.0.2",interface="eth1"} 1
frr_ospf_neighbor_full{neighbor="10.255.0.3",interface="eth2"} 1
# HELP frr_metrics_collect_seconds Time spent asking FRR during this scrape.
# TYPE frr_metrics_collect_seconds gauge
frr_metrics_collect_seconds 0.012
```

```show
title: What happens inside one scrape of your exporter
text: "The exporter collects at scrape time: no scrape, no vtysh. Step through one scrape, call by call."
simplifies: "Two of the five metrics are shown; the HTTP and TCP details, the # HELP and # TYPE lines and the JSON that vtysh returns are left out."
scene:
  type: ladder
  from: "auto-observability-exporter, wget :9500 output and frr_metrics.py in this README"
  parties: [{prom: Prometheus (monitor)}, {exp: frr_metrics.py (r1)}, {frr: vtysh / FRR (r1)}]
simulate:
  - caption: "A scrape arrives at 10.255.0.1:9500. Until this moment the exporter has done nothing at all."
    send:
      - {from: prom, to: exp, label: "GET /metrics", pdu: {proto: HTTP GET, path: /metrics, destination: "10.255.0.1:9500"}}
  - caption: "The exporter's collect() function asks FRR for the BGP summary as JSON. Both peers are connected (Established), so frr_bgp_peer_up is 1 for each."
    send:
      - {from: exp, to: frr, label: show bgp ipv4 unicast summary json}
      - {from: frr, to: exp, label: "10.255.0.2, 10.255.0.3: Established", at: 0.8}
    mark: {exp: "BGP peers up: 1, 1"}
  - caption: "Then the OSPF neighbors: 10.255.0.2 on eth1 and 10.255.0.3 on eth2, both with databases in sync (Full)."
    send:
      - {from: exp, to: frr, label: show ip ospf neighbor json}
      - {from: frr, to: exp, label: "2 neighbors Full", at: 0.8}
    mark: {exp: "OSPF Full: 1, 1"}
  - caption: "It adds how long asking FRR took, 0.012 s, and sends the page back in the format Prometheus expects."
    send:
      - from: exp
        to: prom
        label: "200 OK, text/plain; version=0.0.4"
        pdu: {proto: HTTP 200 OK, Content-Type: "text/plain; version=0.0.4", "peer_up .0.2": "1", "peer_up .0.3": "1", "ospf_full .0.2": "1", "ospf_full .0.3": "1", collect_secs: "0.012"}
        new: [collect_secs]
    mark: {exp: "collect 0.012 s"}
```

### What happened

The script is the whole idea of an exporter in 50 lines. `collect()` runs two `vtysh` commands, parses their JSON, and prints `# HELP`, `# TYPE` and one line per labeled sample. The web server answers only `/metrics`, with the content type Prometheus expects (`text/plain; version=0.0.4`).

Asking FRR took 12 milliseconds. The exporter measures that on every scrape and publishes it as a metric, so you can graph your exporter's own cost.

In production you would use the official `prometheus_client` library, which writes the format, escapes label values and adds process metrics for you; it isn't installed on these routers, and doing it by hand shows that there is nothing magic underneath.

```quiz
question: "While r3's BGP session is down, which kind of metric remembers that it happened after the session recovers?"
choices:
  - text: "A counter, such as a count of session drops, because it only goes up"
    correct: true
    why: "A gauge like peer_up returns to 1 and hides the outage; a counter keeps the evidence."
  - text: "The peer_up gauge"
    why: "It goes 0 and back to 1; between scrapes nothing remembers the dip."
  - text: "The scrape duration"
    why: "It measures the exporter's own cost, not BGP's history."
```

```quiz
question: "Why does the exporter publish BGP state as a number instead of a string like Established?"
choices:
  - text: "So queries can sum, compare and alert on it directly"
    correct: true
    why: "sum(frr_bgp_peer_up) counts sessions up; a string would need matching first."
  - text: "Because the exposition format forbids strings in labels"
    why: "Labels can hold strings; sample values must be numbers, and numbers are what you compute with."
  - text: "Because FRR reports states as numbers"
    why: "FRR's JSON gives a state string; the exporter converts it."
```

<details class="deeper"><summary>Going deeper: the exposition format's exact rules</summary>

Prometheus parses the page strictly, and a hand-written exporter must follow these rules:

- **Names** should match `[a-zA-Z_:][a-zA-Z0-9_:]*` (other names must be quoted); colons are reserved for recording rules. **Label
  names** should match `[a-zA-Z_][a-zA-Z0-9_]*`, and names starting with `__` are reserved.
- **Label values** are any UTF-8 text in double quotes, with three escapes: `\\` for a backslash,
  `\"` for a quote and `\n` for a newline. An interface description with a quote in it breaks the
  whole scrape unless escaped, which the `prometheus_client` library does for you.
- **`# HELP` and `# TYPE`** appear at most once per metric name, before its samples, and all
  samples of one metric should be together.
- **Values** are floating-point numbers; `NaN`, `+Inf` and `-Inf` are allowed. An optional
  timestamp in milliseconds may follow the value, but exporters should leave it out so Prometheus
  stamps the scrape time.
- **One series per label set.** The format requires each line to have a unique combination of
  name and labels; what Prometheus does with a duplicate is undefined, so never rely on it.

The newer **OpenMetrics** format (`application/openmetrics-text`) is almost the same, with a
mandatory `# EOF` at the end, counters whose `_total` suffix is part of the definition, and
optional `_created` timestamps. Prometheus asks for it through the `Accept` header and falls back to
the classic text format. OpenMetrics began in the Prometheus community: when the Cloud Native Computing
Foundation (CNCF) graduated Prometheus in August 2018, it noted that the community had spun out
OpenMetrics to evolve the exposition format into a de facto industry specification ([CNCF, 2018](https://www.cncf.io/announcements/2018/08/09/prometheus-graduates/)).
The project has since moved to Prometheus ([OpenMetrics README](https://github.com/prometheus/OpenMetrics)).

</details>

## Part 2 — Scraping your exporter

In this Part Prometheus starts scraping your exporter alongside `node_exporter`. Step through one scrape cycle and the labels each sample gets:

```show
title: A third job joins the scrape cycle
text: "Live once Task 2 adds the frr job: Transmission Control Protocol (TCP) port 9500 on monitor–r1, every 5 seconds, next to the node_exporter scrapes."
live:
  link: monitor:eth1
  filter: tcp port 9500 or tcp port 9100
  label: "scrape"
  color: "#1c7ed6"
tables:
  "monitor: frr_bgp_peer_up labels":
    columns: [label, from]
    rows:
      - [peer, exporter]
      - [peer_as, exporter]
simulate:
  - caption: "Prometheus scrapes r1 twice per cycle now: node_exporter on 9100 and your exporter on 9500."
    send:
      - {from: monitor, to: r1, label: "GET :9100", color: "#1c7ed6"}
      - {from: monitor, to: r1, label: "GET :9500", color: "#7048e8", at: 0.4}
  - caption: "The answers come back. Your exporter only knows peer and peer_as."
    send:
      - {from: r1, to: monitor, label: "interface counters", color: "#2b8a3e"}
      - {from: r1, to: monitor, label: "frr_bgp_peer_up …", color: "#2b8a3e", at: 0.4}
  - caption: "Before storing, Prometheus attaches the target's labels: job and instance always, router because the scrape config says so."
    tables: {"monitor: frr_bgp_peer_up labels": {set: [[job, "scrape config"], [instance, "scrape config"], [router, "target label"]]}}
```

**Predict:** the card shows where each label comes from. After Task 2, what will `sum(frr_bgp_peer_up)` return: one number per peer, or one number for all of `r1`'s sessions? And what does that number mean?

**Task 2.** Add a third job, `frr`, to `prometheus.yml` that scrapes `10.255.0.1:9500` with the label `router: r1`, reload Prometheus, and query the BGP metrics.

```bash on:monitor
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['127.0.0.1:9090']
  - job_name: routers
    static_configs:
      - targets: ['10.255.0.1:9100']
        labels: {router: r1}
      - targets: ['10.255.0.2:9100']
        labels: {router: r2}
      - targets: ['10.255.0.3:9100']
        labels: {router: r3}
  - job_name: frr
    static_configs:
      - targets: ['10.255.0.1:9500']
        labels: {router: r1}
YML
pkill -HUP -x prometheus
sleep 12
prom 'frr_bgp_peer_up'
prom 'sum(frr_bgp_peer_up)'
```

```text
__name__=frr_bgp_peer_up instance=10.255.0.1:9500 job=frr peer=10.255.0.2 peer_as=65000 router=r1  1
__name__=frr_bgp_peer_up instance=10.255.0.1:9500 job=frr peer=10.255.0.3 peer_as=65000 router=r1  1
  2
```

### What happened

Prometheus merged the exporter's labels (`peer`, `peer_as`) with the target's (`job`, `instance`, `router`). The exporter knows nothing about routers or jobs; the scrape configuration does. `sum(frr_bgp_peer_up)` is the number of sessions up on `r1`, a single number a dashboard can show and an alert can compare. This only works because the state is a number: a state string could only be counted after string matching.

```quiz
question: "frr_bgp_peer_up arrives with labels peer, peer_as, job, instance and router. Which came from the exporter?"
choices:
  - text: "peer and peer_as; job, instance and router come from the scrape configuration"
    correct: true
    why: "Prometheus merges target labels into every sample it scrapes."
  - text: "All five"
    why: "The exporter knows nothing about jobs, instances or routers."
  - text: "Only router"
    why: "router was set on the target in prometheus.yml; the exporter added peer and peer_as."
```

```quiz
question: "Why give the exporter's target the label router: r1 in prometheus.yml rather than in the exporter?"
choices:
  - text: "The scrape configuration knows which router a target is; the exporter stays generic"
    correct: true
    why: "The same exporter code can run on every router unchanged."
  - text: "Exporters can't print labels"
    why: "It prints peer and peer_as; the point is where router-level identity belongs."
  - text: "Prometheus deletes labels set by exporters"
    why: "It keeps them and adds the target's labels."
```

## Part 3 — The textfile collector

Not every metric deserves a server. On `r2`, a 10-line shell loop counts `Full` OSPF neighbors with `jq` and leaves the answer where `node_exporter` already looks (`/var/lib/node_exporter/textfile`, set when the lab started).

```mermaid
sequenceDiagram
  participant L as loop on r2
  participant F as frr_ospf.prom
  participant N as node_exporter
  participant P as Prometheus
  L->>F: write .tmp, then mv (t=0 s)
  P->>N: scrape (t=2 s)
  N->>F: read
  N-->>P: frr_ospf_neighbors_full 2
  P->>N: scrape (t=7 s, same file)
  L->>F: write, mv (t=15 s)
```

**Predict:** the loop writes every 15 seconds and Prometheus scrapes every 5. How many samples will Prometheus store for each write, and what would `node_textfile_mtime_seconds` tell you if the loop died?

**Task 3.** On `r2`, write the loop to `/usr/local/bin/ospf-textfile.sh`, start it, and check that `node_exporter` publishes the new metric. Paste this in `r2`'s Linux shell:

```sh on:r2
cat > /usr/local/bin/ospf-textfile.sh <<'SH'
#!/bin/sh
# Every 15 s, count r2's Full OSPF neighbors and write the number where node_exporter reads it.
dir=/var/lib/node_exporter/textfile
while true; do
  n=$(vtysh -c 'show ip ospf neighbor json' | jq '[.neighbors[][] | select(.converged == "Full")] | length')
  printf '# HELP frr_ospf_neighbors_full OSPF neighbors in state Full.\n# TYPE frr_ospf_neighbors_full gauge\nfrr_ospf_neighbors_full %s\n' "$n" >"$dir/frr_ospf.prom.tmp"
  mv "$dir/frr_ospf.prom.tmp" "$dir/frr_ospf.prom"
  sleep 15
done
SH
chmod +x /usr/local/bin/ospf-textfile.sh
pkill -f "sh /usr/local/bin/ospf-textfile"
nohup /usr/local/bin/ospf-textfile.sh >/dev/null 2>&1 &
sleep 8
cat /var/lib/node_exporter/textfile/frr_ospf.prom
wget -qO- http://10.255.0.2:9100/metrics | grep -E '^(frr_ospf|node_textfile)'
```

```text
# HELP frr_ospf_neighbors_full OSPF neighbors in state Full.
# TYPE frr_ospf_neighbors_full gauge
frr_ospf_neighbors_full 2
frr_ospf_neighbors_full 2
node_textfile_mtime_seconds{file="/var/lib/node_exporter/textfile/frr_ospf.prom"} 1.796615047e+09
node_textfile_scrape_error 0
```

Then, on `monitor`:

```bash on:monitor
prom 'frr_ospf_neighbors_full'
```

```text
__name__=frr_ospf_neighbors_full instance=10.255.0.2:9100 job=routers router=r2  2
```

```show
title: The textfile collector on r2
text: "A loop writes a file every 15 s; node_exporter reads it at every scrape. These are Task 3's own checks."
simplifies: "Output from the run in this README, trimmed to the new metric and the textfile collector's own lines."
scene: {type: terminal, host: "root@r2", prompt: "#", from: "auto-observability-exporter, Task 3 output in this README"}
simulate:
  - caption: "The loop counted two Full neighbors with jq, wrote frr_ospf.prom.tmp and renamed it into place, so a scrape never reads half a file."
    run:
      cmd: cat /var/lib/node_exporter/textfile/frr_ospf.prom
      out: |
        # HELP frr_ospf_neighbors_full OSPF neighbors in state Full.
        # TYPE frr_ospf_neighbors_full gauge
        frr_ospf_neighbors_full 2
      hl: {"frr_ospf_neighbors_full 2": ok}
  - caption: "node_exporter reads the file at every scrape and publishes its lines with its own, on the port Prometheus already scrapes."
    run:
      cmd: "wget -qO- http://10.255.0.2:9100/metrics | grep -E '^(frr_ospf|node_textfile)'"
      out: |
        frr_ospf_neighbors_full 2
      hl: {"frr_ospf_neighbors_full 2": ok}
  - caption: "It also says when the file last changed. If the loop died, the old number would stay; only this timestamp would show it getting stale."
    run:
      cmd: ""
      out: |
        node_textfile_mtime_seconds{file="/var/lib/node_exporter/textfile/frr_ospf.prom"} 1.796615047e+09
        node_textfile_scrape_error 0
      hl: {"1.796615047e+09": warn, "node_textfile_scrape_error 0": ok}
```

### What happened

No new scrape job and no new port: the metric arrived with `r2`'s existing `routers` job, and the target labels (`router=r2`) came along for free. `node_exporter` read the file at every scrape, so Prometheus stores the same value three times per write. `node_textfile_mtime_seconds` is the file's modification time: `time() - node_textfile_mtime_seconds > 60` is how you'd catch a loop that died, because a stale file keeps publishing its last number forever. That is the textfile collector's weakness, and why a real exporter, which fails loudly when it can't collect, is better for anything that matters.

```quiz
question: "The loop writes every 15 s and Prometheus scrapes every 5 s. How many samples share each written value?"
choices:
  - text: "About three, because node_exporter reads the file at every scrape"
    correct: true
    why: "The value only changes when the file does, so consecutive scrapes repeat it."
  - text: "One, because Prometheus deduplicates"
    why: "Prometheus stores every scrape's sample, repeated or not."
  - text: "None until the next write"
    why: "The file is read at every scrape whether or not it changed."
```

```quiz
question: "The loop on r2 dies. How would you notice?"
choices:
  - text: "time() - node_textfile_mtime_seconds grows past a threshold, because the file stops changing"
    correct: true
    why: "A stale file keeps publishing its last value forever; its age is the giveaway."
  - text: "up{router=\"r2\"} goes to 0"
    why: "node_exporter still answers scrapes; only the file goes stale."
  - text: "The metric disappears at once"
    why: "The file is still there, so the old number keeps being published."
```

## Implementation notes

- FRR's JSON field names are not a stable interface: `pfxRcd`, `converged` and `ifaceName` are FRR 10.4's. An exporter for real use pins the FRR version it was tested against, or reads the state modeled in YANG (Yet Another Next Generation, a data-modeling language) through FRR's northbound interface.
- `frr_exporter` 1.12.0, also installed, names the same facts differently (for example `frr_bgp_peer_state`, with 1 for up). Two exporters for one router make dashboards harder; pick one.

## Security lens

- The exporter runs `vtysh` as root. If it took a command or label from the request (`/metrics?peer=…`), it would be a remote shell on the router. Keep exporters read-only and their inputs fixed.
- Anyone who can reach `10.255.0.1:9500` learns your BGP peers and Autonomous System (AS) numbers. Notice it: `ss -lntp` on `r1` shows the listener and its address.
- A textfile folder is a trust boundary: anything that can write a `.prom` file there can publish any metric, including a fake `frr_bgp_peer_up 1`. Notice it: `ls -l /var/lib/node_exporter/textfile` on `r2`, file owners and times.
- Stop it: bind exporters to a management address only, run them as an unprivileged user in FRR's `frrvty` group, and make the textfile folder writable only by the job that owns it.

## Summary

- An exporter is a translator with a tiny web server: when Prometheus asks, it collects numbers from something that doesn't speak Prometheus and answers in the exposition format.
- Collect at scrape time. Every sample is then fresh, the interval lives in one place, and an exporter nobody scrapes costs nothing; the price is that a slow collection makes a slow scrape.
- Publish state as a gauge of 0 or 1 and events as counters. The counter keeps the evidence of a short outage after the gauge has gone back to 1.
- Labels say which one. A value that changes all the time must never be a label, because each new value would be a new series.
- You wrote an exporter for r1's BGP and OSPF state, added it as a scrape job, and counted r1's sessions with one sum.
- The exporter knows only peers and interfaces; the router, job and instance labels come from Prometheus's scrape configuration.
- The textfile collector publishes numbers a script left in a file. If the script dies the old number stays, so watch the file's age.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Exporter | A program that translates another system's numbers into a page Prometheus can scrape | What an exporter is |
| Collect at scrape time | Asking for the numbers only when Prometheus scrapes, not on a timer of the exporter's own | Collect at scrape time |
| Pushgateway | A go-between that programs push metrics to and Prometheus scrapes | Collect at scrape time |
| State metric | A gauge of 0 or 1, which can be summed and alerted on | Names, types and labels for protocol state |
| Event counter | A counter of how often something happened, which short events can't slip past | Names, types and labels for protocol state |
| Base unit | The plain unit a metric is published in, such as seconds or bytes | Names, types and labels for protocol state |
| Textfile collector | The part of node_exporter that publishes the lines of files in a folder | The textfile collector |
| Atomic rename | Moving a finished file into place in one step, so no reader sees half of it | The textfile collector |
| Target label | A label the scrape configuration adds to every sample from a target | Part 2 |

## Verify

```console
labctl check auto-observability-exporter
```

## Further consideration

1. Your exporter and FRR's BGP Monitoring Protocol (BMP) stream (`auto-telemetry-frr`) both report session state. Which one would show a session that flapped for 2 seconds between two scrapes, and which metric here would still betray it?
2. 500 routers, each with 2,000 BGP peers: how many series do `frr_bgp_peer_up` and `frr_bgp_peer_prefixes_received` create, and which label would you drop first if Prometheus ran out of memory?
3. Your exporter runs `vtysh` at every scrape. If ten Prometheus servers scraped `r1` every 5 seconds, what would that cost the router, and how would you protect it?

## Reference

- [Prometheus: writing exporters](https://prometheus.io/docs/instrumenting/writing_exporters/): synchronous collection at scrape time, no exporter-side timestamps or internal polling schedules, caching for slow upstream queries, Pushgateway for asynchronous pushes, naming, labels, what not to export (Concepts)
- [Prometheus: exporters and integrations](https://prometheus.io/docs/instrumenting/exporters/): exporters are for systems where direct instrumentation is not feasible (Concepts).
- [Prometheus: exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/): the text format the exporter writes, its inception in April 2014 (Introduction, Task 1); label value escapes, one HELP and TYPE per name before its samples, one group per metric, `NaN`/`+Inf`/`-Inf`, millisecond timestamps, unique name-and-labels lines, OpenMetrics `application/openmetrics-text` and `# EOF` (Going deeper).
- Jamie Wilkinson, ["Practical Alerting from Time-Series Data"](https://sre.google/sre-book/practical-alerting/), chapter 10 of Google's *Site Reliability Engineering*, edited by Beyer, Jones, Petoff and Murphy, O'Reilly, 2016 ([Preface](https://sre.google/sre-book/preface/)): varz formalized for one HTTP fetch per target, plain-text keys and values, map-valued variables with labels; counters keep their meaning between sampling intervals (Introduction, Concepts).
- Cloud Native Computing Foundation, ["Cloud Native Computing Foundation announces Prometheus graduation"](https://www.cncf.io/announcements/2018/08/09/prometheus-graduates/), 9 August 2018: the Prometheus community spun out OpenMetrics to evolve the exposition format into a de facto industry specification (Going deeper).
- [OpenMetrics README](https://github.com/prometheus/OpenMetrics): a specification built on the Prometheus exposition format, almost fully backward compatible; the project moved to Prometheus (Going deeper).
- [Prometheus: data model](https://prometheus.io/docs/concepts/data_model/): name and label regexes, colons reserved for recording rules, `__` label names reserved (Going deeper).
- [FRR: basic setup, `frr defaults`](https://docs.frrouting.org/en/latest/basic.html): `traditional` keepalive 60 s / hold 180 s, `datacenter` 3 s / 9 s (Going deeper).
- [Prometheus: configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/): `scrape_timeout` default 10 s, never greater than the scrape interval (Concepts)
- [Prometheus: metric and label naming](https://prometheus.io/docs/practices/naming/): `_total`, base units, label rules (Concepts)
- [RFC 4271 §8.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-8.2.2): the BGP finite state machine (Going deeper)
- [node_exporter: textfile collector](https://github.com/prometheus/node_exporter#textfile-collector): `.prom` files and atomic writes (Task 3)
- [FRR: BGP](https://docs.frrouting.org/en/latest/bgp.html) and [FRR: OSPFv2](https://docs.frrouting.org/en/latest/ospfd.html): the `show … json` commands (Part 1)
- [frr_exporter](https://github.com/tynany/frr_exporter): the community FRR exporter (Implementation notes)
